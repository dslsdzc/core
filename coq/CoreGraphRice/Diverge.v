(* =====================================================================
   Diverge.v — 一个真正发散的有限图程序

   规则 (0,0) -> (0,0,GoLeft)：在当前单元写 0，向左移动；左侧越界时
   创建新的空白单元。由于初始头符号为 0，且每步写回 0，规则永远匹配，
   图重写无限进行。它不是 Coq 层面的不终止函数，而是有限图程序的
   无限图重写轨迹。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphFacts GraphRewrite Encoding Simulation GraphCompleteness.
Import ListNotations.
Open Scope Z_scope.

Definition diverge_rule : graph_rule :=
  {| rule_state        := 0%nat;
     rule_symbol       := 0%nat;
     rule_next_state   := 0%nat;
     rule_write_symbol := 0%nat;
     rule_direction    := GoLeft |}.

Definition diverge : graph_program :=
  {| graph_start := 0%nat;
     graph_rules := [diverge_rule] |}.

Lemma find_diverge_rule : find_rule [diverge_rule] 0%nat 0%nat = Some diverge_rule.
Proof.
  simpl. reflexivity.
Qed.

Definition diverge_snapshot (s : snapshot) : Prop :=
  snap_state s = 0%nat /\
  snap_head s = 0%nat /\
  (forall a, In a (snap_left s) -> a = 0%nat) /\
  valid_tm_config s.

Lemma diverge_step_some : forall s,
  diverge_snapshot s ->
  graph_step diverge (encode_config s) =
  Some (encode_config
    {| snap_state := 0%nat;
       snap_left  := tl (snap_left s);
       snap_head  := 0%nat;
       snap_right := 0%nat :: snap_right s;
       snap_base  := snap_base s - 2 |}).
Proof.
  intros s [Hs [Hh [Hleft Hvalid]]].
  rewrite graph_step_encode_same; [|exact Hvalid].
  unfold graph_step_canonical, diverge.
  rewrite find_control_encode. simpl.
  rewrite find_head_encode. simpl.
  rewrite (find_cell_encode_base s Hvalid). simpl.
  rewrite Hs, Hh. simpl.
  rewrite (set_cell_set_control_encode s 0%nat 0%nat).
  simpl.
  destruct (snap_left s) as [| l ls] eqn:El.
  - simpl.
    rewrite (find_cell_set_state_head_prev_absent s 0%nat 0%nat Hvalid El). simpl.
    rewrite (extend_left_encode_state s 0%nat 0%nat El). reflexivity.
  - assert (Hl : l = 0%nat) by (apply Hleft; left; reflexivity). subst l.
    simpl.
    rewrite (find_cell_set_state_head_prev s 0%nat 0%nat 0%nat ls Hvalid El). simpl.
    rewrite (move_head_left_encode_state s 0%nat 0%nat 0%nat ls El). reflexivity.
Qed.

Lemma diverge_snapshot_step : forall s,
  diverge_snapshot s ->
  diverge_snapshot
    {| snap_state := 0%nat;
       snap_left  := tl (snap_left s);
       snap_head  := 0%nat;
       snap_right := 0%nat :: snap_right s;
       snap_base  := snap_base s - 2 |}.
Proof.
  intros s [Hs [Hh [Hleft Hvalid]]]. split; [reflexivity|].
  split; [reflexivity|]. split.
  - intros a Hin. destruct (snap_left s) as [| x xs] eqn:El.
    + simpl in Hin. inversion Hin.
    + simpl in Hin. apply Hleft. right. exact Hin.
  - unfold valid_tm_config in *. simpl. apply Z_odd_step_left. exact Hvalid.
Qed.

Lemma diverge_initial_invariant : forall x,
  exists s, graph_initial diverge x = encode_config s /\ diverge_snapshot s.
Proof.
  intros x. exists {| snap_state := 0%nat; snap_left := []; snap_head := 0%nat;
                     snap_right := x; snap_base := 1 |}.
  split; [reflexivity|]. repeat split; simpl; try reflexivity.
  - intros a H. inversion H.
Qed.

Lemma diverge_steps_preserve : forall g0 g,
  (exists s, g0 = encode_config s /\ diverge_snapshot s) ->
  graph_steps diverge g0 g ->
  exists s, g = encode_config s /\ diverge_snapshot s.
Proof.
  intros g0 g [s [Heq Hinv]] Hsteps.
  revert s Heq Hinv.
  induction Hsteps as [g0 | g0 g1 g2 Hstep Hrest IH]; intros s Heq Hinv.
  - exists s. split; [exact Heq|exact Hinv].
  - rewrite Heq in Hstep.
    pose proof (diverge_step_some s Hinv) as Hsome.
    rewrite Hsome in Hstep. inversion Hstep. subst g1.
    apply (IH {| snap_state := 0%nat; snap_left := tl (snap_left s);
                 snap_head := 0%nat; snap_right := 0%nat :: snap_right s;
                 snap_base := snap_base s - 2 |}).
    + reflexivity.
    + apply diverge_snapshot_step; exact Hinv.
Qed.

Lemma diverge_steps_invariant : forall x g,
  graph_steps diverge (graph_initial diverge x) g ->
  exists s, g = encode_config s /\ diverge_snapshot s.
Proof.
  intros x g Hsteps.
  apply (diverge_steps_preserve (graph_initial diverge x) g).
  - apply diverge_initial_invariant.
  - exact Hsteps.
Qed.

Theorem diverge_never_returns : forall x y,
  ~ graph_computes diverge x y.
Proof.
  intros x y [g [Hsteps [Hnone _]]].
  destruct (diverge_steps_invariant x g Hsteps) as [s [Heq Hinv]].
  pose proof (diverge_step_some s Hinv) as Hsome.
  rewrite Heq in Hnone. rewrite Hsome in Hnone. discriminate.
Qed.
