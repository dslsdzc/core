(* =====================================================================
   OutputLength.v — 图重写不缩短磁带

   graph_step 只更新控制/单元标号、移动头、或扩展一个新单元；
   从不删除 CellNode。因此最终磁带的单元数不少于初始单元数。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphFacts GraphRewrite
  ProgramEncoding GraphCompleteness Simulation.
Import ListNotations.
Local Open Scope nat_scope.

Definition cell_count (g : graph) : nat :=
  length (labels_after (graph_nodes g)).

Lemma labels_after_app : forall l1 l2,
  labels_after (l1 ++ l2) = labels_after l1 ++ labels_after l2.
Proof.
  induction l1 as [| n rest IH]; intros l2; simpl.
  - reflexivity.
  - destruct n as [id lab]; destruct lab; simpl; [rewrite IH; reflexivity|].
    rewrite IH. reflexivity.
Qed.

Lemma labels_after_map_set_control : forall nodes q,
  labels_after (map (set_control_node q) nodes) = labels_after nodes.
Proof.
  induction nodes as [| n rest IH]; intros q; simpl.
  - reflexivity.
  - destruct n as [id lab]; destruct lab; simpl; [rewrite IH; reflexivity|].
    rewrite IH. reflexivity.
Qed.

Lemma labels_after_set_cell_nodes_length : forall nodes z b,
  length (labels_after (set_cell_nodes z b nodes)) = length (labels_after nodes).
Proof.
  induction nodes as [| m rest IH]; intros z b; simpl.
  - reflexivity.
  - destruct m as [id lab]. destruct lab; simpl.
    + exact (IH z b).
    + destruct (Z.eqb z id); simpl.
      * reflexivity.
      * rewrite IH. reflexivity.
Qed.

Lemma labels_after_insert_after_ge : forall nodes z new,
  length (labels_after nodes) <=
  length (labels_after (insert_after z new nodes)).
Proof.
  intros nodes z new.
  destruct new as [idn labn]; destruct labn.
  - induction nodes as [| m rest IH]; simpl.
    + lia.
    + destruct m as [id lab]; destruct lab; simpl;
        destruct (Z.eqb z id); simpl; lia.
  - induction nodes as [| m rest IH]; simpl.
    + lia.
    + destruct m as [id lab]; destruct lab; simpl;
        destruct (Z.eqb z id); simpl; lia.
Qed.

Lemma cell_count_set_control : forall g q,
  cell_count (set_control g q) = cell_count g.
Proof.
  intros g q. unfold cell_count, set_control. simpl.
  rewrite labels_after_map_set_control. reflexivity.
Qed.

Lemma cell_count_set_cell : forall g z b,
  cell_count (set_cell g z b) = cell_count g.
Proof.
  intros g z b. unfold cell_count, set_cell. simpl.
  apply labels_after_set_cell_nodes_length.
Qed.

Lemma cell_count_move_head : forall g ctrl dst,
  cell_count (move_head g ctrl dst) = cell_count g.
Proof. reflexivity. Qed.

Lemma cell_count_extend_right : forall g ctrl cur fresh,
  cell_count (extend_right g ctrl cur fresh) = S (cell_count g).
Proof.
  intros g ctrl cur fresh. unfold cell_count, extend_right. simpl.
  rewrite labels_after_app. simpl. rewrite length_app. simpl. lia.
Qed.

Lemma cell_count_extend_left : forall g ctrl cur fresh,
  cell_count g <= cell_count (extend_left g ctrl cur fresh).
Proof.
  intros g ctrl cur fresh. unfold cell_count, extend_left. simpl.
  apply labels_after_insert_after_ge.
Qed.

Lemma graph_step_cell_count_ge : forall p g g',
  graph_step p g = Some g' ->
  cell_count g <= cell_count g'.
Proof.
  intros p g g' Hstep.
  unfold graph_step in Hstep.
  destruct (find_control g) as [c|] eqn:Efc in Hstep; [|discriminate Hstep].
  destruct (control_state c) as [q|] eqn:Ecs in Hstep; [|discriminate Hstep].
  destruct (find_head g) as [h|] eqn:Efh in Hstep; [|discriminate Hstep].
  destruct (Z.eqb (edge_src h) (node_id c)) eqn:Eeq in Hstep; [|discriminate Hstep].
  destruct (find_cell g (edge_dst h)) as [a|] eqn:Ecell in Hstep; [|discriminate Hstep].
  destruct (find_rule (graph_rules p) q a) as [r|] eqn:Erule in Hstep; [|discriminate Hstep].
  simpl in Hstep.
  set (g1 := set_control g (rule_next_state r)).
  set (g2 := set_cell g1 (edge_dst h) (rule_write_symbol r)).
  assert (Hc2 : cell_count g2 = cell_count g).
  { unfold g2. rewrite cell_count_set_cell. unfold g1.
    apply cell_count_set_control. }
  destruct (rule_direction r) as [|] eqn:Hdir in Hstep.
  - destruct (find_prev
    (set_cell (set_control g (rule_next_state r)) (edge_dst h) (rule_write_symbol r))
    (edge_dst h)) as [dst|] eqn:Eprev in Hstep.
    + simpl in Hstep. injection Hstep as Hg'. subst g'.
      rewrite cell_count_move_head.
      change (cell_count g <= cell_count g2).
      rewrite Hc2. lia.
    + simpl in Hstep. injection Hstep as Hg'. subst g'.
      eapply Nat.le_trans; [|apply cell_count_extend_left].
      change (cell_count g <= cell_count g2). rewrite Hc2. lia.
  - destruct (find_next
    (set_cell (set_control g (rule_next_state r)) (edge_dst h) (rule_write_symbol r))
    (edge_dst h)) as [dst|] eqn:Enext in Hstep.
    + simpl in Hstep. injection Hstep as Hg'. subst g'.
      rewrite cell_count_move_head.
      change (cell_count g <= cell_count g2).
      rewrite Hc2. lia.
    + simpl in Hstep. injection Hstep as Hg'. subst g'.
      rewrite cell_count_extend_right.
      change (cell_count g <= S (cell_count g2)).
      rewrite Hc2. lia.
Qed.


Lemma graph_steps_cell_count_ge : forall p g g',
  graph_steps p g g' ->
  cell_count g <= cell_count g'.
Proof.
  intros p g g' Hsteps.
  induction Hsteps as [g0 | g0 g1 g2 Hstep Hrest IH].
  - lia.
  - eapply Nat.le_trans; [eapply graph_step_cell_count_ge; eassumption|exact IH].
Qed.

Lemma labels_partition : forall nodes z a,
  find_node_list z nodes = Some (Node z (CellNode a)) ->
  labels_before nodes z ++ a :: labels_from nodes z = labels_after nodes.
Proof.
  induction nodes as [| n rest IH]; intros z a H.
  - simpl in H. discriminate.
  - destruct n as [id lab]. cbn [find_node_list] in H. simpl in H.
    remember (Z.eqb z id) as b eqn:Eb.
    destruct b.
    + simpl in H. inversion H. subst. simpl. rewrite Z.eqb_refl. reflexivity.
    + simpl in H. destruct lab as [q|b0].
      * simpl. rewrite (Z.eqb_sym id z). rewrite <- Eb. simpl.
        apply IH. exact H.
      * simpl. rewrite (Z.eqb_sym id z). rewrite <- Eb. simpl.
        rewrite IH; [reflexivity|exact H].
Qed.

Lemma decode_config_length : forall g s,
  decode_config g = Some s ->
  length (tape_output s) = cell_count g.
Proof.
  intros g s H. unfold decode_config in H.
  destruct (find_control g) as [c|]; [|discriminate H].
  destruct (control_state c) as [q|]; [|discriminate H].
  destruct (find_head g) as [h|]; [|discriminate H].
  destruct (Z.eqb (edge_src h) (node_id c)); [|discriminate H].
  unfold find_cell in H.
  destruct (find_node g (edge_dst h)) as [[id lab]|] eqn:En.
  - destruct lab as [q'|a]; simpl in H.
    + discriminate H.
    + injection H as Hs. subst s.
      assert (Hid : id = edge_dst h).
      { pose proof (find_node_id g (edge_dst h) (Node id (CellNode a)) En) as H.
        simpl in H. exact H. }
      subst id.
      unfold tape_output, cell_count. simpl.
      rewrite rev_involutive.
      rewrite <- (labels_partition (graph_nodes g) (edge_dst h) a En).
      reflexivity.
  - discriminate H.
Qed.

Definition p_short : graph_program :=
  {| graph_start := 0; graph_rules := [] |}.

Lemma p_short_initial : graph_initial p_short [] =
  encode_config {| snap_state := 0; snap_left := []; snap_head := 0;
                   snap_right := []; snap_base := 1 |}.
Proof. reflexivity. Qed.

Lemma p_short_computes : graph_computes p_short [] [0].
Proof.
  exists (graph_initial p_short []).
  split; [constructor|].
  split.
  - unfold graph_step. rewrite p_short_initial. simpl. reflexivity.
  - unfold decode_output. rewrite p_short_initial. simpl. reflexivity.
Qed.

Lemma p_short_input_cell_count : forall u,
  3 <= cell_count (graph_initial u (encode_program p_short)).
Proof.
  intros u. reflexivity.
Qed.

Theorem no_exact_output_universal : forall u : graph_program,
  ~ (forall p x y,
       graph_computes p x y ->
       graph_computes u (encode_program p ++ x) y).
Proof.
  intros u H.
  pose proof (H p_short [] [0] p_short_computes) as Hc.
  destruct Hc as [g [Hsteps [Hnone Hout]]].
  unfold decode_output in Hout.
  destruct (decode_config g) as [s|] eqn:Ed; [|discriminate Hout].
  injection Hout as Hout'.
  pose proof (decode_config_length g s Ed) as Hlen.
  pose proof (graph_steps_cell_count_ge u
                (graph_initial u (encode_program p_short)) g Hsteps) as Hge.
  pose proof (p_short_input_cell_count u) as Hinit.
  assert (Houtlen : length (tape_output s) = 1).
  { rewrite Hout'. reflexivity. }
  lia.
Qed.

(* The singleton observation at empty input has a finite decision procedure:
   inspect the initial rule. A real first step must allocate a second cell,
   and later steps cannot shrink the allocated window. *)
Lemma empty_graph_step_allocates : forall p g,
  graph_step p (graph_initial p []) = Some g -> cell_count g = 2.
Proof.
  intros p g H.
  unfold graph_initial in H.
  rewrite graph_step_encode_rule_cases in H by reflexivity.
  simpl in H.
  destruct (find_rule (graph_rules p) (graph_start p) 0)
    as [[q a q' b [|]]|]; inversion H; reflexivity.
Qed.

Definition empty_singleton_output_test (p : graph_program) : bool :=
  match graph_step p (graph_initial p []) with None => true | Some _ => false end.

Lemma empty_singleton_single_lookup : forall p,
  empty_singleton_output_test p =
  match find_rule (graph_rules p) (graph_start p) 0 with
  | None => true
  | Some _ => false
  end.
Proof.
  intro p. unfold empty_singleton_output_test, graph_initial.
  rewrite graph_step_encode_rule_cases by reflexivity.
  simpl. destruct (find_rule (graph_rules p) (graph_start p) 0); reflexivity.
Qed.

Theorem empty_singleton_output_reflect : forall p,
  empty_singleton_output_test p = true <->
  exists y, graph_computes p [] y /\ length y = 1.
Proof.
  intro p. unfold empty_singleton_output_test.
  destruct (graph_step p (graph_initial p [])) as [g1 |] eqn:S.
  - split; [discriminate|].
    intros [y [[g [Steps [Stop Out]]] Len]].
    exfalso. inversion Steps as [g0 | g0 next g2 First Rest]; subst.
    + congruence.
    + rewrite S in First. injection First as <-.
      pose proof (empty_graph_step_allocates _ _ S) as Alloc.
      pose proof (graph_steps_cell_count_ge _ _ _ Rest) as Monotone.
      unfold decode_output in Out.
      destruct (decode_config g) as [s|] eqn:E; [|discriminate].
      injection Out as <-.
      pose proof (decode_config_length _ _ E) as Count.
      lia.
  - split; [|reflexivity]. intros _. exists [0].
    split; [|reflexivity]. exists (graph_initial p []).
    split; [constructor|]. split; [exact S|reflexivity].
Qed.

Example empty_singleton_accepts_immediate_stop :
  empty_singleton_output_test p_short = true.
Proof. reflexivity. Qed.

Example empty_singleton_rejects_left_extension :
  empty_singleton_output_test (GraphProgram 0 [GraphRule 0 0 1 3 GoLeft]) = false.
Proof. reflexivity. Qed.

Example empty_singleton_rejects_right_extension :
  empty_singleton_output_test (GraphProgram 0 [GraphRule 0 0 1 3 GoRight]) = false.
Proof. reflexivity. Qed.
