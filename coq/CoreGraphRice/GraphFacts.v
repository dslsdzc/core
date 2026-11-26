(* =====================================================================
   GraphFacts.v — 编码图的查找与解码性质

   这些引理把“图上的局部查找”与“快照的列表结构”对齐。它们是
   单步模拟证明的直接基础。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph.
Import ListNotations.
Open Scope Z_scope.

(* ---------------------------------------------------------------------
   assocZ：按坐标查找磁带单元
   --------------------------------------------------------------------- *)

Fixpoint assocZ (z : Z) (cells : list ((Z * nat)%type)) : option nat :=
  match cells with
  | [] => None
  | (z', a) :: rest =>
    if Z.eqb z z' then Some a else assocZ z rest
  end.

Lemma assocZ_some_in : forall cells z a,
  assocZ z cells = Some a -> In (z, a) cells.
Proof.
  induction cells as [| [z' a'] rest IH]; intros z a H.
  - simpl in H. discriminate.
  - simpl in H. destruct (Z.eqb z z') eqn:E.
    + apply Z.eqb_eq in E. rewrite E. inversion H. subst a. left. reflexivity.
    + right. apply IH. exact H.
Qed.

Lemma assocZ_none_iff : forall cells z,
  assocZ z cells = None <-> ~ In z (map fst cells).
Proof.
  induction cells as [| [z' a'] rest IH]; intros z.
  - simpl. split; [intros _ H; inversion H|intros _; reflexivity].
  - simpl. destruct (Z.eqb z z') eqn:E.
    + apply Z.eqb_eq in E. rewrite E.
      split.
      * intros H. discriminate.
      * intros H. exfalso. apply H. left. reflexivity.
    + split.
      * intros H Hin. apply IH in H.
        simpl in Hin. destruct Hin as [Hz | Hin].
        -- subst z. apply Z.eqb_neq in E. contradiction.
        -- exfalso. apply H. exact Hin.
      * intros H. apply IH. intros Hin. apply H.
        simpl. right. exact Hin.
Qed.

Lemma assocZ_app_none_left : forall cells1 cells2 z,
  (forall a, ~ In (z, a) cells1) ->
  assocZ z (cells1 ++ cells2) = assocZ z cells2.
Proof.
  induction cells1 as [| [z' a'] rest IH]; intros cells2 z H.
  - reflexivity.
  - simpl. destruct (Z.eqb z z') eqn:E.
    + apply Z.eqb_eq in E. subst z.
      exfalso. apply (H a'). left. reflexivity.
    + apply IH. intros b Hin. apply (H b). right. exact Hin.
Qed.

Lemma assocZ_app_some_left : forall cells1 cells2 z a,
  assocZ z cells1 = Some a ->
  assocZ z (cells1 ++ cells2) = Some a.
Proof.
  induction cells1 as [| [z' a'] rest IH]; intros cells2 z a H.
  - simpl in H. discriminate.
  - simpl in H. simpl. destruct (Z.eqb z z') eqn:E.
    + exact H.
    + apply IH. exact H.
Qed.

Lemma assocZ_singleton : forall z a,
  assocZ z [(z, a)] = Some a.
Proof.
  intros. simpl. rewrite Z.eqb_refl. reflexivity.
Qed.

(* ---------------------------------------------------------------------
   find_node 与磁带单元
   --------------------------------------------------------------------- *)

Lemma find_node_cells : forall cells z,
  find_node_list z (map cell_to_node cells) =
  match assocZ z cells with
  | Some a => Some (Node z (CellNode a))
  | None => None
  end.
Proof.
  induction cells as [| [z' a'] rest IH]; intros z.
  - reflexivity.
  - simpl. destruct (Z.eqb z z') eqn:E; simpl.
    + apply Z.eqb_eq in E. subst z. reflexivity.
    + apply IH.
Qed.

Lemma find_node_control : forall s z,
  find_node (encode_config s) z =
  if Z.eqb z 0 then Some (control_node s)
  else
    match assocZ z (tape_cells s) with
    | Some a => Some (Node z (CellNode a))
    | None => None
    end.
Proof.
  intros. unfold find_node, encode_config. simpl.
  destruct (Z.eqb z 0) eqn:E.
  - reflexivity.
  - rewrite find_node_cells. destruct (assocZ z (tape_cells s)); reflexivity.
Qed.

(* ---------------------------------------------------------------------
   磁带坐标的序关系
   --------------------------------------------------------------------- *)

Lemma tape_left_ids_lt : forall left base z a,
  In (z, a) (tape_left left base) -> z < base.
Proof.
  induction left as [| l rest IH]; intros base z a Hin.
  - simpl in Hin. inversion Hin.
  - simpl in Hin. apply in_app_or in Hin. destruct Hin as [Hin | Hin].
    + apply IH in Hin. lia.
    + destruct Hin as [Heq | Hf].
      * injection Heq as Hz Ha. subst z. lia.
      * inversion Hf.
Qed.

Lemma tape_right_ids_gt : forall right base z a,
  In (z, a) (tape_right right base) -> z > base.
Proof.
  induction right as [| r rest IH]; intros base z a Hin.
  - simpl in Hin. inversion Hin.
  - simpl in Hin. destruct Hin as [Hin | Hin].
    + inversion Hin. subst. lia.
    + apply IH in Hin. lia.
Qed.

Lemma tape_left_no_base : forall left base a,
  ~ In (base, a) (tape_left left base).
Proof.
  intros left base a Hin. pose proof (tape_left_ids_lt left base base a Hin). lia.
Qed.

Lemma tape_right_no_base : forall right base a,
  ~ In (base, a) (tape_right right base).
Proof.
  intros right base a Hin. pose proof (tape_right_ids_gt right base base a Hin). lia.
Qed.

Lemma in_singleton_pair : forall (z z' : Z) (a a' : nat),
  In (z, a) [(z', a')] <-> z = z' /\ a = a'.
Proof.
  intros. simpl. split.
  - intros [H | H].
    + injection H as Hz Ha. auto.
    + inversion H.
  - intros [-> ->]. left. reflexivity.
Qed.

Lemma tape_cells_in : forall s z a,
  In (z, a) (tape_cells s) <->
  (z = snap_base s /\ a = snap_head s) \/
  In (z, a) (tape_left (snap_left s) (snap_base s)) \/
  In (z, a) (tape_right (snap_right s) (snap_base s)).
Proof.
  intros. unfold tape_cells.
  repeat rewrite in_app_iff. rewrite in_singleton_pair. tauto.
Qed.

Lemma tape_cells_base : forall s,
  In (snap_base s, snap_head s) (tape_cells s).
Proof.
  intros. rewrite tape_cells_in. left. split; reflexivity.
Qed.

Lemma tape_cells_base_unique : forall s a,
  In (snap_base s, a) (tape_cells s) -> a = snap_head s.
Proof.
  intros s a Hin. rewrite tape_cells_in in Hin.
  destruct Hin as [[_ H] | [H | H]]; subst; auto.
  - pose proof (tape_left_no_base (snap_left s) (snap_base s) a H). contradiction.
  - pose proof (tape_right_no_base (snap_right s) (snap_base s) a H). contradiction.
Qed.

Lemma tape_cells_next_in : forall s r rs,
  snap_right s = r :: rs ->
  In (snap_base s + 2, r) (tape_cells s).
Proof.
  intros s r rs E. rewrite tape_cells_in. right. right.
  unfold tape_right. rewrite E. simpl. left. reflexivity.
Qed.

Lemma tape_cells_next_absent : forall s a,
  snap_right s = [] ->
  ~ In (snap_base s + 2, a) (tape_cells s).
Proof.
  intros s a E Hin. rewrite tape_cells_in in Hin.
  destruct Hin as [[Hz _] | [H | H]]; subst.
  - lia.
  - pose proof (tape_left_ids_lt (snap_left s) (snap_base s) (snap_base s + 2) a H). lia.
  - unfold tape_right in H. rewrite E in H. inversion H.
Qed.

Lemma tape_cells_prev_in : forall s l ls,
  snap_left s = l :: ls ->
  In (snap_base s - 2, l) (tape_cells s).
Proof.
  intros s l ls E. rewrite tape_cells_in. right. left.
  unfold tape_left. rewrite E. simpl.
  apply in_app_iff. right. left. reflexivity.
Qed.

Lemma tape_cells_prev_absent : forall s a,
  snap_left s = [] ->
  ~ In (snap_base s - 2, a) (tape_cells s).
Proof.
  intros s a E Hin. rewrite tape_cells_in in Hin.
  destruct Hin as [[Hz _] | [H | H]]; subst.
  - lia.
  - unfold tape_left in H. rewrite E in H. inversion H.
  - pose proof (tape_right_ids_gt (snap_right s) (snap_base s) (snap_base s - 2) a H). lia.
Qed.

(* ---------------------------------------------------------------------
   规范编码上的 find_cell
   --------------------------------------------------------------------- *)

Lemma find_cell_encode_base : forall s,
  valid_tm_config s ->
  find_cell (encode_config s) (snap_base s) = Some (snap_head s).
Proof.
  intros s Hodd. unfold find_cell.
  rewrite find_node_control.
  assert (Hnz : Z.eqb (snap_base s) 0 = false).
  { apply Z.eqb_neq. intro E. unfold valid_tm_config in Hodd. rewrite E in Hodd. simpl in Hodd. discriminate. }
  rewrite Hnz. simpl.
  assert (Ha : assocZ (snap_base s) (tape_cells s) = Some (snap_head s)).
  { unfold tape_cells.
    rewrite assocZ_app_none_left.
    - rewrite assocZ_app_some_left with (z := snap_base s) (a := snap_head s).
      + reflexivity.
      + apply assocZ_singleton.
    - intros a H. apply tape_left_no_base in H. contradiction. }
  rewrite Ha. reflexivity.
Qed.

Lemma find_cell_encode_next : forall s r rs,
  valid_tm_config s ->
  snap_right s = r :: rs ->
  find_cell (encode_config s) (snap_base s + 2) = Some r.
Proof.
  intros s r rs Hodd E. unfold find_cell.
  rewrite find_node_control.
  assert (Ho : Z.odd (snap_base s + 2) = true) by (apply Z_odd_step_right; exact Hodd).
  assert (Hnz : Z.eqb (snap_base s + 2) 0 = false).
  { apply Z.eqb_neq. intro Ez. rewrite Ez in Ho. simpl in Ho. discriminate. }
  rewrite Hnz. simpl.
  assert (Ha : assocZ (snap_base s + 2) (tape_cells s) = Some r).
  { unfold tape_cells.
    rewrite assocZ_app_none_left.
    - rewrite assocZ_app_none_left.
      + unfold tape_right. rewrite E. simpl. rewrite Z.eqb_refl. reflexivity.
      + intros b H. simpl in H. destruct H as [Heq | Hf].
        * injection Heq as Hz Hb. lia.
        * inversion Hf.
    - intros b H. pose proof (tape_left_ids_lt (snap_left s) (snap_base s) (snap_base s + 2) b H). lia. }
  rewrite Ha. reflexivity.
Qed.

Lemma find_cell_encode_next_absent : forall s,
  valid_tm_config s ->
  snap_right s = [] ->
  find_cell (encode_config s) (snap_base s + 2) = None.
Proof.
  intros s Hodd E. unfold find_cell.
  rewrite find_node_control.
  assert (Ho : Z.odd (snap_base s + 2) = true) by (apply Z_odd_step_right; exact Hodd).
  assert (Hnz : Z.eqb (snap_base s + 2) 0 = false).
  { apply Z.eqb_neq. intro Ez. rewrite Ez in Ho. simpl in Ho. discriminate. }
  rewrite Hnz. simpl.
  assert (Ha : assocZ (snap_base s + 2) (tape_cells s) = None).
  { apply assocZ_none_iff. intros Hin.
    apply in_map_iff in Hin. destruct Hin as [[z b] [Hz Hb]].
    simpl in Hz; rewrite Hz in Hb. apply tape_cells_next_absent in Hb; [contradiction|exact E]. }
  rewrite Ha. reflexivity.
Qed.

Lemma find_cell_encode_prev : forall s l ls,
  valid_tm_config s ->
  snap_left s = l :: ls ->
  find_cell (encode_config s) (snap_base s - 2) = Some l.
Proof.
  intros s l ls Hodd E. unfold find_cell.
  rewrite find_node_control.
  assert (Ho : Z.odd (snap_base s - 2) = true) by (apply Z_odd_step_left; exact Hodd).
  assert (Hnz : Z.eqb (snap_base s - 2) 0 = false).
  { apply Z.eqb_neq. intro Ez. rewrite Ez in Ho. simpl in Ho. discriminate. }
  rewrite Hnz. simpl.
  assert (Ha : assocZ (snap_base s - 2) (tape_cells s) = Some l).
  { assert (Hleft : assocZ (snap_base s - 2) (tape_left (l :: ls) (snap_base s)) = Some l).
    { simpl.
      rewrite assocZ_app_none_left.
      - apply assocZ_singleton.
      - intros b H. apply tape_left_ids_lt in H. lia. }
    unfold tape_cells. rewrite E.
    apply (assocZ_app_some_left (tape_left (l :: ls) (snap_base s))
             ([(snap_base s, snap_head s)] ++ tape_right (snap_right s) (snap_base s))
             (snap_base s - 2) l).
    exact Hleft. }
  rewrite Ha. reflexivity.
Qed.

Lemma find_cell_encode_prev_absent : forall s,
  valid_tm_config s ->
  snap_left s = [] ->
  find_cell (encode_config s) (snap_base s - 2) = None.
Proof.
  intros s Hodd E. unfold find_cell.
  rewrite find_node_control.
  assert (Ho : Z.odd (snap_base s - 2) = true) by (apply Z_odd_step_left; exact Hodd).
  assert (Hnz : Z.eqb (snap_base s - 2) 0 = false).
  { apply Z.eqb_neq. intro Ez. rewrite Ez in Ho. simpl in Ho. discriminate. }
  rewrite Hnz. simpl.
  assert (Ha : assocZ (snap_base s - 2) (tape_cells s) = None).
  { apply assocZ_none_iff. intros Hin.
    apply in_map_iff in Hin. destruct Hin as [[z b] [Hz Hb]].
    simpl in Hz; rewrite Hz in Hb. apply tape_cells_prev_absent in Hb; [contradiction|exact E]. }
  rewrite Ha. reflexivity.
Qed.

(* ---------------------------------------------------------------------
   控制节点与头边的规范查找
   --------------------------------------------------------------------- *)

Lemma find_control_encode : forall s,
  find_control (encode_config s) = Some (control_node s).
Proof.
  intros. unfold find_control, encode_config. simpl. reflexivity.
Qed.

Lemma find_head_chain_append : forall cells e,
  edge_label_of e = HeadAtEdge ->
  find_head_list (chain_edges cells ++ [e]) = Some e.
Proof.
  induction cells as [| [z a] rest IH]; intros e He.
  - simpl. rewrite He. reflexivity.
  - destruct rest as [| [z' a'] rest'].
    + simpl. rewrite He. reflexivity.
    + simpl. apply IH. exact He.
Qed.

Lemma find_head_encode : forall s,
  find_head (encode_config s) = Some (Edge 0 HeadAtEdge (snap_base s)).
Proof.
  intros. unfold find_head, encode_config. simpl.
  apply find_head_chain_append. reflexivity.
Qed.

(* ---------------------------------------------------------------------
   磁带链的边：序列拼接与末单元
   --------------------------------------------------------------------- *)

Definition is_next_edge (e : edge) : bool :=
  match edge_label_of e with
  | NextEdge => true
  | HeadAtEdge => false
  end.

Lemma filter_is_next_chain_acc : forall cells last,
  filter is_next_edge (chain_edges_acc last cells) = chain_edges_acc last cells.
Proof.
  induction cells as [| [z a] rest IH]; intros last.
  - reflexivity.
  - simpl. rewrite IH. reflexivity.
Qed.

Lemma filter_is_next_chain : forall cells,
  filter is_next_edge (chain_edges cells) = chain_edges cells.
Proof.
  intros. destruct cells as [| [z a] rest]; simpl.
  - reflexivity.
  - apply filter_is_next_chain_acc.
Qed.

Fixpoint last_id (last : Z) (cells : list ((Z * nat)%type)) : Z :=
  match cells with
  | [] => last
  | (z, _) :: rest => last_id z rest
  end.

Definition last_id_any (cells : list ((Z * nat)%type)) : Z :=
  match cells with
  | [] => 0
  | (z, _) :: rest => last_id z rest
  end.

Lemma last_id_app_single : forall cells last z a,
  last_id last (cells ++ [(z, a)]) = z.
Proof.
  induction cells as [| [z0 a0] rest IH]; intros last z a.
  - simpl. reflexivity.
  - simpl. apply IH.
Qed.

Lemma last_id_any_app_single : forall cells z a,
  last_id_any (cells ++ [(z, a)]) = z.
Proof.
  intros. destruct cells as [| [z0 a0] rest].
  - simpl. reflexivity.
  - simpl. apply last_id_app_single.
Qed.

Lemma chain_edges_acc_snoc : forall cells last z a,
  chain_edges_acc last (cells ++ [(z, a)]) =
  chain_edges_acc last cells ++ [Edge (last_id last cells) NextEdge z].
Proof.
  induction cells as [| [z0 a0] rest IH]; intros last z a.
  - simpl. reflexivity.
  - simpl. rewrite IH. reflexivity.
Qed.

Lemma chain_edges_snoc : forall cells z a,
  cells <> [] ->
  chain_edges (cells ++ [(z, a)]) =
  chain_edges cells ++ [Edge (last_id_any cells) NextEdge z].
Proof.
  intros cells z a Hne.
  destruct cells as [| [z0 a0] rest]; [contradiction|].
  simpl. rewrite chain_edges_acc_snoc. simpl. reflexivity.
Qed.

Lemma last_id_any_tape_cells_right_empty : forall s,
  snap_right s = [] ->
  last_id_any (tape_cells s) = snap_base s.
Proof.
  intros s E. unfold tape_cells. rewrite E. simpl.
  rewrite last_id_any_app_single. reflexivity.
Qed.

(* ---------------------------------------------------------------------
   解码：规范编码上的 labels_before / labels_from
   --------------------------------------------------------------------- *)

Lemma map_snd_tape_left : forall left base,
  map snd (tape_left left base) = rev left.
Proof.
  induction left as [| a rest IH]; intros base.
  - reflexivity.
  - simpl. rewrite map_app. simpl. rewrite IH. reflexivity.
Qed.

Lemma map_snd_tape_right : forall right base,
  map snd (tape_right right base) = right.
Proof.
  induction right as [| a rest IH]; intros base.
  - reflexivity.
  - simpl. rewrite IH. reflexivity.
Qed.

Lemma labels_after_map_cells : forall cells,
  labels_after (map cell_to_node cells) = map snd cells.
Proof.
  induction cells as [| [z a] rest IH].
  - reflexivity.
  - simpl. rewrite IH. reflexivity.
Qed.

Lemma labels_before_app_no_target : forall cells1 cells2 target,
  (forall z a, In (z, a) cells1 -> z <> target) ->
  labels_before (map cell_to_node (cells1 ++ cells2)) target =
  labels_after (map cell_to_node cells1) ++ labels_before (map cell_to_node cells2) target.
Proof.
  induction cells1 as [| [z a] rest IH]; intros cells2 target H.
  - reflexivity.
  - simpl. assert (Hz : z <> target) by (apply (H z a); left; reflexivity).
    destruct (Z.eqb z target) eqn:E.
    + apply Z.eqb_eq in E. contradiction.
    + simpl. rewrite IH.
      * reflexivity.
      * intros z' a' Hin. apply (H z' a'). right. exact Hin.
Qed.

Lemma labels_before_cons_hit : forall z a rest,
  labels_before (cell_to_node (z, a) :: rest) z = [].
Proof.
  intros. simpl. rewrite Z.eqb_refl. reflexivity.
Qed.

Lemma labels_before_tape_cells : forall s,
  labels_before (map cell_to_node (tape_cells s)) (snap_base s) =
  rev (snap_left s).
Proof.
  intros. unfold tape_cells.
  rewrite labels_before_app_no_target.
  - rewrite labels_after_map_cells.
    rewrite map_snd_tape_left.
    rewrite map_app. simpl. rewrite Z.eqb_refl. simpl.
    rewrite app_nil_r. reflexivity.
  - intros z a Hin. pose proof (tape_left_ids_lt (snap_left s) (snap_base s) z a Hin). lia.
Qed.

Lemma labels_from_app_no_target : forall cells1 cells2 target,
  (forall z a, In (z, a) cells1 -> z <> target) ->
  labels_from (map cell_to_node (cells1 ++ cells2)) target =
  labels_from (map cell_to_node cells2) target.
Proof.
  induction cells1 as [| [z a] rest IH]; intros cells2 target H.
  - reflexivity.
  - simpl. assert (Hz : z <> target) by (apply (H z a); left; reflexivity).
    destruct (Z.eqb z target) eqn:E.
    + apply Z.eqb_eq in E. contradiction.
    + apply IH. intros z' a' Hin. apply (H z' a'). right. exact Hin.
Qed.

Lemma labels_from_tape_cells : forall s,
  labels_from (map cell_to_node (tape_cells s)) (snap_base s) =
  snap_right s.
Proof.
  intros. unfold tape_cells.
  rewrite labels_from_app_no_target.
  - rewrite map_app. simpl. rewrite Z.eqb_refl. simpl.
    rewrite labels_after_map_cells.
    rewrite map_snd_tape_right. reflexivity.
  - intros z a Hin. pose proof (tape_left_ids_lt (snap_left s) (snap_base s) z a Hin). lia.
Qed.

Lemma base_nonzero_match : forall s,
  valid_tm_config s ->
  (match snap_base s with 0 => true | _ => false end) = false.
Proof.
  intros s H. destruct (snap_base s) eqn:Eb; simpl; try reflexivity.
  exfalso. unfold valid_tm_config in H. rewrite Eb in H. simpl in H. discriminate H.
Qed.

Lemma labels_before_encode : forall s,
  valid_tm_config s ->
  labels_before (encode_config s).(graph_nodes) (snap_base s) =
  rev (snap_left s).
Proof.
  intros s Hodd. unfold encode_config. simpl.
  assert (Hz : match snap_base s with 0 => true | _ => false end = false).
  { destruct (snap_base s) eqn:Eb; simpl; try reflexivity.
    exfalso. unfold valid_tm_config in Hodd. rewrite Eb in Hodd.
    simpl in Hodd. discriminate Hodd. }
  rewrite Hz. simpl. apply labels_before_tape_cells.
Qed.

Lemma labels_from_encode : forall s,
  valid_tm_config s ->
  labels_from (encode_config s).(graph_nodes) (snap_base s) =
  snap_right s.
Proof.
  intros s Hodd. unfold encode_config. simpl.
  assert (Hz : match snap_base s with 0 => true | _ => false end = false).
  { destruct (snap_base s) eqn:Eb; simpl; try reflexivity.
    exfalso. unfold valid_tm_config in Hodd. rewrite Eb in Hodd.
    simpl in Hodd. discriminate Hodd. }
  rewrite Hz. simpl. apply labels_from_tape_cells.
Qed.

Lemma decode_encode : forall s,
  valid_tm_config s ->
  decode_config (encode_config s) = Some s.
Proof.
  intros s Hodd.
  unfold decode_config.
  rewrite find_control_encode. simpl.
  rewrite find_head_encode. simpl.
  rewrite (base_nonzero_match s Hodd). simpl.
  rewrite find_cell_encode_base; [|exact Hodd].
  simpl.
  rewrite labels_before_tape_cells.
  rewrite labels_from_tape_cells.
  rewrite rev_involutive.
  destruct s. reflexivity.
Qed.

Lemma encode_config_injective : forall s t,
  valid_tm_config s -> valid_tm_config t ->
  encode_config s = encode_config t -> s = t.
Proof.
  intros s t Hs Ht Heq.
  pose proof (decode_encode s Hs) as Hsdec.
  pose proof (decode_encode t Ht) as Htdec.
  rewrite Heq in Hsdec. rewrite Htdec in Hsdec. inversion Hsdec. reflexivity.
Qed.

(* ---------------------------------------------------------------------
   Next/Prev 边查找
   --------------------------------------------------------------------- *)

Fixpoint find_next_edges (z : Z) (edges : list edge) : option Z :=
  match edges with
  | [] => None
  | e :: rest =>
    if andb (Z.eqb (edge_src e) z) (is_next_edge e)
    then Some (edge_dst e)
    else find_next_edges z rest
  end.

Definition find_next (g : graph) (z : Z) : option Z :=
  find_next_edges z (graph_edges g).

Fixpoint find_prev_edges (z : Z) (edges : list edge) : option Z :=
  match edges with
  | [] => None
  | e :: rest =>
    if andb (Z.eqb (edge_dst e) z) (is_next_edge e)
    then Some (edge_src e)
    else find_prev_edges z rest
  end.

Definition find_prev (g : graph) (z : Z) : option Z :=
  find_prev_edges z (graph_edges g).

(* ---------------------------------------------------------------------
   find_next / find_prev 与 chain_edges
   --------------------------------------------------------------------- *)

Lemma find_next_edges_app : forall z l1 l2,
  find_next_edges z (l1 ++ l2) =
  match find_next_edges z l1 with
  | Some d => Some d
  | None => find_next_edges z l2
  end.
Proof.
  intros z l1. induction l1 as [| e rest IH]; intros l2.
  - reflexivity.
  - simpl. destruct (andb (Z.eqb (edge_src e) z) (is_next_edge e)) eqn:E.
    + reflexivity.
    + apply IH.
Qed.

Lemma find_prev_edges_app : forall z l1 l2,
  find_prev_edges z (l1 ++ l2) =
  match find_prev_edges z l1 with
  | Some d => Some d
  | None => find_prev_edges z l2
  end.
Proof.
  intros z l1. induction l1 as [| e rest IH]; intros l2.
  - reflexivity.
  - simpl. destruct (andb (Z.eqb (edge_dst e) z) (is_next_edge e)) eqn:E.
    + reflexivity.
    + apply IH.
Qed.

Lemma find_next_edges_head : forall z ctrl dst,
  find_next_edges z [Edge ctrl HeadAtEdge dst] = None.
Proof. intros. unfold find_next_edges, is_next_edge. simpl. destruct (Z.eqb ctrl z); reflexivity. Qed.

Lemma find_prev_edges_head : forall z ctrl dst,
  find_prev_edges z [Edge ctrl HeadAtEdge dst] = None.
Proof. intros. unfold find_prev_edges, is_next_edge. simpl. destruct (Z.eqb dst z); reflexivity. Qed.

Lemma chain_edges_acc_cons : forall last z a rest,
  chain_edges_acc last ((z, a) :: rest) =
  Edge last NextEdge z :: chain_edges_acc z rest.
Proof. intros. reflexivity. Qed.

Lemma find_next_edges_cons_next : forall z a b rest,
  find_next_edges z (Edge a NextEdge b :: rest) =
  if Z.eqb a z then Some b else find_next_edges z rest.
Proof. intros. simpl. destruct (Z.eqb a z); reflexivity. Qed.

Lemma find_prev_edges_cons_next : forall z a b rest,
  find_prev_edges z (Edge a NextEdge b :: rest) =
  if Z.eqb b z then Some a else find_prev_edges z rest.
Proof. intros. simpl. destruct (Z.eqb b z); reflexivity. Qed.

Lemma find_next_edges_chain_mid : forall left base head right,
  (forall z a, In (z, a) left -> z <> base) ->
  find_next_edges base (chain_edges (left ++ (base, head) :: right)) =
  match right with
  | [] => None
  | (z, _) :: _ => Some z
  end.
Proof.
  induction left as [| [l a] ls IH]; intros base head right H.
  - destruct right as [| [r b] rs].
    + reflexivity.
    + simpl. rewrite Z.eqb_refl. reflexivity.
  - simpl.
    destruct (ls ++ (base, head) :: right) as [| [c b] cs] eqn:E.
    + apply app_eq_nil in E. destruct E as [_ Hnil]. discriminate Hnil.
    + assert (Hl : Z.eqb l base = false).
      { apply Z.eqb_neq. apply (H l a). left. reflexivity. }
      rewrite chain_edges_acc_cons.
      rewrite find_next_edges_cons_next.
      rewrite Hl. simpl.
      change (find_next_edges base (chain_edges ((c, b) :: cs)) =
              match right with [] => None | (z, _) :: _ => Some z end).
      rewrite <- E.
      change (find_next_edges base (chain_edges (ls ++ (base, head) :: right)) =
              match right with [] => None | (z, _) :: _ => Some z end).
      apply IH. intros z a' Hin. apply (H z a'). right. exact Hin.
Qed.

Lemma find_prev_edges_acc_gt : forall cells last z,
  (forall c a, In (c, a) cells -> z <> c) ->
  find_prev_edges z (chain_edges_acc last cells) = None.
Proof.
  induction cells as [| [c a] rest IH]; intros last z H.
  - reflexivity.
  - simpl. assert (Hc : Z.eqb c z = false).
    { apply Z.eqb_neq. intro E. apply (H c a).
      - left. reflexivity.
      - symmetry. exact E. }
    rewrite Hc. simpl. apply IH. intros c' a' Hin. apply (H c' a'). right. exact Hin.
Qed.

Lemma find_prev_edges_chain_gt : forall cells z,
  (forall c a, In (c, a) cells -> z <> c) ->
  find_prev_edges z (chain_edges cells) = None.
Proof.
  intros cells z H. destruct cells as [| [c a] rest].
  - reflexivity.
  - simpl. apply find_prev_edges_acc_gt. intros c' a' Hin.
    apply (H c' a'). right. exact Hin.
Qed.

Lemma find_prev_edges_chain_mid : forall left base head right,
  (forall z a, In (z, a) left -> z <> base) ->
  (forall z a, In (z, a) right -> z <> base) ->
  find_prev_edges base (chain_edges (left ++ (base, head) :: right)) =
  match left with
  | [] => None
  | _ => Some (last_id_any left)
  end.
Proof.
  induction left as [| [l a] ls IH]; intros base head right Hleft Hright.
  - simpl. apply find_prev_edges_acc_gt.
    intros c a Hin E. apply (Hright c a Hin). symmetry. exact E.
  - simpl.
    destruct ls as [| [l2 a2] ls'].
    + simpl. rewrite Z.eqb_refl. reflexivity.
    + assert (Hl2 : Z.eqb l2 base = false).
      { apply Z.eqb_neq. intro E. apply (Hleft l2 a2).
        - right. left. reflexivity.
        - exact E. }
      simpl. rewrite Hl2. simpl.
      fold (chain_edges (((l2, a2) :: ls') ++ (base, head) :: right)).
      fold (last_id_any ((l2, a2) :: ls')).
      apply (IH base head right).
      * intros z a' Hin. apply (Hleft z a'). right. exact Hin.
      * exact Hright.
Qed.

Lemma last_id_any_tape_left : forall left base,
  left <> [] ->
  last_id_any (tape_left left base) = base - 2.
Proof.
  intros left base Hne. destruct left as [| a rest]; [contradiction|].
  simpl. apply last_id_any_app_single.
Qed.

Lemma tape_cells_cons : forall s,
  tape_cells s =
  tape_left (snap_left s) (snap_base s)
  ++ (snap_base s, snap_head s) :: tape_right (snap_right s) (snap_base s).
Proof.
  intros. unfold tape_cells. simpl. reflexivity.
Qed.

Lemma find_next_encode_some : forall s r rs,
  snap_right s = r :: rs ->
  find_next (encode_config s) (snap_base s) = Some (snap_base s + 2).
Proof.
  intros s r rs E. unfold find_next, encode_config. simpl. rewrite tape_cells_cons.
  rewrite find_next_edges_app.
  rewrite find_next_edges_head.
  rewrite find_next_edges_chain_mid with (left := tape_left (snap_left s) (snap_base s))
          (right := tape_right (snap_right s) (snap_base s)).
  - rewrite E. simpl. reflexivity.
  - intros z a H. apply tape_left_ids_lt in H. lia.
Qed.

Lemma find_next_encode_none : forall s,
  snap_right s = [] ->
  find_next (encode_config s) (snap_base s) = None.
Proof.
  intros s E. unfold find_next, encode_config. simpl. rewrite tape_cells_cons.
  rewrite find_next_edges_app.
  rewrite find_next_edges_head.
  rewrite find_next_edges_chain_mid with (left := tape_left (snap_left s) (snap_base s))
          (right := tape_right (snap_right s) (snap_base s)).
  - rewrite E. reflexivity.
  - intros z a H. apply tape_left_ids_lt in H. lia.
Qed.

Lemma tape_left_cons : forall l ls base,
  tape_left (l :: ls) base = tape_left ls (base - 2) ++ [(base - 2, l)].
Proof. intros. reflexivity. Qed.

Lemma find_prev_edges_chain_mid_ne : forall left base head right,
  left <> [] ->
  (forall z a, In (z, a) left -> z <> base) ->
  (forall z a, In (z, a) right -> z <> base) ->
  find_prev_edges base (chain_edges (left ++ (base, head) :: right)) =
  Some (last_id_any left).
Proof.
  intros left base head right Hne Hleft Hright.
  rewrite find_prev_edges_chain_mid; [|exact Hleft|exact Hright].
  destruct left as [| [z a] rest]; [contradiction|reflexivity].
Qed.

Lemma find_prev_encode_some : forall s l ls,
  snap_left s = l :: ls ->
  find_prev (encode_config s) (snap_base s) = Some (snap_base s - 2).
Proof.
  intros s l ls E. unfold find_prev, encode_config. simpl. rewrite tape_cells_cons.
  rewrite find_prev_edges_app.
  rewrite find_prev_edges_head.
  rewrite find_prev_edges_chain_mid_ne with (left := tape_left (snap_left s) (snap_base s))
          (right := tape_right (snap_right s) (snap_base s)).
  - rewrite E in *. rewrite last_id_any_tape_left.
    + reflexivity.
    + intro H; inversion H.
  - rewrite E in *. intro H. rewrite tape_left_cons in H.
    apply app_eq_nil in H. destruct H as [_ Hnil]. inversion Hnil.
  - intros z a H. apply tape_left_ids_lt in H. lia.
  - intros z a H. apply tape_right_ids_gt in H. lia.
Qed.

Lemma find_prev_encode_none : forall s,
  snap_left s = [] ->
  find_prev (encode_config s) (snap_base s) = None.
Proof.
  intros s E. unfold find_prev, encode_config. simpl. rewrite tape_cells_cons.
  rewrite find_prev_edges_app.
  rewrite find_prev_edges_head.
  rewrite find_prev_edges_chain_mid with (left := tape_left (snap_left s) (snap_base s))
          (right := tape_right (snap_right s) (snap_base s)).
  - rewrite E. reflexivity.
  - intros z a H. apply tape_left_ids_lt in H. lia.
  - intros z a H. apply tape_right_ids_gt in H. lia.
Qed.

(* ---------------------------------------------------------------------
   规范磁带单元 ID 的唯一性与奇数性
   --------------------------------------------------------------------- *)

Lemma tape_left_nodup : forall left base,
  NoDup (map fst (tape_left left base)).
Proof.
  induction left as [| l rest IH]; intros base.
  - simpl. constructor.
  - simpl. rewrite map_app. simpl.
    apply NoDup_app.
    + apply IH.
    + constructor; [intro H; inversion H|constructor].
    + intros z Hz Hs.
      apply in_map_iff in Hz. destruct Hz as [[z' a] [Hz' Hin]].
      simpl in Hz'. subst z'.
      simpl in Hs. destruct Hs as [Hz | Hf].
      * subst z. pose proof (tape_left_ids_lt rest (base - 2) (base - 2) a Hin). lia.
      * inversion Hf.
Qed.

Lemma tape_right_nodup : forall right base,
  NoDup (map fst (tape_right right base)).
Proof.
  induction right as [| r rest IH]; intros base.
  - simpl. constructor.
  - simpl. constructor.
    + intro H. apply in_map_iff in H. destruct H as [[z a] [Hz Hin]].
      simpl in Hz. subst z.
      pose proof (tape_right_ids_gt rest (base + 2) (base + 2) a Hin). lia.
    + apply IH.
Qed.

Lemma tape_cells_nodup : forall s,
  NoDup (map fst (tape_cells s)).
Proof.
  intros s. unfold tape_cells.
  rewrite map_app. simpl.
  apply NoDup_app.
  - apply tape_left_nodup.
  - constructor.
    + intro H. apply in_map_iff in H. destruct H as [[z a] [Hz Hin]].
      simpl in Hz. subst z.
      pose proof (tape_right_ids_gt (snap_right s) (snap_base s) (snap_base s) a Hin). lia.
    + apply tape_right_nodup.
  - intros z Hz Hin.
    apply in_map_iff in Hz. destruct Hz as [[z' a] [Hz' Hleft]]. simpl in Hz'. subst z'.
    simpl in Hin. destruct Hin as [Hzb | Hright].
    + subst z. pose proof (tape_left_ids_lt (snap_left s) (snap_base s) (snap_base s) a Hleft). lia.
    + apply in_map_iff in Hright. destruct Hright as [[z'' a''] [Hz'' Hin']]. simpl in Hz''. subst z''.
      pose proof (tape_left_ids_lt (snap_left s) (snap_base s) z a Hleft).
      pose proof (tape_right_ids_gt (snap_right s) (snap_base s) z a'' Hin'). lia.
Qed.

Lemma tape_left_ids_odd : forall left base z a,
  Z.odd base = true ->
  In (z, a) (tape_left left base) ->
  Z.odd z = true.
Proof.
  induction left as [| l rest IH]; intros base z a Hodd Hin.
  - simpl in Hin. inversion Hin.
  - simpl in Hin. apply in_app_or in Hin. destruct Hin as [Hin | Hin].
    + apply IH in Hin; [exact Hin|apply Z_odd_step_left; exact Hodd].
    + simpl in Hin. destruct Hin as [Heq | Hf].
      * injection Heq as Hz Ha. subst z. apply Z_odd_step_left. exact Hodd.
      * inversion Hf.
Qed.

Lemma tape_right_ids_odd : forall right base z a,
  Z.odd base = true ->
  In (z, a) (tape_right right base) ->
  Z.odd z = true.
Proof.
  induction right as [| r rest IH]; intros base z a Hodd Hin.
  - simpl in Hin. inversion Hin.
  - simpl in Hin. destruct Hin as [Hin | Hin].
    + inversion Hin. subst z a. apply Z_odd_step_right. exact Hodd.
    + apply IH in Hin; [exact Hin|apply Z_odd_step_right; exact Hodd].
Qed.

Lemma tape_cells_ids_odd : forall s,
  valid_tm_config s ->
  forall z, In z (map fst (tape_cells s)) -> Z.odd z = true.
Proof.
  intros s Hodd z Hin.
  apply in_map_iff in Hin. destruct Hin as [[z' a] [Hz Hpair]]. simpl in Hz. subst z'.
  rewrite tape_cells_in in Hpair.
  destruct Hpair as [[Hz Ha] | [Hleft | Hright]].
  - subst z. exact Hodd.
  - apply (tape_left_ids_odd (snap_left s) (snap_base s) z a Hodd Hleft).
  - apply (tape_right_ids_odd (snap_right s) (snap_base s) z a Hodd Hright).
Qed.

Lemma tape_cells_no_zero : forall s,
  valid_tm_config s ->
  ~ In 0 (map fst (tape_cells s)).
Proof.
  intros s Hodd Hin.
  pose proof (tape_cells_ids_odd s Hodd 0 Hin) as H.
  simpl in H. discriminate.
Qed.

Lemma find_node_some_in : forall g z n,
  find_node g z = Some n -> In n (graph_nodes g).
Proof.
  intros g z n H. unfold find_node in H.
  induction (graph_nodes g) as [| m rest IH].
  - simpl in H. discriminate.
  - simpl in H. destruct (Z.eqb z (node_id m)) eqn:E.
    + inversion H. subst n. left. reflexivity.
    + right. apply IH. exact H.
Qed.

Lemma find_node_id : forall g z n,
  find_node g z = Some n -> node_id n = z.
Proof.
  intros g z n H. unfold find_node in H.
  induction (graph_nodes g) as [| m rest IH].
  - simpl in H. discriminate.
  - simpl in H. destruct (Z.eqb z (node_id m)) eqn:E.
    + inversion H. subst n. apply Z.eqb_eq in E. symmetry. exact E.
    + apply IH. exact H.
Qed.
