(* Correctness of the executable window locator on a real return frame.
   In particular an empty left side does not lose a represented 0 and
   the retained configuration's head marker is not the direction mark. *)
From Stdlib Require Import List Bool PeanoNat.
From CoreGraphRice Require Import Base TM TMCode GraphRewrite NativeLengthParser
  NativeUnaryCompare NativeTaggedCopy NativeRuleFeed NativeRuleLoop TaggedRuleDispatch
  NativeSnapshotAction NativeLookupReturn NativeRoundAssembler NativeRoundReentry NativeRoundTerminal.
Import ListNotations.
Local Open Scope nat_scope.
Set Warnings "-abstract-large-number".

#[local] Ltac go m t := eapply cursor_steps_trans with (b:=m); [t|].
#[local] Ltac ncat := repeat (rewrite rev_app_distr || rewrite rev_involutive ||
  rewrite rev_repeat || rewrite <- app_assoc || cbn [rev app]).
#[local] Ltac ncat_in H := repeat (rewrite rev_app_distr in H || rewrite rev_involutive in H ||
  rewrite rev_repeat in H || rewrite <- app_assoc in H || cbn [rev app] in H).
#[local] Ltac ne := let E := fresh in intro E;
  repeat (apply app_eq_nil in E; destruct E as [_ E]); discriminate.
#[local] Ltac rr := cbn [L C hd tl]; apply ar_right; vm_compute; reflexivity.
#[local] Ltac ll := apply ar_left; [ne|vm_compute; reflexivity].
#[local] Ltac each_probe H :=
  cbn [return_scan_tags lookup_scratch_alphabet In] in H;
  repeat (destruct H as [<-|H]; [vm_compute; reflexivity|]); contradiction.

Lemma probe_look_right : forall q xs l r,
  In q [4900;4909] -> probe_safe xs ->
  arun (Cursor q l (xs++r)) (Cursor q (rev xs++l) r).
Proof.
  intros q xs l r Q X. apply ar_right_forall.
  eapply cp_keep; [exact X|]. intros a A.
  destruct Q as [<-|[<-|[]]]; each_probe A.
Qed.
Lemma probe_look_left : forall xs l r,
  l <> [] -> probe_safe xs ->
  arun (L 4901 (rev xs++l) r) (L 4901 l (xs++r)).
Proof.
  intros xs l r N X. rewrite <- (rev_involutive xs) at 2.
  apply ar_left_forall; [exact N|].
  apply Forall_rev in X. eapply Forall_impl; [|exact X].
  intros a A. each_probe A.
Qed.
Lemma probe_tag_walk : forall q xs l r,
  In q [4904;4905;4908] -> src_ok xs ->
  arun (Cursor q l (xs++r)) (Cursor q (rev xs++l) r).
Proof.
  intros q xs l r Q X. apply ar_right_forall.
  eapply cp_keep; [exact X|]. intros a A. apply src_two in A.
  destruct Q as [<-|[<-|[<-|[]]]]; destruct A as [-> | ->]; vm_compute; reflexivity.
Qed.
Lemma probe_six_walk : forall q n l r,
  In q [4907;4911;4912] ->
  arun (Cursor q l (repeat 6 n++r)) (Cursor q (repeat 6 n++l) r).
Proof.
  intros q n l r Q. rewrite <- rev_repeat at 2. apply ar_right_forall.
  induction n; constructor; [|exact IHn].
  destruct Q as [<-|[<-|[<-|[]]]]; vm_compute; reflexivity.
Qed.
Lemma rewind_head_sixes : forall n l r,
  l <> [] ->
  arun (L 4906 (repeat 6 n++l) r) (L 4906 l (repeat 6 n++r)).
Proof.
  intros n l r N. rewrite <- rev_repeat at 2. apply ar_left_forall; [exact N|].
  induction n; constructor; [vm_compute; reflexivity|exact IHn].
Qed.
Lemma reverse_lookup_scratch_safe : forall extra,
  lookup_scratch_ok extra -> probe_safe (rev extra).
Proof.
  intros extra Safe. apply Forall_rev.
  eapply Forall_impl; [|exact Safe]. intros a A. now right.
Qed.

Lemma native_probe_finds_real_match : forall s r extra older,
  lookup_scratch_ok extra ->
  arun (Cursor 1805 (29::older) (return_frame s extra (Some r)))
       (Cursor 4903 (29::older) (return_frame s extra (Some r))).
Proof.
  intros s r extra older X. unfold return_frame.
  set (body := payload_of s ++ rev extra).
  assert (Safe : probe_safe body)
    by (apply Forall_app; split; [apply probe_payload|now apply reverse_lookup_scratch_safe]).
  rewrite app_assoc. fold body.
  go (Cursor 4900 (8::29::older) (body++31::return_action r)) rr.
  go (Cursor 4900 (rev body++8::29::older) (31::return_action r))
    ltac:(apply probe_look_right; [simpl; tauto|exact Safe]).
  go (L 4901 (rev body++8::29::older) (31::return_action r)) ltac:(
    change (arun (L 4900 (31::rev body++8::29::older) (return_action r))
      (L 4901 (rev body++8::29::older) (31::return_action r))); ll).
  go (L 4901 (8::29::older) (body++31::return_action r))
    ltac:(apply probe_look_left; [discriminate|exact Safe]).
  go (L 4901 (29::older) (8::body++31::return_action r)) ll.
  rr.
Qed.

Definition left_run l :=
  match l with [] => [] | x::xs => tagged_values (rev xs) ++ repeat 6 x end.
Definition left_prefix l :=
  match l with [] => [] | _::_ => 43 :: left_run l end.
Definition old_cut (l : list nat) := match l with [] => 43 | _::_ => 7 end.
Definition new_cut (l : list nat) := match l with [] => 46 | _::_ => 45 end.

Lemma left_run_src : forall l, src_ok (left_run l).
Proof.
  intros [|a xs]; [constructor|].
  unfold left_run. apply Forall_app. split; [apply tagged_values_src_ok|apply tag_sixes].
Qed.

Lemma native_left_cut_split : forall l,
  43 :: tagged_values (rev l) = left_prefix l ++ [old_cut l].
Proof.
  intros [|a xs]; [reflexivity|].
  cbn [left_prefix left_run old_cut rev].
  rewrite tagged_values_app, tagged_values_cons_action.
  cbn [tagged_values flat_map]. rewrite app_nil_r.
  unfold tagged_nat. ncat. reflexivity.
Qed.

Lemma native_mark_cut : forall l behind r,
  behind <> [] ->
  arun (L 4906 (rev (43::tagged_values (rev l))++behind) r)
    (Cursor 4907 (new_cut l :: rev (left_prefix l) ++ behind) r).
Proof.
  intros l behind r N. rewrite native_left_cut_split, rev_app_distr.
  cbn [rev app]. destruct l; apply ar_right; vm_compute; reflexivity.
Qed.

(* Use the actual end marker found in the configuration to split the
   left list and the old head, then mark the right fence. *)
Theorem native_probe_marks_snapshot : forall s older rest,
  arun (Cursor 4903 (29::older) (8 :: payload_of s ++ rest))
    (Cursor 4909
      (rev (42 :: tagged_nat (snap_state s) ++ left_prefix (snap_left s) ++
        new_cut (snap_left s) :: repeat 6 (snap_head s) ++
        44 :: tagged_values (snap_right s) ++ [47]) ++ 29 :: older) rest).
Proof.
  intros s older rest.
  set (Q := tagged_nat (snap_state s)).
  set (S := tagged_values (rev (snap_left s))).
  set (H := repeat 6 (snap_head s)).
  set (R := tagged_values (snap_right s)).
  unfold payload_of,snapshot_payload,head_block.
  ncat. fold Q S H R.
  go (Cursor 4904 (42::29::older) (Q++8::S++H++17::R++9::rest)) rr.
  go (Cursor 4904 (rev Q++42::29::older) (8::S++H++17::R++9::rest))
    ltac:(apply probe_tag_walk; [simpl;tauto|apply tagged_one_ok]).
  go (Cursor 4905 (43::rev Q++42::29::older) (S++H++17::R++9::rest)) rr.
  go (Cursor 4905 (rev S++43::rev Q++42::29::older) (H++17::R++9::rest))
    ltac:(apply probe_tag_walk; [simpl;tauto|apply tagged_values_src_ok]).
  go (Cursor 4905 (H++rev S++43::rev Q++42::29::older) (17::R++9::rest)) ltac:(
    unfold H; rewrite <- rev_repeat at 2;
    apply probe_tag_walk; [simpl;tauto|apply tag_sixes]).
  go (L 4906 (H++rev S++43::rev Q++42::29::older) (44::R++9::rest)) ltac:(
    change (arun (L 4905 (17::H++rev S++43::rev Q++42::29::older) (R++9::rest))
      (L 4906 (H++rev S++43::rev Q++42::29::older) (44::R++9::rest))); ll).
  go (L 4906 (rev S++43::rev Q++42::29::older) (H++44::R++9::rest))
    ltac:(apply rewind_head_sixes; ne).
  set (z := new_cut (snap_left s) :: rev (left_prefix (snap_left s)) ++ rev Q ++ 42::29::older).
  assert (E : rev Q ++ 42::29::older <> []) by ne.
  pose proof (native_mark_cut (snap_left s) (rev Q++42::29::older) (H++44::R++9::rest) E) as Cut.
  cbn [rev] in Cut. rewrite <- app_assoc in Cut. cbn [app] in Cut. fold S in Cut. fold z in Cut.
  go (Cursor 4907 z (H++44::R++9::rest)) ltac:(exact Cut).
  go (Cursor 4907 (H++z) (44::R++9::rest))
    ltac:(apply probe_six_walk; simpl; tauto).
  go (Cursor 4908 (44::H++z) (R++9::rest)) rr.
  go (Cursor 4908 (rev R++44::H++z) (9::rest))
    ltac:(apply probe_tag_walk; [simpl;tauto|apply tagged_values_src_ok]).
  unfold z,H. ncat. rr.
Qed.

Definition prepared_cfg s :=
  tagged_nat (snap_state s) ++ left_prefix (snap_left s) ++ new_cut (snap_left s) ::
  repeat 6 (snap_head s) ++ 44 :: tagged_values (snap_right s) ++ [47].
Definition marked_direction d := if direction_eq_dec d GoLeft then 49 else 50.
Definition selected_padding r := repeat 28 (S (encode_direction (rule_direction r))) ++ [14;15].
Definition selected_marked r :=
  31 :: repeat 6 (rule_next_state r) ++ 48 :: repeat 6 (rule_write_symbol r) ++
  [marked_direction (rule_direction r)].
Definition prepared_assembly s extra r :=
  42 :: prepared_cfg s ++ rev extra ++ selected_marked r ++ selected_padding r ++ [40;41;41].

Lemma native_locates_action_fields : forall r extra past,
  lookup_scratch_ok extra ->
  arun (Cursor 4909 past (rev extra++31::return_action r))
       (Cursor 4913 (rev (rev extra++selected_marked r)++past) (selected_padding r)).
Proof.
  intros r extra past Safe.
  set (Q := repeat 6 (rule_next_state r)).
  set (W := repeat 6 (rule_write_symbol r)).
  set (d := rule_direction r).
  set (tail := selected_padding r).
  go (Cursor 4909 (extra++past) (31::return_action r)) ltac:(
    rewrite <- (rev_involutive extra) at 2;
    apply probe_look_right; [simpl;tauto|now apply reverse_lookup_scratch_safe]).
  go (Cursor 4911 (31::extra++past) (return_action r)) rr.
  unfold return_action,tagged_nat,head_block. ncat. fold Q W d.
  fold (selected_padding r).
  go (Cursor 4911 (Q++31::extra++past) (7::W++motion_mark d::tail))
    ltac:(apply probe_six_walk; simpl;tauto).
  go (Cursor 4912 (48::Q++31::extra++past) (W++motion_mark d::tail)) rr.
  go (Cursor 4912 (W++48::Q++31::extra++past) (motion_mark d::tail))
    ltac:(apply probe_six_walk; simpl;tauto).
  unfold selected_marked. ncat. fold Q W d tail.
  destruct d; rr.
Qed.

Definition prep_rewind_ok xs := Forall (fun a => In a (without [42] assembly_alphabet)) xs.
Lemma prep_rewind_src : forall xs, src_ok xs -> prep_rewind_ok xs.
Proof.
  intros xs X. eapply Forall_impl; [|exact X]. intros a A.
  apply src_two in A. destruct A as [-> | ->]; vm_compute; tauto.
Qed.
Lemma prep_rewind_probe : forall xs, probe_safe xs -> prep_rewind_ok xs.
Proof.
  intros xs X. eapply Forall_impl; [|exact X]. intros a A.
  cbn [return_scan_tags lookup_scratch_alphabet In] in A.
  repeat (destruct A as [<-|A]; [vm_compute; tauto|]); contradiction.
Qed.
Lemma prepared_cfg_rewind : forall s, prep_rewind_ok (prepared_cfg s).
Proof.
  intros s. unfold prepared_cfg,prep_rewind_ok.
  apply Forall_app. split; [apply prep_rewind_src, tagged_one_ok|].
  apply Forall_app. split.
  - destruct (snap_left s); [constructor|].
    cbn [left_prefix]. constructor; [vm_compute; tauto|].
    apply prep_rewind_src, left_run_src.
  - constructor; [destruct (snap_left s); vm_compute; tauto|].
    apply Forall_app. split; [apply prep_rewind_src, tag_sixes|].
    constructor; [vm_compute; tauto|].
    apply Forall_app. split; [apply prep_rewind_src, tagged_values_src_ok|].
    constructor; [vm_compute; tauto|constructor].
Qed.
Lemma selected_marked_rewind : forall r, prep_rewind_ok (selected_marked r).
Proof.
  intros r. unfold selected_marked,prep_rewind_ok.
  constructor; [vm_compute; tauto|].
  apply Forall_app. split; [apply prep_rewind_src, tag_sixes|].
  constructor; [vm_compute; tauto|].
  apply Forall_app. split; [apply prep_rewind_src, tag_sixes|].
  constructor; [destruct (rule_direction r); vm_compute; tauto|constructor].
Qed.
Lemma padding_probe_tags : forall r, Forall (fun a => In a [28;14;15]) (selected_padding r).
Proof.
  intros r. unfold selected_padding.
  apply Forall_app. split.
  - apply Forall_forall. intros a H. apply repeat_spec in H. subst. simpl; tauto.
  - do 2 (constructor; [simpl; tauto|]). constructor.
Qed.

Lemma native_probe_primes_scratch : forall marked r older,
  prep_rewind_ok marked ->
  arun (Cursor 4913 (rev marked++42::29::older) (selected_padding r))
       (Cursor 5200 (29::older) (42::marked++selected_padding r++[40;41;41])).
Proof.
  intros marked r older M.
  set (pad := selected_padding r).
  set (old := marked++pad).
  set (base := 42::29::older).
  assert (P := padding_probe_tags r).
  fold pad in P.
  go (Cursor 4913 (rev old++base) []) ltac:(
    unfold old; rewrite rev_app_distr, <- app_assoc;
    replace pad with (pad++[]) at 1 by apply app_nil_r;
    apply ar_right_forall; eapply cp_keep; [exact P|]; intros a A;
    cbn [In] in A; destruct A as [<-|[<-|[<-|[]]]]; vm_compute; reflexivity).
  (* Two explicit seed zero proxies are allocated at the physical edge. *)
  assert (Edge : forall q n a l, arR q 0 n a ->
    arun (Cursor q l []) (Cursor n (a::l) [])).
  { intros q n a l E. econstructor; [|constructor]. unfold cursor_step.
    cbn [cur_state cur_left cur_front hd tl].
    change (find_rule (graph_rules native_assembly_only) q 0) with (aread q 0).
    now rewrite E. }
  go (Cursor 4914 (40::rev old++base) []) ltac:(apply Edge; vm_compute; reflexivity).
  go (Cursor 4915 (41::40::rev old++base) []) ltac:(apply Edge; vm_compute; reflexivity).
  go (L 4916 (41::40::rev old++base) [41])
    ltac:(apply ar_append_at_edge; [discriminate|vm_compute; reflexivity]).
  set (rail := old++[40;41]).
  replace (41::40::rev old++base) with (rev rail++base)
    by (unfold rail; ncat; reflexivity).
  assert (B : prep_rewind_ok rail).
  { unfold rail,old,prep_rewind_ok. apply Forall_app. split; [|do 2 (constructor; [vm_compute; tauto|]); constructor].
    apply Forall_app. split; [exact M|].
    eapply Forall_impl; [|exact P]. intros a A. cbn [In] in A.
    destruct A as [<-|[<-|[<-|[]]]]; vm_compute; tauto. }
  go (L 4916 base (rail++[41])) ltac:(
    rewrite <- (rev_involutive rail) at 2; apply ar_left_forall; [unfold base;discriminate|];
    apply Forall_rev in B; eapply Forall_impl; [|exact B];
    intros a A; vm_compute in A;
    repeat (destruct A as [<-|A]; [vm_compute; reflexivity|]); contradiction).
  unfold base,rail,old. ncat.
  assert (Gate : forall a rest,
    In a assembly_alphabet ->
    arun (Cursor 5199 (42::29::older) (a::rest))
         (Cursor 5200 (29::older) (42::a::rest))).
  { intros a rest I.
    change (arun (L 5199 (a::42::29::older) rest) (L 5200 (42::29::older) (a::rest))).
    apply ar_left; [discriminate|].
    vm_compute in I. repeat (destruct I as [<-|I]; [vm_compute; reflexivity|]); contradiction. }
  destruct marked as [|a more].
  - destruct pad as [|b rem].
    + go (Cursor 5199 (42::29::older) [40;41;41]) rr.
      apply Gate. vm_compute; tauto.
    + go (Cursor 5199 (42::29::older) (b::rem++[40;41;41])) rr.
      apply Gate. apply Forall_inv in P. cbn [In] in P.
      destruct P as [P|[P|[P|[]]]]; subst b; vm_compute; tauto.
  - go (Cursor 5199 (42::29::older) (a::more++pad++[40;41;41])) rr.
    apply Gate. apply Forall_inv in M. vm_compute in M |- *. tauto.
Qed.

Theorem native_locates_all_six_windows : forall s r extra older,
  lookup_scratch_ok extra ->
  cursor_steps native_round_interpreter
    (Cursor 1805 (29::older) (return_frame s extra (Some r)))
    (Cursor 5200 (29::older) (prepared_assembly s extra r)).
Proof.
  intros s r extra older Safe. apply native_assembler_link_transparent.
  go (Cursor 4903 (29::older) (return_frame s extra (Some r)))
    ltac:(now apply native_probe_finds_real_match).
  unfold return_frame.
  go (Cursor 4909 (rev (42::prepared_cfg s)++29::older)
      (rev extra++31::return_action r)) ltac:(apply native_probe_marks_snapshot).
  go (Cursor 4913 (rev (rev extra++selected_marked r)++rev (42::prepared_cfg s)++29::older)
      (selected_padding r)) ltac:(now apply native_locates_action_fields).
  unfold prepared_assembly.
  set (marked := prepared_cfg s ++ rev extra ++ selected_marked r).
  replace (rev (rev extra++selected_marked r)++rev (42::prepared_cfg s)++29::older)
    with (rev marked++42::29::older) by (unfold marked; ncat; reflexivity).
  replace (42::prepared_cfg s++rev extra++selected_marked r++selected_padding r++[40;41;41])
    with (42::marked++selected_padding r++[40;41;41]) by (unfold marked; ncat; reflexivity).
  apply native_probe_primes_scratch.
  unfold marked,prep_rewind_ok. apply Forall_app. split; [apply prepared_cfg_rewind|].
  apply Forall_app. split; [apply prep_rewind_probe; now apply reverse_lookup_scratch_safe|].
  apply selected_marked_rewind.
Qed.
