(* Copy a runtime block over the tagged program to scratch at the physical
   right edge. The two carried symbols are finite control states. No source
   contents are supplied to the rule generator. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphFacts GraphRewrite Simulation GraphDecider GraphCompleteness ProgramEncoding BinaryUniversal
  NativeBinaryIO NativeLengthParser NativeUnaryCompare NativeResultLink.
Import ListNotations.
Local Open Scope nat_scope.

Definition src_alphabet := [6;7].
Definition gap_alphabet := [4;5;6;7;9;12;14;15].
Definition src_ok (xs : list nat) := Forall (fun a => In a src_alphabet) xs.
Definition gap_ok (xs : list nat) := Forall (fun a => In a gap_alphabet) xs.
Definition mark_source a := if a =? 6 then 10 else 11.
Definition carry a := if a =? 6 then 1 else 2.

Definition copy_walk q dir alphabet :=
  map (fun a => GraphRule q a q a dir) alphabet.
Definition tagged_block_copier : graph_program := GraphProgram 9
  ([GraphRule 9 0 0 8 GoRight;
    GraphRule 0 6 1 10 GoRight; GraphRule 0 7 2 11 GoRight;
    GraphRule 0 12 6 12 GoLeft;
    GraphRule 0 4 6 4 GoLeft; GraphRule 0 5 6 5 GoLeft;
    GraphRule 1 16 3 16 GoRight; GraphRule 2 16 4 16 GoRight;
    GraphRule 3 0 5 6 GoLeft; GraphRule 4 0 5 7 GoLeft;
    GraphRule 5 8 0 8 GoRight;
    GraphRule 6 10 6 6 GoLeft; GraphRule 6 11 6 7 GoLeft;
    GraphRule 6 8 20 8 GoRight]
  ++ copy_walk 0 GoRight [10;11]
  ++ copy_walk 1 GoRight gap_alphabet ++ copy_walk 2 GoRight gap_alphabet
  ++ copy_walk 3 GoRight src_alphabet ++ copy_walk 4 GoRight src_alphabet
  ++ copy_walk 5 GoLeft ([10;11;16] ++ gap_alphabet)).

Definition cp_run := cursor_steps tagged_block_copier.
Definition cp_read q a := find_rule (graph_rules tagged_block_copier) q a.

Lemma cp_right : forall q a q' b l r,
  cp_read q a = Some (GraphRule q a q' b GoRight) ->
  cp_run (Cursor q l (a::r)) (Cursor q' (b::l) r).
Proof.
  intros. econstructor; [|constructor]. unfold cursor_step.
  cbn [C cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules tagged_block_copier) q a) with (cp_read q a).
  now rewrite H.
Qed.

Lemma cp_left : forall q q' a b l r,
  l <> [] ->
  cp_read q a = Some (GraphRule q a q' b GoLeft) ->
  cp_run (L q (a::l) r) (L q' l (b::r)).
Proof.
  intros q q' a b [|c l] r Nonempty Step; [contradiction|].
  econstructor; [|constructor]. unfold cursor_step, L.
  cbn [C cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules tagged_block_copier) q a) with (cp_read q a).
  now rewrite Step.
Qed.

Lemma cp_write_at_edge : forall q a l,
  l <> [] ->
  cp_read q 0 = Some (GraphRule q 0 5 a GoLeft) ->
  cp_run (Cursor q l []) (L 5 l [a]).
Proof.
  intros q a [|c l] Nonempty Step; [contradiction|].
  econstructor; [|constructor]. unfold cursor_step, L.
  cbn [C cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules tagged_block_copier) q 0) with (cp_read q 0).
  now rewrite Step.
Qed.

Lemma cp_sweep_right : forall q xs ys l r,
  Forall2 (fun a b => cp_read q a = Some (GraphRule q a q b GoRight)) xs ys ->
  cp_run (Cursor q l (xs ++ r)) (Cursor q (rev ys ++ l) r).
Proof.
  intros q xs ys l r H. revert l r.
  induction H as [| a b xs ys S W IH]; intros l r; [constructor|].
  cbn [app rev]. rewrite <- app_assoc. cbn [app].
  eapply cursor_steps_trans; [apply cp_right; exact S|apply IH].
Qed.

Lemma cp_sweep_left : forall q xs ys l r,
  l <> [] ->
  Forall2 (fun a b => cp_read q a = Some (GraphRule q a q b GoLeft)) xs ys ->
  cp_run (L q (xs ++ l) r) (L q l (rev ys ++ r)).
Proof.
  intros q xs ys l r Ne H. revert l r Ne.
  induction H as [|a b xs ys S W IH]; intros l r N; [constructor|].
  cbn [app rev]. rewrite <- app_assoc. cbn [app].
  eapply cursor_steps_trans.
  - apply cp_left; [destruct xs; cbn [app]; congruence|exact S].
  - now apply IH.
Qed.

Lemma cp_keep : forall (P : nat -> Prop) (R : nat -> nat -> Prop) xs,
  Forall P xs -> (forall a, P a -> R a a) -> Forall2 R xs xs.
Proof. intros P R xs H K. induction H; constructor; auto. Qed.

Lemma src_two : forall a, In a src_alphabet -> a = 6 \/ a = 7.
Proof. unfold src_alphabet; simpl; intuition. Qed.
Lemma src_sub_gap : forall xs, src_ok xs -> gap_ok xs.
Proof.
  intros xs H. unfold gap_ok. apply Forall_forall; intros a I.
  pose proof ((proj1 (Forall_forall _ _)) H a I) as V. apply src_two in V.
  destruct V as [-> | ->]; simpl; auto.
Qed.

Lemma src_marks : forall xs,
  src_ok xs -> Forall (fun a => In a [10;11]) (map mark_source xs).
Proof.
  intros xs H. induction H as [|a xs A U IH]; cbn [map]; constructor; [|exact IH].
  apply src_two in A. destruct A as [-> | ->]; simpl; auto.
Qed.

Lemma cp_walk_marked : forall done l r,
  src_ok done ->
  cp_run (Cursor 0 l (map mark_source done ++ r))
         (Cursor 0 (rev (map mark_source done) ++ l) r).
Proof.
  intros done l r H. apply cp_sweep_right. eapply cp_keep; [now apply src_marks|].
  intros a M. cbn [In] in M. destruct M as [<- | [<- | X]]; [reflexivity|reflexivity|contradiction].
Qed.

Lemma cp_walk_gap : forall q xs l r,
  (q = 1 \/ q = 2) -> gap_ok xs ->
  cp_run (Cursor q l (xs ++ r)) (Cursor q (rev xs ++ l) r).
Proof.
  intros q xs l r Q X. apply cp_sweep_right. eapply cp_keep; [exact X|].
  intros a G. destruct Q as [-> | ->];
    cbn [gap_alphabet In] in G; repeat (destruct G as [<-|G]; [reflexivity|]); contradiction.
Qed.

Lemma cp_walk_dst : forall q xs l,
  (q = 3 \/ q = 4) -> src_ok xs ->
  cp_run (Cursor q l xs) (Cursor q (rev xs ++ l) []).
Proof.
  intros q xs l Q X.
  replace (Cursor q l xs) with (Cursor q l (xs ++ [])) by now rewrite app_nil_r.
  apply cp_sweep_right. eapply cp_keep; [exact X|].
  intros a A. apply src_two in A. destruct A as [-> | ->]; destruct Q as [-> | ->]; reflexivity.
Qed.

Lemma cp_walk_back : forall xs l r,
  l <> [] -> Forall (fun a => In a ([10;11;16] ++ gap_alphabet)) xs ->
  cp_run (L 5 (rev xs ++ l) r) (L 5 l (xs ++ r)).
Proof.
  intros xs l r Ne X.
  rewrite <- (rev_involutive xs) at 2.
  apply cp_sweep_left; [exact Ne|].
  apply Forall_rev in X. eapply cp_keep; [exact X|].
  intros a G. cbn [app gap_alphabet In] in G.
  repeat (destruct G as [<-|G]; [reflexivity|]); contradiction.
Qed.

Lemma cp_restore_back : forall xs l r,
  l <> [] -> src_ok xs ->
  cp_run (L 6 (rev (map mark_source xs) ++ l) r) (L 6 l (xs ++ r)).
Proof.
  intros xs l r Ne X.
  rewrite <- (rev_involutive xs) at 2.
  apply cp_sweep_left; [exact Ne|].
  rewrite <- map_rev. unfold src_ok in X. apply Forall_rev in X.
  induction X as [|a ts A U IH]; cbn [map]; constructor; [|exact IH].
  apply src_two in A. destruct A as [-> | ->]; reflexivity.
Qed.

Lemma src_snoc : forall xs a, src_ok xs -> In a src_alphabet -> src_ok (xs ++ [a]).
Proof. intros. apply Forall_app. split; [assumption|now constructor]. Qed.

Lemma cp_no_empty : forall (xs : list nat) a ls, xs ++ a::ls <> [].
Proof. destruct xs; discriminate. Qed.

Definition copy_work sep done remaining gap out :=
  map mark_source done ++ remaining ++ sep :: gap ++ 16 :: out.
Definition copy_payload sep xs gap out := xs ++ sep :: gap ++ 16 :: out.
Definition copy_boundary sep := sep = 4 \/ sep = 5 \/ sep = 12.

Lemma copy_boundary_in_gap : forall sep, copy_boundary sep -> In sep gap_alphabet.
Proof. intros sep [-> | [-> | ->]]; simpl; tauto. Qed.

#[local] Ltac cp_hop mid tactic := eapply cursor_steps_trans with (b:=mid); [tactic|].
#[local] Ltac cp_right_step := cbn [L C hd tl]; apply cp_right; reflexivity.
#[local] Ltac cp_ne := solve [discriminate|apply cp_no_empty].

Lemma cp_one : forall sep done a remaining gap out l,
  copy_boundary sep -> src_ok done -> In a src_alphabet -> src_ok remaining ->
  gap_ok gap -> src_ok out ->
  cp_run (Cursor 0 (8::l) (copy_work sep done (a::remaining) gap out))
         (Cursor 0 (8::l) (copy_work sep (done++[a]) remaining gap (out++[a]))).
Proof.
  intros sep done a remaining gap out l Boundary D A R G O.
  assert (A' := src_two _ A).
  set (past := map mark_source done).
  set (mid := remaining ++ sep :: gap).
  set (zone := past ++ mark_source a :: mid ++ 16 :: out).
  assert (Mid : gap_ok mid).
  { unfold mid, gap_ok. apply Forall_app. split; [now apply src_sub_gap|].
    constructor; [now apply copy_boundary_in_gap|exact G]. }
  assert (Zone : Forall (fun b => In b ([10;11;16] ++ gap_alphabet)) zone).
  { unfold zone. apply Forall_app. split.
    - eapply Forall_impl; [|exact (src_marks _ D)].
      intros b B. apply in_or_app. left. simpl in B |- *. intuition.
    - constructor.
      + destruct A' as [-> | ->]; simpl; tauto.
      + apply Forall_app. split.
        * eapply Forall_impl; [|exact Mid]. intros b B. apply in_or_app. now right.
        * constructor; [simpl; auto|].
          eapply Forall_impl; [|exact (src_sub_gap _ O)].
          intros b B. apply in_or_app. now right. }
  assert (Front : copy_work sep done (a::remaining) gap out =
                  past ++ a :: (mid ++ 16 :: out)).
  { unfold copy_work, past, mid. cbn [app]. now rewrite <- app_assoc. }
  rewrite Front.
  cp_hop (Cursor 0 (rev past ++ 8 :: l) (a :: (mid ++ 16 :: out)))
    ltac:(apply cp_walk_marked; exact D).
  cp_hop (Cursor (carry a) (mark_source a :: rev past ++ 8 :: l) (mid ++ 16 :: out))
    ltac:(destruct A' as [-> | ->]; apply cp_right; reflexivity).
  cp_hop (Cursor (carry a) (rev mid ++ mark_source a :: rev past ++ 8 :: l) (16 :: out))
    ltac:(apply cp_walk_gap; [destruct A' as [-> | ->]; simpl; tauto|exact Mid]).
  cp_hop (Cursor (carry a + 2) (16 :: rev mid ++ mark_source a :: rev past ++ 8 :: l) out)
    ltac:(destruct A' as [-> | ->]; apply cp_right; reflexivity).
  cp_hop (Cursor (carry a + 2) (rev out ++ 16 :: rev mid ++ mark_source a :: rev past ++ 8 :: l) [])
    ltac:(apply cp_walk_dst; [destruct A' as [-> | ->]; simpl; tauto|exact O]).
  assert (Left : rev zone ++ 8 :: l =
    rev out ++ 16 :: rev mid ++ mark_source a :: rev past ++ 8 :: l).
  { unfold zone. repeat (rewrite rev_app_distr || cbn [rev app]).
    now repeat rewrite <- app_assoc. }
  rewrite <- Left.
  cp_hop (L 5 (rev zone ++ 8 :: l) [a])
    ltac:(apply cp_write_at_edge; [cp_ne|destruct A' as [-> | ->]; reflexivity]).
  cp_hop (L 5 (8 :: l) (zone ++ [a]))
    ltac:(apply cp_walk_back; [cp_ne|exact Zone]).
  replace (copy_work sep (done++[a]) remaining gap (out++[a])) with (zone ++ [a]).
  - cp_right_step.
  - unfold zone, copy_work, past, mid. rewrite map_app.
    repeat (rewrite <- app_assoc || cbn [map app]). reflexivity.
Qed.

Lemma cp_done : forall sep done gap out l,
  copy_boundary sep -> src_ok done ->
  cp_run (Cursor 0 (8::l) (copy_work sep done [] gap out))
    (Cursor 20 (8::l) (copy_payload sep done gap out)).
Proof.
  intros sep done gap out l Boundary D.
  cp_hop (Cursor 0 (rev (map mark_source done) ++ 8 :: l) (sep :: gap ++ 16 :: out))
    ltac:(apply cp_walk_marked; exact D).
  cp_hop (L 6 (rev (map mark_source done) ++ 8 :: l) (sep :: gap ++ 16 :: out))
    ltac:(destruct Boundary as [-> | [-> | ->]]; (apply cp_left; [cp_ne|reflexivity])).
  cp_hop (L 6 (8 :: l) (done ++ sep :: gap ++ 16 :: out))
    ltac:(apply cp_restore_back; [cp_ne|exact D]).
  cp_right_step.
Qed.

Lemma cp_loop : forall sep remaining done gap out l,
  copy_boundary sep -> src_ok remaining -> src_ok done -> gap_ok gap -> src_ok out ->
  cp_run (Cursor 0 (8::l) (copy_work sep done remaining gap out))
    (Cursor 20 (8::l) (copy_payload sep (done++remaining) gap (out++remaining))).
Proof.
  intros sep remaining done gap out l Boundary R. revert done out.
  induction R as [|a remaining A R IH]; intros done out D G O.
  - rewrite !app_nil_r. now apply cp_done.
  - cp_hop (Cursor 0 (8 :: l) (copy_work sep (done++[a]) remaining gap (out++[a])))
      ltac:(apply cp_one; assumption).
    replace (done ++ a :: remaining) with ((done ++ [a]) ++ remaining) by
      (rewrite <- app_assoc; reflexivity).
    replace (out ++ a :: remaining) with ((out ++ [a]) ++ remaining) by
      (rewrite <- app_assoc; reflexivity).
    apply IH; try assumption; now apply src_snoc.
Qed.

Theorem native_copy_block_cursor : forall sep xs gap out l,
  copy_boundary sep -> src_ok xs -> gap_ok gap -> src_ok out ->
  cp_run (Cursor 0 (8::l) (copy_payload sep xs gap out))
         (Cursor 20 (8::l) (copy_payload sep xs gap (out++xs))).
Proof. intros. exact (cp_loop sep xs [] gap out l H H0 (Forall_nil _) H1 H2). Qed.

(* Bridge from the *original* query. The native parser already knows its exact
   right boundary. For an unpadded canonical query, the cell there is blank.
   Anchor the first payload and copy it to private space past the second frame. *)
Definition copy_prepare :=
  [GraphRule 28 0 31 16 GoLeft;
   GraphRule 31 4 32 4 GoLeft;
   GraphRule 32 4 50 8 GoRight]
  ++ copy_walk 31 GoLeft src_alphabet
  ++ copy_walk 32 GoLeft [5;6;7].
Definition query_copy_prefix := append_graph_rules native_length_parser copy_prepare.
Definition native_query_program_copy := append_graph_rules query_copy_prefix
  (map (offset_rule 50) (graph_rules tagged_block_copier)).
Definition qc_run := cursor_steps native_query_program_copy.
Definition qc_read q a := find_rule (graph_rules native_query_program_copy) q a.

Lemma qc_lift_parser : forall c d,
  cursor_steps native_length_parser c d -> qc_run c d.
Proof. intros. now apply append_cursor_steps, append_cursor_steps. Qed.

Lemma qc_lift_copy : forall c d,
  cp_run c d -> qc_run (offset_cursor 50 c) (offset_cursor 50 d).
Proof.
  intros c d Trace.
  assert (Bound : controls_below query_copy_prefix 50).
  { intros r I. cbn [query_copy_prefix append_graph_rules native_length_parser
      graph_rules local_rules copy_prepare copy_walk src_alphabet map app In] in I.
    repeat (destruct I as [<-|I]; [unfold shift_rule, phase_state; cbn; lia|]); contradiction. }
  induction Trace as [c|[q l right] d e Step Rest IH]; [constructor|].
  eapply cursor_more; [|exact IH].
  unfold cursor_step, offset_cursor in *. cbn [cur_state cur_left cur_front] in *.
  unfold native_query_program_copy. cbn [append_graph_rules graph_rules].
  rewrite lookup_rule_concat, (producer_lookup_above query_copy_prefix 50) by exact Bound.
  rewrite offset_lookup.
  destruct (find_rule (graph_rules tagged_block_copier) q (hd 0 right)) as [r|];
    [|discriminate].
  injection Step as <-. destruct r as [s a t b dir]. destruct dir; reflexivity.
Qed.

Lemma qc_left : forall q q' a b l r,
  l <> [] ->
  qc_read q a = Some (GraphRule q a q' b GoLeft) ->
  qc_run (L q (a::l) r) (L q' l (b::r)).
Proof.
  intros q q' a b [|c l] r Nonempty Step; [contradiction|].
  econstructor; [|constructor]. unfold cursor_step, L.
  cbn [C cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_query_program_copy) q a) with (qc_read q a).
  now rewrite Step.
Qed.

Lemma qc_left_walk : forall q xs l r,
  l <> [] ->
  Forall (fun a => qc_read q a = Some (GraphRule q a q a GoLeft)) xs ->
  qc_run (L q (rev xs ++ l) r) (L q l (xs ++ r)).
Proof.
  intros q xs l r N H. revert l r N.
  induction H as [|a xs S Walk IH]; intros l r N; [constructor|].
  cbn [rev]. rewrite <- app_assoc. cbn [app].
  eapply cursor_steps_trans with (b:=L q (a :: l) (xs ++ r)).
  - apply IH. discriminate.
  - now apply qc_left.
Qed.

Lemma qc_right : forall q q' a b l r,
  qc_read q a = Some (GraphRule q a q' b GoRight) ->
  qc_run (Cursor q l (a::r)) (Cursor q' (b::l) r).
Proof.
  intros. econstructor; [|constructor]. unfold cursor_step.
  cbn [cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_query_program_copy) q a) with (qc_read q a).
  now rewrite H.
Qed.

Lemma qc_put_end : forall l, l <> [] ->
  qc_run (Cursor 28 l []) (L 31 l [16]).
Proof.
  intros [|a l] N; [contradiction|].
  econstructor; [reflexivity|constructor].
Qed.

Lemma tagged_values_src_ok : forall values, src_ok (tagged_values values).
Proof.
  intro values. unfold src_ok.
  pose proof (tagged_payload_marked values) as M. unfold marked in M.
  eapply Forall_impl; [|exact M]. intros a [-> | ->]; simpl; auto.
Qed.

Lemma tagged_frame_gap_ok : forall values, gap_ok (tagged_frame values).
Proof.
  intros. unfold tagged_frame, gap_ok. apply Forall_app. split.
  - apply Forall_forall. intros a A. apply repeat_spec in A. subst. simpl; tauto.
  - constructor; [simpl; tauto|now apply src_sub_gap, tagged_values_src_ok].
Qed.

Lemma tagged_frame_split_for_copy : forall values,
  exists sep gap, copy_boundary sep /\ gap_ok gap /\ tagged_frame values = sep::gap.
Proof.
  intros [|a xs].
  - exists 4, []. split; [now left|]. split; [constructor|reflexivity].
  - exists 5, (repeat 5 (length xs) ++ 4 :: tagged_values (a::xs)).
    split; [now right; left|]. split; [|reflexivity].
    unfold gap_ok. apply Forall_app. split.
    + apply Forall_forall. intros b B. apply repeat_spec in B. subst. simpl; tauto.
    + constructor; [simpl; tauto|now apply src_sub_gap, tagged_values_src_ok].
Qed.

Definition query_program_bytes p := tagged_values (encode_program p).
Definition query_program_anchor p := rev (repeat 5 (length (encode_program p))) ++ [2].
Definition query_program_copy_finish p x :=
  Cursor 70 (8 :: query_program_anchor p)
    (query_program_bytes p ++ tagged_frame x ++ 16 :: query_program_bytes p).

Theorem native_copy_query_program_cursor : forall p x,
  qc_run (Cursor 0 [] (0 :: encode_binary_input p x))
         (query_program_copy_finish p x).
Proof.
  intros p x.
  set (S := query_program_bytes p).
  set (L0 := query_program_anchor p).
  set (X := tagged_values x).
  set (H := repeat 5 (length x)).
  set (back := rev X ++ 4 :: rev (S ++ H) ++ 4 :: L0).
  assert (Parsed : rev (tagged_frame x) ++ rev (tagged_frame (encode_program p)) ++ [2] = back).
  { unfold back, H, X, S, L0, query_program_bytes, query_program_anchor, tagged_frame.
    repeat (rewrite rev_app_distr || cbn [rev app]).
    now repeat rewrite <- app_assoc. }
  cp_hop (Cursor 28 back []) ltac:(
    rewrite <- Parsed; apply qc_lift_parser; pose proof (native_length_parser_cursor p x []) as Run; now rewrite app_nil_r in Run).
  cp_hop (L 31 back [16]) ltac:(apply qc_put_end; unfold back; cp_ne).
  cp_hop (L 31 (4 :: rev (S ++ H) ++ 4 :: L0) (X ++ [16])) ltac:(
    apply qc_left_walk; [discriminate|];
    pose proof (tagged_values_src_ok x) as Bits;
    eapply Forall_impl; [|exact Bits]; intros a A;
    apply src_two in A; destruct A as [-> | ->]; reflexivity).
  cp_hop (L 32 (rev (S ++ H) ++ 4 :: L0) (4 :: X ++ [16]))
    ltac:(apply qc_left; [cp_ne|reflexivity]).
  cp_hop (L 32 (4 :: L0) (S ++ H ++ 4 :: X ++ [16])) ltac:(
    rewrite app_assoc; apply qc_left_walk; [discriminate|]; apply Forall_app; split;
    [pose proof (tagged_values_src_ok (encode_program p)) as Bits;
     eapply Forall_impl; [|exact Bits]; intros a A;
     apply src_two in A; destruct A as [-> | ->]; reflexivity
    |unfold H; apply Forall_forall; intros a A; apply repeat_spec in A; subst; reflexivity]).
  cp_hop (Cursor 50 (8 :: L0) (S ++ tagged_frame x ++ [16]))
    ltac:(cbn [L C hd tl]; unfold tagged_frame; fold H X; repeat (rewrite <- app_assoc || cbn [app]); apply qc_right; reflexivity).
  destruct (tagged_frame_split_for_copy x) as [sep [gap [B [G Tape]]]].
  unfold query_program_copy_finish. fold S L0. rewrite Tape.
  pose proof (qc_lift_copy _ _
    (native_copy_block_cursor sep S gap [] L0 B (tagged_values_src_ok _) G (Forall_nil _))) as Run.
  exact Run.
Qed.

Definition copied_query_tape p x :=
  2 :: repeat 5 (length (encode_program p)) ++
  8 :: query_program_bytes p ++ tagged_frame x ++ 16 :: query_program_bytes p.

Theorem native_copy_query_program_exact : forall p x,
  graph_computes native_query_program_copy (encode_binary_input p x) (copied_query_tape p x).
Proof.
  intros p x.
  destruct (cursor_steps_native _ _ _ 1%Z (native_copy_query_program_cursor p x) eq_refl)
    as [z [Odd Steps]].
  set (finish := cursor_snapshot (query_program_copy_finish p x) z) in *.
  exists (encode_config finish). split; [exact Steps|]. split.
  - rewrite graph_step_encode_rule_cases by exact Odd.
    change (match qc_read 70 (snap_head finish) with
      | Some r => Some (encode_config (rule_result finish r))
      | None => None end = None).
    reflexivity.
  - rewrite decode_output_encode by exact Odd.
    unfold finish, query_program_copy_finish, cursor_snapshot, tape_front,
      tape_output, query_program_anchor, copied_query_tape.
    cbn [cur_state cur_left cur_front snap_left snap_head snap_right].
    cbn [rev]. rewrite rev_app_distr, rev_involutive. cbn [rev app].
    repeat rewrite <- app_assoc. cbn [app].
    set (rest := query_program_bytes p ++ tagged_frame x ++ 16 :: query_program_bytes p).
    replace (hd 0 rest :: tl rest) with rest; [reflexivity|].
    subst rest. destruct (query_program_bytes p); [|reflexivity].
    destruct (tagged_frame_split_for_copy x) as [sep [gap [_ [_ E]]]].
    cbn [app]. rewrite E. reflexivity.
Qed.

Corollary native_copy_query_program_unique : forall p x y,
  graph_computes native_query_program_copy (encode_binary_input p x) y ->
  y = copied_query_tape p x.
Proof.
  intros. eapply native_graph_output_unique; [exact H|apply native_copy_query_program_exact].
Qed.
