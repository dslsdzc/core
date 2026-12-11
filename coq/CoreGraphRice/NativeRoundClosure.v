(* Physical matched-round closure: no staged input is supplied by Coq
   between the first dispatcher and the next state-216 writeback. *)
From Stdlib Require Import List Bool PeanoNat.
From CoreGraphRice Require Import Base TM TMCode GraphRewrite Simulation NativeLengthParser
  NativeTaggedCopy NativeRuleFeed NativeRuleLoop TaggedRuleDispatch NativeSnapshotAction
  NativeRoundAssembler NativeRoundReentry NativeRoundProbe NativeRoundProbeLink NativeRoundFields
  NativeRoundCleanup NativeRoundSkip NativeRoundBand NativeRoundTerminal NativeLookupReturn.
Import ListNotations.
Local Open Scope nat_scope.
Set Warnings "-abstract-large-number".

Definition have_left (s : snapshot) := match snap_left s with [] => false | _::_ => true end.
Definition old51 s := repeat 51 (pred (length (tagged_nat (snap_state s)))).
Definition assemble_shape (layout : list nat -> list nat -> list nat -> list nat -> list nat ->
    list nat -> list nat -> list nat -> direction -> bool -> list nat -> list nat)
    s extra r :=
  layout (tagged_nat (snap_state s)) (left_run (snap_left s))
   (repeat 6 (snap_head s)) (tagged_values (snap_right s)) (rev extra)
   (repeat 6 (rule_next_state r)) (repeat 6 (rule_write_symbol r)) (selected_padding r)
   (rule_direction r) (have_left s) (old51 s).

#[local] Ltac norm := repeat (rewrite <- app_assoc || cbn [app]).
#[local] Ltac norm_in H := repeat (rewrite <- app_assoc in H || cbn [app] in H).

Lemma old51_starts : forall s,
  repeat 51 (length (tagged_nat (snap_state s))) = 51 :: old51 s.
Proof.
  intros s. unfold old51,tagged_nat. destruct (snap_state s); reflexivity.
Qed.

Lemma first_job_conforms : forall s extra r,
  first_job_done s extra r = assemble_shape frame1 s extra r.
Proof.
  intros s extra r.
  unfold first_job_done, assemble_shape, frame1,need_left,have_left,o1,
    first_job_close,first_job_tail,selected_marked,marked_direction,dclose.
  rewrite old51_starts. destruct (snap_left s), (rule_direction r);
  cbn [direction_eq_dec]; norm; reflexivity.
Qed.

Definition retired_body s extra r :=
  51 :: old51 s ++
    (if have_left s then 43 :: repeat 53 (length (left_run (snap_left s))) ++ [45] else [46]) ++
    repeat 54 (length (repeat 6 (snap_head s))) ++ 44 ::
    repeat 56 (length (tagged_values (snap_right s))) ++ 47 ::
    rev extra ++ 31 :: repeat 52 (length (repeat 6 (rule_next_state r))) ++ 48 ::
    repeat 55 (length (repeat 6 (rule_write_symbol r))) ++
    marked_direction (rule_direction r) :: selected_padding r.

Lemma shadow_keeps_tags : forall xs, src_ok xs -> map shadow_byte xs = xs.
Proof.
  intros xs X. induction X as [|a xs A X IH]; [reflexivity|].
  apply src_two in A. destruct A as [-> | ->]; cbn [shadow_byte map]; now rewrite IH.
Qed.

Lemma emit_left_exact : forall s,
  left_output (left_run (snap_left s)) (have_left s) =
    tagged_values (rev (snap_left s)) ++ [25].
Proof.
  intros s. unfold have_left. destruct (snap_left s) as [|a xs] eqn:E.
  - reflexivity.
  - pose proof (native_left_cut_split (a::xs)) as L.
    cbn [left_prefix old_cut] in L. inversion L as [L'].
    unfold left_output. cbn [rev]. rewrite L'. unfold left_run. norm. reflexivity.
Qed.

Lemma final_job_conforms : forall s extra r,
  assemble_shape frame6 s extra r =
    42 :: retired_body s extra r ++ 40 :: map shadow_byte (0::0::staged_snapshot s r).
Proof.
  intros s extra r.
  unfold assemble_shape,frame6,left_painted,dclose,retired_body.
  unfold o6,o5,o4,o3,o2,o1. rewrite emit_left_exact.
  set (Q := tagged_nat (snap_state s)).
  set (N := tagged_nat (rule_next_state r)).
  set (X := tagged_values (rev (snap_left s))).
  set (H := repeat 6 (snap_head s)).
  set (Y := head_block (motion_mark (rule_direction r)) (rule_write_symbol r)).
  set (R := tagged_values (snap_right s)).
  assert (E : 0::0::staged_snapshot s r =
    [0;0]++Q++[27]++N++[0;8]++X++[25]++H++[26]++Y++R++[9]).
  { unfold staged_snapshot. fold Q N X H Y R. norm. reflexivity. }
  rewrite E. unfold Q,N,X,H,Y,R,head_block.
  repeat rewrite map_app.
  rewrite (shadow_keeps_tags _ (tagged_one_ok (snap_state s))),
          (shadow_keeps_tags _ (tagged_one_ok (rule_next_state r))),
          (shadow_keeps_tags _ (tagged_values_src_ok (rev (snap_left s)))),
          (shadow_keeps_tags _ (tagged_values_src_ok (snap_right s))),
          (shadow_keeps_tags _ (tag_sixes (snap_head s))),
          (shadow_keeps_tags _ (tag_sixes (rule_write_symbol r))).
  unfold dbyte,marked_direction,motion_mark,tagged_nat.
  destruct (rule_direction r); cbn [direction_eq_dec map shadow_byte Nat.eqb]; norm; reflexivity.
Qed.

Lemma final_body_retires : forall s extra r,
  lookup_scratch_ok extra -> ar_dirty (42::retired_body s extra r).
Proof.
  intros s extra r S. unfold ar_dirty, retired_body.
  assert (Inc : forall xs, lookup_scratch_ok xs ->
    Forall (fun a => In a (without [40] assembly_alphabet)) xs).
  { intros xs X. eapply Forall_impl; [|exact X].
    intros a A. cbn [lookup_scratch_alphabet In] in A.
    repeat (destruct A as [<-|A]; [vm_compute; tauto|]); contradiction. }
  assert (Pad : Forall (fun a => In a (without [40] assembly_alphabet)) (selected_padding r)).
  { eapply Forall_impl; [|apply padding_probe_tags].
    intros a A. cbn [In] in A.
    destruct A as [<-|[<-|[<-|[]]]]; vm_compute; tauto. }
  assert (T : Forall (fun a => In a (without [40] assembly_alphabet)) (rev extra))
    by (apply Forall_rev, Inc; exact S).
  destruct (have_left s),(rule_direction r); cbn [marked_direction direction_eq_dec]; norm;
  repeat first
    [assumption
    |solve [apply rail_repeat; vm_compute; tauto]
    |solve [unfold old51; apply rail_repeat; vm_compute; tauto]
    |apply Forall_app; split
    |constructor; [vm_compute;tauto|]
    |constructor].
Qed.

Theorem native_matched_frame_reenters : forall s r extra n bank,
  lookup_scratch_ok extra ->
  exists dead,
    cursor_steps native_round_interpreter
      (Cursor 1805 (29::repeat 28 n++12::bank) (return_frame s extra (Some r)))
      (Cursor 216 (repeat 28 dead++12::bank) (0::0::staged_snapshot s r)).
Proof.
  intros s r extra n bank Safe.
  exists (S (length (repeat 28 n++29::42::retired_body s extra r))).
  eapply cursor_steps_trans; [exact (native_matched_round_reaches_second_job _ _ _ _ Safe)|].
  apply native_assembler_link_transparent. rewrite first_job_conforms.
  eapply cursor_steps_trans with
    (b:=Cursor 5704 (29::repeat 28 n++12::bank) (assemble_shape frame6 s extra r)).
  - unfold assemble_shape.
    apply native_run_remaining_five_jobs.
    + apply tagged_one_ok.
    + apply left_run_src.
    + apply Forall_forall. intros a A. apply repeat_spec in A. subst. simpl;tauto.
    + apply tagged_values_src_ok.
    + now apply Forall_rev.
    + apply Forall_forall. intros a A. apply repeat_spec in A. subst. simpl;tauto.
    + apply Forall_forall. intros a A. apply repeat_spec in A. subst. simpl;tauto.
    + apply padding_probe_tags.
    + unfold old51. apply Forall_forall. intros a A. apply repeat_spec in A. subst. simpl;tauto.
    + exact certified_skip_left_after_origin.
  - rewrite final_job_conforms. apply native_after_last_job_returns.
    now apply final_body_retires.
Qed.

Theorem native_one_round_reenters_or_exhausts : forall s applied rules dead older,
  let t := rule_result s applied in
  match find_rule rules (snap_state t) (snap_head t) with
  | Some chosen => exists next_dead,
      cursor_steps native_round_interpreter
        (banded_writeback s applied rules dead older)
        (banded_writeback t chosen rules next_dead older)
  | None => exists n extra,
      cursor_steps native_round_interpreter
        (banded_writeback s applied rules dead older)
        (Cursor 4910
          (29::repeat 28 n++12::rev (raw_rule_cells rules)++8::older)
          (return_frame t extra None))
  end.
Proof.
  intros s applied rules dead older t.
  destruct (native_interpreter_preserves_banded_lookup s applied rules dead older)
    as (n & extra & Safe & R).
  fold t in R.
  destruct (find_rule rules (snap_state t) (snap_head t)) as [chosen|].
  - destruct (native_matched_frame_reenters t chosen extra n
      (rev (raw_rule_cells rules)++8::older) Safe) as (next_dead & Continue).
    exists next_dead. eapply cursor_steps_trans; eassumption.
  - exists n,extra. eapply cursor_steps_trans; [exact R|].
    now apply native_exhaustion_keeps_final_configuration.
Qed.
