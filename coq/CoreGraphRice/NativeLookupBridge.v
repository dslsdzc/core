(* A live key and a retained configuration can share a tape with the
   original rule rows. Reversibly recode only the rail crossed by the
   existing block copier, copy the rows, then enter ordered lookup. *)
From Stdlib Require Import List Bool PeanoNat ZArith.
From CoreGraphRice Require Import Base TM Graph GraphRewrite GraphDecider Simulation
  GraphCompleteness NativeBinaryIO NativeLengthParser NativeUnaryCompare NativeTaggedCopy
  TaggedRuleDispatch NativeResultLink NativeRuleScan NativeRuleFeed NativeRuleLoop NativeSnapshotAction NativeSnapshotResume.
Import ListNotations.
Local Open Scope nat_scope.

Definition bridge_tags := [28;29;8;17;6;7;9].
Definition bridge_encode a :=
  match a with 28 => 14 | 29 => 15 | 8 => 4 | 17 => 5 | n => n end.
Definition bridge_wide := map bridge_encode bridge_tags.
Definition bridge_prep :=
  [GraphRule 170 6 601 6 GoLeft; GraphRule 170 7 601 7 GoLeft;
   GraphRule 601 16 602 16 GoLeft; GraphRule 602 12 603 12 GoLeft;
   GraphRule 603 8 700 8 GoRight;
   GraphRule 720 12 606 12 GoRight; GraphRule 606 16 607 8 GoRight;
   GraphRule 607 0 608 15 GoRight; GraphRule 608 0 609 16 GoLeft;
   GraphRule 609 8 2037 8 GoRight] ++
  map (fun a => GraphRule 602 a 602 (bridge_encode a) GoLeft) bridge_tags ++
  map (fun a => GraphRule 606 (bridge_encode a) 606 a GoRight) bridge_tags ++
  copy_walk 603 GoLeft src_alphabet ++
  copy_walk 720 GoRight src_alphabet ++ copy_walk 607 GoRight src_alphabet ++
  copy_walk 609 GoLeft (15::src_alphabet).
Definition bridge_base := GraphProgram 170 bridge_prep.
Definition bridge_prefix := append_graph_rules bridge_base
  (map (offset_rule 700) (graph_rules tagged_block_copier)).
Definition bridge_program := append_graph_rules bridge_prefix
  (map (offset_rule 2000) (graph_rules native_rule_loop)).
Definition bridge_run := cursor_steps bridge_program.
Definition br_read q a := find_rule (graph_rules bridge_program) q a.
Definition brR q a n b := br_read q a = Some (GraphRule q a n b GoRight).
Definition brL q a n b := br_read q a = Some (GraphRule q a n b GoLeft).
Definition rail_ok xs := Forall (fun a => In a bridge_tags) xs.

Lemma br_right q a n b l r : brR q a n b ->
  bridge_run (Cursor q l (a::r)) (Cursor n (b::l) r).
Proof.
  intros H. econstructor; [|constructor]. unfold cursor_step.
  cbn [cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules bridge_program) q a) with (br_read q a).
  now rewrite H.
Qed.
Lemma br_edge q n b l : brR q 0 n b ->
  bridge_run (Cursor q l []) (Cursor n (b::l) []).
Proof.
  intros H. econstructor; [|constructor]. unfold cursor_step.
  cbn [cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules bridge_program) q 0) with (br_read q 0).
  now rewrite H.
Qed.
Lemma br_left q a n b l r : l <> [] -> brL q a n b ->
  bridge_run (L q (a::l) r) (L n l (b::r)).
Proof.
  intros N H. destruct l as [|c l]; [contradiction|].
  econstructor; [|constructor]. unfold cursor_step, L.
  cbn [C cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules bridge_program) q a) with (br_read q a).
  now rewrite H.
Qed.
Lemma br_left_edge q n b l : l <> [] -> brL q 0 n b ->
  bridge_run (Cursor q l []) (L n l [b]).
Proof.
  intros N H. destruct l as [|c l]; [contradiction|].
  econstructor; [|constructor]. unfold cursor_step, L.
  cbn [C cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules bridge_program) q 0) with (br_read q 0).
  now rewrite H.
Qed.

Lemma br_sweep_right q xs ys l r :
  Forall2 (fun a b => brR q a q b) xs ys ->
  bridge_run (Cursor q l (xs++r)) (Cursor q (rev ys++l) r).
Proof.
  intros X. revert l r. induction X as [|a b xs ys E X IH]; intros; [constructor|].
  cbn [rev app]. rewrite <- app_assoc. cbn [app].
  eapply cursor_steps_trans; [eapply br_right; exact E|apply IH].
Qed.
Lemma br_sweep_left q xs ys l r :
  l <> [] -> Forall2 (fun a b => brL q a q b) xs ys ->
  bridge_run (L q (xs++l) r) (L q l (rev ys++r)).
Proof.
  intros N X. revert r. induction X as [|a b xs ys E X IH]; intros; [constructor|].
  cbn [rev app]. rewrite <- app_assoc. cbn [app].
  eapply cursor_steps_trans; [eapply br_left; [destruct xs; cbn [app]; congruence|exact E]|apply IH].
Qed.

#[local] Ltac br_hop m t := eapply cursor_steps_trans with (b:=m); [t|].
#[local] Ltac br_nonempty := let E := fresh in intro E;
  repeat (apply app_eq_nil in E; destruct E as [_ E]); discriminate.
#[local] Ltac br_rr := cbn [L C hd tl]; apply br_right; vm_compute; reflexivity.
#[local] Ltac br_ll := apply br_left; [br_nonempty|vm_compute; reflexivity].
#[local] Ltac br_norm := repeat (rewrite rev_app_distr || rewrite rev_involutive ||
  rewrite <- app_assoc || cbn [rev app]).
#[local] Ltac br_tag E :=
  cbn [bridge_tags src_alphabet app In] in E;
  repeat (destruct E as [<-|E]; [try (vm_compute; reflexivity)|]); contradiction.

Lemma bridge_encode_left : forall xs l r,
  rail_ok xs -> l <> [] ->
  bridge_run (L 602 (rev xs ++ l) r) (L 602 l (map bridge_encode xs ++ r)).
Proof.
  intros xs l r H N.
  rewrite <- (rev_involutive (map bridge_encode xs)) at 1.
  rewrite <- map_rev. apply br_sweep_left; [exact N|].
  apply Forall_rev in H. unfold rail_ok in H.
  induction H as [|a rest A X IH]; cbn [map]; constructor; [br_tag A|exact IH].
Qed.
Lemma bridge_decode_right : forall xs l r,
  rail_ok xs ->
  bridge_run (Cursor 606 l (map bridge_encode xs++r)) (Cursor 606 (rev xs++l) r).
Proof.
  intros xs l r H. apply br_sweep_right.
  induction H as [|a rest A X IH]; cbn [map]; constructor; [br_tag A|exact IH].
Qed.
Lemma bridge_gap_ok : forall xs, rail_ok xs -> gap_ok (map bridge_encode xs).
Proof.
  intros xs H. induction H as [|a rest A X IH]; cbn [map]; constructor; [|exact IH].
  cbn [bridge_tags In] in A.
  repeat (destruct A as [<-|A]; [cbn [bridge_encode gap_alphabet In]; tauto|]); contradiction.
Qed.

Lemma bridge_copy : forall c d, cp_run c d ->
  bridge_run (offset_cursor 700 c) (offset_cursor 700 d).
Proof.
  intros c d T. apply append_cursor_steps.
  induction T as [c|[q l r] a b Step Tail IH]; [constructor|].
  eapply cursor_more; [|exact IH].
  unfold cursor_step, offset_cursor in *. cbn [cur_state cur_left cur_front] in *.
  change (find_rule (graph_rules tagged_block_copier) q (hd 0 r))
    with (cp_read q (hd 0 r)) in Step.
  destruct (cp_read q (hd 0 r)) as [[st x next y dir]|] eqn:E; [|discriminate].
  injection Step as <-. cbn [bridge_prefix bridge_base append_graph_rules graph_rules].
  rewrite lookup_rule_concat.
  (* The actual finite source states are enumerated by the copier. *)
  assert (NoneBefore : find_rule bridge_prep (700+q) (hd 0 r) = None).
  { unfold cp_read in E.
    assert (Src : st = q) by exact (proj2 (found_rule_has_source _ _ _ _ E)).
    assert (I : In (GraphRule st x next y dir) (graph_rules tagged_block_copier))
      by exact (proj1 (found_rule_has_source _ _ _ _ E)).
    assert (F : forallb (fun w => negb (existsb (fun v => rule_state v =? (700 + rule_state w))
      bridge_prep)) (graph_rules tagged_block_copier) = true) by (vm_compute; reflexivity).
    rewrite forallb_forall in F. specialize (F _ I).
    cbn [rule_state] in F. rewrite Src in F. apply negb_true_iff in F.
    destruct (find_rule bridge_prep (700+q) (hd 0 r)) as [v|] eqn:V; [|reflexivity].
    pose proof (found_rule_has_source _ _ _ _ V) as [InV SrcV].
    assert (Exists : existsb (fun v => rule_state v =? 700+q) bridge_prep = true).
    { apply existsb_exists. exists v. split; [exact InV|now apply Nat.eqb_eq]. }
    congruence. }
  rewrite NoneBefore, offset_lookup. unfold cp_read in E. rewrite E.
  destruct dir; reflexivity.
Qed.

#[local] Ltac br_src q := eapply cp_keep; [exact q|];
  let a := fresh in let A := fresh in intros a A; br_tag A.

Definition bridge_input_cursor (q h : nat) rules gap older :=
  Cursor 170 (16 :: rev gap ++ 12 :: rev (raw_rule_cells rules) ++ 8 :: older)
    (tagged_values [q;h]).

Theorem native_key_prepares_rule_loop : forall q h rules gap older,
  rail_ok gap ->
  bridge_run (bridge_input_cursor q h rules gap older)
    (Cursor 2037 (8 :: rev gap ++ 12 :: rev (raw_rule_cells rules) ++ 8 :: older)
      (feed_input q h rules)).
Proof.
  intros q h rules gap older G.
  set (rows := raw_rule_cells rules). set (key := tagged_values [q;h]).
  set (base := rev rows ++ 8 :: older).
  set (wide := map bridge_encode gap).
  set (out := key++rows).
  assert (K : src_ok key) by apply tagged_values_src_ok.
  assert (R : src_ok rows) by apply tagged_values_src_ok.
  assert (O : src_ok out) by (apply Forall_app; tauto).
  assert (Rx : src_ok (rev rows)) by now apply Forall_rev.
  assert (Ox : src_ok (rev out)) by now apply Forall_rev.
  assert (Kn : key <> []).
  { unfold key. rewrite tagged_values_cons_action. unfold tagged_nat at 1.
    intro E. apply app_eq_nil in E as [E _]. apply app_eq_nil in E as [_ E]. discriminate. }
  unfold bridge_input_cursor. fold rows base key.
  br_hop (L 601 (16::rev gap++12::base) key) ltac:(
    destruct key as [|a xs]; [contradiction|]; inversion K as [|? ? A ?]; subst;
    change (bridge_run (L 170 (a::16::rev gap++12::base) xs)
       (L 601 (16::rev gap++12::base) (a::xs)));
    apply br_left; [discriminate|br_tag A]).
  br_hop (L 602 (rev gap++12::base) (16::key)) br_ll.
  br_hop (L 602 (12::base) (wide++16::key))
    ltac:(apply bridge_encode_left; [exact G|discriminate]).
  br_hop (L 603 base (12::wide++16::key)) ltac:(unfold base; br_ll).
  br_hop (L 603 (8::older) (rows++12::wide++16::key)) ltac:(
    unfold base; rewrite <- (rev_involutive rows) at 2;
    apply br_sweep_left; [discriminate|br_src Rx]).
  br_hop (Cursor 700 (8::older) (copy_payload 12 rows wide key))
    ltac:(unfold copy_payload; br_rr).
  br_hop (Cursor 720 (8::older) (copy_payload 12 rows wide out)) ltac:(
    exact (bridge_copy _ _ (native_copy_block_cursor 12 rows wide key older
      (or_intror (or_intror eq_refl)) R (bridge_gap_ok gap G) K))).
  unfold copy_payload.
  br_hop (Cursor 720 base (12::wide++16::out))
    ltac:(apply br_sweep_right; br_src R).
  br_hop (Cursor 606 (12::base) (wide++16::out)) br_rr.
  br_hop (Cursor 606 (rev gap++12::base) (16::out))
    ltac:(apply bridge_decode_right; exact G).
  set (newbase := 8 :: rev gap ++ 12 :: base).
  br_hop (Cursor 607 newbase out) br_rr.
  br_hop (Cursor 607 (rev out++newbase) []) ltac:(
    replace out with (out++[]) at 1 by apply app_nil_r;
    apply br_sweep_right; br_src O).
  br_hop (Cursor 608 (15::rev out++newbase) [])
    ltac:(apply br_edge; vm_compute; reflexivity).
  br_hop (L 609 (15::rev out++newbase) [16])
    ltac:(apply br_left_edge; [br_nonempty|vm_compute; reflexivity]).
  br_hop (L 609 (rev out++newbase) [15;16]) ltac:(unfold newbase; br_ll).
  br_hop (L 609 newbase (out++[15;16])) ltac:(
    rewrite <- (rev_involutive out) at 2;
    apply br_sweep_left; [unfold newbase; discriminate|br_src Ox]).
  unfold newbase, base.
  unfold feed_input, out, rows, raw_rule_cells, key.
  rewrite !tagged_values_cons_action, app_nil_r. br_norm. br_rr.
Qed.

Lemma bridge_include_ordered_lookup : forall c d, t_run c d ->
  bridge_run (offset_cursor 2000 c) (offset_cursor 2000 d).
Proof.
  intros c d T.
  assert (F : forallb (fun r => rule_state r <? 2000) (graph_rules bridge_prefix) = true)
    by (vm_compute; reflexivity).
  assert (B : controls_below bridge_prefix 2000)
    by (intros r I; apply Nat.ltb_lt; rewrite forallb_forall in F; now apply F).
  induction T as [c|[q l r] a b Step Tail IH]; [constructor|].
  eapply cursor_more; [|exact IH].
  unfold cursor_step, offset_cursor in *. cbn [cur_state cur_left cur_front bridge_program append_graph_rules graph_rules] in *.
  rewrite lookup_rule_concat, (producer_lookup_above bridge_prefix 2000) by exact B.
  rewrite offset_lookup.
  change (find_rule (graph_rules native_rule_loop) q (hd 0 r)) with (t_read q (hd 0 r)) in Step.
  destruct (t_read q (hd 0 r)) as [[st x next y dir]|] eqn:E; [|discriminate].
  unfold t_read in E. rewrite E. injection Step as <-. destruct dir; reflexivity.
Qed.

(* The primitive lookup proof above runs over the exact stored rows with
   no per-row host arrangement, and returns first match or table exhaustion. *)
Theorem native_bridge_lookup_cursor : forall q h rules gap older,
  rail_ok gap ->
  exists stop,
    bridge_run (bridge_input_cursor q h rules gap older) (offset_cursor 2000 stop) /\
    (cur_state stop = 70 \/ cur_state stop = 1399) /\
    forall z, decode_feed_dispatch (cursor_snapshot stop z) =
      Some (option_map rule_result_fields (find_rule rules q h)).
Proof.
  intros q h rules gap older G.
  set (base := rev gap ++ 12 :: rev (raw_rule_cells rules) ++ 8 :: older).
  destruct (native_lookup_loop_cursor q h rules base) as (stop & Lookup & Exit & Result).
  exists stop. split; [|now split].
  eapply cursor_steps_trans with (b:=Cursor 2037 (8::base) (feed_input q h rules)).
  - now apply native_key_prepares_rule_loop.
  - exact (bridge_include_ordered_lookup _ _ Lookup).
Qed.
