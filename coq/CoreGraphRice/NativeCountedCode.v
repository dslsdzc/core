(* Remove the precomputed-header assumption. Given the rule tally and
   payload, the fixed passes generate both length fields and the fixed
   code bank. The old tally is retagged as inert rail before row emission. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM TMCode Graph GraphFacts GraphRewrite Simulation
  GraphDecider GraphCompleteness NativeLengthParser NativeRoundAssembler NativeTapeAssembly
  NativeTaggedCopy NativeUnaryCompare NativeResultLink NativeClosedSpecialization
  NativeWitnessEntry ProgramEncoding BinaryUniversal StrictBinaryOutput NativePublicOutput
  NativeProgramRowEmitter NativeProgramRowStream NativeProgramLength NativeCodeSuffix
  NativeCompilerStageLink NativeCodeAssembly NativeLiteralPrefix NativeObservationSeal.
Import ListNotations.
Unset Implicit Arguments.
Local Open Scope nat_scope.

Definition recycle_tally_scan :=
  [GraphRule 0 6 0 17 GoRight; GraphRule 0 8 1 17 GoLeft;
   GraphRule 1 17 1 17 GoLeft; GraphRule 1 9 2 8 GoLeft].
Definition seed_tally_script q := repeat (Motion 0 6 GoLeft) q ++ [Motion 0 9 GoRight].
Definition recycle_tally_exit q := 3+q.
Definition recycle_tally q := GraphProgram 0
  (recycle_tally_scan ++ script_rules 2 (recycle_tally_exit q) (seed_tally_script q)).
Ltac bank_hop m t := eapply cursor_steps_trans with (b:=m);[t|].
Ltac bank_nf := repeat (rewrite rev_app_distr || rewrite rev_involutive || rewrite <-app_assoc || cbn [app rev]).
Ltac bank_nf_in H := repeat (rewrite rev_app_distr in H || rewrite rev_involutive in H || rewrite <-app_assoc in H || cbn [app rev] in H).

Lemma tally_seed_exact : forall q suffix,
  eval_script (seed_tally_script q) ([],0::suffix) =
    Some ([9],unary_field q++suffix).
Proof.
  induction q;intros suffix; [reflexivity|].
  unfold seed_tally_script. cbn [repeat app eval_script script_tick read_cell write_cell
    move_head_dir Nat.eqb hd tl]. fold (seed_tally_script q).
  rewrite IHq. unfold unary_field. now rewrite repeat_push.
Qed.

Lemma recycle_tally_ready : forall q old trailer,
  cursor_steps (recycle_tally q) (Cursor 0 [9] (unary_field old++8::trailer))
    (Cursor (recycle_tally_exit q) [9] (unary_field q++8::repeat 17 (S old)++trailer)).
Proof.
  intros q old trailer.
  assert (Tag : forall n, Forall2 (fun a b => tR (recycle_tally q) 0 a 0 b)
    (unary_field n) (repeat 17 n)).
  { induction n;cbn [unary_field repeat];constructor;auto;reflexivity. }
  bank_hop (Cursor 0 (repeat 17 old++[9]) (8::trailer)) ltac:(
    pose proof (t_right_walk (recycle_tally q) 0 _ _ [9] (8::trailer) (Tag old)) as T;
    now rewrite rev_repeat in T).
  bank_hop (L 1 (repeat 17 old++[9]) (17::trailer)) ltac:(
    change (cursor_steps (recycle_tally q) (L 0 (8::repeat 17 old++[9]) trailer)
      (L 1 (repeat 17 old++[9]) (17::trailer)));
    apply (t_left (recycle_tally q));[intro E;apply app_eq_nil in E as [_ E];discriminate|reflexivity]).
  bank_hop (L 1 [9] (repeat 17 (S old)++trailer)) ltac:(
    pose proof (t_left_preserve (recycle_tally q) 1 (repeat 17 old) [9] (17::trailer)
      ltac:(discriminate) ltac:(apply forall_repeat_code;reflexivity)) as T;
    rewrite rev_repeat,repeat_push in T; exact T).
  assert (M : cursor_step (recycle_tally q) (L 1 [9] (repeat 17 (S old)++trailer)) =
    Some (Cursor 2 [] (0::8::repeat 17 (S old)++trailer))) by reflexivity.
  eapply cursor_more; [exact M|].
  eapply cursor_start_irrelevant with (p:=GraphProgram 2
    (recycle_tally_scan ++ script_rules 2 (recycle_tally_exit q) (seed_tally_script q)));[reflexivity|].
  exact (script_rules_execute (seed_tally_script q) 2 (recycle_tally_exit q)
    [] (0::8::repeat 17 (S old)++trailer) ([9],unary_field q++8::repeat 17 (S old)++trailer)
    recycle_tally_scan
    ltac:(unfold seed_tally_script;intro E;apply app_eq_nil in E as [_ E];discriminate)
    ltac:(intros r I;vm_compute in I;repeat (destruct I as [<-|I];[cbn [rule_state];lia|]);contradiction)
    (tally_seed_exact q (8::repeat 17 (S old)++trailer))).
Qed.

Lemma script_sources_lt_length : forall q finish script r,
  In r (script_rules q finish script) -> rule_state r < q+length script.
Proof.
  intros q finish script. revert q. induction script as [|m rest IH];intros q r I;[contradiction|].
  destruct rest as [|m' rest].
  - cbn [script_rules In] in I. destruct I as [<-|[]]. cbn [code_motion rule_state length]. lia.
  - cbn [script_rules In] in I. destruct I as [<-|I].
    + cbn [code_motion rule_state length]. lia.
    + pose proof (IH (S q) r I). cbn [length] in *. lia.
Qed.
Lemma recycle_exit_has_no_rule : forall q a,
  find_rule (graph_rules (recycle_tally q)) (recycle_tally_exit q) a = None.
Proof.
  intros. apply below_rules_none. intros r I.
  cbn [recycle_tally graph_rules] in I. apply in_app_or in I as [I|I].
  - vm_compute in I. unfold recycle_tally_exit.
    repeat (destruct I as [<-|I];[cbn [rule_state];lia|]);contradiction.
  - pose proof (script_sources_lt_length _ _ _ _ I) as H.
    unfold seed_tally_script in H. rewrite length_app,repeat_length in H.
    unfold recycle_tally_exit. cbn [length] in H. lia.
Qed.

Lemma static_appends_nonempty : forall alphabet fence suffix before old,
  ~In 0 alphabet -> ~In fence alphabet -> suffix<>[] ->
  Forall (fun a => In a alphabet) before -> Forall (fun a => In a alphabet) suffix ->
  cursor_steps (code_suffix_machine alphabet fence suffix)
    (Cursor 0 (fence::old) before) (Cursor (code_suffix_exit suffix) (fence::old) (before++suffix)).
Proof.
  intros alphabet fence suffix before old No0 NoFence N B F.
  destruct (rev suffix) as [|last rs] eqn:E.
  - apply (f_equal (@rev nat)) in E. rewrite rev_involutive in E. contradiction.
  - apply (f_equal (@rev nat)) in E. rewrite rev_involutive in E. cbn [rev] in E. subst suffix.
    apply Forall_app in F as [F _]. now apply code_suffix_appends.
Qed.

Definition fixed_rows_tags p :=
  tagged_values (flat_map encode_graph_rule
    (graph_rules p ++ [GraphRule (graph_sink p) 0 (S (graph_sink p)) 0 GoLeft])).
Definition start_tag_stage p := code_suffix_machine row_rail 9 (tagged_nat (graph_sink p)).
Definition count_end_suffix p := 7::fixed_rows_tags p.
Definition fixed_bank_stage p := code_suffix_machine row_rail 9 (count_end_suffix p).
Definition recycled_assembler p :=
  stage_link (recycle_tally (S (graph_sink p))) (recycle_tally_exit (S (graph_sink p))) [6;8] 9
    (code_assembler_loop (graph_start p)).
Definition counted_fixed_bank p :=
  stage_link (fixed_bank_stage p) (code_suffix_exit (count_end_suffix p)) [6;8] 9 (recycled_assembler p).
Definition counted_copy p :=
  stage_link copy_tally_machine 4 [6;8] 9 (counted_fixed_bank p).
Definition counted_start_field p :=
  stage_link (start_tag_stage p) (code_suffix_exit (tagged_nat (graph_sink p))) [6;8] 9 (counted_copy p).
Definition counted_code_passes p :=
  stage_link length_header_machine 14 [6;8] 9 (counted_start_field p).

Definition counted_initial_bank p bits :=
  unary_field (specialized_rule_count p bits) ++ 8::witness_wire (rev bits)++[12;6;6].
Definition prepared_counted_header p bits :=
  tagged_nat (2+5*specialized_rule_count p bits) ++ tagged_nat (graph_sink p) ++
  tagged_nat (specialized_rule_count p bits) ++ fixed_rows_tags p.

Lemma native_length_stop_none : forall a,
  find_rule (graph_rules length_header_machine) 14 a = None.
Proof.
  intro a. apply below_rules_none. intros r I. vm_compute in I.
  repeat (destruct I as [<-|I];[cbn [rule_state];lia|]);contradiction.
Qed.

Lemma counted_header_matches_reference : forall p bits,
  prepared_counted_header p bits = tagged_prepared_bank p bits.
Proof.
  intros. unfold prepared_counted_header,tagged_prepared_bank,specialized_code_header,specialized_fixed_prefix,
    fixed_rows_tags.
  assert (N : forall n, tagged_nat n = map tag_code_bit (wire_nat n)).
  { intro n. unfold tagged_nat,wire_nat. rewrite map_app,map_repeat. reflexivity. }
  assert (Ns : forall xs, tagged_values xs = map tag_code_bit (wire_nats xs)).
  { induction xs;[reflexivity|]. cbn [tagged_values flat_map wire_nats]. fold (tagged_values xs).
    now rewrite map_app,<-N,<-IHxs. }
  rewrite !map_app,!N,Ns. bank_nf. reflexivity.
Qed.

Lemma literal_payload_rail : forall bs,
  row_rail_ok (witness_wire bs).
Proof.
  intros. eapply Forall_impl;[|apply witness_wire_nonzero].
  intros a [-> | ->];unfold row_cross,row_rail;simpl;tauto.
Qed.
Lemma row_rail_excludes_zero_fence : ~ In 0 row_rail /\ ~ In 9 row_rail.
Proof. unfold row_rail;simpl;intuition discriminate. Qed.

Lemma tally_head_ok : forall q tail,
  unary_field q++8::tail <> [] /\ In (hd 0 (unary_field q++8::tail)) [6;8].
Proof. intros [|q] tail;cbn [unary_field repeat app hd];split;
  [discriminate|simpl;tauto|discriminate|simpl;tauto]. Qed.

Definition counted_publish_exit p :=
  stage_offset length_header_machine 14 +
  (stage_offset (start_tag_stage p) (code_suffix_exit (tagged_nat (graph_sink p))) +
  (stage_offset copy_tally_machine 4 +
  (stage_offset (fixed_bank_stage p) (code_suffix_exit (count_end_suffix p)) +
  (stage_offset (recycle_tally (S (graph_sink p))) (recycle_tally_exit (S (graph_sink p))) +
    code_loop_exit (graph_start p))))).

Theorem native_counted_passes_publish_code : forall p bits,
  exists first rest scratch,
    cursor_steps (counted_code_passes p) (Cursor 0 [9] (counted_initial_bank p bits))
      (Cursor (counted_publish_exit p) [first] rest) /\
    (forall a, find_rule (graph_rules (counted_code_passes p)) (counted_publish_exit p) a = None) /\
    rest<>[] /\ first::rest =
    sealed_tape (encode_binary_input (literal_prefix_program p (1::witness_wire bits)) []) scratch.
Proof.
  intros p bits.
  set (r := specialized_rule_count p bits).
  set (q := S (graph_sink p)).
  set (word := witness_wire (rev bits)).
  set (orig := unary_field r++8::word++[12;6;6]).
  set (length_tag := tagged_nat (2+5*r)).
  set (start_tag := tagged_nat (graph_sink p)).
  set (bank1 := word++12::length_tag).
  set (bank2 := bank1++start_tag).
  set (bank3 := bank2++unary_field r).
  set (bank4 := bank3++count_end_suffix p).
  set (ready := unary_field q++8::repeat 17 (S r)++bank4).
  destruct row_rail_excludes_zero_fence as [NoZero NoFence].
  assert (Tail : row_rail_ok (word++[12])).
  { apply Forall_app. split;[apply literal_payload_rail|constructor;[unfold row_cross,row_rail;simpl;tauto|constructor]]. }
  assert (H1 : row_rail_ok bank1).
  { unfold bank1,length_tag. change (row_rail_ok (word++[12]++tagged_nat (2+5*r))).
    apply Forall_app. split;[apply literal_payload_rail|].
    constructor;[unfold row_cross,row_rail;simpl;tauto|apply row_tagged_nat_ok]. }
  assert (H2 : row_rail_ok bank2).
  { unfold bank2,start_tag. apply Forall_app. split;[exact H1|apply row_tagged_nat_ok]. }
  assert (H3 : row_rail_ok bank3).
  { unfold bank3. apply Forall_app. split;[exact H2|apply row_field_ok]. }
  assert (Z : forall bank, row_rail_ok bank -> Forall (fun a => In a row_rail) (unary_field r++8::bank)).
  { intros bank OK. apply Forall_app. split;[apply row_field_ok|].
    constructor;[unfold row_cross,row_rail;simpl;tauto|exact OK]. }
  assert (L : cursor_steps length_header_machine (Cursor 0 [9] orig)
    (Cursor 14 [9] (unary_field r++8::bank1))).
  { pose proof (native_length_appends_outer_header r (word++[12]) Tail) as L.
    unfold orig,bank1,length_tag. bank_nf_in L. exact L. }
  assert (A : cursor_steps (start_tag_stage p) (Cursor 0 [9] (unary_field r++8::bank1))
    (Cursor (code_suffix_exit start_tag) [9] (unary_field r++8::bank2))).
  { pose proof (static_appends_nonempty row_rail 9 start_tag (unary_field r++8::bank1) []
      NoZero NoFence ltac:(unfold start_tag,tagged_nat;intro E;apply app_eq_nil in E as [_ E];discriminate)
      (Z _ H1) (row_tagged_nat_ok _)) as T.
    unfold bank2. bank_nf_in T. exact T. }
  pose proof (copy_tally_out r bank2 H2) as Copy.
  assert (FixedTags : tags_ok (count_end_suffix p)).
  { unfold count_end_suffix,fixed_rows_tags. constructor;[simpl;auto|apply tags_of_values]. }
  assert (A4 : cursor_steps (fixed_bank_stage p) (Cursor 0 [9] (unary_field r++8::bank3))
    (Cursor (code_suffix_exit (count_end_suffix p)) [9] (unary_field r++8::bank4))).
  { pose proof (static_appends_nonempty row_rail 9 (count_end_suffix p) (unary_field r++8::bank3) []
      NoZero NoFence ltac:(discriminate) (Z _ H3) (tags_rail_ok _ FixedTags)) as T.
    unfold bank4. bank_nf_in T. exact T. }
  pose proof (recycle_tally_ready q r bank4) as Re.
  assert (Bank : bank4 = word++12::tagged_prepared_bank p bits).
  { unfold bank4,bank3,bank2,bank1,count_end_suffix.
    rewrite <- counted_header_matches_reference.
    unfold length_tag,start_tag,prepared_counted_header,tagged_nat,unary_field,r.
    bank_nf. reflexivity. }
  destruct (native_code_loop_publishes q (S r) (graph_start p) (rev bits) (tagged_prepared_bank p bits)
    (tag_code_has_tags _) (prepared_bank_nonempty p bits)) as (first & rest & scratch & Rows & Halt & NE & Out).
  set (halt := code_loop_exit (graph_start p)).
  assert (Rows' : cursor_steps (code_assembler_loop (graph_start p)) (Cursor 1001 [9] ready) (Cursor halt [first] rest)).
  { unfold ready. rewrite Bank. unfold stream_bank. fold word. exact Rows. }
  set (rec_out := offset_cursor (stage_offset (recycle_tally q) (recycle_tally_exit q)) (Cursor halt [first] rest)).
  assert (Rec : cursor_steps (recycled_assembler p) (Cursor 0 [9] (unary_field r++8::bank4)) rec_out).
  { unfold recycled_assembler,rec_out. fold q.
    destruct (tally_head_ok q (repeat 17 (S r)++bank4)) as [NO H].
    eapply stage_link_executes_nonempty;[exact NO|exact H|apply recycle_exit_has_no_rule|exact Re|exact Rows']. }
  set (fix_out := offset_cursor (stage_offset (fixed_bank_stage p) (code_suffix_exit (count_end_suffix p))) rec_out).
  assert (Fix : cursor_steps (counted_fixed_bank p) (Cursor 0 [9] (unary_field r++8::bank3)) fix_out).
  { unfold counted_fixed_bank,fix_out. destruct (tally_head_ok r bank4) as [NO H].
    eapply stage_link_executes_nonempty;[exact NO|exact H|apply code_suffix_exit_no_rule|exact A4|exact Rec]. }
  set (copy_out := offset_cursor (stage_offset copy_tally_machine 4) fix_out).
  assert (Copy' : cursor_steps (counted_copy p) (Cursor 0 [9] (unary_field r++8::bank2)) copy_out).
  { unfold counted_copy,copy_out. destruct (tally_head_ok r bank3) as [NO H].
    eapply stage_link_executes_nonempty;[exact NO|exact H|apply tally_stop_none| |exact Fix].
    now exact Copy. }
  set (start_out := offset_cursor (stage_offset (start_tag_stage p) (code_suffix_exit start_tag)) copy_out).
  assert (Start : cursor_steps (counted_start_field p) (Cursor 0 [9] (unary_field r++8::bank1)) start_out).
  { unfold counted_start_field,start_out. destruct (tally_head_ok r bank2) as [NO H].
    eapply stage_link_executes_nonempty;[exact NO|exact H|apply code_suffix_exit_no_rule|exact A|exact Copy']. }
  set (output := offset_cursor (stage_offset length_header_machine 14) start_out).
  exists first,rest,scratch. change (counted_publish_exit p) with (cur_state output).
  split.
  - unfold counted_code_passes,output. destruct (tally_head_ok r bank1) as [NO H].
    eapply stage_link_executes_nonempty;[exact NO|exact H|apply native_length_stop_none|exact L|exact Start].
  - split.
    + intro sym. unfold counted_code_passes,output,start_out,copy_out,fix_out,rec_out,offset_cursor.
      cbn [cur_state]. do 5 apply stage_link_shifted_exit. exact (Halt sym).
    + split;[exact NE|].
      rewrite Out. f_equal.
      unfold code_finish_block,finish_row,q.
      rewrite !map_app,prepared_bank_has_prefix,tag_to_wire,length_rev,literal_specializer_standard_code.
      unfold specialized_fixed_finish. cbn [map bit_of_tag]. bank_nf. reflexivity.
Qed.
