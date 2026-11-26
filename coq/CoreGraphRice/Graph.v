(* =====================================================================
   Graph.v — 有限标号有向图、合法性、配置编码

   图是真正的图对象：节点列表 + 边列表。节点编号是整数，磁带单元
   使用稳定坐标：
   - 控制节点固定编号 0；
   - 磁带单元编号为奇数，当前单元编号为 snap_base；
   - 相邻单元编号相差 2。
   左右扩展时新单元分别取 cur-2 / cur+2，因此图重写是局部的，
   不需要给整条磁带重新编号。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM.
Import ListNotations.
Open Scope Z_scope.

(* ---------------------------------------------------------------------
   图结构
   --------------------------------------------------------------------- *)

Record graph := Graph {
  graph_nodes : list node;
  graph_edges : list edge
}.

(* ---------------------------------------------------------------------
   查找
   --------------------------------------------------------------------- *)

Fixpoint find_node_list (z : Z) (nodes : list node) : option node :=
  match nodes with
  | [] => None
  | n :: rest =>
    if Z.eqb z (node_id n) then Some n else find_node_list z rest
  end.

Definition find_node (g : graph) (z : Z) : option node :=
  find_node_list z (graph_nodes g).

Definition find_cell (g : graph) (z : Z) : option nat :=
  match find_node g z with
  | Some (Node _ (CellNode a)) => Some a
  | _ => None
  end.

Fixpoint find_control_list (nodes : list node) : option node :=
  match nodes with
  | [] => None
  | n :: rest =>
    match node_label_of n with
    | ControlNode _ => Some n
    | CellNode _ => find_control_list rest
    end
  end.

Definition find_control (g : graph) : option node :=
  find_control_list (graph_nodes g).

Fixpoint find_head_list (edges : list edge) : option edge :=
  match edges with
  | [] => None
  | e :: rest =>
    match edge_label_of e with
    | HeadAtEdge => Some e
    | NextEdge => find_head_list rest
    end
  end.

Definition find_head (g : graph) : option edge :=
  find_head_list (graph_edges g).

Definition control_state (n : node) : option nat :=
  match node_label_of n with
  | ControlNode q => Some q
  | CellNode _ => None
  end.

(* ---------------------------------------------------------------------
   磁带编码
   --------------------------------------------------------------------- *)

(* 左侧单元，远 -> 近。base 是当前单元编号。 *)
Fixpoint tape_left (left : list nat) (base : Z) : list ((Z * nat)%type) :=
  match left with
  | [] => []
  | a :: rest => tape_left rest (base - 2) ++ [(base - 2, a)]
  end.

(* 右侧单元，近 -> 远。 *)
Fixpoint tape_right (right : list nat) (base : Z) : list ((Z * nat)%type) :=
  match right with
  | [] => []
  | a :: rest => (base + 2, a) :: tape_right rest (base + 2)
  end.

Definition tape_cells (s : snapshot) : list ((Z * nat)%type) :=
  tape_left (snap_left s) (snap_base s)
  ++ [(snap_base s, snap_head s)]
  ++ tape_right (snap_right s) (snap_base s).

Definition cell_to_node (p : (Z * nat)%type) : node :=
  Node (fst p) (CellNode (snd p)).

Definition control_node (s : snapshot) : node :=
  Node 0 (ControlNode (snap_state s)).

Fixpoint chain_edges_acc (last : Z) (cells : list ((Z * nat)%type)) : list edge :=
  match cells with
  | [] => []
  | (z, _) :: rest => Edge last NextEdge z :: chain_edges_acc z rest
  end.

Definition chain_edges (cells : list ((Z * nat)%type)) : list edge :=
  match cells with
  | [] => []
  | (z, _) :: rest => chain_edges_acc z rest
  end.

Definition encode_config (s : snapshot) : graph :=
  {| graph_nodes := control_node s :: map cell_to_node (tape_cells s);
     graph_edges := chain_edges (tape_cells s) ++ [Edge 0 HeadAtEdge (snap_base s)] |}.

Definition encode_input (m : tm) (x : Input) : graph :=
  encode_config (tm_initial m x).

(* ---------------------------------------------------------------------
   解码（规范编号）
   --------------------------------------------------------------------- *)

Fixpoint labels_before (nodes : list node) (z : Z) : list nat :=
  match nodes with
  | [] => []
  | n :: rest =>
    if Z.eqb (node_id n) z then []
    else
      match node_label_of n with
      | CellNode a => a :: labels_before rest z
      | ControlNode _ => labels_before rest z
      end
  end.

Fixpoint labels_after (nodes : list node) : list nat :=
  match nodes with
  | [] => []
  | n :: rest =>
    match node_label_of n with
    | CellNode a => a :: labels_after rest
    | ControlNode _ => labels_after rest
    end
  end.

Fixpoint labels_from (nodes : list node) (z : Z) : list nat :=
  match nodes with
  | [] => []
  | n :: rest =>
    if Z.eqb (node_id n) z then labels_after rest else labels_from rest z
  end.

Definition decode_config (g : graph) : option snapshot :=
  match find_control g with
  | None => None
  | Some c =>
    match control_state c with
    | None => None
    | Some q =>
      match find_head g with
      | None => None
      | Some h =>
        if Z.eqb (edge_src h) (node_id c) then
          let b := edge_dst h in
          match find_cell g b with
          | None => None
          | Some a =>
            Some {| snap_state := q;
                    snap_left  := rev (labels_before (graph_nodes g) b);
                    snap_head  := a;
                    snap_right := labels_from (graph_nodes g) b;
                    snap_base  := b |}
          end
        else None
      end
    end
  end.

(* ---------------------------------------------------------------------
   图等价

   这里采用“规范编号下的图同构”：节点编号相同、节点标号相同、边集合
   相同。encode_config 与 graph_step 都使用同一套稳定编号，因此不需要
   重命名节点；一般图同构的双射版本见 Iso.v（后续精化）。
   --------------------------------------------------------------------- *)

Definition same_nodes (g1 g2 : graph) : Prop :=
  forall z, find_node g1 z = find_node g2 z.

Definition same_edges (g1 g2 : graph) : Prop :=
  forall e, In e (graph_edges g1) <-> In e (graph_edges g2).

Definition graph_equiv (g1 g2 : graph) : Prop :=
  same_nodes g1 g2 /\ same_edges g1 g2.

Lemma graph_equiv_refl : forall g, graph_equiv g g.
Proof. intros g. unfold graph_equiv, same_nodes, same_edges. split; intros; reflexivity. Qed.
Lemma graph_equiv_sym : forall g1 g2,
  graph_equiv g1 g2 -> graph_equiv g2 g1.
Proof.
  intros g1 g2 [Hn He]. unfold graph_equiv, same_nodes. split.
  - intros z. symmetry. apply Hn.
  - intros e. split; intros H; apply He; assumption.
Qed.

Lemma graph_equiv_trans : forall g1 g2 g3,
  graph_equiv g1 g2 -> graph_equiv g2 g3 -> graph_equiv g1 g3.
Proof.
  intros g1 g2 g3 [Hn12 He12] [Hn23 He23]. unfold graph_equiv, same_nodes. split.
  - intros z. rewrite Hn12. apply Hn23.
  - intros e. split; intros H.
    + apply He23. apply He12. exact H.
    + apply He12. apply He23. exact H.
Qed.

(* ---------------------------------------------------------------------
   合法性

   规范形定义。结构性质（节点唯一、边端点存在、唯一控制/头、磁带线性）
   在 Valid.v 中作为定理证明，而不是塞进定义里当作假设。
   --------------------------------------------------------------------- *)

Definition valid_canonical_graph (g : graph) : Prop :=
  exists s, g = encode_config s /\ valid_tm_config s.

Lemma encode_config_canonical : forall s,
  valid_tm_config s -> valid_canonical_graph (encode_config s).
Proof. intros s H. exists s. split; [reflexivity|exact H]. Qed.

Lemma valid_canonical_equiv_encode : forall g,
  valid_canonical_graph g -> exists s, graph_equiv g (encode_config s).
Proof.
  intros g [s [E _]]. exists s. subst. apply graph_equiv_refl.
Qed.
