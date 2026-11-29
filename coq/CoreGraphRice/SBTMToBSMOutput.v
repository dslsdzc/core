(* =====================================================================
   SBTMToBSMOutput.v — SBTM 到 BSM 的输出保持编译

   复用 SBTM_HALT_to_HaltBSM.simulation_output''：
   SBTM 的最终磁带 t' 被 BSM 精确写成 encode_tape t'。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat Vectors.Fin Vectors.Vector.
From Undecidability.StackMachines Require Import BSM BSM_sss.
From Undecidability.StackMachines.Reductions Require Import SBTM_HALT_to_HaltBSM.
From CoreGraphRice Require Import Base SBTMExternal.
Import ListNotations.
Local Open Scope nat_scope.

Definition bsm_program_of_sbtm (M : SBTMExternal.SBTM)
    (q0 : Fin.t (SBTMExternal.num_states M)) (shift : nat)
    : list (BSM.bsm_instr 4) :=
  SBTM_HALT_to_HaltBSM.P M q0 shift.

Theorem sbtm_to_bsm_output : forall (M : SBTMExternal.SBTM)
    (q0 : Fin.t (SBTMExternal.num_states M)) (shift : nat)
    (q q' : Fin.t (SBTMExternal.num_states M))
    (t t' : list bool * bool * list bool) (k : nat),
  SBTMExternal.steps M k (q, t) = Some (q', t') ->
  SBTMExternal.steps M (S k) (q, t) = None ->
  sss.sss_compute (BSM_sss.bsm_sss (n:=4))
    (shift, bsm_program_of_sbtm M q0 shift)
    (SBTM_HALT_to_HaltBSM.encode_config M shift (q, t))
    (shift + length (bsm_program_of_sbtm M q0 shift),
     SBTM_HALT_to_HaltBSM.encode_tape t').
Proof.
  intros M q0 shift q q' t t' k Hsome Hnone.
  unfold bsm_program_of_sbtm.
  eapply SBTM_HALT_to_HaltBSM.simulation_output''; eassumption.
Qed.
