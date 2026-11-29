(* =====================================================================
   BSMToMMOutput.v — BSM 到 MM 的输出保持编译

   复用 mm_comp.bsm_mm_simulator：
   BSM 的最终栈向量 v' 被 MM 的最终寄存器 w' 以 bsm_state_equiv 保存。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat Vectors.Fin Vectors.Vector.
From Undecidability.MinskyMachines Require Import MM MM_sss.
From Undecidability.MinskyMachines.MM Require Import mm_comp.
From Undecidability.StackMachines Require Import BSM BSM_sss.
From CoreGraphRice Require Import Base.
Import ListNotations.
Local Open Scope nat_scope.

Definition mm_program_of_bsm {m : nat} (i : nat) (P : list (BSM.bsm_instr m))
    : list (MM.mm_instr (Fin.t (2 + m))) :=
  proj1_sig (@mm_comp.bsm_mm_simulator m i P).

Theorem bsm_to_mm_output : forall {m : nat} (i : nat)
    (P : list (BSM.bsm_instr m))
    (v : Vector.t (list bool) m) (i' : nat) (v' : Vector.t (list bool) m),
  sss.sss_output (BSM_sss.bsm_sss (n:=m)) (i, P) (i, v) (i', v') ->
  exists w',
    sss.sss_output (MM_sss.mm_sss (n:=2 + m))
      (1, mm_program_of_bsm i P)
      (1, mm_comp.bsm_state_enc v)
      (1 + length (mm_program_of_bsm i P), w') /\
    mm_comp.bsm_state_equiv v' w'.
Proof.
  intros m i P v i' v' Hout.
  unfold mm_program_of_bsm.
  pose proof (proj2_sig (@mm_comp.bsm_mm_simulator m i P)) as H.
  pose proof (proj1 (H v (mm_comp.bsm_state_enc v)
                       (mm_comp.bsm_state_enc_spec v)) i' v' Hout)
    as [w' [Hmm Heq]].
  exists w'. split; assumption.
Qed.
