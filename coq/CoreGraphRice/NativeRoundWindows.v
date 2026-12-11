(* Finite rule-table certificates instantiate the arbitrary-length copy
   theorem for every one of the six executable staging routines. *)
From Stdlib Require Import List Bool PeanoNat.
From CoreGraphRice Require Import Base TM GraphRewrite NativeLengthParser
  NativeRoundAssembler NativeRoundReentry NativeRoundFast.
Import ListNotations.
Local Open Scope nat_scope.

Definition asm_job_rail j := without [job_mark j] assembly_alphabet.
Definition asm_carry j a := job_control j + 10 + (if a =? 6 then 0 else 1).

Definition certify_copy_job idx j :=
  let q := job_control j in let mark := job_mark j in
  let rail := asm_job_rail j in
  forallb (fun a =>
    existsb (Nat.eqb a) rail &&
    move_test idx (q+1) a (asm_carry j a) mark GoRight &&
    move_test idx (asm_carry j a) 0 (q+2) a GoLeft &&
    forallb (fun b => move_test idx (asm_carry j a) b (asm_carry j a) b GoRight) rail)
    (job_copy j)
  && forallb (fun b => move_test idx (q+2) b (q+2) b GoLeft) rail
  && move_test idx (q+2) mark (q+1) mark GoRight.

Lemma every_copy_job_certified : forall j, In j jobs -> certify_copy_job driver_index j = true.
Proof.
  assert (C : forallb (certify_copy_job driver_index) jobs = true) by (vm_compute; reflexivity).
  now rewrite forallb_forall in C.
Qed.

Theorem native_concrete_assembly_window_copies : forall j xs gap out older,
  In j jobs ->
  Forall (fun a => In a (job_copy j)) xs ->
  Forall (fun a => In a (asm_job_rail j)) gap ->
  Forall (fun a => In a (asm_job_rail j)) out ->
  arun (Cursor (job_control j+1) older (xs++gap++out))
    (Cursor (job_control j+1) (repeat (job_mark j) (length xs)++older) (gap++out++xs)).
Proof.
  intros j xs gap out older I X G O.
  pose proof (every_copy_job_certified _ I) as C.
  unfold certify_copy_job in C.
  apply andb_true_iff in C as [C Resume].
  apply andb_true_iff in C as [Jobs Back].
  rewrite forallb_forall in Jobs, Back.
  eapply (native_assembly_window_copies (job_control j+1) (job_control j+2) (job_mark j)
    (asm_carry j) (fun a => In a (job_copy j)) (fun a => In a (asm_job_rail j)));
    try eassumption.
  - intros a A. specialize (Jobs a A).
    apply andb_true_iff in Jobs as [Jobs _].
    apply andb_true_iff in Jobs as [Jobs _].
    apply andb_true_iff in Jobs as [Within _].
    apply existsb_exists in Within as (b & B & Eq).
    now apply Nat.eqb_eq in Eq as ->.
  - intros a A. specialize (Jobs a A).
    apply andb_true_iff in Jobs as [Jobs _].
    apply andb_true_iff in Jobs as [Jobs _].
    apply andb_true_iff in Jobs as [_ M].
    now apply move_test_sound.
  - intros a b A B. specialize (Jobs a A).
    apply andb_true_iff in Jobs as [_ Carries].
    rewrite forallb_forall in Carries. now apply move_test_sound, Carries.
  - intros b B. now apply move_test_sound, Back.
  - intros a A. specialize (Jobs a A).
    apply andb_true_iff in Jobs as [Jobs _].
    apply andb_true_iff in Jobs as [_ Grow]. now apply move_test_sound.
  - now apply move_test_sound.
Qed.
