(* Full native lookup on the private lookup frame. On a miss, retire the
   previous scratch markers, copy the key and remaining rows to a fresh
   rightmost frame, and reenter the same first-row feeder. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM TMCode Graph GraphFacts GraphRewrite GraphDecider
  Simulation ProgramEncoding TaggedRuleDispatch NativeBinaryIO NativeLengthParser
  NativeUnaryCompare NativeTaggedCopy NativeRuleScan NativeRowArrange NativeRuleFeed NativeResultLink.
Import ListNotations.
Local Open Scope nat_scope.

Definition loop_extra :=
  [GraphRule 1398 0 1501 16 GoLeft;
   GraphRule 1501 19 1502 14 GoLeft;
   GraphRule 1502 15 1503 15 GoLeft;
   GraphRule 1503 8 1506 8 GoRight;
   GraphRule 1505 7 1507 12 GoLeft;
   GraphRule 1507 8 2000 8 GoRight;
   GraphRule 1521 7 1526 7 GoLeft;
   GraphRule 1526 6 1527 8 GoRight; GraphRule 1526 7 1527 8 GoRight;
   GraphRule 1527 15 1528 12 GoLeft;
   GraphRule 1528 8 2100 8 GoRight;
   GraphRule 1530 16 1531 16 GoRight;
   GraphRule 1531 0 1532 15 GoRight; GraphRule 1532 0 1533 16 GoLeft;
   GraphRule 1533 15 1534 15 GoLeft; GraphRule 1534 16 37 8 GoRight]
  ++ map (fun a => GraphRule 1501 a 1501 14 GoLeft) layout_rail
  ++ flat_map (fun qa => let '(q,next) := qa in
       [GraphRule q 6 q 6 GoRight; GraphRule q 7 next 7 GoRight])
       [(1506,1505);(1525,1524);(1524,1523);(1523,1522);(1522,1521)]
  ++ copy_walk 1505 GoRight [6] ++ copy_walk 1521 GoRight [6]
  ++ flat_map (fun q => copy_walk q GoLeft src_alphabet) [1503;1507;1528;1534]
  ++ flat_map (fun q => copy_walk q GoRight src_alphabet) [1527;1531]
  ++ copy_walk 1530 GoRight [14].

Definition loop_prefix := append_graph_rules native_feed_and_dispatch loop_extra.
Definition loop_with_key := append_graph_rules loop_prefix
  (map (offset_rule 2000) (graph_rules tagged_block_copier)).
Definition loop_with_tail := append_graph_rules loop_with_key
  (map (offset_rule 2100) (graph_rules tagged_block_copier)).
Definition loop_resumes :=
  [GraphRule 2020 12 1525 7 GoRight; GraphRule 2120 12 1530 12 GoRight] ++
  copy_walk 2020 GoRight src_alphabet ++ copy_walk 2120 GoRight src_alphabet.
Definition native_rule_loop := append_graph_rules loop_with_tail loop_resumes.
Definition t_run := cursor_steps native_rule_loop.
Definition t_read q a := find_rule (graph_rules native_rule_loop) q a.
Definition tR q a n b := t_read q a = Some (GraphRule q a n b GoRight).
Definition tL q a n b := t_read q a = Some (GraphRule q a n b GoLeft).

Lemma loop_lift_feed : forall c d, flrun c d -> t_run c d.
Proof. intros. now apply append_cursor_steps, append_cursor_steps, append_cursor_steps, append_cursor_steps. Qed.

Lemma trone : forall q a n b l r, tR q a n b ->
  t_run (Cursor q l (a::r)) (Cursor n (b::l) r).
Proof.
  intros. econstructor; [|constructor]. unfold cursor_step.
  cbn [cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_rule_loop) q a) with (t_read q a).
  now rewrite H.
Qed.
Lemma tlone : forall q a n b l r, l <> [] -> tL q a n b ->
  t_run (L q (a::l) r) (L n l (b::r)).
Proof.
  intros q a n b [|c l] r N H; [contradiction|].
  econstructor; [|constructor]. unfold cursor_step, L.
  cbn [C cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_rule_loop) q a) with (t_read q a).
  now rewrite H.
Qed.
Lemma tr_edge : forall q n b l, tR q 0 n b ->
  t_run (Cursor q l []) (Cursor n (b::l) []).
Proof.
  intros. econstructor; [|constructor]. unfold cursor_step.
  cbn [cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_rule_loop) q 0) with (t_read q 0).
  now rewrite H.
Qed.
Lemma tl_edge : forall q n b l, l <> [] -> tL q 0 n b ->
  t_run (Cursor q l []) (L n l [b]).
Proof.
  intros q n b [|c l] N H; [contradiction|].
  econstructor; [|constructor]. unfold cursor_step, L.
  cbn [C cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_rule_loop) q 0) with (t_read q 0).
  now rewrite H.
Qed.

Lemma trwalk : forall q xs l r,
  Forall (fun a => tR q a q a) xs ->
  t_run (Cursor q l (xs++r)) (Cursor q (rev xs++l) r).
Proof.
  intros q xs l r H. revert l r.
  induction H as [|a xs M R IH]; intros; [constructor|].
  cbn [rev app]. rewrite <- app_assoc. cbn [app].
  eapply cursor_steps_trans; [apply trone; exact M|apply IH].
Qed.
Lemma tlwalk : forall q xs ys l r,
  l <> [] -> Forall2 (fun a b => tL q a q b) xs ys ->
  t_run (L q (xs++l) r) (L q l (rev ys++r)).
Proof.
  intros q xs ys l r N H. revert l r N.
  induction H as [|a b xs ys M W IH]; intros; [constructor|].
  cbn [rev app]. rewrite <- app_assoc. cbn [app].
  eapply cursor_steps_trans; [apply tlone; [destruct xs; cbn [app]; congruence|exact M]|now apply IH].
Qed.

#[local] Ltac hop mid tac := eapply cursor_steps_trans with (b:=mid); [tac|].
#[local] Ltac t_check := vm_compute; reflexivity.
#[local] Ltac t_ne := solve [discriminate | apply cp_no_empty].
#[local] Ltac ttR := cbn [L C hd tl]; apply trone; t_check.
#[local] Ltac ttL := apply tlone; [t_ne|t_check].

Definition times14 (xs : list nat) := repeat 14 (length xs).

Lemma retired_scratch : forall xs l,
  Forall (fun a => In a layout_rail) xs -> l <> [] ->
  t_run (L 1501 (rev xs ++ l) [16]) (L 1501 l (times14 xs ++ [16])).
Proof.
  intros xs l A N.
  assert (F : Forall2 (fun a b => tL 1501 a 1501 b) (rev xs) (times14 (rev xs))).
  { apply Forall_rev in A. induction A as [|a ys I W IH]; cbn [times14 length repeat]; constructor; [|exact IH].
    cbv [layout_rail In] in I. repeat (destruct I as [<-|I]; [t_check|]); contradiction. }
  pose proof (tlwalk 1501 (rev xs) _ l [16] N F) as Run.
  unfold times14 in Run |- *. rewrite length_rev, rev_repeat in Run. exact Run.
Qed.

Lemma raw_lwalk : forall q xs l r,
  (q=1503 \/ q=1507 \/ q=1528 \/ q=1534) ->
  src_ok xs -> l <> [] ->
  t_run (L q (rev xs++l) r) (L q l (xs++r)).
Proof.
  intros q xs l r Q A N. rewrite <- (rev_involutive xs) at 2.
  apply tlwalk; [exact N|]. unfold src_ok in A. apply Forall_rev in A.
  eapply cp_keep; [exact A|]. intros a I. apply src_two in I.
  destruct Q as [-> | [-> | [-> | ->]]]; destruct I as [-> | ->]; t_check.
Qed.
Lemma raw_rwalk : forall q xs l r,
  (q=2020 \/ q=1527 \/ q=2120 \/ q=1531) -> src_ok xs ->
  t_run (Cursor q l (xs++r)) (Cursor q (rev xs++l) r).
Proof.
  intros q xs l r Q A. apply trwalk. eapply Forall_impl; [|exact A].
  intros a I. apply src_two in I.
  destruct Q as [-> | [-> | [-> | ->]]]; destruct I as [-> | ->]; t_check.
Qed.

Lemma block_at_offset : forall p base c d,
  controls_below p base ->
  cp_run c d ->
  cursor_steps (append_graph_rules p (map (offset_rule base) (graph_rules tagged_block_copier)))
    (offset_cursor base c) (offset_cursor base d).
Proof.
  intros p base c d Bound Run. induction Run as [c|[q l r] a b Step Tail IH]; [constructor|].
  eapply cursor_more; [|exact IH].
  unfold cursor_step, offset_cursor in *. cbn [cur_state cur_left cur_front append_graph_rules graph_rules] in *.
  rewrite lookup_rule_concat, (producer_lookup_above p base) by exact Bound.
  rewrite offset_lookup.
  destruct (find_rule (graph_rules tagged_block_copier) q (hd 0 r)) as [rr|]; [|discriminate].
  injection Step as <-. destruct rr as [s inSym next outSym dir]. destruct dir; reflexivity.
Qed.

Lemma loop_prefix_bound : controls_below loop_prefix 2000.
Proof.
  assert (H : forallb (fun r => rule_state r <? 2000) (graph_rules loop_prefix) = true)
    by t_check.
  intros r I. apply Nat.ltb_lt. rewrite forallb_forall in H. now apply H.
Qed.
Lemma loop_with_key_bound : controls_below loop_with_key 2100.
Proof.
  assert (H : forallb (fun r => rule_state r <? 2100) (graph_rules loop_with_key) = true)
    by t_check.
  intros r I. apply Nat.ltb_lt. rewrite forallb_forall in H. now apply H.
Qed.

Lemma call_copy_key : forall stem gap l,
  src_ok stem -> gap_ok gap ->
  t_run (Cursor 2000 (8::l) (copy_payload 12 stem gap []))
    (Cursor 2020 (8::l) (copy_payload 12 stem gap stem)).
Proof.
  intros. apply append_cursor_steps, append_cursor_steps.
  exact (block_at_offset loop_prefix 2000 _ _ loop_prefix_bound
    (native_copy_block_cursor 12 stem gap [] l
      (or_intror (or_intror eq_refl)) H H0 (Forall_nil _))).
Qed.
Lemma call_copy_tail : forall cells gap key l,
  src_ok cells -> gap_ok gap -> src_ok key ->
  t_run (Cursor 2100 (8::l) (copy_payload 12 cells gap key))
    (Cursor 2120 (8::l) (copy_payload 12 cells gap (key++cells))).
Proof.
  intros. apply append_cursor_steps.
  exact (block_at_offset loop_with_key 2100 _ _ loop_with_key_bound
    (native_copy_block_cursor 12 cells gap key l
      (or_intror (or_intror eq_refl)) H H0 H1)).
Qed.

Definition key_stem q a := tagged_nat q ++ repeat 6 a.
Definition old_band old := 14 :: times14 old.
Definition raw_rule_cells rules := tagged_values (flat_map encode_graph_rule rules).

Lemma key_stem_exact : forall q a, tagged_values [q;a] = key_stem q a ++ [7].
Proof.
  intros. unfold key_stem, tagged_values. cbn [flat_map]. rewrite app_nil_r.
  unfold tagged_nat at 2. now rewrite <- app_assoc.
Qed.
Lemma key_stem_ok : forall q a, src_ok (key_stem q a).
Proof.
  intros. unfold key_stem. apply Forall_app. split; [|apply tag_sixes].
  exact (tagged_values_src_ok [q]) || (pose proof (tagged_values_src_ok [q]) as X;
    unfold tagged_values in X; cbn [flat_map] in X; now rewrite app_nil_r in X).
Qed.
Lemma band_ok : forall old, gap_ok (old_band old).
Proof.
  intros. unfold old_band, times14, gap_ok. constructor; [simpl; tauto|].
  apply Forall_forall. intros a A. apply repeat_spec in A. subst. simpl; tauto.
Qed.

Lemma recycle_key : forall q a rows old l,
  src_ok rows -> Forall (fun a => In a layout_rail) old ->
  let k := key_stem q a in let band := old_band old in
  t_run (Cursor 1398 (rev old ++ 19 :: 15 :: rev (k++7::rows) ++ 8 :: l) [])
        (Cursor 1525 (7 :: rev k ++ 8::l) (rows ++ 15 :: band ++ 16 :: k)).
Proof.
  intros q a rows old l R O k band.
  set (lag := rev (k++7::rows) ++ 8::l).
  assert (K := key_stem_ok q a).
  assert (P : src_ok (k++7::rows)).
  { apply Forall_app. split; [exact K|constructor; [simpl; tauto|exact R]]. }
  hop (L 1501 (rev old ++ 19 :: 15 :: lag) [16])
    ltac:(apply tl_edge; [t_ne|t_check]).
  hop (L 1501 (19 :: 15 :: lag) (times14 old ++ [16]))
    ltac:(apply retired_scratch; [exact O|discriminate]).
  hop (L 1502 (15 :: lag) (band ++ [16])) ttL.
  hop (L 1503 lag (15 :: band ++ [16])) ttL.
  hop (L 1503 (8 :: l) ((k++7::rows) ++ 15 :: band ++ [16]))
    ltac:(unfold lag; apply raw_lwalk; [now left|exact P|discriminate]).
  hop (Cursor 1506 (8::l) ((k++7::rows) ++ 15 :: band ++ [16])) ttR.
  unfold k, key_stem at 1. unfold tagged_nat at 1.
  repeat (rewrite <- app_assoc || cbn [app]).
  set (rr := rows ++ 15 :: band ++ [16]).
  hop (Cursor 1506 (rev (repeat 6 q) ++ 8::l) (7 :: repeat 6 a ++ 7::rr))
    ltac:(apply trwalk; apply Forall_forall; intros b I; apply repeat_spec in I; subst; t_check).
  hop (Cursor 1505 (7 :: rev (repeat 6 q) ++ 8::l) (repeat 6 a ++ 7::rr)) ttR.
  hop (Cursor 1505 (rev (repeat 6 a) ++ 7 :: rev (repeat 6 q) ++ 8::l) (7::rr))
    ltac:(apply trwalk; apply Forall_forall; intros b I; apply repeat_spec in I; subst; t_check).
  assert (Left : rev k ++ 8::l = rev (repeat 6 a) ++ 7 :: rev (repeat 6 q) ++ 8::l).
  { unfold k,key_stem,tagged_nat. repeat (rewrite rev_app_distr || cbn [rev app]).
    now repeat rewrite <- app_assoc. }
  rewrite <- Left.
  hop (L 1507 (rev k ++ 8 :: l) (12 :: rr)) ttL.
  hop (L 1507 (8 :: l) (k ++ 12 :: rr))
    ltac:(apply raw_lwalk; [now right; left|exact K|discriminate]).
  set (gap := rows ++ 15 :: band).
  assert (Gap : gap_ok gap).
  { unfold gap, gap_ok. apply Forall_app. split; [now apply src_sub_gap|].
    constructor; [unfold gap_alphabet; simpl; tauto|apply band_ok]. }
  assert (Rr : rr = gap ++ [16]).
  { unfold rr,gap. now rewrite <- app_assoc. }
  rewrite Rr.
  hop (Cursor 2000 (8::l) (copy_payload 12 k gap [])) ttR.
  hop (Cursor 2020 (8::l) (copy_payload 12 k gap k))
    ltac:(apply call_copy_key; assumption).
  unfold copy_payload.
  hop (Cursor 2020 (rev k ++ 8::l) (12 :: gap ++ 16 :: k))
    ltac:(apply raw_rwalk; [now left|exact K]).
  unfold gap. repeat (rewrite <- app_assoc || cbn [app]). ttR.
Qed.

Lemma skip6_loop : forall k, k <= 4 -> tR (1521+k) 6 (1521+k) 6.
Proof. intros k K. do 5 (destruct k as [|k]; [t_check|]). lia. Qed.
Lemma skip7_loop : forall k, k < 4 -> tR (1521+S k) 7 (1521+k) 7.
Proof. intros k K. do 4 (destruct k as [|k]; [t_check|]). lia. Qed.
Lemma skip_four_fields : forall xs k l tail,
  length xs + k <= 4 ->
  t_run (Cursor (1521+(length xs+k)) l (tagged_values xs ++ tail))
        (Cursor (1521+k) (rev (tagged_values xs) ++ l) tail).
Proof.
  induction xs as [|n xs IH]; intros k l tail B; [constructor|].
  set (j := length xs + k).
  change (S j <= 4) in B.
  change (t_run (Cursor (1521+S j) l ((tagged_nat n ++ tagged_values xs) ++ tail))
      (Cursor (1521+k) (rev (tagged_nat n ++ tagged_values xs) ++ l) tail)).
  unfold tagged_nat. repeat rewrite <- app_assoc. cbn [app].
  hop (Cursor (1521+S j) (rev (repeat 6 n) ++ l) (7 :: tagged_values xs ++ tail))
    ltac:(apply trwalk; apply Forall_forall; intros a A; apply repeat_spec in A; subst; now apply skip6_loop).
  hop (Cursor (1521+j) (7 :: rev (repeat 6 n) ++ l) (tagged_values xs ++ tail))
    ltac:(apply trone, skip7_loop; lia).
  repeat (rewrite rev_app_distr || cbn [rev app]).
  repeat rewrite <- app_assoc. apply IH. lia.
Qed.

Definition actions_prefix r :=
  [rule_state r;rule_symbol r;rule_next_state r;rule_write_symbol r].
Definition raw_stem r :=
  tagged_values (actions_prefix r) ++ repeat 6 (encode_direction (rule_direction r)).
Lemma raw_rule_stem : forall r, tagged_values (encode_graph_rule r) = raw_stem r ++ [7].
Proof.
  intros r. unfold raw_stem.
  change (tagged_values (actions_prefix r ++ [encode_direction (rule_direction r)]) =
    (tagged_values (actions_prefix r) ++ repeat 6 (encode_direction (rule_direction r))) ++ [7]).
  rewrite tagged_values_app. unfold tagged_values at 2. cbn [flat_map].
  unfold tagged_nat. rewrite app_nil_r. now rewrite <- app_assoc.
Qed.
Lemma raw_stem_src_ok : forall r, src_ok (raw_stem r).
Proof. intros. unfold raw_stem. apply Forall_app. split; [apply tagged_values_src_ok|apply tag_sixes]. Qed.
Lemma raw_stem_nonempty : forall r, raw_stem r <> [].
Proof.
  intros r. unfold raw_stem, actions_prefix, tagged_values. cbn [flat_map].
  unfold tagged_nat at 1. repeat (rewrite <- app_assoc || cbn [app]). apply cp_no_empty.
Qed.

(* Every retry appends a private band, but cannot overwrite its caller's
   tape. In particular the protected outer marker 29 is absent here. *)
Definition lookup_scratch_alphabet := [6;7;8;9;12;14;15;16;19].
Definition lookup_scratch_ok xs :=
  Forall (fun a => In a lookup_scratch_alphabet) xs.

Lemma scratch_has_tags : forall xs, src_ok xs -> lookup_scratch_ok xs.
Proof.
  intros xs X. eapply Forall_impl; [|exact X].
  intros a A. apply src_two in A. destruct A as [-> | ->]; simpl; tauto.
Qed.
Lemma scratch_has_fill : forall xs, Forall (fun a => a = 14) xs -> lookup_scratch_ok xs.
Proof.
  intros xs X. eapply Forall_impl; [|exact X]. intros a ->. simpl; tauto.
Qed.
Lemma scratch_app : forall a b, lookup_scratch_ok (a++b) <->
    lookup_scratch_ok a /\ lookup_scratch_ok b.
Proof. intros; apply Forall_app. Qed.
Lemma scratch_rev : forall a, lookup_scratch_ok a -> lookup_scratch_ok (rev a).
Proof. intros; now apply Forall_rev. Qed.

Lemma recycle_tail_framed : forall q a r rules band l,
  gap_ok band ->
  Forall (fun b => b = 14) band ->
  let k := key_stem q a in
  exists extra, lookup_scratch_ok extra /\
    t_run (Cursor 1525 (7 :: rev k ++ 8::l)
      (raw_stem r ++ 7 :: raw_rule_cells rules ++ 15 :: band ++ 16 :: k))
      (Cursor 37 (8::extra++l) (feed_input q a rules)).
Proof.
  intros q a r rules band l G Only k.
  set (f := actions_prefix r).
  set (dir := repeat 6 (encode_direction (rule_direction r))).
  set (l0 := 7 :: rev k ++ 8::l).
  set (cells := 7 :: raw_rule_cells rules).
  set (before := rev (raw_stem r)).
  set (tail := cells ++ 15 :: band ++ 16 :: k).
  assert (B : src_ok before).
  { unfold before, src_ok. apply Forall_rev, raw_stem_src_ok. }
  assert (Cok : src_ok cells).
  { unfold cells, raw_rule_cells. constructor; [simpl; tauto|apply tagged_values_src_ok]. }
  assert (K := key_stem_ok q a).
  destruct before as [|prev past] eqn:Earlier.
  { exfalso. unfold before in Earlier. apply (raw_stem_nonempty r).
    now rewrite <- (rev_involutive (raw_stem r)), Earlier. }
  inversion B as [|? ? Pv _]; subst.
  set (old := past ++ l0).
  set (past_all := rev band ++ 12 :: rev cells ++ 8 :: old).
  assert (Past : exists extra, past_all = extra ++ l /\ lookup_scratch_ok extra).
  { exists (rev band ++ 12 :: rev cells ++ 8 :: past ++ 7 :: rev k ++ [8]).
    split.
    - unfold past_all,old,l0.
      repeat (rewrite <- app_assoc || cbn [app]). reflexivity.
    - apply scratch_app. split; [apply scratch_rev, scratch_has_fill; exact Only|].
      constructor; [simpl; tauto|].
      apply scratch_app. split; [apply scratch_rev, scratch_has_tags; exact Cok|].
      constructor; [simpl; tauto|].
      apply scratch_app. split; [apply scratch_has_tags; now inversion B|].
      constructor; [simpl; tauto|].
      apply scratch_app. split; [apply scratch_rev, scratch_has_tags; exact K|].
      constructor; [simpl; tauto|constructor]. }
  destruct Past as (extra & Prefix & Safe).
  exists extra. split; [exact Safe|]. rewrite <- Prefix.
  change (t_run (Cursor 1525 l0 (raw_stem r ++ tail))
      (Cursor 37 (8 :: past_all) (feed_input q a rules))).
  hop (Cursor 1521 (rev (tagged_values f) ++ l0) (dir ++ tail))
      ltac:(unfold raw_stem; fold f dir; rewrite <- app_assoc; apply (skip_four_fields f 0); unfold f; cbn; lia).
  hop (Cursor 1521 (rev dir ++ rev (tagged_values f) ++ l0) tail)
      ltac:(apply trwalk; unfold dir; apply Forall_forall; intros b I; apply repeat_spec in I; subst; t_check).
  assert (Left : rev dir ++ rev (tagged_values f) ++ l0 = prev :: old).
  { unfold old. assert (A : rev (raw_stem r) = prev :: past) by exact Earlier.
    unfold raw_stem in A. fold f dir in A.
    rewrite app_assoc, <- rev_app_distr, A. reflexivity. }
  rewrite Left. unfold tail at 1. unfold cells at 1. cbn [app].
  hop (L 1526 (prev :: old) (cells ++ 15 :: band ++ 16 :: k))
      ltac:(unfold cells; apply tlone; [unfold old,l0; t_ne|t_check]).
  hop (Cursor 1527 (8::old) (cells ++ 15 :: band ++ 16 :: k))
      ltac:(apply src_two in Pv; destruct Pv as [-> | ->]; ttR).
  hop (Cursor 1527 (rev cells ++ 8::old) (15 :: band ++ 16 :: k))
      ltac:(apply raw_rwalk; [now right; left|exact Cok]).
  hop (L 1528 (rev cells ++ 8::old) (12 :: band ++ 16 :: k)) ttL.
  hop (L 1528 (8::old) (copy_payload 12 cells band k))
      ltac:(apply raw_lwalk; [now right; right; left|exact Cok|discriminate]).
  hop (Cursor 2100 (8::old) (copy_payload 12 cells band k)) ttR.
  hop (Cursor 2120 (8::old) (copy_payload 12 cells band (k++cells)))
      ltac:(apply call_copy_tail; assumption).
  unfold copy_payload.
  set (newdata := k++cells).
  assert (D : src_ok newdata) by (unfold newdata; apply Forall_app; tauto).
  hop (Cursor 2120 (rev cells ++ 8::old) (12 :: band ++ 16 :: newdata))
      ltac:(apply raw_rwalk; [now right; right; left|exact Cok]).
  hop (Cursor 1530 (12 :: rev cells ++ 8::old) (band ++ 16 :: newdata)) ttR.
  hop (Cursor 1530 past_all (16 :: newdata))
      ltac:(apply trwalk; eapply Forall_impl; [|exact Only]; intros b ->; t_check).
  hop (Cursor 1531 (16::past_all) newdata) ttR.
  hop (Cursor 1531 (rev newdata ++ 16::past_all) [])
      ltac:(pose proof (raw_rwalk 1531 newdata (16::past_all) []
        (or_intror (or_intror (or_intror eq_refl))) D) as Walk; now rewrite app_nil_r in Walk).
  hop (Cursor 1532 (15 :: rev newdata ++ 16::past_all) [])
      ltac:(apply tr_edge; t_check).
  hop (L 1533 (15 :: rev newdata ++ 16::past_all) [16])
      ltac:(apply tl_edge; [discriminate|t_check]).
  hop (L 1534 (rev newdata ++ 16::past_all) [15;16]) ttL.
  hop (L 1534 (16::past_all) (newdata ++ [15;16]))
      ltac:(apply raw_lwalk; [now right;right;right|exact D|discriminate]).
  assert (E : newdata ++ [15;16] = feed_input q a rules).
  { unfold newdata, cells, feed_input. repeat rewrite <- app_assoc.
    change (tagged_values (q::a::flat_map encode_graph_rule rules)) with
      (tagged_values ([q;a] ++ flat_map encode_graph_rule rules)).
    rewrite tagged_values_app, key_stem_exact. unfold raw_rule_cells. repeat rewrite <- app_assoc. reflexivity. }
  now rewrite E; ttR.
Qed.

Lemma active_scratch_rail : forall q a r,
  Forall (fun b => In b layout_rail)
    (row_raw q a r ++ 16 :: row_cells q a r ++ [15]).
Proof.
  intros q a r.
  assert (Tag : forall v, Forall (fun b => In b layout_rail) (tagged_values v)).
  { intros. eapply Forall_impl; [exact tag_rail|apply tagged_values_src_ok]. }
  assert (Pair : forall n m, Forall (fun b => In b layout_rail) (pair_cells n m)).
  { intros. unfold pair_cells, unary_compare_input.
    apply Forall_app. split.
    - apply Forall_forall; intros b B; apply repeat_spec in B; subst; simpl; tauto.
    - constructor; [simpl; tauto|]. apply Forall_app. split.
      + apply Forall_forall; intros b B; apply repeat_spec in B; subst; simpl; tauto.
      + constructor; [simpl; tauto|constructor]. }
  apply Forall_app. split; [apply Tag|].
  constructor; [simpl; tauto|].
  rewrite scan_row_parts. constructor; [simpl; tauto|].
  apply Forall_app. split; [apply Pair|]. constructor; [simpl; tauto|].
  apply Forall_app. split; [apply Pair|].
  apply Forall_app. split; [apply Tag|].
  repeat constructor; simpl; tauto.
Qed.

Lemma lookup_frame_prefix : forall q a rules,
  tagged_values (q::a::flat_map encode_graph_rule rules) =
  key_stem q a ++ 7 :: raw_rule_cells rules.
Proof.
  intros. change (tagged_values ([q;a] ++ flat_map encode_graph_rule rules) =
     key_stem q a ++ 7 :: raw_rule_cells rules).
  rewrite tagged_values_app, key_stem_exact, <- app_assoc. reflexivity.
Qed.
Lemma feed_prefix_same : forall q a r rules,
  row_stem q a r ++ 7 :: feed_tail rules =
    (key_stem q a ++ 7 :: raw_rule_cells (r::rules)) ++ [15].
Proof.
  intros. apply (app_inv_tail [16]).
  pose proof (feed_input_split q a r rules) as E.
  unfold feed_input in E. rewrite lookup_frame_prefix in E.
  repeat (rewrite <- app_assoc in E || cbn [app] in E).
  repeat (rewrite <- app_assoc || cbn [app]). exact (eq_sym E).
Qed.

Theorem native_retry_after_miss_framed : forall q a r rules l,
  rule_matches r q a = false ->
  exists extra, lookup_scratch_ok extra /\
    t_run (raw_call_finish q a (r::rules) l)
                      (Cursor 37 (8::extra++l) (feed_input q a rules)).
Proof.
  intros q a r rules l Miss.
  set (old := row_raw q a r ++ 16 :: row_cells q a r ++ [15]).
  set (k := key_stem q a).
  set (rows := raw_rule_cells (r::rules)).
  set (band := old_band old).
  assert (G := band_ok old).
  assert (Only : Forall (fun b => b = 14) band).
  { unfold band, old_band, times14. constructor; [reflexivity|].
    apply Forall_forall. intros b B. now apply repeat_spec in B. }
  destruct (recycle_tail_framed q a r rules band l G Only) as (extra & Safe & Continue).
  exists extra. split; [exact Safe|].
  unfold raw_call_finish, linked_row_cursor, scan_selected. cbn [first_row].
  rewrite Miss. cbn [offset_cursor cur_state cur_left cur_front].
  cbn [table_cells flat_map]. rewrite app_nil_r.
  rewrite feed_prefix_same. fold k rows.
  assert (LHS : 15 :: rev (row_cells q a r) ++
           16 :: rev (row_raw q a r) ++
           19 :: rev ((k ++ 7 :: rows) ++ [15]) ++ 8 :: l =
           rev old ++ 19 :: 15 :: rev (k ++ 7 :: rows) ++ 8 :: l).
  { unfold old. repeat (rewrite rev_app_distr || cbn [rev app]).
    repeat (rewrite <- app_assoc || cbn [app]). reflexivity. }
  rewrite LHS.
  hop (Cursor 1525 (7 :: rev k ++ 8::l) (rows ++ 15 :: band ++ 16 :: k))
    ltac:(apply recycle_key; [apply tagged_values_src_ok|apply active_scratch_rail]).
  unfold rows, raw_rule_cells at 1. cbn [flat_map].
  rewrite tagged_values_app, raw_rule_stem.
  repeat (rewrite <- app_assoc || cbn [app]). exact Continue.
Qed.

Theorem native_retry_after_miss : forall q a r rules l,
  rule_matches r q a = false ->
  exists older, t_run (raw_call_finish q a (r::rules) l)
                      (Cursor 37 (8::older) (feed_input q a rules)).
Proof.
  intros q a r rules l Miss.
  destruct (native_retry_after_miss_framed q a r rules l Miss) as (extra & _ & T).
  now exists (extra++l).
Qed.

Lemma native_loop_exit_state : forall q a r rules l,
  rule_matches r q a = true -> cur_state (raw_call_finish q a (r::rules) l) = 1399.
Proof. intros. unfold raw_call_finish, linked_row_cursor, scan_selected. cbn [first_row]. now rewrite H. Qed.

Theorem native_lookup_loop_cursor : forall q a rules l,
  exists c, t_run (Cursor 37 (8::l) (feed_input q a rules)) c /\
    (cur_state c = 70 \/ cur_state c = 1399) /\
    forall z, decode_feed_dispatch (cursor_snapshot c z) =
      Some (option_map rule_result_fields (find_rule rules q a)).
Proof.
  intros q a rules. induction rules as [|r rules IH]; intro l.
  - exists (raw_call_finish q a [] l). split.
    + apply loop_lift_feed, native_feed_dispatch_cursor.
    + split; [now left|reflexivity].
  - pose proof (loop_lift_feed _ _ (native_feed_dispatch_cursor q a (r::rules) l)) as First.
    destruct (rule_matches r q a) eqn:M.
    + exists (raw_call_finish q a (r::rules) l). split; [exact First|].
      split; [right; now apply native_loop_exit_state|].
      intro z. cbn [raw_call_finish]. rewrite strip_feed_offset.
      unfold linked_row_cursor. rewrite observe_shifted_row, scan_cursor_observes_selected_fields.
      cbn [find_rule]. now rewrite M.
    + destruct (native_retry_after_miss q a r rules l M) as [older Advance].
      destruct (IH older) as [c [Rest [Stop O]]].
      exists c. split.
      * eapply cursor_steps_trans; [exact First|]. eapply cursor_steps_trans; eassumption.
      * split; [exact Stop|]. intro z. cbn [find_rule]. now rewrite M.
Qed.

Lemma table_loop_stop : forall q a,
  q = 70 \/ q = 1399 -> t_read q a = None.
Proof. intros q a [-> | ->]; reflexivity. Qed.

Theorem native_lookup_loop_total : forall q a rules,
  exists fuel last,
    native_run native_rule_loop (native_initial native_rule_loop (feed_input q a rules)) fuel =
      Some last /\
    decode_feed_dispatch last = Some (option_map rule_result_fields (find_rule rules q a)).
Proof.
  intros q a rules.
  destruct (native_lookup_loop_cursor q a rules []) as [fin [Rest [Exit Observe]]].
  assert (Trace : t_run (Cursor 39 [] (0 :: feed_input q a rules)) fin).
  { hop (Cursor 37 [8] (feed_input q a rules)) ttR. exact Rest. }
  destruct (cursor_steps_native _ _ _ 1%Z Trace eq_refl) as [z [Odd Steps]].
  set (init := native_initial native_rule_loop (feed_input q a rules)).
  set (last := cursor_snapshot fin z) in *.
  assert (Stop : graph_step native_rule_loop (encode_config last) = None).
  { rewrite graph_step_encode_rule_cases by exact Odd.
    change (match t_read (cur_state fin) (snap_head last) with
      | Some step => Some (encode_config (rule_result last step)) | None => None
      end = None).
    now rewrite table_loop_stop. }
  change (graph_steps native_rule_loop (encode_config init) (encode_config last)) in Steps.
  destruct (native_run_complete _ _ _ Steps Stop init eq_refl eq_refl)
    as [fuel [s [Run Eq]]].
  assert (V : valid_tm_config s) by (eapply comparator_run_valid; [|exact Run]; reflexivity).
  assert (S : s = last) by (apply encode_config_injective; [exact V|exact Odd|now symmetry]).
  exists fuel,s. split; [exact Run|]. subst s. apply Observe.
Qed.

Theorem native_lookup_loop_exact : forall q a rules fuel last,
  native_run native_rule_loop (native_initial native_rule_loop (feed_input q a rules)) fuel =
    Some last ->
  decode_feed_dispatch last = Some (option_map rule_result_fields (find_rule rules q a)).
Proof.
  intros q a rules fuel last Run.
  destruct (native_lookup_loop_total q a rules) as [k [s [Known Obs]]].
  pose proof (native_run_unique _ _ _ _ _ _ Run Known) as ->. exact Obs.
Qed.

Lemma scratch_pair : forall n m, lookup_scratch_ok (pair_cells n m).
Proof.
  intros n m. unfold pair_cells, unary_compare_input.
  apply scratch_app. split; [apply scratch_has_tags, tag_sixes|].
  constructor; [simpl; tauto|].
  apply scratch_app. split; [apply scratch_has_tags, tag_sixes|].
  constructor; [simpl; tauto|constructor].
Qed.

Lemma scratch_row_stem : forall q a r rules,
  lookup_scratch_ok (row_stem q a r ++ 7 :: feed_tail rules).
Proof.
  intros q a r rules. rewrite feed_prefix_same.
  apply scratch_app. split.
  - apply scratch_has_tags. rewrite <- lookup_frame_prefix. apply tagged_values_src_ok.
  - constructor; [simpl; tauto|constructor].
Qed.

Lemma raw_match_frame : forall q a r rules outer,
  rule_matches r q a = true ->
  exists extra, lookup_scratch_ok extra /\
    raw_call_finish q a (r::rules) outer =
      Cursor 1399 (9::extra++outer) (row_payload r ++ [14;15]).
Proof.
  intros q a r rules outer M.
  unfold raw_call_finish, linked_row_cursor, scan_selected.
  cbn [first_row]. rewrite M.
  cbn [table_cells flat_map]. try rewrite app_nil_r.
  unfold row_found, offset_cursor. cbn [cur_state cur_left cur_front].
  rewrite scan_row_found_left.
  assert (P : rev (pair_cells a (rule_symbol r)) =
     9 :: repeat 6 (rule_symbol r) ++ 7 :: repeat 6 a).
  { unfold pair_cells, unary_compare_input.
    repeat (rewrite rev_app_distr || cbn [rev app]).
    rewrite !rev_repeat. now repeat (rewrite <- app_assoc || cbn [app]). }
  rewrite P.
  set (extra := repeat 6 (rule_symbol r) ++ 7 :: repeat 6 a ++ 8 ::
    rev (pair_cells q (rule_state r)) ++ 8 :: 16 ::
    rev (row_raw q a r) ++ 19 ::
    rev (row_stem q a r ++ 7 :: feed_tail rules) ++ [8]).
  exists extra. split.
  - unfold extra.
    apply scratch_app. split; [apply scratch_has_tags, tag_sixes|].
    constructor; [simpl; tauto|].
    apply scratch_app. split; [apply scratch_has_tags, tag_sixes|].
    constructor; [simpl; tauto|].
    apply scratch_app. split; [apply scratch_rev, scratch_pair|].
    do 2 (constructor; [simpl; tauto|]).
    apply scratch_app. split; [apply scratch_rev, scratch_has_tags, tagged_values_src_ok|].
    constructor; [simpl; tauto|].
    apply scratch_app. split; [apply scratch_rev, scratch_row_stem|].
    constructor; [simpl; tauto|constructor].
  - unfold extra. now repeat (rewrite <- app_assoc || cbn [app]).
Qed.

Theorem native_lookup_loop_framed_exit : forall q a rules outer,
  exists extra, lookup_scratch_ok extra /\
    t_run (Cursor 37 (8::outer) (feed_input q a rules))
        (match find_rule rules q a with
         | Some r => Cursor 1399 (9::extra++outer) (row_payload r ++ [14;15])
         | None => Cursor 70 (extra++outer) [16]
         end).
Proof.
  intros q a rules. induction rules as [|r rules IH]; intros outer.
  - exists (15 :: rev (tagged_values [q;a]) ++ [8]). split.
    + constructor; [simpl; tauto|].
      apply scratch_app. split; [apply scratch_rev, scratch_has_tags, tagged_values_src_ok|].
      constructor; [simpl; tauto|constructor].
    + pose proof (loop_lift_feed _ _ (native_feed_dispatch_cursor q a [] outer)) as Run.
      cbn [find_rule raw_call_finish]. now repeat (rewrite <- app_assoc || cbn [app]).
  - cbn [find_rule]. destruct (rule_matches r q a) eqn:E.
    + destruct (raw_match_frame q a r rules outer E) as (extra & Safe & Eq).
      exists extra. split; [exact Safe|]. rewrite <- Eq.
      apply loop_lift_feed, native_feed_dispatch_cursor.
    + destruct (native_retry_after_miss_framed q a r rules outer E)
        as (first & SafeFirst & Retry).
      destruct (IH (first++outer)) as (last & SafeLast & Rest).
      exists (last++first). split; [apply scratch_app; tauto|].
      rewrite <- app_assoc.
      eapply cursor_steps_trans; [apply loop_lift_feed, native_feed_dispatch_cursor|].
      eapply cursor_steps_trans; [exact Retry|exact Rest].
Qed.
