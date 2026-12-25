(* The physical window locator applies to the actual interpreter's next
   selected rule, including repeated lookup on arbitrarily old arenas. *)
From Stdlib Require Import List Bool PeanoNat.
From CoreGraphRice Require Import Base TM GraphRewrite Simulation NativeLengthParser
  NativeRuleLoop NativeRoundAssembler NativeRoundBand NativeRoundProbe NativeRoundTerminal
  NativeLookupReturn NativeRoundFirst NativeRoundReentry NativeTaggedCopy NativeRuleFeed.
Import ListNotations.
Local Open Scope nat_scope.
Set Warnings "-abstract-large-number".

Theorem native_round_exact_probe_dispatch : forall s applied rules dead older,
  let t := rule_result s applied in
  exists n extra,
    cursor_steps native_round_interpreter (banded_writeback s applied rules dead older)
      (let past := 29 :: repeat 28 n ++ 12 :: rev (raw_rule_cells rules) ++ 8 :: older in
       match find_rule rules (snap_state t) (snap_head t) with
       | Some chosen => Cursor 5200 past (prepared_assembly t extra chosen)
       | None => Cursor 4910 past (return_frame t extra None)
       end).
Proof.
  intros s applied rules dead older t.
  destruct (native_interpreter_preserves_banded_lookup s applied rules dead older)
    as (n & extra & Safe & Native).
  exists n, extra.
  fold t in Native.
  eapply cursor_steps_trans; [exact Native|].
  destruct (find_rule rules (snap_state t) (snap_head t)).
  - now apply native_locates_all_six_windows.
  - now apply native_exhaustion_keeps_final_configuration.
Qed.

Definition first_job_close s := match snap_left s with [] => 46 | _::_ => 43 end.
Definition first_job_tail s extra r :=
  (match snap_left s with [] => [] | a::xs => left_run (a::xs) ++ [45] end) ++
    repeat 6 (snap_head s) ++ 44 :: tagged_values (snap_right s) ++
    47 :: rev extra ++ selected_marked r ++ selected_padding r ++ [40;41;41].
Definition first_job_done s extra r :=
  42 :: repeat 51 (length (tagged_nat (snap_state s))) ++
    first_job_close s :: first_job_tail s extra r ++ tagged_nat (snap_state s) ++ [27].

Lemma first_job_exact_shape : forall s r extra,
  prepared_assembly s extra r =
    42 :: tagged_nat (snap_state s) ++ first_job_close s :: first_job_tail s extra r.
Proof.
  intros s r extra. unfold prepared_assembly,prepared_cfg,first_job_close,first_job_tail.
  destruct (snap_left s); cbn [left_prefix new_cut];
    now repeat (rewrite <- app_assoc || cbn [app]).
Qed.

Lemma first_tail_real_source_ok : forall s extra r,
  lookup_scratch_ok extra -> first_tail_ok (first_job_tail s extra r).
Proof.
  intros s extra r G.
  unfold first_job_tail,first_tail_ok.
  assert (Inc : forall xs, src_ok xs -> first_tail_ok xs).
  { intros xs X. eapply Forall_impl; [|exact X].
    intros a A. apply src_two in A. destruct A as [-> | ->]; vm_compute; tauto. }
  assert (S : first_tail_ok (rev extra)).
  { apply Forall_rev. eapply Forall_impl; [|exact G]. intros a A.
    cbn [lookup_scratch_alphabet In] in A.
    repeat (destruct A as [<-|A]; [vm_compute;tauto|]); contradiction. }
  assert (Bits : first_tail_ok (selected_marked r)).
  { unfold selected_marked,first_tail_ok.
    constructor; [vm_compute;tauto|].
    apply Forall_app. split; [apply Inc, tag_sixes|].
    constructor; [vm_compute;tauto|].
    apply Forall_app. split; [apply Inc, tag_sixes|].
    constructor; [destruct (rule_direction r); vm_compute;tauto|constructor]. }
  assert (P : first_tail_ok (selected_padding r)).
  { eapply Forall_impl; [|apply padding_probe_tags]. intros a A.
    cbn [In] in A. destruct A as [<-|[<-|[<-|[]]]]; vm_compute;tauto. }
  apply Forall_app. split.
  - destruct (snap_left s); [constructor|].
    apply Forall_app. split; [apply Inc, left_run_src|].
    constructor; [vm_compute; tauto|constructor].
  - apply Forall_app. split; [apply Inc, tag_sixes|].
    constructor; [vm_compute;tauto|].
    apply Forall_app. split; [apply Inc, tagged_values_src_ok|].
    constructor; [vm_compute;tauto|].
    apply Forall_app. split; [exact S|].
    apply Forall_app. split; [exact Bits|].
    apply Forall_app. split; [exact P|].
    do 3 (constructor; [vm_compute; tauto|]). constructor.
Qed.

Theorem native_matched_round_reaches_second_job : forall s chosen extra older,
  lookup_scratch_ok extra ->
  cursor_steps native_round_interpreter
    (Cursor 1805 (29::older) (return_frame s extra (Some chosen)))
    (Cursor 5300 (29::older) (first_job_done s extra chosen)).
Proof.
  intros s chosen extra older S.
  eapply cursor_steps_trans; [now apply native_locates_all_six_windows|].
  rewrite first_job_exact_shape. unfold first_job_done.
  apply native_assembler_link_transparent, native_first_state_job.
  - unfold first_job_close. destruct (snap_left s); tauto.
  - now apply first_tail_real_source_ok.
Qed.

Corollary native_round_exact_first_or_exhausted : forall s applied rules dead older,
  let t := rule_result s applied in
  exists n extra,
    cursor_steps native_round_interpreter (banded_writeback s applied rules dead older)
      (let past := 29 :: repeat 28 n ++ 12 :: rev (raw_rule_cells rules) ++ 8 :: older in
       match find_rule rules (snap_state t) (snap_head t) with
       | Some chosen => Cursor 5300 past (first_job_done t extra chosen)
       | None => Cursor 4910 past (return_frame t extra None)
       end).
Proof.
  intros s applied rules dead older t.
  destruct (native_interpreter_preserves_banded_lookup s applied rules dead older)
    as (n & extra & Safe & Native).
  exists n, extra. fold t in Native.
  eapply cursor_steps_trans; [exact Native|].
  destruct (find_rule rules (snap_state t) (snap_head t)).
  - now apply native_matched_round_reaches_second_job.
  - now apply native_exhaustion_keeps_final_configuration.
Qed.
