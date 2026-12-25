(* A fixed reader for the first row of a private lookup frame: the two
   dynamic keys followed by the original, contiguous five-field rule rows.
   It makes the arranger's scratch input at the physical right edge, never
   copying or consuming the remaining rows into the scratch row. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphFacts GraphRewrite GraphDecider
  Simulation TMCode ProgramEncoding TaggedRuleDispatch NativeBinaryIO NativeLengthParser NativeUnaryCompare
  NativeTaggedCopy NativeRuleScan NativeRowArrange NativeResultLink.
Import ListNotations.
Local Open Scope nat_scope.

Definition feed_preparation :=
  GraphRule 39 0 37 8 GoRight ::
  GraphRule 35 15 70 15 GoRight ::
  GraphRule 31 7 38 12 GoLeft ::
  GraphRule 38 8 0 8 GoRight ::
  (flat_map (fun k =>
    [GraphRule (31+S k) 6 (31+S k) 6 GoRight;
     GraphRule (31+S k) 7 (31+k) 7 GoRight]) (seq 0 6))
  ++ [GraphRule 31 6 31 6 GoRight]
  ++ copy_walk 38 GoLeft src_alphabet.

Definition feed_finish_rules :=
  [GraphRule 20 12 21 7 GoRight; GraphRule 21 16 22 16 GoRight;
   GraphRule 22 0 23 7 GoRight; GraphRule 23 0 24 16 GoRight;
   GraphRule 24 0 25 8 GoLeft; GraphRule 25 16 26 16 GoLeft;
   GraphRule 26 16 71 19 GoRight]
  ++ copy_walk 20 GoRight src_alphabet
  ++ copy_walk 21 GoRight (15::src_alphabet)
  ++ copy_walk 22 GoRight src_alphabet
  ++ copy_walk 26 GoLeft src_alphabet.

Definition native_rule_feeder := GraphProgram 39
  (graph_rules tagged_block_copier ++ feed_preparation ++ feed_finish_rules).
Definition frun := cursor_steps native_rule_feeder.
Definition fread q a := find_rule (graph_rules native_rule_feeder) q a.
Definition fR q a n b := fread q a = Some (GraphRule q a n b GoRight).
Definition fL q a n b := fread q a = Some (GraphRule q a n b GoLeft).

Lemma f_lift_copy : forall c d, cp_run c d -> frun c d.
Proof.
  intros c d R. induction R as [c|c d e Step Rest IH]; [constructor|].
  eapply cursor_more; [|exact IH].
  unfold cursor_step in *. cbn [native_rule_feeder graph_rules].
  rewrite lookup_rule_concat.
  destruct (find_rule (graph_rules tagged_block_copier) (cur_state c) (hd 0 (cur_front c)));
    [exact Step|discriminate].
Qed.

Lemma fr_step : forall q a n b l r, fR q a n b ->
  frun (Cursor q l (a::r)) (Cursor n (b::l) r).
Proof.
  intros. econstructor; [|constructor]. unfold cursor_step.
  cbn [cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_rule_feeder) q a) with (fread q a).
  now rewrite H.
Qed.
Lemma fl_step : forall q a n b l r, l <> [] -> fL q a n b ->
  frun (L q (a::l) r) (L n l (b::r)).
Proof.
  intros q a n b [|c l] r N H; [contradiction|].
  econstructor; [|constructor]. unfold cursor_step, L.
  cbn [C cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_rule_feeder) q a) with (fread q a).
  now rewrite H.
Qed.
Lemma f_edge_R : forall q n b l, fR q 0 n b ->
  frun (Cursor q l []) (Cursor n (b::l) []).
Proof.
  intros. econstructor; [|constructor]. unfold cursor_step.
  cbn [cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_rule_feeder) q 0) with (fread q 0).
  now rewrite H.
Qed.
Lemma f_edge_L : forall q n b l, l <> [] -> fL q 0 n b ->
  frun (Cursor q l []) (L n l [b]).
Proof.
  intros q n b [|c l] N H; [contradiction|].
  econstructor; [|constructor]. unfold cursor_step, L.
  cbn [C cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_rule_feeder) q 0) with (fread q 0).
  now rewrite H.
Qed.

Lemma fr_walk : forall q xs l r,
  Forall (fun a => fR q a q a) xs ->
  frun (Cursor q l (xs++r)) (Cursor q (rev xs++l) r).
Proof.
  intros q xs l r H. revert l r.
  induction H as [|a xs M R IH]; intros l r; [constructor|].
  cbn [rev app]. rewrite <- app_assoc. cbn [app].
  eapply cursor_steps_trans; [apply fr_step; exact M|apply IH].
Qed.

Lemma fl_walk : forall q xs l r,
  l <> [] -> Forall (fun a => fL q a q a) xs ->
  frun (L q (rev xs++l) r) (L q l (xs++r)).
Proof.
  intros q xs l r N H. revert l r N.
  induction H as [|a xs M R IH]; intros l r N; [constructor|].
  cbn [rev]. rewrite <- app_assoc. cbn [app].
  eapply cursor_steps_trans with (b:=L q (a::l) (xs++r)).
  - apply IH. discriminate.
  - now apply fl_step.
Qed.

#[local] Ltac f_hop mid tac := eapply cursor_steps_trans with (b:=mid); [tac|].
#[local] Ltac f_check := vm_compute; reflexivity.
#[local] Ltac f_N := solve [discriminate|apply cp_no_empty].
#[local] Ltac f_right := cbn [L C hd tl]; apply fr_step; f_check.
#[local] Ltac f_left := apply fl_step; [f_N|f_check].

Lemma seek_boundary6 : forall k, k <= 6 -> fR (31+k) 6 (31+k) 6.
Proof. intros k K. do 7 (destruct k as [|k]; [f_check|]). lia. Qed.
Lemma seek_boundary7 : forall k, k < 6 -> fR (31+S k) 7 (31+k) 7.
Proof. intros k K. do 6 (destruct k as [|k]; [f_check|]). lia. Qed.
Lemma tag_sixes : forall n, src_ok (repeat 6 n).
Proof. intros. apply Forall_forall. intros a A. apply repeat_spec in A. subst. now left. Qed.

Lemma walk_full_fields : forall values remaining l tail,
  length values + remaining <= 6 ->
  frun (Cursor (31+(length values+remaining)) l (tagged_values values ++ tail))
    (Cursor (31+remaining) (rev (tagged_values values) ++ l) tail).
Proof.
  induction values as [|n vs IH]; intros remaining l tail Limit; [constructor|].
  set (k := length vs + remaining).
  change (S k <= 6) in Limit.
  change (frun (Cursor (31+S k) l ((tagged_nat n ++ tagged_values vs) ++ tail))
               (Cursor (31+remaining) (rev (tagged_nat n ++ tagged_values vs) ++ l) tail)).
  unfold tagged_nat. repeat rewrite <- app_assoc. cbn [app].
  f_hop (Cursor (31+S k) (rev (repeat 6 n) ++ l) (7 :: tagged_values vs ++ tail))
    ltac:(apply fr_walk; apply Forall_forall; intros a A; apply repeat_spec in A; subst;
      now apply seek_boundary6).
  f_hop (Cursor (31+k) (7 :: rev (repeat 6 n) ++ l) (tagged_values vs ++ tail))
    ltac:(apply fr_step, seek_boundary7; lia).
  repeat (rewrite rev_app_distr || cbn [rev app]).
  repeat rewrite <- app_assoc. apply IH. lia.
Qed.

Definition feed_input q a rules :=
  tagged_values (q :: a :: flat_map encode_graph_rule rules) ++ [15;16].
Definition first_six q a r :=
  [q;a;rule_state r;rule_symbol r;rule_next_state r;rule_write_symbol r].
Definition row_stem q a r :=
  tagged_values (first_six q a r) ++ repeat 6 (encode_direction (rule_direction r)).
Definition feed_tail rules := tagged_values (flat_map encode_graph_rule rules) ++ [15].

Lemma feed_stem : forall q a r, row_raw q a r = row_stem q a r ++ [7].
Proof.
  intros q a [u b v w dir]. unfold row_raw, row_stem, first_six, encode_graph_rule.
  change (tagged_values ([q;a;u;b;v;w] ++ [encode_direction dir]) =
    (tagged_values [q;a;u;b;v;w] ++ repeat 6 (encode_direction dir)) ++ [7]).
  rewrite tagged_values_app. unfold tagged_values at 2. cbn [flat_map].
  rewrite app_nil_r. unfold tagged_nat. now rewrite <- app_assoc.
Qed.

Lemma feed_input_split : forall q a r rules,
  feed_input q a (r::rules) = row_stem q a r ++ 7 :: feed_tail rules ++ [16].
Proof.
  intros. unfold feed_input, feed_tail.
  change (tagged_values ((q :: a :: encode_graph_rule r) ++ flat_map encode_graph_rule rules)
    ++ [15;16] = row_stem q a r ++ 7 ::
      (tagged_values (flat_map encode_graph_rule rules) ++ [15]) ++ [16]).
  rewrite tagged_values_app. fold (row_raw q a r).
  rewrite feed_stem. repeat (rewrite <- app_assoc || cbn [app]). reflexivity.
Qed.

Lemma stem_src_ok : forall q a r, src_ok (row_stem q a r).
Proof.
  intros. unfold row_stem. apply Forall_app. split; [apply tagged_values_src_ok|apply tag_sixes].
Qed.
Lemma table_tail_ok : forall rules, gap_ok (feed_tail rules).
Proof.
  intros. unfold feed_tail. apply Forall_app. split.
  - apply src_sub_gap, tagged_values_src_ok.
  - constructor; [unfold gap_alphabet; simpl; tauto|constructor].
Qed.

Lemma feeder_walk_source : forall q xs l r,
  (q = 20 \/ q = 22) -> src_ok xs ->
  frun (Cursor q l (xs++r)) (Cursor q (rev xs++l) r).
Proof.
  intros q xs l r Q X. apply fr_walk. eapply Forall_impl; [|exact X].
  intros a A. apply src_two in A.
  destruct A as [-> | ->]; destruct Q as [-> | ->]; f_check.
Qed.

Lemma feeder_walk_table : forall rules l r,
  frun (Cursor 21 l (feed_tail rules ++ r))
       (Cursor 21 (rev (feed_tail rules) ++ l) r).
Proof.
  intros. apply fr_walk. eapply Forall_app. split.
  - eapply Forall_impl; [|apply tagged_values_src_ok].
    intros a A. apply src_two in A. destruct A as [-> | ->]; f_check.
  - constructor; [f_check|constructor].
Qed.

Lemma feeder_walk_left : forall q xs l r,
  (q = 26 \/ q = 38) -> l <> [] -> src_ok xs ->
  frun (L q (rev xs++l) r) (L q l (xs++r)).
Proof.
  intros q xs l r Q N X. apply fl_walk; [exact N|].
  eapply Forall_impl; [|exact X]. intros a A. apply src_two in A.
  destruct A as [-> | ->]; destruct Q as [-> | ->]; f_check.
Qed.

Definition feed_done q a r rules l :=
  Cursor 71 (19 :: rev (row_stem q a r ++ 7 :: feed_tail rules) ++ 8 :: l)
    (row_arrange_input q a r).

Theorem native_feed_first_row_cursor : forall q a r rules l,
  frun (Cursor 37 (8::l) (feed_input q a (r::rules))) (feed_done q a r rules l).
Proof.
  intros q a r rules l. rewrite feed_input_split.
  set (p := row_stem q a r). set (t := feed_tail rules).
  set (f := first_six q a r).
  set (d := repeat 6 (encode_direction (rule_direction r))).
  set (rest := 7 :: t ++ [16]).
  assert (X := stem_src_ok q a r).
  assert (G := table_tail_ok rules).
  f_hop (Cursor 31 (rev (tagged_values f) ++ 8 :: l) (d ++ rest))
    ltac:(unfold p,row_stem; fold f d; rewrite <- app_assoc; apply (walk_full_fields f 0); reflexivity || (unfold f; simpl; lia)).
  f_hop (Cursor 31 (rev d ++ rev (tagged_values f) ++ 8 :: l) rest)
    ltac:(apply fr_walk; apply Forall_forall; intros b I; apply repeat_spec in I; subst; f_check).
  assert (Left : rev p ++ 8::l = rev d ++ rev (tagged_values f) ++ 8 :: l)
    by (unfold p, row_stem; fold f d; rewrite rev_app_distr, <- app_assoc; reflexivity).
  rewrite <- Left. unfold rest.
  f_hop (L 38 (rev p ++ 8::l) (12 :: t ++ [16])) f_left.
  f_hop (L 38 (8::l) (p ++ 12 :: t ++ [16]))
    ltac:(apply feeder_walk_left; [now right|discriminate|exact X]).
  f_hop (Cursor 0 (8::l) (copy_payload 12 p t []))
    ltac:(apply fr_step; f_check).
  f_hop (Cursor 20 (8::l) (copy_payload 12 p t p))
    ltac:(apply f_lift_copy; exact (native_copy_block_cursor 12 p t [] l
      (or_intror (or_intror eq_refl)) X G (Forall_nil _))).
  unfold copy_payload.
  f_hop (Cursor 20 (rev p ++ 8::l) (12 :: t ++ 16 :: p))
    ltac:(apply feeder_walk_source; [now left|exact X]).
  f_hop (Cursor 21 (7 :: rev p ++ 8::l) (t ++ 16 :: p)) f_right.
  f_hop (Cursor 21 (rev t ++ 7 :: rev p ++ 8::l) (16 :: p))
    ltac:(apply feeder_walk_table).
  f_hop (Cursor 22 (16 :: rev t ++ 7 :: rev p ++ 8 :: l) p) f_right.
  set (older := rev t ++ 7 :: rev p ++ 8 :: l).
  f_hop (Cursor 22 (rev p ++ 16 :: older) [])
    ltac:(pose proof (feeder_walk_source 22 p (16::older) [] (or_intror eq_refl) X) as Walk;
          now rewrite app_nil_r in Walk).
  f_hop (Cursor 23 (7 :: rev p ++ 16 :: older) []) ltac:(apply f_edge_R; f_check).
  f_hop (Cursor 24 (16 :: 7 :: rev p ++ 16 :: older) []) ltac:(apply f_edge_R; f_check).
  f_hop (L 25 (16 :: 7 :: rev p ++ 16 :: older) [8])
    ltac:(apply f_edge_L; [discriminate|f_check]).
  f_hop (L 26 (7 :: rev p ++ 16 :: older) [16;8]) f_left.
  f_hop (L 26 (16 :: older) ((p++[7]) ++ [16;8]))
    ltac:(assert (M : src_ok (p++[7])) by
      (apply Forall_app; split; [exact X|constructor; [simpl; tauto|constructor]]);
      pose proof (feeder_walk_left 26 _ (16::older) [16;8]
        (or_introl eq_refl) ltac:(discriminate) M) as Walk;
      now rewrite rev_app_distr in Walk).
  unfold feed_done. rewrite rev_app_distr. cbn [rev app].
  rewrite <- app_assoc. fold p t. fold older. unfold row_arrange_input. rewrite feed_stem. repeat (rewrite <- app_assoc || cbn [app]).
  f_right.
Qed.

Theorem native_feed_empty_cursor : forall q a l,
  frun (Cursor 37 (8::l) (feed_input q a []))
       (Cursor 70 (15 :: rev (tagged_values [q;a]) ++ 8 :: l) [16]).
Proof.
  intros. unfold feed_input.
  f_hop (Cursor 35 (rev (tagged_values [q;a]) ++ 8::l) [15;16])
    ltac:(apply (walk_full_fields [q;a] 4); cbn; lia).
  f_right.
Qed.

Definition feed_link_prefix := append_graph_rules native_rule_feeder
  [GraphRule 71 6 72 6 GoLeft; GraphRule 71 7 72 7 GoLeft;
   GraphRule 72 19 1000 19 GoRight].
Definition native_feed_and_dispatch := append_graph_rules feed_link_prefix
  (map (offset_rule 1000) (graph_rules native_arranged_row_dispatch)).
Definition flrun := cursor_steps native_feed_and_dispatch.
Definition flread q a := find_rule (graph_rules native_feed_and_dispatch) q a.

Lemma feed_controls : controls_below feed_link_prefix 1000.
Proof.
  assert (H : forallb (fun r => rule_state r <? 1000) (graph_rules feed_link_prefix) = true)
    by (vm_compute; reflexivity).
  intros r I. apply Nat.ltb_lt. rewrite forallb_forall in H. now apply H.
Qed.

Lemma feed_link_lookup : forall q a,
  flread (1000+q) a = option_map (offset_rule 1000) (lr_read q a).
Proof.
  intros. unfold flread, native_feed_and_dispatch, lr_read.
  cbn [append_graph_rules graph_rules].
  rewrite lookup_rule_concat, (producer_lookup_above feed_link_prefix 1000) by apply feed_controls.
  apply offset_lookup.
Qed.

Lemma feed_prefix_lift : forall c d, frun c d -> flrun c d.
Proof. intros c d R. now apply append_cursor_steps, append_cursor_steps. Qed.

Lemma feed_link_arranger : forall c d,
  lr_run c d -> flrun (offset_cursor 1000 c) (offset_cursor 1000 d).
Proof.
  intros c d R. induction R as [c|[q l rt] e d One Rest IH]; [constructor|].
  eapply cursor_more; [|exact IH].
  unfold cursor_step, offset_cursor in *. cbn [cur_state cur_left cur_front] in *.
  change (find_rule (graph_rules native_feed_and_dispatch) (1000+q) (hd 0 rt))
    with (flread (1000+q) (hd 0 rt)).
  rewrite feed_link_lookup.
  unfold lr_read. destruct (find_rule (graph_rules native_arranged_row_dispatch) q (hd 0 rt))
    as [rr|]; [|discriminate].
  injection One as <-. destruct rr as [s a t b dir]. destruct dir; reflexivity.
Qed.

Lemma feed_call_scratch : forall digit rest left,
  In digit src_alphabet ->
  flrun (Cursor 71 (19::left) (digit::rest))
        (Cursor 1000 (19::left) (digit::rest)).
Proof.
  intros digit rest left A. apply src_two in A. destruct A as [-> | ->];
    (econstructor; [reflexivity|]); (econstructor; [reflexivity|constructor]).
Qed.

Definition raw_call_finish q a rules l :=
  match rules with
  | [] => Cursor 70 (15 :: rev (tagged_values [q;a]) ++ 8 :: l) [16]
  | r :: rest => offset_cursor 1000
    (linked_row_cursor q a r (rev (row_stem q a r ++ 7 :: feed_tail rest) ++ 8 :: l))
  end.

Theorem native_feed_dispatch_cursor : forall q a rules l,
  flrun (Cursor 37 (8::l) (feed_input q a rules)) (raw_call_finish q a rules l).
Proof.
  intros q a [|r rest] l.
  - apply feed_prefix_lift, native_feed_empty_cursor.
  - f_hop (feed_done q a r rest l) ltac:(apply feed_prefix_lift, native_feed_first_row_cursor).
    unfold feed_done.
    set (older := rev (row_stem q a r ++ 7 :: feed_tail rest) ++ 8 :: l).
    f_hop (Cursor 1000 (19::older) (row_arrange_input q a r))
      ltac:(destruct q; apply feed_call_scratch; simpl; tauto).
    apply (feed_link_arranger _ _ (native_arrange_and_dispatch_cursor q a r older)).
Qed.

Definition decode_feed_dispatch (s : snapshot) :=
  if snap_state s =? 70 then Some None
  else observe_linked_row (Snapshot (snap_state s-1000) (snap_left s) (snap_head s)
                            (snap_right s) (snap_base s)).

Definition head_rule_observation q a rules :=
  match rules with
  | [] => None
  | r::_ => option_map rule_result_fields (find_rule [r] q a)
  end.

Lemma feed_finish_stops : forall q a rules l z,
  let last := cursor_snapshot (raw_call_finish q a rules l) z in
  flread (snap_state last) (snap_head last) = None.
Proof.
  intros q a [|r rest] l z; cbn [raw_call_finish].
  - reflexivity.
  - set (last := cursor_snapshot (offset_cursor 1000
      (linked_row_cursor q a r (rev (row_stem q a r ++ 7 :: feed_tail rest) ++ 8 :: l))) z).
    change (flread (snap_state last) (snap_head last) = None).
    assert (H : snap_state last = 1000+(300+99) \/ snap_state last = 1000+(300+98)).
    { unfold last, linked_row_cursor, scan_selected.
      destruct (first_row q a [r]) as [[[b picked] rest']|]; [now left|now right]. }
    destruct H as [-> | ->]; rewrite feed_link_lookup, row_link_scanner_read.
    + now rewrite (proj2 (scanner_exit_has_no_rule (snap_head last))).
    + now rewrite (proj1 (scanner_exit_has_no_rule (snap_head last))).
Qed.

Theorem native_feed_dispatch_total : forall q a rules,
  exists fuel z,
    native_run native_feed_and_dispatch
      (native_initial native_feed_and_dispatch (feed_input q a rules)) fuel =
    Some (cursor_snapshot (raw_call_finish q a rules []) z).
Proof.
  intros q a rules.
  assert (Trace : flrun (Cursor 39 [] (0 :: feed_input q a rules))
       (raw_call_finish q a rules [])).
  { f_hop (Cursor 37 [8] (feed_input q a rules)) ltac:(econstructor; [reflexivity|constructor]).
    apply native_feed_dispatch_cursor. }
  destruct (cursor_steps_native _ _ _ 1%Z Trace eq_refl) as [z [Odd Steps]].
  set (init := native_initial native_feed_and_dispatch (feed_input q a rules)).
  set (last := cursor_snapshot (raw_call_finish q a rules []) z) in *.
  assert (Stop : graph_step native_feed_and_dispatch (encode_config last) = None).
  { rewrite graph_step_encode_rule_cases by exact Odd.
    change (match flread (snap_state last) (snap_head last) with
        | Some step => Some (encode_config (rule_result last step)) | None => None end = None).
    unfold last. rewrite feed_finish_stops. reflexivity. }
  change (graph_steps native_feed_and_dispatch (encode_config init) (encode_config last)) in Steps.
  destruct (native_run_complete _ _ _ Steps Stop init eq_refl eq_refl)
    as [fuel [s [R E]]].
  assert (V : valid_tm_config s) by (eapply comparator_run_valid; [|exact R]; reflexivity).
  exists fuel,z. change (native_run native_feed_and_dispatch init fuel = Some last).
  replace last with s; [exact R|apply encode_config_injective; [exact V|exact Odd|now symmetry]].
Qed.

Lemma strip_feed_offset : forall c z,
  decode_feed_dispatch (cursor_snapshot (offset_cursor 1000 c) z) =
  observe_linked_row (cursor_snapshot c z).
Proof.
  intros [q l rt] z. unfold decode_feed_dispatch, offset_cursor, cursor_snapshot, tape_front.
  cbn [cur_state cur_left cur_front snap_state snap_left snap_head snap_right snap_base].
  assert (E : (1000 + q =? 70) = false) by (apply Nat.eqb_neq; lia).
  rewrite E. replace (1000+q-1000) with q by lia. reflexivity.
Qed.

Theorem native_feed_dispatch_exact : forall q a rules fuel last,
  native_run native_feed_and_dispatch
      (native_initial native_feed_and_dispatch (feed_input q a rules)) fuel = Some last ->
  decode_feed_dispatch last = Some (head_rule_observation q a rules).
Proof.
  intros q a rules fuel last R.
  destruct (native_feed_dispatch_total q a rules) as [k [z Known]].
  pose proof (native_run_unique _ _ _ _ _ _ R Known) as ->.
  destruct rules as [|r rest]; [reflexivity|].
  cbn [raw_call_finish head_rule_observation]. rewrite strip_feed_offset.
  unfold linked_row_cursor. rewrite observe_shifted_row. apply scan_cursor_observes_selected_fields.
Qed.
