(* =====================================================================
   UniversalInterpreterMover.v — 段移动器的规则表（方案 2 的起点）

   方案 2 需要把段区 1^n 0 搬到独立的累积区，避免回退时经过段内容。
   本文件先构造“移动一个 1 到段尾”的最小规则表：

     状态 0  读段首 1，写成 0，进入状态 1
     状态 1  右移找到段尾 0，把搬来的 1 写进去，左移
     状态 2  左移回到左端
     状态 3  跳过左端的 0 区，到达下一个原来的 1
     状态 4  停机

   这是段移动器的单步骨架；完整的移动证明留作下一步。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation
  GraphCompleteness GraphRice.
Import ListNotations.
Local Open Scope nat_scope.

Definition segment_mover_program : graph_program :=
  {| graph_start := 0;
     graph_rules :=
       [        {| rule_state := 0; rule_symbol := 1; rule_next_state := 1;
          rule_write_symbol := 0; rule_direction := GoRight |};
       {| rule_state := 1; rule_symbol := 1; rule_next_state := 1;
          rule_write_symbol := 1; rule_direction := GoRight |};
       {| rule_state := 1; rule_symbol := 0; rule_next_state := 2;
          rule_write_symbol := 1; rule_direction := GoLeft |};
       {| rule_state := 2; rule_symbol := 1; rule_next_state := 2;
          rule_write_symbol := 1; rule_direction := GoLeft |};
       {| rule_state := 2; rule_symbol := 0; rule_next_state := 3;
          rule_write_symbol := 0; rule_direction := GoLeft |};
       {| rule_state := 3; rule_symbol := 0; rule_next_state := 3;
          rule_write_symbol := 0; rule_direction := GoRight |};
       {| rule_state := 3; rule_symbol := 1; rule_next_state := 4;
          rule_write_symbol := 1; rule_direction := GoRight |} ] |}.

Lemma mover_rule_0_1 : forall L rest b,
  Z.odd b = true ->
  graph_step segment_mover_program
    (encode_config
      {| snap_state := 0; snap_left := L; snap_head := 1;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 1; snap_left := 0 :: L;
       snap_head := match rest with | [] => 0%nat | a :: _ => a end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold segment_mover_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma mover_rule_1_1 : forall L rest b,
  Z.odd b = true ->
  graph_step segment_mover_program
    (encode_config
      {| snap_state := 1; snap_left := L; snap_head := 1;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 1; snap_left := 1 :: L;
       snap_head := match rest with | [] => 0%nat | a :: _ => a end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold segment_mover_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma mover_rule_1_0 : forall L rest b,
  Z.odd b = true ->
  graph_step segment_mover_program
    (encode_config
      {| snap_state := 1; snap_left := L; snap_head := 0;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 2; snap_left := match L with | [] => [] | _ :: r => r end;
       snap_head := match L with | [] => 0%nat | a :: _ => a end;
       snap_right := 1 :: rest;
       snap_base := (b - 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold segment_mover_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma mover_rule_2_1 : forall L rest b,
  Z.odd b = true ->
  graph_step segment_mover_program
    (encode_config
      {| snap_state := 2; snap_left := L; snap_head := 1;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 2; snap_left := match L with | [] => [] | _ :: r => r end;
       snap_head := match L with | [] => 0%nat | a :: _ => a end;
       snap_right := 1 :: rest;
       snap_base := (b - 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold segment_mover_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma mover_rule_2_0 : forall L rest b,
  Z.odd b = true ->
  graph_step segment_mover_program
    (encode_config
      {| snap_state := 2; snap_left := L; snap_head := 0;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 3; snap_left := match L with | [] => [] | _ :: r => r end;
       snap_head := match L with | [] => 0%nat | a :: _ => a end;
       snap_right := 0 :: rest;
       snap_base := (b - 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold segment_mover_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma mover_rule_3_0 : forall L rest b,
  Z.odd b = true ->
  graph_step segment_mover_program
    (encode_config
      {| snap_state := 3; snap_left := L; snap_head := 0;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 3; snap_left := 0 :: L;
       snap_head := match rest with | [] => 0%nat | a :: _ => a end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold segment_mover_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma mover_rule_3_1 : forall L rest b,
  Z.odd b = true ->
  graph_step segment_mover_program
    (encode_config
      {| snap_state := 3; snap_left := L; snap_head := 1;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 4; snap_left := 1 :: L;
       snap_head := match rest with | [] => 0%nat | a :: _ => a end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold segment_mover_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.
