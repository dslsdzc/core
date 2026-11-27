(* =====================================================================
   UniversalInterpreterCounter.v — unary 计数器递减规则表

   解释器循环需要“读一段、计数器减一、继续”的控制。本文件构造
   unary 计数器递减器：

     输入 1^(S k) 0 rest（头在第一个 1）
     状态 0 读第一个 1
     状态 1 跳过剩余 k 个 1
     状态 1 读 0，左移回最后一个 1
     状态 2 把最后一个 1 改成 0
     状态 3 跳过 0，进入无规则的停机状态 4

   最终计数器变成 1^k，头回到计数器之后的读取区。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation
  GraphCompleteness GraphRice.
Import ListNotations.
Local Open Scope nat_scope.

Definition unary_counter_program : graph_program :=
  {| graph_start := 5;
     graph_rules :=
       [ {| rule_state := 5; rule_symbol := 0; rule_next_state := 0;
            rule_write_symbol := 0; rule_direction := GoRight |};
         {| rule_state := 0; rule_symbol := 1; rule_next_state := 1;
            rule_write_symbol := 1; rule_direction := GoRight |};
         {| rule_state := 0; rule_symbol := 0; rule_next_state := 4;
            rule_write_symbol := 0; rule_direction := GoRight |};
         {| rule_state := 1; rule_symbol := 1; rule_next_state := 1;
            rule_write_symbol := 1; rule_direction := GoRight |};
         {| rule_state := 1; rule_symbol := 0; rule_next_state := 2;
            rule_write_symbol := 0; rule_direction := GoLeft |};
         {| rule_state := 2; rule_symbol := 1; rule_next_state := 3;
            rule_write_symbol := 0; rule_direction := GoRight |};
         {| rule_state := 3; rule_symbol := 0; rule_next_state := 4;
            rule_write_symbol := 0; rule_direction := GoRight |} ] |}.

Lemma counter_prefix : forall a rest,
  graph_step unary_counter_program
    (graph_initial unary_counter_program (a :: rest)) =
  Some (encode_config
    {| snap_state := 0;
       snap_left := [0];
       snap_head := a;
       snap_right := rest;
       snap_base := 3 |}).
Proof.
  intros a rest.
  unfold graph_initial, unary_counter_program. simpl.
  rewrite graph_step_encode_rule_cases.
  - simpl. reflexivity.
  - unfold valid_tm_config. reflexivity.
Qed.

Lemma counter_first_one : forall L rest b,
  Z.odd b = true ->
  graph_step unary_counter_program
    (encode_config
      {| snap_state := 0; snap_left := L; snap_head := 1;
         snap_right := 1 :: rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 1; snap_left := 1 :: L; snap_head := 1;
       snap_right := rest; snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_counter_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma counter_first_one_zero : forall L rest b,
  Z.odd b = true ->
  graph_step unary_counter_program
    (encode_config
      {| snap_state := 0; snap_left := L; snap_head := 1;
         snap_right := 0 :: rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 1; snap_left := 1 :: L; snap_head := 0;
       snap_right := rest; snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_counter_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma counter_skip_one : forall L rest b,
  Z.odd b = true ->
  graph_step unary_counter_program
    (encode_config
      {| snap_state := 1; snap_left := L; snap_head := 1;
         snap_right := 1 :: rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 1; snap_left := 1 :: L; snap_head := 1;
       snap_right := rest; snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_counter_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma counter_skip_one_zero : forall L rest b,
  Z.odd b = true ->
  graph_step unary_counter_program
    (encode_config
      {| snap_state := 1; snap_left := L; snap_head := 1;
         snap_right := 0 :: rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 1; snap_left := 1 :: L; snap_head := 0;
       snap_right := rest; snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_counter_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma counter_skip_zero : forall L l rest b,
  Z.odd b = true ->
  graph_step unary_counter_program
    (encode_config
      {| snap_state := 1; snap_left := l :: L; snap_head := 0;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 2; snap_left := L; snap_head := l;
       snap_right := 0 :: rest; snap_base := (b - 2)%Z |}).
Proof.
  intros L l rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_counter_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma counter_write_zero : forall L rest b,
  Z.odd b = true ->
  graph_step unary_counter_program
    (encode_config
      {| snap_state := 2; snap_left := L; snap_head := 1;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 3; snap_left := 0 :: L;
       snap_head := match rest with
                    | [] => 0%nat
                    | a :: _ => a
                    end;
       snap_right := match rest with
                     | [] => []
                     | _ :: r => r
                     end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_counter_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma counter_finish : forall L rest b,
  Z.odd b = true ->
  graph_step unary_counter_program
    (encode_config
      {| snap_state := 3; snap_left := L; snap_head := 0;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 4; snap_left := 0 :: L;
       snap_head := match rest with
                    | [] => 0%nat
                    | a :: _ => a
                    end;
       snap_right := match rest with
                     | [] => []
                     | _ :: r => r
                     end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_counter_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.
