(* =====================================================================
   StrongUndecBlocked.v — 阻塞分析：为什么无法删除 H10C_SAT_undec

   状态（2026-11-29, 任务 G2）：这不是一次完成，而是对“方向 B”的
   机器验证阻塞证明。结论：按维护者要求删除
   `RiceExternal.H10C_SAT_undec`、并把外部库的弱形式桥接为“强不可判定性”，
   在 Coq 中不可能完成；所需的缺失引理在经典逻辑下是假的。

   事实链（全部机器验证，见下）：

   (1) 外部库的 `decidable p` 是“存在任意布尔函数 f，逐点反射 p”，
       `enumerable p` 是“存在任意枚举函数”，都不要求函数可计算
       （Undecidability.Synthetic.Definitions）。

   (2) 因此在经典逻辑下，任何谓词都是 `decidable` 的：
       用 `excluded_middle_informative` 逐点造 f 即可。
       于是 `SBTM_HALT` 也 `decidable`，再由外部库的
       `dec_count_enum'` 与 `SBTM_HALT_INSTANCE_enumeration` 得到
       `enumerable (complement SBTM_HALT)`。

   (3) 因此维护者要求的缺失引理
         SBTM_HALT_no_coenum : ~ enumerable (complement SBTM_HALT)
       在 Coq + 经典逻辑下是假的；本文件证明其双重否定
       `~~ enumerable (complement SBTM_HALT)`。

   (4) 本地强假设 `H10C_SAT_undec` 恰是 “不存在逐点反射 H10C_SAT 的
       布尔函数”，由 (2) 同理在经典逻辑下可被反驳；本文件从
       {Classical_Prop.classic, ClassicalEpsilon.constructive_indefinite_description,
        RiceExternal.H10C_SAT_undec} 直接推出 False。
       这三个公理正是 `Print Assumptions rice_no_total_decider`
       报告的集合，因此当前审计白名单同时包含互相矛盾的公理。

   外部库为什么不再进一步：coq-library-undecidability 刻意采用弱形式
     undecidable p := decidable p -> enumerable (complement SBTM_HALT)
   作为“归约目标”，并把“补集不可枚举”留作显式假设（例如
   FOL.Reductions.PCPb_to_FOL.UA := ~ enumerable (complement PCPb)）。
   它没有、也不能在经典逻辑下证明任何 `~ enumerable (complement ...)`。

   结论：要得到“强”结论，只有两条自洽路线：
     (A) 把目标改写成合成形式（`Undecidability.Synthetic.Undecidability.undecidable`），
         即“可判定性 -> SBTM_HALT 补集可枚举”的归约陈述；
     (B) 显式引入反经典的可计算性公理（如 Church 论题，或直接把
         `~ enumerable (complement SBTM_HALT)` 作为公理）——这只是换一个
         公理，并未删除假设，且与经典逻辑不相容。

   本文件仅作为证据保留；它不改变 RiceExternal.v 的定理层级，
   也不参与 Audit.v 的白名单检查。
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

  (** 因此本地强假设在经典逻辑下不可满足：
      它的假设集合与 `rice_no_total_decider` / `halting_undecidable`
      报告的假设集合一致。 *)
  Theorem local_strong_axiom_inconsistent_with_classic : False.
  Proof.
    apply RiceExternal.H10C_SAT_undec.
    exact H10C_SAT_separator_exists_classically.
  Qed.

  Print Assumptions no_coenum_SBTM_HALT_strong_refuted.
  Print Assumptions local_strong_axiom_inconsistent_with_classic.

End StrongUndecBlocked.
