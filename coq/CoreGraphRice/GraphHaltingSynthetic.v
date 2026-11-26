(* =====================================================================
   GraphHaltingSynthetic.v — 图停机的合成不可判定（构造路线阶段 3b）

   复用库中无公理的：
     SBTM_HALT_undec : undecidable SBTM_HALT

   通过阶段 1 的 sbtm_halts_iff_tm_halts 和阶段 3a 的
   tm -> graph 编译，把 SBTM_HALT 归约到图停机问题，得到
   graph_halting_problem 的合成不可判定性。

   这里的 undecidable 是 coq-library-undecidability 的合成概念，
   不是 GraphHalting.halting_undecidable 的经典“不存在判定器”陈述；
   后者仍由 Rice 路线给出。
   ===================================================================== *)

From Undecidability.TM Require Import SBTM SBTM_undec.
From Undecidability.Synthetic Require Import Undecidability.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation
  GraphCompleteness GraphRice GraphTMCompile SBTMToTM SBTMToTMSim.

Definition graph_halts_snapshot (p : graph_program) (s : snapshot) : Prop :=
  graph_halts p (encode_config s).

Lemma graph_step_graph_program_of_tm : forall m s,
  valid_tm_config s ->
  graph_step (graph_program_of_tm m) (encode_config s) =
  option_map encode_config (tm_step m s).
Proof.
  intros m s Hvalid.
  rewrite graph_step_compile; [|exact Hvalid].
  rewrite tm_step_graph_program_of_tm. reflexivity.
Qed.

Lemma graph_run_graph_program_of_tm : forall m s fuel,
  valid_tm_config s ->
  graph_run (graph_program_of_tm m) (encode_config s) fuel =
  option_map encode_config (tm_run m s fuel).
Proof.
  intros m s fuel. revert s. induction fuel as [| k IH];
    intros s Hvalid.
  - simpl. rewrite graph_step_graph_program_of_tm; [|exact Hvalid].
    destruct (tm_step m s); simpl; reflexivity.
  - simpl. rewrite graph_step_graph_program_of_tm; [|exact Hvalid].
    destruct (tm_step m s) as [s'|] eqn:E; simpl.
    + apply (IH s').
      eapply tm_step_preserves_base_odd; eauto.
    + reflexivity.
Qed.

Lemma graph_halts_snapshot_iff_tm_halts : forall m s,
  valid_tm_config s ->
  graph_halts_snapshot (graph_program_of_tm m) s <-> tm_halts m s.
Proof.
  intros m s Hvalid. unfold graph_halts_snapshot, graph_halts, tm_halts.
  split.
  - intros [g [Hsteps Hnone]].
    destruct (graph_run_complete (graph_program_of_tm m)
                (encode_config s) g Hsteps Hnone) as [fuel Hrun].
    rewrite graph_run_graph_program_of_tm in Hrun; [|exact Hvalid].
    destruct (tm_run m s fuel) as [s'|] eqn:E; [|discriminate Hrun].
    injection Hrun as Hg. subst g.
    apply tm_run_sound in E. destruct E as [Hsteps' Hnone'].
    exists s'. split; assumption.
  - intros [s' [Hsteps Hnone]].
    destruct (tm_run_complete m s s' Hsteps Hnone) as [fuel Hrun].
    assert (Hrun_graph :
      graph_run (graph_program_of_tm m) (encode_config s) fuel =
      option_map encode_config (tm_run m s fuel)).
    { apply graph_run_graph_program_of_tm. exact Hvalid. }
    rewrite Hrun in Hrun_graph.
    apply graph_run_sound in Hrun_graph.
    destruct Hrun_graph as [Hsteps' Hnone'].
    exists (encode_config s'). split; assumption.
Qed.

Definition graph_halting_problem
    (x : { p : graph_program & snapshot }) : Prop :=
  match x with
  | existT _ p s => graph_halts_snapshot p s
  end.

Definition SBTM_HALT_to_graph
    (x : { M : SBTM.SBTM & sbtm_config M }) :
    { p : graph_program & snapshot } :=
  match x with
  | existT _ M c =>
    existT (fun _ => snapshot)
      (graph_program_of_tm (compile_sbtm M (fst c)))
      (snapshot_of_sbtm (fst c) (snd c))
  end.

Lemma SBTM_HALT_reduces_graph_halting :
  Undecidability.Synthetic.Definitions.reduces
    SBTM_HALT graph_halting_problem.
Proof.
  exists SBTM_HALT_to_graph.
  intros [M c]. simpl.
  split.
  - intro H.
    assert (Hrel : sbtm_rel M
      (snapshot_of_sbtm (fst c) (snd c)) c) by apply sbtm_rel_snapshot.
    assert (Hv : valid_tm_config
      (snapshot_of_sbtm (fst c) (snd c))).
    { unfold snapshot_of_sbtm, valid_tm_config. simpl. reflexivity. }
    assert (Hiff :
      graph_halts_snapshot
        (graph_program_of_tm (compile_sbtm M (fst c)))
        (snapshot_of_sbtm (fst c) (snd c)) <->
      tm_halts (compile_sbtm M (fst c))
        (snapshot_of_sbtm (fst c) (snd c))).
    { apply graph_halts_snapshot_iff_tm_halts. exact Hv. }
    apply (proj2 Hiff).
    apply (proj1 (sbtm_halts_iff_tm_halts M c
                    (snapshot_of_sbtm (fst c) (snd c)) Hrel)).
    exact H.
  - intro H.
    assert (Hrel : sbtm_rel M
      (snapshot_of_sbtm (fst c) (snd c)) c) by apply sbtm_rel_snapshot.
    assert (Hv : valid_tm_config
      (snapshot_of_sbtm (fst c) (snd c))).
    { unfold snapshot_of_sbtm, valid_tm_config. simpl. reflexivity. }
    apply (proj2 (sbtm_halts_iff_tm_halts M c
                    (snapshot_of_sbtm (fst c) (snd c)) Hrel)).
    assert (Hiff :
      graph_halts_snapshot
        (graph_program_of_tm (compile_sbtm M (fst c)))
        (snapshot_of_sbtm (fst c) (snd c)) <->
      tm_halts (compile_sbtm M (fst c))
        (snapshot_of_sbtm (fst c) (snd c))).
    { apply graph_halts_snapshot_iff_tm_halts. exact Hv. }
    apply (proj1 Hiff).
    exact H.
Qed.

Theorem graph_halting_synthetic_undec :
  Undecidability.Synthetic.Undecidability.undecidable
    graph_halting_problem.
Proof.
  eapply Undecidability.Synthetic.Undecidability.undecidability_from_reducibility.
  - exact SBTM_HALT_undec.
  - exact SBTM_HALT_reduces_graph_halting.
Qed.
