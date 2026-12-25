(* The envelope supplies the physical left frontier; the native publisher
   copies the nested target output there before the only observable halt. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphFacts GraphRewrite Simulation GraphDecider
  GraphCompleteness FixedGraphHalting NativeLengthParser NativeRoundMacro NativeMacroRefinement
  NativeBootHalt NativeBinaryIO NativeHaltHandoff NativeClosedSpecialization NativeResultLink
  NativeOutputReachability NativeUnaryCompare NativeFoldIsolation NativeFoldSimulation
  NativeWitnessWindow NativeWitnessEntry NativeWitnessLink NativeOutputEnvelope
  NativeWindowPublish StrictBinaryOutput ClosedObservationRice.
From Undecidability Require Import Synthetic.Definitions Synthetic.Undecidability TM.SBTM.
Import ListNotations.
Unset Implicit Arguments.
Local Open Scope nat_scope.

Lemma graph_path_cancel_terminal : forall p g ready last,
  graph_steps p g ready -> graph_steps p g last -> graph_step p last = None ->
  graph_steps p ready last.
Proof.
  intros p g ready last F T Stop.
  apply exact_paths_of_graph in F as (j & Front).
  apply exact_paths_of_graph in T as (k & Full).
  destruct (exact_path_cancel_to_stop _ _ _ _ Front _ _ Full Stop) as (rest & _ & Tail).
  apply exact_paths_of_graph. now exists rest.
Qed.

Lemma guarded_terminal_readable : forall query target bits k final,
  native_run (guarded_wait query target)
    (native_initial (guarded_wait query target) (witness_wire bits)) k = Some final ->
  exists raw, read_window_result final = Some raw.
Proof.
  intros query target bits k final R.
  set (m := guarded_wait query target) in *.
  set (s := native_initial m (witness_wire bits)) in *.
  assert (V : valid_tm_config s) by apply native_initial_valid.
  destruct (native_run_sound m k s final V R) as [Full Stop].
  assert (H : fixed_graph_halt query).
  { apply (guarded_wait_cannot_halt_before_trigger query target bits).
    now exists (encode_config final). }
  destruct (guarded_wait_reaches_exact_target query target bits H) as (ready & ReadyV & Head & Read & _).
  pose proof (graph_path_cancel_terminal m _ _ _ Head Full Stop) as Tail.
  destruct (native_run_complete m _ _ Tail Stop ready eq_refl ReadyV) as (n & t & T & E).
  assert (t=final).
  { apply encode_config_injective.
    - exact (@comparator_run_valid m n ready t ReadyV T).
    - exact (@comparator_run_valid m k s final V R).
    - now symmetry. }
  subst t. now apply (Read n final).
Qed.

Lemma read_half_shape : forall guard physical logical, guard < 3 ->
  read_window_half guard physical = Some logical ->
  exists scratch, physical = map window_cell logical ++ guard :: scratch.
Proof.
  intros guard physical. induction physical as [|a physical IH]; intros logical G R; [discriminate|].
  cbn [read_window_half] in R. destruct (a=?guard) eqn:E.
  - apply Nat.eqb_eq in E. injection R as <-. now subst a; exists physical.
  - destruct a as [|[|[|a]]]; try discriminate.
    destruct (read_window_half guard physical) as [xs|] eqn:K; [|discriminate].
    injection R as <-. destruct (IH xs G eq_refl) as (scratch & ->).
    now exists scratch.
Qed.

Lemma window_read_shape : forall s raw,
  read_window_result s = Some raw ->
  exists left a right gap tail,
    snap_left s = map window_cell left ++ 1::gap /\
    snap_head s = window_cell a /\
    snap_right s = map window_cell right ++ 2::tail /\ raw = rev left++a::right.
Proof.
  intros s raw H. unfold read_window_result in H.
  destruct (snap_head s) as [|[|[|a]]] eqn:A; try discriminate;
    destruct (read_window_half 1 (snap_left s)) as [left|] eqn:L;
    destruct (read_window_half 2 (snap_right s)) as [right|] eqn:R; try discriminate.
  injection H as <-.
  destruct (read_half_shape 1 _ _ ltac:(lia) L) as (gap & G).
  destruct (read_half_shape 2 _ _ ltac:(lia) R) as (tail & T).
  now exists left,a,right,gap,tail.
Qed.

Definition publish_cap m := 7 + fold_right Nat.max 0 (map rule_write_symbol (graph_rules m)).
Lemma publish_cap_symbol_bound : forall m r,
  In r (graph_rules m) -> window_cell (rule_write_symbol r) < publish_cap m.
Proof.
  intros m r I. unfold publish_cap,window_cell.
  assert (J : In (rule_write_symbol r) (map rule_write_symbol (graph_rules m))) by now apply in_map.
  pose proof (graph_max_contains _ _ J). lia.
Qed.

Lemma native_run_fit : forall m k s t (ok : nat -> Prop),
  ok 0 -> (forall r, In r (graph_rules m) -> ok (rule_write_symbol r)) ->
  (Forall ok (snap_left s) /\ ok (snap_head s) /\ Forall ok (snap_right s)) ->
  native_run m s k = Some t ->
  Forall ok (snap_left t) /\ ok (snap_head t) /\ Forall ok (snap_right t).
Proof.
  intros m k. induction k as [|k IH]; intros s t ok Zero Fit V R;
    rewrite native_run_lookup in R;
    destruct (find_rule (graph_rules m) (snap_state s) (snap_head s)) as [r|] eqn:E;
    try discriminate; try (now injection R as <-).
  destruct V as [L [A Z]].
  assert (W : ok (rule_write_symbol r)).
  { apply Fit. now apply lookup_rule_found in E as [I _]. }
  eapply IH; [exact Zero|exact Fit| |exact R].
  unfold rule_result. destruct (rule_direction r); cbn [snap_left snap_head snap_right].
  - destruct (snap_left s); [repeat split;auto using Forall_nil,Forall_cons|].
    inversion L. repeat split; auto using Forall_cons.
  - destruct (snap_right s); [repeat split;auto using Forall_nil,Forall_cons|].
    inversion Z. repeat split; auto using Forall_cons.
Qed.

Lemma public_nested_fit : forall m bits k t,
  native_run m (native_initial m (witness_wire bits)) k = Some t ->
  Forall (fun a => window_cell a < publish_cap m) (snap_left t) /\
  window_cell (snap_head t) < publish_cap m /\
  Forall (fun a => window_cell a < publish_cap m) (snap_right t).
Proof.
  intros m bits k t R. eapply native_run_fit; [|apply publish_cap_symbol_bound| |exact R].
  - unfold publish_cap,window_cell. lia.
  - cbn [native_initial snap_left snap_head snap_right]. split; [constructor|].
    split; [unfold publish_cap,window_cell;lia|].
    eapply Forall_impl; [|apply witness_wire_nonzero].
    intros a [-> | ->]; unfold publish_cap,window_cell;lia.
Qed.

Definition publish_return_rows producer cap :=
  let mid := graph_sink producer in
  let delta := S mid in
  map (fun a => GraphRule mid a delta a GoRight) (seq 0 cap) ++
  map (offset_rule delta) (graph_rules (publish_machine cap)).
Definition publish_attached producer cap :=
  attach_handoff producer (seq 0 cap) GoLeft (publish_return_rows producer cap).

Lemma publish_attached_is_append : forall producer cap,
  publish_attached producer cap = append_graph_rules producer
    (halt_handoff_rules producer (seq 0 cap) GoLeft ++ publish_return_rows producer cap).
Proof. intros. unfold publish_attached,attach_handoff,append_graph_rules. cbn [halt_handoff graph_rules].
  now rewrite app_assoc. Qed.

Lemma publish_shifted_lookup : forall producer cap q a,
  find_rule (graph_rules (publish_attached producer cap)) (S (graph_sink producer)+q) a =
    option_map (offset_rule (S (graph_sink producer)))
      (find_rule (graph_rules (publish_machine cap)) q a).
Proof.
  intros producer cap q a.
  unfold publish_attached,attach_handoff,publish_return_rows. cbn [graph_rules].
  rewrite lookup_rule_concat.
  assert (Below : forall r,
    In r (graph_rules (halt_handoff producer (seq 0 cap) GoLeft)) -> rule_state r < S (graph_sink producer)).
  { intros r I. cbn [halt_handoff graph_rules] in I. apply in_app_or in I as [I|I].
    - pose proof (old_source_low producer r I). lia.
    - unfold halt_handoff_rules in I. apply in_flat_map in I as (q' & K & I).
      apply in_map_iff in I as (a' & <- & _).
      assert (K' : In q' (graph_control_states producer ++ map rule_state (graph_rules producer)))
        by (apply in_or_app;left;now apply nodup_In in K).
      assert (Q : q' < graph_sink producer).
      { unfold graph_sink. now apply Nat.lt_succ_r,graph_max_contains. }
      cbn [halt_handoff_rule rule_state]. lia. }
  rewrite below_rules_none by (intros r I;pose proof (Below r I);lia).
  rewrite lookup_rule_concat,bridge_no_other_control by lia.
  apply offset_lookup.
Qed.

Lemma publish_shifted_trace : forall producer cap c d,
  pub_run cap c d ->
  cursor_steps (publish_attached producer cap) (offset_cursor (S (graph_sink producer)) c)
    (offset_cursor (S (graph_sink producer)) d).
Proof.
  intros producer cap c d T. induction T as [c|c d e S T IH]; [constructor|].
  eapply cursor_more; [|exact IH].
  unfold cursor_step,offset_cursor in *. cbn [cur_state cur_left cur_front].
  rewrite publish_shifted_lookup.
  destruct (find_rule (graph_rules (publish_machine cap)) (cur_state c) (hd 0 (cur_front c)))
    as [r|]; [|discriminate].
  injection S as <-. cbn [option_map]. unfold offset_rule. cbn [rule_direction rule_next_state rule_write_symbol cur_state cur_left cur_front].
  now destruct (rule_direction r).
Qed.

Lemma publish_bridge : forall producer cap s a l,
  valid_tm_config s -> snap_left s = a::l -> a < cap -> snap_head s < cap ->
  In (snap_state s) (graph_control_states producer) ->
  graph_step producer (encode_config s) = None ->
  graph_steps (publish_attached producer cap) (encode_config s)
    (encode_config (offset_snapshot (S (graph_sink producer))
      (Snapshot 0 (snap_left s) (snap_head s) (snap_right s) (snap_base s)))).
Proof.
  intros producer cap [q left cur right z] a l V L A C Q Stop.
  cbn [snap_state snap_head snap_left snap_right snap_base] in *. subst left.
  assert (Miss : find_rule (graph_rules producer) q cur = None).
  { rewrite graph_step_encode_rule_cases in Stop by exact V. cbn [snap_state snap_head] in Stop.
    now destruct (find_rule (graph_rules producer) q cur). }
  set (mid := graph_sink producer).
  set (s1 := Snapshot mid l a (cur::right) (z-2)%Z).
  eapply GraphStepsStep with (g':=encode_config s1).
  - rewrite graph_step_encode_rule_cases by exact V.
    unfold publish_attached,attach_handoff. cbn [graph_rules snap_state snap_head].
    rewrite lookup_rule_concat,halt_handoff_lookup,Miss; [reflexivity|exact Q|].
    right. apply in_or_app. left. apply in_seq. lia.
  - eapply GraphStepsStep; [|constructor].
    assert (V1 : valid_tm_config s1) by (apply Z_odd_step_left;exact V).
    rewrite graph_step_encode_rule_cases by exact V1.
    unfold publish_attached,attach_handoff,publish_return_rows.
    cbn [graph_rules s1 snap_state snap_head]. fold mid.
    assert (N : find_rule (graph_rules (halt_handoff producer (seq 0 cap) GoLeft)) mid a = None)
      by apply halt_handoff_sink.
    rewrite !lookup_rule_concat,N,bridge_table_lookup by (apply in_seq;lia).
    unfold s1,offset_snapshot,rule_result.
    cbn [rule_direction snap_state snap_head snap_left snap_right snap_base rule_next_state rule_write_symbol].
    replace (z-2+2)%Z with z by lia. now rewrite Nat.add_0_r.
Qed.

Lemma publisher_state_twelve_has_no_rule : forall cap a,
  find_rule (graph_rules (publish_machine cap)) 12 a = None.
Proof.
  intros cap a. destruct (find_rule _ _ _) as [r|] eqn:E; [|reflexivity].
  apply lookup_rule_found in E as [I M]. cbn [publish_machine graph_rules] in I.
  apply in_flat_map in I as (q & Q & I). apply in_flat_map in I as (x & X & I).
  destruct (publish_dispatch cap q x) as [r'|] eqn:D; cbn [emit_optional In] in I; [|contradiction].
  destruct I as [<-|[]]. pose proof (publish_dispatch_key cap q x r' D) as [State _].
  apply window_compare_key in M as [S _]. apply in_seq in Q. lia.
Qed.

Definition public_wait query target :=
  let m := guarded_wait query target in
  publish_attached (public_envelope m) (publish_cap m).

Lemma envelope_terminal_witness : forall p x,
  Forall (fun a => a=1 \/ a=2) x -> graph_halts_on (public_envelope p) x ->
  exists k logical, native_run p (native_initial p x) k = Some logical.
Proof.
  intros p x X H. destruct (envelope_prepares_at_physical_edges p x X) as (offset & O & Path).
  unfold graph_halts_on in H. apply (proj1 (graph_halt_after_prefix _ _ _ Path)) in H.
  apply folded_halt_from_snapshot in H as (k & s & R); [|exact O].
  destruct (envelope_ready_exact_terminal p x offset k s R) as (n & t & T & _).
  now exists n,t.
Qed.

Lemma tape_output_cursor_right : forall q first a rest z,
  tape_output (cursor_snapshot (Cursor q [first] (a::rest)) z) = first::a::rest.
Proof. reflexivity. Qed.

Theorem public_wait_publishes_raw : forall query target bits k logical raw,
  native_run (guarded_wait query target)
    (native_initial (guarded_wait query target) (witness_wire bits)) k = Some logical ->
  read_window_result logical = Some raw ->
  exists physical,
    graph_computes (public_wait query target) (witness_wire bits) physical /\
    strict_decode_binary_output physical = strict_decode_binary_output raw.
Proof.
  intros query target bits k logical raw Run Read.
  set (m := guarded_wait query target) in *. set (x := witness_wire bits) in *.
  set (env := public_envelope m).
  set (cap := publish_cap m).
  set (linked := publish_attached env cap).
  set (delta := S (graph_sink env)).
  assert (Cap : 6 < cap) by (unfold cap,publish_cap;lia).
  pose proof (public_nested_fit m bits k logical Run) as Fit.
  destruct (window_read_shape _ _ Read) as (left & a & right & gap & tail & L & A & R & Word).
  destruct (envelope_prepares_at_physical_edges m x (witness_wire_nonzero bits))
    as (offset & Odd & Boot).
  destruct (envelope_source_exact_terminal m x offset k logical Run) as (n & Physical).
  set (s := window_image [] [] offset logical) in *.
  set (s0 := window_image [] [] offset (native_initial m x)) in *.
  destruct (native_run_sound env n s0 s Odd Physical) as [Exec Stop].
  assert (V : valid_tm_config s) by (exact (@comparator_run_valid env n s0 s Odd Physical)).
  assert (Q : In (snap_state s) (graph_control_states env)).
  { eapply native_run_terminal_control; [|exact Physical].
    right. cbn [public_envelope graph_rules]. apply in_map_iff.
    assert (E : In (snap_state s0) (graph_control_states (envelope_inside m)))
      by apply envelope_target_entry_control.
    destruct E as [E|E].
    - exists (envelope_boot_row m). split; [exact E|apply in_or_app;right;now left].
    - apply in_map_iff in E as (r & H & I). exists r.
      split; [exact H|apply in_or_app;now left]. }
  assert (Scene : snap_left s = map publish_byte left ++ 4 :: map window_cell gap ++ [1] /\
    snap_head s = publish_byte a /\ snap_right s = map publish_byte right ++ 5 :: map window_cell tail ++ [2]).
  { unfold s,window_image. cbn [snap_left snap_head snap_right].
    rewrite L,A,R,!map_app. rewrite !map_map. cbn [map]; rewrite <- !app_assoc; now repeat split. }
  destruct Scene as [PL [PH PR]].
  destruct Fit as [FL [FA FR]]. rewrite L in FL. rewrite R in FR.
  apply Forall_app in FL as [FL Gl]. apply Forall_app in FR as [FR _].
  inversion Gl as [|? ? _ Gap]; subst.
  assert (Bytes : Forall (fun a => publish_byte a < cap) (left ++ a::right)).
  { apply Forall_app. split; [now apply Forall_map in FL|constructor;[now rewrite A in FA|now apply Forall_map in FR]]. }
  assert (GapFit : Forall (fun z => 1 < z /\ z < cap) (map window_cell gap)).
  { apply Forall_map. eapply Forall_impl; [|exact Gap].
    intros b H. split; [unfold window_cell;lia|exact H]. }
  destruct (publish_places_exact_strict_prefix cap left (a::right) (map window_cell gap)
    (map window_cell tail++[2]) Cap Bytes GapFit) as (first & rest & padding & Pub & NE & Prefix).
  assert (LeftSome : exists h rem, snap_left s = h::rem /\ h < cap).
  { rewrite PL. destruct left as [|b left].
    - exists 4,(map window_cell gap++[1]). split; [reflexivity|lia].
    - exists (publish_byte b),(map publish_byte left++4::map window_cell gap++[1]).
      split; [reflexivity|]. now inversion Bytes. }
  destruct LeftSome as (h & rem & H & Bound).
  assert (HeadBound : snap_head s < cap) by (rewrite PH; now rewrite A in FA).
  pose proof (publish_bridge env cap s h rem V H Bound HeadBound Q Stop) as Bridge.
  pose proof (publish_shifted_trace env cap _ _ Pub) as Shifted.
  destruct (cursor_steps_native _ _ _ (snap_base s) Shifted V) as (finalZ & FinalV & FinalPath).
  assert (Offset : cursor_snapshot (offset_cursor delta
    (Cursor 0 (map publish_byte left++4::map window_cell gap++[1])
      (map publish_byte (a::right)++5::map window_cell tail++[2]))) (snap_base s) =
    offset_snapshot delta (Snapshot 0 (snap_left s) (snap_head s) (snap_right s) (snap_base s))).
  { unfold cursor_snapshot,tape_front,offset_cursor,offset_snapshot.
    cbn [cur_state cur_left cur_front map app]. now rewrite PL,PH,PR. }
  fold delta in FinalPath. rewrite Offset in FinalPath.
  set (final := cursor_snapshot (offset_cursor delta (Cursor 12 [first] rest)) finalZ) in *.
  assert (FinalStop : graph_step linked (encode_config final) = None).
  { rewrite graph_step_encode_rule_cases by exact FinalV.
    assert (FS : snap_state final = delta+12) by reflexivity.
    rewrite FS. unfold linked,delta. rewrite publish_shifted_lookup,publisher_state_twelve_has_no_rule. reflexivity. }
  assert (Output : tape_output final = first::rest).
  { destruct rest as [|b rest]; [contradiction|]. reflexivity. }
  exists (first::rest). split.
  - change (graph_computes linked x (first::rest)).
    exists (encode_config final). split.
    + eapply graph_steps_join_output.
      * unfold linked. rewrite publish_attached_is_append. apply append_graph_steps.
        eapply graph_steps_join_output; [exact Boot|exact Exec].
      * eapply graph_steps_join_output; [exact Bridge|exact FinalPath].
    + split; [exact FinalStop|]. unfold decode_output. rewrite decode_encode by exact FinalV. cbn [option_map]. now rewrite Output.
  - now rewrite Prefix,published_tape_strict_observation.
Qed.

Lemma graph_output_unique_public : forall p x a b,
  graph_computes p x a -> graph_computes p x b -> a=b.
Proof.
  intros p x a b (g & F & Stop & A) (h & G & End & B).
  pose proof (graph_path_cancel_terminal p _ _ _ F G End) as T.
  assert (E : g=h).
  { inversion T; [reflexivity|congruence]. }
  subst h. congruence.
Qed.

Theorem public_wait_strict_gate :
  native_wait_gate witness_wire strict_decode_binary_output public_wait.
Proof.
  intros query target bits y.
  unfold program_observes.
  split.
  - intros (physical & C & D).
    assert (Stop : graph_halts_on (public_envelope (guarded_wait query target)) (witness_wire bits)).
    { unfold graph_halts_on,public_wait in C |- *.
      assert (H : graph_halts_on
         (publish_attached (public_envelope (guarded_wait query target)) (publish_cap (guarded_wait query target)))
         (witness_wire bits)) by (destruct C as (g & P & S & _); now exists g).
      unfold graph_halts_on in H. rewrite publish_attached_is_append in H.
      eapply append_halt_reflects. exact H. }
    destruct (envelope_terminal_witness _ _ (witness_wire_nonzero bits) Stop) as (k & final & Run).
    destruct (guarded_terminal_readable query target bits k final Run) as (raw & Read).
    pose proof (proj1 (guarded_wait_exact_internal_result query target bits raw)
      ltac:(now exists k,final)) as [Halt (n & src & S & Out)].
    destruct (public_wait_publishes_raw query target bits k final raw Run Read)
      as (pub & Pub & Strict).
    assert (E : physical=pub) by (eapply graph_output_unique_public; eassumption).
    subst pub. split; [exact Halt|]. exists raw. split.
    + destruct (native_run_sound target n _ _ (native_initial_valid target (witness_wire bits)) S)
        as [Path End].
      exists (encode_config src). split; [exact Path|]. split; [exact End|].
      assert (V : valid_tm_config src) by (eapply comparator_run_valid; eauto using native_initial_valid).
      unfold decode_output. rewrite decode_encode by exact V. cbn [option_map]. now rewrite Out.
    + congruence.
  - intros [Halt (raw & (g & Path & Stop & Out) & Strict)].
    destruct (native_run_complete target _ _ Path Stop (native_initial target (witness_wire bits))
      eq_refl (native_initial_valid target (witness_wire bits))) as (k & t & R & ->).
    assert (V : valid_tm_config t) by (eapply comparator_run_valid; eauto using native_initial_valid).
    unfold decode_output in Out. rewrite decode_encode in Out by exact V. cbn [option_map] in Out.
    injection Out as E.
    destruct (proj2 (guarded_wait_exact_internal_result query target bits raw)
      ltac:(split;[exact Halt|now exists k,t])) as (n & final & Run & Read).
    destruct (public_wait_publishes_raw query target bits n final raw Run Read) as (p & P & D).
    exists p. split; [exact P|congruence].
Qed.

Theorem native_strict_binary_rice : forall encode P,
  framed_extensional witness_wire strict_decode_binary_output P ->
  (exists yes no, P yes /\ ~ P no) ->
  GraphDecider encode P -> enumerable (complement SBTM_HALT).
Proof.
  intros encode P Ext Non Dec.
  exact (@framed_rice_from_native_wait_gate (list bool) Output witness_wire strict_decode_binary_output
    public_wait encode P public_wait_strict_gate Ext Non Dec).
Qed.
