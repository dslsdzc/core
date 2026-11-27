(* =====================================================================
   UniversalInterpreterLoop.v — 计数器与读取器的规则表合并

   解释器循环需要在一个图程序里同时拥有“读一段”和“递减计数器”的
   规则。本文件把 unary_counter_program 的 7 条规则放在前面，把
   unary_reader_program 的规则平移到状态 6/7/8 放在后面。

   第一步先证明：在状态 < 6 时，合并程序的单步与计数器程序相同
   （读取器的 6/7 规则不匹配）；在状态 6/7 时，与平移后的读取器相同。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation
  GraphCompleteness GraphRice UniversalInterpreterReader
  UniversalInterpreterCounter.
Import ListNotations.
Local Open Scope nat_scope.

Definition unary_loop_program : graph_program :=
  {| graph_start := 5;
     graph_rules :=
       graph_rules unary_counter_program ++
       [ {| rule_state := 6; rule_symbol := 0; rule_next_state := 7;
            rule_write_symbol := 0; rule_direction := GoRight |};
         {| rule_state := 7; rule_symbol := 1; rule_next_state := 7;
            rule_write_symbol := 1; rule_direction := GoRight |};
         {| rule_state := 7; rule_symbol := 0; rule_next_state := 8;
            rule_write_symbol := 0; rule_direction := GoRight |} ] |}.

Lemma find_rule_app : forall l1 l2 q a,
  find_rule (l1 ++ l2) q a =
  match find_rule l1 q a with
  | Some r => Some r
  | None => find_rule l2 q a
  end.
Proof.
  induction l1 as [| x xs IH]; intros l2 q a.
  - simpl. reflexivity.
  - simpl. destruct (rule_matches x q a) eqn:E.
    + reflexivity.
    + apply IH.
Qed.

Lemma find_rule_reader_tail_none : forall q a,
  q < 6 ->
  find_rule
    [ {| rule_state := 6; rule_symbol := 0; rule_next_state := 7;
         rule_write_symbol := 0; rule_direction := GoRight |};
      {| rule_state := 7; rule_symbol := 1; rule_next_state := 7;
         rule_write_symbol := 1; rule_direction := GoRight |};
      {| rule_state := 7; rule_symbol := 0; rule_next_state := 8;
         rule_write_symbol := 0; rule_direction := GoRight |} ] q a = None.
Proof.
  intros q a Hlt.
  destruct q as [|[|[|[|[|[|q]]]]]]; simpl; try reflexivity;
    exfalso; lia.
Qed.

Lemma loop_counter_step : forall s,
  snap_state s < 6 ->
  valid_tm_config s ->
  graph_step unary_loop_program (encode_config s) =
  graph_step unary_counter_program (encode_config s).
Proof.
  intros s Hlt Hv.
  rewrite graph_step_encode_rule_cases; [|exact Hv].
  rewrite graph_step_encode_rule_cases; [|exact Hv].
  unfold unary_loop_program.
  cbn [graph_rules].
  rewrite find_rule_app.
  rewrite find_rule_reader_tail_none; [|exact Hlt].
  remember (find_rule (graph_rules unary_counter_program)
              (snap_state s) (snap_head s)) as fr eqn:E.
  destruct fr as [r|].
  - simpl. reflexivity.
  - simpl. reflexivity.
Qed.

Definition unary_reader_shifted_program : graph_program :=
  {| graph_start := 6;
     graph_rules :=
       [ {| rule_state := 6; rule_symbol := 0; rule_next_state := 7;
            rule_write_symbol := 0; rule_direction := GoRight |};
         {| rule_state := 7; rule_symbol := 1; rule_next_state := 7;
            rule_write_symbol := 1; rule_direction := GoRight |};
         {| rule_state := 7; rule_symbol := 0; rule_next_state := 8;
            rule_write_symbol := 0; rule_direction := GoRight |} ] |}.

Lemma find_rule_counter_none_6 : forall a,
  find_rule (graph_rules unary_counter_program) 6 a = None.
Proof.
  intros a.
  unfold unary_counter_program. simpl.
  reflexivity.
Qed.

Lemma find_rule_counter_none_7 : forall a,
  find_rule (graph_rules unary_counter_program) 7 a = None.
Proof.
  intros a.
  unfold unary_counter_program. simpl.
  reflexivity.
Qed.

Lemma find_rule_counter_none_8 : forall a,
  find_rule (graph_rules unary_counter_program) 8 a = None.
Proof.
  intros a.
  unfold unary_counter_program. simpl.
  reflexivity.
Qed.

Lemma find_rule_reader_shifted_none_8 : forall a,
  find_rule (graph_rules unary_reader_shifted_program) 8 a = None.
Proof.
  intros a.
  unfold unary_reader_shifted_program. simpl.
  reflexivity.
Qed.

Lemma loop_reader_step_6 : forall s,
  snap_state s = 6%nat ->
  valid_tm_config s ->
  graph_step unary_loop_program (encode_config s) =
  graph_step unary_reader_shifted_program (encode_config s).
Proof.
  intros s Hq Hv.
  rewrite graph_step_encode_rule_cases; [|exact Hv].
  rewrite graph_step_encode_rule_cases; [|exact Hv].
  unfold unary_loop_program, unary_reader_shifted_program.
  cbn [graph_rules].
  rewrite find_rule_app.
  rewrite Hq.
  rewrite find_rule_counter_none_6.
  simpl. reflexivity.
Qed.

Lemma loop_reader_step_7 : forall s,
  snap_state s = 7%nat ->
  valid_tm_config s ->
  graph_step unary_loop_program (encode_config s) =
  graph_step unary_reader_shifted_program (encode_config s).
Proof.
  intros s Hq Hv.
  rewrite graph_step_encode_rule_cases; [|exact Hv].
  rewrite graph_step_encode_rule_cases; [|exact Hv].
  unfold unary_loop_program, unary_reader_shifted_program.
  cbn [graph_rules].
  rewrite find_rule_app.
  rewrite Hq.
  rewrite find_rule_counter_none_7.
  simpl. reflexivity.
Qed.

Lemma loop_reader_step_8 : forall s,
  snap_state s = 8%nat ->
  valid_tm_config s ->
  graph_step unary_loop_program (encode_config s) =
  graph_step unary_reader_shifted_program (encode_config s).
Proof.
  intros s Hq Hv.
  rewrite graph_step_encode_rule_cases; [|exact Hv].
  rewrite graph_step_encode_rule_cases; [|exact Hv].
  unfold unary_loop_program, unary_reader_shifted_program.
  cbn [graph_rules].
  rewrite find_rule_app.
  rewrite Hq.
  rewrite find_rule_counter_none_8.
  rewrite find_rule_reader_shifted_none_8.
  simpl. reflexivity.
Qed.
