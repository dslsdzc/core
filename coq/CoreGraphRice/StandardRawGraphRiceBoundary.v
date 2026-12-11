(* Allocated-tape Rice fails even on the standard public binary code of
   a program with an empty query. The decider parses the real input and
   performs its first native rule lookup; no directory/advice is present. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphRewrite GraphDecider
  GraphCompleteness Simulation GraphFacts OutputLength RawGraphRiceBoundary BinaryUniversal
  NativeLengthParser NativeResultLink NativeTaggedCopy NativeRoundAssembler
  NativePublicBoot NativeBootLink NativeBootHalt NativePublicFirstRound
  NativeLookupReturn NativeRoundReentry NativeRoundTerminal NativeRuleLoop
  NativeTapeAssembly NativeBinaryIO NativeUnaryCompare NativeSnapshotAction.
Import ListNotations.
Local Open Scope nat_scope.
Set Warnings "-abstract-large-number".

Definition standard_closed_graph_code p := encode_binary_input p [].
Definition closed_lookup_verdict :=
  [GraphRule 1805 8 6800 8 GoRight;
   GraphRule 6800 31 6801 31 GoRight;
   GraphRule 6800 32 6802 32 GoRight]
  ++ copy_walk 6800 GoRight return_scan_tags.
Definition closed_lookup_machine :=
  GraphProgram 6000 ((graph_rules staged_return_program++bootstrap_rule_table)++closed_lookup_verdict).

Lemma private_rules_have_low_source : forall r,
  In r (graph_rules native_round_interpreter) -> rule_state r < 6000.
Proof.
  assert (C : forallb (fun r => rule_state r <? 6000)
    (graph_rules native_round_interpreter) = true) by (vm_compute;reflexivity).
  intros r I. rewrite forallb_forall in C. apply Nat.ltb_lt. now apply C.
Qed.
Lemma returned_rules_are_low : controls_below staged_return_program 6000.
Proof.
  assert (C : forallb (fun r => rule_state r <? 6000)
    (graph_rules staged_return_program) = true) by (vm_compute;reflexivity).
  intros r I. rewrite forallb_forall in C. apply Nat.ltb_lt. now apply C.
Qed.
Lemma public_low_cursor_step : forall a b,
  cur_state a < 6000 ->
  cursor_step native_public_input_interpreter a = Some b ->
  cur_state b < 6000.
Proof.
  intros a b Low E. unfold cursor_step in E.
  cbn [native_public_input_interpreter graph_rules] in E.
  rewrite lookup_rule_concat, boot_table_no_low_rule in E by exact Low.
  destruct (find_rule (graph_rules native_round_interpreter) (cur_state a) (hd 0 (cur_front a)))
    as [r|] eqn:R; [|discriminate].
  apply lookup_rule_found in R as (I & _).
  inversion E; subst b. destruct (rule_direction r); simpl; now apply private_rules_stay_low.
Qed.
Lemma public_stays_low : forall a b,
  cursor_steps native_public_input_interpreter a b ->
  cur_state a < 6000 -> cur_state b < 6000.
Proof.
  intros a b T. induction T as [a|a mid b E T IH]; intro L; [exact L|].
  apply IH. eapply public_low_cursor_step; eassumption.
Qed.
Lemma old_rules_cannot_read_high : forall q a,
  6000 <= q -> find_rule (graph_rules native_round_interpreter) q a = None.
Proof.
  intros q a Q. destruct (find_rule (graph_rules native_round_interpreter) q a) as [r|] eqn:E;
    [|reflexivity].
  apply lookup_rule_found in E as (I & M). unfold rule_matches in M.
  apply andb_true_iff in M as [S _]. apply Nat.eqb_eq in S.
  pose proof (private_rules_have_low_source _ I). lia.
Qed.
Lemma high_cursor_step_link : forall a mid,
  6000 <= cur_state a ->
  cursor_step native_public_input_interpreter a = Some mid ->
  cursor_step closed_lookup_machine a = Some mid.
Proof.
  intros a mid High E.
  unfold cursor_step in *. cbn [closed_lookup_machine native_public_input_interpreter graph_rules] in *.
  rewrite !lookup_rule_concat. rewrite lookup_rule_concat in E. rewrite old_rules_cannot_read_high in E by exact High.
  assert (R : find_rule (graph_rules staged_return_program) (cur_state a) (hd 0 (cur_front a)) = None).
  { replace (cur_state a) with (6000+(cur_state a-6000)) at 1 by lia.
    now apply producer_lookup_above,returned_rules_are_low. }
  rewrite R. destruct (find_rule bootstrap_rule_table (cur_state a) (hd 0 (cur_front a)));
    [exact E|discriminate].
Qed.

Lemma high_boot_steps_link_to_decider : forall a b,
  cursor_steps native_public_input_interpreter a b ->
  6000 <= cur_state b -> cursor_steps closed_lookup_machine a b.
Proof.
  intros a b T. induction T as [a|a mid b E T IH]; intro End; [constructor|].
  assert (High : 6000 <= cur_state a).
  { apply Nat.nlt_ge. intro Low.
    pose proof (public_low_cursor_step a mid Low E) as L.
    pose proof (public_stays_low mid b T L). lia. }
  eapply cursor_more; [exact (high_cursor_step_link a mid High E)|now apply IH].
Qed.

Lemma closed_gate_links_key : forall q rules x older,
  let s := Snapshot q [] 0 x 1%Z in
  cursor_steps closed_lookup_machine (boot_gate_cursor s rules older)
    (boot_canonical_cursor s rules older).
Proof.
  intros q rules x older s.
  unfold boot_gate_cursor,boot_canonical_cursor,payload_of,snapshot_payload,s,tagged_nat.
  cbn [snap_state snap_head snap_left snap_right rev tagged_values flat_map].
  destruct q; cbn [repeat app];
    match goal with
    | |- cursor_steps _ {|cur_front := ?a::?rs|} _ =>
      change (cursor_steps closed_lookup_machine
        (L 6502 (a::0::29::12::rev (raw_rule_cells rules)++8::older) rs)
        (L 30 (0::29::12::rev (raw_rule_cells rules)++8::older) (a::rs)));
      apply (t_left closed_lookup_machine);[discriminate|vm_compute;reflexivity]
    end.
Qed.

Lemma closed_lookup_prefix : forall p,
  exists c n extra,
    lookup_scratch_ok extra /\
    cursor_steps closed_lookup_machine (Cursor 6000 [] (0::standard_closed_graph_code p)) c /\
    c = Cursor 1805
      (29::repeat 28 n++12::rev (raw_rule_cells (graph_rules p))++
        8::public_boot_ledger p [])
      (return_frame (Snapshot (graph_start p) [] 0 [] 1%Z) extra
        (find_rule (graph_rules p) (graph_start p) 0)).
Proof.
  intro p. pose proof (public_boot_installs_exact_gate p []) as B.
  destruct (native_boot_first_lookup_staged (graph_start p) [] (graph_rules p)
     (public_boot_ledger p [])) as (n & extra & Safe & T).
  eexists _,n,extra. split;[exact Safe|]. split;[|reflexivity].
  eapply cursor_steps_trans; [eapply high_boot_steps_link_to_decider;[exact B|apply Nat.leb_le;vm_compute;reflexivity]|].
  eapply cursor_steps_trans;[exact (closed_gate_links_key (graph_start p) (graph_rules p) [] (public_boot_ledger p []))|].
  pose proof (append_cursor_steps _ closed_lookup_verdict _ _ (append_cursor_steps _ bootstrap_rule_table _ _ T)) as F.
  clear T B; induction F as [c|c d e S F IH];[constructor|].
  eapply cursor_more;[exact S|exact IH].
Qed.

Definition verdict_state (answer : option graph_rule) :=
  match answer with Some _ => 6801 | None => 6802 end.

Lemma closed_lookup_verdict_path : forall s extra older answer,
  lookup_scratch_ok extra ->
  exists c, cursor_steps closed_lookup_machine
    (Cursor 1805 older (return_frame s extra answer)) c /\
    cur_state c = verdict_state answer.
Proof.
  intros s extra older answer Safe. unfold return_frame.
  set (body := payload_of s++rev extra).
  set (endtag := match answer with Some r=>31::return_action r | None=>[32] end).
  assert (B : probe_safe body).
  { unfold body. apply Forall_app. split;[apply probe_payload|].
    apply Forall_rev. eapply Forall_impl;[|exact Safe]. intros a A. now right. }
  assert (Start : cursor_steps closed_lookup_machine
      (Cursor 1805 older (8::body++endtag))
      (Cursor 6800 (8::older) (body++endtag))).
  { apply (t_right closed_lookup_machine);vm_compute;reflexivity. }
  assert (Walk : cursor_steps closed_lookup_machine
      (Cursor 6800 (8::older) (body++endtag))
      (Cursor 6800 (rev body++8::older) endtag)).
  { apply (t_seek_same closed_lookup_machine).
    eapply Forall_impl;[|exact B]. intros a A.
    cbn [return_scan_tags lookup_scratch_alphabet In] in A.
    repeat (destruct A as [<-|A];[vm_compute;reflexivity|]);contradiction. }
  assert (Scan : cursor_steps closed_lookup_machine (Cursor 1805 older (8::body++endtag))
      (Cursor 6800 (rev body++8::older) endtag)) by (eapply cursor_steps_trans;eassumption).
  rewrite app_assoc;fold body endtag.
  destruct answer as [r|]; unfold endtag in *.
  - exists (Cursor 6801 (31::rev body++8::older) (return_action r)).
    split;[|reflexivity]. eapply cursor_steps_trans;[exact Scan|].
    apply (t_right closed_lookup_machine);vm_compute;reflexivity.
  - exists (Cursor 6802 (32::rev body++8::older) []).
    split;[|reflexivity]. eapply cursor_steps_trans;[exact Scan|].
    apply (t_right closed_lookup_machine);vm_compute;reflexivity.
Qed.

Lemma closed_verdict_no_rule : forall r read,
  find_rule (graph_rules closed_lookup_machine) (verdict_state r) read = None.
Proof.
  assert (C : forallb (fun r => negb (rule_state r =? 6801) && negb (rule_state r =? 6802))
    (graph_rules closed_lookup_machine) = true) by (vm_compute;reflexivity).
  intros answer a.
  destruct (find_rule (graph_rules closed_lookup_machine) (verdict_state answer) a)
    as [r|] eqn:E; [|reflexivity].
  apply lookup_rule_found in E as (I & M).
  rewrite forallb_forall in C. specialize (C r I). apply andb_true_iff in C as [C D].
  unfold rule_matches in M. apply andb_true_iff in M as [M _].
  apply Nat.eqb_eq in M. rewrite M in *. destruct answer; discriminate.
Qed.

Lemma native_decider_result_valid : forall p fuel s t,
  valid_tm_config s -> native_run p s fuel = Some t -> valid_tm_config t.
Proof.
  intros p fuel. induction fuel as [|fuel IH]; intros s t V R.
  - rewrite native_run_lookup in R.
    destruct (find_rule (graph_rules p) (snap_state s) (snap_head s));[discriminate|].
    injection R as <-. exact V.
  - rewrite native_run_lookup in R.
    destruct (find_rule (graph_rules p) (snap_state s) (snap_head s)) as [r|].
    + eapply IH;[exact (rule_result_valid s r V)|exact R].
    + injection R as <-. exact V.
Qed.

Theorem standard_raw_empty_singleton_decidable :
  GraphDecider standard_closed_graph_code empty_singleton.
Proof.
  exists closed_lookup_machine,[6802]. intro p.
  destruct (closed_lookup_prefix p) as (c & n & extra & Safe & Prefix & ->).
  set (s := Snapshot (graph_start p) [] 0 [] 1%Z).
  set (answer := find_rule (graph_rules p) (graph_start p) 0).
  destruct (closed_lookup_verdict_path s extra (29::repeat 28 n++12::rev (raw_rule_cells (graph_rules p))++8::public_boot_ledger p []) answer Safe)
    as (d & End & Label).
  assert (T : cursor_steps closed_lookup_machine
    (Cursor 6000 [] (0::standard_closed_graph_code p)) d).
  { eapply cursor_steps_trans;[exact Prefix|exact End]. }
  destruct (cursor_steps_native _ _ _ 1%Z T eq_refl) as (z & Odd & Run).
  set (g := encode_config (cursor_snapshot d z)).
  assert (Stop : graph_step closed_lookup_machine g = None).
  { unfold g. rewrite graph_step_encode_rule_cases by exact Odd.
    cbn [cursor_snapshot tape_front snap_state snap_head].
    rewrite Label,closed_verdict_no_rule. reflexivity. }
  destruct (native_run_complete closed_lookup_machine _ g Run Stop
    (native_initial closed_lookup_machine (standard_closed_graph_code p)) eq_refl eq_refl)
    as (fuel & out & Found & Eq).
  exists fuel,out. split; [exact Found|].
  assert (V : valid_tm_config out).
  { eapply native_decider_result_valid;[|exact Found]. reflexivity. }
  assert (OE : out = cursor_snapshot d z).
  { apply (f_equal decode_config) in Eq.
    unfold g in Eq. rewrite !decode_encode in Eq by assumption. congruence. }
  rewrite OE. cbn [cursor_snapshot tape_front snap_state]. rewrite Label.
  unfold empty_singleton. rewrite <- empty_singleton_output_reflect, empty_singleton_single_lookup.
  unfold answer. destruct (find_rule (graph_rules p) (graph_start p) 0);
    [split;discriminate|split;reflexivity].
Qed.

Theorem standard_raw_graph_rice_counterexample :
  (forall p q, (forall x y, graph_computes p x y <-> graph_computes q x y) ->
    (empty_singleton p <-> empty_singleton q)) /\
  (exists p q, empty_singleton p /\ ~ empty_singleton q) /\
  GraphDecider standard_closed_graph_code empty_singleton.
Proof.
  split;[exact empty_singleton_extensional|]. split.
  - exists p_short,one_move. exact empty_singleton_nontrivial.
  - exact standard_raw_empty_singleton_decidable.
Qed.

Corollary unconditional_standard_raw_rice_is_false :
  ~ (forall P : graph_program -> Prop,
       (forall p q, (forall x y, graph_computes p x y <-> graph_computes q x y) ->
         (P p <-> P q)) ->
       (exists p q, P p /\ ~ P q) ->
       ~ GraphDecider standard_closed_graph_code P).
Proof.
  intro R. destruct standard_raw_graph_rice_counterexample as (Ext & Non & D).
  exact (R empty_singleton Ext Non D).
Qed.
