(* One fixed native formatter for runtime-produced unary value lists.
   It does not take y as a code-generation parameter. The producer-facing
   tape format is wire_nats y ++ [2], with no count header. The formatter
   discovers that count on the tape, grows the header to the left, restores
   the unary payload to bits, and leaves the suffix as padding. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation
  GraphCompleteness GraphDecider BinaryUniversal StrictBinaryOutput NativeBinaryIO NativeLengthParser.
Import ListNotations.
Local Open Scope nat_scope.

Definition result_rules : list graph_rule :=
  [ GraphRule 0 0 1 3 GoRight; (* producer-facing anchor *)
    GraphRule 1 6 1 6 GoRight; GraphRule 1 7 1 7 GoRight;
    GraphRule 1 1 1 6 GoRight; GraphRule 1 0 2 7 GoLeft;
    GraphRule 1 2 6 0 GoLeft; (* end of the producer stream *)
    GraphRule 2 6 2 6 GoLeft; GraphRule 2 7 2 7 GoLeft;
    GraphRule 2 3 3 3 GoLeft;
    GraphRule 3 1 3 1 GoLeft; GraphRule 3 0 4 1 GoRight;
    GraphRule 4 1 4 1 GoRight; GraphRule 4 3 1 3 GoRight;
    GraphRule 6 6 6 1 GoLeft; GraphRule 6 7 6 0 GoLeft;
    GraphRule 6 3 7 0 GoRight ].

Definition native_result_framer : graph_program := GraphProgram 0 result_rules.

Definition putR q a next b := In (GraphRule q a next b GoRight) result_rules.
Definition putL q a next b := In (GraphRule q a next b GoLeft) result_rules.

Lemma result_rule_lookup : forall r,
  In r result_rules ->
  find_rule (graph_rules native_result_framer) (rule_state r) (rule_symbol r) = Some r.
Proof.
  intros r H. cbn [result_rules In] in H.
  repeat (destruct H as [<-|H]; [reflexivity|]); contradiction.
Qed.

Definition FRight := CRight false.
Definition FLeft := CLeft false.

Lemma frame_right : forall q a next b l rest,
  putR q a next b ->
  cursor_steps native_result_framer
    (FRight q l (a :: rest)) (FRight next (b :: l) rest).
Proof.
  intros q a next b l rest H.
  pose proof (result_rule_lookup (GraphRule q a next b GoRight) H) as E.
  cbn [rule_state rule_symbol] in E.
  econstructor; [|constructor].
  unfold cursor_step, FRight, CRight.
  cbn [cur_state cur_left cur_front hd tl phase_state]. now rewrite E.
Qed.

Lemma frame_left : forall q a next b l rest,
  putL q a next b ->
  cursor_steps native_result_framer
    (FLeft q (a :: l) rest) (FLeft next l (b :: rest)).
Proof.
  intros q a next b l rest H.
  pose proof (result_rule_lookup (GraphRule q a next b GoLeft) H) as E.
  cbn [rule_state rule_symbol] in E.
  econstructor; [|constructor].
  unfold cursor_step, FLeft, CLeft, CRight.
  cbn [cur_state cur_left cur_front hd tl phase_state]. now rewrite E.
Qed.

Lemma frame_sweep_R : forall q xs ys ls tail,
  Forall2 (fun a b => putR q a q b) xs ys ->
  cursor_steps native_result_framer (FRight q ls (xs ++ tail))
    (FRight q (rev ys ++ ls) tail).
Proof.
  intros q xs ys ls tail H. revert ls tail.
  induction H as [|a b as_ bs Rule Walk IH]; intros ls tail; [constructor|].
  simpl. rewrite <- app_assoc. simpl.
  eapply cursor_steps_trans; [apply frame_right; exact Rule|apply IH].
Qed.

Lemma frame_sweep_L : forall q xs ys ls tail,
  Forall2 (fun a b => putL q a q b) xs ys ->
  cursor_steps native_result_framer (FLeft q (xs ++ ls) tail)
    (FLeft q ls (rev ys ++ tail)).
Proof.
  intros q xs ys ls tail H. revert ls tail.
  induction H as [|a b as_ bs Rule Walk IH]; intros ls tail; [constructor|].
  simpl. rewrite <- app_assoc. simpl.
  eapply cursor_steps_trans; [apply frame_left; exact Rule|apply IH].
Qed.

Lemma frame_repeat_R : forall q n a b l tail,
  putR q a q b ->
  cursor_steps native_result_framer (FRight q l (repeat a n ++ tail))
    (FRight q (repeat b n ++ l) tail).
Proof.
  intros. replace (repeat b n ++ l) with (rev (repeat b n) ++ l) by now rewrite rev_repeat.
  now apply frame_sweep_R, repeat_moves.
Qed.

Lemma frame_repeat_L : forall q n a b l tail,
  putL q a q b ->
  cursor_steps native_result_framer (FLeft q (repeat a n ++ l) tail)
    (FLeft q l (repeat b n ++ tail)).
Proof.
  intros. replace (repeat b n ++ tail) with (rev (repeat b n) ++ tail) by now rewrite rev_repeat.
  now apply frame_sweep_L, repeat_moves.
Qed.

#[local] Ltac transition := unfold putR, putL, result_rules; simpl; tauto.

Lemma skip_framed_payload : forall past l tail,
  marked past ->
  cursor_steps native_result_framer (FRight 1 l (past ++ tail))
    (FRight 1 (rev past ++ l) tail).
Proof.
  intros past l tail H. apply frame_sweep_R, keep_moves.
  induction H as [|a rest Bit H IH]; [constructor|].
  destruct Bit as [-> | ->]; constructor; try exact IH; transition.
Qed.

Lemma rewind_framed_payload : forall past l tail,
  marked past ->
  cursor_steps native_result_framer (FLeft 2 (rev past ++ l) tail)
    (FLeft 2 l (past ++ tail)).
Proof.
  intros past l tail H. rewrite <- (rev_involutive past) at 2.
  apply frame_sweep_L, keep_moves. apply Forall_rev in H.
  induction H as [|a rest Bit H IH]; [constructor|].
  destruct Bit as [-> | ->]; constructor; try exact IH; transition.
Qed.

Lemma restore_framed_payload : forall past l tail,
  marked past ->
  cursor_steps native_result_framer (FLeft 6 (rev past ++ l) tail)
    (FLeft 6 l (map unmark_bit past ++ tail)).
Proof.
  intros past l tail H. rewrite <- (rev_involutive (map unmark_bit past)) at 1.
  rewrite <- map_rev. apply frame_sweep_L. apply Forall_rev in H.
  induction H as [|a rest Bit H IH]; [constructor|].
  destruct Bit as [-> | ->]; constructor; try exact IH; transition.
Qed.

(* A zero encountered to the left of the unary counter is either an explicit
   blank or a cell allocated by the leftward move. The invariant below starts
   from the initial empty left tape; it does not claim arbitrary contents
   beyond the left end of the counter. *)
Lemma increment_framer_count : forall done past,
  cursor_steps native_result_framer
    (FLeft 2 (3 :: repeat 1 done) past)
    (FRight 1 (3 :: repeat 1 (S done)) past).
Proof.
  intros done past.
  eapply cursor_steps_trans with (b:=FLeft 3 (repeat 1 done) (3 :: past)).
  { apply frame_left. transition. }
  eapply cursor_steps_trans with (b:=FLeft 3 [] (repeat 1 done ++ 3 :: past)).
  { assert (Rule : putL 3 1 3 1) by transition.
    pose proof (frame_repeat_L 3 done 1 1 [] (3 :: past) Rule) as Walk.
    now rewrite app_nil_r in Walk. }
  eapply cursor_steps_trans with (b:=FRight 4 [1] (repeat 1 done ++ 3 :: past)).
  { apply frame_right. transition. }
  eapply cursor_steps_trans with (b:=FRight 4 (repeat 1 done ++ [1]) (3 :: past)).
  { apply frame_repeat_R. transition. }
  rewrite repeat_succ_right. apply frame_right. transition.
Qed.

Lemma frame_one_result : forall past done n tail,
  marked past ->
  cursor_steps native_result_framer
    (FRight 1 (3 :: repeat 1 done) (past ++ wire_nat n ++ tail))
    (FRight 1 (3 :: repeat 1 (S done)) ((past ++ tagged_nat n) ++ tail)).
Proof.
  intros past done n tail Marked.
  eapply cursor_steps_trans with
    (b := FRight 1 (rev past ++ 3 :: repeat 1 done) (wire_nat n ++ tail)).
  { now apply skip_framed_payload. }
  eapply cursor_steps_trans with
    (b := FRight 1 (repeat 6 n ++ rev past ++ 3 :: repeat 1 done) (0 :: tail)).
  { unfold wire_nat. rewrite <- app_assoc. apply frame_repeat_R. transition. }
  eapply cursor_steps_trans with
    (b := FLeft 2 (repeat 6 n ++ rev past ++ 3 :: repeat 1 done) (7 :: tail)).
  { apply frame_left. transition. }
  eapply cursor_steps_trans with
    (b := FLeft 2 (rev past ++ 3 :: repeat 1 done) (repeat 6 n ++ 7 :: tail)).
  { apply frame_repeat_L. transition. }
  eapply cursor_steps_trans with
    (b := FLeft 2 (3 :: repeat 1 done) (past ++ repeat 6 n ++ 7 :: tail)).
  { now apply rewind_framed_payload. }
  replace ((past ++ tagged_nat n) ++ tail) with (past ++ repeat 6 n ++ 7 :: tail)
    by (unfold tagged_nat; repeat rewrite <- app_assoc; reflexivity).
  apply increment_framer_count.
Qed.

Lemma frame_runtime_values : forall values past done tail,
  marked past ->
  cursor_steps native_result_framer
    (FRight 1 (3 :: repeat 1 done) (past ++ wire_nats values ++ 2 :: tail))
    (FRight 7 (0 :: repeat 1 (done + length values))
      (map unmark_bit (past ++ tagged_values values) ++ 0 :: tail)).
Proof.
  induction values as [|n values IH]; intros past done tail Marked.
  - cbn [length wire_nats tagged_values]. rewrite app_nil_r, Nat.add_0_r.
    eapply cursor_steps_trans with
      (b := FRight 1 (rev past ++ 3 :: repeat 1 done) (2 :: tail)).
    { now apply skip_framed_payload. }
    eapply cursor_steps_trans with
      (b := FLeft 6 (rev past ++ 3 :: repeat 1 done) (0 :: tail)).
    { apply frame_left. transition. }
    eapply cursor_steps_trans with
      (b := FLeft 6 (3 :: repeat 1 done) (map unmark_bit past ++ 0 :: tail)).
    { now apply restore_framed_payload. }
    apply frame_right. transition.
  - change (wire_nats (n :: values)) with (wire_nat n ++ wire_nats values).
    rewrite <- (app_assoc (wire_nat n) (wire_nats values) (2::tail)).
    eapply cursor_steps_trans; [apply frame_one_result; exact Marked|].
    cbn [length]. replace (done + S (length values)) with (S done + length values) by lia.
    change (tagged_values (n::values)) with (tagged_nat n ++ tagged_values values).
    rewrite (app_assoc past (tagged_nat n) (tagged_values values)).
    apply IH. unfold marked in *. apply Forall_app. split; [exact Marked|].
    pose proof (tagged_payload_marked [n]) as H.
    change (marked (tagged_nat n ++ [])) in H. now rewrite app_nil_r in H.
Qed.

Definition runtime_result_tape (values : Output) (tail : Input) : Input :=
  wire_nats values ++ 2 :: tail.

Theorem native_result_framer_cursor : forall y tail,
  cursor_steps native_result_framer
    (FRight 0 [] (0 :: runtime_result_tape y tail))
    (FRight 7 (0 :: repeat 1 (length y)) (wire_nats y ++ 0 :: tail)).
Proof.
  intros y tail.
  eapply cursor_steps_trans with
    (b := FRight 1 [3] (runtime_result_tape y tail)).
  - apply frame_right. transition.
  - pose proof (frame_runtime_values y [] 0 tail (Forall_nil _)) as H.
    cbn [length repeat Nat.add app] in H. now rewrite unmark_tagged_values in H.
Qed.

Theorem native_result_framer_correct : forall y tail,
  graph_computes native_result_framer (runtime_result_tape y tail)
                 (encode_binary_output y ++ 0 :: tail).
Proof.
  intros y tail.
  destruct (cursor_steps_native _ _ _ 1%Z
    (native_result_framer_cursor y tail) eq_refl) as [z [Odd Steps]].
  set (finish := cursor_snapshot
    (FRight 7 (0 :: repeat 1 (length y)) (wire_nats y ++ 0 :: tail)) z) in *.
  exists (encode_config finish). split; [exact Steps|]. split.
  - rewrite graph_step_encode_rule_cases by exact Odd.
    cbn [finish cursor_snapshot FRight CRight phase_state tape_front cur_state snap_state].
    unfold native_result_framer, result_rules. reflexivity.
  - rewrite decode_output_encode by exact Odd.
    unfold finish, cursor_snapshot, FRight, CRight, tape_front, tape_output.
    cbn [cur_left cur_front snap_left snap_head snap_right rev].
    rewrite rev_repeat. rewrite <- wire_output_encode. unfold wire_nat.
    assert (N : hd 0 (wire_nats y ++ 0::tail) :: tl (wire_nats y ++ 0::tail) =
                 wire_nats y ++ 0::tail).
    { destruct (wire_nats y); reflexivity. }
    rewrite N. now repeat rewrite <- app_assoc.
Qed.

Theorem native_result_framer_exact : forall y tail raw,
  graph_computes native_result_framer (runtime_result_tape y tail) raw <->
  raw = encode_binary_output y ++ 0 :: tail.
Proof.
  intros y tail raw. split.
  - intro H. eapply native_graph_output_unique; [exact H|apply native_result_framer_correct].
  - intros ->. apply native_result_framer_correct.
Qed.

Corollary native_result_framer_decodes : forall y tail raw,
  graph_computes native_result_framer (runtime_result_tape y tail) raw ->
  strict_decode_binary_output raw = Some y.
Proof.
  intros y tail raw H. apply native_result_framer_exact in H as ->.
  apply strict_decode_binary_output_exact. now exists (0::tail).
Qed.

Example native_framer_counts_values_not_digits :
  option_map tape_output
    (native_run native_result_framer
       (native_initial native_result_framer (runtime_result_tape [2;0;1] [9])) 250)
  = Some (encode_binary_output [2;0;1] ++ [0;9]).
Proof. vm_compute. reflexivity. Qed.
