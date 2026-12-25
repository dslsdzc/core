(* Reusable physical tape movers for any finite graph rule table. The
   concrete machine supplies checked transitions, never a host operation. *)
From Stdlib Require Import List Bool PeanoNat.
From CoreGraphRice Require Import Base TM GraphRewrite NativeLengthParser
  NativeUnaryCompare NativeTaggedCopy NativeRoundAssembler.
Import ListNotations.
Local Open Scope nat_scope.
Section TapeAssembly.
Context (machine : graph_program).
Definition trun := cursor_steps machine.
Definition t_lookup q a := find_rule (graph_rules machine) q a.
Definition tR q a n b := t_lookup q a = Some (GraphRule q a n b GoRight).
Definition tL q a n b := t_lookup q a = Some (GraphRule q a n b GoLeft).
Lemma t_right q a n b l r : tR q a n b ->
  trun (Cursor q l (a::r)) (Cursor n (b::l) r).
Proof.
  intros F. econstructor; [|constructor]. unfold cursor_step.
  cbn [cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules machine) q a) with (t_lookup q a).
  now rewrite F.
Qed.
Lemma t_right_edge q n b l : tR q 0 n b ->
  trun (Cursor q l []) (Cursor n (b::l) []).
Proof.
  intros F. econstructor; [|constructor]. unfold cursor_step.
  cbn [cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules machine) q 0) with (t_lookup q 0).
  now rewrite F.
Qed.
Lemma t_left q a n b l r : l <> [] -> tL q a n b ->
  trun (L q (a::l) r) (L n l (b::r)).
Proof.
  intros N F. destruct l as [|c l]; [contradiction|].
  econstructor; [|constructor]. unfold cursor_step,L.
  cbn [C cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules machine) q a) with (t_lookup q a).
  now rewrite F.
Qed.
Lemma t_left_edge q n b l : l <> [] -> tL q 0 n b ->
  trun (Cursor q l []) (L n l [b]).
Proof.
  intros N F. destruct l as [|c l]; [contradiction|].
  econstructor; [|constructor]. unfold cursor_step,L.
  cbn [C cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules machine) q 0) with (t_lookup q 0).
  now rewrite F.
Qed.
Lemma t_left_walk : forall q xs ys l r,
  l <> [] -> Forall2 (fun a b => tL q a q b) xs ys ->
  trun (L q (xs++l) r) (L q l (rev ys++r)).
Proof.
  intros q xs ys l r N F. revert r.
  induction F as [|a b xs ys E F IH]; intros; [constructor|].
  cbn [rev]. rewrite <- app_assoc. cbn [app].
  eapply cursor_steps_trans; [eapply t_left; [destruct xs; cbn [app]; congruence|exact E]|apply IH].
Qed.
Lemma t_right_walk : forall q xs ys l r,
  Forall2 (fun a b => tR q a q b) xs ys ->
  trun (Cursor q l (xs++r)) (Cursor q (rev ys++l) r).
Proof.
  intros q xs ys l r F. revert l r.
  induction F as [|a b xs ys E F IH]; intros; [constructor|].
  cbn [rev]. rewrite <- app_assoc. cbn [app].
  eapply cursor_steps_trans; [eapply t_right; exact E|apply IH].
Qed.

#[local] Ltac hop m t := eapply cursor_steps_trans with (b:=m); [t|].
#[local] Ltac ne := let E := fresh in intro E;
  repeat (apply app_eq_nil in E; destruct E as [_ E]); discriminate.
#[local] Ltac nf := repeat (rewrite rev_app_distr || rewrite rev_involutive ||
  rewrite rev_repeat || rewrite <- app_assoc || cbn [rev app]).
#[local] Ltac nf_in H := repeat (rewrite rev_app_distr in H || rewrite rev_involutive in H ||
  rewrite rev_repeat in H || rewrite <- app_assoc in H || cbn [rev app] in H).


Lemma t_left_preserve : forall q xs l r, l <> [] ->
  Forall (fun a => tL q a q a) xs ->
  trun (L q (xs++l) r) (L q l (rev xs++r)).
Proof.
  intros q xs l r N X. apply t_left_walk; [exact N|].
  eapply cp_keep; [exact X|auto].
Qed.
Section CopyWindow.
Context (copy_state back mark : nat) (carry_state : nat -> nat).
Context (CanCopy CanCross : nat -> Prop).
Hypothesis CopyWithinRail : forall a, CanCopy a -> CanCross a.
Hypothesis MarkByte : forall a, CanCopy a -> tR copy_state a (carry_state a) mark.
Hypothesis CarryOver : forall a x, CanCopy a -> CanCross x ->
  tR (carry_state a) x (carry_state a) x.
Hypothesis ReturnOver : forall a, CanCross a -> tL back a back a.
Hypothesis GrowByte : forall a, CanCopy a -> tL (carry_state a) 0 back a.
Hypothesis ResumeCopy : tR back mark copy_state mark.

Lemma t_window_one : forall a gap older,
  CanCopy a -> Forall CanCross gap ->
  trun (Cursor copy_state older (a::gap))
       (Cursor copy_state (mark::older) (gap++[a])).
Proof.
  intros a gap older A X.
  hop (Cursor (carry_state a) (mark::older) gap)
      ltac:(apply t_right; now apply MarkByte).
  hop (Cursor (carry_state a) (rev gap++mark::older) [])
    ltac:(replace gap with (gap++[]) at 1 by apply app_nil_r;
      apply t_right_walk; eapply cp_keep; [exact X|]; intros x Z; now apply CarryOver).
  hop (L back (rev gap++mark::older) [a])
    ltac:(apply t_left_edge; [ne|now apply GrowByte]).
  hop (L back (mark::older) (gap++[a])) ltac:(
    rewrite <- (rev_involutive gap) at 2;
    apply t_left_preserve; [discriminate|];
    apply Forall_rev in X; eapply Forall_impl; [|exact X]; exact ReturnOver).
  cbn [L C hd tl]. now apply t_right.
Qed.

Theorem t_window_copies : forall xs gap out older,
  Forall CanCopy xs -> Forall CanCross gap -> Forall CanCross out ->
  trun (Cursor copy_state older (xs++gap++out))
    (Cursor copy_state (repeat mark (length xs)++older) (gap++out++xs)).
Proof.
  intros xs gap out older X. revert out older.
  induction X as [|a xs A X IH]; intros out older G O.
  - cbn [app length repeat]. now rewrite app_nil_r; constructor.
  - cbn [app length repeat].
    replace (mark :: repeat mark (length xs) ++ older)
      with (repeat mark (length xs)++mark::older) by (rewrite repeat_push; reflexivity).
    hop (Cursor copy_state (mark::older) ((xs++gap++out)++[a])) ltac:(
      apply t_window_one; [exact A|];
      apply Forall_app; split;
      [eapply Forall_impl; [exact CopyWithinRail|exact X]|apply Forall_app; tauto]).
    rewrite <- !app_assoc.
    change (gap++out++a::xs) with (gap++out++[a]++xs).
    rewrite (app_assoc out [a] xs).
    apply IH; [exact G|]. apply Forall_app. split; [exact O|].
    constructor; [now apply CopyWithinRail|constructor].
Qed.
End CopyWindow.

Inductive t_literal_writer : nat -> nat -> list nat -> nat -> Prop :=
| t_literal_last : forall q next a, tL q 0 next a ->
    t_literal_writer q next [] a
| t_literal_cons : forall q k next a xs last,
    tR q 0 k a -> t_literal_writer k next xs last ->
    t_literal_writer q next (a::xs) last.

Lemma t_append_literals : forall q back more last l,
  l <> [] ->
  t_literal_writer q back more last ->
  trun (Cursor q l []) (L back (rev more++l) [last]).
Proof.
  intros q back more last l N W. revert l N.
  induction W as [q next a E|q k next a xs last E W IH]; intros l N.
  - now apply t_left_edge.
  - cbn [rev]. rewrite <- app_assoc. cbn [app].
    eapply cursor_steps_trans; [eapply t_right_edge; exact E|apply IH;discriminate].
Qed.

Lemma t_seek_same : forall q bytes l r,
  Forall (fun a => tR q a q a) bytes ->
  trun (Cursor q l (bytes++r)) (Cursor q (rev bytes++l) r).
Proof.
  intros. apply t_right_walk. eapply cp_keep; [eassumption|].
  auto.
Qed.

Lemma t_rewind_same : forall q bytes l r,
  l <> [] -> Forall (fun a => tL q a q a) bytes ->
  trun (L q (rev bytes++l) r) (L q l (bytes++r)).
Proof.
  intros q bytes l r N X.
  rewrite <- (rev_involutive bytes) at 2.
  apply t_left_preserve; [exact N|now apply Forall_rev].
Qed.

Theorem t_suffix_returns : forall q back next fence passed before more last old,
  Forall (fun a => tR q a q a) before ->
  t_literal_writer q back more last ->
  Forall (fun a => tL back a back a) (passed++before++more) ->
  tR back fence next fence ->
  trun (Cursor q (rev passed++fence::old) before)
      (Cursor next (fence::old) (passed++before++more++[last])).
Proof.
  intros q back next fence passed before more last old R W Lf E.
  hop (Cursor q (rev before++rev passed++fence::old) []) ltac:(
    replace before with (before++[]) at 1 by apply app_nil_r; now apply t_seek_same).
  hop (L back (rev more++rev before++rev passed++fence::old) [last]) ltac:(
    rewrite (app_assoc (rev before)) || idtac;
    apply t_append_literals; [ne|exact W]).
  replace (rev more++rev before++rev passed++fence::old)
    with (rev (passed++before++more)++fence::old) by (nf; reflexivity).
  hop (L back (fence::old) ((passed++before++more)++[last]))
    ltac:(apply t_rewind_same; [discriminate|exact Lf]).
  repeat rewrite <- app_assoc.
  cbn [L C hd tl]. now apply t_right.
Qed.

End TapeAssembly.
