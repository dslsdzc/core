(* =====================================================================
   UniversalPrefix.v — 从 graph_initial 到 UTM 输入 snapshot 的前缀

   库的 HaltTM_1_to_SBTM_HALT.encode_tape 把 UTM 输入 tape 编码成
   SBTM tape：左带为非空的 [false]、head 为 true。
   本项目的 graph_initial 固定从 snap_left = []、snap_head = 0 出发。
   因此固定图程序需要一个一步前缀：读 0、写 0、右移，把
   (left=[], head=0, right=1::rest) 变成
   (left=[0], head=1, right=rest)，然后交给 universal_graph_program_utm
   的规则。

   前缀规则使用一个严格大于 UTM 所有规则状态和 UTM 起始状态的新状态
   universal_prefix_start，避免与 UTM 的规则冲突，也避免 UTM 的
   模拟过程中再次触发前缀。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation
  GraphCompleteness UniversalGraphProgramOutput SBTMToTM UniversalSBTM.
Import ListNotations.
Local Open Scope nat_scope.

Fixpoint max_rule_state (rules : list graph_rule) : nat :=
  match rules with
  | [] => 0%nat
  | r :: rs =>
    Nat.max (Nat.max (rule_state r) (rule_next_state r)) (max_rule_state rs)
  end.

Lemma max_rule_state_state : forall rules r,
  In r rules -> rule_state r <= max_rule_state rules.
Proof.
  induction rules as [| x xs IH]; intros r HIn.
  - inversion HIn.
  - simpl. destruct HIn as [-> | HIn].
    + eapply Nat.le_trans;
        [apply Nat.le_max_l | apply Nat.le_max_l].
    + eapply Nat.le_trans; [apply IH; exact HIn | apply Nat.le_max_r].
Qed.

Lemma max_rule_state_next : forall rules r,
  In r rules -> rule_next_state r <= max_rule_state rules.
Proof.
  induction rules as [| x xs IH]; intros r HIn.
  - inversion HIn.
  - simpl. destruct HIn as [-> | HIn].
    + eapply Nat.le_trans;
        [apply Nat.le_max_r | apply Nat.le_max_l].
    + eapply Nat.le_trans; [apply IH; exact HIn | apply Nat.le_max_r].
Qed.

Definition universal_prefix_start : nat :=
  S (Nat.max (max_rule_state (graph_rules universal_graph_program_utm))
             (fin_to_nat universal_start)).

Lemma max_rule_state_lt_prefix :
  max_rule_state (graph_rules universal_graph_program_utm)
    < universal_prefix_start.
Proof.
  unfold universal_prefix_start.
  pose proof (Nat.le_max_l
    (max_rule_state (graph_rules universal_graph_program_utm))
    (fin_to_nat universal_start)).
  lia.
Qed.

Definition universal_prefix_rule : graph_rule :=
  {| rule_state := universal_prefix_start;
     rule_symbol := 0;
     rule_next_state := fin_to_nat universal_start;
     rule_write_symbol := 0;
     rule_direction := GoRight |}.

Definition universal_graph_program_prefix : graph_program :=
  {| graph_start := universal_prefix_start;
     graph_rules := universal_prefix_rule ::
                    graph_rules universal_graph_program_utm |}.

Lemma universal_prefix_rule_matches : forall q a,
  q = universal_prefix_start ->
  a = 0 ->
  rule_matches universal_prefix_rule q a = true.
Proof.
  intros q a -> ->.
  unfold universal_prefix_rule, rule_matches. simpl.
  rewrite Nat.eqb_refl. reflexivity.
Qed.

Lemma universal_prefix_rule_not_matches : forall q a,
  q < universal_prefix_start ->
  rule_matches universal_prefix_rule q a = false.
Proof.
  intros q a Hlt.
  change (Nat.eqb universal_prefix_start q && Nat.eqb 0 a = false).
  assert (Hneq : Nat.eqb universal_prefix_start q = false).
  { apply Nat.eqb_neq. lia. }
  rewrite Hneq. simpl. reflexivity.
Qed.

Lemma universal_prefix_find_rule : forall utm_rules,
  find_rule (universal_prefix_rule :: utm_rules)
    universal_prefix_start 0 = Some universal_prefix_rule.
Proof.
  intros utm_rules.
  simpl.
  unfold rule_matches. simpl.
  rewrite Nat.eqb_refl. simpl. reflexivity.
Qed.

Lemma universal_prefix_step : forall rest,
  graph_step universal_graph_program_prefix
    (graph_initial universal_graph_program_prefix (1 :: rest)) =
  Some (encode_config
    {| snap_state := fin_to_nat universal_start;
       snap_left := [0];
       snap_head := 1;
       snap_right := rest;
       snap_base := 3 |}).
Proof.
  intros rest.
  unfold graph_initial, universal_graph_program_prefix. simpl.
  rewrite graph_step_encode_rule_cases.
  - simpl. unfold rule_matches. simpl.
    rewrite Nat.eqb_refl. simpl.
    unfold rule_result. simpl. reflexivity.
  - unfold valid_tm_config. reflexivity.
Qed.

Lemma find_rule_prefix_skip : forall q a,
  q < universal_prefix_start ->
  find_rule (universal_prefix_rule ::
              graph_rules universal_graph_program_utm) q a =
  find_rule (graph_rules universal_graph_program_utm) q a.
Proof.
  intros q a Hlt.
  unfold find_rule.
  rewrite universal_prefix_rule_not_matches; [|exact Hlt].
  simpl. reflexivity.
Qed.
