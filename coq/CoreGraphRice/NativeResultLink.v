(* The verified output continuation is linkable without knowing y when
   generating rules. The producer is not supplied by this theorem: it must
   compute its own result and yield on an agreed tape at a designated stop
   state. Absolute state ranges disambiguate producer and formatter rules. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation
  GraphCompleteness GraphDecider BinaryUniversal StrictBinaryOutput NativeBinaryIO
  NativeLengthParser NativeResultFraming.
Import ListNotations.
Local Open Scope nat_scope.

Definition append_graph_rules (p : graph_program) (extra : list graph_rule) : graph_program :=
  GraphProgram (graph_start p) (graph_rules p ++ extra).

Definition offset_rule (base : nat) (r : graph_rule) :=
  GraphRule (base + rule_state r) (rule_symbol r) (base + rule_next_state r)
    (rule_write_symbol r) (rule_direction r).

Definition offset_cursor (base : nat) (c : cursor) :=
  Cursor (base + cur_state c) (cur_left c) (cur_front c).

Definition exit_to_framer yield base := GraphRule yield 0 (base+1) 3 GoRight.
Definition with_result_framer (producer : graph_program) (yield base : nat) :=
  append_graph_rules producer
    (exit_to_framer yield base :: map (offset_rule base) result_rules).

Lemma append_cursor_steps : forall p extra c d,
  cursor_steps p c d -> cursor_steps (append_graph_rules p extra) c d.
Proof.
  intros p extra c d Run. induction Run as [c|c d e Step Tail IH]; [constructor|].
  eapply cursor_more; [|exact IH].
  unfold cursor_step in *. cbn [append_graph_rules graph_rules].
  rewrite lookup_rule_concat.
  destruct (find_rule (graph_rules p) (cur_state c) (hd 0 (cur_front c)));
    [exact Step|discriminate].
Qed.

Lemma offset_lookup : forall rules base q a,
  find_rule (map (offset_rule base) rules) (base+q) a =
  option_map (offset_rule base) (find_rule rules q a).
Proof.
  induction rules as [|r rules IH]; intros base q a; [reflexivity|].
  cbn [map find_rule].
  assert (M : rule_matches (offset_rule base r) (base+q) a = rule_matches r q a).
  { unfold rule_matches, offset_rule. cbn [rule_state rule_symbol].
    destruct (rule_state r =? q) eqn:E.
    - apply Nat.eqb_eq in E as ->. now rewrite Nat.eqb_refl.
    - assert (D : (base + rule_state r =? base + q) = false).
      { apply Nat.eqb_neq. apply Nat.eqb_neq in E. lia. }
      now rewrite D. }
  rewrite M. destruct (rule_matches r q a); [reflexivity|apply IH].
Qed.

Definition controls_below (p : graph_program) (base : nat) :=
  forall r, In r (graph_rules p) -> rule_state r < base.

Lemma producer_lookup_above : forall p base q a,
  controls_below p base -> find_rule (graph_rules p) (base+q) a = None.
Proof.
  intros p base q a Bound.
  destruct (find_rule (graph_rules p) (base+q) a) as [r|] eqn:E; [|reflexivity].
  apply lookup_rule_found in E as [InR Match]. specialize (Bound _ InR).
  unfold rule_matches in Match. apply andb_true_iff in Match as [Eq _].
  apply Nat.eqb_eq in Eq. lia.
Qed.

Lemma framer_lookup_linked : forall producer yield base q a,
  controls_below producer base -> yield < base ->
  find_rule (graph_rules (with_result_framer producer yield base)) (base+q) a =
  option_map (offset_rule base) (find_rule result_rules q a).
Proof.
  intros producer yield base q a Bound Yield.
  cbn [with_result_framer append_graph_rules graph_rules].
  rewrite lookup_rule_concat, producer_lookup_above by exact Bound.
  cbn [find_rule].
  assert (E : rule_matches (exit_to_framer yield base) (base+q) a = false).
  { unfold exit_to_framer, rule_matches. cbn [rule_state rule_symbol].
    assert (D : (yield =? base+q) = false) by (apply Nat.eqb_neq; lia).
    now rewrite D. }
  now rewrite E, offset_lookup.
Qed.

Lemma offset_framer_step : forall producer yield base c d,
  controls_below producer base -> yield < base ->
  cursor_step native_result_framer c = Some d ->
  cursor_step (with_result_framer producer yield base) (offset_cursor base c) =
  Some (offset_cursor base d).
Proof.
  intros producer yield base [q l front] d Bound Yield Run.
  unfold cursor_step, offset_cursor in *. cbn [cur_state cur_left cur_front] in *.
  rewrite framer_lookup_linked by assumption.
  cbn [native_result_framer graph_rules] in Run.
  destruct (find_rule result_rules q (hd 0 front)) as [r|]; [|discriminate].
  injection Run as <-. cbn [option_map].
  destruct (rule_direction r) eqn:Dir; unfold offset_rule; cbn [rule_direction];
    now rewrite Dir.
Qed.

Lemma offset_framer_steps : forall producer yield base c d,
  controls_below producer base -> yield < base ->
  cursor_steps native_result_framer c d ->
  cursor_steps (with_result_framer producer yield base) (offset_cursor base c) (offset_cursor base d).
Proof.
  intros producer yield base c d Bound Yield Run.
  induction Run as [c|c d e Step Tail IH]; [constructor|].
  eapply cursor_more; [eapply offset_framer_step; eassumption|exact IH].
Qed.

Definition producer_returns (producer : graph_program) (yield : nat) (x : Input) (y : Output) :=
  exists tail, cursor_steps producer
    (Cursor (graph_start producer) [] (0 :: x))
    (Cursor yield [] (0 :: runtime_result_tape y tail)).

Theorem linked_result_framer_correct : forall producer yield base x y,
  controls_below producer base -> yield < base ->
  find_rule (graph_rules producer) yield 0 = None ->
  producer_returns producer yield x y ->
  exists tail, graph_computes (with_result_framer producer yield base) x
                         (encode_binary_output y ++ 0 :: tail).
Proof.
  intros producer yield base x y Bound Yield Exit [tail Runs].
  set (linked := with_result_framer producer yield base).
  set (dest := offset_cursor base
    (FRight 7 (0 :: repeat 1 (length y)) (wire_nats y ++ 0 :: tail))).
  assert (Trace : cursor_steps linked (Cursor (graph_start producer) [] (0::x)) dest).
  { eapply cursor_steps_trans with (b:=Cursor yield [] (0 :: runtime_result_tape y tail)).
    - unfold linked, with_result_framer. apply append_cursor_steps; exact Runs.
    - eapply cursor_more with
        (d := offset_cursor base (FRight 1 [3] (runtime_result_tape y tail))).
      + unfold cursor_step, linked. cbn [cur_state cur_left cur_front hd tl with_result_framer
          append_graph_rules graph_rules].
        rewrite lookup_rule_concat, Exit.
        cbn [find_rule].
        assert (E : rule_matches (exit_to_framer yield base) yield 0 = true).
        { unfold rule_matches, exit_to_framer. cbn [rule_state rule_symbol].
          now rewrite Nat.eqb_refl. }
        now rewrite E.
      + unfold linked, dest. apply offset_framer_steps; try assumption.
        pose proof (frame_runtime_values y [] 0 tail (Forall_nil _)) as H.
        cbn [length repeat Nat.add app] in H. now rewrite unmark_tagged_values in H. }
  destruct (cursor_steps_native _ _ _ 1%Z Trace eq_refl) as [z [Odd Steps]].
  set (finish := cursor_snapshot dest z) in *.
  exists tail, (encode_config finish). split; [exact Steps|]. split.
  - rewrite graph_step_encode_rule_cases by exact Odd.
    unfold finish, dest, cursor_snapshot, offset_cursor, FRight, CRight, tape_front.
    cbn [cur_state cur_front snap_state snap_head phase_state]. unfold linked.
    rewrite framer_lookup_linked by assumption. reflexivity.
  - rewrite decode_output_encode by exact Odd.
    unfold finish, dest, cursor_snapshot, offset_cursor, FRight, CRight, tape_front, tape_output.
    cbn [cur_left cur_front snap_left snap_head snap_right rev].
    rewrite rev_repeat. rewrite <- wire_output_encode. unfold wire_nat.
    assert (N : hd 0 (wire_nats y ++ 0::tail) :: tl (wire_nats y ++ 0::tail) =
                 wire_nats y ++ 0::tail).
    { destruct (wire_nats y); reflexivity. }
    rewrite N. now repeat rewrite <- app_assoc.
Qed.

(* Appending continuation rules can extend a run only where the original
   rule table has no step. In particular it cannot make a truly divergent
   producer converge. *)
Lemma appended_run_implies_prefix_halt : forall p extra s n last,
  native_run (append_graph_rules p extra) s n = Some last ->
  exists fuel stopped, native_run p s fuel = Some stopped.
Proof.
  intros p extra s n. revert s.
  induction n as [|n IH]; intros s last Run;
    rewrite native_run_lookup in Run;
    cbn [append_graph_rules graph_rules] in Run; rewrite lookup_rule_concat in Run;
    destruct (find_rule (graph_rules p) (snap_state s) (snap_head s)) as [r|] eqn:E.
  - discriminate.
  - exists 0, s. now rewrite native_run_lookup, E.
  - destruct (IH _ _ Run) as [fuel [stopped H]].
    exists (S fuel), stopped. now rewrite native_run_lookup, E.
  - exists 0, s. now rewrite native_run_lookup, E.
Qed.

Lemma appended_graph_halt_implies_prefix_halt : forall p extra x,
  graph_halts_on (append_graph_rules p extra) x -> graph_halts_on p x.
Proof.
  intros p extra x [n [last Run]]%native_halts_iff_graph.
  apply native_halts_iff_graph. eapply appended_run_implies_prefix_halt.
  exact Run.
Qed.

(* Complete conditional endpoint theorem. The unproved production property
   is explicit: on every halt the producer must yield a properly placed
   runtime value tape. The statement neither assumes the linked framer nor
   an output equality, and it covers wrong outputs and divergence. *)
Theorem linked_result_framer_observes_exactly_producer : forall producer yield base x,
  controls_below producer base -> yield < base ->
  find_rule (graph_rules producer) yield 0 = None ->
  (graph_halts_on producer x -> exists y, producer_returns producer yield x y) ->
  forall y,
  producer_returns producer yield x y <->
  exists raw, graph_computes (with_result_framer producer yield base) x raw /\
              strict_decode_binary_output raw = Some y.
Proof.
  intros producer yield base x Below Yield Exit Coverage y. split.
  - intro Return.
    destruct (linked_result_framer_correct _ _ _ _ _ Below Yield Exit Return) as [tail Run].
    exists (encode_binary_output y ++ 0::tail). split; [exact Run|].
    apply strict_decode_binary_output_exact. now exists (0::tail).
  - intros [raw [Run Dec]].
    assert (Halt : graph_halts_on (with_result_framer producer yield base) x).
    { destruct Run as [g [Trace [Stop _]]]. now exists g. }
    unfold with_result_framer in Halt. apply appended_graph_halt_implies_prefix_halt in Halt.
    destruct (Coverage Halt) as [observed Return].
    destruct (linked_result_framer_correct _ _ _ _ _ Below Yield Exit Return) as [tail Ref].
    assert (E : raw = encode_binary_output observed ++ 0::tail).
    { eapply native_graph_output_unique; eassumption. }
    subst raw. assert (Correct : strict_decode_binary_output
      (encode_binary_output observed ++ 0::tail) = Some observed).
    { apply strict_decode_binary_output_exact. now exists (0::tail). }
    assert (observed = y) by congruence. now subst observed.
Qed.

(* A nontrivial linked producer: its result changes with the input bit.
   It writes the runtime value stream on its own tape before yielding. *)
Definition bit_result_producer : graph_program :=
  GraphProgram 0
    [GraphRule 0 0 1 0 GoRight;
     GraphRule 1 0 2 0 GoRight; GraphRule 1 1 3 1 GoRight;
     GraphRule 2 0 5 2 GoLeft; GraphRule 3 0 4 0 GoRight;
     GraphRule 4 0 6 2 GoLeft;
     GraphRule 5 0 8 0 GoLeft;
     GraphRule 6 0 7 0 GoLeft; GraphRule 7 1 8 1 GoLeft].

Definition linked_bit_result := with_result_framer bit_result_producer 8 10.

Lemma bit_result_producer_returns : forall b : bool,
  producer_returns bit_result_producer 8 [bit_to_nat b] [bit_to_nat b].
Proof.
  intros []; exists [];
    repeat (eapply cursor_more; [reflexivity|]); constructor.
Qed.

Example linked_framer_keeps_runtime_choice : forall b : bool,
  option_map (fun s => strict_decode_binary_output (tape_output s))
    (native_run linked_bit_result
      (native_initial linked_bit_result [bit_to_nat b]) 80)
  = Some (Some [bit_to_nat b]).
Proof. intros []; vm_compute; reflexivity. Qed.

Example linked_framer_does_not_turn_loop_into_output :
  native_run
    (with_result_framer (GraphProgram 0 [GraphRule 0 0 0 0 GoRight]) 1 10)
    (native_initial (GraphProgram 0 [GraphRule 0 0 0 0 GoRight]) [])
    100 = None.
Proof. vm_compute. reflexivity. Qed.

(* The exact remaining endpoint obligation, stated without a change to the
   public input or output grammar. A usable universal producer must parse
   and simulate the query, not just halt on a UTM input prepared elsewhere. *)
Theorem fixed_runtime_producer_to_binary_universal : forall producer yield base,
  controls_below producer base -> yield < base ->
  find_rule (graph_rules producer) yield 0 = None ->
  (forall p x y, graph_computes p x y <->
     producer_returns producer yield (encode_binary_input p x) y) ->
  (forall p x, graph_halts_on producer (encode_binary_input p x) ->
     exists y, producer_returns producer yield (encode_binary_input p x) y) ->
  binary_universal_statement (with_result_framer producer yield base).
Proof.
  intros producer yield base Below Yield Exit Producer Coverage.
  apply binary_universal_iff_strict_observation. intros p x y.
  apply (iff_trans (Producer p x y)).
  apply linked_result_framer_observes_exactly_producer; auto.
Qed.
