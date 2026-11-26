(* =====================================================================
   Simulation.v — 图灵机与图计算的双向模拟

   单步模拟证明的是字面相等（比 graph_equiv 更强）：
     graph_step (compile_tm m) (encode_config s) = Some (encode_config s')
   因此节点编号、边、控制状态、头位置和磁带内容都逐项一致。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphFacts GraphRewrite Encoding.
Import ListNotations.
Open Scope Z_scope.

(* ---------------------------------------------------------------------
   新的边查找 graph_step 与规范 graph_step 在规范编码上一致
   --------------------------------------------------------------------- *)

Lemma graph_step_encode_same : forall p s,
  valid_tm_config s ->
  graph_step p (encode_config s) = graph_step_canonical p (encode_config s).
Proof.
  intros p s Hvalid.
  unfold graph_step, graph_step_canonical.
  rewrite find_control_encode. simpl.
  rewrite find_head_encode. simpl.
  rewrite (find_cell_encode_base s Hvalid). simpl.
  destruct (find_rule (graph_rules p) (snap_state s) (snap_head s)) as [r|] eqn:Er;
    [|reflexivity].
  rewrite (set_cell_set_control_encode s (rule_next_state r) (rule_write_symbol r)).
  destruct (rule_direction r) eqn:Ed.
  - (* GoLeft *)
    destruct (snap_left s) as [| l ls] eqn:El.
    + simpl.
      rewrite (find_cell_set_state_head_prev_absent s (rule_next_state r) (rule_write_symbol r) Hvalid El).
      rewrite (find_prev_set_state_head_none s (rule_next_state r) (rule_write_symbol r) El).
      rewrite (fresh_left_set_state_head_empty s (rule_next_state r) (rule_write_symbol r) Hvalid El).
      reflexivity.
    + simpl.
      rewrite (find_cell_set_state_head_prev s (rule_next_state r) (rule_write_symbol r) l ls Hvalid El).
      rewrite (find_prev_set_state_head_some s (rule_next_state r) (rule_write_symbol r) l ls El).
      reflexivity.
  - (* GoRight *)
    destruct (snap_right s) as [| r0 rs] eqn:Er0.
    + simpl.
      rewrite (find_cell_set_state_head_next_absent s (rule_next_state r) (rule_write_symbol r) Hvalid Er0).
      rewrite (find_next_set_state_head_none s (rule_next_state r) (rule_write_symbol r) Er0).
      rewrite (fresh_right_set_state_head_empty s (rule_next_state r) (rule_write_symbol r) Hvalid Er0).
      reflexivity.
    + simpl.
      rewrite (find_cell_set_state_head_next s (rule_next_state r) (rule_write_symbol r) r0 rs Hvalid Er0).
      rewrite (find_next_set_state_head_some s (rule_next_state r) (rule_write_symbol r) r0 rs Er0).
      reflexivity.
Qed.

(* ---------------------------------------------------------------------
   单步：图灵机走一步 => 图重写走一步
   --------------------------------------------------------------------- *)

Lemma graph_step_encode_some_canonical : forall m s s',
  valid_tm_config s ->
  tm_step m s = Some s' ->
  graph_step_canonical (compile_tm m) (encode_config s) = Some (encode_config s').
Proof.
  intros m s s' Hvalid Hstep.
  unfold tm_step in Hstep.
  destruct (is_final m (snap_state s)) eqn:Ef; [discriminate|].
  destruct (find_instruction (tm_code m) (snap_state s) (snap_head s)) as [i|] eqn:Ei;
    [|discriminate].
  destruct (ins_dir i) eqn:Ed.
  - (* GoLeft *)
    injection Hstep as Hseq. symmetry in Hseq. rewrite Hseq.
    unfold graph_step_canonical.
    rewrite find_control_encode. simpl.
    rewrite find_head_encode. simpl.
    rewrite (find_cell_encode_base s Hvalid). simpl.
    rewrite (find_rule_compile_nonfinal m (snap_state s) (snap_head s) Ef).
    rewrite Ei. simpl.
    rewrite (set_cell_set_control_encode s (ins_next i) (ins_write i)).
    unfold rule_of_instruction. simpl. rewrite Ed. simpl.
    destruct (snap_left s) as [| l ls] eqn:El.
    + simpl.
      rewrite (find_cell_set_state_head_prev_absent s (ins_next i) (ins_write i) Hvalid El).
      simpl.
      rewrite (extend_left_encode_state s (ins_next i) (ins_write i) El).
      reflexivity.
    + simpl.
      rewrite (find_cell_set_state_head_prev s (ins_next i) (ins_write i) l ls Hvalid El).
      simpl.
      rewrite (move_head_left_encode_state s (ins_next i) (ins_write i) l ls El).
      reflexivity.
  - (* GoRight *)
    injection Hstep as Hseq. symmetry in Hseq. rewrite Hseq.
    unfold graph_step_canonical.
    rewrite find_control_encode. simpl.
    rewrite find_head_encode. simpl.
    rewrite (find_cell_encode_base s Hvalid). simpl.
    fold (compile_tm m).
    rewrite (find_rule_compile_nonfinal m (snap_state s) (snap_head s) Ef).
    rewrite Ei. simpl.
    rewrite (set_cell_set_control_encode s (ins_next i) (ins_write i)).
    unfold rule_of_instruction. simpl. rewrite Ed. simpl.
    destruct (snap_right s) as [| r rs] eqn:Er.
    + simpl.
      rewrite (find_cell_set_state_head_next_absent s (ins_next i) (ins_write i) Hvalid Er).
      simpl.
      rewrite (extend_right_encode_state s (ins_next i) (ins_write i) Er).
      reflexivity.
    + simpl.
      rewrite (find_cell_set_state_head_next s (ins_next i) (ins_write i) r rs Hvalid Er).
      simpl.
      rewrite (move_head_right_encode_state s (ins_next i) (ins_write i) r rs Er).
      reflexivity.
Qed.

(* ---------------------------------------------------------------------
   单步：图灵机停机 => 图重写无规则可用
   --------------------------------------------------------------------- *)

Lemma graph_step_encode_none_canonical : forall m s,
  valid_tm_config s ->
  tm_step m s = None ->
  graph_step_canonical (compile_tm m) (encode_config s) = None.
Proof.
  intros m s Hvalid Hstep.
  unfold tm_step in Hstep.
  destruct (is_final m (snap_state s)) eqn:Ef.
  - unfold graph_step_canonical.
    rewrite find_control_encode. simpl.
    rewrite find_head_encode. simpl.
    rewrite (find_cell_encode_base s Hvalid). simpl.
    rewrite (find_rule_compile_final m (snap_state s) (snap_head s) Ef).
    reflexivity.
  - destruct (find_instruction (tm_code m) (snap_state s) (snap_head s)) as [i|] eqn:Ei.
    + destruct (ins_dir i); discriminate.
    + unfold graph_step_canonical.
      rewrite find_control_encode. simpl.
      rewrite find_head_encode. simpl.
      rewrite (find_cell_encode_base s Hvalid). simpl.
      rewrite (find_rule_compile_nonfinal m (snap_state s) (snap_head s) Ef).
      rewrite Ei. reflexivity.
Qed.

(* ---------------------------------------------------------------------
   反向：图重写走一步 => 图灵机走一步
   --------------------------------------------------------------------- *)

Lemma graph_step_encode_reflect_canonical : forall m s g',
  valid_tm_config s ->
  graph_step_canonical (compile_tm m) (encode_config s) = Some g' ->
  exists s', tm_step m s = Some s' /\ g' = encode_config s'.
Proof.
  intros m s g' Hvalid Hstep.
  destruct (tm_step m s) as [s'|] eqn:E.
  - exists s'. split; [reflexivity|].
    pose proof (graph_step_encode_some_canonical m s s' Hvalid E) as Hsome.
    rewrite Hsome in Hstep. inversion Hstep. reflexivity.
  - pose proof (graph_step_encode_none_canonical m s Hvalid E) as Hnone.
    rewrite Hnone in Hstep. discriminate.
Qed.

Lemma graph_step_encode_none_reflect_canonical : forall m s,
  valid_tm_config s ->
  graph_step_canonical (compile_tm m) (encode_config s) = None ->
  tm_step m s = None.
Proof.
  intros m s Hvalid Hnone.
  destruct (tm_step m s) as [s'|] eqn:E; [|reflexivity].
  pose proof (graph_step_encode_some_canonical m s s' Hvalid E) as Hsome.
  rewrite Hsome in Hnone. discriminate.
Qed.

(* 新的边查找 graph_step 的单步性质：先在规范编码上换成 canonical。 *)
Lemma graph_step_encode_some : forall m s s',
  valid_tm_config s ->
  tm_step m s = Some s' ->
  graph_step (compile_tm m) (encode_config s) = Some (encode_config s').
Proof.
  intros. rewrite graph_step_encode_same; [|exact H].
  apply graph_step_encode_some_canonical; auto.
Qed.

Lemma graph_step_encode_none : forall m s,
  valid_tm_config s ->
  tm_step m s = None ->
  graph_step (compile_tm m) (encode_config s) = None.
Proof.
  intros. rewrite graph_step_encode_same; [|exact H].
  apply graph_step_encode_none_canonical; auto.
Qed.

Lemma graph_step_encode_reflect : forall m s g',
  valid_tm_config s ->
  graph_step (compile_tm m) (encode_config s) = Some g' ->
  exists s', tm_step m s = Some s' /\ g' = encode_config s'.
Proof.
  intros m s g' Hvalid Hstep.
  rewrite graph_step_encode_same in Hstep; [|exact Hvalid].
  apply graph_step_encode_reflect_canonical; auto.
Qed.

Lemma graph_step_encode_none_reflect : forall m s,
  valid_tm_config s ->
  graph_step (compile_tm m) (encode_config s) = None ->
  tm_step m s = None.
Proof.
  intros m s Hvalid Hnone.
  rewrite graph_step_encode_same in Hnone; [|exact Hvalid].
  apply graph_step_encode_none_reflect_canonical; auto.
Qed.

(* ---------------------------------------------------------------------
   多步关系
   --------------------------------------------------------------------- *)

Inductive graph_steps (p : graph_program) : graph -> graph -> Prop :=
| GraphStepsRefl : forall g,
    graph_steps p g g
| GraphStepsStep : forall g g' g'',
    graph_step p g = Some g' ->
    graph_steps p g' g'' ->
    graph_steps p g g''.

Definition graph_halts (p : graph_program) (g : graph) : Prop :=
  exists g', graph_steps p g g' /\ graph_step p g' = None.

(* ---------------------------------------------------------------------
   多步模拟
   --------------------------------------------------------------------- *)

Theorem tm_steps_simulate_graph : forall m s t,
  valid_tm_config s ->
  tm_steps m s t ->
  graph_steps (compile_tm m) (encode_config s) (encode_config t).
Proof.
  intros m s t Hvalid Hsteps.
  induction Hsteps.
  - apply GraphStepsRefl.
  - apply GraphStepsStep with (g' := encode_config t).
    + apply graph_step_encode_some; [exact Hvalid|exact H].
    + apply IHHsteps.
      eapply tm_step_preserves_base_odd; eauto.
Qed.

Theorem graph_steps_reflect_tm : forall m s g,
  valid_tm_config s ->
  graph_steps (compile_tm m) (encode_config s) g ->
  exists t, g = encode_config t /\ tm_steps m s t.
Proof.
  intros m s g Hvalid Hsteps.
  remember (encode_config s) as g0 eqn:Eg.
  revert s Hvalid Eg.
  induction Hsteps as [g0 | g0 g1 g2 Hstep Hrest IH]; intros s Hvalid Eg.
  - exists s. split; [exact Eg | apply TMStepsRefl].
  - rewrite Eg in Hstep.
    destruct (graph_step_encode_reflect m s g1 Hvalid Hstep) as [s' [Htm Heq]].
    assert (Hvalid' : valid_tm_config s') by (eapply tm_step_preserves_base_odd; eauto).
    destruct (IH s' Hvalid' Heq) as [t [Heq2 HtmSteps]].
    exists t. split; [exact Heq2|].
    eapply TMStepsStep; eauto.
Qed.

(* ---------------------------------------------------------------------
   停机对应：两个方向
   --------------------------------------------------------------------- *)

Theorem graph_halts_iff_tm_halts : forall m s,
  valid_tm_config s ->
  graph_halts (compile_tm m) (encode_config s) <-> tm_halts m s.
Proof.
  intros m s Hvalid. split.
  - intros [g' [Hsteps Hnone]].
    pose proof (graph_steps_reflect_tm m s g' Hvalid Hsteps) as Href.
    destruct Href as [t [Heq HtmSteps]]. subst g'.
    exists t. split; [exact HtmSteps|].
    apply (graph_step_encode_none_reflect m t).
    + eapply tm_steps_preserves_base_odd; eauto.
    + exact Hnone.
  - intros [t [Hsteps Hnone]].
    exists (encode_config t). split.
    + apply tm_steps_simulate_graph; [exact Hvalid|exact Hsteps].
    + apply graph_step_encode_none; [|exact Hnone].
      eapply tm_steps_preserves_base_odd; eauto.
Qed.

(* ---------------------------------------------------------------------
   与任务书命名对齐的单步定理
   --------------------------------------------------------------------- *)

Definition option_graph_equiv (o1 o2 : option graph) : Prop :=
  match o1, o2 with
  | Some g1, Some g2 => graph_equiv g1 g2
  | None, None => True
  | _, _ => False
  end.

Theorem one_step_simulation : forall m s s',
  valid_tm m ->
  valid_tm_config s ->
  tm_step m s = Some s' ->
  option_graph_equiv
    (graph_step (compile_tm m) (encode_config s))
    (Some (encode_config s')).
Proof.
  intros m s s' _ Hvalid Hstep.
  unfold option_graph_equiv.
  rewrite (graph_step_encode_some m s s' Hvalid Hstep).
  apply graph_equiv_refl.
Qed.

Theorem one_step_reflection : forall m s g',
  valid_tm m ->
  valid_tm_config s ->
  graph_step (compile_tm m) (encode_config s) = Some g' ->
  exists s', tm_step m s = Some s' /\ graph_equiv g' (encode_config s').
Proof.
  intros m s g' _ Hvalid Hstep.
  destruct (graph_step_encode_reflect m s g' Hvalid Hstep) as [s' [Htm Heq]].
  exists s'. split; [exact Htm|]. subst g'. apply graph_equiv_refl.
Qed.

(* ---------------------------------------------------------------------
   任意图程序的单步：图重写保持规范编码

   这比 T2 的编译模拟更一般：只要当前状态/符号匹配一条规则，结果仍是
   某个快照的规范编码。由此得到 graph_step_preserves_valid。
   --------------------------------------------------------------------- *)

Definition rule_result (s : snapshot) (r : graph_rule) : snapshot :=
  match rule_direction r with
  | GoRight =>
    {| snap_state := rule_next_state r;
       snap_left  := rule_write_symbol r :: snap_left s;
       snap_head  := match snap_right s with
                     | [] => 0%nat
                     | a :: _ => a
                     end;
       snap_right := match snap_right s with
                     | [] => []
                     | _ :: rest => rest
                     end;
       snap_base  := snap_base s + 2 |}
  | GoLeft =>
    {| snap_state := rule_next_state r;
       snap_left  := match snap_left s with
                     | [] => []
                     | _ :: rest => rest
                     end;
       snap_head  := match snap_left s with
                     | [] => 0%nat
                     | a :: _ => a
                     end;
       snap_right := rule_write_symbol r :: snap_right s;
       snap_base  := snap_base s - 2 |}
  end.

Lemma graph_step_encode_rule_cases_canonical : forall p s,
  valid_tm_config s ->
  graph_step_canonical p (encode_config s) =
  match find_rule (graph_rules p) (snap_state s) (snap_head s) with
  | Some r => Some (encode_config (rule_result s r))
  | None => None
  end.
Proof.
  intros p s Hvalid.
  unfold graph_step_canonical.
  rewrite find_control_encode. simpl.
  rewrite find_head_encode. simpl.
  rewrite (find_cell_encode_base s Hvalid). simpl.
  destruct (find_rule (graph_rules p) (snap_state s) (snap_head s)) as [r|] eqn:Er.
  - rewrite (set_cell_set_control_encode s (rule_next_state r) (rule_write_symbol r)).
    destruct (rule_direction r) eqn:Ed.
    + unfold rule_result. rewrite Ed. simpl.
      destruct (snap_left s) as [| l ls] eqn:El.
      * simpl.
        rewrite (find_cell_set_state_head_prev_absent s (rule_next_state r) (rule_write_symbol r) Hvalid El). simpl.
        rewrite (extend_left_encode_state s (rule_next_state r) (rule_write_symbol r) El).
        reflexivity.
      * simpl.
        rewrite (find_cell_set_state_head_prev s (rule_next_state r) (rule_write_symbol r) l ls Hvalid El). simpl.
        rewrite (move_head_left_encode_state s (rule_next_state r) (rule_write_symbol r) l ls El).
        reflexivity.
    + unfold rule_result. rewrite Ed. simpl.
      destruct (snap_right s) as [| r0 rs] eqn:Er0.
      * simpl.
        rewrite (find_cell_set_state_head_next_absent s (rule_next_state r) (rule_write_symbol r) Hvalid Er0). simpl.
        rewrite (extend_right_encode_state s (rule_next_state r) (rule_write_symbol r) Er0).
        reflexivity.
      * simpl.
        rewrite (find_cell_set_state_head_next s (rule_next_state r) (rule_write_symbol r) r0 rs Hvalid Er0). simpl.
        rewrite (move_head_right_encode_state s (rule_next_state r) (rule_write_symbol r) r0 rs Er0).
        reflexivity.
  - reflexivity.
Qed.

Lemma graph_step_encode_rule_cases : forall p s,
  valid_tm_config s ->
  graph_step p (encode_config s) =
  match find_rule (graph_rules p) (snap_state s) (snap_head s) with
  | Some r => Some (encode_config (rule_result s r))
  | None => None
  end.
Proof.
  intros. rewrite graph_step_encode_same; [|exact H].
  apply graph_step_encode_rule_cases_canonical. exact H.
Qed.

Lemma rule_result_valid : forall s r,
  valid_tm_config s -> valid_tm_config (rule_result s r).
Proof.
  intros s r H. unfold rule_result.
  destruct (rule_direction r); simpl.
  - apply Z_odd_step_left. exact H.
  - apply Z_odd_step_right. exact H.
Qed.

Theorem graph_step_preserves_canonical_valid : forall p g g',
  valid_canonical_graph g ->
  graph_step_canonical p g = Some g' ->
  valid_canonical_graph g'.
Proof.
  intros p g g' [s [Heq Hvalid]] Hstep. subst g.
  rewrite graph_step_encode_rule_cases_canonical in Hstep; [|exact Hvalid].
  destruct (find_rule (graph_rules p) (snap_state s) (snap_head s)) as [r|] eqn:Er.
  - inversion Hstep. subst g'.
    exists (rule_result s r). split; [reflexivity|apply rule_result_valid; exact Hvalid].
  - discriminate.
Qed.
