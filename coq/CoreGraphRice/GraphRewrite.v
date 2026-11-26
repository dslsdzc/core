(* =====================================================================
   GraphRewrite.v — 独立的图重写算法

   graph_step 只在节点和边上操作：
   - 查找控制节点、HeadAtEdge、当前单元；
   - 修改控制节点状态；
   - 修改当前单元符号；
   - 沿编码坐标移动 HeadAtEdge；
   - 越界时创建新的空白单元和 NextEdge。

   它不调用 tm_step，也不把图解码成 snapshot 再执行图灵机转移。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphFacts.
Import ListNotations.
Open Scope Z_scope.

Lemma app_single_single : forall (A : Type) (l : list A) a b,
  (l ++ [a]) ++ [b] = l ++ [a; b].
Proof. intros. replace ((l ++ [a]) ++ [b]) with (l ++ ([a] ++ [b])) by apply app_assoc. simpl. reflexivity. Qed.

(* ---------------------------------------------------------------------
   图程序
   --------------------------------------------------------------------- *)

Record graph_rule := GraphRule {
  rule_state        : nat;
  rule_symbol       : nat;
  rule_next_state   : nat;
  rule_write_symbol : nat;
  rule_direction    : direction
}.

Record graph_program := GraphProgram {
  graph_start : nat;
  graph_rules : list graph_rule
}.

Definition rule_matches (r : graph_rule) (q a : nat) : bool :=
  andb (Nat.eqb (rule_state r) q) (Nat.eqb (rule_symbol r) a).

Fixpoint find_rule (rules : list graph_rule) (q a : nat) : option graph_rule :=
  match rules with
  | [] => None
  | r :: rest =>
    if rule_matches r q a then Some r else find_rule rest q a
  end.

(* ---------------------------------------------------------------------
   节点更新
   --------------------------------------------------------------------- *)

Definition set_control_node (q : nat) (n : node) : node :=
  match node_label_of n with
  | ControlNode _ => Node (node_id n) (ControlNode q)
  | CellNode _ => n
  end.

Definition set_control (g : graph) (q : nat) : graph :=
  {| graph_nodes := map (set_control_node q) (graph_nodes g);
     graph_edges := graph_edges g |}.

Fixpoint set_cell_nodes (z : Z) (b : nat) (nodes : list node) : list node :=
  match nodes with
  | [] => []
  | n :: rest =>
    match node_label_of n with
    | ControlNode _ => n :: set_cell_nodes z b rest
    | CellNode _ =>
      if Z.eqb z (node_id n) then Node (node_id n) (CellNode b) :: rest
      else n :: set_cell_nodes z b rest
    end
  end.

Definition set_cell (g : graph) (z : Z) (b : nat) : graph :=
  {| graph_nodes := set_cell_nodes z b (graph_nodes g);
     graph_edges := graph_edges g |}.

Fixpoint set_assocZ (z : Z) (b : nat) (cells : list ((Z * nat)%type)) : list ((Z * nat)%type) :=
  match cells with
  | [] => []
  | (z', a) :: rest =>
    if Z.eqb z z' then (z', b) :: rest else (z', a) :: set_assocZ z b rest
  end.

Fixpoint insert_after (z : Z) (new : node) (nodes : list node) : list node :=
  match nodes with
  | [] => [new]
  | n :: rest =>
    if Z.eqb z (node_id n) then n :: new :: rest else n :: insert_after z new rest
  end.

(* ---------------------------------------------------------------------
   沿 NextEdge 查找后继/前驱
   --------------------------------------------------------------------- *)



(* fresh id：规范图仍取 cur±2；若该 id 已被占用（非规范编号），
   退回全局 max+1 / min-1，保证新节点不与任何已有节点冲突。 *)
Fixpoint max_id_list (m : Z) (nodes : list node) : Z :=
  match nodes with
  | [] => m
  | n :: rest => max_id_list (Z.max m (node_id n)) rest
  end.

Definition max_id (g : graph) : Z := max_id_list 0 (graph_nodes g).

Fixpoint min_id_list (m : Z) (nodes : list node) : Z :=
  match nodes with
  | [] => m
  | n :: rest => min_id_list (Z.min m (node_id n)) rest
  end.

Definition min_id (g : graph) : Z := min_id_list 0 (graph_nodes g).

Definition node_exists (g : graph) (z : Z) : bool :=
  match find_node g z with
  | Some _ => true
  | None => false
  end.

Definition fresh_right (g : graph) (cur : Z) : Z :=
  if node_exists g (cur + 2) then Z.succ (max_id g) else cur + 2.

Definition fresh_left (g : graph) (cur : Z) : Z :=
  if node_exists g (cur - 2) then Z.pred (min_id g) else cur - 2.

(* ---------------------------------------------------------------------
   头边移动与边界扩展
   --------------------------------------------------------------------- *)

Definition move_head (g : graph) (ctrl dst : Z) : graph :=
  {| graph_nodes := graph_nodes g;
     graph_edges := filter is_next_edge (graph_edges g) ++ [Edge ctrl HeadAtEdge dst] |}.

Definition extend_right (g : graph) (ctrl cur fresh : Z) : graph :=
  {| graph_nodes := graph_nodes g ++ [Node fresh (CellNode 0%nat)];
     graph_edges := filter is_next_edge (graph_edges g)
                    ++ [Edge cur NextEdge fresh;
                        Edge ctrl HeadAtEdge fresh] |}.

Definition extend_left (g : graph) (ctrl cur fresh : Z) : graph :=
  {| graph_nodes := insert_after ctrl (Node fresh (CellNode 0%nat)) (graph_nodes g);
     graph_edges := Edge fresh NextEdge cur
                    :: filter is_next_edge (graph_edges g)
                    ++ [Edge ctrl HeadAtEdge fresh] |}.

(* ---------------------------------------------------------------------
   图重写
   --------------------------------------------------------------------- *)

Definition graph_step_canonical (p : graph_program) (g : graph) : option graph :=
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
          match find_cell g (edge_dst h) with
          | None => None
          | Some a =>
            match find_rule (graph_rules p) q a with
            | None => None
            | Some r =>
              let cur := edge_dst h in
              let g1 := set_control g (rule_next_state r) in
              let g2 := set_cell g1 cur (rule_write_symbol r) in
              match rule_direction r with
              | GoRight =>
                match find_cell g2 (cur + 2) with
                | Some _ => Some (move_head g2 (node_id c) (cur + 2))
                | None => Some (extend_right g2 (node_id c) cur (cur + 2))
                end
              | GoLeft =>
                match find_cell g2 (cur - 2) with
                | Some _ => Some (move_head g2 (node_id c) (cur - 2))
                | None => Some (extend_left g2 (node_id c) cur (cur - 2))
                end
              end
            end
          end
        else None
      end
    end
  end.

(* 正确的任意编号实现：沿 NextEdge / 前驱边查找；越界时用
   fresh_right / fresh_left 选择不冲突的节点编号。 *)
Definition graph_step (p : graph_program) (g : graph) : option graph :=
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
          match find_cell g (edge_dst h) with
          | None => None
          | Some a =>
            match find_rule (graph_rules p) q a with
            | None => None
            | Some r =>
              let cur := edge_dst h in
              let g1 := set_control g (rule_next_state r) in
              let g2 := set_cell g1 cur (rule_write_symbol r) in
              match rule_direction r with
              | GoRight =>
                match find_next g2 cur with
                | Some dst => Some (move_head g2 (node_id c) dst)
                | None => Some (extend_right g2 (node_id c) cur (fresh_right g2 cur))
                end
              | GoLeft =>
                match find_prev g2 cur with
                | Some dst => Some (move_head g2 (node_id c) dst)
                | None => Some (extend_left g2 (node_id c) cur (fresh_left g2 cur))
                end
              end
            end
          end
        else None
      end
    end
  end.

(* ---------------------------------------------------------------------
   set_control / set_cell 在规范编码上的行为
   --------------------------------------------------------------------- *)

Lemma map_set_control_cells : forall cells q,
  map (set_control_node q) (map cell_to_node cells) = map cell_to_node cells.
Proof.
  induction cells as [| [z a] rest IH]; intros q.
  - reflexivity.
  - simpl. rewrite IH. reflexivity.
Qed.

Lemma set_control_encode : forall s q,
  set_control (encode_config s) q =
  {| graph_nodes := Node 0 (ControlNode q) :: map cell_to_node (tape_cells s);
     graph_edges := chain_edges (tape_cells s) ++ [Edge 0 HeadAtEdge (snap_base s)] |}.
Proof.
  intros. unfold set_control, encode_config. simpl.
  rewrite map_set_control_cells. reflexivity.
Qed.

Lemma set_cell_nodes_cells : forall cells z b,
  set_cell_nodes z b (map cell_to_node cells) =
  map cell_to_node (set_assocZ z b cells).
Proof.
  induction cells as [| [z' a] rest IH]; intros z b.
  - reflexivity.
  - simpl. destruct (Z.eqb z z') eqn:E.
    + apply Z.eqb_eq in E. subst z'. reflexivity.
    + simpl. rewrite IH. reflexivity.
Qed.

Lemma set_cell_nodes_encode : forall cells q z b,
  set_cell_nodes z b (Node 0 (ControlNode q) :: map cell_to_node cells) =
  Node 0 (ControlNode q) :: map cell_to_node (set_assocZ z b cells).
Proof.
  intros. simpl. rewrite set_cell_nodes_cells. reflexivity.
Qed.

Lemma set_cell_encode : forall s z b,
  set_cell (encode_config s) z b =
  {| graph_nodes := control_node s :: map cell_to_node (set_assocZ z b (tape_cells s));
     graph_edges := chain_edges (tape_cells s) ++ [Edge 0 HeadAtEdge (snap_base s)] |}.
Proof.
  intros. unfold set_cell, encode_config, control_node. simpl.
  rewrite set_cell_nodes_cells. reflexivity.
Qed.

(* ---------------------------------------------------------------------
   set_assocZ 的局部性
   --------------------------------------------------------------------- *)

Lemma set_assocZ_no_target : forall cells z b,
  (forall a, ~ In (z, a) cells) ->
  set_assocZ z b cells = cells.
Proof.
  induction cells as [| [z' a] rest IH]; intros z b H.
  - reflexivity.
  - simpl. destruct (Z.eqb z z') eqn:E.
    + apply Z.eqb_eq in E. subst z'.
      exfalso. apply (H a). left. reflexivity.
    + rewrite IH. reflexivity.
      intros a' Hin. apply (H a'). right. exact Hin.
Qed.

Lemma set_assocZ_app_no_target : forall cells1 cells2 z b,
  (forall a, ~ In (z, a) cells1) ->
  set_assocZ z b (cells1 ++ cells2) = cells1 ++ set_assocZ z b cells2.
Proof.
  induction cells1 as [| [z' a] rest IH]; intros cells2 z b H.
  - reflexivity.
  - simpl. destruct (Z.eqb z z') eqn:E.
    + apply Z.eqb_eq in E. subst z'.
      exfalso. apply (H a). left. reflexivity.
    + simpl. rewrite IH.
      * reflexivity.
      * intros a' Hin. apply (H a'). right. exact Hin.
Qed.

Lemma set_assocZ_singleton_hit : forall z a b rest,
  set_assocZ z b ((z, a) :: rest) = (z, b) :: rest.
Proof.
  intros. simpl. rewrite Z.eqb_refl. reflexivity.
Qed.

Definition set_head (s : snapshot) (b : nat) : snapshot :=
  {| snap_state := snap_state s;
     snap_left  := snap_left s;
     snap_head  := b;
     snap_right := snap_right s;
     snap_base  := snap_base s |}.

Definition set_state_head (s : snapshot) (q b : nat) : snapshot :=
  {| snap_state := q;
     snap_left  := snap_left s;
     snap_head  := b;
     snap_right := snap_right s;
     snap_base  := snap_base s |}.

Lemma set_assocZ_tape_cells : forall s b,
  set_assocZ (snap_base s) b (tape_cells s) = tape_cells (set_head s b).
Proof.
  intros. unfold tape_cells, set_head. simpl.
  rewrite set_assocZ_app_no_target.
  - rewrite set_assocZ_singleton_hit. reflexivity.
  - intros a H. apply tape_left_no_base in H. contradiction.
Qed.

Lemma find_cell_set_head : forall s q b,
  valid_tm_config s ->
  find_cell (encode_config (set_state_head s q b)) (snap_base s) = Some b.
Proof.
  intros.
  change (find_cell (encode_config (set_state_head s q b))
            (snap_base (set_state_head s q b)) = Some (snap_head (set_state_head s q b))).
  apply find_cell_encode_base.
  unfold valid_tm_config, set_state_head. simpl. exact H.
Qed.

(* ---------------------------------------------------------------------
   头边与扩展在规范编码上的行为
   --------------------------------------------------------------------- *)

Lemma filter_is_next_app_head : forall cells ctrl dst,
  filter is_next_edge (chain_edges cells ++ [Edge ctrl HeadAtEdge dst]) =
  chain_edges cells.
Proof.
  intros. rewrite filter_app. rewrite filter_is_next_chain.
  simpl. rewrite app_nil_r. reflexivity.
Qed.

Lemma move_head_encode : forall s ctrl dst,
  move_head (encode_config s) ctrl dst =
  {| graph_nodes := Node 0 (ControlNode (snap_state s)) :: map cell_to_node (tape_cells s);
     graph_edges := chain_edges (tape_cells s) ++ [Edge ctrl HeadAtEdge dst] |}.
Proof.
  intros. unfold move_head, encode_config. simpl.
  rewrite filter_is_next_app_head. reflexivity.
Qed.

Lemma map_cell_snoc : forall cells z a,
  map cell_to_node (cells ++ [(z, a)]) =
  map cell_to_node cells ++ [Node z (CellNode a)].
Proof. intros. rewrite map_app. simpl. reflexivity. Qed.

Lemma tape_cells_right_extend : forall s q b,
  snap_right s = [] ->
  tape_cells
    {| snap_state := q;
       snap_left  := b :: snap_left s;
       snap_head  := 0%nat;
       snap_right := [];
       snap_base  := snap_base s + 2 |}
  = tape_cells (set_head s b) ++ [(snap_base s + 2, 0%nat)].
Proof.
  intros s q b E. unfold tape_cells, set_head. simpl.
  rewrite E. simpl.
  replace (snap_base s + 2 - 2) with (snap_base s) by lia.
  reflexivity.
Qed.

Lemma extend_right_encode : forall s b,
  snap_right s = [] ->
  extend_right (encode_config (set_head s b)) 0 (snap_base s) (snap_base s + 2) =
  encode_config
    {| snap_state := snap_state s;
       snap_left  := b :: snap_left s;
       snap_head  := 0%nat;
       snap_right := [];
       snap_base  := snap_base s + 2 |}.
Proof.
  intros s b Eright.
  unfold extend_right, encode_config, set_head. simpl.
  rewrite (tape_cells_right_extend s (snap_state s) b Eright).
  rewrite map_app. simpl.
  rewrite filter_is_next_app_head.
  rewrite chain_edges_snoc.
  - rewrite last_id_any_tape_cells_right_empty; [|exact Eright].
    rewrite app_single_single. unfold control_node, set_head, cell_to_node. simpl. reflexivity.
  - unfold tape_cells, set_head. simpl. rewrite Eright. simpl.
    destruct (tape_left (snap_left s) (snap_base s)) eqn:E.
    + simpl. intro H. discriminate H.
    + simpl. intro H. discriminate H.
Qed.

Lemma tape_cells_right_move : forall s q b r rs,
  snap_right s = r :: rs ->
  tape_cells
    {| snap_state := q;
       snap_left  := b :: snap_left s;
       snap_head  := r;
       snap_right := rs;
       snap_base  := snap_base s + 2 |}
  = tape_cells (set_head s b).
Proof.
  intros s q b r rs E. unfold tape_cells, set_head. simpl.
  rewrite E. simpl.
  replace (snap_base s + 2 - 2) with (snap_base s) by lia.
  repeat rewrite <- app_assoc. reflexivity.
Qed.

Lemma tape_cells_left_move : forall s q b l ls,
  snap_left s = l :: ls ->
  tape_cells
    {| snap_state := q;
       snap_left  := ls;
       snap_head  := l;
       snap_right := b :: snap_right s;
       snap_base  := snap_base s - 2 |}
  = tape_cells (set_head s b).
Proof.
  intros s q b l ls E. unfold tape_cells, set_head. simpl.
  rewrite E. simpl.
  replace (snap_base s - 2 + 2) with (snap_base s) by lia.
  repeat rewrite <- app_assoc. reflexivity.
Qed.

Lemma tape_cells_left_extend : forall s q b,
  snap_left s = [] ->
  tape_cells
    {| snap_state := q;
       snap_left  := [];
       snap_head  := 0%nat;
       snap_right := b :: snap_right s;
       snap_base  := snap_base s - 2 |}
  = (snap_base s - 2, 0%nat) :: tape_cells (set_head s b).
Proof.
  intros s q b E. unfold tape_cells, set_head. simpl.
  rewrite E. simpl.
  replace (snap_base s - 2 + 2) with (snap_base s) by lia.
  reflexivity.
Qed.

Lemma move_head_right_encode : forall s b r rs,
  snap_right s = r :: rs ->
  move_head (encode_config (set_head s b)) 0 (snap_base s + 2) =
  encode_config
    {| snap_state := snap_state s;
       snap_left  := b :: snap_left s;
       snap_head  := r;
       snap_right := rs;
       snap_base  := snap_base s + 2 |}.
Proof.
  intros s b r rs E.
  unfold move_head, encode_config, set_head. simpl.
  rewrite (tape_cells_right_move s (snap_state s) b r rs E).
  rewrite filter_is_next_app_head. reflexivity.
Qed.

Lemma move_head_left_encode : forall s b l ls,
  snap_left s = l :: ls ->
  move_head (encode_config (set_head s b)) 0 (snap_base s - 2) =
  encode_config
    {| snap_state := snap_state s;
       snap_left  := ls;
       snap_head  := l;
       snap_right := b :: snap_right s;
       snap_base  := snap_base s - 2 |}.
Proof.
  intros s b l ls E.
  unfold move_head, encode_config, set_head. simpl.
  rewrite (tape_cells_left_move s (snap_state s) b l ls E).
  rewrite filter_is_next_app_head. reflexivity.
Qed.

Lemma insert_after_encode : forall s new,
  insert_after 0 new (control_node s :: map cell_to_node (tape_cells s)) =
  control_node s :: new :: map cell_to_node (tape_cells s).
Proof.
  intros. simpl. reflexivity.
Qed.

Lemma extend_left_encode : forall s b,
  snap_left s = [] ->
  extend_left (encode_config (set_head s b)) 0 (snap_base s) (snap_base s - 2) =
  encode_config
    {| snap_state := snap_state s;
       snap_left  := [];
       snap_head  := 0%nat;
       snap_right := b :: snap_right s;
       snap_base  := snap_base s - 2 |}.
Proof.
  intros s b E.
  unfold extend_left, encode_config.
  rewrite (tape_cells_left_extend s (snap_state s) b E).
  simpl.
  rewrite filter_is_next_app_head.
  assert (Hcells : tape_cells (set_head s b) =
                   (snap_base s, b) :: tape_right (snap_right s) (snap_base s)).
  { unfold tape_cells, set_head. rewrite E. simpl. reflexivity. }
  rewrite Hcells in *. simpl.
  unfold control_node, cell_to_node, chain_edges. simpl. reflexivity.
Qed.

Lemma chain_edges_acc_set_assocZ : forall cells last z b,
  chain_edges_acc last (set_assocZ z b cells) = chain_edges_acc last cells.
Proof.
  induction cells as [| [z' a] rest IH]; intros last z b.
  - reflexivity.
  - simpl. destruct (Z.eqb z z') eqn:E.
    + reflexivity.
    + simpl. rewrite IH. reflexivity.
Qed.

Lemma chain_edges_set_assocZ : forall cells z b,
  chain_edges (set_assocZ z b cells) = chain_edges cells.
Proof.
  intros. destruct cells as [| [z' a] rest].
  - reflexivity.
  - simpl. destruct (Z.eqb z z') eqn:E; simpl.
    + reflexivity.
    + apply chain_edges_acc_set_assocZ.
Qed.

Lemma tape_cells_set_state_head : forall s q b,
  tape_cells (set_state_head s q b) = tape_cells (set_head s b).
Proof.
  intros. unfold tape_cells, set_state_head, set_head. simpl. reflexivity.
Qed.

Lemma set_assocZ_tape_cells_state : forall s q b,
  set_assocZ (snap_base s) b (tape_cells s) = tape_cells (set_state_head s q b).
Proof.
  intros. rewrite tape_cells_set_state_head. apply set_assocZ_tape_cells.
Qed.

Lemma set_cell_set_control_encode : forall s q b,
  set_cell (set_control (encode_config s) q) (snap_base s) b =
  encode_config (set_state_head s q b).
Proof.
  intros.
  assert (Htarget :
    encode_config (set_state_head s q b) =
    {| graph_nodes := Node 0 (ControlNode q) :: map cell_to_node (set_assocZ (snap_base s) b (tape_cells s));
       graph_edges := chain_edges (tape_cells s) ++ [Edge 0 HeadAtEdge (snap_base s)] |}).
  { unfold encode_config.
    rewrite <- (set_assocZ_tape_cells_state s q b).
    rewrite chain_edges_set_assocZ.
    unfold control_node. simpl. reflexivity. }
  rewrite Htarget. rewrite set_control_encode.
  unfold set_cell. simpl. rewrite set_cell_nodes_cells. reflexivity.
Qed.

Lemma valid_set_state_head : forall s q b,
  valid_tm_config s -> valid_tm_config (set_state_head s q b).
Proof. intros. unfold valid_tm_config, set_state_head in *. simpl. exact H. Qed.

Lemma find_cell_set_state_head_next : forall s q b r rs,
  valid_tm_config s ->
  snap_right s = r :: rs ->
  find_cell (encode_config (set_state_head s q b)) (snap_base s + 2) = Some r.
Proof.
  intros. change (find_cell (encode_config (set_state_head s q b))
                   (snap_base (set_state_head s q b) + 2) = Some r).
  apply (find_cell_encode_next (set_state_head s q b) r rs).
  - apply valid_set_state_head. exact H.
  - simpl. exact H0.
Qed.

Lemma find_cell_set_state_head_next_absent : forall s q b,
  valid_tm_config s ->
  snap_right s = [] ->
  find_cell (encode_config (set_state_head s q b)) (snap_base s + 2) = None.
Proof.
  intros. change (find_cell (encode_config (set_state_head s q b))
                   (snap_base (set_state_head s q b) + 2) = None).
  apply (find_cell_encode_next_absent (set_state_head s q b)).
  - apply valid_set_state_head. exact H.
  - simpl. exact H0.
Qed.

Lemma find_cell_set_state_head_prev : forall s q b l ls,
  valid_tm_config s ->
  snap_left s = l :: ls ->
  find_cell (encode_config (set_state_head s q b)) (snap_base s - 2) = Some l.
Proof.
  intros. change (find_cell (encode_config (set_state_head s q b))
                   (snap_base (set_state_head s q b) - 2) = Some l).
  apply (find_cell_encode_prev (set_state_head s q b) l ls).
  - apply valid_set_state_head. exact H.
  - simpl. exact H0.
Qed.

Lemma find_cell_set_state_head_prev_absent : forall s q b,
  valid_tm_config s ->
  snap_left s = [] ->
  find_cell (encode_config (set_state_head s q b)) (snap_base s - 2) = None.
Proof.
  intros. change (find_cell (encode_config (set_state_head s q b))
                   (snap_base (set_state_head s q b) - 2) = None).
  apply (find_cell_encode_prev_absent (set_state_head s q b)).
  - apply valid_set_state_head. exact H.
  - simpl. exact H0.
Qed.

(* 状态已由 set_control 更新后的扩展/移动版本。 *)
Lemma move_head_right_encode_state : forall s q b r rs,
  snap_right s = r :: rs ->
  move_head (encode_config (set_state_head s q b)) 0 (snap_base s + 2) =
  encode_config
    {| snap_state := q;
       snap_left  := b :: snap_left s;
       snap_head  := r;
       snap_right := rs;
       snap_base  := snap_base s + 2 |}.
Proof.
  intros s q b r rs E.
  unfold move_head, encode_config.
  rewrite tape_cells_set_state_head.
  rewrite (tape_cells_right_move s q b r rs E).
  simpl.
  rewrite filter_is_next_app_head. reflexivity.
Qed.

Lemma move_head_left_encode_state : forall s q b l ls,
  snap_left s = l :: ls ->
  move_head (encode_config (set_state_head s q b)) 0 (snap_base s - 2) =
  encode_config
    {| snap_state := q;
       snap_left  := ls;
       snap_head  := l;
       snap_right := b :: snap_right s;
       snap_base  := snap_base s - 2 |}.
Proof.
  intros s q b l ls E.
  unfold move_head, encode_config.
  rewrite tape_cells_set_state_head.
  rewrite (tape_cells_left_move s q b l ls E).
  simpl.
  rewrite filter_is_next_app_head. reflexivity.
Qed.

Lemma extend_right_encode_state : forall s q b,
  snap_right s = [] ->
  extend_right (encode_config (set_state_head s q b)) 0 (snap_base s) (snap_base s + 2) =
  encode_config
    {| snap_state := q;
       snap_left  := b :: snap_left s;
       snap_head  := 0%nat;
       snap_right := [];
       snap_base  := snap_base s + 2 |}.
Proof.
  intros s q b E.
  unfold extend_right, encode_config.
  rewrite tape_cells_set_state_head.
  rewrite (tape_cells_right_extend s q b E).
  rewrite map_app. simpl.
  rewrite filter_is_next_app_head.
  rewrite chain_edges_snoc.
  - rewrite last_id_any_tape_cells_right_empty; [|exact E].
    rewrite app_single_single.
    unfold control_node, set_head, cell_to_node. simpl. reflexivity.
  - unfold tape_cells, set_head. simpl. rewrite E. simpl.
    destruct (tape_left (snap_left s) (snap_base s)) eqn:Eleft.
    + simpl. intro H. discriminate H.
    + simpl. intro H. discriminate H.
Qed.

Lemma extend_left_encode_state : forall s q b,
  snap_left s = [] ->
  extend_left (encode_config (set_state_head s q b)) 0 (snap_base s) (snap_base s - 2) =
  encode_config
    {| snap_state := q;
       snap_left  := [];
       snap_head  := 0%nat;
       snap_right := b :: snap_right s;
       snap_base  := snap_base s - 2 |}.
Proof.
  intros s q b E.
  unfold extend_left, encode_config.
  rewrite tape_cells_set_state_head.
  rewrite (tape_cells_left_extend s q b E).
  simpl.
  rewrite filter_is_next_app_head.
  assert (Hcells : tape_cells (set_head s b) =
                   (snap_base s, b) :: tape_right (snap_right s) (snap_base s)).
  { unfold tape_cells, set_head. rewrite E. simpl. reflexivity. }
  rewrite Hcells in *. simpl.
  unfold control_node, cell_to_node, chain_edges. simpl. reflexivity.
Qed.

(* ---------------------------------------------------------------------
   fresh id 与规范编码
   --------------------------------------------------------------------- *)

Lemma assocZ_none_set_assocZ : forall cells z x b,
  assocZ z cells = None ->
  assocZ z (set_assocZ x b cells) = None.
Proof.
  induction cells as [| [z' a] rest IH]; intros z x b H.
  - reflexivity.
  - simpl in H. simpl. destruct (Z.eqb z z') eqn:E.
    + discriminate.
    + destruct (Z.eqb x z') eqn:E'; simpl.
      * rewrite E. exact H.
      * rewrite E. apply IH. exact H.
Qed.

Lemma find_node_encode_next_absent : forall s q b,
  valid_tm_config s ->
  snap_right s = [] ->
  find_node (encode_config (set_state_head s q b)) (snap_base s + 2) = None.
Proof.
  intros s q b Hodd Eright.
  unfold find_node, encode_config. simpl.
  assert (Hnz : Z.eqb (snap_base s + 2) 0 = false).
  { apply Z.eqb_neq. pose proof (Z_odd_step_right (snap_base s) Hodd). intro Ez.
    rewrite Ez in H. simpl in H. discriminate. }
  rewrite Hnz. simpl.
  rewrite find_node_cells.
  assert (Ha : assocZ (snap_base s + 2) (tape_cells (set_state_head s q b)) = None).
  { rewrite <- (set_assocZ_tape_cells_state s q b).
    apply assocZ_none_set_assocZ.
    apply assocZ_none_iff. intros Hin.
    apply in_map_iff in Hin. destruct Hin as [[z a] [Hz Hb]].
    simpl in Hz. subst z.
    apply tape_cells_next_absent in Hb; [contradiction|exact Eright]. }
  rewrite Ha. reflexivity.
Qed.

Lemma find_node_encode_prev_absent : forall s q b,
  valid_tm_config s ->
  snap_left s = [] ->
  find_node (encode_config (set_state_head s q b)) (snap_base s - 2) = None.
Proof.
  intros s q b Hodd Eleft.
  unfold find_node, encode_config. simpl.
  assert (Hnz : Z.eqb (snap_base s - 2) 0 = false).
  { apply Z.eqb_neq. pose proof (Z_odd_step_left (snap_base s) Hodd). intro Ez.
    rewrite Ez in H. simpl in H. discriminate. }
  rewrite Hnz. simpl.
  rewrite find_node_cells.
  assert (Ha : assocZ (snap_base s - 2) (tape_cells (set_state_head s q b)) = None).
  { rewrite <- (set_assocZ_tape_cells_state s q b).
    apply assocZ_none_set_assocZ.
    apply assocZ_none_iff. intros Hin.
    apply in_map_iff in Hin. destruct Hin as [[z a] [Hz Hb]].
    simpl in Hz. subst z.
    apply tape_cells_prev_absent in Hb; [contradiction|exact Eleft]. }
  rewrite Ha. reflexivity.
Qed.

Lemma node_exists_encode_next_absent : forall s q b,
  valid_tm_config s ->
  snap_right s = [] ->
  node_exists (encode_config (set_state_head s q b)) (snap_base s + 2) = false.
Proof.
  intros. unfold node_exists.
  rewrite find_node_encode_next_absent; [reflexivity|exact H|exact H0].
Qed.

Lemma node_exists_encode_prev_absent : forall s q b,
  valid_tm_config s ->
  snap_left s = [] ->
  node_exists (encode_config (set_state_head s q b)) (snap_base s - 2) = false.
Proof.
  intros. unfold node_exists.
  rewrite find_node_encode_prev_absent; [reflexivity|exact H|exact H0].
Qed.

Lemma fresh_right_set_state_head_empty : forall s q b,
  valid_tm_config s ->
  snap_right s = [] ->
  fresh_right (encode_config (set_state_head s q b)) (snap_base s) = snap_base s + 2.
Proof.
  intros. unfold fresh_right.
  rewrite node_exists_encode_next_absent; [reflexivity|exact H|exact H0].
Qed.

Lemma fresh_left_set_state_head_empty : forall s q b,
  valid_tm_config s ->
  snap_left s = [] ->
  fresh_left (encode_config (set_state_head s q b)) (snap_base s) = snap_base s - 2.
Proof.
  intros. unfold fresh_left.
  rewrite node_exists_encode_prev_absent; [reflexivity|exact H|exact H0].
Qed.

Lemma find_next_set_state_head_some : forall s q b r rs,
  snap_right s = r :: rs ->
  find_next (encode_config (set_state_head s q b)) (snap_base s) =
  Some (snap_base s + 2).
Proof.
  intros. change (find_next (encode_config (set_state_head s q b))
                   (snap_base (set_state_head s q b)) =
                 Some (snap_base (set_state_head s q b) + 2)).
  apply (find_next_encode_some (set_state_head s q b) r rs). exact H.
Qed.

Lemma find_next_set_state_head_none : forall s q b,
  snap_right s = [] ->
  find_next (encode_config (set_state_head s q b)) (snap_base s) = None.
Proof.
  intros. change (find_next (encode_config (set_state_head s q b))
                   (snap_base (set_state_head s q b)) = None).
  apply (find_next_encode_none (set_state_head s q b)). exact H.
Qed.

Lemma find_prev_set_state_head_some : forall s q b l ls,
  snap_left s = l :: ls ->
  find_prev (encode_config (set_state_head s q b)) (snap_base s) =
  Some (snap_base s - 2).
Proof.
  intros. change (find_prev (encode_config (set_state_head s q b))
                   (snap_base (set_state_head s q b)) =
                 Some (snap_base (set_state_head s q b) - 2)).
  apply (find_prev_encode_some (set_state_head s q b) l ls). exact H.
Qed.

Lemma find_prev_set_state_head_none : forall s q b,
  snap_left s = [] ->
  find_prev (encode_config (set_state_head s q b)) (snap_base s) = None.
Proof.
  intros. change (find_prev (encode_config (set_state_head s q b))
                   (snap_base (set_state_head s q b)) = None).
  apply (find_prev_encode_none (set_state_head s q b)). exact H.
Qed.

Lemma max_id_list_ge_m : forall nodes m,
  m <= max_id_list m nodes.
Proof.
  induction nodes as [| n rest IH]; intros m.
  - apply Z.le_refl.
  - simpl. apply Z.le_trans with (Z.max m (node_id n)).
    + lia.
    + apply IH.
Qed.

Lemma max_id_list_ge_node : forall nodes m n,
  In n nodes -> node_id n <= max_id_list m nodes.
Proof.
  induction nodes as [| x rest IH]; intros m n Hin.
  - inversion Hin.
  - simpl. destruct Hin as [Heq | Hin].
    + rewrite <- Heq. apply Z.le_trans with (Z.max m (node_id x)).
      * lia.
      * apply max_id_list_ge_m.
    + apply IH. exact Hin.
Qed.

Lemma min_id_list_le_m : forall nodes m,
  min_id_list m nodes <= m.
Proof.
  induction nodes as [| n rest IH]; intros m.
  - apply Z.le_refl.
  - simpl. apply Z.le_trans with (Z.min m (node_id n)).
    + apply IH.
    + lia.
Qed.

Lemma min_id_list_le_node : forall nodes m n,
  In n nodes -> min_id_list m nodes <= node_id n.
Proof.
  induction nodes as [| a rest IH]; intros m n Hin.
  - inversion Hin.
  - simpl. destruct Hin as [Heq | Hin].
    + rewrite <- Heq. apply Z.le_trans with (Z.min m (node_id a)).
      * apply min_id_list_le_m.
      * lia.
    + apply IH. exact Hin.
Qed.

Lemma max_id_ge_node : forall g n,
  In n (graph_nodes g) -> node_id n <= max_id g.
Proof. intros. unfold max_id. apply max_id_list_ge_node. exact H. Qed.

Lemma min_id_le_node : forall g n,
  In n (graph_nodes g) -> min_id g <= node_id n.
Proof. intros. unfold min_id. apply min_id_list_le_node. exact H. Qed.

Lemma find_node_fresh_right : forall g cur,
  find_node g (fresh_right g cur) = None.
Proof.
  intros g cur. unfold fresh_right, node_exists.
  destruct (find_node g (cur + 2)) as [n|] eqn:E.
  - destruct (find_node g (Z.succ (max_id g))) as [n'|] eqn:E'; [|reflexivity].
    pose proof (find_node_some_in _ _ _ E') as Hin.
    pose proof (max_id_ge_node _ _ Hin) as Hle.
    pose proof (find_node_id _ _ _ E') as Hid.
    rewrite Hid in Hle. lia.
  - exact E.
Qed.

Lemma find_node_fresh_left : forall g cur,
  find_node g (fresh_left g cur) = None.
Proof.
  intros g cur. unfold fresh_left, node_exists.
  destruct (find_node g (cur - 2)) as [n|] eqn:E.
  - destruct (find_node g (Z.pred (min_id g))) as [n'|] eqn:E'; [|reflexivity].
    pose proof (find_node_some_in _ _ _ E') as Hin.
    pose proof (min_id_le_node _ _ Hin) as Hle.
    pose proof (find_node_id _ _ _ E') as Hid.
    rewrite Hid in Hle. lia.
  - exact E.
Qed.

Lemma fresh_right_not_exists : forall g cur,
  node_exists g (fresh_right g cur) = false.
Proof.
  intros. unfold node_exists. rewrite find_node_fresh_right. reflexivity.
Qed.

Lemma fresh_left_not_exists : forall g cur,
  node_exists g (fresh_left g cur) = false.
Proof.
  intros. unfold node_exists. rewrite find_node_fresh_left. reflexivity.
Qed.
