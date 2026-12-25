(* A staged action now yields a reusable canonical configuration alongside
   the lookup key. No runtime callback or Coq re-encoding is interposed. *)
From Stdlib Require Import List Bool PeanoNat ZArith.
From CoreGraphRice Require Import Base TM Graph GraphRewrite GraphDecider Simulation
  GraphCompleteness NativeBinaryIO NativeLengthParser NativeTaggedCopy NativeResultLink
  NativeSnapshotAction NativeSnapshotKey NativeSnapshotCompact NativeSnapshotCycle NativeSnapshotRetain.
Import ListNotations.
Local Open Scope nat_scope.

Definition staged_resume_program :=
  append_graph_rules staged_next_key_program key_restore_rules.
Definition resume_run := cursor_steps staged_resume_program.

Lemma found_rule_has_source : forall rules q a r,
  find_rule rules q a = Some r ->
  In r rules /\ rule_state r = q.
Proof.
  induction rules as [|t ts IH]; intros q a r F; [discriminate|].
  cbn [find_rule] in F. destruct (rule_matches t q a) eqn:E.
  - inversion F; subst. split; [now left|].
    unfold rule_matches in E. apply andb_true_iff in E as [Q _].
    now apply Nat.eqb_eq.
  - destruct (IH q a r F) as [I Q]. split; [now right|exact Q].
Qed.

Lemma restore_unshadowed : forall q a r,
  find_rule key_restore_rules q a = Some r ->
  find_rule (graph_rules staged_next_key_program) q a = None.
Proof.
  intros q a r Found. destruct (found_rule_has_source _ _ _ _ Found) as [Member <-].
  assert (D : forallb (fun rule => negb (existsb
    (fun x => rule_state x =? rule_state rule) (graph_rules staged_next_key_program)))
    key_restore_rules = true) by (vm_compute; reflexivity).
  rewrite forallb_forall in D. specialize (D r Member). apply negb_true_iff in D.
  destruct (find_rule (graph_rules staged_next_key_program) (rule_state r) a) as [old|] eqn:Old;
    [|reflexivity].
  destruct (found_rule_has_source _ _ _ _ Old) as [I Q].
  assert (F : existsb (fun x => rule_state x =? rule_state r)
      (graph_rules staged_next_key_program) = true).
  { apply existsb_exists. exists old. split; [exact I|now apply Nat.eqb_eq]. }
  congruence.
Qed.

Lemma retain_in_resume : forall c d, keep_run c d -> resume_run c d.
Proof.
  intros c d Trace.
  induction Trace as [c|c a b Step Trace IH]; [constructor|].
  eapply cursor_more; [|exact IH].
  unfold cursor_step in *. cbn [staged_resume_program native_retaining_key append_graph_rules graph_rules] in *.
  rewrite lookup_rule_concat in Step |- *.
  destruct (find_rule (graph_rules native_snapshot_key)
    (cur_state c) (hd 0 (cur_front c))) as [r|] eqn:E.
  - assert (Lift : exists r',
      find_rule (graph_rules staged_next_key_program)
        (cur_state c) (hd 0 (cur_front c)) = Some r' /\ r'=r).
    { exists r. split; [|reflexivity].
      cbn [staged_next_key_program action_compact_prefix compact_key append_graph_rules graph_rules].
      repeat rewrite lookup_rule_concat. now rewrite E. }
    destruct Lift as [r' [F ->]]. now rewrite F.
  - destruct (find_rule key_restore_rules (cur_state c) (hd 0 (cur_front c))) as [r|] eqn:K;
      [|discriminate].
    rewrite (restore_unshadowed _ _ _ K). exact Step.
Qed.

Theorem native_staged_resume_shape : forall s r older,
  exists n,
    resume_run (Cursor 216 older (0::0::staged_snapshot s r))
      (Cursor 170 (16 :: rev (payload_of (rule_result s r)) ++ 8 :: 29 :: repeat 28 n ++ older)
        (tagged_values [snap_state (rule_result s r); snap_head (rule_result s r)])).
Proof.
  intros s r older.
  destruct (native_action_to_canonical_shape s r older) as [n C].
  exists n. eapply cursor_steps_trans.
  - apply append_cursor_steps. exact C.
  - apply retain_in_resume, native_retaining_key_cursor.
Qed.

Theorem native_staged_resume_cursor : forall s r older,
  exists prefix,
    resume_run (Cursor 216 older (0::0::staged_snapshot s r))
      (Cursor 170 (16 :: rev (payload_of (rule_result s r)) ++ 8 :: prefix)
        (tagged_values [snap_state (rule_result s r); snap_head (rule_result s r)])).
Proof.
  intros s r older.
  destruct (native_action_to_canonical_cursor s r older) as [prefix C].
  exists prefix. eapply cursor_steps_trans.
  - apply append_cursor_steps. exact C.
  - apply retain_in_resume, native_retaining_key_cursor.
Qed.

Theorem native_staged_resume_graph : forall s r,
  let t := rule_result s r in
  exists older,
    graph_computes staged_resume_program (0::staged_snapshot s r)
      (older ++ 8 :: payload_of t ++ 16 :: tagged_values [snap_state t; snap_head t]).
Proof.
  intros s r t.
  destruct (native_staged_resume_cursor s r []) as [prefix Trace].
  set (key := tagged_values [snap_state t; snap_head t]) in *.
  set (c := Cursor 170 (16 :: rev (payload_of t) ++ 8 :: prefix) key) in *.
  destruct (cursor_steps_native _ _ _ 1%Z Trace eq_refl) as (z & Odd & Steps).
  exists (rev prefix), (encode_config (cursor_snapshot c z)).
  split; [exact Steps|]. split.
  - rewrite graph_step_encode_rule_cases by exact Odd.
    cbn [cursor_snapshot c cur_state cur_front snap_state snap_head].
    unfold key. destruct (snap_state t); vm_compute; reflexivity.
  - rewrite decode_output_encode by exact Odd. f_equal.
    unfold tape_output, cursor_snapshot, c, tape_front. cbn [cur_left cur_front snap_left snap_head snap_right rev].
    rewrite rev_app_distr, rev_involutive. cbn [rev].
    repeat (rewrite <- app_assoc || cbn [app]).
    assert (NE : key <> []).
    { unfold key. rewrite tagged_values_cons_action. unfold tagged_nat at 1.
      intro E. apply app_eq_nil in E as [E _]. apply app_eq_nil in E as [_ E]. discriminate. }
    destruct key; [contradiction|reflexivity].
Qed.
