(* =====================================================================
   MMToMMAOutput.v — MM 到 2 寄存器 MMA 的输出保持编译

   复用 mm_fractran_n_strong + fractran_mma_sound：
   MM 最终寄存器 w 被编码为 FRACTRAN/MMA2 状态 encode_state (j',0##w)。
   MMA2 的第一个计数器精确保存这个编码；状态 j' 是重编号后的状态，
   输出解码只需要 w。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat Vectors.Fin Vectors.Vector.
From Undecidability.FRACTRAN.FRACTRAN Require Import mm_fractran.
From Undecidability.FRACTRAN Require Import FRACTRAN FRACTRAN_sss.
From Undecidability.MinskyMachines Require Import MM MM_sss MMA.
From Undecidability.Shared.Libs.DLW.Code Require Import subcode.
From Undecidability.MinskyMachines.MMA Require Import fractran_mma.
From CoreGraphRice Require Import Base.
Import ListNotations VectorNotations.
Local Open Scope nat_scope.

Definition mma2_program_of_mm {n : nat} (P : list (MM.mm_instr (Fin.t n)))
    : list (MM.mm_instr (Fin.t 2)) :=
  fractran_mma (proj1_sig (@mm_fractran_n_strong n P)).

Theorem mm_to_mma2_output : forall {n : nat}
    (P : list (MM.mm_instr (Fin.t n))) (v : Vector.t nat n)
    (j : nat) (w : Vector.t nat n),
  sss.sss_output (MM_sss.mm_sss (n:=n)) (1, P) (1, v) (j, w) ->
  exists j' : nat,
    sss.sss_output (MMA.mma_sss (n:=2))
      (1, mma2_program_of_mm P)
      (1, Vector.cons nat (prime_seq.str prime_seq.ps 1 * prime_seq.exp 1 v) 1
            (Vector.cons nat 0 0 (Vector.nil nat)))
      (length (mma2_program_of_mm P) + 1,
       Vector.cons nat (encode_state (j', Vector.cons nat 0 n w)) 1
         (Vector.cons nat 0 0 (Vector.nil nat))).
Proof.
  intros n P v j w Hout.
  destruct (@mm_fractran_n_strong n P) as [l [Hreg Houtf]] eqn:Ed.
  assert (Hl : proj1_sig (@mm_fractran_n_strong n P) = l).
  { rewrite Ed. reflexivity. }
  destruct (proj1 Houtf v w (ex_intro _ j Hout)) as [j' Hfrac].
  apply FRACTRAN_sss.eval_iff in Hfrac.
  destruct Hfrac as [Hcomp Hstop].
  pose proof (@fractran_mma_sound l Hreg
                (prime_seq.str prime_seq.ps 1 * prime_seq.exp 1 v)
                (encode_state (j', Vector.cons nat 0 n w))
                Hcomp Hstop) as Hrun.
  exists j'.
  unfold mma2_program_of_mm. rewrite Hl.
  split.
  - exact Hrun.
  - unfold subcode.out_code, subcode.code_end. right.
    rewrite Nat.add_comm. apply Nat.le_refl.
Qed.
