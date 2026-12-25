(* The publisher leaves its head on the second physical cell. The loader
   inserts the logical leading blank and guards, retags the raw 0/1 cells
   up to the seal, then enters the decider without exposing compiler scratch. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation GraphCompleteness GraphDecider
  BinaryUniversal FiniteAlphabet ProgramEncoding GraphFacts UniversalInterpreterPair NativeLengthParser NativeClosedSpecialization NativeResultLink
  NativeWitnessWindow NativeCompilerStageLink NativeObservationSeal
  NativeLiteralPrefix NativeCodeInputCount.
Import ListNotations.
Unset Implicit Arguments.
Local Open Scope nat_scope.

Definition sealed_loader := GraphProgram 0 [
  GraphRule 0 0 1 0 GoLeft; GraphRule 0 1 1 1 GoLeft; GraphRule 0 2 1 2 GoLeft;
  GraphRule 1 0 2 0 GoLeft; GraphRule 1 1 2 1 GoLeft;
  GraphRule 2 0 3 3 GoLeft;
  GraphRule 3 0 4 1 GoRight;
  GraphRule 4 3 5 3 GoRight;
  GraphRule 5 0 5 3 GoRight; GraphRule 5 1 5 4 GoRight; GraphRule 5 2 6 2 GoLeft;
  GraphRule 6 3 6 3 GoLeft; GraphRule 6 4 6 4 GoLeft; GraphRule 6 1 7 1 GoRight
].

Local Ltac loader_step := eapply cursor_more; [reflexivity|].
Local Ltac loader_hop mid := eapply cursor_steps_trans with (b:=mid).

Definition binary_cells (xs : Input) := Forall (fun a => a <= 1) xs.

Lemma sealed_loader_scan : forall raw pre scratch,
  binary_cells raw ->
  cursor_steps sealed_loader (Cursor 5 pre (sealed_tape raw scratch))
    (Cursor 5 (rev (map window_cell raw)++pre) (2::scratch)).
Proof.
  intros raw. induction raw as [|a raw IH]; intros pre scratch Bits; [constructor|].
  inversion Bits as [|? ? A B]; subst. unfold sealed_tape in *. cbn [map rev app].
  rewrite <- app_assoc. specialize (IH (window_cell a::pre) scratch B).
  assert (Cases : a=0 \/ a=1) by lia.
  destruct Cases as [->| ->]; loader_step; exact IH.
Qed.

Lemma sealed_loader_rewind : forall scanned suffix,
  Forall (fun a => 3 <= a <= 4) scanned ->
  let l := scanned ++ [1] in
  cursor_steps sealed_loader (Cursor 6 (tl l) (hd 0 l::suffix))
    (Cursor 7 [1] (rev scanned++suffix)).
Proof.
  intros scanned. induction scanned as [|a scanned IH]; intros suffix B; cbn zeta.
  - cbn [app tl hd rev]. loader_step. constructor.
  - inversion B as [|? ? A F]; subst. cbn [rev app tl hd].
    rewrite <- app_assoc. cbn [app].
    specialize (IH (a::suffix) F).
    assert (Cases : a=3 \/ a=4) by lia.
    destruct Cases as [->| ->]; loader_step; exact IH.
Qed.

Lemma map_binary_cells_window : forall xs,
  binary_cells xs -> Forall (fun a => 3 <= a <= 4) (map window_cell xs).
Proof. intros xs B. induction B; simpl; constructor; [unfold window_cell;lia|exact IHB]. Qed.

Theorem sealed_loader_installs_exact_input : forall first rest raw scratch,
  binary_cells raw ->
  rest<>[] -> first::rest=sealed_tape raw scratch -> raw<>[] ->
  cursor_steps sealed_loader (Cursor 0 [first] rest)
    (Cursor 7 [1] (window_cell 0::map window_cell raw++2::scratch)).
Proof.
  intros first rest [|a raw] scratch B NE E N;[contradiction|].
  inversion E; subst first rest. inversion B as [|? ? A F]; subst.
  assert (Boot : cursor_steps sealed_loader (Cursor 0 [a] (sealed_tape raw scratch))
    (Cursor 5 [3;1] (sealed_tape (a::raw) scratch))).
  { destruct raw as [|b raw].
    - assert (A' : a=0 \/ a=1) by lia. destruct A' as [->| ->]; cbn [sealed_tape app];
      do 5 loader_step; constructor.
    - inversion F as [|? ? B' F']; subst.
      assert (AB : (a=0 \/ a=1) /\ (b=0 \/ b=1)) by lia.
      destruct AB as [[->| ->] [->| ->]]; cbn [sealed_tape app];
      do 5 loader_step; constructor. }
  eapply cursor_steps_trans;[exact Boot|].
  eapply cursor_steps_trans;[now apply sealed_loader_scan|].
  eapply cursor_more with (d:=let l:=rev (map window_cell (a::raw))++[3;1] in
    Cursor 6 (tl l) (hd 0 l::2::scratch)).
  - reflexivity.
  - pose proof (sealed_loader_rewind (rev (map window_cell (a::raw))++[3]) (2::scratch)
      ltac:(apply Forall_app;split;[apply Forall_rev,map_binary_cells_window;exact B|
        constructor;[lia|constructor]])) as R.
    rewrite <- app_assoc in R. cbn [app] in R.
    rewrite rev_app_distr,rev_involutive in R. exact R.
Qed.

Definition sealed_window decider cap :=
  stage_link sealed_loader 7 [3] 1 (witness_window decider cap).

Lemma sealed_loader_exit_none : forall a, find_rule (graph_rules sealed_loader) 7 a = None.
Proof. reflexivity. Qed.

Theorem sealed_window_cursor_entry : forall decider cap first rest raw scratch,
  binary_cells raw -> rest<>[] -> first::rest=sealed_tape raw scratch -> raw<>[] ->
  cursor_steps (sealed_window decider cap) (Cursor 0 [first] rest)
    (offset_cursor (stage_offset sealed_loader 7)
      (Cursor (window_live (graph_start decider)) [1] (window_cell 0::map window_cell raw++2::scratch))).
Proof.
  intros. unfold sealed_window.
  eapply stage_link_executes_both.
  - now apply sealed_loader_installs_exact_input with (raw:=raw) (scratch:=scratch).
  - now left.
  - apply sealed_loader_exit_none.
  - constructor.
Qed.

Definition producer_cap p :=
  S (max 2 (fold_right Nat.max 0 (map rule_write_symbol (graph_rules p)))).

Lemma consumer_producer_writes_fit : forall p row,
  In row (graph_rules p) -> rule_write_symbol row < producer_cap p.
Proof.
  intros p row I. unfold producer_cap.
  assert (B : rule_write_symbol row <= fold_right Nat.max 0
    (map rule_write_symbol (graph_rules p))) by (apply graph_max_contains;now apply in_map).
  lia.
Qed.

Lemma cursor_run_keeps_bounded_cells : forall p cap c d,
  0 < cap ->
  (forall row, In row (graph_rules p) -> rule_write_symbol row < cap) ->
  cursor_steps p c d ->
  Forall (fun a => a < cap) (cur_left c) -> Forall (fun a => a < cap) (cur_front c) ->
  Forall (fun a => a < cap) (cur_left d) /\ Forall (fun a => a < cap) (cur_front d).
Proof.
  intros p cap c d Pos Writes T. induction T as [c|c m d Step T IH];
    intros L F;[now split|].
  unfold cursor_step in Step.
  destruct (find_rule (graph_rules p) (cur_state c) (hd 0 (cur_front c))) as [r|] eqn:R;
    [|discriminate].
  pose proof R as E. apply lookup_rule_found in E as [I _].
  pose proof (Writes r I) as W. injection Step as <-.
  apply IH. all: destruct (rule_direction r); cbn [cur_left cur_front];
    auto using Forall_cons,window_fit_head,window_fit_tail.
Qed.

Definition specialization_query p bits :=
  encode_binary_input (literal_prefix_program p (1::NativeWitnessEntry.witness_wire (rev bits))) [].

Lemma specialization_query_binary : forall p bits, binary_cells (specialization_query p bits).
Proof.
  intros. unfold specialization_query,encode_binary_input,bits_to_nats.
  apply Forall_map,Forall_forall. intros [] _;cbn;lia.
Qed.

Lemma specialization_query_starts_one : forall p bits,
  exists tail, specialization_query p bits = 1::tail.
Proof.
  intros. unfold specialization_query,encode_binary_input.
  destruct (encode_program (literal_prefix_program p (1::NativeWitnessEntry.witness_wire (rev bits))))
    as [|a xs] eqn:E.
  - unfold encode_program in E. discriminate.
  - eexists. reflexivity.
Qed.

Definition specialization_runner p decider :=
  let gen := native_binary_specializer p in
  stage_link gen (specializer_publish_exit p) [0;1;2] 1
    (sealed_window decider (producer_cap gen)).

Definition specialization_decider_shift p :=
  stage_offset (native_binary_specializer p) (specializer_publish_exit p) +
  stage_offset sealed_loader 7.

Definition shifted_snapshot base s :=
  Snapshot (base + snap_state s) (snap_left s) (snap_head s) (snap_right s) (snap_base s).

Theorem specialization_runner_enters_exact_decider : forall p decider bits,
  let gen := native_binary_specializer p in
  exists scratch offset,
    window_scratch_fit (producer_cap gen) [] scratch /\
    Z.odd (1+offset)%Z = true /\
    graph_steps (specialization_runner p decider)
      (graph_initial (specialization_runner p decider) (NativeWitnessEntry.witness_wire bits))
      (encode_config (shifted_snapshot (specialization_decider_shift p)
        (window_image [] scratch offset (native_initial decider (specialization_query p bits))))).
Proof.
  intros p decider bits. cbn zeta. set (gen:=native_binary_specializer p).
  destruct (native_binary_specializer_cursor p bits) as (first & rest & scratch & Trace & Halt & NE & Out).
  fold gen in Trace,Halt. fold (specialization_query p bits) in Out.
  pose proof (specialization_query_binary p bits) as B.
  destruct (specialization_query_starts_one p bits) as [tail T].
  assert (U : specialization_query p bits <> []) by (rewrite T;discriminate).
  assert (First : first=1) by (rewrite T in Out;now inversion Out).
  subst first.
  assert (Head : In (hd 0 rest) [0;1;2]).
  { unfold sealed_tape in Out. rewrite T in Out. injection Out as Eq. rewrite Eq.
    destruct tail as [|a tail];[now right;right;left|].
    rewrite T in B. inversion B as [|? ? _ B'];subst. inversion B';subst.
    cbn [app hd]. assert (a=0 \/ a=1) by lia. destruct H as [->| ->];simpl;tauto. }
  assert (Fit : window_scratch_fit (producer_cap gen) [] scratch).
  { assert (Pos : 2 < producer_cap gen) by (unfold producer_cap;lia).
    assert (Inp : Forall (fun a => a < producer_cap gen) (0::NativeWitnessEntry.witness_wire bits)).
    { constructor;[lia|].
      eapply Forall_impl;[|apply NativeWitnessEntry.witness_wire_nonzero].
      intros a [->| ->];lia. }
    destruct (cursor_run_keeps_bounded_cells gen (producer_cap gen) _ _ ltac:(lia)
      (consumer_producer_writes_fit gen) Trace (Forall_nil _) Inp) as [_ F].
    cbn [cur_front] in F. unfold sealed_tape in Out. rewrite T in Out. injection Out as Eq.
    rewrite Eq in F. apply Forall_app in F as [_ F]. inversion F; subst.
    repeat split; auto using Forall_nil; lia. }
  pose proof (sealed_window_cursor_entry decider (producer_cap gen) 1 rest
    (specialization_query p bits) scratch B NE Out U) as Load.
  pose proof (stage_link_executes_nonempty gen (specializer_publish_exit p) [0;1;2] 1
    (sealed_window decider (producer_cap gen)) _ _ _ _ NE Head (Halt _) Trace Load) as Run.
  fold (specialization_runner p decider) in Run.
  destruct (cursor_steps_native _ _ _ 1%Z Run eq_refl) as (z & Odd & Path).
  exists scratch,(z-1)%Z. split;[exact Fit|]. replace (1+(z-1))%Z with z by lia. split;[exact Odd|].
  unfold shifted_snapshot,window_image,native_initial.
  cbn [snap_state snap_left snap_head snap_right snap_base map app].
  replace (1+(z-1))%Z with z by lia.
  unfold specialization_decider_shift. fold gen. rewrite <- Nat.add_assoc. exact Path.
Qed.

Lemma specialization_runner_lookup : forall p decider q a,
  find_rule (graph_rules (specialization_runner p decider))
    (specialization_decider_shift p + q) a =
  option_map (offset_rule (stage_offset (native_binary_specializer p) (specializer_publish_exit p)))
    (option_map (offset_rule (stage_offset sealed_loader 7))
      (find_rule (graph_rules (witness_window decider (producer_cap (native_binary_specializer p)))) q a)).
Proof.
  intros. unfold specialization_decider_shift. rewrite <- Nat.add_assoc.
  unfold specialization_runner,sealed_window. now rewrite !stage_next_lookup.
Qed.

Lemma specialization_runner_continues_in_decider : forall p decider n s,
  native_run (specialization_runner p decider) (shifted_snapshot (specialization_decider_shift p) s) n =
  option_map (shifted_snapshot (specialization_decider_shift p))
    (native_run (witness_window decider (producer_cap (native_binary_specializer p))) s n).
Proof.
  intros p d n. induction n as [|n IH]; intros s.
  all: rewrite !native_run_lookup;
    cbn [shifted_snapshot snap_state snap_head]; rewrite specialization_runner_lookup;
    destruct (find_rule (graph_rules (witness_window d (producer_cap (native_binary_specializer p))))
      (snap_state s) (snap_head s)) as [r|]; try reflexivity.
  cbn [option_map]. rewrite <- IH.
  destruct s as [q l a rs z], r as [rq ra rn rb rd].
  destruct rd, l, rs; cbn [rule_result shifted_snapshot offset_rule snap_state
    snap_left snap_head snap_right snap_base rule_direction rule_next_state rule_write_symbol];
    repeat rewrite Nat.add_assoc; reflexivity.
Qed.

Lemma graph_steps_after_prefix_to_stop : forall p start mid stop,
  graph_steps p start mid -> graph_steps p start stop ->
  graph_step p stop = None -> graph_steps p mid stop.
Proof.
  intros p start mid stop A. revert stop.
  induction A as [start|start step mid E A IH]; intros stop B H; [exact B|].
  inversion B as [start'|start' step' stop' E' B']; subst.
  - congruence.
  - assert (step=step') by congruence. subst. now apply IH.
Qed.

Local Lemma native_run_result_valid : forall p n s t,
  valid_tm_config s -> native_run p s n = Some t -> valid_tm_config t.
Proof.
  intros p n. induction n as [|n IH]; intros s t V R; rewrite native_run_lookup in R;
    destruct (find_rule (graph_rules p) (snap_state s) (snap_head s));
    try discriminate; try (now injection R as <-).
  eapply IH;[|exact R]. now apply rule_result_valid.
Qed.

Theorem specialization_runner_exact_execution : forall p decider bits,
  let start := native_initial (specialization_runner p decider)
    (NativeWitnessEntry.witness_wire bits) in
  let source := native_initial decider (specialization_query p bits) in
  let state q := specialization_decider_shift p + window_live q in
  (forall n t, native_run (specialization_runner p decider) start n = Some t ->
    exists k u, native_run decider source k = Some u /\
      snap_state t = state (snap_state u) /\ read_window_result t = Some (tape_output u)) /\
  (forall k u, native_run decider source k = Some u ->
    exists n t, native_run (specialization_runner p decider) start n = Some t /\
      snap_state t = state (snap_state u) /\ read_window_result t = Some (tape_output u)).
Proof.
  intros p d bits. cbn zeta. destruct (specialization_runner_enters_exact_decider p d bits) as (scratch & off & Fit & Odd & Entry).
  set (run := specialization_runner p d) in *.
  set (raw := specialization_query p bits) in *.
  set (initial := native_initial run (NativeWitnessEntry.witness_wire bits)).
  set (shift := specialization_decider_shift p) in *.
  set (start := window_image [] scratch off (native_initial d raw)) in *.
  set (entered := shifted_snapshot shift start) in *.
  assert (V : valid_tm_config entered) by exact Odd.
  assert (I : valid_tm_config initial) by apply native_initial_valid.
  change (graph_steps run (encode_config initial) (encode_config entered)) in Entry.
  split.
  - intros k final Full. fold run in Full; fold initial in Full.
    destruct (native_run_sound _ _ _ _ I Full) as [P Stop].
    pose proof (graph_steps_after_prefix_to_stop _ _ _ _ Entry P Stop) as R.
    destruct (native_run_complete _ _ _ R Stop entered eq_refl V) as (n & t & W & Eq).
    unfold entered,run in W. rewrite specialization_runner_continues_in_decider in W.
    destruct (native_run (witness_window d (producer_cap (native_binary_specializer p))) start n)
      as [u|] eqn:E;[|discriminate]. injection W as <-.
    unfold start in E.
    destruct (window_run_reflects_exact_output _ _ off n _ _ [] scratch Fit E)
      as (j & v & l' & r' & _ & _ & _ & Native & Shape).
    exists j,v. split;[exact Native|].
    assert (U : valid_tm_config u).
    { eapply native_run_result_valid;[|exact E]; exact Odd. }
    assert (F := native_run_result_valid _ _ _ _ I Full).
    assert (S : valid_tm_config (shifted_snapshot shift u)) by exact U.
    apply (f_equal decode_config) in Eq. rewrite !decode_encode in Eq by assumption.
    injection Eq as Eq. subst final. rewrite Shape. split;[reflexivity|].
    change (read_window_result (window_image l' r' off v) = Some (tape_output v)).
    apply window_result_is_exact_tape.
  - intros k result Native.
    destruct (window_run_preserves_exact_output _ _ off k _ _ [] scratch Fit Native)
      as (n & l' & r' & _ & _ & _ & Sim).
    set (final := shifted_snapshot shift (window_image l' r' off result)).
    assert (Run : native_run run entered n = Some final).
    { unfold entered,run. rewrite specialization_runner_continues_in_decider. unfold start. now rewrite Sim. }
    destruct (native_run_sound _ _ _ _ V Run) as [P Stop].
    pose proof (graph_steps_trans _ _ _ _ Entry P) as Both.
    destruct (native_run_complete _ _ _ Both Stop initial eq_refl I) as (j & t & Full & Eq).
    exists j,t. split;[exact Full|].
    assert (T := native_run_result_valid _ _ _ _ I Full).
    assert (F := native_run_result_valid _ _ _ _ V Run).
    apply (f_equal decode_config) in Eq. rewrite !decode_encode in Eq by assumption.
    injection Eq as Eq. subst t. split;[reflexivity|].
    change (read_window_result (window_image l' r' off result) = Some (tape_output result)).
    apply window_result_is_exact_tape.
Qed.

Corollary specialization_runner_exact_terminal_state : forall p decider bits q,
  (exists n t, native_run (specialization_runner p decider)
    (native_initial (specialization_runner p decider) (NativeWitnessEntry.witness_wire bits)) n = Some t /\
    snap_state t = specialization_decider_shift p + window_live q) <->
  (exists n t, native_run decider (native_initial decider (specialization_query p bits)) n = Some t /\
    snap_state t = q).
Proof.
  intros p d bits q. destruct (specialization_runner_exact_execution p d bits) as [F R].
  split.
  - intros (k & t & Run & Q). destruct (F k t Run) as (n & u & U & S & _).
    exists n,u. split;[exact U|unfold window_live in *;lia].
  - intros (k & t & Run & <-). destruct (R k t Run) as (n & u & U & S & _).
    exists n,u. exact (conj U S).
Qed.

Lemma specialization_label_exact : forall p accepting q,
  graph_state_label (map (fun a => specialization_decider_shift p + window_live a) accepting)
    (specialization_decider_shift p + window_live q) = graph_state_label accepting q.
Proof.
  intros p accepting q. unfold graph_state_label.
  induction accepting as [|a accepting IH]; [reflexivity|].
  cbn [map existsb]. rewrite IH.
  assert (B : (specialization_decider_shift p + window_live q =?
    specialization_decider_shift p + window_live a) = (q=?a)).
  { unfold window_live. destruct (q=?a) eqn:E.
    - apply Nat.eqb_eq in E. subst. now rewrite Nat.eqb_refl.
    - apply Nat.eqb_neq in E. apply Nat.eqb_neq. lia. }
  now rewrite B.
Qed.

Theorem specialization_preserves_graph_decidability :
  forall p (P : graph_program -> Prop),
  GraphDecider (fun m => encode_binary_input m []) P ->
  GraphDecider NativeWitnessEntry.witness_wire
    (fun bits => P (literal_prefix_program p (1::NativeWitnessEntry.witness_wire (rev bits)))).
Proof.
  intros p P (d & accept & D).
  exists (specialization_runner p d),
    (map (fun a => specialization_decider_shift p + window_live a) accept).
  intro bits.
  destruct (D (literal_prefix_program p (1::NativeWitnessEntry.witness_wire (rev bits))))
    as (n & s & Run & Label).
  destruct (specialization_runner_exact_execution p d bits) as [_ Forward].
  destruct (Forward n s Run) as (k & t & T & S & _).
  exists k,t. split;[exact T|]. now rewrite S,specialization_label_exact.
Qed.
