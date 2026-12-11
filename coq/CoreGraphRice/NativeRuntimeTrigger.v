(* Load a literal trigger at runtime, independently of the runtime suffix.
   The prefixer writes reversed 1/2 bits: walk right retagging them and
   fold around the middle separator. Read from the origin toward the
   physical left, those same bits are in the source's original order. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphFacts GraphRewrite Simulation
  GraphCompleteness GraphDecider BinaryUniversal NativeLengthParser NativeBootHalt
  NativeHaltHandoff NativeClosedSpecialization NativeResultLink NativeOutputReachability
  NativeFoldIsolation NativeFoldSimulation NativeWitnessEntry NativeBootLink NativeUnaryCompare.
Import ListNotations.
Unset Implicit Arguments.
Local Open Scope nat_scope.

Definition trigger_pair (b : bool) : tracks := (if b then 1 else 0, 0).
Definition trigger_wire_bits := bits_to_nats.
Definition runtime_trigger_word bits runtime :=
  1 :: witness_wire (rev bits) ++ 0::runtime.
Definition runtime_trigger_layout p bits z :=
  Layout (graph_start p) false (map trigger_pair bits ++ [zeros;zeros]) zeros [] z.

Definition runtime_loader base enter :=
  GraphProgram base [
    GraphRule (base+0) 0 (base+1) 0 GoRight;
    GraphRule (base+1) 1 (base+2) 0 GoRight;
    GraphRule (base+2) 1 (base+2) 0 GoRight;
    GraphRule (base+2) 2 (base+2) 2 GoRight;
    GraphRule (base+2) 0 (base+3) 1 GoLeft;
    GraphRule (base+3) 0 enter 0 GoRight;
    GraphRule (base+3) 2 enter 2 GoRight
  ].

Local Lemma loader_eq_add : forall b x y, (b+x =? b+y) = (x=?y).
Proof.
  intros. destruct (x=?y) eqn:E.
  - apply Nat.eqb_eq in E. subst. apply Nat.eqb_refl.
  - apply Nat.eqb_neq in E. apply Nat.eqb_neq. lia.
Qed.

(* Lookup simplifies at symbolic base using a common addend at each row. *)
Local Ltac rt_step b :=
  eapply cursor_more; [unfold cursor_step; cbn [cur_state cur_front cur_left hd tl];
    unfold runtime_loader; cbn [graph_rules];
    cbn [find_rule]; unfold rule_matches;
    repeat (progress (cbn [cur_state cur_front cur_left hd tl find_rule rule_matches rule_state rule_symbol andb
      rule_next_state rule_write_symbol rule_direction] || rewrite loader_eq_add));
    reflexivity|].

Lemma runtime_loader_scan : forall base enter bs left runtime,
  cursor_steps (runtime_loader base enter)
    (Cursor (base+2) left (witness_wire bs ++ 0::runtime))
    (Cursor (base+2) (rev (map (fun b : bool => if b then 2 else 0) bs)++left) (0::runtime)).
Proof.
  intros base enter bs. induction bs as [|[|] bs IH]; intros left runtime;
    cbn [witness_wire map app rev];[constructor| |].
  all: rewrite <- app_assoc; cbn [app].
  all: rt_step base; exact (IH (_::left) runtime).
Qed.

Lemma trigger_pair_cell : forall B b,
  pack_tracks B false (trigger_pair b) = if b then 2 else 0.
Proof. intros B []; reflexivity || (unfold pack_tracks,trigger_pair,fold_pack; simpl; lia). Qed.

Lemma runtime_loader_prepares_cursor : forall base enter B bits runtime,
  cursor_steps (runtime_loader base enter)
    (Cursor base [] (0::runtime_trigger_word bits runtime))
    (Cursor enter (map (pack_tracks B false) (map trigger_pair bits++[zeros;zeros])) (1::runtime)).
Proof.
  intros base enter B bits runtime. unfold runtime_trigger_word.
  cbn [app]. replace base with (base+0) at 2 by lia. rt_step base. rt_step base.
  pose proof (runtime_loader_scan base enter (rev bits) [0;0] runtime) as Scan.
  rewrite <- map_rev,rev_involutive in Scan.
  eapply cursor_steps_trans;[exact Scan|].
  rewrite map_app,map_map, (map_ext (fun x => pack_tracks B false (trigger_pair x))
    (fun b : bool => if b then 2 else 0)) by (intros;apply trigger_pair_cell).
  cbn [map]. rewrite track_pack_zero.
  destruct bits as [|[|] bits]; cbn [map app].
  all: do 2 rt_step base; constructor.
Qed.

Lemma runtime_loader_misses_old_controls : forall base enter q a,
  q<base -> find_rule (graph_rules (runtime_loader base enter)) q a = None.
Proof.
  intros base enter q a H.
  destruct (find_rule _ _ _) as [r|] eqn:E;[|reflexivity].
  apply lookup_rule_found in E as [I M]. unfold rule_matches in M.
  apply andb_true_iff in M as [Q _]. apply Nat.eqb_eq in Q.
  cbn [runtime_loader graph_rules In] in I.
  repeat (destruct I as [<-|I];[cbn [rule_state] in Q;lia|]);contradiction.
Qed.

Lemma runtime_layout_fits : forall p bits z B, 1<B ->
  layout_fits B (runtime_trigger_layout p bits z).
Proof.
  intros p bits z B P. repeat split; try (cbn [runtime_trigger_layout layout_cell fits zeros fst snd];lia).
  - cbn [runtime_trigger_layout layout_far]. apply Forall_app. split.
    + apply Forall_map,Forall_forall. intros [] _; unfold fits,trigger_pair; cbn;lia.
    + repeat constructor; unfold fits,zeros; cbn;lia.
  - constructor.
Qed.

Lemma runtime_layout_projection : forall p bits z,
  snapshot_padding (layout_source (runtime_trigger_layout p bits z))
    (native_initial p (trigger_wire_bits bits)).
Proof.
  intros p bits z.
  unfold runtime_trigger_layout,layout_source,native_initial,snapshot_padding.
  cbn [snap_state snap_head snap_left snap_right rev app fst snd].
  repeat split.
  - unfold padding_eq. cbn [map app zeros snd]. rewrite map_app,map_map. cbn [map zeros snd].
    rewrite (map_ext (fun x => snd (trigger_pair x)) (fun _ => 0)) by now intros [].
    assert (H : map (fun _ : bool => 0) bits = repeat 0 (length bits)).
    { induction bits; cbn; congruence. }
    rewrite H. intro i. change (nth i (repeat 0 (S (length bits))++repeat 0 2) 0 = nth i [] 0).
    rewrite <- repeat_app, nth_repeat. now destruct i.
  - unfold trigger_wire_bits,bits_to_nats.
    rewrite map_app,map_map. cbn [map zeros fst].
    rewrite (map_ext (fun x => fst (trigger_pair x)) bit_to_nat) by now intros [].
    change (padding_eq (map bit_to_nat bits++[0]++[0]) (map bit_to_nat bits)).
    rewrite app_assoc. eapply padding_eq_trans; apply padding_end_zero.
Qed.

Definition trigger_loaded_control p := fold_ctrl false false (graph_start p).
Definition runtime_release_control p B := S (graph_sink (booted_fold p B)).
Definition runtime_loader_base p B := graph_sink (isolated_release p B).
Definition runtime_isolated_trigger p B :=
  append_graph_rules (runtime_loader (runtime_loader_base p B) (trigger_loaded_control p))
    (graph_rules (isolated_release p B)).

Lemma runtime_layout_live : forall p bs z x B, 1<B ->
  fold_live p B x (layout_native B x (runtime_trigger_layout p bs z)).
Proof.
  intros p bs z x B Pos. split.
  - unfold fold_protects,layout_native,runtime_trigger_layout.
    cbn [layout_far layout_near layout_cell origin_at snap_head snap_left snap_right
      pack_near app].
    split.
    + apply Forall_map. pose proof (runtime_layout_fits p bs z B Pos) as [_ [F _]].
      cbn [runtime_trigger_layout layout_far] in F.
      eapply Forall_impl;[|exact F]. intros [a b] [A D].
      unfold fold_plain,pack_tracks. cbn [fst snd] in *.
      split;[apply fold_pack_mark|now apply fold_pack_bound].
    + left. split;[|reflexivity]. unfold fold_origin,pack_tracks,zeros. cbn [fst snd].
      split;[apply fold_pack_mark|apply fold_pack_bound;lia].
  - exists false,false,(graph_start p). repeat split; try reflexivity; try discriminate.
    now left.
Qed.

Theorem runtime_trigger_loads_exact_layout : forall p B bits x,
  exists z, Z.odd z = true /\
    graph_steps (runtime_isolated_trigger p B)
      (graph_initial (runtime_isolated_trigger p B) (runtime_trigger_word bits x))
      (encode_config (layout_native B x (runtime_trigger_layout p bits z))).
Proof.
  intros p B bits x.
  pose proof (runtime_loader_prepares_cursor (runtime_loader_base p B)
    (trigger_loaded_control p) B bits x) as T.
  pose proof (append_cursor_steps _ (graph_rules (isolated_release p B)) _ _ T) as Run.
  fold (runtime_isolated_trigger p B) in Run.
  destruct (cursor_steps_native _ _ _ 1%Z Run eq_refl) as (z & Odd & Path).
  exists z. split;[exact Odd|]. unfold layout_native,runtime_trigger_layout.
  cbn [layout_far layout_cell layout_side layout_state layout_near origin_at pack_near app layout_base].
  replace (pack_tracks B true zeros) with 1 by (unfold pack_tracks,fold_pack,fold_bit,zeros; cbn [fst snd];lia). exact Path.
Qed.

Lemma isolated_controls_below_runtime_loader : forall p B q,
  In q (graph_control_states (isolated_release p B)) -> q < runtime_loader_base p B.
Proof.
  intros p B q I. unfold runtime_loader_base,graph_sink.
  apply Nat.lt_succ_r,graph_max_contains,in_or_app. now left.
Qed.

Lemma runtime_isolation_matches_run : forall p B n s,
  In (snap_state s) (graph_control_states (isolated_release p B)) ->
  native_run (runtime_isolated_trigger p B) s n = native_run (isolated_release p B) s n.
Proof.
  intros p B n. induction n as [|n IH]; intros s Q;
    rewrite !native_run_lookup; cbn [runtime_isolated_trigger append_graph_rules graph_rules];
    rewrite lookup_rule_concat,runtime_loader_misses_old_controls by
      (now apply isolated_controls_below_runtime_loader).
  - reflexivity.
  - destruct (find_rule (graph_rules (isolated_release p B)) (snap_state s) (snap_head s))
      as [r|] eqn:E;[|reflexivity].
    apply IH. apply lookup_rule_found in E as [I _].
    right. unfold rule_result; destruct (rule_direction r); cbn [snap_state]; now apply in_map.
Qed.

Lemma initial_loaded_control_in_boot : forall p B,
  In (trigger_loaded_control p) (graph_control_states (booted_fold p B)).
Proof.
  intros. right. cbn [booted_fold graph_rules].
  apply in_map_iff. exists (GraphRule (S (fold_boot_state p)) 0
       (fold_ctrl false false (graph_start p)) 0 GoRight). split;[reflexivity|].
  apply in_or_app. right. cbn [fold_boot_rules]. right. now left.
Qed.

Lemma initial_loaded_control_in_isolation : forall p B,
  In (trigger_loaded_control p) (graph_control_states (isolated_release p B)).
Proof.
  intros p B. right. apply in_map_iff.
  exists (GraphRule (S (fold_boot_state p)) 0 (trigger_loaded_control p) 0 GoRight).
  split;[reflexivity|].
  unfold isolated_release,attach_handoff,halt_handoff.
  cbn [booted_fold graph_rules]. apply in_or_app; left.
  apply in_or_app; left. apply in_or_app; right. cbn [fold_boot_rules]. right. now left.
Qed.

Lemma folded_boot_run_equal_live : forall p B x s n,
  0<B -> fold_writes_fit p B -> fold_live p B x s -> valid_tm_config s ->
  native_run (booted_fold p B) s n = native_run (folded_trigger p B) s n.
Proof.
  intros p B x s n. revert s. induction n as [|n IH]; intros s Pos W L V.
  all: rewrite !native_run_lookup; cbn [booted_fold graph_rules].
  all: rewrite lookup_rule_concat.
  all: destruct (find_rule (graph_rules (folded_trigger p B)) (snap_state s) (snap_head s))
      as [r|] eqn:E.
  - reflexivity.
  - destruct L as [_ (f & side & q & Q & R & _)]. rewrite Q,fold_boot_cannot_intervene
      by now apply fold_control_below_boot. reflexivity.
  - assert (Step : graph_step (folded_trigger p B) (encode_config s) =
      Some (encode_config (rule_result s r))).
    { rewrite graph_step_encode_rule_cases,E by exact V. reflexivity. }
    destruct (fold_graph_step_live p B x s _ Pos W L V Step) as (t & Eq & Lt & Vt).
    assert (U : valid_tm_config (rule_result s r)) by now apply rule_result_valid.
    assert (F : rule_result s r = t) by (eapply encode_config_injective; eassumption).
    rewrite F. now apply IH.
  - destruct L as [_ (f & side & q & Q & R & _)]. rewrite Q,fold_boot_cannot_intervene
      by now apply fold_control_below_boot. reflexivity.
Qed.

Lemma folded_boot_trace_live : forall p B x g s,
  0<B -> fold_writes_fit p B -> fold_live p B x s -> valid_tm_config s ->
  graph_steps (booted_fold p B) (encode_config s) g ->
  exists t, g=encode_config t /\ fold_live p B x t /\ valid_tm_config t.
Proof.
  intros p B x g s Pos W L V T.
  remember (encode_config s) as initial eqn:E. revert s E L V.
  induction T; intros s E L V; subst.
  - now exists s.
  - rewrite (booted_fold_step_after_entry p B x s L V) in H.
    destruct (fold_graph_step_live p B x s _ Pos W L V H) as (t & Eq & Lt & Vt).
    exact (IHT t Eq Lt Vt).
Qed.

Theorem runtime_folded_halts_iff_source : forall p B bits x z,
  1<B -> fold_writes_fit p B -> Z.odd z=true ->
  graph_halts (booted_fold p B) (encode_config (layout_native B x (runtime_trigger_layout p bits z))) <->
  graph_halts_on p (trigger_wire_bits bits).
Proof.
  intros p B bits x z Pos W V.
  set (l:=runtime_trigger_layout p bits z).
  assert (L : fold_live p B x (layout_native B x l)) by now apply runtime_layout_live.
  rewrite folded_halt_from_snapshot by exact V.
  rewrite native_halts_iff_graph.
  assert (P : 0 < B) by lia.
  pose proof (runtime_layout_fits p bits z B Pos) as F.
  pose proof (runtime_layout_projection p bits z) as Rel.
  assert (State : In (layout_state l) (graph_control_states p)) by now left.
  split; intros (k & t & Run).
  - rewrite (folded_boot_run_equal_live _ _ _ _ _ P W L V) in Run.
    destruct (source_run_from_folded p B x P W k _ _ l State F Rel Run)
      as (n & u & _ & U). now exists n,u.
  - destruct (folded_run_from_source p B x P W k _ _ l State F Rel Run)
      as (n & u & _ & U). exists n,u.
    now rewrite (folded_boot_run_equal_live _ _ _ _ _ P W L V).
Qed.

Lemma isolated_release_from_booted_live_halt : forall p B x s,
  0<B -> fold_writes_fit p B -> fold_live p B x s -> valid_tm_config s ->
  In (snap_state s) (graph_control_states (booted_fold p B)) ->
  graph_halts (booted_fold p B) (encode_config s) ->
  exists t, graph_steps (isolated_release p B) (encode_config s) (encode_config t) /\
    snap_state t = runtime_release_control p B /\
    snap_head t = hd 0 x /\ snap_right t = tl x /\ valid_tm_config t /\ released_left_shape B t.
Proof.
  intros p B x s Pos Fit Live V Control (g & Trace & End).
  set (m := booted_fold p B) in *.
  destruct (native_run_complete _ _ _ Trace End s eq_refl V) as (k & t & Run & ->).
  assert (End' : graph_step m (encode_config t) = None) by exact End.
  destruct (folded_boot_trace_live p B x _ s Pos Fit Live V Trace) as (u & Eq & L & UV).
  assert (TV : valid_tm_config t).
  { apply (comparator_run_valid m k s t V Run). }
  assert (Same : t=u) by (eapply encode_config_injective; eassumption). subst u.
  rewrite graph_step_encode_rule_cases in End' by exact TV.
  destruct (find_rule (graph_rules m) (snap_state t) (snap_head t)) as [r|] eqn:Miss;[discriminate|].
  assert (Q : In (snap_state t) (graph_control_states m))
    by (eapply native_run_terminal_control;[exact Control|exact Run]).
  assert (Cell : In (snap_head t) (graph_symbols m (seq 0 (fold_span B)))).
  { right. apply in_or_app. left. apply in_seq.
    pose proof (fold_protects_bound _ _ _ (proj1 L)). lia. }
  set (scan := graph_sink m).
  set (from_halt := handoff_snapshot m GoLeft t).
  assert (Enter : graph_step (isolated_release p B) (encode_config t) =
    Some (encode_config from_halt)).
  { rewrite graph_step_encode_rule_cases by exact TV.
    unfold isolated_release. fold m scan.
    cbn [attach_handoff graph_rules]. rewrite lookup_rule_concat,halt_handoff_lookup,Miss by assumption.
    reflexivity. }
  assert (Safe : fold_protects B x from_halt).
  { unfold from_halt,handoff_snapshot.
    apply (proj1 (fold_protects_left B x t
       (halt_handoff_rule m GoLeft (snap_state t) (snap_head t))
       Pos (proj1 L) eq_refl eq_refl (fold_protects_bound B x t (proj1 L)))). }
  assert (FV : valid_tm_config from_halt) by (apply rule_result_valid; exact TV).
  destruct (fold_release_returns_runtime B scan (S scan) x from_halt Safe FV
    (handoff_snapshot_control m GoLeft t)) as (out & Path & Done).
  exists out. split;[|exact Done].
  eapply graph_steps_join_output with (m:=encode_config t).
  - unfold isolated_release,attach_handoff. fold m scan.
    cbn [halt_handoff graph_rules]. rewrite <- app_assoc.
    change (graph_steps (append_graph_rules m (halt_handoff_rules m (seq 0 (fold_span B)) GoLeft ++
      graph_rules (fold_release B scan (S scan)))) (encode_config s) (encode_config t)).
    now apply append_graph_steps.
  - eapply GraphStepsStep;[exact Enter|].
    eapply release_trace_in_isolated_trigger; eassumption.
Qed.

Theorem runtime_isolated_releases_exact_suffix : forall p B bits x,
  1<B -> fold_writes_fit p B ->
  graph_halts_on p (trigger_wire_bits bits) ->
  exists t, graph_steps (runtime_isolated_trigger p B)
    (graph_initial (runtime_isolated_trigger p B) (runtime_trigger_word bits x)) (encode_config t) /\
    snap_state t = runtime_release_control p B /\ snap_head t = hd 0 x /\
    snap_right t = tl x /\ valid_tm_config t /\ released_left_shape B t /\
    graph_step (runtime_isolated_trigger p B) (encode_config t) = None.
Proof.
  intros p B bits x Pos W H.
  destruct (runtime_trigger_loads_exact_layout p B bits x) as (z & Odd & Load).
  set (s:=layout_native B x (runtime_trigger_layout p bits z)) in *.
  assert (V : valid_tm_config s) by exact Odd.
  assert (P : 0 < B) by lia.
  pose proof (proj2 (runtime_folded_halts_iff_source p B bits x z Pos W Odd) H) as Old.
  destruct (isolated_release_from_booted_live_halt p B x s P W
    (runtime_layout_live p bits z x B Pos) V (initial_loaded_control_in_boot p B) Old)
    as (t & Trace & Q & Head & Right & Valid & Left).
  assert (Stop : graph_step (isolated_release p B) (encode_config t) = None)
    by (now apply isolated_exit_stops).
  destruct (native_run_complete _ _ _ Trace Stop s eq_refl V) as (n & u & Run & Eq).
  assert (U : valid_tm_config u)
    by exact (comparator_run_valid _ _ _ _ V Run).
  assert (K : t=u) by (eapply encode_config_injective; eassumption). subst u.
  assert (R : native_run (runtime_isolated_trigger p B) s n = Some t).
  { rewrite runtime_isolation_matches_run;[exact Run|apply initial_loaded_control_in_isolation]. }
  destruct (native_run_sound _ _ _ _ V R) as [Pth Finish].
  exists t. split; [eapply graph_steps_join_output; eassumption|].
  repeat split; assumption.
Qed.

Theorem runtime_isolated_halts_iff_source : forall p B bits x,
  1<B -> fold_writes_fit p B ->
  graph_halts_on (runtime_isolated_trigger p B) (runtime_trigger_word bits x) <->
  graph_halts_on p (trigger_wire_bits bits).
Proof.
  intros p B bits x Pos W. split.
  - unfold graph_halts_on at 1.
    destruct (runtime_trigger_loads_exact_layout p B bits x) as (z & Odd & T).
    rewrite (graph_halt_after_prefix _ _ _ T),folded_halt_from_snapshot by exact Odd.
    intros (n & t & Run). rewrite runtime_isolation_matches_run in Run by
      apply initial_loaded_control_in_isolation.
    apply (proj1 (runtime_folded_halts_iff_source p B bits x z Pos W Odd)).
    apply (append_halt_reflects (booted_fold p B)
      (halt_handoff_rules (booted_fold p B) (seq 0 (fold_span B)) GoLeft ++
       graph_rules (fold_release B (graph_sink (booted_fold p B)) (runtime_release_control p B)))).
    apply folded_halt_from_snapshot;[exact Odd|].
    unfold runtime_release_control. exists n,t.
    unfold isolated_release,attach_handoff,halt_handoff in Run.
    cbn [graph_rules] in Run. now rewrite <- app_assoc in Run.
  - intros H. destruct (runtime_isolated_releases_exact_suffix p B bits x Pos W H)
      as (t & Trace & _ & _ & _ & _ & _ & Stop).
    exists (encode_config t). now split.
Qed.
