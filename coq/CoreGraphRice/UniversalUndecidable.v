(* =====================================================================
   UniversalUndecidable.v — 固定通用 tm 的停机不可判定（合成意义）

   复用库中已经证明且无公理的：
     HaltUTM_undec : undecidable HaltUTM

   通过阶段 2 的
     universal_tm_halts_iff_HaltUTM
   得到本项目固定 universal_tm 的停机问题的合成不可判定性。
   这里使用的是 coq-library-undecidability 的合成 undecidable
   概念，不等同于任务书第十部分要求的经典“不存在判定器”陈述；
   经典版本仍在 GraphHalting.v 中由 Rice 推出。
   ===================================================================== *)

From Undecidability.TM Require Import UTM UTM_undec.
From Undecidability.TM.Reductions Require Import HaltTM_1_to_SBTM_HALT.
From Undecidability.Synthetic Require Import Undecidability.
From CoreGraphRice Require Import Base TM SBTMExternal SBTMToTM
  SBTMToTMSim UniversalSBTM.

Definition universal_tm_halt_problem (p : tm * snapshot) : Prop :=
  tm_halts (fst p) (snd p).

Definition HaltUTM_to_universal_tm (t : universal_tape) : tm * snapshot :=
  (universal_tm, snapshot_of_sbtm universal_start (encode_tape t)).

Lemma HaltUTM_reduces_universal_tm :
  Undecidability.Synthetic.Definitions.reduces
    HaltUTM universal_tm_halt_problem.
Proof.
  exists HaltUTM_to_universal_tm.
  intros t.
  unfold HaltUTM_to_universal_tm, universal_tm_halt_problem. simpl.
  symmetry. apply universal_tm_halts_iff_HaltUTM.
Qed.

Theorem universal_tm_halt_synthetic_undec :
  Undecidability.Synthetic.Undecidability.undecidable
    universal_tm_halt_problem.
Proof.
  eapply Undecidability.Synthetic.Undecidability.undecidability_from_reducibility.
  - exact HaltUTM_undec.
  - exact HaltUTM_reduces_universal_tm.
Qed.
