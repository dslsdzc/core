(* Data-level input mapping for ordinary graph halting. Unlike the existential
   reduction, the encoders below name each compilation stage. Some components
   are Type-level certificates supplied by the pinned library; no witness is
   extracted from a Prop existential. This encoder runs outside the fixed
   graph. It is not an in-graph adapter for encode_binary_input. *)
From Stdlib Require Import List Vector Lia ssreflect Relations.Relation_Operators.
From Undecidability Require Import TM.Util.TM_facts TM.Reductions.Arbitrary_to_Binary
  TM.Reductions.HaltTM_1_to_SBTM_HALT StackMachines.BSM StackMachines.Util.BSM_sss
  StackMachines.Reductions.SBTM_HALT_to_HaltBSM
  MinskyMachines.MM MinskyMachines.Util.MM_sss MinskyMachines.MM.mm_comp
  MinskyMachines.MMA MinskyMachines.Util.MMA_facts MinskyMachines.MMA.mma_defs MinskyMachines.Reductions.MM_to_MMA2
  Shared.Libs.DLW.Code.sss Shared.simulation
  L.L L.Util.L_facts L.Util.term_facts L.Reductions.MMA_HALTING_to_HaltLclosed
  LambdaCalculus.Lambda LambdaCalculus.Krivine LambdaCalculus.Util.Krivine_facts
  LambdaCalculus.Util.term_facts LambdaCalculus.Util.wCBN_facts.
From Undecidability Require LambdaCalculus.Reductions.HaltLclosed_to_wCBNclosed
  LambdaCalculus.Reductions.wCBNclosed_to_KrivineMclosed_HALT.
From CoreGraphRice Require Import Base GraphRewrite GraphCompleteness GraphTMCompile
  GraphToH10C FixedGraphHalting LToUTMOutput UniversalPrefixOutput UniversalRA BinaryUniversal.
Import ListNotations.
Module B := Arbitrary_to_Binary.
Module S := HaltTM_1_to_SBTM_HALT.
Module BS := SBTM_HALT_to_HaltBSM.
Module ML := MMA_HALTING_to_HaltLclosed.
Module C := HaltLclosed_to_wCBNclosed.Argument.
Module KSim := wCBNclosed_to_KrivineMclosed_HALT.Argument.
Local Open Scope nat_scope.

Definition single_tape_to_sbtm (p : HaltTM_package 1) :
    { m : SBTM.SBTM & SBTM.SBTMNotations.config m } :=
  match p with
  | existT2 _ _ sigma m ts =>
      let bm := @B.M' sigma m in
      let bt := @B.ts' sigma ts in
      existT _ (S.M' bm)
        (S.encode_space bm (S.space_base bm (Undecidability.TM.TM.start bm)), S.encode_tape (Vector.hd bt))
  end.

Lemma single_tape_to_sbtm_correct : forall p,
  Undecidability.TM.TM.HaltTM 1 p <-> SBTM.SBTM_HALT (single_tape_to_sbtm p).
Proof.
  intros [sigma m ts].
  cbn [Undecidability.TM.TM.HaltTM single_tape_to_sbtm SBTM.SBTM_HALT].
  rewrite B.HaltTM_Σ_to_HaltTM_bool_correct.
  split; [apply S.simulation|].
  intros [fuel Run]. eapply S.inverse_simulation. exact Run.
Qed.

Definition sbtm_to_register_input (p : { m : SBTM.SBTM & SBTM.SBTMNotations.config m }) :
    MMA.MMA_PROBLEM 2 :=
  match p with
  | existT _ m (q, t) =>
      let bsm := BS.P m q 0 in
      let mm := proj1_sig (@mm_comp.bsm_mm_simulator 4 0 bsm) in
      let mma := @mm_mma2 6 mm in
      (projT1 mma,
       proj1_sig (projT2 mma) (mm_comp.bsm_state_enc (BS.encode_tape t)))
  end.

Lemma sbtm_to_register_input_correct : forall p,
  SBTM.SBTM_HALT p <-> MMA.MMA_HALTING (sbtm_to_register_input p).
Proof.
  intros [m [q t]].
  cbn [SBTM.SBTM_HALT sbtm_to_register_input MMA.MMA_HALTING].
  set (bsm := BS.P m q 0).
  set (v := BS.encode_tape t).
  set (w := mm_comp.bsm_state_enc v).
  set (compiled := @mm_comp.bsm_mm_simulator 4 0 bsm).
  set (mm := proj1_sig compiled).
  assert (MMA :
    sss_terminates (@MM_sss.mm_sss 6) (1, mm) (1, w) <->
    MMA.MMA_HALTING (sbtm_to_register_input (existT _ m (q,t)))).
  { exact (proj2_sig (projT2 (@mm_mma2 6 mm)) w). }
  change ((exists fuel, SBTM.steps m fuel (q,t) = None) <-> MMA.MMA_HALTING (sbtm_to_register_input (existT _ m (q,t)))).
  rewrite <- MMA.
  destruct (proj2_sig compiled v w (mm_comp.bsm_state_enc_spec v)) as [Fwd Back].
  split.
  - intros [fuel Run].
    destruct (BS.simulation' m q 0 t fuel Run) as [final Eval].
    assert (Out : sss_output (@BSM_sss.bsm_sss 4) (0,bsm) (0,v)
      (length bsm, final)).
    { split; [exact Eval|]. unfold subcode.out_code, subcode.code_end. simpl. right. lia. }
    destruct (Fwd _ _ Out) as [result [Stop _]].
    exists (1 + length mm, result). exact Stop.
  - intro Run. apply Back in Run. destruct Run as [[address final] Eval].
    exact (BS.inverse_simulation' m q 0 t address final Eval).
Qed.

Definition mma_search_term (p : MMA.MMA_PROBLEM 2) : L.term :=
  let '(program, regs) := p in
  List.fold_left L.app
    [ML.pi program (ML.addr program 1); ML.enc_regs regs; ML.enc_run program]
    (ML.enc_run program).

Lemma mma_search_term_closed : forall p, L.closed (mma_search_term p).
Proof. intros [program regs]. apply ML.closed_apps_enc_run. Qed.

Lemma mma_search_term_correct : forall p,
  MMA.MMA_HALTING p <-> exists result, L.eval (mma_search_term p) result.
Proof.
  intros [program regs]. cbn [MMA.MMA_HALTING mma_search_term fst snd].
  split.
  - intro Run. apply (sss_terminates_iff (@mma_sss_total_ni 2)) in Run.
    edestruct (@terminates_transport _ _
      (sss_step (@mma_sss 2) (1, program)) L_facts.step
      (ML.sync program) (@ML.sss_step_transport _ program)
      (@ML.stuck_sss_step_transport _ program)
      (1, regs) _ eq_refl Run) as [result [Steps Stuck]].
    exists result. eapply Undecidability.L.Util.term_facts.steps_stuck_eval; [apply ML.closed_apps_enc_run| |]; assumption.
  - intros [result Eval]. apply Undecidability.L.Util.term_facts.eval_steps_stuck in Eval.
    apply (sss_terminates_iff (@mma_sss_total_ni 2)).
    eapply (@terminates_reflection _ _
      (sss_step (@mma_sss 2) (1, program)) L_facts.step
      (ML.sync program) L_facts.uniform_confluence
      (@ML.sss_step_transport _ program)
      (sss_step_or_stuck (@mma_sss_total_ni 2) 1 program)
      (1, regs) _ eq_refl Eval).
Qed.

Definition to_krivine (s : L.term) : L.term := C.colon s (L.lam (L.var 0)).

Lemma to_krivine_closed : forall s, L.closed s ->
  forall substitution, Lambda.subst substitution (to_krivine s) = to_krivine s.
Proof. intros s Closed. exact (C.closed_colon Closed). Qed.

Lemma cbv_halt_iff_krivine : forall s, L.closed s ->
  ((exists result, L.eval s result) <-> KrivineM_HALT (to_krivine s)).
Proof.
  intros s Closed.
  assert (CpsClosed : L.closed (to_krivine s)).
  { apply Undecidability.LambdaCalculus.Util.term_facts.closed_I. intro k.
    assert (IdentityClosed : L.closed (L.lam (L.var 0))) by (intros n u; reflexivity).
    rewrite (L_subst_Lambda_subst _ _ _ IdentityClosed).
    exact (@to_krivine_closed s Closed _). }
  split.
  - move=> [t] /[dup] /eval_iff [_ [body ->]] Eval.
    eapply (@KSim.simulation (to_krivine s) (L.lam (C.cbv_cbn body)) [] []);
      [|exact CpsClosed|apply halt_lam].
    eapply rt_trans.
    + exact (C.simulation Eval Closed (L.lam (L.var 0))).
    + apply rt_step. apply wCBN_stepSubst.
  - move=> /KSim.inverse_simulation [t'] /=.
    rewrite (@to_krivine_closed s Closed).
    move=> /C.inverse_simulation /(_ Closed) [result Eval].
    exists result. exact (proj2 (eval_iff _ _) Eval).
Qed.

Definition graph_halt_input (p : graph_program) (x : Input) : Input :=
  utm_input_code (to_krivine (mma_search_term (sbtm_to_register_input
    (single_tape_to_sbtm (tm_to_haltTM (compile_graph_program p) x))))).

Theorem graph_halt_input_correct : forall p x,
  graph_halts_on p x <-> fixed_graph_halt (graph_halt_input p x).
Proof.
  intros p x.
  rewrite graph_halts_on_iff_tm_halts_compile tm_halts_iff_HaltTM_package
    single_tape_to_sbtm_correct sbtm_to_register_input_correct mma_search_term_correct.
  unfold fixed_graph_halt, graph_halt_input.
  rewrite <- krivine_halt_iff_fixed_graph.
  - apply cbv_halt_iff_krivine. apply mma_search_term_closed.
  - apply to_krivine_closed. apply mma_search_term_closed.
Qed.

(* The existing binary query wire format now has an explicit verified host
   adapter. A failed decode is an error; it must not be used as a claim about
   the behavior of the fixed graph on malformed inputs. *)
Definition adapt_binary_halting_query (bits : Input) : option Input :=
  option_map (fun query => graph_halt_input (fst query) (snd query))
    (decode_binary_input bits).

Theorem adapt_binary_halting_query_correct : forall p x,
  adapt_binary_halting_query (encode_binary_input p x) =
    Some (graph_halt_input p x) /\
  (graph_halts_on p x <-> fixed_graph_halt (graph_halt_input p x)).
Proof.
  intros p x. split.
  - unfold adapt_binary_halting_query. now rewrite decode_binary_input_encode.
  - apply graph_halt_input_correct.
Qed.
