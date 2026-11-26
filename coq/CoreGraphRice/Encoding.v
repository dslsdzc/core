(* =====================================================================
   Encoding.v — 图灵机到图程序的编码

   每条非终态指令编码为一条图重写规则。终态上的指令被丢弃：图灵机
   进入终态时 tm_step 已经返回 None，这些规则永远不会执行；丢弃它们
   让图程序在终态自然“无规则可用”，从而与执行器停机语义一致。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphFacts GraphRewrite.
Import ListNotations.
Open Scope Z_scope.

Definition rule_of_instruction (i : instruction) : graph_rule :=
  {| rule_state        := ins_state i;
     rule_symbol       := ins_symbol i;
     rule_next_state   := ins_next i;
     rule_write_symbol := ins_write i;
     rule_direction    := ins_dir i |}.

Fixpoint compile_code (m : tm) (code : list instruction) : list graph_rule :=
  match code with
  | [] => []
  | i :: rest =>
    if is_final m (ins_state i)
    then compile_code m rest
    else rule_of_instruction i :: compile_code m rest
  end.

Definition compile_tm (m : tm) : graph_program :=
  {| graph_start := tm_start m;
     graph_rules := compile_code m (tm_code m) |}.

Lemma rule_matches_instruction : forall i q a,
  rule_matches (rule_of_instruction i) q a = matchesb i q a.
Proof. reflexivity. Qed.

Lemma rule_matches_true : forall r q a,
  rule_matches r q a = true ->
  rule_state r = q /\ rule_symbol r = a.
Proof.
  intros r q a H. unfold rule_matches in H.
  apply andb_true_iff in H. destruct H as [Hq Ha].
  apply Nat.eqb_eq in Hq. apply Nat.eqb_eq in Ha. auto.
Qed.

Lemma find_rule_compile_final : forall m q a,
  is_final m q = true ->
  find_rule (compile_code m (tm_code m)) q a = None.
Proof.
  intros m q a Hfinal.
  generalize (tm_code m) as code. intro code.
  induction code as [| i rest IH].
  - reflexivity.
  - simpl. destruct (is_final m (ins_state i)) eqn:Ei.
    + apply IH.
    + simpl. destruct (rule_matches (rule_of_instruction i) q a) eqn:Em.
      * apply rule_matches_true in Em. destruct Em as [Hs _]. simpl in Hs.
        rewrite Hs in Ei. rewrite Hfinal in Ei. discriminate.
      * apply IH.
Qed.

Lemma find_rule_compile_nonfinal : forall m q a,
  is_final m q = false ->
  find_rule (compile_code m (tm_code m)) q a =
  option_map rule_of_instruction (find_instruction (tm_code m) q a).
Proof.
  intros m q a Hfinal.
  generalize (tm_code m) as code. intro code.
  induction code as [| i rest IH].
  - reflexivity.
  - simpl. destruct (is_final m (ins_state i)) eqn:Ei.
    + destruct (matchesb i q a) eqn:Em.
      * apply matchesb_true_iff in Em. destruct Em as [Hs _].
        rewrite Hs in Ei. rewrite Hfinal in Ei. discriminate.
      * apply IH.
    + destruct (matchesb i q a) eqn:Em.
      * cbn [find_rule]. rewrite rule_matches_instruction. rewrite Em. reflexivity.
      * cbn [find_rule]. rewrite rule_matches_instruction. rewrite Em. apply IH.
Qed.

(* 图程序规则合法性可由 instruction 的函数性推出；核心模拟不依赖该谓词。 *)
