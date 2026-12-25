(* Restore the marked snapshot from the native read-key routine, leaving
   both the live canonical configuration and its dynamic key on the tape. *)
From Stdlib Require Import List Bool PeanoNat ZArith.
From CoreGraphRice Require Import Base TM Graph GraphRewrite GraphDecider Simulation
  GraphCompleteness NativeBinaryIO NativeLengthParser NativeUnaryCompare NativeTaggedCopy
  NativeResultLink NativeRuleFeed TaggedRuleDispatch NativeSnapshotAction NativeSnapshotKey.
Import ListNotations.
Local Open Scope nat_scope.

Definition key_restore_rules :=
  [GraphRule 90 6 161 6 GoLeft; GraphRule 90 7 161 7 GoLeft;
   GraphRule 161 16 162 16 GoLeft; GraphRule 162 5 163 17 GoLeft;
   GraphRule 163 8 164 8 GoLeft;
   GraphRule 164 4 165 8 GoRight; GraphRule 164 8 166 8 GoRight;
   GraphRule 165 8 167 7 GoRight; GraphRule 166 8 167 8 GoRight;
   GraphRule 167 16 170 16 GoRight]
  ++ copy_walk 161 GoLeft src_alphabet
  ++ copy_walk 162 GoLeft [6;7;9]
  ++ copy_walk 163 GoLeft [6] ++ copy_walk 164 GoLeft src_alphabet
  ++ copy_walk 165 GoRight src_alphabet ++ copy_walk 166 GoRight src_alphabet
  ++ copy_walk 167 GoRight [6;7;9;17].

Definition native_retaining_key := append_graph_rules native_snapshot_key key_restore_rules.
Definition keep_run := cursor_steps native_retaining_key.
Definition keep_read q a := find_rule (graph_rules native_retaining_key) q a.
Definition keep_R q a n b := keep_read q a = Some (GraphRule q a n b GoRight).
Definition keep_L q a n b := keep_read q a = Some (GraphRule q a n b GoLeft).

Lemma keep_right q a n b l r : keep_R q a n b ->
  keep_run (Cursor q l (a::r)) (Cursor n (b::l) r).
Proof.
  intros E. econstructor; [|constructor]. unfold cursor_step.
  cbn [cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_retaining_key) q a) with (keep_read q a).
  now rewrite E.
Qed.

Lemma keep_left q a n b l r : l <> [] -> keep_L q a n b ->
  keep_run (L q (a::l) r) (L n l (b::r)).
Proof.
  intros N E. destruct l as [|c l]; [contradiction|].
  econstructor; [|constructor]. unfold cursor_step, L.
  cbn [C cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_retaining_key) q a) with (keep_read q a).
  now rewrite E.
Qed.

Lemma restore_walk_left : forall q xs l r,
  l <> [] -> Forall (fun a => keep_L q a q a) xs ->
  keep_run (L q (xs++l) r) (L q l (rev xs++r)).
Proof.
  intros q xs l r N X. revert r.
  induction X as [|a xs A X IH]; intros r; [constructor|].
  cbn [rev app]. rewrite <- app_assoc. cbn [app].
  eapply cursor_steps_trans; [|apply IH].
  apply keep_left; [destruct xs; cbn [app]; congruence|exact A].
Qed.

Lemma restore_walk_right : forall q xs l r,
  Forall (fun a => keep_R q a q a) xs ->
  keep_run (Cursor q l (xs++r)) (Cursor q (rev xs++l) r).
Proof.
  intros q xs l r X. revert l r.
  induction X as [|a xs A X IH]; intros; [constructor|].
  cbn [rev app]. rewrite <- app_assoc. cbn [app].
  eapply cursor_steps_trans; [eapply keep_right; exact A|apply IH].
Qed.

#[local] Ltac hop m tac := eapply cursor_steps_trans with (b:=m); [tac|].
#[local] Ltac nonempty := let E := fresh in intro E;
  repeat (apply app_eq_nil in E; destruct E as [_ E]); discriminate.
#[local] Ltac rr := cbn [L C hd tl]; apply keep_right; vm_compute; reflexivity.
#[local] Ltac ll := apply keep_left; [nonempty|vm_compute; reflexivity].
#[local] Ltac norm := repeat (rewrite rev_app_distr || rewrite rev_involutive ||
  rewrite rev_repeat || rewrite <- app_assoc || cbn [rev app]).
#[local] Ltac suffices_src X :=
  eapply Forall_impl; [|exact X]; let v := fresh "v" in let Elm := fresh "Elm" in intros v Elm; apply src_two in Elm;
  destruct Elm as [-> | ->]; vm_compute; reflexivity.

Lemma key_rewind_left : forall xs older,
  xs <> [] -> src_ok xs ->
  keep_run (L 90 (rev xs ++ 16 :: older) [7])
           (L 161 (16::older) (xs++[7])).
Proof.
  intros xs older N X.
  pose proof (Forall_rev X) as R.
  remember (rev xs) as backwards eqn:E. destruct backwards as [|a rest].
  - apply (f_equal (@rev nat)) in E. rewrite rev_involutive in E. exfalso. apply N. now symmetry.
  - inversion R as [|? ? A B]; subst.
    eapply cursor_steps_trans.
    + eapply keep_left; [nonempty|]. apply src_two in A.
      destruct A as [-> | ->]; vm_compute; reflexivity.
    + rewrite <- rev_involutive with (l:=xs). (* orient via the concrete reversed prefix *)
      rewrite <- E. cbn [rev]. rewrite <- app_assoc.
      change (keep_run (L 161 (rest ++ 16 :: older) (a::[7]))
                      (L 161 (16::older) (rev rest ++ a::[7]))).
      apply restore_walk_left; [discriminate|suffices_src B].
Qed.

Lemma tag_right_fence_left : forall xs older rhs,
  src_ok xs ->
  keep_run (L 162 (rev (xs++[9])++5::older) rhs)
           (L 162 (5::older) (xs++9::rhs)).
Proof.
  intros xs older rhs X.
  replace (xs++9::rhs) with ((xs++[9])++rhs) by (norm; reflexivity).
  rewrite <- (rev_involutive (xs++[9])) at 2.
  apply restore_walk_left; [discriminate|].
  apply Forall_rev, Forall_app. split; [suffices_src X|].
  constructor; [vm_compute; reflexivity|constructor].
Qed.


Lemma restore_predecessor : forall b stem base prefix right,
  src_ok stem ->
  (b = 4 /\ base = 8 \/ b = 7 /\ base = 4) ->
  keep_run (L 163 (8::stem++base::prefix) right)
    (Cursor 167 ((if b =? 4 then 8 else 7)::stem++8::prefix) right).
Proof.
  intros b stem base prefix right X Case.
  assert (XR : src_ok (rev stem)) by now apply Forall_rev.
  hop (L 164 (stem++base::prefix) (8::right)) ll.
  hop (L 164 (base::prefix) (rev stem++8::right))
    ltac:(apply restore_walk_left; [discriminate|suffices_src X]).
  destruct Case as [[-> ->]|[-> ->]].
  - hop (Cursor 166 (8::prefix) (rev stem++8::right)) rr.
    hop (Cursor 166 (stem++8::prefix) (8::right))
     ltac:(rewrite <- rev_involutive with (l:=stem) at 2;
       apply restore_walk_right; suffices_src XR).
    rr.
  - hop (Cursor 165 (8::prefix) (rev stem++8::right)) rr.
    hop (Cursor 165 (stem++8::prefix) (8::right))
     ltac:(rewrite <- rev_involutive with (l:=stem) at 2;
       apply restore_walk_right; suffices_src XR).
    rr.
Qed.

Lemma key_restoration_shape : forall q l prefix b past,
  rev (tagged_values (rev l)) ++ 4 :: rev (tagged_nat q) ++ 8 :: prefix = b :: past ->
  exists stem base older,
    past = stem ++ base :: older /\
    src_ok stem /\
    (b = 4 /\ base = 8 \/ b = 7 /\ base = 4) /\
    rev (tagged_values (rev l)) ++ 8 :: rev (tagged_nat q) ++ 8 :: prefix =
    (if b =? 4 then 8 else 7) :: stem ++ 8 :: older.
Proof.
  intros q [|a l] prefix b past E.
  - cbn [rev tagged_values flat_map app] in E |- *. inversion E; subst.
    exists (rev (tagged_nat q)), 8, prefix.
    repeat split; try reflexivity; [apply Forall_rev, tagged_one_ok|now left].
  - assert (L : rev (tagged_values (rev (a::l))) =
        7 :: repeat 6 a ++ rev (tagged_values (rev l))).
    { cbn [rev]. rewrite tagged_values_app, tagged_values_cons_action.
      cbn [tagged_values flat_map]. rewrite app_nil_r.
      unfold tagged_nat. norm. reflexivity. }
    rewrite L in E |- *. cbn [app] in E |- *.
    rewrite <- app_assoc in E |- *. inversion E; subst.
    exists (repeat 6 a ++ rev (tagged_values (rev l))), 4, (rev (tagged_nat q)++8::prefix).
    repeat split; try solve [norm; reflexivity].
    + apply Forall_app. split; [apply tag_sixes|apply Forall_rev, tagged_values_src_ok].
    + now right.
Qed.

Lemma restore_key_source : forall q l h r prefix b past,
  rev (tagged_values (rev l)) ++ 4 :: rev (tagged_nat q) ++ 8 :: prefix = b :: past ->
  keep_run (key_return q h (rev (tagged_values r ++ [9]) ++ 5 :: repeat 6 h ++ 8 :: past))
    (Cursor 170 (16 :: rev (snapshot_payload q l h r) ++ 8 :: prefix) (tagged_values [q;h])).
Proof.
  intros q l h r prefix b past Raw.
  destruct (key_restoration_shape q l prefix b past Raw)
    as (stem & base & older & Shape & Src & Case & Restored).
  set (H := repeat 6 h). set (R := tagged_values r).
  set (key := tagged_nat q ++ H).
  set (copy := rev (R++[9]) ++ 5 :: H ++ 8 :: past).
  assert (K : src_ok key)
    by (unfold key,H; apply Forall_app; split; [apply tagged_one_ok|apply tag_sixes]).
  assert (KR : key ++ [7] = tagged_values [q;h]).
  { unfold key,H. change ((tagged_nat q ++ repeat 6 h) ++ [7] =
      tagged_nat q ++ tagged_nat h ++ []). rewrite app_nil_r. unfold tagged_nat at 3.
    now rewrite <- app_assoc. }
  unfold key_return. fold H key R copy.
  hop (L 161 (16::copy) (key++[7])) ltac:(
    apply key_rewind_left; [unfold key; intro Empty; apply app_eq_nil in Empty as [En _]; unfold tagged_nat in En; apply app_eq_nil in En as [_ En]; discriminate|exact K]).
  rewrite KR. unfold copy.
  hop (L 162 (rev (R++[9])++5::H++8::past) (16::tagged_values [q;h])) ll.
  hop (L 162 (5::H++8::past) (R++9::16::tagged_values [q;h]))
      ltac:(apply tag_right_fence_left; apply tagged_values_src_ok).
  hop (L 163 (H++8::past) (17::R++9::16::tagged_values [q;h])) ll.
  hop (L 163 (8::past) (H++17::R++9::16::tagged_values [q;h])) ltac:(
    unfold H; rewrite <- rev_repeat at 2; apply restore_walk_left; [discriminate|];
    apply Forall_forall; intros v V; apply repeat_spec in V; subst; vm_compute; reflexivity).
  set (tail := H++17::R++[9]).
  replace (H++17::R++9::16::tagged_values [q;h])
    with (tail++16::tagged_values [q;h]) by (unfold tail; norm; reflexivity).
  rewrite Shape.
  hop (Cursor 167 ((if b =? 4 then 8 else 7)::stem++8::older)
         (tail++16::tagged_values [q;h]))
    ltac:(now apply restore_predecessor).
  rewrite <- Restored.
  hop (Cursor 167 (rev tail ++ rev (tagged_values (rev l)) ++ 8 :: rev (tagged_nat q) ++ 8 :: prefix)
         (16::tagged_values [q;h]))
    ltac:(apply restore_walk_right; unfold tail; apply Forall_app; split;
    [let Sx := fresh in assert (Sx : src_ok H) by (unfold H; apply tag_sixes); suffices_src Sx|];
    constructor; [vm_compute; reflexivity|apply Forall_app; split;
      [let SR := fresh in assert (SR : src_ok R) by apply tagged_values_src_ok; suffices_src SR|constructor; [vm_compute; reflexivity|constructor]]]).
  assert (Left : rev tail ++ rev (tagged_values (rev l)) ++ 8 :: rev (tagged_nat q) ++ 8 :: prefix =
      rev (snapshot_payload q l h r) ++ 8 :: prefix).
  { unfold snapshot_payload, head_block, tail,R,H. norm. reflexivity. }
  rewrite Left. rr.
Qed.

Theorem native_retaining_key_cursor : forall q l h r prefix,
  keep_run (Cursor 30 prefix (0 :: snapshot_payload q l h r))
    (Cursor 170 (16 :: rev (snapshot_payload q l h r) ++ 8 :: prefix) (tagged_values [q;h])).
Proof.
  intros q l h r prefix.
  destruct (native_snapshot_key_cursor_shape q l h r prefix) as (b & past & _ & Raw & Read).
  eapply cursor_steps_trans; [apply append_cursor_steps; exact Read|].
  eapply restore_key_source; exact Raw.
Qed.
