(* A fixed two-frame parser for the existing unary/binary wire grammar.
   Its tape starts on the graph's usual blank cell; no terminator is appended
   by the host. A frame of n cells supplies n unary values, not n data bits.
   The counter is marked in place (3 unspent / 5 spent), the count separator
   becomes 4, and the visited value digits become 6/7. These are INTERNAL tape
   symbols, not extra bytes in the input format. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation
  GraphCompleteness GraphDecider ProgramEncoding NativeBinaryIO StrictBinaryOutput StrictBinaryInput BinaryUniversal.
Import ListNotations.
Local Open Scope nat_scope.

Definition phase_state (second : bool) (q : nat) : nat :=
  if second then 20 + q else q.

Definition local_rules : list graph_rule :=
  [ GraphRule 1 1 1 3 GoRight; (* mark the unary frame counter *)
    GraphRule 1 0 2 4 GoLeft;
    GraphRule 2 5 2 5 GoLeft; (* skip spent counter cells *)
    GraphRule 2 3 3 5 GoRight;
    GraphRule 2 2 7 2 GoRight; (* the immediate preceding frame boundary *)
    GraphRule 2 4 7 4 GoRight;
    GraphRule 2 7 7 7 GoRight;
    GraphRule 3 5 3 5 GoRight; (* find the separator *)
    GraphRule 3 4 4 4 GoRight;
    GraphRule 4 6 4 6 GoRight; (* skip marked values and scan new value *)
    GraphRule 4 7 4 7 GoRight;
    GraphRule 4 1 4 6 GoRight;
    GraphRule 4 0 6 7 GoLeft;
    GraphRule 6 6 6 6 GoLeft;  (* return to the counter *)
    GraphRule 6 7 6 7 GoLeft;
    GraphRule 6 4 2 4 GoLeft;
    GraphRule 7 5 7 5 GoRight; (* counter exhausted: move to the boundary *)
    GraphRule 7 4 8 4 GoRight;
    GraphRule 8 6 8 6 GoRight;
    GraphRule 8 7 8 7 GoRight ].

Definition shift_rule (second : bool) (r : graph_rule) : graph_rule :=
  GraphRule (phase_state second (rule_state r)) (rule_symbol r)
    (phase_state second (rule_next_state r)) (rule_write_symbol r) (rule_direction r).

Definition native_length_parser : graph_program :=
  GraphProgram 0
    ([GraphRule 0 0 1 2 GoRight] ++
     local_rules ++
     [GraphRule 8 0 9 0 GoLeft; GraphRule 8 1 9 1 GoLeft;
      GraphRule 9 4 21 4 GoRight; GraphRule 9 7 21 7 GoRight] ++
     map (shift_rule true) local_rules).

Lemma parser_rule_lookup : forall phase r,
  In r local_rules ->
  find_rule (graph_rules native_length_parser)
    (phase_state phase (rule_state r)) (rule_symbol r) = Some (shift_rule phase r).
Proof.
  intros [] r H; cbn [local_rules In] in H;
    repeat (destruct H as [<-|H]; [reflexivity|]); contradiction.
Qed.

(* A proof-only cursor omits the arbitrary odd coordinate of the head.
   An empty front denotes a virtual blank under the head. Translating a
   cursor run back to native graph rewriting restores actual coordinates. *)
Record cursor := Cursor { cur_state : nat; cur_left : list nat; cur_front : list nat }.

Definition from_snapshot_cursor (s : snapshot) : cursor :=
  Cursor (snap_state s) (snap_left s) (snap_head s :: snap_right s).

Definition cursor_snapshot (c : cursor) (z : Z) : snapshot :=
  tape_front (cur_state c) (cur_left c) z (cur_front c).

Definition cursor_step (p : graph_program) (c : cursor) : option cursor :=
  match find_rule (graph_rules p) (cur_state c) (hd 0 (cur_front c)) with
  | None => None
  | Some r =>
      Some (match rule_direction r with
            | GoRight => Cursor (rule_next_state r)
                         (rule_write_symbol r :: cur_left c) (tl (cur_front c))
            | GoLeft => Cursor (rule_next_state r) (tl (cur_left c))
                         (hd 0 (cur_left c) :: rule_write_symbol r :: tl (cur_front c))
            end)
  end.

Inductive cursor_steps (p : graph_program) : cursor -> cursor -> Prop :=
| cursor_refl : forall c, cursor_steps p c c
| cursor_more : forall c d e, cursor_step p c = Some d ->
    cursor_steps p d e -> cursor_steps p c e.

Lemma cursor_steps_trans : forall p a b c,
  cursor_steps p a b -> cursor_steps p b c -> cursor_steps p a c.
Proof.
  intros p a b c Hab Hbc. induction Hab; [exact Hbc|].
  econstructor; eauto.
Qed.

Lemma cursor_steps_native : forall p a b z,
  cursor_steps p a b -> Z.odd z = true ->
  exists w, Z.odd w = true /\
    graph_steps p (encode_config (cursor_snapshot a z))
                  (encode_config (cursor_snapshot b w)).
Proof.
  intros p a b z H. revert z.
  induction H as [c|c d e First Tail IH]; intros z Odd.
  - exists z. split; [exact Odd|constructor].
  - assert (Valid : valid_tm_config (cursor_snapshot c z)) by exact Odd.
    assert (E : graph_step p (encode_config (cursor_snapshot c z)) =
      match find_rule (graph_rules p) (cur_state c) (hd 0 (cur_front c)) with
      | Some r => Some (encode_config (rule_result (cursor_snapshot c z) r))
      | None => None
      end).
    { apply graph_step_encode_rule_cases. exact Valid. }
    unfold cursor_step in First.
    destruct (find_rule (graph_rules p) (cur_state c) (hd 0 (cur_front c))) as [r|];
      [|discriminate].
    injection First as <-.
    destruct (rule_direction r) eqn:Dir.
    + pose proof (Z_odd_step_left z Odd) as Odd'.
      destruct (IH (z - 2)%Z Odd') as [w [V Run]].
      exists w. split; [exact V|].
      econstructor; [|exact Run].
      rewrite E. unfold cursor_snapshot, tape_front, rule_result. now rewrite Dir.
    + pose proof (Z_odd_step_right z Odd) as Odd'.
      destruct (IH (z + 2)%Z Odd') as [w [V Run]].
      exists w. split; [exact V|].
      econstructor; [|exact Run].
      rewrite E. unfold cursor_snapshot, tape_front, rule_result.
      rewrite Dir. simpl. now destruct (tl (cur_front c)).
Qed.

Definition CRight (phase : bool) (q : nat) (ls rs : list nat) :=
  Cursor (phase_state phase q) ls rs.

Definition CLeft (phase : bool) (q : nat) (ls rs : list nat) :=
  CRight phase q (tl ls) (hd 0 ls :: rs).

Definition stepR q read next write :=
  In (GraphRule q read next write GoRight) local_rules.
Definition stepL q read next write :=
  In (GraphRule q read next write GoLeft) local_rules.

Lemma parser_right : forall ph q a next b l rest,
  stepR q a next b ->
  cursor_steps native_length_parser (CRight ph q l (a :: rest))
    (CRight ph next (b :: l) rest).
Proof.
  intros ph q a next b l rest Rule.
  econstructor; [|constructor]. unfold cursor_step, CRight. cbn [cur_state cur_left cur_front hd tl].
  pose proof (parser_rule_lookup ph (GraphRule q a next b GoRight) Rule) as E.
  cbn [rule_state rule_symbol] in E. now rewrite E.
Qed.

Lemma parser_left : forall ph q a next b l rest,
  stepL q a next b ->
  cursor_steps native_length_parser (CLeft ph q (a :: l) rest)
    (CLeft ph next l (b :: rest)).
Proof.
  intros ph q a next b l rest Rule.
  econstructor; [|constructor]. unfold cursor_step, CLeft, CRight. cbn [cur_state cur_left cur_front hd tl].
  pose proof (parser_rule_lookup ph (GraphRule q a next b GoLeft) Rule) as E.
  cbn [rule_state rule_symbol] in E. now rewrite E.
Qed.

Lemma parser_sweep_R : forall ph q xs ys ls tail,
  Forall2 (fun a b => stepR q a q b) xs ys ->
  cursor_steps native_length_parser (CRight ph q ls (xs ++ tail))
    (CRight ph q (rev ys ++ ls) tail).
Proof.
  intros ph q xs ys ls tail H. revert ls tail.
  induction H as [|a b as_ bs Rule Walk IH]; intros ls tail; [constructor|].
  simpl. rewrite <- app_assoc. simpl.
  eapply cursor_steps_trans; [apply parser_right; exact Rule|apply IH].
Qed.

Lemma parser_sweep_L : forall ph q xs ys ls tail,
  Forall2 (fun a b => stepL q a q b) xs ys ->
  cursor_steps native_length_parser (CLeft ph q (xs ++ ls) tail)
    (CLeft ph q ls (rev ys ++ tail)).
Proof.
  intros ph q xs ys ls tail H. revert ls tail.
  induction H as [|a b as_ bs Rule Walk IH]; intros ls tail; [constructor|].
  simpl. rewrite <- app_assoc. simpl.
  eapply cursor_steps_trans; [apply parser_left; exact Rule|apply IH].
Qed.

Lemma repeat_moves : forall (R : nat -> nat -> Prop) n a b,
  R a b -> Forall2 R (repeat a n) (repeat b n).
Proof. intros R n a b H. induction n; simpl; now constructor. Qed.

Lemma keep_moves : forall (R : nat -> nat -> Prop) xs,
  Forall (fun a => R a a) xs -> Forall2 R xs xs.
Proof. intros R xs H. induction H; now constructor. Qed.

Definition marked (xs : list nat) : Prop := Forall (fun a => a = 6 \/ a = 7) xs.
Definition tagged_nat (n : nat) := repeat 6 n ++ [7].
Definition tagged_values (xs : list nat) := flat_map tagged_nat xs.
Definition tagged_frame (xs : list nat) :=
  repeat 5 (length xs) ++ 4 :: tagged_values xs.

Lemma tagged_payload_marked : forall xs, marked (tagged_values xs).
Proof.
  unfold marked, tagged_values, tagged_nat.
  intro xs. induction xs as [|x xs IH]; [constructor|].
  simpl. apply Forall_app. split; [|exact IH].
  apply Forall_app. split.
  - induction x; simpl; [constructor|constructor; [left; reflexivity|exact IHx]].
  - constructor; [right; reflexivity|constructor].
Qed.

#[local] Ltac edge := unfold stepR, stepL, local_rules; simpl; tauto.

Lemma sweep_marked_R : forall ph q past ls tail,
  q = 4 \/ q = 8 -> marked past ->
  cursor_steps native_length_parser (CRight ph q ls (past ++ tail))
    (CRight ph q (rev past ++ ls) tail).
Proof.
  intros ph q past ls tail Q H.
  apply parser_sweep_R, keep_moves.
  induction H as [|a rest Either H IH]; [constructor|].
  destruct Either as [-> | ->]; constructor; try exact IH;
    destruct Q as [-> | ->]; edge.
Qed.

Lemma sweep_marked_L : forall ph xs ls tail,
  marked xs ->
  cursor_steps native_length_parser (CLeft ph 6 (xs ++ ls) tail)
    (CLeft ph 6 ls (rev xs ++ tail)).
Proof.
  intros ph xs ls tail H. apply parser_sweep_L, keep_moves.
  induction H as [|a rest Either H IH]; [constructor|].
  destruct Either as [-> | ->]; constructor; try exact IH; edge.
Qed.

Definition anchor (a : nat) := a = 2 \/ a = 4 \/ a = 7.

Lemma anchor_advance : forall ph a ls tail,
  anchor a ->
  cursor_steps native_length_parser (CLeft ph 2 (a :: ls) tail)
    (CRight ph 7 (a :: ls) tail).
Proof.
  intros ph a ls tail [->|[-> | ->]]; apply parser_right; edge.
Qed.

Lemma parser_repeat_R : forall ph q n a b l tail,
  stepR q a q b ->
  cursor_steps native_length_parser (CRight ph q l (repeat a n ++ tail))
    (CRight ph q (repeat b n ++ l) tail).
Proof.
  intros. replace (repeat b n ++ l) with (rev (repeat b n) ++ l) by now rewrite rev_repeat.
  now apply parser_sweep_R, repeat_moves.
Qed.

Lemma parser_repeat_L : forall ph q n a b l tail,
  stepL q a q b ->
  cursor_steps native_length_parser (CLeft ph q (repeat a n ++ l) tail)
    (CLeft ph q l (repeat b n ++ tail)).
Proof.
  intros. replace (repeat b n ++ tail) with (rev (repeat b n) ++ tail) by now rewrite rev_repeat.
  now apply parser_sweep_L, repeat_moves.
Qed.

Lemma mark_and_rewind_value : forall ph past n left tail,
  marked past ->
  cursor_steps native_length_parser
    (CRight ph 4 (4 :: left) (past ++ wire_nat n ++ tail))
    (CLeft ph 2 left (4 :: (past ++ tagged_nat n) ++ tail)).
Proof.
  intros ph past n left tail Marked.
  eapply cursor_steps_trans with
    (b := CRight ph 4 (rev past ++ 4 :: left) (wire_nat n ++ tail)).
  { now apply sweep_marked_R; [left|]. }
  eapply cursor_steps_trans with
    (b := CRight ph 4 (repeat 6 n ++ rev past ++ 4 :: left) (0 :: tail)).
  { unfold wire_nat. rewrite <- app_assoc. apply parser_repeat_R. edge. }
  eapply cursor_steps_trans with
    (b := CLeft ph 6 (repeat 6 n ++ rev past ++ 4 :: left) (7 :: tail)).
  { apply parser_left. edge. }
  eapply cursor_steps_trans with
    (b := CLeft ph 6 (rev past ++ 4 :: left) (repeat 6 n ++ 7 :: tail)).
  { apply parser_repeat_L. edge. }
  eapply cursor_steps_trans with
    (b := CLeft ph 6 (4 :: left) (past ++ repeat 6 n ++ 7 :: tail)).
  { rewrite <- (rev_involutive past) at 2.
    apply sweep_marked_L. now apply Forall_rev. }
  replace ((past ++ tagged_nat n) ++ tail) with (past ++ repeat 6 n ++ 7 :: tail).
  - apply parser_left. edge.
  - unfold tagged_nat. repeat rewrite <- app_assoc. reflexivity.
Qed.

Lemma cross_marked_counter : forall ph done left tail,
  cursor_steps native_length_parser
    (CRight ph 3 left (repeat 5 done ++ 4 :: tail))
    (CRight ph 4 (4 :: repeat 5 done ++ left) tail).
Proof.
  intros.
  eapply cursor_steps_trans with
    (b := CRight ph 3 (repeat 5 done ++ left) (4 :: tail)).
  - apply parser_repeat_R. edge.
  - apply parser_right. edge.
Qed.

Lemma repeat_succ_right : forall (a n : nat),
  repeat a n ++ [a] = repeat a (S n).
Proof. intros a n. induction n; simpl; [reflexivity|now rewrite IHn]. Qed.

Lemma read_marked_values : forall ph pending done a outer past tail,
  anchor a -> marked past ->
  cursor_steps native_length_parser
    (CLeft ph 2 (repeat 5 done ++ repeat 3 (length pending) ++ a :: outer)
              (4 :: past ++ wire_nats pending ++ tail))
    (CRight ph 8 (rev (past ++ tagged_values pending) ++
                    4 :: repeat 5 (done + length pending) ++ a :: outer) tail).
Proof.
  intros ph pending. induction pending as [|n pending IH];
    intros done a outer past tail A P.
  - cbn [length repeat wire_nats tagged_values]. rewrite app_nil_r, Nat.add_0_r.
    eapply cursor_steps_trans with
      (b := CLeft ph 2 (a :: outer) (repeat 5 done ++ 4 :: past ++ tail)).
    { apply parser_repeat_L. edge. }
    eapply cursor_steps_trans with
      (b := CRight ph 7 (a :: outer) (repeat 5 done ++ 4 :: past ++ tail)).
    { now apply anchor_advance. }
    eapply cursor_steps_trans with
      (b := CRight ph 7 (repeat 5 done ++ a :: outer) (4 :: past ++ tail)).
    { apply parser_repeat_R. edge. }
    eapply cursor_steps_trans with
      (b := CRight ph 8 (4 :: repeat 5 done ++ a :: outer) (past ++ tail)).
    { apply parser_right. edge. }
    now apply sweep_marked_R; [right|].
  - cbn [length repeat wire_nats tagged_values].
    eapply cursor_steps_trans with
      (b := CLeft ph 2 (3 :: repeat 3 (length pending) ++ a :: outer)
        (repeat 5 done ++ 4 :: past ++ (wire_nat n ++ wire_nats pending) ++ tail)).
    { apply parser_repeat_L. edge. }
    eapply cursor_steps_trans with
      (b := CRight ph 3 (5 :: repeat 3 (length pending) ++ a :: outer)
        (repeat 5 done ++ 4 :: past ++ (wire_nat n ++ wire_nats pending) ++ tail)).
    { apply parser_right. edge. }
    eapply cursor_steps_trans with
      (b := CRight ph 4 (4 :: repeat 5 (S done) ++ repeat 3 (length pending) ++ a :: outer)
        (past ++ wire_nat n ++ wire_nats pending ++ tail)).
    { replace (repeat 5 (S done) ++ repeat 3 (length pending) ++ a :: outer)
        with (repeat 5 done ++ 5 :: repeat 3 (length pending) ++ a :: outer).
      - rewrite (app_assoc (wire_nat n) (wire_nats pending) tail). apply cross_marked_counter.
      - rewrite <- (repeat_succ_right 5 done), <- app_assoc. reflexivity. }
    eapply cursor_steps_trans with
      (b := CLeft ph 2 (repeat 5 (S done) ++ repeat 3 (length pending) ++ a :: outer)
        (4 :: (past ++ tagged_nat n) ++ wire_nats pending ++ tail)).
    { now apply mark_and_rewind_value. }
    replace (done + S (length pending)) with (S done + length pending) by lia.
    change (tagged_values (n :: pending)) with (tagged_nat n ++ tagged_values pending).
    rewrite (app_assoc past (tagged_nat n) (tagged_values pending)).
    apply IH; [exact A|].
    unfold marked in *. apply Forall_app. split; [exact P|].
    pose proof (tagged_payload_marked [n]) as Single.
    change (marked (tagged_nat n ++ [])) in Single. now rewrite app_nil_r in Single.
Qed.

Lemma parse_native_frame : forall ph values a outer tail,
  anchor a ->
  cursor_steps native_length_parser
    (CRight ph 1 (a :: outer) (encode_binary_output values ++ tail))
    (CRight ph 8 (rev (tagged_frame values) ++ a :: outer) tail).
Proof.
  intros ph values a outer tail A.
  rewrite <- wire_output_encode. unfold wire_nat.
  eapply cursor_steps_trans with
    (b := CRight ph 1 (repeat 3 (length values) ++ a :: outer)
           (0 :: wire_nats values ++ tail)).
  { repeat rewrite <- app_assoc. apply parser_repeat_R. edge. }
  eapply cursor_steps_trans with
    (b := CLeft ph 2 (repeat 3 (length values) ++ a :: outer)
                   (4 :: wire_nats values ++ tail)).
  { apply parser_left. edge. }
  unfold tagged_frame. rewrite rev_app_distr, rev_repeat. simpl.
  rewrite <- app_assoc. simpl.
  rewrite <- app_assoc. simpl.
  exact (read_marked_values ph values 0 a outer [] tail A (Forall_nil _)).
Qed.

Lemma parsed_frame_boundary : forall values,
  exists a older, (a = 4 \/ a = 7) /\ rev (tagged_frame values) = a :: older.
Proof.
  intro xs. induction xs using rev_ind.
  - exists 4, []. split; [now left|reflexivity].
  - assert (End : exists prefix, tagged_frame (xs ++ [x]) = prefix ++ [7]).
    { exists (repeat 5 (length (xs ++ [x])) ++ [4] ++ tagged_values xs ++ repeat 6 x).
      unfold tagged_frame, tagged_values, tagged_nat.
      rewrite flat_map_app. cbn [flat_map].
      repeat rewrite app_nil_r. repeat rewrite <- app_assoc. reflexivity. }
    destruct End as [prefix Eq]. exists 7, (rev prefix). split; [now right|].
    rewrite Eq, rev_app_distr. reflexivity.
Qed.

Lemma parser_enter_first : forall front,
  cursor_steps native_length_parser
    (Cursor 0 [] (0 :: front)) (CRight false 1 [2] front).
Proof. intro. econstructor; [reflexivity|constructor]. Qed.

Lemma parser_switch_frame : forall a older b rest,
  (a = 4 \/ a = 7) -> (b = 0 \/ b = 1) ->
  cursor_steps native_length_parser
    (CRight false 8 (a :: older) (b :: rest))
    (CRight true 1 (a :: older) (b :: rest)).
Proof.
  intros a older b rest A B.
  eapply cursor_more with (d:=Cursor 9 older (a :: b :: rest)).
  - destruct A as [-> | ->]; destruct B as [-> | ->]; reflexivity.
  - eapply cursor_more with (d:=CRight true 1 (a :: older) (b :: rest)).
    + destruct A as [-> | ->]; reflexivity.
    + constructor.
Qed.

Lemma frame_starts_with_bit : forall values tail,
  exists b rest, (b = 0 \/ b = 1) /\
    encode_binary_output values ++ tail = b :: rest.
Proof.
  intros [|a values] tail; rewrite <- wire_output_encode;
    unfold wire_nat; cbn [length repeat app wire_nats];
    eexists _, _; split; [now left | reflexivity | now right | reflexivity].
Qed.

Theorem native_length_parser_cursor : forall p x tail,
  cursor_steps native_length_parser
    (Cursor 0 [] (0 :: encode_binary_input p x ++ tail))
    (CRight true 8 (rev (tagged_frame x) ++ rev (tagged_frame (encode_program p)) ++ [2])
      tail).
Proof.
  intros p x tail.
  rewrite binary_query_is_two_frames, <- app_assoc.
  eapply cursor_steps_trans; [apply parser_enter_first|].
  eapply cursor_steps_trans.
  { apply parse_native_frame. now left. }
  destruct (parsed_frame_boundary (encode_program p)) as [a [older [A E]]].
  destruct (frame_starts_with_bit x tail) as [b [rest [B F]]].
  eapply cursor_steps_trans with
    (b := CRight true 1 (rev (tagged_frame (encode_program p)) ++ [2])
                          (encode_binary_output x ++ tail)).
  { rewrite E, F. now apply parser_switch_frame. }
  rewrite E.
  change ((a :: older) ++ [2]) with (a :: (older ++ [2])).
  apply parse_native_frame. unfold anchor. now right.
Qed.

Definition binary_tape (tail : Input) : Prop :=
  Forall (fun a => a = 0 \/ a = 1) tail.

Theorem native_length_parser_marks_query : forall p x tail,
  binary_tape tail ->
  graph_computes native_length_parser (encode_binary_input p x ++ tail)
    (2 :: tagged_frame (encode_program p) ++ tagged_frame x ++ hd 0 tail :: tl tail).
Proof.
  intros p x tail Binary.
  destruct (cursor_steps_native native_length_parser _ _ 1%Z
    (native_length_parser_cursor p x tail) eq_refl) as [z [Odd Steps]].
  set (finish := cursor_snapshot
    (CRight true 8 (rev (tagged_frame x) ++ rev (tagged_frame (encode_program p)) ++ [2]) tail) z)
    in *.
  exists (encode_config finish). split; [exact Steps|]. split.
  - rewrite graph_step_encode_rule_cases by exact Odd.
    unfold finish, cursor_snapshot, CRight, tape_front.
    cbn [snap_state snap_head].
    destruct tail as [|a rest]; [reflexivity|].
    inversion Binary as [|? ? Bit _]; subst. destruct Bit as [-> | ->]; reflexivity.
  - rewrite decode_output_encode by exact Odd.
    unfold finish, cursor_snapshot, CRight, tape_front, tape_output.
    cbn [snap_left snap_head snap_right cur_left cur_front]. repeat rewrite rev_app_distr.
    repeat rewrite rev_involutive. cbn [rev app].
    now repeat rewrite <- app_assoc.
Qed.

(* Reinterpret the tagged tape without reconstructing or dropping the
   suffix. This decoder is reference Coq code; the counter and scans above
   are already steps of the fixed native graph. *)
Definition unmark_bit (a : nat) : nat :=
  if (a =? 1) || (a =? 5) || (a =? 6) then 1 else 0.

Lemma unmark_tagged_values : forall values,
  map unmark_bit (tagged_values values) = wire_nats values.
Proof.
  intro values. induction values as [|n values IH]; [reflexivity|].
  change (map unmark_bit (tagged_nat n ++ tagged_values values) =
          wire_nat n ++ wire_nats values).
  rewrite map_app, IH. unfold tagged_nat, wire_nat.
  rewrite map_app, map_repeat. reflexivity.
Qed.

Lemma unmark_tagged_frame : forall values,
  map unmark_bit (tagged_frame values) = encode_binary_output values.
Proof.
  intros. unfold tagged_frame.
  rewrite map_app, map_repeat. cbn [map].
  rewrite unmark_tagged_values, <- wire_output_encode.
  unfold wire_nat. now rewrite <- app_assoc.
Qed.

Lemma unmark_binary_tape : forall tail,
  binary_tape tail -> map unmark_bit tail = tail.
Proof.
  intros tail H. induction H as [|a tail Bit H IH]; [reflexivity|].
  destruct Bit as [-> | ->]; cbn [map unmark_bit]; now rewrite IH.
Qed.

Definition observe_native_query (raw : Output) :
    option ((graph_program * Input) * Input) :=
  match raw with
  | 2 :: rest => strict_read_binary_query (map unmark_bit rest)
  | _ => None
  end.

Theorem native_length_parser_recovers_query : forall p x tail raw,
  binary_tape tail ->
  graph_computes native_length_parser (encode_binary_input p x ++ tail) raw ->
  observe_native_query raw = Some ((p,x), hd 0 tail :: tl tail).
Proof.
  intros p x tail raw Binary Run.
  pose proof (native_graph_output_unique _ _ _ _ Run
    (native_length_parser_marks_query p x tail Binary)) as E.
  subst raw. unfold observe_native_query.
  rewrite !map_app, !unmark_tagged_frame.
  assert (Padded : binary_tape (hd 0 tail :: tl tail)).
  { destruct tail; [constructor; [now left|constructor]|exact Binary]. }
  rewrite (unmark_binary_tape _ Padded), app_assoc, <- binary_query_is_two_frames.
  now apply strict_read_binary_query_exact.
Qed.

Theorem native_length_parser_consumed_cells : forall p x,
  length (rev (tagged_frame x) ++ rev (tagged_frame (encode_program p)) ++ [2]) =
  S (length (encode_binary_input p x)).
Proof.
  intros p x.
  rewrite binary_query_is_two_frames. repeat rewrite length_app.
  repeat rewrite length_rev. cbn [length].
  pose proof (f_equal (@length nat) (unmark_tagged_frame x)) as X.
  pose proof (f_equal (@length nat) (unmark_tagged_frame (encode_program p))) as P.
  rewrite length_map in X, P. lia.
Qed.

(* Allocation is not observable as a separate symbol. Even the last explicit
   zero of this query can be supplied by an implicit blank. This machine is
   an exact parser on the protocol domain, not a verifier of physical EOF. *)
Definition empty_native_parser_example := GraphProgram 0 [].

Example native_parser_implicit_blank_is_not_physical_eof :
  option_map (fun s => observe_native_query (tape_output s))
    (native_run native_length_parser
      (native_initial native_length_parser [1;1;0;0;0]) 100)
  = Some (Some ((empty_native_parser_example, []), [0])).
Proof. vm_compute. reflexivity. Qed.
