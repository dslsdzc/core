(* Turn an actual ordered-lookup exit into a physical continuation frame.
   The left cursor is returned to the live configuration's protected
   boundary; the original rule store and every live tape cell survive. *)
From Stdlib Require Import List Bool PeanoNat ZArith.
From CoreGraphRice Require Import Base TM TMCode Graph GraphRewrite GraphDecider Simulation
  GraphCompleteness NativeBinaryIO NativeLengthParser NativeUnaryCompare NativeTaggedCopy
  TaggedRuleDispatch NativeResultLink NativeRuleFeed NativeRuleScan NativeRuleLoop
  NativeSnapshotAction NativeSnapshotResume NativeLookupBridge NativeStagedLookup.
Import ListNotations.
Local Open Scope nat_scope.

Definition return_scan_tags := 17 :: lookup_scratch_alphabet.
Definition return_extra :=
  [GraphRule 3399 6 1800 6 GoLeft; GraphRule 3399 7 1800 7 GoLeft;
   GraphRule 2070 16 1801 32 GoLeft;
   GraphRule 1800 9 1802 31 GoRight;
   GraphRule 1802 7 1803 7 GoRight; GraphRule 1803 7 1804 33 GoRight;
   GraphRule 1804 7 1806 28 GoLeft; GraphRule 1806 33 1801 17 GoLeft;
   GraphRule 1804 6 1807 28 GoRight; GraphRule 1807 7 1808 28 GoLeft;
   GraphRule 1808 28 1809 28 GoLeft; GraphRule 1809 33 1801 18 GoLeft;
   GraphRule 1801 29 1805 29 GoRight]
  ++ copy_walk 1801 GoLeft (31::return_scan_tags)
  ++ copy_walk 1802 GoRight [6] ++ copy_walk 1803 GoRight [6].
Definition staged_return_program := append_graph_rules staged_lookup_program return_extra.
Definition ret_run := cursor_steps staged_return_program.
Definition ret_find q a := find_rule (graph_rules staged_return_program) q a.
Definition retR q a n b := ret_find q a = Some (GraphRule q a n b GoRight).
Definition retL q a n b := ret_find q a = Some (GraphRule q a n b GoLeft).

Lemma ret_right q a n b l r : retR q a n b ->
  ret_run (Cursor q l (a::r)) (Cursor n (b::l) r).
Proof.
  intros E. econstructor; [|constructor]. unfold cursor_step.
  cbn [cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules staged_return_program) q a) with (ret_find q a).
  now rewrite E.
Qed.
Lemma ret_left q a n b l r : l <> [] -> retL q a n b ->
  ret_run (L q (a::l) r) (L n l (b::r)).
Proof.
  intros N E. destruct l as [|c l]; [contradiction|].
  econstructor; [|constructor]. unfold cursor_step, L.
  cbn [C cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules staged_return_program) q a) with (ret_find q a).
  now rewrite E.
Qed.
Lemma ret_walk_left : forall q xs l r, l <> [] ->
  Forall (fun a => retL q a q a) xs ->
  ret_run (L q (xs++l) r) (L q l (rev xs++r)).
Proof.
  intros q xs l r N X. revert r.
  induction X as [|a xs A X IH]; intros; [constructor|].
  cbn [rev app]. rewrite <- app_assoc. cbn [app].
  eapply cursor_steps_trans; [eapply ret_left; [destruct xs; cbn [app]; congruence|exact A]|apply IH].
Qed.
Lemma ret_sixes_right : forall q n l r, retR q 6 q 6 ->
  ret_run (Cursor q l (repeat 6 n++r)) (Cursor q (repeat 6 n++l) r).
Proof.
  intros q n l r R. revert l. induction n; intros l; [constructor|].
  cbn [repeat app].
  replace (6 :: repeat 6 n ++ l) with (repeat 6 n ++ 6 :: l) by (rewrite repeat_push; reflexivity).
  eapply cursor_steps_trans; [eapply ret_right; exact R|apply IHn].
Qed.
#[local] Ltac hop m t := eapply cursor_steps_trans with (b:=m); [t|].
#[local] Ltac nonempty := let E := fresh in intro E;
  repeat (apply app_eq_nil in E; destruct E as [_ E]); discriminate.
#[local] Ltac rr := cbn [L C hd tl]; apply ret_right; vm_compute; reflexivity.
#[local] Ltac ll := apply ret_left; [nonempty|vm_compute; reflexivity].
#[local] Ltac norm := repeat (rewrite rev_app_distr || rewrite rev_involutive ||
  rewrite rev_repeat || rewrite <- app_assoc || cbn [rev app]).

#[local] Ltac norm_in H := repeat (rewrite rev_app_distr in H || rewrite rev_involutive in H ||
  rewrite rev_repeat in H || rewrite <- app_assoc in H || cbn [rev app] in H).

Definition return_action r :=
  tagged_nat (rule_next_state r) ++ head_block (motion_mark (rule_direction r))
    (rule_write_symbol r) ++ repeat 28 (S (encode_direction (rule_direction r))) ++ [14;15].

Lemma prepare_return_action : forall r xs older,
  older <> [] ->
  ret_run (Cursor 3399 (9::xs++older) (row_payload r ++ [14;15]))
    (L 1801 (repeat 6 (rule_write_symbol r) ++
       rev (tagged_nat (rule_next_state r)) ++ 31 :: xs ++ older)
      (motion_mark (rule_direction r) ::
       repeat 28 (S (encode_direction (rule_direction r))) ++ [14;15])).
Proof.
  intros r xs older N.
  set (l := xs++older).
  assert (Ln : l <> []) by (unfold l; intro E; apply app_eq_nil in E as [_ E]; contradiction).
  set (q := rule_next_state r). set (v := rule_write_symbol r).
  set (d := rule_direction r).
  set (trail := tagged_nat (encode_direction d) ++ [14;15]).
  change (ret_run
      (Cursor 3399 (9::l) ((tagged_nat q ++ tagged_nat v ++ tagged_nat (encode_direction d) ++ []) ++ [14;15]))
      (L 1801 (repeat 6 v ++ rev (tagged_nat q) ++ 31 :: xs ++ older)
        (motion_mark d :: repeat 28 (S (encode_direction d)) ++ [14;15]))).
  rewrite app_nil_r. rewrite <- !app_assoc. fold trail.
  unfold tagged_nat at 1 2. norm.
  hop (L 1800 (9::l) (repeat 6 q ++ 7 :: repeat 6 v ++ 7 :: trail)) ltac:(
    destruct q as [|q]; cbn [repeat app];
    [change (ret_run (L 3399 (7::9::l) (repeat 6 v ++ 7 :: trail))
                     (L 1800 (9::l) (7::repeat 6 v ++ 7::trail)))
    |change (ret_run (L 3399 (6::9::l) (repeat 6 q ++ 7::repeat 6 v ++ 7::trail))
                     (L 1800 (9::l) (6::repeat 6 q ++ 7::repeat 6 v ++ 7::trail)))];
    ll).
  hop (Cursor 1802 (31::l) (repeat 6 q ++ 7 :: repeat 6 v ++ 7 :: trail)) rr.
  hop (Cursor 1802 (repeat 6 q ++ 31::l) (7 :: repeat 6 v ++ 7 :: trail))
    ltac:(apply ret_sixes_right; vm_compute; reflexivity).
  set (state_done := 7 :: repeat 6 q ++ 31 :: l).
  hop (Cursor 1803 state_done (repeat 6 v ++ 7 :: trail)) rr.
  hop (Cursor 1803 (repeat 6 v ++ state_done) (7 :: trail))
    ltac:(apply ret_sixes_right; vm_compute; reflexivity).
  set (args := repeat 6 v ++ state_done).
  assert (Args : args <> []) by (unfold args, state_done; nonempty).
  assert (Shape : args = repeat 6 v ++ rev (tagged_nat q) ++ 31 :: xs ++ older).
  { unfold args,state_done,tagged_nat,l. norm. reflexivity. }
  rewrite <- Shape.
  hop (Cursor 1804 (33::args) trail) rr.
  unfold trail. destruct d; cbn [tagged_nat repeat encode_direction motion_mark direction_eq_dec app].
  - hop (L 1806 (33::args) [28;14;15])
      ltac:(change (ret_run (L 1804 (7::33::args) [14;15]) (L 1806 (33::args) [28;14;15])); ll).
    apply ret_left; [exact Args|vm_compute; reflexivity].
  - hop (Cursor 1807 (28::33::args) [7;14;15]) rr.
    hop (L 1808 (28::33::args) [28;14;15])
      ltac:(change (ret_run (L 1807 (7::28::33::args) [14;15]) (L 1808 (28::33::args) [28;14;15])); ll).
    hop (L 1809 (33::args) [28;28;14;15]) ll.
    apply ret_left; [exact Args|vm_compute; reflexivity].
Qed.

Definition return_scan_ok xs := Forall (fun a => In a (31::return_scan_tags)) xs.
Lemma return_scan_src : forall xs, src_ok xs -> return_scan_ok xs.
Proof.
  intros xs X. eapply Forall_impl; [|exact X].
  intros a A. apply src_two in A. destruct A as [-> | ->]; simpl; tauto.
Qed.
Lemma return_scan_scratch : forall xs, lookup_scratch_ok xs -> return_scan_ok xs.
Proof.
  intros xs X. eapply Forall_impl; [|exact X]. intros a A. now right; right.
Qed.
Lemma return_scan_sixes : forall n, return_scan_ok (repeat 6 n).
Proof. intros; apply return_scan_src, tag_sixes. Qed.
Lemma return_cfg_scan : forall s, return_scan_ok (payload_of s).
Proof.
  intros s. unfold payload_of, snapshot_payload, head_block, return_scan_ok.
  apply Forall_app. split; [apply return_scan_src, tagged_one_ok|].
  constructor; [simpl; tauto|].
  apply Forall_app. split; [apply return_scan_src, tagged_values_src_ok|].
  apply Forall_app. split.
  - apply Forall_app. split; [apply return_scan_sixes|].
    constructor; [simpl; tauto|constructor].
  - apply Forall_app. split; [apply return_scan_src, tagged_values_src_ok|].
    constructor; [simpl; tauto|constructor].
Qed.

Lemma seek_return_anchor : forall before older right,
  return_scan_ok before ->
  ret_run (L 1801 (before++29::older) right)
          (Cursor 1805 (29::older) (rev before++right)).
Proof.
  intros before older right B.
  hop (L 1801 (29::older) (rev before++right)) ltac:(
    apply ret_walk_left; [discriminate|eapply Forall_impl; [|exact B]];
    intros a A; cbn [return_scan_tags lookup_scratch_alphabet In] in A;
    repeat (destruct A as [<-|A]; [vm_compute; reflexivity|]); contradiction).
  rr.
Qed.

Definition return_frame s extra answer :=
  8 :: payload_of s ++ rev extra ++
  match answer with Some r => 31 :: return_action r | None => [32] end.

Theorem native_resume_lookup_exit : forall t rules n extra older,
  lookup_scratch_ok extra ->
  ret_run
    (match find_rule rules (snap_state t) (snap_head t) with
     | Some chosen => Cursor 3399 (9::extra++staged_lookup_older t rules n older)
                        (row_payload chosen ++ [14;15])
     | None => Cursor 2070 (extra++staged_lookup_older t rules n older) [16]
     end)
    (Cursor 1805 (29 :: repeat 28 n ++ 12 :: rev (raw_rule_cells rules) ++ 8 :: older)
      (return_frame t extra (find_rule rules (snap_state t) (snap_head t)))).
Proof.
  intros t rules n extra older Safe.
  set (base := repeat 28 n ++ 12 :: rev (raw_rule_cells rules) ++ 8 :: older).
  set (body := payload_of t).
  set (rear := staged_lookup_older t rules n older).
  assert (Rail : return_scan_ok (extra ++ rev body ++ [8])).
  { apply Forall_app. split; [now apply return_scan_scratch|].
    apply Forall_app. split.
    - apply Forall_rev, return_cfg_scan.
    - constructor; [simpl; tauto|constructor]. }
  assert (Rear : extra ++ rear = (extra ++ rev body ++ [8]) ++ 29 :: base).
  { unfold rear, staged_lookup_older, body, base. norm. reflexivity. }
  unfold return_frame.
  destruct (find_rule rules (snap_state t) (snap_head t)) as [chosen|].
  - set (q := rule_next_state chosen). set (v := rule_write_symbol chosen).
    set (d := rule_direction chosen).
    set (suffix := motion_mark d :: repeat 28 (S (encode_direction d)) ++ [14;15]).
    assert (N : rear <> []) by (unfold rear,staged_lookup_older; nonempty).
    hop (L 1801 (repeat 6 v ++ rev (tagged_nat q) ++ 31 :: extra ++ rear) suffix)
      ltac:(now apply prepare_return_action).
    set (road := repeat 6 v ++ rev (tagged_nat q) ++ 31 :: extra ++ rev body ++ [8]).
    replace (repeat 6 v ++ rev (tagged_nat q) ++ 31 :: extra ++ rear) with
      (road ++ 29 :: base) by (rewrite Rear; unfold road; norm; reflexivity).
    assert (R : return_scan_ok road).
    { unfold road. apply Forall_app. split; [apply return_scan_sixes|].
      apply Forall_app. split.
      - apply Forall_rev, return_scan_src, tagged_one_ok.
      - constructor; [simpl; tauto|exact Rail]. }
    pose proof (seek_return_anchor road base suffix R) as Finish.
    unfold road,suffix,return_action,head_block in Finish |- *.
    fold body q v d. norm. norm_in Finish.
    exact Finish.
  - hop (L 1801 (extra++rear) [32]) ltac:(
      change (ret_run (L 2070 (16::extra++rear) []) (L 1801 (extra++rear) [32]));
      apply ret_left; [unfold rear, staged_lookup_older; nonempty|vm_compute; reflexivity]).
    rewrite Rear. pose proof (seek_return_anchor _ base [32] Rail) as Finish.
    norm_in Finish. fold body. norm. exact Finish.
Qed.

Theorem native_staged_lookup_return_cursor : forall s r rules older,
  let t := rule_result s r in
  exists n extra,
    ret_run (staged_lookup_entry s r rules older)
      (Cursor 1805
        (29 :: repeat 28 n ++ 12 :: rev (raw_rule_cells rules) ++ 8 :: older)
        (return_frame t extra (find_rule rules (snap_state t) (snap_head t)))).
Proof.
  intros s r rules older t.
  destruct (native_staged_next_lookup_framed s r rules older) as (n & extra & Safe & Run).
  fold t in Run.
  exists n, extra.
  eapply cursor_steps_trans; [exact (append_cursor_steps _ return_extra _ _ Run)|].
  now apply native_resume_lookup_exit.
Qed.
