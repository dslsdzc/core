(* =====================================================================
   UniversalPrefixComplete.v — snap_base 无关性与前缀的端点

   graph_initial 固定 snap_base = 1；一步右移后 snap_base = 3。
   universal_graph_program_utm 的输出保持定理从 snap_base = 1 的
   snapshot 出发。本文件证明 graph_run / graph_computes_snapshot 的输出
   只依赖 snap_state/snap_left/snap_head/snap_right，与 snap_base 无关，
   从而允许把前缀端点接回 universal_graph_program_utm 的规格。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation
  GraphCompleteness GraphRice GraphProgramOfTMOutput UniversalPrefix
  UniversalGraphProgramOutput.
Import ListNotations.
Local Open Scope nat_scope.

Definition same_tape_except_base (s1 s2 : snapshot) : Prop :=
  snap_state s1 = snap_state s2 /\
  snap_left s1 = snap_left s2 /\
  snap_head s1 = snap_head s2 /\
  snap_right s1 = snap_right s2.

Lemma rule_result_same_tape_except_base : forall s1 s2 r,
  same_tape_except_base s1 s2 ->
  same_tape_except_base (rule_result s1 r) (rule_result s2 r).
Proof.
  intros [q1 l1 h1 r1 b1] [q2 l2 h2 r2 b2] r H.
  unfold same_tape_except_base in H.
  destruct H as [Hq [Hl [Hh Hr]]].
  simpl in *. subst q2 l2 h2 r2.
  unfold rule_result. simpl.
  destruct (rule_direction r); simpl; repeat split; reflexivity.
Qed.

Lemma graph_step_same_tape_except_base : forall p s1 s2 g1,
  valid_tm_config s1 ->
  valid_tm_config s2 ->
  same_tape_except_base s1 s2 ->
  graph_step p (encode_config s1) = Some g1 ->
  exists g2 s1' s2',
    graph_step p (encode_config s2) = Some g2 /\
    g1 = encode_config s1' /\
    g2 = encode_config s2' /\
    same_tape_except_base s1' s2' /\
    valid_tm_config s1' /\
    valid_tm_config s2'.
Proof.
  intros p s1 s2 g1 Hv1 Hv2 Hs Hstep.
  rewrite graph_step_encode_rule_cases in Hstep; [|exact Hv1].
  unfold same_tape_except_base in Hs.
  destruct Hs as [Hq [Hl [Hh Hr]]].
  destruct (find_rule (graph_rules p) (snap_state s1) (snap_head s1))
    as [r|] eqn:Er1.
  - injection Hstep as Hg1.
    rewrite graph_step_encode_rule_cases; [|exact Hv2].
    assert (Er2 : find_rule (graph_rules p) (snap_state s2) (snap_head s2)
                  = Some r).
    { rewrite <- Hq, <- Hh. exact Er1. }
    rewrite Er2.
    exists (encode_config (rule_result s2 r)),
           (rule_result s1 r), (rule_result s2 r).
    split; [reflexivity|].
    split; [symmetry; exact Hg1|].
    split; [reflexivity|].
    split.
    + apply rule_result_same_tape_except_base.
      repeat split; assumption.
    + split.
      * apply rule_result_valid. exact Hv1.
      * apply rule_result_valid. exact Hv2.
  - discriminate Hstep.
Qed.

Lemma graph_step_none_same_tape_except_base : forall p s1 s2,
  valid_tm_config s1 ->
  valid_tm_config s2 ->
  same_tape_except_base s1 s2 ->
  graph_step p (encode_config s1) = None ->
  graph_step p (encode_config s2) = None.
Proof.
  intros p s1 s2 Hv1 Hv2 Hs Hnone.
  rewrite graph_step_encode_rule_cases in Hnone; [|exact Hv1].
  rewrite graph_step_encode_rule_cases; [|exact Hv2].
  unfold same_tape_except_base in Hs.
  destruct Hs as [Hq [Hl [Hh Hr]]].
  destruct (find_rule (graph_rules p) (snap_state s1) (snap_head s1))
    as [r|] eqn:Er1.
  - discriminate Hnone.
  - assert (Er2 : find_rule (graph_rules p) (snap_state s2) (snap_head s2)
                  = None).
    { rewrite <- Hq, <- Hh. exact Er1. }
    rewrite Er2. reflexivity.
Qed.

Lemma tape_output_same_tape_except_base : forall s1 s2,
  same_tape_except_base s1 s2 ->
  tape_output s1 = tape_output s2.
Proof.
  intros s1 s2 H.
  unfold same_tape_except_base in H.
  destruct H as [Hq [Hl [Hh Hr]]].
  unfold tape_output. rewrite Hl, Hh, Hr. reflexivity.
Qed.

Lemma graph_run_same_tape_except_base : forall p s1 s2 fuel g1,
  valid_tm_config s1 ->
  valid_tm_config s2 ->
  same_tape_except_base s1 s2 ->
  graph_run p (encode_config s1) fuel = Some g1 ->
  exists g2 s1' s2',
    graph_run p (encode_config s2) fuel = Some g2 /\
    g1 = encode_config s1' /\
    g2 = encode_config s2' /\
    same_tape_except_base s1' s2' /\
    valid_tm_config s1' /\
    valid_tm_config s2'.
Proof.
  intros p s1 s2 fuel. revert s1 s2.
  induction fuel as [| k IH]; intros s1 s2 g1 Hv1 Hv2 Hs Hrun.
  - simpl in Hrun.
    destruct (graph_step p (encode_config s1)) as [g1'|] eqn:E1.
    + simpl in Hrun. discriminate Hrun.
    + simpl in Hrun. injection Hrun as Hg1. subst g1.
      simpl.
      rewrite (graph_step_none_same_tape_except_base (p:=p) (s1:=s1) (s2:=s2) Hv1 Hv2 Hs E1).
      exists (encode_config s2), s1, s2.
      split; [reflexivity|].
      split; [reflexivity|].
      split; [reflexivity|].
      split; [exact Hs|].
      split; [exact Hv1|exact Hv2].
  - simpl in Hrun.
    destruct (graph_step p (encode_config s1)) as [g1'|] eqn:E1.
    + destruct (graph_step_same_tape_except_base (p:=p) (s1:=s1) (s2:=s2) (g1:=g1') Hv1 Hv2 Hs E1)
        as [g2' [s1' [s2' [E2 [Eg1 [Eg2 [Hs' [Hv1' Hv2']]]]]]]].
      subst g1'. subst g2'.
      simpl. rewrite E2.
      destruct (IH s1' s2' g1 Hv1' Hv2' Hs' Hrun) as
        [g2'' [s1'' [s2'' [Hrun2 [Eg1'' [Eg2'' [Hs'' [Hv1'' Hv2'']]]]]]]].
      exists g2'', s1'', s2''.
      split; [exact Hrun2|].
      split; [exact Eg1''|].
      split; [exact Eg2''|].
      split; [exact Hs''|].
      split; [exact Hv1''|exact Hv2''].
    + simpl in Hrun. injection Hrun as Hg1. subst g1.
      simpl.
      rewrite (graph_step_none_same_tape_except_base (p:=p) (s1:=s1) (s2:=s2) Hv1 Hv2 Hs E1).
      exists (encode_config s2), s1, s2.
      split; [reflexivity|].
      split; [reflexivity|].
      split; [reflexivity|].
      split; [exact Hs|].
      split; [exact Hv1|exact Hv2].
Qed.

Lemma graph_computes_snapshot_same_tape_except_base :
  forall p s1 s2 y,
  valid_tm_config s1 ->
  valid_tm_config s2 ->
  same_tape_except_base s1 s2 ->
  graph_computes_snapshot p s1 y ->
  graph_computes_snapshot p s2 y.
Proof.
  intros p s1 s2 y Hv1 Hv2 Hs [g1 [Hsteps [Hnone Hout]]].
  destruct (graph_run_complete p (encode_config s1) g1 Hsteps Hnone)
    as [fuel Hrun].
  destruct (graph_run_same_tape_except_base (p:=p) (s1:=s1) (s2:=s2) (fuel:=fuel) (g1:=g1) Hv1 Hv2 Hs Hrun)
    as [g2 [s1' [s2' [Hrun2 [Eg1 [Eg2 [Hs' [Hv1' Hv2']]]]]]]].
  subst g1. subst g2.
  exists (encode_config s2'). split.
  - apply graph_run_sound in Hrun2. exact (proj1 Hrun2).
  - split.
    + apply graph_run_sound in Hrun2. exact (proj2 Hrun2).
    + assert (Hy : tape_output s1' = y).
      { pose proof (decode_output_encode s1' Hv1') as Hdec.
        rewrite Hdec in Hout. injection Hout as Hout. exact Hout. }
      rewrite (decode_output_encode s2' Hv2').
      rewrite <- (tape_output_same_tape_except_base (s1:=s1') (s2:=s2') Hs').
      rewrite Hy. reflexivity.
Qed.
