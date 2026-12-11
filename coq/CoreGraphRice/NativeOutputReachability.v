(* Link the two verified public boundaries to the actual native loop:
   no host-supplied result and no new exit reachable on a live loop. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphRewrite GraphCompleteness
  Simulation GraphDecider ProgramEncoding NativeLengthParser NativeUnaryCompare NativeTaggedCopy
  NativeRoundAssembler NativeRuleLoop NativeSnapshotResume NativeTapeAssembly NativeBinaryIO NativeResultLink
  NativeLookupReturn NativeSnapshotAction NativeRoundMacro NativeBootLink
  NativePublicBoot NativePublicBootProof NativeBootPacking NativeRoundFields
  NativeBootHalt NativeRoundEquivalence NativeMacroRefinement
  BinaryUniversal StrictBinaryOutput NativeResultFraming NativePublicOutput.
Import ListNotations.
Local Open Scope nat_scope.
Set Warnings "-abstract-large-number".

Lemma old_controls_below_delivery : controls_below native_public_input_interpreter 6600.
Proof.
  unfold controls_below.
  assert (C : forallb (fun r => rule_state r <? 6600)
      (graph_rules native_public_input_interpreter) = true) by (vm_compute;reflexivity).
  intros r I. rewrite forallb_forall in C. apply Nat.ltb_lt. now apply C.
Qed.
Lemma delivery_source_states : forall r,
  In r output_delivery_rules -> rule_state r = 4910 \/ 6600 <= rule_state r.
Proof.
  assert (C : forallb (fun r => (rule_state r =? 4910) || (6600 <=? rule_state r))
      output_delivery_rules = true) by (vm_compute;reflexivity).
  intros r I. rewrite forallb_forall in C. specialize (C r I).
  apply orb_true_iff in C as [E|E]; [left;now apply Nat.eqb_eq|right;now apply Nat.leb_le].
Qed.
Lemma delivery_never_overrides : forall q a r,
  find_rule output_delivery_rules q a = Some r ->
  find_rule (graph_rules native_public_input_interpreter) q a = None.
Proof.
  intros q a r E. apply found_rule_has_source in E as (I & S).
  destruct (delivery_source_states _ I) as [L|H].
  - rewrite <- S,L. cbn [native_public_input_interpreter graph_rules].
    rewrite lookup_rule_concat, private_round_exit_no_rule.
    apply boot_table_no_low_rule. apply Nat.ltb_lt;vm_compute;reflexivity.
  - replace q with (6600+(q-6600)) at 1 by lia.
    now apply producer_lookup_above, old_controls_below_delivery.
Qed.
Local Opaque native_public_input_interpreter.

Lemma delivery_steps_link : forall c d,
  outrun c d -> cursor_steps public_result_producer c d.
Proof.
  intros c d T. induction T as [c|c m d E T IH]; [constructor|].
  eapply cursor_more; [|exact IH].
  unfold cursor_step in *. cbn [public_result_producer append_graph_rules graph_rules delivery_machine] in *.
  rewrite lookup_rule_concat.
  destruct (find_rule output_delivery_rules (cur_state c) (hd 0 (cur_front c))) as [r|] eqn:H;
    [|discriminate].
  rewrite (delivery_never_overrides _ _ _ H). exact E.
Qed.
Lemma result_producer_controls : controls_below public_result_producer public_output_framer_base.
Proof.
  unfold controls_below. cbn [public_result_producer append_graph_rules graph_rules].
  intros r I. apply in_app_or in I as [I|I].
  - eapply Nat.lt_trans; [exact (old_controls_below_delivery r I)|]. apply Nat.ltb_lt;vm_compute;reflexivity.
  - assert (C : forallb (fun r => rule_state r <? public_output_framer_base)
        output_delivery_rules = true) by (vm_compute;reflexivity).
    rewrite forallb_forall in C. apply Nat.ltb_lt. now apply C.
Qed.
Lemma yield_below_framer : public_output_yield < public_output_framer_base.
Proof. apply Nat.ltb_lt;vm_compute;reflexivity. Qed.
Lemma producer_yield_has_no_rule :
  find_rule (graph_rules public_result_producer) public_output_yield 0 = None.
Proof.
  cbn [public_result_producer append_graph_rules graph_rules]. rewrite lookup_rule_concat.
  replace public_output_yield with (6600+12) by reflexivity.
  rewrite producer_lookup_above by exact old_controls_below_delivery.
  vm_compute;reflexivity.
Qed.

Lemma append_graph_step : forall p extra g g',
  graph_step p g = Some g' -> graph_step (append_graph_rules p extra) g = Some g'.
Proof.
  intros p extra g g' E. unfold graph_step in *.
  destruct (find_control g) as [c|]; [|discriminate].
  destruct (control_state c) as [q|]; [|discriminate].
  destruct (find_head g) as [h|]; [|discriminate].
  destruct (Z.eqb (edge_src h) (node_id c)); [|discriminate].
  destruct (find_cell g (edge_dst h)) as [a|]; [|discriminate].
  cbn [append_graph_rules graph_rules]. rewrite lookup_rule_concat.
  now destruct (find_rule (graph_rules p) q a).
Qed.
Lemma append_halt_reflects : forall p extra g,
  graph_halts (append_graph_rules p extra) g -> graph_halts p g.
Proof.
  intros p extra g (g' & Path & Stop). apply exact_paths_of_graph in Path as [n Path].
  revert Stop. induction Path as [g|n g m h Step Rest IH]; intro Stop.
  - destruct (graph_step p g) as [m|] eqn:E.
    + pose proof (append_graph_step p extra g m E) as H. congruence.
    + exists g. split; [constructor|exact E].
  - destruct (graph_step p g) as [m'|] eqn:E.
    + pose proof (append_graph_step p extra g m' E) as H. rewrite H in Step; inversion Step; subst m'.
      destruct (IH Stop) as (stop & P & F). exists stop. split; [|exact F].
      apply exact_paths_of_graph in P as [j J]. apply exact_paths_of_graph. exists (S j).
      eapply exact_more; [exact E|exact J].
    + exists g. split; [constructor|exact E].
Qed.
Lemma public_output_halt_reflects : forall p x,
  graph_halts_on native_public_interpreter (encode_binary_input p x) -> graph_halts_on p x.
Proof.
  intros p x H. apply (proj1 (public_binary_input_halts_iff_original p x)).
  unfold graph_halts_on in *. unfold native_public_interpreter,with_result_framer in H.
  change (graph_halts (append_graph_rules public_result_producer
      (exit_to_framer public_output_yield public_output_framer_base ::
       map (offset_rule public_output_framer_base) result_rules))
    (graph_initial public_result_producer (encode_binary_input p x))) in H.
  apply append_halt_reflects in H.
  unfold public_result_producer in H.
  change (graph_halts (append_graph_rules native_public_input_interpreter output_delivery_rules)
    (graph_initial native_public_input_interpreter (encode_binary_input p x))) in H.
  now apply append_halt_reflects in H.
Qed.

Lemma private_retained_computation : forall p x older g h,
  let s := Snapshot (graph_start p) [] 0 x 1%Z in
  graph_round_relation (graph_rules p) older s g ->
  graph_steps native_round_interpreter g h ->
  graph_step native_round_interpreter h = None ->
  exists t, graph_computes p x (tape_output t) /\
    final_configuration (graph_rules p) older t h.
Proof.
  intros p x older g h s Rel Run Stop.
  apply exact_paths_of_graph in Run as (n & Trace).
  set (rules := graph_rules p) in *.
  destruct (positive_macro_reflects_halt
    (simulated_step rules) (graph_step native_round_interpreter)
    (graph_round_relation rules older) (final_configuration rules older)
    (fun a b t => native_graph_positive_cycle rules older a t b)
    (native_graph_terminal_cycle rules older) n g h Trace Stop s Rel)
    as (m & t & Source & Done & Out).
  destruct (original_graph_trace_of_snapshot p m s t Source eq_refl) as [Path Valid].
  exists t. split; [|exact Out].
  exists (encode_config t). split; [apply exact_paths_of_graph;now exists m|].
  split; [|now apply decode_output_encode].
  rewrite original_graph_step_is_snapshot_step by exact Valid.
  fold rules. now rewrite Done.
Qed.

Lemma origin_cross_repeat : forall a n, In a (without [2] output_cross) ->
  origin_crosses (repeat a n).
Proof. intros;now apply rail_repeat. Qed.

Lemma public_retained_origin : forall p x t n trail,
  exists guard, origin_crosses guard /\
    retained_exit t (graph_rules p) n trail (public_boot_ledger p x) =
    Cursor 4910 (guard++[2]) (return_frame t trail None).
Proof.
  intros p x t n trail.
  set (q := graph_start p). set (k := length (graph_rules p)).
  set (pad := pred (length x)). set (data := tagged_values x).
  set (rows := raw_rule_cells (graph_rules p)).
  set (long := match x with []=>false | _::_=>true end).
  exists (29::repeat 28 n++12::rev rows++8::40::
    rev (boot_old q k pad rows data long)++42::rev (repeat 5 (length (encode_program p)))).
  split.
  - constructor;[vm_compute;tauto|]. apply Forall_app. split;[apply origin_cross_repeat;vm_compute;tauto|].
    constructor;[vm_compute;tauto|]. apply Forall_app. split.
    + apply tags_origin,Forall_rev. apply tagged_values_src_ok.
    + do 2 (constructor;[vm_compute;tauto|]). apply Forall_app. split.
      * apply Forall_rev. eapply rail_subset;[apply boot_old_rail|vm_compute;reflexivity].
      * constructor;[vm_compute;tauto|]. apply Forall_rev,origin_cross_repeat. vm_compute;tauto.
  - unfold retained_exit,public_boot_ledger,boot_ledger,public_origin.
    fold q k pad rows data long. repeat (rewrite <- app_assoc || cbn [app]). reflexivity.
Qed.

Lemma graph_steps_join_output : forall p g m h,
  graph_steps p g m -> graph_steps p m h -> graph_steps p g h.
Proof. intros p g m h P Q. induction P; [exact Q|econstructor;eauto]. Qed.
Lemma append_graph_steps : forall p extra g h,
  graph_steps p g h -> graph_steps (append_graph_rules p extra) g h.
Proof.
  intros p extra g h P; induction P as [g|g mid h E T IH]; [constructor|].
  eapply GraphStepsStep; [exact (append_graph_step p extra g mid E)|exact IH].
Qed.
