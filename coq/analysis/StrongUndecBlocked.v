(* =====================================================================
   StrongUndecBlocked.v — 独立复现：经典框架不支持旧的任意函数强形式。
   StrongH10C 现在是待反驳的命题，不再是全局公理。
   ===================================================================== *)

From Undecidability.TM Require Import SBTM SBTM_undec.
From Undecidability.Synthetic Require Import
  Definitions EnumerabilityFacts DecidabilityFacts.
From Undecidability.TM.Enumerators Require Import SBTM_HALT_enum.
From CoreGraphRice Require Import RiceExternal.
From Stdlib Require Import ClassicalEpsilon.

Module StrongUndecBlocked.

  (* ------------------------------------------------------------------ *)
  (* 1. 外部库 + 经典逻辑反驳缺失的“补集不可枚举”引理                  *)
  (* ------------------------------------------------------------------ *)

  (** 经典逻辑下任意谓词都合成可判定（不需要任何可计算性）。 *)
  Lemma classical_decidable_SBTM_HALT : decidable SBTM_HALT.
  Proof.
    apply (proj2 (decidable_iff _ _)).
    constructor. intros x. apply excluded_middle_informative.
  Qed.

  (** 所以 SBTM_HALT 的补集是可枚举的。 *)
  Lemma classical_enumerable_complement_SBTM_HALT :
    enumerable (complement SBTM_HALT).
  Proof.
    eapply dec_count_enum'.
    - exact classical_decidable_SBTM_HALT.
    - exists (proj1_sig SBTM_HALT_enum.SBTM_HALT_INSTANCE_enumeration).
      exact (proj2_sig SBTM_HALT_enum.SBTM_HALT_INSTANCE_enumeration).
  Qed.

  (** 维护者要求的缺失引理的双重否定是定理：
      即 “~ enumerable (complement SBTM_HALT)” 在经典逻辑下可被反驳。 *)
  Lemma no_coenum_SBTM_HALT_strong_refuted :
    ~ ~ enumerable (complement SBTM_HALT).
  Proof.
    intro H. exact (H classical_enumerable_complement_SBTM_HALT).
  Qed.

  (* ------------------------------------------------------------------ *)
  (* 2. 本地强假设 H10C_SAT_undec 与经典逻辑矛盾                         *)
  (* ------------------------------------------------------------------ *)

  Import RiceExternal.

  (** 经典逻辑下 H10C_SAT 有一个逐点反射它的布尔函数。 *)
  Lemma H10C_SAT_separator_exists_classically :
    exists (f : list h10c -> bool),
      (forall cs, H10C_SAT cs -> f cs = true) /\
      (forall cs, ~ H10C_SAT cs -> f cs = false).
  Proof.
    assert (Hdec : Undecidability.Synthetic.Definitions.decidable H10C_SAT).
    { apply (proj2 (decidable_iff _ _)).
      constructor. intros cs. apply excluded_middle_informative. }
    destruct Hdec as [f Hf].
    exists f. split.
    - intros cs H. exact (proj1 (Hf cs) H).
    - intros cs Hn. destruct (f cs) eqn:E.
      + exfalso. apply Hn. exact (proj2 (Hf cs) E).
      + reflexivity.
  Qed.

  (** 经典逻辑反驳原先的局部强前提。 *)
  Theorem local_strong_premise_refuted_classically : ~ StrongH10C.
  Proof.
    intros Hstrong. apply Hstrong.
    exact H10C_SAT_separator_exists_classically.
  Qed.

  Print Assumptions no_coenum_SBTM_HALT_strong_refuted.
  Print Assumptions local_strong_premise_refuted_classically.

End StrongUndecBlocked.
