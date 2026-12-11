(* A fixed wait gate, with the trigger supplied on the tape. This module
   proves exact internal target output; public physical publication is a
   separate boundary, so the left allocation of scratch is never observed. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphFacts GraphRewrite Simulation GraphDecider
  GraphCompleteness NativeRuntimeTrigger NativeFoldIsolation NativeFoldSimulation
  NativeWitnessWindow NativeWitnessEntry NativeWitnessLink NativeOutputReachability
  NativeUnaryCompare NativeResultLink NativeRoundMacro NativeMacroRefinement
  NativeBootLink NativePublicBoot NativeLiteralPrefix NativeClosedSpecialization NativePublicWait BinaryUniversal FiniteAlphabet ProgramEncoding.
Import ListNotations.
Unset Implicit Arguments.
Local Open Scope nat_scope.

Definition runtime_trigger_bound p := max 2 (trigger_alphabet_bound p).
Lemma runtime_trigger_bound_positive : forall p, 1 < runtime_trigger_bound p.
Proof. intros. unfold runtime_trigger_bound. lia. Qed.
Lemma runtime_trigger_bound_writes : forall p, fold_writes_fit p (runtime_trigger_bound p).
Proof.
  intros p r I. pose proof (trigger_writes_fit p r I).
  unfold runtime_trigger_bound. lia.
Qed.

Definition runtime_wait p target :=
  let B := runtime_trigger_bound p in
  wait_for_target (runtime_isolated_trigger p B) (runtime_release_control p B) target (fold_span B).

Lemma runtime_checkpoint_below_sink : forall p B, 0<B ->
  runtime_release_control p B < graph_sink (runtime_isolated_trigger p B).
Proof.
  intros p B P. eapply Nat.lt_trans;[apply release_checkpoint_below_sink;exact P|].
  change (runtime_loader_base p B < graph_sink (runtime_isolated_trigger p B)).
  unfold graph_sink. apply Nat.lt_succ_r,graph_max_contains,in_or_app. left. now left.
Qed.

Theorem runtime_wait_reaches_exact_target : forall p target trigger_bits bits,
  graph_halts_on p (trigger_wire_bits trigger_bits) ->
  exists ready, valid_tm_config ready /\
    graph_steps (runtime_wait p target) (graph_initial (runtime_wait p target) (runtime_trigger_word trigger_bits (witness_wire bits)))
      (encode_config ready) /\
    (forall k final, native_run (runtime_wait p target) ready k = Some final ->
      exists raw, read_window_result final = Some raw) /\
    forall raw, exact_window_result (runtime_wait p target) ready raw <->
      exists k final, native_run target (native_initial target (witness_wire bits)) k = Some final /\
        tape_output final = raw.
Proof.
  intros p target trigger_bits bits Halt.
  set (B := runtime_trigger_bound p).
  set (xs := witness_wire bits).
  set (trigger := runtime_isolated_trigger p B).
  set (checkpoint := runtime_release_control p B).
  set (cap := fold_span B).
  set (linked := wait_for_target trigger checkpoint target cap).
  set (base := graph_sink (witness_window target cap)).
  set (shift := S (graph_sink trigger)).
  assert (Pos : 1 < B) by apply runtime_trigger_bound_positive.
  assert (Cap : 0 < cap) by (unfold cap,fold_span;nia).
  destruct (runtime_isolated_releases_exact_suffix p B trigger_bits xs Pos (runtime_trigger_bound_writes p) Halt)
    as (rel & T & Q & A & R & V & (origin & scratch & Left & Mark & Plain) & Stop).
  assert (High : checkpoint < graph_sink trigger) by (apply runtime_checkpoint_below_sink;lia).
  assert (O : origin < cap) by exact (proj2 Mark).
  assert (S : Forall (fun a => a < cap) scratch).
  { eapply Forall_impl; [|exact Plain]. intros c [_ C]. exact C. }
  pose proof (witness_wire_nonzero bits) as X. fold xs in X.
  assert (Head : In (snap_head rel) [0;1;2]).
  { rewrite A. destruct xs; [now left|].
    inversion X as [|? ? H _];subst.
    destruct H as [-> | ->]; simpl;auto. }
  pose proof (bridge_executes_without_touching_tape trigger checkpoint target cap rel origin scratch
    High Q Left Head O V Stop) as Bridge.
  destruct (entered_window_executes_target_exactly target cap base xs origin scratch (snap_base rel)
    ltac:(unfold base;lia) Cap O S X V) as (ready & ReadyV & Ready & Read & Obs).
  rewrite <- Left,<-A,<-R in Ready.
  destruct (native_target_trace_shifted trigger checkpoint target cap _ _ High Ready
    (Snapshot base (snap_left rel) (snap_head rel) (snap_right rel) (snap_base rel))
    eq_refl V) as (dest & Same & DestV & Reach).
  assert (Eq : ready=dest) by now apply encode_config_injective. subst dest.
  change (exists ready, valid_tm_config ready /\ graph_steps linked (graph_initial linked (runtime_trigger_word trigger_bits xs))
    (encode_config ready) /\ (forall k final, native_run linked ready k = Some final ->
      exists raw, read_window_result final = Some raw) /\ forall raw, exact_window_result linked ready raw <->
      exists k final, native_run target (native_initial target xs) k = Some final /\ tape_output final = raw).
  exists (offset_snapshot shift ready). split; [exact ReadyV|]. split.
  - eapply graph_steps_join_output; [apply append_graph_steps;exact T|].
    eapply graph_steps_join_output; [exact Bridge|exact Reach].
  - split.
    + intros k final Run. unfold linked,shift in Run. rewrite native_target_run_shifted in Run by exact High.
      fold base in Run. destruct (native_run (entered_window target cap base) ready k) as [u|] eqn:E;
        [|discriminate]. injection Run as <-.
      destruct (Read k u E) as (raw & R'). now exists raw.
    + intro raw. rewrite <- Obs. unfold exact_window_result. split.
      * intros (k & final & Run & Out).
      unfold linked,shift in Run. rewrite native_target_run_shifted in Run by exact High. fold base in Run.
      destruct (native_run (entered_window target cap base) ready k) as [u|] eqn:E;
        [|discriminate].
      injection Run as <-. now exists k,u.
      * intros (k & final & Run & Out).
      exists k,(offset_snapshot shift final). split; [|exact Out].
      unfold linked,shift. rewrite native_target_run_shifted by exact High.
      fold base. now rewrite Run.
Qed.

Theorem runtime_wait_cannot_halt_before_trigger : forall p target trigger_bits bits,
  graph_halts_on (runtime_wait p target) (runtime_trigger_word trigger_bits (witness_wire bits)) ->
  graph_halts_on p (trigger_wire_bits trigger_bits).
Proof.
  intros p target trigger_bits bits H.
  apply (proj1 (runtime_isolated_halts_iff_source p (runtime_trigger_bound p) trigger_bits
    (witness_wire bits) (runtime_trigger_bound_positive p) (runtime_trigger_bound_writes p))).
  unfold runtime_wait,wait_for_target,graph_halts_on in H |- *.
  eapply append_halt_reflects. exact H.
Qed.

Theorem runtime_wait_exact_internal_result : forall p target trigger_bits bits raw,
  exact_window_result (runtime_wait p target)
    (native_initial (runtime_wait p target) (runtime_trigger_word trigger_bits (witness_wire bits))) raw <->
  graph_halts_on p (trigger_wire_bits trigger_bits) /\
  (exists k final, native_run target (native_initial target (witness_wire bits)) k = Some final /\
    tape_output final = raw).
Proof.
  intros p target trigger_bits bits raw.
  set (m := runtime_wait p target).
  set (initial := native_initial m (runtime_trigger_word trigger_bits (witness_wire bits))).
  assert (V : valid_tm_config initial) by apply native_initial_valid.
  split.
  - intros (k & last & Run & Out).
    destruct (native_run_sound m k initial last V Run) as [Path Stop].
    assert (Halt : graph_halts_on p (trigger_wire_bits trigger_bits)).
    { apply (runtime_wait_cannot_halt_before_trigger p target trigger_bits bits).
      now exists (encode_config last). }
    split; [exact Halt|].
    destruct (runtime_wait_reaches_exact_target p target trigger_bits bits Halt) as (ready & ReadyV & Head & _ & Obs).
    apply (proj1 (Obs raw)).
    apply exact_paths_of_graph in Path as (n & Full).
    apply exact_paths_of_graph in Head as (j & Front).
    destruct (exact_path_cancel_to_stop _ _ _ _ Front _ _ Full Stop) as (rest & _ & Tail).
    assert (T : graph_steps m (encode_config ready) (encode_config last)).
    { apply exact_paths_of_graph. now exists rest. }
    destruct (native_run_complete m _ _ T Stop ready eq_refl ReadyV) as (fuel & t & R & E).
    assert (t=last).
    { apply encode_config_injective.
      - exact (@comparator_run_valid m fuel ready t ReadyV R).
      - exact (@comparator_run_valid m k initial last V Run).
      - now symmetry. }
    subst t. now exists fuel,last.
  - intros [Halt Result].
    destruct (runtime_wait_reaches_exact_target p target trigger_bits bits Halt) as (ready & ReadyV & Head & _ & Obs).
    destruct (proj2 (Obs raw) Result) as (fuel & final & R & Out).
    destruct (native_run_sound m fuel ready final ReadyV R) as [Tail Stop].
    assert (T : graph_steps m (encode_config initial) (encode_config final)).
    { eapply graph_steps_join_output; eassumption. }
    destruct (native_run_complete _ _ _ T Stop initial eq_refl V)
      as (k & t & Run & E).
    assert (t=final).
    { apply encode_config_injective.
      - exact (@comparator_run_valid m k initial t V Run).
      - exact (@comparator_run_valid m fuel ready final ReadyV R).
      - now symmetry. }
    subst t. now exists k,final.
Qed.

(* The fixed trigger is the actual public interpreter, not a different
   trigger program for each query. Only the bit field varies at runtime. *)
Definition public_query_trigger_bits p x :=
  encode_nat (length (encode_program p)) ++ encode_nats (encode_program p) ++
  encode_nat (length x) ++ encode_nats x.

Theorem runtime_public_interpreter_wait_exact : forall p x target bits raw,
  let m := runtime_wait native_public_input_interpreter target in
  exact_window_result m
    (native_initial m (runtime_trigger_word (public_query_trigger_bits p x) (witness_wire bits))) raw <->
  graph_halts_on p x /\
  (exists n final, native_run target (native_initial target (witness_wire bits)) n = Some final /\
    tape_output final = raw).
Proof.
  intros p x target bits raw. cbv zeta. rewrite runtime_wait_exact_internal_result.
  change (trigger_wire_bits (public_query_trigger_bits p x)) with (encode_binary_input p x).
  now rewrite public_binary_input_halts_iff_original.
Qed.

Local Lemma rebase_preserves_window_run : forall p fuel s z,
  option_map read_window_result (native_run p (rebase_snapshot s z) fuel) =
  option_map read_window_result (native_run p s fuel).
Proof.
  intros p fuel s z.
  pose proof (run_rebased p fuel s z) as E.
  apply (f_equal (option_map read_window_result)) in E.
  destruct (native_run p (rebase_snapshot s z) fuel) as [t|],
    (native_run p s fuel) as [u|]; try discriminate; exact E.
Qed.

Lemma literal_prefix_preserves_internal_window : forall p literal x raw,
  exact_window_result (literal_prefix_program p literal)
    (native_initial (literal_prefix_program p literal) x) raw <->
  exact_window_result p (native_initial p (literal_prefix_payload literal x)) raw.
Proof.
  intros p literal x raw.
  set (m := literal_prefix_program p literal).
  set (initial := native_initial m x).
  set (s := native_initial p (literal_prefix_payload literal x)).
  destruct (literal_prefix_enters_exactly p literal x) as (z & Odd & Head).
  fold m s in Head.
  set (ready := rebase_snapshot s z) in *.
  assert (V : valid_tm_config initial) by reflexivity.
  assert (RV : valid_tm_config ready) by exact Odd.
  assert (Low : snap_state ready < graph_sink p).
  { change (graph_start p < graph_sink p).
    assert (I : In (graph_start p) (graph_control_states p ++ map rule_state (graph_rules p))).
    { apply in_or_app. left. unfold graph_control_states. now left. }
    pose proof (graph_max_contains _ _ I). unfold graph_sink. lia. }
  assert (Same : forall k,
    option_map read_window_result (native_run m ready k) =
    option_map read_window_result (native_run p s k)).
  { intro k. unfold m. rewrite literal_prefix_run_low by exact Low. apply rebase_preserves_window_run. }
  split.
  - intros (k & t & R & Out).
    destruct (native_run_sound m k initial t V R) as [Path End].
    pose proof (graph_path_cancel_terminal _ _ _ _ Head Path End) as Tail.
    destruct (native_run_complete _ _ _ Tail End ready eq_refl RV) as (n & u & Run & Eq).
    assert (U : u=t).
    { apply encode_config_injective.
      - exact (comparator_run_valid _ _ _ _ RV Run).
      - exact (comparator_run_valid _ _ _ _ V R).
      - now symmetry. }
    subst u. specialize (Same n). rewrite Run in Same; cbn [option_map] in Same; rewrite Out in Same.
    destruct (native_run p s n) as [v|] eqn:Got;[|discriminate].
    exists n,v. split;[exact Got|]. now injection Same as <-.
  - intros (k & t & R & Out).
    specialize (Same k). rewrite R in Same; cbn [option_map] in Same; rewrite Out in Same.
    destruct (native_run m ready k) as [u|] eqn:Run;[|discriminate].
    destruct (native_run_sound m k ready u RV Run) as [Tail End].
    pose proof (graph_steps_join_output _ _ _ _ Head Tail) as Path.
    destruct (native_run_complete _ _ _ Path End initial eq_refl V) as (n & v & Done & Eq).
    assert (U : v=u).
    { apply encode_config_injective.
      - exact (comparator_run_valid _ _ _ _ V Done).
      - exact (comparator_run_valid _ _ _ _ RV Run).
      - now symmetry. }
    subst v. exists n,u. split;[exact Done|now injection Same as ->].
Qed.

Theorem literal_specialized_runtime_public_wait_exact : forall p x target bits raw,
  let gate := runtime_wait native_public_input_interpreter target in
  let m := literal_prefix_program gate (1::witness_wire (rev (public_query_trigger_bits p x))) in
  exact_window_result m (native_initial m (witness_wire bits)) raw <->
  graph_halts_on p x /\
  (exists n final, native_run target (native_initial target (witness_wire bits)) n = Some final /\
    tape_output final = raw).
Proof.
  intros p x target bits raw. cbv zeta.
  rewrite literal_prefix_preserves_internal_window.
  apply runtime_public_interpreter_wait_exact.
Qed.
