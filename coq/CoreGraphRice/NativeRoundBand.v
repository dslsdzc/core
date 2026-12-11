(* Iterations can reuse the permanent rule bank after arbitrarily many
   older frames. No scan mistakes a discarded frame for a live fence. *)
From Stdlib Require Import List Bool PeanoNat ZArith.
From CoreGraphRice Require Import Base TM GraphRewrite GraphDecider Simulation NativeLengthParser NativeTaggedCopy
  NativeResultLink NativeRuleFeed NativeRuleLoop NativeSnapshotAction NativeSnapshotResume
  NativeLookupBridge NativeStagedLookup NativeLookupReturn NativeRoundAssembler.
Import ListNotations.
Local Open Scope nat_scope.

Definition banded_writeback s r rules dead older :=
  Cursor 216 (repeat 28 dead ++ 12 :: rev (raw_rule_cells rules) ++ 8 :: older)
    (0::0::staged_snapshot s r).

Lemma repeat_blocks : forall (a n m : nat), repeat a (n+m) = repeat a n ++ repeat a m.
Proof. intros a n m; induction n; simpl; now try rewrite IHn. Qed.

Theorem native_banded_lookup_start : forall s r rules dead older,
  let t := rule_result s r in
  exists n,
  staged_lookup_run (banded_writeback s r rules dead older)
    (Cursor 2037 (8 :: staged_lookup_older t rules n older)
      (feed_input (snap_state t) (snap_head t) rules)).
Proof.
  intros s r rules dead older t.
  set (store := 12 :: rev (raw_rule_cells rules) ++ 8 :: older).
  destruct (native_staged_resume_shape s r (repeat 28 dead++store)) as [n Resume].
  set (gap := repeat 28 (n+dead) ++ [29;8] ++ payload_of t).
  assert (G : rail_ok gap).
  { unfold gap,rail_ok. apply Forall_app. split.
    - apply Forall_forall. intros a A. apply repeat_spec in A. subst. now left.
    - do 2 (constructor; [simpl; tauto|]). apply canonical_payload_rail. }
  pose proof (native_key_prepares_rule_loop (snap_state t) (snap_head t)
    rules gap older G) as Copy.
  exists (n+dead).
  eapply cursor_steps_trans; [apply append_cursor_steps; exact Resume|].
  apply bridge_after_resume.
  unfold bridge_input_cursor, gap in Copy. unfold staged_lookup_older.
  rewrite !rev_app_distr, rev_repeat in Copy.
  repeat (rewrite <- app_assoc in Copy || cbn [rev app] in Copy).
  rewrite repeat_blocks in Copy.
  repeat rewrite <- app_assoc in Copy. fold store in Copy |- *.
  rewrite repeat_blocks. repeat rewrite <- app_assoc. exact Copy.
Qed.

Theorem native_banded_lookup_return : forall s r rules dead older,
  let t := rule_result s r in
  exists n extra, lookup_scratch_ok extra /\
    ret_run (banded_writeback s r rules dead older)
      (Cursor 1805
        (29 :: repeat 28 n ++ 12 :: rev (raw_rule_cells rules) ++ 8 :: older)
        (return_frame t extra (find_rule rules (snap_state t) (snap_head t)))).
Proof.
  intros s r rules dead older t.
  destruct (native_banded_lookup_start s r rules dead older) as [n Begin].
  fold t in Begin.
  destruct (native_lookup_loop_framed_exit (snap_state t) (snap_head t)
    rules (staged_lookup_older t rules n older)) as (extra & Safe & Run).
  exists n, extra. split; [exact Safe|].
  eapply cursor_steps_trans; [exact (append_cursor_steps _ return_extra _ _ Begin)|].
  eapply cursor_steps_trans; [|now apply native_resume_lookup_exit].
  apply append_cursor_steps, bridge_after_resume.
  pose proof (bridge_include_ordered_lookup _ _ Run) as R.
  destruct (find_rule rules (snap_state t) (snap_head t)); exact R.
Qed.

Corollary native_interpreter_preserves_banded_lookup : forall s r rules dead older,
  let t := rule_result s r in
  exists n extra, lookup_scratch_ok extra /\
    cursor_steps native_round_interpreter (banded_writeback s r rules dead older)
      (Cursor 1805
        (29 :: repeat 28 n ++ 12 :: rev (raw_rule_cells rules) ++ 8 :: older)
        (return_frame t extra (find_rule rules (snap_state t) (snap_head t)))).
Proof.
  intros s r rules dead older t.
  destruct (native_banded_lookup_return s r rules dead older) as (n & extra & Safe & R).
  exists n, extra. split; [exact Safe|]. now apply append_cursor_steps.
Qed.
