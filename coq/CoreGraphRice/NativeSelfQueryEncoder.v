(* Convert the diagonal self-code to the public two-frame query transport.
   The assembled query is at the physical right edge, behind marker 8.
   There is no additional zero/terminator within the zero-free query. *)
From Stdlib Require Import List Bool PeanoNat Lia.
From CoreGraphRice Require Import Base TM GraphRewrite GraphDecider NativeLengthParser
  FiniteAlphabet ProgramEncoding NativeWitnessEntry NativeRuntimePublication NativeRuntimeWait
  NativeCodeSuffix NativeCountedCode NativeCompilerStageLink NativeResultLink NativeTapeAssembly
  NativeSelfFramePass NativeUnaryCompare.
Import ListNotations.
Unset Implicit Arguments.
Local Open Scope nat_scope.

Definition self_init_suffix := code_suffix_machine pass_append_alphabet 6 [3;8].
Definition self_init :=
  GraphProgram 0 ([GraphRule 0 0 1 9 GoRight; GraphRule 1 1 2 6 GoRight] ++
    map (offset_rule 2) (graph_rules self_init_suffix)).
Definition self_init_exit := 2 + code_suffix_exit [3;8].

Lemma self_init_lookup : forall q a,
  find_rule (graph_rules self_init) (2+q) a =
  option_map (offset_rule 2) (find_rule (graph_rules self_init_suffix) q a).
Proof. intros. cbn [self_init graph_rules]. rewrite lookup_rule_concat. apply offset_lookup. Qed.

Lemma self_init_lift : forall c d, cursor_steps self_init_suffix c d ->
  cursor_steps self_init (offset_cursor 2 c) (offset_cursor 2 d).
Proof.
  intros c d T. induction T as [c|c m d E T IH];[constructor|].
  eapply cursor_more;[|exact IH].
  unfold cursor_step,offset_cursor in *. cbn [cur_state cur_left cur_front].
  rewrite self_init_lookup.
  destruct (find_rule (graph_rules self_init_suffix) (cur_state c) (hd 0 (cur_front c)))
    as [r|];[|discriminate]. injection E as <-.
  cbn [option_map]. unfold offset_rule. destruct (rule_direction r); reflexivity.
Qed.

Lemma self_init_prepares : forall bits,
  cursor_steps self_init (Cursor 0 [] (0::1::map self_blue bits))
    (Cursor self_init_exit [6;9] (map self_blue bits++[3;8])).
Proof.
  intro bits. do 2 (eapply cursor_more;[reflexivity|]).
  pose proof (code_suffix_appends pass_append_alphabet 6 [3] [9] (map self_blue bits)
    ltac:(cbn;intuition discriminate) ltac:(cbn;intuition discriminate)
    ltac:(apply Forall_map,Forall_forall;intros [];cbn;tauto)
    ltac:(repeat constructor;cbn;tauto) 8) as T.
  exact (self_init_lift _ _ T).
Qed.

Lemma self_init_exit_none : forall a, find_rule (graph_rules self_init) self_init_exit a = None.
Proof. intros. unfold self_init_exit. rewrite self_init_lookup. unfold self_init_suffix. now rewrite code_suffix_exit_no_rule. Qed.

Definition self_rewind := GraphProgram 0 [
  GraphRule 0 8 1 8 GoLeft;
  GraphRule 1 3 1 3 GoLeft;
  GraphRule 1 1 1 1 GoLeft; GraphRule 1 2 1 2 GoLeft;
  GraphRule 1 4 1 4 GoLeft; GraphRule 1 5 1 5 GoLeft;
  GraphRule 1 6 2 6 GoRight
].
Lemma self_rewind_exact : forall p bits out,
  cursor_steps self_rewind
    (Cursor 0 (3::rev (map (source_colour p) bits)++[6;9]) (8::out))
    (Cursor 2 [6;9] (map (source_colour p) bits++3::8::out)).
Proof.
  intros p bits out. do 2 (eapply cursor_more;[reflexivity|]).
  change (cursor_steps self_rewind
    (L 1 (rev (map (source_colour p) bits)++[6;9]) (3::8::out)) (Cursor 2 [6;9] (map (source_colour p) bits++3::8::out))).
  eapply cursor_steps_trans with (b:=L 1 [6;9] (map (source_colour p) bits++3::8::out)).
  - apply t_rewind_same;[discriminate|].
    apply Forall_map,Forall_forall. intros b _. destruct p,b;reflexivity.
  - eapply cursor_more;[reflexivity|constructor].
Qed.
Lemma self_rewind_exit_none : forall a, find_rule (graph_rules self_rewind) 2 a = None.
Proof. reflexivity. Qed.

Definition self_tail_suffix words := code_suffix_machine [1;2;8] 3 words.
Definition self_round_suffix_words p :=
  match p with CountValues => [1] | CopyBits => [2] | CountInput => [1;2;1] | EncodeInput => [] end.
Definition self_round_trailer p := self_tail_suffix (self_round_suffix_words p).
Definition self_round_delta p :=
  stage_offset (self_frame_pass p) 1 +
  (stage_offset (self_round_trailer p) (code_suffix_exit (self_round_suffix_words p)) +
   stage_offset self_rewind 2).
Definition self_colour_after p :=
  match p with CountValues => CopyBits | CopyBits => CountInput | _ => EncodeInput end.
Definition self_round p next :=
  stage_link (self_frame_pass p) 1 [8] 3
    (stage_link (self_round_trailer p) (code_suffix_exit (self_round_suffix_words p)) [8] 3
      (stage_link self_rewind 2 [1;2;3;4;5] 6 next)).

Lemma self_round_colour : forall p, p<>EncodeInput ->
  result_colour p = source_colour (self_colour_after p).
Proof. intros [] H; try contradiction; reflexivity. Qed.

Lemma self_pass_flat_fit : forall p bits, Forall (fun a => In a [1;2;8]) (flat_map (pass_chunk p) bits).
Proof.
  intros p bits. induction bits;[constructor|]. cbn [flat_map].
  apply Forall_app. split;[apply pass_output_chunks_fit|exact IHbits].
Qed.

Lemma self_next_head : forall p bits out, In (hd 0 (map (source_colour p) bits++3::8::out)) [1;2;3;4;5].
Proof. intros [] [|[] bits] out;cbn;tauto. Qed.

Theorem self_round_exact : forall p next bits out final,
  p<>EncodeInput -> Forall (fun a => In a [1;2;8]) out ->
  cursor_steps next
    (Cursor (graph_start next) [6;9]
      (map (source_colour (self_colour_after p)) bits++3::8::
        (out++flat_map (pass_chunk p) bits++self_round_suffix_words p))) final ->
  cursor_steps (self_round p next)
    (Cursor 0 [6;9] (map (source_colour p) bits++3::8::out))
    (offset_cursor (self_round_delta p) final).
Proof.
  intros p next bits out final P O T.
  set (words:=self_round_suffix_words p).
  set (q:=code_suffix_exit words).
  set (blocks:=out++flat_map (pass_chunk p) bits).
  set (rest:=rev (map (result_colour p) bits)++[6;9]).
  pose proof (native_self_frame_pass p bits [6;9] (8::out) (@Forall_cons nat (fun a=>In a [1;2;8]) 8 out ltac:(cbn;tauto) O)) as Pass.
  cbn [app] in Pass. fold blocks rest in Pass.
  assert (F : Forall (fun a=>In a [1;2;8]) (8::blocks)).
  { constructor;[cbn;tauto|]. apply Forall_app. split;[exact O|apply self_pass_flat_fit]. }
  assert (W : Forall (fun a=>In a [1;2;8]) words)
    by (unfold words; destruct p; cbn [self_round_suffix_words]; repeat (apply Forall_cons;[cbn;tauto|]);constructor).
  assert (Nonempty : words<>[]) by (destruct p; try contradiction; discriminate).
  pose proof (static_appends_nonempty [1;2;8] 3 words (8::blocks) rest
    ltac:(cbn;intuition discriminate) ltac:(cbn;intuition discriminate) Nonempty F W) as Add.
  cbn [app] in Add. fold q in Add. change (code_suffix_machine [1;2;8] 3 words)
    with (self_round_trailer p) in Add.
  assert (Tail : cursor_steps self_rewind (Cursor 0 (3::rest) (8::(blocks++words)))
    (Cursor 2 [6;9] (map (source_colour (self_colour_after p)) bits++3::8::(blocks++words)))).
  { unfold rest. rewrite self_round_colour by exact P. apply self_rewind_exact. }
  assert (Cont : cursor_steps (stage_link self_rewind 2 [1;2;3;4;5] 6 next)
    (Cursor 0 (3::rest) (8::(blocks++words))) (offset_cursor (stage_offset self_rewind 2) final)).
  { eapply stage_link_executes_nonempty with (l:=[9])
      (tape:=map (source_colour (self_colour_after p)) bits++3::8::(blocks++words)).
    - intro E. apply app_eq_nil in E as [_ E];discriminate.
    - apply self_next_head.
    - apply self_rewind_exit_none.
    - exact Tail.
    - unfold blocks. rewrite <- app_assoc. exact T. }
  assert (AT : cursor_steps (stage_link (self_round_trailer p) q [8] 3
      (stage_link self_rewind 2 [1;2;3;4;5] 6 next))
      (Cursor 0 (3::rest) (8::blocks))
      (offset_cursor (stage_offset (self_round_trailer p) q)
        (offset_cursor (stage_offset self_rewind 2) final))).
  { eapply stage_link_executes_both;[exact Add|now left|apply code_suffix_exit_no_rule|exact Cont]. }
  pose proof (stage_link_executes_both (self_frame_pass p) 1 [8] 3
    (stage_link (self_round_trailer p) q [8] 3 (stage_link self_rewind 2 [1;2;3;4;5] 6 next))
    _ 8 rest blocks _ Pass ltac:(now left) (self_frame_pass_exit_none p 8) AT) as Whole.
  unfold self_round,self_round_delta. fold q. destruct final as [endq endl endr].
  unfold offset_cursor in Whole |- *. cbn [cur_state cur_left cur_front] in Whole |- *.
  repeat rewrite <- Nat.add_assoc. exact Whole.
Qed.

Definition self_encode_third := self_round CountInput (self_frame_pass EncodeInput).
Definition self_encode_second := self_round CopyBits self_encode_third.
Definition self_encode_first := self_round CountValues self_encode_second.
Definition self_query_encoder :=
  stage_link self_init self_init_exit [1;2;3;4;5] 6 self_encode_first.
Definition self_query_exit :=
  stage_offset self_init self_init_exit +
  (self_round_delta CountValues + (self_round_delta CopyBits +
  (self_round_delta CountInput + 1))).

Definition self_query_word bits :=
  flat_map (pass_chunk CountValues) bits ++ [1] ++
  map self_blue bits ++ [2] ++ flat_map (pass_chunk CountInput) bits ++ [1;2;1] ++
  flat_map (pass_chunk EncodeInput) bits.

Lemma self_copy_bits : forall bits, flat_map (pass_chunk CopyBits) bits = map self_blue bits.
Proof.
  induction bits as [|x bits IH];[reflexivity|].
  change (self_blue x::flat_map (pass_chunk CopyBits) bits = self_blue x::map self_blue bits).
  now rewrite IH.
Qed.

Theorem self_query_encoder_cursor : forall bits,
  cursor_steps self_query_encoder (Cursor 0 [] (0::1::map self_blue bits))
    (Cursor self_query_exit (3::rev (map self_blue bits)++[6;9]) (8::self_query_word bits)).
Proof.
  intro bits.
  set (a:=flat_map (pass_chunk CountValues) bits++[1]).
  set (b:=a++flat_map (pass_chunk CopyBits) bits++[2]).
  set (c:=b++flat_map (pass_chunk CountInput) bits++[1;2;1]).
  assert (A : Forall (fun a => In a [1;2;8]) a).
  { unfold a. apply Forall_app;split;[apply self_pass_flat_fit|repeat constructor;cbn;tauto]. }
  assert (B : Forall (fun a => In a [1;2;8]) b).
  { unfold b. apply Forall_app;split;[exact A|]. apply Forall_app;split;[apply self_pass_flat_fit|repeat constructor;cbn;tauto]. }
  assert (C : Forall (fun a => In a [1;2;8]) c).
  { unfold c. apply Forall_app;split;[exact B|]. apply Forall_app;split;[apply self_pass_flat_fit|repeat constructor;cbn;tauto]. }
  pose proof (native_self_frame_pass EncodeInput bits [6;9] (8::c)
    (@Forall_cons nat (fun a=>In a [1;2;8]) 8 c ltac:(cbn;tauto) C)) as Last.
  cbn [map source_colour result_colour app] in Last.
  pose proof (self_round_exact CountInput (self_frame_pass EncodeInput) bits b _
    ltac:(discriminate) B Last) as Third.
  fold self_encode_third in Third.
  pose proof (self_round_exact CopyBits self_encode_third bits a _
    ltac:(discriminate) A Third) as Second.
  fold self_encode_second in Second.
  pose proof (self_round_exact CountValues self_encode_second bits [] _
    ltac:(discriminate) (Forall_nil _) Second) as First.
  fold self_encode_first in First.
  pose proof (self_init_prepares bits) as Init.
  assert (NE : map self_blue bits++3::8::[] <> []) by
    (intro E;apply app_eq_nil in E as [_ E];discriminate).
  assert (Head : In (hd 0 (map self_blue bits++3::8::[])) [1;2;3;4;5]) by
    exact (self_next_head CountValues bits []).
  pose proof (stage_link_executes_nonempty self_init self_init_exit [1;2;3;4;5] 6
    self_encode_first _ _ _ _ NE Head (self_init_exit_none _) Init First) as Full.
  fold self_query_encoder in Full.
  unfold c,b,a in Full. rewrite self_copy_bits in Full.
  cbn [offset_cursor cur_state cur_left cur_front] in Full.
  unfold self_query_exit,self_query_word.
  repeat rewrite <- app_assoc in Full. exact Full.
Qed.

Lemma self_round_quiet_at_exit : forall p next q a,
  find_rule (graph_rules next) q a=None ->
  find_rule (graph_rules (self_round p next)) (self_round_delta p+q) a=None.
Proof.
  intros p next q a E. unfold self_round,self_round_delta.
  repeat rewrite <- Nat.add_assoc. repeat rewrite stage_next_lookup. now rewrite E.
Qed.
Lemma self_query_exit_none : forall a, find_rule (graph_rules self_query_encoder) self_query_exit a=None.
Proof.
  intros. unfold self_query_encoder,self_query_exit. rewrite stage_next_lookup.
  assert (Stop : find_rule (graph_rules self_encode_first)
      (self_round_delta CountValues+ (self_round_delta CopyBits+ (self_round_delta CountInput+1))) a=None).
  { unfold self_encode_first,self_encode_second,self_encode_third.
    repeat apply self_round_quiet_at_exit. apply self_frame_pass_exit_none. }
  now rewrite Stop.
Qed.

Lemma self_witness_wire : forall bits, map self_blue bits = witness_wire bits.
Proof. reflexivity. Qed.

Lemma self_unary_wire : forall n, map self_blue (encode_nat n) = repeat 2 n++[1].
Proof. intros. unfold encode_nat. now rewrite map_app,map_repeat. Qed.

Lemma self_count_unary_field : forall n,
  flat_map (pass_chunk CountValues) (encode_nat n) = [2].
Proof.
  induction n as [|n IH];[reflexivity|].
  change (flat_map (pass_chunk CountValues) (encode_nat n) = [2]). exact IH.
Qed.

Lemma self_count_program_values : forall xs,
  flat_map (pass_chunk CountValues) (encode_nats xs) = repeat 2 (length xs).
Proof.
  intros xs. induction xs as [|a xs IH];[reflexivity|].
  change (flat_map (pass_chunk CountValues) (encode_nat a++encode_nats xs) = 2::repeat 2 (length xs)).
  rewrite flat_map_app. exact (f_equal2 (@app nat) (self_count_unary_field a) IH).
Qed.

Lemma self_count_input_cells : forall bits,
  flat_map (pass_chunk CountInput) bits = repeat 2 (length bits).
Proof.
  induction bits as [|b bits IH];[reflexivity|].
  change (2::flat_map (pass_chunk CountInput) bits = 2::repeat 2 (length bits)).
  exact (f_equal (cons 2) IH).
Qed.

Lemma self_encode_input_cells : forall bits,
  flat_map (pass_chunk EncodeInput) bits = map self_blue (encode_nats (map self_blue bits)).
Proof.
  induction bits as [|b bits IH];[reflexivity|].
  change (pass_chunk EncodeInput b ++ flat_map (pass_chunk EncodeInput) bits =
    map self_blue (encode_nat (self_blue b)++encode_nats (map self_blue bits))).
  rewrite map_app. apply f_equal2;[now destruct b|exact IH].
Qed.

Theorem self_query_word_matches_standard_query : forall p,
  self_query_word (encode_program_bits p) = standard_trigger_query_wire (p,graph_self_code p).
Proof.
  intro p. unfold self_query_word,encode_program_bits.
  rewrite self_count_program_values,self_count_input_cells,self_encode_input_cells.
  set (v:=length (encode_program p)).
  set (body:=encode_nats (encode_program p)).
  change (repeat 2 v ++ [1] ++ map self_blue body ++ [2] ++ repeat 2 (length body)
      ++ [1;2;1] ++ map self_blue (encode_nats (map self_blue body)) =
    map self_blue (encode_nat v ++ body ++ encode_nat (length (1::map self_blue body))
      ++ encode_nats (1::map self_blue body))).
  rewrite !map_app,!self_unary_wire. cbn [length]. rewrite length_map.
  cbn [repeat encode_nats encode_nat app map self_blue].
  cbn [repeat app]. repeat rewrite <- app_assoc.
  reflexivity.
Qed.
