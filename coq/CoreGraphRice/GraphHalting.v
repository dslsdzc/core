(* =====================================================================
   GraphHalting.v — 图停机问题不可判定

   保留规范初始图、停机与输出的对应，以及全输入停机的正负见证。
   不再把任意 Rocq 布尔函数当作算法；显式机器定理见 TMDecider.v，
   图停机的合成不可判定性另见 GraphHaltingSynthetic.v。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphFacts GraphRewrite
  Encoding Simulation GraphCompleteness GraphRice Diverge.
Import ListNotations.
Local Open Scope nat_scope.

(* ---------------------------------------------------------------------
   1. 规范图上的 graph_step 保持规范合法性
   --------------------------------------------------------------------- *)

Lemma graph_step_preserves_canonical_valid_new : forall p g g',
  valid_canonical_graph g ->
  graph_step p g = Some g' ->
  valid_canonical_graph g'.
Proof.
  intros p g g' [s [Heq Hvalid]] Hstep. subst g.
  rewrite graph_step_encode_rule_cases in Hstep; [|exact Hvalid].
  destruct (find_rule (graph_rules p) (snap_state s) (snap_head s)) as [r|]
    eqn:Er.
  - inversion Hstep. subst g'.
    exists (rule_result s r). split; [reflexivity|].
    apply rule_result_valid. exact Hvalid.
  - discriminate.
Qed.

Lemma graph_steps_preserves_canonical_valid : forall p g g',
  valid_canonical_graph g ->
  graph_steps p g g' ->
  valid_canonical_graph g'.
Proof.
  intros p g g' Hvalid Hsteps.
  induction Hsteps as [g | g g1 g' Hstep Hsteps IH].
  - exact Hvalid.
  - apply IH. eapply graph_step_preserves_canonical_valid_new; eauto.
Qed.

Lemma graph_initial_canonical : forall p x,
  valid_canonical_graph (graph_initial p x).
Proof.
  intros p x. unfold graph_initial.
  apply encode_config_canonical.
  unfold valid_tm_config. simpl. reflexivity.
Qed.

(* ---------------------------------------------------------------------
   2. graph_halts_on 等价于存在可观察输出
   --------------------------------------------------------------------- *)

Lemma graph_halts_on_iff_computes : forall p x,
  graph_halts_on p x <-> exists y, graph_computes p x y.
Proof.
  intros p x. split.
  - intros [g [Hsteps Hnone]].
    pose proof (graph_steps_preserves_canonical_valid p _ _ 
                  (graph_initial_canonical p x) Hsteps) as Hvalid.
    destruct Hvalid as [s [Heq Hv]]. subst g.
    exists (tape_output s). exists (encode_config s).
    split; [exact Hsteps|split; [exact Hnone|]].
    apply decode_output_encode. exact Hv.
  - intros [y [g [Hsteps [Hnone Hout]]]].
    exists g. split; assumption.
Qed.

(* ---------------------------------------------------------------------
   3. “对所有输入停机”性质
   --------------------------------------------------------------------- *)

Definition terminates_all (p : graph_program) : Prop :=
  forall x, exists y, graph_computes p x y.

Definition terminates_all_halts (p : graph_program) : Prop :=
  forall x, graph_halts_on p x.

Lemma terminates_all_ext : forall p q,
  same_semantics p q ->
  (terminates_all p <-> terminates_all q).
Proof.
  intros p q Hsem. split; intros Ht x.
  - destruct (Ht x) as [y Hy]. exists y.
    apply (proj1 (Hsem x y)). exact Hy.
  - destruct (Ht x) as [y Hy]. exists y.
    apply (proj2 (Hsem x y)). exact Hy.
Qed.

Lemma terminates_all_halts_ext : forall p q,
  same_semantics p q ->
  (terminates_all_halts p <-> terminates_all_halts q).
Proof.
  intros p q Hsem. split; intros Ht x.
  - apply (proj2 (graph_halts_on_iff_computes q x)).
    destruct (proj1 (graph_halts_on_iff_computes p x) (Ht x)) as [y Hy].
    exists y. apply (proj1 (Hsem x y)). exact Hy.
  - apply (proj2 (graph_halts_on_iff_computes p x)).
    destruct (proj1 (graph_halts_on_iff_computes q x) (Ht x)) as [y Hy].
    exists y. apply (proj2 (Hsem x y)). exact Hy.
Qed.

(* ---------------------------------------------------------------------
   4. 两个见证：空规则程序对所有输入停机，diverge 不停机
   --------------------------------------------------------------------- *)

Definition halt_all : graph_program :=
  {| graph_start := 0%nat; graph_rules := [] |}.

Lemma halt_all_step_none : forall x,
  graph_step halt_all (graph_initial halt_all x) = None.
Proof.
  intros x. unfold graph_initial.
  rewrite graph_step_encode_rule_cases.
  - reflexivity.
  - unfold valid_tm_config. simpl. reflexivity.
Qed.

Lemma halt_all_computes : forall x,
  exists y, graph_computes halt_all x y.
Proof.
  intros x.
  pose (s := {| snap_state := graph_start halt_all;
                snap_left := [];
                snap_head := 0%nat;
                snap_right := x;
                snap_base := 1 |}).
  assert (Hv : valid_tm_config s).
  { unfold s, valid_tm_config. simpl. reflexivity. }
  exists (tape_output s). exists (encode_config s).
  split.
  - constructor.
  - split.
    + unfold graph_initial. fold s. apply halt_all_step_none.
    + apply decode_output_encode. exact Hv.
Qed.

Lemma halt_all_terminates_all : terminates_all halt_all.
Proof. intros x. apply halt_all_computes. Qed.

Lemma halt_all_terminates_all_halts : terminates_all_halts halt_all.
Proof.
  intros x. apply (proj2 (graph_halts_on_iff_computes halt_all x)).
  apply halt_all_computes.
Qed.

Lemma diverge_not_terminates_all : ~ terminates_all diverge.
Proof.
  intros H. destruct (H []) as [y Hy].
  exact (diverge_never_returns [] y Hy).
Qed.

Lemma diverge_not_terminates_all_halts : ~ terminates_all_halts diverge.
Proof.
  intro H. apply diverge_not_terminates_all.
  intros x. apply (proj1 (graph_halts_on_iff_computes diverge x)). apply H.
Qed.
