(* =====================================================================
   UniversalPrefixTerm.v — UTM 输入的 term 表示

   TMToUTMDecode.utm_input_for_tm 把内部 tm 和输入编码成 UTM 的 tape。
   这里把同一个构造的内部 term 显式取出来，证明
     utm_input_for_tm m x = utm_input (utm_input_term_for_tm m x)，
   从而可以把 universal_graph_program_prefix_output 的输入
   singleton_tape (utm_input t) 与 binary tm 的 UTM 输入接上。
   ===================================================================== *)

From Stdlib Require Import List PeanoNat.
From Undecidability.L Require Import L.
From Undecidability.TM Require Import TM TM_facts UTM.
From Undecidability.TM.Reductions Require Import HaltTM_1_to_SBTM_HALT.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation
  GraphCompleteness GraphRice ChainToUTM LToUTMOutput
  SBTMToTM SBTMToTMSim TMToSBTM UniversalSBTM SBTMExternal TMToUTMDecode
  SBTMToBSMOutput BSMToMMOutput MMToMMAOutput MMAToLLOutput
  UniversalPrefix UniversalPrefixOutput.
Import ListNotations.
Import L (term, var, app, lam).
Local Open Scope nat_scope.

Definition utm_input_term_for_tm (m : tm) (x : Input) : term :=
  let s := tm_initial m x in
  let Hq := tm_start_lt_bound m in
  let cfg := sbtm_config_of_snapshot m s Hq in
  let P := mma2_program_of_mm
             (mm_program_of_bsm 0
               (bsm_program_of_sbtm (compile_tm_sbtm m) (fst cfg) 0)) in
  HC.colon
    (apps (MMA_HALTING_to_HaltLclosed.enc_run P)
      [MMA_HALTING_to_HaltLclosed.pi P (MMA_HALTING_to_HaltLclosed.addr P 1);
       MMA_HALTING_to_HaltLclosed.enc_regs
         [| prime_seq.str prime_seq.ps 1 * prime_seq.exp 1
              (mm_comp.bsm_state_enc
                 (SBTM_HALT_to_HaltBSM.encode_tape (snd cfg))); 0 |];
       MMA_HALTING_to_HaltLclosed.enc_run P])
    (lam (var 0)).

Lemma utm_input_for_tm_eq : forall (m : tm) (x : Input),
  utm_input_for_tm m x = utm_input (utm_input_term_for_tm m x).
Proof.
  intros m x.
  unfold utm_input_for_tm, utm_input_term_for_tm, mma2_utm_input.
  reflexivity.
Qed.

Theorem universal_graph_program_prefix_of_binary_tm :
  forall (m : tm) (x y : Input),
  binary_tm m ->
  binary_snapshot (tm_initial m x) ->
  tm_computes m x y ->
  exists (k : nat)
         (q' : Fin.t (SBTMExternal.num_states universal_sbtm))
         (t'' : sbtm_tape),
    SBTMExternal.steps universal_sbtm k
      (universal_start, encode_tape (utm_input (utm_input_term_for_tm m x))) =
      Some (q', t'') /\
    SBTMExternal.steps universal_sbtm (S k)
      (universal_start, encode_tape (utm_input (utm_input_term_for_tm m x))) = None /\
    graph_computes universal_graph_program_prefix
      (utm_input_code (utm_input_term_for_tm m x))
      (sbtm_tape_output t'').
Proof.
  intros m x y Hbin Hx Hcomp.
  destruct (binary_tm_to_UTM_output_decodes
              (m := m) (x := x) (y := y) Hbin Hx Hcomp) as
    [p [t_final [ctx' [t'0 [body [Heval _]]]]]].
  rewrite utm_input_for_tm_eq in Heval.
  exact (@universal_graph_program_prefix_output
           (utm_input_term_for_tm m x) (singleton_tape t_final) p Heval).
Qed.
