(* Compile a natural halt (missing rule) into a finite, explicit handoff.
   The trigger's original first-match rules take precedence.  The one
   handoff step preserves the read symbol and moves in the chosen direction.
   This is a control interface, not yet an input-isolating wait_then. *)
From Stdlib Require Import List Bool PeanoNat Lia.
From CoreGraphRice Require Import Base TM Graph GraphFacts GraphRewrite Simulation
  GraphDecider GraphCompleteness UniversalPrefix FixedGraphHalting NativeClosedSpecialization.
Import ListNotations.
Local Open Scope nat_scope.

Definition halt_handoff_rule p d q a :=
  GraphRule q a (graph_sink p) a d.
Definition halt_handoff_rules p input_symbols d :=
  let exit := graph_sink p in
  let symbols := nodup Nat.eq_dec (graph_symbols p input_symbols) in
  flat_map (fun q => map (fun a => GraphRule q a exit a d) symbols)
    (nodup Nat.eq_dec (graph_control_states p)).
Definition halt_handoff p input_symbols d :=
  GraphProgram (graph_start p)
    (graph_rules p ++ halt_handoff_rules p input_symbols d).
Definition handoff_snapshot p d s :=
  rule_result s (halt_handoff_rule p d (snap_state s) (snap_head s)).

Lemma halt_handoff_lookup : forall p sigma d q a,
  In q (graph_control_states p) -> In a (graph_symbols p sigma) ->
  find_rule (graph_rules (halt_handoff p sigma d)) q a =
    Some (match find_rule (graph_rules p) q a with
          | Some r => r | None => halt_handoff_rule p d q a end).
Proof.
  intros p sigma d q a Q A. cbn [halt_handoff graph_rules].
  rewrite lookup_rule_concat. destruct (find_rule (graph_rules p) q a); [reflexivity|].
  assert (I : In (halt_handoff_rule p d q a) (halt_handoff_rules p sigma d)).
  { unfold halt_handoff_rules. apply in_flat_map. exists q. split.
    - now apply nodup_In.
    - apply in_map, nodup_In. exact A. }
  assert (M : rule_matches (halt_handoff_rule p d q a) q a = true).
  { unfold rule_matches, halt_handoff_rule. cbn. now rewrite !Nat.eqb_refl. }
  destruct (find_rule (halt_handoff_rules p sigma d) q a) as [r|] eqn:R.
  2: exfalso; exact (lookup_rule_missing _ _ _ _ I M R).
  apply lookup_rule_found in R as [J N].
  unfold halt_handoff_rules in J. apply in_flat_map in J as (q' & _ & J).
  apply in_map_iff in J as (a' & <- & _).
  unfold rule_matches, halt_handoff_rule in N. cbn in N.
  apply andb_true_iff in N as [K L]. apply Nat.eqb_eq in K,L. now subst q' a'.
Qed.

Lemma halt_handoff_sink : forall p sigma d a,
  find_rule (graph_rules (halt_handoff p sigma d)) (graph_sink p) a = None.
Proof.
  intros. cbn [halt_handoff graph_rules].
  rewrite lookup_rule_concat, lookup_original_sink_none.
  apply below_rules_none. intros r I. unfold halt_handoff_rules in I.
  apply in_flat_map in I as (q & Q & I).
  apply in_map_iff in I as (b & <- & _).
  unfold halt_handoff_rule. cbn [rule_state]. unfold graph_sink.
  apply Nat.lt_succ_r, graph_max_contains. apply in_or_app. left. now apply nodup_In in Q.
Qed.

Lemma handoff_snapshot_control : forall p d s,
  snap_state (handoff_snapshot p d s) = graph_sink p.
Proof. intros p [] s; reflexivity. Qed.

Definition handoff_domain p sigma s :=
  In (snap_state s) (graph_control_states p) /\
  snapshot_symbols (graph_symbols p sigma) s.

Lemma handoff_domain_initial : forall p sigma x,
  Forall (fun a => In a sigma) x -> handoff_domain p sigma (native_initial p x).
Proof.
  intros p sigma x X. repeat split; try (left;reflexivity); try constructor.
  eapply Forall_impl; [|exact X].
  intros a A. right. apply in_or_app. now left.
Qed.

Lemma handoff_domain_step : forall p sigma s r,
  handoff_domain p sigma s ->
  In r (graph_rules p) -> handoff_domain p sigma (rule_result s r).
Proof.
  intros p sigma s r [_ T] I. split.
  - unfold graph_control_states, rule_result; destruct (rule_direction r);
      cbn [snap_state]; right; now apply in_map.
  - apply rule_result_keeps_symbols; [now left| |exact T].
    right. apply in_or_app. right. now apply in_map.
Qed.

Lemma halt_handoff_no_zero_fuel : forall p sigma d s,
  handoff_domain p sigma s -> native_run (halt_handoff p sigma d) s 0 = None.
Proof.
  intros p sigma d s [Q [_ [A _]]]. rewrite native_run_lookup, halt_handoff_lookup by assumption.
  reflexivity.
Qed.

Theorem halt_handoff_exact_run : forall p sigma d k s,
  handoff_domain p sigma s ->
  native_run (halt_handoff p sigma d) s (S k) =
    option_map (handoff_snapshot p d) (native_run p s k).
Proof.
  intros p sigma d k. induction k as [|k IH]; intros s D;
    destruct D as [Q T]; pose proof (proj1 (proj2 T)) as A;
    rewrite (native_run_lookup _ s (S _)), (native_run_lookup p s),
      halt_handoff_lookup by assumption;
    destruct (find_rule (graph_rules p) (snap_state s) (snap_head s)) as [r|] eqn:E.
  - apply halt_handoff_no_zero_fuel. eapply handoff_domain_step; [now split|].
    now apply lookup_rule_found in E as [I _].
  - change (native_run (halt_handoff p sigma d) (handoff_snapshot p d s) 0 = Some (handoff_snapshot p d s)).
    now rewrite native_run_lookup, handoff_snapshot_control, halt_handoff_sink.
  - apply IH. eapply handoff_domain_step; [now split|].
    now apply lookup_rule_found in E as [I _].
  - change (native_run (halt_handoff p sigma d) (handoff_snapshot p d s) (S k) = Some (handoff_snapshot p d s)).
    now rewrite native_run_lookup, handoff_snapshot_control, halt_handoff_sink.
Qed.

Theorem halt_handoff_halts_iff : forall p sigma d x,
  Forall (fun a => In a sigma) x ->
  graph_halts_on (halt_handoff p sigma d) x <-> graph_halts_on p x.
Proof.
  intros p sigma d x X. rewrite !native_halts_iff_graph.
  change ((exists k t, native_run (halt_handoff p sigma d) (native_initial p x) k = Some t) <-> (exists k t, native_run p (native_initial p x) k = Some t)).
  pose proof (@handoff_domain_initial p sigma x X) as D.
  split.
  - intros ([|k] & t & R).
    + rewrite halt_handoff_no_zero_fuel in R by exact D. discriminate.
    + rewrite halt_handoff_exact_run in R by exact D.
      destruct (native_run p (native_initial p x) k) as [v|] eqn:E; [now exists k,v|discriminate].
  - intros (k & t & R). exists (S k), (handoff_snapshot p d t).
    now rewrite halt_handoff_exact_run, R by exact D.
Qed.

(* The continuation can be appended before simulation. It cannot intercept
   the trigger; all live trigger controls are strictly below the checkpoint.
   This runner merely OBSERVES the checkpoint. It is not a halt oracle. *)
Definition attach_handoff p sigma d tail :=
  GraphProgram (graph_start p) (graph_rules (halt_handoff p sigma d) ++ tail).

Fixpoint inspect_checkpoint p target s fuel : option snapshot :=
  if snap_state s =? target then Some s else
  match fuel with
  | 0 => None
  | S k =>
    match find_rule (graph_rules p) (snap_state s) (snap_head s) with
    | None => None
    | Some r => inspect_checkpoint p target (rule_result s r) k
    end
  end.

Lemma handoff_domain_below : forall p sigma s,
  handoff_domain p sigma s -> snap_state s < graph_sink p.
Proof.
  intros p sigma s [Q _]. unfold graph_sink. apply Nat.lt_succ_r, graph_max_contains.
  apply in_or_app. now left.
Qed.

Theorem attached_handoff_exact_checkpoint : forall p sigma d tail k s,
  handoff_domain p sigma s ->
  inspect_checkpoint (attach_handoff p sigma d tail) (graph_sink p) s (S k) =
    option_map (handoff_snapshot p d) (native_run p s k).
Proof.
  intros p sigma d tail k. induction k as [|k IH]; intros s D;
    assert (N : (snap_state s =? graph_sink p) = false)
      by (apply Nat.eqb_neq; pose proof (@handoff_domain_below _ _ _ D); lia);
    destruct D as [Q T]; pose proof (proj1 (proj2 T)) as A;
    cbn [inspect_checkpoint]; rewrite N;
    cbn [attach_handoff graph_rules]; fold (graph_rules (halt_handoff p sigma d));
    rewrite lookup_rule_concat, halt_handoff_lookup, native_run_lookup by assumption;
    destruct (find_rule (graph_rules p) (snap_state s) (snap_head s)) as [r|] eqn:E;
    assert (Next : forall r', In r' (graph_rules p) ->
      handoff_domain p sigma (rule_result s r')) by (intros; now apply handoff_domain_step).
  - cbn [inspect_checkpoint].
    assert (P : snap_state (rule_result s r) < graph_sink p).
    { apply (@handoff_domain_below p sigma _). apply Next. now apply lookup_rule_found in E as [I _]. }
    destruct (snap_state (rule_result s r) =? graph_sink p) eqn:K; [|reflexivity].
    apply Nat.eqb_eq in K. lia.
  - fold (handoff_snapshot p d s). cbn [inspect_checkpoint].
    now rewrite handoff_snapshot_control, Nat.eqb_refl.
  - apply IH, Next. now apply lookup_rule_found in E as [I _].
  - fold (handoff_snapshot p d s).
    change (inspect_checkpoint (attach_handoff p sigma d tail) (graph_sink p)
      (handoff_snapshot p d s) (S k) = Some (handoff_snapshot p d s)).
    cbn [inspect_checkpoint].
    now rewrite handoff_snapshot_control, Nat.eqb_refl.
Qed.

Lemma inspect_checkpoint_sound : forall p target k s t,
  valid_tm_config s -> inspect_checkpoint p target s k = Some t ->
  snap_state t = target /\ graph_steps p (encode_config s) (encode_config t).
Proof.
  intros p target k. induction k as [|k IH]; intros s t V H;
    cbn [inspect_checkpoint] in H;
    destruct (snap_state s =? target) eqn:E.
  - inversion H; subst t. split; [now apply Nat.eqb_eq|constructor].
  - discriminate.
  - inversion H; subst t. split; [now apply Nat.eqb_eq|constructor].
  - destruct (find_rule (graph_rules p) (snap_state s) (snap_head s)) as [r|] eqn:R;
      [|discriminate].
    destruct (IH _ _ (rule_result_valid _ _ V) H) as [C Trace].
    split; [exact C|]. eapply GraphStepsStep; [|exact Trace].
    now rewrite graph_step_encode_rule_cases, R by exact V.
Qed.

Lemma inspect_checkpoint_complete : forall p target g u,
  graph_steps p g u ->
  forall s, valid_tm_config s -> g = encode_config s ->
  (exists t, u = encode_config t /\ snap_state t = target) ->
  exists k t, inspect_checkpoint p target s k = Some t.
Proof.
  intros p target g u T. induction T as [g|g mid u Step Rest IH];
    intros s V G [t [U C]]; subst g.
  - assert (Q : snap_state s = target).
    { apply (f_equal find_control) in U. rewrite !find_control_encode in U.
      unfold control_node in U. now injection U as ->. }
    exists 0,s. cbn [inspect_checkpoint]. now rewrite Q, Nat.eqb_refl.
  - destruct (snap_state s =? target) eqn:E.
    + exists 0,s. cbn [inspect_checkpoint]. now rewrite E.
    + rewrite graph_step_encode_rule_cases in Step by exact V.
      destruct (find_rule (graph_rules p) (snap_state s) (snap_head s)) as [r|] eqn:R;
        [|discriminate].
      injection Step as <-.
      destruct (IH (rule_result s r) (rule_result_valid _ _ V) eq_refl
        ltac:(now exists t)) as (k & z & Z).
      exists (S k),z. cbn [inspect_checkpoint]. now rewrite E,R.
Qed.

Theorem attached_graph_reaches_handoff_iff : forall p sigma d tail x,
  Forall (fun a => In a sigma) x ->
  (exists t, snap_state t = graph_sink p /\
    graph_steps (attach_handoff p sigma d tail)
      (graph_initial (attach_handoff p sigma d tail) x) (encode_config t))
  <-> graph_halts_on p x.
Proof.
  intros p sigma d tail x X.
  pose proof (@handoff_domain_initial p sigma x X) as D.
  change ((exists t, snap_state t = graph_sink p /\
    graph_steps (attach_handoff p sigma d tail) (encode_config (native_initial p x)) (encode_config t))
    <-> graph_halts_on p x).
  rewrite native_halts_iff_graph. split.
  - intros (t & T & R).
    destruct (@inspect_checkpoint_complete _ (graph_sink p) _ _ R
      (native_initial p x) (native_initial_valid p x) eq_refl ltac:(now exists t))
      as ([|k] & u & U).
    + cbn [inspect_checkpoint] in U.
      assert (N : (snap_state (native_initial p x) =? graph_sink p) = false).
      { apply Nat.eqb_neq. pose proof (@handoff_domain_below p sigma _ D). lia. }
      rewrite N in U. discriminate.
    + rewrite attached_handoff_exact_checkpoint in U by exact D.
      destruct (native_run p (native_initial p x) k) as [v|] eqn:E;
        [now exists k,v|discriminate].
  - intros (k & t & R).
    assert (E : inspect_checkpoint (attach_handoff p sigma d tail) (graph_sink p)
      (native_initial p x) (S k) = Some (handoff_snapshot p d t)).
    { now rewrite attached_handoff_exact_checkpoint, R by exact D. }
    exists (handoff_snapshot p d t).
    eapply inspect_checkpoint_sound; [apply native_initial_valid|exact E].
Qed.

Definition closed_trigger query :=
  specialize_closed_graph universal_graph_program_prefix query.

Definition closed_trigger_handoff query d tail :=
  attach_handoff (closed_trigger query) [] d tail.

Corollary closed_trigger_reaches_handoff_iff : forall query d tail,
  (exists t, snap_state t = graph_sink (closed_trigger query) /\
    graph_steps (closed_trigger_handoff query d tail)
      (graph_initial (closed_trigger_handoff query d tail) []) (encode_config t))
  <-> fixed_graph_halt query.
Proof.
  intros query d tail. unfold closed_trigger_handoff.
  rewrite attached_graph_reaches_handoff_iff by constructor.
  apply specialize_closed_graph_halts.
Qed.
