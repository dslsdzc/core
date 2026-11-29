(* =====================================================================
   PathCounterexample.v — 函数级保持义务的反例

   valid_graph 现在是结构路径图，接受任意节点编号。旧的
   graph_step_canonical 使用规范坐标 cur±2；下面给出一个合法的、
   非规范间距的路径图：向右一步后，cur+2 处没有节点，于是旧算法新建
   一个节点，而原单元已经有一个 NextEdge 指向更远的单元。结果有两个
   后继，不再是路径。

   这证明旧的规范坐标实现不满足函数级保持义务。新的 graph_step 改为
   沿 NextEdge 查找；它在同一反例图上沿 20 -> 30 移动，并且
   GraphStepPreservation.graph_step_preserves_valid 证明它保持合法性。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphFacts GraphRewrite
                                        Simulation PathValidity.
Import ListNotations.
Open Scope Z_scope.

Definition cex_rule : graph_rule :=
  {| rule_state := 0%nat; rule_symbol := 0%nat;
     rule_next_state := 0%nat; rule_write_symbol := 0%nat;
     rule_direction := GoRight |}.

Definition cex_p : graph_program :=
  {| graph_start := 0%nat; graph_rules := [cex_rule] |}.

Definition cex_g : graph :=
  {| graph_nodes :=
       [Node 10 (ControlNode 0%nat);
        Node 20 (CellNode 0%nat);
        Node 30 (CellNode 0%nat)];
     graph_edges :=
       [Edge 20 NextEdge 30;
        Edge 10 HeadAtEdge 20] |}.

Definition cex_g' : graph :=
  {| graph_nodes :=
       [Node 10 (ControlNode 0%nat);
        Node 20 (CellNode 0%nat);
        Node 30 (CellNode 0%nat);
        Node 22 (CellNode 0%nat)];
     graph_edges :=
       [Edge 20 NextEdge 30;
        Edge 20 NextEdge 22;
        Edge 10 HeadAtEdge 22] |}.

Lemma cell_to_node_injective : forall p q,
  cell_to_node p = cell_to_node q -> p = q.
Proof.
  intros [z a] [z' a'] H. simpl in H. injection H as Hz Ha.
  subst z' a'. reflexivity.
Qed.

Lemma map_cell_to_node_injective : forall l1 l2,
  map cell_to_node l1 = map cell_to_node l2 -> l1 = l2.
Proof.
  induction l1 as [| [z a] rest IH]; intros l2 H.
  - destruct l2; [reflexivity|discriminate].
  - destruct l2 as [| [z' a'] rest'].
    + discriminate.
    + simpl in H. injection H as Hz Ha Ht.
      subst z' a'. simpl. f_equal. apply IH. exact Ht.
Qed.

Lemma nodup_20_30 : NoDup [20; 30].
Proof.
  constructor.
  - simpl. intros [H | H]; [lia|inversion H].
  - constructor.
    + simpl. intro H. inversion H.
    + constructor.
Qed.

Lemma notin_10_20_30 : ~ In 10 [20; 30].
Proof.
  simpl. intros [H | [H | H]]; lia.
Qed.

Lemma cex_valid : valid_graph cex_g.
Proof.
  unfold valid_graph, valid_path_graph.
  exists (Node 10 (ControlNode 0%nat)), [(20, 0%nat); (30, 0%nat)], 20.
  split; [reflexivity|]. split; [reflexivity|]. split.
  - simpl. exact I.
  - split.
    + simpl. left. reflexivity.
    + split.
      * apply nodup_20_30.
      * apply notin_10_20_30.
Qed.

Lemma cex_step : graph_step_canonical cex_p cex_g = Some cex_g'.
Proof. vm_compute. reflexivity. Qed.

Definition cex_g_fixed : graph :=
  {| graph_nodes :=
       [Node 10 (ControlNode 0%nat);
        Node 20 (CellNode 0%nat);
        Node 30 (CellNode 0%nat)];
     graph_edges :=
       [Edge 20 NextEdge 30;
        Edge 10 HeadAtEdge 30] |}.

(* 新的边查找 graph_step 在同一反例图上沿 20 -> 30 移动，而不是新建 22。 *)
Lemma cex_fixed_step : graph_step cex_p cex_g = Some cex_g_fixed.
Proof. vm_compute. reflexivity. Qed.

Lemma cex_g_fixed_valid : valid_graph cex_g_fixed.
Proof.
  unfold valid_graph, valid_path_graph.
  exists (Node 10 (ControlNode 0%nat)), [(20, 0%nat); (30, 0%nat)], 30.
  split; [reflexivity|]. split; [reflexivity|]. split.
  - simpl. exact I.
  - split.
    + simpl. right. left. reflexivity.
    + split.
      * apply nodup_20_30.
      * apply notin_10_20_30.
Qed.

Lemma cex_invalid : ~ valid_graph cex_g'.
Proof.
  intros [ctrl [cells [head [Hnodes [Hedges _]]]]].
  unfold valid_graph, valid_path_graph in *.
  simpl in Hnodes. injection Hnodes as Hctrl Hcells. subst ctrl.
  change (map cell_to_node [(20, 0%nat); (30, 0%nat); (22, 0%nat)] =
          map cell_to_node cells) in Hcells.
  pose proof (map_cell_to_node_injective _ _ Hcells) as Hcells_eq.
  subst cells.
  simpl in Hedges.
  inversion Hedges.
Qed.

Definition graph_step_canonical_function_preserves_path : Prop :=
  forall p g g',
    valid_graph g ->
    graph_step_canonical p g = Some g' ->
    valid_graph g'.

Theorem graph_step_canonical_function_preserves_path_false :
  ~ graph_step_canonical_function_preserves_path.
Proof.
  intro H. unfold graph_step_canonical_function_preserves_path in H.
  pose proof (H cex_p cex_g cex_g' cex_valid cex_step) as Hv.
  exact (cex_invalid Hv).
Qed.
