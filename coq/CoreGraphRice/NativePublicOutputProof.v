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

From CoreGraphRice Require Import NativeOutputReachability.

Local Opaque native_public_input_interpreter.

Lemma public_framer_continuation : forall y tail z,
  Z.odd z = true ->
  exists g, graph_steps native_public_interpreter
    (encode_config (cursor_snapshot
      (Cursor public_output_yield [] (0::runtime_result_tape y tail)) z)) g /\
    graph_step native_public_interpreter g = None /\
    decode_output g = Some (encode_binary_output y ++ 0::tail).
Proof.
  intros y tail z Odd.
  set (dest := offset_cursor public_output_framer_base
    (FRight 7 (0::repeat 1 (length y)) (wire_nats y++0::tail))).
  assert (Trace : cursor_steps native_public_interpreter
      (Cursor public_output_yield [] (0::runtime_result_tape y tail)) dest).
  { eapply cursor_more with
      (d := offset_cursor public_output_framer_base (FRight 1 [3] (runtime_result_tape y tail))).
    - unfold cursor_step,native_public_interpreter.
      cbn [cur_state cur_left cur_front hd tl with_result_framer append_graph_rules graph_rules].
      rewrite lookup_rule_concat, producer_yield_has_no_rule. reflexivity.
    - unfold native_public_interpreter,dest.
      apply offset_framer_steps; [exact result_producer_controls|exact yield_below_framer|].
      pose proof (frame_runtime_values y [] 0 tail (Forall_nil _)) as H.
      cbn [length repeat Nat.add app] in H. now rewrite unmark_tagged_values in H. }
  destruct (cursor_steps_native _ _ _ z Trace Odd) as (w & W & Run).
  exists (encode_config (cursor_snapshot dest w)). split; [exact Run|]. split.
  - rewrite graph_step_encode_rule_cases by exact W.
    unfold dest,cursor_snapshot,offset_cursor,FRight,CRight,tape_front.
    cbn [cur_state cur_front snap_state snap_head phase_state].
    unfold native_public_interpreter.
    rewrite framer_lookup_linked by (exact result_producer_controls || exact yield_below_framer).
    reflexivity.
  - rewrite decode_output_encode by exact W.
    unfold dest,cursor_snapshot,offset_cursor,FRight,CRight,tape_front,tape_output.
    cbn [cur_left cur_front snap_left snap_head snap_right rev].
    rewrite rev_repeat, <- wire_output_encode. unfold wire_nat.
    assert (N : hd 0 (wire_nats y++0::tail)::tl (wire_nats y++0::tail) = wire_nats y++0::tail).
    { destruct (wire_nats y);reflexivity. }
    rewrite N. now repeat rewrite <- app_assoc.
Qed.

Lemma actual_public_retained_output : forall p x,
  graph_halts_on p x ->
  exists t g n trail z,
    graph_computes p x (tape_output t) /\
    graph_steps native_public_input_interpreter
      (graph_initial native_public_input_interpreter (encode_binary_input p x)) g /\
    Z.odd z = true /\
    g = encode_config (cursor_snapshot
      (retained_exit t (graph_rules p) n trail (public_boot_ledger p x)) z).
Proof.
  intros p x Source.
  assert (Old := proj2 (public_binary_input_halts_iff_original p x) Source).
  destruct (public_input_enters_exact_round_invariant p x) as (c & Boot & Rel).
  destruct (cursor_steps_native _ _ _ 1%Z Boot eq_refl) as (a & Odd & Init).
  set (s := Snapshot (graph_start p) [] 0 x 1%Z).
  set (g0 := encode_config (cursor_snapshot c a)).
  assert (Prefix : graph_steps native_public_input_interpreter
    (graph_initial native_public_input_interpreter (encode_binary_input p x)) g0).
  { unfold graph_initial. cbn [native_public_input_interpreter graph_start]. exact Init. }
  assert (GR : graph_round_relation (graph_rules p) (public_boot_ledger p x) s g0).
  { exists c,a. now repeat split. }
  pose proof (active_related_graph_is_private _ _ _ _ GR) as Private.
  destruct (proj1 (graph_halt_after_prefix _ _ _ Prefix) Old) as (g & Run & Done).
  apply exact_paths_of_graph in Run as (j & Trace).
  destruct (public_private_exact_map j g0 g Private (or_introl Trace)) as (Low & _ & Sim).
  pose proof (boot_does_not_intercept_private g Low) as Same.
  rewrite Same in Done.
  assert (Sims : graph_steps native_round_interpreter g0 g)
    by (apply exact_paths_of_graph;now exists j).
  destruct (private_retained_computation p x (public_boot_ledger p x) g0 g GR Sims Done)
    as (t & Answer & n & trail & z & W & G).
  exists t,g,n,trail,z. split; [exact Answer|]. split; [|now split].
  eapply graph_steps_join_output; [exact Prefix|apply exact_paths_of_graph;now exists j].
Qed.

Theorem public_output_exists_after_source_halt : forall p x,
  graph_halts_on p x -> exists y padding,
  graph_computes p x y /\ graph_computes native_public_interpreter
    (encode_binary_input p x) (encode_binary_output y ++ 0::padding).
Proof.
  intros p x H. destruct (actual_public_retained_output p x H)
    as (t & g & n & trail & z & Answer & Run & Odd & Eq).
  destruct (public_retained_origin p x t n trail) as (guard & Safe & Origin).
  destruct (delivery_materializes_retained_values t guard trail Safe) as (tail & Copy).
  pose proof (delivery_steps_link _ _ Copy) as Linked.
  assert (InFull := append_cursor_steps _
    (exit_to_framer public_output_yield public_output_framer_base ::
      map (offset_rule public_output_framer_base) result_rules) _ _ Linked).
  destruct (cursor_steps_native _ _ _ z InFull Odd) as (w & W & Out).
  rewrite <- Origin, <- Eq in Out.
  destruct (public_framer_continuation (tape_output t) tail w W) as (stop & Frame & Done & Read).
  exists (tape_output t),tail. split; [exact Answer|].
  exists stop. split; [|now split].
  eapply graph_steps_join_output; [|eapply graph_steps_join_output;[exact Out|exact Frame]].
  pose proof (append_graph_steps _ output_delivery_rules _ _ Run) as R.
  exact (append_graph_steps public_result_producer _ _ _ R).
Qed.

Theorem public_graph_computes_iff_framed : forall p x y,
  graph_computes p x y <->
  exists raw, graph_computes native_public_interpreter (encode_binary_input p x) raw /\
    strict_decode_binary_output raw = Some y.
Proof.
  intros p x y. split.
  - intro P. assert (H : graph_halts_on p x).
    { destruct P as (g & A & B & _). now exists g. }
    destruct (public_output_exists_after_source_halt p x H) as (v & tail & S & Full).
    pose proof (native_graph_output_unique p x y v P S) as ->.
    exists (encode_binary_output v++0::tail). split; [exact Full|].
    apply strict_decode_binary_output_exact. now exists (0::tail).
  - intros (raw & Full & Good).
    assert (H : graph_halts_on native_public_interpreter (encode_binary_input p x)).
    { destruct Full as (g & A & B & _). now exists g. }
    destruct (public_output_exists_after_source_halt p x (public_output_halt_reflects p x H))
      as (v & tail & S & Seen).
    pose proof (native_graph_output_unique _ _ _ _ Full Seen) as ->.
    assert (D : strict_decode_binary_output (encode_binary_output v++0::tail) = Some v).
    { apply strict_decode_binary_output_exact. now exists (0::tail). }
    assert (v = y) by congruence. now subst v.
Qed.

Corollary public_graph_halting_equivalence : forall p x,
  graph_halts_on native_public_interpreter (encode_binary_input p x) <->
  graph_halts_on p x.
Proof.
  intros p x. split;[apply public_output_halt_reflects|].
  intro H. destruct (public_output_exists_after_source_halt p x H)
    as (y & tail & _ & stop & Runs & Done & _). now exists stop.
Qed.

Theorem native_public_binary_universal : binary_universal_statement native_public_interpreter.
Proof. apply binary_universal_iff_strict_observation. exact public_graph_computes_iff_framed. Qed.

Corollary native_public_binary_universal_exists : binary_universal_exists.
Proof. exists native_public_interpreter. exact native_public_binary_universal. Qed.
