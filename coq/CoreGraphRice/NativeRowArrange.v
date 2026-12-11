(* Rearrange a single raw row for NativeRuleScan. Input carries seven
   contiguous tagged fields: q, a, source-state, read-symbol, next-state,
   write-symbol, direction. Only the two final delimiter cells 16,8 are
   supplied by the surrounding workspace: all layout punctuation otherwise
   comes from the fixed machine. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM TMCode Graph GraphFacts GraphRewrite GraphDecider
  GraphCompleteness Simulation ProgramEncoding BinaryUniversal NativeBinaryIO NativeLengthParser
  NativeUnaryCompare NativeTaggedCopy NativeRuleScan NativeResultLink.
Import ListNotations.
Local Open Scope nat_scope.

Definition layout_tags := [6;7;8;9;14;15].
Definition layout_ok := Forall (fun a => In a layout_tags).
Definition layout_rail := [6;7;8;9;14;15;16].
Record field_job := Job { job_seek : nat; job_suffix : list nat }.
Definition row_jobs :=
  [Job 0 [7]; Job 2 [9;8]; Job 1 [7]; Job 3 [9];
   Job 4 [7]; Job 5 [7]; Job 6 [7;14;15]].
Definition row_entry i job := 32*i + job_seek job.
Definition row_exit := 240.

Fixpoint emit_suffix q next bytes :=
  match bytes with
  | [] => []
  | [a] => [GraphRule q 0 next a GoLeft]
  | a::rest => GraphRule q 0 (S q) a GoRight :: emit_suffix (S q) next rest
  end.

Definition job_code base job next :=
  flat_map (fun k => [GraphRule (base+S k) 6 (base+S k) 6 GoRight;
                      GraphRule (base+S k) 7 (base+k) 7 GoRight]) (seq 0 6) ++
  [GraphRule base 10 base 10 GoRight;
   GraphRule base 6 (base+8) 10 GoRight; GraphRule base 7 (base+9) 7 GoRight;
   GraphRule (base+8) 16 (base+10) 16 GoRight;
   GraphRule (base+9) 16 (base+11) 16 GoRight;
   GraphRule (base+10) 0 (base+12) 6 GoLeft;
   GraphRule (base+12) 19 (base+job_seek job) 19 GoRight;
   GraphRule (base+13) 19 next 19 GoRight;
   GraphRule (base+13) 10 (base+13) 6 GoLeft] ++
  copy_walk (base+8) GoRight [6;7] ++ copy_walk (base+9) GoRight [6;7] ++
  copy_walk (base+10) GoRight layout_tags ++ copy_walk (base+11) GoRight layout_tags ++
  copy_walk (base+12) GoLeft (10::layout_rail) ++ copy_walk (base+13) GoLeft layout_rail ++
  emit_suffix (base+11) (base+13) (job_suffix job).

Fixpoint compile_jobs i jobs :=
  match jobs with
  | [] => []
  | job::rest =>
      let next := match rest with [] => row_exit | next_job::_ => row_entry (S i) next_job end in
      job_code (32*i) job next ++ compile_jobs (S i) rest
  end.

Definition native_row_arranger :=
  GraphProgram 241 (GraphRule 241 0 0 19 GoRight :: compile_jobs 0 row_jobs).
Definition arun := cursor_steps native_row_arranger.
Definition aread q a := find_rule (graph_rules native_row_arranger) q a.
Definition RR q a next b := aread q a = Some (GraphRule q a next b GoRight).
Definition LL q a next b := aread q a = Some (GraphRule q a next b GoLeft).
Definition recopy_tape prefix n suffix out :=
  tagged_values prefix ++ repeat 6 n ++ 7 :: tagged_values suffix ++ 16 :: out.

Lemma aR : forall q a next b l r,
  RR q a next b -> arun (Cursor q l (a::r)) (Cursor next (b::l) r).
Proof.
  intros. econstructor; [|constructor]. unfold cursor_step.
  cbn [cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_row_arranger) q a) with (aread q a).
  now rewrite H.
Qed.
Lemma aL : forall q a next b l r,
  l <> [] -> LL q a next b -> arun (L q (a::l) r) (L next l (b::r)).
Proof.
  intros q a next b [|c l] r N H; [contradiction|].
  econstructor; [|constructor]. unfold cursor_step, L. cbn [C cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_row_arranger) q a) with (aread q a).
  now rewrite H.
Qed.
Lemma a_append_L : forall q next b l,
  l <> [] -> LL q 0 next b -> arun (Cursor q l []) (L next l [b]).
Proof.
  intros q next b [|c l] N H; [contradiction|].
  econstructor; [|constructor]. unfold cursor_step, L. cbn [C cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_row_arranger) q 0) with (aread q 0).
  now rewrite H.
Qed.
Lemma a_append_R : forall q next b l,
  RR q 0 next b -> arun (Cursor q l []) (Cursor next (b::l) []).
Proof.
  intros. econstructor; [|constructor]. unfold cursor_step.
  cbn [cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_row_arranger) q 0) with (aread q 0).
  now rewrite H.
Qed.

Lemma a_sweepR : forall q xs l r,
  Forall (fun a => RR q a q a) xs ->
  arun (Cursor q l (xs++r)) (Cursor q (rev xs++l) r).
Proof.
  intros q xs l r A. revert l r.
  induction A; intros; [constructor|].
  cbn [rev app]. rewrite <- app_assoc. cbn [app].
  eapply cursor_steps_trans; [eapply aR; exact H|apply IHA].
Qed.
Lemma a_sweepL : forall q xs ys l r,
  l <> [] -> Forall2 (fun a b => LL q a q b) xs ys ->
  arun (L q (xs++l) r) (L q l (rev ys++r)).
Proof.
  intros q xs ys l r N A. revert l r N.
  induction A as [|a b xs ys Step Walk IH]; intros l r N; [constructor|].
  cbn [rev app]. rewrite <- app_assoc. cbn [app].
  eapply cursor_steps_trans; [eapply aL; [destruct xs; cbn [app]; congruence|exact Step]|now apply IH].
Qed.

Record phase_contract base k punct next := Phase {
  seek6 : forall j, j < k -> RR (base+S j) 6 (base+S j) 6;
  seek7 : forall j, j < k -> RR (base+S j) 7 (base+j) 7;
  seek_mark : RR base 10 base 10;
  launch_more : RR base 6 (base+8) 10;
  launch_end : RR base 7 (base+9) 7;
  rail_more : forall a, In a src_alphabet -> RR (base+8) a (base+8) a;
  rail_end : forall a, In a src_alphabet -> RR (base+9) a (base+9) a;
  rail_scratch_more : RR (base+8) 16 (base+10) 16;
  rail_scratch_end : RR (base+9) 16 (base+11) 16;
  scratch_more : forall a, In a layout_tags -> RR (base+10) a (base+10) a;
  scratch_end : forall a, In a layout_tags -> RR (base+11) a (base+11) a;
  append6 : LL (base+10) 0 (base+12) 6;
  return_keep : forall a, In a (10::layout_rail) -> LL (base+12) a (base+12) a;
  return_clean : forall a, In a layout_rail -> LL (base+13) a (base+13) a;
  return_ten : LL (base+13) 10 (base+13) 6;
  repeat_field : RR (base+12) 19 (base+k) 19;
  exit_field : RR (base+13) 19 next 19;
  append_punct : forall l, l <> [] ->
    arun (Cursor (base+11) l []) (L (base+13) (rev (removelast punct) ++ l) [last punct 0]);
  valid_punct : layout_ok punct;
  punct_split : punct = removelast punct ++ [last punct 0]
}.

#[local] Ltac hop mid tac := eapply cursor_steps_trans with (b:=mid); [tac|].
#[local] Ltac nonempty := solve [discriminate | apply cp_no_empty].

Lemma seek_fields : forall base k punct next (P : phase_contract base k punct next)
  before l rest,
  length before <= k ->
  arun (Cursor (base+length before) l (tagged_values before ++ rest))
    (Cursor base (rev (tagged_values before) ++ l) rest).
Proof.
  intros base k punct next P before. induction before as [|n before IH]; intros l rest N.
  - rewrite Nat.add_0_r. constructor.
  - change (length (n::before)) with (S (length before)) in *.
    change (tagged_values (n::before)) with (tagged_nat n ++ tagged_values before).
    unfold tagged_nat. repeat rewrite <- app_assoc. cbn [app].
    hop (Cursor (base+S (length before)) (rev (repeat 6 n) ++ l)
      (7 :: tagged_values before ++ rest))
      ltac:(apply a_sweepR; apply Forall_forall; intros a A;
        apply repeat_spec in A; subst a; apply (seek6 _ _ _ _ P); lia).
    hop (Cursor (base+length before) (7 :: rev (repeat 6 n) ++ l)
      (tagged_values before ++ rest))
      ltac:(apply aR, (seek7 _ _ _ _ P); lia).
    repeat (rewrite rev_app_distr || cbn [rev app]).
    repeat rewrite <- app_assoc. apply IH. lia.
Qed.

Lemma to_scratch_edge : forall q to_q data out l,
  src_ok data -> layout_ok out ->
  (forall a, In a src_alphabet -> RR q a q a) ->
  RR q 16 to_q 16 ->
  (forall a, In a layout_tags -> RR to_q a to_q a) ->
  arun (Cursor q l (data ++ 16 :: out))
       (Cursor to_q (rev out ++ 16 :: rev data ++ l) []).
Proof.
  intros q to_q data out l D O Rail Across Scratch.
  hop (Cursor q (rev data ++ l) (16 :: out))
    ltac:(apply a_sweepR; eapply Forall_impl; [exact Rail|exact D]).
  hop (Cursor to_q (16 :: rev data ++ l) out) ltac:(now apply aR).
  replace (Cursor to_q (16 :: rev data ++ l) out)
    with (Cursor to_q (16 :: rev data ++ l) (out ++ [])) by now rewrite app_nil_r.
  apply a_sweepR. eapply Forall_impl; [exact Scratch|exact O].
Qed.

Lemma tag_rail : forall a, In a src_alphabet -> In a layout_rail.
Proof. intros a A. apply src_two in A. destruct A as [-> | ->]; simpl; tauto. Qed.

Lemma out_rail : forall a, In a layout_tags -> In a layout_rail.
Proof.
  intros a A. unfold layout_tags in A. change layout_rail with (layout_tags ++ [16]).
  apply in_or_app. now left.
Qed.

Lemma keep_rewind : forall q cells l out,
  l <> [] ->
  Forall (fun a => In a (10::layout_rail)) cells ->
  (forall a, In a (10::layout_rail) -> LL q a q a) ->
  arun (L q (rev cells ++ l) out) (L q l (cells ++ out)).
Proof.
  intros q cells l out N Tags Rule. rewrite <- (rev_involutive cells) at 2.
  apply a_sweepL; [exact N|]. apply Forall_rev in Tags. eapply cp_keep; eassumption.
Qed.

Lemma clean_rewind : forall q cells l out,
  l <> [] ->
  Forall (fun a => In a (10::layout_rail)) cells ->
  (forall a, In a layout_rail -> LL q a q a) ->
  LL q 10 q 6 ->
  arun (L q (rev cells ++ l) out)
       (L q l (map (fun a => if a =? 10 then 6 else a) cells ++ out)).
Proof.
  intros q cells l out N Tags Rule Ten.
  rewrite <- (rev_involutive (map _ cells)) at 1.
  apply a_sweepL; [exact N|]. rewrite <- map_rev. apply Forall_rev in Tags.
  induction Tags as [|a xs A W IH]; cbn [map]; constructor; [|exact IH].
  destruct A as [<- | A]; [exact Ten|].
  assert (E : (a =? 10) = false).
  { apply Nat.eqb_neq. intros ->. cbv [layout_rail In] in A. intuition discriminate. }
  rewrite E. now apply Rule.
Qed.

Lemma rail_for_field : forall before marked remaining after out,
  layout_ok out ->
  Forall (fun a => In a (10::layout_rail))
    (tagged_values before ++ repeat 10 marked ++
     (repeat 6 remaining ++ 7 :: tagged_values after) ++ 16 :: out).
Proof.
  intros before marked remaining after out O.
  assert (Tag : forall xs, src_ok xs -> Forall (fun a => In a (10::layout_rail)) xs).
  { intros xs X. eapply Forall_impl; [|exact X]. intros a A. right. now apply tag_rail. }
  apply Forall_app. split; [apply Tag, tagged_values_src_ok|].
  apply Forall_app. split.
  - apply Forall_forall. intros a A. apply repeat_spec in A. subst. now left.
  - apply Forall_app. split.
    + apply Tag. apply Forall_app. split.
      * apply Forall_forall. intros a A. apply repeat_spec in A. subst. now left.
      * constructor; [simpl; tauto|apply tagged_values_src_ok].
    + constructor; [simpl; tauto|].
      eapply Forall_impl; [|exact O]. intros a A. right. now apply out_rail.
Qed.

Definition field_zone before m n after out :=
  tagged_values before ++ repeat 10 m ++ (repeat 6 n ++ 7 :: tagged_values after) ++ 16 :: out.

Lemma field_seek_marked : forall base punct next before m r l
  (P : phase_contract base (length before) punct next),
  arun (Cursor (base+length before) (19::l) (tagged_values before ++ repeat 10 m ++ r))
       (Cursor base (repeat 10 m ++ rev (tagged_values before) ++ 19 :: l) r).
Proof.
  intros.
  hop (Cursor base (rev (tagged_values before) ++ 19 :: l) (repeat 10 m ++ r))
    ltac:(eapply seek_fields; [exact P|lia]).
  rewrite <- (rev_repeat m 10) at 2.
  apply a_sweepR. apply Forall_forall. intros a A. apply repeat_spec in A. subst.
  exact (seek_mark _ _ _ _ P).
Qed.

Lemma a_map_id_in : forall (f : nat -> nat) xs,
  (forall a, In a xs -> f a = a) -> map f xs = xs.
Proof.
  intros f xs. induction xs; intro H; [reflexivity|].
  simpl. rewrite H by now left. f_equal. apply IHxs. intros; apply H; now right.
Qed.

Lemma restore_zone : forall before m after out,
  layout_ok out ->
  map (fun a => if a =? 10 then 6 else a) (field_zone before m 0 after out) =
  recopy_tape before m after out.
Proof.
  intros before m after out O.
  pose (clean := fun a => if a =? 10 then 6 else a).
  assert (tag_id : forall values, map clean (tagged_values values) = tagged_values values).
  { intros. apply a_map_id_in. intros a A.
    pose proof (tagged_values_src_ok values) as X.
    unfold src_ok in X. rewrite Forall_forall in X. apply X in A. apply src_two in A.
    destruct A as [-> | ->]; reflexivity. }
  assert (out_id : map clean out = out).
  { apply a_map_id_in. intros a A. unfold layout_ok in O. rewrite Forall_forall in O.
    apply O in A. cbv [layout_tags In] in A.
    repeat (destruct A as [<-|A]; [reflexivity|]); contradiction. }
  change (map clean (field_zone before m 0 after out) = recopy_tape before m after out).
  unfold field_zone, recopy_tape. repeat rewrite map_app. cbn [repeat app map].
  rewrite !tag_id, map_repeat, out_id. reflexivity.
Qed.

Lemma field_grow : forall base punct next before m n after out l
  (P : phase_contract base (length before) punct next),
  layout_ok out ->
  arun (Cursor (base+length before) (19::l) (field_zone before m (S n) after out))
    (Cursor (base+length before) (19::l) (field_zone before (S m) n after (out++[6]))).
Proof.
  intros base punct next before m n after out l P O.
  set (raw := repeat 6 n ++ 7 :: tagged_values after).
  set (past := repeat 10 m ++ rev (tagged_values before) ++ 19 :: l).
  unfold field_zone at 1. cbn [repeat app].
  hop (Cursor base past (6 :: raw ++ 16 :: out))
    ltac:(eapply field_seek_marked; exact P).
  hop (Cursor (base+8) (10::past) (raw ++ 16 :: out))
    ltac:(apply aR, (launch_more _ _ _ _ P)).
  hop (Cursor (base+10) (rev out ++ 16 :: rev raw ++ 10 :: past) [])
    ltac:(eapply to_scratch_edge; [|exact O|exact (rail_more _ _ _ _ P)|
      exact (rail_scratch_more _ _ _ _ P)|exact (scratch_more _ _ _ _ P)];
      unfold raw; apply Forall_app; split;
      [apply Forall_forall; intros s I; apply repeat_spec in I; subst; now left
      |constructor; [simpl; tauto|apply tagged_values_src_ok]]).
  set (zone := field_zone before (S m) n after out).
  assert (Left : rev zone ++ 19::l = rev out ++ 16 :: rev raw ++ 10 :: past).
  { unfold zone, field_zone, past. cbn [repeat]. fold raw.
    repeat (rewrite rev_app_distr || cbn [rev app]).
    repeat rewrite <- app_assoc. rewrite rev_repeat. cbn [app]. rewrite repeat_push. reflexivity. }
  rewrite <- Left.
  hop (L (base+12) (rev zone ++ 19 :: l) [6])
    ltac:(apply a_append_L; [nonempty|exact (append6 _ _ _ _ P)]).
  hop (L (base+12) (19::l) (zone ++ [6]))
    ltac:(apply keep_rewind; [discriminate|apply rail_for_field; exact O|exact (return_keep _ _ _ _ P)]).
  replace (field_zone before (S m) n after (out ++ [6])) with (zone ++ [6]).
  - cbn [L C hd tl]. apply aR, (repeat_field _ _ _ _ P).
  - unfold zone, field_zone. repeat (rewrite <- app_assoc || cbn [app]). reflexivity.
Qed.

Lemma a_removelast_ok : forall xs, layout_ok xs -> layout_ok (removelast xs).
Proof.
  unfold layout_ok. intros xs H. induction H as [|a xs A W IH].
  - constructor.
  - destruct xs; cbn [removelast]; [constructor|now constructor].
Qed.

Lemma field_finish : forall base punct next before m after out l
  (P : phase_contract base (length before) punct next),
  layout_ok out ->
  arun (Cursor (base+length before) (19::l) (field_zone before m 0 after out))
       (Cursor next (19::l) (recopy_tape before m after (out++punct))).
Proof.
  intros base punct next before m after out l P O.
  set (raw := tagged_values after).
  set (past := repeat 10 m ++ rev (tagged_values before) ++ 19 :: l).
  unfold field_zone at 1. cbn [repeat app].
  hop (Cursor base past (7 :: raw ++ 16 :: out))
    ltac:(eapply field_seek_marked; exact P).
  hop (Cursor (base+9) (7::past) (raw ++ 16 :: out))
    ltac:(apply aR, (launch_end _ _ _ _ P)).
  hop (Cursor (base+11) (rev out ++ 16 :: rev raw ++ 7 :: past) [])
    ltac:(eapply to_scratch_edge; [apply tagged_values_src_ok|exact O|exact (rail_end _ _ _ _ P)|
      exact (rail_scratch_end _ _ _ _ P)|exact (scratch_end _ _ _ _ P)]).
  set (zone := field_zone before m 0 after (out ++ removelast punct)).
  assert (Left : rev zone ++ 19::l =
    rev (removelast punct) ++ (rev out ++ 16 :: rev raw ++ 7 :: past)).
  { unfold zone, field_zone, past. cbn [repeat app]. fold raw.
    repeat (rewrite rev_app_distr || cbn [rev app]). repeat rewrite <- app_assoc. cbn [app]. now rewrite rev_repeat. }
  hop (L (base+13) (rev zone ++ 19 :: l) [last punct 0])
    ltac:(rewrite Left; apply (append_punct _ _ _ _ P); nonempty).
  hop (L (base+13) (19::l) (recopy_tape before m after (out ++ removelast punct) ++ [last punct 0]))
    ltac:(rewrite <- (restore_zone before m after (out ++ removelast punct));
      [apply clean_rewind;
        [discriminate|apply rail_for_field; apply Forall_app; split; [exact O|]
        |exact (return_clean _ _ _ _ P)|exact (return_ten _ _ _ _ P)]|];
      try (apply Forall_app; split; [exact O|]);
      apply a_removelast_ok; exact (valid_punct _ _ _ _ P)).
  replace (recopy_tape before m after (out ++ punct))
    with (recopy_tape before m after (out ++ removelast punct) ++ [last punct 0]).
  - cbn [L C hd tl]. apply aR, (exit_field _ _ _ _ P).
  - unfold recopy_tape. repeat (rewrite <- app_assoc || cbn [app]).
    now rewrite <- (punct_split _ _ _ _ P).
Qed.

Lemma field_loop : forall base punct next before n m after out l
  (P : phase_contract base (length before) punct next),
  layout_ok out ->
  arun (Cursor (base+length before) (19::l) (field_zone before m n after out))
       (Cursor next (19::l) (recopy_tape before (m+n) after (out ++ repeat 6 n ++ punct))).
Proof.
  intros base punct next before n. induction n as [|n IH]; intros m after out l P O.
  - cbn [repeat app]. rewrite Nat.add_0_r. now eapply field_finish.
  - hop (Cursor (base+length before) (19 :: l) (field_zone before (S m) n after (out++[6])))
      ltac:(eapply field_grow; eassumption).
    replace (m+S n) with (S m+n) by lia.
    change (repeat 6 (S n)) with (6 :: repeat 6 n).
    cbn [app].
    replace (out ++ 6 :: repeat 6 n ++ punct) with ((out++[6]) ++ repeat 6 n ++ punct) by (rewrite <- app_assoc; reflexivity).
    apply IH; [exact P|]. apply Forall_app. split; [exact O|].
    repeat constructor.
Qed.

Lemma field_phase : forall base punct next before n after out l,
  phase_contract base (length before) punct next ->
  layout_ok out ->
  arun (Cursor (base+length before) (19::l) (recopy_tape before n after out))
       (Cursor next (19::l) (recopy_tape before n after (out ++ repeat 6 n ++ punct))).
Proof.
  intros. pose proof (field_loop base punct next before n 0 after out l H H0) as Run.
  unfold field_zone in Run. cbn [repeat app Nat.add] in Run.
  repeat (rewrite <- app_assoc in Run || cbn [app] in Run). exact Run.
Qed.

#[local] Ltac check_rule := vm_compute; reflexivity.
#[local] Ltac finite_seek :=
  intros j J; do 6 (destruct j as [|j]; [check_rule|]); lia.
#[local] Ltac finite_symbol :=
  intros a M; cbv [src_alphabet layout_tags layout_rail app In] in M;
  repeat (destruct M as [<-|M]; [check_rule|]); contradiction.
#[local] Ltac emit_proof :=
  intros l N; cbn [removelast List.last rev app];
  lazymatch goal with
  | |- arun (Cursor ?pc ?l []) (L ?ret (?b::?a::?l) [?c]) =>
    hop (Cursor (S pc) (a::l) []) ltac:(apply a_append_R; check_rule);
    hop (Cursor (S (S pc)) (b::a::l) []) ltac:(apply a_append_R; check_rule);
    apply a_append_L; [discriminate|check_rule]
  | |- arun (Cursor ?pc ?l []) (L ?ret (?a::?l) [?b]) =>
    hop (Cursor (S pc) (a::l) []) ltac:(apply a_append_R; check_rule);
    apply a_append_L; [discriminate|check_rule]
  | |- arun (Cursor ?pc ?l []) (L ?ret ?l [?a]) => apply a_append_L; [exact N|check_rule]
  end.
#[local] Ltac verify_phase :=
  constructor;
  lazymatch goal with
  | |- RR _ _ _ _ => check_rule
  | |- LL _ _ _ _ => check_rule
  | |- forall j : nat, j < _ -> _ => finite_seek
  | |- forall a : nat, In a _ -> _ => finite_symbol
  | |- forall l : list nat, l <> [] -> _ => emit_proof
  | |- layout_ok _ => unfold layout_ok, layout_tags; repeat (constructor; [simpl; tauto|]); constructor
  | |- _ = _ => reflexivity
  end.

Lemma phase_0 : phase_contract 0 0 [7] 34. Proof. verify_phase. Qed.
Lemma phase_1 : phase_contract 32 2 [9;8] 65. Proof. verify_phase. Qed.
Lemma phase_2 : phase_contract 64 1 [7] 99. Proof. verify_phase. Qed.
Lemma phase_3 : phase_contract 96 3 [9] 132. Proof. verify_phase. Qed.
Lemma phase_4 : phase_contract 128 4 [7] 165. Proof. verify_phase. Qed.
Lemma phase_5 : phase_contract 160 5 [7] 198. Proof. verify_phase. Qed.
Lemma phase_6 : phase_contract 192 6 [7;14;15] 240. Proof. verify_phase. Qed.

Definition row_raw q a r :=
  tagged_values (q :: a :: encode_graph_rule r).
Definition row_arrange_input q a r := row_raw q a r ++ [16;8].
Definition field_end out n punct := out ++ repeat 6 n ++ punct.

Lemma layout_extend : forall out n punct,
  layout_ok out -> layout_ok punct -> layout_ok (field_end out n punct).
Proof.
  intros out n punct O P. unfold field_end, layout_ok in *.
  apply Forall_app. split; [exact O|]. apply Forall_app. split; [|exact P].
  apply Forall_forall; intros a A; apply repeat_spec in A; subst; now left.
Qed.

Lemma tagged_row_split : forall before n after out,
  recopy_tape before n after out = tagged_values (before ++ n :: after) ++ 16 :: out.
Proof.
  intros. unfold recopy_tape, tagged_values, tagged_nat.
  rewrite flat_map_app. cbn [flat_map]. repeat (rewrite <- app_assoc || cbn [app]).
  reflexivity.
Qed.

Lemma arrange_a_field : forall base punct next before n after out l,
  phase_contract base (length before) punct next ->
  layout_ok out ->
  let source := tagged_values (before ++ n :: after) in
  arun (Cursor (base+length before) (19::l) (source ++ 16 :: out))
       (Cursor next (19::l) (source ++ 16 :: field_end out n punct)).
Proof.
  intros. subst source. unfold field_end.
  rewrite <- !tagged_row_split. now apply field_phase.
Qed.

Definition arranged_row_finish q a r l :=
  Cursor row_exit (19::l) (row_raw q a r ++ 16 :: row_cells q a r ++ [15]).

Theorem native_arrange_row_cursor : forall q a r l,
  arun (Cursor 0 (19::l) (row_arrange_input q a r))
       (arranged_row_finish q a r l).
Proof.
  intros q a [from sym target write dir] l.
  set (d := encode_direction dir).
  set (source := tagged_values [q;a;from;sym;target;write;d]).
  set (initial := [8]).
  set (x1 := field_end initial q [7]).
  set (x2 := field_end x1 from [9;8]).
  set (x3 := field_end x2 a [7]).
  set (x4 := field_end x3 sym [9]).
  set (x5 := field_end x4 target [7]).
  set (x6 := field_end x5 write [7]).
  set (x7 := field_end x6 d [7;14;15]).
  assert (O0 : layout_ok initial) by (unfold initial, layout_ok, layout_tags; constructor; [simpl; tauto|constructor]).
  assert (O1 : layout_ok x1) by (apply layout_extend; [exact O0|exact (valid_punct _ _ _ _ phase_0)]).
  assert (O2 : layout_ok x2) by (apply layout_extend; [exact O1|exact (valid_punct _ _ _ _ phase_1)]).
  assert (O3 : layout_ok x3) by (apply layout_extend; [exact O2|exact (valid_punct _ _ _ _ phase_2)]).
  assert (O4 : layout_ok x4) by (apply layout_extend; [exact O3|exact (valid_punct _ _ _ _ phase_3)]).
  assert (O5 : layout_ok x5) by (apply layout_extend; [exact O4|exact (valid_punct _ _ _ _ phase_4)]).
  assert (O6 : layout_ok x6) by (apply layout_extend; [exact O5|exact (valid_punct _ _ _ _ phase_5)]).
  hop (Cursor 34 (19::l) (source ++ 16 :: x1))
    ltac:(exact (arrange_a_field 0 [7] 34 [] q [a;from;sym;target;write;d] initial l phase_0 O0)).
  hop (Cursor 65 (19::l) (source ++ 16 :: x2))
    ltac:(exact (arrange_a_field 32 [9;8] 65 [q;a] from [sym;target;write;d] x1 l phase_1 O1)).
  hop (Cursor 99 (19::l) (source ++ 16 :: x3))
    ltac:(exact (arrange_a_field 64 [7] 99 [q] a [from;sym;target;write;d] x2 l phase_2 O2)).
  hop (Cursor 132 (19::l) (source ++ 16 :: x4))
    ltac:(exact (arrange_a_field 96 [9] 132 [q;a;from] sym [target;write;d] x3 l phase_3 O3)).
  hop (Cursor 165 (19::l) (source ++ 16 :: x5))
    ltac:(exact (arrange_a_field 128 [7] 165 [q;a;from;sym] target [write;d] x4 l phase_4 O4)).
  hop (Cursor 198 (19::l) (source ++ 16 :: x6))
    ltac:(exact (arrange_a_field 160 [7] 198 [q;a;from;sym;target] write [d] x5 l phase_5 O5)).
  replace (arranged_row_finish q a (GraphRule from sym target write dir) l)
    with (Cursor 240 (19::l) (source ++ 16 :: x7)).
  - exact (arrange_a_field 192 [7;14;15] 240 [q;a;from;sym;target;write] d [] x6 l phase_6 O6).
  - unfold arranged_row_finish, row_cells, row_head, pair_cells, row_payload,
      unary_compare_input, rule_result_fields, row_raw, x7,x6,x5,x4,x3,x2,x1,initial,field_end.
    cbn [rule_state rule_symbol rule_next_state rule_write_symbol rule_direction app].
    fold d. fold source. unfold tagged_values at 2. cbn [flat_map]. unfold tagged_nat.
    repeat (rewrite <- app_assoc || cbn [app]). reflexivity.
Qed.

(* Link the finished row directly to the existing scanner, not to a host
   reconstruction of its input. The old source remains to its left. *)
Definition row_reentry :=
  copy_walk row_exit GoRight src_alphabet ++
  [GraphRule row_exit 16 340 16 GoRight].
Definition row_link_prefix := append_graph_rules native_row_arranger row_reentry.
Definition native_arranged_row_dispatch := append_graph_rules row_link_prefix
  (map (offset_rule 300) (graph_rules native_rule_scanner)).
Definition lr_run := cursor_steps native_arranged_row_dispatch.
Definition lr_read q a := find_rule (graph_rules native_arranged_row_dispatch) q a.

Lemma row_link_controls : controls_below row_link_prefix 300.
Proof.
  assert (H : forallb (fun r => rule_state r <? 300) (graph_rules row_link_prefix) = true)
    by (vm_compute; reflexivity).
  intros r I. apply Nat.ltb_lt. rewrite forallb_forall in H. now apply H.
Qed.

Lemma row_link_scanner_read : forall q a,
  lr_read (300+q) a =
  option_map (offset_rule 300) (scan_read q a).
Proof.
  intros. unfold lr_read, native_arranged_row_dispatch, scan_read.
  cbn [append_graph_rules graph_rules].
  rewrite lookup_rule_concat, (producer_lookup_above row_link_prefix 300) by apply row_link_controls.
  apply offset_lookup.
Qed.

Lemma row_link_scanner_steps : forall c d,
  scan_run c d -> lr_run (offset_cursor 300 c) (offset_cursor 300 d).
Proof.
  intros c d R. induction R as [c|[q l right] e d Step Rest IH]; [constructor|].
  eapply cursor_more; [|exact IH].
  unfold cursor_step, offset_cursor in *. cbn [cur_state cur_left cur_front] in *.
  change (find_rule (graph_rules native_arranged_row_dispatch) (300+q) (hd 0 right))
    with (lr_read (300+q) (hd 0 right)).
  rewrite row_link_scanner_read.
  unfold scan_read. destruct (find_rule (graph_rules native_rule_scanner) q (hd 0 right))
    as [rule|]; [|discriminate].
  injection Step as <-. destruct rule as [s a t b dir]. destruct dir; reflexivity.
Qed.

Lemma row_link_move : forall q a next b l r,
  lr_read q a = Some (GraphRule q a next b GoRight) ->
  lr_run (Cursor q l (a::r)) (Cursor next (b::l) r).
Proof.
  intros. econstructor; [|constructor]. unfold cursor_step.
  cbn [cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_arranged_row_dispatch) q a) with (lr_read q a).
  now rewrite H.
Qed.

Lemma row_link_walk : forall xs l r,
  src_ok xs ->
  lr_run (Cursor row_exit l (xs++r)) (Cursor row_exit (rev xs++l) r).
Proof.
  intros xs l r M. revert l r.
  induction M as [|a xs A W IH]; intros; [constructor|].
  cbn [app rev]. rewrite <- app_assoc. cbn [app].
  eapply cursor_steps_trans.
  - apply row_link_move. apply src_two in A. destruct A as [-> | ->]; vm_compute; reflexivity.
  - apply IH.
Qed.

Definition linked_row_cursor q a r l :=
  offset_cursor 300 (scan_selected q a [r] (16 :: rev (row_raw q a r) ++ 19 :: l) []).

Theorem native_arrange_and_dispatch_cursor : forall q a r l,
  lr_run (Cursor 0 (19::l) (row_arrange_input q a r))
         (linked_row_cursor q a r l).
Proof.
  intros q a r l.
  hop (arranged_row_finish q a r l)
    ltac:(apply append_cursor_steps, append_cursor_steps, native_arrange_row_cursor).
  unfold arranged_row_finish.
  hop (Cursor row_exit (rev (row_raw q a r) ++ 19 :: l) (16 :: row_cells q a r ++ [15]))
    ltac:(apply row_link_walk; apply tagged_values_src_ok).
  hop (Cursor 340 (16 :: rev (row_raw q a r) ++ 19 :: l) (row_cells q a r ++ [15]))
    ltac:(apply row_link_move; vm_compute; reflexivity).
  unfold linked_row_cursor.
  pose proof (row_link_scanner_steps _ _ (native_scan_first_row_cursor [r] q a
    (16 :: rev (row_raw q a r) ++ 19 :: l) [])) as Scan.
  cbn [table_cells flat_map] in Scan. now rewrite app_nil_r in Scan.
Qed.

Definition observe_linked_row (s : snapshot) :=
  observe_scanned_row (Snapshot (snap_state s - 300) (snap_left s) (snap_head s)
                         (snap_right s) (snap_base s)).

Theorem native_arrange_and_dispatch_total : forall q a r,
  exists fuel z,
  native_run native_arranged_row_dispatch
    (native_initial native_arranged_row_dispatch (row_arrange_input q a r)) fuel =
    Some (cursor_snapshot (linked_row_cursor q a r []) z).
Proof.
  intros q a r.
  assert (Trace : lr_run (Cursor 241 [] (0 :: row_arrange_input q a r))
                        (linked_row_cursor q a r [])).
  { hop (Cursor 0 [19] (row_arrange_input q a r))
      ltac:(apply row_link_move; vm_compute; reflexivity).
    apply native_arrange_and_dispatch_cursor. }
  destruct (cursor_steps_native _ _ _ 1%Z Trace eq_refl) as [z [Odd Steps]].
  set (ini := native_initial native_arranged_row_dispatch (row_arrange_input q a r)).
  set (finish := cursor_snapshot (linked_row_cursor q a r []) z) in *.
  assert (Halt : graph_step native_arranged_row_dispatch (encode_config finish) = None).
  { rewrite graph_step_encode_rule_cases by exact Odd.
    assert (HState : snap_state finish = 300+99 \/ snap_state finish = 300+98).
    { unfold finish, linked_row_cursor, scan_selected.
      destruct (first_row q a [r]) as [[[b rr] t]|]; [now left|now right]. }
    change (match lr_read (snap_state finish) (snap_head finish) with
        | Some step => Some (encode_config (rule_result finish step)) | None => None end = None).
    destruct HState as [-> | ->]; rewrite row_link_scanner_read.
    - now rewrite (proj2 (scanner_exit_has_no_rule (snap_head finish))).
    - now rewrite (proj1 (scanner_exit_has_no_rule (snap_head finish))). }
  change (graph_steps native_arranged_row_dispatch (encode_config ini) (encode_config finish)) in Steps.
  destruct (native_run_complete _ _ _ Steps Halt ini eq_refl eq_refl)
    as [fuel [last [Result Equal]]].
  assert (V : valid_tm_config last) by (eapply comparator_run_valid; [|exact Result]; reflexivity).
  exists fuel,z. change (native_run native_arranged_row_dispatch ini fuel = Some finish).
  replace finish with last; [exact Result|apply encode_config_injective; [exact V|exact Odd|now symmetry]].
Qed.

Lemma observe_shifted_row : forall c z,
  observe_linked_row (cursor_snapshot (offset_cursor 300 c) z) =
  observe_scanned_row (cursor_snapshot c z).
Proof.
  intros [q l r] z. unfold observe_linked_row, offset_cursor, cursor_snapshot, tape_front.
  cbn [cur_state cur_left cur_front snap_state snap_left snap_head snap_right snap_base].
  replace (300 + q - 300) with q by lia. reflexivity.
Qed.

Theorem native_arrange_and_dispatch_exact : forall q a r fuel last,
  native_run native_arranged_row_dispatch
    (native_initial native_arranged_row_dispatch (row_arrange_input q a r)) fuel = Some last ->
  observe_linked_row last = Some (option_map rule_result_fields (find_rule [r] q a)).
Proof.
  intros q a r fuel last Run.
  destruct (native_arrange_and_dispatch_total q a r) as [k [z Known]].
  pose proof (native_run_unique _ _ _ _ _ _ Run Known) as ->.
  unfold linked_row_cursor. rewrite observe_shifted_row. apply scan_cursor_observes_selected_fields.
Qed.
