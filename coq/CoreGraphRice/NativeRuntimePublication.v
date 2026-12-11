(* Publish the fixed runtime gate's exact result at the physical left edge. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith Classical_Prop.
From CoreGraphRice Require Import Base TM Graph GraphFacts GraphRewrite Simulation GraphDecider
  GraphCompleteness NativeLengthParser NativeRoundMacro NativeMacroRefinement
  NativeBootHalt NativeBinaryIO NativeHaltHandoff NativeClosedSpecialization NativeResultLink
  NativeOutputReachability NativeUnaryCompare NativeFoldIsolation NativeFoldSimulation
  NativeWitnessWindow NativeWitnessEntry NativeWitnessLink NativeWindowPublish
  NativeRuntimeTrigger NativeRuntimeWait NativeRuntimeEnvelope NativeLiteralPrefix NativePublicWait
  StrictBinaryOutput ClosedObservationRice NativeSealedDecider Diverge NativePublicBoot NativeBootLink BinaryUniversal.
Import ListNotations.
Unset Implicit Arguments.
Local Open Scope nat_scope.

Definition public_runtime_wait p target :=
  let m := runtime_wait p target in
  publish_attached (runtime_envelope m) (publish_cap m).

Lemma runtime_envelope_terminal_witness : forall p trigger_bits bits,
  graph_halts_on (runtime_envelope p) (runtime_trigger_word trigger_bits (witness_wire bits)) ->
  exists k t, native_run p (native_initial p (runtime_trigger_word trigger_bits (witness_wire bits))) k = Some t.
Proof.
  intros p trigger_bits bits H.
  destruct (runtime_envelope_installs_exact_word p trigger_bits bits) as (offset & Odd & Path).
  unfold graph_halts_on in H. apply (proj1 (graph_halt_after_prefix _ _ _ Path)) in H.
  apply folded_halt_from_snapshot in H as (k & s & R); [|exact Odd].
  destruct (runtime_envelope_reflects_terminal _ _ _ _ _ R) as (n & t & T & _).
  now exists n,t.
Qed.

Lemma runtime_nested_fit : forall m trigger_bits bits k t,
  native_run m (native_initial m (runtime_trigger_word trigger_bits (witness_wire bits))) k = Some t ->
  Forall (fun a => window_cell a < publish_cap m) (snap_left t) /\
  window_cell (snap_head t) < publish_cap m /\
  Forall (fun a => window_cell a < publish_cap m) (snap_right t).
Proof.
  intros m trigger_bits bits k t R. eapply native_run_fit; [|apply publish_cap_symbol_bound| |exact R].
  - unfold publish_cap,window_cell. lia.
  - cbn [native_initial snap_left snap_head snap_right]. split; [constructor|].
    split; [unfold publish_cap,window_cell;lia|].
    unfold runtime_trigger_word. constructor;[unfold publish_cap,window_cell;lia|].
    apply Forall_app. split; [|constructor;[unfold publish_cap,window_cell;lia|]].
    all: eapply Forall_impl; [|apply witness_wire_nonzero].
    all: intros a [-> | ->]; unfold publish_cap,window_cell;lia.
Qed.

Lemma runtime_wait_terminal_readable : forall p target trigger_bits bits k final,
  native_run (runtime_wait p target)
    (native_initial (runtime_wait p target) (runtime_trigger_word trigger_bits (witness_wire bits))) k = Some final ->
  exists raw, read_window_result final = Some raw.
Proof.
  intros p target trigger_bits bits k final R.
  set (m := runtime_wait p target) in *.
  set (s := native_initial m (runtime_trigger_word trigger_bits (witness_wire bits))) in *.
  assert (V : valid_tm_config s) by apply native_initial_valid.
  destruct (native_run_sound m k s final V R) as [Full Stop].
  assert (H : graph_halts_on p (trigger_wire_bits trigger_bits)).
  { apply (runtime_wait_cannot_halt_before_trigger p target trigger_bits bits).
    now exists (encode_config final). }
  destruct (runtime_wait_reaches_exact_target p target trigger_bits bits H) as (ready & ReadyV & Head & Read & _).
  pose proof (graph_path_cancel_terminal m _ _ _ Head Full Stop) as Tail.
  destruct (native_run_complete m _ _ Tail Stop ready eq_refl ReadyV) as (n & t & T & E).
  assert (t=final).
  { apply encode_config_injective.
    - exact (@comparator_run_valid m n ready t ReadyV T).
    - exact (@comparator_run_valid m k s final V R).
    - now symmetry. }
  subst t. now apply (Read n final).
Qed.

Theorem public_runtime_wait_publishes_raw : forall p target trigger_bits bits k logical raw,
  native_run (runtime_wait p target)
    (native_initial (runtime_wait p target) (runtime_trigger_word trigger_bits (witness_wire bits))) k = Some logical ->
  read_window_result logical = Some raw ->
  exists physical,
    graph_computes (public_runtime_wait p target) (runtime_trigger_word trigger_bits (witness_wire bits)) physical /\
    strict_decode_binary_output physical = strict_decode_binary_output raw.
Proof.
  intros p target trigger_bits bits k logical raw Run Read.
  set (m := runtime_wait p target) in *. set (x := runtime_trigger_word trigger_bits (witness_wire bits)) in *.
  set (env := runtime_envelope m).
  set (cap := publish_cap m).
  set (linked := publish_attached env cap).
  set (delta := S (graph_sink env)).
  assert (Cap : 6 < cap) by (unfold cap,publish_cap;lia).
  pose proof (runtime_nested_fit m trigger_bits bits k logical Run) as Fit.
  destruct (window_read_shape _ _ Read) as (left & a & right & gap & tail & L & A & R & Word).
  destruct (runtime_envelope_installs_exact_word m trigger_bits bits)
    as (offset & Odd & Boot).
  destruct (runtime_envelope_preserves_terminal m x offset k logical Run) as (n & Physical).
  set (s := runtime_envelope_image offset logical) in *.
  set (s0 := runtime_envelope_image offset (native_initial m x)) in *.
  destruct (native_run_sound env n s0 s Odd Physical) as [Exec Stop].
  assert (V : valid_tm_config s) by (exact (@comparator_run_valid env n s0 s Odd Physical)).
  assert (Q : In (snap_state s) (graph_control_states env)).
  { eapply native_run_terminal_control; [|exact Physical]. apply runtime_envelope_initial_control. }
  assert (Scene : snap_left s = map publish_byte left ++ 4 :: map window_cell gap ++ [1] /\
    snap_head s = publish_byte a /\ snap_right s = map publish_byte right ++ 5 :: map window_cell tail ++ [2]).
  { unfold s,runtime_envelope_image,offset_snapshot,window_image. cbn [snap_left snap_head snap_right].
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

Definition strict_physical_observes p x y :=
  exists raw, graph_computes p x raw /\ strict_decode_binary_output raw = Some y.

Theorem public_runtime_wait_strict_gate : forall p target trigger_bits bits y,
  strict_physical_observes (public_runtime_wait p target)
    (runtime_trigger_word trigger_bits (witness_wire bits)) y <->
  graph_halts_on p (trigger_wire_bits trigger_bits) /\
  program_observes witness_wire strict_decode_binary_output target bits y.
Proof.
  intros p target trigger_bits bits y.
  unfold program_observes,strict_physical_observes.
  split.
  - intros (physical & C & D).
    assert (Stop : graph_halts_on (runtime_envelope (runtime_wait p target)) (runtime_trigger_word trigger_bits (witness_wire bits))).
    { unfold graph_halts_on,public_runtime_wait in C |- *.
      assert (H : graph_halts_on
         (publish_attached (runtime_envelope (runtime_wait p target)) (publish_cap (runtime_wait p target)))
         (runtime_trigger_word trigger_bits (witness_wire bits))) by (destruct C as (g & P & S & _); now exists g).
      unfold graph_halts_on in H. rewrite publish_attached_is_append in H.
      eapply append_halt_reflects. exact H. }
    destruct (runtime_envelope_terminal_witness _ _ _ Stop) as (k & final & Run).
    destruct (runtime_wait_terminal_readable p target trigger_bits bits k final Run) as (raw & Read).
    pose proof (proj1 (runtime_wait_exact_internal_result p target trigger_bits bits raw)
      ltac:(now exists k,final)) as [Halt (n & src & S & Out)].
    destruct (public_runtime_wait_publishes_raw p target trigger_bits bits k final raw Run Read)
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
    destruct (proj2 (runtime_wait_exact_internal_result p target trigger_bits bits raw)
      ltac:(split;[exact Halt|now exists k,t])) as (n & final & Run & Read).
    destruct (public_runtime_wait_publishes_raw p target trigger_bits bits n final raw Run Read) as (physical & P & D).
    exists physical. split; [exact P|congruence].
Qed.


Definition runtime_query_gate target := public_runtime_wait native_public_input_interpreter target.
Definition specialize_runtime_query_gate target p x :=
  literal_prefix_program (runtime_query_gate target)
    (1::witness_wire (rev (public_query_trigger_bits p x))).

Theorem specialized_runtime_query_gate_strict : forall p x target bits y,
  program_observes witness_wire strict_decode_binary_output (specialize_runtime_query_gate target p x) bits y <->
  graph_halts_on p x /\
  program_observes witness_wire strict_decode_binary_output target bits y.
Proof.
  intros p x target bits y.
  set (tb := public_query_trigger_bits p x).
  assert (Wire : trigger_wire_bits tb = encode_binary_input p x) by reflexivity.
  assert (Same :
    program_observes witness_wire strict_decode_binary_output (specialize_runtime_query_gate target p x) bits y <->
    strict_physical_observes (runtime_query_gate target) (runtime_trigger_word tb (witness_wire bits)) y).
  { unfold program_observes,strict_physical_observes,specialize_runtime_query_gate. fold tb.
    split; intros (raw & H & Read); exists raw; split; [|exact Read| |exact Read].
    - apply literal_prefix_preserves_output in H. exact H.
    - apply literal_prefix_preserves_output. exact H. }
  rewrite Same. unfold runtime_query_gate. rewrite public_runtime_wait_strict_gate,Wire.
  now rewrite public_binary_input_halts_iff_original.
Qed.

Definition standard_trigger_query_wire (query : graph_program * Input) :=
  witness_wire (public_query_trigger_bits (fst query) (snd query)).

(* Here the input encoding is explicitly the standard two-frame query
   transported as 1/2 bits. This theorem transports the actual finite
   decider; it does not assert hardness for a changed input encoding. *)
Theorem native_runtime_rice_transfers_decider : forall P target,
  framed_extensional witness_wire strict_decode_binary_output P ->
  P target -> ~ P diverge ->
  GraphDecider (fun m => encode_binary_input m []) P ->
  GraphDecider standard_trigger_query_wire (fun query => graph_halts_on (fst query) (snd query)).
Proof.
  intros P target Ext Good Bad D.
  destruct (specialization_preserves_graph_decidability (runtime_query_gate target) P D)
    as (decider & accept & Run).
  exists decider,accept. intros [p x].
  pose proof (Run (public_query_trigger_bits p x)) as (fuel & t & Term & Lab).
  change (graph_state_label accept (snap_state t) = true <-> P (specialize_runtime_query_gate target p x)) in Lab.
  exists fuel,t. split;[exact Term|]. cbn [fst snd]. rewrite Lab.
  set (sp := specialize_runtime_query_gate target p x).
  assert (Yes : graph_halts_on p x -> P sp).
  { intro H.
    assert (E : forall bits y, program_observes witness_wire strict_decode_binary_output sp bits y <->
      program_observes witness_wire strict_decode_binary_output target bits y).
    { intros bits y. unfold sp. rewrite specialized_runtime_query_gate_strict. tauto. }
    exact (proj2 (Ext sp target E) Good). }
  assert (No : ~graph_halts_on p x -> ~P sp).
  { intros H Q. apply Bad.
    assert (E : forall bits y, program_observes witness_wire strict_decode_binary_output sp bits y <->
      program_observes witness_wire strict_decode_binary_output diverge bits y).
    { intros bits y. unfold sp. rewrite specialized_runtime_query_gate_strict.
      split;[tauto|]. intros (raw & Comp & _). exact (False_rect _ (diverge_never_returns _ _ Comp)). }
    exact (proj1 (Ext sp diverge E) Q). }
  split;[|exact Yes]. intro Q. destruct (classic (graph_halts_on p x)) as [H|H];[exact H|].
  exact (False_rect _ (No H Q)).
Qed.

Local Lemma label_membership : forall qs q,
  graph_state_label qs q = true <-> In q qs.
Proof.
  intros qs q. unfold graph_state_label. rewrite existsb_exists.
  split.
  - intros (a & I & E). apply Nat.eqb_eq in E. now subst a.
  - intros I. exists q. now rewrite Nat.eqb_refl.
Qed.

Lemma graph_decider_closed_under_complement : forall (X : Type) (enc : X -> Input) P,
  GraphDecider enc P -> GraphDecider enc (fun x => ~P x).
Proof.
  intros X enc P (d & acc & D).
  exists d,(filter (fun q => negb (graph_state_label acc q)) (graph_control_states d)).
  intro x. destruct (D x) as (fuel & s & R & L).
  assert (K : In (snap_state s) (graph_control_states d)).
  { eapply native_run_terminal_control;[|exact R]. now left. }
  exists fuel,s. split;[exact R|].
  rewrite label_membership,filter_In,negb_true_iff.
  destruct (graph_state_label acc (snap_state s)) eqn:E; intuition discriminate.
Qed.

Theorem native_runtime_rice_transfers_nontrivial_decider : forall P,
  framed_extensional witness_wire strict_decode_binary_output P ->
  (exists yes, P yes) -> (exists no, ~ P no) ->
  GraphDecider (fun m => encode_binary_input m []) P ->
  GraphDecider standard_trigger_query_wire (fun query => graph_halts_on (fst query) (snd query)).
Proof.
  intros P Ext (yes & Y) (no & N) D.
  destruct (classic (P diverge)) as [G|G].
  - eapply native_runtime_rice_transfers_decider with (P:=fun m => ~ P m) (target:=no).
    + intros p q Obs. specialize (Ext p q Obs). tauto.
    + exact N.
    + tauto.
    + now apply graph_decider_closed_under_complement.
  - eapply native_runtime_rice_transfers_decider with (P:=P) (target:=yes);eassumption.
Qed.
