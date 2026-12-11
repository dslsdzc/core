(* =====================================================================
   CoreHDFGRefinement.v — 与 Core 实际 HDFG 的连接（精确接口）

   本文件不声称 Core 编译器实现已经精化。它做两件事：
   1. 用实际 HDFG 的字段（opcode、src/dest、region、Data/State/Error 边）
      建立抽象数据面；
   2. 用显式的 tape-fragment marking 把 HDFG 投影为理论图，并把
      regions、cn_region、未标记节点、全部原始边完整保留在投影记录里。

   关键修正：
   - 不再用人为的 CoreControl/CoreCell 作为 HDFG 节点类型；
   - 不再遇到“不可识别节点”就返回 None；
   - 不再丢弃 regions / cn_region；
   - 模拟义务使用关系 R 和 graph_steps：
       R(c,g) ∧ CoreStep(c,c') -> ∃g'. GraphSteps(g,g') ∧ R(c',g')
   - 反向模拟义务也单独给出。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphFacts GraphRewrite Simulation.
From CoreGraphRice Require Import PathValidity.
Import ListNotations.
Local Open Scope nat_scope.

(* ---------------------------------------------------------------------
   实际 HDFG 的抽象数据面
   --------------------------------------------------------------------- *)

Inductive core_edge_kind :=
| CoreData
| CoreState
| CoreError.

Record core_node := CoreNode {
  cn_id      : nat;
  cn_opcode  : nat;
  cn_dest    : option nat;
  cn_src1    : option nat;
  cn_src2    : option nat;
  cn_src3    : option nat;
  cn_region  : option nat;
  cn_type    : option nat;
  cn_aux     : nat
}.

Record core_edge := CoreEdge {
  ce_src  : nat;
  ce_dst  : nat;
  ce_kind : core_edge_kind
}.

Record core_region := CoreRegion {
  cr_id     : nat;
  cr_parent : option nat;
  cr_enter  : nat;
  cr_exit   : option nat
}.

Record core_hdfg := CoreHDFG {
  ch_nodes   : list core_node;
  ch_edges   : list core_edge;
  ch_regions : list core_region
}.

(* ---------------------------------------------------------------------
   tape fragment marking

   实际 HDFG 没有“ControlNode / CellNode”这种节点类型。哪些节点属于
   控制/磁带片段，需要由经过验证的 pass 给出。这里把该 pass 的结果显式
   记为 marking；它不是 HDFG 的替代品，而是投影的输入。
   --------------------------------------------------------------------- *)

Record fragment_marking := FragmentMarking {
  fm_control   : list (nat * nat);  (* 节点 id -> 控制状态 *)
  fm_cells     : list (nat * nat);  (* 节点 id -> 单元符号 *)
  fm_next      : list (nat * nat);  (* 单元 id -> 后继单元 id *)
  fm_head_ctrl : nat;               (* 控制节点 id *)
  fm_head_cell : nat                (* 当前单元 id *)
}.

Fixpoint find_core_node (id : nat) (nodes : list core_node) : option core_node :=
  match nodes with
  | [] => None
  | n :: rest => if Nat.eqb id (cn_id n) then Some n else find_core_node id rest
  end.

Definition marked_node_exists (c : core_hdfg) (id : nat) : Prop :=
  exists n, In n (ch_nodes c) /\ cn_id n = id.

Definition marking_ids_control (m : fragment_marking) : list nat :=
  map fst (fm_control m).

Definition marking_ids_cells (m : fragment_marking) : list nat :=
  map fst (fm_cells m).

Definition fragment_marking_wellformed (c : core_hdfg) (m : fragment_marking) : Prop :=
  (forall id st, In (id, st) (fm_control m) -> marked_node_exists c id) /\
  (forall id a, In (id, a) (fm_cells m) -> marked_node_exists c id) /\
  NoDup (marking_ids_control m) /\
  NoDup (marking_ids_cells m) /\
  (forall id, In id (marking_ids_control m) -> ~ In id (marking_ids_cells m)) /\
  In (fm_head_ctrl m) (marking_ids_control m) /\
  In (fm_head_cell m) (marking_ids_cells m) /\
  (forall a b, In (a, b) (fm_next m) ->
     In a (marking_ids_cells m) /\ In b (marking_ids_cells m)).

(* ---------------------------------------------------------------------
   投影结果：形式图 + 完整 HDFG 数据
   --------------------------------------------------------------------- *)

Record formal_projection := FormalProjection {
  fp_graph        : graph;
  fp_core_nodes   : list core_node;      (* 全部原始节点，包括 opaque *)
  fp_core_edges   : list core_edge;      (* 全部原始边，保留 Data/State/Error *)
  fp_regions      : list core_region;    (* 全部 region *)
  fp_node_regions : list (Z * option nat); (* marked 节点的 cn_region *)
  fp_control      : nat;
  fp_head         : nat
}.

Fixpoint build_formal_nodes (mark : list (nat * nat)) (is_control : bool)
    (nodes : list core_node) : option (list node) :=
  match mark with
  | [] => Some []
  | (id, v) :: rest =>
    match find_core_node id nodes with
    | None => None
    | Some _ =>
      match build_formal_nodes rest is_control nodes with
      | None => None
      | Some l =>
        Some (Node (Z.of_nat id)
                (if is_control then ControlNode v else CellNode v) :: l)
      end
    end
  end.

Definition formal_nodes (c : core_hdfg) (m : fragment_marking) : option (list node) :=
  match build_formal_nodes (fm_control m) true (ch_nodes c) with
  | None => None
  | Some cs =>
    match build_formal_nodes (fm_cells m) false (ch_nodes c) with
    | None => None
    | Some ds => Some (cs ++ ds)
    end
  end.

Definition formal_edges (m : fragment_marking) : list edge :=
  map (fun p => Edge (Z.of_nat (fst p)) NextEdge (Z.of_nat (snd p))) (fm_next m)
  ++ [Edge (Z.of_nat (fm_head_ctrl m)) HeadAtEdge (Z.of_nat (fm_head_cell m))].

Definition node_region_entries (c : core_hdfg) (m : fragment_marking) : list (Z * option nat) :=
  map (fun id =>
         match find_core_node id (ch_nodes c) with
         | Some n => (Z.of_nat id, cn_region n)
         | None => (Z.of_nat id, None)
         end)
      (marking_ids_control m ++ marking_ids_cells m).

(* 投影函数只会在“marked 节点不存在”时返回 None；opaque 节点、未标记边、
   region 全部保留在投影记录中。 *)
Definition core_to_formal_graph (c : core_hdfg) (m : fragment_marking)
    : option formal_projection :=
  match formal_nodes c m with
  | None => None
  | Some ns =>
    Some {| fp_graph        := {| graph_nodes := ns; graph_edges := formal_edges m |};
            fp_core_nodes   := ch_nodes c;
            fp_core_edges   := ch_edges c;
            fp_regions      := ch_regions c;
            fp_node_regions := node_region_entries c m;
            fp_control      := fm_head_ctrl m;
            fp_head         := fm_head_cell m |}
  end.

(* 兼容旧名字：只取形式图部分。 *)
Definition core_to_formal_graph_only (c : core_hdfg) (m : fragment_marking)
    : option graph :=
  option_map fp_graph (core_to_formal_graph c m).

(* The lossless projection is useful for diagnostics even for a bad marking.
   This separate entry point admits only canonical tape paths, without
   rebuilding or discarding any projection data. *)
Definition projected_cell (n : node) : Z * nat :=
  (node_id n,
   match node_label_of n with CellNode a => a | ControlNode _ => 0 end).

Local Definition projection_node_eq_dec :
  forall a b : node, {a = b} + {a <> b}.
Proof. repeat decide equality. Defined.

Local Definition projection_edge_eq_dec :
  forall a b : edge, {a = b} + {a <> b}.
Proof. repeat decide equality. Defined.

Local Fixpoint projection_nodup_dec (ids : list Z) :
  {NoDup ids} + {~ NoDup ids}.
Proof.
  destruct ids as [| id ids].
  - left. constructor.
  - destruct (in_dec Z.eq_dec id ids) as [Hin | Hnotin].
    + right. intro H. inversion H. contradiction.
    + destruct (projection_nodup_dec ids) as [Hunique | Hduplicate].
      * left. now constructor.
      * right. intro H. inversion H. contradiction.
Defined.

Definition projected_path_witness (g : graph) : {valid_graph g} + {True}.
Proof.
  destruct g as [nodes edges].
  destruct nodes as [| [id lbl] nodes]; [right; exact I|].
  destruct lbl as [q | a]; [|right; exact I].
  destruct (find_head_list edges) as [e |]; [|right; exact I].
  pose (head := edge_dst e).
  pose (cells := map projected_cell nodes).
  destruct (list_eq_dec projection_node_eq_dec nodes (map cell_to_node cells))
    as [Hnodes | _]; [|right; exact I].
  destruct (list_eq_dec projection_edge_eq_dec edges
    (chain_edges cells ++ [Edge id HeadAtEdge head])) as [Hedges | _];
    [|right; exact I].
  destruct (in_dec Z.eq_dec head (map fst cells)) as [Hhead | _];
    [|right; exact I].
  destruct (projection_nodup_dec (map fst cells)) as [Hunique | _];
    [|right; exact I].
  destruct (in_dec Z.eq_dec id (map fst cells)) as [_ | Hdisjoint];
    [right; exact I|].
  left. unfold valid_graph, valid_path_graph.
  exists (Node id (ControlNode q)), cells, head.
  simpl. repeat split; try assumption; try exact I.
  now rewrite Hnodes.
Defined.

Definition checked_core_to_formal_graph (c : core_hdfg) (m : fragment_marking)
    : option formal_projection :=
  match core_to_formal_graph c m with
  | None => None
  | Some proj =>
      match projected_path_witness (fp_graph proj) with
      | left _ => Some proj
      | right _ => None
      end
  end.

Theorem checked_core_to_formal_graph_sound : forall c m proj,
  checked_core_to_formal_graph c m = Some proj ->
  core_to_formal_graph c m = Some proj /\ valid_graph (fp_graph proj).
Proof.
  intros c m proj. unfold checked_core_to_formal_graph.
  destruct (core_to_formal_graph c m) as [raw |] eqn:Hraw; [|discriminate].
  destruct (projected_path_witness (fp_graph raw)); [|discriminate].
  intros H. injection H as <-. split; [reflexivity | assumption].
Qed.

Lemma projected_cells_roundtrip : forall cells,
  map projected_cell (map cell_to_node cells) = cells.
Proof.
  induction cells as [|[id a] rest IH]; simpl; [reflexivity|now rewrite IH].
Qed.

Lemma projected_path_witness_complete : forall g,
  valid_graph g ->
  exists witness, projected_path_witness g = left witness.
Proof.
  intros [nodes edges] [ctrl [cells [head [Nodes [Edges [Ctrl [Head [Unique Disjoint]]]]]]]].
  destruct ctrl as [id [q|a]]; [|contradiction].
  simpl in Nodes, Edges, Disjoint. subst nodes edges.
  assert (Find : find_head_list (chain_edges cells ++ [Edge id HeadAtEdge head]) =
    Some (Edge id HeadAtEdge head)).
  { apply find_head_chain_append. reflexivity. }
  unfold projected_path_witness. rewrite Find. simpl.
  rewrite projected_cells_roundtrip.
  destruct (list_eq_dec projection_node_eq_dec
    (map cell_to_node cells) (map cell_to_node cells)); [|contradiction].
  destruct (list_eq_dec projection_edge_eq_dec
    (chain_edges cells ++ [Edge id HeadAtEdge head])
    (chain_edges cells ++ [Edge id HeadAtEdge head])); [|contradiction].
  destruct (in_dec Z.eq_dec head (map fst cells)); [|contradiction].
  destruct (projection_nodup_dec (map fst cells)); [|contradiction].
  destruct (in_dec Z.eq_dec id (map fst cells)); [contradiction|].
  eexists. reflexivity.
Qed.

Theorem checked_core_to_formal_graph_iff : forall c m proj,
  checked_core_to_formal_graph c m = Some proj <->
  core_to_formal_graph c m = Some proj /\ valid_graph (fp_graph proj).
Proof.
  intros c m proj. split; [apply checked_core_to_formal_graph_sound|].
  intros [Raw Valid]. unfold checked_core_to_formal_graph. rewrite Raw.
  destruct (projected_path_witness_complete _ Valid) as [w E].
  now rewrite E.
Qed.

(* 原始 Data/State/Error 边始终完整保留，不并入 Next/Head。 *)
Definition core_annotations (c : core_hdfg) : list core_edge := ch_edges c.

(* ---------------------------------------------------------------------
   精化关系 R 与模拟义务
   --------------------------------------------------------------------- *)

Definition core_graph_rel
    (p : graph_program) (c : core_hdfg) (g : graph) : Prop :=
  exists m proj,
    fragment_marking_wellformed c m /\
    core_to_formal_graph c m = Some proj /\
    fp_graph proj = g.

(* 正向模拟：Core 一步可以被若干图步（含 0 步）跟随。 *)
Definition forward_simulation
    (core_step : core_hdfg -> core_hdfg -> Prop) : Prop :=
  forall p c c' g,
    core_step c c' ->
    core_graph_rel p c g ->
    exists g',
      graph_steps p g g' /\ core_graph_rel p c' g'.

(* 反向模拟：Core 的后继状态可以从某个相关的前驱图到达。 *)
Definition backward_simulation
    (core_step : core_hdfg -> core_hdfg -> Prop) : Prop :=
  forall p c c' g',
    core_step c c' ->
    core_graph_rel p c' g' ->
    exists g,
      core_graph_rel p c g /\ graph_steps p g g'.

Record RefinementObligations
    (core_step : core_hdfg -> core_hdfg -> Prop) : Type := {
  obligation_forward : forward_simulation core_step;
  obligation_backward : backward_simulation core_step
}.

(* 这些义务尚未由 dataflow.cr / ccr_lower.cr 的形式 step 关系证明。
   本文件只固定接口，不提供 RefinementObligations 的 inhabitant。 *)

(* ---------------------------------------------------------------------
   一个小例子：opaque 节点、Data/State 边、region 都被保留
   --------------------------------------------------------------------- *)

Definition example_core : core_hdfg :=
  {| ch_nodes :=
       [ {| cn_id := 10; cn_opcode := 1; cn_dest := Some 20; cn_src1 := None;
            cn_src2 := None; cn_src3 := None; cn_region := Some 0;
            cn_type := None; cn_aux := 0 |};
         {| cn_id := 11; cn_opcode := 2; cn_dest := Some 21; cn_src1 := Some 20;
            cn_src2 := None; cn_src3 := None; cn_region := Some 0;
            cn_type := None; cn_aux := 0 |};
         {| cn_id := 12; cn_opcode := 99; cn_dest := None; cn_src1 := None;
            cn_src2 := None; cn_src3 := None; cn_region := None;
            cn_type := None; cn_aux := 0 |} ];
     ch_edges :=
       [ {| ce_src := 10; ce_dst := 11; ce_kind := CoreData |};
         {| ce_src := 11; ce_dst := 12; ce_kind := CoreState |};
         {| ce_src := 12; ce_dst := 10; ce_kind := CoreError |} ];
     ch_regions :=
       [ {| cr_id := 0; cr_parent := None; cr_enter := 0; cr_exit := Some 2 |} ] |}.

Definition example_marking : fragment_marking :=
  {| fm_control := [(10, 0%nat)];
     fm_cells := [(11, 0%nat); (12, 1%nat)];
     fm_next := [(11, 12)];
     fm_head_ctrl := 10;
     fm_head_cell := 11 |}.

Example checked_projection_accepts_path :
  checked_core_to_formal_graph example_core example_marking =
  core_to_formal_graph example_core example_marking.
Proof. vm_compute. reflexivity. Qed.

Definition example_cyclic_marking : fragment_marking :=
  FragmentMarking [(10, 0%nat)] [(11, 0%nat); (12, 1%nat)]
    [(11, 12); (12, 11)] 10 11.

Example checked_projection_rejects_cycle :
  checked_core_to_formal_graph example_core example_cyclic_marking = None.
Proof. vm_compute. reflexivity. Qed.

Definition example_multiple_controls : fragment_marking :=
  FragmentMarking [(10, 0%nat); (12, 1%nat)] [(11, 0%nat)] [] 10 11.

Example checked_projection_rejects_multiple_controls :
  checked_core_to_formal_graph example_core example_multiple_controls = None.
Proof. vm_compute. reflexivity. Qed.

Definition example_duplicate_cell : fragment_marking :=
  FragmentMarking [(10, 0%nat)] [(11, 0%nat); (12, 1%nat); (11, 0%nat)]
    [(11, 12); (12, 11)] 10 11.

Example checked_projection_rejects_duplicate_cell :
  checked_core_to_formal_graph example_core example_duplicate_cell = None.
Proof. vm_compute. reflexivity. Qed.

Example example_projection :
  exists proj,
    core_to_formal_graph example_core example_marking = Some proj /\
    fp_regions proj = ch_regions example_core /\
    fp_core_edges proj = ch_edges example_core.
Proof.
  eexists. split; [reflexivity|]. split; reflexivity.
Qed.

(* 投影不会丢掉任何原始节点、边或 region；它只是为形式图选出一个
   marked 片段。 *)
Lemma core_to_formal_graph_preserves_data : forall c m proj,
  core_to_formal_graph c m = Some proj ->
  fp_core_nodes proj = ch_nodes c /\
  fp_core_edges proj = ch_edges c /\
  fp_regions proj = ch_regions c.
Proof.
  intros c m proj H. unfold core_to_formal_graph in H.
  destruct (formal_nodes c m) eqn:E; [|discriminate].
  injection H as Hproj. subst proj. simpl. auto.
Qed.

Lemma core_to_formal_graph_preserves_regions : forall c m proj,
  core_to_formal_graph c m = Some proj ->
  fp_regions proj = ch_regions c.
Proof.
  intros. apply core_to_formal_graph_preserves_data in H. tauto.
Qed.

Lemma core_to_formal_graph_preserves_annotations : forall c m proj,
  core_to_formal_graph c m = Some proj ->
  core_annotations c = fp_core_edges proj.
Proof.
  intros. apply core_to_formal_graph_preserves_data in H.
  destruct H as [_ [Hedges _]]. unfold core_annotations. symmetry. exact Hedges.
Qed.
