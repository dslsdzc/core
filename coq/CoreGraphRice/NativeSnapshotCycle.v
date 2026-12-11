(* Physically run action, retire padding, and read the following key in
   one graph program. Entry still requires an already staged rule. *)
From Stdlib Require Import List Bool PeanoNat ZArith.
From CoreGraphRice Require Import Base TM Graph GraphRewrite GraphDecider Simulation
  GraphCompleteness NativeBinaryIO NativeLengthParser NativeUnaryCompare NativeTaggedCopy
  TaggedRuleDispatch NativeResultLink NativeRuleLoop NativeSnapshotAction NativeSnapshotKey NativeSnapshotCompact.
Import ListNotations.
Local Open Scope nat_scope.

Definition action_compact_prefix := append_graph_rules compact_key
  (map (offset_rule 400) action_rules).
Definition staged_next_key_program := append_graph_rules
  (GraphProgram 216 (graph_rules action_compact_prefix))
  ([GraphRule 216 0 410 28 GoRight; GraphRule 217 28 210 28 GoRight] ++
   map (fun a => GraphRule 490 a 217 a GoLeft) (9::padded_tags) ++
   copy_walk 217 GoLeft padded_tags).
Definition cycle_run := cursor_steps staged_next_key_program.
Definition cycle_read q a := find_rule (graph_rules staged_next_key_program) q a.

Lemma include_action : forall c d, act_run c d ->
  cycle_run (offset_cursor 400 c) (offset_cursor 400 d).
Proof.
  intros c d T. apply append_cursor_steps.
  assert (H : forallb (fun r => rule_state r <? 400) (graph_rules compact_key) = true)
    by (vm_compute; reflexivity).
  assert (B : controls_below compact_key 400).
  { intros r I. apply Nat.ltb_lt. rewrite forallb_forall in H. now apply H. }
  induction T as [c|[q l r] a b Step Tail IH]; [constructor|].
  eapply cursor_more; [|exact IH].
  unfold cursor_step, offset_cursor in *.
  cbn [action_compact_prefix cur_state cur_left cur_front append_graph_rules graph_rules] in *.
  rewrite lookup_rule_concat, (producer_lookup_above compact_key 400) by exact B.
  rewrite offset_lookup.
  change (find_rule (graph_rules native_snapshot_action) q (hd 0 r)) with
    (find_rule action_rules q (hd 0 r)) in Step.
  destruct (find_rule action_rules q (hd 0 r)) as [[st x next y dir]|]; [|discriminate].
  injection Step as <-. destruct dir; reflexivity.
Qed.

Lemma include_compaction : forall c d, cm_run c d -> cycle_run c d.
Proof.
  intros c d T. apply append_cursor_steps.
  pose proof (append_cursor_steps _ (map (offset_rule 400) action_rules) _ _ T) as P.
  clear T. induction P as [c|c m d Step Tail IH]; [constructor|].
  eapply cursor_more; [exact Step|exact IH].
Qed.

Lemma cyc_right q a n b l r :
  cycle_read q a = Some (GraphRule q a n b GoRight) ->
  cycle_run (Cursor q l (a::r)) (Cursor n (b::l) r).
Proof.
  intros H. econstructor; [|constructor]. unfold cursor_step.
  cbn [cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules staged_next_key_program) q a) with (cycle_read q a).
  now rewrite H.
Qed.

Lemma cyc_left q a n b l r : l <> [] ->
  cycle_read q a = Some (GraphRule q a n b GoLeft) ->
  cycle_run (L q (a::l) r) (L n l (b::r)).
Proof.
  intros N H. destruct l as [|c l]; [contradiction|].
  econstructor; [|constructor]. unfold cursor_step, L.
  cbn [C cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules staged_next_key_program) q a) with (cycle_read q a).
  now rewrite H.
Qed.

#[local] Ltac case_byte H :=
  cbn [padded_tags live_tags app In] in H;
  repeat (destruct H as [<-|H]; [vm_compute; reflexivity|]); contradiction.

Lemma cycle_rewind : forall back tail older,
  snapshot_body_ok back ->
  cycle_run (L 217 (back++28::older) tail)
            (L 217 (28::older) (rev back++tail)).
Proof.
  intros back tail older X. revert tail.
  induction X as [|a back A B IH]; intros tail; [constructor|].
  cbn [app rev]. rewrite <- app_assoc. cbn [app].
  eapply cursor_steps_trans.
  - eapply cyc_left; [intro E; apply app_eq_nil in E; destruct E as [_ E]; discriminate|].
    case_byte A.
  - apply IH.
Qed.

Lemma resume_compaction : forall back front older,
  snapshot_body_ok back -> snapshot_body_ok front ->
  cycle_run (Cursor 490 (back++28::older) (front++[9]))
            (Cursor 210 (28::older) (rev back++front++[9])).
Proof.
  intros back front older B F.
  destruct front as [|a rem].
  - eapply cursor_steps_trans with (b:=L 217 (back++28::older) [9]).
    + change (cycle_run (L 490 (9::back++28::older) []) (L 217 (back++28::older) [9])).
      apply cyc_left; [intro E; apply app_eq_nil in E; destruct E as [_ E]; discriminate
                      |vm_compute; reflexivity].
    + eapply cursor_steps_trans; [now apply cycle_rewind|].
      cbn [app L C hd tl]. apply cyc_right. vm_compute. reflexivity.
  - inversion F as [|? ? A ?]; subst.
    eapply cursor_steps_trans with (b:=L 217 (back++28::older) (a::rem++[9])).
    + change (cycle_run (L 490 (a::back++28::older) (rem++[9]))
                        (L 217 (back++28::older) (a::rem++[9]))).
      apply cyc_left; [intro E; apply app_eq_nil in E; destruct E as [_ E]; discriminate
                      |case_byte A].
    + eapply cursor_steps_trans; [now apply cycle_rewind|].
      cbn [app L C hd tl]. apply cyc_right. vm_compute. reflexivity.
Qed.

Theorem native_action_to_canonical_shape : forall s rule older,
  exists padding_len,
    cycle_run (Cursor 216 older (0::0::staged_snapshot s rule))
      (Cursor 30 (29 :: repeat 28 padding_len ++ older)
        (0 :: payload_of (rule_result s rule))).
Proof.
  intros s rule older.
  destruct (native_snapshot_action_framed_cursor s rule (28::older))
    as (back & front & Act & Back & Front & Same).
  assert (Body : snapshot_body_ok (rev back ++ front))
    by (apply Forall_app; split; [now apply Forall_rev|exact Front]).
  rewrite app_assoc in Same.
  exists (S (S (length (rev back ++ front)))).
  replace (repeat 28 (S (S (length (rev back ++ front)))) ++ older)
    with (repeat 28 (S (length (rev back ++ front))) ++ 28 :: older)
    by (rewrite repeat_push; reflexivity).
  eapply cursor_steps_trans with (b:=Cursor 410 (28::older) (0::staged_snapshot s rule)).
  - apply cyc_right. vm_compute. reflexivity.
  - eapply cursor_steps_trans; [exact (include_action _ _ Act)|].
    eapply cursor_steps_trans; [apply resume_compaction; assumption|].
    rewrite app_assoc, <- Same. apply include_compaction.
    now apply native_snapshot_compacts_cursor.
Qed.

Theorem native_action_to_canonical_cursor : forall s rule older,
  exists prefix,
    cycle_run (Cursor 216 older (0::0::staged_snapshot s rule))
      (Cursor 30 prefix (0 :: payload_of (rule_result s rule))).
Proof.
  intros s rule older. destruct (native_action_to_canonical_shape s rule older) as [n H].
  eexists; exact H.
Qed.

Theorem native_staged_next_key_cursor : forall s rule older,
  exists past,
    cycle_run (Cursor 216 older (0::0::staged_snapshot s rule))
      (key_return (snap_state (rule_result s rule)) (snap_head (rule_result s rule)) past).
Proof.
  intros s rule older.
  destruct (native_action_to_canonical_cursor s rule older) as [prefix C].
  set (t := rule_result s rule) in *.
  destruct (native_snapshot_key_cursor (snap_state t) (snap_left t) (snap_head t) (snap_right t) prefix)
    as [past Key].
  exists past. eapply cursor_steps_trans; [exact C|].
  now apply include_compaction, append_cursor_steps.
Qed.

Theorem native_staged_next_key_graph : forall s rule,
  exists past,
  graph_computes staged_next_key_program (0::staged_snapshot s rule)
      (past ++ 16 :: tagged_values
        [snap_state (rule_result s rule); snap_head (rule_result s rule)]).
Proof.
  intros s rule.
  set (t := rule_result s rule).
  destruct (native_staged_next_key_cursor s rule []) as [past Trace].
  destruct (cursor_steps_native _ _ _ 1%Z Trace eq_refl) as [z [Odd Steps]].
  set (finish := cursor_snapshot (key_return (snap_state t) (snap_head t) past) z) in *.
  exists (rev past), (encode_config finish). split; [exact Steps|]. split.
  - rewrite graph_step_encode_rule_cases by exact Odd.
    change (match cycle_read 90 (snap_head finish) with
      | Some a => Some (encode_config (rule_result finish a))
      | None => None end = None).
    (* No continuation or other rule uses the key-reader's exit state. *)
    assert (E : forallb (fun r => negb (rule_state r =? 90))
          (graph_rules staged_next_key_program) = true) by (vm_compute; reflexivity).
    assert (NoneAtExit : forall a, cycle_read 90 a = None).
    { intros a. unfold cycle_read. revert E.
      generalize (graph_rules staged_next_key_program) as rules.
      induction rules as [|r rs IH]; [reflexivity|].
      cbn [forallb]. intros E. apply andb_true_iff in E as [E T].
      apply negb_true_iff in E.
      change ((if (rule_state r =? 90) && (rule_symbol r =? a) then Some r else find_rule rs 90 a) = None).
      rewrite E. now apply IH. }
    now rewrite NoneAtExit.
  - rewrite decode_output_encode by exact Odd. f_equal. apply key_return_bytes.
Qed.

Theorem native_staged_next_key_exact : forall s rule raw,
  graph_computes staged_next_key_program (0::staged_snapshot s rule) raw ->
  observe_snapshot_key raw =
  Some (snap_state (rule_result s rule), snap_head (rule_result s rule)).
Proof.
  intros s rule raw T.
  destruct (native_staged_next_key_graph s rule) as [past U].
  pose proof (native_graph_output_unique _ _ _ _ T U) as ->.
  set (q := snap_state (rule_result s rule)).
  set (h := snap_head (rule_result s rule)).
  unfold observe_snapshot_key.
  repeat (rewrite rev_app_distr || cbn [rev app]).
  repeat (rewrite <- app_assoc || cbn [app]).
  rewrite take_key_digits_exact by
    (apply Forall_rev, tagged_values_src_ok).
  rewrite rev_involutive.
  pose proof (read_tagged_fields_exact [q;h] []) as E.
  rewrite app_nil_r in E. cbn [length] in E. now rewrite E.
Qed.
