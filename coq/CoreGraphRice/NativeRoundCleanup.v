(* Resume from the last verified copy job, find the physical permanent
   bank fence, then invoke the native retirement/materialization pass. *)
From Stdlib Require Import List PeanoNat.
From CoreGraphRice Require Import Base GraphRewrite NativeLengthParser NativeUnaryCompare
  NativeSnapshotAction NativeRoundAssembler NativeRoundReentry.
Import ListNotations.
Local Open Scope nat_scope.
Set Warnings "-abstract-large-number".

#[local] Ltac go m t := eapply cursor_steps_trans with (b:=m); [t|].
#[local] Ltac arl := apply ar_left; [discriminate|vm_compute;reflexivity].

Theorem native_after_last_job_returns : forall s r dirty retired bank,
  ar_dirty (42::dirty) ->
  arun
    (Cursor 5704 (29::repeat 28 retired++12::bank)
      (42::dirty++40::map shadow_byte (0::0::staged_snapshot s r)))
    (Cursor 216 (repeat 28 (S (length (repeat 28 retired++29::42::dirty)))++12::bank)
      (0::0::staged_snapshot s r)).
Proof.
  intros s r dirty retired bank Safe.
  set (wire := map shadow_byte (0::0::staged_snapshot s r)).
  set (arena := repeat 28 retired).
  set (tail := dirty++40::wire).
  go (L 5800 (29::arena++12::bank) (42::tail)) ltac:(
    change (arun (L 5704 (42::29::arena++12::bank) tail)
      (L 5800 (29::arena++12::bank) (42::tail))); arl).
  go (L 5801 (arena++12::bank) (29::42::tail)) ltac:(
    apply ar_left; [destruct arena; discriminate|vm_compute;reflexivity]).
  go (L 5801 (12::bank) (arena++29::42::tail)) ltac:(
    unfold arena; rewrite <- (rev_repeat retired 28) at 2;
    apply ar_left_forall; [discriminate|];
    induction retired; constructor; [vm_compute;reflexivity|exact IHretired]).
  go (Cursor 5802 (12::bank) (arena++29::42::tail)) ltac:(
    cbn [L C hd tl]; apply ar_right; vm_compute; reflexivity).
  assert (D : ar_dirty (arena++29::42::dirty)).
  { apply Forall_app. split.
    - unfold arena. apply Forall_forall. intros a A. apply repeat_spec in A.
      subst. vm_compute. tauto.
    - constructor; [vm_compute; tauto|exact Safe]. }
  pose proof (native_cleanup_prepared_snapshot s r (arena++29::42::dirty) bank D) as Run.
  fold wire in Run. unfold tail.
  repeat (rewrite <- app_assoc in Run || cbn [app] in Run).
  exact Run.
Qed.
