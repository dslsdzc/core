(* =====================================================================
   UTMInputShape.v — utm_input 的 SBTM tape 形状

   库的 HaltTM_1_to_SBTM_HALT.encode_tape 对 midtape ls a rs 返回
   (a :: ..., true, ...)。utm_input 的底层 tape 来自
   Arbitrary_to_Binary 的 midtape [] false ...，因此编码后
   sbtm_left = [false]、sbtm_head = true。这正好是
   graph_initial 一步右移后的 left/head。
   ===================================================================== *)

From Stdlib Require Import List PeanoNat.
From Undecidability.L Require Import L.
From Undecidability.TM.Reductions Require Import HaltTM_1_to_SBTM_HALT.
From CoreGraphRice Require Import LToUTMOutput ChainToUTM SBTMToTMSim
  SBTMExternal.
Import ListNotations.
Import L (term).

Lemma utm_input_left : forall (t : term),
  sbtm_left (encode_tape (utm_input t)) = [false].
Proof.
  intros t.
  unfold utm_input, sbtm_left.
  unfold Arbitrary_to_Binary.ts'.
  cbn.
  unfold Arbitrary_to_Binary.encode_tape'.
  cbn.
  unfold Arbitrary_to_Binary.encode_tape.
  cbn.
  reflexivity.
Qed.

Lemma utm_input_head : forall (t : term),
  sbtm_head (encode_tape (utm_input t)) = true.
Proof.
  intros t.
  unfold utm_input, sbtm_head.
  unfold Arbitrary_to_Binary.ts'.
  cbn.
  unfold Arbitrary_to_Binary.encode_tape'.
  cbn.
  unfold Arbitrary_to_Binary.encode_tape.
  cbn.
  reflexivity.
Qed.
