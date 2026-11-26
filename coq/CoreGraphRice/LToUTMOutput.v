(* =====================================================================
   LToUTMOutput.v — L 到固定二进制 UTM 的输出保持

   给定 L 正规形 s ->* enc_regs w（L.eval），本文件证明：把 Plotkin
   CPS 翻译 colon s (lam 0) 送入上游固定 UTM 后，UTM 的最终磁带精确
   编码 Krivine 末态 (ctx', t')，且 flatten (closure ctx' (lam t'))
   等于 lam (cbv_cbn (enc_regs w))。

   主链：
     L.eval s (enc_regs w)
       -> wCBN_step* (colon s (lam 0)) (lam (cbv_cbn (enc_regs w)))
       -> Krivine 末态 (nil, ctx', lam t')
       -> KM_MMA 末计数器 0##0##0##enc_cs ctx'##enc_term t'
       -> 5 带 TM 末带 Forall2 encodes_counter 这些计数器
       -> 单带 TM 末带 enc_tape [] 这些带
       -> 二进制 UTM 末带 encode_tape' (nth (enc_tape [] 这些带) 0)
   ===================================================================== *)

From Stdlib Require Import List PeanoNat Lia Relations Transitive_Closure
  Vectors.Vector Vectors.Fin ssreflect ssrbool ssrfun.
Import ListNotations.
From Undecidability.L Require Import L Util.term_facts.
From Undecidability.L.Util Require Import L_facts.
From Undecidability.L.Reductions Require Import MMA_HALTING_to_HaltLclosed.
From Undecidability.LambdaCalculus Require Import Lambda Krivine
  Util.Krivine_facts Util.wCBN_facts Util.term_facts.
From Undecidability.LambdaCalculus.Reductions Require Import
  wCBNclosed_to_KrivineMclosed_HALT HaltLclosed_to_wCBNclosed.
From Undecidability.MinskyMachines Require Import MM MMA Util.MMA_facts mma_defs.
From Undecidability.MinskyMachines.Reductions Require Import
  KrivineMclosed_HALT_to_MMA_HALTING.
From Undecidability.TM Require Import TM TM_facts UTM.
From Undecidability.TM.Reductions Require Import MMA_HALTING_n_to_HaltTM_n
  mTM_to_TM Arbitrary_to_Binary KrivineMclosed_HALT_to_HaltUTM.
From Undecidability.TM.Combinators Require Import StateWhile Combinators.
From Undecidability.Shared Require Import Libs.DLW.Code.sss.
From Undecidability.Shared.Libs.PSL.Vectors Require Import Vectors.
Import VectorNotations2.
Local Open Scope vector.
From CoreGraphRice Require Import Base KrivineMMAExact MMAToLLOutput.
Local Open Scope nat_scope.

Import L (term, var, app, lam).
Import Lambda (subst, wCBN_step).
Module KM_MMA := KrivineMclosed_HALT_to_MMA_HALTING.Argument.
Module Cpy_KM := KrivineMMAExact.Argument.
Module MMA_TM := MMA_HALTING_n_to_HaltTM_n.Argument.
Module HC := HaltLclosed_to_wCBNclosed.Argument.

(* ---------------------------------------------------------------------
   1. wCBN 终止项的 lambda 末项唯一
   --------------------------------------------------------------------- *)

Lemma wCBN_lam_stuck : forall body w, ~ wCBN_step (lam body) w.
Proof. intros body w H. inversion H. Qed.

Lemma clos_rt1n_terminal_unique {A : Type} (R : A -> A -> Prop)
    (Hdet : forall x y z, R x y -> R x z -> y = z) :
  forall x y z,
    clos_refl_trans_1n A R x y ->
    clos_refl_trans_1n A R x z ->
    (forall w, ~ R y w) ->
    (forall w, ~ R z w) ->
    y = z.
Proof.
  intros x y z Hxy. revert z.
  induction Hxy as [x | x u y Hxu Huy IH]; intros z Hxz Hy Hz.
  - destruct Hxz as [| v z Hxv Hvz].
    + reflexivity.
    + exfalso. apply (Hy v). exact Hxv.
  - destruct Hxz as [| v z Hxv Hvz].
    + exfalso. apply (Hz u). exact Hxu.
    + assert (u = v) by (eapply Hdet; eassumption). subst v.
      apply IH; assumption.
Qed.

Lemma wCBN_rt_eq_of_lam : forall s body v,
  clos_refl_trans term wCBN_step s (lam body) ->
  clos_refl_trans term wCBN_step s v ->
  (exists b, v = lam b) ->
  v = lam body.
Proof.
  intros s body v H1 H2 [b Hb]. subst v.
  eapply (@clos_rt1n_terminal_unique term wCBN_step wCBN_facts.step_fun).
  - apply clos_rt_rt1n. exact H2.
  - apply clos_rt_rt1n. exact H1.
  - apply wCBN_lam_stuck.
  - apply wCBN_lam_stuck.
Qed.

(* ---------------------------------------------------------------------
   2. Krivine 末态与 flatten 值
   --------------------------------------------------------------------- *)

Definition many_app (s : term) (ts : list term) : term :=
  fold_left app ts s.

Definition kry_term (X : list eterm * list eterm * term) : term :=
  match X with
  | (ts, ctx, t) => many_app (Krivine_facts.flatten (closure ctx t))
                            (map Krivine_facts.flatten ts)
  end.

Lemma step_many_app : forall s t ts,
  wCBN_step s t -> wCBN_step (many_app s ts) (many_app t ts).
Proof.
  intros s t ts H. revert s t H.
  induction ts as [| u us IH]; intros s t H; simpl.
  - exact H.
  - apply IH. apply wCBN_stepApp. exact H.
Qed.

Lemma flatten_ren0 : forall (u : eterm),
  ren (fun _ => 0) (Krivine_facts.flatten u) = Krivine_facts.flatten u.
Proof.
  destruct u as [ctx t]. unfold Krivine_facts.flatten.
  rewrite ren_subst_term.
  apply ext_subst_term => n.
  cbn. rewrite ren_ren_term. reflexivity.
Qed.

Lemma halt_cbn_terminal_flatten : forall (ts ctx : list eterm) (t : term),
  halt_cbn ts ctx t ->
  exists (ctx' : list eterm) (t' : term),
    clos_refl_trans _ Krivine_step (ts, ctx, t) ([], ctx', lam t') /\
    clos_refl_trans term wCBN_step
      (many_app (Krivine_facts.flatten (closure ctx t))
                (map Krivine_facts.flatten ts))
      (Krivine_facts.flatten (closure ctx' (lam t'))).
Proof.
  intros ts ctx t H.
  induction H as
    [ts0 ctx0 t0 ctx0' Hrec IH
    | ts0 ctx0 n0 t0 Hrec IH
    | ts0 ctx0 s0 t0 Hrec IH
    | t0 ts0 ctx0 s0 Hrec IH
    | ctx0 s0].
  - destruct IH as [ctx'' [t'' [Hrun Hw]]].
    exists ctx'', t''. split.
    + eapply rt_trans; [apply rt_step; apply Krivine_step_var_0 | exact Hrun].
    + move: Hw. congr clos_refl_trans.
      congr fold_left.
      symmetry. apply Krivine_facts.flatten_var_0.
  - destruct IH as [ctx'' [t'' [Hrun Hw]]].
    exists ctx'', t''. split.
    + eapply rt_trans; [apply rt_step; apply Krivine_step_var_S | exact Hrun].
    + simpl. exact Hw.
  - destruct IH as [ctx'' [t'' [Hrun Hw]]].
    exists ctx'', t''. split.
    + eapply rt_trans; [apply rt_step; apply Krivine_step_app | exact Hrun].
    + simpl. exact Hw.
  - destruct IH as [ctx'' [t'' [Hrun Hw]]].
    exists ctx'', t''. split.
    + eapply rt_trans; [apply rt_step; apply Krivine_step_lam | exact Hrun].
    + simpl.
      eapply rt_trans; [|exact Hw].
      apply rt_step. simpl.
      apply step_many_app.
      apply wCBN_facts.stepLam'.
      change (subst (fun n => ren (fun _ => 0)
          (scons (Krivine_facts.flatten t0)
                 (fun m => nth m (map Krivine_facts.flatten ctx0) (var 0)) n)) s0 =
        subst (scons (Krivine_facts.flatten t0) var)
          (subst (scons (var 0) (fun x => ren S (ren (fun _ => 0)
             (nth x (map Krivine_facts.flatten ctx0) (var 0))))) s0)).
      rewrite (Krivine_facts.flatten_cons (Krivine_facts.flatten t0)
        (fun m => nth m (map Krivine_facts.flatten ctx0) (var 0)) s0).
      rewrite flatten_ren0.
      cbn. reflexivity.
  - exists ctx0, s0. split.
    + apply rt_refl.
    + simpl. apply rt_refl.
Qed.

Lemma Krivine_step_fun : forall X Y Z,
  Krivine_step X Y -> Krivine_step X Z -> Y = Z.
Proof.
  intros X Y Z H1 H2. destruct H1; inversion H2; reflexivity.
Qed.

Lemma Krivine_terminal_stuck : forall ctx t w,
  ~ Krivine_step ([], ctx, lam t) w.
Proof. intros ctx t w H. inversion H. Qed.

Lemma halt_cbn_of_wCBN : forall s body,
  Lambda.closed s ->
  clos_refl_trans term wCBN_step s (lam body) ->
  halt_cbn [] [] s.
Proof.
  intros s body Hs Hw.
  assert (Hc : L.closed s).
  { apply (term_facts.closed_I s).
    intros k.
    rewrite (term_facts.L_subst_Lambda_subst s k (lam (var 0))).
    - intros n u. simpl. reflexivity.
    - apply Hs. }
  eapply (wCBNclosed_to_KrivineMclosed_HALT.Argument.simulation Hw Hc).
  apply halt_lam.
Qed.

Lemma flatten_nil_closed : forall s, Lambda.closed s ->
  Krivine_facts.flatten (closure [] s) = s.
Proof.
  intros s Hs. unfold Krivine_facts.flatten. simpl.
  exact (Hs _).
Qed.

Lemma flatten_closure_lam : forall ctx s,
  exists b, Krivine_facts.flatten (closure ctx (lam s)) = lam b.
Proof.
  intros ctx s. unfold Krivine_facts.flatten. simpl.
  eexists. reflexivity.
Qed.

Lemma krivine_terminal_value : forall s body,
  Lambda.closed s ->
  clos_refl_trans term wCBN_step s (lam body) ->
  exists (ctx' : list eterm) (t' : term),
    clos_refl_trans _ Krivine_step ([], [], s) ([], ctx', lam t') /\
    Krivine_facts.flatten (closure ctx' (lam t')) = lam body.
Proof.
  intros s body Hs Hw.
  assert (Hhalt : halt_cbn [] [] s) by (exact (@halt_cbn_of_wCBN s body Hs Hw)).
  destruct (@Krivine_facts.halt_cbn_Krivine_step [] [] s Hhalt) as [ctx' [t' Hrun]].
  exists ctx', t'. split; [exact Hrun|].
  destruct (@halt_cbn_terminal_flatten [] [] s Hhalt) as [ctx'' [t'' [Hrun2 Hw2]]].
  assert (Heq : ((nil : list eterm), ctx'', lam t'') = ((nil : list eterm), ctx', lam t')).
  { eapply (@clos_rt1n_terminal_unique _ Krivine_step Krivine_step_fun).
    - apply clos_rt_rt1n. exact Hrun2.
    - apply clos_rt_rt1n. exact Hrun.
    - apply Krivine_terminal_stuck.
    - apply Krivine_terminal_stuck. }
  inversion Heq. subst ctx'' t''.
  destruct (flatten_closure_lam ctx' t') as [b Hb].
  rewrite Hb in Hw2.
  rewrite (flatten_nil_closed Hs) in Hw2. simpl in Hw2.
  assert (Hb_eq : lam b = lam body).
  { eapply wCBN_rt_eq_of_lam; [exact Hw | exact Hw2 | eexists; reflexivity]. }
  injection Hb_eq as ->. exact Hb.
Qed.

(* ---------------------------------------------------------------------
   3. Plotkin CPS 翻译保持 L 值到 wCBN 正规形
   --------------------------------------------------------------------- *)

Lemma eval_is_lam (s t : term) : L.eval s t -> exists body, t = lam body.
Proof.
  intros H. induction H as [s0 | s0 u t0 t' v H1 IH1 H2 IH2 H3 IH3].
  - exists s0. reflexivity.
  - exact IH3.
Qed.


Lemma colon_value : forall (s t : term),
  L.eval s t -> L.closed s ->
  exists body, t = lam body /\
    clos_refl_trans term wCBN_step
      (HC.colon s (lam (var 0))) (lam (HC.cbv_cbn body)).
Proof.
  intros s t He Hc.
  destruct (eval_is_lam He) as [body Hb]. subst t.
  exists body. split; [reflexivity|].
  eapply rt_trans.
  - apply (HC.simulation He Hc (lam (var 0))).
  - apply rt_step. apply wCBN_stepSubst.
Qed.

(* ---------------------------------------------------------------------
   4. MMA 精确模拟：从 KM_MMA 的克隆模块搬运到库的 KM_MMA 常量
   --------------------------------------------------------------------- *)

Lemma KM_MMA_simulation_exact : forall (ts ctx : list eterm) (t : term),
  halt_cbn ts ctx t ->
  exists (ctx' : list eterm) (t' : term),
    clos_refl_trans _ Krivine_step (ts, ctx, t) ([], ctx', lam t') /\
    sss_compute (@mma_sss 5) (1, KM_MMA.PROG 1)
      (1, [|0; 0; KM_MMA.enc_cs ts; KM_MMA.enc_cs ctx; KM_MMA.enc_term t|])
      (0, [|0; 0; 0; KM_MMA.enc_cs ctx'; KM_MMA.enc_term t'|]).
Proof.
  intros ts ctx t H.
  exact (@Cpy_KM.simulation_exact 1 ts ctx t ltac:(lia) H).
Qed.

(* ---------------------------------------------------------------------
   5. MMA 计算 -> 5 带 TM 的精确末带
   --------------------------------------------------------------------- *)

Lemma loopM_step {sig n} (M : TM sig n) k
  (c c' : mconfig sig (state M) n) :
  halt (cstate c) = false ->
  step (M := M) c = c' ->
  loopM (M := M) c (S k) = loopM (M := M) c' k.
Proof.
  intros Hh Hs. unfold loopM, haltConf.
  cbn [loop].
  rewrite Hh. rewrite Hs. reflexivity.
Qed.

Lemma sss_step_subcode {n} {M : list (MM.mm_instr (Fin.t n))}
  (st st' : nat * Vector.t nat n) :
  sss.sss_step (@MMA.mma_sss n) (1, M) st st' ->
  exists instr,
    subcode.subcode (fst st, [instr]) (1, M) /\
    MMA.mma_sss instr st st'.
Proof.
  intros H. unfold sss.sss_step in H.
  destruct H as (k0 & l & instr & r & d & HP & Hst & Hone).
  injection HP as Hk HM. subst k0.
  destruct st as [p cs]. simpl in Hst. injection Hst as Hp Hd. subst p cs.
  exists instr. split; [|exact Hone].
  rewrite HM.
  assert (Hsub1 : subcode.subcode (S (length l), [instr]) (1, l ++ [instr])).
  { apply (@subcode.subcode_right (MM.mm_instr (Fin.t n))
      (S (length l)) 1 l [instr]). simpl. lia. }
  assert (Hsub2 : subcode.subcode (1, l ++ [instr]) (1, (l ++ [instr]) ++ r)).
  { apply (@subcode.subcode_left (MM.mm_instr (Fin.t n))
      1 1 (l ++ [instr]) r). reflexivity. }
  eapply (@subcode.subcode_trans (MM.mm_instr (Fin.t n))); [exact Hsub1|].
  assert (Hassoc : (l ++ [instr]) ++ r = l ++ instr :: r).
  { rewrite <- app_assoc. reflexivity. }
  rewrite Hassoc in Hsub2.
  exact Hsub2.
Qed.

Lemma loopM_sss_steps {n} {M : list (MM.mm_instr (Fin.t n))} :
  forall k (st st' : nat * Vector.t nat n)
         (ts : Vector.t (tape MMA_TM.Σ) n),
    sss.sss_steps (@MMA.mma_sss n) (1, M) k st st' ->
    Vector.Forall2 MMA_TM.encodes_counter (snd st) ts ->
    subcode.out_code (fst st') (1, M) ->
    exists ts', Vector.Forall2 MMA_TM.encodes_counter (snd st') ts' /\
      loopM (M := MMA_TM.P M)
        (mk_mconfig (MMA_TM.toState M (fst st)) ts) k =
        Some (mk_mconfig (MMA_TM.toState M (fst st')) ts').
Proof.
  intros k st st' ts Hsteps. revert ts.
  induction Hsteps as [st0 | k0 st1 st2 st3 Hstep Hsteps IH]; intros ts Henc Hout.
  - simpl. unfold loopM, haltConf.
    assert (Hb : MMA_TM.halt' (MMA_TM.toState M (fst st0)) = true).
    { destruct (MMA_TM.halt' (MMA_TM.toState M (fst st0))) eqn:E; [reflexivity|].
      exfalso.
      pose proof (MMA_TM.in_out_code_halt M (fst st0)) as Hio.
      rewrite E in Hio. cbn in Hio.
      change (subcode.in_code (X := MM.mm_instr (Fin.t n)) (fst st0) (1, M)) in Hio.
      exact (subcode.in_out_code Hio Hout). }
    cbn [loop haltConf]. rewrite Hb. cbn. exists ts. split; [exact Henc|reflexivity].
  - destruct st1 as [p1 cs1]. destruct st2 as [p2 cs2]. destruct st3 as [p3 cs3].
    destruct (sss_step_subcode Hstep) as [instr [Hsub Hone]].
    destruct (@MMA_TM.simulation_step n M instr p1 cs1 p2 cs2 ts Hsub Hone Henc)
      as [ts2 [HstepTM Henc2]].
    destruct (IH ts2 Henc2 Hout) as [ts3 [Henc3 Hloop]].
    exists ts3. split; [exact Henc3|].
    assert (Hin : subcode.in_code p1 (1, M)).
    { apply (@subcode.subcode_in_code (MM.mm_instr (Fin.t n)) (p1, [instr]) (1, M) p1);
        [exact Hsub|].
      unfold subcode.in_code. simpl. lia. }
    assert (Hhalt : haltConf (M := MMA_TM.P M)
        (mk_mconfig (MMA_TM.toState M p1) ts) = false).
    { cbn [haltConf cstate].
      destruct (MMA_TM.halt' (MMA_TM.toState M p1)) eqn:Eb.
      - exfalso.
        pose proof (MMA_TM.in_out_code_halt M p1) as Hio.
        rewrite Eb in Hio. cbn in Hio.
        change (subcode.out_code p1 (1, M)) in Hio.
        exact (subcode.in_out_code Hin Hio).
      - cbn [haltConf cstate]. exact Eb. }
    unfold loopM. cbn [loop].
    rewrite Hhalt. rewrite HstepTM.
    change (loopM (M := MMA_TM.P M)
      (mk_mconfig (MMA_TM.toState M p2) ts2) k0 =
      Some (mk_mconfig (MMA_TM.toState M p3) ts3)).
    exact Hloop.
Qed.

Lemma MMA_TM_eval_of_compute {n} (M : list (MM.mm_instr (Fin.t n)))
  (st st' : nat * Vector.t nat n) :
  sss.sss_compute (@MMA.mma_sss n) (1, M) st st' ->
  subcode.out_code (fst st') (1, M) ->
  exists ts',
    TM.eval (MMA_TM.P M) (MMA_TM.toState M (fst st))
      (MMA_TM.encode_counters (snd st))
      (MMA_TM.toState M (fst st')) ts' /\
    Vector.Forall2 MMA_TM.encodes_counter (snd st') ts'.
Proof.
  intros [k Hk] Hout.
  destruct (@loopM_sss_steps n M k st st' (MMA_TM.encode_counters (snd st)) Hk
    (MMA_TM.encodes_countersI (snd st)) Hout) as [ts' [Henc Hloop]].
  exists ts'. split; [|exact Henc].
  apply TM_facts.TM_eval_iff. exists k. exact Hloop.
Qed.

(* ---------------------------------------------------------------------
   6. 单带化与二进制化：精确末带
   --------------------------------------------------------------------- *)

Lemma mTM_TM_eval (M5 : TM MMA_TM.Σ 5) (q : state M5)
  (t t' : Vector.t (tape MMA_TM.Σ) 5) :
  TM.eval M5 (start M5) t q t' ->
  exists q', TM.eval (mTM_to_TM.M' M5) (start (mTM_to_TM.M' M5))
    (mTM_to_TM.enc_tape [] t) q' (mTM_to_TM.enc_tape [] t').
Proof.
  exact (proj1 (@mTM_to_TM.TM_sTM_simulation' 5 MMA_TM.Σ M5) q t t').
Qed.

Definition binary_M' (Σ : finType) (M : TM Σ 1) : TM (finType_CS bool) 1 :=
  projT1 (StateWhile.StateWhile (@Arbitrary_to_Binary.Step Σ M) (start M)).

Lemma binary_M'_eval (Σ : finType) (M : TM Σ 1) (q : state M)
  (t t' : Vector.t (tape Σ) 1) :
  TM.eval M (start M) t q t' ->
  exists q', TM.eval (binary_M' M) (start (binary_M' M))
    [| Arbitrary_to_Binary.encode_tape' (Vector.nth t Fin0) |] q'
    [| Arbitrary_to_Binary.encode_tape' (Vector.nth t' Fin0) |].
Proof.
  intros H.
  apply TM_facts.TM_eval_iff in H. destruct H as [n H].
  destruct (@Arbitrary_to_Binary.Sim_Terminates Σ unit
    (existT _ M (fun _ : state M => tt))
    (fun tin k => tin = t /\ k >= n)).
  - intros tin k [-> Hk]. cbn. exists (mk_mconfig q t').
    eapply @loop_monotone. { exact H. } eapply Hk.
  - destruct H0 as [k H0]. cbn in H0. edestruct H0 as [[] H1].
    + exists (Vector.hd t), n. split. { reflexivity. } split. 2: now unfold ge.
      split. 2:lia. rewrite (TM_facts.destruct_tape t). reflexivity.
    + exists cstate. apply TM_facts.TM_eval_iff. exists (x * n + k).
      unfold Combinators.Relabel, TM_facts.initc in H1. cbn in H1.
      rewrite (TM_facts.destruct_tape t) in H.
      rewrite (TM_facts.destruct_tape t) in H1.
      rewrite (TM_facts.destruct_tape t).
      etransitivity. { exact H1. }
      cbn. repeat apply f_equal.
      eapply (Arbitrary_to_Binary.Sim_Realise
        (M := (existT _ M (fun _ : state M => tt)))
        (R := fun tin '(_,tout) => exists q', TM.eval M (start M) tin q' tout)) in H1.
      * specialize (H1 (Vector.hd t) eq_refl)
          as [t'_sig [[q'_ [n' H1] % TM_facts.TM_eval_iff] H2]].
        cbn in H2. subst. f_equal.
        eapply loop_injective in H. 2: eassumption. now inv H.
      * clear k H0 H1. intros tin k [q'_ tout] Hter. cbn in *.
        exists q'_. eapply TM_facts.TM_eval_iff. exists k. exact Hter.
Qed.

Lemma binary_TM_eval (Σ1 : finType) (M1 : TM Σ1 1) (q : state M1)
  (x x' : tape Σ1) :
  TM.eval M1 (start M1) [| x |] q [| x' |] ->
  exists q', TM.eval (Arbitrary_to_Binary.M' M1) (start (Arbitrary_to_Binary.M' M1))
    [| Arbitrary_to_Binary.encode_tape' x |] q'
    [| Arbitrary_to_Binary.encode_tape' x' |].
Proof.
  intros H.
  destruct (@binary_M'_eval Σ1 M1 q [| x |] [| x' |] H) as [q' Hq'].
  exists q'. exact Hq'.
Qed.

(* ---------------------------------------------------------------------
   7. UTM 输入与末带规格
   --------------------------------------------------------------------- *)

Definition utm_input (t : term) : tape bool :=
  Vector.hd (Arbitrary_to_Binary.ts'
    (mTM_to_TM.ts' (MMA_TM.encode_counters (KM_MMA.input t)))).

Definition utm_final_spec (t_final : tape bool) (w : Vector.t nat 5) : Prop :=
  exists ts5, Vector.Forall2 MMA_TM.encodes_counter w ts5 /\
    t_final = Vector.hd (Arbitrary_to_Binary.ts' (mTM_to_TM.ts' ts5)).

(* ---------------------------------------------------------------------
   8. L -> 固定二进制 UTM 的输出保持定理
   --------------------------------------------------------------------- *)

Theorem L_to_UTM_output :
  forall (num_regs : nat) (w : Vector.t nat (S num_regs)) (s : term),
    L.closed s ->
    L.eval s (@MMA_HALTING_to_HaltLclosed.enc_regs num_regs w) ->
    exists (p : state UTM) (t_final : tape bool)
           (ctx' : list eterm) (t' body : term),
      (@MMA_HALTING_to_HaltLclosed.enc_regs num_regs w) = lam body /\
      TM.eval UTM (start UTM)
        [| utm_input (HC.colon s (lam (var 0))) |] p [| t_final |] /\
      Krivine_facts.flatten (closure ctx' (lam t')) = lam (HC.cbv_cbn body) /\
      utm_final_spec t_final
        ([|0; 0; 0; KM_MMA.enc_cs ctx'; KM_MMA.enc_term t'|]).
Proof.
  intros num_regs w s Hclosed Heval.
  destruct (@colon_value s (@MMA_HALTING_to_HaltLclosed.enc_regs num_regs w)
    Heval Hclosed) as [body [Hbody Hw]].
  assert (Hcc : Lambda.closed (HC.colon s (lam (var 0)))).
  { apply HC.closed_colon. exact Hclosed. }
  destruct (@krivine_terminal_value (HC.colon s (lam (var 0)))
    (HC.cbv_cbn body) Hcc Hw) as [ctx' [t' [Hrun Hflat]]].
  assert (Hhalt : halt_cbn [] [] (HC.colon s (lam (var 0))))
    by (exact (@halt_cbn_of_wCBN (HC.colon s (lam (var 0)))
                 (HC.cbv_cbn body) Hcc Hw)).
  destruct (@KM_MMA_simulation_exact [] [] (HC.colon s (lam (var 0))) Hhalt)
    as [ctx'' [t'' [Hrun2 Hcomp]]].
  assert (Heq : ((nil : list eterm), ctx'', lam t'') =
                ((nil : list eterm), ctx', lam t')).
  { eapply (@clos_rt1n_terminal_unique _ Krivine_step Krivine_step_fun).
    - apply clos_rt_rt1n. exact Hrun2.
    - apply clos_rt_rt1n. exact Hrun.
    - apply Krivine_terminal_stuck.
    - apply Krivine_terminal_stuck. }
  inversion Heq. subst ctx'' t''.
  set (input := KM_MMA.input (HC.colon s (lam (var 0)))).
  assert (Hout : subcode.out_code 0 (1, KM_MMA.PROG 1)).
  { unfold subcode.out_code. left. cbn. lia. }
  destruct (@MMA_TM_eval_of_compute 5 (KM_MMA.PROG 1)
    (1, input)
    (0, [|0; 0; 0; KM_MMA.enc_cs ctx'; KM_MMA.enc_term t'|])
    Hcomp Hout) as [ts5 [Heval5 Henc5]].
  destruct (@mTM_TM_eval (MMA_TM.P (KM_MMA.PROG 1))
    (MMA_TM.toState (KM_MMA.PROG 1) 0)
    (MMA_TM.encode_counters input) ts5 Heval5) as [q1 Heval1].
  set (t1 := mTM_to_TM.enc_tape [] (MMA_TM.encode_counters input)).
  set (t1' := mTM_to_TM.enc_tape [] ts5).
  fold t1 in Heval1. fold t1' in Heval1.
  assert (Ht1 : t1 = [| Vector.hd t1 |]) by apply destruct_vector_single.
  assert (Ht1' : t1' = [| Vector.hd t1' |]) by apply destruct_vector_single.
  rewrite Ht1 in Heval1. rewrite Ht1' in Heval1.
  destruct (@binary_TM_eval (mTM_to_TM.sig' MMA_TM.Σ) (mTM_to_TM.M' (MMA_TM.P (KM_MMA.PROG 1)))
    q1 (Vector.hd t1) (Vector.hd t1') Heval1) as [q2 Heval2].
  exists q2, (@Arbitrary_to_Binary.encode_tape' (mTM_to_TM.sig' MMA_TM.Σ) (Vector.hd t1')), ctx', t', body.
  split; [exact Hbody|].
  split.
  - change (TM.eval UTM (start UTM)
      [| utm_input (HC.colon s (lam (var 0))) |] q2
      [| @Arbitrary_to_Binary.encode_tape' (mTM_to_TM.sig' MMA_TM.Σ) (Vector.hd t1') |]).
    exact Heval2.
  - split; [exact Hflat|].
    exists ts5. split; [exact Henc5|].
    reflexivity.
Qed.

(* ---------------------------------------------------------------------
   9. 与编译链上一段（MMA -> L）的组合
   --------------------------------------------------------------------- *)

Corollary MMA_to_UTM_output :
  forall (num_regs : nat) (P : list (MM.mm_instr (Fin.t (S num_regs))))
         (v : Vector.t nat (S num_regs)) (j : nat)
         (w : Vector.t nat (S num_regs)),
    sss.sss_output (MMA.mma_sss (n:=S num_regs)) (1, P) (1, v) (j, w) ->
    exists (p : state UTM) (t_final : tape bool)
           (ctx' : list eterm) (t' body : term),
      (@MMA_HALTING_to_HaltLclosed.enc_regs num_regs w) = lam body /\
      TM.eval UTM (start UTM)
        [| utm_input (HC.colon
             (apps (MMA_HALTING_to_HaltLclosed.enc_run P)
               [MMA_HALTING_to_HaltLclosed.pi P (MMA_HALTING_to_HaltLclosed.addr P 1);
                MMA_HALTING_to_HaltLclosed.enc_regs v;
                MMA_HALTING_to_HaltLclosed.enc_run P])
             (lam (var 0))) |] p [| t_final |] /\
      Krivine_facts.flatten (closure ctx' (lam t')) = lam (HC.cbv_cbn body) /\
      utm_final_spec t_final
        [|0; 0; 0; KM_MMA.enc_cs ctx'; KM_MMA.enc_term t'|].
Proof.
  intros num_regs P v j w Hout.
  set (s := apps (MMA_HALTING_to_HaltLclosed.enc_run P)
    [MMA_HALTING_to_HaltLclosed.pi P (MMA_HALTING_to_HaltLclosed.addr P 1);
     MMA_HALTING_to_HaltLclosed.enc_regs v;
     MMA_HALTING_to_HaltLclosed.enc_run P]).
  assert (Hclosed : L.closed s).
  { unfold s. apply MMA_HALTING_to_HaltLclosed.closed_apps_enc_run. }
  assert (Heval : L.eval s (@MMA_HALTING_to_HaltLclosed.enc_regs num_regs w)).
  { eapply term_facts.steps_stuck_eval.
    - exact Hclosed.
    - unfold s. apply (@mma_to_L_output num_regs P v j w). exact Hout.
    - apply L_facts.lam_terminal. exists
        (apps (var 0) (Vector.to_list (Vector.map nat_enc w))).
      unfold MMA_HALTING_to_HaltLclosed.enc_regs. reflexivity. }
  destruct (@L_to_UTM_output num_regs w s Hclosed Heval)
    as [p [t_final [ctx' [t' [body [Hbody [HevalUTM [Hflat Hspec]]]]]]]].
  exists p, t_final, ctx', t', body.
  split; [exact Hbody|].
  split; [exact HevalUTM|].
  split; [exact Hflat|].
  exact Hspec.
Qed.
