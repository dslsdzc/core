(* =====================================================================
   GraphStepPreservation.v — 边查找 graph_step 保持结构路径图

   目标：
     valid_graph g -> graph_step p g = Some g' -> valid_graph g'

   graph_step 沿 NextEdge / 前驱边查找；越界时用 fresh_right/fresh_left
   选择未占用的节点编号。因此对任意编号的结构路径图都成立。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphFacts GraphRewrite
                                        Simulation PathValidity.
Import ListNotations.
Open Scope Z_scope.

(* ---------------------------------------------------------------------
   基础辅助引理
   --------------------------------------------------------------------- *)

Lemma In_split : forall (A : Type) (x : A) (l : list A),
  In x l -> exists l1 l2, l = l1 ++ x :: l2.
Proof.
  intros A x l. induction l as [| a rest IH]; intros Hin.
  - inversion Hin.
  - destruct Hin as [-> | Hin].
    + exists [], rest. reflexivity.
    + destruct (IH Hin) as [l1 [l2 H]].
      exists (a :: l1), l2. simpl. rewrite H. reflexivity.
Qed.

Lemma map_fst_set_assocZ : forall cells z b,
  map fst (set_assocZ z b cells) = map fst cells.
Proof.
  induction cells as [| [z' a] rest IH]; intros z b.
  - reflexivity.
  - simpl. destruct (Z.eqb z z'); simpl.
    + reflexivity.
    + rewrite IH. reflexivity.
Qed.

Lemma nodup_set_assocZ : forall cells z b,
  NoDup (map fst cells) -> NoDup (map fst (set_assocZ z b cells)).
Proof.
  intros. rewrite map_fst_set_assocZ. exact H.
Qed.

Lemma notin_set_assocZ : forall cells x z b,
  ~ In x (map fst cells) -> ~ In x (map fst (set_assocZ z b cells)).
Proof.
  intros. rewrite map_fst_set_assocZ. exact H.
Qed.

Lemma nodup_split_notin : forall (cells left : list ((Z * nat)%type)) (z : Z) (a : nat) (right : list ((Z * nat)%type)),
  cells = left ++ (z, a) :: right ->
  NoDup (map fst cells) ->
  ~ In z (map fst left) /\ ~ In z (map fst right).
Proof.
  intros cells left z a right Hcells Hnodup.
  rewrite Hcells in Hnodup.
  rewrite map_app in Hnodup. simpl in Hnodup.
  pose proof (NoDup_remove_2 _ _ z Hnodup) as Hnot.
  split; intro Hin; apply Hnot; apply in_app_iff.
  - left. exact Hin.
  - right. exact Hin.
Qed.

Lemma find_cell_map_cells : forall cells z a edges,
  NoDup (map fst cells) ->
  In (z, a) cells ->
  find_cell {| graph_nodes := map cell_to_node cells; graph_edges := edges |} z = Some a.
Proof.
  induction cells as [| [z' a'] rest IH]; intros z a edges Hnodup Hin.
  - inversion Hin.
  - simpl in Hin. destruct Hin as [Heq | Hin].
    + inversion Heq. subst z' a'.
      unfold find_cell, find_node. simpl. rewrite Z.eqb_refl. reflexivity.
    + assert (Hnz : Z.eqb z z' = false).
      { apply Z.eqb_neq. intro E. subst z'.
        apply NoDup_cons_iff in Hnodup. destruct Hnodup as [Hnot _].
        apply Hnot. apply in_map_iff. exists (z, a). split; [reflexivity|exact Hin]. }
      unfold find_cell, find_node. simpl. rewrite Hnz.
      apply (IH z a edges).
      * apply NoDup_cons_iff in Hnodup. tauto.
      * exact Hin.
Qed.

Lemma find_cell_control_cons : forall ctrl cells edges z,
  z <> node_id ctrl ->
  find_cell {| graph_nodes := ctrl :: map cell_to_node cells; graph_edges := edges |} z =
  find_cell {| graph_nodes := map cell_to_node cells; graph_edges := edges |} z.
Proof.
  intros. unfold find_cell, find_node. simpl.
  destruct (Z.eqb z (node_id ctrl)) eqn:E.
  - apply Z.eqb_eq in E. contradiction.
  - reflexivity.
Qed.

Lemma find_control_path : forall ctrl cells edges,
  (match node_label_of ctrl with ControlNode _ => True | CellNode _ => False end) ->
  find_control {| graph_nodes := ctrl :: map cell_to_node cells; graph_edges := edges |} = Some ctrl.
Proof.
  intros. unfold find_control, find_control_list. simpl.
  destruct (node_label_of ctrl) eqn:E; [reflexivity|simpl in H; contradiction].
Qed.

Lemma find_head_path : forall ctrl cells head,
  find_head {| graph_nodes := ctrl :: map cell_to_node cells;
               graph_edges := chain_edges cells ++
                              [Edge (node_id ctrl) HeadAtEdge head] |} =
  Some (Edge (node_id ctrl) HeadAtEdge head).
Proof.
  intros. unfold find_head.
  apply find_head_chain_append. reflexivity.
Qed.

Lemma find_cell_path : forall ctrl cells head a,
  (match node_label_of ctrl with ControlNode _ => True | CellNode _ => False end) ->
  NoDup (map fst cells) ->
  In (head, a) cells ->
  node_id ctrl <> head ->
  find_cell {| graph_nodes := ctrl :: map cell_to_node cells;
               graph_edges := chain_edges cells ++
                              [Edge (node_id ctrl) HeadAtEdge head] |} head = Some a.
Proof.
  intros. rewrite find_cell_control_cons.
  - apply find_cell_map_cells; assumption.
  - intro E. apply H2. symmetry. exact E.
Qed.

Lemma set_control_path : forall ctrl cells edges q,
  (match node_label_of ctrl with ControlNode _ => True | CellNode _ => False end) ->
  set_control {| graph_nodes := ctrl :: map cell_to_node cells; graph_edges := edges |} q =
  {| graph_nodes := Node (node_id ctrl) (ControlNode q) :: map cell_to_node cells;
     graph_edges := edges |}.
Proof.
  intros. unfold set_control. simpl.
  rewrite map_set_control_cells.
  unfold set_control_node.
  destruct (node_label_of ctrl) eqn:E; [reflexivity|simpl in H; contradiction].
Qed.

Lemma set_cell_path : forall ctrl cells edges z b,
  (match node_label_of ctrl with ControlNode _ => True | CellNode _ => False end) ->
  set_cell {| graph_nodes := ctrl :: map cell_to_node cells; graph_edges := edges |} z b =
  {| graph_nodes := ctrl :: map cell_to_node (set_assocZ z b cells);
     graph_edges := edges |}.
Proof.
  intros. unfold set_cell. simpl.
  destruct (node_label_of ctrl) eqn:E; [|simpl in H; contradiction].
  simpl. rewrite set_cell_nodes_cells. reflexivity.
Qed.

Lemma move_head_path : forall ctrl cells oldhead dst,
  move_head {| graph_nodes := ctrl :: map cell_to_node cells;
               graph_edges := chain_edges cells ++
                              [Edge (node_id ctrl) HeadAtEdge oldhead] |}
            (node_id ctrl) dst =
  {| graph_nodes := ctrl :: map cell_to_node cells;
     graph_edges := chain_edges cells ++
                    [Edge (node_id ctrl) HeadAtEdge dst] |}.
Proof.
  intros. unfold move_head. simpl.
  rewrite filter_is_next_app_head. reflexivity.
Qed.

Lemma find_next_path : forall ctrl cells head a left right,
  cells = left ++ (head, a) :: right ->
  NoDup (map fst cells) ->
  find_next {| graph_nodes := ctrl :: map cell_to_node cells;
               graph_edges := chain_edges cells ++
                              [Edge (node_id ctrl) HeadAtEdge head] |} head =
  match right with
  | [] => None
  | (z, _) :: _ => Some z
  end.
Proof.
  intros ctrl cells head a left right Hcells Hnodup.
  destruct (nodup_split_notin cells left head a right Hcells Hnodup) as [HnotL HnotR].
  unfold find_next. simpl.
  rewrite find_next_edges_app.
  rewrite find_next_edges_head.
  rewrite Hcells.
  rewrite find_next_edges_chain_mid with (left := left) (right := right).
  - destruct right as [| p rs].
    + reflexivity.
    + destruct p as [z b]. simpl. reflexivity.
  - intros z b Hin E. subst z. apply HnotL.
    apply in_map_iff. exists (head, b). split; [reflexivity|exact Hin].
Qed.

Lemma find_prev_path : forall ctrl cells head a left right,
  cells = left ++ (head, a) :: right ->
  NoDup (map fst cells) ->
  find_prev {| graph_nodes := ctrl :: map cell_to_node cells;
               graph_edges := chain_edges cells ++
                              [Edge (node_id ctrl) HeadAtEdge head] |} head =
  match left with
  | [] => None
  | _ => Some (last_id_any left)
  end.
Proof.
  intros ctrl cells head a left right Hcells Hnodup.
  destruct (nodup_split_notin cells left head a right Hcells Hnodup) as [HnotL HnotR].
  unfold find_prev. simpl.
  rewrite find_prev_edges_app.
  rewrite find_prev_edges_head.
  rewrite Hcells.
  rewrite find_prev_edges_chain_mid with (left := left) (right := right).
  - destruct left as [| p rs].
    + reflexivity.
    + destruct p as [z b]. simpl. reflexivity.
  - intros z b Hin E. subst z. apply HnotL.
    apply in_map_iff. exists (head, b). split; [reflexivity|exact Hin].
  - intros z b Hin E. subst z. apply HnotR.
    apply in_map_iff. exists (head, b). split; [reflexivity|exact Hin].
Qed.

Lemma insert_after_head : forall ctrl cells new,
  insert_after (node_id ctrl) new (ctrl :: map cell_to_node cells) =
  ctrl :: new :: map cell_to_node cells.
Proof.
  intros. simpl. rewrite Z.eqb_refl. reflexivity.
Qed.

Lemma extend_right_path : forall ctrl cells oldhead fresh,
  cells <> [] ->
  last_id_any cells = oldhead ->
  extend_right {| graph_nodes := ctrl :: map cell_to_node cells;
                  graph_edges := chain_edges cells ++
                                 [Edge (node_id ctrl) HeadAtEdge oldhead] |}
               (node_id ctrl) oldhead fresh =
  {| graph_nodes := ctrl :: map cell_to_node (cells ++ [(fresh, 0%nat)]);
     graph_edges := chain_edges (cells ++ [(fresh, 0%nat)]) ++
                    [Edge (node_id ctrl) HeadAtEdge fresh] |}.
Proof.
  intros. unfold extend_right. simpl.
  rewrite map_cell_snoc.
  rewrite filter_is_next_app_head.
  rewrite chain_edges_snoc; [|exact H].
  rewrite H0. rewrite app_single_single. reflexivity.
Qed.

Lemma extend_left_path : forall ctrl cells oldhead a right fresh,
  cells = (oldhead, a) :: right ->
  extend_left {| graph_nodes := ctrl :: map cell_to_node cells;
                 graph_edges := chain_edges cells ++
                                [Edge (node_id ctrl) HeadAtEdge oldhead] |}
              (node_id ctrl) oldhead fresh =
  {| graph_nodes := ctrl :: map cell_to_node ((fresh, 0%nat) :: cells);
     graph_edges := chain_edges ((fresh, 0%nat) :: cells) ++
                    [Edge (node_id ctrl) HeadAtEdge fresh] |}.
Proof.
  intros. unfold extend_left. simpl. rewrite Z.eqb_refl.
  rewrite filter_is_next_app_head.
  rewrite H. simpl. reflexivity.
Qed.

Lemma find_node_map_cells_some : forall (cells : list ((Z * nat)%type)) (z : Z) (a : nat),
  NoDup (map fst cells) ->
  In (z, a) cells ->
  find_node_list z (map cell_to_node cells) = Some (Node z (CellNode a)).
Proof.
  induction cells as [| [z' a'] rest IH]; intros z a Hnodup Hin.
  - inversion Hin.
  - simpl in Hin. destruct Hin as [Heq | Hin].
    + inversion Heq. subst z' a'. simpl. rewrite Z.eqb_refl. reflexivity.
    + simpl. destruct (Z.eqb z z') eqn:E.
      * apply Z.eqb_eq in E. subst z'.
        apply NoDup_cons_iff in Hnodup. destruct Hnodup as [Hnot _].
        exfalso. apply Hnot. apply in_map_iff. exists (z, a). split; [reflexivity|exact Hin].
      * apply IH.
        -- apply NoDup_cons_iff in Hnodup. tauto.
        -- exact Hin.
Qed.

Lemma find_node_none_not_in : forall (ctrl : node) (cells : list ((Z * nat)%type)) edges (z : Z),
  NoDup (map fst cells) ->
  find_node {| graph_nodes := ctrl :: map cell_to_node cells; graph_edges := edges |} z = None ->
  z <> node_id ctrl /\ forall a, ~ In (z, a) cells.
Proof.
  intros ctrl cells edges z Hnodup H.
  unfold find_node in H. simpl in H.
  destruct (Z.eqb z (node_id ctrl)) eqn:E.
  - discriminate.
  - split.
    + apply Z.eqb_neq in E. exact E.
    + intros a Hin. rewrite (find_node_map_cells_some cells z a Hnodup Hin) in H. discriminate.
Qed.

Lemma nodup_snoc : forall (ids : list Z) (x : Z),
  NoDup ids -> ~ In x ids -> NoDup (ids ++ [x]).
Proof.
  intros. apply NoDup_app.
  - exact H.
  - constructor; [intro Hx; inversion Hx|constructor].
  - intros y Hy Hx. simpl in Hx. destruct Hx as [->|[]]. exact (H0 Hy).
Qed.

Lemma notin_snoc : forall (ids : list Z) (x c : Z),
  ~ In c ids -> c <> x -> ~ In c (ids ++ [x]).
Proof.
  intros. intro Hin. apply in_app_or in Hin. destruct Hin as [Hin | Hin].
  - exact (H Hin).
  - simpl in Hin. destruct Hin as [Heq|[]]. exact (H0 (eq_sym Heq)).
Qed.

Lemma find_next_irrel : forall g1 g2 z,
  graph_edges g1 = graph_edges g2 ->
  find_next g1 z = find_next g2 z.
Proof. intros. unfold find_next. rewrite H. reflexivity. Qed.

Lemma find_prev_irrel : forall g1 g2 z,
  graph_edges g1 = graph_edges g2 ->
  find_prev g1 z = find_prev g2 z.
Proof. intros. unfold find_prev. rewrite H. reflexivity. Qed.

Lemma last_id_any_In : forall (left : list ((Z * nat)%type)),
  left <> [] -> In (last_id_any left) (map fst left).
Proof.
  induction left as [| [z a] rest IH]; intros Hne.
  - contradiction.
  - destruct rest as [| [z' a'] rest'].
    + simpl. left. reflexivity.
    + simpl. right. apply IH. discriminate.
Qed.

(* 下面的查找/更新/扩展引理用于主定理 graph_step_preserves_valid。 *)
Definition graph_step_preserves_valid_statement : Prop :=
  forall p g g',
    valid_graph g ->
    graph_step p g = Some g' ->
    valid_graph g'.


Lemma find_next_path_any : forall (g : graph) (cells left right : list ((Z * nat)%type))
    (head src : Z) (a : nat),
  graph_edges g = chain_edges cells ++ [Edge src HeadAtEdge head] ->
  cells = left ++ (head, a) :: right ->
  NoDup (map fst cells) ->
  find_next g head =
  match right with
  | [] => None
  | (z, _) :: _ => Some z
  end.
Proof.
  intros g cells left right head src a Hedges Hcells Hnodup.
  destruct (nodup_split_notin cells left head a right Hcells Hnodup) as [HnotL HnotR].
  unfold find_next. rewrite Hedges. simpl.
  rewrite find_next_edges_app.
  rewrite find_next_edges_head.
  rewrite Hcells.
  rewrite find_next_edges_chain_mid with (left := left) (right := right).
  - destruct right as [| p rs].
    + reflexivity.
    + destruct p as [z b]. simpl. reflexivity.
  - intros z b Hin E. subst z. apply HnotL.
    apply in_map_iff. exists (head, b). split; [reflexivity|exact Hin].
Qed.

Lemma find_prev_path_any : forall (g : graph) (cells left right : list ((Z * nat)%type))
    (head src : Z) (a : nat),
  graph_edges g = chain_edges cells ++ [Edge src HeadAtEdge head] ->
  cells = left ++ (head, a) :: right ->
  NoDup (map fst cells) ->
  find_prev g head =
  match left with
  | [] => None
  | _ => Some (last_id_any left)
  end.
Proof.
  intros g cells left right head src a Hedges Hcells Hnodup.
  destruct (nodup_split_notin cells left head a right Hcells Hnodup) as [HnotL HnotR].
  unfold find_prev. rewrite Hedges. simpl.
  rewrite find_prev_edges_app.
  rewrite find_prev_edges_head.
  rewrite Hcells.
  rewrite find_prev_edges_chain_mid with (left := left) (right := right).
  - destruct left as [| p rs].
    + reflexivity.
    + destruct p as [z b]. simpl. reflexivity.
  - intros z b Hin E. subst z. apply HnotL.
    apply in_map_iff. exists (head, b). split; [reflexivity|exact Hin].
  - intros z b Hin E. subst z. apply HnotR.
    apply in_map_iff. exists (head, b). split; [reflexivity|exact Hin].
Qed.

Lemma in_ids_of_in_pair : forall (cells : list ((Z * nat)%type)) z a,
  In (z, a) cells -> In z (map fst cells).
Proof.
  intros. apply in_map_iff. exists (z, a). split; [reflexivity|exact H].
Qed.

Lemma notin_ids_no_pair : forall (cells : list ((Z * nat)%type)) z,
  (forall a, ~ In (z, a) cells) -> ~ In z (map fst cells).
Proof.
  intros cells z H Hin. apply in_map_iff in Hin.
  destruct Hin as [[z' a] [Hz' Hin']]. simpl in Hz'. subst z'.
  exact (H a Hin').
Qed.

Lemma last_id_any_snoc : forall (l : list ((Z * nat)%type)) z a,
  last_id_any (l ++ [(z, a)]) = z.
Proof. intros. apply last_id_any_app_single. Qed.

Fixpoint last_id_list (ids : list Z) : Z :=
  match ids with
  | [] => 0
  | [z] => z
  | _ :: rest => last_id_list rest
  end.

Lemma last_id_map : forall (cells : list ((Z * nat)%type)) z,
  last_id z cells = last_id_list (z :: map fst cells).
Proof.
  induction cells as [| [z' a] rest IH]; intros z.
  - reflexivity.
  - simpl. apply IH.
Qed.

Lemma last_id_any_map : forall (cells : list ((Z * nat)%type)),
  last_id_any cells = last_id_list (map fst cells).
Proof.
  intros [| [z a] rest].
  - reflexivity.
  - simpl. apply last_id_map.
Qed.

Lemma last_id_any_set_assocZ : forall (cells : list ((Z * nat)%type)) z b,
  last_id_any (set_assocZ z b cells) = last_id_any cells.
Proof.
  intros. rewrite last_id_any_map, last_id_any_map.
  rewrite map_fst_set_assocZ. reflexivity.
Qed.

(* ---------------------------------------------------------------------
   主定理
   --------------------------------------------------------------------- *)

Lemma valid_path_of_parts : forall (g : graph) ctrl cells head,
  graph_nodes g = ctrl :: map cell_to_node cells ->
  graph_edges g = chain_edges cells ++ [Edge (node_id ctrl) HeadAtEdge head] ->
  (match node_label_of ctrl with ControlNode _ => True | CellNode _ => False end) ->
  In head (map fst cells) ->
  NoDup (map fst cells) ->
  ~ In (node_id ctrl) (map fst cells) ->
  valid_graph g.
Proof.
  intros. unfold valid_graph, valid_path_graph.
  exists ctrl, cells, head. repeat split; auto.
Qed.


(* 变体：头边的源 id 与节点记录分开传入，便于和 graph_step 的
   (node_id ctrl) 参数直接对齐。 *)
Lemma move_head_path_src : forall ctrl cells src oldhead dst,
  move_head {| graph_nodes := ctrl :: map cell_to_node cells;
               graph_edges := chain_edges cells ++
                              [Edge src HeadAtEdge oldhead] |} src dst =
  {| graph_nodes := ctrl :: map cell_to_node cells;
     graph_edges := chain_edges cells ++
                    [Edge src HeadAtEdge dst] |}.
Proof.
  intros. unfold move_head. simpl.
  rewrite filter_is_next_app_head. reflexivity.
Qed.

Lemma extend_right_path_src : forall ctrl cells src oldhead fresh,
  cells <> [] ->
  last_id_any cells = oldhead ->
  extend_right {| graph_nodes := ctrl :: map cell_to_node cells;
                  graph_edges := chain_edges cells ++
                                 [Edge src HeadAtEdge oldhead] |}
               src oldhead fresh =
  {| graph_nodes := ctrl :: map cell_to_node (cells ++ [(fresh, 0%nat)]);
     graph_edges := chain_edges (cells ++ [(fresh, 0%nat)]) ++
                    [Edge src HeadAtEdge fresh] |}.
Proof.
  intros. unfold extend_right. simpl.
  rewrite map_cell_snoc.
  rewrite filter_is_next_app_head.
  rewrite chain_edges_snoc; [|exact H].
  rewrite H0. rewrite app_single_single. reflexivity.
Qed.

Lemma extend_left_path_src : forall ctrl cells src oldhead a right fresh,
  cells = (oldhead, a) :: right ->
  src = node_id ctrl ->
  extend_left {| graph_nodes := ctrl :: map cell_to_node cells;
                 graph_edges := chain_edges cells ++
                                [Edge src HeadAtEdge oldhead] |}
              src oldhead fresh =
  {| graph_nodes := ctrl :: map cell_to_node ((fresh, 0%nat) :: cells);
     graph_edges := chain_edges ((fresh, 0%nat) :: cells) ++
                    [Edge src HeadAtEdge fresh] |}.
Proof.
  intros. rewrite H0. unfold extend_left. simpl. rewrite Z.eqb_refl.
  rewrite filter_is_next_app_head.
  rewrite H. simpl. reflexivity.
Qed.


(* ---------------------------------------------------------------------
   fresh_right / fresh_left 的新鲜性

   这两个函数要么取 cur±2，要么取全局 max/min 再 ±1。只要 max_id /
   min_id 是全部节点编号的上/下界，新编号就不会与已有节点冲突。
   --------------------------------------------------------------------- *)

Lemma max_id_list_ge : forall (m : Z) (nodes : list node),
  (m <= max_id_list m nodes)%Z.
Proof.
  intros m nodes. revert m.
  induction nodes as [| n rest IH]; intros m.
  - simpl. apply Z.le_refl.
  - simpl. apply Z.le_trans with (Z.max m (node_id n)).
    + apply Z.le_max_l.
    + apply IH.
Qed.

Lemma max_id_list_bound : forall (m : Z) (nodes : list node) (n : node),
  In n nodes -> (node_id n <= max_id_list m nodes)%Z.
Proof.
  intros m nodes. revert m.
  induction nodes as [| n' rest IH]; intros m n Hin.
  - inversion Hin.
  - simpl. destruct Hin as [-> | Hin].
    + apply Z.le_trans with (Z.max m (node_id n)).
      * apply Z.le_max_r.
      * apply max_id_list_ge.
    + apply IH. exact Hin.
Qed.

Lemma min_id_list_le : forall (m : Z) (nodes : list node),
  (min_id_list m nodes <= m)%Z.
Proof.
  intros m nodes. revert m.
  induction nodes as [| n rest IH]; intros m.
  - simpl. apply Z.le_refl.
  - simpl. apply Z.le_trans with (Z.min m (node_id n)).
    + apply IH.
    + apply Z.le_min_l.
Qed.

Lemma min_id_list_bound : forall (m : Z) (nodes : list node) (n : node),
  In n nodes -> (min_id_list m nodes <= node_id n)%Z.
Proof.
  intros m nodes. revert m.
  induction nodes as [| n' rest IH]; intros m n Hin.
  - inversion Hin.
  - simpl. destruct Hin as [-> | Hin].
    + apply Z.le_trans with (Z.min m (node_id n)).
      * apply min_id_list_le.
      * apply Z.le_min_r.
    + apply IH. exact Hin.
Qed.

Lemma max_id_bound : forall (g : graph) (n : node),
  In n (graph_nodes g) -> (node_id n <= max_id g)%Z.
Proof.
  intros. unfold max_id. apply max_id_list_bound. exact H.
Qed.

Lemma min_id_bound : forall (g : graph) (n : node),
  In n (graph_nodes g) -> (min_id g <= node_id n)%Z.
Proof.
  intros. unfold min_id. apply min_id_list_bound. exact H.
Qed.

Lemma find_node_list_in : forall (nodes : list node) (z : Z) (n : node),
  In n nodes -> z = node_id n -> find_node_list z nodes <> None.
Proof.
  induction nodes as [| n' rest IH]; intros z n Hin Hz.
  - inversion Hin.
  - simpl. destruct Hin as [-> | Hin].
    + subst z. rewrite Z.eqb_refl. discriminate.
    + destruct (Z.eqb z (node_id n')) eqn:E; [discriminate|].
      apply (IH z n); assumption.
Qed.

Lemma find_node_none_notin : forall (g : graph) (z : Z),
  find_node g z = None ->
  forall n, In n (graph_nodes g) -> z <> node_id n.
Proof.
  intros g z H n Hin E. subst z.
  pose proof (find_node_list_in (graph_nodes g) (node_id n) n Hin eq_refl) as Hsome.
  unfold find_node in H. exact (Hsome H).
Qed.

Lemma fresh_right_notin : forall (g : graph) (cur : Z) (n : node),
  In n (graph_nodes g) -> fresh_right g cur <> node_id n.
Proof.
  intros g cur n Hin.
  unfold fresh_right, node_exists.
  destruct (find_node g (cur + 2)) as [m|] eqn:E.
  - intro Heq.
    pose proof (max_id_bound g n Hin) as Hle.
    rewrite <- Heq in Hle.
    pose proof (Z.lt_succ_diag_r (max_id g)). lia.
  - intro Heq.
    apply (find_node_none_notin g (cur + 2) E n Hin).
    exact Heq.
Qed.

Lemma fresh_left_notin : forall (g : graph) (cur : Z) (n : node),
  In n (graph_nodes g) -> fresh_left g cur <> node_id n.
Proof.
  intros g cur n Hin.
  unfold fresh_left, node_exists.
  destruct (find_node g (cur - 2)) as [m|] eqn:E.
  - intro Heq.
    pose proof (min_id_bound g n Hin) as Hle.
    rewrite <- Heq in Hle.
    pose proof (Z.lt_pred_l (min_id g)). lia.
  - intro Heq.
    apply (find_node_none_notin g (cur - 2) E n Hin).
    exact Heq.
Qed.

(* ---------------------------------------------------------------------
   find_next / find_prev 的结果落在单元 id 列表里
   --------------------------------------------------------------------- *)

Lemma find_next_some_in_ids : forall (g : graph) (cells left right : list ((Z * nat)%type))
    (src head : Z) (a : nat) (dst : Z),
  graph_edges g = chain_edges cells ++ [Edge src HeadAtEdge head] ->
  cells = left ++ (head, a) :: right ->
  NoDup (map fst cells) ->
  find_next g head = Some dst ->
  In dst (map fst cells).
Proof.
  intros g cells left right src head a dst Hedges Hcells Hnodup Hnext.
  assert (Hpath := find_next_path_any g cells left right head src a Hedges Hcells Hnodup).
  rewrite Hpath in Hnext.
  destruct right as [| [z b] rs]; [discriminate Hnext|].
  injection Hnext as Hdst. subst dst.
  apply (in_ids_of_in_pair cells z b).
  rewrite Hcells. apply in_app_iff. right. simpl. right. left. reflexivity.
Qed.

Lemma find_prev_some_in_ids : forall (g : graph) (cells left right : list ((Z * nat)%type))
    (src head : Z) (a : nat) (dst : Z),
  graph_edges g = chain_edges cells ++ [Edge src HeadAtEdge head] ->
  cells = left ++ (head, a) :: right ->
  NoDup (map fst cells) ->
  find_prev g head = Some dst ->
  In dst (map fst cells).
Proof.
  intros g cells left right src head a dst Hedges Hcells Hnodup Hprev.
  assert (Hpath := find_prev_path_any g cells left right head src a Hedges Hcells Hnodup).
  rewrite Hpath in Hprev.
  destruct left as [| [z b] rs]; [discriminate Hprev|].
  injection Hprev as Hdst. subst dst.
  assert (Hne : ((z, b) :: rs) <> []) by discriminate.
  pose proof (last_id_any_In ((z, b) :: rs) Hne) as Hin.
  apply in_map_iff in Hin.
  destruct Hin as [[z' b'] [Hz' Hin']]. simpl in Hz'. subst z'.
  apply (in_ids_of_in_pair cells (last_id_any ((z, b) :: rs)) b').
  rewrite Hcells. apply in_app_iff. left. exact Hin'.
Qed.

Lemma find_next_none_last : forall (g : graph) (cells left right : list ((Z * nat)%type))
    (src head : Z) (a : nat),
  graph_edges g = chain_edges cells ++ [Edge src HeadAtEdge head] ->
  cells = left ++ (head, a) :: right ->
  NoDup (map fst cells) ->
  find_next g head = None ->
  last_id_any cells = head.
Proof.
  intros g cells left right src head a Hedges Hcells Hnodup Hnext.
  assert (Hpath := find_next_path_any g cells left right head src a Hedges Hcells Hnodup).
  rewrite Hpath in Hnext.
  destruct right as [| [z b] rs]; [|discriminate Hnext].
  rewrite Hcells. rewrite last_id_any_app_single. reflexivity.
Qed.

(* ---------------------------------------------------------------------
   单个局部操作保持结构路径图合法性
   --------------------------------------------------------------------- *)

Lemma move_head_valid_path : forall (ctrl : node) (cells : list ((Z * nat)%type)) (head dst : Z),
  (match node_label_of ctrl with ControlNode _ => True | CellNode _ => False end) ->
  In head (map fst cells) ->
  NoDup (map fst cells) ->
  ~ In (node_id ctrl) (map fst cells) ->
  In dst (map fst cells) ->
  valid_graph
    (move_head
       {| graph_nodes := ctrl :: map cell_to_node cells;
          graph_edges := chain_edges cells ++ [Edge (node_id ctrl) HeadAtEdge head] |}
       (node_id ctrl) dst).
Proof.
  intros ctrl cells head dst Hctrl HheadIn Hnodup Hnotin HdstIn.
  rewrite move_head_path_src.
  apply valid_path_of_parts with (ctrl := ctrl) (cells := cells) (head := dst); auto.
Qed.

Lemma extend_right_valid_path : forall (ctrl : node) (cells : list ((Z * nat)%type))
    (head fresh : Z),
  (match node_label_of ctrl with ControlNode _ => True | CellNode _ => False end) ->
  In head (map fst cells) ->
  NoDup (map fst cells) ->
  ~ In (node_id ctrl) (map fst cells) ->
  cells <> [] ->
  last_id_any cells = head ->
  ~ In fresh (map fst cells) ->
  fresh <> node_id ctrl ->
  valid_graph
    (extend_right
       {| graph_nodes := ctrl :: map cell_to_node cells;
          graph_edges := chain_edges cells ++ [Edge (node_id ctrl) HeadAtEdge head] |}
       (node_id ctrl) head fresh).
Proof.
  intros ctrl cells head fresh Hctrl HheadIn Hnodup Hnotin Hne Hlast HfreshIn HfreshCtrl.
  rewrite (extend_right_path_src ctrl cells (node_id ctrl) head fresh); auto.
  apply valid_path_of_parts with (ctrl := ctrl) (cells := cells ++ [(fresh, 0%nat)]) (head := fresh).
  - reflexivity.
  - reflexivity.
  - exact Hctrl.
  - apply in_map_iff. exists (fresh, 0%nat). simpl. split; [reflexivity|].
    apply in_app_iff. right. simpl. left. reflexivity.
  - rewrite map_app. simpl. apply (nodup_snoc (map fst cells) fresh); assumption.
  - rewrite map_app. simpl. apply (notin_snoc (map fst cells) fresh (node_id ctrl)); [exact Hnotin| symmetry; exact HfreshCtrl].
Qed.

Lemma extend_left_valid_path : forall (ctrl : node) (cells : list ((Z * nat)%type))
    (head fresh : Z) (a : nat) (right : list ((Z * nat)%type)),
  cells = (head, a) :: right ->
  (match node_label_of ctrl with ControlNode _ => True | CellNode _ => False end) ->
  NoDup (map fst cells) ->
  ~ In (node_id ctrl) (map fst cells) ->
  ~ In fresh (map fst cells) ->
  fresh <> node_id ctrl ->
  valid_graph
    (extend_left
       {| graph_nodes := ctrl :: map cell_to_node cells;
          graph_edges := chain_edges cells ++ [Edge (node_id ctrl) HeadAtEdge head] |}
       (node_id ctrl) head fresh).
Proof.
  intros ctrl cells head fresh a right Hcells Hctrl Hnodup Hnotin HfreshIn HfreshCtrl.
  rewrite (extend_left_path_src ctrl cells (node_id ctrl) head a right fresh); auto.
  apply valid_path_of_parts with (ctrl := ctrl) (cells := (fresh, 0%nat) :: cells) (head := fresh).
  - reflexivity.
  - reflexivity.
  - exact Hctrl.
  - left. reflexivity.
  - simpl. constructor; assumption.
  - simpl. intro Hin. destruct Hin as [Hin | Hin].
    + apply HfreshCtrl. exact Hin.
    + apply Hnotin. exact Hin.
Qed.

(* ---------------------------------------------------------------------
   fresh 编号相对于 set_cell 后的路径图仍然新鲜
   --------------------------------------------------------------------- *)

Lemma fresh_right_notin_cells_path : forall (ctrl : node) (q : nat)
    (cells : list ((Z * nat)%type)) (head : Z),
  ~ In (fresh_right
          {| graph_nodes := Node (node_id ctrl) (ControlNode q) :: map cell_to_node cells;
             graph_edges := chain_edges cells ++ [Edge (node_id ctrl) HeadAtEdge head] |}
          head)
       (map fst cells).
Proof.
  intros ctrl q cells head Hin.
  set (g := {| graph_nodes := Node (node_id ctrl) (ControlNode q) :: map cell_to_node cells;
               graph_edges := chain_edges cells ++ [Edge (node_id ctrl) HeadAtEdge head] |}) in *.
  apply in_map_iff in Hin.
  destruct Hin as [[z b] [Hz Hin']]. simpl in Hz.
  assert (Hnode : In (Node z (CellNode b)) (graph_nodes g)).
  { subst g. simpl. right. apply in_map_iff. exists (z, b). simpl. split; [reflexivity|exact Hin']. }
  exact (fresh_right_notin g head (Node z (CellNode b)) Hnode (eq_sym Hz)).
Qed.

Lemma fresh_right_notin_ctrl_path : forall (ctrl : node) (q : nat)
    (cells : list ((Z * nat)%type)) (head : Z),
  fresh_right
    {| graph_nodes := Node (node_id ctrl) (ControlNode q) :: map cell_to_node cells;
       graph_edges := chain_edges cells ++ [Edge (node_id ctrl) HeadAtEdge head] |}
    head <> node_id ctrl.
Proof.
  intros ctrl q cells head.
  set (g := {| graph_nodes := Node (node_id ctrl) (ControlNode q) :: map cell_to_node cells;
               graph_edges := chain_edges cells ++ [Edge (node_id ctrl) HeadAtEdge head] |}) in *.
  apply (fresh_right_notin g head (Node (node_id ctrl) (ControlNode q))).
  subst g. simpl. left. reflexivity.
Qed.

Lemma fresh_left_notin_cells_path : forall (ctrl : node) (q : nat)
    (cells : list ((Z * nat)%type)) (head : Z),
  ~ In (fresh_left
          {| graph_nodes := Node (node_id ctrl) (ControlNode q) :: map cell_to_node cells;
             graph_edges := chain_edges cells ++ [Edge (node_id ctrl) HeadAtEdge head] |}
          head)
       (map fst cells).
Proof.
  intros ctrl q cells head Hin.
  set (g := {| graph_nodes := Node (node_id ctrl) (ControlNode q) :: map cell_to_node cells;
               graph_edges := chain_edges cells ++ [Edge (node_id ctrl) HeadAtEdge head] |}) in *.
  apply in_map_iff in Hin.
  destruct Hin as [[z b] [Hz Hin']]. simpl in Hz.
  assert (Hnode : In (Node z (CellNode b)) (graph_nodes g)).
  { subst g. simpl. right. apply in_map_iff. exists (z, b). simpl. split; [reflexivity|exact Hin']. }
  exact (fresh_left_notin g head (Node z (CellNode b)) Hnode (eq_sym Hz)).
Qed.

Lemma fresh_left_notin_ctrl_path : forall (ctrl : node) (q : nat)
    (cells : list ((Z * nat)%type)) (head : Z),
  fresh_left
    {| graph_nodes := Node (node_id ctrl) (ControlNode q) :: map cell_to_node cells;
       graph_edges := chain_edges cells ++ [Edge (node_id ctrl) HeadAtEdge head] |}
    head <> node_id ctrl.
Proof.
  intros ctrl q cells head.
  set (g := {| graph_nodes := Node (node_id ctrl) (ControlNode q) :: map cell_to_node cells;
               graph_edges := chain_edges cells ++ [Edge (node_id ctrl) HeadAtEdge head] |}) in *.
  apply (fresh_left_notin g head (Node (node_id ctrl) (ControlNode q))).
  subst g. simpl. left. reflexivity.
Qed.

(* ---------------------------------------------------------------------
   主定理：任意结构路径图上的 graph_step 保持合法性
   --------------------------------------------------------------------- *)

Theorem graph_step_preserves_valid : forall p g g',
  valid_graph g -> graph_step p g = Some g' -> valid_graph g'.
Proof.
  intros p g g' Hvalid Hstep.
  unfold valid_graph, valid_path_graph in Hvalid.
  destruct Hvalid as (ctrl & cells & head & Hnodes & Hedges & Hctrl & HheadIn & Hnodup & HctrlNotIn).
  set (g0 := {| graph_nodes := ctrl :: map cell_to_node cells;
                graph_edges := chain_edges cells ++ [Edge (node_id ctrl) HeadAtEdge head] |}) in *.
  assert (Hg : g = g0).
  { destruct g. simpl in *. subst. reflexivity. }
  subst g.
  unfold graph_step in Hstep.
  assert (Hfind_ctrl : find_control g0 = Some ctrl).
  { unfold g0. apply find_control_path. exact Hctrl. }
  destruct (find_control g0) as [c|] eqn:Efc in Hstep.
  - rewrite Hfind_ctrl in Efc. injection Efc as Hc. subst c.
    destruct (control_state ctrl) as [q|] eqn:Ecs in Hstep.
    + assert (Hfind_head : find_head g0 = Some (Edge (node_id ctrl) HeadAtEdge head)).
      { unfold g0. apply find_head_path. }
      destruct (find_head g0) as [h|] eqn:Efh in Hstep.
      * rewrite Hfind_head in Efh. injection Efh as Hh. subst h.
        destruct (Z.eqb (edge_src (Edge (node_id ctrl) HeadAtEdge head)) (node_id ctrl)) eqn:Eeq in Hstep.
        -- simpl in Eeq.
           assert (HheadId : In head (map fst cells)) by exact HheadIn.
           apply in_map_iff in HheadIn.
           destruct HheadIn as [x [Hx Hin]].
           destruct x as [z a0]. simpl in Hx. subst z.
           destruct (In_split (Z * nat) (head, a0) cells Hin) as (left & right & Hcells).
           assert (Hhead_ne : head <> node_id ctrl).
           { intro E. apply HctrlNotIn. apply in_map_iff. exists (head, a0). simpl. split; [exact E|exact Hin]. }
           assert (Hctrl' : match node_label_of ctrl with
                             | ControlNode _ => True
                             | CellNode _ => False
                             end) by exact Hctrl.
           assert (Hfind_cell : find_cell g0 head = Some a0).
           { apply find_cell_path; [exact Hctrl'|exact Hnodup|exact Hin|].
             intro E. apply Hhead_ne. symmetry. exact E. }
           destruct (find_cell g0 (edge_dst (Edge (node_id ctrl) HeadAtEdge head))) as [a|] eqn:Ecell in Hstep.
           ++ simpl in Ecell. rewrite Hfind_cell in Ecell. injection Ecell as Ha. subst a.
              destruct (find_rule (graph_rules p) q a0) as [r|] eqn:Erule in Hstep.
              ** simpl in Hstep.
                 set (cells2 := set_assocZ head (rule_write_symbol r) cells).
                 set (g1 := {| graph_nodes := Node (node_id ctrl) (ControlNode (rule_next_state r)) :: map cell_to_node cells;
                               graph_edges := chain_edges cells ++ [Edge (node_id ctrl) HeadAtEdge head] |}).
                 set (g2 := {| graph_nodes := Node (node_id ctrl) (ControlNode (rule_next_state r)) :: map cell_to_node cells2;
                               graph_edges := chain_edges cells ++ [Edge (node_id ctrl) HeadAtEdge head] |}).
                 assert (Hset1 : set_control g0 (rule_next_state r) = g1).
                 { unfold g0, g1. apply set_control_path. exact Hctrl'. }
                 assert (Hset2 : set_cell g1 head (rule_write_symbol r) = g2).
                 { unfold g1, g2, cells2. apply set_cell_path. simpl. exact I. }
                 assert (Hgedges : graph_edges g2 = chain_edges cells ++ [Edge (node_id ctrl) HeadAtEdge head]).
                 { unfold g2. reflexivity. }
                 destruct (rule_direction r) as [|] eqn:Hdir in Hstep.
                 --- (* GoLeft *)
                     destruct (find_prev (set_cell (set_control g0 (rule_next_state r)) head (rule_write_symbol r)) head) as [dst|] eqn:Eprev in Hstep.
                     +++ simpl in Hstep. injection Hstep as Hg'. subst g'.
                         rewrite Hset1, Hset2.
                         rewrite Hset1, Hset2 in Eprev.
                         unfold g2. rewrite <- (chain_edges_set_assocZ cells head (rule_write_symbol r)).
                         pose proof (find_prev_some_in_ids g2 cells left right (node_id ctrl) head a0 dst Hgedges Hcells Hnodup Eprev) as HdstIn.
                         apply (move_head_valid_path (Node (node_id ctrl) (ControlNode (rule_next_state r))) cells2 head dst).
                         *** simpl. exact I.
                         *** unfold cells2. rewrite map_fst_set_assocZ. exact HheadId.
                         *** unfold cells2. rewrite map_fst_set_assocZ. exact Hnodup.
                         *** unfold cells2. rewrite map_fst_set_assocZ. exact HctrlNotIn.
                         *** unfold cells2. rewrite map_fst_set_assocZ. exact HdstIn.
                     +++ simpl in Hstep. injection Hstep as Hg'. subst g'.
                         rewrite Hset1, Hset2.
                         rewrite Hset1, Hset2 in Eprev.
                         unfold g2. rewrite <- (chain_edges_set_assocZ cells head (rule_write_symbol r)).
                         pose proof (find_prev_path_any g2 cells left right head (node_id ctrl) a0 Hgedges Hcells Hnodup) as Hpath.
                         rewrite Hpath in Eprev.
                         destruct left as [| [z b] rs]; [|discriminate Eprev].
                         simpl in Hcells.
                         assert (Hcells2 : cells2 = (head, rule_write_symbol r) :: right).
                         { unfold cells2. rewrite Hcells. simpl. rewrite Z.eqb_refl. reflexivity. }
                         apply (extend_left_valid_path (Node (node_id ctrl) (ControlNode (rule_next_state r))) cells2 head (fresh_left g2 head) (rule_write_symbol r) right Hcells2).
                         *** simpl. exact I.
                         *** unfold cells2. rewrite map_fst_set_assocZ. exact Hnodup.
                         *** unfold cells2. rewrite map_fst_set_assocZ. exact HctrlNotIn.
                         *** apply (fresh_left_notin_cells_path ctrl (rule_next_state r) cells2 head).
                         *** apply (fresh_left_notin_ctrl_path ctrl (rule_next_state r) cells2 head).
                 --- (* GoRight *)
                     destruct (find_next (set_cell (set_control g0 (rule_next_state r)) head (rule_write_symbol r)) head) as [dst|] eqn:Enext in Hstep.
                     +++ simpl in Hstep. injection Hstep as Hg'. subst g'.
                         rewrite Hset1, Hset2.
                         rewrite Hset1, Hset2 in Enext.
                         unfold g2. rewrite <- (chain_edges_set_assocZ cells head (rule_write_symbol r)).
                         pose proof (find_next_some_in_ids g2 cells left right (node_id ctrl) head a0 dst Hgedges Hcells Hnodup Enext) as HdstIn.
                         apply (move_head_valid_path (Node (node_id ctrl) (ControlNode (rule_next_state r))) cells2 head dst).
                         *** simpl. exact I.
                         *** unfold cells2. rewrite map_fst_set_assocZ. exact HheadId.
                         *** unfold cells2. rewrite map_fst_set_assocZ. exact Hnodup.
                         *** unfold cells2. rewrite map_fst_set_assocZ. exact HctrlNotIn.
                         *** unfold cells2. rewrite map_fst_set_assocZ. exact HdstIn.
                     +++ simpl in Hstep. injection Hstep as Hg'. subst g'.
                         rewrite Hset1, Hset2.
                         rewrite Hset1, Hset2 in Enext.
                         unfold g2. rewrite <- (chain_edges_set_assocZ cells head (rule_write_symbol r)).
                         pose proof (find_next_none_last g2 cells left right (node_id ctrl) head a0 Hgedges Hcells Hnodup Enext) as Hlast.
                         assert (Hlast2 : last_id_any cells2 = head).
                         { unfold cells2. rewrite last_id_any_set_assocZ. exact Hlast. }
                         assert (Hcells2_ne : cells2 <> []).
                         { intro E. assert (Hin2 : In head (map fst cells2)).
                           { unfold cells2. rewrite map_fst_set_assocZ. exact HheadId. }
                           rewrite E in Hin2. inversion Hin2. }
                         apply (extend_right_valid_path (Node (node_id ctrl) (ControlNode (rule_next_state r))) cells2 head (fresh_right g2 head)).
                         *** simpl. exact I.
                         *** unfold cells2. rewrite map_fst_set_assocZ. exact HheadId.
                         *** unfold cells2. rewrite map_fst_set_assocZ. exact Hnodup.
                         *** unfold cells2. rewrite map_fst_set_assocZ. exact HctrlNotIn.
                         *** exact Hcells2_ne.
                         *** exact Hlast2.
                         *** apply (fresh_right_notin_cells_path ctrl (rule_next_state r) cells2 head).
                         *** apply (fresh_right_notin_ctrl_path ctrl (rule_next_state r) cells2 head).

              ** discriminate Hstep.
           ++ discriminate Hstep.
        -- discriminate Hstep.
      * discriminate Hstep.
    + discriminate Hstep.
  - discriminate Hstep.
Qed.
