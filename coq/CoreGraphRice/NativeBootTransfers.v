(* Instantiate the shared tape assembly proof for each public bootstrap
   transfer. Each certificate checks the actual installed table and
   remains valid for arbitrary-length source regions. *)
From Stdlib Require Import List Bool PeanoNat.
From CoreGraphRice Require Import Base TM GraphRewrite NativeLengthParser
  NativeUnaryCompare NativeTaggedCopy NativeRoundAssembler NativeRoundFast NativeRoundWindows
  NativeRoundPlans NativeTapeAssembly NativePublicBoot NativePublicBootProof.
Import ListNotations.
Local Open Scope nat_scope.
Set Warnings "-abstract-large-number".

#[local] Ltac go m t := eapply cursor_steps_trans with (b:=m); [t|].
#[local] Ltac norm :=
  repeat (rewrite rev_app_distr || rewrite rev_involutive || rewrite rev_repeat ||
    rewrite <- app_assoc || cbn [rev app]).
Lemma every_boot_copy_certified : forall j, In j boot_jobs -> certify_copy_job input_index j = true.
Proof.
  assert (C : forallb (certify_copy_job input_index) boot_jobs = true) by (vm_compute; reflexivity).
  now rewrite forallb_forall in C.
Qed.

Theorem boot_copy_window : forall j xs gap out older,
  In j boot_jobs ->
  Forall (fun a => In a (job_copy j)) xs ->
  Forall (fun a => In a (asm_job_rail j)) gap ->
  Forall (fun a => In a (asm_job_rail j)) out ->
  brun (Cursor (job_control j+1) older (xs++gap++out))
    (Cursor (job_control j+1) (repeat (job_mark j) (length xs)++older) (gap++out++xs)).
Proof.
  intros j xs gap out older I X G O.
  pose proof (every_boot_copy_certified _ I) as C.
  unfold certify_copy_job in C.
  apply andb_true_iff in C as [C Resume].
  apply andb_true_iff in C as [Jobs Back].
  rewrite forallb_forall in Jobs, Back.
  eapply (t_window_copies native_public_input_interpreter (job_control j+1) (job_control j+2) (job_mark j)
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
    now apply input_move_sound.
  - intros a b A B. specialize (Jobs a A).
    apply andb_true_iff in Jobs as [_ Carries].
    rewrite forallb_forall in Carries. now apply input_move_sound, Carries.
  - intros b B. now apply input_move_sound, Back.
  - intros a A. specialize (Jobs a A).
    apply andb_true_iff in Jobs as [Jobs _].
    apply andb_true_iff in Jobs as [_ Grow]. now apply input_move_sound.
  - now apply input_move_sound.
Qed.

Theorem boot_job_run : forall j opening closing arm destination
  fence old prefix bits gap out more last,
  In j boot_jobs ->
  Forall (fun a => bR (job_control j) a (job_control j) a) prefix ->
  bR (job_control j) opening (job_control j+1) opening ->
  Forall (fun a => In a (job_copy j)) bits ->
  In closing (asm_job_rail j) ->
  Forall (fun a => In a (asm_job_rail j)) gap ->
  Forall (fun a => In a (asm_job_rail j)) out ->
  bR (job_control j+1) closing arm closing ->
  Forall (fun a => bR arm a arm a) (gap++out++bits) ->
  t_literal_writer native_public_input_interpreter arm (job_control j+3) more last ->
  Forall (fun a => bL (job_control j+3) a (job_control j+3) a)
    (prefix++opening::repeat (job_mark j) (length bits)++
      closing::(gap++out++bits)++more) ->
  bR (job_control j+3) fence destination fence ->
  brun (Cursor (job_control j) (fence::old)
          (prefix++opening::bits++closing::gap++out))
       (Cursor destination (fence::old)
          (prefix++opening::repeat (job_mark j) (length bits)++
            closing::gap++out++bits++more++[last])).
Proof.
  intros j opening closing arm destination fence old prefix bits gap out more last
    J S A B K G O Select Carry Lit Back Return.
  set (origin := rev prefix++fence::old).
  go (Cursor (job_control j) origin (opening::bits++closing::gap++out))
    ltac:(now apply t_seek_same).
  go (Cursor (job_control j+1) (opening::origin) (bits++closing::gap++out))
    ltac:(now apply b_right).
  assert (OK : Forall (fun a => In a (asm_job_rail j)) (closing::gap))
    by now constructor.
  go (Cursor (job_control j+1) (repeat (job_mark j) (length bits)++opening::origin)
    (closing::gap++out++bits)) ltac:(
    change (brun (Cursor (job_control j+1) (opening::origin) (bits++(closing::gap)++out))
      (Cursor (job_control j+1) (repeat (job_mark j) (length bits)++opening::origin)
        ((closing::gap)++out++bits)));
    now apply boot_copy_window).
  set (passed := prefix++opening::repeat (job_mark j) (length bits)++[closing]).
  go (Cursor arm (rev passed++fence::old) (gap++out++bits)) ltac:(
    replace (rev passed++fence::old) with
      (closing::repeat (job_mark j) (length bits)++opening::origin)
      by (unfold passed,origin;norm;reflexivity);
    now apply b_right).
  pose proof (t_suffix_returns native_public_input_interpreter arm (job_control j+3) destination fence passed (gap++out++bits)
    more last old Carry Lit) as F.
  unfold passed in F.
  repeat (rewrite <- app_assoc in F || cbn [app] in F).
  repeat (rewrite <- app_assoc in Back || cbn [app] in Back).
  norm. eapply F; eassumption.
Qed.

Lemma boot_literal_test_sound : forall q back pre last,
  literal_test input_index q back pre last = true -> t_literal_writer native_public_input_interpreter q back pre last.
Proof.
  intros q back pre. revert q. induction pre as [|a xs IH]; intros q last H.
  - constructor. now apply input_move_sound.
  - cbn [literal_test] in H. apply andb_true_iff in H as [A B].
    apply t_literal_cons with (k:=S q); [now apply input_move_sound|now apply IH].
Qed.

Lemma boot_check_right_walk : forall q rail xs,
  ar_test_walk input_index q GoRight rail = true ->
  on_rail xs rail -> Forall (fun a => bR q a q a) xs.
Proof.
  intros q rail xs Check On. unfold ar_test_walk in Check. rewrite forallb_forall in Check.
  eapply Forall_impl; [|exact On]. intros a A. now apply input_move_sound, Check.
Qed.
Lemma boot_check_left_walk : forall q rail xs,
  ar_test_walk input_index q GoLeft rail = true ->
  on_rail xs rail -> Forall (fun a => bL q a q a) xs.
Proof.
  intros q rail xs Check On. unfold ar_test_walk in Check. rewrite forallb_forall in Check.
  eapply Forall_impl; [|exact On]. intros a A. now apply input_move_sound, Check.
Qed.

Theorem certified_boot_transfer : forall p prefix bits tail old,
  check_take input_index p = true ->
  In (p_job p) boot_jobs ->
  on_rail prefix (seek_rail (p_job p)) ->
  on_rail bits (job_copy (p_job p)) ->
  In (p_close p) (asm_job_rail (p_job p)) ->
  on_rail tail (asm_job_rail (p_job p)) ->
  on_rail (tail++bits) assembly_alphabet ->
  on_rail (prefix ++ p_open p :: paint (p_job p) bits ++
    p_close p :: (tail++bits) ++ p_more p) (return_rail (p_job p)) ->
  brun (Cursor (job_control (p_job p)) (job_return (p_job p)::old)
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
  pose proof (boot_job_run (p_job p) (p_open p) (p_close p) (p_arm p)
    (job_control (p_job p)+4) (job_return (p_job p)) old prefix bits tail []
    (p_more p) (p_last p)) as F.
  rewrite !app_nil_r in F. apply F; try assumption; try constructor.
  - eapply boot_check_right_walk; eassumption.
  - now apply input_move_sound.
  - now apply input_move_sound.
  - eapply boot_check_right_walk; eassumption.
  - now apply boot_literal_test_sound.
  - eapply boot_check_left_walk; eassumption.
  - now apply input_move_sound.
Qed.


Definition boot_row_job :=
  Assemble 6200 42 51 [43] [6;7] [(56,[12;29;41]); (57,[12;29;41])] [].
Definition boot_start_job := Assemble 6300 42 52 [42] [6] [(45,[7;8;17])] [].
Definition boot_data_job := Assemble 6400 42 53 [57] [6;7] [(40,[9])] [].
Definition b_rows := TakePlan boot_row_job 43 56 6220 [12;29] 41.
Definition b_empty := TakePlan boot_row_job 43 57 6228 [12;29] 41.
Definition b_data := TakePlan boot_data_job 57 40 6420 [] 9.
Definition parser_plans := [b_rows;b_empty;b_data].
Lemma bootstrap_plans_certified : forall p, In p parser_plans ->
  check_take input_index p = true /\ In (p_job p) boot_jobs.
Proof.
  assert (C : forallb (check_take input_index) parser_plans = true) by (vm_compute;reflexivity).
  intros p I. split.
  - rewrite forallb_forall in C. now apply C.
  - unfold parser_plans in I. cbn [In] in I.
    repeat (destruct I as [<-|I]; [unfold boot_jobs; simpl;tauto|]);contradiction.
Qed.

Local Opaque native_public_input_interpreter.
Lemma boot_suffix_returns : forall q back next fence passed before more last old,
  Forall (fun a => bR q a q a) before ->
  t_literal_writer native_public_input_interpreter q back more last ->
  Forall (fun a => bL back a back a) (passed++before++more) ->
  bR back fence next fence ->
  brun (Cursor q (rev passed++fence::old) before)
       (Cursor next (fence::old) (passed++before++more++[last])).
Proof.
  intros q back next fence passed before more last old R W Lf E.
  exact (t_suffix_returns native_public_input_interpreter q back next fence
    passed before more last old R W Lf E).
Qed.
