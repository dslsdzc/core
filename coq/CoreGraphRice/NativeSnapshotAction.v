(* Apply staged rule fields to a represented allocated snapshot.
   Values are unary blocks. Keep each newly written value adjacent to
   the retired old one; tags 14 and 0 in the private tape are padding,
   never represented values. The active head is a marked terminator. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation
  GraphCompleteness NativeBinaryIO NativeLengthParser NativeUnaryCompare
  NativeTaggedCopy NativeRuleFeed TaggedRuleDispatch.
Import ListNotations.
Local Open Scope nat_scope.

Definition action_rules :=
  [GraphRule 10 0 11 14 GoRight;
   GraphRule 11 27 12 14 GoRight;
   GraphRule 12 0 13 0 GoRight; GraphRule 13 8 0 8 GoRight;
   GraphRule 0 25 5 14 GoRight; GraphRule 5 6 5 14 GoRight;
   GraphRule 5 26 0 14 GoRight;
   GraphRule 0 17 1 7 GoLeft; GraphRule 0 18 3 7 GoRight;
   GraphRule 1 7 90 17 GoRight; GraphRule 1 8 2 17 GoLeft;
   GraphRule 2 0 90 8 GoRight;
   GraphRule 3 7 90 17 GoRight; GraphRule 3 9 4 17 GoRight;
   GraphRule 4 0 90 9 GoLeft]
  ++ map (fun a => GraphRule 11 a 11 14 GoRight) src_alphabet
  ++ flat_map (fun q => copy_walk q GoRight src_alphabet) [0;12]
  ++ copy_walk 1 GoLeft [6;14] ++ copy_walk 3 GoRight [6].
Definition native_snapshot_action := GraphProgram 10 action_rules.
Definition act_run := cursor_steps native_snapshot_action.
Definition act_read q a := find_rule (graph_rules native_snapshot_action) q a.
Definition actR q a n b := act_read q a = Some (GraphRule q a n b GoRight).
Definition actL q a n b := act_read q a = Some (GraphRule q a n b GoLeft).

Definition motion_mark (d : direction) := if direction_eq_dec d GoLeft then 17 else 18.
Definition head_block mark v := repeat 6 v ++ [mark].
Definition staged_snapshot (s : snapshot) (r : graph_rule) :=
  tagged_nat (snap_state s) ++ 27 :: tagged_nat (rule_next_state r) ++ [0;8] ++
  tagged_values (rev (snap_left s)) ++ 25 :: repeat 6 (snap_head s) ++
  26 :: head_block (motion_mark (rule_direction r)) (rule_write_symbol r) ++
  tagged_values (snap_right s) ++ [9].

Definition read_active_bytes xs := filter (fun a => negb ((a =? 0) || (a =? 14))) xs.
Definition snapshot_payload q l h r :=
  tagged_nat q ++ 8 :: tagged_values (rev l) ++ head_block 17 h ++ tagged_values r ++ [9].
Definition snapshot_action_observe s := read_active_bytes (tape_output s).
Definition cursor_bytes c := rev (cur_left c) ++ cur_front c.

Lemma act_right : forall q a n b l r, actR q a n b ->
  act_run (Cursor q l (a::r)) (Cursor n (b::l) r).
Proof.
  intros. econstructor; [|constructor]. unfold cursor_step.
  cbn [cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_snapshot_action) q a) with (act_read q a).
  now rewrite H.
Qed.
Lemma act_left : forall q a n b l r, l <> [] -> actL q a n b ->
  act_run (L q (a::l) r) (L n l (b::r)).
Proof.
  intros q a n b [|c l] r N H; [contradiction|].
  econstructor; [|constructor]. unfold cursor_step, L.
  cbn [C cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_snapshot_action) q a) with (act_read q a).
  now rewrite H.
Qed.
Lemma act_left_edge : forall q n b l, l <> [] -> actL q 0 n b ->
  act_run (Cursor q l []) (L n l [b]).
Proof.
  intros q n b [|c l] N H; [contradiction|].
  econstructor; [|constructor]. unfold cursor_step, L.
  cbn [C cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_snapshot_action) q 0) with (act_read q 0).
  now rewrite H.
Qed.

Lemma act_sweep_right : forall q xs ys l r,
  Forall2 (fun a b => actR q a q b) xs ys ->
  act_run (Cursor q l (xs++r)) (Cursor q (rev ys++l) r).
Proof.
  intros q xs ys l r H. revert l r.
  induction H as [|a b xs ys M W IH]; intros; [constructor|].
  cbn [rev app]. rewrite <- app_assoc. cbn [app].
  eapply cursor_steps_trans; [apply act_right; exact M|apply IH].
Qed.
Lemma act_sweep_left : forall q xs ys l r,
  l <> [] -> Forall2 (fun a b => actL q a q b) xs ys ->
  act_run (L q (xs++l) r) (L q l (rev ys++r)).
Proof.
  intros q xs ys l r N H. revert l r N.
  induction H as [|a b xs ys M W IH]; intros; [constructor|].
  cbn [rev app]. rewrite <- app_assoc. cbn [app].
  eapply cursor_steps_trans; [apply act_left; [destruct xs; cbn [app]; congruence|exact M]|now apply IH].
Qed.

#[local] Ltac step_path mid tac := eapply cursor_steps_trans with (b:=mid); [tac|].
#[local] Ltac aright := cbn [L C hd tl]; apply act_right; reflexivity.
#[local] Ltac anonempty := let H := fresh "NE" in intro H; repeat (apply app_eq_nil in H; destruct H as [_ H]); discriminate.
#[local] Ltac aleft := apply act_left; [anonempty|reflexivity].
#[local] Ltac norm_lists := repeat (rewrite <- app_assoc || cbn [app]).

Lemma tag_walk_right : forall q xs l r,
  (q=0 \/ q=12) -> src_ok xs ->
  act_run (Cursor q l (xs++r)) (Cursor q (rev xs++l) r).
Proof.
  intros q xs l r Q H. apply act_sweep_right. eapply cp_keep; [exact H|].
  intros a A. apply src_two in A. destruct A as [-> | ->]; destruct Q as [-> | ->]; reflexivity.
Qed.

Lemma move_sixes_right : forall n l r,
  act_run (Cursor 3 l (repeat 6 n++r)) (Cursor 3 (repeat 6 n++l) r).
Proof.
  intros. rewrite <- (rev_repeat n 6) at 2. apply act_sweep_right.
  induction n; constructor; [reflexivity|exact IHn].
Qed.

Lemma move_pad_left : forall n k l r,
  l <> [] ->
  act_run (L 1 (repeat 6 n ++ repeat 14 k ++ l) r)
          (L 1 l (repeat 14 k ++ repeat 6 n ++ r)).
Proof.
  intros n k l r N.
  pose proof (act_sweep_left 1 (repeat 6 n ++ repeat 14 k) (repeat 6 n ++ repeat 14 k)
    l r N) as Sweep.
  rewrite <- app_assoc in Sweep. rewrite rev_app_distr, !rev_repeat, <- app_assoc in Sweep.
  apply Sweep, cp_keep with (P:=fun a => a=6 \/ a=14).
  - apply Forall_app; split; apply Forall_forall; intros a A; apply repeat_spec in A; subst; tauto.
  - intros a [-> | ->]; reflexivity.
Qed.

Lemma retire_state : forall xs l r,
  src_ok xs ->
  act_run (Cursor 11 l (xs++r)) (Cursor 11 (repeat 14 (length xs)++l) r).
Proof.
  intros xs l r A.
  rewrite <- (rev_repeat (length xs) 14) at 1.
  apply act_sweep_right.
  induction A as [|a xs X W IH]; cbn [length repeat]; constructor; [|exact IH].
  apply src_two in X. destruct X as [-> | ->]; reflexivity.
Qed.

Lemma retire_head : forall n l r,
  act_run (Cursor 5 l (repeat 6 n++r)) (Cursor 5 (repeat 14 n++l) r).
Proof.
  intros. rewrite <- (rev_repeat n 14) at 1.
  apply act_sweep_right. induction n; constructor; [reflexivity|exact IHn].
Qed.

Lemma tagged_one_ok : forall n, src_ok (tagged_nat n).
Proof.
  intros n. pose proof (tagged_values_src_ok [n]) as H.
  unfold tagged_values in H. cbn [flat_map] in H. now rewrite app_nil_r in H.
Qed.

Lemma active_keep : forall xs, src_ok xs -> read_active_bytes xs = xs.
Proof.
  intros xs H. induction H as [|a xs A W IH]; [reflexivity|].
  apply src_two in A. destruct A as [-> | ->]; unfold read_active_bytes in *;
    cbn [filter Nat.eqb negb orb]; rewrite IH; reflexivity.
Qed.
Lemma active_padding : forall n, read_active_bytes (repeat 14 n) = [].
Proof. unfold read_active_bytes. induction n; [reflexivity|exact IHn]. Qed.
Lemma active_app : forall a b, read_active_bytes (a++b) = read_active_bytes a ++ read_active_bytes b.
Proof. intros. apply filter_app. Qed.
Lemma active_sixes : forall n, read_active_bytes (repeat 6 n) = repeat 6 n.
Proof. intros. apply active_keep, tag_sixes. Qed.

Definition action_meta s r :=
  rev (tagged_nat (rule_next_state r)) ++ repeat 14 (S (S (length (tagged_nat (snap_state s))))).
Definition prepared_action s r :=
  Cursor 0 (repeat 14 (S (S (snap_head s))) ++
              rev (tagged_values (rev (snap_left s))) ++ 8 :: 0 :: action_meta s r)
    (head_block (motion_mark (rule_direction r)) (rule_write_symbol r) ++
      tagged_values (snap_right s) ++ [9]).

Definition cursor_with_older older c :=
  Cursor (cur_state c) (cur_left c ++ older) (cur_front c).

Theorem native_stage_snapshot_action_framed : forall s r older,
  act_run (Cursor 10 older (0 :: staged_snapshot s r))
          (cursor_with_older older (prepared_action s r)).
Proof.
  intros s r older. unfold staged_snapshot, cursor_with_older, prepared_action.
  cbn [cur_state cur_left cur_front].
  set (old := tagged_nat (snap_state s)).
  set (next := tagged_nat (rule_next_state r)).
  set (left := tagged_values (rev (snap_left s))).
  set (oldsize := snap_head s).
  set (rest := head_block (motion_mark (rule_direction r)) (rule_write_symbol r) ++
                 tagged_values (snap_right s) ++ [9]).
  norm_lists.
  step_path (Cursor 11 (14::older) (old ++ 27 :: next ++ 0 :: 8 :: left ++ 25 ::
              repeat 6 oldsize ++ 26 :: rest)) aright.
  step_path (Cursor 11 (repeat 14 (length old) ++ 14::older) (27 :: next ++ 0 :: 8 :: left ++ 25 ::
              repeat 6 oldsize ++ 26 :: rest))
    ltac:(apply retire_state, tagged_one_ok).
  step_path (Cursor 12 (14 :: repeat 14 (length old) ++ 14::older) (next ++ 0 :: 8 :: left ++ 25 ::
              repeat 6 oldsize ++ 26 :: rest)) aright.
  assert (Et : 14 :: repeat 14 (length old) ++ 14::older = repeat 14 (S (S (length old))) ++ older).
  { now rewrite repeat_push. }
  rewrite Et. fold old next.
  step_path (Cursor 12 (action_meta s r ++ older) (0 :: 8 :: left ++ 25 :: repeat 6 oldsize ++ 26 :: rest))
    ltac:(unfold action_meta; fold old next; rewrite <- app_assoc;
      apply tag_walk_right; [now right|apply tagged_one_ok]).
  step_path (Cursor 13 (0 :: action_meta s r ++ older) (8 :: left ++ 25 :: repeat 6 oldsize ++ 26 :: rest)) aright.
  step_path (Cursor 0 (8 :: 0 :: action_meta s r ++ older) (left ++ 25 :: repeat 6 oldsize ++ 26 :: rest)) aright.
  step_path (Cursor 0 (rev left ++ 8 :: 0 :: action_meta s r ++ older) (25 :: repeat 6 oldsize ++ 26 :: rest))
    ltac:(apply tag_walk_right; [now left|apply tagged_values_src_ok]).
  step_path (Cursor 5 (14 :: rev left ++ 8 :: 0 :: action_meta s r ++ older) (repeat 6 oldsize ++ 26 :: rest)) aright.
  step_path (Cursor 5 (repeat 14 oldsize ++ 14 :: rev left ++ 8 :: 0 :: action_meta s r ++ older) (26 :: rest))
    ltac:(apply retire_head).
  rewrite repeat_push. aright.
Qed.

Theorem native_stage_snapshot_action : forall s r,
  act_run (Cursor 10 [] (0 :: staged_snapshot s r)) (prepared_action s r).
Proof.
  intros s r. pose proof (native_stage_snapshot_action_framed s r []) as H.
  unfold cursor_with_older in H. now rewrite app_nil_r in H.
Qed.

Lemma active_known_cons : forall a xs,
  a = 6 \/ a = 7 \/ a = 8 \/ a = 9 \/ a = 17 ->
  read_active_bytes (a::xs) = a :: read_active_bytes xs.
Proof. intros a xs [-> | [-> | [-> | [-> | ->]]]]; reflexivity. Qed.
Lemma keep8 : forall xs, read_active_bytes (8::xs) = 8::read_active_bytes xs. Proof. reflexivity. Qed.
Lemma keep9 : forall xs, read_active_bytes (9::xs) = 9::read_active_bytes xs. Proof. reflexivity. Qed.
Lemma keep17 : forall xs, read_active_bytes (17::xs) = 17::read_active_bytes xs. Proof. reflexivity. Qed.
Lemma keep7 : forall xs, read_active_bytes (7::xs) = 7::read_active_bytes xs. Proof. reflexivity. Qed.
Lemma active_zero_cons : forall xs, read_active_bytes (0 :: xs) = read_active_bytes xs.
Proof. reflexivity. Qed.
Lemma active_map_norm_left : forall meta,
  read_active_bytes (rev (0 :: meta)) = read_active_bytes (rev meta).
Proof.
  intros. cbn [rev]. rewrite active_app. change (read_active_bytes (rev meta) ++ [] = read_active_bytes (rev meta)).
  apply app_nil_r.
Qed.

Lemma keep_tagged_values : forall vs, read_active_bytes (tagged_values vs) = tagged_values vs.
Proof. intros; apply active_keep, tagged_values_src_ok. Qed.
Lemma keep_tagged_nat : forall n, read_active_bytes (tagged_nat n) = tagged_nat n.
Proof. intros; apply active_keep, tagged_one_ok. Qed.
Lemma keep_nil : read_active_bytes [] = []. Proof. reflexivity. Qed.
Lemma tagged_values_cons_action : forall n r, tagged_values (n::r) = tagged_nat n ++ tagged_values r.
Proof. reflexivity. Qed.

Definition moving_cursor (d : direction) l new r dead meta :=
  Cursor 0 (repeat 14 dead ++ rev (tagged_values (rev l)) ++ 8 :: 0 :: meta)
    (head_block (motion_mark d) new ++ tagged_values r ++ [9]).

Definition canonical_tape l h r :=
  8 :: tagged_values (rev l) ++ head_block 17 h ++ tagged_values r ++ [9].

Definition moved_tape (d : direction) l new r :=
  match d with
  | GoLeft => canonical_tape (tl l) (hd 0 l) (new::r)
  | GoRight => canonical_tape (new::l) (hd 0 r) (tl r)
  end.

#[local] Ltac active_norm :=
  unfold cursor_bytes, head_block, canonical_tape;
  cbn [cur_left cur_front L C hd tl];
  repeat (rewrite rev_app_distr || cbn [rev app]);
  repeat (rewrite rev_repeat || rewrite rev_involutive);
  norm_lists;
  repeat (rewrite active_app || rewrite active_zero_cons || rewrite active_padding ||
          rewrite active_sixes || rewrite keep_tagged_values || rewrite keep_tagged_nat || rewrite keep_nil ||
          rewrite keep8 || rewrite keep9 || rewrite keep17 || rewrite keep7 || cbn [app]);
  norm_lists.

Definition action_body_ok xs := Forall (fun a => In a [0;14;6;7;8;17]) xs.

Lemma action_body_src : forall xs, src_ok xs -> action_body_ok xs.
Proof.
  intros xs H. eapply Forall_impl; [|exact H].
  intros a A. apply src_two in A. destruct A as [-> | ->]; simpl; tauto.
Qed.

#[local] Ltac body_safe :=
  try unfold action_body_ok;
  repeat first [apply Forall_app; split | apply Forall_rev |
    apply action_body_src, tagged_values_src_ok | apply action_body_src, tagged_one_ok |
    apply action_body_src, tag_sixes |
    solve [apply Forall_forall; intros x X; apply repeat_spec in X; subst; simpl; tauto] |
    constructor; [simpl; tauto|] | constructor].

Definition action_exit_shape meta c :=
  exists past body, c = Cursor 90 (past ++ meta) (body ++ [9]) /\ action_body_ok past /\ action_body_ok body.

Lemma move_from_staged_left : forall l new r pad meta,
  exists c, act_run (moving_cursor GoLeft l new r pad meta) c /\
    cur_state c = 90 /\ cur_front c <> [] /\
    (read_active_bytes (cursor_bytes c) = read_active_bytes (rev meta) ++ moved_tape GoLeft l new r) /\
    action_exit_shape meta c.
Proof.
  intros [|a l] new r pad meta.
  - set (out := repeat 14 pad ++ tagged_nat new ++ tagged_values r ++ [9]).
    exists (Cursor 90 (8::meta) (17::out)).
    split.
    + unfold moving_cursor, head_block. cbn [rev flat_map app]. norm_lists.
      step_path (Cursor 0 (repeat 6 new ++ repeat 14 pad ++ 8 :: 0 :: meta)
                (17 :: tagged_values r ++ [9]))
        ltac:(rewrite <- (rev_repeat new 6) at 2;
          apply tag_walk_right; [now left|apply tag_sixes]).
      step_path (L 1 (repeat 6 new ++ repeat 14 pad ++ 8 :: 0 :: meta) (7 :: tagged_values r ++ [9]))
        aleft.
      step_path (L 1 (8 :: 0 :: meta) out)
        ltac:(unfold out, tagged_nat; norm_lists; apply move_pad_left; discriminate).
      step_path (L 2 (0 :: meta) (17 :: out)) aleft.
      aright.
    + split; [reflexivity|]. split; [discriminate|]. split.
      {       cbn [moved_tape tl hd]. unfold out.
      active_norm. rewrite tagged_values_cons_action. unfold tagged_nat, head_block.
      cbn [repeat]. norm_lists. reflexivity. }
      { unfold action_exit_shape. exists [8], (17 :: repeat 14 pad ++ tagged_nat new ++ tagged_values r).
         split; [unfold out; norm_lists; reflexivity|split; body_safe]. }
  - set (left := tagged_values (rev l)).
    set (ledge := repeat 6 a ++ rev left ++ 8 :: 0 :: meta).
    set (out := repeat 14 pad ++ tagged_nat new ++ tagged_values r ++ [9]).
    exists (Cursor 90 (17 :: ledge) out).
    split.
    + unfold moving_cursor. cbn [rev]. rewrite tagged_values_app.
      unfold tagged_values at 2. cbn [flat_map]. rewrite app_nil_r.
      fold left. unfold tagged_nat at 1.
      repeat (rewrite rev_app_distr || cbn [rev app]). rewrite rev_repeat. norm_lists.
      fold ledge. unfold head_block. cbn [motion_mark direction_eq_dec]. norm_lists.
      step_path (Cursor 0 (repeat 6 new ++ repeat 14 pad ++ 7 :: ledge)
                (17 :: tagged_values r ++ [9]))
        ltac:(rewrite <- (rev_repeat new 6) at 2; apply tag_walk_right; [now left|apply tag_sixes]).
      step_path (L 1 (repeat 6 new ++ repeat 14 pad ++ 7 :: ledge) (7 :: tagged_values r ++ [9]))
        aleft.
      step_path (L 1 (7::ledge) out)
        ltac:(unfold out, tagged_nat; norm_lists; apply move_pad_left; discriminate).
      aright.
    + split; [reflexivity|]. split; [cbn [cur_front]; unfold out; anonempty|]. split.
      {       cbn [moved_tape tl hd]. unfold ledge, out, left.
      active_norm. rewrite tagged_values_cons_action.
      unfold tagged_nat, head_block. norm_lists. reflexivity. }
      { unfold action_exit_shape. exists (17 :: repeat 6 a ++ rev (tagged_values (rev l)) ++ [8;0]), (repeat 14 pad ++ tagged_nat new ++ tagged_values r).
         split; [unfold ledge, left, out; norm_lists; reflexivity|split; body_safe]. }
Qed.

Lemma move_from_staged_right : forall l new r pad meta,
  exists c, act_run (moving_cursor GoRight l new r pad meta) c /\
    cur_state c = 90 /\ cur_front c <> [] /\
    (read_active_bytes (cursor_bytes c) = read_active_bytes (rev meta) ++ moved_tape GoRight l new r) /\
    action_exit_shape meta c.
Proof.
  intros l new [|a r] pad meta.
  - set (back := 7 :: repeat 6 new ++ repeat 14 pad ++
                rev (tagged_values (rev l)) ++ 8 :: 0 :: meta).
    exists (L 90 (17 :: back) [9]).
    split.
    + unfold moving_cursor, head_block. cbn [app]. norm_lists.
      step_path (Cursor 0 (repeat 6 new ++ repeat 14 pad ++ rev (tagged_values (rev l)) ++
                  8 :: 0 :: meta) [18;9])
        ltac:(rewrite <- (rev_repeat new 6) at 2; apply tag_walk_right; [now left|apply tag_sixes]).
      step_path (Cursor 3 back [9]) aright.
      step_path (Cursor 4 (17 :: back) []) aright.
      apply act_left_edge; [discriminate|reflexivity].
    + split; [reflexivity|]. split; [discriminate|]. split.
      {       unfold moved_tape, canonical_tape. cbn [tl hd rev]. unfold back.
      rewrite tagged_values_app. rewrite tagged_values_cons_action. cbn [rev].
      active_norm. unfold tagged_nat, head_block.
      cbn [repeat]. norm_lists. reflexivity. }
      { unfold action_exit_shape. exists (7 :: repeat 6 new ++ repeat 14 pad ++ rev (tagged_values (rev l)) ++ [8;0]), [17].
         split; [unfold L, C, back; norm_lists; reflexivity|split; body_safe]. }
  - set (back := 7 :: repeat 6 new ++ repeat 14 pad ++
                rev (tagged_values (rev l)) ++ 8 :: 0 :: meta).
    exists (Cursor 90 (17 :: repeat 6 a ++ back) (tagged_values r ++ [9])).
    split.
    + unfold moving_cursor, head_block. rewrite tagged_values_cons_action. unfold tagged_nat.
      norm_lists.
      step_path (Cursor 0 (repeat 6 new ++ repeat 14 pad ++ rev (tagged_values (rev l)) ++
                  8 :: 0 :: meta) (18 :: repeat 6 a ++ 7 :: tagged_values r ++ [9]))
        ltac:(rewrite <- (rev_repeat new 6) at 2; apply tag_walk_right; [now left|apply tag_sixes]).
      step_path (Cursor 3 back (repeat 6 a ++ 7 :: tagged_values r ++ [9])) aright.
      step_path (Cursor 3 (repeat 6 a ++ back) (7 :: tagged_values r ++ [9]))
        ltac:(apply move_sixes_right).
      aright.
    + split; [reflexivity|]. split; [cbn [cur_front]; anonempty|]. split.
      {       cbn [moved_tape tl hd]. unfold back.
      active_norm. cbn [rev]. rewrite tagged_values_app, tagged_values_cons_action.
      unfold tagged_nat, head_block. cbn [tagged_values flat_map]. norm_lists. reflexivity. }
      { unfold action_exit_shape. exists (17 :: repeat 6 a ++ 7 :: repeat 6 new ++ repeat 14 pad ++ rev (tagged_values (rev l)) ++ [8;0]), (tagged_values r).
         split; [unfold back; norm_lists; reflexivity|split; body_safe]. }
Qed.

Definition payload_of s :=
  snapshot_payload (snap_state s) (snap_left s) (snap_head s) (snap_right s).

Lemma state_adoption_exact : forall s r,
  read_active_bytes (rev (action_meta s r)) = tagged_nat (rule_next_state r).
Proof.
  intros. unfold action_meta. rewrite rev_app_distr, rev_repeat, rev_involutive,
    active_app, active_padding, keep_tagged_nat. reflexivity.
Qed.

Theorem native_snapshot_action_cursor : forall s r,
  exists c, act_run (Cursor 10 [] (0 :: staged_snapshot s r)) c /\
    cur_state c = 90 /\ cur_front c <> [] /\
    read_active_bytes (cursor_bytes c) = payload_of (rule_result s r).
Proof.
  intros s r.
  pose proof (native_stage_snapshot_action s r) as Pre.
  change (act_run (Cursor 10 [] (0 :: staged_snapshot s r))
    (moving_cursor (rule_direction r) (snap_left s) (rule_write_symbol r)
      (snap_right s) (S (S (snap_head s))) (action_meta s r))) in Pre.
  destruct (rule_direction r) eqn:D.
  - destruct (move_from_staged_left (snap_left s) (rule_write_symbol r)
      (snap_right s) (S (S (snap_head s))) (action_meta s r)) as [c [Run [Exit [Ne [End _]]]]].
    exists c. split; [eapply cursor_steps_trans; eassumption|].
    split; [exact Exit|]. split; [exact Ne|].
    rewrite End, state_adoption_exact. unfold payload_of, rule_result, snapshot_payload.
    rewrite D. destruct (snap_left s); reflexivity.
  - destruct (move_from_staged_right (snap_left s) (rule_write_symbol r)
      (snap_right s) (S (S (snap_head s))) (action_meta s r)) as [c [Run [Exit [Ne [End _]]]]].
    exists c. split; [eapply cursor_steps_trans; eassumption|].
    split; [exact Exit|]. split; [exact Ne|].
    rewrite End, state_adoption_exact. unfold payload_of, rule_result, snapshot_payload.
    rewrite D. destruct (snap_right s); reflexivity.
Qed.

Theorem native_snapshot_action_graph : forall s r,
  exists raw, graph_computes native_snapshot_action (staged_snapshot s r) raw /\
    read_active_bytes raw = payload_of (rule_result s r).
Proof.
  intros s r.
  destruct (native_snapshot_action_cursor s r) as [c [Run [Exit [Ne Obs]]]].
  destruct (cursor_steps_native _ _ _ 1%Z Run eq_refl) as [z [Odd Steps]].
  set (finish := cursor_snapshot c z) in *.
  exists (tape_output finish). split.
  - exists (encode_config finish). split; [exact Steps|]. split.
    + rewrite graph_step_encode_rule_cases by exact Odd.
      change (match act_read (cur_state c) (snap_head finish) with
        | Some a => Some (encode_config (rule_result finish a)) | None => None end = None).
      now rewrite Exit.
    + apply decode_output_encode. exact Odd.
  - unfold finish, cursor_snapshot, tape_front, tape_output.
    unfold cursor_bytes in Obs. change (read_active_bytes
      (rev (cur_left c) ++ hd 0 (cur_front c) :: tl (cur_front c)) = payload_of (rule_result s r)).
    destruct (cur_front c); [contradiction|exact Obs].
Qed.

Theorem native_snapshot_action_exact : forall s r raw,
  graph_computes native_snapshot_action (staged_snapshot s r) raw ->
  read_active_bytes raw = payload_of (rule_result s r).
Proof.
  intros. destruct (native_snapshot_action_graph s r) as [correct [Run Same]].
  assert (raw = correct) by (eapply native_graph_output_unique; eassumption).
  now subst raw.
Qed.

Definition allocated_cells (s : snapshot) := length (snap_left s) + 1 + length (snap_right s).
Definition at_move_boundary (s : snapshot) dir :=
  match dir with
  | GoLeft => match snap_left s with [] => true | _ => false end
  | GoRight => match snap_right s with [] => true | _ => false end
  end.

Lemma action_allocates_exactly_at_boundary : forall s r,
  allocated_cells (rule_result s r) =
  allocated_cells s + (if at_move_boundary s (rule_direction r) then 1 else 0).
Proof.
  intros [q left a right z] [from symbol next write dir].
  destruct dir, left, right; unfold allocated_cells, rule_result, at_move_boundary;
    cbn; lia.
Qed.

Theorem native_action_agrees_with_canonical_graph_step : forall p s r,
  valid_tm_config s ->
  find_rule (graph_rules p) (snap_state s) (snap_head s) = Some r ->
  exists raw s',
    graph_step p (encode_config s) = Some (encode_config s') /\
    graph_computes native_snapshot_action (staged_snapshot s r) raw /\
    read_active_bytes raw = payload_of s' /\
    snap_base s' = match rule_direction r with
      | GoLeft => (snap_base s - 2)%Z
      | GoRight => (snap_base s + 2)%Z
      end /\
    allocated_cells s' =
      allocated_cells s + (if at_move_boundary s (rule_direction r) then 1 else 0).
Proof.
  intros p s r V Chosen.
  destruct (native_snapshot_action_graph s r) as [raw [Run Exact]].
  exists raw, (rule_result s r). split.
  - rewrite graph_step_encode_rule_cases by exact V. now rewrite Chosen.
  - split; [exact Run|]. split; [exact Exact|]. split.
    + destruct r as [from a next write dir]; destruct dir; reflexivity.
    + apply action_allocates_exactly_at_boundary.
Qed.

(* Executable observer for the normalized payload. Its bounds depend only
   on the finite represented lists, not on the numerical cell labels. *)
Fixpoint read_head_digit (xs : list nat) : option (nat * bool * list nat) :=
  match xs with
  | 7 :: rest => Some (0,false,rest)
  | 17 :: rest => Some (0,true,rest)
  | 6 :: rest =>
      match read_head_digit rest with
      | Some (n,marked,tail) => Some (S n,marked,tail)
      | None => None
      end
  | _ => None
  end.

Lemma read_head_digit_exact : forall n (marked : bool) tail,
  read_head_digit (repeat 6 n ++ (if marked then 17 else 7) :: tail) =
  Some (n,marked,tail).
Proof.
  induction n; intros m tail; [now destruct m|].
  cbn [repeat app read_head_digit]. now rewrite IHn.
Qed.

Fixpoint read_left_payload fuel xs : option (list nat * nat * list nat) :=
  match fuel with
  | 0 => None
  | S k =>
    match read_head_digit xs with
    | Some (n,true,tail) => Some ([],n,tail)
    | Some (n,false,tail) =>
      match read_left_payload k tail with
      | Some (past,h,suffix) => Some (n::past,h,suffix)
      | None => None
      end
    | None => None
    end
  end.

Fixpoint read_right_payload fuel xs : option (list nat) :=
  match xs with
  | [9] => Some []
  | _ =>
    match fuel with
    | 0 => None
    | S k =>
      match read_tagged_nat xs with
      | Some (n,tail) => option_map (cons n) (read_right_payload k tail)
      | None => None
      end
    end
  end.

Lemma left_payload_exact : forall vs h tail fuel, length vs < fuel ->
  read_left_payload fuel (tagged_values vs ++ head_block 17 h ++ tail) = Some (vs,h,tail).
Proof.
  induction vs as [|a vs IH]; intros h tail [|fuel] Len; try (cbn in Len; lia).
  - change (read_left_payload (S fuel) (head_block 17 h ++ tail) = Some ([],h,tail)).
    unfold head_block. rewrite <- app_assoc. cbn [app read_left_payload].
    pose proof (read_head_digit_exact h true tail) as H.
    cbn in H. now rewrite H.
  - rewrite tagged_values_cons_action. unfold tagged_nat at 1. norm_lists.
    cbn [read_left_payload]. rewrite (read_head_digit_exact a false).
    rewrite IH; [reflexivity|cbn in Len; lia].
Qed.

Lemma right_payload_exact : forall vs fuel, length vs <= fuel ->
  read_right_payload fuel (tagged_values vs ++ [9]) = Some vs.
Proof.
  induction vs as [|a vs IH]; intros [|fuel] Len; try (cbn in Len; lia); [reflexivity|reflexivity|].
  rewrite tagged_values_cons_action, <- app_assoc.
  assert (N : read_tagged_nat (tagged_nat a ++ (tagged_values vs ++ [9])) =
      Some (a,tagged_values vs ++ [9])) by apply read_tagged_nat_exact.
  assert (S : read_right_payload (S fuel) (tagged_nat a ++ (tagged_values vs ++ [9])) =
    option_map (cons a) (read_right_payload fuel (tagged_values vs ++ [9]))).
  { unfold tagged_nat in *. destruct a; cbn [repeat app read_right_payload] in N |- *; now rewrite N. }
  rewrite S, IH; [reflexivity|cbn in Len; lia].
Qed.

Lemma tagged_value_count_bound : forall xs, length xs <= length (tagged_values xs).
Proof.
  induction xs as [|a xs IH]; [reflexivity|].
  rewrite tagged_values_cons_action, length_app. unfold tagged_nat.
  rewrite length_app. cbn [length]. lia.
Qed.

Definition decode_snapshot_payload xs : option (nat * list nat * nat * list nat) :=
  let fuel := length xs in
  match read_tagged_nat xs with
  | Some (q,8::tape) =>
    match read_left_payload fuel tape with
    | Some (older,h,tail) =>
      match read_right_payload fuel tail with
      | Some r => Some (q,rev older,h,r)
      | None => None
      end
    | None => None
    end
  | _ => None
  end.

Theorem decode_snapshot_payload_exact : forall q l h r,
  decode_snapshot_payload (snapshot_payload q l h r) = Some (q,l,h,r).
Proof.
  intros. unfold decode_snapshot_payload, snapshot_payload.
  rewrite read_tagged_nat_exact, left_payload_exact, right_payload_exact.
  - now rewrite rev_involutive.
  - rewrite length_app. cbn [length]. repeat rewrite length_app.
    pose proof (tagged_value_count_bound r). lia.
  - rewrite length_app. cbn [length]. repeat rewrite length_app.
    pose proof (tagged_value_count_bound (rev l)). lia.
Qed.

Theorem native_snapshot_action_decodes : forall s r raw,
  graph_computes native_snapshot_action (staged_snapshot s r) raw ->
  let last := rule_result s r in
  decode_snapshot_payload (read_active_bytes raw) =
    Some (snap_state last, snap_left last, snap_head last, snap_right last).
Proof.
  intros. rewrite (native_snapshot_action_exact _ _ _ H).
  apply decode_snapshot_payload_exact.
Qed.

(* Retain the older left tape and obtain the exact right fence, not just a
   decoded observation of the final cursor. *)
Theorem native_snapshot_action_framed_cursor : forall s r older,
  exists back front,
    act_run (Cursor 10 older (0::staged_snapshot s r))
            (Cursor 90 (back++older) (front++[9])) /\
    action_body_ok back /\ action_body_ok front /\
    read_active_bytes (rev back ++ front ++ [9]) = payload_of (rule_result s r).
Proof.
  intros s r older.
  pose proof (native_stage_snapshot_action_framed s r older) as Pre.
  unfold cursor_with_older, prepared_action in Pre.
  cbn [cur_state cur_left cur_front] in Pre.
  repeat rewrite <- app_assoc in Pre.
  set (meta := action_meta s r ++ older) in *.
  change (act_run (Cursor 10 older (0::staged_snapshot s r))
    (moving_cursor (rule_direction r) (snap_left s) (rule_write_symbol r)
      (snap_right s) (S (S (snap_head s))) meta)) in Pre.
  assert (M : action_body_ok (action_meta s r))
    by (unfold action_meta; apply Forall_app; split; body_safe).
  assert (finish : forall d c,
    act_run (moving_cursor d (snap_left s) (rule_write_symbol r)
      (snap_right s) (S (S (snap_head s))) meta) c ->
    read_active_bytes (cursor_bytes c) = read_active_bytes (rev meta) ++
      moved_tape d (snap_left s) (rule_write_symbol r) (snap_right s) ->
    action_exit_shape meta c -> rule_direction r = d ->
    exists back front,
      act_run (Cursor 10 older (0::staged_snapshot s r))
              (Cursor 90 (back++older) (front++[9])) /\
      action_body_ok back /\ action_body_ok front /\
      read_active_bytes (rev back ++ front ++ [9]) = payload_of (rule_result s r)).
  { intros d c Run Obs (past & front & -> & P & F) D.
    exists (past++action_meta s r), front.
    pose proof Pre as Init. rewrite D in Init.
    split.
    { rewrite <- app_assoc. eapply cursor_steps_trans; eassumption. }
    split; [now apply Forall_app|]. split; [exact F|].
    unfold cursor_bytes in Obs. cbn [cur_left cur_front] in Obs.
    unfold meta in Obs. rewrite (app_assoc past) in Obs.
    rewrite !rev_app_distr, <- app_assoc, !active_app in Obs.
    rewrite <- !app_assoc in Obs.
    assert (E : read_active_bytes (rev (action_meta s r)) = tagged_nat (rule_next_state r))
      by apply state_adoption_exact.
    rewrite E in Obs.
    apply app_inv_head in Obs.
    rewrite rev_app_distr, !active_app in *. rewrite <- !app_assoc.
    rewrite E, Obs.
    unfold payload_of, rule_result, snapshot_payload. rewrite D.
    destruct d, (snap_left s), (snap_right s); reflexivity. }
  destruct (rule_direction r) eqn:D.
  - destruct (move_from_staged_left (snap_left s) (rule_write_symbol r)
      (snap_right s) (S (S (snap_head s))) meta) as (c & T & _ & _ & E & F).
    eapply finish; eauto.
  - destruct (move_from_staged_right (snap_left s) (rule_write_symbol r)
      (snap_right s) (S (S (snap_head s))) meta) as (c & T & _ & _ & E & F).
    eapply finish; eauto.
Qed.
