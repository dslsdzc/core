(* =====================================================================
   GraphProgramOfTMOutput.v — graph_program_of_tm 的输出保持

   `graph_halts_snapshot_iff_tm_halts` 只保停机。这里补上输出版本：
   若 tm 从任意合法 snapshot s 出发算出 y，则固定图程序
   `graph_program_of_tm m` 从 `encode_config s` 出发也算出 y。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation
  GraphCompleteness GraphRice GraphTMCompile GraphHaltingSynthetic.
Import ListNotations.
Local Open Scope nat_scope.

Definition tm_computes_from (m : tm) (s : snapshot) (y : Output) : Prop :=
  exists s',
    tm_steps m s s' /\
    tm_step m s' = None /\
    tape_output s' = y.

Definition graph_computes_snapshot (p : graph_program) (s : snapshot)
    (y : Output) : Prop :=
  exists g,
    graph_steps p (encode_config s) g /\
    graph_step p g = None /\
    decode_output g = Some y.

Theorem graph_computes_snapshot_graph_program_of_tm :
  forall (m : tm) (s : snapshot) (y : Output),
  valid_tm_config s ->
  tm_computes_from m s y ->
  graph_computes_snapshot (graph_program_of_tm m) s y.
Proof.
  intros m s y Hvalid [s' [Hsteps [Hnone Hout]]].
  destruct (tm_run_complete m s s' Hsteps Hnone) as [fuel Hrun].
  assert (Hrun_graph :
    graph_run (graph_program_of_tm m) (encode_config s) fuel =
    option_map encode_config (tm_run m s fuel)).
  { apply graph_run_graph_program_of_tm. exact Hvalid. }
  rewrite Hrun in Hrun_graph.
  apply graph_run_sound in Hrun_graph.
  destruct Hrun_graph as [Hsteps' Hnone'].
  exists (encode_config s'). split; [exact Hsteps'|].
  split; [exact Hnone'|].
  rewrite <- Hout.
  apply decode_output_encode.
  eapply tm_steps_preserves_base_odd; [exact Hvalid|exact Hsteps].
Qed.

Theorem graph_computes_snapshot_graph_program_of_tm_iff :
  forall (m : tm) (s : snapshot) (y : Output),
  valid_tm_config s ->
  (graph_computes_snapshot (graph_program_of_tm m) s y <->
   tm_computes_from m s y).
Proof.
  intros m s y Valid. split; [|now apply graph_computes_snapshot_graph_program_of_tm].
  intros [g [Steps [Stop Out]]].
  destruct (graph_run_complete _ _ _ Steps Stop) as [fuel Run].
  rewrite graph_run_graph_program_of_tm in Run by exact Valid.
  destruct (tm_run m s fuel) as [last|] eqn:E; [|discriminate].
  simpl in Run. injection Run as <-.
  apply tm_run_sound in E as [MachineSteps MachineStop].
  exists last. split; [exact MachineSteps|]. split; [exact MachineStop|].
  rewrite decode_output_encode in Out.
  - now injection Out.
  - eapply tm_steps_preserves_base_odd; eassumption.
Qed.
