(* Exhaustion takes a real disjoint exit, leaving the simulated tape
   available intact to the public result framer. *)
From Stdlib Require Import List Bool PeanoNat.
From CoreGraphRice Require Import Base TM GraphRewrite NativeLengthParser NativeUnaryCompare
  NativeRuleLoop NativeSnapshotAction NativeLookupReturn NativeRoundAssembler NativeRoundReentry
  NativeTaggedCopy NativeRuleFeed.
Import ListNotations.
Local Open Scope nat_scope.
Set Warnings "-abstract-large-number".

Definition probe_safe xs := Forall (fun a => In a return_scan_tags) xs.

Lemma probe_src : forall xs, src_ok xs -> probe_safe xs.
Proof.
  intros xs X. eapply Forall_impl; [|exact X].
  intros a A. apply src_two in A. destruct A as [-> | ->]; simpl; tauto.
Qed.

Lemma probe_payload : forall s, probe_safe (payload_of s).
Proof.
  intros s. unfold payload_of,snapshot_payload,head_block,probe_safe.
  apply Forall_app. split; [apply probe_src, tagged_one_ok|].
  constructor; [simpl; tauto|].
  apply Forall_app. split; [apply probe_src, tagged_values_src_ok|].
  apply Forall_app. split.
  - apply Forall_app. split; [apply probe_src, tag_sixes|].
    constructor; [simpl; tauto|constructor].
  - apply Forall_app. split; [apply probe_src, tagged_values_src_ok|].
    constructor; [simpl; tauto|constructor].
Qed.

#[local] Ltac explore H :=
  cbn [return_scan_tags lookup_scratch_alphabet In] in H;
  repeat (destruct H as [<-|H]; [vm_compute; reflexivity|]); contradiction.
#[local] Ltac hop m t := eapply cursor_steps_trans with (b:=m); [t|].
#[local] Ltac sr := cbn [L C hd tl]; apply ar_right; vm_compute; reflexivity.

Theorem native_exhaustion_keeps_final_configuration : forall t extra older,
  lookup_scratch_ok extra ->
  cursor_steps native_round_interpreter
    (Cursor 1805 (29::older) (return_frame t extra None))
    (Cursor 4910 (29::older) (return_frame t extra None)).
Proof.
  intros t extra older Safe. apply native_assembler_link_transparent.
  unfold return_frame.
  set (body := payload_of t ++ rev extra).
  assert (B : probe_safe body).
  { unfold body,probe_safe. apply Forall_app. split; [apply probe_payload|].
    eapply Forall_impl; [|apply Forall_rev; exact Safe].
    intros b A. now right. }
  rewrite app_assoc. fold body.
  hop (Cursor 4900 (8::29::older) (body++[32])) sr.
  hop (Cursor 4900 (rev body++8::29::older) [32]) ltac:(
    apply ar_right_forall; eapply cp_keep; [exact B|]; intros a A; explore A).
  hop (L 4902 (rev body++8::29::older) [32]) ltac:(
    change (arun (L 4900 (32::rev body++8::29::older) []) (L 4902 (rev body++8::29::older) [32]));
    apply ar_left; [destruct (rev body); discriminate|vm_compute; reflexivity]).
  hop (L 4902 (8::29::older) (body++[32])) ltac:(
    rewrite <- (rev_involutive body) at 2; apply ar_left_forall; [discriminate|];
    eapply Forall_impl; [|apply Forall_rev; exact B]; intros a A; explore A).
  hop (L 4902 (29::older) (8::body++[32]))
    ltac:(apply ar_left; [discriminate|vm_compute; reflexivity]).
  sr.
Qed.
