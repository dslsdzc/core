(* =====================================================================
   PathValidity.v — 任意编号的路径图合法性

   旧 valid_graph 只接受字面 encode_config。本文件把它拆成：
   - valid_canonical_graph：规范编号（Graph.v）；
   - graph_iso：任意节点编号的图同构；
   - valid_graph := 与某个规范编码图同构的路径图。

   这样 valid_graph 接受任意编号的同构路径图。新的 graph_step 沿
   NextEdge / 前驱边查找，因此“任意结构路径图上的图重写保持合法性”
   在 GraphStepPreservation.v 中证明为 graph_step_preserves_valid。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphFacts GraphRewrite Simulation.
Import ListNotations.
Open Scope Z_scope.

Definition rename_node (f : Z -> Z) (n : node) : node :=
  Node (f (node_id n)) (node_label_of n).

Definition rename_edge (f : Z -> Z) (e : edge) : edge :=
  Edge (f (edge_src e)) (edge_label_of e) (f (edge_dst e)).

(* 一般图同构：节点双射（由单射 + 满射给出）、标号保持、边双向对应。 *)
Definition graph_iso (g1 g2 : graph) : Prop :=
  exists f : Z -> Z,
    (forall z, find_node g2 (f z) = option_map (rename_node f) (find_node g1 z)) /\
    (forall z, find_node g2 z <> None ->
       exists z0, find_node g1 z0 <> None /\ f z0 = z) /\
    (forall z1 z2,
       find_node g1 z1 <> None -> find_node g1 z2 <> None ->
       f z1 = f z2 -> z1 = z2) /\
    (forall e, In e (graph_edges g2) <->
       exists e1, In e1 (graph_edges g1) /\ e = rename_edge f e1).

Lemma rename_node_id : forall n, rename_node (fun z => z) n = n.
Proof. intros [id lab]. reflexivity. Qed.

Lemma rename_edge_id : forall e, rename_edge (fun z => z) e = e.
Proof. intros [s d l]. reflexivity. Qed.

Lemma graph_iso_refl : forall g, graph_iso g g.
Proof.
  intros g. exists (fun z => z). split; [|split; [|split]].
  - intros z. destruct (find_node g z) as [n|] eqn:E; simpl.
    + rewrite rename_node_id. reflexivity.
    + reflexivity.
  - intros z H. exists z. split; [exact H|reflexivity].
  - intros z1 z2 _ _ H. exact H.
  - intros e. split.
    + intros H. exists e. split; [exact H|symmetry; apply rename_edge_id].
    + intros [e1 [H1 H2]]. rewrite H2, rename_edge_id. exact H1.
Qed.

(* 结构路径图：控制节点 + 单元链 + 唯一头边。节点编号任意，
   但节点/边列表按控制节点、链、头边的规范顺序给出。 *)
Definition valid_path_graph (g : graph) : Prop :=
  exists ctrl cells head,
    graph_nodes g = ctrl :: map cell_to_node cells /\
    graph_edges g = chain_edges cells ++ [Edge (node_id ctrl) HeadAtEdge head] /\
    (match node_label_of ctrl with ControlNode _ => True | CellNode _ => False end) /\
    In head (map fst cells) /\
    NoDup (map fst cells) /\
    ~ In (node_id ctrl) (map fst cells).

(* 对外的 valid_graph：接受任意节点编号的结构路径图。 *)
Definition valid_graph (g : graph) : Prop := valid_path_graph g.

Lemma encode_config_valid : forall s,
  valid_tm_config s -> valid_graph (encode_config s).
Proof.
  intros s H. unfold valid_graph, valid_path_graph.
  exists (control_node s), (tape_cells s), (snap_base s).
  split; [reflexivity|]. split; [reflexivity|]. split.
  - unfold control_node. simpl. exact I.
  - split.
    + apply in_map_iff. exists (snap_base s, snap_head s). split.
      * reflexivity.
      * apply tape_cells_base.
    + split.
      * apply tape_cells_nodup.
      * apply tape_cells_no_zero. exact H.
Qed.

Lemma canonical_valid_path : forall g,
  valid_canonical_graph g -> valid_graph g.
Proof.
  intros g [s [E H]]. subst g. apply encode_config_valid. exact H.
Qed.

(* 规范输入上的图重写保持新的 valid_graph。 *)
Theorem graph_step_preserves_valid_of_canonical : forall p g g',
  valid_canonical_graph g ->
  graph_step p g = Some g' ->
  valid_graph g'.
Proof.
  intros p g g' [s [E Hvalid]] Hstep. subst g.
  rewrite graph_step_encode_same in Hstep; [|exact Hvalid].
  apply (canonical_valid_path g').
  eapply graph_step_preserves_canonical_valid.
  - apply encode_config_canonical. exact Hvalid.
  - exact Hstep.
Qed.

(* 同构无关的图重写关系：在任意编号的路径图上，先同构到规范代表，
   执行规范 graph_step，输出规范代表。这个关系不依赖输入节点编号。 *)
Definition graph_step_mod_iso (p : graph_program) (g g' : graph) : Prop :=
  exists g0,
    valid_canonical_graph g0 /\
    graph_iso g g0 /\
    graph_step_canonical p g0 = Some g'.

Theorem graph_step_mod_iso_preserves_valid : forall p g g',
  valid_graph g ->
  graph_step_mod_iso p g g' ->
  valid_graph g'.
Proof.
  intros p g g' _ [g0 [Hc [Hiso Hstep]]].
  apply (canonical_valid_path g').
  eapply graph_step_preserves_canonical_valid; [exact Hc|exact Hstep].
Qed.

(* 旧的 graph_step_canonical 仍用 cur±2 规范坐标；PathCounterexample.v
   已经证明它在非规范间距的合法路径图上不保持合法性。当前 graph_step
   使用 find_next/find_prev，其正向保持定理是
   GraphStepPreservation.graph_step_preserves_valid。 *)
Definition graph_step_function_preserves_path_obligation : Prop :=
  forall p g g',
    valid_graph g ->
    graph_step p g = Some g' ->
    valid_graph g'.
