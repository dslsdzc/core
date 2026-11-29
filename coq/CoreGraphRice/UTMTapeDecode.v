(* =====================================================================
   UTMTapeDecode.v — 从 UTM 的 L 输出解回 SBTM 末带

   组合：
     decode_utm_regs : UTM 输出 -> MMA2 寄存器列表
     decode_mma2_state : encode_state (j', 0##bsm_state_enc (encode_tape t'))
                         -> t'
   ===================================================================== *)

From Stdlib Require Import List PeanoNat Lia Bool.
Import ListNotations.
From Undecidability.L Require Import L Util.term_facts.
From Undecidability.L.Reductions Require Import MMA_HALTING_to_HaltLclosed.
From Undecidability.StackMachines.Reductions Require Import
  SBTM_HALT_to_HaltBSM.
From Undecidability.MinskyMachines Require Import MM MM_sss.
From Undecidability.MinskyMachines.MM Require Import mm_comp mm_utils.
From Undecidability.FRACTRAN.FRACTRAN Require Import mm_fractran.
From Undecidability.Shared.Libs.DLW.Vec Require Import pos vec.
Import vec_notations.
From CoreGraphRice Require Import Base CPSDecode RegsDecode TapeDecode
  MMAToLLOutput.
Import L (term, var, app, lam, nat_enc).
Local Open Scope nat_scope.

Definition mma2_regs_of_bsm (j' : nat) (t : sbtm_tape)
    : Vector.t nat 2 :=
  Vector.cons nat
    (mm_fractran.encode_state
      (j', Vector.cons nat 0 6
        (bsm_state_enc (m:=4) (SBTM_HALT_to_HaltBSM.encode_tape t))))
    1 (Vector.cons nat 0 0 (Vector.nil nat)).

Definition mma2_body_of_bsm (j' : nat) (t : sbtm_tape) : term :=
  apps (var 0)
    (Vector.to_list (Vector.map nat_enc (mma2_regs_of_bsm j' t))).

Definition decode_utm_tape (fuel : nat) (u : term)
    : option sbtm_tape :=
  match decode_utm_regs fuel u with
  | Some (state :: 0 :: nil) => decode_mma2_state state
  | _ => None
  end.

Theorem decode_utm_tape_cbv_cbn : forall (j' : nat) (t : sbtm_tape),
  decode_utm_tape
    (S (term_size (mma2_body_of_bsm j' t)))
    (lam (HC.cbv_cbn (mma2_body_of_bsm j' t))) = Some t.
Proof.
  intros j' t. unfold decode_utm_tape, mma2_body_of_bsm.
  rewrite decode_utm_regs_cbv_cbn.
  simpl. apply decode_mma2_state_encode.
Qed.
