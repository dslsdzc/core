(* Count a zero-free bit word while preserving it for the row printer.
   Processed bits carry distinct temporary tags. The live unary count
   grows at the actual left edge, then the input tags are all restored. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphFacts GraphRewrite Simulation GraphDecider GraphCompleteness
  NativeLengthParser NativeRoundAssembler NativeTapeAssembly NativeTaggedCopy NativeUnaryCompare
  NativeWitnessEntry NativeProgramRowEmitter NativeProgramRowStream NativeCodeAssembly NativeCodeSuffix NativeCountedCode NativeClosedSpecialization NativeCompilerStageLink
  NativeLiteralPrefix NativeObservationSeal BinaryUniversal StrictBinaryInput NativeResultLink.
Import ListNotations.
Unset Implicit Arguments.
Local Open Scope nat_scope.

Definition count_word_rules :=
  [GraphRule 0 1 1 13 GoLeft; GraphRule 0 2 1 14 GoLeft;
   GraphRule 1 9 2 6 GoLeft; GraphRule 2 0 0 9 GoRight;
   GraphRule 0 12 3 12 GoLeft;
   GraphRule 3 13 3 1 GoLeft; GraphRule 3 14 3 2 GoLeft;
   GraphRule 3 8 4 8 GoLeft; GraphRule 4 9 5 9 GoRight]
  ++ copy_walk 0 GoRight [6;8;13;14]
  ++ copy_walk 1 GoLeft [6;8;13;14]
  ++ copy_walk 4 GoLeft [6].
Definition count_word_machine := GraphProgram 0 count_word_rules.
Definition count_run := cursor_steps count_word_machine.
Definition counted_tag (b : bool) := if b then 14 else 13.
Definition counted_tags bs := map counted_tag bs.
Definition word_count_scan r passed := unary_field r ++ 8::counted_tags passed.
Ltac count_ok := vm_compute;reflexivity.
Ltac count_hop m t := eapply cursor_steps_trans with (b:=m);[t|].
Ltac count_nf := repeat (rewrite rev_app_distr || rewrite rev_involutive || rewrite <-app_assoc || cbn [app rev]).
Ltac count_nf_in H := repeat (rewrite rev_app_distr in H || rewrite rev_involutive in H || rewrite <-app_assoc in H || cbn [app rev] in H).

Lemma count_scan_right : forall r passed tail,
  count_run (Cursor 0 [9] (word_count_scan r passed++tail))
    (Cursor 0 (rev (word_count_scan r passed)++[9]) tail).
Proof.
  intros. apply (t_seek_same count_word_machine).
  unfold word_count_scan. apply Forall_app. split.
  - unfold unary_field. apply forall_repeat_code. count_ok.
  - constructor;[count_ok|].
    induction passed as [|[] bs IH];cbn [counted_tags map counted_tag];
      constructor; try exact IH; count_ok.
Qed.
Lemma count_rewind_left : forall r passed tail,
  count_run (L 1 (rev (word_count_scan r passed)++[9]) tail)
    (L 1 [9] (word_count_scan r passed++tail)).
Proof.
  intros. apply (t_rewind_same count_word_machine);[discriminate|].
  unfold word_count_scan. apply Forall_app. split.
  - unfold unary_field. apply forall_repeat_code. count_ok.
  - constructor;[count_ok|].
    induction passed as [|[] bs IH];cbn [counted_tags map counted_tag];
      constructor; try exact IH; count_ok.
Qed.
Lemma count_consumes_bit : forall r passed b tail,
  count_run (Cursor 0 [9] (word_count_scan r passed++row_value b::tail))
    (Cursor 0 [9] (word_count_scan (S r) (passed++[b])++tail)).
Proof.
  intros r passed b tail.
  set (pref := word_count_scan r passed).
  count_hop (Cursor 0 (rev pref++[9]) (row_value b::tail)) ltac:(unfold pref;apply count_scan_right).
  count_hop (L 1 (rev pref++[9]) (counted_tag b::tail)) ltac:(
    change (count_run (L 0 (row_value b::rev pref++[9]) tail)
      (L 1 (rev pref++[9]) (counted_tag b::tail)));
    apply (t_left count_word_machine);[intro E;apply app_eq_nil in E as [_ E];discriminate|destruct b;count_ok]).
  count_hop (L 1 [9] (pref++counted_tag b::tail)) ltac:(unfold pref;apply count_rewind_left).
  assert (M : cursor_step count_word_machine (L 1 [9] (pref++counted_tag b::tail)) =
    Some (Cursor 2 [] (0::6::pref++counted_tag b::tail))) by reflexivity.
  eapply cursor_more;[exact M|].
  unfold pref,word_count_scan,counted_tags. cbn [unary_field repeat app].
  rewrite map_app. count_nf.
  apply (t_right count_word_machine). count_ok.
Qed.

Lemma code_forall2_rev : forall (R : nat -> nat -> Prop) l r,
  Forall2 R l r -> Forall2 R (rev l) (rev r).
Proof.
  intros R l r H. induction H;cbn [rev];[constructor|].
  apply Forall2_app;[exact IHForall2|now constructor].
Qed.

Lemma count_restore_reversed : forall bs left right,
  count_run (L 3 (rev (counted_tags bs)++8::left) right)
    (L 3 (8::left) (witness_wire bs++right)).
Proof.
  intros bs left right.
  replace (witness_wire bs) with (rev (rev (witness_wire bs))) by apply rev_involutive.
  apply (t_left_walk count_word_machine);[discriminate|].
  apply code_forall2_rev. induction bs as [|[] bs IH];cbn [counted_tags witness_wire map counted_tag];
    constructor; try exact IH; count_ok.
Qed.

Lemma count_word_preserves_and_counts : forall bs initial passed tail,
  count_run (Cursor 0 [9] (word_count_scan initial passed++witness_wire bs++12::tail))
    (Cursor 5 [9] (unary_field (initial+length bs)++8::witness_wire (passed++bs)++12::tail)).
Proof.
  induction bs as [|a bs IH];intros r passed tail.
  - cbn [length app]. rewrite Nat.add_0_r,app_nil_r.
    set (pref := word_count_scan r passed).
    count_hop (Cursor 0 (rev pref++[9]) (12::tail)) ltac:(unfold pref;apply count_scan_right).
    count_hop (L 3 (rev (counted_tags passed)++8::rev (unary_field r)++[9]) (12::tail)) ltac:(
      assert (One := t_left count_word_machine 0 12 3 12 (rev pref++[9]) tail
        ltac:(intro E;apply app_eq_nil in E as [_ E];discriminate) ltac:(count_ok));

      unfold pref,word_count_scan in One |- *;count_nf;count_nf_in One;exact One).
    count_hop (L 3 (8::rev (unary_field r)++[9]) (witness_wire passed++12::tail))
      ltac:(apply count_restore_reversed).
    count_hop (L 4 (rev (unary_field r)++[9]) (8::witness_wire passed++12::tail)) ltac:(
      apply (t_left count_word_machine);[intro E;apply app_eq_nil in E as [_ E];discriminate|count_ok]).
    count_hop (L 4 [9] (unary_field r++8::witness_wire passed++12::tail)) ltac:(
      apply (t_rewind_same count_word_machine);[discriminate|];unfold unary_field;
      apply forall_repeat_code;count_ok).
    apply (t_right count_word_machine). count_ok.
  - pose proof (count_consumes_bit r passed a (witness_wire bs++12::tail)) as One.
    eapply cursor_steps_trans;[exact One|].
    cbn [length]. replace (r+S (length bs)) with (S r+length bs) by lia.
    change (passed++a::bs) with (passed++[a]++bs). rewrite (app_assoc passed [a] bs). apply IH.
Qed.

Lemma count_exit_none : forall a, find_rule (graph_rules count_word_machine) 5 a = None.
Proof.
  intro a. apply below_rules_none. intros r I. vm_compute in I.
  repeat (destruct I as [<-|I];[cbn [rule_state];lia|]);contradiction.
Qed.

Definition fixed_count p := length (graph_rules p)+2.
Definition seed_count_exit p := 2+fixed_count p.
Definition seed_count_machine p :=
  GraphProgram 0 (GraphRule 0 0 1 8 GoLeft ::
    script_rules 1 (seed_count_exit p) (seed_tally_script (fixed_count p))).

Lemma seed_count_ready : forall p input,
  cursor_steps (seed_count_machine p) (Cursor 0 [] (0::input))
    (Cursor (seed_count_exit p) [9] (unary_field (fixed_count p)++8::input)).
Proof.
  intros p input.
  eapply cursor_more with (d:=Cursor 1 [] (0::8::input));[reflexivity|].
  eapply cursor_start_irrelevant with
    (p:=GraphProgram 1 ([GraphRule 0 0 1 8 GoLeft]++
      script_rules 1 (seed_count_exit p) (seed_tally_script (fixed_count p))));[reflexivity|].
  exact (script_rules_execute (seed_tally_script (fixed_count p)) 1 (seed_count_exit p)
    [] (0::8::input) ([9],unary_field (fixed_count p)++8::input) [GraphRule 0 0 1 8 GoLeft]
    ltac:(unfold seed_tally_script;intro E;apply app_eq_nil in E as [_ E];discriminate)
    ltac:(intros r I;destruct I as [<-|[]];cbn [rule_state];lia)
    (tally_seed_exact (fixed_count p) (8::input))).
Qed.
Lemma seed_count_exit_none : forall p a,
  find_rule (graph_rules (seed_count_machine p)) (seed_count_exit p) a = None.
Proof.
  intros. apply below_rules_none. intros r I.
  cbn [seed_count_machine graph_rules In] in I. destruct I as [<-|I].
  - unfold seed_count_exit. cbn [rule_state];lia.
  - pose proof (script_sources_lt_length _ _ _ _ I) as H.
    unfold seed_tally_script in H. rewrite length_app,repeat_length in H.
    unfold seed_count_exit. cbn [length] in H. lia.
Qed.

Definition count_then_publish p := stage_link count_word_machine 5 [6] 9 (counted_code_passes p).
Definition initialize_code_suffix := code_suffix_machine row_rail 9 [12;6;6].
Definition suffix_then_count p := stage_link initialize_code_suffix (code_suffix_exit [12;6;6]) [6] 9
  (count_then_publish p).
Definition native_binary_specializer p := stage_link (seed_count_machine p) (seed_count_exit p) [6] 9
  (suffix_then_count p).

Lemma seed_tally_head : forall n tail, 0 < n ->
  unary_field n++8::tail <> [] /\ In (hd 0 (unary_field n++8::tail)) [6].
Proof. intros [|n] tail P;[lia|]. cbn [unary_field repeat app hd];split;[discriminate|now left]. Qed.

Definition specializer_publish_exit p :=
  stage_offset (seed_count_machine p) (seed_count_exit p) +
  (stage_offset initialize_code_suffix (code_suffix_exit [12;6;6]) +
  (stage_offset count_word_machine 5 + counted_publish_exit p)).

Theorem native_binary_specializer_cursor : forall p bits,
  exists first rest scratch,
    cursor_steps (native_binary_specializer p) (Cursor 0 [] (0::witness_wire bits))
      (Cursor (specializer_publish_exit p) [first] rest) /\
    (forall a, find_rule (graph_rules (native_binary_specializer p)) (specializer_publish_exit p) a = None) /\
    rest<>[] /\
    first::rest = sealed_tape
      (encode_binary_input (literal_prefix_program p (1::witness_wire (rev bits))) []) scratch.
Proof.
  intros p bits.
  set (bs := rev bits).
  set (wire := witness_wire bits).
  set (n := fixed_count p).
  set (tape1 := unary_field n++8::wire).
  set (tape2 := unary_field n++8::wire++[12;6;6]).
  set (tape3 := counted_initial_bank p bs).
  assert (PosN : 0 < n) by (unfold n,fixed_count;lia).
  assert (PosR : 0 < specialized_rule_count p bs) by (unfold specialized_rule_count;lia).
  assert (T3 : tape3 = unary_field (specialized_rule_count p bs)++8::wire++[12;6;6]).
  { unfold tape3,counted_initial_bank,bs,wire. now rewrite rev_involutive. }
  assert (F : forall tail, row_rail_ok (unary_field n++8::tail) <->
    row_rail_ok tail).
  { intro tail. split.
    - intro H. apply Forall_app in H as [_ H]. now inversion H.
    - intro H. apply Forall_app. split;[apply row_field_ok|].
      constructor;[unfold row_cross,row_rail;simpl;tauto|exact H]. }
  assert (Tape1 : row_rail_ok tape1) by (apply F,literal_payload_rail).
  pose proof (seed_count_ready p wire) as Seed.
  destruct row_rail_excludes_zero_fence as [NoZero NoFence].
  pose proof (static_appends_nonempty row_rail 9 [12;6;6] tape1 [] NoZero NoFence
    ltac:(discriminate) Tape1
    ltac:(repeat constructor;unfold row_cross,row_rail;simpl;tauto)) as Suffix.
  assert (Suffix' : cursor_steps initialize_code_suffix (Cursor 0 [9] tape1)
    (Cursor (code_suffix_exit [12;6;6]) [9] tape2)).
  { unfold initialize_code_suffix,tape2,tape1. unfold tape1 in Suffix. bank_nf_in Suffix. exact Suffix. }
  pose proof (count_word_preserves_and_counts bits n [] [6;6]) as Count.
  assert (Count' : cursor_steps count_word_machine (Cursor 0 [9] tape2) (Cursor 5 [9] tape3)).
  { unfold tape2,wire. cbn [word_count_scan counted_tags map app] in Count.
    rewrite T3. unfold bs,n,fixed_count,specialized_rule_count. rewrite length_rev.
    replace (length (graph_rules p)+length bits+2) with (length (graph_rules p)+2+length bits) by lia.
    unfold word_count_scan,counted_tags in Count. cbn [map app] in Count. bank_nf_in Count. exact Count. }
  destruct (native_counted_passes_publish_code p bs)
    as (first & rest & pad & Print & Halt & Rest & Out).
  set (halt := counted_publish_exit p).
  set (out1 := offset_cursor (stage_offset count_word_machine 5) (Cursor halt [first] rest)).
  assert (CountPath : cursor_steps (count_then_publish p) (Cursor 0 [9] tape2) out1).
  { unfold count_then_publish,out1.
    assert (H : tape3<>[] /\ In (hd 0 tape3) [6]).
    { rewrite T3. now apply seed_tally_head. }
    destruct H as [NE Head].
    eapply stage_link_executes_nonempty;[exact NE|exact Head|apply count_exit_none|exact Count'|exact Print]. }
  set (out2 := offset_cursor (stage_offset initialize_code_suffix (code_suffix_exit [12;6;6])) out1).
  assert (SuffixPath : cursor_steps (suffix_then_count p) (Cursor 0 [9] tape1) out2).
  { unfold suffix_then_count,out2. destruct (seed_tally_head n (wire++[12;6;6]) PosN) as [NE Head].
    eapply stage_link_executes_nonempty;[exact NE|exact Head|apply code_suffix_exit_no_rule|exact Suffix'|exact CountPath]. }
  set (out3 := offset_cursor (stage_offset (seed_count_machine p) (seed_count_exit p)) out2).
  assert (Trace : cursor_steps (native_binary_specializer p) (Cursor 0 [] (0::wire)) out3).
  { unfold native_binary_specializer,out3. destruct (seed_tally_head n wire PosN) as [NE Head].
    eapply stage_link_executes_nonempty;[exact NE|exact Head|apply seed_count_exit_none|exact Seed|exact SuffixPath]. }
  exists first,rest,pad. split;[exact Trace|]. split;[|now split].
  intro a. unfold native_binary_specializer,suffix_then_count,count_then_publish,specializer_publish_exit.
  now rewrite !stage_next_lookup,Halt.
Qed.

Theorem native_binary_specializer_publishes : forall p bits,
  exists scratch,
    graph_computes (native_binary_specializer p) (witness_wire bits)
      (sealed_tape (encode_binary_input (literal_prefix_program p (1::witness_wire (rev bits))) []) scratch).
Proof.
  intros p bits. destruct (native_binary_specializer_cursor p bits) as
    (first & rest & pad & Trace & Halt & Rest & Out).
  set (out3 := Cursor (specializer_publish_exit p) [first] rest) in Trace |- *.
  destruct (cursor_steps_native _ _ _ 1%Z Trace eq_refl) as (z & Z & Path).
  exists pad,(encode_config (cursor_snapshot out3 z)). split;[exact Path|]. split.
  - rewrite graph_step_encode_rule_cases by exact Z.
    destruct rest as [|a rs];[contradiction|]. subst out3. cbn [cursor_snapshot snap_state snap_head]. now rewrite Halt.
  - unfold decode_output. rewrite decode_encode by exact Z.
    assert (Raw : tape_output (cursor_snapshot out3 z) = first::rest)
      by (unfold out3;destruct rest;[contradiction|reflexivity]).
    cbn [option_map]. now rewrite Raw,Out.
Qed.

Theorem native_binary_specializer_standard_parse : forall p bits,
  exists output scratch,
    graph_computes (native_binary_specializer p) (witness_wire bits) output /\
    strict_read_binary_query output =
      Some ((literal_prefix_program p (1::witness_wire (rev bits)), []), 2::scratch).
Proof.
  intros. destruct (native_binary_specializer_publishes p bits) as (scratch & Output).
  exists (sealed_tape
      (encode_binary_input (literal_prefix_program p (1::witness_wire (rev bits))) []) scratch),scratch.
  split;[exact Output|]. now apply strict_read_binary_query_exact.
Qed.
