(* Starting from a physical rule bank and canonical initial tape, the
   public interpreter runs its own first lookup. This theorem does not
   assume that the rule bank already includes a chosen action. *)
From Stdlib Require Import List Bool PeanoNat ZArith.
From CoreGraphRice Require Import Base TM GraphRewrite GraphCompleteness GraphDecider
  NativeLengthParser NativeResultLink NativeRuleFeed NativeRuleLoop NativeSnapshotAction
  NativeSnapshotRetain NativeSnapshotResume NativeLookupBridge NativeStagedLookup NativeLookupReturn
  NativeRoundAssembler NativeRoundBand NativeRoundClosure NativeRoundTerminal NativeRoundMacro NativePublicBoot.
Import ListNotations.
Local Open Scope nat_scope.

Definition boot_canonical_cursor s rules older :=
  Cursor 30 (29::12::rev (raw_rule_cells rules)++8::older) (0::payload_of s).

Lemma private_path_in_public : forall c d, cursor_steps native_round_interpreter c d ->
  cursor_steps native_public_input_interpreter c d.
Proof.
  intros c d T.
  pose proof (append_cursor_steps _ bootstrap_rule_table _ _ T) as U.
  clear T. induction U as [c|c a b Step Tail IH]; [constructor|].
  eapply cursor_more; [exact Step|exact IH].
Qed.

Lemma native_boot_first_lookup_staged : forall q x rules older,
  let s := Snapshot q [] 0 x 1%Z in
  exists n extra, lookup_scratch_ok extra /\
    ret_run (boot_canonical_cursor s rules older)
      (Cursor 1805
        (29::repeat 28 n++12::rev (raw_rule_cells rules)++8::older)
        (return_frame s extra (find_rule rules q 0))).
Proof.
  intros q x rules older s.
  set (gap := 29::8::payload_of s).
  set (bank := 12::rev (raw_rule_cells rules)++8::older).
  assert (G : rail_ok gap).
  { unfold gap. do 2 (constructor; [simpl;tauto|]). apply canonical_payload_rail. }
  pose proof (native_retaining_key_cursor q [] 0 x (29::bank)) as Key.
  pose proof (native_key_prepares_rule_loop q 0 rules gap older G) as LookupStart.
  unfold bridge_input_cursor,gap in LookupStart.
  cbn [rev] in LookupStart.
  repeat (rewrite <- app_assoc in LookupStart || cbn [app] in LookupStart).
  fold bank in LookupStart.
  destruct (native_lookup_loop_framed_exit q 0 rules (staged_lookup_older s rules 0 older))
    as (extra & Safe & Scan).
  exists 0,extra. split; [exact Safe|].
  eapply cursor_steps_trans with
    (b:=Cursor 170 (16::rev (payload_of s)++8::29::bank) (tagged_values [q;0])).
  - apply append_cursor_steps,append_cursor_steps,retain_in_resume. exact Key.
  - eapply cursor_steps_trans.
    + apply append_cursor_steps,bridge_after_resume. exact LookupStart.
    + eapply cursor_steps_trans; [|apply (native_resume_lookup_exit s rules 0 extra older Safe)].
      apply append_cursor_steps,bridge_after_resume.
      pose proof (bridge_include_ordered_lookup _ _ Scan) as Path.
      change (snap_state s) with q. change (snap_head s) with 0.
      destruct (find_rule rules q 0); exact Path.
Qed.

Theorem public_boot_selects_its_first_action : forall q x rules older,
  let s := Snapshot q [] 0 x 1%Z in
  exists c,
    cursor_steps native_public_input_interpreter (boot_canonical_cursor s rules older) c /\
    round_relation rules older s c.
Proof.
  intros q x rules older s.
  destruct (native_boot_first_lookup_staged q x rules older) as (n & extra & Safe & Lookup).
  unfold round_relation. change (snap_state s) with q. change (snap_head s) with 0.
  destruct (find_rule rules q 0) as [r|].
  - destruct (native_matched_frame_reenters s r extra n (rev (raw_rule_cells rules)++8::older) Safe)
      as (dead & First).
    exists (banded_writeback s r rules dead older). split; [|now exists dead].
    apply private_path_in_public. eapply cursor_steps_trans; [exact (append_cursor_steps _ _ _ _ Lookup)|exact First].
  - exists (retained_exit s rules n extra older). split; [|now exists n,extra].
    apply private_path_in_public. eapply cursor_steps_trans; [exact (append_cursor_steps _ _ _ _ Lookup)|].
    now apply native_exhaustion_keeps_final_configuration.
Qed.
