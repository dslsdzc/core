(* Specialization with a fixed base rule table. Writing the literal to the
   left of the original input needs no physical shift, input-length test,
   or deletion. It therefore works on arbitrary runtime words, even with
   embedded zeros. The literal is encoded with nonzero symbols 1 and 2. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphFacts GraphRewrite Simulation GraphDecider
  GraphCompleteness NativeLengthParser NativeClosedSpecialization NativeBootHalt
  NativeRoundMacro NativeMacroRefinement NativeUnaryCompare NativeWitnessEntry ProgramEncoding
  BinaryUniversal StrictBinaryOutput.
Import ListNotations.
Unset Implicit Arguments.
Local Open Scope nat_scope.

Definition left_write a := Motion 0 a GoLeft.
Definition literal_prefix_script literal := left_write 0 :: map left_write (rev literal).
Definition literal_prefix_payload literal x := literal ++ 0::x.
Definition literal_prefix_program (p : graph_program) literal :=
  GraphProgram (graph_sink p) (graph_rules p ++
    script_rules (graph_sink p) (graph_start p) (literal_prefix_script literal)).

Lemma left_write_script : forall xs r,
  eval_script (map left_write xs) ([],0::r) = Some ([],0::rev xs++r).
Proof.
  induction xs as [|a xs IH]; intro r; [reflexivity|].
  cbn [eval_script script_tick map left_write hd tl read_cell write_cell move_head_dir Nat.eqb].
  rewrite IH. cbn [rev]. now rewrite <- app_assoc.
Qed.

Lemma prefix_script_writes_exactly : forall literal x,
  eval_script (literal_prefix_script literal) ([],0::x) =
    Some ([],0::literal_prefix_payload literal x).
Proof.
  intros. unfold literal_prefix_script.
  change (eval_script (map left_write (rev literal)) ([],0::0::x) =
    Some ([],0::literal_prefix_payload literal x)).
  now rewrite left_write_script,rev_involutive.
Qed.

Lemma literal_prefix_enters_exactly : forall p literal x,
  exists z, Z.odd z = true /\
    graph_steps (literal_prefix_program p literal)
      (graph_initial (literal_prefix_program p literal) x)
      (encode_config (rebase_snapshot (native_initial p (literal_prefix_payload literal x)) z)).
Proof.
  intros p literal x.
  pose proof (script_rules_execute (literal_prefix_script literal) (graph_sink p) (graph_start p)
    [] (0::x) ([],0::literal_prefix_payload literal x) (graph_rules p)
    ltac:(discriminate) (old_source_low p) (prefix_script_writes_exactly literal x)) as S.
  destruct (cursor_steps_native _ _ _ 1%Z S eq_refl) as (z & Odd & R).
  now exists z.
Qed.

Lemma literal_prefix_lookup_low : forall p literal q a,
  q < graph_sink p ->
  find_rule (graph_rules (literal_prefix_program p literal)) q a = find_rule (graph_rules p) q a.
Proof.
  intros p literal q a Q. cbn [literal_prefix_program graph_rules].
  rewrite lookup_rule_concat. destruct (find_rule (graph_rules p) q a); [reflexivity|].
  destruct (find_rule _ q a) as [r|] eqn:E;[|reflexivity].
  apply lookup_rule_found in E as [I M]. unfold rule_matches in M.
  apply andb_true_iff in M as [K _]. apply Nat.eqb_eq in K.
  pose proof (script_sources_ge _ _ _ _ I). lia.
Qed.

Lemma literal_prefix_run_low : forall p literal fuel s,
  snap_state s < graph_sink p ->
  native_run (literal_prefix_program p literal) s fuel = native_run p s fuel.
Proof.
  intros p literal fuel. induction fuel as [|fuel IH]; intros s Q;
    rewrite !native_run_lookup,literal_prefix_lookup_low by exact Q.
  - reflexivity.
  - destruct (find_rule (graph_rules p) (snap_state s) (snap_head s)) as [r|] eqn:E; [|reflexivity].
    apply IH. apply lookup_rule_found in E as [I _].
    pose proof (old_next_low _ _ I) as N. unfold rule_result.
    now destruct (rule_direction r).
Qed.

Lemma rebase_preserves_native_output : forall p fuel s z,
  option_map tape_output (native_run p (rebase_snapshot s z) fuel) =
  option_map tape_output (native_run p s fuel).
Proof.
  intros. pose proof (run_rebased p fuel s z) as E.
  apply (f_equal (option_map tape_output)) in E.
  destruct (native_run p (rebase_snapshot s z) fuel) as [t|],
    (native_run p s fuel) as [u|]; try discriminate; exact E.
Qed.

Lemma native_output_graph_computes : forall p s y,
  valid_tm_config s ->
  (exists g, graph_steps p (encode_config s) g /\ graph_step p g = None /\ decode_output g = Some y) <->
  (exists k t, native_run p s k = Some t /\ tape_output t = y).
Proof.
  intros p s y V. split.
  - intros (g & T & F & O). destruct (native_run_complete p _ _ T F s eq_refl V) as (n & t & R & ->).
    pose proof (@comparator_run_valid p n s t V R) as TV.
    unfold decode_output in O. rewrite decode_encode in O by exact TV. cbn [option_map] in O.
    injection O as <-. now exists n,t.
  - intros (n & t & E & Out).
    pose proof (@comparator_run_valid p n s t V E) as TV.
    destruct (native_run_sound p n s t V E) as [T F].
    exists (encode_config t). split; [exact T|]. split; [exact F|].
    unfold decode_output. rewrite decode_encode by exact TV. cbn [option_map];now rewrite Out.
Qed.

Lemma graph_output_after_known_prefix : forall p g m y,
  graph_steps p g m ->
  (exists t, graph_steps p g t /\ graph_step p t = None /\ decode_output t = Some y) <->
  (exists t, graph_steps p m t /\ graph_step p t = None /\ decode_output t = Some y).
Proof.
  intros p g m y Head. split; intros (t & T & Stop & Out); exists t; split; [|now split| |now split].
  - apply exact_paths_of_graph in Head as (j & H). apply exact_paths_of_graph in T as (k & F).
    destruct (exact_path_cancel_to_stop _ _ _ _ H _ _ F Stop) as (rest & _ & Tail).
    apply exact_paths_of_graph. now exists rest.
  - induction Head; [exact T|econstructor;eauto].
Qed.

Theorem literal_prefix_preserves_output : forall p literal x y,
  graph_computes (literal_prefix_program p literal) x y <->
  graph_computes p (literal_prefix_payload literal x) y.
Proof.
  intros p literal x y. destruct (literal_prefix_enters_exactly p literal x) as (z & Odd & Run).
  set (s := native_initial p (literal_prefix_payload literal x)).
  unfold graph_computes. fold s in Run.
  rewrite (graph_output_after_known_prefix _ _ _ y Run).
  change ((exists g, graph_steps (literal_prefix_program p literal) (encode_config (rebase_snapshot s z)) g /\
    graph_step (literal_prefix_program p literal) g = None /\ decode_output g = Some y) <->
    (exists g, graph_steps p (encode_config s) g /\ graph_step p g = None /\ decode_output g = Some y)).
  rewrite !native_output_graph_computes by (exact Odd || apply native_initial_valid).
  assert (Eq : forall k,
    option_map tape_output (native_run (literal_prefix_program p literal) (rebase_snapshot s z) k) =
    option_map tape_output (native_run p s k)).
  { intro k. rewrite literal_prefix_run_low; [apply rebase_preserves_native_output|apply old_start_low]. }
  split; intros (k & t & R & O); specialize (Eq k); rewrite R in Eq.
  - destruct (native_run p s k) as [u|] eqn:E; [|discriminate]. exists k,u. split; [exact E|].
    cbn [option_map] in Eq. congruence.
  - destruct (native_run (literal_prefix_program p literal) (rebase_snapshot s z) k)
      as [u|] eqn:E; [|discriminate]. exists k,u. split; [exact E|].
    cbn [option_map] in Eq. congruence.
Qed.
