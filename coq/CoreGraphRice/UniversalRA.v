(* =====================================================================
   UniversalRA.v — 从库中的通用 µ-递归算法 ra_univ 得到固定通用 tm

   ra_univ 是 coq-library-undecidability 中的固定算法，它半判定
   H10C_SAT。通过
     ra_mm_simulator : recalg -> MM
     mm_mma2 : MM -> 2 寄存器 MMA
     MMA_HALTING_n_to_HaltTM_n : MMA2 -> HaltTM 2
     mTM_to_TM : 多带 -> 单带
     Arbitrary_to_Binary : 任意字母表 -> 二进制
     SBTM_simulation : 二进制 TM -> SBTM
     compile_sbtm : SBTM -> 本项目 tm

   得到固定项目 tm `universal_tm_ra`，并证明
     RA_UNIV_HALT k <-> tm_halts universal_tm_ra (ra_input k).

   把任意图程序归约到 RA_UNIV_HALT 仍需图/TM -> H10C 的编码，
   见后续文件。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat Vectors.Fin Vectors.Vector.
From Stdlib Require Import ClassicalDescription ClassicalEpsilon.
From Undecidability.MuRec.Util Require Import recalg ra_simul ra_univ RA_UNIV_HALT.
From Undecidability.MuRec.Reductions Require Import H10C_SAT_to_RA_UNIV_HALT.
From Undecidability.MinskyMachines Require Import MM MMA.
From Undecidability.MinskyMachines.Reductions Require Import MM_to_MMA2.
From Undecidability.TM Require Import TM UTM.
From Undecidability.TM.Reductions Require Import
  MMA_HALTING_n_to_HaltTM_n mTM_to_TM Arbitrary_to_Binary HaltTM_1_to_SBTM_HALT.
From Undecidability.Shared.Libs.PSL Require Import EqDec FinTypes.
From Undecidability.Shared.Libs.PSL.FiniteTypes Require Import FinTypesDef BasicFinTypes.
From Undecidability.Shared.Libs.DLW Require Import Code.sss.
From Undecidability.Shared.Libs.DLW.Vec Require Import vec.
From CoreGraphRice Require Import Base TM SBTMExternal SBTMToTM SBTMToTMSim
  GraphRewrite GraphTMCompile GraphHaltingSynthetic HaltTMToH10C.
Import ListNotations VectorNotations.
Local Open Scope nat_scope.

(* ---------------------------------------------------------------------
   1. ra_univ 编译成 MM 程序
   --------------------------------------------------------------------- *)

Definition ra_mm_pack := @ra_mm_simulator 1 ra_univ.

Definition ra_mm_extra : nat := projT1 ra_mm_pack.

Definition ra_mm_n : nat := 1 + S ra_mm_extra.

Definition ra_mm_prog : list (MM.mm_instr (Fin.t ra_mm_n)) :=
  proj1_sig (projT2 ra_mm_pack).

Lemma ra_mm_spec : forall v : Vector.t nat 1,
  (exists y, ra_rel ra_univ v y) <->
  sss_terminates (MM_sss.mm_sss (n:=ra_mm_n))
    (1, ra_mm_prog) (1, vec_app v vec_zero).
Proof. exact (proj2_sig (projT2 ra_mm_pack)). Qed.

Definition ra_mm_initial (k : nat) : Vector.t nat ra_mm_n :=
  vec_app (Vector.cons nat k 0 (Vector.nil nat)) vec_zero.

Lemma ra_univ_halt_iff_mm : forall k,
  RA_UNIV_HALT k <->
  sss_terminates (MM_sss.mm_sss (n:=ra_mm_n))
    (1, ra_mm_prog) (1, ra_mm_initial k).
Proof.
  intros k. unfold RA_UNIV_HALT, ra_mm_initial.
  pose proof (ra_mm_spec (Vector.cons nat k 0 (Vector.nil nat))) as H.
  exact H.
Qed.

(* ---------------------------------------------------------------------
   2. MM -> 2 寄存器 MMA
   --------------------------------------------------------------------- *)

Definition ra_mma2_data := MM_to_MMA2.mm_mma2 ra_mm_prog.

Definition ra_mma2_prog : list (MM.mm_instr (Fin.t 2)) :=
  projT1 ra_mma2_data.

Definition ra_mma2_map : Vector.t nat ra_mm_n -> Vector.t nat 2 :=
  proj1_sig (projT2 ra_mma2_data).

Lemma ra_mma2_spec : forall v : Vector.t nat ra_mm_n,
  sss_terminates (MM_sss.mm_sss (n:=ra_mm_n))
    (1, ra_mm_prog) (1, v) <->
  sss_terminates (MMA.mma_sss (n:=2))
    (1, ra_mma2_prog) (1, ra_mma2_map v).
Proof. exact (proj2_sig (projT2 ra_mma2_data)). Qed.

Definition ra_mma2_input (k : nat) : Vector.t nat 2 :=
  ra_mma2_map (ra_mm_initial k).

Definition ra_mma2_halting (k : nat) : Prop :=
  @MMA_HALTING 2 (ra_mma2_prog, ra_mma2_input k).

Lemma ra_mm_iff_mma2_halting : forall k,
  sss_terminates (MM_sss.mm_sss (n:=ra_mm_n))
    (1, ra_mm_prog) (1, ra_mm_initial k) <->
  ra_mma2_halting k.
Proof.
  intros k. unfold ra_mma2_halting, MMA_HALTING, ra_mma2_input.
  apply ra_mma2_spec.
Qed.

Definition HaltTM_package (n : nat) :=
  {Σ : finType &
   Undecidability.TM.TM.TM Σ n &
   Vector.t (Undecidability.TM.TM.tape Σ) n}.

(* ---------------------------------------------------------------------
   3. MMA2 -> HaltTM 2
   --------------------------------------------------------------------- *)

Definition mma2_to_haltTM2 (x : @MMA_PROBLEM 2) : HaltTM_package 2 :=
  match x with
  | (P, v) =>
      existT2 _ _ MMA_HALTING_n_to_HaltTM_n.Argument.Σ
        (MMA_HALTING_n_to_HaltTM_n.Argument.P P)
        (MMA_HALTING_n_to_HaltTM_n.Argument.encode_counters v)
  end.

Lemma mma2_to_haltTM2_correct : forall x : @MMA_PROBLEM 2,
  @MMA_HALTING 2 x <-> HaltTM 2 (mma2_to_haltTM2 x).
Proof.
  intros [P v].
  unfold HaltTM, HaltsTM, mma2_to_haltTM2. simpl.
  split.
  - apply MMA_HALTING_n_to_HaltTM_n.Argument.simulation.
  - intros [p' [ts H]].
    exact (@MMA_HALTING_n_to_HaltTM_n.Argument.inverse_simulation 2 P 1 v p' ts H).
Qed.

Definition ra_haltTM2 (k : nat) : HaltTM_package 2 :=
  mma2_to_haltTM2 (ra_mma2_prog, ra_mma2_input k).

Lemma ra_mma2_iff_haltTM2 : forall k,
  ra_mma2_halting k <-> HaltTM 2 (ra_haltTM2 k).
Proof. intro k. apply mma2_to_haltTM2_correct. Qed.

(* ---------------------------------------------------------------------
   4. HaltTM 2 -> HaltTM 1 -> 二进制
   --------------------------------------------------------------------- *)

Definition haltTM2_to_haltTM1 (x : HaltTM_package 2) : HaltTM_package 1 :=
  match x with
  | existT2 _ _ Σ M ts =>
      existT2 _ _ (mTM_to_TM.sig' Σ)
        (@mTM_to_TM.M' 2 Σ M)
        (@mTM_to_TM.ts' 2 Σ ts)
  end.

Lemma haltTM2_to_haltTM1_correct : forall x : HaltTM_package 2,
  HaltTM 2 x <-> HaltTM 1 (haltTM2_to_haltTM1 x).
Proof.
  intros [Σ M ts]. simpl.
  apply mTM_to_TM.MTM_to_stM_correct.
Qed.

Definition haltTM1_to_bool (x : HaltTM_package 1) : HaltTM_package 1 :=
  match x with
  | existT2 _ _ Σ M ts =>
      existT2 _ _ Arbitrary_to_Binary.Σ'
        (@Arbitrary_to_Binary.M' Σ M)
        (@Arbitrary_to_Binary.ts' Σ ts)
  end.

Lemma haltTM1_to_bool_correct : forall x : HaltTM_package 1,
  HaltTM 1 x <-> HaltTM 1 (haltTM1_to_bool x).
Proof.
  intros [Σ M ts]. simpl.
  apply Arbitrary_to_Binary.HaltTM_Σ_to_HaltTM_bool_correct.
Qed.

Definition ra_haltTM1 (k : nat) : HaltTM_package 1 :=
  haltTM2_to_haltTM1 (ra_haltTM2 k).

Definition ra_haltTMbool (k : nat) : HaltTM_package 1 :=
  haltTM1_to_bool (ra_haltTM1 k).

Lemma ra_haltTM2_iff_haltTM1 : forall k,
  HaltTM 2 (ra_haltTM2 k) <-> HaltTM 1 (ra_haltTM1 k).
Proof. intro k. apply haltTM2_to_haltTM1_correct. Qed.

Lemma ra_haltTM1_iff_haltTMbool : forall k,
  HaltTM 1 (ra_haltTM1 k) <-> HaltTM 1 (ra_haltTMbool k).
Proof. intro k. apply haltTM1_to_bool_correct. Qed.

(* ---------------------------------------------------------------------
   5. 取固定二进制机器与输入带
   --------------------------------------------------------------------- *)

Definition ra_sigma2 : finType :=
  MMA_HALTING_n_to_HaltTM_n.Argument.Σ.

Definition ra_sigma1 : finType :=
  mTM_to_TM.sig' ra_sigma2.

Definition ra_bool_tm_fixed :
  Undecidability.TM.TM.TM (finType_CS bool) 1 :=
  @Arbitrary_to_Binary.M' ra_sigma1
    (@mTM_to_TM.M' 2 ra_sigma2
       (@MMA_HALTING_n_to_HaltTM_n.Argument.P 2 ra_mma2_prog)).

Definition ra_bool_input (k : nat)
    : Vector.t (Undecidability.TM.TM.tape (finType_CS bool)) 1 :=
  @Arbitrary_to_Binary.ts' ra_sigma1
    (@mTM_to_TM.ts' 2 ra_sigma2
       (@MMA_HALTING_n_to_HaltTM_n.Argument.encode_counters 2
          (ra_mma2_input k))).

Lemma ra_bool_halting_iff_fixed : forall k,
  HaltTM 1 (ra_haltTMbool k) <->
  HaltsTM ra_bool_tm_fixed (ra_bool_input k).
Proof.
  intro k.
  unfold HaltTM, HaltsTM, ra_haltTMbool, ra_haltTM1, haltTM1_to_bool,
    ra_haltTM2, haltTM2_to_haltTM1, mma2_to_haltTM2, ra_mma2_input,
    ra_bool_tm_fixed, ra_bool_input.
  simpl. reflexivity.
Qed.

(* ---------------------------------------------------------------------
   6. 二进制 TM -> SBTM -> 本项目 tm
   --------------------------------------------------------------------- *)

Definition ra_sbtm_data := SBTM_simulation ra_bool_tm_fixed.

Definition ra_sbtm : SBTMExternal.SBTM := projT1 ra_sbtm_data.

Definition ra_start : Fin.t (SBTMExternal.num_states ra_sbtm) :=
  proj1_sig (projT2 ra_sbtm_data).

Definition universal_tm_ra : tm :=
  compile_sbtm ra_sbtm ra_start.

Definition ra_input (k : nat) : snapshot :=
  snapshot_of_sbtm ra_start
    (encode_tape (Vector.hd (ra_bool_input k))).

Lemma ra_haltTMbool_iff_sbtm : forall k,
  HaltTM 1 (ra_haltTMbool k) <->
  sbtm_halts ra_sbtm
    (ra_start, encode_tape (Vector.hd (ra_bool_input k))).
Proof.
  intro k.
  rewrite (ra_bool_halting_iff_fixed k).
  unfold ra_sbtm, ra_start, ra_sbtm_data.
  split.
  - intros [q [t' Heval]].
    destruct (proj1 (proj2_sig (projT2 ra_sbtm_data))
      q (ra_bool_input k) t'
      (encode_tape (Vector.hd (ra_bool_input k)))
      Heval (SBTM_facts.almost_eq_tape_refl _)) as
      [kk [q' [t'' [Hsome [Hnone _]]]]].
    exists (S kk). exact Hnone.
  - intros [kk Hnone].
    exact (proj2 (proj2_sig (projT2 ra_sbtm_data))
      (ra_bool_input k) (ex_intro _ kk Hnone)).
Qed.

(* ---------------------------------------------------------------------
   7. 主定理
   --------------------------------------------------------------------- *)

Theorem ra_univ_halt_iff_universal_tm : forall k,
  RA_UNIV_HALT k <-> tm_halts universal_tm_ra (ra_input k).
Proof.
  intros k.
  apply (iff_trans (ra_univ_halt_iff_mm k)).
  apply (iff_trans (ra_mm_iff_mma2_halting k)).
  apply (iff_trans (ra_mma2_iff_haltTM2 k)).
  apply (iff_trans (ra_haltTM2_iff_haltTM1 k)).
  apply (iff_trans (ra_haltTM1_iff_haltTMbool k)).
  apply (iff_trans (ra_haltTMbool_iff_sbtm k)).
  apply (sbtm_halts_iff_tm_halts ra_sbtm
    (ra_start, encode_tape (Vector.hd (ra_bool_input k)))
    (ra_input k)).
  apply sbtm_rel_snapshot.
Qed.


(* ---------------------------------------------------------------------
   8. 图程序层面的固定通用机（相对 RA_UNIV_HALT）
   --------------------------------------------------------------------- *)

Definition universal_graph_program_ra : graph_program :=
  graph_program_of_tm universal_tm_ra.

Lemma ra_input_valid : forall k, valid_tm_config (ra_input k).
Proof.
  intro k. unfold ra_input, snapshot_of_sbtm, valid_tm_config. simpl.
  reflexivity.
Qed.

Theorem ra_univ_halt_iff_universal_graph_snapshot : forall k,
  RA_UNIV_HALT k <->
  graph_halts_snapshot universal_graph_program_ra (ra_input k).
Proof.
  intro k. unfold universal_graph_program_ra.
  transitivity (tm_halts universal_tm_ra (ra_input k)).
  - apply ra_univ_halt_iff_universal_tm.
  - symmetry.
    apply graph_halts_snapshot_iff_tm_halts.
    apply ra_input_valid.
Qed.


(* ---------------------------------------------------------------------
   9. 对任意外部 HaltTM 1 输入的通用性

   通过 HaltTM 1 -> H10C_SAT -> RA_UNIV_HALT 的库归约链，
   universal_tm_ra 对任意外部单带 TM 输入都通用。
   --------------------------------------------------------------------- *)

Definition h10c_reduce : HaltTM_package 1 ->
    list Undecidability.DiophantineConstraints.H10C.h10c :=
  proj1_sig (constructive_indefinite_description
    (fun f : HaltTM_package 1 ->
              list Undecidability.DiophantineConstraints.H10C.h10c =>
       forall x, Undecidability.TM.TM.HaltTM 1 x <->
                 Undecidability.DiophantineConstraints.H10C.H10C_SAT (f x))
    HaltTM_1_to_H10C_SAT).

Lemma h10c_reduce_correct : forall x,
  Undecidability.TM.TM.HaltTM 1 x <->
  Undecidability.DiophantineConstraints.H10C.H10C_SAT (h10c_reduce x).
Proof.
  intro x. unfold h10c_reduce.
  exact (proj2_sig
    (constructive_indefinite_description
      (fun f : HaltTM_package 1 ->
                list Undecidability.DiophantineConstraints.H10C.h10c =>
         forall x, Undecidability.TM.TM.HaltTM 1 x <->
                   Undecidability.DiophantineConstraints.H10C.H10C_SAT (f x))
      HaltTM_1_to_H10C_SAT) x).
Qed.

Definition h10c_ra_index
    (lc : list Undecidability.DiophantineConstraints.H10C.h10c) : nat :=
  (proj1_sig (constructive_indefinite_description
    (fun f : list Undecidability.DiophantineConstraints.H10C.h10c -> nat =>
       forall lc, Undecidability.DiophantineConstraints.H10C.H10C_SAT lc <->
                  RA_UNIV_HALT (f lc))
    H10C_SAT_RA_UNIV_HALT)) lc.

Lemma h10c_ra_index_correct : forall lc,
  Undecidability.DiophantineConstraints.H10C.H10C_SAT lc <->
  RA_UNIV_HALT (h10c_ra_index lc).
Proof.
  intro lc. unfold h10c_ra_index.
  exact (proj2_sig
    (constructive_indefinite_description
      (fun f : list Undecidability.DiophantineConstraints.H10C.h10c -> nat =>
         forall lc, Undecidability.DiophantineConstraints.H10C.H10C_SAT lc <->
                    RA_UNIV_HALT (f lc))
      H10C_SAT_RA_UNIV_HALT) lc).
Qed.

Definition ra_h10c_index (x : HaltTM_package 1) : nat :=
  h10c_ra_index (h10c_reduce x).

Theorem universal_tm_ra_halts_iff_HaltTM_1 :
  forall x : HaltTM_package 1,
    Undecidability.TM.TM.HaltTM 1 x <->
    tm_halts universal_tm_ra (ra_input (ra_h10c_index x)).
Proof.
  intro x.
  transitivity (Undecidability.DiophantineConstraints.H10C.H10C_SAT
                  (h10c_reduce x)).
  - apply h10c_reduce_correct.
  - transitivity (RA_UNIV_HALT (h10c_ra_index (h10c_reduce x))).
    + apply h10c_ra_index_correct.
    + apply ra_univ_halt_iff_universal_tm.
Qed.
