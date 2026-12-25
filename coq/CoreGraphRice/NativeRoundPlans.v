(* Finite certificates for dispatcher/constant-writer paths. Verification
   uses first-match lookup on the very same graph table as the runtime. *)
From Stdlib Require Import List Bool PeanoNat NArith.
From CoreGraphRice Require Import Base GraphRewrite NativeLengthParser NativeUnaryCompare
  NativeRoundAssembler NativeRoundReentry NativeRoundWindows NativeRoundDriver NativeRoundFast.
Import ListNotations.
Local Open Scope nat_scope.
Set Warnings "-abstract-large-number".

Fixpoint literal_test idx q back pre last :=
  match pre with
  | [] => move_test idx q 0 back last GoLeft
  | a::xs => move_test idx q 0 (S q) a GoRight && literal_test idx (S q) back xs last
  end.
Lemma literal_test_sound : forall q back pre last,
  literal_test driver_index q back pre last = true -> literal_writer q back pre last.
Proof.
  intros q back pre. revert q. induction pre as [|a xs IH]; intros q last H.
  - constructor. now apply move_test_sound.
  - cbn [literal_test] in H. apply andb_true_iff in H as [A B].
    apply literal_cons with (k:=S q); [now apply move_test_sound|now apply IH].
Qed.

Definition seek_rail j :=
  without (job_open j ++ map fst (job_skip j)) assembly_alphabet.
Definition return_rail j := without [job_return j] assembly_alphabet.
Definition on_rail (xs rail : list nat) := Forall (fun a => In a rail) xs.
Definition ar_test_walk idx q d rail :=
  forallb (fun a => move_test idx q a q a d) rail.
Lemma check_right_walk : forall q rail xs,
  ar_test_walk driver_index q GoRight rail = true ->
  on_rail xs rail -> Forall (fun a => arR q a q a) xs.
Proof.
  intros q rail xs Check On. unfold ar_test_walk in Check. rewrite forallb_forall in Check.
  eapply Forall_impl; [|exact On]. intros a A. now apply move_test_sound, Check.
Qed.
Lemma check_left_walk : forall q rail xs,
  ar_test_walk driver_index q GoLeft rail = true ->
  on_rail xs rail -> Forall (fun a => arL q a q a) xs.
Proof.
  intros q rail xs Check On. unfold ar_test_walk in Check. rewrite forallb_forall in Check.
  eapply Forall_impl; [|exact On]. intros a A. now apply move_test_sound, Check.
Qed.

Record take_plan := TakePlan {
  p_job : assembly_job; p_open : nat; p_close : nat; p_arm : nat;
  p_more : list nat; p_last : nat
}.
Definition check_take idx p :=
  let j := p_job p in let q := job_control j in
  ar_test_walk idx q GoRight (seek_rail j) &&
  move_test idx q (p_open p) (q+1) (p_open p) GoRight &&
  move_test idx (q+1) (p_close p) (p_arm p) (p_close p) GoRight &&
  ar_test_walk idx (p_arm p) GoRight assembly_alphabet &&
  literal_test idx (p_arm p) (q+3) (p_more p) (p_last p) &&
  ar_test_walk idx (q+3) GoLeft (return_rail j) &&
  move_test idx (q+3) (job_return j) (q+4) (job_return j) GoRight.

Definition paint j (xs : list nat) := repeat (job_mark j) (length xs).
Definition took p prefix bits tail :=
  prefix ++ p_open p :: paint (p_job p) bits ++ p_close p :: tail ++ bits ++ p_more p ++ [p_last p].
Definition taking p prefix bits tail := prefix ++ p_open p :: bits ++ p_close p :: tail.

Theorem certified_actual_job : forall p prefix bits tail old,
  check_take driver_index p = true ->
  In (p_job p) jobs ->
  on_rail prefix (seek_rail (p_job p)) ->
  on_rail bits (job_copy (p_job p)) ->
  In (p_close p) (asm_job_rail (p_job p)) ->
  on_rail tail (asm_job_rail (p_job p)) ->
  on_rail (tail++bits) assembly_alphabet ->
  on_rail (prefix ++ p_open p :: paint (p_job p) bits ++
    p_close p :: (tail++bits) ++ p_more p) (return_rail (p_job p)) ->
  arun (Cursor (job_control (p_job p)) (job_return (p_job p)::old)
          (taking p prefix bits tail))
       (Cursor (job_control (p_job p)+4) (job_return (p_job p)::old)
          (took p prefix bits tail)).
Proof.
  intros p prefix bits tail old C J P B K T A R.
  unfold check_take in C.
  apply andb_true_iff in C as [C Return].
  apply andb_true_iff in C as [C Back].
  apply andb_true_iff in C as [C Lit].
  apply andb_true_iff in C as [C Carry].
  apply andb_true_iff in C as [C Select].
  apply andb_true_iff in C as [Seek Open].
  unfold taking,took,paint.
  pose proof (native_assembly_job_success (p_job p) (p_open p) (p_close p) (p_arm p)
    (job_control (p_job p)+4) (job_return (p_job p)) old prefix bits tail []
    (p_more p) (p_last p)) as F.
  rewrite !app_nil_r in F. apply F; try assumption; try constructor.
  - eapply check_right_walk; eassumption.
  - now apply move_test_sound.
  - now apply move_test_sound.
  - eapply check_right_walk; eassumption.
  - now apply literal_test_sound.
  - eapply check_left_walk; eassumption.
  - now apply move_test_sound.
Qed.

Definition jnext := Assemble 5300 42 52 [31] [6] [(48,[7;41;8])] [].
Definition jleft := Assemble 5400 42 53 [43] [6;7] [(45,[7;25])] [(46,[25])].
Definition jhead := Assemble 5500 42 54 [45;46] [6] [(44,[26])] [].
Definition jwrite := Assemble 5600 42 55 [48] [6] [(49,[17]);(50,[18])] [].
Definition jright := Assemble 5700 29 56 [44] [6;7] [(47,[9])] [].
Definition pnext := TakePlan jnext 31 48 5320 [7;41] 8.
Definition pleft := TakePlan jleft 43 45 5420 [7] 25.
Definition phead_left := TakePlan jhead 45 44 5520 [] 26.
Definition phead_empty := TakePlan jhead 46 44 5520 [] 26.
Definition pwrite_left := TakePlan jwrite 48 49 5620 [] 17.
Definition pwrite_right := TakePlan jwrite 48 50 5628 [] 18.
Definition pright := TakePlan jright 44 47 5720 [] 9.

Lemma take_plans_certified : forall p,
  In p [pnext;pleft;phead_left;phead_empty;pwrite_left;pwrite_right;pright] ->
  check_take driver_index p = true /\ In (p_job p) jobs.
Proof.
  assert (C : forallb (check_take driver_index)
    [pnext;pleft;phead_left;phead_empty;pwrite_left;pwrite_right;pright] = true)
    by (vm_compute; reflexivity).
  intros p I. split.
  - rewrite forallb_forall in C. now apply C.
  - cbn [In] in I. repeat (destruct I as [<-|I]; [unfold jobs; simpl; tauto|]); contradiction.
Qed.

Definition origin_plans := [pnext;pleft;phead_left;phead_empty;pwrite_left;pwrite_right].
Definition gate_test idx p :=
  let q := job_control (p_job p) in
  move_test idx q 42 q 42 GoRight &&
  move_test idx (q+4) 51 (q+100) 51 GoLeft &&
  (job_return (p_job p) =? 42).
Lemma origin_gates_certified : forall p,
  In p origin_plans ->
  arR (job_control (p_job p)) 42 (job_control (p_job p)) 42 /\
  arL (job_control (p_job p)+4) 51 (job_control (p_job p)+100) 51 /\
  job_return (p_job p) = 42.
Proof.
  assert (C : forallb (gate_test driver_index) origin_plans = true)
    by (vm_compute; reflexivity).
  intros p I. rewrite forallb_forall in C. specialize (C p I). unfold gate_test in C.
  apply andb_true_iff in C as [G Fence].
  apply andb_true_iff in G as [Before After].
  repeat split; [now apply move_test_sound|now apply move_test_sound|now apply Nat.eqb_eq].
Qed.

Theorem certified_take_after_origin : forall p pre bits tail past,
  In p [pnext;pleft;phead_left;phead_empty;pwrite_left;pwrite_right] ->
  on_rail (51::pre) (seek_rail (p_job p)) ->
  on_rail bits (job_copy (p_job p)) ->
  In (p_close p) (asm_job_rail (p_job p)) ->
  on_rail tail (asm_job_rail (p_job p)) ->
  on_rail (tail++bits) assembly_alphabet ->
  on_rail (51::pre ++ p_open p :: paint (p_job p) bits ++
    p_close p :: (tail++bits) ++ p_more p) (return_rail (p_job p)) ->
  arun (Cursor (job_control (p_job p)) past (42::taking p (51::pre) bits tail))
       (Cursor (job_control (p_job p)+100) past (42::took p (51::pre) bits tail)).
Proof.
  intros p pre bits tail past I P B End Tail S Rewind.
  destruct (origin_gates_certified p I) as (Enter & Reset & Fence).
  assert (J : In p [pnext;pleft;phead_left;phead_empty;pwrite_left;pwrite_right;pright]).
  { cbn [In] in I |- *. tauto. }
  destruct (take_plans_certified p J) as [Check Member].
  eapply cursor_steps_trans; [exact (ar_right _ _ _ _ _ _ Enter)|].
  pose proof (certified_actual_job p (51::pre) bits tail past Check Member P B End Tail S Rewind) as R.
  rewrite Fence in R.
  eapply cursor_steps_trans; [exact R|].
  change (arun
    (L (job_control (p_job p)+4) (51::42::past)
      (pre ++ p_open p :: paint (p_job p) bits ++ p_close p :: tail ++ bits ++ p_more p ++ [p_last p]))
    (L (job_control (p_job p)+100) (42::past) (took p (51::pre) bits tail))).
  now apply ar_left; [discriminate|].
Qed.
