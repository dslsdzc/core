(* =====================================================================
   UniversalPrefixUMT.v — 前缀图程序与 universal_graph_program_utm 的组合

   前缀规则使用状态
     universal_prefix_start = S (max (max_rule_state utm_rules)
                                    (fin_to_nat universal_start))，
   严格大于 UTM 所有规则状态和 UTM 起始状态。只要当前状态
   < universal_prefix_start，find_rule 一定跳过前缀规则，因此
   graph_step 与 utm 相同。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation
  GraphCompleteness GraphRice UniversalGraphProgramOutput UniversalPrefix
  UniversalPrefixComplete.
Import ListNotations.
Local Open Scope nat_scope.

Lemma find_rule_some_in : forall rules q a r,
  find_rule rules q a = Some r -> In r rules.
Proof.
  induction rules as [| x xs IH]; intros q a r H; simpl in H.
  - discriminate.
  - destruct (rule_matches x q a) eqn:E.
    + injection H as <-. left. reflexivity.
    + right. eapply IH. exact H.
Qed.

Lemma graph_step_prefix_eq_utm : forall s,
  valid_tm_config s ->
  snap_state s < universal_prefix_start ->
  graph_step universal_graph_program_prefix (encode_config s) =
  graph_step universal_graph_program_utm (encode_config s).
Proof.
  intros s Hv Hle.
  unfold universal_graph_program_prefix. simpl.
  rewrite graph_step_encode_rule_cases; [|exact Hv].
  rewrite graph_step_encode_rule_cases; [|exact Hv].
  rewrite find_rule_prefix_skip; [reflexivity|exact Hle].
Qed.


Lemma graph_steps_prefix_eq_utm : forall s g,
  valid_tm_config s ->
  snap_state s < universal_prefix_start ->
  graph_steps universal_graph_program_prefix (encode_config s) g ->
  exists s',
    g = encode_config s' /\
    graph_steps universal_graph_program_utm (encode_config s) (encode_config s') /\
    valid_tm_config s' /\
    snap_state s' < universal_prefix_start.
Proof.
  intros s g Hv Hle Hsteps.
  remember (encode_config s) as start eqn:Estart.
  revert s Hv Hle Estart.
  induction Hsteps as [g | g g' g'' Hstep Hsteps IH];
    intros s Hv Hle Estart.
  - subst g. exists s. split; [reflexivity|].
    split; [constructor|]. split; assumption.
  - subst g.
    pose proof (@graph_step_prefix_eq_utm s Hv Hle) as Heq.
    rewrite Heq in Hstep.
    pose proof Hstep as Hstep_orig.
    rewrite graph_step_encode_rule_cases in Hstep; [|exact Hv].
    destruct (find_rule (graph_rules universal_graph_program_utm)
                (snap_state s) (snap_head s)) as [r|] eqn:Er.
    + injection Hstep as <-.
      assert (Hv' : valid_tm_config (rule_result s r))
        by (apply rule_result_valid; exact Hv).
      assert (Hle' : snap_state (rule_result s r) < universal_prefix_start).
      { assert (Hr : rule_next_state r <=
          max_rule_state (graph_rules universal_graph_program_utm))
          by (eapply max_rule_state_next; eapply find_rule_some_in; exact Er).
        unfold rule_result. destruct (rule_direction r); simpl.
        - eapply Nat.le_lt_trans;
            [exact Hr | apply max_rule_state_lt_prefix].
        - eapply Nat.le_lt_trans;
            [exact Hr | apply max_rule_state_lt_prefix]. }
      destruct (@IH (rule_result s r) Hv' Hle' eq_refl) as
        [s' [Eg'' [Hsteps' [Hv'' Hle'']]]].
      exists s'. split; [exact Eg''|].
      split; [|split; assumption].
      econstructor; [exact Hstep_orig|exact Hsteps'].
    + discriminate Hstep.
Qed.

Lemma graph_run_prefix_eq_utm : forall s fuel,
  valid_tm_config s ->
  snap_state s < universal_prefix_start ->
  graph_run universal_graph_program_prefix (encode_config s) fuel =
  graph_run universal_graph_program_utm (encode_config s) fuel.
Proof.
  intros s fuel. revert s.
  induction fuel as [| k IH]; intros s Hv Hlt.
  - simpl. rewrite (@graph_step_prefix_eq_utm s Hv Hlt). reflexivity.
  - simpl.
    assert (Heq : graph_step universal_graph_program_prefix (encode_config s) =
                  graph_step universal_graph_program_utm (encode_config s)).
    { apply (@graph_step_prefix_eq_utm s Hv Hlt). }
    rewrite Heq.
    destruct (graph_step universal_graph_program_utm (encode_config s))
      as [g|] eqn:E; [|reflexivity].
    rewrite graph_step_encode_rule_cases in E; [|exact Hv].
    destruct (find_rule (graph_rules universal_graph_program_utm)
                (snap_state s) (snap_head s)) as [r|] eqn:Er.
    + injection E as <-.
      apply IH.
      * apply rule_result_valid. exact Hv.
      * assert (Hr : rule_next_state r <=
          max_rule_state (graph_rules universal_graph_program_utm))
          by (eapply max_rule_state_next; eapply find_rule_some_in; exact Er).
        unfold rule_result. destruct (rule_direction r); simpl.
        -- eapply Nat.le_lt_trans;
             [exact Hr | apply max_rule_state_lt_prefix].
        -- eapply Nat.le_lt_trans;
             [exact Hr | apply max_rule_state_lt_prefix].
    + discriminate E.
Qed.
