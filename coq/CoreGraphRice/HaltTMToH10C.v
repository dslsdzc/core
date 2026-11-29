(* =====================================================================
   HaltTMToH10C.v — 外部 HaltTM 1 到 H10C_SAT 的归约链

   组合库中已有的无公理归约：
     HaltTM 1 ⪯ Halt_FRACTRAN
     Halt_FRACTRAN ⪯ DIO_LOGIC_SAT
     DIO_LOGIC_SAT ⪯ DIO_ELEM_SAT
     DIO_ELEM_SAT ⪯ H10C_SAT

   得到固定的外部链，供 UniversalRA 的图/TM 编码使用。
   ===================================================================== *)

From Undecidability.TM Require Import TM.
From Undecidability.FRACTRAN.Reductions Require Import
  HaltTM_1_to_FRACTRAN_HALTING.
From Undecidability.H10 Require Import FRACTRAN_DIO.
From Undecidability.DiophantineConstraints Require Import H10C.
From Undecidability.DiophantineConstraints.Reductions Require Import
  FRACTRAN_to_H10C_SAT.
From Undecidability.Synthetic Require Import ReducibilityFacts Definitions.

Definition H10C_SAT := Undecidability.DiophantineConstraints.H10C.H10C_SAT.

Theorem HaltTM_1_to_H10C_SAT : TM.HaltTM 1 ⪯ H10C_SAT.
Proof.
  eapply reduces_transitive.
  - apply HaltTM_to_FRACTRAN_HALTING.
  - eapply reduces_transitive.
    + apply FRACTRAN_HALTING_DIO_LOGIC_SAT.
    + eapply reduces_transitive.
      * apply DIO_LOGIC_ELEM_SAT.
      * apply DIO_ELEM_H10C_SAT.
Qed.
