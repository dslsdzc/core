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
            rule_write_symbol := 0; rule_direction := GoLeft |};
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
            rule_write_symbol := 2; rule_direction := GoRight |};
         (* --- 回程状态 6 跳过旧段映射的 5（保留标记，供下一轮状态 20/30 再跳） --- *)
         {| rule_state := 6; rule_symbol := 5; rule_next_state := 6;
            rule_write_symbol := 5; rule_direction := GoLeft |} ] |}.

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
       snap_right := 0 :: rest;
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

Lemma round_rule_6_5 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 6; snap_left := L; snap_head := 5;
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
         snap_right := 2 :: 5 :: repeat 0 (nS + 1) ++ rest;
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
           snap_right := 0 :: rest; snap_base := (b - 2)%Z |})).
    { apply round_rule_6_1. exact Hodd. }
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
           snap_right := 2 :: 5 :: 0 :: rest;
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
           snap_head := 0; snap_right := 0 :: rest; snap_base := (b - 2)%Z |})).
    { apply round_rule_6_1. exact Hodd. }
    assert (H2 := round_skip_zeros_to4 nS' L (0 :: rest) (b - 2)%Z
                     (z_odd_sub_two b Hodd)).
    replace (repeat 0 (nS' + 1) ++ 0 :: rest)
      with (repeat 0 (S nS' + 1) ++ rest) in H2 by
      (rewrite repeat_app_cons; cbn [repeat]; reflexivity).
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
                       (2 :: 5 :: repeat 0 (nS + 1) ++ 4 :: rest');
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
                   (2 :: 5 :: repeat 0 (nS + 1) ++ 4 :: rest')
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
           (2 :: 5 :: repeat 0 (nS + 1) ++ 4 :: rest'))
    with (0 :: ((repeat 1 (m - 1) ++ repeat 0 (j + 1)) ++
                (2 :: 5 :: repeat 0 (nS + 1) ++ 4 :: rest'))) by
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
                       (2 :: 5 :: repeat 0 (nS + 1) ++ 4 :: rest');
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
                   (2 :: 5 :: repeat 0 (nS + 1) ++ 4 :: rest')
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
           (2 :: 5 :: repeat 0 (nS + 1) ++ 4 :: rest'))
    with (0 :: ((repeat 1 (m - 1) ++ repeat 0 (j + 1)) ++
                (2 :: 5 :: repeat 0 (nS + 1) ++ 4 :: rest'))) by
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



(* 两轮验证：第二轮递减后遇到旧映射 5，经状态 30 跳过并到达下一段。 *)


(* 两轮验证：第二轮递减后遇到旧映射 5，经状态 30 跳过并到达下一段。 *)


(* 状态 30 跳过旧映射的 0 串，读到下一段的 4。 *)
Lemma round_skip_zeros30 : forall nS L rest b,
  Z.odd b = true ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 30; snap_left := L; snap_head := 0;
         snap_right := repeat 0 nS ++ 4 :: rest; snap_base := b |})
    (encode_config
      {| snap_state := 20;
         snap_left := 4 :: repeat 0 (nS + 1) ++ L;
         snap_head := match rest with [] => 0%nat | a :: _ => a end;
         snap_right := match rest with [] => [] | _ :: r => r end;
         snap_base := (b + 2 * Z.of_nat (nS + 2))%Z |}).
Proof.
  induction nS as [| nS' IH]; intros L rest b Hodd.
  - assert (H1 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 30; snap_left := L; snap_head := 0;
           snap_right := 4 :: rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 30; snap_left := 0 :: L; snap_head := 4;
           snap_right := rest; snap_base := (b + 2)%Z |})).
    { apply round_rule_30_0. exact Hodd. }
    assert (H2 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 30; snap_left := 0 :: L; snap_head := 4;
           snap_right := rest; snap_base := (b + 2)%Z |}) =
      Some (encode_config
        {| snap_state := 20; snap_left := 4 :: 0 :: L;
           snap_head := match rest with [] => 0%nat | a :: _ => a end;
           snap_right := match rest with [] => [] | _ :: r => r end;
           snap_base := ((b + 2) + 2)%Z |})).
    { apply round_rule_30_4. apply z_odd_add_two. exact Hodd. }
    econstructor; [exact H1|].
    econstructor; [exact H2|].
    replace ((b + 2) + 2)%Z
      with (b + 2 * Z.of_nat (0 + 2))%Z by (cbn [Nat.add]; ring).
    constructor.
  - cbn [repeat].
    assert (H1 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 30; snap_left := L; snap_head := 0;
           snap_right := 0 :: repeat 0 nS' ++ 4 :: rest;
           snap_base := b |}) =
      Some (encode_config
        {| snap_state := 30; snap_left := 0 :: L; snap_head := 0;
           snap_right := repeat 0 nS' ++ 4 :: rest;
           snap_base := (b + 2)%Z |})).
    { apply round_rule_30_0. exact Hodd. }
    assert (Hrec := IH (0 :: L) rest (b + 2)%Z (z_odd_add_two b Hodd)).
    replace (repeat 0 (nS' + 1) ++ 0 :: L)
      with (repeat 0 (S nS' + 1) ++ L) in Hrec by
      (rewrite repeat_app_cons; cbn [repeat]; reflexivity).
    econstructor; [exact H1|].
    replace (b + 2 + 2 * Z.of_nat (nS' + 2))%Z
      with (b + 2 * Z.of_nat (S nS' + 2))%Z in Hrec by
      (cbn [Nat.add]; rewrite Nat2Z.inj_succ; ring).
    exact Hrec.
Qed.

(* 状态 20 读旧映射的 5，交给状态 30 跳过 0 串。 *)
Lemma round_skip_old_map : forall nS L rest b,
  Z.odd b = true ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 20; snap_left := L; snap_head := 5;
         snap_right := 0 :: repeat 0 nS ++ 4 :: rest; snap_base := b |})
    (encode_config
      {| snap_state := 20;
         snap_left := 4 :: repeat 0 (nS + 1) ++ 5 :: L;
         snap_head := match rest with [] => 0%nat | a :: _ => a end;
         snap_right := match rest with [] => [] | _ :: r => r end;
         snap_base := (b + 2 * Z.of_nat (nS + 3))%Z |}).
Proof.
  intros nS L rest b Hodd.
  assert (H1 : graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 20; snap_left := L; snap_head := 5;
         snap_right := 0 :: repeat 0 nS ++ 4 :: rest; snap_base := b |}) =
    Some (encode_config
      {| snap_state := 30; snap_left := 5 :: L; snap_head := 0;
         snap_right := repeat 0 nS ++ 4 :: rest;
         snap_base := (b + 2)%Z |})).
  { apply round_rule_20_5. exact Hodd. }
  assert (Hrec := round_skip_zeros30 nS (5 :: L) rest (b + 2)%Z
                   (z_odd_add_two b Hodd)).
  econstructor; [exact H1|].
  replace (b + 2 + 2 * Z.of_nat (nS + 2))%Z
    with (b + 2 * Z.of_nat (nS + 3))%Z in Hrec by
    (rewrite !Nat2Z.inj_add; ring).
  exact Hrec.
Qed.

(* 两轮验证（固定段长 2）：第二轮越过旧映射 5 0^3 到达下一段。 *)
Lemma two_rounds_progress : forall rest' b,
  Z.odd b = true ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 0; snap_left := [0]; snap_head := 2;
         snap_right := 0 :: 1 :: 1 :: 0 :: 2 :: 4 :: 1 :: 1 :: 0 ::
                       4 :: 1 :: 1 :: 0 :: rest';
         snap_base := b |})
    (encode_config
      {| snap_state := 20;
         snap_left := 4 :: 0 :: 0 :: 0 :: 5 ::
                      2 :: 0 :: 0 :: 0 :: 0 :: 2 :: 0 :: [];
         snap_head := 1;
         snap_right := 1 :: 0 :: rest';
         snap_base := (b + 22)%Z |}).
Proof.
  intros rest' b Hodd.
  assert (Hle12 : 1 <= 2) by lia.
  assert (Hle11 : 1 <= 1) by lia.
  assert (Hodd20 : Z.odd (b + 20) = true).
  { replace (b + 20)%Z with (b + 2 * Z.of_nat 10)%Z by ring.
    apply z_odd_add_two_n. exact Hodd. }
  assert (Hodd2 : Z.odd (b + 2) = true) by (apply z_odd_add_two; exact Hodd).
  assert (Hodd8 : Z.odd (b + 8) = true).
  { replace (b + 8)%Z with (b + 2 * Z.of_nat 4)%Z by ring.
    apply z_odd_add_two_n. exact Hodd. }
  assert (Hodd12 : Z.odd (b + 12) = true).
  { replace (b + 12)%Z with (b + 2 * Z.of_nat 6)%Z by ring.
    apply z_odd_add_two_n. exact Hodd. }
  assert (H1 := round_segment_steps 2 2 [0] b
                   (4 :: 1 :: 1 :: 0 :: rest') Hodd Hle12 Hle12).
  replace (2 - 1) with 1 in H1 by lia.
  replace (b + 2 * Z.of_nat 2 + 2 * Z.of_nat 2 + 12)%Z
    with (b + 20)%Z in H1 by
    (replace (Z.of_nat 2) with 2%Z by reflexivity; ring).
  cbn [repeat app] in H1.
  assert (H2 := round_return_zero_4 2 2 1 [] (1 :: 1 :: 0 :: rest')
                   (b + 20)%Z Hodd20 Hle12 Hle11).
  replace (2 - 1) with 1 in H2 by lia.
  replace (1 + 1) with 2 in H2 by lia.
  replace (b + 20 - 2 * Z.of_nat 2 - 2 * Z.of_nat 1
           - 2 * Z.of_nat 2 - 8)%Z
    with (b + 2)%Z in H2 by ring.
  cbn [repeat app] in H2.
  assert (H3 := round_count_steps_zeros 1 2 (2 :: 0 :: [])
                   (b + 2)%Z
                   (5 :: 0 :: 0 :: 0 :: 4 :: 1 :: 1 :: 0 :: rest')
                   Hodd2 Hle11 Hle12).
  replace (b + 2 + 2 * Z.of_nat 1 + 2 * Z.of_nat 2)%Z
    with (b + 8)%Z in H3 by
    (replace (Z.of_nat 1) with 1%Z by reflexivity;
     replace (Z.of_nat 2) with 2%Z by reflexivity; ring).
  cbn [repeat app] in H3.
  assert (H4 := round_dec_steps_zeros 1 2
                   (5 :: 0 :: 0 :: 0 :: 4 :: 1 :: 1 :: 0 :: rest')
                   (2 :: 0 :: []) (b + 8)%Z Hodd8 Hle11 Hle12).
  replace (b + 8 + 4)%Z with (b + 12)%Z in H4 by ring.
  cbn [repeat app] in H4.
  assert (H5 := round_skip_old_map 2
                   (2 :: 0 :: 0 :: 0 :: 0 :: 2 :: 0 :: [])
                   (1 :: 1 :: 0 :: rest')
                   (b + 12)%Z Hodd12).
  replace (b + 12 + 2 * Z.of_nat (2 + 3))%Z
    with (b + 22)%Z in H5 by (cbn [Nat.add Z.of_nat]; ring).
  eapply graph_steps_trans; [exact H1|].
  eapply graph_steps_trans; [exact H2|].
  eapply graph_steps_trans; [exact H3|].
  eapply graph_steps_trans; [exact H4|].
  eapply graph_steps_trans; [exact H5|].
  constructor.
Qed.

(* ---------------------------------------------------------------------
   12. 旧段映射链：回程保留 5 标记，状态 30 连续跳过任意多个旧记录

   回程状态 6 走过当前段记录后会遇到之前各轮留下的记录
   `5 0^(n+1)`。新增规则 (6,5)->(6,5,L) 让回程保留这些 5 标记；
   下一轮递减后，状态 20/30 再从右带连续跳过它们。
   --------------------------------------------------------------------- *)

Definition round_skip_ok (xs : list nat) : Prop :=
  forall x, In x xs -> x = 0%nat \/ x = 1%nat \/ x = 5%nat.

Definition round_record_ok (xs : list nat) : Prop :=
  forall x, In x xs -> x = 0%nat \/ x = 5%nat.

Lemma round_skip_ok_of_record : forall xs,
  round_record_ok xs -> round_skip_ok xs.
Proof.
  intros xs H x Hx.
  destruct (H x Hx) as [-> | ->].
  - left. reflexivity.
  - right. right. reflexivity.
Qed.

Lemma round_rule_30_any : forall x L rest b,
  (x = 0%nat \/ x = 1%nat \/ x = 5%nat) ->
  Z.odd b = true ->
  graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 30; snap_left := L; snap_head := x;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 30; snap_left := x :: L;
       snap_head := match rest with | [] => 0%nat | a :: _ => a end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros x L rest b Hx Hodd.
  destruct Hx as [-> | [-> | ->]];
    [ apply round_rule_30_0 | apply round_rule_30_1 | apply round_rule_30_5 ];
    exact Hodd.
Qed.

Lemma round_skip_records30 : forall xs L rest b,
  round_skip_ok xs ->
  Z.odd b = true ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 30; snap_left := L;
         snap_head := match xs with [] => 4%nat | a :: _ => a end;
         snap_right := match xs with [] => rest | _ :: r => r ++ 4 :: rest end;
         snap_base := b |})
    (encode_config
      {| snap_state := 20; snap_left := 4 :: rev xs ++ L;
         snap_head := match rest with [] => 0%nat | a :: _ => a end;
         snap_right := match rest with [] => [] | _ :: r => r end;
         snap_base := (b + 2 * Z.of_nat (length xs + 1))%Z |}).
Proof.
  induction xs as [| a xs' IH]; intros L rest b Hok Hodd.
  - cbn [rev app length].
    assert (H1 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 30; snap_left := L; snap_head := 4;
           snap_right := rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 20; snap_left := 4 :: L;
           snap_head := match rest with | [] => 0%nat | x :: _ => x end;
           snap_right := match rest with | [] => [] | _ :: r => r end;
           snap_base := (b + 2)%Z |})).
    { apply round_rule_30_4. exact Hodd. }
    econstructor; [exact H1|].
    replace (b + 2)%Z with (b + 2 * Z.of_nat (0 + 1))%Z by
      (cbn [Nat.add]; ring).
    constructor.
  - assert (Ha : a = 0%nat \/ a = 1%nat \/ a = 5%nat).
    { apply Hok. left. reflexivity. }
    assert (Hok' : round_skip_ok xs').
    { intros y Hy. apply Hok. right. exact Hy. }
    destruct xs' as [| a' xs''].
    + (* xs' = [] *)
      assert (H1 : graph_step unary_cycle_segment_program
        (encode_config
          {| snap_state := 30; snap_left := L; snap_head := a;
             snap_right := 4 :: rest; snap_base := b |}) =
        Some (encode_config
          {| snap_state := 30; snap_left := a :: L; snap_head := 4;
             snap_right := rest; snap_base := (b + 2)%Z |})).
      { apply round_rule_30_any; [exact Ha|exact Hodd]. }
      assert (H2 := IH (a :: L) rest (Z.add b 2) Hok' (z_odd_add_two b Hodd)).
      econstructor; [exact H1|].
      replace (b + 2 + 2 * Z.of_nat (length ([] : list nat) + 1))%Z
        with (b + 2 * Z.of_nat (length (a :: []) + 1))%Z in H2 by
        (cbn [length Nat.add]; rewrite !Nat2Z.inj_succ; ring).
      exact H2.
    + (* xs' = a' :: xs'' *)
      assert (H1 : graph_step unary_cycle_segment_program
        (encode_config
          {| snap_state := 30; snap_left := L; snap_head := a;
             snap_right := a' :: xs'' ++ 4 :: rest; snap_base := b |}) =
        Some (encode_config
          {| snap_state := 30; snap_left := a :: L; snap_head := a';
             snap_right := xs'' ++ 4 :: rest; snap_base := (b + 2)%Z |})).
      { apply round_rule_30_any; [exact Ha|exact Hodd]. }
      assert (H2 := IH (a :: L) rest (Z.add b 2) Hok' (z_odd_add_two b Hodd)).
      econstructor; [exact H1|].
      replace (rev (a' :: xs'') ++ a :: L)
        with (rev (a :: a' :: xs'') ++ L) in H2 by
        (cbn [rev]; rewrite <- app_assoc; reflexivity).
      replace (b + 2 + 2 * Z.of_nat (length (a' :: xs'') + 1))%Z
        with (b + 2 * Z.of_nat (length (a :: a' :: xs'') + 1))%Z in H2 by
        (cbn [length Nat.add]; rewrite !Nat2Z.inj_succ; lia).
      exact H2.
Qed.

Lemma round_skip_records20 : forall xs L rest b,
  round_skip_ok xs ->
  Z.odd b = true ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 20; snap_left := L; snap_head := 5;
         snap_right := xs ++ 4 :: rest; snap_base := b |})
    (encode_config
      {| snap_state := 20; snap_left := 4 :: rev xs ++ 5 :: L;
         snap_head := match rest with [] => 0%nat | a :: _ => a end;
         snap_right := match rest with [] => [] | _ :: r => r end;
         snap_base := (b + 2 * Z.of_nat (length xs + 2))%Z |}).
Proof.
  intros xs L rest b Hok Hodd.
  destruct xs as [| a xs'].
  - cbn [app].
    assert (H1 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 20; snap_left := L; snap_head := 5;
           snap_right := 4 :: rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 30; snap_left := 5 :: L; snap_head := 4;
           snap_right := rest; snap_base := (b + 2)%Z |})).
    { apply round_rule_20_5. exact Hodd. }
    assert (H2 := round_skip_records30 [] (5 :: L) rest (b + 2)
                     Hok (z_odd_add_two b Hodd)).
    econstructor; [exact H1|].
    replace (b + 2 + 2 * Z.of_nat (length ([] : list nat) + 1))%Z
      with (b + 2 * Z.of_nat (length ([] : list nat) + 2))%Z in H2 by
      (cbn [length Nat.add]; rewrite !Nat2Z.inj_succ; ring).
    exact H2.
  - assert (H1 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 20; snap_left := L; snap_head := 5;
           snap_right := a :: xs' ++ 4 :: rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 30; snap_left := 5 :: L; snap_head := a;
           snap_right := xs' ++ 4 :: rest; snap_base := (b + 2)%Z |})).
    { apply round_rule_20_5. exact Hodd. }
    assert (H2 := round_skip_records30 (a :: xs') (5 :: L) rest (b + 2)
                     Hok (z_odd_add_two b Hodd)).
    econstructor; [exact H1|].
    replace (b + 2 + 2 * Z.of_nat (length (a :: xs') + 1))%Z
      with (b + 2 * Z.of_nat (length (a :: xs') + 2))%Z in H2 by
      (rewrite !Nat2Z.inj_add; lia).
    exact H2.
Qed.

Lemma round_skip_left6_gen : forall x xs L rest b,
  (forall y, In y (x :: xs) -> y = 0%nat \/ y = 5%nat) ->
  Z.odd b = true ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 6; snap_left := xs ++ 2 :: L; snap_head := x;
         snap_right := rest; snap_base := b |})
    (encode_config
      {| snap_state := 7;
         snap_left := match L with [] => [] | _ :: r => r end;
         snap_head := match L with [] => 0%nat | a :: _ => a end;
         snap_right := 2 :: rev (x :: xs) ++ rest;
         snap_base := (b - 2 * Z.of_nat (length (x :: xs) + 1))%Z |}).
Proof.
  intros x xs. revert x.
  induction xs as [| y ys IH]; intros x L rest b Hok Hodd.
  - assert (Hx : x = 0%nat \/ x = 5%nat).
    { apply Hok. left. reflexivity. }
    assert (H1 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 6; snap_left := 2 :: L; snap_head := x;
           snap_right := rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 6; snap_left := L; snap_head := 2;
           snap_right := x :: rest; snap_base := (b - 2)%Z |})).
    { destruct Hx as [-> | ->];
        [ apply round_rule_6_0 | apply round_rule_6_5 ]; exact Hodd. }
    assert (H2 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 6; snap_left := L; snap_head := 2;
           snap_right := x :: rest; snap_base := (b - 2)%Z |}) =
      Some (encode_config
        {| snap_state := 7;
           snap_left := match L with [] => [] | _ :: r => r end;
           snap_head := match L with [] => 0%nat | a :: _ => a end;
           snap_right := 2 :: x :: rest;
           snap_base := ((b - 2) - 2)%Z |})).
    { apply round_rule_6_2. apply z_odd_sub_two. exact Hodd. }
    econstructor; [exact H1|].
    econstructor; [exact H2|].
    replace ((b - 2) - 2)%Z
      with (b - 2 * Z.of_nat (length (x :: []) + 1))%Z by
      (cbn [length Nat.add]; rewrite !Nat2Z.inj_succ; lia).
    constructor.
  - assert (Hx : x = 0%nat \/ x = 5%nat).
    { apply Hok. left. reflexivity. }
    assert (Hok' : forall z, In z (y :: ys) -> z = 0%nat \/ z = 5%nat).
    { intros z Hz. apply Hok. right. exact Hz. }
    assert (H1 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 6; snap_left := y :: ys ++ 2 :: L; snap_head := x;
           snap_right := rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 6; snap_left := ys ++ 2 :: L; snap_head := y;
           snap_right := x :: rest; snap_base := (b - 2)%Z |})).
    { destruct Hx as [-> | ->];
        [ apply round_rule_6_0 | apply round_rule_6_5 ]; exact Hodd. }
    assert (H2 := IH y L (x :: rest) (Z.sub b 2) Hok'
                     (z_odd_sub_two b Hodd)).
    econstructor; [exact H1|].
    replace (2 :: rev (y :: ys) ++ x :: rest)
      with (2 :: rev (x :: y :: ys) ++ rest) in H2 by
      (cbn [rev]; rewrite <- !app_assoc; reflexivity).
    replace ((b - 2) - 2 * Z.of_nat (length (y :: ys) + 1))%Z
      with (b - 2 * Z.of_nat (length (x :: y :: ys) + 1))%Z in H2 by
      (cbn [length Nat.add]; rewrite !Nat2Z.inj_succ; lia).
    exact H2.
Qed.

Lemma round_skip_zeros_to4_gen : forall nS mid L rest b,
  Z.odd b = true ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 6;
         snap_left := repeat 0 nS ++ 4 :: mid ++ 2 :: L;
         snap_head := 0; snap_right := rest; snap_base := b |})
    (encode_config
      {| snap_state := 6; snap_left := mid ++ 2 :: L; snap_head := 4;
         snap_right := repeat 0 (S nS) ++ rest;
         snap_base := (b - 2 * Z.of_nat (S nS))%Z |}).
Proof.
  induction nS as [| nS' IH]; intros mid L rest b Hodd.
  - cbn [repeat].
    assert (H1 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 6; snap_left := 4 :: mid ++ 2 :: L;
           snap_head := 0; snap_right := rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 6; snap_left := mid ++ 2 :: L; snap_head := 4;
           snap_right := 0 :: rest; snap_base := (b - 2)%Z |})).
    { apply round_rule_6_0. exact Hodd. }
    econstructor; [exact H1|].
    replace (b - 2)%Z with (b - 2 * Z.of_nat (S 0))%Z by
      (cbn [Nat.add]; ring).
    constructor.
  - cbn [repeat].
    assert (H1 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 6;
           snap_left := 0 :: repeat 0 nS' ++ 4 :: mid ++ 2 :: L;
           snap_head := 0; snap_right := rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 6;
           snap_left := repeat 0 nS' ++ 4 :: mid ++ 2 :: L;
           snap_head := 0; snap_right := 0 :: rest;
           snap_base := (b - 2)%Z |})).
    { apply round_rule_6_0. exact Hodd. }
    assert (H2 := IH mid L (0 :: rest) (Z.sub b 2) (z_odd_sub_two b Hodd)).
    econstructor; [exact H1|].
    replace (repeat 0 (S nS') ++ 0 :: rest)
      with (repeat 0 (S (S nS')) ++ rest) in H2 by
      (rewrite (repeat_succ_app 0 (S nS')); rewrite <- app_assoc; reflexivity).
    replace ((b - 2) - 2 * Z.of_nat (S nS'))%Z
      with (b - 2 * Z.of_nat (S (S nS')))%Z in H2 by
      (cbn [Nat.add]; rewrite !Nat2Z.inj_succ; ring).
    exact H2.
Qed.

Lemma round_skip_segment_map_gen : forall nS mid L rest b,
  round_record_ok mid ->
  Z.odd b = true ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 6;
         snap_left := repeat 0 nS ++ 4 :: mid ++ 2 :: L;
         snap_head := 1; snap_right := rest; snap_base := b |})
    (encode_config
      {| snap_state := 7;
         snap_left := match L with [] => [] | _ :: r => r end;
         snap_head := match L with [] => 0%nat | a :: _ => a end;
         snap_right := 2 :: rev mid ++ 5 :: repeat 0 nS ++ 0 :: rest;
         snap_base := (b - 2 * Z.of_nat (nS + length mid + 3))%Z |}).
Proof.
  intros nS mid L rest b Hok Hodd.
  destruct nS as [| nS'].
  - cbn [repeat].
    assert (H1 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 6; snap_left := 4 :: mid ++ 2 :: L;
           snap_head := 1; snap_right := rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 6; snap_left := mid ++ 2 :: L;
           snap_head := 4; snap_right := 0 :: rest;
           snap_base := (b - 2)%Z |})).
    { apply round_rule_6_1. exact Hodd. }
    destruct mid as [| m ms].
    + cbn [app rev].
      assert (H2 : graph_step unary_cycle_segment_program
        (encode_config
          {| snap_state := 6; snap_left := 2 :: L; snap_head := 4;
             snap_right := 0 :: rest; snap_base := (b - 2)%Z |}) =
        Some (encode_config
          {| snap_state := 6; snap_left := L; snap_head := 2;
             snap_right := 5 :: 0 :: rest;
             snap_base := ((b - 2) - 2)%Z |})).
      { apply round_rule_6_4. apply z_odd_sub_two. exact Hodd. }
      assert (H3 : graph_step unary_cycle_segment_program
        (encode_config
          {| snap_state := 6; snap_left := L; snap_head := 2;
             snap_right := 5 :: 0 :: rest;
             snap_base := ((b - 2) - 2)%Z |}) =
        Some (encode_config
          {| snap_state := 7;
             snap_left := match L with [] => [] | _ :: r => r end;
             snap_head := match L with [] => 0%nat | a :: _ => a end;
             snap_right := 2 :: 5 :: 0 :: rest;
             snap_base := (((b - 2) - 2) - 2)%Z |})).
      { apply round_rule_6_2. apply z_odd_sub_two.
        apply z_odd_sub_two. exact Hodd. }
      econstructor; [exact H1|].
      econstructor; [exact H2|].
      replace (((b - 2) - 2) - 2)%Z
        with (b - 2 * Z.of_nat (0 + length ([] : list nat) + 3))%Z in H3 by
        (cbn; ring).
      econstructor; [exact H3|].
      constructor.
    + assert (H2 : graph_step unary_cycle_segment_program
        (encode_config
          {| snap_state := 6; snap_left := m :: ms ++ 2 :: L;
             snap_head := 4; snap_right := 0 :: rest;
             snap_base := (b - 2)%Z |}) =
        Some (encode_config
          {| snap_state := 6; snap_left := ms ++ 2 :: L; snap_head := m;
             snap_right := 5 :: 0 :: rest;
             snap_base := ((b - 2) - 2)%Z |})).
      { apply round_rule_6_4. apply z_odd_sub_two. exact Hodd. }
      assert (H3 := round_skip_left6_gen m ms L (5 :: 0 :: rest)
                       ((b - 2) - 2)
                       Hok
                       (z_odd_sub_two (Z.sub b 2) (z_odd_sub_two b Hodd))).
      econstructor; [exact H1|].
      econstructor; [exact H2|].
      replace (((b - 2) - 2) - 2 * Z.of_nat (length (m :: ms) + 1))%Z
        with (b - 2 * Z.of_nat (0 + length (m :: ms) + 3))%Z in H3 by
        (cbn [Nat.add];
         rewrite (Nat2Z.inj_add (length (m :: ms)) 1),
                 (Nat2Z.inj_add (length (m :: ms)) 3); ring).
      exact H3.
  - cbn [repeat].
    assert (H1 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 6;
           snap_left := 0 :: repeat 0 nS' ++ 4 :: mid ++ 2 :: L;
           snap_head := 1; snap_right := rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 6;
           snap_left := repeat 0 nS' ++ 4 :: mid ++ 2 :: L;
           snap_head := 0; snap_right := 0 :: rest;
           snap_base := (b - 2)%Z |})).
    { apply round_rule_6_1. exact Hodd. }
    assert (H2 := round_skip_zeros_to4_gen nS' mid L (0 :: rest)
                     (Z.sub b 2) (z_odd_sub_two b Hodd)).
    assert (Hodd2 : Z.odd (((b - 2) - 2 * Z.of_nat (S nS'))) = true).
    { apply z_odd_sub_two_n. apply z_odd_sub_two. exact Hodd. }
    assert (H3 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 6; snap_left := mid ++ 2 :: L; snap_head := 4;
           snap_right := repeat 0 (S nS') ++ 0 :: rest;
           snap_base := ((b - 2) - 2 * Z.of_nat (S nS'))%Z |}) =
      Some (encode_config
        {| snap_state := 6;
           snap_left := match mid ++ 2 :: L with
                        | [] => [] | _ :: r => r
                        end;
           snap_head := match mid ++ 2 :: L with
                        | [] => 0%nat | a :: _ => a
                        end;
           snap_right := 5 :: repeat 0 (S nS') ++ 0 :: rest;
           snap_base := (((b - 2) - 2 * Z.of_nat (S nS')) - 2)%Z |})).
    { apply round_rule_6_4. exact Hodd2. }
    destruct mid as [| m ms].
    + cbn [app rev].
      assert (H4 : graph_step unary_cycle_segment_program
        (encode_config
          {| snap_state := 6; snap_left := L; snap_head := 2;
             snap_right := 5 :: repeat 0 (S nS') ++ 0 :: rest;
             snap_base := (((b - 2) - 2 * Z.of_nat (S nS')) - 2)%Z |}) =
        Some (encode_config
          {| snap_state := 7;
             snap_left := match L with [] => [] | _ :: r => r end;
             snap_head := match L with [] => 0%nat | a :: _ => a end;
             snap_right := 2 :: 5 :: repeat 0 (S nS') ++ 0 :: rest;
             snap_base := ((((b - 2) - 2 * Z.of_nat (S nS')) - 2) - 2)%Z |})).
      { apply round_rule_6_2.
        apply z_odd_sub_two. exact Hodd2. }
      econstructor; [exact H1|].
      eapply graph_steps_trans; [exact H2|].
      econstructor; [exact H3|].
      replace (((((b - 2) - 2 * Z.of_nat (S nS')) - 2) - 2))%Z
        with (b - 2 * Z.of_nat (S nS' + 0 + 3))%Z in H4 by
        (cbn [Nat.add]; rewrite !Nat2Z.inj_succ, !Nat2Z.inj_add; ring).
      econstructor; [exact H4|].
      constructor.
    + assert (H4 := round_skip_left6_gen m ms L
                     (5 :: repeat 0 (S nS') ++ 0 :: rest)
                     (((b - 2) - 2 * Z.of_nat (S nS')) - 2)
                     Hok
                     (z_odd_sub_two ((b - 2) - 2 * Z.of_nat (S nS'))
                                    Hodd2)).
      econstructor; [exact H1|].
      eapply graph_steps_trans; [exact H2|].
      econstructor; [exact H3|].
      replace (((((b - 2) - 2 * Z.of_nat (S nS')) - 2)
                - 2 * Z.of_nat (length (m :: ms) + 1)))%Z
        with (b - 2 * Z.of_nat (S nS' + length (m :: ms) + 3))%Z in H4 by
        (cbn [Nat.add]; rewrite !Nat2Z.inj_succ, !Nat2Z.inj_add; ring).
      exact H4.
Qed.

Lemma round_return_gen : forall nS mid m j L0 rest' b,
  round_record_ok mid ->
  Z.odd b = true ->
  1 <= m -> 1 <= j ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 25;
         snap_left := 1 :: repeat 0 nS ++ 4 :: mid ++ 2 ::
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
                       (2 :: rev mid ++ 5 :: repeat 0 nS ++ 0 ::
                        4 :: rest');
         snap_base := (b - 2 * Z.of_nat nS - 2 * Z.of_nat j
                       - 2 * Z.of_nat m - 8 - 2 * Z.of_nat (length mid))%Z |}).
Proof.
  intros nS mid m j L0 rest' b Hok Hodd Hm Hj.
  assert (H1 : graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 25;
         snap_left := 1 :: repeat 0 nS ++ 4 :: mid ++ 2 ::
                      0 :: ((repeat 0 j ++ repeat 1 (m - 1) ++ [0]) ++
                            2 :: 0 :: L0);
         snap_head := 4; snap_right := rest'; snap_base := b |}) =
    Some (encode_config
      {| snap_state := 6;
         snap_left := repeat 0 nS ++ 4 :: mid ++ 2 ::
                      0 :: ((repeat 0 j ++ repeat 1 (m - 1) ++ [0]) ++
                            2 :: 0 :: L0);
         snap_head := 1; snap_right := 4 :: rest';
         snap_base := (b - 2)%Z |})).
  { apply round_rule_25_4. exact Hodd. }
  assert (H2 := round_skip_segment_map_gen nS mid
                   (0 :: ((repeat 0 j ++ repeat 1 (m - 1) ++ [0]) ++
                          2 :: 0 :: L0))
                   (4 :: rest') (Z.sub b 2) Hok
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
  assert (Hodd3 : Z.odd ((b - 2) - 2 * Z.of_nat (nS + length mid + 3)) = true).
  { apply z_odd_sub_two_n. apply z_odd_sub_two. exact Hodd. }
  assert (H3 := round_skip_left7 0%nat
                   (repeat 0%nat j ++ repeat 1%nat (m - 1) ++ [0%nat])
                   (0 :: L0)
                   (2 :: rev mid ++ 5 :: repeat 0 nS ++ 0 :: 4 :: rest')
                   ((b - 2) - 2 * Z.of_nat (nS + length mid + 3))%Z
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
           (2 :: rev mid ++ 5 :: repeat 0 nS ++ 0 :: 4 :: rest'))
    with (0 :: ((repeat 1 (m - 1) ++ repeat 0 (j + 1)) ++
                (2 :: rev mid ++ 5 :: repeat 0 nS ++ 0 :: 4 :: rest'))) by
    (cbn [app]; reflexivity).
  econstructor.
  { apply round_rule_9_2.
    apply z_odd_add_two.
    apply z_odd_sub_two_n.
    apply z_odd_sub_two_n.
    apply z_odd_sub_two. exact Hodd. }
  replace (length (0 :: repeat 0 j ++ repeat 1 (m - 1) ++ [0]))
    with (j + m + 1) by (symmetry; apply length_xs7; lia).
  replace ((b - 2 - 2 * Z.of_nat (nS + length mid + 3)
            - 2 * Z.of_nat (j + m + 1 + 1)) + 2 + 2)%Z
    with (b - 2 * Z.of_nat nS - 2 * Z.of_nat j
          - 2 * Z.of_nat m - 8 - 2 * Z.of_nat (length mid))%Z by
    (rewrite !Nat2Z.inj_add; lia).
  constructor.
Qed.

(* ---------------------------------------------------------------------
   13. k 轮归纳：记录列表、轮次起点与整段处理
   --------------------------------------------------------------------- *)

Fixpoint round_records (ps : list nat) : list nat :=
  match ps with
  | [] => []
  | p :: ps' => 5 :: repeat 0 p ++ 0 :: round_records ps'
  end.

Fixpoint round_segments (ns : list nat) : list nat :=
  match ns with
  | [] => [4]
  | n :: ns' => 4 :: repeat 1 n ++ 0 :: round_segments ns'
  end.

Definition round_start (ps remaining : list nat) (L0 : list nat) (b : Z) : snapshot :=
  {| snap_state := 1; snap_left := 2 :: 0 :: L0; snap_head := 0;
     snap_right := repeat 1 (length remaining) ++
                   repeat 0 (length ps + 1) ++
                   2 :: round_records ps ++ round_segments remaining;
     snap_base := b |}.

Lemma round_records_ok : forall ps,
  round_record_ok (round_records ps).
Proof.
  induction ps as [| p ps IH]; intros x Hx.
  - cbn [round_records] in Hx. inversion Hx.
  - cbn [round_records] in Hx.
    destruct Hx as [-> | Hx].
    + right. reflexivity.
    + apply in_app_or in Hx. destruct Hx as [Hx | Hx].
      * left. exact (in_repeat_zero x p Hx).
      * simpl in Hx. destruct Hx as [Hx0 | Hx].
        -- left. symmetry. exact Hx0.
        -- apply IH. exact Hx.
Qed.

Lemma round_skip_segment_map_gen0 : forall mid L rest b,
  round_record_ok mid ->
  Z.odd b = true ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 6; snap_left := 4 :: mid ++ 2 :: L;
         snap_head := 0; snap_right := rest; snap_base := b |})
    (encode_config
      {| snap_state := 7;
         snap_left := match L with [] => [] | _ :: r => r end;
         snap_head := match L with [] => 0%nat | a :: _ => a end;
         snap_right := 2 :: rev mid ++ 5 :: 0 :: rest;
         snap_base := (b - 2 * Z.of_nat (length mid + 3))%Z |}).
Proof.
  intros mid L rest b Hok Hodd.
  assert (H1 : graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 6; snap_left := 4 :: mid ++ 2 :: L;
         snap_head := 0; snap_right := rest; snap_base := b |}) =
    Some (encode_config
      {| snap_state := 6; snap_left := mid ++ 2 :: L; snap_head := 4;
         snap_right := 0 :: rest; snap_base := (b - 2)%Z |})).
  { apply round_rule_6_0. exact Hodd. }
  destruct mid as [| m ms].
  - cbn [app rev].
    assert (H2 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 6; snap_left := 2 :: L; snap_head := 4;
           snap_right := 0 :: rest; snap_base := (b - 2)%Z |}) =
      Some (encode_config
        {| snap_state := 6; snap_left := L; snap_head := 2;
           snap_right := 5 :: 0 :: rest;
           snap_base := ((b - 2) - 2)%Z |})).
    { apply round_rule_6_4. apply z_odd_sub_two. exact Hodd. }
    assert (H3 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 6; snap_left := L; snap_head := 2;
           snap_right := 5 :: 0 :: rest;
           snap_base := ((b - 2) - 2)%Z |}) =
      Some (encode_config
        {| snap_state := 7;
           snap_left := match L with [] => [] | _ :: r => r end;
           snap_head := match L with [] => 0%nat | a :: _ => a end;
           snap_right := 2 :: 5 :: 0 :: rest;
           snap_base := (((b - 2) - 2) - 2)%Z |})).
    { apply round_rule_6_2. apply z_odd_sub_two.
      apply z_odd_sub_two. exact Hodd. }
    econstructor; [exact H1|].
    econstructor; [exact H2|].
    replace (((b - 2) - 2) - 2)%Z
      with (b - 2 * Z.of_nat (0 + length ([] : list nat) + 3))%Z in H3 by
      (cbn; ring).
    econstructor; [exact H3|].
    constructor.
  - assert (H2 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 6; snap_left := m :: ms ++ 2 :: L;
           snap_head := 4; snap_right := 0 :: rest;
           snap_base := (b - 2)%Z |}) =
      Some (encode_config
        {| snap_state := 6; snap_left := ms ++ 2 :: L; snap_head := m;
           snap_right := 5 :: 0 :: rest;
           snap_base := ((b - 2) - 2)%Z |})).
    { apply round_rule_6_4. apply z_odd_sub_two. exact Hodd. }
    assert (H3 := round_skip_left6_gen m ms L (5 :: 0 :: rest)
                     ((b - 2) - 2) Hok
                     (z_odd_sub_two (Z.sub b 2) (z_odd_sub_two b Hodd))).
    econstructor; [exact H1|].
    econstructor; [exact H2|].
    replace (((b - 2) - 2) - 2 * Z.of_nat (length (m :: ms) + 1))%Z
      with (b - 2 * Z.of_nat (0 + length (m :: ms) + 3))%Z in H3 by
      (cbn [Nat.add];
       rewrite (Nat2Z.inj_add (length (m :: ms)) 1),
               (Nat2Z.inj_add (length (m :: ms)) 3); ring).
    exact H3.
Qed.

Lemma round_return_gen0 : forall mid m j L0 rest' b,
  round_record_ok mid ->
  Z.odd b = true ->
  1 <= m -> 1 <= j ->
  graph_steps unary_cycle_segment_program
    (encode_config
      {| snap_state := 25;
         snap_left := 0 :: 4 :: mid ++ 2 ::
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
                       (2 :: rev mid ++ 5 :: 0 :: 4 :: rest');
         snap_base := (b - 2 * Z.of_nat j - 2 * Z.of_nat m - 8
                       - 2 * Z.of_nat (length mid))%Z |}).
Proof.
  intros mid m j L0 rest' b Hok Hodd Hm Hj.
  assert (H1 : graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 25;
         snap_left := 0 :: 4 :: mid ++ 2 ::
                      0 :: ((repeat 0 j ++ repeat 1 (m - 1) ++ [0]) ++
                            2 :: 0 :: L0);
         snap_head := 4; snap_right := rest'; snap_base := b |}) =
    Some (encode_config
      {| snap_state := 6;
         snap_left := 4 :: mid ++ 2 ::
                      0 :: ((repeat 0 j ++ repeat 1 (m - 1) ++ [0]) ++
                            2 :: 0 :: L0);
         snap_head := 0; snap_right := 4 :: rest';
         snap_base := (b - 2)%Z |})).
  { apply round_rule_25_4. exact Hodd. }
  assert (H2 := round_skip_segment_map_gen0 mid
                   (0 :: ((repeat 0 j ++ repeat 1 (m - 1) ++ [0]) ++
                          2 :: 0 :: L0))
                   (4 :: rest') (Z.sub b 2) Hok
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
  assert (Hodd3 : Z.odd ((b - 2) - 2 * Z.of_nat (0 + length mid + 3)) = true).
  { apply z_odd_sub_two_n. apply z_odd_sub_two. exact Hodd. }
  assert (H3 := round_skip_left7 0%nat
                   (repeat 0%nat j ++ repeat 1%nat (m - 1) ++ [0%nat])
                   (0 :: L0)
                   (2 :: rev mid ++ 5 :: 0 :: 4 :: rest')
                   ((b - 2) - 2 * Z.of_nat (0 + length mid + 3))%Z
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
           (2 :: rev mid ++ 5 :: 0 :: 4 :: rest'))
    with (0 :: ((repeat 1 (m - 1) ++ repeat 0 (j + 1)) ++
                (2 :: rev mid ++ 5 :: 0 :: 4 :: rest'))) by
    (cbn [app]; reflexivity).
  econstructor.
  { apply round_rule_9_2.
    apply z_odd_add_two.
    apply z_odd_sub_two_n.
    apply z_odd_sub_two_n.
    apply z_odd_sub_two. exact Hodd. }
  replace (length (0 :: repeat 0 j ++ repeat 1 (m - 1) ++ [0]))
    with (j + m + 1) by (symmetry; apply length_xs7; lia).
  replace ((b - 2 - 2 * Z.of_nat (0 + length mid + 3)
            - 2 * Z.of_nat (j + m + 1 + 1)) + 2 + 2)%Z
    with (b - 2 * Z.of_nat j - 2 * Z.of_nat m - 8
          - 2 * Z.of_nat (length mid))%Z by
    (cbn [Nat.add]; rewrite !Nat2Z.inj_add; lia).
  constructor.
Qed.

Lemma round_step_right_eq : forall lr n rest',
  repeat 1 lr ++ repeat 0 2 ++
  2 :: 5 :: (repeat 0 n ++ [0]) ++ 4 :: rest'
  = ((repeat 1 lr ++ repeat 0 2) ++
     (2 :: 5 :: repeat 0 n ++ 0 :: 4 :: rest')).
Proof.
  intros. repeat rewrite <- app_assoc. cbn [repeat app]. reflexivity.
Qed.

Lemma round_step_nil : forall n remaining rest' L0 b,
  round_segments remaining = 4 :: rest' ->
  Z.odd b = true ->
  graph_steps unary_cycle_segment_program
    (encode_config (round_start [] (n :: remaining) L0 b))
    (encode_config (round_start [n] remaining L0 b)).
Proof.
  intros n remaining rest' L0 b Hseg Hodd.
  unfold round_start.
  cbn [length round_records round_segments segments app].
  rewrite Hseg.
  assert (Hm : 1 <= S (length remaining)) by lia.
  assert (H1 := round_count_steps_zeros (S (length remaining)) 1
                   (2 :: 0 :: L0) b
                   (4 :: repeat 1 n ++ 0 :: 4 :: rest')
                   Hodd Hm (le_n 1)).
  cbn [repeat Nat.sub].
  assert (Hodd1 : Z.odd (b + 2 * Z.of_nat (S (length remaining))
                         + 2 * Z.of_nat 1) = true).
  { replace (b + 2 * Z.of_nat (S (length remaining)) + 2 * Z.of_nat 1)%Z
      with (b + 2 * Z.of_nat (S (length remaining) + 1))%Z by
      (rewrite Nat2Z.inj_add; cbn; lia).
    apply z_odd_add_two_n. exact Hodd. }
  assert (H2 := round_dec_steps_zeros (S (length remaining)) 1
                   (4 :: repeat 1 n ++ 0 :: 4 :: rest')
                   (2 :: 0 :: L0)
                   (b + 2 * Z.of_nat (S (length remaining))
                    + 2 * Z.of_nat 1)
                   Hodd1 Hm (le_n 1)).
  cbn [repeat Nat.sub].
  replace (S (length remaining) - 1) with (length remaining) in H2 by lia.
  assert (Hodd2 : Z.odd ((b + 2 * Z.of_nat (S (length remaining))
                          + 2 * Z.of_nat 1) + 4) = true).
  { replace (((b + 2 * Z.of_nat (S (length remaining))
               + 2 * Z.of_nat 1) + 4))%Z
      with (b + 2 * Z.of_nat (S (length remaining) + 3))%Z by
      (rewrite !Nat2Z.inj_add; cbn; lia).
    apply z_odd_add_two_n. exact Hodd. }
  assert (H3 : graph_step unary_cycle_segment_program
    (encode_config
      {| snap_state := 20;
         snap_left := 2 :: repeat 0 2 ++ repeat 1 (length remaining)
                      ++ 0 :: 2 :: 0 :: L0;
         snap_head := 4;
         snap_right := repeat 1 n ++ 0 :: 4 :: rest';
         snap_base := ((b + 2 * Z.of_nat (S (length remaining))
                        + 2 * Z.of_nat 1) + 4)%Z |}) =
    Some (encode_config
      {| snap_state := 20;
         snap_left := 4 :: 2 :: repeat 0 2 ++ repeat 1 (length remaining)
                      ++ 0 :: 2 :: 0 :: L0;
         snap_head := match repeat 1 n ++ 0 :: 4 :: rest' with
                      | [] => 0%nat | a :: _ => a
                      end;
         snap_right := match repeat 1 n ++ 0 :: 4 :: rest' with
                       | [] => [] | _ :: r => r
                       end;
         snap_base := (((b + 2 * Z.of_nat (S (length remaining))
                         + 2 * Z.of_nat 1) + 4) + 2)%Z |})).
  { apply round_rule_20_4.
    replace (((b + 2 * Z.of_nat (S (length remaining))
               + 2 * Z.of_nat 1) + 4))%Z
      with (b + 2 * Z.of_nat (S (length remaining) + 3))%Z by
      (rewrite !Nat2Z.inj_add; cbn; lia).
    apply z_odd_add_two_n. exact Hodd. }
  destruct n as [| [| n'']].
  - cbn [repeat].
    assert (H4 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 20;
           snap_left := 4 :: 2 :: repeat 0 2 ++ repeat 1 (length remaining)
                        ++ 0 :: 2 :: 0 :: L0;
           snap_head := 0; snap_right := 4 :: rest';
           snap_base := (((b + 2 * Z.of_nat (S (length remaining))
                           + 2 * Z.of_nat 1) + 4) + 2)%Z |}) =
      Some (encode_config
        {| snap_state := 25;
           snap_left := 0 :: 4 :: 2 :: repeat 0 2
                        ++ repeat 1 (length remaining)
                        ++ 0 :: 2 :: 0 :: L0;
           snap_head := 4; snap_right := rest';
           snap_base := ((((b + 2 * Z.of_nat (S (length remaining))
                            + 2 * Z.of_nat 1) + 4) + 2) + 2)%Z |})).
    { apply round_rule_20_0.
      replace ((((b + 2 * Z.of_nat (S (length remaining))
                 + 2 * Z.of_nat 1) + 4) + 2))%Z
        with (b + 2 * Z.of_nat (S (length remaining) + 4))%Z by
        (rewrite !Nat2Z.inj_add; cbn; lia).
      apply z_odd_add_two_n. exact Hodd. }
    assert (Hodd4 : Z.odd ((((b + 2 * Z.of_nat (S (length remaining))
                              + 2 * Z.of_nat 1) + 4) + 2) + 2) = true).
    { replace ((((b + 2 * Z.of_nat (S (length remaining))
                  + 2 * Z.of_nat 1) + 4) + 2) + 2)%Z
        with (b + 2 * Z.of_nat (S (length remaining) + 5))%Z by
        (rewrite !Nat2Z.inj_add; cbn; lia).
      apply z_odd_add_two_n. exact Hodd. }
    assert (H5 := round_return_gen0 [] (S (length remaining)) 1 L0 rest'
                     ((((b + 2 * Z.of_nat (S (length remaining))
                         + 2 * Z.of_nat 1) + 4) + 2) + 2)
                     (round_records_ok []) Hodd4 Hm (le_n 1)).
    replace (0 :: 4 :: [] ++ 2 :: 0 ::
             (repeat 0 1 ++ repeat 1 (S (length remaining) - 1) ++ [0]) ++
             2 :: 0 :: L0)
      with (0 :: 4 :: 2 :: repeat 0 2 ++ repeat 1 (length remaining) ++
            0 :: 2 :: 0 :: L0) in H5 by
      (replace (S (length remaining) - 1) with (length remaining) by lia;
       cbn [repeat app]; rewrite <- app_assoc; reflexivity).
    eapply graph_steps_trans; [exact H1|].
    eapply graph_steps_trans; [exact H2|].
    econstructor; [exact H3|].
    econstructor; [exact H4|].
    replace (S (length remaining) - 1) with (length remaining) in H5 by lia.
    cbn [rev app] in H5.
    replace ((b + 2 * Z.of_nat (S (length remaining)) + 2 * Z.of_nat 1) + 4 + 2 + 2
             - 2 * Z.of_nat 1 - 2 * Z.of_nat (S (length remaining)) - 8
             - 2 * Z.of_nat (length ([] : list nat)))%Z with b in H5 by
      (cbn [length]; lia).
    eapply graph_steps_trans; [exact H5|].
    match goal with
    | |- graph_steps _ (encode_config ?A) (encode_config ?B) =>
        assert (Heq : A = B)
    end.
    { f_equal.
      all: try reflexivity.
      repeat rewrite <- app_assoc.
      cbn [repeat rev app round_records round_segments].
      reflexivity. }
    { rewrite Heq. constructor. }
  - cbn [repeat].
    assert (Hodd3 : Z.odd (((b + 2 * Z.of_nat (S (length remaining))
                             + 2 * Z.of_nat 1) + 4) + 2) = true).
    { replace (((b + 2 * Z.of_nat (S (length remaining))
                 + 2 * Z.of_nat 1) + 4) + 2)%Z
        with (b + 2 * Z.of_nat (S (length remaining) + 4))%Z by
        (rewrite !Nat2Z.inj_add; cbn; lia).
      apply z_odd_add_two_n. exact Hodd. }
    assert (H4 := round_segment_one_bare
                     (2 :: repeat 0 2 ++ repeat 1 (length remaining)
                      ++ 0 :: 2 :: 0 :: L0)
                     ((((b + 2 * Z.of_nat (S (length remaining))
                         + 2 * Z.of_nat 1) + 4) + 2))
                     (4 :: rest') Hodd3).
    eapply graph_steps_trans; [exact H1|].
    eapply graph_steps_trans; [exact H2|].
    econstructor; [exact H3|].
    eapply graph_steps_trans; [exact H4|].
    assert (Hodd4 : Z.odd ((((b + 2 * Z.of_nat (S (length remaining))
                              + 2 * Z.of_nat 1) + 4) + 2) + 4) = true).
    { replace ((((b + 2 * Z.of_nat (S (length remaining))
                  + 2 * Z.of_nat 1) + 4) + 2) + 4)%Z
        with (b + 2 * Z.of_nat (S (length remaining) + 6))%Z by
        (rewrite !Nat2Z.inj_add; cbn; lia).
      apply z_odd_add_two_n. exact Hodd. }
    assert (H5 := round_return_gen 1 [] (S (length remaining)) 1 L0 rest'
                     ((((b + 2 * Z.of_nat (S (length remaining))
                         + 2 * Z.of_nat 1) + 4) + 2) + 4)
                     (round_records_ok []) Hodd4 Hm (le_n 1)).
    replace (S (length remaining) - 1) with (length remaining) in H5 by lia.
    assert (Hleft :
      1 :: 0 :: 4 :: 2 :: repeat 0 2 ++ repeat 1 (length remaining) ++
      0 :: 2 :: 0 :: L0
      = 1 :: repeat 0 1 ++ 4 :: [] ++ 2 :: 0 ::
        (repeat 0 1 ++ repeat 1 (length remaining) ++ [0]) ++
        2 :: 0 :: L0).
    { cbn [repeat app]. repeat rewrite <- app_assoc. reflexivity. }
    rewrite <- Hleft in H5.
    cbn [rev app] in H5.
    replace ((b + 2 * Z.of_nat (S (length remaining)) + 2 * Z.of_nat 1) + 4 + 2 + 4
             - 2 * Z.of_nat 1 - 2 * Z.of_nat 1
             - 2 * Z.of_nat (S (length remaining)) - 8
             - 2 * Z.of_nat (length ([] : list nat)))%Z with b in H5 by
      (cbn [length]; lia).
    eapply graph_steps_trans; [exact H5|].
    match goal with
    | |- graph_steps _ (encode_config ?A) (encode_config ?B) =>
        assert (Heq : A = B)
    end.
    { f_equal.
      all: try reflexivity.
      repeat rewrite <- app_assoc.
      cbn [repeat rev app round_records round_segments].
      reflexivity. }
    { rewrite Heq. constructor. }
  - cbn [repeat].
    assert (Hodd3 : Z.odd (((b + 2 * Z.of_nat (S (length remaining))
                             + 2 * Z.of_nat 1) + 4) + 2) = true).
    { replace (((b + 2 * Z.of_nat (S (length remaining))
                 + 2 * Z.of_nat 1) + 4) + 2)%Z
        with (b + 2 * Z.of_nat (S (length remaining) + 4))%Z by
        (rewrite !Nat2Z.inj_add; cbn; lia).
      apply z_odd_add_two_n. exact Hodd. }
    assert (H4 := round_segment_succ_bare n''
                     (2 :: repeat 0 2 ++ repeat 1 (length remaining)
                      ++ 0 :: 2 :: 0 :: L0)
                     ((((b + 2 * Z.of_nat (S (length remaining))
                         + 2 * Z.of_nat 1) + 4) + 2))
                     (4 :: rest') Hodd3).
    replace (n'' + 1 + 1) with (S (S n'')) in H4 by lia.
    eapply graph_steps_trans; [exact H1|].
    eapply graph_steps_trans; [exact H2|].
    econstructor; [exact H3|].
    eapply graph_steps_trans; [exact H4|].
    assert (Hodd4 : Z.odd ((((b + 2 * Z.of_nat (S (length remaining))
                              + 2 * Z.of_nat 1) + 4) + 2)
                            + 2 * Z.of_nat n'' + 6) = true).
    { replace ((((b + 2 * Z.of_nat (S (length remaining))
                  + 2 * Z.of_nat 1) + 4) + 2)
               + 2 * Z.of_nat n'' + 6)%Z
        with (b + 2 * Z.of_nat (S (length remaining) + n'' + 7))%Z by
        (rewrite !Nat2Z.inj_add, !Nat2Z.inj_succ; ring).
      apply z_odd_add_two_n. exact Hodd. }
    assert (H5 := round_return_gen (S (S n'')) [] (S (length remaining)) 1 L0 rest'
                     ((((b + 2 * Z.of_nat (S (length remaining))
                         + 2 * Z.of_nat 1) + 4) + 2) + 2 * Z.of_nat n'' + 6)
                     (round_records_ok []) Hodd4 Hm (le_n 1)).
    replace (S (length remaining) - 1) with (length remaining) in H5 by lia.
    assert (Hleft :
      1 :: repeat 0 (S (S n'')) ++ 4 :: 2 :: repeat 0 2 ++
      repeat 1 (length remaining) ++ 0 :: 2 :: 0 :: L0
      = 1 :: repeat 0 (S (S n'')) ++ 4 :: [] ++ 2 :: 0 ::
        (repeat 0 1 ++ repeat 1 (length remaining) ++ [0]) ++
        2 :: 0 :: L0).
    { cbn [repeat app]. repeat rewrite <- app_assoc. reflexivity. }
    rewrite <- Hleft in H5.
    cbn [rev app] in H5.
    replace ((b + 2 * Z.of_nat (S (length remaining)) + 2 * Z.of_nat 1) + 4 + 2
             + 2 * Z.of_nat n'' + 6
             - 2 * Z.of_nat (S (S n'')) - 2 * Z.of_nat 1
             - 2 * Z.of_nat (S (length remaining)) - 8
             - 2 * Z.of_nat (length ([] : list nat)))%Z with b in H5 by
      (cbn [length]; rewrite Nat2Z.inj_succ; lia).
    eapply graph_steps_trans; [exact H5|].
    match goal with
    | |- graph_steps _ (encode_config ?A) (encode_config ?B) =>
        assert (Heq : A = B)
    end.
    { f_equal.
      all: try reflexivity.
      repeat rewrite <- app_assoc.
      cbn [repeat rev app round_records round_segments].
      reflexivity. }
    { rewrite Heq. constructor. }
Qed.

Lemma round_records_app_last : forall ps p,
  round_records (ps ++ [p]) = round_records ps ++ 5 :: repeat 0 p ++ [0].
Proof.
  induction ps as [| q qs IH]; intros p.
  - cbn [app round_records]. reflexivity.
  - cbn [app round_records]. rewrite IH.
    repeat rewrite <- app_assoc. cbn [app]. reflexivity.
Qed.

Lemma round_skip_ok_tail : forall p ps,
  round_skip_ok (repeat 0 p ++ 0 :: round_records ps).
Proof.
  intros p ps x Hx.
  apply in_app_or in Hx. destruct Hx as [Hx | Hx].
  - left. exact (in_repeat_zero x p Hx).
  - simpl in Hx. destruct Hx as [-> | Hx].
    + left. reflexivity.
    + destruct (round_records_ok ps x Hx) as [-> | ->].
      * left. reflexivity.
      * right. right. reflexivity.
Qed.

Lemma round_record_ok_tail : forall p ps,
  round_record_ok (repeat 0 p ++ 0 :: round_records ps).
Proof.
  intros p ps x Hx.
  apply in_app_or in Hx. destruct Hx as [Hx | Hx].
  - left. exact (in_repeat_zero x p Hx).
  - simpl in Hx. destruct Hx as [-> | Hx].
    + left. reflexivity.
    + destruct (round_records_ok ps x Hx) as [-> | ->].
      * left. reflexivity.
      * right. reflexivity.
Qed.

Lemma round_record_ok_rev_mid : forall xs,
  round_record_ok xs -> round_record_ok (rev xs ++ [5]).
Proof.
  intros xs H y Hy.
  apply in_app_or in Hy. destruct Hy as [Hy | Hy].
  - apply H. apply in_rev. exact Hy.
  - simpl in Hy. destruct Hy as [-> | Hy].
    + right. reflexivity.
    + inversion Hy.
Qed.

Lemma round_rev_mid : forall xs,
  rev (rev xs ++ [5]) = 5 :: xs.
Proof.
  intros xs.
  rewrite rev_app_distr.
  cbn [rev app].
  rewrite rev_involutive.
  reflexivity.
Qed.

Lemma round_length_rev_mid : forall xs,
  length (rev xs ++ [5]) = length xs + 1.
Proof.
  intros xs.
  rewrite length_app, length_rev.
  cbn [length].
  lia.
Qed.

Lemma z_odd_add_four : forall b, Z.odd b = true -> Z.odd (b + 4) = true.
Proof.
  intros b H.
  replace (b + 4)%Z with (b + 2 * Z.of_nat 2)%Z by ring.
  apply z_odd_add_two_n. exact H.
Qed.

Lemma z_odd_add_six : forall b, Z.odd b = true -> Z.odd (b + 6) = true.
Proof.
  intros b H.
  replace (b + 6)%Z with (b + 2 * Z.of_nat 3)%Z by ring.
  apply z_odd_add_two_n. exact H.
Qed.

Lemma round_step_cons : forall p ps n remaining rest' L0 b,
  round_segments remaining = 4 :: rest' ->
  Z.odd b = true ->
  graph_steps unary_cycle_segment_program
    (encode_config (round_start (p :: ps) (n :: remaining) L0 b))
    (encode_config (round_start ((p :: ps) ++ [n]) remaining L0 b)).
Proof.
  intros p ps n remaining rest' L0 b Hseg Hodd.
  unfold round_start.
  cbn [length round_records round_segments app].
  rewrite Hseg.
  set (xs := repeat 0 p ++ 0 :: round_records ps).
  assert (Hm : 1 <= S (length remaining)) by lia.
  assert (Hj : 1 <= S (length ps) + 1) by lia.
  assert (H1 := round_count_steps_zeros (S (length remaining)) (S (length ps) + 1)
                   (2 :: 0 :: L0) b
                   (round_records (p :: ps) ++ round_segments (n :: remaining))
                   Hodd Hm Hj).
  assert (Hodd1 : Z.odd (b + 2 * Z.of_nat (S (length remaining))
                            + 2 * Z.of_nat (S (length ps) + 1)) = true).
  { apply z_odd_add_two_n. apply z_odd_add_two_n. exact Hodd. }
  assert (H2 := round_dec_steps_zeros (S (length remaining)) (S (length ps) + 1)
                   (round_records (p :: ps) ++ round_segments (n :: remaining))
                   (2 :: 0 :: L0)
                   (b + 2 * Z.of_nat (S (length remaining))
                      + 2 * Z.of_nat (S (length ps) + 1))
                   Hodd1 Hm Hj).
  replace (S (length remaining) - 1) with (length remaining) in H2 by lia.
  assert (Hodd2 : Z.odd (((b + 2 * Z.of_nat (S (length remaining))
                             + 2 * Z.of_nat (S (length ps) + 1)) + 4)) = true).
  { apply z_odd_add_four. apply z_odd_add_two_n. apply z_odd_add_two_n. exact Hodd. }
  assert (Hokxs : round_skip_ok xs).
  { unfold xs. apply round_skip_ok_tail. }
  assert (H3 := round_skip_records20 xs
                   (2 :: repeat 0 (S (length ps) + 1 + 1) ++
                       repeat 1 (length remaining) ++ 0 :: 2 :: 0 :: L0)
                   (repeat 1 n ++ 0 :: 4 :: rest')
                   ((b + 2 * Z.of_nat (S (length remaining))
                     + 2 * Z.of_nat (S (length ps) + 1)) + 4)
                   Hokxs Hodd2).
  destruct n as [| [| n'']].
  - cbn [round_segments repeat app] in H1.
    cbn [round_segments repeat app] in H2.
    cbn [round_segments repeat app] in H3.
    replace (round_segments remaining) with (4 :: rest') in H1 by (symmetry; exact Hseg).
    replace (round_segments remaining) with (4 :: rest') in H2 by (symmetry; exact Hseg).
    replace (round_segments remaining) with (4 :: rest') in H3 by (symmetry; exact Hseg).
    cbn [repeat].
    assert (Hodd3 : Z.odd ((((b + 2 * Z.of_nat (S (length remaining))
                              + 2 * Z.of_nat (S (length ps) + 1)) + 4)
                            + 2 * Z.of_nat (length xs + 2))) = true).
    { apply z_odd_add_two_n. apply z_odd_add_four. apply z_odd_add_two_n.
      apply z_odd_add_two_n. exact Hodd. }
    assert (H4 : graph_step unary_cycle_segment_program
      (encode_config
        {| snap_state := 20;
           snap_left := 4 :: rev xs ++ 5 ::
                        2 :: repeat 0 (S (length ps) + 1 + 1) ++
                        repeat 1 (length remaining) ++ 0 :: 2 :: 0 :: L0;
           snap_head := 0; snap_right := 4 :: rest';
           snap_base := (((b + 2 * Z.of_nat (S (length remaining))
                           + 2 * Z.of_nat (S (length ps) + 1)) + 4)
                         + 2 * Z.of_nat (length xs + 2)) |}) =
      Some (encode_config
        {| snap_state := 25;
           snap_left := 0 :: 4 :: rev xs ++ 5 ::
                        2 :: repeat 0 (S (length ps) + 1 + 1) ++
                        repeat 1 (length remaining) ++ 0 :: 2 :: 0 :: L0;
           snap_head := 4; snap_right := rest';
           snap_base := ((((b + 2 * Z.of_nat (S (length remaining))
                            + 2 * Z.of_nat (S (length ps) + 1)) + 4)
                          + 2 * Z.of_nat (length xs + 2)) + 2) |})).
    { apply round_rule_20_0. exact Hodd3. }
    assert (Hodd4 : Z.odd (((((b + 2 * Z.of_nat (S (length remaining))
                               + 2 * Z.of_nat (S (length ps) + 1)) + 4)
                             + 2 * Z.of_nat (length xs + 2)) + 2)) = true).
    { apply z_odd_add_two. exact Hodd3. }
    assert (H5 := round_return_gen0 (rev xs ++ [5]) (S (length remaining))
                     (S (length ps) + 1) L0 rest'
                     ((((b + 2 * Z.of_nat (S (length remaining))
                         + 2 * Z.of_nat (S (length ps) + 1)) + 4)
                       + 2 * Z.of_nat (length xs + 2)) + 2)
                     (round_record_ok_rev_mid xs (round_record_ok_tail p ps))
                     Hodd4 Hm Hj).
    replace (S (length remaining) - 1) with (length remaining) in H5 by lia.
    assert (Hleft :
      0 :: 4 :: rev xs ++ 5 ::
      2 :: repeat 0 (S (length ps) + 1 + 1) ++
      repeat 1 (length remaining) ++ 0 :: 2 :: 0 :: L0
      = 0 :: 4 :: (rev xs ++ [5]) ++ 2 :: 0 ::
        ((repeat 0 (S (length ps) + 1) ++ repeat 1 (length remaining) ++ [0]) ++
         2 :: 0 :: L0)).
    { replace (S (length ps) + 1 + 1) with (S (S (length ps) + 1)) by lia.
      cbn [repeat app]. repeat rewrite <- app_assoc. reflexivity. }
    rewrite <- Hleft in H5.
    rewrite round_length_rev_mid in H5.
    cbn [rev app] in H5.
    rewrite round_rev_mid in H5.
    replace (((((b + 2 * Z.of_nat (S (length remaining))
                + 2 * Z.of_nat (S (length ps) + 1)) + 4)
              + 2 * Z.of_nat (length xs + 2)) + 2)
             - 2 * Z.of_nat (S (length ps) + 1)
             - 2 * Z.of_nat (S (length remaining)) - 8
             - 2 * Z.of_nat (length xs + 1))%Z with b in H5 by
      (rewrite !Nat2Z.inj_add, !Nat2Z.inj_succ; ring).
    eapply graph_steps_trans; [exact H1|].
    eapply graph_steps_trans; [exact H2|].
    eapply graph_steps_trans; [exact H3|].
    econstructor; [exact H4|].
    eapply graph_steps_trans; [exact H5|].
    match goal with
    | |- graph_steps _ (encode_config ?A) (encode_config ?B) =>
        assert (Heq : A = B)
    end.
    { f_equal.
      all: try reflexivity.
      unfold xs. rewrite round_records_app_last.
      replace (length (ps ++ [0])) with (length ps + 1)
        by (rewrite length_app; cbn [length]; lia).
      replace (S (length ps + 1) + 1) with (S (length ps) + 1 + 1) by lia.
      repeat rewrite <- app_assoc.
      cbn [repeat rev app round_records round_segments].
      repeat rewrite <- app_assoc.
      reflexivity. }
    { rewrite Heq. constructor. }
  - cbn [round_segments repeat app] in H1.
    cbn [round_segments repeat app] in H2.
    cbn [round_segments repeat app] in H3.
    replace (round_segments remaining) with (4 :: rest') in H1 by (symmetry; exact Hseg).
    replace (round_segments remaining) with (4 :: rest') in H2 by (symmetry; exact Hseg).
    replace (round_segments remaining) with (4 :: rest') in H3 by (symmetry; exact Hseg).
    cbn [repeat].
    assert (Hodd3 : Z.odd ((((b + 2 * Z.of_nat (S (length remaining))
                              + 2 * Z.of_nat (S (length ps) + 1)) + 4)
                            + 2 * Z.of_nat (length xs + 2))) = true).
    { apply z_odd_add_two_n. apply z_odd_add_four. apply z_odd_add_two_n.
      apply z_odd_add_two_n. exact Hodd. }
    assert (H4 := round_segment_one_bare
                     (rev xs ++ 5 ::
                      2 :: repeat 0 (S (length ps) + 1 + 1) ++
                      repeat 1 (length remaining) ++ 0 :: 2 :: 0 :: L0)
                     ((((b + 2 * Z.of_nat (S (length remaining))
                         + 2 * Z.of_nat (S (length ps) + 1)) + 4)
                       + 2 * Z.of_nat (length xs + 2)))
                     (4 :: rest') Hodd3).
    assert (Hodd4 : Z.odd (((((b + 2 * Z.of_nat (S (length remaining))
                               + 2 * Z.of_nat (S (length ps) + 1)) + 4)
                             + 2 * Z.of_nat (length xs + 2)) + 4)) = true).
    { apply z_odd_add_four. exact Hodd3. }
    assert (H5 := round_return_gen 1 (rev xs ++ [5]) (S (length remaining))
                     (S (length ps) + 1) L0 rest'
                     ((((b + 2 * Z.of_nat (S (length remaining))
                         + 2 * Z.of_nat (S (length ps) + 1)) + 4)
                       + 2 * Z.of_nat (length xs + 2)) + 4)
                     (round_record_ok_rev_mid xs (round_record_ok_tail p ps))
                     Hodd4 Hm Hj).
    replace (S (length remaining) - 1) with (length remaining) in H5 by lia.
    assert (Hleft :
      1 :: 0 :: 4 :: rev xs ++ 5 ::
      2 :: repeat 0 (S (length ps) + 1 + 1) ++
      repeat 1 (length remaining) ++ 0 :: 2 :: 0 :: L0
      = 1 :: repeat 0 1 ++ 4 :: (rev xs ++ [5]) ++ 2 :: 0 ::
        ((repeat 0 (S (length ps) + 1) ++ repeat 1 (length remaining) ++ [0]) ++
         2 :: 0 :: L0)).
    { replace (S (length ps) + 1 + 1) with (S (S (length ps) + 1)) by lia.
      cbn [repeat app]. repeat rewrite <- app_assoc. reflexivity. }
    rewrite <- Hleft in H5.
    rewrite round_length_rev_mid in H5.
    cbn [rev app] in H5.
    rewrite round_rev_mid in H5.
    replace ((((((b + 2 * Z.of_nat (S (length remaining))
                 + 2 * Z.of_nat (S (length ps) + 1)) + 4)
               + 2 * Z.of_nat (length xs + 2)) + 4))
             - 2 * Z.of_nat 1
             - 2 * Z.of_nat (S (length ps) + 1)
             - 2 * Z.of_nat (S (length remaining)) - 8
             - 2 * Z.of_nat (length xs + 1))%Z with b in H5 by
      (rewrite !Nat2Z.inj_add, !Nat2Z.inj_succ; ring).
    eapply graph_steps_trans; [exact H1|].
    eapply graph_steps_trans; [exact H2|].
    eapply graph_steps_trans; [exact H3|].
    eapply graph_steps_trans; [exact H4|].
    eapply graph_steps_trans; [exact H5|].
    match goal with
    | |- graph_steps _ (encode_config ?A) (encode_config ?B) =>
        assert (Heq : A = B)
    end.
    { f_equal.
      all: try reflexivity.
      unfold xs. rewrite round_records_app_last.
      replace (length (ps ++ [1])) with (length ps + 1)
        by (rewrite length_app; cbn [length]; lia).
      replace (S (length ps + 1) + 1) with (S (length ps) + 1 + 1) by lia.
      repeat rewrite <- app_assoc.
      cbn [repeat rev app round_records round_segments].
      repeat rewrite <- app_assoc.
      reflexivity. }
    { rewrite Heq. constructor. }
  - cbn [round_segments repeat app] in H1.
    cbn [round_segments repeat app] in H2.
    cbn [round_segments repeat app] in H3.
    replace (round_segments remaining) with (4 :: rest') in H1 by (symmetry; exact Hseg).
    replace (round_segments remaining) with (4 :: rest') in H2 by (symmetry; exact Hseg).
    replace (round_segments remaining) with (4 :: rest') in H3 by (symmetry; exact Hseg).
    cbn [repeat].
    assert (Hodd3 : Z.odd ((((b + 2 * Z.of_nat (S (length remaining))
                              + 2 * Z.of_nat (S (length ps) + 1)) + 4)
                            + 2 * Z.of_nat (length xs + 2))) = true).
    { apply z_odd_add_two_n. apply z_odd_add_four. apply z_odd_add_two_n.
      apply z_odd_add_two_n. exact Hodd. }
    assert (H4 := round_segment_succ_bare n''
                     (rev xs ++ 5 ::
                      2 :: repeat 0 (S (length ps) + 1 + 1) ++
                      repeat 1 (length remaining) ++ 0 :: 2 :: 0 :: L0)
                     ((((b + 2 * Z.of_nat (S (length remaining))
                         + 2 * Z.of_nat (S (length ps) + 1)) + 4)
                       + 2 * Z.of_nat (length xs + 2)))
                     (4 :: rest') Hodd3).
    replace (n'' + 1 + 1) with (S (S n'')) in H4 by lia.
    assert (Hodd4 : Z.odd (((((b + 2 * Z.of_nat (S (length remaining))
                               + 2 * Z.of_nat (S (length ps) + 1)) + 4)
                             + 2 * Z.of_nat (length xs + 2))
                           + 2 * Z.of_nat n'' + 6)) = true).
    { apply z_odd_add_six. apply z_odd_add_two_n.
      apply z_odd_add_two_n. apply z_odd_add_four. apply z_odd_add_two_n.
      apply z_odd_add_two_n. exact Hodd. }
    assert (H5 := round_return_gen (S (S n'')) (rev xs ++ [5])
                     (S (length remaining)) (S (length ps) + 1) L0 rest'
                     ((((b + 2 * Z.of_nat (S (length remaining))
                         + 2 * Z.of_nat (S (length ps) + 1)) + 4)
                       + 2 * Z.of_nat (length xs + 2)) + 2 * Z.of_nat n'' + 6)
                     (round_record_ok_rev_mid xs (round_record_ok_tail p ps))
                     Hodd4 Hm Hj).
    replace (S (length remaining) - 1) with (length remaining) in H5 by lia.
    assert (Hleft :
      1 :: repeat 0 (S (S n'')) ++ 4 :: rev xs ++ 5 ::
      2 :: repeat 0 (S (length ps) + 1 + 1) ++
      repeat 1 (length remaining) ++ 0 :: 2 :: 0 :: L0
      = 1 :: repeat 0 (S (S n'')) ++ 4 :: (rev xs ++ [5]) ++ 2 :: 0 ::
        ((repeat 0 (S (length ps) + 1) ++ repeat 1 (length remaining) ++ [0]) ++
         2 :: 0 :: L0)).
    { replace (S (length ps) + 1 + 1) with (S (S (length ps) + 1)) by lia.
      cbn [repeat app]. repeat rewrite <- app_assoc. reflexivity. }
    rewrite <- Hleft in H5.
    rewrite round_length_rev_mid in H5.
    cbn [rev app] in H5.
    rewrite round_rev_mid in H5.
    replace ((((((b + 2 * Z.of_nat (S (length remaining))
                 + 2 * Z.of_nat (S (length ps) + 1)) + 4)
               + 2 * Z.of_nat (length xs + 2)) + 2 * Z.of_nat n'' + 6))
             - 2 * Z.of_nat (S (S n''))
             - 2 * Z.of_nat (S (length ps) + 1)
             - 2 * Z.of_nat (S (length remaining)) - 8
             - 2 * Z.of_nat (length xs + 1))%Z with b in H5 by
      (rewrite !Nat2Z.inj_add, !Nat2Z.inj_succ; ring).
    eapply graph_steps_trans; [exact H1|].
    eapply graph_steps_trans; [exact H2|].
    eapply graph_steps_trans; [exact H3|].
    eapply graph_steps_trans; [exact H4|].
    eapply graph_steps_trans; [exact H5|].
    match goal with
    | |- graph_steps _ (encode_config ?A) (encode_config ?B) =>
        assert (Heq : A = B)
    end.
    { f_equal.
      all: try reflexivity.
      all: try (unfold xs).
      all: try (rewrite round_records_app_last).
      all: try (replace (length (ps ++ [S (S n'')])) with (length ps + 1)
                by (rewrite length_app; cbn [length]; lia)).
      all: try (replace (S (length ps + 1) + 1) with (S (length ps) + 1 + 1) by lia).
      all: try (repeat rewrite <- app_assoc).
      all: try (cbn [repeat rev app round_records round_segments]).
      all: try (repeat rewrite <- app_assoc).
      all: try (cbn [app]).
      all: try reflexivity.
      all: try (repeat rewrite <- app_assoc; cbn [app]; reflexivity). }
    { rewrite Heq. constructor. }
Qed.

Lemma round_state10_no_step : forall s,
  snap_state s = 10%nat ->
  valid_tm_config s ->
  graph_step unary_cycle_segment_program (encode_config s) = None.
Proof.
  intros s Hs Hvalid.
  rewrite graph_step_encode_rule_cases; [|exact Hvalid].
  rewrite Hs.
  unfold unary_cycle_segment_program. simpl.
  unfold find_rule. simpl.
  reflexivity.
Qed.

Lemma round_segments_exists : forall remaining,
  exists rest', round_segments remaining = 4 :: rest'.
Proof.
  intros remaining. destruct remaining as [| n ns].
  - exists []. reflexivity.
  - exists (repeat 1 n ++ 0 :: round_segments ns). reflexivity.
Qed.

Lemma round_step : forall ps n remaining rest' L0 b,
  round_segments remaining = 4 :: rest' ->
  Z.odd b = true ->
  graph_steps unary_cycle_segment_program
    (encode_config (round_start ps (n :: remaining) L0 b))
    (encode_config (round_start (ps ++ [n]) remaining L0 b)).
Proof.
  intros ps n remaining rest' L0 b Hseg Hodd.
  destruct ps as [| p ps].
  - apply round_step_nil with (rest' := rest'); assumption.
  - apply round_step_cons with (rest' := rest'); assumption.
Qed.

Lemma round_start_app_last : forall ps n remaining L0 b,
  round_start (ps ++ n :: remaining) [] L0 b =
  round_start ((ps ++ [n]) ++ remaining) [] L0 b.
Proof.
  intros. f_equal. rewrite <- app_assoc. reflexivity.
Qed.

Lemma round_process : forall remaining ps L0 b,
  Z.odd b = true ->
  graph_steps unary_cycle_segment_program
    (encode_config (round_start ps remaining L0 b))
    (encode_config (round_start (ps ++ remaining) [] L0 b)).
Proof.
  induction remaining as [| n remaining IH]; intros ps L0 b Hodd.
  - rewrite app_nil_r. constructor.
  - destruct (round_segments_exists remaining) as [rest' Hseg].
    eapply graph_steps_trans.
    + apply round_step with (rest' := rest'); [exact Hseg | exact Hodd].
    + rewrite round_start_app_last. apply IH. exact Hodd.
Qed.

Lemma round_finish_halts : forall ps L0 b,
  Z.odd b = true ->
  exists g', graph_steps unary_cycle_segment_program
               (encode_config (round_start ps [] L0 b)) g' /\
             graph_step unary_cycle_segment_program g' = None.
Proof.
  intros ps L0 b Hodd.
  unfold round_start.
  cbn [length repeat app round_records round_segments].
  assert (Hj : 1 <= S (length ps)) by lia.
  assert (H1 := round_skip_zeros_state1 (length ps + 1)
                   (2 :: 0 :: L0) (2 :: round_records ps ++ [4]) b Hodd).
  cbn [repeat app] in H1.
  assert (Hodd1 : Z.odd (b + 2 * Z.of_nat (S (length ps + 1))) = true).
  { apply z_odd_add_two_n. exact Hodd. }
  assert (H2 := round_rule_1_2
                   (repeat 0 (S (length ps + 1)) ++ 2 :: 0 :: L0)
                   (round_records ps ++ [4])
                   (b + 2 * Z.of_nat (S (length ps + 1))) Hodd1).
  assert (Hodd2 : Z.odd ((b + 2 * Z.of_nat (S (length ps + 1))) - 2) = true).
  { apply z_odd_sub_two. exact Hodd1. }
  assert (H3 := round_skip_zeros_left2 (length ps + 1) (2 :: 0 :: L0)
                   (2 :: round_records ps ++ [4])
                   ((b + 2 * Z.of_nat (S (length ps + 1))) - 2) Hodd2).
  assert (Hodd3 : Z.odd (((b + 2 * Z.of_nat (S (length ps + 1))) - 2)
                          - 2 * Z.of_nat (S (length ps + 1))) = true).
  { apply z_odd_sub_two_n. exact Hodd2. }
  assert (H4 := round_rule_2_2 (0 :: L0)
                   (repeat 0 (S (length ps + 1)) ++ 2 :: round_records ps ++ [4])
                   (((b + 2 * Z.of_nat (S (length ps + 1))) - 2)
                    - 2 * Z.of_nat (S (length ps + 1))) Hodd3).
  eexists. split.
  - eapply graph_steps_trans; [exact H1|].
    econstructor; [exact H2|].
    eapply graph_steps_trans; [exact H3|].
    econstructor; [exact H4|].
    constructor.
  - apply round_state10_no_step.
    + reflexivity.
    + unfold valid_tm_config. cbn [snap_base].
      replace (((b + 2 * Z.of_nat (S (length ps + 1))) - 2)
               - 2 * Z.of_nat (S (length ps + 1)) + 2)%Z with b by ring.
      exact Hodd.
Qed.

Theorem round_segments_halts : forall ps,
  graph_halts unary_cycle_segment_program
    (graph_initial unary_cycle_segment_program
      (2 :: 0 :: repeat 1 (length ps) ++ 0 :: 2 :: round_segments ps)).
Proof.
  intros ps.
  destruct (round_finish_halts ps [] 5%Z eq_refl) as [g' [Hfin Hnone]].
  exists g'. split.
  - econstructor.
    + unfold graph_initial.
      cbn [graph_start unary_cycle_segment_program].
      apply round_rule_11_0. reflexivity.
    + econstructor.
      * apply round_rule_0_2. reflexivity.
      * cbn [snap_head snap_right].
        assert (Hsrc :
          encode_config
            {| snap_state := 1; snap_left := 2 :: 0 :: []; snap_head := 0;
               snap_right := repeat 1 (length ps) ++ 0 :: 2 :: round_segments ps;
               snap_base := 1 + 2 + 2 |}
          = encode_config (round_start [] ps [] 5%Z)) by reflexivity.
        rewrite Hsrc.
        eapply graph_steps_trans.
        -- apply round_process. reflexivity.
        -- exact Hfin.
  - exact Hnone.
Qed.
