(* On a canonical public input the physical parser reaches the prepared
   bootstrap tape. No length bound or pre-split rule fields are assumed. *)
From Stdlib Require Import List Bool PeanoNat Lia.
From CoreGraphRice Require Import Base TM GraphRewrite GraphDecider NativeLengthParser
  NativeUnaryCompare NativeTaggedCopy TaggedRuleDispatch NativeRuleFeed NativeRuleLoop
  ProgramEncoding BinaryUniversal NativeResultLink NativeRoundAssembler NativeRoundFast
  NativeSnapshotAction NativePublicBoot.
Import ListNotations.
Local Open Scope nat_scope.
Set Warnings "-abstract-large-number".

Definition brun := cursor_steps native_public_input_interpreter.
Definition b_lookup q a := find_rule (graph_rules native_public_input_interpreter) q a.
Definition bR q a n b := b_lookup q a = Some (GraphRule q a n b GoRight).
Definition bL q a n b := b_lookup q a = Some (GraphRule q a n b GoLeft).
Definition input_index := checked_rules (graph_rules native_public_input_interpreter).

Lemma input_move_sound : forall q a n b d, move_test input_index q a n b d = true ->
  b_lookup q a = Some (GraphRule q a n b d).
Proof.
  intros q a n b d. unfold move_test, input_index. rewrite checked_rules_exact.
  change (find_rule (graph_rules native_public_input_interpreter) q a) with (b_lookup q a).
  destruct (b_lookup q a) as [[u v p w dd]|]; [|discriminate].
  cbn [rule_state rule_symbol rule_next_state rule_write_symbol rule_direction].
  intros H. repeat (apply andb_true_iff in H as [H ?]).
  repeat match goal with E : (_ =? _) = true |- _ => apply Nat.eqb_eq in E; subst end.
  destruct (direction_eq_dec dd d); [now subst|discriminate].
Qed.

Lemma offset_parser_between_tables : forall before base tail entry c d,
  controls_below before base ->
  cursor_steps native_length_parser c d ->
  cursor_steps
    (GraphProgram entry (graph_rules before ++ map (offset_rule base) (graph_rules native_length_parser) ++ tail))
    (offset_cursor base c) (offset_cursor base d).
Proof.
  intros before base tail entry c d B Run.
  induction Run as [c|[q l r] a b First Rest IH]; [constructor|].
  eapply cursor_more; [|exact IH].
  unfold cursor_step,offset_cursor in *.
  cbn [cur_state cur_left cur_front graph_rules] in *.
  rewrite lookup_rule_concat, (producer_lookup_above before base) by exact B.
  rewrite lookup_rule_concat,offset_lookup.
  destruct (find_rule (graph_rules native_length_parser) q (hd 0 r)) as [[st x n y dir]|] eqn:E;
    [|discriminate].
  injection First as <-. destruct dir; reflexivity.
Qed.

Lemma native_boot_parser_link : forall c d, cursor_steps native_length_parser c d ->
  brun (offset_cursor 6000 c) (offset_cursor 6000 d).
Proof.
  intros c d Run.
  assert (C : forallb (fun r => rule_state r <? 6000) (graph_rules native_round_interpreter) = true)
    by (vm_compute; reflexivity).
  unfold brun,native_public_input_interpreter,bootstrap_rule_table.
  apply offset_parser_between_tables; [|exact Run].
  intros r I. rewrite forallb_forall in C. apply Nat.ltb_lt. now apply C.
Qed.

Lemma b_right q a n b l r : bR q a n b ->
  brun (Cursor q l (a::r)) (Cursor n (b::l) r).
Proof.
  intros F. econstructor; [|constructor]. unfold cursor_step.
  cbn [cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_public_input_interpreter) q a) with (b_lookup q a).
  now rewrite F.
Qed.
Lemma b_right_edge q n b l : bR q 0 n b ->
  brun (Cursor q l []) (Cursor n (b::l) []).
Proof.
  intros F. econstructor; [|constructor]. unfold cursor_step.
  cbn [cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_public_input_interpreter) q 0) with (b_lookup q 0).
  now rewrite F.
Qed.
Lemma b_left q a n b l r : l <> [] -> bL q a n b ->
  brun (L q (a::l) r) (L n l (b::r)).
Proof.
  intros N F. destruct l as [|c l]; [contradiction|].
  econstructor; [|constructor]. unfold cursor_step,L.
  cbn [C cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_public_input_interpreter) q a) with (b_lookup q a).
  now rewrite F.
Qed.
Lemma b_left_edge q n b l : l <> [] -> bL q 0 n b ->
  brun (Cursor q l []) (L n l [b]).
Proof.
  intros N F. destruct l as [|c l]; [contradiction|].
  econstructor; [|constructor]. unfold cursor_step,L.
  cbn [C cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_public_input_interpreter) q 0) with (b_lookup q 0).
  now rewrite F.
Qed.
Lemma b_left_walk : forall q xs ys l r,
  l <> [] -> Forall2 (fun a b => bL q a q b) xs ys ->
  brun (L q (xs++l) r) (L q l (rev ys++r)).
Proof.
  intros q xs ys l r N F. revert r.
  induction F as [|a b xs ys E F IH]; intros; [constructor|].
  cbn [rev]. rewrite <- app_assoc. cbn [app].
  eapply cursor_steps_trans; [eapply b_left; [destruct xs; cbn [app]; congruence|exact E]|apply IH].
Qed.
Lemma b_right_walk : forall q xs ys l r,
  Forall2 (fun a b => bR q a q b) xs ys ->
  brun (Cursor q l (xs++r)) (Cursor q (rev ys++l) r).
Proof.
  intros q xs ys l r F. revert l r.
  induction F as [|a b xs ys E F IH]; intros; [constructor|].
  cbn [rev]. rewrite <- app_assoc. cbn [app].
  eapply cursor_steps_trans; [eapply b_right; exact E|apply IH].
Qed.

#[local] Ltac hop m t := eapply cursor_steps_trans with (b:=m); [t|].
#[local] Ltac ne := let E := fresh in intro E;
  repeat (apply app_eq_nil in E; destruct E as [_ E]); discriminate.
#[local] Ltac rr := cbn [L C hd tl]; apply b_right,input_move_sound; vm_compute; reflexivity.
#[local] Ltac ll := apply b_left; [ne|apply input_move_sound;vm_compute;reflexivity].
#[local] Ltac nf := repeat (rewrite rev_app_distr || rewrite rev_involutive ||
  rewrite rev_repeat || rewrite <- app_assoc || cbn [rev app]).
#[local] Ltac nf_in H := repeat (rewrite rev_app_distr in H || rewrite rev_involutive in H ||
  rewrite rev_repeat in H || rewrite <- app_assoc in H || cbn [rev app] in H).

Lemma boot_walk_left_tags : forall q xs l r,
  (q=6102 \/ q=6105) -> l <> [] -> src_ok xs ->
  brun (L q (rev xs++l) r) (L q l (xs++r)).
Proof.
  intros q xs l r Q N X. rewrite <- (rev_involutive xs) at 2.
  apply b_left_walk; [exact N|].
  apply Forall_rev in X. eapply cp_keep; [exact X|]. intros a A.
  apply src_two in A. destruct Q as [-> | ->]; destruct A as [-> | ->];
    apply input_move_sound; vm_compute; reflexivity.
Qed.
Lemma boot_sixes_right : forall q n l r,
  q=6106 \/ q=6107 ->
  brun (Cursor q l (repeat 6 n++r)) (Cursor q (repeat 6 n++l) r).
Proof.
  intros q n l r Q. rewrite <- rev_repeat at 2.
  apply b_right_walk. induction n; constructor; [|exact IHn].
  destruct Q as [-> | ->]; apply input_move_sound;vm_compute;reflexivity.
Qed.
Lemma boot_sixes_left : forall n l r, l <> [] ->
  brun (L 6108 (repeat 6 n++l) r) (L 6108 l (repeat 6 n++r)).
Proof.
  intros n l r N. rewrite <- rev_repeat at 2. apply b_left_walk; [exact N|].
  induction n; constructor; [apply input_move_sound;vm_compute;reflexivity|exact IHn].
Qed.
Lemma boot_retire_header : forall n l r, l <> [] ->
  brun (L 6103 (repeat 5 n++l) r) (L 6103 l (repeat 28 n++r)).
Proof.
  intros n l r N. rewrite <- (rev_repeat n 28). apply b_left_walk; [exact N|].
  induction n; constructor; [apply input_move_sound;vm_compute;reflexivity|exact IHn].
Qed.

Definition public_bank_source p := tagged_values (encode_program p).
Definition public_header_tail (x : list nat) :=
  match x with
  | [] => [57]
  | _::xs => 56 :: repeat 28 (length xs) ++ [57]
  end.
Definition public_origin p := rev (repeat 5 (length (encode_program p))) ++ [2].
Definition public_assembly_source p x :=
  42 :: repeat 6 (graph_start p) ++ 45 :: repeat 6 (length (graph_rules p)) ++
  43 :: raw_rule_cells (graph_rules p) ++ public_header_tail x ++ tagged_values x ++ [40;8].

Lemma public_source_shape : forall p,
  public_bank_source p =
   repeat 6 (graph_start p) ++ 7 :: repeat 6 (length (graph_rules p)) ++
   7 :: raw_rule_cells (graph_rules p).
Proof.
  intro p. unfold public_bank_source, encode_program, raw_rule_cells.
  rewrite !tagged_values_cons_action. unfold tagged_nat. nf. reflexivity.
Qed.
Lemma tagged_last_delimiter : forall a xs,
  exists stem, tagged_values (a::xs) = stem++[7].
Proof.
  intros a xs. revert a. induction xs as [|b xs IH]; intro a.
  - exists (repeat 6 a). unfold tagged_values,tagged_nat. cbn [flat_map].
    now rewrite app_nil_r.
  - destruct (IH b) as (stem & E). exists (tagged_nat a++stem).
    rewrite tagged_values_cons_action,E. now rewrite app_assoc.
Qed.
Lemma public_source_end : forall p,
  exists stem, public_bank_source p = stem++[7] /\ src_ok stem.
Proof.
  intro p. destruct (tagged_last_delimiter (graph_start p)
      (length (graph_rules p)::flat_map encode_graph_rule (graph_rules p))) as (stem & E).
  exists stem. split; [exact E|].
  assert (T : src_ok (public_bank_source p)) by apply tagged_values_src_ok.
  change (public_bank_source p = stem++[7]) in E.
  rewrite E in T. now apply Forall_app in T as [T _].
Qed.

Lemma mark_public_input_boundary : forall x stem older,
  brun (Cursor 6028 (rev (tagged_frame x)++7::rev stem++4::older) [])
       (L 6105 (7::rev stem++4::older) (public_header_tail x++tagged_values x++[40;8])).
Proof.
  intros x stem older.
  set (X := tagged_values x).
  set (base := 7::rev stem++4::older).
  set (Count := repeat 5 (length x)).
  set (Edge := rev X ++ 4 :: Count ++ base).
  assert (E : rev (tagged_frame x)++base = Edge).
  { unfold Edge,tagged_frame,Count. fold X. nf. reflexivity. }
  rewrite E.
  hop (Cursor 6100 (40::Edge) []) ltac:(apply b_right_edge,input_move_sound;vm_compute;reflexivity).
  hop (L 6101 (40::Edge) [8]) ltac:(apply b_left_edge;[discriminate|apply input_move_sound;vm_compute;reflexivity]).
  hop (L 6102 Edge [40;8]) ltac:(unfold Edge;ll).
  hop (L 6102 (4::Count++base) (X++[40;8]))
    ltac:(unfold Edge; apply boot_walk_left_tags; [now left|discriminate|apply tagged_values_src_ok]).
  hop (L 6103 (Count++base) (57::X++[40;8])) ltac:(unfold base;ll).
  hop (L 6103 base (repeat 28 (length x)++57::X++[40;8]))
    ltac:(unfold Count;apply boot_retire_header;unfold base;discriminate).
  unfold base. destruct x as [|a xs]; cbn [length repeat public_header_tail app].
  - hop (Cursor 6104 (7::rev stem++4::older) (57::X++[40;8])) rr.
    change (brun (L 6104 (57::7::rev stem++4::older) (X++[40;8]))
                 (L 6105 (7::rev stem++4::older) (57::X++[40;8]))). ll.
  - hop (Cursor 6104 (7::rev stem++4::older)
       (28::repeat 28 (length xs)++57::X++[40;8])) rr.
    nf.
    change (brun (L 6104 (28::7::rev stem++4::older) (repeat 28 (length xs)++57::X++[40;8]))
                 (L 6105 (7::rev stem++4::older) (56::repeat 28 (length xs)++57::X++[40;8]))). ll.
Qed.

Lemma public_program_terminators : forall q k rows rest older,
  brun (Cursor 6106 (42::older) (repeat 6 q++7::repeat 6 k++7::rows++rest))
       (Cursor 6200 older (42::repeat 6 q++45::repeat 6 k++43::rows++rest)).
Proof.
  intros q k rows rest older.
  hop (Cursor 6106 (repeat 6 q++42::older) (7::repeat 6 k++7::rows++rest))
    ltac:(apply boot_sixes_right;now left).
  hop (Cursor 6107 (45::repeat 6 q++42::older) (repeat 6 k++7::rows++rest)) rr.
  hop (Cursor 6107 (repeat 6 k++45::repeat 6 q++42::older) (7::rows++rest))
    ltac:(apply boot_sixes_right;now right).
  hop (L 6108 (repeat 6 k++45::repeat 6 q++42::older) (43::rows++rest)) ltac:(
    change (brun (L 6107 (7::repeat 6 k++45::repeat 6 q++42::older) (rows++rest))
      (L 6108 (repeat 6 k++45::repeat 6 q++42::older) (43::rows++rest))); ll).
  hop (L 6108 (45::repeat 6 q++42::older) (repeat 6 k++43::rows++rest))
    ltac:(apply boot_sixes_left;discriminate).
  hop (L 6108 (repeat 6 q++42::older) (45::repeat 6 k++43::rows++rest)) ll.
  hop (L 6108 (42::older) (repeat 6 q++45::repeat 6 k++43::rows++rest))
     ltac:(apply boot_sixes_left;discriminate).
  hop (Cursor 6199 (42::older) (repeat 6 q++45::repeat 6 k++43::rows++rest)) rr.
  destruct q as [|q]; cbn [repeat app].
  - change (brun (L 6199 (45::42::older) (repeat 6 k++43::rows++rest))
                 (L 6200 (42::older) (45::repeat 6 k++43::rows++rest))). ll.
  - change (brun (L 6199 (6::42::older) (repeat 6 q++45::repeat 6 k++43::rows++rest))
                 (L 6200 (42::older) (6::repeat 6 q++45::repeat 6 k++43::rows++rest))). ll.
Qed.

Theorem native_public_marks_initial_sources : forall p x,
  brun (Cursor 6000 [] (0::encode_binary_input p x))
       (Cursor 6200 (public_origin p) (public_assembly_source p x)).
Proof.
  intros p x.
  destruct (public_source_end p) as (stem & End & Src).
  set (After := public_header_tail x++tagged_values x++[40;8]).
  set (origin := public_origin p).
  assert (Shape : rev (tagged_frame (encode_program p)) ++ [2] = 7::rev stem++4::origin).
  { unfold tagged_frame,origin,public_origin. fold (public_bank_source p).
    rewrite End. nf. reflexivity. }
  hop (Cursor 6028 (rev (tagged_frame x)++7::rev stem++4::origin) []) ltac:(
    repeat rewrite <- app_assoc; rewrite <- Shape;
    pose proof (native_length_parser_cursor p x []) as T; rewrite app_nil_r in T;
    exact (native_boot_parser_link _ _ T)).
  hop (L 6105 (7::rev stem++4::origin) After) ltac:(apply mark_public_input_boundary).
  rewrite <- (rev_involutive (stem++[7])) at 2 || idtac.
  replace (7::rev stem++4::origin) with (rev (stem++[7])++4::origin)
    by (rewrite rev_app_distr;reflexivity).
  hop (L 6105 (4::origin) ((stem++[7])++After))
    ltac:(apply boot_walk_left_tags;[now right|discriminate|apply Forall_app;split;
      [exact Src|constructor;[simpl;tauto|constructor]]]).
  hop (Cursor 6106 (42::origin) ((stem++[7])++After)) rr.
  rewrite <- End,public_source_shape. nf.
  unfold public_assembly_source,After. nf.
  apply public_program_terminators.
Qed.
