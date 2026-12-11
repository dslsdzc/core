(* Relate the private interpreter's macro semantics to the original
   graph program, not just to a host reference evaluator. *)
From Stdlib Require Import List ZArith.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation NativeLengthParser
  NativeRoundAssembler NativeRoundBand NativeMacroRefinement NativeRoundMacro.
Import ListNotations.
Local Open Scope nat_scope.

Lemma simulated_once_valid : forall rules s t,
  valid_tm_config s -> simulated_step rules s = Some t -> valid_tm_config t.
Proof.
  intros rules s t V E. unfold simulated_step in E.
  destruct (find_rule rules (snap_state s) (snap_head s)) as [r|]; [|discriminate].
  inversion E; subst. now apply rule_result_valid.
Qed.

Lemma original_graph_step_is_snapshot_step : forall p s,
  valid_tm_config s ->
  graph_step p (encode_config s) =
    option_map encode_config (simulated_step (graph_rules p) s).
Proof.
  intros p s V. rewrite graph_step_encode_rule_cases by exact V.
  unfold simulated_step. now destruct (find_rule (graph_rules p) (snap_state s) (snap_head s)).
Qed.

Lemma original_graph_trace_of_snapshot : forall p n s t,
  exact_path (simulated_step (graph_rules p)) n s t ->
  valid_tm_config s ->
  exact_path (graph_step p) n (encode_config s) (encode_config t) /\ valid_tm_config t.
Proof.
  intros p n s t Run. induction Run as [s|n s mid t Step Tail IH]; intro V.
  - split; [constructor|exact V].
  - destruct (IH (simulated_once_valid _ _ _ V Step)) as [Trace Last].
    split; [|exact Last]. eapply exact_more; [|exact Trace].
    rewrite original_graph_step_is_snapshot_step by exact V. now rewrite Step.
Qed.

Lemma original_snapshot_trace_of_graph : forall p n g h,
  exact_path (graph_step p) n g h ->
  forall s, g = encode_config s -> valid_tm_config s ->
  exists t, exact_path (simulated_step (graph_rules p)) n s t /\
     valid_tm_config t /\ h = encode_config t.
Proof.
  intros p n g h Run.
  induction Run as [g|n g mid h Step Path IH]; intros s E V.
  - exists s. now split; [constructor|split].
  - rewrite E, original_graph_step_is_snapshot_step in Step by exact V.
    destruct (simulated_step (graph_rules p) s) as [next|] eqn:R; [|discriminate].
    injection Step as <-.
    destruct (IH next eq_refl (simulated_once_valid _ _ _ V R))
      as (t & Trace & VT & Final).
    exists t. split; [eapply exact_more; eassumption|now split].
Qed.

Theorem native_private_matches_original_halt : forall p older s g,
  valid_tm_config s ->
  graph_round_relation (graph_rules p) older s g ->
  (graph_halts native_round_interpreter g <-> graph_halts p (encode_config s)).
Proof.
  intros p older s g V R. rewrite (native_private_round_halts_iff _ _ _ _ R).
  split.
  - intros (n & t & Run & Done).
    destruct (original_graph_trace_of_snapshot _ _ _ _ Run V) as [Trace VT].
    exists (encode_config t). split.
    + apply exact_paths_of_graph. now exists n.
    + rewrite original_graph_step_is_snapshot_step by exact VT. now rewrite Done.
  - intros (h & Trace & Done). apply exact_paths_of_graph in Trace as (n & Graph).
    destruct (original_snapshot_trace_of_graph _ _ _ _ Graph s eq_refl V)
      as (t & Run & VT & Last).
    exists n,t. split; [exact Run|].
    rewrite Last, original_graph_step_is_snapshot_step in Done by exact VT.
    destruct (simulated_step (graph_rules p) t); [discriminate|reflexivity].
Qed.

Corollary native_preloaded_matches_original_halt : forall p s r discarded older z,
  valid_tm_config s -> Z.odd z = true ->
  find_rule (graph_rules p) (snap_state s) (snap_head s) = Some r ->
  (graph_halts native_round_interpreter
    (encode_config (cursor_snapshot (banded_writeback s r (graph_rules p) discarded older) z)) <->
   graph_halts p (encode_config s)).
Proof.
  intros p s r discarded older z V Odd F.
  apply (native_private_matches_original_halt p older s); [exact V|].
  exists (banded_writeback s r (graph_rules p) discarded older),z.
  split; [exact Odd|]. split; [|reflexivity].
  unfold round_relation. rewrite F. now exists discarded.
Qed.

(* Every actual halt retains the configuration of a genuinely halted
   original program. The retained payload is not yet a public wire frame. *)
Theorem native_private_final_matches_original : forall p older s g h,
  valid_tm_config s ->
  graph_round_relation (graph_rules p) older s g ->
  graph_steps native_round_interpreter g h ->
  graph_step native_round_interpreter h = None ->
  exists t, graph_steps p (encode_config s) (encode_config t) /\
    graph_step p (encode_config t) = None /\
    final_configuration (graph_rules p) older t h.
Proof.
  intros p older s g h V Rel Run Stop.
  apply exact_paths_of_graph in Run as (n & Trace).
  set (rules := graph_rules p) in *.
  destruct (positive_macro_reflects_halt
    (simulated_step rules) (graph_step native_round_interpreter)
    (graph_round_relation rules older) (final_configuration rules older)
    (fun a b t => native_graph_positive_cycle rules older a t b)
    (native_graph_terminal_cycle rules older) n g h Trace Stop s Rel)
    as (m & t & Source & Done & Out).
  destruct (original_graph_trace_of_snapshot _ _ _ _ Source V) as [Path VT].
  exists t. split; [apply exact_paths_of_graph; now exists m|].
  split; [|exact Out].
  rewrite original_graph_step_is_snapshot_step by exact VT.
  fold rules. now rewrite Done.
Qed.
