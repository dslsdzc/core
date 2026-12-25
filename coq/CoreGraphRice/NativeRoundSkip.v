(* Native literal-only branch when no value is allocated to the left. *)
From Stdlib Require Import List Bool PeanoNat.
From CoreGraphRice Require Import Base GraphRewrite NativeLengthParser NativeUnaryCompare
  NativeRoundAssembler NativeRoundReentry NativeRoundDriver NativeRoundFast NativeRoundPlans.
Import ListNotations.
Local Open Scope nat_scope.
Set Warnings "-abstract-large-number".

Definition left_skip_ok idx :=
  ar_test_walk idx 5400 GoRight (seek_rail jleft) &&
  move_test idx 5400 46 5428 46 GoRight &&
  ar_test_walk idx 5428 GoRight assembly_alphabet &&
  move_test idx 5428 0 5403 25 GoLeft &&
  ar_test_walk idx 5403 GoLeft (return_rail jleft) &&
  move_test idx 5403 42 5404 42 GoRight.

Lemma left_skip_certified : left_skip_ok driver_index = true.
Proof. vm_compute. reflexivity. Qed.
Local Opaque driver_index move_test.

(* Keep the driver derivation parametric in states and symbols. In
   particular kernel conversion never expands the large rule table
   merely to check a concatenation of already certified moves. *)
Lemma native_literal_skip : forall q arm back exit next origin first mark emitted pre tail past,
  arR q origin q origin ->
  Forall (fun a => arR q a q a) (first::pre) ->
  arR q mark arm mark ->
  Forall (fun a => arR arm a arm a) tail ->
  literal_writer arm back [] emitted ->
  Forall (fun a => arL back a back a) ((first::pre++[mark])++tail) ->
  arR back origin exit origin ->
  arL exit first next first ->
  arun (Cursor q past (origin::first::pre++mark::tail))
       (Cursor next past (origin::first::pre++mark::tail++[emitted])).
Proof.
  intros q arm back exit next origin first mark emitted pre tail past
    Enter Seek Mark Carry Lit Back Return Redo.
  set (prefix := first::pre).
  pose proof (ar_right _ _ _ _ past (prefix++mark::tail) Enter) as Start.
  pose proof (seek_right_same q prefix (origin::past) (mark::tail) Seek) as Scan.
  pose proof (ar_right _ _ _ _ (rev prefix++origin::past) tail Mark) as AtEnd.
  assert (Finish : arun (Cursor arm (mark::rev prefix++origin::past) tail)
                     (Cursor exit (origin::past) (prefix++mark::tail++[emitted]))).
  { pose proof (native_literal_suffix_returns arm back exit origin
      (prefix++[mark]) tail [] emitted past Carry Lit) as F.
    rewrite app_nil_r in F. specialize (F Back Return).
    repeat (rewrite rev_app_distr in F || rewrite <- app_assoc in F || cbn [rev app] in F).
    exact F. }
  pose proof (ar_left _ _ _ _ (origin::past) (pre++mark::tail++[emitted])
    ltac:(discriminate) Redo) as Reset.
  exact (cursor_steps_trans _ _ _ _ Start
    (cursor_steps_trans _ _ _ _ Scan
      (cursor_steps_trans _ _ _ _ AtEnd
        (cursor_steps_trans _ _ _ _ Finish Reset)))).
Qed.

Lemma left_skip_move_spec : forall pre tail,
  on_rail (51::pre) (seek_rail jleft) ->
  on_rail tail assembly_alphabet ->
  on_rail (51::pre++[46]++tail) (return_rail jleft) ->
  Forall (fun a => arR 5400 a 5400 a) (51::pre) /\
  arR 5400 46 5428 46 /\
  Forall (fun a => arR 5428 a 5428 a) tail /\
  literal_writer 5428 5403 [] 25 /\
  Forall (fun a => arL 5403 a 5403 a) ((51::pre++[46])++tail) /\
  arR 5403 42 5404 42.
Proof.
  intros pre tail P T Back.
  pose proof left_skip_certified as C. unfold left_skip_ok in C.
  apply andb_true_iff in C as [C Exit].
  apply andb_true_iff in C as [C Return].
  apply andb_true_iff in C as [C Write].
  apply andb_true_iff in C as [C Carry].
  apply andb_true_iff in C as [Seek Mark].
  rewrite app_assoc in Back.
  split; [exact (check_right_walk _ _ _ Seek P)|].
  split; [exact (move_test_sound _ _ _ _ _ Mark)|].
  split; [exact (check_right_walk _ _ _ Carry T)|].
  split; [constructor; exact (move_test_sound _ _ _ _ _ Write)|].
  split; [exact (check_left_walk _ _ _ Return Back)|exact (move_test_sound _ _ _ _ _ Exit)].
Qed.

Theorem certified_skip_left_after_origin : forall pre tail past,
  on_rail (51::pre) (seek_rail jleft) ->
  on_rail tail assembly_alphabet ->
  on_rail (51::pre++[46]++tail) (return_rail jleft) ->
  arun (Cursor 5400 past (42::51::pre++46::tail))
       (Cursor 5500 past (42::51::pre++46::tail++[25])).
Proof.
  intros pre tail past P T B.
  destruct (left_skip_move_spec pre tail P T B)
    as (Seek & Found & Carry & Lit & Back & Return).
  assert (PLeft : In pleft origin_plans) by (unfold origin_plans; simpl; auto).
  destruct (origin_gates_certified pleft PLeft) as (Enter & Redo & _).
  exact (native_literal_skip 5400 5428 5403 5404 5500 42 51 46 25 pre tail past
    Enter Seek Found Carry Lit Back Return Redo).
Qed.
