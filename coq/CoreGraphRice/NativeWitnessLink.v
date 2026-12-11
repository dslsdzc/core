(* Link the actual isolated trigger to target entry and execution. The
   continuation receives the exact original word; its output is still in
   the guarded window, not yet materialized at the physical left edge. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphFacts GraphRewrite Simulation GraphDecider
  GraphCompleteness NativeHaltHandoff FixedGraphHalting UniversalPrefix NativeBootHalt NativeClosedSpecialization NativeFoldIsolation
  NativeFoldSimulation NativeRoundMacro NativeMacroRefinement NativeResultLink NativeOutputReachability NativeWitnessWindow NativeWitnessEntry NativeUnaryCompare.
Import ListNotations.
Unset Implicit Arguments.
Local Open Scope nat_scope.

Definition bridge_rows checkpoint mid cap cont :=
  map (fun a => GraphRule checkpoint a mid a GoLeft) [0;1;2] ++
  map (fun a => GraphRule mid a cont a GoRight) (seq 0 cap).
Definition witness_tail trigger checkpoint target cap :=
  let mid := graph_sink trigger in
  let base := graph_sink (witness_window target cap) in
  let delta := S mid in
  bridge_rows checkpoint mid cap (delta+base) ++
  map (offset_rule delta) (graph_rules (entered_window target cap base)).
Definition wait_for_target trigger checkpoint target cap :=
  append_graph_rules trigger (witness_tail trigger checkpoint target cap).

Definition offset_snapshot d s :=
  Snapshot (d+snap_state s) (snap_left s) (snap_head s) (snap_right s) (snap_base s).
Lemma offset_result : forall d s r,
  rule_result (offset_snapshot d s) (offset_rule d r) =
    offset_snapshot d (rule_result s r).
Proof. intros d s r. unfold offset_snapshot,offset_rule,rule_result. now destruct (rule_direction r). Qed.

Lemma bridge_table_lookup : forall xs q next a dir,
  In a xs ->
  find_rule (map (fun b => GraphRule q b next b dir) xs) q a =
    Some (GraphRule q a next a dir).
Proof.
  induction xs as [|b xs IH]; intros q next a dir H; [contradiction|].
  cbn [map find_rule]. unfold rule_matches at 1.
  cbn [rule_state rule_symbol]. rewrite Nat.eqb_refl. cbn [andb].
  destruct (b =? a) eqn:E.
  - apply Nat.eqb_eq in E. now subst.
  - apply IH. destruct H as [H|H]; [apply Nat.eqb_neq in E;contradiction|exact H].
Qed.

Lemma bridge_no_other_control : forall xs q other next a dir,
  q <> other ->
  find_rule (map (fun b => GraphRule q b next b dir) xs) other a = None.
Proof.
  induction xs as [|b xs IH]; intros; [reflexivity|].
  cbn [map find_rule]. unfold rule_matches at 1. cbn [rule_state rule_symbol].
  assert (N : (q =? other) = false) by now apply Nat.eqb_neq.
  rewrite N. now apply IH.
Qed.

Lemma native_target_lookup_shifted : forall trigger checkpoint target cap q a,
  checkpoint < graph_sink trigger ->
  find_rule (graph_rules (wait_for_target trigger checkpoint target cap))
    (S (graph_sink trigger)+q) a =
  option_map (offset_rule (S (graph_sink trigger)))
    (find_rule (graph_rules (entered_window target cap (graph_sink (witness_window target cap)))) q a).
Proof.
  intros trigger checkpoint target cap q a H.
  unfold wait_for_target,witness_tail,bridge_rows. cbn [append_graph_rules graph_rules].
  rewrite lookup_rule_concat, producer_lookup_above.
  2: { intros r I. pose proof (old_source_low trigger r I). lia. }
  rewrite !lookup_rule_concat, !bridge_no_other_control by lia.
  apply offset_lookup.
Qed.

Lemma native_target_run_shifted : forall trigger checkpoint target cap k s,
  checkpoint < graph_sink trigger ->
  native_run (wait_for_target trigger checkpoint target cap)
    (offset_snapshot (S (graph_sink trigger)) s) k =
  option_map (offset_snapshot (S (graph_sink trigger)))
    (native_run (entered_window target cap (graph_sink (witness_window target cap))) s k).
Proof.
  intros trigger checkpoint target cap k. induction k as [|k IH]; intros s H;
    rewrite !native_run_lookup;
    cbn [offset_snapshot snap_state snap_head]; rewrite native_target_lookup_shifted by exact H;
    destruct (find_rule (graph_rules _) (snap_state s) (snap_head s)); cbn [option_map]; try reflexivity.
  rewrite offset_result. now apply IH.
Qed.

Lemma native_target_trace_shifted : forall trigger checkpoint target cap g1 g2,
  checkpoint < graph_sink trigger ->
  graph_steps (entered_window target cap (graph_sink (witness_window target cap))) g1 g2 ->
  forall s, g1 = encode_config s -> valid_tm_config s ->
  exists t, g2 = encode_config t /\ valid_tm_config t /\
    graph_steps (wait_for_target trigger checkpoint target cap)
      (encode_config (offset_snapshot (S (graph_sink trigger)) s))
      (encode_config (offset_snapshot (S (graph_sink trigger)) t)).
Proof.
  intros trigger checkpoint target cap g1 g2 Q T.
  induction T as [g|g mid stop Step T IH]; intros s E V; subst g.
  - exists s. split; [reflexivity|]. split; [exact V|constructor].
  - rewrite graph_step_encode_rule_cases in Step by exact V.
    destruct (find_rule (graph_rules _) (snap_state s) (snap_head s)) as [r|] eqn:R;
      [|discriminate].
    injection Step as <-.
    destruct (IH (rule_result s r) eq_refl (rule_result_valid _ _ V)) as (t & D & W & Trace).
    exists t. split; [exact D|]. split; [exact W|].
    eapply GraphStepsStep; [|exact Trace].
    rewrite graph_step_encode_rule_cases by exact V.
    cbn [offset_snapshot snap_state snap_head].
    rewrite native_target_lookup_shifted,R by exact Q. cbn [option_map]. now rewrite offset_result.
Qed.

Lemma bridge_executes_without_touching_tape : forall trigger checkpoint target cap rel origin scratch,
  checkpoint < graph_sink trigger -> snap_state rel = checkpoint ->
  snap_left rel = origin::scratch -> In (snap_head rel) [0;1;2] -> origin < cap ->
  valid_tm_config rel -> graph_step trigger (encode_config rel) = None ->
  graph_steps (wait_for_target trigger checkpoint target cap) (encode_config rel)
    (encode_config (offset_snapshot (S (graph_sink trigger))
      (Snapshot (graph_sink (witness_window target cap)) (snap_left rel) (snap_head rel)
        (snap_right rel) (snap_base rel)))).
Proof.
  intros trigger checkpoint target cap [q l a r z] origin scratch High Q L A O V Stop.
  cbn [snap_state snap_head snap_left snap_right snap_base] in *. subst q l.
  set (mid := graph_sink trigger).
  set (base := graph_sink (witness_window target cap)).
  set (bridge := Snapshot mid scratch origin (a::r) (z-2)%Z).
  assert (Miss : find_rule (graph_rules trigger) checkpoint a = None).
  { rewrite graph_step_encode_rule_cases in Stop by exact V. cbn [snap_state snap_head] in Stop.
    now destruct (find_rule (graph_rules trigger) checkpoint a). }
  eapply GraphStepsStep with (g':=encode_config bridge).
  - rewrite graph_step_encode_rule_cases by exact V.
    unfold wait_for_target,witness_tail,bridge_rows. cbn [append_graph_rules graph_rules snap_state snap_head].
    rewrite !lookup_rule_concat,Miss,bridge_table_lookup by exact A.
    reflexivity.
  - eapply GraphStepsStep; [|constructor].
    assert (MidValid : valid_tm_config bridge).
    { apply Z_odd_step_left. exact V. }
    rewrite graph_step_encode_rule_cases by exact MidValid.
    unfold wait_for_target,witness_tail,bridge_rows. cbn [append_graph_rules graph_rules].
    cbn [bridge snap_state snap_head]. fold mid base.
    assert (MidMiss : find_rule (graph_rules trigger) mid origin = None) by apply lookup_original_sink_none.
    rewrite !lookup_rule_concat, MidMiss,
      bridge_no_other_control, bridge_table_lookup by (try lia;apply in_seq;lia).
    unfold bridge,rule_result,offset_snapshot. cbn [rule_direction snap_left snap_right snap_base
      snap_state snap_head rule_next_state rule_write_symbol].
    replace (z-2+2)%Z with z by lia. reflexivity.
Qed.

Lemma release_checkpoint_below_sink : forall p B, 0 < B ->
  S (graph_sink (booted_fold p B)) < graph_sink (isolated_release p B).
Proof.
  intros p B P. set (mid := graph_sink (booted_fold p B)).
  set (r := fold_release_row mid (S mid) 1).
  assert (I : In r (graph_rules (isolated_release p B))).
  { unfold isolated_release,attach_handoff. cbn [graph_rules].
    apply in_or_app. right. cbn [fold_release graph_rules].
    apply in_map. apply in_seq. unfold fold_span. nia. }
  assert (Q : In (S mid) (graph_control_states (isolated_release p B))).
  { right. apply in_map_iff. exists r. now split. }
  unfold graph_sink. apply Nat.lt_succ_r,graph_max_contains,in_or_app. now left.
Qed.

Definition closed_target_trigger query :=
  specialize_closed_graph universal_graph_program_prefix query.
Definition guarded_wait query target :=
  let p := closed_target_trigger query in
  let B := trigger_alphabet_bound p in
  wait_for_target (isolated_fixed_trigger query) (fixed_trigger_checkpoint query)
    target (fold_span B).

Definition exact_window_result p start raw :=
  exists k final, native_run p start k = Some final /\ read_window_result final = Some raw.

Theorem guarded_wait_reaches_exact_target : forall query target bits,
  fixed_graph_halt query ->
  exists ready, valid_tm_config ready /\
    graph_steps (guarded_wait query target) (graph_initial (guarded_wait query target) (witness_wire bits))
      (encode_config ready) /\
    (forall k final, native_run (guarded_wait query target) ready k = Some final ->
      exists raw, read_window_result final = Some raw) /\
    forall raw, exact_window_result (guarded_wait query target) ready raw <->
      exists k final, native_run target (native_initial target (witness_wire bits)) k = Some final /\
        tape_output final = raw.
Proof.
  intros query target bits Halt.
  set (p := closed_target_trigger query).
  set (B := trigger_alphabet_bound p).
  set (xs := witness_wire bits).
  set (trigger := isolated_release p B).
  set (checkpoint := S (graph_sink (booted_fold p B))).
  set (cap := fold_span B).
  set (linked := wait_for_target trigger checkpoint target cap).
  set (base := graph_sink (witness_window target cap)).
  set (shift := S (graph_sink trigger)).
  assert (Pos : 0 < B) by (unfold B,trigger_alphabet_bound;lia).
  assert (Cap : 0 < cap) by (unfold cap,fold_span;nia).
  assert (Fit : fold_writes_fit p B) by apply trigger_writes_fit.
  assert (FB : graph_halts_on (booted_fold p B) xs).
  { apply booted_fold_halts_iff_source; [exact Pos|exact Fit|].
    unfold p,closed_target_trigger. now apply specialize_closed_graph_halts. }
  destruct (isolated_halt_releases_runtime p B xs Pos Fit FB)
    as (rel & T & Q & A & R & V & (origin & scratch & Left & Mark & Plain)).
  assert (High : checkpoint < graph_sink trigger) by (apply release_checkpoint_below_sink;exact Pos).
  assert (O : origin < cap) by exact (proj2 Mark).
  assert (S : Forall (fun a => a < cap) scratch).
  { eapply Forall_impl; [|exact Plain]. intros c [_ C]. exact C. }
  pose proof (witness_wire_nonzero bits) as X. fold xs in X.
  assert (Head : In (snap_head rel) [0;1;2]).
  { rewrite A. destruct xs; [now left|].
    inversion X as [|? ? H _];subst.
    destruct H as [-> | ->]; simpl;auto. }
  assert (Stop : graph_step trigger (encode_config rel) = None) by now apply isolated_exit_stops.
  pose proof (bridge_executes_without_touching_tape trigger checkpoint target cap rel origin scratch
    High Q Left Head O V Stop) as Bridge.
  destruct (entered_window_executes_target_exactly target cap base xs origin scratch (snap_base rel)
    ltac:(unfold base;lia) Cap O S X V) as (ready & ReadyV & Ready & Read & Obs).
  rewrite <- Left,<-A,<-R in Ready.
  destruct (native_target_trace_shifted trigger checkpoint target cap _ _ High Ready
    (Snapshot base (snap_left rel) (snap_head rel) (snap_right rel) (snap_base rel))
    eq_refl V) as (dest & Same & DestV & Reach).
  assert (Eq : ready=dest) by now apply encode_config_injective. subst dest.
  change (exists ready, valid_tm_config ready /\ graph_steps linked (graph_initial linked xs)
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

Theorem guarded_wait_cannot_halt_before_trigger : forall query target bits,
  graph_halts_on (guarded_wait query target) (witness_wire bits) ->
  fixed_graph_halt query.
Proof.
  intros query target bits H. apply (proj1 (isolated_fixed_trigger_halts_iff query (witness_wire bits))).
  unfold guarded_wait,wait_for_target,graph_halts_on in H |- *.
  eapply append_halt_reflects. exact H.
Qed.

Theorem guarded_wait_exact_internal_result : forall query target bits raw,
  exact_window_result (guarded_wait query target)
    (native_initial (guarded_wait query target) (witness_wire bits)) raw <->
  fixed_graph_halt query /\
  (exists k final, native_run target (native_initial target (witness_wire bits)) k = Some final /\
    tape_output final = raw).
Proof.
  intros query target bits raw.
  set (m := guarded_wait query target).
  set (initial := native_initial m (witness_wire bits)).
  assert (V : valid_tm_config initial) by apply native_initial_valid.
  split.
  - intros (k & last & Run & Out).
    destruct (native_run_sound m k initial last V Run) as [Path Stop].
    assert (Halt : fixed_graph_halt query).
    { apply (guarded_wait_cannot_halt_before_trigger query target bits).
      now exists (encode_config last). }
    split; [exact Halt|].
    destruct (guarded_wait_reaches_exact_target query target bits Halt) as (ready & ReadyV & Head & _ & Obs).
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
    destruct (guarded_wait_reaches_exact_target query target bits Halt) as (ready & ReadyV & Head & _ & Obs).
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
