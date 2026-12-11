(* Native handoff from a padded snapshot to the unpadded key reader.
   The source is bounded by 28 and the snapshot's own final 9. The most
   recently retired cell is a moving return marker; no host repacking. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphRewrite GraphDecider Simulation
  GraphCompleteness NativeBinaryIO NativeLengthParser NativeTaggedCopy NativeResultLink
  NativeUnaryCompare NativeRuleLoop NativeSnapshotAction NativeSnapshotKey.
Import ListNotations.
Local Open Scope nat_scope.

Definition live_tags := [6;7;8;17].
Definition padded_tags := [0;14] ++ live_tags.
Definition snapshot_body_ok xs := Forall (fun a => In a padded_tags) xs.
Definition compact_copy_rules a :=
  [GraphRule 200 a (220+a) 28 GoRight;
   GraphRule (220+a) 29 (240+a) 29 GoRight;
   GraphRule (240+a) 0 (260+a) 0 GoRight;
   GraphRule (260+a) 0 203 a GoLeft] ++
  copy_walk (220+a) GoRight (9::padded_tags) ++
  copy_walk (260+a) GoRight live_tags.
Definition compact_rules :=
  [GraphRule 210 9 211 9 GoRight; GraphRule 211 0 212 29 GoRight;
   GraphRule 212 0 213 0 GoLeft; GraphRule 213 29 214 29 GoLeft;
   GraphRule 214 28 200 28 GoRight;
   GraphRule 200 0 200 28 GoRight; GraphRule 200 14 200 28 GoRight;
   GraphRule 203 28 200 28 GoRight;
   GraphRule 200 9 204 28 GoRight; GraphRule 204 29 205 29 GoRight;
   GraphRule 205 0 206 0 GoRight; GraphRule 206 0 208 9 GoLeft;
   GraphRule 208 0 209 0 GoLeft; GraphRule 209 29 30 29 GoRight] ++
  copy_walk 210 GoRight padded_tags ++ copy_walk 214 GoLeft (9::padded_tags) ++
  copy_walk 203 GoLeft (0::29::9::padded_tags) ++
  copy_walk 206 GoRight live_tags ++ copy_walk 208 GoLeft live_tags ++
  flat_map compact_copy_rules live_tags.

Definition compact_key := append_graph_rules native_snapshot_key compact_rules.
Definition cm_run := cursor_steps compact_key.
Definition cm_read q a := find_rule (graph_rules compact_key) q a.
Definition cmR q a n b := cm_read q a = Some (GraphRule q a n b GoRight).
Definition cmL q a n b := cm_read q a = Some (GraphRule q a n b GoLeft).

Lemma cm_right q a n b l r : cmR q a n b ->
  cm_run (Cursor q l (a::r)) (Cursor n (b::l) r).
Proof.
  intros H. econstructor; [|constructor]. unfold cursor_step.
  cbn [cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules compact_key) q a) with (cm_read q a).
  now rewrite H.
Qed.
Lemma cm_right_edge q n b l : cmR q 0 n b ->
  cm_run (Cursor q l []) (Cursor n (b::l) []).
Proof.
  intros H. econstructor; [|constructor]. unfold cursor_step.
  cbn [cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules compact_key) q 0) with (cm_read q 0).
  now rewrite H.
Qed.
Lemma cm_left q a n b l r : l <> [] -> cmL q a n b ->
  cm_run (L q (a::l) r) (L n l (b::r)).
Proof.
  intros N H. destruct l as [|c l]; [contradiction|].
  econstructor; [|constructor]. unfold cursor_step, L.
  cbn [C cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules compact_key) q a) with (cm_read q a).
  now rewrite H.
Qed.
Lemma cm_left_edge q n b l : l <> [] -> cmL q 0 n b ->
  cm_run (Cursor q l []) (L n l [b]).
Proof.
  intros N H. destruct l as [|c l]; [contradiction|].
  econstructor; [|constructor]. unfold cursor_step, L.
  cbn [C cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules compact_key) q 0) with (cm_read q 0).
  now rewrite H.
Qed.
Lemma cm_walk_right q xs l r :
  Forall (fun a => cmR q a q a) xs ->
  cm_run (Cursor q l (xs++r)) (Cursor q (rev xs++l) r).
Proof.
  intros H. revert l r. induction H as [|a xs A X IH]; intros; [constructor|].
  cbn [app rev]. rewrite <- app_assoc. cbn [app].
  eapply cursor_steps_trans; [eapply cm_right; exact A|apply IH].
Qed.
Lemma cm_walk_left q xs l r :
  l <> [] -> Forall (fun a => cmL q a q a) xs ->
  cm_run (L q (rev xs++l) r) (L q l (xs++r)).
Proof.
  intros N H. revert l r N. induction H as [|a xs A X IH]; intros; [constructor|].
  cbn [rev]. rewrite <- app_assoc. cbn [app].
  eapply cursor_steps_trans with (b:=L q (a::l) (xs++r));
    [apply IH; discriminate|now apply cm_left].
Qed.

#[local] Ltac cases_tag H :=
  cbn [padded_tags live_tags app In] in H;
  repeat (destruct H as [<-|H]; [try (vm_compute; reflexivity)|]); try contradiction.
#[local] Ltac norm := repeat (rewrite rev_app_distr || rewrite <- app_assoc || cbn [app rev]).
#[local] Ltac hop mid tac := eapply cursor_steps_trans with (b:=mid); [tac|].
#[local] Ltac ne := let E := fresh in intro E;
  repeat (apply app_eq_nil in E; destruct E as [_ E]); discriminate.
#[local] Ltac rr := cbn [L C hd tl]; apply cm_right; vm_compute; reflexivity.
#[local] Ltac ll := apply cm_left; [ne|vm_compute; reflexivity].

Lemma compact_setup : forall xs older,
  snapshot_body_ok xs ->
  cm_run (Cursor 210 (28::older) (xs++[9]))
         (Cursor 200 (28::older) (xs++[9;29;0])).
Proof.
  intros xs older X.
  hop (Cursor 210 (rev xs++28::older) [9]) ltac:(
    apply cm_walk_right; eapply Forall_impl; [|exact X]; intros a A; cases_tag A).
  hop (Cursor 211 (9::rev xs++28::older) []) rr.
  hop (Cursor 212 (29::9::rev xs++28::older) [])
    ltac:(apply cm_right_edge; vm_compute; reflexivity).
  hop (L 213 (29::9::rev xs++28::older) [0])
    ltac:(apply cm_left_edge; [ne|vm_compute; reflexivity]).
  hop (L 214 (9::rev xs++28::older) [29;0]) ll.
  replace (9::rev xs++28::older) with (rev (xs++[9])++28::older)
    by (rewrite rev_app_distr; reflexivity).
  hop (L 214 (28::older) ((xs++[9])++[29;0])) ltac:(
    apply cm_walk_left; [discriminate|apply Forall_app; split];
    [eapply Forall_impl; [|exact X]; intros a A; cases_tag A
    |constructor; [vm_compute; reflexivity|constructor]]).
  norm. rr.
Qed.

Lemma compact_return : forall a xs out older,
  In a live_tags -> snapshot_body_ok xs -> Forall (fun a => In a live_tags) out ->
  cm_run (Cursor 200 older (a::xs++9::29::0::out))
         (Cursor 200 (28::older) (xs++9::29::0::(out++[a]))).
Proof.
  intros a xs out older A X O.
  hop (Cursor (220+a) (28::older) (xs++9::29::0::out))
    ltac:(apply cm_right; cases_tag A).
  hop (Cursor (220+a) (9::rev xs++28::older) (29::0::out)) ltac:(
    replace (9::rev xs++28::older) with (rev (xs++[9])++28::older)
      by (rewrite rev_app_distr; reflexivity);
    replace (xs++9::29::0::out) with ((xs++[9])++29::0::out)
      by (norm; reflexivity);
    apply cm_walk_right; apply Forall_app; split;
    [eapply Forall_impl; [|exact X]; intros b B; cases_tag A; cases_tag B
    |constructor; [cases_tag A|constructor]]).
  hop (Cursor (240+a) (29::9::rev xs++28::older) (0::out))
    ltac:(apply cm_right; cases_tag A).
  set (back := 0::29::9::rev xs++28::older).
  hop (Cursor (260+a) back out) ltac:(apply cm_right; cases_tag A).
  hop (Cursor (260+a) (rev out++back) []) ltac:(
    replace out with (out++[]) at 1 by apply app_nil_r;
    apply cm_walk_right; eapply Forall_impl; [|exact O];
    intros b B; cases_tag A; cases_tag B).
  hop (L 203 (rev out++back) [a])
    ltac:(apply cm_left_edge; [unfold back; ne|cases_tag A]).
  set (road := xs++9::29::0::out).
  replace (rev out++back) with (rev road++28::older)
    by (unfold road,back; norm; reflexivity).
  hop (L 203 (28::older) (road++[a])) ltac:(
    apply cm_walk_left; [discriminate|unfold road; apply Forall_app; split];
    [eapply Forall_impl; [|exact X]; intros b B; cases_tag B
    |do 3 (constructor; [vm_compute; reflexivity|]);
     eapply Forall_impl; [|exact O]; intros b B; cases_tag B]).
  unfold road. norm. rr.
Qed.

Lemma live_filter : forall xs, snapshot_body_ok xs ->
  Forall (fun a => In a live_tags) (read_active_bytes xs).
Proof.
  intros xs H. induction H as [|a xs A X IH]; [constructor|].
  destruct A as [<-|[<-|A]]; [exact IH|exact IH|].
  rewrite active_known_cons.
  - now constructor.
  - unfold live_tags in A. simpl in A. intuition congruence.
Qed.

Lemma compact_collect : forall xs out older, snapshot_body_ok xs ->
  Forall (fun a => In a live_tags) out ->
  cm_run (Cursor 200 older (xs++9::29::0::out))
         (Cursor 200 (repeat 28 (length xs)++older)
                     (9::29::0::(out++read_active_bytes xs))).
Proof.
  intros xs out older X. revert out older.
  induction X as [|a xs A X IH]; intros out older O.
  - cbn [app length repeat read_active_bytes filter]. rewrite app_nil_r. constructor.
  - cbn [app length repeat].
    replace (28 :: repeat 28 (length xs) ++ older) with
      (repeat 28 (length xs) ++ 28 :: older) by (rewrite repeat_push; reflexivity).
    destruct A as [<-|[<-|A]].
    + eapply cursor_steps_trans; [apply cm_right; vm_compute; reflexivity|now apply IH].
    + eapply cursor_steps_trans; [apply cm_right; vm_compute; reflexivity|now apply IH].
    + rewrite active_known_cons by (unfold live_tags in A; simpl in A; intuition congruence).
      change (out ++ a :: read_active_bytes xs) with
        (out ++ [a] ++ read_active_bytes xs).
      rewrite app_assoc.
      eapply cursor_steps_trans; [now apply compact_return|].
      apply IH, Forall_app. split; [exact O|now constructor].
Qed.

Lemma compact_finish : forall out older,
  Forall (fun a => In a live_tags) out ->
  cm_run (Cursor 200 older (9::29::0::out))
         (Cursor 30 (29::28::older) (0::out++[9])).
Proof.
  intros out older O.
  hop (Cursor 204 (28::older) (29::0::out)) rr.
  hop (Cursor 205 (29::28::older) (0::out)) rr.
  hop (Cursor 206 (0::29::28::older) out) rr.
  hop (Cursor 206 (rev out++0::29::28::older) []) ltac:(
    replace out with (out++[]) at 1 by apply app_nil_r;
    apply cm_walk_right; eapply Forall_impl; [|exact O];
    intros a A; cases_tag A).
  hop (L 208 (rev out++0::29::28::older) [9])
    ltac:(apply cm_left_edge; [ne|vm_compute; reflexivity]).
  hop (L 208 (0::29::28::older) (out++[9])) ltac:(
    apply cm_walk_left; [discriminate|eapply Forall_impl; [|exact O]];
    intros a A; cases_tag A).
  hop (L 209 (29::28::older) (0::out++[9])) ll.
  rr.
Qed.

Theorem native_snapshot_compacts_cursor : forall xs older, snapshot_body_ok xs ->
  cm_run (Cursor 210 (28::older) (xs++[9]))
    (Cursor 30 (29::repeat 28 (S (length xs))++28::older)
            (0::read_active_bytes (xs++[9]))).
Proof.
  intros xs older X.
  hop (Cursor 200 (28::older) (xs++[9;29;0]))
    ltac:(now apply compact_setup).
  hop (Cursor 200 (repeat 28 (length xs)++28::older)
    (9::29::0::read_active_bytes xs))
    ltac:(exact (compact_collect xs [] (28::older) X (Forall_nil _))).
  rewrite active_app. now apply compact_finish, live_filter.
Qed.

Theorem native_padded_snapshot_key_cursor : forall xs older q l h r,
  snapshot_body_ok xs ->
  read_active_bytes (xs++[9]) = snapshot_payload q l h r ->
  exists past, cm_run (Cursor 210 (28::older) (xs++[9])) (key_return q h past).
Proof.
  intros xs older q l h r X E.
  destruct (native_snapshot_key_cursor q l h r
      (29::repeat 28 (S (length xs))++28::older)) as [past T].
  exists past. eapply cursor_steps_trans.
  - now apply native_snapshot_compacts_cursor.
  - rewrite E. now apply append_cursor_steps.
Qed.
