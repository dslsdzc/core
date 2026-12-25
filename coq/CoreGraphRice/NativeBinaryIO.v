(* Native finite graph IO building blocks. A fixed writer is specialized to
   a result, not a universal machine that computes that result. The retagger
   is a single fixed graph; its wire protocol has a nonblank separator. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation
  GraphCompleteness GraphDecider BinaryUniversal StrictBinaryOutput StrictBinaryInput.
Import ListNotations.
Local Open Scope nat_scope.

Definition write_cell (pc sym byte : nat) : graph_rule :=
  GraphRule pc sym (S pc) byte GoRight.

Definition write_row (alphabet : list nat) (pc byte : nat) : list graph_rule :=
  map (fun sym => write_cell pc sym byte) alphabet.

Fixpoint write_rules (alphabet : list nat) (pc : nat) (bytes : list nat)
    : list graph_rule :=
  match bytes with
  | [] => []
  | byte :: rest => write_row alphabet pc byte ++ write_rules alphabet (S pc) rest
  end.

Lemma write_row_read : forall alphabet pc byte sym,
  In sym alphabet ->
  find_rule (write_row alphabet pc byte) pc sym = Some (write_cell pc sym byte).
Proof.
  induction alphabet as [|a rest IH]; intros pc byte sym H; [contradiction|].
  change ((if (pc =? pc) && (a =? sym)
           then Some (write_cell pc a byte)
           else find_rule (write_row rest pc byte) pc sym) =
          Some (write_cell pc sym byte)).
  rewrite Nat.eqb_refl. simpl.
  destruct (Nat.eqb a sym) eqn:E.
  - apply Nat.eqb_eq in E. now subst a.
  - apply Nat.eqb_neq in E. apply IH. destruct H; [contradiction|assumption].
Qed.

Lemma write_row_other : forall alphabet pc byte q sym,
  pc <> q -> find_rule (write_row alphabet pc byte) q sym = None.
Proof.
  induction alphabet as [|a rest IH]; intros pc byte q sym Diff; [reflexivity|].
  change ((if (pc =? q) && (a =? sym)
           then Some (write_cell pc a byte)
           else find_rule (write_row rest pc byte) q sym) = None).
  assert (F : (pc =? q) = false) by now apply Nat.eqb_neq.
  rewrite F. now apply IH.
Qed.

Lemma write_rules_lookup : forall bytes alphabet pc i sym,
  In sym alphabet ->
  find_rule (write_rules alphabet pc bytes) (pc+i) sym =
  option_map (write_cell (pc+i) sym) (nth_error bytes i).
Proof.
  induction bytes as [|b rest IH]; intros alphabet pc [|i] sym InAlphabet; try reflexivity.
  - cbn [write_rules nth_error option_map]. rewrite Nat.add_0_r.
    rewrite lookup_rule_concat. now rewrite write_row_read.
  - cbn [write_rules nth_error]. rewrite lookup_rule_concat.
    rewrite write_row_other by lia.
    replace (pc + S i) with (S pc + i) by lia. now apply IH.
Qed.

Definition front_supported (alphabet : list nat) (s : snapshot) : Prop :=
  In (snap_head s) alphabet /\ Forall (fun a => In a alphabet) (snap_right s).

Definition writer_advance (s : snapshot) (byte : nat) :=
  rule_result s (write_cell (snap_state s) (snap_head s) byte).

Lemma writer_advance_front : forall alphabet s byte,
  In 0 alphabet -> front_supported alphabet s ->
  front_supported alphabet (writer_advance s byte).
Proof.
  intros alphabet [q l h r z] byte Blank [_ Right].
  destruct r as [|b tail]; cbn [front_supported writer_advance rule_result write_cell
    snap_right snap_head rule_direction snap_state rule_next_state rule_write_symbol snap_left snap_base].
  - split; [exact Blank|constructor].
  - inversion Right; now split.
Qed.

Lemma writer_advance_left : forall s byte,
  snap_left (writer_advance s byte) = byte :: snap_left s.
Proof. reflexivity. Qed.

Lemma writer_advance_state : forall s byte,
  snap_state (writer_advance s byte) = S (snap_state s).
Proof. reflexivity. Qed.

Definition writer_invariants (p : graph_program) (alphabet : list nat)
    (pc : nat) (bytes : list nat) : Prop :=
  forall i sym, In sym alphabet ->
    find_rule (graph_rules p) (pc + i) sym =
    option_map (write_cell (pc+i) sym) (nth_error bytes i).

Lemma finite_writer_run : forall bytes p alphabet s,
  In 0 alphabet -> front_supported alphabet s ->
  valid_tm_config s ->
  writer_invariants p alphabet (snap_state s) bytes ->
  exists t pad,
    native_run p s (length bytes) = Some t /\
    valid_tm_config t /\
    tape_output t = rev (snap_left s) ++ bytes ++ pad.
Proof.
  induction bytes as [|b rest IH]; intros p alphabet s Blank Supported Valid Inv.
  - exists s, (snap_head s :: snap_right s).
    rewrite native_run_lookup.
    specialize (Inv 0 (snap_head s) (proj1 Supported)).
    rewrite Nat.add_0_r in Inv. cbn [nth_error option_map] in Inv.
    simpl length. now rewrite Inv.
  - assert (AtHead := Inv 0 (snap_head s) (proj1 Supported)).
    rewrite Nat.add_0_r in AtHead. cbn [nth_error option_map] in AtHead.
    set (next := writer_advance s b).
    assert (Vnext : valid_tm_config next) by (unfold next, writer_advance; now apply rule_result_valid).
    assert (InvNext : writer_invariants p alphabet (snap_state next) rest).
    { intros i sym Sym. unfold next. rewrite writer_advance_state.
      replace (S (snap_state s) + i) with (snap_state s + S i) by lia.
      apply Inv. exact Sym. }
    destruct (IH p alphabet next Blank
      (writer_advance_front alphabet s b Blank Supported) Vnext InvNext)
      as [t [pad [Run [Vt Out]]]].
    exists t, pad. split.
    + cbn [length]. rewrite native_run_lookup, AtHead. exact Run.
    + split; [exact Vt|].
      rewrite Out. unfold next. rewrite writer_advance_left.
      cbn [rev]. now rewrite <- app_assoc.
Qed.

Definition native_frame_writer (alphabet : list nat) (y : Output) : graph_program :=
  GraphProgram 0 (write_rules alphabet 0 (encode_binary_output y)).

Theorem native_frame_writer_correct : forall alphabet y x,
  In 0 alphabet -> Forall (fun a => In a alphabet) x ->
  exists pad, graph_computes (native_frame_writer alphabet y) x
                             (encode_binary_output y ++ pad).
Proof.
  intros alphabet y x Blank Supported.
  set (p := native_frame_writer alphabet y). set (s := native_initial p x).
  assert (Inv : writer_invariants p alphabet (snap_state s) (encode_binary_output y)).
  { intros i sym Sym. unfold p, s, native_frame_writer, native_initial. cbn [graph_rules graph_start snap_state].
    now apply write_rules_lookup. }
  assert (F : front_supported alphabet s) by (now split).
  destruct (finite_writer_run _ p alphabet s Blank F (native_initial_valid p x) Inv)
    as [t [pad [Run [Valid Out]]]].
  destruct (native_run_sound p _ _ _ (native_initial_valid p x) Run) as [Steps Stop].
  exists pad, (encode_config t). split; [exact Steps|].
  split; [exact Stop|]. rewrite decode_output_encode by exact Valid. now rewrite Out.
Qed.

Theorem native_frame_writer_decodes : forall alphabet y x,
  In 0 alphabet -> Forall (fun a => In a alphabet) x ->
  exists raw, graph_computes (native_frame_writer alphabet y) x raw /\
              decode_binary_output raw = Some y.
Proof.
  intros alphabet y x Blank Supported.
  destruct (native_frame_writer_correct alphabet y x Blank Supported) as [pad Run].
  exists (encode_binary_output y ++ pad). split.
  - exact Run.
  - apply decode_binary_output_encode.
Qed.

(* Input binary digit 0 must be distinguished from the unallocated blank
   during a scan. This fixed transducer takes an explicit delimiter (2),
   rewrites data 0/1 to 1/2, then rewrites the delimiter to blank and stops.
   The trailing tape is not erased. *)
Definition native_delimited_retagger : graph_program :=
  GraphProgram 0
    [GraphRule 0 0 1 0 GoRight;
     GraphRule 1 0 1 1 GoRight;
     GraphRule 1 1 1 2 GoRight;
     GraphRule 1 2 2 0 GoRight].

Definition delimited_bits (bits : list bool) (rest : Input) : Input :=
  bits_to_nats bits ++ 2 :: rest.

Definition tape_front (state : nat) (left : list nat) (base : Z) (front : list nat) : snapshot :=
  Snapshot state left (hd 0 front) (tl front) base.

Lemma retagger_body_run : forall bits rest left base,
  Z.odd base = true ->
  exists t,
    native_run native_delimited_retagger
      (tape_front 1 left base (delimited_bits bits rest)) (S (length bits)) = Some t /\
    valid_tm_config t /\
    tape_output t = rev left ++ map code_symbol bits ++ 0 :: hd 0 rest :: tl rest.
Proof.
  induction bits as [|b bits IH]; intros rest left base Valid.
  - exists (tape_front 2 (0 :: left) (base + 2) rest).
    split; [rewrite native_run_lookup; reflexivity|].
    split.
    + unfold valid_tm_config, tape_front. simpl. now apply Z_odd_step_right.
    + unfold tape_output, tape_front. cbn [snap_left snap_head snap_right map rev app].
      now rewrite <- app_assoc.
  - assert (Vnext : Z.odd (base + 2) = true) by now apply Z_odd_step_right.
    destruct (IH rest (code_symbol b :: left) (base + 2)%Z Vnext) as [t [Run [Vt Out]]].
    exists t. split.
    + change (native_run native_delimited_retagger
        (tape_front 1 left base (delimited_bits (b :: bits) rest))
        (S (S (length bits))) = Some t).
      rewrite native_run_lookup. destruct b; exact Run.
    + split; [exact Vt|]. rewrite Out. cbn [map rev].
      now rewrite <- app_assoc.
Qed.

Theorem native_delimited_retagger_correct : forall bits rest,
  graph_computes native_delimited_retagger (delimited_bits bits rest)
    (0 :: map code_symbol bits ++ 0 :: hd 0 rest :: tl rest).
Proof.
  intros bits rest.
  destruct (retagger_body_run bits rest [0] 3%Z eq_refl) as [t [Run [Vt Out]]].
  assert (Initial : native_run native_delimited_retagger
      (native_initial native_delimited_retagger (delimited_bits bits rest))
      (S (S (length bits))) = Some t).
  { rewrite native_run_lookup. destruct bits as [|[] bits]; exact Run. }
  destruct (native_run_sound _ _ _ _ (native_initial_valid _ _) Initial)
    as [Steps Stop].
  exists (encode_config t). split; [exact Steps|].
  split; [exact Stop|]. rewrite decode_output_encode by exact Vt.
  now rewrite Out.
Qed.

Theorem native_graph_output_unique : forall p x first second,
  graph_computes p x first -> graph_computes p x second -> first = second.
Proof.
  intros p x first second [g [Sg [Hg A]]] [h [Sh [Hh B]]].
  destruct (native_run_complete p _ _ Sg Hg (native_initial p x)
    eq_refl (native_initial_valid p x)) as [i [t [R ->]]].
  destruct (native_run_complete p _ _ Sh Hh (native_initial p x)
    eq_refl (native_initial_valid p x)) as [j [u [T ->]]].
  assert (t = u) by exact (native_run_unique p _ _ _ _ _ R T).
  subst u. congruence.
Qed.

Definition delimited_binary_query (p : graph_program) (x tail : Input) : Input :=
  encode_binary_input p x ++ 2 :: tail.

Lemma delimited_binary_query_as_bits : forall p x tail,
  delimited_binary_query p x tail =
  delimited_bits (nats_to_bits (encode_binary_input p x)) tail.
Proof.
  intros. unfold delimited_binary_query, delimited_bits, encode_binary_input.
  now rewrite nats_to_bits_bits_to_nats.
Qed.

Fixpoint read_tagged_until_blank (raw : Output) : option Input :=
  match raw with
  | 0 :: _ => Some []
  | 1 :: tail => option_map (cons 0) (read_tagged_until_blank tail)
  | 2 :: tail => option_map (cons 1) (read_tagged_until_blank tail)
  | _ => None
  end.

Lemma read_tagged_roundtrip : forall bits rest,
  read_tagged_until_blank (map code_symbol bits ++ 0 :: rest) =
  Some (bits_to_nats bits).
Proof.
  induction bits as [|b bits IH]; intro rest; [reflexivity|].
  destruct b; cbn [map code_symbol bits_to_nats bit_to_nat app read_tagged_until_blank].
  all: now rewrite IH.
Qed.

Definition decode_tagged_query (raw : Output) : option (graph_program * Input) :=
  match raw with
  | 0 :: payload =>
      match read_tagged_until_blank payload with
      | Some bits =>
          match strict_read_binary_query bits with
          | Some (query, []) => Some query
          | _ => None
          end
      | None => None
      end
  | _ => None
  end.

Theorem native_retagger_preserves_binary_query : forall p x rest raw,
  graph_computes native_delimited_retagger (delimited_binary_query p x rest) raw ->
  decode_tagged_query raw = Some (p,x).
Proof.
  intros p x rest raw Run.
  rewrite delimited_binary_query_as_bits in Run.
  set (bits := nats_to_bits (encode_binary_input p x)) in *.
  pose proof (native_graph_output_unique _ _ _ _ Run
    (native_delimited_retagger_correct bits rest)) as E. subst raw.
  unfold decode_tagged_query. rewrite read_tagged_roundtrip.
  unfold bits. unfold encode_binary_input at 1.
  rewrite nats_to_bits_bits_to_nats.
  fold (encode_binary_input p x).
  now rewrite strict_read_binary_query_encode.
Qed.

Example native_retagger_tag_trace :
  option_map tape_output
    (native_run native_delimited_retagger
      (native_initial native_delimited_retagger [0;1;0;2;7]) 5)
  = Some [0;1;2;1;0;7].
Proof. reflexivity. Qed.

Example framed_writer_on_existing_tape :
  option_map tape_output
    (native_run (native_frame_writer [0;1] [2])
      (native_initial (native_frame_writer [0;1] [2]) [1;0;1;0;1;1]) 5)
  = Some [1;0;1;1;0;1;1].
Proof. reflexivity. Qed.

Theorem native_frame_writer_strict : forall alphabet y x,
  In 0 alphabet -> Forall (fun a => In a alphabet) x ->
  (exists raw, graph_computes (native_frame_writer alphabet y) x raw) /\
  (forall raw, graph_computes (native_frame_writer alphabet y) x raw ->
       strict_decode_binary_output raw = Some y).
Proof.
  intros alphabet y x Blank Supported.
  destruct (native_frame_writer_correct alphabet y x Blank Supported) as [pad Writes].
  split; [now exists (encode_binary_output y ++ pad)|].
  intros raw Run. pose proof (native_graph_output_unique _ _ _ _ Run Writes) as E.
  apply strict_decode_binary_output_exact. now exists pad.
Qed.

Lemma retagger_plain_body_does_not_stop : forall fuel bits left base,
  native_run native_delimited_retagger
    (tape_front 1 left base (bits_to_nats bits)) fuel = None.
Proof.
  induction fuel as [|k IH]; intros [|b rest] left base;
    rewrite native_run_lookup.
  - reflexivity.
  - destruct b; reflexivity.
  - exact (IH [] (1 :: left) (base + 2)%Z).
  - destruct b.
    + exact (IH rest (2 :: left) (base + 2)%Z).
    + exact (IH rest (1 :: left) (base + 2)%Z).
Qed.

Theorem native_retagger_requires_delimiter : forall bits,
  ~ graph_halts_on native_delimited_retagger (bits_to_nats bits).
Proof.
  intros bits [fuel [t Run]]%native_halts_iff_graph.
  rewrite native_run_lookup in Run.
  destruct fuel as [|k].
  - discriminate.
  - change (native_run native_delimited_retagger
      (tape_front 1 [0] 3%Z (bits_to_nats bits)) k = Some t) in Run.
    now rewrite retagger_plain_body_does_not_stop in Run.
Qed.

Corollary native_frame_writer_on_binary_query : forall p x y,
  let program := native_frame_writer [0;1] y in
  let input := encode_binary_input p x in
  (exists raw, graph_computes program input raw) /\
  (forall raw, graph_computes program input raw ->
     strict_decode_binary_output raw = Some y).
Proof.
  intros p x y. apply native_frame_writer_strict.
  - now left.
  - unfold encode_binary_input, bits_to_nats. apply Forall_map, Forall_forall.
    intros [|] _; simpl; auto.
Qed.

Example framed_writer_empty_result :
  option_map tape_output
    (native_run (native_frame_writer [0;1] [])
      (native_initial (native_frame_writer [0;1] []) []) 1) =
  Some [0;0].
Proof. reflexivity. Qed.
