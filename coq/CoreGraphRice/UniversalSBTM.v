(* =====================================================================
   UniversalSBTM.v — 固定通用 SBTM 与固定通用 tm（构造路线阶段 2）

   复用 coq-library-undecidability 的固定 UTM：
     UTM : TM (finType_CS bool) 1
   以及已证明的归约：
     HaltTM_1_to_SBTM_HALT.M' : TM bool 1 -> SBTM

   取 universal_sbtm := M' UTM，universal_start 由 SBTM_simulation
   给出。把 universal_sbtm 通过 compile_sbtm 编译成本项目的
   universal_tm，并用阶段 1 的 sbtm_halts_iff_tm_halts 得到固定
   通用 tm 的停机等价。

   这里的“通用”精确指库中的固定 UTM（HaltUTM）。它不声称对
   所有图程序直接通用；图级编译/解释器是阶段 3。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat Vectors.Fin Vectors.Vector.
From Undecidability.TM Require Import UTM.
From Undecidability.TM.Reductions Require Import HaltTM_1_to_SBTM_HALT.
From Undecidability.Shared.Libs.PSL Require Import EqDec FinTypes.
From Undecidability.Shared.Libs.PSL.FiniteTypes Require Import FinTypesDef BasicFinTypes.
From CoreGraphRice Require Import Base TM SBTMExternal SBTMToTM SBTMToTMSim.
Import ListNotations.
Local Open Scope nat_scope.

Definition universal_tape :=
  Undecidability.TM.TM.tape (finType_CS bool).

Definition singleton_tape (t : universal_tape) : Vector.t universal_tape 1 :=
  Vector.cons universal_tape t 0 (Vector.nil universal_tape).

Definition universal_sbtm_data := SBTM_simulation UTM.

Definition universal_sbtm : SBTMExternal.SBTM :=
  projT1 universal_sbtm_data.

Definition universal_start :
  Fin.t (SBTMExternal.num_states universal_sbtm) :=
  proj1_sig (projT2 universal_sbtm_data).

Definition universal_tm : tm :=
  compile_sbtm universal_sbtm universal_start.

Lemma universal_sbtm_spec :
  (forall (q : Undecidability.TM.TM.state UTM)
          (t t' : Vector.t universal_tape 1)
          (t'' : sbtm_tape),
      Undecidability.TM.TM.eval UTM
        (Undecidability.TM.TM.start UTM) t q t' ->
      SBTM_facts.almost_eq_tape t'' (encode_tape (Vector.hd t)) ->
      exists k q' t''',
        SBTMExternal.steps universal_sbtm k (universal_start, t'') =
          Some (q', t''') /\
        SBTMExternal.steps universal_sbtm (S k) (universal_start, t'') =
          None /\
        SBTM_facts.almost_eq_tape t''' (encode_tape (Vector.hd t'))) /\
  (forall t : Vector.t universal_tape 1,
      (exists k,
        SBTMExternal.steps universal_sbtm k
          (universal_start, encode_tape (Vector.hd t)) = None) ->
      exists q' t',
        Undecidability.TM.TM.eval UTM
          (Undecidability.TM.TM.start UTM) t q' t').
Proof.
  exact (proj2_sig (projT2 universal_sbtm_data)).
Qed.

Theorem universal_sbtm_halts_iff_HaltUTM :
  forall t : universal_tape,
    sbtm_halts universal_sbtm (universal_start, encode_tape t) <->
    HaltUTM t.
Proof.
  intros t. split.
  - intros [k Hk].
    unfold HaltUTM, Undecidability.TM.TM.HaltsTM.
    apply (proj2 universal_sbtm_spec (singleton_tape t)).
    exists k.
    change (SBTMExternal.steps universal_sbtm k
              (universal_start, encode_tape t) = None).
    exact Hk.
  - intros Hhalt.
    unfold HaltUTM, Undecidability.TM.TM.HaltsTM in Hhalt.
    destruct Hhalt as [q' [t' Heval]].
    destruct (proj1 universal_sbtm_spec q' (singleton_tape t) t' (encode_tape t) Heval)
      as [k [q'' [t''' [Hsome [Hnone _]]]]].
    + apply SBTM_facts.almost_eq_tape_refl.
    + exists (S k). exact Hnone.
Qed.

Theorem universal_tm_halts_iff_HaltUTM :
  forall t : universal_tape,
    tm_halts universal_tm
      (snapshot_of_sbtm universal_start (encode_tape t)) <->
    HaltUTM t.
Proof.
  intros t.
  rewrite <- universal_sbtm_halts_iff_HaltUTM.
  symmetry.
  apply sbtm_halts_iff_tm_halts.
  apply sbtm_rel_snapshot.
Qed.
