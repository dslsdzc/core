(* =====================================================================
   UniversalInterpreterRound.v — 方案 2 的计数器-段循环（多轮）

   把方案 1 的 cycle 控制流（区域标记 2、计数器 1^k、回程状态 6-9）
   与方案 2 的段移动器（平移到状态 20-25）合并：

     0  -> 读第一个 2
     1  -> 读计数器 1^k（跳过 0），读 2 -> 2
     2  -> 递减最后一个 1；计数器空时读 2 -> 10 停机
     3  -> 跳过 2 / 0，进入段区
     20-25 -> 段移动器（读 4 1^n 0，搬到左带）
     25 -> 回程：左移跳过段内容，读 2 -> 6
     6-9 -> 回程到计数器（复用 cycle 规则）
     10 -> 停机

   本文件先给出规则表和每条规则的单步引理；多轮组合在后续小节。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation
  GraphCompleteness GraphRice UniversalInterpreterReader
  UniversalInterpreterPair UniversalInterpreterLoop UniversalInterpreterCycle
  UniversalInterpreterMover UniversalInterpreterSegment.
Import ListNotations.
Local Open Scope nat_scope.

Definition unary_cycle_segment_program : graph_program :=
  {| graph_start := 11;
     graph_rules :=
       [ (* --- cycle 控制流（状态 4 的读段规则已删除，改由段移动器接管） --- *)
         {| rule_state := 11; rule_symbol := 0; rule_next_state := 0;
            rule_write_symbol := 0; rule_direction := GoRight |};
         {| rule_state := 0; rule_symbol := 2; rule_next_state := 1;
            rule_write_symbol := 2; rule_direction := GoRight |};
         {| rule_state := 1; rule_symbol := 1; rule_next_state := 1;
            rule_write_symbol := 1; rule_direction := GoRight |};
         {| rule_state := 1; rule_symbol := 2; rule_next_state := 2;
            rule_write_symbol := 2; rule_direction := GoLeft |};
         {| rule_state := 2; rule_symbol := 1; rule_next_state := 3;
            rule_write_symbol := 0; rule_direction := GoRight |};
         {| rule_state := 2; rule_symbol := 2; rule_next_state := 10;
            rule_write_symbol := 2; rule_direction := GoRight |};
         {| rule_state := 3; rule_symbol := 2; rule_next_state := 20;
            rule_write_symbol := 2; rule_direction := GoRight |};
         {| rule_state := 6; rule_symbol := 0; rule_next_state := 6;
            rule_write_symbol := 0; rule_direction := GoLeft |};
         {| rule_state := 6; rule_symbol := 1; rule_next_state := 6;
            rule_write_symbol := 1; rule_direction := GoLeft |};
         {| rule_state := 6; rule_symbol := 2; rule_next_state := 7;
            rule_write_symbol := 2; rule_direction := GoLeft |};
         {| rule_state := 7; rule_symbol := 0; rule_next_state := 7;
            rule_write_symbol := 0; rule_direction := GoLeft |};
         {| rule_state := 7; rule_symbol := 1; rule_next_state := 7;
            rule_write_symbol := 1; rule_direction := GoLeft |};
         {| rule_state := 7; rule_symbol := 2; rule_next_state := 8;
            rule_write_symbol := 2; rule_direction := GoLeft |};
         {| rule_state := 8; rule_symbol := 0; rule_next_state := 9;
            rule_write_symbol := 0; rule_direction := GoRight |};
         {| rule_state := 9; rule_symbol := 2; rule_next_state := 1;
            rule_write_symbol := 2; rule_direction := GoRight |};
         {| rule_state := 1; rule_symbol := 0; rule_next_state := 1;
            rule_write_symbol := 0; rule_direction := GoRight |};
         {| rule_state := 8; rule_symbol := 2; rule_next_state := 9;
            rule_write_symbol := 2; rule_direction := GoRight |};
         {| rule_state := 2; rule_symbol := 0; rule_next_state := 2;
            rule_write_symbol := 0; rule_direction := GoLeft |};
         {| rule_state := 3; rule_symbol := 0; rule_next_state := 3;
            rule_write_symbol := 0; rule_direction := GoRight |};
         (* --- 段移动器（原 0-5 平移到 20-25） --- *)
         {| rule_state := 20; rule_symbol := 4; rule_next_state := 20;
            rule_write_symbol := 4; rule_direction := GoRight |};
         {| rule_state := 20; rule_symbol := 1; rule_next_state := 21;
            rule_write_symbol := 3; rule_direction := GoRight |};
         {| rule_state := 20; rule_symbol := 0; rule_next_state := 25;
            rule_write_symbol := 0; rule_direction := GoRight |};
         {| rule_state := 21; rule_symbol := 1; rule_next_state := 21;
            rule_write_symbol := 1; rule_direction := GoRight |};
         {| rule_state := 21; rule_symbol := 0; rule_next_state := 22;
            rule_write_symbol := 1; rule_direction := GoLeft |};
         {| rule_state := 22; rule_symbol := 1; rule_next_state := 22;
            rule_write_symbol := 0; rule_direction := GoLeft |};
         {| rule_state := 22; rule_symbol := 3; rule_next_state := 23;
            rule_write_symbol := 0; rule_direction := GoLeft |};
         {| rule_state := 23; rule_symbol := 4; rule_next_state := 24;
            rule_write_symbol := 4; rule_direction := GoRight |};
         {| rule_state := 24; rule_symbol := 0; rule_next_state := 24;
            rule_write_symbol := 0; rule_direction := GoRight |};
         {| rule_state := 24; rule_symbol := 1; rule_next_state := 25;
            rule_write_symbol := 1; rule_direction := GoRight |};
         (* --- 回程入口：搬完一段后从状态 25 左移回计数器 --- *)
         {| rule_state := 25; rule_symbol := 0; rule_next_state := 6;
            rule_write_symbol := 0; rule_direction := GoLeft |};
         {| rule_state := 25; rule_symbol := 2; rule_next_state := 6;
            rule_write_symbol := 2; rule_direction := GoLeft |};
         {| rule_state := 25; rule_symbol := 4; rule_next_state := 6;
            rule_write_symbol := 4; rule_direction := GoLeft |};
         (* --- 回程状态 6 也要跳过段映射里的 4 --- *)
         {| rule_state := 6; rule_symbol := 4; rule_next_state := 6;
            rule_write_symbol := 5; rule_direction := GoLeft |};
         (* --- 旧段映射（标记 5）与下一段的区分 --- *)
         {| rule_state := 20; rule_symbol := 5; rule_next_state := 30;
            rule_write_symbol := 5; rule_direction := GoRight |};
         {| rule_state := 30; rule_symbol := 5; rule_next_state := 30;
            rule_write_symbol := 5; rule_direction := GoRight |};
         {| rule_state := 30; rule_symbol := 0; rule_next_state := 30;
            rule_write_symbol := 0; rule_direction := GoRight |};
         {| rule_state := 30; rule_symbol := 1; rule_next_state := 30;
            rule_write_symbol := 1; rule_direction := GoRight |};
         {| rule_state := 30; rule_symbol := 4; rule_next_state := 20;
            rule_write_symbol := 4; rule_direction := GoRight |};
         {| rule_state := 30; rule_symbol := 2; rule_next_state := 10;
            rule_write_symbol := 2; rule_direction := GoRight |} ] |}.

(* ---------------------------------------------------------------------
   1. 单步规则引理
   --------------------------------------------------------------------- *)

Lemma round_rule_11_0 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 11; snap_left := L; snap_head := 0;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 0; snap_left := 0 :: L;
       snap_head := match rest with | [] => 0%nat | x :: _ => x end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_0_2 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 0; snap_left := L; snap_head := 2;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 1; snap_left := 2 :: L;
       snap_head := match rest with | [] => 0%nat | x :: _ => x end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_1_1 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 1; snap_left := L; snap_head := 1;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 1; snap_left := 1 :: L;
       snap_head := match rest with | [] => 0%nat | x :: _ => x end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_1_2 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 1; snap_left := L; snap_head := 2;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 2; snap_left := match L with | [] => [] | _ :: r => r end;
       snap_head := match L with | [] => 0%nat | x :: _ => x end;
       snap_right := 2 :: rest;
       snap_base := (b - 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_2_1 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 2; snap_left := L; snap_head := 1;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 3; snap_left := 0 :: L;
       snap_head := match rest with | [] => 0%nat | x :: _ => x end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_2_2 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 2; snap_left := L; snap_head := 2;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 10; snap_left := 2 :: L;
       snap_head := match rest with | [] => 0%nat | x :: _ => x end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_3_2 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 3; snap_left := L; snap_head := 2;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 20; snap_left := 2 :: L;
       snap_head := match rest with | [] => 0%nat | x :: _ => x end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_6_0 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 6; snap_left := L; snap_head := 0;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 6; snap_left := match L with | [] => [] | _ :: r => r end;
       snap_head := match L with | [] => 0%nat | x :: _ => x end;
       snap_right := 0 :: rest;
       snap_base := (b - 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_6_1 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 6; snap_left := L; snap_head := 1;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 6; snap_left := match L with | [] => [] | _ :: r => r end;
       snap_head := match L with | [] => 0%nat | x :: _ => x end;
       snap_right := 1 :: rest;
       snap_base := (b - 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_6_2 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 6; snap_left := L; snap_head := 2;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 7; snap_left := match L with | [] => [] | _ :: r => r end;
       snap_head := match L with | [] => 0%nat | x :: _ => x end;
       snap_right := 2 :: rest;
       snap_base := (b - 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_7_0 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 7; snap_left := L; snap_head := 0;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 7; snap_left := match L with | [] => [] | _ :: r => r end;
       snap_head := match L with | [] => 0%nat | x :: _ => x end;
       snap_right := 0 :: rest;
       snap_base := (b - 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_7_1 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 7; snap_left := L; snap_head := 1;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 7; snap_left := match L with | [] => [] | _ :: r => r end;
       snap_head := match L with | [] => 0%nat | x :: _ => x end;
       snap_right := 1 :: rest;
       snap_base := (b - 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_7_2 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 7; snap_left := L; snap_head := 2;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 8; snap_left := match L with | [] => [] | _ :: r => r end;
       snap_head := match L with | [] => 0%nat | x :: _ => x end;
       snap_right := 2 :: rest;
       snap_base := (b - 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_8_0 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 8; snap_left := L; snap_head := 0;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 9; snap_left := 0 :: L;
       snap_head := match rest with | [] => 0%nat | x :: _ => x end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_9_2 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 9; snap_left := L; snap_head := 2;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 1; snap_left := 2 :: L;
       snap_head := match rest with | [] => 0%nat | x :: _ => x end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_1_0 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 1; snap_left := L; snap_head := 0;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 1; snap_left := 0 :: L;
       snap_head := match rest with | [] => 0%nat | x :: _ => x end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_8_2 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 8; snap_left := L; snap_head := 2;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 9; snap_left := 2 :: L;
       snap_head := match rest with | [] => 0%nat | x :: _ => x end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_2_0 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 2; snap_left := L; snap_head := 0;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 2; snap_left := match L with | [] => [] | _ :: r => r end;
       snap_head := match L with | [] => 0%nat | x :: _ => x end;
       snap_right := 0 :: rest;
       snap_base := (b - 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_3_0 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 3; snap_left := L; snap_head := 0;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 3; snap_left := 0 :: L;
       snap_head := match rest with | [] => 0%nat | x :: _ => x end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_20_4 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 20; snap_left := L; snap_head := 4;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 20; snap_left := 4 :: L;
       snap_head := match rest with | [] => 0%nat | x :: _ => x end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_20_1 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 20; snap_left := L; snap_head := 1;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 21; snap_left := 3 :: L;
       snap_head := match rest with | [] => 0%nat | x :: _ => x end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_20_0 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 20; snap_left := L; snap_head := 0;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 25; snap_left := 0 :: L;
       snap_head := match rest with | [] => 0%nat | x :: _ => x end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_21_1 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 21; snap_left := L; snap_head := 1;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 21; snap_left := 1 :: L;
       snap_head := match rest with | [] => 0%nat | x :: _ => x end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_21_0 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 21; snap_left := L; snap_head := 0;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 22; snap_left := match L with | [] => [] | _ :: r => r end;
       snap_head := match L with | [] => 0%nat | x :: _ => x end;
       snap_right := 1 :: rest;
       snap_base := (b - 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_22_1 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 22; snap_left := L; snap_head := 1;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 22; snap_left := match L with | [] => [] | _ :: r => r end;
       snap_head := match L with | [] => 0%nat | x :: _ => x end;
       snap_right := 0 :: rest;
       snap_base := (b - 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_22_3 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 22; snap_left := L; snap_head := 3;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 23; snap_left := match L with | [] => [] | _ :: r => r end;
       snap_head := match L with | [] => 0%nat | x :: _ => x end;
       snap_right := 0 :: rest;
       snap_base := (b - 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_23_4 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 23; snap_left := L; snap_head := 4;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 24; snap_left := 4 :: L;
       snap_head := match rest with | [] => 0%nat | x :: _ => x end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_24_0 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 24; snap_left := L; snap_head := 0;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 24; snap_left := 0 :: L;
       snap_head := match rest with | [] => 0%nat | x :: _ => x end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_24_1 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 24; snap_left := L; snap_head := 1;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 25; snap_left := 1 :: L;
       snap_head := match rest with | [] => 0%nat | x :: _ => x end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_25_0 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 25; snap_left := L; snap_head := 0;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 6; snap_left := match L with | [] => [] | _ :: r => r end;
       snap_head := match L with | [] => 0%nat | x :: _ => x end;
       snap_right := 0 :: rest;
       snap_base := (b - 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_25_2 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 25; snap_left := L; snap_head := 2;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 6; snap_left := match L with | [] => [] | _ :: r => r end;
       snap_head := match L with | [] => 0%nat | x :: _ => x end;
       snap_right := 2 :: rest;
       snap_base := (b - 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_25_4 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 25; snap_left := L; snap_head := 4;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 6; snap_left := match L with | [] => [] | _ :: r => r end;
       snap_head := match L with | [] => 0%nat | x :: _ => x end;
       snap_right := 4 :: rest;
       snap_base := (b - 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_6_4 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 6; snap_left := L; snap_head := 4;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 6; snap_left := match L with | [] => [] | _ :: r => r end;
       snap_head := match L with | [] => 0%nat | x :: _ => x end;
       snap_right := 5 :: rest;
       snap_base := (b - 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program.
  simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

(* ---------------------------------------------------------------------
   2. 段移动器在合并程序上的多步引理
   --------------------------------------------------------------------- *)

Lemma round_skip_right : forall k L b rest,
  Z.odd b = true ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 21; snap_left := L; snap_head := 1;
         snap_right := repeat 1 k ++ 0 :: rest; snap_base := b |})
    (encode_config
      {| snap_state := 22;
         snap_left := repeat 1 k ++ L;
         snap_head := 1;
         snap_right := 1 :: rest;
         snap_base := (b + 2 * Z.of_nat k)%Z |}).
Proof.
  induction k as [| k' IH]; intros L b rest Hodd.
  - cbn [app].
    assert (H1 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 21; snap_left := L; snap_head := 1;
           snap_right := 0 :: rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 21; snap_left := 1 :: L; snap_head := 0;
           snap_right := rest; snap_base := (b + 2)%Z |})).
    { apply round_rule_21_1. exact Hodd. }
    assert (H2 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 21; snap_left := 1 :: L; snap_head := 0;
           snap_right := rest; snap_base := (b + 2)%Z |}) =
      Some (encode_config
        {| snap_state := 22; snap_left := L; snap_head := 1;
           snap_right := 1 :: rest; snap_base := ((b + 2) - 2)%Z |})).
    { apply round_rule_21_0. exact (z_odd_add_two b Hodd). }
    econstructor; [exact H1|].
    econstructor; [exact H2|].
    replace ((b + 2) - 2)%Z with (b + 2 * Z.of_nat 0)%Z by ring.
    constructor.
  - cbn [app].
    assert (H1 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 21; snap_left := L; snap_head := 1;
           snap_right := 1 :: repeat 1 k' ++ 0 :: rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 21; snap_left := 1 :: L; snap_head := 1;
           snap_right := repeat 1 k' ++ 0 :: rest; snap_base := (b + 2)%Z |})).
    { apply round_rule_21_1. exact Hodd. }
    assert (Hrec := IH (1 :: L) (b + 2)%Z rest (z_odd_add_two b Hodd)).
    econstructor; [exact H1|].
    replace (b + 2 + 2 * Z.of_nat k')%Z
      with (b + 2 * Z.of_nat (S k'))%Z in Hrec by
      (rewrite Nat2Z.inj_succ; ring).
    rewrite repeat_app_cons in Hrec.
    cbn [app].
    exact Hrec.
Qed.

Lemma round_skip_left_bare : forall k L b rest,
  Z.odd b = true ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 22;
         snap_left := repeat 1 k ++ 3 :: 4 :: L;
         snap_head := 1;
         snap_right := rest; snap_base := b |})
    (encode_config
      {| snap_state := 23;
         snap_left := L;
         snap_head := 4;
         snap_right := repeat 0 (k + 2) ++ rest;
         snap_base := (b - 2 * Z.of_nat k - 4)%Z |}).
Proof.
  induction k as [| k' IH]; intros L b rest Hodd.
  - cbn [repeat app].
    assert (H1 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 22; snap_left := 3 :: 4 :: L;
           snap_head := 1; snap_right := rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 22; snap_left := 4 :: L;
           snap_head := 3; snap_right := 0 :: rest;
           snap_base := (b - 2)%Z |})).
    { apply round_rule_22_1. exact Hodd. }
    assert (H2 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 22; snap_left := 4 :: L;
           snap_head := 3; snap_right := 0 :: rest;
           snap_base := (b - 2)%Z |}) =
      Some (encode_config
        {| snap_state := 23; snap_left := L;
           snap_head := 4; snap_right := 0 :: 0 :: rest;
           snap_base := ((b - 2) - 2)%Z |})).
    { apply round_rule_22_3. exact (z_odd_sub_two b Hodd). }
    econstructor; [exact H1|].
    econstructor; [exact H2|].
    replace ((b - 2) - 2)%Z
      with (b - 2 * Z.of_nat 0 - 4)%Z by ring.
    replace (0 :: 0 :: rest)
      with (repeat 0 (0 + 2) ++ rest) by reflexivity.
    constructor.
  - cbn [repeat app].
    assert (H1 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 22;
           snap_left := 1 :: repeat 1 k' ++ 3 :: 4 :: L;
           snap_head := 1; snap_right := rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 22;
           snap_left := repeat 1 k' ++ 3 :: 4 :: L;
           snap_head := 1; snap_right := 0 :: rest;
           snap_base := (b - 2)%Z |})).
    { apply round_rule_22_1. exact Hodd. }
    assert (Hrec := IH L (b - 2)%Z (0 :: rest) (z_odd_sub_two b Hodd)).
    econstructor; [exact H1|].
    replace (b - 2 - 2 * Z.of_nat k' - 4)%Z
      with (b - 2 * Z.of_nat (S k') - 4)%Z in Hrec by
      (rewrite Nat2Z.inj_succ; ring).
    replace (repeat 0 (k' + 2) ++ 0 :: rest)
      with (repeat 0 (S k' + 2) ++ rest) in Hrec by
      (rewrite repeat_app_cons;
       assert (H : S k' + 2 = S (k' + 2)) by lia;
       rewrite H;
       cbn [repeat]; reflexivity).
    exact Hrec.
Qed.

Lemma round_skip_zeros : forall k L b rest,
  Z.odd b = true ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 24; snap_left := L; snap_head := 0;
         snap_right := repeat 0 k ++ 1 :: rest; snap_base := b |})
    (encode_config
      {| snap_state := 24;
         snap_left := repeat 0 (k + 1) ++ L;
         snap_head := 1;
         snap_right := rest;
         snap_base := (b + 2 * Z.of_nat (k + 1))%Z |}).
Proof.
  induction k as [| k' IH]; intros L b rest Hodd.
  - cbn [app].
    econstructor.
    + apply round_rule_24_0. exact Hodd.
    + constructor.
  - cbn [app].
    assert (H1 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 24; snap_left := L; snap_head := 0;
           snap_right := 0 :: repeat 0 k' ++ 1 :: rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 24; snap_left := 0 :: L; snap_head := 0;
           snap_right := repeat 0 k' ++ 1 :: rest; snap_base := (b + 2)%Z |})).
    { apply round_rule_24_0. exact Hodd. }
    assert (Hrec := IH (0 :: L) (b + 2)%Z rest (z_odd_add_two b Hodd)).
    econstructor; [exact H1|].
    replace (b + 2 + 2 * Z.of_nat (k' + 1))%Z
      with (b + 2 * Z.of_nat (S k' + 1))%Z in Hrec by
      (replace (S k' + 1) with (S (k' + 1)) by lia;
       rewrite Nat2Z.inj_succ; ring).
    rewrite repeat_app_cons in Hrec.
    cbn [app].
    exact Hrec.
Qed.

Lemma round_segment_one_bare : forall L b rest,
  Z.odd b = true ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 20; snap_left := 4 :: L; snap_head := 1;
         snap_right := 0 :: rest; snap_base := b |})
    (encode_config
      {| snap_state := 25;
         snap_left := 1 :: 0 :: 4 :: L;
         snap_head := match rest with
                      | [] => 0%nat
                      | a :: _ => a
                      end;
         snap_right := match rest with
                       | [] => []
                       | _ :: r => r
                       end;
         snap_base := (b + 4)%Z |}).
Proof.
  intros L b rest Hodd.
  assert (Ho1 : Z.odd (b + 2) = true) by (apply z_odd_add_two; exact Hodd).
  assert (Ho2 : Z.odd ((b + 2) - 2) = true) by (apply z_odd_sub_two; exact Ho1).
  assert (Ho3 : Z.odd (((b + 2) - 2) - 2) = true) by (apply z_odd_sub_two; exact Ho2).
  assert (Ho4 : Z.odd ((((b + 2) - 2) - 2) + 2) = true) by (apply z_odd_add_two; exact Ho3).
  assert (Ho5 : Z.odd (((((b + 2) - 2) - 2) + 2) + 2) = true) by (apply z_odd_add_two; exact Ho4).
  assert (H1 : graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 20; snap_left := 4 :: L; snap_head := 1;
         snap_right := 0 :: rest; snap_base := b |}) =
    Some (encode_config
      {| snap_state := 21; snap_left := 3 :: 4 :: L; snap_head := 0;
         snap_right := rest; snap_base := (b + 2)%Z |})).
  { apply round_rule_20_1. exact Hodd. }
  assert (H2 : graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 21; snap_left := 3 :: 4 :: L; snap_head := 0;
         snap_right := rest; snap_base := (b + 2)%Z |}) =
    Some (encode_config
      {| snap_state := 22; snap_left := 4 :: L; snap_head := 3;
         snap_right := 1 :: rest; snap_base := ((b + 2) - 2)%Z |})).
  { apply round_rule_21_0. exact Ho1. }
  assert (H3 : graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 22; snap_left := 4 :: L; snap_head := 3;
         snap_right := 1 :: rest; snap_base := ((b + 2) - 2)%Z |}) =
    Some (encode_config
      {| snap_state := 23; snap_left := L; snap_head := 4;
         snap_right := 0 :: 1 :: rest;
         snap_base := (((b + 2) - 2) - 2)%Z |})).
  { apply round_rule_22_3. exact Ho2. }
  assert (H4 : graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 23; snap_left := L; snap_head := 4;
         snap_right := 0 :: 1 :: rest;
         snap_base := (((b + 2) - 2) - 2)%Z |}) =
    Some (encode_config
      {| snap_state := 24; snap_left := 4 :: L; snap_head := 0;
         snap_right := 1 :: rest;
         snap_base := ((((b + 2) - 2) - 2) + 2)%Z |})).
  { apply round_rule_23_4. exact Ho3. }
  assert (H5 : graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 24; snap_left := 4 :: L; snap_head := 0;
         snap_right := 1 :: rest;
         snap_base := ((((b + 2) - 2) - 2) + 2)%Z |}) =
    Some (encode_config
      {| snap_state := 24; snap_left := 0 :: 4 :: L; snap_head := 1;
         snap_right := rest;
         snap_base := (((((b + 2) - 2) - 2) + 2) + 2)%Z |})).
  { apply round_rule_24_0. exact Ho4. }
  assert (H6 : graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 24; snap_left := 0 :: 4 :: L; snap_head := 1;
         snap_right := rest;
         snap_base := (((((b + 2) - 2) - 2) + 2) + 2)%Z |}) =
    Some (encode_config
      {| snap_state := 25; snap_left := 1 :: 0 :: 4 :: L;
         snap_head := match rest with
                      | [] => 0%nat
                      | a :: _ => a
                      end;
         snap_right := match rest with
                       | [] => []
                       | _ :: r => r
                       end;
         snap_base := ((((((b + 2) - 2) - 2) + 2) + 2) + 2)%Z |})).
  { apply round_rule_24_1. exact Ho5. }
  econstructor; [exact H1|].
  econstructor; [exact H2|].
  econstructor; [exact H3|].
  econstructor; [exact H4|].
  econstructor; [exact H5|].
  econstructor; [exact H6|].
  replace ((((((b + 2) - 2) - 2) + 2) + 2) + 2)%Z
    with (b + 4)%Z by ring.
  constructor.
Qed.

Lemma round_segment_succ_bare : forall k' L b rest,
  Z.odd b = true ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 20; snap_left := 4 :: L; snap_head := 1;
         snap_right := 1 :: repeat 1 k' ++ 0 :: rest; snap_base := b |})
    (encode_config
      {| snap_state := 25;
         snap_left := 1 :: repeat 0 (k' + 1 + 1) ++ 4 :: L;
         snap_head := match rest with
                      | [] => 0%nat
                      | a :: _ => a
                      end;
         snap_right := match rest with
                       | [] => []
                       | _ :: r => r
                       end;
         snap_base := (b + 2 * Z.of_nat k' + 6)%Z |}).
Proof.
  intros k' L b rest Hodd.
  assert (Ho1 : Z.odd (b + 2) = true) by (apply z_odd_add_two; exact Hodd).
  assert (Ho2 : Z.odd ((b + 2) + 2 * Z.of_nat k') = true)
    by (apply z_odd_add_two_n; exact Ho1).
  assert (H1 : graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 20; snap_left := 4 :: L; snap_head := 1;
         snap_right := 1 :: repeat 1 k' ++ 0 :: rest; snap_base := b |}) =
    Some (encode_config
      {| snap_state := 21; snap_left := 3 :: 4 :: L; snap_head := 1;
         snap_right := repeat 1 k' ++ 0 :: rest;
         snap_base := (b + 2)%Z |})).
  { apply round_rule_20_1. exact Hodd. }
  assert (H2 : graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 21; snap_left := 3 :: 4 :: L; snap_head := 1;
         snap_right := repeat 1 k' ++ 0 :: rest;
         snap_base := (b + 2)%Z |})
    (encode_config
      {| snap_state := 22;
         snap_left := repeat 1 k' ++ 3 :: 4 :: L; snap_head := 1;
         snap_right := 1 :: rest;
         snap_base := ((b + 2) + 2 * Z.of_nat k')%Z |})).
  { apply (round_skip_right k' (3 :: 4 :: L) (b + 2) rest). exact Ho1. }
  assert (H3 : graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 22;
         snap_left := repeat 1 k' ++ 3 :: 4 :: L; snap_head := 1;
         snap_right := 1 :: rest;
         snap_base := ((b + 2) + 2 * Z.of_nat k')%Z |})
    (encode_config
      {| snap_state := 23; snap_left := L; snap_head := 4;
         snap_right := repeat 0 (k' + 2) ++ 1 :: rest;
         snap_base := (((b + 2) + 2 * Z.of_nat k')
                       - 2 * Z.of_nat k' - 4)%Z |})).
  { apply (round_skip_left_bare k' L ((b + 2) + 2 * Z.of_nat k') (1 :: rest)).
    exact Ho2. }
  assert (Ho3 : Z.odd ((((b + 2) + 2 * Z.of_nat k')
                        - 2 * Z.of_nat k' - 4)) = true).
  { replace ((((b + 2) + 2 * Z.of_nat k')
              - 2 * Z.of_nat k' - 4))%Z with (b - 2)%Z by ring.
    exact (z_odd_sub_two b Hodd). }
  assert (H4 : graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 23; snap_left := L; snap_head := 4;
         snap_right := repeat 0 (k' + 2) ++ 1 :: rest;
         snap_base := (((b + 2) + 2 * Z.of_nat k')
                       - 2 * Z.of_nat k' - 4)%Z |}) =
    Some (encode_config
      {| snap_state := 24; snap_left := 4 :: L; snap_head := 0;
         snap_right := repeat 0 (k' + 1) ++ 1 :: rest;
         snap_base := ((((b + 2) + 2 * Z.of_nat k')
                        - 2 * Z.of_nat k' - 4) + 2)%Z |})).
  { replace (k' + 2) with (S (k' + 1)) by lia.
    cbn [repeat].
    apply (round_rule_23_4 L (0 :: repeat 0 (k' + 1) ++ 1 :: rest)
             ((((b + 2) + 2 * Z.of_nat k') - 2 * Z.of_nat k' - 4))).
    exact Ho3. }
  assert (Ho4 : Z.odd (((((b + 2) + 2 * Z.of_nat k')
                         - 2 * Z.of_nat k' - 4) + 2)) = true).
  { replace (((((b + 2) + 2 * Z.of_nat k')
               - 2 * Z.of_nat k' - 4) + 2))%Z with b by ring.
    exact Hodd. }
  assert (H5 : graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 24; snap_left := 4 :: L; snap_head := 0;
         snap_right := repeat 0 (k' + 1) ++ 1 :: rest;
         snap_base := ((((b + 2) + 2 * Z.of_nat k')
                        - 2 * Z.of_nat k' - 4) + 2)%Z |})
    (encode_config
      {| snap_state := 24;
         snap_left := repeat 0 (k' + 1 + 1) ++ 4 :: L; snap_head := 1;
         snap_right := rest;
         snap_base := (((((b + 2) + 2 * Z.of_nat k')
                         - 2 * Z.of_nat k' - 4) + 2)
                       + 2 * Z.of_nat (k' + 1 + 1))%Z |})).
  { apply (round_skip_zeros (k' + 1) (4 :: L)
             (((((b + 2) + 2 * Z.of_nat k')
                - 2 * Z.of_nat k' - 4) + 2)) rest).
    exact Ho4. }
  assert (Ho5 : Z.odd ((((((b + 2) + 2 * Z.of_nat k')
                          - 2 * Z.of_nat k' - 4) + 2)
                        + 2 * Z.of_nat (k' + 1 + 1))) = true).
  { replace ((((((b + 2) + 2 * Z.of_nat k')
                - 2 * Z.of_nat k' - 4) + 2)
              + 2 * Z.of_nat (k' + 1 + 1)))%Z
      with (b + 2 * Z.of_nat (k' + 1 + 1))%Z by ring.
    apply z_odd_add_two_n. exact Hodd. }
  assert (H6 : graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 24;
         snap_left := repeat 0 (k' + 1 + 1) ++ 4 :: L; snap_head := 1;
         snap_right := rest;
         snap_base := (((((b + 2) + 2 * Z.of_nat k')
                         - 2 * Z.of_nat k' - 4) + 2)
                       + 2 * Z.of_nat (k' + 1 + 1))%Z |}) =
    Some (encode_config
      {| snap_state := 25;
         snap_left := 1 :: repeat 0 (k' + 1 + 1) ++ 4 :: L;
         snap_head := match rest with
                      | [] => 0%nat
                      | a :: _ => a
                      end;
         snap_right := match rest with
                       | [] => []
                       | _ :: r => r
                       end;
         snap_base := ((((((b + 2) + 2 * Z.of_nat k')
                          - 2 * Z.of_nat k' - 4) + 2)
                        + 2 * Z.of_nat (k' + 1 + 1)) + 2)%Z |})).
  { apply (round_rule_24_1 (repeat 0 (k' + 1 + 1) ++ 4 :: L) rest
             (((((b + 2) + 2 * Z.of_nat k')
                - 2 * Z.of_nat k' - 4) + 2)
              + 2 * Z.of_nat (k' + 1 + 1))).
    exact Ho5. }
  econstructor; [exact H1|].
  eapply graph_steps_trans; [exact H2|].
  eapply graph_steps_trans; [exact H3|].
  econstructor; [exact H4|].
  eapply graph_steps_trans; [exact H5|].
  econstructor; [exact H6|].
  replace ((((((((b + 2) + 2 * Z.of_nat k') - 2 * Z.of_nat k') - 4) + 2) + 2 * Z.of_nat (k' + 1 + 1)) + 2))%Z
    with (b + 2 * Z.of_nat k' + 6)%Z by
    (rewrite (Nat2Z.inj_add (k' + 1) 1);
     rewrite (Nat2Z.inj_add k' 1); ring).
  constructor.
Qed.


(* ---------------------------------------------------------------------
   3. 计数器读取、递减、跳段在合并程序上的移植
   --------------------------------------------------------------------- *)

Lemma round_skip_steps : forall k L b rest,
  Z.odd b = true ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 1; snap_left := L; snap_head := 1;
         snap_right := repeat 1 k ++ 0 :: rest; snap_base := b |})
    (encode_config
      {| snap_state := 1;
         snap_left := repeat 1 (k + 1) ++ L;
         snap_head := 0;
         snap_right := rest;
         snap_base := (b + 2 * Z.of_nat (k + 1))%Z |}).
Proof.
  induction k as [| k' IH]; intros L b rest Hodd.
  - cbn [repeat app].
    econstructor.
    + apply round_rule_1_1. exact Hodd.
    + constructor.
  - cbn [repeat app].
    assert (H1 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 1; snap_left := L; snap_head := 1;
           snap_right := 1 :: repeat 1 k' ++ 0 :: rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 1; snap_left := 1 :: L; snap_head := 1;
           snap_right := repeat 1 k' ++ 0 :: rest; snap_base := (b + 2)%Z |})).
    { apply round_rule_1_1. exact Hodd. }
    assert (Hrec := IH (1 :: L) (b + 2)%Z rest (z_odd_add_two b Hodd)).
    econstructor; [exact H1|].
    replace (S k' + 1) with (S (k' + 1)) in * by lia.
    replace (b + 2 + 2 * Z.of_nat (k' + 1))%Z
      with (b + 2 * Z.of_nat (S (k' + 1)))%Z in Hrec by
      (cbn [Nat.add]; rewrite Nat2Z.inj_succ; ring).
    rewrite repeat_app_cons in Hrec.
    cbn [repeat app].
    exact Hrec.
Qed.

Lemma round_count_steps : forall m L b rest,
  Z.odd b = true ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 1; snap_left := L; snap_head := 0;
         snap_right := repeat 1 m ++ 0 :: 2 :: rest; snap_base := b |})
    (encode_config
      {| snap_state := 2;
         snap_left := repeat 1 m ++ 0 :: L;
         snap_head := 0;
         snap_right := 2 :: rest;
         snap_base := (b + 2 * Z.of_nat m + 2)%Z |}).
Proof.
  destruct m as [| k]; intros L b rest Hodd.
  - cbn [repeat app].
    assert (H1 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 1; snap_left := L; snap_head := 0;
           snap_right := 0 :: 2 :: rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 1; snap_left := 0 :: L; snap_head := 0;
           snap_right := 2 :: rest; snap_base := (b + 2)%Z |})).
    { apply round_rule_1_0. exact Hodd. }
    assert (H2 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 1; snap_left := 0 :: L; snap_head := 0;
           snap_right := 2 :: rest; snap_base := (b + 2)%Z |}) =
      Some (encode_config
        {| snap_state := 1; snap_left := 0 :: 0 :: L; snap_head := 2;
           snap_right := rest; snap_base := ((b + 2) + 2)%Z |})).
    { apply round_rule_1_0. exact (z_odd_add_two b Hodd). }
    assert (H3 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 1; snap_left := 0 :: 0 :: L; snap_head := 2;
           snap_right := rest; snap_base := ((b + 2) + 2)%Z |}) =
      Some (encode_config
        {| snap_state := 2; snap_left := 0 :: L; snap_head := 0;
           snap_right := 2 :: rest; snap_base := (((b + 2) + 2) - 2)%Z |})).
    { apply round_rule_1_2.
      exact (z_odd_add_two (b + 2) (z_odd_add_two b Hodd)). }
    econstructor; [exact H1|].
    econstructor; [exact H2|].
    econstructor; [exact H3|].
    replace (((b + 2) + 2) - 2)%Z with (b + 2)%Z by ring.
    replace (b + 2)%Z
      with (b + 2 * Z.of_nat 0 + 2)%Z by (simpl; ring).
    constructor.
  - cbn [repeat app].
    assert (H1 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 1; snap_left := L; snap_head := 0;
           snap_right := 1 :: repeat 1 k ++ 0 :: 2 :: rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 1; snap_left := 0 :: L; snap_head := 1;
           snap_right := repeat 1 k ++ 0 :: 2 :: rest; snap_base := (b + 2)%Z |})).
    { apply round_rule_1_0. exact Hodd. }
    assert (H2 := round_skip_steps k (0 :: L) (b + 2)%Z (2 :: rest)
                     (z_odd_add_two b Hodd)).
    assert (H3 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 1;
           snap_left := repeat 1 (k + 1) ++ 0 :: L; snap_head := 0;
           snap_right := 2 :: rest;
           snap_base := (b + 2 + 2 * Z.of_nat (k + 1))%Z |}) =
      Some (encode_config
        {| snap_state := 1;
           snap_left := 0 :: repeat 1 (k + 1) ++ 0 :: L; snap_head := 2;
           snap_right := rest;
           snap_base := (b + 2 + 2 * Z.of_nat (k + 1) + 2)%Z |})).
    { apply round_rule_1_0.
      apply z_odd_add_two_mul. exact Hodd. }
    assert (H4 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 1;
           snap_left := 0 :: repeat 1 (k + 1) ++ 0 :: L; snap_head := 2;
           snap_right := rest;
           snap_base := (b + 2 + 2 * Z.of_nat (k + 1) + 2)%Z |}) =
      Some (encode_config
        {| snap_state := 2;
           snap_left := repeat 1 (k + 1) ++ 0 :: L; snap_head := 0;
           snap_right := 2 :: rest;
           snap_base := ((b + 2 + 2 * Z.of_nat (k + 1) + 2) - 2)%Z |})).
    { apply round_rule_1_2.
      apply z_odd_add_two.
      apply z_odd_add_two_mul. exact Hodd. }
    econstructor; [exact H1|].
    eapply graph_steps_trans; [exact H2|].
    econstructor; [exact H3|].
    econstructor; [exact H4|].
    replace ((b + 2 + 2 * Z.of_nat (k + 1) + 2) - 2)%Z
      with (b + 2 * Z.of_nat (S k) + 2)%Z by
      (rewrite Nat2Z.inj_succ; lia).
    replace (k + 1) with (S k) by lia.
    cbn [repeat app].
    constructor.
Qed.

Lemma round_dec_steps_nonempty : forall k L b rest,
  Z.odd b = true ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 2;
         snap_left := repeat 1 (S k) ++ 0 :: L; snap_head := 0;
         snap_right := 2 :: rest; snap_base := b |})
    (encode_config
      {| snap_state := 20;
         snap_left := 2 :: 0 :: 0 :: repeat 1 k ++ 0 :: L;
         snap_head := match rest with
                      | [] => 0%nat
                      | a :: _ => a
                      end;
         snap_right := match rest with
                       | [] => []
                       | _ :: r => r
                       end;
         snap_base := (b + 4)%Z |}).
Proof.
  intros k L b rest Hodd.
  assert (H1 : graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 2;
         snap_left := repeat 1 (S k) ++ 0 :: L; snap_head := 0;
         snap_right := 2 :: rest; snap_base := b |}) =
    Some (encode_config
      {| snap_state := 2;
         snap_left := repeat 1 k ++ 0 :: L; snap_head := 1;
         snap_right := 0 :: 2 :: rest; snap_base := (b - 2)%Z |})).
  { apply round_rule_2_0. exact Hodd. }
  assert (H2 : graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 2;
         snap_left := repeat 1 k ++ 0 :: L; snap_head := 1;
         snap_right := 0 :: 2 :: rest; snap_base := (b - 2)%Z |}) =
    Some (encode_config
      {| snap_state := 3;
         snap_left := 0 :: repeat 1 k ++ 0 :: L; snap_head := 0;
         snap_right := 2 :: rest; snap_base := ((b - 2) + 2)%Z |})).
  { apply round_rule_2_1. exact (z_odd_sub_two b Hodd). }
  assert (H3 : graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 3;
         snap_left := 0 :: repeat 1 k ++ 0 :: L; snap_head := 0;
         snap_right := 2 :: rest; snap_base := ((b - 2) + 2)%Z |}) =
    Some (encode_config
      {| snap_state := 3;
         snap_left := 0 :: 0 :: repeat 1 k ++ 0 :: L; snap_head := 2;
         snap_right := rest; snap_base := (((b - 2) + 2) + 2)%Z |})).
  { apply round_rule_3_0.
    replace ((b - 2) + 2)%Z with b by ring.
    exact Hodd. }
  assert (H4 : graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 3;
         snap_left := 0 :: 0 :: repeat 1 k ++ 0 :: L; snap_head := 2;
         snap_right := rest; snap_base := (((b - 2) + 2) + 2)%Z |}) =
    Some (encode_config
      {| snap_state := 20;
         snap_left := 2 :: 0 :: 0 :: repeat 1 k ++ 0 :: L;
         snap_head := match rest with
                      | [] => 0%nat
                      | a :: _ => a
                      end;
         snap_right := match rest with
                       | [] => []
                       | _ :: r => r
                       end;
         snap_base := ((((b - 2) + 2) + 2) + 2)%Z |})).
  { apply round_rule_3_2.
    replace (((b - 2) + 2) + 2)%Z with (b + 2)%Z by ring.
    apply z_odd_add_two. exact Hodd. }
  econstructor; [exact H1|].
  econstructor; [exact H2|].
  econstructor; [exact H3|].
  econstructor; [exact H4|].
  replace ((((b - 2) + 2) + 2) + 2)%Z with (b + 4)%Z by ring.
  constructor.
Qed.

Lemma round_dec_steps_empty : forall L' b rest,
  Z.odd b = true ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 2; snap_left := 0 :: 2 :: L'; snap_head := 0;
         snap_right := 2 :: rest; snap_base := b |})
    (encode_config
      {| snap_state := 10; snap_left := 2 :: L'; snap_head := 0;
         snap_right := 0 :: 2 :: rest; snap_base := (b - 2)%Z |}).
Proof.
  intros L' b rest Hodd.
  assert (H1 : graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 2; snap_left := 0 :: 2 :: L'; snap_head := 0;
         snap_right := 2 :: rest; snap_base := b |}) =
    Some (encode_config
      {| snap_state := 2; snap_left := 2 :: L'; snap_head := 0;
         snap_right := 0 :: 2 :: rest; snap_base := (b - 2)%Z |})).
  { apply round_rule_2_0. exact Hodd. }
  assert (H2 : graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 2; snap_left := 2 :: L'; snap_head := 0;
         snap_right := 0 :: 2 :: rest; snap_base := (b - 2)%Z |}) =
    Some (encode_config
      {| snap_state := 2; snap_left := L'; snap_head := 2;
         snap_right := 0 :: 0 :: 2 :: rest; snap_base := ((b - 2) - 2)%Z |})).
  { apply round_rule_2_0. exact (z_odd_sub_two b Hodd). }
  assert (H3 : graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 2; snap_left := L'; snap_head := 2;
         snap_right := 0 :: 0 :: 2 :: rest; snap_base := ((b - 2) - 2)%Z |}) =
    Some (encode_config
      {| snap_state := 10; snap_left := 2 :: L'; snap_head := 0;
         snap_right := 0 :: 2 :: rest; snap_base := (((b - 2) - 2) + 2)%Z |})).
  { apply round_rule_2_2.
    exact (z_odd_sub_two (b - 2) (z_odd_sub_two b Hodd)). }
  econstructor; [exact H1|].
  econstructor; [exact H2|].
  econstructor; [exact H3|].
  replace (((b - 2) - 2) + 2)%Z with (b - 2)%Z by ring.
  constructor.
Qed.


(* ---------------------------------------------------------------------
   4. 一轮：计数器递减 + 搬一个段（终点状态 25，回程单独处理）
   --------------------------------------------------------------------- *)

Lemma round_segment_steps : forall k n L b rest,
  Z.odd b = true ->
  1 <= k ->
  1 <= n ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 0; snap_left := L; snap_head := 2;
         snap_right := 0 :: repeat 1 k ++ 0 :: 2 ::
                        4 :: repeat 1 n ++ 0 :: rest;
         snap_base := b |})
    (encode_config
      {| snap_state := 25;
         snap_left := 1 :: repeat 0 n ++ 4 :: 2 :: 0 :: 0 ::
                      repeat 1 (k - 1) ++ 0 :: 2 :: L;
         snap_head := match rest with
                      | [] => 0%nat
                      | a :: _ => a
                      end;
         snap_right := match rest with
                       | [] => []
                       | _ :: r => r
                       end;
         snap_base := (b + 2 * Z.of_nat k + 2 * Z.of_nat n + 12)%Z |}).
Proof.
  intros k n L b rest Hodd Hk Hn.
  destruct n as [| n']; [exfalso; lia|].
  assert (Hodd1 : Z.odd (b + 2) = true) by (apply z_odd_add_two; exact Hodd).
  assert (Hodd2 : Z.odd ((b + 2) + 2 * Z.of_nat k + 2) = true).
  { replace ((b + 2) + 2 * Z.of_nat k + 2)%Z
      with (b + 2 * Z.of_nat (k + 2))%Z by
      (rewrite Nat2Z.inj_add; ring).
    apply z_odd_add_two_n. exact Hodd. }
  assert (Hodd3 : Z.odd (((b + 2) + 2 * Z.of_nat k + 2) + 4) = true).
  { replace ((((b + 2) + 2 * Z.of_nat k + 2) + 4))%Z
      with (b + 2 * Z.of_nat (k + 4))%Z by
      (rewrite Nat2Z.inj_add; ring).
    apply z_odd_add_two_n. exact Hodd. }
  assert (Hodd4 : Z.odd ((((b + 2) + 2 * Z.of_nat k + 2) + 4) + 2) = true).
  { replace (((((b + 2) + 2 * Z.of_nat k + 2) + 4) + 2))%Z
      with (b + 2 * Z.of_nat (k + 5))%Z by
      (rewrite Nat2Z.inj_add; ring).
    apply z_odd_add_two_n. exact Hodd. }
  assert (H1 : graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 0; snap_left := L; snap_head := 2;
         snap_right := 0 :: repeat 1 k ++ 0 :: 2 ::
                        4 :: repeat 1 (S n') ++ 0 :: rest;
         snap_base := b |}) =
    Some (encode_config
      {| snap_state := 1; snap_left := 2 :: L; snap_head := 0;
         snap_right := repeat 1 k ++ 0 :: 2 ::
                        4 :: repeat 1 (S n') ++ 0 :: rest;
         snap_base := (b + 2)%Z |})).
  { apply round_rule_0_2. exact Hodd. }
  assert (H2 : graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 1; snap_left := 2 :: L; snap_head := 0;
         snap_right := repeat 1 k ++ 0 :: 2 ::
                        4 :: repeat 1 (S n') ++ 0 :: rest;
         snap_base := (b + 2)%Z |})
    (encode_config
      {| snap_state := 2;
         snap_left := repeat 1 k ++ 0 :: 2 :: L; snap_head := 0;
         snap_right := 2 :: 4 :: repeat 1 (S n') ++ 0 :: rest;
         snap_base := ((b + 2) + 2 * Z.of_nat k + 2)%Z |})).
  { apply (round_count_steps k (2 :: L) (b + 2)
             (4 :: repeat 1 (S n') ++ 0 :: rest) Hodd1). }
  assert (H3 : graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 2;
         snap_left := repeat 1 k ++ 0 :: 2 :: L; snap_head := 0;
         snap_right := 2 :: 4 :: repeat 1 (S n') ++ 0 :: rest;
         snap_base := ((b + 2) + 2 * Z.of_nat k + 2)%Z |})
    (encode_config
      {| snap_state := 20;
         snap_left := 2 :: 0 :: 0 :: repeat 1 (k - 1) ++ 0 :: 2 :: L;
         snap_head := 4;
         snap_right := repeat 1 (S n') ++ 0 :: rest;
         snap_base := (((b + 2) + 2 * Z.of_nat k + 2) + 4)%Z |})).
  { replace (repeat 1 k) with (repeat 1 (S (k - 1))) by
      (apply f_equal; lia).
    apply (round_dec_steps_nonempty (k - 1) (2 :: L)
             (((b + 2) + 2 * Z.of_nat k + 2)%Z)
             (4 :: repeat 1 (S n') ++ 0 :: rest) Hodd2). }
  assert (H4 : graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 20;
         snap_left := 2 :: 0 :: 0 :: repeat 1 (k - 1) ++ 0 :: 2 :: L;
         snap_head := 4;
         snap_right := repeat 1 (S n') ++ 0 :: rest;
         snap_base := (((b + 2) + 2 * Z.of_nat k + 2) + 4)%Z |}) =
    Some (encode_config
      {| snap_state := 20;
         snap_left := 4 :: 2 :: 0 :: 0 :: repeat 1 (k - 1) ++ 0 :: 2 :: L;
         snap_head := 1;
         snap_right := repeat 1 n' ++ 0 :: rest;
         snap_base := ((((b + 2) + 2 * Z.of_nat k + 2) + 4) + 2)%Z |})).
  { cbn [repeat].
    apply (round_rule_20_4
             (2 :: 0 :: 0 :: repeat 1 (k - 1) ++ 0 :: 2 :: L)
             (1 :: repeat 1 n' ++ 0 :: rest)
             ((((b + 2) + 2 * Z.of_nat k + 2) + 4)%Z)).
    exact Hodd3. }
  destruct n' as [| n''].
  - (* 段长 1 *)
    cbn [repeat].
    assert (H5 : graph_steps unary_cycle_segment_program
      (encode_config
        {| snap_state := 20;
           snap_left := 4 :: 2 :: 0 :: 0 :: repeat 1 (k - 1) ++ 0 :: 2 :: L;
           snap_head := 1;
           snap_right := 0 :: rest;
           snap_base := (((((b + 2) + 2 * Z.of_nat k + 2) + 4) + 2))%Z |})
      (encode_config
        {| snap_state := 25;
           snap_left := 1 :: 0 :: 4 :: 2 :: 0 :: 0 ::
                        repeat 1 (k - 1) ++ 0 :: 2 :: L;
           snap_head := match rest with
                        | [] => 0%nat
                        | a :: _ => a
                        end;
           snap_right := match rest with
                         | [] => []
                         | _ :: r => r
                         end;
           snap_base := ((((((b + 2) + 2 * Z.of_nat k + 2) + 4) + 2)) + 4)%Z |})).
    { apply (round_segment_one_bare
               (2 :: 0 :: 0 :: repeat 1 (k - 1) ++ 0 :: 2 :: L)
               (((((b + 2) + 2 * Z.of_nat k + 2) + 4) + 2)%Z) rest).
      exact Hodd4. }
    econstructor; [exact H1|].
    eapply graph_steps_trans; [exact H2|].
    eapply graph_steps_trans; [exact H3|].
    econstructor; [exact H4|].
    eapply graph_steps_trans; [exact H5|].
    replace (((((((b + 2) + 2 * Z.of_nat k + 2) + 4) + 2)) + 4)%Z)
      with (b + 2 * Z.of_nat k + 2 * Z.of_nat 1 + 12)%Z by ring.
    constructor.
  - (* 段长 >= 2 *)
    cbn [repeat].
    assert (H5 : graph_steps unary_cycle_segment_program
      (encode_config
        {| snap_state := 20;
           snap_left := 4 :: 2 :: 0 :: 0 :: repeat 1 (k - 1) ++ 0 :: 2 :: L;
           snap_head := 1;
           snap_right := 1 :: repeat 1 n'' ++ 0 :: rest;
           snap_base := (((((b + 2) + 2 * Z.of_nat k + 2) + 4) + 2))%Z |})
      (encode_config
        {| snap_state := 25;
           snap_left := 1 :: repeat 0 (n'' + 1 + 1) ++ 4
                        :: 2 :: 0 :: 0 :: repeat 1 (k - 1) ++ 0 :: 2 :: L;
           snap_head := match rest with
                        | [] => 0%nat
                        | a :: _ => a
                        end;
           snap_right := match rest with
                         | [] => []
                         | _ :: r => r
                         end;
           snap_base := ((((((b + 2) + 2 * Z.of_nat k + 2) + 4) + 2))
                         + 2 * Z.of_nat n'' + 6)%Z |})).
    { apply (round_segment_succ_bare n''
               (2 :: 0 :: 0 :: repeat 1 (k - 1) ++ 0 :: 2 :: L)
               (((((b + 2) + 2 * Z.of_nat k + 2) + 4) + 2)%Z) rest).
      exact Hodd4. }
    econstructor; [exact H1|].
    eapply graph_steps_trans; [exact H2|].
    eapply graph_steps_trans; [exact H3|].
    econstructor; [exact H4|].
    eapply graph_steps_trans; [exact H5|].
    replace (n'' + 1 + 1) with (S (S n'')) by lia.
    replace (((((((b + 2) + 2 * Z.of_nat k + 2) + 4) + 2)
              + 2 * Z.of_nat n'') + 6)%Z)
      with (b + 2 * Z.of_nat k + 2 * Z.of_nat (S (S n'')) + 12)%Z by
      (rewrite !Nat2Z.inj_succ; ring).
    constructor.
Qed.

(* ---------------------------------------------------------------------
   5. 回程左跳：状态 6 跳过段映射，状态 7 跳过计数器区域
   --------------------------------------------------------------------- *)





Lemma round_skip_left7 : forall x xs L rest b,
  (forall y, In y (x :: xs) -> y = 0%nat \/ y = 1%nat) ->
  Z.odd b = true ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 7; snap_left := xs ++ 2 :: L; snap_head := x;
         snap_right := rest; snap_base := b |})
    (encode_config
      {| snap_state := 8;
         snap_left := match L with [] => [] | _ :: r => r end;
         snap_head := match L with [] => 0%nat | a :: _ => a end;
         snap_right := 2 :: rev (x :: xs) ++ rest;
         snap_base := (b - 2 * Z.of_nat (length (x :: xs) + 1))%Z |}).
Proof.
  intros x xs.
  revert x.
  induction xs as [| y ys IH]; intros x L rest b Hin Hodd.
  - cbn [rev app].
    assert (Hx : x = 0%nat \/ x = 1%nat).
    { apply Hin. left. reflexivity. }
    destruct Hx as [-> | ->].
    + (* x = 0 *)
      assert (H1 : graph_step unary_cycle_segment_program
        (encode_config
          {| snap_state := 7; snap_left := 2 :: L; snap_head := 0;
             snap_right := rest; snap_base := b |}) =
        Some (encode_config
          {| snap_state := 7; snap_left := L; snap_head := 2%nat;
             snap_right := 0 :: rest; snap_base := (b - 2)%Z |})).
      { apply round_rule_7_0. exact Hodd. }
      assert (H2 : graph_step unary_cycle_segment_program
        (encode_config
          {| snap_state := 7; snap_left := L; snap_head := 2%nat;
             snap_right := 0 :: rest; snap_base := (b - 2)%Z |}) =
        Some (encode_config
          {| snap_state := 8;
             snap_left := match L with [] => [] | _ :: r => r end;
             snap_head := match L with [] => 0%nat | a :: _ => a end;
             snap_right := 2 :: 0 :: rest;
             snap_base := ((b - 2) - 2)%Z |})).
      { apply round_rule_7_2. apply z_odd_sub_two. exact Hodd. }
      econstructor; [exact H1|].
      econstructor; [exact H2|].
      replace ((b - 2) - 2)%Z
        with (b - 2 * Z.of_nat (length (0 :: []) + 1))%Z by
        (cbn [length]; replace (Z.of_nat 2) with 2%Z by reflexivity; lia).
      constructor.
    + (* x = 1 *)
      assert (H1 : graph_step unary_cycle_segment_program
        (encode_config
          {| snap_state := 7; snap_left := 2 :: L; snap_head := 1;
             snap_right := rest; snap_base := b |}) =
        Some (encode_config
          {| snap_state := 7; snap_left := L; snap_head := 2%nat;
             snap_right := 1 :: rest; snap_base := (b - 2)%Z |})).
      { apply round_rule_7_1. exact Hodd. }
      assert (H2 : graph_step unary_cycle_segment_program
        (encode_config
          {| snap_state := 7; snap_left := L; snap_head := 2%nat;
             snap_right := 1 :: rest; snap_base := (b - 2)%Z |}) =
        Some (encode_config
          {| snap_state := 8;
             snap_left := match L with [] => [] | _ :: r => r end;
             snap_head := match L with [] => 0%nat | a :: _ => a end;
             snap_right := 2 :: 1 :: rest;
             snap_base := ((b - 2) - 2)%Z |})).
      { apply round_rule_7_2. apply z_odd_sub_two. exact Hodd. }
      econstructor; [exact H1|].
      econstructor; [exact H2|].
      replace ((b - 2) - 2)%Z
        with (b - 2 * Z.of_nat (length (1 :: []) + 1))%Z by
        (cbn [length]; replace (Z.of_nat 2) with 2%Z by reflexivity; lia).
      constructor.
  - cbn [rev app].
    assert (Hx : x = 0%nat \/ x = 1%nat).
    { apply Hin. left. reflexivity. }
    destruct Hx as [-> | ->].
    + (* x = 0 *)
      assert (H1 : graph_step unary_cycle_segment_program
        (encode_config
          {| snap_state := 7; snap_left := y :: ys ++ 2 :: L;
             snap_head := 0; snap_right := rest; snap_base := b |}) =
        Some (encode_config
          {| snap_state := 7; snap_left := ys ++ 2 :: L;
             snap_head := y; snap_right := 0 :: rest;
             snap_base := (b - 2)%Z |})).
      { apply round_rule_7_0. exact Hodd. }
      assert (Hrec := IH y L (0 :: rest) (b - 2)%Z
        (fun z Hz => Hin z (or_intror Hz)) (z_odd_sub_two b Hodd)).
      econstructor; [exact H1|].
      replace (2 :: rev (y :: ys) ++ 0 :: rest)
        with (2 :: rev (0%nat :: y :: ys) ++ rest) in Hrec by
        (cbn [rev]; rewrite <- app_assoc; cbn [app]; reflexivity).
      replace ((b - 2) - 2 * Z.of_nat (length (y :: ys) + 1))%Z
        with (b - 2 * Z.of_nat (length (0%nat :: y :: ys) + 1))%Z in Hrec by
        (cbn [length Nat.add]; rewrite !Nat2Z.inj_succ; ring).
      exact Hrec.
    + (* x = 1 *)
      assert (H1 : graph_step unary_cycle_segment_program
        (encode_config
          {| snap_state := 7; snap_left := y :: ys ++ 2 :: L;
             snap_head := 1; snap_right := rest; snap_base := b |}) =
        Some (encode_config
          {| snap_state := 7; snap_left := ys ++ 2 :: L;
             snap_head := y; snap_right := 1 :: rest;
             snap_base := (b - 2)%Z |})).
      { apply round_rule_7_1. exact Hodd. }
      assert (Hrec := IH y L (1 :: rest) (b - 2)%Z
        (fun z Hz => Hin z (or_intror Hz)) (z_odd_sub_two b Hodd)).
      econstructor; [exact H1|].
      replace (2 :: rev (y :: ys) ++ 1 :: rest)
        with (2 :: rev (1%nat :: y :: ys) ++ rest) in Hrec by
        (cbn [rev]; rewrite <- app_assoc; cbn [app]; reflexivity).
      replace ((b - 2) - 2 * Z.of_nat (length (y :: ys) + 1))%Z
        with (b - 2 * Z.of_nat (length (1%nat :: y :: ys) + 1))%Z in Hrec by
        (cbn [length Nat.add]; rewrite !Nat2Z.inj_succ; ring).
      exact Hrec.
Qed.

(* ---------------------------------------------------------------------
   6. 状态 1 跳过任意多个 0（递减累积的 0 与终止 0 一起跳过）
   --------------------------------------------------------------------- *)

Lemma round_skip_zeros_state1 : forall j L rest b,
  Z.odd b = true ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 1; snap_left := L; snap_head := 0;
         snap_right := repeat 0 j ++ rest; snap_base := b |})
    (encode_config
      {| snap_state := 1;
         snap_left := repeat 0 (S j) ++ L;
         snap_head := match rest with [] => 0%nat | a :: _ => a end;
         snap_right := match rest with [] => [] | _ :: r => r end;
         snap_base := (b + 2 * Z.of_nat (S j))%Z |}).
Proof.
  induction j as [| j' IH]; intros L rest b Hodd.
  - cbn [repeat].
    eapply graph_steps_one.
    apply round_rule_1_0. exact Hodd.
  - cbn [repeat].
    assert (H1 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 1; snap_left := L; snap_head := 0;
           snap_right := 0 :: repeat 0 j' ++ rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 1; snap_left := 0 :: L; snap_head := 0;
           snap_right := repeat 0 j' ++ rest;
           snap_base := (b + 2)%Z |})).
    { apply round_rule_1_0. exact Hodd. }
    assert (Hrec := IH (0 :: L) rest (b + 2)%Z (z_odd_add_two b Hodd)).
    econstructor; [exact H1|].
    replace (b + 2 + 2 * Z.of_nat (S j'))%Z
      with (b + 2 * Z.of_nat (S (S j')))%Z in Hrec by
      (rewrite !Nat2Z.inj_succ; ring).
    rewrite repeat_app_cons in Hrec.
    cbn [repeat app].
    exact Hrec.
Qed.

(* ---------------------------------------------------------------------
   7. 递减侧的 0 跳过：状态 2 左跳、状态 3 右跳
   --------------------------------------------------------------------- *)

Lemma round_skip_zeros_left2 : forall j L rest b,
  Z.odd b = true ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 2; snap_left := repeat 0 j ++ L; snap_head := 0;
         snap_right := rest; snap_base := b |})
    (encode_config
      {| snap_state := 2; snap_left := match L with [] => [] | _ :: r => r end;
         snap_head := match L with [] => 0%nat | a :: _ => a end;
         snap_right := repeat 0 (S j) ++ rest;
         snap_base := (b - 2 * Z.of_nat (S j))%Z |}).
Proof.
  induction j as [| j' IH]; intros L rest b Hodd.
  - cbn [repeat].
    eapply graph_steps_one.
    apply round_rule_2_0. exact Hodd.
  - cbn [repeat].
    assert (H1 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 2; snap_left := 0 :: repeat 0 j' ++ L;
           snap_head := 0; snap_right := rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 2; snap_left := repeat 0 j' ++ L;
           snap_head := 0; snap_right := 0 :: rest;
           snap_base := (b - 2)%Z |})).
    { apply round_rule_2_0. exact Hodd. }
    assert (Hrec := IH L (0 :: rest) (b - 2)%Z (z_odd_sub_two b Hodd)).
    econstructor; [exact H1|].
    replace (b - 2 - 2 * Z.of_nat (S j'))%Z
      with (b - 2 * Z.of_nat (S (S j')))%Z in Hrec by
      (rewrite !Nat2Z.inj_succ; ring).
    rewrite repeat_app_cons in Hrec.
    cbn [repeat app].
    exact Hrec.
Qed.

Lemma round_skip_zeros_state3 : forall j L rest b,
  Z.odd b = true ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 3; snap_left := L; snap_head := 0;
         snap_right := repeat 0 j ++ rest; snap_base := b |})
    (encode_config
      {| snap_state := 3;
         snap_left := repeat 0 (S j) ++ L;
         snap_head := match rest with [] => 0%nat | a :: _ => a end;
         snap_right := match rest with [] => [] | _ :: r => r end;
         snap_base := (b + 2 * Z.of_nat (S j))%Z |}).
Proof.
  induction j as [| j' IH]; intros L rest b Hodd.
  - cbn [repeat].
    eapply graph_steps_one.
    apply round_rule_3_0. exact Hodd.
  - cbn [repeat].
    assert (H1 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 3; snap_left := L; snap_head := 0;
           snap_right := 0 :: repeat 0 j' ++ rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 3; snap_left := 0 :: L; snap_head := 0;
           snap_right := repeat 0 j' ++ rest;
           snap_base := (b + 2)%Z |})).
    { apply round_rule_3_0. exact Hodd. }
    assert (Hrec := IH (0 :: L) rest (b + 2)%Z (z_odd_add_two b Hodd)).
    econstructor; [exact H1|].
    replace (b + 2 + 2 * Z.of_nat (S j'))%Z
      with (b + 2 * Z.of_nat (S (S j')))%Z in Hrec by
      (rewrite !Nat2Z.inj_succ; ring).
    rewrite repeat_app_cons in Hrec.
    cbn [repeat app].
    exact Hrec.
Qed.

(* ---------------------------------------------------------------------
   8. 参数化计数器读取：1^m 0^j 2（j 是递减累积的 0 加终止 0）
   --------------------------------------------------------------------- *)

Lemma round_count_steps_zeros : forall m j L b rest,
  Z.odd b = true ->
  1 <= m ->
  1 <= j ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 1; snap_left := L; snap_head := 0;
         snap_right := repeat 1 m ++ repeat 0 j ++ 2 :: rest;
         snap_base := b |})
    (encode_config
      {| snap_state := 2;
         snap_left := repeat 0 (j - 1) ++ repeat 1 m ++ 0 :: L;
         snap_head := 0;
         snap_right := 2 :: rest;
         snap_base := (b + 2 * Z.of_nat m + 2 * Z.of_nat j)%Z |}).
Proof.
  intros m j L b rest Hodd Hm Hj.
  destruct m as [| m']; [exfalso; lia|].
  replace j with (S (j - 1)) by lia.
  cbn [repeat].
  assert (H1 : graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 1; snap_left := L; snap_head := 0;
         snap_right := (1 :: repeat 1 m') ++ (0 :: repeat 0 (j - 1)) ++ 2 :: rest;
         snap_base := b |}) =
    Some (encode_config
      {| snap_state := 1; snap_left := 0 :: L; snap_head := 1;
         snap_right := repeat 1 m' ++ (0 :: repeat 0 (j - 1)) ++ 2 :: rest;
         snap_base := (b + 2)%Z |})).
  { apply round_rule_1_0. exact Hodd. }
  assert (H2 := round_skip_steps m' (0 :: L) (b + 2)%Z
                   (repeat 0 (j - 1) ++ 2 :: rest)
                   (z_odd_add_two b Hodd)).
  assert (Hodd3 : Z.odd (b + 2 + 2 * Z.of_nat (m' + 1)) = true).
  { replace (b + 2 + 2 * Z.of_nat (m' + 1))%Z
      with (b + 2 * Z.of_nat (m' + 2))%Z by
      (rewrite !Nat2Z.inj_add; ring).
    apply z_odd_add_two_n. exact Hodd. }
  assert (H3 := round_skip_zeros_state1 (j - 1)
                   (repeat 1 (m' + 1) ++ 0 :: L)
                   (2 :: rest)
                   (b + 2 + 2 * Z.of_nat (m' + 1))%Z Hodd3).
  assert (H4 : graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 1;
         snap_left := repeat 0 (S (j - 1)) ++ repeat 1 (m' + 1) ++ 0 :: L;
         snap_head := 2; snap_right := rest;
         snap_base := (b + 2 + 2 * Z.of_nat (m' + 1)
                       + 2 * Z.of_nat (S (j - 1)))%Z |}) =
    Some (encode_config
      {| snap_state := 2;
         snap_left := repeat 0 (j - 1) ++ repeat 1 (m' + 1) ++ 0 :: L;
         snap_head := 0; snap_right := 2 :: rest;
         snap_base := ((b + 2 + 2 * Z.of_nat (m' + 1)
                        + 2 * Z.of_nat (S (j - 1))) - 2)%Z |})).
  { replace (S (j - 1)) with (S (j - 1)) by lia.
    assert (Hodd4 : Z.odd (b + 2 + 2 * Z.of_nat (m' + 1)
                           + 2 * Z.of_nat (S (j - 1))) = true).
    { replace (b + 2 + 2 * Z.of_nat (m' + 1)
               + 2 * Z.of_nat (S (j - 1)))%Z
        with (b + 2 * Z.of_nat (m' + (j - 1) + 3))%Z by
        (rewrite !Nat2Z.inj_succ; rewrite !Nat2Z.inj_add; ring).
      apply z_odd_add_two_n. exact Hodd. }
    apply round_rule_1_2. exact Hodd4. }
  econstructor; [exact H1|].
  eapply graph_steps_trans; [exact H2|].
  eapply graph_steps_trans; [exact H3|].
  econstructor; [exact H4|].
  replace ((b + 2 + 2 * Z.of_nat (m' + 1) + 2 * Z.of_nat j) - 2)%Z
    with (b + 2 * Z.of_nat (S m') + 2 * Z.of_nat j)%Z by
    (rewrite !Nat2Z.inj_succ; rewrite !Nat2Z.inj_add; ring).
  replace (m' + 1) with (S m') by lia.
  replace (repeat 0 (S (j - 1) - 1) ++ (1 :: repeat 1 m') ++ 0 :: L)
    with (repeat 0 (j - 1) ++ repeat 1 (S m') ++ 0 :: L) by
    (replace (S (j - 1) - 1) with (j - 1) by lia;
     cbn [repeat]; reflexivity).
  replace (b + 2 * Z.of_nat (S m') + 2 * Z.of_nat (S (j - 1)))%Z
    with (b + 2 + 2 * Z.of_nat (S m') + 2 * Z.of_nat (S (j - 1)) - 2)%Z by ring.
  constructor.
Qed.

Lemma z_odd_sub_two_n : forall (b : Z) (n : nat),
  Z.odd b = true -> Z.odd (b - 2 * Z.of_nat n) = true.
Proof.
  intros b n. induction n as [| n' IH]; intros H.
  - cbn [Z.of_nat]. rewrite Z.sub_0_r. exact H.
  - rewrite Nat2Z.inj_succ.
    change (Z.odd (b - 2 * (Z.of_nat n' + 1)) = true).
    replace (b - 2 * (Z.of_nat n' + 1))%Z
      with ((b - 2 * Z.of_nat n') - 2)%Z by ring.
    apply z_odd_sub_two. apply IH. exact H.
Qed.

(* ---------------------------------------------------------------------
   9. 参数化递减：读 1^m（前面有 0^(j-1)），写 0，跳过 0^j 回到段
   --------------------------------------------------------------------- *)

Lemma round_dec_steps_zeros : forall m j rest2 L b,
  Z.odd b = true ->
  1 <= m -> 1 <= j ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 2;
         snap_left := repeat 0 (j - 1) ++ repeat 1 m ++ 0 :: L;
         snap_head := 0;
         snap_right := 2 :: rest2;
         snap_base := b |})
    (encode_config
      {| snap_state := 20;
         snap_left := 2 :: repeat 0 (j + 1) ++ repeat 1 (m - 1) ++ 0 :: L;
         snap_head := match rest2 with [] => 0%nat | a :: _ => a end;
         snap_right := match rest2 with [] => [] | _ :: r => r end;
         snap_base := (b + 4)%Z |}).
Proof.
  intros m j rest2 L b Hodd Hm Hj.
  destruct m as [| m']; [exfalso; lia|].
  assert (H1 := round_skip_zeros_left2 (j - 1)
                   (repeat 1 (S m') ++ 0 :: L)
                   (2 :: rest2) b Hodd).
  assert (Hodd1 : Z.odd (b - 2 * Z.of_nat (S (j - 1))) = true)
    by (apply z_odd_sub_two_n; exact Hodd).
  assert (H2 : graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 2;
         snap_left := repeat 1 m' ++ 0 :: L; snap_head := 1;
         snap_right := repeat 0 (S (j - 1)) ++ 2 :: rest2;
         snap_base := (b - 2 * Z.of_nat (S (j - 1)))%Z |}) =
    Some (encode_config
      {| snap_state := 3;
         snap_left := 0 :: repeat 1 m' ++ 0 :: L; snap_head := 0;
         snap_right := repeat 0 (j - 1) ++ 2 :: rest2;
         snap_base := ((b - 2 * Z.of_nat (S (j - 1))) + 2)%Z |})).
  { apply round_rule_2_1. exact Hodd1. }
  assert (Hodd2 : Z.odd (((b - 2 * Z.of_nat (S (j - 1))) + 2)) = true).
  { replace (((b - 2 * Z.of_nat (S (j - 1))) + 2))%Z
      with ((b + 2) - 2 * Z.of_nat (S (j - 1)))%Z by ring.
    apply z_odd_sub_two_n. apply z_odd_add_two. exact Hodd. }
  assert (H3 := round_skip_zeros_state3 (j - 1)
                   (0 :: repeat 1 m' ++ 0 :: L)
                   (2 :: rest2)
                   (((b - 2 * Z.of_nat (S (j - 1))) + 2)%Z) Hodd2).
  assert (Hodd3 : Z.odd ((((b - 2 * Z.of_nat (S (j - 1))) + 2)
                          + 2 * Z.of_nat (S (j - 1)))) = true).
  { replace ((((b - 2 * Z.of_nat (S (j - 1))) + 2)
              + 2 * Z.of_nat (S (j - 1))))%Z with (b + 2)%Z by ring.
    apply z_odd_add_two. exact Hodd. }
  assert (H4 : graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 3;
         snap_left := repeat 0 (S (j - 1)) ++ 0 :: repeat 1 m' ++ 0 :: L;
         snap_head := 2;
         snap_right := rest2;
         snap_base := (((b - 2 * Z.of_nat (S (j - 1))) + 2)
                       + 2 * Z.of_nat (S (j - 1)))%Z |}) =
    Some (encode_config
      {| snap_state := 20;
         snap_left := 2 :: repeat 0 (S (j - 1)) ++ 0 :: repeat 1 m' ++ 0 :: L;
         snap_head := match rest2 with [] => 0%nat | a :: _ => a end;
         snap_right := match rest2 with [] => [] | _ :: r => r end;
         snap_base := ((((b - 2 * Z.of_nat (S (j - 1))) + 2)
                        + 2 * Z.of_nat (S (j - 1))) + 2)%Z |})).
  { apply round_rule_3_2. exact Hodd3. }
  eapply graph_steps_trans; [exact H1|].
  econstructor; [exact H2|].
  eapply graph_steps_trans; [exact H3|].
  econstructor; [exact H4|].
  replace (S (j - 1)) with j by lia.
  replace ((((b - 2 * Z.of_nat j) + 2) + 2 * Z.of_nat j) + 2)%Z
    with (b + 4)%Z by ring.
  replace (repeat 0 j ++ 0 :: repeat 1 m' ++ 0 :: L)
    with (repeat 0 (j + 1) ++ repeat 1 (S m' - 1) ++ 0 :: L) by
    (rewrite repeat_app_cons;
     replace (S m' - 1) with m' by lia;
     replace (j + 1) with (S j) by lia;
     cbn [repeat]; reflexivity).
  constructor.
Qed.

(* ---------------------------------------------------------------------
   10. 回程：状态 25 经 6/7/8/9 回到状态 1（L 首为 0，rest 首为 4）
   --------------------------------------------------------------------- *)

Lemma in_repeat_zero : forall x n, In x (repeat 0 n) -> x = 0%nat.
Proof.
  intros x n. induction n as [| n' IH]; intros H.
  - inversion H.
  - cbn [repeat] in H. destruct H as [-> | H].
    + reflexivity.
    + apply IH. exact H.
Qed.

Lemma in_repeat_one : forall x n, In x (repeat 1 n) -> x = 1%nat.
Proof.
  intros x n. induction n as [| n' IH]; intros H.
  - inversion H.
  - cbn [repeat] in H. destruct H as [-> | H].
    + reflexivity.
    + apply IH. exact H.
Qed.

Lemma repeat_succ_app : forall (a : nat) n,
  repeat a (S n) = repeat a n ++ [a].
Proof.
  intros a n. induction n as [| n' IH].
  - reflexivity.
  - change (a :: repeat a (S n') = a :: (repeat a n' ++ [a])).
    rewrite IH. reflexivity.
Qed.

Lemma rev_xs1 : forall nS,
  rev (1 :: repeat 0 nS ++ [4]) = 4 :: repeat 0 nS ++ [1].
Proof.
  intros nS.
  cbn [rev].
  rewrite rev_app_distr.
  rewrite rev_repeat.
  cbn [rev].
  reflexivity.
Qed.

Lemma rev_xs7 : forall j m,
  rev (0 :: repeat 0 j ++ repeat 1 (m - 1) ++ [0])
  = 0 :: repeat 1 (m - 1) ++ repeat 0 (j + 1).
Proof.
  intros j m.
  cbn [rev].
  rewrite rev_app_distr.
  rewrite rev_app_distr.
  rewrite rev_repeat.
  rewrite rev_repeat.
  cbn [rev app].
  replace (j + 1) with (S j) by lia.
  rewrite repeat_succ_app.
  cbn [app].
  rewrite <- app_assoc.
  reflexivity.
Qed.

Lemma length_xs1 : forall nS,
  length (1 :: repeat 0 nS ++ [4]) = nS + 2.
Proof.
  intros nS.
  rewrite length_cons.
  rewrite length_app.
  rewrite repeat_length.
  cbn [length].
  lia.
Qed.

Lemma length_xs7 : forall j m,
  1 <= m ->
  length (0 :: repeat 0 j ++ repeat 1 (m - 1) ++ [0]) = j + m + 1.
Proof.
  intros j m Hm.
  rewrite length_cons.
  rewrite length_app.
  rewrite length_app.
  rewrite repeat_length.
  rewrite repeat_length.
  cbn [length].
  lia.
Qed.



(* 段映射跳过：4 写成 5（标记“已处理”），供回程使用。 *)
Lemma round_skip_zeros_to4 : forall nS L rest b,
  Z.odd b = true ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 6; snap_left := repeat 0 nS ++ 4 :: 2 :: L;
         snap_head := 0; snap_right := rest; snap_base := b |})
    (encode_config
      {| snap_state := 7;
         snap_left := match L with [] => [] | _ :: r => r end;
         snap_head := match L with [] => 0%nat | a :: _ => a end;
         snap_right := 2 :: 5 :: repeat 0 (nS + 1) ++ rest;
         snap_base := (b - 2 * Z.of_nat (nS + 3))%Z |}).
Proof.
  induction nS as [| nS' IH]; intros L rest b Hodd.
  - assert (H1 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 6; snap_left := 4 :: 2 :: L; snap_head := 0;
           snap_right := rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 6; snap_left := 2 :: L; snap_head := 4;
           snap_right := 0 :: rest; snap_base := (b - 2)%Z |})).
    { apply round_rule_6_0. exact Hodd. }
    assert (H2 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 6; snap_left := 2 :: L; snap_head := 4;
           snap_right := 0 :: rest; snap_base := (b - 2)%Z |}) =
      Some (encode_config
        {| snap_state := 6; snap_left := L; snap_head := 2;
           snap_right := 5 :: 0 :: rest; snap_base := ((b - 2) - 2)%Z |})).
    { apply round_rule_6_4. apply z_odd_sub_two. exact Hodd. }
    assert (H3 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 6; snap_left := L; snap_head := 2;
           snap_right := 5 :: 0 :: rest; snap_base := ((b - 2) - 2)%Z |}) =
      Some (encode_config
        {| snap_state := 7; snap_left := match L with [] => [] | _ :: r => r end;
           snap_head := match L with [] => 0%nat | a :: _ => a end;
           snap_right := 2 :: 5 :: repeat 0 1 ++ rest;
           snap_base := (((b - 2) - 2) - 2)%Z |})).
    { apply round_rule_6_2. apply z_odd_sub_two. apply z_odd_sub_two. exact Hodd. }
    econstructor; [exact H1|].
    econstructor; [exact H2|].
    econstructor; [exact H3|].
    replace (((b - 2) - 2) - 2)%Z
      with (b - 2 * Z.of_nat (0 + 3))%Z by (cbn [Nat.add]; ring).
    constructor.
  - cbn [repeat].
    assert (H1 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 6; snap_left := 0 :: repeat 0 nS' ++ 4 :: 2 :: L;
           snap_head := 0; snap_right := rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 6; snap_left := repeat 0 nS' ++ 4 :: 2 :: L;
           snap_head := 0; snap_right := 0 :: rest; snap_base := (b - 2)%Z |})).
    { apply round_rule_6_0. exact Hodd. }
    assert (Hrec := IH L (0 :: rest) (b - 2)%Z (z_odd_sub_two b Hodd)).
    replace (repeat 0 (nS' + 1) ++ 0 :: rest)
      with (repeat 0 (S nS' + 1) ++ rest) in Hrec by
      (rewrite repeat_app_cons; cbn [repeat]; reflexivity).
    econstructor; [exact H1|].
    replace (((b - 2) - 2 * Z.of_nat (nS' + 3)))%Z
      with (b - 2 * Z.of_nat (S nS' + 3))%Z in Hrec by
      (cbn [Nat.add]; rewrite Nat2Z.inj_succ; ring).
    cbn [repeat].
    exact Hrec.
Qed.

Lemma round_skip_segment_map : forall nS L rest b,
  Z.odd b = true ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 6; snap_left := repeat 0 nS ++ 4 :: 2 :: L;
         snap_head := 1; snap_right := rest; snap_base := b |})
    (encode_config
      {| snap_state := 7;
         snap_left := match L with [] => [] | _ :: r => r end;
         snap_head := match L with [] => 0%nat | a :: _ => a end;
         snap_right := 2 :: 5 :: repeat 0 nS ++ 1 :: rest;
         snap_base := (b - 2 * Z.of_nat (nS + 3))%Z |}).
Proof.
  intros nS L rest b Hodd.
  destruct nS as [| nS'].
  - assert (H1 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 6; snap_left := 4 :: 2 :: L; snap_head := 1;
           snap_right := rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 6; snap_left := 2 :: L; snap_head := 4;
           snap_right := 1 :: rest; snap_base := (b - 2)%Z |})).
    { apply round_rule_6_1. exact Hodd. }
    assert (H2 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 6; snap_left := 2 :: L; snap_head := 4;
           snap_right := 1 :: rest; snap_base := (b - 2)%Z |}) =
      Some (encode_config
        {| snap_state := 6; snap_left := L; snap_head := 2;
           snap_right := 5 :: 1 :: rest; snap_base := ((b - 2) - 2)%Z |})).
    { apply round_rule_6_4. apply z_odd_sub_two. exact Hodd. }
    assert (H3 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 6; snap_left := L; snap_head := 2;
           snap_right := 5 :: 1 :: rest; snap_base := ((b - 2) - 2)%Z |}) =
      Some (encode_config
        {| snap_state := 7; snap_left := match L with [] => [] | _ :: r => r end;
           snap_head := match L with [] => 0%nat | a :: _ => a end;
           snap_right := 2 :: 5 :: 1 :: rest;
           snap_base := (((b - 2) - 2) - 2)%Z |})).
    { apply round_rule_6_2. apply z_odd_sub_two. apply z_odd_sub_two. exact Hodd. }
    econstructor; [exact H1|].
    econstructor; [exact H2|].
    econstructor; [exact H3|].
    replace (((b - 2) - 2) - 2)%Z
      with (b - 2 * Z.of_nat (0 + 3))%Z by (cbn [Nat.add]; ring).
    constructor.
  - cbn [repeat].
    assert (H1 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 6; snap_left := 0 :: repeat 0 nS' ++ 4 :: 2 :: L;
           snap_head := 1; snap_right := rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 6; snap_left := repeat 0 nS' ++ 4 :: 2 :: L;
           snap_head := 0; snap_right := 1 :: rest; snap_base := (b - 2)%Z |})).
    { apply round_rule_6_1. exact Hodd. }
    assert (H2 := round_skip_zeros_to4 nS' L (1 :: rest) (b - 2)%Z
                     (z_odd_sub_two b Hodd)).
    replace (nS' + 1) with (S nS') in H2 by lia.
    cbn [repeat] in H2.
    replace (0 :: repeat 0 nS') with (repeat 0 (S nS')) in H2 by reflexivity.
    econstructor; [exact H1|].
    replace (((b - 2) - 2 * Z.of_nat (nS' + 3)))%Z
      with (b - 2 * Z.of_nat (S nS' + 3))%Z in H2 by
      (cbn [Nat.add]; rewrite Nat2Z.inj_succ; ring).
    exact H2.
Qed.

Lemma round_return_zero_4 : forall nS m j L0 rest' b,
  Z.odd b = true ->
  1 <= m -> 1 <= j ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 25;
         snap_left := 1 :: repeat 0 nS ++ 4 :: 2 ::
                      0 :: ((repeat 0 j ++ repeat 1 (m - 1) ++ [0]) ++
                            2 :: 0 :: L0);
         snap_head := 4;
         snap_right := rest';
         snap_base := b |})
    (encode_config
      {| snap_state := 1;
         snap_left := 2 :: 0 :: L0;
         snap_head := 0;
         snap_right := (repeat 1 (m - 1) ++ repeat 0 (j + 1)) ++
                       (2 :: 5 :: repeat 0 nS ++ 1 :: 4 :: rest');
         snap_base := (b - 2 * Z.of_nat nS - 2 * Z.of_nat j
                       - 2 * Z.of_nat m - 8)%Z |}).
Proof.
  intros nS m j L0 rest' b Hodd Hm Hj.
  assert (H1 : graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 25;
         snap_left := 1 :: repeat 0 nS ++ 4 :: 2 ::
                      0 :: ((repeat 0 j ++ repeat 1 (m - 1) ++ [0]) ++
                            2 :: 0 :: L0);
         snap_head := 4; snap_right := rest'; snap_base := b |}) =
    Some (encode_config
      {| snap_state := 6;
         snap_left := repeat 0 nS ++ 4 :: 2 ::
                      0 :: ((repeat 0 j ++ repeat 1 (m - 1) ++ [0]) ++
                            2 :: 0 :: L0);
         snap_head := 1; snap_right := 4 :: rest';
         snap_base := (b - 2)%Z |})).
  { apply round_rule_25_4. exact Hodd. }
  assert (H2 := round_skip_segment_map nS
                   (0 :: ((repeat 0 j ++ repeat 1 (m - 1) ++ [0]) ++
                          2 :: 0 :: L0))
                   (4 :: rest') (b - 2)%Z
                   (z_odd_sub_two b Hodd)).
  assert (Hin2 : forall x, In x (0 :: repeat 0%nat j ++ repeat 1%nat (m - 1) ++ [0%nat]) ->
                x = 0%nat \/ x = 1%nat).
  { intros x Hx. simpl in Hx. destruct Hx as [-> | Hx].
    - left. reflexivity.
    - apply in_app_or in Hx. destruct Hx as [Hx | Hx].
      + left. exact (in_repeat_zero x j Hx).
      + apply in_app_or in Hx. destruct Hx as [Hx | Hx].
        * right. exact (in_repeat_one x (m - 1) Hx).
        * simpl in Hx. destruct Hx as [-> | Hx]. left. reflexivity.
          inversion Hx. }
  assert (Hodd3 : Z.odd ((b - 2) - 2 * Z.of_nat (nS + 3)) = true).
  { apply z_odd_sub_two_n. apply z_odd_sub_two. exact Hodd. }
  assert (H3 := round_skip_left7 0%nat
                   (repeat 0%nat j ++ repeat 1%nat (m - 1) ++ [0%nat])
                   (0 :: L0)
                   (2 :: 5 :: repeat 0 nS ++ 1 :: 4 :: rest')
                   ((b - 2) - 2 * Z.of_nat (nS + 3))%Z
                   Hin2 Hodd3).
  rewrite rev_xs7 in H3.
  econstructor; [exact H1|].
  eapply graph_steps_trans; [exact H2|].
  eapply graph_steps_trans; [exact H3|].
  econstructor.
  { apply round_rule_8_0.
    apply z_odd_sub_two_n.
    apply z_odd_sub_two_n.
    apply z_odd_sub_two. exact Hodd. }
  replace ((0 :: repeat 1 (m - 1) ++ repeat 0 (j + 1)) ++
           (2 :: 5 :: repeat 0 nS ++ 1 :: 4 :: rest'))
    with (0 :: ((repeat 1 (m - 1) ++ repeat 0 (j + 1)) ++
                (2 :: 5 :: repeat 0 nS ++ 1 :: 4 :: rest'))) by
    (cbn [app]; reflexivity).
  econstructor.
  { apply round_rule_9_2.
    apply z_odd_add_two.
    apply z_odd_sub_two_n.
    apply z_odd_sub_two_n.
    apply z_odd_sub_two. exact Hodd. }
  replace (length (0 :: repeat 0 j ++ repeat 1 (m - 1) ++ [0]))
    with (j + m + 1) by (symmetry; apply length_xs7; lia).
  replace ((b - 2 - 2 * Z.of_nat (nS + 3)
            - 2 * Z.of_nat (j + m + 1 + 1)) + 2 + 2)%Z
    with (b - 2 * Z.of_nat nS - 2 * Z.of_nat j - 2 * Z.of_nat m - 8)%Z by
    (rewrite !Nat2Z.inj_add; ring).
  constructor.
Qed.

Lemma round_return_two_2 : forall nS m j L0 rest' b,
  Z.odd b = true ->
  1 <= m -> 1 <= j ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 25;
         snap_left := 1 :: repeat 0 nS ++ 4 :: 2 ::
                      0 :: ((repeat 0 j ++ repeat 1 (m - 1) ++ [0]) ++
                            2 :: 2 :: L0);
         snap_head := 4;
         snap_right := rest';
         snap_base := b |})
    (encode_config
      {| snap_state := 1;
         snap_left := 2 :: 2 :: L0;
         snap_head := 0;
         snap_right := (repeat 1 (m - 1) ++ repeat 0 (j + 1)) ++
                       (2 :: 5 :: repeat 0 nS ++ 1 :: 4 :: rest');
         snap_base := (b - 2 * Z.of_nat nS - 2 * Z.of_nat j
                       - 2 * Z.of_nat m - 8)%Z |}).
Proof.
  intros nS m j L0 rest' b Hodd Hm Hj.
  assert (H1 : graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 25;
         snap_left := 1 :: repeat 0 nS ++ 4 :: 2 ::
                      0 :: ((repeat 0 j ++ repeat 1 (m - 1) ++ [0]) ++
                            2 :: 2 :: L0);
         snap_head := 4; snap_right := rest'; snap_base := b |}) =
    Some (encode_config
      {| snap_state := 6;
         snap_left := repeat 0 nS ++ 4 :: 2 ::
                      0 :: ((repeat 0 j ++ repeat 1 (m - 1) ++ [0]) ++
                            2 :: 2 :: L0);
         snap_head := 1; snap_right := 4 :: rest';
         snap_base := (b - 2)%Z |})).
  { apply round_rule_25_4. exact Hodd. }
  assert (H2 := round_skip_segment_map nS
                   (0 :: ((repeat 0 j ++ repeat 1 (m - 1) ++ [0]) ++
                          2 :: 2 :: L0))
                   (4 :: rest') (b - 2)%Z
                   (z_odd_sub_two b Hodd)).
  assert (Hin2 : forall x, In x (0 :: repeat 0%nat j ++ repeat 1%nat (m - 1) ++ [0%nat]) ->
                x = 0%nat \/ x = 1%nat).
  { intros x Hx. simpl in Hx. destruct Hx as [-> | Hx].
    - left. reflexivity.
    - apply in_app_or in Hx. destruct Hx as [Hx | Hx].
      + left. exact (in_repeat_zero x j Hx).
      + apply in_app_or in Hx. destruct Hx as [Hx | Hx].
        * right. exact (in_repeat_one x (m - 1) Hx).
        * simpl in Hx. destruct Hx as [-> | Hx]. left. reflexivity.
          inversion Hx. }
  assert (Hodd3 : Z.odd ((b - 2) - 2 * Z.of_nat (nS + 3)) = true).
  { apply z_odd_sub_two_n. apply z_odd_sub_two. exact Hodd. }
  assert (H3 := round_skip_left7 0%nat
                   (repeat 0%nat j ++ repeat 1%nat (m - 1) ++ [0%nat])
                   (2 :: L0)
                   (2 :: 5 :: repeat 0 nS ++ 1 :: 4 :: rest')
                   ((b - 2) - 2 * Z.of_nat (nS + 3))%Z
                   Hin2 Hodd3).
  rewrite rev_xs7 in H3.
  econstructor; [exact H1|].
  eapply graph_steps_trans; [exact H2|].
  eapply graph_steps_trans; [exact H3|].
  econstructor.
  { apply round_rule_8_2.
    apply z_odd_sub_two_n.
    apply z_odd_sub_two_n.
    apply z_odd_sub_two. exact Hodd. }
  replace ((0 :: repeat 1 (m - 1) ++ repeat 0 (j + 1)) ++
           (2 :: 5 :: repeat 0 nS ++ 1 :: 4 :: rest'))
    with (0 :: ((repeat 1 (m - 1) ++ repeat 0 (j + 1)) ++
                (2 :: 5 :: repeat 0 nS ++ 1 :: 4 :: rest'))) by
    (cbn [app]; reflexivity).
  econstructor.
  { apply round_rule_9_2.
    apply z_odd_add_two.
    apply z_odd_sub_two_n.
    apply z_odd_sub_two_n.
    apply z_odd_sub_two. exact Hodd. }
  replace (length (0 :: repeat 0 j ++ repeat 1 (m - 1) ++ [0]))
    with (j + m + 1) by (symmetry; apply length_xs7; lia).
  replace ((b - 2 - 2 * Z.of_nat (nS + 3)
            - 2 * Z.of_nat (j + m + 1 + 1)) + 2 + 2)%Z
    with (b - 2 * Z.of_nat nS - 2 * Z.of_nat j - 2 * Z.of_nat m - 8)%Z by
    (rewrite !Nat2Z.inj_add; ring).
  constructor.
Qed.

(* ---------------------------------------------------------------------
   11. 跳过已处理段的映射（5 0^n 1），回到下一段
   --------------------------------------------------------------------- *)

Lemma round_rule_20_5 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 20; snap_left := L; snap_head := 5;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 30; snap_left := 5 :: L;
       snap_head := match rest with | [] => 0%nat | x :: _ => x end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_30_5 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 30; snap_left := L; snap_head := 5;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 30; snap_left := 5 :: L;
       snap_head := match rest with | [] => 0%nat | x :: _ => x end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_30_0 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 30; snap_left := L; snap_head := 0;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 30; snap_left := 0 :: L;
       snap_head := match rest with | [] => 0%nat | x :: _ => x end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_30_1 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 30; snap_left := L; snap_head := 1;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 30; snap_left := 1 :: L;
       snap_head := match rest with | [] => 0%nat | x :: _ => x end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_30_4 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 30; snap_left := L; snap_head := 4;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 20; snap_left := 4 :: L;
       snap_head := match rest with | [] => 0%nat | x :: _ => x end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_rule_30_2 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 30; snap_left := L; snap_head := 2;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 10; snap_left := 2 :: L;
       snap_head := match rest with | [] => 0%nat | x :: _ => x end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_segment_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma round_skip_old_map30 : forall nS L rest b,
  Z.odd b = true ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 30; snap_left := L; snap_head := 0;
         snap_right := repeat 0 nS ++ 1 :: 4 :: rest; snap_base := b |})
    (encode_config
      {| snap_state := 20;
         snap_left := 4 :: 1 :: repeat 0 (nS + 1) ++ L;
         snap_head := match rest with [] => 0%nat | a :: _ => a end;
         snap_right := match rest with [] => [] | _ :: r => r end;
         snap_base := (b + 2 * Z.of_nat (nS + 3))%Z |}).
Proof.
  induction nS as [| nS' IH]; intros L rest b Hodd.
  - assert (H1 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 30; snap_left := L; snap_head := 0;
           snap_right := 1 :: 4 :: rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 30; snap_left := 0 :: L; snap_head := 1;
           snap_right := 4 :: rest; snap_base := (b + 2)%Z |})).
    { apply round_rule_30_0. exact Hodd. }
    assert (H2 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 30; snap_left := 0 :: L; snap_head := 1;
           snap_right := 4 :: rest; snap_base := (b + 2)%Z |}) =
      Some (encode_config
        {| snap_state := 30; snap_left := 1 :: 0 :: L; snap_head := 4;
           snap_right := rest; snap_base := ((b + 2) + 2)%Z |})).
    { apply round_rule_30_1. apply z_odd_add_two. exact Hodd. }
    assert (H3 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 30; snap_left := 1 :: 0 :: L; snap_head := 4;
           snap_right := rest; snap_base := ((b + 2) + 2)%Z |}) =
      Some (encode_config
        {| snap_state := 20; snap_left := 4 :: 1 :: 0 :: L;
           snap_head := match rest with [] => 0%nat | a :: _ => a end;
           snap_right := match rest with [] => [] | _ :: r => r end;
           snap_base := (((b + 2) + 2) + 2)%Z |})).
    { apply round_rule_30_4.
      apply z_odd_add_two. apply z_odd_add_two. exact Hodd. }
    econstructor; [exact H1|].
    econstructor; [exact H2|].
    econstructor; [exact H3|].
    replace (((b + 2) + 2) + 2)%Z
      with (b + 2 * Z.of_nat (0 + 3))%Z by (cbn [Nat.add]; ring).
    constructor.
  - cbn [repeat].
    assert (H1 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 30; snap_left := L; snap_head := 0;
           snap_right := 0 :: repeat 0 nS' ++ 1 :: 4 :: rest;
           snap_base := b |}) =
      Some (encode_config
        {| snap_state := 30; snap_left := 0 :: L; snap_head := 0;
           snap_right := repeat 0 nS' ++ 1 :: 4 :: rest;
           snap_base := (b + 2)%Z |})).
    { apply round_rule_30_0. exact Hodd. }
    assert (Hrec := IH (0 :: L) rest (b + 2)%Z (z_odd_add_two b Hodd)).
    replace (repeat 0 (nS' + 1) ++ 0 :: L)
      with (repeat 0 (S nS' + 1) ++ L) in Hrec by
      (rewrite repeat_app_cons; cbn [repeat]; reflexivity).
    econstructor; [exact H1|].
    replace (b + 2 + 2 * Z.of_nat (nS' + 3))%Z
      with (b + 2 * Z.of_nat (S nS' + 3))%Z in Hrec by
      (cbn [Nat.add]; rewrite Nat2Z.inj_succ; ring).
    exact Hrec.
Qed.

Lemma round_skip_old_map : forall nS L rest b,
  Z.odd b = true ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 20; snap_left := L; snap_head := 5;
         snap_right := 0 :: repeat 0 nS ++ 1 :: 4 :: rest; snap_base := b |})
    (encode_config
      {| snap_state := 20;
         snap_left := 4 :: 1 :: repeat 0 (nS + 1) ++ 5 :: L;
         snap_head := match rest with [] => 0%nat | a :: _ => a end;
         snap_right := match rest with [] => [] | _ :: r => r end;
         snap_base := (b + 2 * Z.of_nat (nS + 4))%Z |}).
Proof.
  intros nS L rest b Hodd.
  assert (H1 : graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 20; snap_left := L; snap_head := 5;
         snap_right := 0 :: repeat 0 nS ++ 1 :: 4 :: rest; snap_base := b |}) =
    Some (encode_config
      {| snap_state := 30; snap_left := 5 :: L; snap_head := 0;
         snap_right := repeat 0 nS ++ 1 :: 4 :: rest;
         snap_base := (b + 2)%Z |})).
  { apply round_rule_20_5. exact Hodd. }
  assert (Hrec := round_skip_old_map30 nS (5 :: L) rest (b + 2)%Z
                   (z_odd_add_two b Hodd)).
  econstructor; [exact H1|].
  replace (b + 2 + 2 * Z.of_nat (nS + 3))%Z
    with (b + 2 * Z.of_nat (nS + 4))%Z in Hrec by
    (rewrite !Nat2Z.inj_add; ring).
  exact Hrec.
Qed.

(* 两轮验证：第二轮递减后遇到旧映射 5，经状态 30 跳过并到达下一段。 *)


(* 两轮验证：第二轮递减后遇到旧映射 5，经状态 30 跳过并到达下一段。 *)
Lemma two_rounds_progress : forall n1 n2 rest' b,
  Z.odd b = true ->
  1 <= n1 -> 1 <= n2 ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 0; snap_left := [0]; snap_head := 2;
         snap_right := 0 :: 1 :: 1 :: 0 :: 2 :: 4 ::
                       repeat 1 n1 ++ 0 :: 4 :: repeat 1 n2 ++ 0 :: rest';
         snap_base := b |})
    (encode_config
      {| snap_state := 20;
         snap_left := 4 :: 1 :: repeat 0 n1 ++ 5 ::
                      2 :: 0 :: 0 :: 0 :: 0 :: 2 :: 0 :: [];
         snap_head := 1;
         snap_right := repeat 1 (n2 - 1) ++ 0 :: rest';
         snap_base := (b + 2 * Z.of_nat n1 + 18)%Z |}).
Proof.
  intros n1 n2 rest' b Hodd Hn1 Hn2.
  assert (Hle12 : 1 <= 2) by lia.
  assert (Hle11 : 1 <= 1) by lia.
  assert (Hodd16 : Z.odd (b + 2 * Z.of_nat n1 + 16) = true).
  { replace (b + 2 * Z.of_nat n1 + 16)%Z
      with (b + 2 * Z.of_nat (n1 + 8))%Z by (rewrite Nat2Z.inj_add; ring).
    apply z_odd_add_two_n. exact Hodd. }
  assert (Hodd2 : Z.odd (b + 2) = true) by (apply z_odd_add_two; exact Hodd).
  assert (Hodd8 : Z.odd (b + 8) = true).
  { replace (b + 8)%Z with (b + 2 * Z.of_nat 4)%Z by ring.
    apply z_odd_add_two_n. exact Hodd. }
  assert (Hodd12 : Z.odd (b + 12) = true).
  { replace (b + 12)%Z with (b + 2 * Z.of_nat 6)%Z by ring.
    apply z_odd_add_two_n. exact Hodd. }
  assert (H1 := round_segment_steps 2 n1 [0] b
                   (4 :: repeat 1 n2 ++ 0 :: rest') Hodd Hle12 Hn1).
  replace (2 - 1) with 1 in H1 by lia.
  replace (b + 2 * Z.of_nat 2 + 2 * Z.of_nat n1 + 12)%Z
    with (b + 2 * Z.of_nat n1 + 16)%Z in H1 by
    (replace (Z.of_nat 2) with 2%Z by reflexivity; ring).
  cbn [repeat app] in H1.
  assert (H2 := round_return_zero_4 n1 2 1 [] (repeat 1 n2 ++ 0 :: rest')
                   (b + 2 * Z.of_nat n1 + 16)%Z Hodd16 Hle12 Hle11).
  replace (2 - 1) with 1 in H2 by lia.
  replace (1 + 1) with 2 in H2 by lia.
  replace (b + 2 * Z.of_nat n1 + 16 - 2 * Z.of_nat n1
           - 2 * Z.of_nat 1 - 2 * Z.of_nat 2 - 8)%Z
    with (b + 2)%Z in H2 by ring.
  cbn [repeat app] in H2.
  assert (H3 := round_count_steps_zeros 1 2 (2 :: 0 :: [])
                   (b + 2)%Z
                   (5 :: repeat 0 n1 ++ 1 :: 4 :: repeat 1 n2 ++ 0 :: rest')
                   Hodd2 Hle11 Hle12).
  replace (b + 2 + 2 * Z.of_nat 1 + 2 * Z.of_nat 2)%Z
    with (b + 8)%Z in H3 by
    (replace (Z.of_nat 1) with 1%Z by reflexivity;
     replace (Z.of_nat 2) with 2%Z by reflexivity; ring).
  cbn [repeat app] in H3.
  assert (H4 := round_dec_steps_zeros 1 2
                   (5 :: repeat 0 n1 ++ 1 :: 4 :: repeat 1 n2 ++ 0 :: rest')
                   (2 :: 0 :: []) (b + 8)%Z Hodd8 Hle11 Hle12).
  replace (b + 8 + 4)%Z with (b + 12)%Z in H4 by ring.
  cbn [repeat app] in H4.
  assert (H5 := round_skip_old_map (n1 - 1)
                   (2 :: 0 :: 0 :: 0 :: 0 :: 2 :: 0 :: [])
                   (repeat 1 n2 ++ 0 :: rest')
                   (b + 12)%Z Hodd12).
  replace (n1 - 1 + 1) with n1 in H5 by lia.
  eapply graph_steps_trans; [exact H1|].
  eapply graph_steps_trans; [exact H2|].
  eapply graph_steps_trans; [exact H3|].
  eapply graph_steps_trans; [exact H4|].
  replace (repeat 0 n1) with (0 :: repeat 0 (n1 - 1)) by
    (replace (repeat 0 n1) with (repeat 0 (S (n1 - 1))) by (f_equal; lia);
     reflexivity).
  eapply graph_steps_trans; [exact H5|].
  replace (n1 - 1 + 1) with n1 by lia.
  replace (b + 12 + 2 * Z.of_nat (n1 - 1 + 4))%Z
    with (b + 2 * Z.of_nat n1 + 18)%Z by
    (replace (n1 - 1 + 4) with (n1 + 3) by lia;
     rewrite Nat2Z.inj_add; ring).
  replace (repeat 0 n1) with (0 :: repeat 0 (n1 - 1)) by
    (replace (repeat 0 n1) with (repeat 0 (S (n1 - 1))) by (f_equal; lia);
     reflexivity).
  replace (repeat 1 n2) with (1 :: repeat 1 (n2 - 1)) by
    (replace (repeat 1 n2) with (repeat 1 (S (n2 - 1))) by (f_equal; lia);
     reflexivity).
  cbn [app].
  constructor.
Qed.
