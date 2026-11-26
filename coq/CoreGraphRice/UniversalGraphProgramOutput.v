(* =====================================================================
   UniversalGraphProgramOutput.v — 固定图程序版通用 UTM 的输出保持

   `universal_tm` 是固定项目 tm，模拟库中的 UTM。这里取
     universal_graph_program_utm := graph_program_of_tm universal_tm
   并证明：UTM 在输入 t 上运行到末带 t' 时，该固定图程序从
   `snapshot_of_sbtm universal_start (encode_tape t)` 出发，输出
   `sbtm_tape_output t''`，其中 t'' 是 universal_sbtm 的精确末带。
   ===================================================================== *)

From Stdlib Require Import List PeanoNat Lia Bool.
From Undecidability.TM Require Import TM TM_facts UTM.
From Undecidability.TM.Reductions Require Import HaltTM_1_to_SBTM_HALT.
From CoreGraphRice Require Import Base TM Graph GraphRewrite GraphTMCompile SBTMExternal SBTMToTM SBTMToTMSim
  UniversalSBTM GraphProgramOfTMOutput TMToUTMDecode.
Import ListNotations.
Local Open Scope nat_scope.

Definition universal_graph_program_utm : graph_program :=
  graph_program_of_tm universal_tm.

Lemma sbtm_rel_tape_output : forall (M : SBTMExternal.SBTM)
    (s : snapshot) (c : sbtm_config M),
  sbtm_rel M s c ->
  tape_output s = sbtm_tape_output (snd c).
Proof.
  intros M s [q t] [Hs [Hl [Hh Hr]]].
  destruct t as [[ls a] rs]. simpl in *.
  unfold tape_output, sbtm_tape_output. simpl.
  rewrite Hl, Hh, Hr. reflexivity.
Qed.

Lemma sbtm_step_none_tm_none : forall (M : SBTMExternal.SBTM)
    (s : snapshot) (c : sbtm_config M),
  sbtm_rel M s c ->
  SBTMExternal.step M c = None ->
  tm_step (compile_sbtm M (fst c)) s = None.
Proof.
  intros M s c Hrel Hstep.
  destruct (tm_step (compile_sbtm M (fst c)) s) as [s'|] eqn:E.
  - pose proof (tm_step_sbtm_rel M s c Hrel) as Hsim.
    rewrite E in Hsim. destruct Hsim as [c' [Hsbtm _]].
    rewrite Hstep in Hsbtm. discriminate.
  - reflexivity.
Qed.

Theorem universal_graph_program_utm_output :
  forall (t t' : Vector.t universal_tape 1) (q : state UTM),
  TM.eval UTM (start UTM) t q t' ->
  exists (k : nat)
         (q' : Fin.t (SBTMExternal.num_states universal_sbtm))
         (t'' : sbtm_tape),
    SBTMExternal.steps universal_sbtm k
      (universal_start, encode_tape (Vector.hd t)) = Some (q', t'') /\
    SBTMExternal.steps universal_sbtm (S k)
      (universal_start, encode_tape (Vector.hd t)) = None /\
    graph_computes_snapshot universal_graph_program_utm
      (snapshot_of_sbtm universal_start (encode_tape (Vector.hd t)))
      (sbtm_tape_output t'').
Proof.
  intros t t' q Heval.
  destruct ((proj1 universal_sbtm_spec) _ _ _ _ Heval
    (SBTM_facts.almost_eq_tape_refl (encode_tape (Vector.hd t))))
    as [k [q' [t'' [Hsome [Hnone _]]]]].
  set (s0 := snapshot_of_sbtm universal_start (encode_tape (Vector.hd t))).
  pose proof (sbtm_steps_sim universal_sbtm k
    (universal_start, encode_tape (Vector.hd t)) s0
    (sbtm_rel_snapshot universal_sbtm universal_start
      (encode_tape (Vector.hd t)))) as Hsim.
  destruct (SBTMExternal.steps universal_sbtm k
    (universal_start, encode_tape (Vector.hd t))) as [c'|] eqn:E.
  - destruct Hsim as [s' [Htm_steps Hrel]].
    assert (Hsome' : Some c' = Some (q', t'')).
    { rewrite <- E. exact Hsome. }
    injection Hsome' as Hc'. subst c'.
    assert (Hstep_none : SBTMExternal.step universal_sbtm (q', t'') = None).
    { assert (H :
        (match SBTMExternal.steps universal_sbtm k
           (universal_start, encode_tape (Vector.hd t)) with
         | Some c => SBTMExternal.step universal_sbtm c
         | None => None
         end) = None).
      { rewrite <- (steps_succ universal_sbtm k
          (universal_start, encode_tape (Vector.hd t))).
        exact Hnone. }
      rewrite E in H. simpl in H. exact H. }
    assert (Htm_none : tm_step (compile_sbtm universal_sbtm (fst (q', t''))) s' = None).
    { apply (sbtm_step_none_tm_none (M:=universal_sbtm) (s:=s') (c:=(q', t'')) Hrel).
      exact Hstep_none. }
    assert (Hout : tape_output s' = sbtm_tape_output t'').
    { apply (sbtm_rel_tape_output (M:=universal_sbtm) (s:=s') (c:=(q', t''))).
      exact Hrel. }
    exists k, q', t''.
    split; [exact Hsome|].
    split; [exact Hnone|].
    apply (@graph_computes_snapshot_graph_program_of_tm universal_tm s0
      (sbtm_tape_output t'')).
    + unfold s0, snapshot_of_sbtm, valid_tm_config. reflexivity.
    + exists s'. split; [exact Htm_steps|].
      split.
      * exact Htm_none.
      * exact Hout.
  - assert (H : None = Some (q', t'')).
    { rewrite <- E. exact Hsome. }
    discriminate H.
Qed.

