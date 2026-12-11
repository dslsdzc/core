(* Compose the three actual transfer jobs on the marked public source,
   then install the scratch-independent initial state of the interpreter. *)
From Stdlib Require Import List Bool PeanoNat ZArith.
From CoreGraphRice Require Import Base TM GraphRewrite NativeLengthParser
  NativeUnaryCompare NativeTaggedCopy NativeRuleLoop NativeSnapshotAction
  NativeRoundAssembler NativeRoundWindows NativeRoundPlans NativeRoundFields NativeRoundFast
  NativeTapeAssembly NativePublicBoot NativePublicBootProof NativePublicFirstRound NativeBootTransfers.
Import ListNotations.
Local Open Scope nat_scope.
Set Warnings "-abstract-large-number".

#[local] Ltac go m t := eapply cursor_steps_trans with (b:=m); [t|].
#[local] Ltac nf := repeat (rewrite rev_app_distr || rewrite rev_involutive ||
  rewrite rev_repeat || rewrite <- app_assoc || cbn [rev app]).
#[local] Ltac nf_in H := repeat (rewrite rev_app_distr in H || rewrite rev_involutive in H ||
  rewrite rev_repeat in H || rewrite <- app_assoc in H || cbn [rev app] in H).
#[local] Ltac ne := let E := fresh in intro E;
  repeat (apply app_eq_nil in E; destruct E as [_ E]); discriminate.
#[local] Ltac rr := cbn [L C hd tl]; apply b_right,input_move_sound;vm_compute;reflexivity.
#[local] Ltac ll := apply b_left;[ne|apply input_move_sound;vm_compute;reflexivity].
#[local] Ltac rail :=
  first [solve [apply Forall_nil] | assumption
    | solve [eapply rail_subset;[eassumption|vm_compute;reflexivity]]
    | solve [apply rail_repeat;vm_compute;tauto]
    | solve [apply Forall_app;split;rail]
    | solve [apply Forall_cons;[vm_compute;tauto|rail]]].
#[local] Ltac finite :=
  first [solve [cbn [In];tauto] | solve [vm_compute;tauto] | solve [unfold on_rail;rail]].
#[local] Ltac boot_job_sides :=
  cbn [p_job p_open p_close p_arm p_more p_last job_control
       job_mark job_copy job_return boot_row_job boot_start_job boot_data_job
       b_rows b_empty b_data paint]; nf; finite.

Section Transfers.
Context (q count padding : nat) (rows data : list nat) (older : list nat).
Hypotheses (Rows : src_ok rows) (Data : src_ok data).
Definition header_mark (long : bool) := if long then 56::repeat 28 padding++[57] else [57].
Definition bank_frame := rows++[12;29;41].
Definition state_frame := repeat 6 q++[7;8;17].
Definition old_bank := repeat 51 (length rows).
Definition old_q := repeat 52 q.
Definition old_x := repeat 53 (length data).
Definition q_and_count := repeat 6 q++45::repeat 6 count.
Definition after_q := 45::repeat 6 count++43::old_bank.
Definition source0 long :=
  42::q_and_count++43::rows++header_mark long++data++[40;8].
Definition source1 long :=
  42::q_and_count++43::old_bank++header_mark long++data++[40;8]++bank_frame.
Definition source2 long :=
  42::old_q++after_q++header_mark long++data++[40;8]++bank_frame++state_frame.
Definition source3 long :=
  old_q++after_q++header_mark long++old_x++[40;8]++bank_frame++state_frame++data++[9].

#[local] Ltac source_norm :=
  unfold source0,source1,source2,source3,header_mark,q_and_count,old_bank,old_q,old_x,
    after_q,bank_frame,state_frame,taking,took,paint in *;
  cbn [p_job p_open p_close p_arm p_more p_last job_control job_mark job_return
       boot_row_job boot_start_job boot_data_job b_rows b_empty b_data] in *;
  repeat (rewrite <- app_assoc in * || cbn [app tl] in *).

Lemma boot_row_returns : forall qtail,
  brun (Cursor 6204 (42::older) (repeat 6 q++45::qtail))
       (Cursor 6300 older (42::repeat 6 q++45::qtail)).
Proof.
  intro t. destruct q as [|n] eqn:E; cbn [repeat app].
  - change (brun (L 6204 (45::42::older) t) (L 6300 (42::older) (45::t))). ll.
  - change (brun (L 6204 (6::42::older) (repeat 6 n++45::t))
      (L 6300 (42::older) (6::repeat 6 n++45::t))). ll.
Qed.

Lemma public_rows_copied : forall long,
  brun (Cursor 6200 older (source0 long)) (Cursor 6300 older (source1 long)).
Proof.
  intro long.
  go (Cursor 6200 (42::older) (tl (source0 long))) ltac:(unfold source0;rr).
  assert (R : brun (Cursor 6200 (42::older) (tl (source0 long)))
    (Cursor 6204 (42::older) (tl (source1 long)))).
  { destruct long.
    - set (tail := repeat 28 padding++57::data++[40;8]).
      assert (T : brun
        (Cursor (job_control (p_job b_rows)) (job_return (p_job b_rows)::older) (taking b_rows q_and_count rows tail))
        (Cursor (job_control (p_job b_rows)+4) (job_return (p_job b_rows)::older) (took b_rows q_and_count rows tail))).
      { destruct (bootstrap_plans_certified b_rows ltac:(simpl;tauto)) as [A B].
        apply certified_boot_transfer; [exact A|exact B|..]; unfold tail,q_and_count; boot_job_sides. }
      unfold tail in T. source_norm. exact T.
    - set (tail := data++[40;8]).
      assert (T : brun
        (Cursor (job_control (p_job b_empty)) (job_return (p_job b_empty)::older) (taking b_empty q_and_count rows tail))
        (Cursor (job_control (p_job b_empty)+4) (job_return (p_job b_empty)::older) (took b_empty q_and_count rows tail))).
      { destruct (bootstrap_plans_certified b_empty ltac:(simpl;tauto)) as [A B].
        apply certified_boot_transfer; [exact A|exact B|..]; unfold tail,q_and_count; boot_job_sides. }
      unfold tail in T. source_norm. exact T. }
  eapply cursor_steps_trans; [exact R|].
  unfold source1,q_and_count. nf. apply boot_row_returns.
Qed.

Lemma public_start_copied : forall long,
  brun (Cursor 6300 older (source1 long)) (Cursor 6400 older (source2 long)).
Proof.
  intro long. set (bits := repeat 6 q).
  set (tail := repeat 6 count++43::old_bank++header_mark long++data++[40;8]++bank_frame).
  assert (Member : In boot_start_job boot_jobs) by (unfold boot_jobs; simpl;tauto).
  assert (B : on_rail bits [6]) by (apply rail_repeat;simpl;auto).
  assert (O : on_rail (45::tail) (asm_job_rail boot_start_job)).
  { unfold tail,old_bank,header_mark,bank_frame. destruct long;nf;finite. }
  unfold source1,q_and_count. nf. fold bits tail.
  go (Cursor 6301 (42::older) (bits++45::tail)) rr.
  go (Cursor 6301 (old_q++42::older) (45::tail++bits)) ltac:(
    pose proof (boot_copy_window boot_start_job bits (45::tail) [] (42::older) Member) as C;
    rewrite app_nil_r in C; cbn [app] in C;
    unfold bits in C; rewrite repeat_length in C; fold bits in C; unfold old_q;
    apply C; [exact B|exact O|constructor]).
  go (Cursor 6320 (45::old_q++42::older) (tail++bits)) rr.
  set (passed := old_q++[45]).
  assert (S : on_rail (tail++bits) assembly_alphabet).
  { unfold tail,old_bank,header_mark,bank_frame. destruct long;nf;finite. }
  assert (W : on_rail (passed++(tail++bits)++[7;8]) (without [42] assembly_alphabet)).
  { apply Forall_app. split.
    - unfold passed,old_q. apply Forall_app. split;
        [apply rail_repeat;vm_compute;tauto|constructor;[vm_compute;tauto|constructor]].
    - apply Forall_app. split.
      + apply Forall_app. split.
        * unfold tail,old_bank,header_mark,bank_frame. destruct long;nf;finite.
        * unfold bits. apply rail_repeat. vm_compute. tauto.
      + do 2 (constructor;[vm_compute;tauto|]). constructor. }
  assert (CW : ar_test_walk input_index 6320 GoRight assembly_alphabet = true)
    by (vm_compute;reflexivity).
  assert (RW : ar_test_walk input_index 6303 GoLeft (without [42] assembly_alphabet) = true)
    by (vm_compute;reflexivity).
  assert (Lits : literal_test input_index 6320 6303 [7;8] 17 = true)
    by (vm_compute;reflexivity).
  assert (Ret : bR 6303 42 6304 42) by (apply input_move_sound;vm_compute;reflexivity).
  pose proof (boot_suffix_returns
    6320 6303 6304 42 passed (tail++bits) [7;8] 17 older
    (boot_check_right_walk 6320 assembly_alphabet (tail++bits) CW S)
    (boot_literal_test_sound 6320 6303 [7;8] 17 Lits)
    (boot_check_left_walk 6303 (without [42] assembly_alphabet) (passed++(tail++bits)++[7;8]) RW W) Ret) as T.
  unfold passed, old_q in T. nf_in T. fold old_q in T.
  go (Cursor 6304 (42::older) (old_q++45::tail++bits++[7;8;17])) ltac:(exact T).
  unfold source2,state_frame,after_q,tail,old_q,bits. nf.
  destruct q as [|n] eqn:E; cbn [repeat app].
  all: match goal with |- ?rel {| cur_front := ?a::?r |} _ =>
    change (brun (L 6304 (a::42::older) r) (L 6400 (42::older) (a::r))); ll end.
Qed.

Lemma public_input_copied : forall long,
  brun (Cursor 6400 older (source2 long)) (Cursor 6404 (42::older) (source3 long)).
Proof.
  intro long.
  go (Cursor 6400 (42::older) (tl (source2 long))) ltac:(unfold source2;rr).
  destruct long.
  - set (pre := old_q++after_q++56::repeat 28 padding).
    set (tail := 8::bank_frame++state_frame).
    assert (T : brun
      (Cursor (job_control (p_job b_data)) (job_return (p_job b_data)::older) (taking b_data pre data tail))
      (Cursor (job_control (p_job b_data)+4) (job_return (p_job b_data)::older) (took b_data pre data tail))).
    { destruct (bootstrap_plans_certified b_data ltac:(simpl;tauto)) as [A B].
      apply certified_boot_transfer; [exact A|exact B|..];
        unfold pre,tail,old_q,after_q,old_bank,bank_frame,state_frame; boot_job_sides. }
    unfold pre,tail in T. source_norm. exact T.
  - set (pre := old_q++after_q).
    set (tail := 8::bank_frame++state_frame).
    assert (T : brun
      (Cursor (job_control (p_job b_data)) (job_return (p_job b_data)::older) (taking b_data pre data tail))
      (Cursor (job_control (p_job b_data)+4) (job_return (p_job b_data)::older) (took b_data pre data tail))).
    { destruct (bootstrap_plans_certified b_data ltac:(simpl;tauto)) as [A B].
      apply certified_boot_transfer; [exact A|exact B|..];
        unfold pre,tail,old_q,after_q,old_bank,bank_frame,state_frame; boot_job_sides. }
    unfold pre,tail in T. source_norm. exact T.
Qed.
End Transfers.
