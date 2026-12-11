(* One fixed graph scanner, on an internal arranged table. Each row stores the
   two original operands for each comparison, not an equality bit or a
   preselected rule. A separate native arrangement pass must still make this
   layout from the parsed program and a dynamic key. *)
From Stdlib Require Import List Bool Lia PeanoNat ZArith.
From CoreGraphRice Require Import Base TM Graph GraphFacts GraphRewrite GraphDecider Simulation
  TMCode ProgramEncoding NativeLengthParser NativeUnaryCompare NativeResultLink NativeBinaryIO TaggedRuleDispatch.
Import ListNotations.
Local Open Scope nat_scope.

Definition stay_right q alphabet :=
  map (fun a => GraphRule q a q a GoRight) alphabet.

Definition scan_controls :=
  [GraphRule 42 0 40 0 GoRight;
   GraphRule 40 8 0 8 GoRight; GraphRule 40 15 98 15 GoRight;
   GraphRule 20 9 41 9 GoRight; GraphRule 41 8 50 8 GoRight;
   GraphRule 21 14 40 14 GoRight; GraphRule 71 14 40 14 GoRight;
   GraphRule 70 9 99 9 GoRight]
  ++ stay_right 20 [6;7] ++ stay_right 70 [6;7]
  ++ stay_right 21 [6;7;8;9] ++ stay_right 71 [6;7;8;9].

Definition native_rule_scanner : graph_program :=
  GraphProgram 42 (graph_rules unary_comparator ++
    map (offset_rule 50) (graph_rules unary_comparator) ++ scan_controls).

Definition scan_run := cursor_steps native_rule_scanner.
Definition scan_read q a := find_rule (graph_rules native_rule_scanner) q a.

Lemma scan_lift_first : forall c d,
  cursor_steps unary_comparator c d -> scan_run c d.
Proof.
  intros c d H. induction H as [c|c e d Step Rest IH]; [constructor|].
  eapply cursor_more; [|exact IH].
  unfold cursor_step in *. change (find_rule (graph_rules native_rule_scanner)
    (cur_state c) (hd 0 (cur_front c))) with (scan_read (cur_state c) (hd 0 (cur_front c))).
  unfold scan_read, native_rule_scanner. cbn [graph_rules].
  rewrite lookup_rule_concat.
  destruct (find_rule (graph_rules unary_comparator) (cur_state c) (hd 0 (cur_front c)));
    [exact Step|discriminate].
Qed.

Lemma scan_lift_second_step : forall c d,
  cursor_step unary_comparator c = Some d ->
  cursor_step native_rule_scanner (offset_cursor 50 c) = Some (offset_cursor 50 d).
Proof.
  intros [q l right] d E.
  unfold cursor_step, offset_cursor in *. cbn [cur_state cur_left cur_front].
  cbn [cur_state cur_left cur_front] in E.
  change (find_rule (graph_rules unary_comparator) q (hd 0 right)) with (read_rule q (hd 0 right)) in E.
  cbn [native_rule_scanner graph_rules].
  change (find_rule (graph_rules unary_comparator ++
    map (offset_rule 50) (graph_rules unary_comparator) ++ scan_controls) (50+q) (hd 0 right))
    with (scan_read (50+q) (hd 0 right)).
  unfold scan_read, native_rule_scanner. cbn [graph_rules].
  rewrite !lookup_rule_concat, (producer_lookup_above unary_comparator 50).
  - rewrite offset_lookup.
    destruct (read_rule q (hd 0 right)) as [r|] eqn:F; [|discriminate].
    unfold read_rule in F. rewrite F. injection E as <-.
    destruct r as [s a t b dir]. destruct dir; reflexivity.
  - intros r H. cbn [unary_comparator graph_rules cmp_restore app map In] in H.
    repeat (destruct H as [<-|H]; [cbn; lia|]); contradiction.
Qed.

Lemma scan_lift_second : forall c d,
  cursor_steps unary_comparator c d -> scan_run (offset_cursor 50 c) (offset_cursor 50 d).
Proof.
  intros c d H. induction H as [c|c e d One Rest IH]; [constructor|].
  eapply cursor_more; [exact (scan_lift_second_step _ _ One) | exact IH].
Qed.

Lemma scanner_move : forall q a q' l r,
  scan_read q a = Some (GraphRule q a q' a GoRight) ->
  scan_run (Cursor q l (a :: r)) (Cursor q' (a :: l) r).
Proof.
  intros. econstructor; [|constructor].
  unfold cursor_step. cbn [cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_rule_scanner) q a) with (scan_read q a).
  now rewrite H.
Qed.

Definition pair_cells n m := unary_compare_input n m [].
Definition row_head q a r :=
  [8] ++ pair_cells q (rule_state r) ++ [8] ++ pair_cells a (rule_symbol r).
Definition row_payload r := tagged_values
  [rule_next_state r; rule_write_symbol r; encode_direction (rule_direction r)].
Definition row_cells q a r := row_head q a r ++ row_payload r ++ [14].
Definition table_cells q a rules := flat_map (row_cells q a) rules.

Lemma scanner_sweep : forall q xs l rest,
  Forall (fun a => scan_read q a = Some (GraphRule q a q a GoRight)) xs ->
  scan_run (Cursor q l (xs ++ rest)) (Cursor q (rev xs ++ l) rest).
Proof.
  intros q xs l rest H. revert l rest.
  induction H as [|a xs Move Walk IH]; intros l rest; [constructor|].
  cbn [app rev]. rewrite <- app_assoc. cbn [app].
  eapply cursor_steps_trans; [apply scanner_move; exact Move|apply IH].
Qed.

Lemma pairs_split : forall n m tail,
  pair_cells n m ++ tail = unary_compare_input n m tail.
Proof. intros. unfold pair_cells, unary_compare_input. rewrite <- app_assoc. simpl. now rewrite <- app_assoc. Qed.

Lemma scanner_pair_skip : forall q n m l tail,
  (q = 20 \/ q = 21 \/ q = 70 \/ q = 71) ->
  scan_run (Cursor q l (pair_cells n m ++ tail))
    (Cursor (match q with 20 => 41 | 70 => 99 | _ => q end)
            (rev (pair_cells n m) ++ l) tail).
Proof.
  intros q n m l tail Q. unfold pair_cells, unary_compare_input.
  set (pre := repeat 6 n ++ [7] ++ repeat 6 m).
  replace ((repeat 6 n ++ 7 :: repeat 6 m ++ [9]) ++ tail)
    with (pre ++ 9 :: tail) by (unfold pre; repeat rewrite <- app_assoc; cbn [app]; now repeat rewrite <- app_assoc).
  replace (repeat 6 n ++ 7 :: repeat 6 m ++ [9])
    with (pre ++ [9]) by (unfold pre; repeat rewrite <- app_assoc; cbn [app]; now repeat rewrite <- app_assoc).
  rewrite rev_app_distr. cbn [rev app].
  eapply cursor_steps_trans with (b:=Cursor q (rev pre ++ l) (9::tail)).
  - apply scanner_sweep. unfold pre.
    destruct Q as [-> | [-> | [-> | ->]]].
    all: apply Forall_app; split; [|apply Forall_app; split];
      try (rewrite Forall_forall; intros x X; apply repeat_spec in X; subst; reflexivity);
      repeat constructor.
  - destruct Q as [-> | [-> | [-> | ->]]]; apply scanner_move; reflexivity.
Qed.

Lemma scanner_skip_rejected : forall q r l tail,
  (q = 21 \/ q = 71) ->
  scan_run (Cursor q l (row_payload r ++ 14 :: tail))
    (Cursor 40 (14 :: rev (row_payload r) ++ l) tail).
Proof.
  intros q r l tail Q.
  eapply cursor_steps_trans with (b:=Cursor q (rev (row_payload r) ++ l) (14 :: tail)).
  - apply scanner_sweep. unfold row_payload.
    pose proof (tagged_payload_marked [rule_next_state r; rule_write_symbol r;
      encode_direction (rule_direction r)]) as Marked.
    unfold marked in Marked. eapply Forall_impl; [|exact Marked].
    intros a [-> | ->]; destruct Q as [-> | ->]; reflexivity.
  - destruct Q as [-> | ->]; apply scanner_move; reflexivity.
Qed.

Definition row_end q a r l tail :=
  Cursor 40 (rev (row_cells q a r) ++ l) tail.
Definition row_found q a r l tail :=
  Cursor 99 (rev (row_head q a r) ++ l) (row_payload r ++ 14 :: tail).

Lemma scan_row_parts : forall q a r tail,
  row_cells q a r ++ tail =
  8 :: pair_cells q (rule_state r) ++ 8 :: pair_cells a (rule_symbol r) ++
    row_payload r ++ 14 :: tail.
Proof.
  intros. unfold row_cells, row_head.
  repeat rewrite <- app_assoc. reflexivity.
Qed.

Lemma scan_row_found_left : forall q a r l,
  rev (row_head q a r) ++ l =
  rev (pair_cells a (rule_symbol r)) ++ 8 :: rev (pair_cells q (rule_state r)) ++ 8 :: l.
Proof.
  intros. unfold row_head. cbn [app rev].
  repeat rewrite rev_app_distr. cbn [app rev].
  now repeat rewrite <- app_assoc.
Qed.

Lemma scan_row_end_left : forall q a r l,
  rev (row_cells q a r) ++ l =
  14 :: rev (row_payload r) ++ rev (pair_cells a (rule_symbol r)) ++
    8 :: rev (pair_cells q (rule_state r)) ++ 8 :: l.
Proof.
  intros. unfold row_cells.
  repeat rewrite rev_app_distr. cbn [rev app].
  repeat rewrite <- app_assoc. now rewrite scan_row_found_left.
Qed.

(* Both comparators run at runtime; lookup selects a row only after two equal
   exits. Rejected rows retain exactly the original bytes and order. *)
Theorem native_scan_one_row : forall q a r l tail,
  scan_run (Cursor 40 l (row_cells q a r ++ tail))
    (if rule_matches r q a then row_found q a r l tail else row_end q a r l tail).
Proof.
  intros q a r l tail. rewrite scan_row_parts.
  set (p1 := pair_cells q (rule_state r)).
  set (p2 := pair_cells a (rule_symbol r)).
  set (payload := row_payload r ++ 14 :: tail).
  eapply cursor_steps_trans with (b:=Cursor 0 (8::l) (p1 ++ 8 :: p2 ++ payload)).
  { apply scanner_move. reflexivity. }
  eapply cursor_steps_trans with
    (b:=Cursor (if q =? rule_state r then 20 else 21) (8::l) (p1 ++ 8 :: p2 ++ payload)).
  { subst p1. rewrite pairs_split. apply scan_lift_first, native_unary_comparator_cursor. }
  unfold rule_matches. rewrite (Nat.eqb_sym (rule_state r) q), (Nat.eqb_sym (rule_symbol r) a).
  destruct (q =? rule_state r) eqn:Q; cbn [andb].
  - eapply cursor_steps_trans with (b:=Cursor 41 (rev p1 ++ 8::l) (8 :: p2 ++ payload)).
    { apply scanner_pair_skip. now left. }
    eapply cursor_steps_trans with (b:=Cursor 50 (8 :: rev p1 ++ 8::l) (p2 ++ payload)).
    { apply scanner_move. reflexivity. }
    eapply cursor_steps_trans with
      (b:=Cursor (if a =? rule_symbol r then 70 else 71)
        (8 :: rev p1 ++ 8 :: l) (p2 ++ payload)).
    { subst p2. rewrite pairs_split.
      pose proof (scan_lift_second _ _ (native_unary_comparator_cursor a
        (rule_symbol r) (rev p1 ++ 8::l) payload)) as Walk.
      unfold cmp_answer, offset_cursor, C in Walk.
      destruct (a =? rule_symbol r); exact Walk. }
    destruct (a =? rule_symbol r) eqn:A.
    + unfold row_found. rewrite scan_row_found_left.
      apply scanner_pair_skip. now right; right; left.
    + eapply cursor_steps_trans with
        (b:=Cursor 71 (rev p2 ++ 8 :: rev p1 ++ 8::l) payload).
      { apply scanner_pair_skip. now right; right; right. }
      unfold row_end. rewrite scan_row_end_left.
      apply scanner_skip_rejected. now right.
  - eapply cursor_steps_trans with (b:=Cursor 21 (rev p1 ++ 8::l) (8 :: p2 ++ payload)).
    { apply scanner_pair_skip. now right; left. }
    eapply cursor_steps_trans with (b:=Cursor 21 (8 :: rev p1 ++ 8::l) (p2 ++ payload)).
    { apply scanner_move. reflexivity. }
    eapply cursor_steps_trans with (b:=Cursor 21 (rev p2 ++ 8 :: rev p1 ++ 8::l) payload).
    { apply scanner_pair_skip. now right; left. }
    unfold row_end. rewrite scan_row_end_left.
    apply scanner_skip_rejected. now left.
Qed.

(* The witness identifies a position, not just a value, so equal or duplicate
   rules later in the table cannot be mistaken for the selected first row. *)
Fixpoint first_row (q a : nat) (rules : list graph_rule)
  : option (list graph_rule * graph_rule * list graph_rule) :=
  match rules with
  | [] => None
  | r :: rest =>
      if rule_matches r q a then Some ([],r,rest)
      else option_map (fun '(before,rr,after) => (r::before,rr,after))
             (first_row q a rest)
  end.

Definition scan_selected q a rules l tail :=
  match first_row q a rules with
  | Some (before,r,after) =>
      row_found q a r (rev (table_cells q a before) ++ l)
        (table_cells q a after ++ 15 :: tail)
  | None => Cursor 98 (15 :: rev (table_cells q a rules) ++ l) tail
  end.

Theorem native_scan_first_row_cursor : forall rules q a l tail,
  scan_run (Cursor 40 l (table_cells q a rules ++ 15 :: tail))
           (scan_selected q a rules l tail).
Proof.
  induction rules as [|r rest IH]; intros q a l tail.
  - apply scanner_move. reflexivity.
  - change (table_cells q a (r :: rest)) with
      (row_cells q a r ++ table_cells q a rest).
    rewrite <- app_assoc.
    pose proof (native_scan_one_row q a r l (table_cells q a rest ++ 15 :: tail)) as Head.
    unfold scan_selected at 1. cbn [first_row].
    destruct (rule_matches r q a) eqn:Q.
    + exact Head.
    + eapply cursor_steps_trans; [exact Head|].
      unfold row_end.
      specialize (IH q a (rev (row_cells q a r) ++ l) tail).
      unfold scan_selected in IH.
      destruct (first_row q a rest) as [[[before found] after]|] eqn:F;
        cbn [option_map];
        change (table_cells q a (r :: rest)) with
          (row_cells q a r ++ table_cells q a rest) in *;
        try change (table_cells q a (r :: before)) with
          (row_cells q a r ++ table_cells q a before);
        now rewrite rev_app_distr, <- app_assoc.
Qed.

Theorem first_row_is_find_rule : forall rules q a,
  option_map (fun '(_,r,_) => r) (first_row q a rules) = find_rule rules q a.
Proof.
  induction rules as [|r rules IH]; intros q a; [reflexivity|].
  cbn [first_row find_rule]. destruct (rule_matches r q a); [reflexivity|].
  specialize (IH q a). destruct (first_row q a rules) as [[[b f] t]|]; exact IH.
Qed.

Definition scan_input q a rules tail := table_cells q a rules ++ 15 :: tail.

Lemma scanner_exit_has_no_rule : forall a,
  scan_read 98 a = None /\ scan_read 99 a = None.
Proof. intro a. split; reflexivity. Qed.

Lemma scanner_has_run : forall q a rules tail,
  exists fuel z,
    native_run native_rule_scanner
      (native_initial native_rule_scanner (scan_input q a rules tail)) fuel =
    Some (cursor_snapshot (scan_selected q a rules [0] tail) z).
Proof.
  intros q a rules tail.
  assert (Trace : scan_run (Cursor 42 [] (0 :: scan_input q a rules tail))
                    (scan_selected q a rules [0] tail)).
  { eapply cursor_steps_trans with (b:=Cursor 40 [0] (scan_input q a rules tail)).
    - apply scanner_move. reflexivity.
    - apply native_scan_first_row_cursor. }
  destruct (cursor_steps_native _ _ _ 1%Z Trace eq_refl) as [z [Odd Steps]].
  set (init := native_initial native_rule_scanner (scan_input q a rules tail)).
  set (finish := cursor_snapshot (scan_selected q a rules [0] tail) z) in *.
  assert (Halt : graph_step native_rule_scanner (encode_config finish) = None).
  { rewrite graph_step_encode_rule_cases by exact Odd.
    unfold finish, cursor_snapshot, scan_selected.
    destruct (first_row q a rules) as [[[before r] after]|].
    - change (match scan_read 99 (hd 0 (row_payload r ++ 14 :: table_cells q a after ++ 15 :: tail)) with
        | Some rr => Some (encode_config (rule_result finish rr))
        | None => None end = None). now rewrite (proj2 (scanner_exit_has_no_rule _)).
    - change (match scan_read 98 (hd 0 tail) with
        | Some rr => Some (encode_config (rule_result finish rr))
        | None => None end = None). now rewrite (proj1 (scanner_exit_has_no_rule _)). }
  change (graph_steps native_rule_scanner (encode_config init) (encode_config finish)) in Steps.
  destruct (native_run_complete _ _ _ Steps Halt init eq_refl eq_refl)
    as [k [last [Result Equal]]].
  assert (VLast : valid_tm_config last) by
    (eapply comparator_run_valid; [|exact Result]; reflexivity).
  exists k,z. change (native_run native_rule_scanner init k = Some finish).
  replace finish with last; [exact Result|].
  apply encode_config_injective; [exact VLast | exact Odd | now symmetry].
Qed.

Theorem native_scan_first_row_exact : forall q a rules tail fuel last,
  native_run native_rule_scanner
      (native_initial native_rule_scanner (scan_input q a rules tail)) fuel = Some last ->
  exists z, last = cursor_snapshot (scan_selected q a rules [0] tail) z.
Proof.
  intros q a rules tail fuel last Run.
  destruct (scanner_has_run q a rules tail) as [k [z Known]].
  exists z. eapply native_run_unique; eassumption.
Qed.

Definition rule_result_fields r :=
  [rule_next_state r; rule_write_symbol r; encode_direction (rule_direction r)].

Definition observe_scanned_row (s : snapshot) : option (option (list nat)) :=
  match snap_state s with
  | 98 => Some None
  | 99 =>
      match read_tagged_fields 3 (snap_head s :: snap_right s) with
      | Some (fields,14 :: _) => Some (Some fields)
      | _ => None
      end
  | _ => None
  end.

Lemma scan_cursor_observes_selected_fields : forall q a rules l tail z,
  observe_scanned_row (cursor_snapshot (scan_selected q a rules l tail) z) =
  Some (option_map rule_result_fields (find_rule rules q a)).
Proof.
  intros q a rules l tail z.
  rewrite <- first_row_is_find_rule.
  unfold scan_selected. destruct (first_row q a rules) as [[[before rule] after]|]; [|reflexivity].
  cbn [option_map]. unfold observe_scanned_row, cursor_snapshot, row_found, tape_front.
  cbn [snap_state snap_head snap_right cur_state cur_front].
  set (suffix := 14 :: table_cells q a after ++ 15 :: tail).
  assert (Front : hd 0 (row_payload rule ++ suffix) :: tl (row_payload rule ++ suffix) =
                  row_payload rule ++ suffix).
  { unfold row_payload. change (row_payload rule) with (tagged_values (rule_result_fields rule)).
    unfold rule_result_fields, tagged_values. cbn [flat_map].
    unfold tagged_nat. destruct (rule_next_state rule); reflexivity. }
  rewrite Front.
  change (match read_tagged_fields (length (rule_result_fields rule))
       (tagged_values (rule_result_fields rule) ++ suffix) with
    | Some (fields,14::_) => Some (Some fields)
    | _ => None end = Some (Some (rule_result_fields rule))).
  now rewrite read_tagged_fields_exact.
Qed.

Theorem native_scan_dispatch_agrees_with_find_rule : forall q a rules tail fuel last,
  native_run native_rule_scanner
      (native_initial native_rule_scanner (scan_input q a rules tail)) fuel = Some last ->
  observe_scanned_row last = Some (option_map rule_result_fields (find_rule rules q a)).
Proof.
  intros q a rules tail fuel last Run.
  destruct (native_scan_first_row_exact _ _ _ _ _ _ Run) as [z ->].
  apply scan_cursor_observes_selected_fields.
Qed.

Theorem first_row_is_earliest : forall q a rules before r after,
  first_row q a rules = Some (before,r,after) ->
  rules = before ++ r :: after /\
  Forall (fun skipped => rule_matches skipped q a = false) before /\
  rule_matches r q a = true.
Proof.
  intros q a rules. induction rules as [|candidate rules IH]; intros before r after H;
    cbn [first_row] in H; [discriminate|].
  destruct (rule_matches candidate q a) eqn:M.
  - inversion H; subst. repeat split; [constructor | exact M].
  - destruct (first_row q a rules) as [[[b rr] t]|] eqn:F; [|discriminate].
    inversion H; subst. specialize (IH _ _ _ eq_refl) as [Layout [Skipped Found]].
    repeat split; [now rewrite Layout|now constructor|exact Found].
Qed.
