(* =====================================================================
   MMAToLLOutput.v — MMA 到 L 正规形的输出保持

   复用 MMA_HALTING_to_HaltLclosed 的同步不变量：
   终止的 MMA 配置 (j,w) 在 L 中归约到 enc_regs w。
   ===================================================================== *)

From Stdlib Require Import List PeanoNat Lia Relations Transitive_Closure Vectors.Vector Vectors.Fin.
Import ListNotations.
From Undecidability.MinskyMachines Require Import MM MMA Util.MMA_facts mma_defs.
From Undecidability.L Require Import L Util.term_facts.
From Undecidability.L Require Util.L_facts Prelim.ARS.
Import L_facts (step).
From Undecidability.Shared Require Import Libs.DLW.Code.sss simulation.
From Undecidability.L.Reductions Require Import MMA_HALTING_to_HaltLclosed.
From CoreGraphRice Require Import Base.
Local Open Scope nat_scope.

Lemma sss_steps_clos_refl_trans :
  forall (instr : Set) (data : Type)
    (one_step : instr -> (nat * data) -> (nat * data) -> Prop)
    (P : nat * list instr) n (st st' : nat * data),
  sss.sss_steps one_step P n st st' ->
  clos_refl_trans _ (sss.sss_step one_step P) st st'.
Proof.
  intros instr data one_step P n st st' H.
  induction H using sss.sss_steps_ind.
  - apply rt_refl.
  - eapply rt_trans; [apply rt_step; eassumption|assumption].
Qed.

Definition apps (M : L.term) (Ns : list L.term) : L.term :=
  List.fold_left L.app Ns M.

Theorem mma_to_L_output : forall (num_regs : nat)
    (P : list (MM.mm_instr (Fin.t (S num_regs))))
    (v : Vector.t nat (S num_regs)) (j : nat)
    (w : Vector.t nat (S num_regs)),
  sss.sss_output (MMA.mma_sss (n:=S num_regs)) (1, P) (1, v) (j, w) ->
  clos_refl_trans L.term L_facts.step
    (apps (MMA_HALTING_to_HaltLclosed.enc_run P)
      [pi P (MMA_HALTING_to_HaltLclosed.addr P 1);
       MMA_HALTING_to_HaltLclosed.enc_regs v;
       MMA_HALTING_to_HaltLclosed.enc_run P])
    (MMA_HALTING_to_HaltLclosed.enc_regs w).
Proof.
  intros num_regs P v j w [Hcomp Houtcode].
  destruct Hcomp as [k Hsteps].
  assert (Hrt : clos_refl_trans _
      (sss.sss_step (MMA.mma_sss (n:=S num_regs)) (1, P))
      (1, v) (j, w)).
  { apply (@sss_steps_clos_refl_trans
      (MM.mm_instr (Fin.t (S num_regs)))
      (Vector.t nat (S num_regs))
      (MMA.mma_sss (n:=S num_regs)) (1, P) k (1, v) (j, w)).
    exact Hsteps. }
  pose proof (@simulation.clos_refl_trans_transport
    (nat * Vector.t nat (S num_regs)) L.term
    (sss.sss_step (MMA.mma_sss (n:=S num_regs)) (1, P))
    L_facts.step
    (MMA_HALTING_to_HaltLclosed.sync P)
    (@MMA_HALTING_to_HaltLclosed.sss_step_transport num_regs P)
    (1, v)
    (apps (MMA_HALTING_to_HaltLclosed.enc_run P)
      [pi P (MMA_HALTING_to_HaltLclosed.addr P 1);
       MMA_HALTING_to_HaltLclosed.enc_regs v;
       MMA_HALTING_to_HaltLclosed.enc_run P])
    (j, w)
    eq_refl Hrt) as [t' [Hsync HrtL]].
  unfold MMA_HALTING_to_HaltLclosed.sync in Hsync.
  subst t'.
  assert (Hout' : j < 1 \/ S (length P) <= j).
  { unfold subcode.out_code, subcode.code_end in Houtcode.
    exact Houtcode. }
  pose proof (@MMA_HALTING_to_HaltLclosed.enc_run_spec_out_code
                num_regs P (j, w) Hout') as Hfinal.
  eapply rt_trans; [exact HrtL|exact Hfinal].
Qed.
