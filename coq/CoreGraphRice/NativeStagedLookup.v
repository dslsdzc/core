(* Close the native boundary from a staged write to the *next* rule choice
   on the stored original rule table. This is not recursive re-entry yet. *)
From Stdlib Require Import List Bool PeanoNat ZArith.
From CoreGraphRice Require Import Base TM Graph GraphRewrite GraphDecider Simulation
  GraphCompleteness NativeBinaryIO NativeLengthParser NativeUnaryCompare NativeTaggedCopy
  NativeResultLink NativeRuleLoop NativeRuleFeed NativeRuleScan NativeSnapshotAction
  NativeSnapshotResume NativeLookupBridge.
Import ListNotations.
Local Open Scope nat_scope.

Definition staged_lookup_program :=
  append_graph_rules staged_resume_program (graph_rules bridge_program).
Definition staged_lookup_run := cursor_steps staged_lookup_program.
Definition staged_lookup_entry s r rules older :=
  Cursor 216 (12 :: rev (raw_rule_cells rules) ++ 8 :: older) (0::0::staged_snapshot s r).

Lemma staged_bridge_disjoint : forall q a r,
  find_rule (graph_rules bridge_program) q a = Some r ->
  find_rule (graph_rules staged_resume_program) q a = None.
Proof.
  intros q a r F. destruct (found_rule_has_source _ _ _ _ F) as [Mem <-].
  assert (D : forallb (fun w => negb (existsb (fun v => rule_state v =? rule_state w)
    (graph_rules staged_resume_program))) (graph_rules bridge_program) = true)
    by (vm_compute; reflexivity).
  rewrite forallb_forall in D. specialize (D r Mem). apply negb_true_iff in D.
  destruct (find_rule (graph_rules staged_resume_program) (rule_state r) a) as [v|] eqn:V;
    [|reflexivity].
  destruct (found_rule_has_source _ _ _ _ V) as [I Q].
  assert (Exists : existsb (fun v => rule_state v =? rule_state r)
    (graph_rules staged_resume_program) = true).
  { apply existsb_exists. exists v. split; [exact I|now apply Nat.eqb_eq]. }
  congruence.
Qed.

Lemma bridge_after_resume : forall c d,
  bridge_run c d -> staged_lookup_run c d.
Proof.
  intros c d Trace.
  induction Trace as [c|c a b S Trace IH]; [constructor|].
  eapply cursor_more; [|exact IH]. unfold cursor_step in *.
  cbn [staged_lookup_program append_graph_rules graph_rules].
  rewrite lookup_rule_concat.
  destruct (find_rule (graph_rules bridge_program) (cur_state c) (hd 0 (cur_front c))) as [r|] eqn:F;
    [|discriminate].
  rewrite (staged_bridge_disjoint _ _ _ F). exact S.
Qed.

Lemma canonical_payload_rail : forall s, rail_ok (payload_of s).
Proof.
  intros s. unfold payload_of, snapshot_payload, head_block, rail_ok.
  assert (Sub : forall xs, src_ok xs -> Forall (fun a => In a bridge_tags) xs).
  { intros xs X. eapply Forall_impl; [|exact X].
    intros a A. apply src_two in A. destruct A as [-> | ->]; simpl; tauto. }
  apply Forall_app. split; [apply Sub, tagged_one_ok|].
  constructor; [simpl; tauto|].
  apply Forall_app. split; [apply Sub, tagged_values_src_ok|].
  apply Forall_app. split.
  - apply Forall_app. split; [apply Sub, tag_sixes|].
    constructor; [simpl; tauto|constructor].
  - apply Forall_app. split; [apply Sub, tagged_values_src_ok|].
    constructor; [simpl; tauto|constructor].
Qed.

Theorem native_staged_lookup_entry_physical : forall s r rules older,
  let next := rule_result s r in
  exists n,
    staged_lookup_run (staged_lookup_entry s r rules older)
      (Cursor 2037
        (8 :: rev (payload_of next) ++ 8 :: 29 :: repeat 28 n ++
          12 :: rev (raw_rule_cells rules) ++ 8 :: older)
        (feed_input (snap_state next) (snap_head next) rules)).
Proof.
  intros s r rules older next.
  set (base := 12 :: rev (raw_rule_cells rules) ++ 8 :: older).
  destruct (native_staged_resume_shape s r base) as [n C].
  set (gap := repeat 28 n ++ [29;8] ++ payload_of next).
  assert (G : rail_ok gap).
  { unfold gap,rail_ok. apply Forall_app. split.
    - apply Forall_forall. intros a A. apply repeat_spec in A. subst. now left.
    - do 2 (constructor; [simpl; tauto|]). apply canonical_payload_rail. }
  pose proof (native_key_prepares_rule_loop (snap_state next) (snap_head next)
    rules gap older G) as Lookup.
  exists n. eapply cursor_steps_trans; [apply append_cursor_steps; exact C|].
  apply bridge_after_resume.
  unfold bridge_input_cursor in Lookup. fold base in Lookup.
  unfold gap in Lookup. rewrite !rev_app_distr, rev_repeat in Lookup.
  repeat (rewrite <- app_assoc in Lookup || cbn [rev app] in Lookup).
  exact Lookup.
Qed.

Definition staged_lookup_older s rules n older :=
  rev (payload_of s) ++ 8 :: 29 :: repeat 28 n ++
    12 :: rev (raw_rule_cells rules) ++ 8 :: older.

Theorem native_staged_next_lookup_framed : forall s r rules older,
  let next := rule_result s r in
  exists n extra, lookup_scratch_ok extra /\
    staged_lookup_run (staged_lookup_entry s r rules older)
      (match find_rule rules (snap_state next) (snap_head next) with
       | Some chosen =>
           Cursor 3399 (9::extra++staged_lookup_older next rules n older)
             (row_payload chosen ++ [14;15])
       | None => Cursor 2070 (extra++staged_lookup_older next rules n older) [16]
       end).
Proof.
  intros s r rules older t.
  destruct (native_staged_lookup_entry_physical s r rules older) as [n Start].
  set (base := rev (payload_of t) ++ 8 :: 29 :: repeat 28 n ++
    12 :: rev (raw_rule_cells rules) ++ 8 :: older).
  destruct (native_lookup_loop_framed_exit (snap_state t) (snap_head t)
    rules base) as (extra & Safe & Run).
  exists n, extra. split; [exact Safe|].
  eapply cursor_steps_trans; [exact Start|].
  apply bridge_after_resume.
  pose proof (bridge_include_ordered_lookup _ _ Run) as R.
  destruct (find_rule rules (snap_state t) (snap_head t)); exact R.
Qed.

Theorem native_staged_next_lookup : forall s r rules older,
  let next := rule_result s r in
  exists stop,
    staged_lookup_run (staged_lookup_entry s r rules older) (offset_cursor 2000 stop) /\
    (cur_state stop = 70 \/ cur_state stop = 1399) /\
    forall z, decode_feed_dispatch (cursor_snapshot stop z) =
      Some (option_map rule_result_fields (find_rule rules (snap_state next) (snap_head next))).
Proof.
  intros s r rules older next.
  set (base := 12 :: rev (raw_rule_cells rules) ++ 8 :: older).
  destruct (native_staged_resume_shape s r base) as [n C].
  set (gap := repeat 28 n ++ [29;8] ++ payload_of next).
  assert (G : rail_ok gap).
  { unfold gap,rail_ok. apply Forall_app. split.
    - apply Forall_forall. intros a A. apply repeat_spec in A. subst. now left.
    - do 2 (constructor; [simpl; tauto|]). apply canonical_payload_rail. }
  destruct (native_bridge_lookup_cursor (snap_state next) (snap_head next) rules gap older G)
    as (stop & Lookup & Exit & Result).
  exists stop. split; [|now split].
  eapply cursor_steps_trans; [apply append_cursor_steps; exact C|].
  apply bridge_after_resume.
  unfold bridge_input_cursor in Lookup. fold base in Lookup.
  unfold gap in Lookup. rewrite !rev_app_distr, rev_repeat in Lookup.
  repeat (rewrite <- app_assoc in Lookup || cbn [rev app] in Lookup).
  exact Lookup.
Qed.

Definition decode_staged_lookup s :=
  decode_feed_dispatch
    (Snapshot (snap_state s - 2000) (snap_left s) (snap_head s) (snap_right s) (snap_base s)).
