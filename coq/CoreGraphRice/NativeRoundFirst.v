(* The first concrete staging job copies the old state from the marked
   configuration and appends the required field separator. *)
From Stdlib Require Import List Bool PeanoNat.
From CoreGraphRice Require Import Base GraphRewrite NativeLengthParser
  NativeUnaryCompare NativeTaggedCopy NativeSnapshotAction NativeRoundAssembler
  NativeRoundReentry NativeRoundWindows NativeRoundDriver.
Import ListNotations.
Local Open Scope nat_scope.
Set Warnings "-abstract-large-number".

Definition job_old_state := Assemble 5200 42 51 [42] [6;7]
  [(43,[27]);(46,[27])] [].
Definition first_tail_ok xs :=
  Forall (fun a => In a (without [42;51] assembly_alphabet)) xs.

#[local] Ltac go m t := eapply cursor_steps_trans with (b:=m); [t|].
#[local] Ltac norm := repeat (rewrite rev_app_distr || rewrite rev_involutive ||
  rewrite rev_repeat || rewrite <- app_assoc || cbn [rev app]).
#[local] Ltac rr := cbn [L C hd tl]; apply ar_right; vm_compute; reflexivity.

Theorem native_first_state_job : forall value close tail older,
  (close = 43 \/ close = 46) -> first_tail_ok tail ->
  arun (Cursor 5200 (29::older) (42::tagged_nat value ++ close::tail))
    (Cursor 5300 (29::older)
      (42::repeat 51 (length (tagged_nat value))++close::tail++tagged_nat value++[27])).
Proof.
  intros value close tail older Close Tail.
  set (bytes := tagged_nat value).
  set (frontier := repeat 51 (length bytes)).
  set (read := if close =? 43 then 5220 else 5228).
  assert (I : In job_old_state jobs) by (now left).
  assert (B : src_ok bytes) by apply tagged_one_ok.
  go (Cursor 5201 (42::29::older) (bytes++close::tail)) rr.
  go (Cursor 5201 (frontier++42::29::older) (close::tail++bytes)) ltac:(
    pose proof (native_concrete_assembly_window_copies job_old_state
      bytes (close::tail) [] (42::29::older) I) as C;
    cbn [job_control job_copy job_mark] in C;
    rewrite app_nil_r in C; cbn [app] in C; fold frontier in C;
    apply C; [exact B| |constructor];
    constructor; [destruct Close as [-> | ->]; vm_compute; tauto|];
    eapply Forall_impl; [|exact Tail]; intros a A; vm_compute in A |- *; tauto).
  set (passed := frontier++[close]).
  go (Cursor read (rev passed++42::29::older) (tail++bytes)) ltac:(
    unfold passed,frontier; norm;
    destruct Close as [-> | ->]; unfold read; rr).
  assert (X : first_tail_ok (tail++bytes)).
  { apply Forall_app. split; [exact Tail|].
    eapply Forall_impl; [|exact B]. intros a A. apply src_two in A.
    destruct A as [-> | ->]; vm_compute; tauto. }
  assert (Carry : Forall (fun a => arR read a read a) (tail++bytes)).
  { eapply Forall_impl; [|exact X]. intros a A. vm_compute in A.
    destruct Close as [-> | ->]; unfold read;
    repeat (destruct A as [<-|A]; [vm_compute;reflexivity|]); contradiction. }
  assert (Lit : literal_writer read 5203 [] 27).
  { constructor. destruct Close as [-> | ->]; vm_compute; reflexivity. }
  assert (Back : Forall (fun a => arL 5203 a 5203 a) (passed++(tail++bytes)++[])).
  { rewrite app_nil_r. unfold passed. rewrite <- app_assoc. apply Forall_app. split.
    - apply Forall_forall. intros a A. unfold frontier in A.
      apply repeat_spec in A. subst. vm_compute; reflexivity.
    - cbn [app]. constructor.
      + destruct Close as [-> | ->]; vm_compute; reflexivity.
      + eapply Forall_impl; [|exact X]. intros a A. vm_compute in A.
        repeat (destruct A as [<-|A]; [vm_compute;reflexivity|]); contradiction. }
  go (Cursor 5204 (42::29::older) (passed++(tail++bytes)++[]++[27]))
    ltac:(apply (native_literal_suffix_returns read 5203 5204 42 passed (tail++bytes) [] 27 (29::older));
      [exact Carry|exact Lit|exact Back|vm_compute;reflexivity]).
  unfold passed. norm. unfold frontier.
  destruct bytes as [|a xs] eqn:Eq.
  - apply ar_left; [discriminate|destruct Close as [-> | ->]; vm_compute; reflexivity].
  - apply ar_left; [discriminate|vm_compute; reflexivity].
Qed.
