(* =====================================================================
   UniversalPrefix.v — 从 graph_initial 到 UTM 输入 snapshot 的前缀

   库的 HaltTM_1_to_SBTM_HALT.encode_tape 把 UTM 输入 tape 编码成
   SBTM tape：对 midtape ls a rs，左带非空且 head 为 true。
   本项目的 graph_initial 固定从 snap_left = []、snap_head = 0 出发。
   因此固定图程序需要一个一步前缀：读 0、写 0、右移，把
   (left=[], head=0, right=1::rest) 变成
   (left=[0], head=1, right=rest)，然后交给 universal_graph_program_utm
   的规则。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation
  GraphCompleteness UniversalGraphProgramOutput.
Import ListNotations.
Local Open Scope nat_scope.

Definition universal_prefix_rule : graph_rule :=
  {| rule_state := 0;
     rule_symbol := 0;
     rule_next_state := 0;
     rule_write_symbol := 0;
     rule_direction := GoRight |}.

Definition universal_graph_program_prefix : graph_program :=
  {| graph_start := 0;
     graph_rules := universal_prefix_rule ::
                    graph_rules universal_graph_program_utm |}.

Lemma universal_prefix_step : forall rest,
  graph_step universal_graph_program_prefix
    (graph_initial universal_graph_program_prefix (1 :: rest)) =
  Some (encode_config
    {| snap_state := 0;
       snap_left := [0];
       snap_head := 1;
       snap_right := rest;
       snap_base := 3 |}).
Proof.
  intros rest.
  unfold graph_initial, universal_graph_program_prefix. simpl.
  rewrite graph_step_encode_rule_cases.
  - unfold universal_prefix_rule. simpl. reflexivity.
  - unfold valid_tm_config. reflexivity.
Qed.
