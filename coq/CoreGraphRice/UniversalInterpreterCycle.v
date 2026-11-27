(* =====================================================================
   UniversalInterpreterCycle.v — 计数器循环读取器

   输入布局：2 1^k 2 1^n 0 rest
     第一个 2 是区标记，1^k 是剩余段数计数器，第二个 2 分隔计数器
     和段区，1^n 0 是一段。

   一轮循环：
     状态 0  跳过第一个 2
     状态 1  读计数器 1^k，到第二个 2
     状态 2  递减最后一个 1（写成 0）；计数器为空时进入停机状态 10
     状态 3  跳过第二个 2
     状态 4  读一段 1^n 0，把 1 累积到左带
     状态 6/7/8/9  左移回第一个 2，再右移进入下一轮

   本文件先给出规则表和每条规则的单步引理。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation
  GraphCompleteness GraphRice UniversalInterpreterReader UniversalInterpreterPair.
Import ListNotations.
Local Open Scope nat_scope.

Definition unary_cycle_program : graph_program :=
  {| graph_start := 11;
     graph_rules :=
       [        {| rule_state := 11; rule_symbol := 0; rule_next_state := 0;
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
       {| rule_state := 3; rule_symbol := 2; rule_next_state := 4;
          rule_write_symbol := 2; rule_direction := GoRight |};
       {| rule_state := 4; rule_symbol := 1; rule_next_state := 4;
          rule_write_symbol := 1; rule_direction := GoRight |};
       {| rule_state := 4; rule_symbol := 0; rule_next_state := 6;
          rule_write_symbol := 0; rule_direction := GoRight |};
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
          rule_write_symbol := 0; rule_direction := GoRight |} ] |}.

Lemma cycle_rule_11_0 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_program
    (encode_config
      {| snap_state := 11; snap_left := L; snap_head := 0;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 0; snap_left := 0 :: L;
       snap_head := match rest with | [] => 0%nat | a :: _ => a end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma cycle_rule_0_2 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_program
    (encode_config
      {| snap_state := 0; snap_left := L; snap_head := 2;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 1; snap_left := 2 :: L;
       snap_head := match rest with | [] => 0%nat | a :: _ => a end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma cycle_rule_1_1 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_program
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
  unfold unary_cycle_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma cycle_rule_1_2 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_program
    (encode_config
      {| snap_state := 1; snap_left := L; snap_head := 2;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 2; snap_left := match L with | [] => [] | _ :: r => r end;
       snap_head := match L with | [] => 0%nat | a :: _ => a end;
       snap_right := 2 :: rest;
       snap_base := (b - 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma cycle_rule_2_1 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_program
    (encode_config
      {| snap_state := 2; snap_left := L; snap_head := 1;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 3; snap_left := 0 :: L;
       snap_head := match rest with | [] => 0%nat | a :: _ => a end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma cycle_rule_2_2 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_program
    (encode_config
      {| snap_state := 2; snap_left := L; snap_head := 2;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 10; snap_left := 2 :: L;
       snap_head := match rest with | [] => 0%nat | a :: _ => a end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma cycle_rule_3_2 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_program
    (encode_config
      {| snap_state := 3; snap_left := L; snap_head := 2;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 4; snap_left := 2 :: L;
       snap_head := match rest with | [] => 0%nat | a :: _ => a end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma cycle_rule_4_1 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_program
    (encode_config
      {| snap_state := 4; snap_left := L; snap_head := 1;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 4; snap_left := 1 :: L;
       snap_head := match rest with | [] => 0%nat | a :: _ => a end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma cycle_rule_4_0 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_program
    (encode_config
      {| snap_state := 4; snap_left := L; snap_head := 0;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 6; snap_left := 0 :: L;
       snap_head := match rest with | [] => 0%nat | a :: _ => a end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma cycle_rule_6_0 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_program
    (encode_config
      {| snap_state := 6; snap_left := L; snap_head := 0;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 6; snap_left := match L with | [] => [] | _ :: r => r end;
       snap_head := match L with | [] => 0%nat | a :: _ => a end;
       snap_right := 0 :: rest;
       snap_base := (b - 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma cycle_rule_6_1 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_program
    (encode_config
      {| snap_state := 6; snap_left := L; snap_head := 1;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 6; snap_left := match L with | [] => [] | _ :: r => r end;
       snap_head := match L with | [] => 0%nat | a :: _ => a end;
       snap_right := 1 :: rest;
       snap_base := (b - 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma cycle_rule_6_2 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_program
    (encode_config
      {| snap_state := 6; snap_left := L; snap_head := 2;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 7; snap_left := match L with | [] => [] | _ :: r => r end;
       snap_head := match L with | [] => 0%nat | a :: _ => a end;
       snap_right := 2 :: rest;
       snap_base := (b - 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma cycle_rule_7_0 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_program
    (encode_config
      {| snap_state := 7; snap_left := L; snap_head := 0;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 7; snap_left := match L with | [] => [] | _ :: r => r end;
       snap_head := match L with | [] => 0%nat | a :: _ => a end;
       snap_right := 0 :: rest;
       snap_base := (b - 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma cycle_rule_7_1 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_program
    (encode_config
      {| snap_state := 7; snap_left := L; snap_head := 1;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 7; snap_left := match L with | [] => [] | _ :: r => r end;
       snap_head := match L with | [] => 0%nat | a :: _ => a end;
       snap_right := 1 :: rest;
       snap_base := (b - 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma cycle_rule_7_2 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_program
    (encode_config
      {| snap_state := 7; snap_left := L; snap_head := 2;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 8; snap_left := match L with | [] => [] | _ :: r => r end;
       snap_head := match L with | [] => 0%nat | a :: _ => a end;
       snap_right := 2 :: rest;
       snap_base := (b - 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma cycle_rule_8_0 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_program
    (encode_config
      {| snap_state := 8; snap_left := L; snap_head := 0;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 9; snap_left := 0 :: L;
       snap_head := match rest with | [] => 0%nat | a :: _ => a end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma cycle_rule_9_2 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_program
    (encode_config
      {| snap_state := 9; snap_left := L; snap_head := 2;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 1; snap_left := 2 :: L;
       snap_head := match rest with | [] => 0%nat | a :: _ => a end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma cycle_count_steps : forall m L b rest,
  Z.odd b = true ->
  graph_steps unary_cycle_program
    (encode_config
      {| snap_state := 1; snap_left := L; snap_head := 1;
         snap_right := repeat 1 m ++ 2 :: rest; snap_base := b |})
    (encode_config
      {| snap_state := 2;
         snap_left := repeat 1 m ++ L;
         snap_head := 1;
         snap_right := 2 :: rest;
         snap_base := (b + 2 * Z.of_nat m)%Z |}).
Proof.
  induction m as [| m' IH]; intros L b rest Hodd.
  - cbn [repeat app].
    econstructor.
    + apply cycle_rule_1_1. exact Hodd.
    + econstructor.
      * apply cycle_rule_1_2. exact (z_odd_add_two b Hodd).
      * replace ((b + 2) - 2)%Z with (b + 2 * Z.of_nat 0)%Z by ring.
        constructor.
  - cbn [repeat app].
    assert (H1 : graph_step unary_cycle_program
      (encode_config
        {| snap_state := 1; snap_left := L; snap_head := 1;
           snap_right := 1 :: repeat 1 m' ++ 2 :: rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 1; snap_left := 1 :: L; snap_head := 1;
           snap_right := repeat 1 m' ++ 2 :: rest; snap_base := (b + 2)%Z |})).
    { apply cycle_rule_1_1. exact Hodd. }
    assert (Hrec := IH (1 :: L) (b + 2)%Z rest (z_odd_add_two b Hodd)).
    econstructor; [exact H1|].
    replace (b + 2 + 2 * Z.of_nat m')%Z
      with (b + 2 * Z.of_nat (S m'))%Z in Hrec by
      (rewrite Nat2Z.inj_succ; ring).
    rewrite repeat_app_cons in Hrec.
    cbn [repeat app] in Hrec.
    exact Hrec.
Qed.

Lemma cycle_dec_steps : forall m L b rest,
  Z.odd b = true ->
  graph_steps unary_cycle_program
    (encode_config
      {| snap_state := 2; snap_left := repeat 1 m ++ L; snap_head := 1;
         snap_right := 2 :: rest; snap_base := b |})
    (encode_config
      {| snap_state := 4;
         snap_left := 2 :: 0 :: repeat 1 m ++ L;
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
  intros m L b rest Hodd.
  assert (H1 : graph_step unary_cycle_program
    (encode_config
      {| snap_state := 2; snap_left := repeat 1 m ++ L; snap_head := 1;
         snap_right := 2 :: rest; snap_base := b |}) =
    Some (encode_config
      {| snap_state := 3; snap_left := 0 :: repeat 1 m ++ L;
         snap_head := 2; snap_right := rest; snap_base := (b + 2)%Z |})).
  { apply cycle_rule_2_1. exact Hodd. }
  assert (H2 : graph_step unary_cycle_program
    (encode_config
      {| snap_state := 3; snap_left := 0 :: repeat 1 m ++ L;
         snap_head := 2; snap_right := rest; snap_base := (b + 2)%Z |}) =
    Some (encode_config
      {| snap_state := 4; snap_left := 2 :: 0 :: repeat 1 m ++ L;
         snap_head := match rest with
                      | [] => 0%nat
                      | a :: _ => a
                      end;
         snap_right := match rest with
                       | [] => []
                       | _ :: r => r
                       end;
         snap_base := ((b + 2) + 2)%Z |})).
  { apply cycle_rule_3_2. exact (z_odd_add_two b Hodd). }
  econstructor; [exact H1|].
  econstructor; [exact H2|].
  replace ((b + 2) + 2)%Z with (b + 4)%Z by ring.
  constructor.
Qed.

Lemma cycle_seg_steps : forall n L b rest,
  Z.odd b = true ->
  graph_steps unary_cycle_program
    (encode_config
      {| snap_state := 4; snap_left := L; snap_head := 1;
         snap_right := repeat 1 n ++ 0 :: rest; snap_base := b |})
    (encode_config
      {| snap_state := 6;
         snap_left := 0 :: repeat 1 n ++ 1 :: L;
         snap_head := match rest with
                      | [] => 0%nat
                      | a :: _ => a
                      end;
         snap_right := match rest with
                       | [] => []
                       | _ :: r => r
                       end;
         snap_base := (b + 2 * Z.of_nat n + 4)%Z |}).
Proof.
  induction n as [| k IH]; intros L b rest Hodd.
  - cbn [repeat app].
    assert (H1 : graph_step unary_cycle_program
      (encode_config
        {| snap_state := 4; snap_left := L; snap_head := 1;
           snap_right := 0 :: rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 4; snap_left := 1 :: L; snap_head := 0;
           snap_right := rest; snap_base := (b + 2)%Z |})).
    { apply cycle_rule_4_1. exact Hodd. }
    assert (H2 : graph_step unary_cycle_program
      (encode_config
        {| snap_state := 4; snap_left := 1 :: L; snap_head := 0;
           snap_right := rest; snap_base := (b + 2)%Z |}) =
      Some (encode_config
        {| snap_state := 6; snap_left := 0 :: 1 :: L;
           snap_head := match rest with
                        | [] => 0%nat
                        | a :: _ => a
                        end;
           snap_right := match rest with
                         | [] => []
                         | _ :: r => r
                         end;
           snap_base := ((b + 2) + 2)%Z |})).
    { apply cycle_rule_4_0. exact (z_odd_add_two b Hodd). }
    econstructor; [exact H1|].
    econstructor; [exact H2|].
    replace ((b + 2) + 2)%Z
      with (b + 2 * Z.of_nat 0 + 4)%Z by ring.
    constructor.
  - cbn [repeat app].
    assert (H1 : graph_step unary_cycle_program
      (encode_config
        {| snap_state := 4; snap_left := L; snap_head := 1;
           snap_right := 1 :: repeat 1 k ++ 0 :: rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 4; snap_left := 1 :: L; snap_head := 1;
           snap_right := repeat 1 k ++ 0 :: rest; snap_base := (b + 2)%Z |})).
    { apply cycle_rule_4_1. exact Hodd. }
    assert (Hrec := IH (1 :: L) (b + 2)%Z rest (z_odd_add_two b Hodd)).
    econstructor; [exact H1|].
    replace (b + 2 + 2 * Z.of_nat k + 4)%Z
      with (b + 2 * Z.of_nat (S k) + 4)%Z in Hrec by
      (rewrite Nat2Z.inj_succ; ring).
    rewrite repeat_app_cons in Hrec.
    cbn [repeat app] in Hrec.
    exact Hrec.
Qed.

Lemma cycle_rule_1_0 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_program
    (encode_config
      {| snap_state := 1; snap_left := L; snap_head := 0;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 1; snap_left := 0 :: L;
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
  unfold unary_cycle_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma cycle_rule_8_2 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_program
    (encode_config
      {| snap_state := 8; snap_left := L; snap_head := 2;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 9; snap_left := 2 :: L;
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
  unfold unary_cycle_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma cycle_rule_2_0 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_program
    (encode_config
      {| snap_state := 2; snap_left := L; snap_head := 0;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 2;
       snap_left := match L with
                    | [] => []
                    | _ :: r => r
                    end;
       snap_head := match L with
                    | [] => 0%nat
                    | a :: _ => a
                    end;
       snap_right := 0 :: rest;
       snap_base := (b - 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_cycle_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma cycle_skip_steps : forall k L b rest,
  Z.odd b = true ->
  graph_steps unary_cycle_program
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
    + apply cycle_rule_1_1. exact Hodd.
    + constructor.
  - cbn [repeat app].
    assert (H1 : graph_step unary_cycle_program
      (encode_config
        {| snap_state := 1; snap_left := L; snap_head := 1;
           snap_right := 1 :: repeat 1 k' ++ 0 :: rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 1; snap_left := 1 :: L; snap_head := 1;
           snap_right := repeat 1 k' ++ 0 :: rest; snap_base := (b + 2)%Z |})).
    { apply cycle_rule_1_1. exact Hodd. }
    assert (Hrec := IH (1 :: L) (b + 2)%Z rest (z_odd_add_two b Hodd)).
    econstructor; [exact H1|].
    replace (S k' + 1) with (S (k' + 1)) in * by lia.
    replace (b + 2 + 2 * Z.of_nat (k' + 1))%Z
      with (b + 2 * Z.of_nat (S (k' + 1)))%Z in Hrec by
      (rewrite Nat2Z.inj_succ; ring).
    rewrite repeat_app_cons in Hrec.
    cbn [repeat app].
    exact Hrec.
Qed.

Lemma z_odd_add_two_mul : forall (b : Z) (k : nat),
  Z.odd b = true ->
  Z.odd (b + 2 + 2 * Z.of_nat k) = true.
Proof.
  intros b k H.
  replace (b + 2 + 2 * Z.of_nat k)%Z
    with (b + 2 * (1 + Z.of_nat k))%Z by ring.
  rewrite Z.odd_add_mul_2.
  exact H.
Qed.


Lemma cycle_rule_3_0 : forall L rest b,
  Z.odd b = true ->
  graph_step unary_cycle_program
    (encode_config
      {| snap_state := 3; snap_left := L; snap_head := 0;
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
  unfold unary_cycle_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma cycle_count_steps_v2 : forall m L b rest,
  Z.odd b = true ->
  graph_steps unary_cycle_program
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
    assert (H1 : graph_step unary_cycle_program
      (encode_config
        {| snap_state := 1; snap_left := L; snap_head := 0;
           snap_right := 0 :: 2 :: rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 1; snap_left := 0 :: L; snap_head := 0;
           snap_right := 2 :: rest; snap_base := (b + 2)%Z |})).
    { apply cycle_rule_1_0. exact Hodd. }
    assert (H2 : graph_step unary_cycle_program
      (encode_config
        {| snap_state := 1; snap_left := 0 :: L; snap_head := 0;
           snap_right := 2 :: rest; snap_base := (b + 2)%Z |}) =
      Some (encode_config
        {| snap_state := 1; snap_left := 0 :: 0 :: L; snap_head := 2;
           snap_right := rest; snap_base := ((b + 2) + 2)%Z |})).
    { apply cycle_rule_1_0. exact (z_odd_add_two b Hodd). }
    assert (H3 : graph_step unary_cycle_program
      (encode_config
        {| snap_state := 1; snap_left := 0 :: 0 :: L; snap_head := 2;
           snap_right := rest; snap_base := ((b + 2) + 2)%Z |}) =
      Some (encode_config
        {| snap_state := 2; snap_left := 0 :: L; snap_head := 0;
           snap_right := 2 :: rest; snap_base := (((b + 2) + 2) - 2)%Z |})).
    { apply cycle_rule_1_2.
      exact (z_odd_add_two (b + 2) (z_odd_add_two b Hodd)). }
    econstructor; [exact H1|].
    econstructor; [exact H2|].
    econstructor; [exact H3|].
    replace (((b + 2) + 2) - 2)%Z with (b + 2)%Z by ring.
    replace (b + 2)%Z
      with (b + 2 * Z.of_nat 0 + 2)%Z by (simpl; ring).
    constructor.
  - cbn [repeat app].
    assert (H1 : graph_step unary_cycle_program
      (encode_config
        {| snap_state := 1; snap_left := L; snap_head := 0;
           snap_right := 1 :: repeat 1 k ++ 0 :: 2 :: rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 1; snap_left := 0 :: L; snap_head := 1;
           snap_right := repeat 1 k ++ 0 :: 2 :: rest; snap_base := (b + 2)%Z |})).
    { apply cycle_rule_1_0. exact Hodd. }
    assert (H2 := cycle_skip_steps k (0 :: L) (b + 2)%Z (2 :: rest)
                     (z_odd_add_two b Hodd)).
    assert (H3 : graph_step unary_cycle_program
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
    { apply cycle_rule_1_0.
      apply z_odd_add_two_mul. exact Hodd. }
    assert (H4 : graph_step unary_cycle_program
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
    { apply cycle_rule_1_2.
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


Lemma z_odd_sub_two : forall b : Z,
  Z.odd b = true -> Z.odd (b - 2) = true.
Proof.
  intros b H.
  rewrite Z.odd_sub, H, Z.odd_2. reflexivity.
Qed.

Lemma cycle_dec_steps_v2_nonempty : forall k L b rest,
  Z.odd b = true ->
  graph_steps unary_cycle_program
    (encode_config
      {| snap_state := 2;
         snap_left := repeat 1 (S k) ++ 0 :: L; snap_head := 0;
         snap_right := 2 :: rest; snap_base := b |})
    (encode_config
      {| snap_state := 4;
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
  assert (H1 : graph_step unary_cycle_program
    (encode_config
      {| snap_state := 2;
         snap_left := repeat 1 (S k) ++ 0 :: L; snap_head := 0;
         snap_right := 2 :: rest; snap_base := b |}) =
    Some (encode_config
      {| snap_state := 2;
         snap_left := repeat 1 k ++ 0 :: L; snap_head := 1;
         snap_right := 0 :: 2 :: rest; snap_base := (b - 2)%Z |})).
  { apply cycle_rule_2_0. exact Hodd. }
  assert (H2 : graph_step unary_cycle_program
    (encode_config
      {| snap_state := 2;
         snap_left := repeat 1 k ++ 0 :: L; snap_head := 1;
         snap_right := 0 :: 2 :: rest; snap_base := (b - 2)%Z |}) =
    Some (encode_config
      {| snap_state := 3;
         snap_left := 0 :: repeat 1 k ++ 0 :: L; snap_head := 0;
         snap_right := 2 :: rest; snap_base := ((b - 2) + 2)%Z |})).
  { apply cycle_rule_2_1. exact (z_odd_sub_two b Hodd). }
  assert (H3 : graph_step unary_cycle_program
    (encode_config
      {| snap_state := 3;
         snap_left := 0 :: repeat 1 k ++ 0 :: L; snap_head := 0;
         snap_right := 2 :: rest; snap_base := ((b - 2) + 2)%Z |}) =
    Some (encode_config
      {| snap_state := 3;
         snap_left := 0 :: 0 :: repeat 1 k ++ 0 :: L; snap_head := 2;
         snap_right := rest; snap_base := (((b - 2) + 2) + 2)%Z |})).
  { apply cycle_rule_3_0.
    replace ((b - 2) + 2)%Z with b by ring.
    exact Hodd. }
  assert (H4 : graph_step unary_cycle_program
    (encode_config
      {| snap_state := 3;
         snap_left := 0 :: 0 :: repeat 1 k ++ 0 :: L; snap_head := 2;
         snap_right := rest; snap_base := (((b - 2) + 2) + 2)%Z |}) =
    Some (encode_config
      {| snap_state := 4;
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
  { apply cycle_rule_3_2.
    replace (((b - 2) + 2) + 2)%Z with (b + 2)%Z by ring.
    apply z_odd_add_two. exact Hodd. }
  econstructor; [exact H1|].
  econstructor; [exact H2|].
  econstructor; [exact H3|].
  econstructor; [exact H4|].
  replace ((((b - 2) + 2) + 2) + 2)%Z with (b + 4)%Z by ring.
  constructor.
Qed.

Lemma cycle_dec_steps_v2_empty : forall L' b rest,
  Z.odd b = true ->
  graph_steps unary_cycle_program
    (encode_config
      {| snap_state := 2; snap_left := 0 :: 2 :: L'; snap_head := 0;
         snap_right := 2 :: rest; snap_base := b |})
    (encode_config
      {| snap_state := 10; snap_left := 2 :: L'; snap_head := 0;
         snap_right := 0 :: 2 :: rest; snap_base := (b - 2)%Z |}).
Proof.
  intros L' b rest Hodd.
  assert (H1 : graph_step unary_cycle_program
    (encode_config
      {| snap_state := 2; snap_left := 0 :: 2 :: L'; snap_head := 0;
         snap_right := 2 :: rest; snap_base := b |}) =
    Some (encode_config
      {| snap_state := 2; snap_left := 2 :: L'; snap_head := 0;
         snap_right := 0 :: 2 :: rest; snap_base := (b - 2)%Z |})).
  { apply cycle_rule_2_0. exact Hodd. }
  assert (H2 : graph_step unary_cycle_program
    (encode_config
      {| snap_state := 2; snap_left := 2 :: L'; snap_head := 0;
         snap_right := 0 :: 2 :: rest; snap_base := (b - 2)%Z |}) =
    Some (encode_config
      {| snap_state := 2; snap_left := L'; snap_head := 2;
         snap_right := 0 :: 0 :: 2 :: rest; snap_base := ((b - 2) - 2)%Z |})).
  { apply cycle_rule_2_0. exact (z_odd_sub_two b Hodd). }
  assert (H3 : graph_step unary_cycle_program
    (encode_config
      {| snap_state := 2; snap_left := L'; snap_head := 2;
         snap_right := 0 :: 0 :: 2 :: rest; snap_base := ((b - 2) - 2)%Z |}) =
    Some (encode_config
      {| snap_state := 10; snap_left := 2 :: L'; snap_head := 0;
         snap_right := 0 :: 2 :: rest; snap_base := (((b - 2) - 2) + 2)%Z |})).
  { apply cycle_rule_2_2.
    exact (z_odd_sub_two (b - 2) (z_odd_sub_two b Hodd)). }
  econstructor; [exact H1|].
  econstructor; [exact H2|].
  econstructor; [exact H3|].
  replace (((b - 2) - 2) + 2)%Z with (b - 2)%Z by ring.
  constructor.
Qed.
