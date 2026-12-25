(* Complete byte publication for a fixed skeleton, from a prepared bank.
   The header and fixed base rows in the initial bank remain a separate
   obligation. This machine emits all dynamic rows, generates the final
   jump using the live counter, and physically publishes the code. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM TMCode Graph GraphFacts GraphRewrite Simulation GraphDecider
  GraphCompleteness NativeLengthParser NativeRoundAssembler NativeTapeAssembly
  NativeTaggedCopy NativeResultLink NativeUnaryCompare NativePublicOutput
  NativeWitnessEntry ProgramEncoding BinaryUniversal StrictBinaryOutput
  NativeClosedSpecialization NativeLiteralPrefix NativeProgramRowEmitter NativeProgramRowStream
  NativeCodeSuffix NativeCompilerStageLink NativeWindowPublish NativeObservationSeal NativePublicWait.
Import ListNotations.
Unset Implicit Arguments.
Local Open Scope nat_scope.

Ltac code_ok := vm_compute;reflexivity.
Ltac code_nf := repeat (rewrite rev_app_distr || rewrite rev_involutive || rewrite <-app_assoc || cbn [app rev]).
Ltac code_nf_in H := repeat (rewrite rev_app_distr in H || rewrite rev_involutive in H ||
  rewrite <-app_assoc in H || cbn [app rev]).
Ltac code_hop m t := eapply cursor_steps_trans with (b:=m);[t|].
Ltac code_case A := unfold row_cross,row_rail in A; cbn in A;
  repeat (destruct A as [<-|A];[code_ok|]);contradiction.

Definition copy_tally_machine := GraphProgram 0 (row_copy_phase 0 4).
Lemma copy_tally_out : forall q prior,
  row_rail_ok prior ->
  cursor_steps copy_tally_machine
    (Cursor 0 [9] (unary_field q++8::prior))
    (Cursor 4 [9] (unary_field q++8::prior++unary_field q)).
Proof.
  intros q prior P.
  assert (Tally : Forall (fun a => a=6) (unary_field q)).
  { induction q;cbn [unary_field repeat];auto. }
  assert (Rail : row_rail_ok (8::prior)) by
    (constructor;[unfold row_cross,row_rail;simpl;tauto|exact P]).
  pose proof (@t_window_copies copy_tally_machine 0 2 10 (fun _ => 1)
    (fun a => a=6) row_cross
    ltac:(intros a ->;unfold row_cross,row_rail;simpl;tauto)
    ltac:(intros a ->;code_ok)
    ltac:(intros a x -> X;code_case X)
    ltac:(intros a X;code_case X)
    ltac:(intros a ->;code_ok)
    ltac:(code_ok)
    (unary_field q) (8::prior) [] [9] Tally Rail (Forall_nil _)) as T.
  rewrite !app_nil_r in T. unfold unary_field in T. rewrite repeat_length in T.
  eapply cursor_steps_trans;[exact T|].
  code_hop (L 3 (repeat 10 q++[9]) (8::prior++unary_field q)) ltac:(
    change (cursor_steps copy_tally_machine (L 0 (8::repeat 10 q++[9]) (prior++unary_field q))
      (L 3 (repeat 10 q++[9]) (8::prior++unary_field q)));
    apply (t_left copy_tally_machine);[intro E;apply app_eq_nil in E as [_ E];discriminate|code_ok]).
  assert (Re : forall n, Forall2 (fun a b => tL copy_tally_machine 3 a 3 b)
    (repeat 10 n) (unary_field n)).
  { induction n;cbn [unary_field repeat];[constructor|]. constructor;[code_ok|exact IHn]. }
  pose proof (t_left_walk copy_tally_machine 3 (repeat 10 q) (unary_field q) [9]
    (8::prior++unary_field q) ltac:(discriminate) (Re q)) as W.
  unfold unary_field in W. rewrite rev_repeat in W. fold (unary_field q) in W.
  eapply cursor_steps_trans;[exact W|]. apply (t_right copy_tally_machine);code_ok.
Qed.

Definition code_rewind :=
  GraphProgram 0
    ([GraphRule 0 6 1 6 GoLeft; GraphRule 0 7 1 7 GoLeft;
      GraphRule 1 9 2 9 GoRight] ++ copy_walk 1 GoLeft [6;8;12;17]).
Definition code_landmarks :=
  GraphProgram 0
    ([GraphRule 0 6 1 6 GoLeft; GraphRule 0 8 1 8 GoLeft;
      GraphRule 1 9 2 1 GoRight; GraphRule 2 12 3 4 GoRight;
      GraphRule 3 6 3 7 GoRight; GraphRule 3 7 3 6 GoRight;
      GraphRule 3 5 4 5 GoLeft; GraphRule 4 4 5 4 GoRight]
     ++ copy_walk 2 GoRight [6;8;17] ++ copy_walk 4 GoLeft [6;7]).


Lemma code_rewind_to_tally : forall a rest q n,
  In a [6;7] ->
  cursor_steps code_rewind
    (Cursor 0 (12::rev (stream_scan_prefix q n)++[9]) (a::rest))
    (Cursor 2 [9] (stream_scan_prefix q n++12::a::rest)).
Proof.
  intros a rest q n A.
  code_hop (L 1 (12::rev (stream_scan_prefix q n)++[9]) (a::rest)) ltac:(
    change (cursor_steps code_rewind (L 0 (a::12::rev (stream_scan_prefix q n)++[9]) rest)
      (L 1 (12::rev (stream_scan_prefix q n)++[9]) (a::rest)));
    apply (t_left code_rewind);[discriminate|destruct A as [<-|[<-|[]]];code_ok]).
  code_hop (L 1 (rev (stream_scan_prefix q n)++[9]) (12::a::rest)) ltac:(
    apply (t_left code_rewind);[intro E;apply app_eq_nil in E as [_ E];discriminate|code_ok]).
  code_hop (L 1 [9] (stream_scan_prefix q n++12::a::rest)) ltac:(
    apply (t_rewind_same code_rewind);[discriminate|];
    unfold stream_scan_prefix;apply Forall_app;split;
     [induction q;cbn [unary_field repeat];[constructor|constructor;[code_ok|assumption]]|
      constructor;[code_ok|];induction n;cbn [repeat];[constructor|constructor;[code_ok|assumption]]]).
  apply (t_right code_rewind). code_ok.
Qed.

Lemma code_landmarks_ready : forall q n block,
  cursor_steps code_landmarks
    (Cursor 0 [9] (stream_scan_prefix q n++12::block))
    (Cursor 3 (4::rev (stream_scan_prefix q n)++[1]) block).
Proof.
  intros q n block.
  code_hop (L 1 [9] (stream_scan_prefix q n++12::block)) ltac:(
    destruct q;unfold stream_scan_prefix;cbn [unary_field repeat app];
    (apply (t_left code_landmarks);[discriminate|code_ok])).
  code_hop (Cursor 2 [1] (stream_scan_prefix q n++12::block)) ltac:(
    apply (t_right code_landmarks);code_ok).
  code_hop (Cursor 2 (rev (stream_scan_prefix q n)++[1]) (12::block)) ltac:(
    apply (t_seek_same code_landmarks);
    unfold stream_scan_prefix;apply Forall_app;split;
     [induction q;cbn [unary_field repeat];[constructor|constructor;[code_ok|assumption]]|
      constructor;[code_ok|];induction n;cbn [repeat];[constructor|constructor;[code_ok|assumption]]]).
  apply (t_right code_landmarks). code_ok.
Qed.

Definition last_rule_suffix finish := [7;7]++tagged_nat finish++[6;7;7;7].
Lemma last_rule_suffix_ok : forall finish, row_rail_ok (last_rule_suffix finish).
Proof.
  intro finish. unfold last_rule_suffix. cbn [app].
  assert (S : row_cross 7) by (unfold row_cross,row_rail;simpl;tauto).
  assert (B : row_cross 6) by (unfold row_cross,row_rail;simpl;tauto).
  constructor;[exact S|]. constructor;[exact S|].
  apply Forall_app. split;[apply row_tagged_nat_ok|].
  repeat (constructor;[assumption|]). constructor.
Qed.
Lemma last_rule_fields : forall q finish,
  unary_field q++last_rule_suffix finish =
    tagged_values (encode_graph_rule (GraphRule q 0 finish 1 GoLeft))++[7].
Proof.
  intros. unfold last_rule_suffix,unary_field,tagged_values,encode_graph_rule,tagged_nat,encode_direction.
  cbn [rule_state rule_symbol rule_next_state rule_write_symbol rule_direction flat_map repeat].
  code_nf. unfold tagged_nat. code_nf. reflexivity.
Qed.

Definition retag_code a := publish_byte (bit_of_tag a).
Lemma retag_more_valid : forall a, In a [6;7] -> In (retag_code a) [6;7].
Proof. intros a [<-|[<-|[]]];vm_compute;tauto. Qed.

Lemma code_landmarks_ready_binary : forall q n block,
  tags_ok block ->
  cursor_steps code_landmarks
    (Cursor 0 [9] (stream_scan_prefix q n++12::block++[5]))
    (Cursor 5 (4::rev (stream_scan_prefix q n)++[1]) (map retag_code block++[5])).
Proof.
  intros q n block B. set (left := rev (stream_scan_prefix q n)++[1]).
  code_hop (Cursor 3 (4::left) (block++[5])) ltac:(unfold left;apply code_landmarks_ready).
  assert (F : Forall2 (fun a b => tR code_landmarks 3 a 3 b) block (map retag_code block)).
  { induction B as [|a block A B IH];cbn [map];[constructor|].
    constructor;[destruct A as [<-|[<-|[]]];code_ok|exact IH]. }
  code_hop (Cursor 3 (rev (map retag_code block)++4::left) [5])
    ltac:(now apply (t_right_walk code_landmarks)).
  code_hop (L 4 (rev (map retag_code block)++4::left) [5]) ltac:(
    change (cursor_steps code_landmarks (L 3 (5::rev (map retag_code block)++4::left) [])
      (L 4 (rev (map retag_code block)++4::left) [5]));
    apply (t_left code_landmarks);[intro E;apply app_eq_nil in E as [_ E];discriminate|code_ok]).
  code_hop (L 4 (4::left) (map retag_code block++[5])) ltac:(
    apply (t_rewind_same code_landmarks);[discriminate|];
    apply Forall_map; eapply Forall_impl;[|exact B];
    intros a A;apply retag_more_valid in A;destruct A as [<-|[<-|[]]];code_ok).
  apply (t_right code_landmarks). code_ok.
Qed.

Lemma forall_repeat_code : forall (P : nat -> Prop) a n, P a -> Forall P (repeat a n).
Proof. intros P a n H. induction n;cbn;constructor;assumption. Qed.

Lemma stream_rail_ok : forall q n,
  row_rail_ok (stream_scan_prefix q n).
Proof.
  intros q n. unfold stream_scan_prefix. apply Forall_app. split;[apply row_field_ok|].
  constructor;[unfold row_cross,row_rail;simpl;tauto|].
  apply forall_repeat_code. unfold row_cross,row_rail;simpl;tauto.
Qed.
Lemma stream_rail_crosses_publish : forall q n,
  Forall (fun a => 1<a /\ a<32) (rev (stream_scan_prefix q n)).
Proof.
  intros q n. apply Forall_rev. unfold stream_scan_prefix.
  apply Forall_app. split.
  - unfold unary_field. apply forall_repeat_code. cbn;lia.
  - constructor;[cbn;lia|apply forall_repeat_code;cbn;lia].
Qed.

Lemma rewind_stop_none : forall a, find_rule (graph_rules code_rewind) 2 a = None.
Proof.
  intro a. apply below_rules_none. intros r I. vm_compute in I.
  repeat (destruct I as [<-|I];[cbn [rule_state];lia|]);contradiction.
Qed.
Lemma landmarks_stop_none : forall a, find_rule (graph_rules code_landmarks) 5 a = None.
Proof.
  intro a. apply below_rules_none. intros r I. vm_compute in I.
  repeat (destruct I as [<-|I];[cbn [rule_state];lia|]);contradiction.
Qed.
Lemma tally_stop_none : forall a, find_rule (graph_rules copy_tally_machine) 4 a = None.
Proof.
  intro a. apply below_rules_none. intros r I. vm_compute in I.
  repeat (destruct I as [<-|I];[cbn [rule_state];lia|]);contradiction.
Qed.
Lemma tags_rail_ok : forall xs, tags_ok xs -> row_rail_ok xs.
Proof. intros xs F. eapply Forall_impl;[|exact F]. intros a [<-|[<-|[]]];unfold row_cross,row_rail;simpl;tauto. Qed.
Lemma tags_of_values : forall xs, tags_ok (tagged_values xs).
Proof. apply tagged_bits. Qed.
Lemma bit_in_alphabet : forall x, In (bit_of_tag x) [0;1].
Proof. intros. unfold bit_of_tag. destruct (x=?6);simpl;auto. Qed.

Definition code_suffix_stage finish :=
  code_suffix_machine row_rail 9 (last_rule_suffix finish++[5]).
Definition code_finish_landmarks :=
  stage_link code_landmarks 5 [6;7] 4 (publish_machine 32).
Definition code_finish_suffix finish :=
  stage_link (code_suffix_stage finish) (code_suffix_exit (last_rule_suffix finish++[5]))
    [6;8] 9 code_finish_landmarks.
Definition code_finish_tally finish :=
  stage_link copy_tally_machine 4 [6;8] 9 (code_finish_suffix finish).
Definition code_finish_rewind finish :=
  stage_link code_rewind 2 [6;8] 9 (code_finish_tally finish).
Definition code_assembler finish :=
  stage_link native_row_stream 1010 [6;7] 12 (code_finish_rewind finish).

Definition finish_row (q finish : nat) := GraphRule q 0 finish 1 GoLeft.
Definition code_finish_block code q finish :=
  code ++ tagged_values (encode_graph_rule (finish_row q finish)) ++ [7].

Lemma stream_head_nonempty : forall q n tail,
  stream_scan_prefix q n++12::tail <> [] /\
  In (hd 0 (stream_scan_prefix q n++12::tail)) [6;8].
Proof.
  intros [|q] n tail;unfold stream_scan_prefix;cbn [unary_field repeat app hd];split;
    [discriminate|simpl;tauto|discriminate|simpl;tauto].
Qed.
Lemma tags_head_in : forall block, tags_ok block -> block<>[] -> In (hd 0 block) [6;7].
Proof. intros [|a rest] B N;[contradiction|now inversion B]. Qed.
Lemma code_finish_block_tags : forall code q finish,
  tags_ok code -> tags_ok (code_finish_block code q finish).
Proof.
  intros code q finish H. unfold code_finish_block.
  apply Forall_app;split;[exact H|]. apply Forall_app;split;[apply tags_of_values|].
  constructor;[simpl;auto|constructor].
Qed.
Lemma all_code_payload_left : forall tags,
  tags_ok tags -> Forall (fun a => publish_byte a<32) (map bit_of_tag tags).
Proof.
  intros tags H. apply Forall_map. eapply Forall_impl;[|exact H].
  intros a [<-|[<-|[]]];compute;lia.
Qed.

Lemma publisher_halt_locally : forall a, find_rule (graph_rules (publish_machine 32)) 12 a = None.
Proof. apply publisher_state_twelve_has_no_rule. Qed.

Definition code_finish_exit finish :=
  stage_offset code_rewind 2 +
  (stage_offset copy_tally_machine 4 +
  (stage_offset (code_suffix_stage finish) (code_suffix_exit (last_rule_suffix finish++[5])) +
  (stage_offset code_landmarks 5 + 12))).

Theorem code_finish_publishes : forall q n finish code,
  tags_ok code -> code<>[] ->
  exists first rest padding,
    cursor_steps (code_finish_rewind finish)
      (Cursor 0 (12::rev (stream_scan_prefix q n)++[9]) code)
      (Cursor (code_finish_exit finish) [first] rest) /\
    (forall a, find_rule (graph_rules (code_finish_rewind finish)) (code_finish_exit finish) a = None) /\
    rest<>[] /\
    first::rest = sealed_tape (map bit_of_tag (code_finish_block code q finish)) padding.
Proof.
  intros q n finish [|a code] Tags N;[contradiction|].
  set (pref := stream_scan_prefix q n).
  set (block := code_finish_block (a::code) q finish).
  assert (B : tags_ok block) by (unfold block;now apply code_finish_block_tags).
  assert (P : row_rail_ok (repeat 17 n++12::a::code)).
  { apply Forall_app;split.
    - apply forall_repeat_code;unfold row_cross,row_rail;simpl;tauto.
    - constructor;[unfold row_cross,row_rail;simpl;tauto|now apply tags_rail_ok]. }
  pose proof (code_rewind_to_tally a code q n ltac:(now inversion Tags)) as R.
  pose proof (copy_tally_out q (repeat 17 n++12::a::code) P) as C.
  unfold stream_scan_prefix in pref. fold pref in C.
  assert (CE : cursor_steps copy_tally_machine (Cursor 0 [9] (pref++12::a::code))
     (Cursor 4 [9] (pref++12::(a::code)++unary_field q))).
  { unfold pref. code_nf. code_nf_in C. exact C. }
  set (pre := pref++12::(a::code)++unary_field q).
  assert (Pre : row_rail_ok pre).
  { unfold pre. apply Forall_app;split;[apply stream_rail_ok|].
    constructor;[unfold row_cross,row_rail;simpl;tauto|].
    apply Forall_app;split;[now apply tags_rail_ok|apply row_field_ok]. }
  pose proof (code_suffix_appends row_rail 9 (last_rule_suffix finish) [] pre
     ltac:(unfold row_rail;simpl;intuition discriminate)
     ltac:(unfold row_rail;simpl;intuition discriminate)
     Pre (last_rule_suffix_ok finish) 5) as S.
  assert (SE : cursor_steps (code_suffix_stage finish) (Cursor 0 [9] pre)
    (Cursor (code_suffix_exit (last_rule_suffix finish++[5])) [9] (pref++12::block++[5]))).
  { unfold code_suffix_stage,block,code_finish_block,finish_row,pre. rewrite <- last_rule_fields.
     unfold pre in S. code_nf. repeat (progress (cbn [app] in S) || rewrite <- app_assoc in S). exact S. }
  pose proof (code_landmarks_ready_binary q n block B) as L.
  destruct (publish_places_exact_strict_prefix 32 [] (map bit_of_tag block)
    (rev pref) [] ltac:(lia) ltac:(cbn [app]; now apply all_code_payload_left)
    (stream_rail_crosses_publish q n)) as (first & rest & padding & Pub & NE & Output).
  assert (Pub' : cursor_steps (publish_machine 32)
      (Cursor 0 (4::rev pref++[1]) (map retag_code block++[5]))
      (Cursor 12 [first] rest)).
  { unfold retag_code. now rewrite map_map in Pub. }
  assert (TagB : Forall (fun x => In x [6;7]) (map retag_code block)).
  { apply Forall_map. eapply Forall_impl;[|exact B]. intros;now apply retag_more_valid. }
  assert (TagNE : map retag_code block++[5]<>[]).
  { intro E. apply app_eq_nil in E as [_ E]. discriminate. }
  assert (HeadB : In (hd 0 (map retag_code block++[5])) [6;7]).
  { destruct (map retag_code block) as [|b bs] eqn:Bk.
    - apply map_eq_nil in Bk. unfold block,code_finish_block in Bk. discriminate.
    - cbn [app hd]. now inversion TagB. }
  set (out := offset_cursor (stage_offset code_landmarks 5) (Cursor 12 [first] rest)).
  assert (LP : cursor_steps code_finish_landmarks (Cursor 0 [9] (pref++12::block++[5])) out).
  { unfold code_finish_landmarks,out. eapply stage_link_executes_nonempty;
      [exact TagNE|exact HeadB|apply landmarks_stop_none|exact L|exact Pub']. }
  set (o1 := offset_cursor
    (stage_offset (code_suffix_stage finish) (code_suffix_exit (last_rule_suffix finish++[5]))) out).
  assert (SP : cursor_steps (code_finish_suffix finish) (Cursor 0 [9] pre) o1).
  { unfold code_finish_suffix,o1. destruct (stream_head_nonempty q n (block++[5])) as [N' H'].
    eapply stage_link_executes_nonempty;
      [exact N'|exact H'|apply code_suffix_exit_no_rule|exact SE|exact LP]. }
  set (o2 := offset_cursor (stage_offset copy_tally_machine 4) o1).
  assert (CP : cursor_steps (code_finish_tally finish) (Cursor 0 [9] (pref++12::a::code)) o2).
  { unfold code_finish_tally,o2. destruct (stream_head_nonempty q n ((a::code)++unary_field q)) as [N' H'].
    eapply stage_link_executes_nonempty;
      [exact N'|exact H'|apply tally_stop_none|exact CE|exact SP]. }
  set (o3 := offset_cursor (stage_offset code_rewind 2) o2).
  assert (RP : cursor_steps (code_finish_rewind finish)
      (Cursor 0 (12::rev pref++[9]) (a::code)) o3).
  { unfold code_finish_rewind,o3. destruct (stream_head_nonempty q n (a::code)) as [N' H'].
    eapply stage_link_executes_nonempty;
      [exact N'|exact H'|apply rewind_stop_none|exact R|exact CP]. }
  exists first,rest,padding. change (code_finish_exit finish) with (cur_state o3).
  split; [exact RP|]. split.
  - intro symbol. unfold code_finish_rewind,o3,code_finish_tally,o2,code_finish_suffix,o1,
      code_finish_landmarks,out,offset_cursor. cbn [cur_state].
    repeat apply stage_link_shifted_exit. apply publisher_halt_locally.
  - split;[exact NE|]. cbn [rev app] in Output. rewrite Output. unfold sealed_tape.
    assert (Bits : forall x, clamp_bit (bit_of_tag x) = bit_of_tag x)
      by (intro x;unfold bit_of_tag,clamp_bit;now destruct (x=?6)).
    rewrite map_map. f_equal. apply map_ext. exact Bits.
Qed.

Definition tag_code_bit a := if a =? 0 then 7 else 6.
Definition tagged_prepared_bank p bits :=
  map tag_code_bit (specialized_code_header p bits ++ specialized_fixed_prefix p).
Definition prepared_assembly_input p bits :=
  row_stream_input (S (graph_sink p)) (rev bits) (tagged_prepared_bank p bits).

Lemma tag_code_can_decode : forall xs,
  Forall (fun a => In a [0;1]) xs ->
  map bit_of_tag (map tag_code_bit xs) = xs.
Proof.
  intros xs H. induction H as [|a xs A H IH];[reflexivity|].
  cbn [map]. rewrite IH. destruct A as [<-|[<-|[]]];reflexivity.
Qed.
Lemma tag_code_has_tags : forall xs, tags_ok (map tag_code_bit xs).
Proof.
  induction xs as [|a xs IH];cbn [map];[constructor|].
  constructor;[unfold tag_code_bit;destruct (a=?0);simpl;auto|exact IH].
Qed.
Lemma wire_nat_is_bits : forall n, Forall (fun a => In a [0;1]) (wire_nat n).
Proof.
  intro n. unfold wire_nat. apply Forall_app. split;
    [apply forall_repeat_code;simpl;auto|constructor;[simpl;auto|constructor]].
Qed.
Lemma wire_nats_are_bits : forall xs, Forall (fun a => In a [0;1]) (wire_nats xs).
Proof.
  induction xs;cbn [wire_nats];[constructor|].
  apply Forall_app. split;[apply wire_nat_is_bits|assumption].
Qed.
Lemma prepared_bank_has_prefix : forall p bits,
  map bit_of_tag (tagged_prepared_bank p bits) =
    specialized_code_header p bits ++ specialized_fixed_prefix p.
Proof.
  intros p bits. unfold tagged_prepared_bank. apply tag_code_can_decode,Forall_app.
  split;[|unfold specialized_fixed_prefix;apply wire_nats_are_bits].
  unfold specialized_code_header. apply Forall_app. split;[apply wire_nat_is_bits|].
  apply Forall_app. split;apply wire_nat_is_bits.
Qed.
Lemma prepared_bank_nonempty : forall p bits, tagged_prepared_bank p bits <> [].
Proof.
  intros. unfold tagged_prepared_bank. intro E. apply map_eq_nil in E.
  apply app_eq_nil in E as [E _]. unfold specialized_code_header in E.
  apply app_eq_nil in E as [E _]. unfold wire_nat in E.
  apply app_eq_nil in E as [_ E]. discriminate.
Qed.

Theorem native_assembler_from_prepared_bank : forall p bits,
  exists scratch,
    graph_computes (code_assembler (graph_start p)) (prepared_assembly_input p bits)
      (sealed_tape (encode_binary_input (literal_prefix_program p (1::witness_wire bits)) []) scratch).
Proof.
  intros p bits. set (q := S (graph_sink p)).
  set (prior := tagged_prepared_bank p bits).
  set (body := prior++stream_literal_tags q (rev bits)).
  set (finalq := q+length (rev bits)).
  set (n := length (rev bits)).
  assert (P : tags_ok prior) by (unfold prior,tagged_prepared_bank;apply tag_code_has_tags).
  assert (B : tags_ok body) by (unfold body;apply Forall_app;split;
    [exact P|unfold stream_literal_tags;apply tags_of_values]).
  assert (NE : body<>[]) by (unfold body;intro E;apply app_eq_nil in E as [E _];
    unfold prior in E;exact (prepared_bank_nonempty p bits E)).
  pose proof (t_right native_row_stream 1000 0 1001 9 [] (prepared_assembly_input p bits)
    ltac:(code_ok)) as Boot.
  pose proof (row_stream_emits_all (rev bits) q 0 prior (tags_rail_ok _ P)) as Loop.
  destruct (code_finish_publishes finalq n (graph_start p) body B NE)
    as (first & rest & pad & Pub & Stop & OutNE & Out).
  set (halt := code_finish_exit (graph_start p)).
  assert (Lead : cursor_steps native_row_stream (Cursor 1000 [] (0::prepared_assembly_input p bits))
    (Cursor 1010 (12::rev (stream_scan_prefix finalq n)++[9]) body)).
  { eapply cursor_steps_trans;[exact Boot|]. cbn [Nat.add] in Loop. exact Loop. }
  pose proof (stage_link_executes_nonempty native_row_stream 1010 [6;7] 12
    (code_finish_rewind (graph_start p)) _ _ _ _ NE (tags_head_in _ B NE)
    (native_row_stream_exit_has_no_rule _) Lead Pub) as T.
  fold (code_assembler (graph_start p)) in T.
  destruct (cursor_steps_native _ _ _ 1%Z T eq_refl) as (z & Z & Path).
  set (m := code_assembler (graph_start p)) in *.
  set (end_state := stage_offset native_row_stream 1010 + halt).
  set (final := cursor_snapshot (Cursor end_state [first] rest) z) in *.
  change (graph_steps m (graph_initial m (prepared_assembly_input p bits)) (encode_config final)) in Path.
  assert (Code : map bit_of_tag (code_finish_block body finalq (graph_start p)) =
      encode_binary_input (literal_prefix_program p (1::witness_wire bits)) []).
  { unfold code_finish_block,body,prior,finalq,finish_row,q.
    rewrite !map_app,prepared_bank_has_prefix,tag_to_wire,length_rev.
    rewrite literal_specializer_standard_code.
    unfold specialized_fixed_finish. cbn [map bit_of_tag]. code_nf. reflexivity. }
  exists pad. exists (encode_config final). split;[exact Path|]. split.
  - rewrite graph_step_encode_rule_cases by exact Z.
    assert (E : snap_state final = end_state) by (destruct rest;reflexivity). rewrite E.
    unfold m,code_assembler,end_state. rewrite stage_next_lookup,Stop. reflexivity.
  - unfold decode_output. rewrite decode_encode by exact Z. cbn [option_map].
    assert (Raw : tape_output final = first::rest) by (destruct rest;[contradiction|reflexivity]).
    now rewrite Raw,Out,Code.
Qed.

Definition code_assembler_loop finish := GraphProgram 1001 (graph_rules (code_assembler finish)).
Lemma cursor_start_irrelevant : forall p q c d,
  graph_rules p = graph_rules q -> cursor_steps p c d -> cursor_steps q c d.
Proof.
  intros p q c d H T. induction T;[constructor|].
  eapply cursor_more;[|exact IHT]. unfold cursor_step in *. now rewrite <- H.
Qed.

Definition code_loop_exit finish := stage_offset native_row_stream 1010 + code_finish_exit finish.

Theorem native_code_loop_publishes : forall q done finish bits prior,
  tags_ok prior -> prior<>[] ->
  exists first rest scratch,
    cursor_steps (code_assembler_loop finish) (Cursor 1001 [9] (stream_bank q done bits prior))
      (Cursor (code_loop_exit finish) [first] rest) /\
    (forall a, find_rule (graph_rules (code_assembler_loop finish)) (code_loop_exit finish) a = None) /\
    rest<>[] /\ first::rest =
      sealed_tape (map bit_of_tag (code_finish_block (prior++stream_literal_tags q bits)
        (q+length bits) finish)) scratch.
Proof.
  intros q done finish bits prior Tags N.
  set (body := prior++stream_literal_tags q bits).
  assert (B : tags_ok body).
  { unfold body. apply Forall_app. split;[exact Tags|unfold stream_literal_tags;apply tags_of_values]. }
  assert (P : body<>[]) by (unfold body;intro E;apply app_eq_nil in E as [E _];contradiction).
  destruct (code_finish_publishes (q+length bits) (done+length bits) finish body B P)
    as (first & rest & scratch & Pub & Stop & NE & Out).
  exists first,rest,scratch. unfold code_loop_exit.
  split.
  - eapply cursor_start_irrelevant with (p:=code_assembler finish);[reflexivity|].
    exact (stage_link_executes_nonempty native_row_stream 1010 [6;7] 12 (code_finish_rewind finish)
      _ _ _ _ P (tags_head_in _ B P) (native_row_stream_exit_has_no_rule _)
      (row_stream_emits_all bits q done prior (tags_rail_ok _ Tags)) Pub).
  - split;[|now split]. intro sym. unfold code_assembler_loop;cbn [graph_rules].
    unfold code_assembler. now apply stage_link_shifted_exit.
Qed.
