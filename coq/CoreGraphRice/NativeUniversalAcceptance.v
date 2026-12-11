(* End-to-end acceptance is stronger than existence of a correct frame:
   every real halt must decode, and a diverging source must never halt. *)
From Stdlib Require Import List.
From CoreGraphRice Require Import Base GraphRewrite GraphCompleteness Simulation
  GraphHalting GraphDecider BinaryUniversal StrictBinaryOutput NativeBinaryIO NativeResultLink.
Import ListNotations.
Local Open Scope nat_scope.

Definition exact_universal_run (u : graph_program) : Prop :=
  (forall p x y, graph_computes p x y ->
    exists pad, graph_computes u (encode_binary_input p x)
      (encode_binary_output y ++ pad)) /\
  (forall p x raw, graph_computes u (encode_binary_input p x) raw ->
    exists y pad, graph_computes p x y /\ raw = encode_binary_output y ++ pad).

Theorem exact_universal_run_halts_iff : forall u, exact_universal_run u ->
  forall p x, graph_halts_on u (encode_binary_input p x) <-> graph_halts_on p x.
Proof.
  intros u [Forward Reverse] p x.
  rewrite !graph_halts_on_iff_computes.
  split.
  - intros [raw R]. destruct (Reverse _ _ _ R) as (y & pad & Y & _). now exists y.
  - intros [y Y]. destruct (Forward _ _ _ Y) as [pad R]. eauto.
Qed.

Theorem exact_universal_run_no_false_halt : forall u, exact_universal_run u ->
  forall p x, ~ graph_halts_on p x -> ~ graph_halts_on u (encode_binary_input p x).
Proof.
  intros u Exact p x Diverges Halt.
  apply Diverges. now apply (proj1 (exact_universal_run_halts_iff u Exact p x)).
Qed.

(* This theorem discharges the final framing boundary only. Its premise
   deliberately requires the actual fixed producer on original wire inputs. *)
Theorem fixed_runtime_producer_to_exact_universal : forall producer yield base,
  controls_below producer base -> yield < base ->
  find_rule (graph_rules producer) yield 0 = None ->
  (forall p x y, graph_computes p x y <->
     producer_returns producer yield (encode_binary_input p x) y) ->
  (forall p x, graph_halts_on producer (encode_binary_input p x) ->
     exists y, producer_returns producer yield (encode_binary_input p x) y) ->
  exact_universal_run (with_result_framer producer yield base).
Proof.
  intros producer yield base Below Yield Exit Agree Coverage. split.
  - intros p x y G. apply Agree in G.
    destruct (linked_result_framer_correct _ _ _ _ _ Below Yield Exit G) as [pad Trace].
    now exists (0::pad).
  - intros p x raw Run.
    assert (H : graph_halts_on (with_result_framer producer yield base)
      (encode_binary_input p x)).
    { destruct Run as [g [Trace [Stop _]]]. now exists g. }
    unfold with_result_framer in H. apply appended_graph_halt_implies_prefix_halt in H.
    destruct (Coverage p x H) as [y Ret].
    destruct (linked_result_framer_correct _ _ _ _ _ Below Yield Exit Ret) as [pad Canonical].
    exists y, (0::pad). split; [now apply Agree|].
    eapply native_graph_output_unique; eassumption.
Qed.
