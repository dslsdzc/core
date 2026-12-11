(* The physical tail of re-entry: retire the previous arena up to its
   actual boundary, materialize explicit zero cells, and jump to the
   existing graph writeback state with the rule bank untouched. *)
From Stdlib Require Import List Bool PeanoNat ZArith.
From CoreGraphRice Require Import Base TM GraphRewrite GraphDecider NativeLengthParser
  NativeBinaryIO NativeUnaryCompare NativeTaggedCopy NativeResultLink NativeRuleFeed
  NativeSnapshotAction NativeRoundAssembler NativeLookupReturn NativeSnapshotResume.
Import ListNotations.
Local Open Scope nat_scope.
Set Warnings "-abstract-large-number".

Definition arun := cursor_steps native_assembly_only.
Definition aread q a := find_rule (graph_rules native_assembly_only) q a.
Definition arR q a n b := aread q a = Some (GraphRule q a n b GoRight).
Definition arL q a n b := aread q a = Some (GraphRule q a n b GoLeft).
Definition ar_dirty xs := Forall (fun a => In a (without [40] assembly_alphabet)) xs.
Definition stage_rail := [0;6;7;8;17;18;25;26;27].
Definition shadow_byte a := if a =? 0 then 41 else a.
Definition unshadow_byte a := if a =? 41 then 0 else a.

Lemma ar_right q a n b l r : arR q a n b ->
  arun (Cursor q l (a::r)) (Cursor n (b::l) r).
Proof.
  intros E. econstructor; [|constructor]. unfold cursor_step.
  cbn [cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_assembly_only) q a) with (aread q a).
  now rewrite E.
Qed.
Lemma ar_left q a n b l r : l <> [] -> arL q a n b ->
  arun (L q (a::l) r) (L n l (b::r)).
Proof.
  intros N E. destruct l as [|c l]; [contradiction|].
  econstructor; [|constructor]. unfold cursor_step, L.
  cbn [C cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_assembly_only) q a) with (aread q a).
  now rewrite E.
Qed.
Lemma ar_right_forall : forall q xs ys l r,
  Forall2 (fun a b => arR q a q b) xs ys ->
  arun (Cursor q l (xs++r)) (Cursor q (rev ys++l) r).
Proof.
  intros q xs ys l r X. revert l r.
  induction X as [|a b xs ys E X IH]; intros; [constructor|].
  cbn [app rev]. rewrite <- app_assoc. cbn [app].
  eapply cursor_steps_trans; [eapply ar_right; exact E|apply IH].
Qed.
Lemma ar_left_forall : forall q xs l r,
  l <> [] -> Forall (fun a => arL q a q a) xs ->
  arun (L q (xs++l) r) (L q l (rev xs++r)).
Proof.
  intros q xs l r N X. revert r. induction X as [|a xs E X IH]; intros; [constructor|].
  cbn [app rev]. rewrite <- app_assoc. cbn [app].
  eapply cursor_steps_trans; [eapply ar_left; [destruct xs; cbn [app]; congruence|exact E]|apply IH].
Qed.

#[local] Ltac walk_cases H :=
  repeat (destruct H as [<-|H]; [vm_compute; reflexivity|]); contradiction.
#[local] Ltac sr := cbn [L C hd tl]; apply ar_right; vm_compute; reflexivity.
#[local] Ltac ne := let E := fresh in intro E;
  repeat (apply app_eq_nil in E; destruct E as [_ E]); discriminate.
#[local] Ltac hop m t := eapply cursor_steps_trans with (b:=m); [t|].

Lemma retire_assembly_rail : forall dirty l r,
  ar_dirty dirty ->
  arun (Cursor 5802 l (dirty++r))
       (Cursor 5802 (repeat 28 (length dirty)++l) r).
Proof.
  intros dirty l r X. rewrite <- rev_repeat at 1.
  apply ar_right_forall.
  induction X as [|a xs E X IH]; cbn [length repeat]; constructor; [|exact IH].
  vm_compute in E. walk_cases E.
Qed.

Lemma materialize_zero_stage : forall bytes l r,
  Forall (fun a => In a stage_rail) bytes ->
  arun (Cursor 5803 l (map shadow_byte bytes++r))
       (Cursor 5803 (rev bytes++l) r).
Proof.
  intros bytes l r X. apply ar_right_forall.
  induction X as [|a xs E X IH]; cbn [map]; constructor; [|exact IH].
  cbn [stage_rail In] in E. walk_cases E.
Qed.

Lemma rewind_clean_stage : forall bytes older r,
  Forall (fun a => In a stage_rail) bytes ->
  arun (L 5804 (rev bytes++57::older) r)
       (L 5804 (57::older) (bytes++r)).
Proof.
  intros bytes older r X. rewrite <- (rev_involutive bytes) at 2.
  apply ar_left_forall; [discriminate|].
  apply Forall_rev in X. eapply Forall_impl; [|exact X].
  intros a A. cbn [stage_rail In] in A. walk_cases A.
Qed.

Theorem native_cleanup_reenters_writeback : forall dirty bank bytes,
  ar_dirty dirty -> Forall (fun a => In a stage_rail) bytes ->
  arun (Cursor 5802 (12::bank) (dirty++40::map shadow_byte (bytes++[9])))
       (Cursor 216 (repeat 28 (S (length dirty))++12::bank) (bytes++[9])).
Proof.
  intros dirty bank bytes G B. rewrite map_app. cbn [map shadow_byte].
  set (left := repeat 28 (length dirty)++12::bank).
  hop (Cursor 5802 left (40::map shadow_byte bytes++[9]))
      ltac:(now apply retire_assembly_rail).
  hop (Cursor 5803 (57::left) (map shadow_byte bytes++[9])) sr.
  hop (Cursor 5803 (rev bytes++57::left) [9]) ltac:(now apply materialize_zero_stage).
  hop (L 5804 (rev bytes++57::left) [9]) ltac:(
    change (arun (L 5803 (9::rev bytes++57::left) []) (L 5804 (rev bytes++57::left) [9]));
    apply ar_left; [ne|vm_compute; reflexivity]).
  hop (L 5804 (57::left) (bytes++[9])) ltac:(now apply rewind_clean_stage).
  sr.
Qed.

Lemma stage_shadow_body : forall s r, exists bytes,
  0::0::staged_snapshot s r = bytes++[9] /\
  Forall (fun a => In a stage_rail) bytes.
Proof.
  intros s r.
  unfold staged_snapshot.
  exists (0::0::tagged_nat (snap_state s) ++ 27 :: tagged_nat (rule_next_state r) ++ [0;8] ++
    tagged_values (rev (snap_left s)) ++ 25 :: repeat 6 (snap_head s) ++
    26 :: head_block (motion_mark (rule_direction r)) (rule_write_symbol r) ++ tagged_values (snap_right s)).
  assert (Sub : forall xs, src_ok xs -> Forall (fun a => In a stage_rail) xs).
  { intros xs X. eapply Forall_impl; [|exact X]. intros a A.
    apply src_two in A. destruct A as [-> | ->]; simpl; tauto. }
  split.
  - now repeat (rewrite <- app_assoc || cbn [app]).
  - do 2 (constructor; [simpl; tauto|]).
    apply Forall_app. split; [apply Sub, tagged_one_ok|].
    constructor; [simpl; tauto|].
    apply Forall_app. split; [apply Sub, tagged_one_ok|].
    cbn [app]. do 2 (constructor; [simpl; tauto|]).
    apply Forall_app. split; [apply Sub, tagged_values_src_ok|].
    constructor; [simpl; tauto|].
    apply Forall_app. split; [apply Sub, tag_sixes|].
    constructor; [simpl; tauto|].
    apply Forall_app. split; [|apply Sub, tagged_values_src_ok].
    unfold head_block. apply Forall_app. split; [apply Sub, tag_sixes|].
    destruct (rule_direction r); constructor; [simpl; tauto|constructor |simpl; tauto|constructor].
Qed.

Theorem native_cleanup_prepared_snapshot : forall s r dirty bank,
  ar_dirty dirty ->
  arun (Cursor 5802 (12::bank) (dirty++40::map shadow_byte (0::0::staged_snapshot s r)))
       (Cursor 216 (repeat 28 (S (length dirty))++12::bank) (0::0::staged_snapshot s r)).
Proof.
  intros s r dirty bank D. destruct (stage_shadow_body s r) as (bytes & Eq & B).
  rewrite Eq. now apply native_cleanup_reenters_writeback.
Qed.

Lemma reentry_source_states : forall q a r,
  aread q a = Some r -> q = 1805 \/ 4900 <= q.
Proof.
  intros q a r F. unfold aread in F.
  destruct (found_rule_has_source _ _ _ _ F) as [I <-].
  assert (E : forallb (fun r => (rule_state r =? 1805) || (4900 <=? rule_state r))
    (graph_rules native_assembly_only) = true) by (vm_compute; reflexivity).
  rewrite forallb_forall in E. specialize (E r I).
  apply orb_true_iff in E. destruct E; [left; now apply Nat.eqb_eq|right; now apply Nat.leb_le].
Qed.

Lemma original_rule_not_at_assembler_source : forall q a,
  q = 1805 \/ 4900 <= q -> find_rule (graph_rules staged_return_program) q a = None.
Proof.
  intros q a Q.
  assert (B : forallb (fun r => negb (rule_state r =? 1805) && (rule_state r <? 4900))
    (graph_rules staged_return_program) = true) by (vm_compute; reflexivity).
  destruct (find_rule (graph_rules staged_return_program) q a) as [r|] eqn:E; [|reflexivity].
  destruct (found_rule_has_source _ _ _ _ E) as [I H].
  rewrite forallb_forall in B. specialize (B r I). rewrite H in B.
  apply andb_true_iff in B as [NotHere Below].
  destruct Q as [->|Q].
  - rewrite Nat.eqb_refl in NotHere. discriminate.
  - apply Nat.ltb_lt in Below. exact (False_rect _ (Nat.lt_irrefl _ (Nat.lt_le_trans _ _ _ Below Q))).
Qed.

Theorem native_assembler_link_transparent : forall c d, arun c d ->
  cursor_steps native_round_interpreter c d.
Proof.
  intros c d T. induction T as [c|c e d First Tail IH]; [constructor|].
  eapply cursor_more; [|exact IH]. unfold cursor_step in *.
  cbn [native_round_interpreter append_graph_rules graph_rules].
  rewrite lookup_rule_concat.
  change (find_rule (graph_rules native_assembly_only) (cur_state c) (hd 0 (cur_front c)))
    with (aread (cur_state c) (hd 0 (cur_front c))) in First.
  destruct (aread (cur_state c) (hd 0 (cur_front c))) as [r|] eqn:F; [|discriminate].
  rewrite original_rule_not_at_assembler_source by (eapply reentry_source_states; exact F).
  unfold aread, native_assembly_only in F. cbn [graph_rules] in F. now rewrite F.
Qed.

Corollary linked_native_cleanup_reenters_writeback : forall s r dirty bank,
  ar_dirty dirty ->
  cursor_steps native_round_interpreter
    (Cursor 5802 (12::bank) (dirty++40::map shadow_byte (0::0::staged_snapshot s r)))
    (Cursor 216 (repeat 28 (S (length dirty))++12::bank) (0::0::staged_snapshot s r)).
Proof. intros. apply native_assembler_link_transparent. now apply native_cleanup_prepared_snapshot. Qed.

(* Generic destructive window copying used by the six assembly jobs.
   Each copied byte is replaced by its job's unique mark, and the
   unchanged right-hand rail determines the return point. *)
Lemma ar_append_at_edge q n b l : l <> [] -> arL q 0 n b ->
  arun (Cursor q l []) (L n l [b]).
Proof.
  intros N E. destruct l as [|c l]; [contradiction|].
  econstructor; [|constructor]. unfold cursor_step, L.
  cbn [C cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_assembly_only) q 0) with (aread q 0).
  now rewrite E.
Qed.

Section CopyWindow.
Context (copy_state back mark : nat) (carry_state : nat -> nat).
Context (CanCopy CanCross : nat -> Prop).
Hypothesis CopyWithinRail : forall a, CanCopy a -> CanCross a.
Hypothesis MarkByte : forall a, CanCopy a -> arR copy_state a (carry_state a) mark.
Hypothesis CarryOver : forall a x, CanCopy a -> CanCross x ->
  arR (carry_state a) x (carry_state a) x.
Hypothesis ReturnOver : forall a, CanCross a -> arL back a back a.
Hypothesis GrowByte : forall a, CanCopy a -> arL (carry_state a) 0 back a.
Hypothesis ResumeCopy : arR back mark copy_state mark.

Lemma native_assembly_window_one : forall a gap older,
  CanCopy a -> Forall CanCross gap ->
  arun (Cursor copy_state older (a::gap))
       (Cursor copy_state (mark::older) (gap++[a])).
Proof.
  intros a gap older A X.
  hop (Cursor (carry_state a) (mark::older) gap)
      ltac:(apply ar_right; now apply MarkByte).
  hop (Cursor (carry_state a) (rev gap++mark::older) [])
    ltac:(replace gap with (gap++[]) at 1 by apply app_nil_r;
      apply ar_right_forall; eapply cp_keep; [exact X|]; intros x Z; now apply CarryOver).
  hop (L back (rev gap++mark::older) [a])
    ltac:(apply ar_append_at_edge; [ne|now apply GrowByte]).
  hop (L back (mark::older) (gap++[a])) ltac:(
    rewrite <- (rev_involutive gap) at 2;
    apply ar_left_forall; [discriminate|];
    apply Forall_rev in X; eapply Forall_impl; [|exact X]; exact ReturnOver).
  cbn [L C hd tl]. now apply ar_right.
Qed.

Theorem native_assembly_window_copies : forall xs gap out older,
  Forall CanCopy xs -> Forall CanCross gap -> Forall CanCross out ->
  arun (Cursor copy_state older (xs++gap++out))
    (Cursor copy_state (repeat mark (length xs)++older) (gap++out++xs)).
Proof.
  intros xs gap out older X. revert out older.
  induction X as [|a xs A X IH]; intros out older G O.
  - cbn [app length repeat]. now rewrite app_nil_r; constructor.
  - cbn [app length repeat].
    replace (mark :: repeat mark (length xs) ++ older)
      with (repeat mark (length xs)++mark::older) by (rewrite repeat_push; reflexivity).
    hop (Cursor copy_state (mark::older) ((xs++gap++out)++[a])) ltac:(
      apply native_assembly_window_one; [exact A|];
      apply Forall_app; split;
      [eapply Forall_impl; [exact CopyWithinRail|exact X]|apply Forall_app; tauto]).
    rewrite <- !app_assoc.
    change (gap++out++a::xs) with (gap++out++[a]++xs).
    rewrite (app_assoc out [a] xs).
    apply IH; [exact G|]. apply Forall_app. split; [exact O|].
    constructor; [now apply CopyWithinRail|constructor].
Qed.
End CopyWindow.
