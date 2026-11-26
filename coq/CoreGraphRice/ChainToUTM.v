(* =====================================================================
   ChainToUTM.v — 把 SBTM -> BSM -> MM -> MMA2 -> L -> UTM 组合成
   一条保持编码输出的链。

   这里保持各段的“编码输出”语义：
     SBTM 末带 t'
       -> BSM 末栈 encode_tape t'
       -> MM 末寄存器 w'（bsm_state_equiv）
       -> MMA2 末寄存器 [| mm_fractran.encode_state (j', 0##w'); 0 |]
       -> L 正规形 enc_regs 该向量
       -> UTM 末带 utm_final_spec 该向量
   ===================================================================== *)

From Stdlib Require Import List PeanoNat Lia Relations Transitive_Closure
  Vectors.Vector Vectors.Fin ssreflect ssrbool ssrfun.
Import ListNotations.
From Undecidability.L Require Import L Util.term_facts.
From Undecidability.L.Util Require Import L_facts.
From Undecidability.LambdaCalculus Require Import Lambda Krivine.
From Undecidability.L.Reductions Require Import MMA_HALTING_to_HaltLclosed.
From Undecidability.FRACTRAN.FRACTRAN Require Import mm_fractran.
From Undecidability.MinskyMachines Require Import MM MM_sss MMA Util.MMA_facts mma_defs.
From Undecidability.MinskyMachines.Reductions Require Import KrivineMclosed_HALT_to_MMA_HALTING.
From Undecidability.TM Require Import TM TM_facts UTM.
From Undecidability.TM.Reductions Require Import MMA_HALTING_n_to_HaltTM_n
  mTM_to_TM Arbitrary_to_Binary KrivineMclosed_HALT_to_HaltUTM.
From Undecidability.Shared Require Import Libs.DLW.Code.sss.
From Undecidability.Shared.Libs.PSL.Vectors Require Import Vectors.
Import VectorNotations2.
Local Open Scope vector.
From CoreGraphRice Require Import Base SBTMExternal KrivineMMAExact MMAToLLOutput
  LToUTMOutput CPSDecode RegsDecode TapeDecode UTMTapeDecode MMToMMAOutput BSMToMMOutput SBTMToBSMOutput MMADecode.
From Undecidability.StackMachines.Reductions Require Import SBTM_HALT_to_HaltBSM.
Local Open Scope nat_scope.

Import L (term, var, app, lam).
Import Lambda (subst, wCBN_step).
Module KM_MMA := KrivineMclosed_HALT_to_MMA_HALTING.Argument.
Module MMA_TM := MMA_HALTING_n_to_HaltTM_n.Argument.
Module HC := HaltLclosed_to_wCBNclosed.Argument.

Definition mma2_utm_input (P : list (MM.mm_instr (Fin.t 2)))
    (v : Vector.t nat 2) : tape bool :=
  utm_input (HC.colon
    (apps (MMA_HALTING_to_HaltLclosed.enc_run P)
      [MMA_HALTING_to_HaltLclosed.pi P (MMA_HALTING_to_HaltLclosed.addr P 1);
       MMA_HALTING_to_HaltLclosed.enc_regs v;
       MMA_HALTING_to_HaltLclosed.enc_run P])
    (lam (var 0))).

(* ---------------------------------------------------------------------
   MM -> UTM
   --------------------------------------------------------------------- *)

Theorem MM_to_UTM_output : forall {n : nat}
    (P : list (MM.mm_instr (Fin.t n))) (v : Vector.t nat n)
    (j : nat) (w : Vector.t nat n),
  sss.sss_output (MM_sss.mm_sss (n:=n)) (1, P) (1, v) (j, w) ->
  exists (j' : nat) (p : state UTM) (t_final : tape bool)
         (ctx' : list eterm) (t' body : term),
    (@MMA_HALTING_to_HaltLclosed.enc_regs 1
       [| mm_fractran.encode_state (j', Vector.cons nat 0 n w); 0 |]) = lam body /\
    TM.eval UTM (start UTM)
      [| utm_input (HC.colon
           (apps (MMA_HALTING_to_HaltLclosed.enc_run (mma2_program_of_mm P))
             [MMA_HALTING_to_HaltLclosed.pi (mma2_program_of_mm P)
                (MMA_HALTING_to_HaltLclosed.addr (mma2_program_of_mm P) 1);
              MMA_HALTING_to_HaltLclosed.enc_regs
                [| prime_seq.str prime_seq.ps 1 * prime_seq.exp 1 v; 0 |];
              MMA_HALTING_to_HaltLclosed.enc_run (mma2_program_of_mm P)])
           (lam (var 0))) |] p [| t_final |] /\
    Krivine_facts.flatten (closure ctx' (lam t')) = lam (HC.cbv_cbn body) /\
    utm_final_spec t_final
      [|0; 0; 0; KM_MMA.enc_cs ctx'; KM_MMA.enc_term t'|].
Proof.
  intros n P v j w Hout.
  destruct (@mm_to_mma2_output n P v j w Hout) as [j' Hmma].
  set (P2 := mma2_program_of_mm P) in *.
  set (v2 := [| prime_seq.str prime_seq.ps 1 * prime_seq.exp 1 v; 0 |]) in *.
  set (w2 := [| mm_fractran.encode_state (j', Vector.cons nat 0 n w); 0 |]) in *.
  destruct (@MMA_to_UTM_output 1 P2 v2 (length P2 + 1) w2 Hmma)
    as [p [t_final [ctx' [t' [body [Hbody [Heval [Hflat Hspec]]]]]]]].
  exists j', p, t_final, ctx', t', body.
  split; [exact Hbody|].
  split; [exact Heval|].
  split; [exact Hflat|].
  exact Hspec.
Qed.

(* ---------------------------------------------------------------------
   BSM -> UTM
   --------------------------------------------------------------------- *)

Theorem BSM_to_UTM_output : forall {m : nat} (i : nat)
    (P : list (BSM.bsm_instr m)) (v : Vector.t (list bool) m)
    (i' : nat) (v' : Vector.t (list bool) m),
  sss.sss_output (BSM_sss.bsm_sss (n:=m)) (i, P) (i, v) (i', v') ->
  exists (w' : Vector.t nat (2 + m)) (j' : nat)
         (p : state UTM) (t_final : tape bool)
         (ctx' : list eterm) (t' body : term),
    mm_comp.bsm_state_equiv v' w' /\
    (@MMA_HALTING_to_HaltLclosed.enc_regs 1
       [| mm_fractran.encode_state (j', Vector.cons nat 0 (2 + m) w'); 0 |]) = lam body /\
    TM.eval UTM (start UTM)
      [| mma2_utm_input (mma2_program_of_mm (mm_program_of_bsm i P))
           [| prime_seq.str prime_seq.ps 1 * prime_seq.exp 1
                (mm_comp.bsm_state_enc v); 0 |] |] p [| t_final |] /\
    Krivine_facts.flatten (closure ctx' (lam t')) = lam (HC.cbv_cbn body) /\
    utm_final_spec t_final
      [|0; 0; 0; KM_MMA.enc_cs ctx'; KM_MMA.enc_term t'|].
Proof.
  intros m i P v i' v' Hout.
  destruct (@bsm_to_mm_output m i P v i' v' Hout) as [w' [Hmm Heq]].
  destruct (@MM_to_UTM_output (2 + m) (mm_program_of_bsm i P)
    (mm_comp.bsm_state_enc v) (1 + length (mm_program_of_bsm i P)) w' Hmm)
    as [j' [p [t_final [ctx' [t' [body [Hbody [Heval [Hflat Hspec]]]]]]]]].
  exists w', j', p, t_final, ctx', t', body.
  split; [exact Heq|].
  split; [exact Hbody|].
  split; [exact Heval|].
  split; [exact Hflat|].
  exact Hspec.
Qed.

(* ---------------------------------------------------------------------
   SBTM -> UTM
   --------------------------------------------------------------------- *)

Lemma bsm_entry (M : SBTMExternal.SBTM)
  (q0 : Fin.t (SBTMExternal.num_states M)) (shift : nat)
  (tp : list bool * bool * list bool) :
  sss.sss_compute (BSM_sss.bsm_sss (n:=4))
    (shift, SBTM_HALT_to_HaltBSM.P M q0 shift)
    (shift, SBTM_HALT_to_HaltBSM.encode_tape tp)
    (SBTM_HALT_to_HaltBSM.encode_state M shift q0,
     SBTM_HALT_to_HaltBSM.encode_tape tp).
Proof.
  exists 1.
  eapply sss.in_sss_steps_S with
    (st2 := (SBTM_HALT_to_HaltBSM.encode_state M shift q0,
             SBTM_HALT_to_HaltBSM.encode_tape tp)).
  - unfold sss.sss_step.
    exists shift, [], (BSM.bsm_pop (Fin.FS (Fin.FS (Fin.FS Fin.F1)))
      (SBTM_HALT_to_HaltBSM.encode_state M shift q0)
      (SBTM_HALT_to_HaltBSM.encode_state M shift q0)),
      (List.flat_map (SBTM_HALT_to_HaltBSM.PROG M shift)
         (SBTM_HALT_to_HaltBSM.all_fins (SBTMExternal.num_states M)) ++
       SBTM_HALT_to_HaltBSM.POST M shift),
      (SBTM_HALT_to_HaltBSM.encode_tape tp).
    split; [reflexivity|]. split.
    + simpl. rewrite Nat.add_0_r. reflexivity.
    + change (BSM_sss.bsm_sss (n:=4)
      (BSM.bsm_pop (Fin.FS (Fin.FS (Fin.FS Fin.F1)))
        (SBTM_HALT_to_HaltBSM.encode_state M shift q0)
        (SBTM_HALT_to_HaltBSM.encode_state M shift q0))
      (shift, SBTM_HALT_to_HaltBSM.encode_tape tp)
      (SBTM_HALT_to_HaltBSM.encode_state M shift q0,
       SBTM_HALT_to_HaltBSM.encode_tape tp)).
      apply BSM_sss.in_bsm_sss_pop_E.
      destruct tp as [[ls a] rs]. simpl. reflexivity.
  - apply sss.in_sss_steps_0.
Qed.

Theorem SBTM_to_UTM_output : forall (M : SBTMExternal.SBTM)
    (q0 : Fin.t (SBTMExternal.num_states M)) (shift : nat)
    (q' : Fin.t (SBTMExternal.num_states M))
    (t t' : list bool * bool * list bool) (k : nat),
  SBTMExternal.steps M k (q0, t) = Some (q', t') ->
  SBTMExternal.steps M (S k) (q0, t) = None ->
  exists (w' : Vector.t nat (2 + 4)) (j' : nat)
         (p : state UTM) (t_final : tape bool)
         (ctx' : list eterm) (t'0 body : term),
    mm_comp.bsm_state_equiv
      (SBTM_HALT_to_HaltBSM.encode_tape t') w' /\
    (@MMA_HALTING_to_HaltLclosed.enc_regs 1
       [| mm_fractran.encode_state (j', Vector.cons nat 0 (2 + 4) w'); 0 |]) = lam body /\
    TM.eval UTM (start UTM)
      [| mma2_utm_input
           (mma2_program_of_mm
              (mm_program_of_bsm shift
                 (bsm_program_of_sbtm M q0 shift)))
           [| prime_seq.str prime_seq.ps 1 * prime_seq.exp 1
                (mm_comp.bsm_state_enc
                   (SBTM_HALT_to_HaltBSM.encode_tape t)); 0 |] |]
      p [| t_final |] /\
    Krivine_facts.flatten (closure ctx' (lam t'0)) = lam (HC.cbv_cbn body) /\
    utm_final_spec t_final
      [|0; 0; 0; KM_MMA.enc_cs ctx'; KM_MMA.enc_term t'0|].
Proof.
  intros M q0 shift q' t t' k Hsome Hnone.
  set (P := bsm_program_of_sbtm M q0 shift).
  assert (Hrun : sss.sss_compute (BSM_sss.bsm_sss (n:=4))
    (shift, P) (shift, SBTM_HALT_to_HaltBSM.encode_tape t)
    (shift + length P, SBTM_HALT_to_HaltBSM.encode_tape t')).
  { eapply sss.sss_compute_trans.
    - apply bsm_entry.
    - unfold P. exact (sbtm_to_bsm_output M q0 shift q0 q' t t' k Hsome Hnone). }
  assert (Hbsm : sss.sss_output (BSM_sss.bsm_sss (n:=4))
    (shift, P) (shift, SBTM_HALT_to_HaltBSM.encode_tape t)
    (shift + length P, SBTM_HALT_to_HaltBSM.encode_tape t')).
  { split; [exact Hrun|].
    unfold subcode.out_code, subcode.code_end. right. apply Nat.le_refl. }
  destruct (@BSM_to_UTM_output 4 shift P
    (SBTM_HALT_to_HaltBSM.encode_tape t)
    (shift + length P) (SBTM_HALT_to_HaltBSM.encode_tape t') Hbsm)
    as [w' [j' [p [t_final [ctx' [t'0 [body [Heq [Hbody [Heval [Hflat Hspec]]]]]]]]]]].
  exists w', j', p, t_final, ctx', t'0, body.
  split; [exact Heq|].
  split; [exact Hbody|].
  split; [exact Heval|].
  split; [exact Hflat|].
  exact Hspec.
Qed.

(* ---------------------------------------------------------------------
   UTM 末带的字面计数器解码
   --------------------------------------------------------------------- *)

Corollary utm_final_spec_decodes : forall (t_final : tape bool)
    (w : Vector.t nat 5),
  utm_final_spec t_final w ->
  exists ts5, Vector.Forall2 MMA_TM.encodes_counter w ts5 /\
    t_final = Vector.hd (Arbitrary_to_Binary.ts' (mTM_to_TM.ts' ts5)) /\
    decode_counters ts5 = w.
Proof.
  intros t_final w [ts5 [Henc Ht]].
  exists ts5. split; [exact Henc|]. split; [exact Ht|].
  apply decode_counters_spec. exact Henc.
Qed.
(* ---------------------------------------------------------------------
   SBTM -> UTM：末带计数器与 CPS 输出同时解码
   --------------------------------------------------------------------- *)

Corollary SBTM_to_UTM_output_decodes : forall (M : SBTMExternal.SBTM)
    (q0 : Fin.t (SBTMExternal.num_states M)) (shift : nat)
    (q' : Fin.t (SBTMExternal.num_states M))
    (t t' : list bool * bool * list bool) (k : nat),
  SBTMExternal.steps M k (q0, t) = Some (q', t') ->
  SBTMExternal.steps M (S k) (q0, t) = None ->
  exists (w' : Vector.t nat (2 + 4)) (j' : nat)
         (p : state UTM) (t_final : tape bool)
         (ctx' : list eterm) (t'0 body : term)
         (ts5 : Vector.t (tape bool) 5),
    mm_comp.bsm_state_equiv
      (SBTM_HALT_to_HaltBSM.encode_tape t') w' /\
    (@MMA_HALTING_to_HaltLclosed.enc_regs 1
       [| mm_fractran.encode_state (j', Vector.cons nat 0 (2 + 4) w'); 0 |]) = lam body /\
    TM.eval UTM (start UTM)
      [| mma2_utm_input
           (mma2_program_of_mm
              (mm_program_of_bsm shift
                 (bsm_program_of_sbtm M q0 shift)))
           [| prime_seq.str prime_seq.ps 1 * prime_seq.exp 1
                (mm_comp.bsm_state_enc
                   (SBTM_HALT_to_HaltBSM.encode_tape t)); 0 |] |]
      p [| t_final |] /\
    decode_utm_output (S (term_size body))
      (Krivine_facts.flatten (closure ctx' (lam t'0))) = Some body /\
    decode_utm_regs (S (term_size body))
      (Krivine_facts.flatten (closure ctx' (lam t'0))) =
      Some [mm_fractran.encode_state (j', Vector.cons nat 0 (2 + 4) w'); 0] /\
    Vector.Forall2 MMA_TM.encodes_counter
      [|0; 0; 0; KM_MMA.enc_cs ctx'; KM_MMA.enc_term t'0|] ts5 /\
    t_final = Vector.hd (Arbitrary_to_Binary.ts' (mTM_to_TM.ts' ts5)) /\
    decode_counters ts5
      = [|0; 0; 0; KM_MMA.enc_cs ctx'; KM_MMA.enc_term t'0|].
Proof.
  intros M q0 shift q' t t' k Hsome Hnone.
  destruct (@SBTM_to_UTM_output M q0 shift q' t t' k Hsome Hnone)
    as [w' [j' [p [t_final [ctx' [t'0 [body
        [Heq [Hbody [Heval [Hflat Hspec]]]]]]]]]]].
  destruct (@utm_final_spec_decodes t_final
    [|0; 0; 0; KM_MMA.enc_cs ctx'; KM_MMA.enc_term t'0|] Hspec)
    as [ts5 [Henc [Htf Hdec]]].
  assert (Hregs : decode_regs_body body =
    Some [mm_fractran.encode_state (j', Vector.cons nat 0 (2 + 4) w'); 0]).
  { apply (@decode_regs_body_of_enc_regs 1
      [| mm_fractran.encode_state (j', Vector.cons nat 0 (2 + 4) w'); 0 |] body).
    exact Hbody. }
  exists w', j', p, t_final, ctx', t'0, body, ts5.
  split; [exact Heq|].
  split; [exact Hbody|].
  split; [exact Heval|].
  split; [rewrite Hflat; apply decode_utm_output_cbv_cbn|].
  split.
  - unfold decode_utm_regs. rewrite Hflat.
    rewrite decode_utm_output_cbv_cbn. exact Hregs.
  - split; [exact Henc|].
    split; [exact Htf|].
    exact Hdec.
Qed.

Corollary SBTM_to_UTM_output_decodes_tape : forall (M : SBTMExternal.SBTM)
    (q0 : Fin.t (SBTMExternal.num_states M)) (shift : nat)
    (q' : Fin.t (SBTMExternal.num_states M))
    (t t' : list bool * bool * list bool) (k : nat),
  SBTMExternal.steps M k (q0, t) = Some (q', t') ->
  SBTMExternal.steps M (S k) (q0, t) = None ->
  exists (w' : Vector.t nat (2 + 4)) (j' : nat)
         (p : state UTM) (t_final : tape bool)
         (ctx' : list eterm) (t'0 body : term)
         (ts5 : Vector.t (tape bool) 5),
    mm_comp.bsm_state_equiv
      (SBTM_HALT_to_HaltBSM.encode_tape t') w' /\
    (@MMA_HALTING_to_HaltLclosed.enc_regs 1
       [| mm_fractran.encode_state (j', Vector.cons nat 0 (2 + 4) w'); 0 |]) = lam body /\
    TM.eval UTM (start UTM)
      [| mma2_utm_input
           (mma2_program_of_mm
              (mm_program_of_bsm shift
                 (bsm_program_of_sbtm M q0 shift)))
           [| prime_seq.str prime_seq.ps 1 * prime_seq.exp 1
                (mm_comp.bsm_state_enc
                   (SBTM_HALT_to_HaltBSM.encode_tape t)); 0 |] |]
      p [| t_final |] /\
    decode_utm_output (S (term_size body))
      (Krivine_facts.flatten (closure ctx' (lam t'0))) = Some body /\
    decode_utm_regs (S (term_size body))
      (Krivine_facts.flatten (closure ctx' (lam t'0))) =
      Some [mm_fractran.encode_state (j', Vector.cons nat 0 (2 + 4) w'); 0] /\
    decode_utm_tape (S (term_size body))
      (Krivine_facts.flatten (closure ctx' (lam t'0))) = Some t' /\
    Vector.Forall2 MMA_TM.encodes_counter
      [|0; 0; 0; KM_MMA.enc_cs ctx'; KM_MMA.enc_term t'0|] ts5 /\
    t_final = Vector.hd (Arbitrary_to_Binary.ts' (mTM_to_TM.ts' ts5)) /\
    decode_counters ts5
      = [|0; 0; 0; KM_MMA.enc_cs ctx'; KM_MMA.enc_term t'0|].
Proof.
  intros M q0 shift q' t t' k Hsome Hnone.
  destruct (@SBTM_to_UTM_output M q0 shift q' t t' k Hsome Hnone)
    as [w' [j' [p [t_final [ctx' [t'0 [body
        [Heq [Hbody [Heval [Hflat Hspec]]]]]]]]]]].
  destruct (@utm_final_spec_decodes t_final
    [|0; 0; 0; KM_MMA.enc_cs ctx'; KM_MMA.enc_term t'0|] Hspec)
    as [ts5 [Henc [Htf Hdec]]].
  assert (Hregs : decode_regs_body body =
    Some [mm_fractran.encode_state (j', Vector.cons nat 0 (2 + 4) w'); 0]).
  { apply (@decode_regs_body_of_enc_regs 1
      [| mm_fractran.encode_state (j', Vector.cons nat 0 (2 + 4) w'); 0 |] body).
    exact Hbody. }
  assert (Hw' : w' = mm_comp.bsm_state_enc (m:=4)
      (SBTM_HALT_to_HaltBSM.encode_tape t'))
    by (apply (@bsm_state_equiv_eq 4
      (SBTM_HALT_to_HaltBSM.encode_tape t') w'); exact Heq).
  assert (Hbody_eq : body = mma2_body_of_bsm j' t').
  { rewrite Hw' in Hbody.
    rewrite enc_regs_eq in Hbody.
    injection Hbody as Hb.
    unfold mma2_body_of_bsm, mma2_regs_of_bsm.
    symmetry. exact Hb. }
  exists w', j', p, t_final, ctx', t'0, body, ts5.
  split; [exact Heq|].
  split; [exact Hbody|].
  split; [exact Heval|].
  split; [rewrite Hflat; apply decode_utm_output_cbv_cbn|].
  split.
  - unfold decode_utm_regs. rewrite Hflat.
    rewrite decode_utm_output_cbv_cbn. exact Hregs.
  - split.
    + rewrite Hflat. rewrite Hbody_eq. apply decode_utm_tape_cbv_cbn.
    + split; [exact Henc|].
      split; [exact Htf|].
      exact Hdec.
Qed.
