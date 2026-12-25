(* A fixed native row-stream compiler. Each input bit is consumed exactly
   once. It selects a finite row-emitter branch, then increases the unary
   state counter by extending the tally at the actual physical left edge. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation GraphDecider GraphCompleteness
  NativeLengthParser NativeRoundAssembler NativeTapeAssembly NativeTaggedCopy
  NativeResultLink NativePublicOutput NativeUnaryCompare NativeWitnessEntry
  ProgramEncoding FiniteAlphabet BinaryUniversal StrictBinaryOutput NativeClosedSpecialization NativeLiteralPrefix NativeProgramRowEmitter.
Import ListNotations.
Unset Implicit Arguments.
Local Open Scope nat_scope.

Definition stream_main_rows :=
 [GraphRule 1000 0 1001 9 GoRight;
  GraphRule 1001 1 1002 17 GoLeft;
  GraphRule 1001 2 1003 17 GoLeft;
  GraphRule 1001 12 1010 12 GoRight;
  GraphRule 1002 9 0 9 GoRight;
  GraphRule 1003 9 100 9 GoRight;
  GraphRule 40 6 1004 6 GoLeft; GraphRule 40 8 1004 8 GoLeft;
  GraphRule 140 6 1004 6 GoLeft; GraphRule 140 8 1004 8 GoLeft;
  GraphRule 1004 9 1005 6 GoLeft;
  GraphRule 1005 0 1001 9 GoRight]
 ++ copy_walk 1001 GoRight [6;8;17]
 ++ copy_walk 1002 GoLeft [6;8;17]
 ++ copy_walk 1003 GoLeft [6;8;17].
Definition row_stream_rules := stream_main_rows
 ++ graph_rules (native_row_emitter false)
 ++ map (offset_rule 100) (graph_rules (native_row_emitter true)).
Definition native_row_stream := GraphProgram 1000 row_stream_rules.
Definition stream_run := cursor_steps native_row_stream.
Definition stream_R := tR native_row_stream.
Definition stream_L := tL native_row_stream.

Fixpoint stream_literal_rows q bits :=
  match bits with
  | [] => []
  | b::rest => runtime_row q b :: stream_literal_rows (S q) rest
  end.
Definition stream_literal_tags q bits :=
  tagged_values (flat_map encode_graph_rule (stream_literal_rows q bits)).
Definition stream_bank q done bits prior :=
  unary_field q ++ 8::repeat 17 done ++ witness_wire bits ++ 12::prior.

Ltac stream_ok := vm_compute;reflexivity.
Ltac stream_rr := apply (t_right native_row_stream);stream_ok.
Ltac stream_hop m t := eapply cursor_steps_trans with (b:=m);[t|].
Ltac stream_nf := repeat (rewrite rev_app_distr || rewrite rev_involutive || rewrite <- app_assoc || cbn [app rev]).
Ltac stream_nf_in H := repeat (rewrite rev_app_distr in H || rewrite rev_involutive in H || rewrite <- app_assoc in H || cbn [app rev] in H).

Lemma stream_move_left : forall q a n b ls rs,
  stream_L q a n b -> stream_run (L q (a::ls) rs) (L n ls (b::rs)).
Proof.
  intros q a n b l r H. econstructor;[|constructor].
  unfold cursor_step,L,C. cbn [cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_row_stream) q a) with
    (t_lookup native_row_stream q a). now rewrite H.
Qed.

Lemma row_source_below_40 : forall bit r,
  In r (graph_rules (native_row_emitter bit)) -> rule_state r < 40.
Proof.
  intros [] r H; vm_compute in H; repeat (destruct H as [<-|H];[simpl;lia|]);contradiction.
Qed.


Ltac stream_ll := apply stream_move_left; stream_ok.

Definition stream_offset (bit : bool) := if bit then 100 else 0.
Lemma stream_main_does_not_intercept : forall q bit a,
  q < 40 -> find_rule stream_main_rows (stream_offset bit+q) a = None.
Proof.
  intros q bit a Q.
  destruct (find_rule _ _ _) as [r|] eqn:E; [|reflexivity].
  apply lookup_rule_found in E as [I M]. unfold rule_matches in M.
  apply andb_true_iff in M as [M _]. apply Nat.eqb_eq in M.
  vm_compute in I. destruct bit; unfold stream_offset in M;
    repeat (destruct I as [<-|I];[cbn [rule_state] in M;lia|]);contradiction.
Qed.
Lemma stream_emitter_lookup : forall bit q a r,
  find_rule (graph_rules (native_row_emitter bit)) q a = Some r ->
  find_rule (graph_rules native_row_stream) (stream_offset bit+q) a =
    Some (offset_rule (stream_offset bit) r).
Proof.
  intros bit q a r R.
  assert (Q : q < 40).
  { apply lookup_rule_found in R as [I M]. unfold rule_matches in M.
    apply andb_true_iff in M as [M _]. apply Nat.eqb_eq in M.
    pose proof (row_source_below_40 _ _ I). lia. }
  unfold native_row_stream; cbn [graph_rules]; unfold row_stream_rules.
  rewrite lookup_rule_concat,stream_main_does_not_intercept by exact Q.
  rewrite lookup_rule_concat. destruct bit.
  - unfold stream_offset. rewrite below_rules_none by
      (intros r' I;pose proof (row_source_below_40 _ _ I);lia).
    now rewrite offset_lookup,R.
  - unfold stream_offset. cbn [Nat.add]. rewrite R.
    destruct r; reflexivity.
Qed.
Lemma stream_emitter_lift : forall bit s t,
  row_run bit s t ->
  stream_run (offset_cursor (stream_offset bit) s) (offset_cursor (stream_offset bit) t).
Proof.
  intros bit s t T. induction T as [s|s mid t S T IH]; [constructor|].
  eapply cursor_more; [|exact IH]. unfold cursor_step,offset_cursor in *.
  cbn [cur_state cur_left cur_front].
  destruct (find_rule (graph_rules (native_row_emitter bit)) (cur_state s) (hd 0 (cur_front s)))
    as [r|] eqn:R; [|discriminate].
  rewrite (stream_emitter_lookup _ _ _ _ R). injection S as <-.
  unfold offset_rule. cbn [cur_state cur_left cur_front rule_direction rule_next_state rule_write_symbol].
  now destruct (rule_direction r).
Qed.

Definition stream_scan_prefix q done := unary_field q++8::repeat 17 done.
Lemma stream_scan_right : forall q done tail,
  stream_run (Cursor 1001 [9] (stream_scan_prefix q done++tail))
    (Cursor 1001 (rev (stream_scan_prefix q done)++[9]) tail).
Proof.
  intros. apply (t_seek_same native_row_stream). unfold stream_scan_prefix.
  apply Forall_app. split.
  - induction q;cbn [unary_field repeat];constructor;auto. stream_ok.
  - constructor; [stream_ok|].
    induction done;cbn [repeat];constructor;auto. stream_ok.
Qed.
Lemma stream_seek_emitter : forall (bit : bool) q done tail,
  stream_run (L (if bit then 1003 else 1002)
      (rev (stream_scan_prefix q done)++[9]) (17::tail))
    (Cursor (stream_offset bit) [9] (stream_scan_prefix q done++17::tail)).
Proof.
  intros bit q done tail.
  stream_hop (L (if bit then 1003 else 1002) [9]
      (stream_scan_prefix q done++17::tail)) ltac:(
    apply (t_rewind_same native_row_stream); [discriminate|];
    unfold stream_scan_prefix; apply Forall_app;split;
     [induction q;cbn [unary_field repeat];constructor;auto;destruct bit;stream_ok|
      constructor;[destruct bit;stream_ok|];
      induction done;cbn [repeat];constructor;auto;destruct bit;stream_ok]).
  unfold L,C. cbn [hd tl]. destruct bit;stream_rr.
Qed.

Lemma stream_bump_counter : forall bit q body,
  stream_run (offset_cursor (stream_offset bit) (Cursor 40 [9] (unary_field q++8::body)))
    (Cursor 1001 [9] (unary_field (S q)++8::body)).
Proof.
  intros bit [|q] body; destruct bit; cbn [unary_field repeat offset_cursor stream_offset cur_state cur_front cur_left];
    cbn [app Nat.add].
  all: eapply cursor_steps_trans; [eapply stream_move_left;stream_ok|].
  all: eapply cursor_steps_trans; [apply stream_move_left;stream_ok|].
  all: unfold L,C;cbn [hd tl]; apply (t_right native_row_stream);stream_ok.
Qed.

Lemma stream_increment_and_emit : forall q done bit rest prior,
  row_rail_ok prior ->
  stream_run (Cursor 1001 [9] (stream_bank q done (bit::rest) prior))
    (Cursor 1001 [9] (stream_bank (S q) (S done) rest
       (prior++tagged_values (encode_graph_rule (runtime_row q bit))))).
Proof.
  intros q done bit rest prior P.
  set (tail := witness_wire rest++12::prior).
  set (scan := stream_scan_prefix q done).
  set (rail := repeat 17 (S done)++tail).
  assert (Rail : row_rail_ok rail).
  { unfold rail,tail. apply Forall_app. split.
    - induction (S done); cbn [repeat];constructor;auto.
      unfold row_cross,row_rail;simpl;tauto.
    - apply Forall_app. split.
      + eapply Forall_impl; [|apply witness_wire_nonzero].
        intros a [-> | ->];unfold row_cross,row_rail;simpl;tauto.
      + constructor;[unfold row_cross,row_rail;simpl;tauto|exact P]. }
  replace (stream_bank q done (bit::rest) prior) with (scan++row_value bit::tail)
    by (unfold stream_bank,scan,stream_scan_prefix,tail;cbn [witness_wire map row_value];row_nf;reflexivity).
  stream_hop (Cursor 1001 (rev scan++[9]) (row_value bit::tail))
    ltac:(unfold scan;apply stream_scan_right).
  stream_hop (L (if bit then 1003 else 1002) (rev scan++[9]) (17::tail)) ltac:(
    change (stream_run (L 1001 (row_value bit::rev scan++[9]) tail)
      (L (if bit then 1003 else 1002) (rev scan++[9]) (17::tail)));
    destruct bit;stream_ll).
  stream_hop (offset_cursor (stream_offset bit) (Cursor 0 [9] (unary_field q++8::rail))) ltac:(
    pose proof (stream_seek_emitter bit q done tail) as T;
    unfold stream_scan_prefix in T; stream_nf_in T;
    rewrite repeat_push in T; cbn [repeat app] in T;
    unfold offset_cursor,rail,scan,stream_scan_prefix;
    cbn [cur_state cur_front cur_left Nat.add];rewrite Nat.add_0_r;
    stream_nf; exact T).
  stream_hop (offset_cursor (stream_offset bit) (Cursor 40 [9]
       (unary_field q++8::rail++tagged_values (encode_graph_rule (runtime_row q bit))))) ltac:(
    apply stream_emitter_lift;now apply native_row_emission_correct).
  unfold stream_bank. unfold rail,tail. stream_nf.
  pose proof (stream_bump_counter bit q
    (repeat 17 (S done)++witness_wire rest++12::prior++tagged_values (encode_graph_rule (runtime_row q bit)))) as N.
  stream_nf_in N. exact N.
Qed.

Lemma stream_tags_append : forall q bit rest,
  stream_literal_tags q (bit::rest) =
  tagged_values (encode_graph_rule (runtime_row q bit))++stream_literal_tags (S q) rest.
Proof.
  intros. unfold stream_literal_tags,tagged_values. cbn [stream_literal_rows flat_map].
  now rewrite flat_map_app.
Qed.

Theorem row_stream_emits_all : forall bits q done prior,
  row_rail_ok prior ->
  stream_run (Cursor 1001 [9] (stream_bank q done bits prior))
    (Cursor 1010 (12::rev (stream_scan_prefix (q+length bits) (done+length bits))++[9])
      (prior++stream_literal_tags q bits)).
Proof.
  induction bits as [|b bits IH]; intros q done prior P.
  - cbn [length stream_literal_tags stream_literal_rows flat_map tagged_values].
    rewrite !Nat.add_0_r,app_nil_r.
    replace (stream_bank q done [] prior) with (stream_scan_prefix q done++12::prior)
      by (unfold stream_bank,stream_scan_prefix;cbn [witness_wire map app];stream_nf;reflexivity).
    stream_hop (Cursor 1001 (rev (stream_scan_prefix q done)++[9]) (12::prior))
      ltac:(apply stream_scan_right).
    stream_rr.
  - eapply cursor_steps_trans; [now apply stream_increment_and_emit|].
    rewrite stream_tags_append. cbn [length].
    replace (q+S (length bits)) with (S q + length bits) by lia.
    replace (done+S (length bits)) with (S done + length bits) by lia.
    rewrite app_assoc.
    apply IH. apply Forall_app. split; [exact P|].
    unfold tagged_values. induction (encode_graph_rule (runtime_row q b)); cbn [flat_map]; [constructor|].
    apply Forall_app. split; [apply row_tagged_nat_ok|assumption].
Qed.

Definition row_stream_input q bits prior := stream_bank q 0 bits prior.
Definition row_suffix_at_halt s := snap_right s.
Theorem native_row_stream_at_public_entry : forall q bits prior,
  row_rail_ok prior ->
  exists z final, valid_tm_config final /\
    graph_steps native_row_stream (graph_initial native_row_stream (row_stream_input q bits prior))
      (encode_config final) /\
    snap_state final = 1010 /\
    snap_head final :: row_suffix_at_halt final =
      (match prior ++ stream_literal_tags q bits with [] => [0] | a::r => a::r end) /\
    snap_base final = z.
Proof.
  intros q bits prior P.
  pose proof (t_right native_row_stream 1000 0 1001 9 [] (row_stream_input q bits prior)
    ltac:(stream_ok)) as Boot.
  pose proof (row_stream_emits_all bits q 0 prior P) as Loop.
  pose proof (cursor_steps_trans _ _ _ _ Boot Loop) as Run.
  destruct (cursor_steps_native _ _ _ 1%Z Run eq_refl) as (z & O & T).
  exists z,(cursor_snapshot
    (Cursor 1010 (12::rev (stream_scan_prefix (q+length bits) (0+length bits))++[9])
      (prior++stream_literal_tags q bits)) z).
  repeat split; try exact O; try exact T; try reflexivity.
  destruct (prior ++ stream_literal_tags q bits); reflexivity.
Qed.

Lemma literal_rows_are_writer : forall bits q finish,
  script_rules q finish
     (map left_write (witness_wire bits)++[left_write 1]) =
  stream_literal_rows q bits ++
     [GraphRule (q+length bits) 0 finish 1 GoLeft].
Proof.
  induction bits as [|b bits IH]; intros q finish.
  - cbn [witness_wire map app script_rules stream_literal_rows length left_write code_motion].
    now rewrite Nat.add_0_r.
  - unfold witness_wire at 1. cbn [map app].
    change (script_rules q finish
        (left_write (row_value b)::map left_write (witness_wire bits)++[left_write 1]) =
      stream_literal_rows q (b::bits) ++ [GraphRule (q+length (b::bits)) 0 finish 1 GoLeft]).
    destruct bits as [|b' bits].
    + cbn [witness_wire map app script_rules stream_literal_rows length left_write code_motion
        runtime_row read_cell write_cell move_head_dir].
      replace (q+1) with (S q) by lia. reflexivity.
    + change (code_motion q (S q) (left_write (row_value b)) ::
          script_rules (S q) finish (map left_write (witness_wire (b'::bits))++[left_write 1]) =
        stream_literal_rows q (b::b'::bits) ++ [GraphRule (q+length (b::b'::bits)) 0 finish 1 GoLeft]).
      rewrite IH. cbn [stream_literal_rows length code_motion left_write runtime_row
        read_cell write_cell move_head_dir].
      replace (q+S (S (length bits))) with (S q+S (length bits)) by lia.
      reflexivity.
Qed.

Theorem literal_specializer_rule_table : forall p bits,
  graph_rules (literal_prefix_program p (1::witness_wire bits)) =
    graph_rules p ++ [GraphRule (graph_sink p) 0 (S (graph_sink p)) 0 GoLeft] ++
    stream_literal_rows (S (graph_sink p)) (rev bits) ++
    [GraphRule (S (graph_sink p)+length bits) 0 (graph_start p) 1 GoLeft].
Proof.
  intros p bits. unfold literal_prefix_program,literal_prefix_script.
  cbn [graph_rules rev]. rewrite map_app.
  unfold witness_wire at 1. rewrite <- map_rev. fold (witness_wire (rev bits)).
  assert (T : map left_write (witness_wire (rev bits))++[left_write 1] <> []).
  { intro E. apply app_eq_nil in E as [_ E]. discriminate. }
  cbn [map].
  destruct (map left_write (witness_wire (rev bits))++[left_write 1]) as [|a tail] eqn:E.
  - contradiction.
  - lazymatch goal with |- _ = ?rhs =>
      change (graph_rules p ++ (code_motion (graph_sink p) (S (graph_sink p)) (left_write 0)
        :: script_rules (S (graph_sink p)) (graph_start p) (a::tail)) = rhs)
    end.
    rewrite <- E,literal_rows_are_writer,length_rev.
    reflexivity.
Qed.

Definition specialized_rule_count p (bits : list bool) := length (graph_rules p) + length bits + 2.
Definition specialized_code_header p bits :=
  wire_nat (2+5*specialized_rule_count p bits) ++
  wire_nat (graph_sink p) ++ wire_nat (specialized_rule_count p bits).
Definition specialized_fixed_prefix p :=
  wire_nats (flat_map encode_graph_rule
     (graph_rules p ++ [GraphRule (graph_sink p) 0 (S (graph_sink p)) 0 GoLeft])).
Definition specialized_fixed_finish p (bits : list bool) :=
  wire_nats (encode_graph_rule
     (GraphRule (S (graph_sink p)+length bits) 0 (graph_start p) 1 GoLeft)) ++ [0].

Lemma stream_rule_count : forall q bits, length (stream_literal_rows q bits) = length bits.
Proof. intros q bits. revert q. induction bits; cbn; auto. Qed.
Lemma encoded_rule_width : forall rs,
  length (flat_map encode_graph_rule rs) = 5*length rs.
Proof.
  induction rs as [|r rs IH]; [reflexivity|].
  cbn [flat_map]. rewrite length_app,IH. cbn [encode_graph_rule length]. lia.
Qed.
Lemma wire_nats_concat_stream : forall l r, wire_nats (l++r) = wire_nats l++wire_nats r.
Proof.
  induction l as [|a l IH]; intro r; [reflexivity|].
  cbn [wire_nats app]. now rewrite IH,app_assoc.
Qed.

Theorem literal_specializer_standard_code : forall p bits,
  encode_binary_input (literal_prefix_program p (1::witness_wire bits)) [] =
    specialized_code_header p bits ++ specialized_fixed_prefix p ++
      map bit_of_tag (stream_literal_tags (S (graph_sink p)) (rev bits)) ++ specialized_fixed_finish p bits.
Proof.
  intros p bits. set (m := literal_prefix_program p (1::witness_wire bits)).
  assert (C : length (graph_rules m) = specialized_rule_count p bits).
  { unfold m,specialized_rule_count. rewrite literal_specializer_rule_table,!length_app,stream_rule_count,length_rev.
    cbn [length]. lia. }
  unfold encode_binary_input,bits_to_nats. rewrite !map_app.
  fold (bits_to_nats (encode_nat (length (encode_program m)))).
  fold (bits_to_nats (encode_nats (encode_program m))).
  rewrite <- wire_nat_encode, <- wire_nats_encode.
  unfold encode_program. cbn [length]. rewrite encoded_rule_width,C.
  unfold specialized_code_header,specialized_fixed_prefix,specialized_fixed_finish.
  change (graph_start m) with (graph_sink p).
  cbn [wire_nats]. unfold m in *. rewrite literal_specializer_rule_table.
  rewrite !flat_map_app,!wire_nats_concat_stream.
  unfold stream_literal_tags. rewrite tag_to_wire.
  cbn [flat_map app]. stream_nf. reflexivity.
Qed.

Lemma native_row_stream_exit_has_no_rule : forall a,
  find_rule (graph_rules native_row_stream) 1010 a = None.
Proof.
  intro a. unfold native_row_stream,row_stream_rules,stream_main_rows.
  cbn [graph_rules]. rewrite !lookup_rule_concat.
  pose proof (row_source_below_40 false) as F.
  assert (A : find_rule (graph_rules (native_row_emitter false)) 1010 a = None).
  { apply below_rules_none. intros r I. specialize (F r I). lia. }
  assert (B : find_rule (map (offset_rule 100) (graph_rules (native_row_emitter true))) 1010 a = None).
  { apply below_rules_none. intros r I. apply in_map_iff in I as (r' & <- & I).
    pose proof (row_source_below_40 true r' I). unfold offset_rule;cbn [rule_state];lia. }
  rewrite A,B.
  (* No row in the fixed dispatch block has source 1010. *)
  match goal with
  | |- context [find_rule ?rules 1010 a] =>
    assert (NoneMain : find_rule rules 1010 a = None) by
      (apply below_rules_none; intros r I; vm_compute in I;
       repeat (destruct I as [<-|I];[cbn [rule_state];lia|]);contradiction);
    now rewrite NoneMain
  end.
Qed.
