(* Physically feed the standard query to the supplied finite decider. The
   reader gets a guarded logical tape, not the encoder's source or scratch.
   A final injective control relabeling transports its accept list. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphFacts GraphRewrite Simulation GraphDecider
  GraphCompleteness ProgramEncoding NativeLengthParser NativeResultLink NativeWitnessLink
  NativeWitnessWindow NativeWitnessEntry NativeCompilerStageLink NativeRuntimePublication
  NativeSelfFramePass NativeSelfQueryEncoder NativeOutputReachability NativeUnaryCompare
  NativeSealedDecider StrictBinaryOutput ClosedObservationRice.
Import ListNotations.
Unset Implicit Arguments.
Local Open Scope nat_scope.

Definition self_consumer_entry := GraphProgram 0 [GraphRule 0 8 1 8 GoRight].
Definition self_consumer_cap := 10.
Definition self_consumer_base d := graph_sink (witness_window d self_consumer_cap).
Definition self_consumer_window d := entered_window d self_consumer_cap (self_consumer_base d).
Definition self_start_consumer d :=
  stage_link self_consumer_entry 1 [1;2] 8 (self_consumer_window d).
Definition with_standard_query_on_self_code d :=
  stage_link self_query_encoder self_query_exit [8] 3 (self_start_consumer d).
Definition self_consumer_shift :=
  stage_offset self_query_encoder self_query_exit + stage_offset self_consumer_entry 1.

Lemma stage_link_run_at_shift : forall p exit heads fence next s fuel,
  native_run (stage_link p exit heads fence next) (offset_snapshot (stage_offset p exit) s) fuel =
  option_map (offset_snapshot (stage_offset p exit)) (native_run next s fuel).
Proof.
  intros p exit heads fence next s fuel. revert s.
  induction fuel as [|fuel IH]; intro s;
    rewrite !native_run_lookup; cbn [offset_snapshot snap_state snap_head];
    rewrite stage_next_lookup;
    destruct (find_rule (graph_rules next) (snap_state s) (snap_head s)) as [r|];
    try reflexivity.
  cbn [option_map]. rewrite offset_result. apply IH.
Qed.

Lemma self_consumer_shifted_run : forall d s fuel,
  native_run (with_standard_query_on_self_code d) (offset_snapshot self_consumer_shift s) fuel =
  option_map (offset_snapshot self_consumer_shift) (native_run (self_consumer_window d) s fuel).
Proof.
  intros. unfold with_standard_query_on_self_code,self_start_consumer,self_consumer_shift.
  assert (Assoc : forall a b t, offset_snapshot (a+b) t =
    offset_snapshot a (offset_snapshot b t)).
  { intros a b t. unfold offset_snapshot; cbn [snap_state snap_left snap_head snap_right snap_base].
    now rewrite Nat.add_assoc. }
  rewrite Assoc, !stage_link_run_at_shift.
  destruct (native_run (self_consumer_window d) s fuel); [|reflexivity].
  cbn [option_map]. now rewrite Assoc.
Qed.

Lemma self_query_wire_nonempty : forall p,
  standard_trigger_query_wire (p,graph_self_code p)<>[].
Proof.
  intros p. unfold standard_trigger_query_wire,NativeRuntimeWait.public_query_trigger_bits.
  cbn [fst snd]. rewrite <- self_witness_wire, map_app,self_unary_wire.
  intros N. apply app_eq_nil in N as [E _]. apply app_eq_nil in E as [_ X]. discriminate.
Qed.

Definition self_left_scratch bits := rev (map self_blue bits)++[6;9].
Lemma self_left_scratch_fits : forall bits,
  Forall (fun a => a<self_consumer_cap) (self_left_scratch bits).
Proof.
  intro bits. unfold self_left_scratch. apply Forall_app. split.
  - apply Forall_rev. induction bits as [|b bits IH];[constructor|].
    constructor;[destruct b; unfold self_blue,self_consumer_cap;lia|exact IH].
  - repeat constructor;unfold self_consumer_cap;lia.
Qed.

Theorem self_query_enters_exact_standard_decider : forall d p,
  let word := standard_trigger_query_wire (p,graph_self_code p) in
  let scratch := self_left_scratch (encode_program_bits p) in
  exists offset, Z.odd (1+offset)%Z=true /\
    graph_steps (with_standard_query_on_self_code d)
      (graph_initial (with_standard_query_on_self_code d) (graph_self_code p))
      (encode_config (offset_snapshot self_consumer_shift
        (window_image scratch [] offset (native_initial d word)))).
Proof.
  intros d p. cbv zeta.
  set (bs:=encode_program_bits p).
  set (xs:= standard_trigger_query_wire (p,graph_self_code p)).
  set (scratch:=self_left_scratch bs).
  pose proof (self_query_encoder_cursor bs) as Enc.
  unfold bs in Enc. rewrite self_query_word_matches_standard_query in Enc. fold bs in Enc.
  fold xs in Enc.
  assert (Wire : Forall (fun a=>a=1 \/ a=2) xs) by apply witness_wire_nonzero.
  assert (H : In (hd 0 xs) [1;2]).
  { pose proof (self_query_wire_nonempty p) as E. fold xs in E. destruct xs;[contradiction|].
    inversion Wire as [|? ? [->| ->] _]; simpl;tauto. }
  assert (Has : xs<>[]) by apply self_query_wire_nonempty.
  set (base:=self_consumer_base d).
  set (ready:= Cursor (window_live (graph_start d)) (1::scratch) (window_cell 0::map window_cell xs++[2])).
  pose proof (witness_entry_from_cursor base self_consumer_cap (window_live (graph_start d)) xs
    8 (3::scratch) ltac:(unfold self_consumer_cap;lia) ltac:(unfold self_consumer_cap;lia)
    (@Forall_cons nat (fun a => a<self_consumer_cap) 3 scratch ltac:(unfold self_consumer_cap;lia) (self_left_scratch_fits bs)) Wire) as Prep.
  assert (At : word_cells xs = xs) by (destruct xs;[contradiction|reflexivity]).
  rewrite At in Prep. fold ready in Prep.
  pose proof (append_cursor_steps _ (graph_rules (witness_window d self_consumer_cap)) _ _ Prep) as Link.
  change (cursor_steps (self_consumer_window d) (Cursor base (8::3::scratch) xs) ready) in Link.
  assert (Bridge : cursor_steps self_consumer_entry (Cursor 0 (3::scratch) (8::xs))
    (Cursor 1 (8::3::scratch) xs)).
  { econstructor;[reflexivity|constructor]. }
  pose proof (stage_link_executes_nonempty self_consumer_entry 1 [1;2] 8 (self_consumer_window d)
    _ _ _ _ Has H eq_refl Bridge Link) as Enter.
  fold (self_start_consumer d) in Enter.
  pose proof (stage_link_executes_both self_query_encoder self_query_exit [8] 3
    (self_start_consumer d) _ 8 scratch xs _ Enc ltac:(now left) (self_query_exit_none 8) Enter) as Whole.
  fold (with_standard_query_on_self_code d) in Whole.
  destruct (cursor_steps_native _ _ _ 1%Z Whole eq_refl) as (z & Odd & Path).
  exists (z-1)%Z. replace (1+(z-1))%Z with z by lia. split;[exact Odd|].
  unfold offset_snapshot,window_image,native_initial,self_consumer_shift,self_left_scratch.
  cbn [snap_state snap_left snap_head snap_right snap_base map app].
  replace (1+(z-1))%Z with z by lia. rewrite <- Nat.add_assoc. exact Path.
Qed.

Lemma self_accept_labels_exact : forall acc q,
  graph_state_label (map (fun a => self_consumer_shift+window_live a) acc)
    (self_consumer_shift+window_live q) = graph_state_label acc q.
Proof.
  intros acc q. unfold graph_state_label.
  induction acc as [|a xs IH];[reflexivity|].
  cbn [map existsb]. rewrite IH.
  assert (K : (self_consumer_shift+window_live q =? self_consumer_shift+window_live a) = (q=?a)).
  { unfold window_live. destruct (q=?a) eqn:E.
    - apply Nat.eqb_eq in E. subst. now rewrite Nat.eqb_refl.
    - apply Nat.eqb_neq in E. apply Nat.eqb_neq. lia. }
  now rewrite K.
Qed.

Theorem standard_query_decider_would_decide_self_halting :
  GraphDecider standard_trigger_query_wire (fun query => graph_halts_on (fst query) (snd query)) ->
  GraphDecider graph_self_code (fun p => graph_halts_on p (graph_self_code p)).
Proof.
  intros (d & acc & D).
  exists (with_standard_query_on_self_code d),(map (fun a => self_consumer_shift+window_live a) acc).
  intro p. destruct (D (p,graph_self_code p)) as (n & t & Run & Label).
  set (xs:=standard_trigger_query_wire (p,graph_self_code p)) in *.
  set (scratch:=self_left_scratch (encode_program_bits p)).
  destruct (self_query_enters_exact_standard_decider d p) as (off & Odd & Entry).
  fold xs scratch in Entry.
  assert (Fit : window_scratch_fit self_consumer_cap scratch []).
  { split;[unfold self_consumer_cap;lia|]. split;[apply self_left_scratch_fits|constructor]. }
  destruct (window_run_preserves_exact_output d self_consumer_cap off n _ _ scratch [] Fit Run)
    as (k & l' & r' & _ & _ & _ & Sim).
  set (m:=with_standard_query_on_self_code d).
  set (initial:=native_initial m (graph_self_code p)).
  set (ready:=offset_snapshot self_consumer_shift (window_image scratch [] off (native_initial d xs))).
  set (final:=offset_snapshot self_consumer_shift (window_image l' r' off t)).
  assert (Valid : valid_tm_config ready) by exact Odd.
  assert (M : native_run m ready k = Some final).
  { unfold m,ready. rewrite self_consumer_shifted_run.
    unfold self_consumer_window. rewrite entered_window_runs_target.
    - now rewrite Sim.
    - unfold self_consumer_base. lia.
    - cbn [window_image snap_state native_initial]. now left. }
  destruct (native_run_sound _ _ _ _ Valid M) as [S Stop].
  pose proof (graph_steps_join_output _ _ _ _ Entry S) as Full.
  destruct (native_run_complete _ _ _ Full Stop initial eq_refl (native_initial_valid _ _))
    as (j & u & U & Eq).
  assert (E : u=final).
  { apply encode_config_injective.
    - eapply comparator_run_valid;[apply native_initial_valid|exact U].
    - eapply comparator_run_valid;[exact Valid|exact M].
    - now symmetry. }
  subst u. exists j,final. split;[exact U|].
  unfold final,offset_snapshot,window_image. cbn [snap_state].
  now rewrite self_accept_labels_exact.
Qed.

Theorem standard_trigger_query_native_halting_undecidable :
  ~ GraphDecider standard_trigger_query_wire
      (fun query => graph_halts_on (fst query) (snd query)).
Proof.
  intro D. apply native_graph_self_halting_undecidable.
  now apply standard_query_decider_would_decide_self_halting.
Qed.

Theorem strict_framed_native_graph_rice : forall P,
  framed_extensional witness_wire strict_decode_binary_output P ->
  (exists yes, P yes) -> (exists no, ~P no) ->
  ~ GraphDecider (fun m => BinaryUniversal.encode_binary_input m []) P.
Proof.
  intros P Ext Yes No D. apply standard_trigger_query_native_halting_undecidable.
  eapply native_runtime_rice_transfers_nontrivial_decider; eassumption.
Qed.
