(* The standard binary program frame stores an outer unary field of size
   2+5*n for n rules. This fixed machine produces that field from a
   runtime unary rule count; every input tally emits five output strokes.
   The tally is restored so a later header stage can reuse it. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation GraphDecider
  NativeLengthParser NativeRoundAssembler NativeTapeAssembly NativeTaggedCopy
  NativeUnaryCompare NativeProgramRowEmitter NativePublicOutput StrictBinaryOutput.
Import ListNotations.
Unset Implicit Arguments.
Local Open Scope nat_scope.

Definition length_header_machine :=
  GraphProgram 0
    ([GraphRule 0 6 1 10 GoRight;
      GraphRule 0 8 10 8 GoLeft;
      GraphRule 8 10 0 10 GoRight;
      GraphRule 10 10 10 6 GoLeft;
      GraphRule 10 9 11 9 GoRight;
      GraphRule 11 0 13 7 GoLeft;
      GraphRule 13 9 14 9 GoRight]
     ++ copy_walk 1 GoRight row_rail
     ++ row_write_literal 1 8 [6;6;6;6;6]
     ++ copy_walk 8 GoLeft row_rail
     ++ copy_walk 11 GoRight row_rail
     ++ copy_walk 13 GoLeft row_rail).
Definition len_run := cursor_steps length_header_machine.
Definition len_L := tL length_header_machine.
Definition len_R := tR length_header_machine.

Ltac len_ok := vm_compute;reflexivity.
Ltac len_rr := apply (t_right length_header_machine);len_ok.
Ltac len_hop m t := eapply cursor_steps_trans with (b:=m);[t|].
Ltac len_nf := repeat (rewrite rev_app_distr || rewrite rev_involutive || rewrite <-app_assoc || cbn [app rev]).
Ltac len_nf_in H := repeat (rewrite rev_app_distr in H || rewrite rev_involutive in H ||
  rewrite <-app_assoc in H || cbn [app rev] in H).
Ltac len_case H := unfold row_cross,row_rail in H;cbn in H;
  repeat (destruct H as [<-|H];[len_ok|]);contradiction.

Lemma length_one_tally : forall rail older,
  row_rail_ok rail ->
  len_run (Cursor 0 older (6::rail))
    (Cursor 0 (10::older) (rail++[6;6;6;6;6])).
Proof.
  intros rail older R.
  len_hop (Cursor 1 (10::older) rail) len_rr.
  len_hop (Cursor 1 (rev rail++10::older) []) ltac:(
    replace rail with (rail++[]) at 1 by apply app_nil_r;
    apply (t_seek_same length_header_machine);
    eapply Forall_impl;[|exact R]; intros a A;len_case A).
  len_hop (L 8 ([6;6;6;6]++rev rail++10::older) [6]) ltac:(
    apply (t_append_literals length_header_machine 1 8 [6;6;6;6] 6 (rev rail++10::older));
    [intro E;apply app_eq_nil in E as [_ E];discriminate|];
    eapply t_literal_cons with (k:=2);[len_ok|];
    eapply t_literal_cons with (k:=3);[len_ok|];
    eapply t_literal_cons with (k:=4);[len_ok|];
    eapply t_literal_cons with (k:=5);[len_ok|]; apply t_literal_last;len_ok).
  len_hop (L 8 (10::older) (rail++[6;6;6;6;6])) ltac:(
    replace ([6;6;6;6]++rev rail) with (rev (rail++[6;6;6;6]))
     by (rewrite rev_app_distr;reflexivity);
    pose proof (t_rewind_same length_header_machine 8 (rail++[6;6;6;6])
      (10::older) [6] ltac:(discriminate)
      ltac:(apply Forall_app;split;
        [eapply Forall_impl;[|exact R];intros a A;len_case A|repeat constructor;len_ok])) as T;
    len_nf_in T;exact T).
  unfold L,C. cbn [hd tl]. len_rr.
Qed.

Lemma length_tallies_count : forall n gap prior older,
  row_rail_ok gap -> row_rail_ok prior ->
  len_run (Cursor 0 older (unary_field n++gap++prior))
    (Cursor 0 (repeat 10 n++older) (gap++prior++unary_field (5*n))).
Proof.
  induction n as [|n IH]; intros gap prior older G P.
  - cbn [unary_field repeat]. rewrite Nat.mul_0_r,app_nil_r. constructor.
  - cbn [unary_field repeat app].
    len_hop (Cursor 0 (10::older) ((unary_field n++gap++prior)++[6;6;6;6;6])) ltac:(
      apply length_one_tally;apply Forall_app;split;[apply row_field_ok|apply Forall_app;now split]).
    pose proof (IH gap (prior++[6;6;6;6;6]) (10::older) G
      ltac:(apply Forall_app;split;[exact P|exact (row_field_ok 5)])) as Step.
    len_nf_in Step. len_nf.
    rewrite repeat_push in Step. cbn [repeat app] in Step.
    replace (5 * S n) with (5+5*n) by lia. unfold unary_field at 2. rewrite repeat_app.
    len_nf. exact Step.
Qed.

Theorem native_length_appends_outer_header : forall n old,
  row_rail_ok old ->
  len_run (Cursor 0 [9] (unary_field n++8::old++[6;6]))
    (Cursor 14 [9] (unary_field n++8::old++tagged_nat (2+5*n))).
Proof.
  intros n old Old.
  pose proof (length_tallies_count n [8] (old++[6;6]) [9]
    ltac:(constructor;[unfold row_cross,row_rail;simpl;tauto|constructor])
    ltac:(apply Forall_app;split;[exact Old|exact (row_field_ok 2)])) as T.
  cbn [app] in T. len_nf_in T. eapply cursor_steps_trans; [exact T|].
  set (after := old++[6;6]++unary_field (5*n)).
  len_hop (L 10 (repeat 10 n++[9]) (8::after)) ltac:(
    change (len_run (L 0 (8::repeat 10 n++[9]) after)
      (L 10 (repeat 10 n++[9]) (8::after)));
    apply (t_left length_header_machine);[intro E;apply app_eq_nil in E as [_ E];discriminate|len_ok]).
  assert (Restore : forall k, Forall2 (fun a b => len_L 10 a 10 b) (repeat 10 k) (unary_field k)).
  { induction k;cbn [repeat unary_field];constructor;auto. len_ok. }
  len_hop (L 10 [9] (unary_field n++8::after)) ltac:(
    pose proof (t_left_walk length_header_machine 10 (repeat 10 n) (unary_field n) [9]
      (8::after) ltac:(discriminate) (Restore n)) as W;
    unfold unary_field in W;rewrite rev_repeat in W;exact W).
  len_hop (Cursor 11 [9] (unary_field n++8::after)) ltac:(unfold L,C;cbn [hd tl];len_rr).
  assert (Safe : row_rail_ok (unary_field n++8::after)).
  { apply Forall_app. split;[apply row_field_ok|].
    constructor;[unfold row_cross,row_rail;simpl;tauto|].
    unfold after. apply Forall_app. split;[exact Old|]. exact (row_field_ok (2+5*n)). }
  pose proof (@t_suffix_returns length_header_machine 11 13 14 9 []
    (unary_field n++8::after) [] 7 []
    ltac:(eapply Forall_impl;[|exact Safe];intros a A;len_case A)
    ltac:(apply t_literal_last;len_ok)
    ltac:(cbn [app];rewrite app_nil_r;eapply Forall_impl;[|exact Safe];intros a A;len_case A)
    ltac:(len_ok)) as End.
  cbn [app rev] in End. unfold after in End. len_nf_in End.
  unfold tagged_nat. rewrite repeat_app. cbn [repeat app]. fold (unary_field (5*n)).
  len_nf. exact End.
Qed.
