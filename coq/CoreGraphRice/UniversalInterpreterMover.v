(* =====================================================================
   UniversalInterpreterMover.v — 双标记段移动器（方案 2）

   段区布局：4 1^n 0 rest，其中 4 是段区左边界标记。
   移动一个 1 的路径：

     状态 6  跳过初始空白
     状态 0  跳过标记 4，读段首 1，写成 3，进入状态 1
     状态 1  右移找到段尾 0，把搬来的 1 写进去，左移
     状态 2  左移直到遇到标记 3，写回 0，左移
     状态 3  读标记 4，右移
     状态 4  跳过已搬的 0 区，到达下一个原来的 1，停机到状态 5

   标记 3 区分“已搬走的 1 的位置”和 left 中的旧 0；标记 4 区分段区
   左边界和旧段内容。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation
  GraphCompleteness GraphRice UniversalInterpreterReader
  UniversalInterpreterPair UniversalInterpreterCycle.
Import ListNotations.
Local Open Scope nat_scope.

Definition segment_mover_program : graph_program :=
  {| graph_start := 6;
     graph_rules :=
       [        {| rule_state := 6; rule_symbol := 0; rule_next_state := 0;
          rule_write_symbol := 0; rule_direction := GoRight |};
       {| rule_state := 0; rule_symbol := 4; rule_next_state := 0;
          rule_write_symbol := 4; rule_direction := GoRight |};
       {| rule_state := 0; rule_symbol := 1; rule_next_state := 1;
          rule_write_symbol := 3; rule_direction := GoRight |};
       {| rule_state := 1; rule_symbol := 1; rule_next_state := 1;
          rule_write_symbol := 1; rule_direction := GoRight |};
       {| rule_state := 1; rule_symbol := 0; rule_next_state := 2;
          rule_write_symbol := 1; rule_direction := GoLeft |};
       {| rule_state := 2; rule_symbol := 1; rule_next_state := 2;
          rule_write_symbol := 0; rule_direction := GoLeft |};
       {| rule_state := 2; rule_symbol := 3; rule_next_state := 3;
          rule_write_symbol := 0; rule_direction := GoLeft |};
       {| rule_state := 3; rule_symbol := 4; rule_next_state := 4;
          rule_write_symbol := 4; rule_direction := GoRight |};
       {| rule_state := 4; rule_symbol := 0; rule_next_state := 4;
          rule_write_symbol := 0; rule_direction := GoRight |};
       {| rule_state := 4; rule_symbol := 1; rule_next_state := 5;
          rule_write_symbol := 1; rule_direction := GoRight |};
       {| rule_state := 0; rule_symbol := 0; rule_next_state := 5;
          rule_write_symbol := 0; rule_direction := GoRight |} ] |}.

Lemma z_odd_add_two_n : forall (b : Z) (n : nat),
  Z.odd b = true -> Z.odd (b + 2 * Z.of_nat n) = true.
Proof.
  intros b n H.
  rewrite Z.odd_add_mul_2.
  exact H.
Qed.

Lemma mover_rule_6_0 : forall L rest b,
  Z.odd b = true ->
  graph_step segment_mover_program
    (encode_config
      {| snap_state := 6; snap_left := L; snap_head := 0;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 0; snap_left := 0 :: L;
       snap_head := match rest with | [] => 0%nat | a :: _ => a end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold segment_mover_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma mover_rule_0_4 : forall L rest b,
  Z.odd b = true ->
  graph_step segment_mover_program
    (encode_config
      {| snap_state := 0; snap_left := L; snap_head := 4;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 0; snap_left := 4 :: L;
       snap_head := match rest with | [] => 0%nat | a :: _ => a end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold segment_mover_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma mover_rule_0_1 : forall L rest b,
  Z.odd b = true ->
  graph_step segment_mover_program
    (encode_config
      {| snap_state := 0; snap_left := L; snap_head := 1;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 1; snap_left := 3 :: L;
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
       snap_right := 0 :: rest;
       snap_base := (b - 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold segment_mover_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma mover_rule_2_3 : forall L rest b,
  Z.odd b = true ->
  graph_step segment_mover_program
    (encode_config
      {| snap_state := 2; snap_left := L; snap_head := 3;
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

Lemma mover_rule_3_4 : forall L rest b,
  Z.odd b = true ->
  graph_step segment_mover_program
    (encode_config
      {| snap_state := 3; snap_left := L; snap_head := 4;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 4; snap_left := 4 :: L;
       snap_head := match rest with | [] => 0%nat | a :: _ => a end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold segment_mover_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma mover_rule_4_0 : forall L rest b,
  Z.odd b = true ->
  graph_step segment_mover_program
    (encode_config
      {| snap_state := 4; snap_left := L; snap_head := 0;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 4; snap_left := 0 :: L;
       snap_head := match rest with | [] => 0%nat | a :: _ => a end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold segment_mover_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma mover_rule_4_1 : forall L rest b,
  Z.odd b = true ->
  graph_step segment_mover_program
    (encode_config
      {| snap_state := 4; snap_left := L; snap_head := 1;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 5; snap_left := 1 :: L;
       snap_head := match rest with | [] => 0%nat | a :: _ => a end;
       snap_right := match rest with | [] => [] | _ :: r => r end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold segment_mover_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma mover_rule_0_0 : forall L rest b,
  Z.odd b = true ->
  graph_step segment_mover_program
    (encode_config
      {| snap_state := 0; snap_left := L; snap_head := 0;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 5; snap_left := 0 :: L;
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
  unfold segment_mover_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma mover_skip_right : forall k L b rest,
  Z.odd b = true ->
  graph_steps segment_mover_program
    (encode_config
      {| snap_state := 1; snap_left := L; snap_head := 1;
         snap_right := repeat 1 k ++ 0 :: rest; snap_base := b |})
    (encode_config
      {| snap_state := 2;
         snap_left := repeat 1 k ++ L;
         snap_head := 1;
         snap_right := 1 :: rest;
         snap_base := (b + 2 * Z.of_nat k)%Z |}).
Proof.
  induction k as [| k' IH]; intros L b rest Hodd.
  - cbn [app].
    assert (H1 : graph_step segment_mover_program
      (encode_config
        {| snap_state := 1; snap_left := L; snap_head := 1;
           snap_right := 0 :: rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 1; snap_left := 1 :: L; snap_head := 0;
           snap_right := rest; snap_base := (b + 2)%Z |})).
    { apply mover_rule_1_1. exact Hodd. }
    assert (H2 : graph_step segment_mover_program
      (encode_config
        {| snap_state := 1; snap_left := 1 :: L; snap_head := 0;
           snap_right := rest; snap_base := (b + 2)%Z |}) =
      Some (encode_config
        {| snap_state := 2; snap_left := L; snap_head := 1;
           snap_right := 1 :: rest; snap_base := ((b + 2) - 2)%Z |})).
    { apply mover_rule_1_0. exact (z_odd_add_two b Hodd). }
    econstructor; [exact H1|].
    econstructor; [exact H2|].
    replace ((b + 2) - 2)%Z with (b + 2 * Z.of_nat 0)%Z by ring.
    constructor.
  - cbn [app].
    assert (H1 : graph_step segment_mover_program
      (encode_config
        {| snap_state := 1; snap_left := L; snap_head := 1;
           snap_right := 1 :: repeat 1 k' ++ 0 :: rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 1; snap_left := 1 :: L; snap_head := 1;
           snap_right := repeat 1 k' ++ 0 :: rest; snap_base := (b + 2)%Z |})).
    { apply mover_rule_1_1. exact Hodd. }
    assert (Hrec := IH (1 :: L) (b + 2)%Z rest (z_odd_add_two b Hodd)).
    econstructor; [exact H1|].
    replace (b + 2 + 2 * Z.of_nat k')%Z
      with (b + 2 * Z.of_nat (S k'))%Z in Hrec by
      (rewrite Nat2Z.inj_succ; ring).
    rewrite repeat_app_cons in Hrec.
    cbn [app].
    exact Hrec.
Qed.

Lemma mover_skip_left : forall k L0 b rest,
  Z.odd b = true ->
  graph_steps segment_mover_program
    (encode_config
      {| snap_state := 2;
         snap_left := repeat 1 k ++ 3 :: 4 :: 0 :: L0;
         snap_head := 1;
         snap_right := rest; snap_base := b |})
    (encode_config
      {| snap_state := 3;
         snap_left := 0 :: L0;
         snap_head := 4;
         snap_right := repeat 0 (k + 2) ++ rest;
         snap_base := (b - 2 * Z.of_nat k - 4)%Z |}).
Proof.
  induction k as [| k' IH]; intros L0 b rest Hodd.
  - cbn [app].
    assert (H1 : graph_step segment_mover_program
      (encode_config
        {| snap_state := 2; snap_left := 3 :: 4 :: 0 :: L0;
           snap_head := 1; snap_right := rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 2; snap_left := 4 :: 0 :: L0;
           snap_head := 3; snap_right := 0 :: rest;
           snap_base := (b - 2)%Z |})).
    { apply mover_rule_2_1. exact Hodd. }
    assert (H2 : graph_step segment_mover_program
      (encode_config
        {| snap_state := 2; snap_left := 4 :: 0 :: L0;
           snap_head := 3; snap_right := 0 :: rest;
           snap_base := (b - 2)%Z |}) =
      Some (encode_config
        {| snap_state := 3; snap_left := 0 :: L0;
           snap_head := 4; snap_right := 0 :: 0 :: rest;
           snap_base := ((b - 2) - 2)%Z |})).
    { apply mover_rule_2_3. exact (z_odd_sub_two b Hodd). }
    econstructor; [exact H1|].
    econstructor; [exact H2|].
    replace ((b - 2) - 2)%Z
      with (b - 2 * Z.of_nat 0 - 4)%Z by ring.
    replace (0 :: 0 :: rest)
      with (repeat 0 (0 + 2) ++ rest) by reflexivity.
    constructor.
  - cbn [app].
    assert (H1 : graph_step segment_mover_program
      (encode_config
        {| snap_state := 2;
           snap_left := 1 :: repeat 1 k' ++ 3 :: 4 :: 0 :: L0;
           snap_head := 1; snap_right := rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 2;
           snap_left := repeat 1 k' ++ 3 :: 4 :: 0 :: L0;
           snap_head := 1; snap_right := 0 :: rest;
           snap_base := (b - 2)%Z |})).
    { apply mover_rule_2_1. exact Hodd. }
    assert (Hrec := IH L0 (b - 2)%Z (0 :: rest) (z_odd_sub_two b Hodd)).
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


Lemma mover_one_steps_zero : forall L b rest,
  Z.odd b = true ->
  graph_steps segment_mover_program
    (encode_config
      {| snap_state := 6; snap_left := L; snap_head := 0;
         snap_right := 4 :: 1 :: 0 :: rest; snap_base := b |})
    (encode_config
      {| snap_state := 5;
         snap_left := 1 :: 0 :: 4 :: 0 :: L;
         snap_head := match rest with
                      | [] => 0%nat
                      | a :: _ => a
                      end;
         snap_right := match rest with
                       | [] => []
                       | _ :: r => r
                       end;
         snap_base := (b + 8)%Z |}).
Proof.
  intros L b rest Hodd.
  set (b2 := (b + 2)%Z).
  set (b4 := ((b + 2) + 2)%Z).
  set (b6 := (((b + 2) + 2) + 2)%Z).
  assert (H1 : graph_step segment_mover_program
    (encode_config
      {| snap_state := 6; snap_left := L; snap_head := 0;
         snap_right := 4 :: 1 :: 0 :: rest; snap_base := b |}) =
    Some (encode_config
      {| snap_state := 0; snap_left := 0 :: L; snap_head := 4;
         snap_right := 1 :: 0 :: rest; snap_base := b2 |})).
  { unfold b2. apply mover_rule_6_0. exact Hodd. }
  assert (H2 : graph_step segment_mover_program
    (encode_config
      {| snap_state := 0; snap_left := 0 :: L; snap_head := 4;
         snap_right := 1 :: 0 :: rest; snap_base := b2 |}) =
    Some (encode_config
      {| snap_state := 0; snap_left := 4 :: 0 :: L; snap_head := 1;
         snap_right := 0 :: rest; snap_base := b4 |})).
  { unfold b4. apply (mover_rule_0_4 (0 :: L) (1 :: 0 :: rest) b2).
    unfold b2. replace (b + 2)%Z with (b + 2 * Z.of_nat 1)%Z by ring.
    apply z_odd_add_two_n. exact Hodd. }
  assert (H3 : graph_step segment_mover_program
    (encode_config
      {| snap_state := 0; snap_left := 4 :: 0 :: L; snap_head := 1;
         snap_right := 0 :: rest; snap_base := b4 |}) =
    Some (encode_config
      {| snap_state := 1; snap_left := 3 :: 4 :: 0 :: L; snap_head := 0;
         snap_right := rest; snap_base := b6 |})).
  { unfold b6. apply (mover_rule_0_1 (4 :: 0 :: L) (0 :: rest) b4).
    unfold b4, b2. replace ((b + 2) + 2)%Z with (b + 2 * Z.of_nat 2)%Z by ring.
    apply z_odd_add_two_n. exact Hodd. }
  assert (H4 : graph_step segment_mover_program
    (encode_config
      {| snap_state := 1; snap_left := 3 :: 4 :: 0 :: L; snap_head := 0;
         snap_right := rest; snap_base := b6 |}) =
    Some (encode_config
      {| snap_state := 2; snap_left := 4 :: 0 :: L; snap_head := 3;
         snap_right := 1 :: rest; snap_base := (b6 - 2)%Z |})).
  { apply (mover_rule_1_0 (3 :: 4 :: 0 :: L) rest b6).
    unfold b6, b4, b2. replace (((b + 2) + 2) + 2)%Z with (b + 2 * Z.of_nat 3)%Z by ring.
    apply z_odd_add_two_n. exact Hodd. }
  assert (H5 : graph_step segment_mover_program
    (encode_config
      {| snap_state := 2; snap_left := 4 :: 0 :: L; snap_head := 3;
         snap_right := 1 :: rest; snap_base := (b6 - 2)%Z |}) =
    Some (encode_config
      {| snap_state := 3; snap_left := 0 :: L; snap_head := 4;
         snap_right := 0 :: 1 :: rest; snap_base := ((b6 - 2) - 2)%Z |})).
  { apply (mover_rule_2_3 (4 :: 0 :: L) (1 :: rest) (b6 - 2)).
    unfold b6, b4, b2. replace ((((b + 2) + 2) + 2) - 2)%Z with (b + 2 * Z.of_nat 2)%Z by ring.
    apply z_odd_add_two_n. exact Hodd. }
  assert (H6 : graph_step segment_mover_program
    (encode_config
      {| snap_state := 3; snap_left := 0 :: L; snap_head := 4;
         snap_right := 0 :: 1 :: rest; snap_base := ((b6 - 2) - 2)%Z |}) =
    Some (encode_config
      {| snap_state := 4; snap_left := 4 :: 0 :: L; snap_head := 0;
         snap_right := 1 :: rest; snap_base := (((b6 - 2) - 2) + 2)%Z |})).
  { apply (mover_rule_3_4 (0 :: L) (0 :: 1 :: rest) ((b6 - 2) - 2)).
    unfold b6, b4, b2. replace (((((b + 2) + 2) + 2) - 2) - 2)%Z with (b + 2 * Z.of_nat 1)%Z by ring.
    apply z_odd_add_two_n. exact Hodd. }
  assert (H7 : graph_step segment_mover_program
    (encode_config
      {| snap_state := 4; snap_left := 4 :: 0 :: L; snap_head := 0;
         snap_right := 1 :: rest; snap_base := (((b6 - 2) - 2) + 2)%Z |}) =
    Some (encode_config
      {| snap_state := 4; snap_left := 0 :: 4 :: 0 :: L; snap_head := 1;
         snap_right := rest; snap_base := ((((b6 - 2) - 2) + 2) + 2)%Z |})).
  { apply (mover_rule_4_0 (4 :: 0 :: L) (1 :: rest) (((b6 - 2) - 2) + 2)).
    unfold b6, b4, b2. replace ((((((b + 2) + 2) + 2) - 2) - 2) + 2)%Z with (b + 2 * Z.of_nat 2)%Z by ring.
    apply z_odd_add_two_n. exact Hodd. }
  assert (H8 : graph_step segment_mover_program
    (encode_config
      {| snap_state := 4; snap_left := 0 :: 4 :: 0 :: L; snap_head := 1;
         snap_right := rest; snap_base := ((((b6 - 2) - 2) + 2) + 2)%Z |}) =
    Some (encode_config
      {| snap_state := 5; snap_left := 1 :: 0 :: 4 :: 0 :: L;
         snap_head := match rest with
                      | [] => 0%nat
                      | a :: _ => a
                      end;
         snap_right := match rest with
                       | [] => []
                       | _ :: r => r
                       end;
         snap_base := (((((b6 - 2) - 2) + 2) + 2) + 2)%Z |})).
  { apply (mover_rule_4_1 (0 :: 4 :: 0 :: L) rest ((((b6 - 2) - 2) + 2) + 2)).
    unfold b6, b4, b2. replace (((((((b + 2) + 2) + 2) - 2) - 2) + 2) + 2)%Z with (b + 2 * Z.of_nat 3)%Z by ring.
    apply z_odd_add_two_n. exact Hodd. }
  econstructor; [exact H1|].
  econstructor; [exact H2|].
  econstructor; [exact H3|].
  econstructor; [exact H4|].
  econstructor; [exact H5|].
  econstructor; [exact H6|].
  econstructor; [exact H7|].
  econstructor; [exact H8|].
  replace (((((b6 - 2) - 2) + 2) + 2) + 2)%Z
    with (b + 8)%Z by (unfold b6, b4, b2; ring).
  constructor.
Qed.

Lemma mover_skip_zeros : forall k L b rest,
  Z.odd b = true ->
  graph_steps segment_mover_program
    (encode_config
      {| snap_state := 4; snap_left := L; snap_head := 0;
         snap_right := repeat 0 k ++ 1 :: rest; snap_base := b |})
    (encode_config
      {| snap_state := 4;
         snap_left := repeat 0 (k + 1) ++ L;
         snap_head := 1;
         snap_right := rest;
         snap_base := (b + 2 * Z.of_nat (k + 1))%Z |}).
Proof.
  induction k as [| k' IH]; intros L b rest Hodd.
  - cbn [app].
    econstructor.
    + apply mover_rule_4_0. exact Hodd.
    + constructor.
  - cbn [app].
    assert (H1 : graph_step segment_mover_program
      (encode_config
        {| snap_state := 4; snap_left := L; snap_head := 0;
           snap_right := 0 :: repeat 0 k' ++ 1 :: rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 4; snap_left := 0 :: L; snap_head := 0;
           snap_right := repeat 0 k' ++ 1 :: rest; snap_base := (b + 2)%Z |})).
    { apply mover_rule_4_0. exact Hodd. }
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

Lemma mover_one_steps_succ : forall k' L b rest,
  Z.odd b = true ->
  graph_steps segment_mover_program
    (encode_config
      {| snap_state := 6; snap_left := L; snap_head := 0;
         snap_right := 4 :: 1 :: 1 :: repeat 1 k' ++ 0 :: rest;
         snap_base := b |})
    (encode_config
      {| snap_state := 5;
         snap_left := 1 :: repeat 0 (k' + 2) ++ 4 :: 0 :: L;
         snap_head := match rest with
                     | [] => 0%nat
                     | a :: _ => a
                     end;
         snap_right := match rest with
                     | [] => []
                     | _ :: r => r
                     end;
         snap_base := (b + 2 * Z.of_nat k' + 10)%Z |}).
Proof.
  intros k' L b rest Hodd.
  assert (Hodd2 : Z.odd ((b + 2))%Z = true).
  { apply z_odd_add_two. exact Hodd. }
  assert (Hodd4 : Z.odd (((b + 2) + 2))%Z = true).
  { apply z_odd_add_two. exact Hodd2. }
  assert (Hodd6 : Z.odd ((((b + 2) + 2) + 2))%Z = true).
  { apply z_odd_add_two. exact Hodd4. }
  assert (H1 : graph_step segment_mover_program
    (encode_config
      {| snap_state := 6; snap_left := L; snap_head := 0;
         snap_right := 4 :: 1 :: 1 :: repeat 1 k' ++ 0 :: rest;
         snap_base := b |}) =
    Some (encode_config
      {| snap_state := 0; snap_left := 0 :: L; snap_head := 4;
         snap_right := 1 :: 1 :: repeat 1 k' ++ 0 :: rest;
         snap_base := ((b + 2))%Z |})).
  { apply mover_rule_6_0. exact Hodd. }
  assert (H2 : graph_step segment_mover_program
    (encode_config
      {| snap_state := 0; snap_left := 0 :: L; snap_head := 4;
         snap_right := 1 :: 1 :: repeat 1 k' ++ 0 :: rest;
         snap_base := ((b + 2))%Z |}) =
    Some (encode_config
      {| snap_state := 0; snap_left := 4 :: 0 :: L; snap_head := 1;
         snap_right := 1 :: repeat 1 k' ++ 0 :: rest;
         snap_base := (((b + 2) + 2))%Z |})).
  { apply (mover_rule_0_4 (0 :: L) (1 :: 1 :: repeat 1 k' ++ 0 :: rest) ((b + 2))%Z).
    exact Hodd2. }
  assert (H3 : graph_step segment_mover_program
    (encode_config
      {| snap_state := 0; snap_left := 4 :: 0 :: L; snap_head := 1;
         snap_right := 1 :: repeat 1 k' ++ 0 :: rest;
         snap_base := (((b + 2) + 2))%Z |}) =
    Some (encode_config
      {| snap_state := 1; snap_left := 3 :: 4 :: 0 :: L; snap_head := 1;
         snap_right := repeat 1 k' ++ 0 :: rest;
         snap_base := ((((b + 2) + 2) + 2))%Z |})).
  { apply (mover_rule_0_1 (4 :: 0 :: L) (1 :: repeat 1 k' ++ 0 :: rest) (((b + 2) + 2))%Z).
    exact Hodd4. }
  assert (H4 : graph_steps segment_mover_program
    (encode_config
      {| snap_state := 1; snap_left := 3 :: 4 :: 0 :: L; snap_head := 1;
         snap_right := repeat 1 k' ++ 0 :: rest;
         snap_base := ((((b + 2) + 2) + 2))%Z |})
    (encode_config
      {| snap_state := 2;
         snap_left := repeat 1 k' ++ 3 :: 4 :: 0 :: L; snap_head := 1;
         snap_right := 1 :: rest;
         snap_base := (((((b + 2) + 2) + 2) + 2 * Z.of_nat k'))%Z |})).
  { apply (mover_skip_right k' (3 :: 4 :: 0 :: L) ((((b + 2) + 2) + 2))%Z rest).
    exact Hodd6. }
  assert (H5 : graph_steps segment_mover_program
    (encode_config
      {| snap_state := 2;
         snap_left := repeat 1 k' ++ 3 :: 4 :: 0 :: L; snap_head := 1;
         snap_right := 1 :: rest;
         snap_base := (((((b + 2) + 2) + 2) + 2 * Z.of_nat k'))%Z |})
    (encode_config
      {| snap_state := 3; snap_left := 0 :: L; snap_head := 4;
         snap_right := repeat 0 (k' + 2) ++ 1 :: rest;
         snap_base := (((((((b + 2) + 2) + 2) + 2 * Z.of_nat k') - 2 * Z.of_nat k') - 4))%Z |})).
  { apply (mover_skip_left k' L).
    match goal with
    | |- Z.odd ?x = true =>
        replace x with (b + 2 * Z.of_nat (k' + 3))%Z by
          (rewrite (Nat2Z.inj_add k' 3); ring);
        apply z_odd_add_two_n; exact Hodd
    end. }
  assert (H6 : graph_step segment_mover_program
    (encode_config
      {| snap_state := 3; snap_left := 0 :: L; snap_head := 4;
         snap_right := repeat 0 (k' + 2) ++ 1 :: rest;
         snap_base := (((((((b + 2) + 2) + 2) + 2 * Z.of_nat k') - 2 * Z.of_nat k') - 4))%Z |}) =
    Some (encode_config
      {| snap_state := 4; snap_left := 4 :: 0 :: L; snap_head := 0;
         snap_right := repeat 0 (k' + 1) ++ 1 :: rest;
         snap_base := ((((((((b + 2) + 2) + 2) + 2 * Z.of_nat k') - 2 * Z.of_nat k') - 4) + 2))%Z |})).
  { assert (Hr : repeat 0 (k' + 2) ++ 1 :: rest =
                  0 :: repeat 0 (k' + 1) ++ 1 :: rest).
    { replace (k' + 2) with (S (k' + 1)) by lia.
       cbn [repeat]. reflexivity. }
    rewrite Hr.
    apply (mover_rule_3_4 (0 :: L) (0 :: repeat 0 (k' + 1) ++ 1 :: rest)).
    match goal with
    | |- Z.odd ?x = true =>
        replace x with (b + 2)%Z by ring;
        exact Hodd2
    end. }
  assert (H7 : graph_steps segment_mover_program
    (encode_config
      {| snap_state := 4; snap_left := 4 :: 0 :: L; snap_head := 0;
         snap_right := repeat 0 (k' + 1) ++ 1 :: rest;
         snap_base := ((((((((b + 2) + 2) + 2) + 2 * Z.of_nat k') - 2 * Z.of_nat k') - 4) + 2))%Z |})
    (encode_config
      {| snap_state := 4;
         snap_left := repeat 0 (k' + 1 + 1) ++ 4 :: 0 :: L; snap_head := 1;
         snap_right := rest;
         snap_base := (((((((((b + 2) + 2) + 2) + 2 * Z.of_nat k') - 2 * Z.of_nat k') - 4) + 2) + 2 * Z.of_nat (k' + 1 + 1)))%Z |})).
  { apply (mover_skip_zeros (k' + 1) (4 :: 0 :: L)).
    match goal with
    | |- Z.odd ?x = true =>
        replace x with (((b + 2) + 2))%Z by ring;
        exact Hodd4
    end. }
  assert (H8 : graph_step segment_mover_program
    (encode_config
      {| snap_state := 4;
         snap_left := repeat 0 (k' + 1 + 1) ++ 4 :: 0 :: L; snap_head := 1;
         snap_right := rest;
         snap_base := (((((((((b + 2) + 2) + 2) + 2 * Z.of_nat k') - 2 * Z.of_nat k') - 4) + 2) + 2 * Z.of_nat (k' + 1 + 1)))%Z |}) =
    Some (encode_config
      {| snap_state := 5;
         snap_left := 1 :: repeat 0 (k' + 1 + 1) ++ 4 :: 0 :: L;
         snap_head := match rest with
                     | [] => 0%nat
                     | a :: _ => a
                     end;
         snap_right := match rest with
                     | [] => []
                     | _ :: r => r
                     end;
         snap_base := ((((((((((b + 2) + 2) + 2) + 2 * Z.of_nat k') - 2 * Z.of_nat k') - 4) + 2) + 2 * Z.of_nat (k' + 1 + 1)) + 2))%Z |})).
  { apply (mover_rule_4_1 (repeat 0 (k' + 1 + 1) ++ 4 :: 0 :: L) rest).
    match goal with
    | |- Z.odd ?x = true =>
        replace x with (((b + 2) + 2) + 2 * Z.of_nat (k' + 1 + 1))%Z by ring;
        apply z_odd_add_two_n; exact Hodd4
    end. }
  econstructor; [exact H1|].
  econstructor; [exact H2|].
  econstructor; [exact H3|].
  eapply graph_steps_trans; [exact H4|].
  eapply graph_steps_trans; [exact H5|].
  econstructor; [exact H6|].
  eapply graph_steps_trans; [exact H7|].
  econstructor; [exact H8|].
  replace ((((((((((b + 2) + 2) + 2) + 2 * Z.of_nat k') - 2 * Z.of_nat k') - 4) + 2) + 2 * Z.of_nat (k' + 1 + 1)) + 2))%Z with (b + 2 * Z.of_nat k' + 10)%Z by
    (replace (k' + 1 + 1) with (k' + 2) by lia;
     rewrite (Nat2Z.inj_add k' 2); ring).
  replace (k' + 1 + 1) with (k' + 2) by lia.
  constructor.
Qed.

Lemma mover_all_steps : forall n L b rest,
  Z.odd b = true ->
  graph_steps segment_mover_program
    (encode_config
      {| snap_state := 6; snap_left := L; snap_head := 0;
         snap_right := 4 :: repeat 1 n ++ 0 :: rest; snap_base := b |})
    (encode_config
      {| snap_state := 5;
         snap_left := match n with
                      | 0%nat => 0
                      | _ => 1
                      end :: repeat 0 n ++ 4 :: 0 :: L;
         snap_head := match rest with
                      | [] => 0%nat
                      | a :: _ => a
                      end;
         snap_right := match rest with
                       | [] => []
                       | _ :: r => r
                       end;
         snap_base := (b + 2 * Z.of_nat n + 6)%Z |}).
Proof.
  intros n L b rest Hodd.
  destruct n as [| n'].
  - cbn [repeat].
    assert (H1 : graph_step segment_mover_program
      (encode_config
        {| snap_state := 6; snap_left := L; snap_head := 0;
           snap_right := 4 :: 0 :: rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 0; snap_left := 0 :: L; snap_head := 4;
           snap_right := 0 :: rest; snap_base := (b + 2)%Z |})).
    { apply mover_rule_6_0. exact Hodd. }
    assert (H2 : graph_step segment_mover_program
      (encode_config
        {| snap_state := 0; snap_left := 0 :: L; snap_head := 4;
           snap_right := 0 :: rest; snap_base := (b + 2)%Z |}) =
      Some (encode_config
        {| snap_state := 0; snap_left := 4 :: 0 :: L; snap_head := 0;
           snap_right := rest; snap_base := ((b + 2) + 2)%Z |})).
    { apply (mover_rule_0_4 (0 :: L) (0 :: rest) (b + 2)).
      apply z_odd_add_two. exact Hodd. }
    assert (H3 : graph_step segment_mover_program
      (encode_config
        {| snap_state := 0; snap_left := 4 :: 0 :: L; snap_head := 0;
           snap_right := rest; snap_base := ((b + 2) + 2)%Z |}) =
      Some (encode_config
        {| snap_state := 5; snap_left := 0 :: 4 :: 0 :: L;
           snap_head := match rest with
                        | [] => 0%nat
                        | a :: _ => a
                        end;
           snap_right := match rest with
                         | [] => []
                         | _ :: r => r
                         end;
           snap_base := (((b + 2) + 2) + 2)%Z |})).
    { apply (mover_rule_0_0 (4 :: 0 :: L) rest ((b + 2) + 2)).
      exact (z_odd_add_two (b + 2) (z_odd_add_two b Hodd)). }
    econstructor; [exact H1|].
    econstructor; [exact H2|].
    econstructor; [exact H3|].
    replace (((b + 2) + 2) + 2)%Z
      with (b + 2 * Z.of_nat 0 + 6)%Z by ring.
    constructor.
  - destruct n' as [| k'].
    + cbn [repeat].
      replace (b + 2 * Z.of_nat 1 + 6)%Z with (b + 8)%Z by ring.
      apply (mover_one_steps_zero L b rest Hodd).
    + cbn [app].
      replace (b + 2 * Z.of_nat (S (S k')) + 6)%Z
        with (b + 2 * Z.of_nat k' + 10)%Z by
        (rewrite !Nat2Z.inj_succ; ring).
      replace (S (S k')) with (k' + 2) by lia.
      replace (repeat 1 (k' + 2)) with (1 :: 1 :: repeat 1 k') by
        (replace (k' + 2) with (S (S k')) by lia; reflexivity).
      apply (mover_one_steps_succ k' L b rest Hodd).
Qed.

(* 左跳的变体：段边界 4 后面没有保留的 0。
   供循环规则的后续段使用（循环规则只写 4，不再写 0）。 *)
Lemma mover_skip_left_bare : forall k L b rest,
  Z.odd b = true ->
  graph_steps segment_mover_program
    (encode_config
      {| snap_state := 2;
         snap_left := repeat 1 k ++ 3 :: 4 :: L;
         snap_head := 1;
         snap_right := rest; snap_base := b |})
    (encode_config
      {| snap_state := 3;
         snap_left := L;
         snap_head := 4;
         snap_right := repeat 0 (k + 2) ++ rest;
         snap_base := (b - 2 * Z.of_nat k - 4)%Z |}).
Proof.
  induction k as [| k' IH]; intros L b rest Hodd.
  - cbn [repeat app].
    assert (H1 : graph_step segment_mover_program
      (encode_config
        {| snap_state := 2; snap_left := 3 :: 4 :: L;
           snap_head := 1; snap_right := rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 2; snap_left := 4 :: L;
           snap_head := 3; snap_right := 0 :: rest;
           snap_base := (b - 2)%Z |})).
    { apply mover_rule_2_1. exact Hodd. }
    assert (H2 : graph_step segment_mover_program
      (encode_config
        {| snap_state := 2; snap_left := 4 :: L;
           snap_head := 3; snap_right := 0 :: rest;
           snap_base := (b - 2)%Z |}) =
      Some (encode_config
        {| snap_state := 3; snap_left := L;
           snap_head := 4; snap_right := 0 :: 0 :: rest;
           snap_base := ((b - 2) - 2)%Z |})).
    { apply mover_rule_2_3. exact (z_odd_sub_two b Hodd). }
    econstructor; [exact H1|].
    econstructor; [exact H2|].
    replace ((b - 2) - 2)%Z
      with (b - 2 * Z.of_nat 0 - 4)%Z by ring.
    replace (0 :: 0 :: rest)
      with (repeat 0 (0 + 2) ++ rest) by reflexivity.
    constructor.
  - cbn [repeat app].
    assert (H1 : graph_step segment_mover_program
      (encode_config
        {| snap_state := 2;
           snap_left := 1 :: repeat 1 k' ++ 3 :: 4 :: L;
           snap_head := 1; snap_right := rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 2;
           snap_left := repeat 1 k' ++ 3 :: 4 :: L;
           snap_head := 1; snap_right := 0 :: rest;
           snap_base := (b - 2)%Z |})).
    { apply mover_rule_2_1. exact Hodd. }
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

(* 后续段（循环之后）：状态 0、4 :: L 左边界、段长 1。 *)
Lemma mover_segment_one_bare : forall L b rest,
  Z.odd b = true ->
  graph_steps segment_mover_program
    (encode_config
      {| snap_state := 0; snap_left := 4 :: L; snap_head := 1;
         snap_right := 0 :: rest; snap_base := b |})
    (encode_config
      {| snap_state := 5;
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
  assert (H1 : graph_step segment_mover_program
    (encode_config
      {| snap_state := 0; snap_left := 4 :: L; snap_head := 1;
         snap_right := 0 :: rest; snap_base := b |}) =
    Some (encode_config
      {| snap_state := 1; snap_left := 3 :: 4 :: L; snap_head := 0;
         snap_right := rest; snap_base := (b + 2)%Z |})).
  { apply mover_rule_0_1. exact Hodd. }
  assert (H2 : graph_step segment_mover_program
    (encode_config
      {| snap_state := 1; snap_left := 3 :: 4 :: L; snap_head := 0;
         snap_right := rest; snap_base := (b + 2)%Z |}) =
    Some (encode_config
      {| snap_state := 2; snap_left := 4 :: L; snap_head := 3;
         snap_right := 1 :: rest; snap_base := ((b + 2) - 2)%Z |})).
  { apply mover_rule_1_0. exact Ho1. }
  assert (H3 : graph_step segment_mover_program
    (encode_config
      {| snap_state := 2; snap_left := 4 :: L; snap_head := 3;
         snap_right := 1 :: rest; snap_base := ((b + 2) - 2)%Z |}) =
    Some (encode_config
      {| snap_state := 3; snap_left := L; snap_head := 4;
         snap_right := 0 :: 1 :: rest;
         snap_base := (((b + 2) - 2) - 2)%Z |})).
  { apply mover_rule_2_3. exact Ho2. }
  assert (H4 : graph_step segment_mover_program
    (encode_config
      {| snap_state := 3; snap_left := L; snap_head := 4;
         snap_right := 0 :: 1 :: rest;
         snap_base := (((b + 2) - 2) - 2)%Z |}) =
    Some (encode_config
      {| snap_state := 4; snap_left := 4 :: L; snap_head := 0;
         snap_right := 1 :: rest;
         snap_base := ((((b + 2) - 2) - 2) + 2)%Z |})).
  { apply mover_rule_3_4. exact Ho3. }
  assert (H5 : graph_step segment_mover_program
    (encode_config
      {| snap_state := 4; snap_left := 4 :: L; snap_head := 0;
         snap_right := 1 :: rest;
         snap_base := ((((b + 2) - 2) - 2) + 2)%Z |}) =
    Some (encode_config
      {| snap_state := 4; snap_left := 0 :: 4 :: L; snap_head := 1;
         snap_right := rest;
         snap_base := (((((b + 2) - 2) - 2) + 2) + 2)%Z |})).
  { apply mover_rule_4_0. exact Ho4. }
  assert (H6 : graph_step segment_mover_program
    (encode_config
      {| snap_state := 4; snap_left := 0 :: 4 :: L; snap_head := 1;
         snap_right := rest;
         snap_base := (((((b + 2) - 2) - 2) + 2) + 2)%Z |}) =
    Some (encode_config
      {| snap_state := 5; snap_left := 1 :: 0 :: 4 :: L;
         snap_head := match rest with
                      | [] => 0%nat
                      | a :: _ => a
                      end;
         snap_right := match rest with
                       | [] => []
                       | _ :: r => r
                       end;
         snap_base := ((((((b + 2) - 2) - 2) + 2) + 2) + 2)%Z |})).
  { apply mover_rule_4_1. exact Ho5. }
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

(* 后续段（循环之后）：状态 0、4 :: L 左边界、段长 >= 2。 *)
Lemma mover_segment_succ_bare : forall k' L b rest,
  Z.odd b = true ->
  graph_steps segment_mover_program
    (encode_config
      {| snap_state := 0; snap_left := 4 :: L; snap_head := 1;
         snap_right := 1 :: repeat 1 k' ++ 0 :: rest; snap_base := b |})
    (encode_config
      {| snap_state := 5;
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
  assert (H1 : graph_step segment_mover_program
    (encode_config
      {| snap_state := 0; snap_left := 4 :: L; snap_head := 1;
         snap_right := 1 :: repeat 1 k' ++ 0 :: rest; snap_base := b |}) =
    Some (encode_config
      {| snap_state := 1; snap_left := 3 :: 4 :: L; snap_head := 1;
         snap_right := repeat 1 k' ++ 0 :: rest;
         snap_base := (b + 2)%Z |})).
  { apply mover_rule_0_1. exact Hodd. }
  assert (H2 : graph_steps segment_mover_program
    (encode_config
      {| snap_state := 1; snap_left := 3 :: 4 :: L; snap_head := 1;
         snap_right := repeat 1 k' ++ 0 :: rest;
         snap_base := (b + 2)%Z |})
    (encode_config
      {| snap_state := 2;
         snap_left := repeat 1 k' ++ 3 :: 4 :: L; snap_head := 1;
         snap_right := 1 :: rest;
         snap_base := ((b + 2) + 2 * Z.of_nat k')%Z |})).
  { apply (mover_skip_right k' (3 :: 4 :: L) (b + 2) rest). exact Ho1. }
  assert (H3 : graph_steps segment_mover_program
    (encode_config
      {| snap_state := 2;
         snap_left := repeat 1 k' ++ 3 :: 4 :: L; snap_head := 1;
         snap_right := 1 :: rest;
         snap_base := ((b + 2) + 2 * Z.of_nat k')%Z |})
    (encode_config
      {| snap_state := 3; snap_left := L; snap_head := 4;
         snap_right := repeat 0 (k' + 2) ++ 1 :: rest;
         snap_base := (((b + 2) + 2 * Z.of_nat k')
                       - 2 * Z.of_nat k' - 4)%Z |})).
  { apply (mover_skip_left_bare k' L ((b + 2) + 2 * Z.of_nat k') (1 :: rest)).
    exact Ho2. }
  assert (Ho3 : Z.odd ((((b + 2) + 2 * Z.of_nat k')
                        - 2 * Z.of_nat k' - 4)) = true).
  { replace ((((b + 2) + 2 * Z.of_nat k')
              - 2 * Z.of_nat k' - 4))%Z with (b - 2)%Z by ring.
    exact (z_odd_sub_two b Hodd). }
  assert (H4 : graph_step segment_mover_program
    (encode_config
      {| snap_state := 3; snap_left := L; snap_head := 4;
         snap_right := repeat 0 (k' + 2) ++ 1 :: rest;
         snap_base := (((b + 2) + 2 * Z.of_nat k')
                       - 2 * Z.of_nat k' - 4)%Z |}) =
    Some (encode_config
      {| snap_state := 4; snap_left := 4 :: L; snap_head := 0;
         snap_right := repeat 0 (k' + 1) ++ 1 :: rest;
         snap_base := ((((b + 2) + 2 * Z.of_nat k')
                        - 2 * Z.of_nat k' - 4) + 2)%Z |})).
  { replace (k' + 2) with (S (k' + 1)) by lia.
    cbn [repeat].
    apply (mover_rule_3_4 L (0 :: repeat 0 (k' + 1) ++ 1 :: rest)
             ((((b + 2) + 2 * Z.of_nat k') - 2 * Z.of_nat k' - 4))).
    exact Ho3. }
  assert (Ho4 : Z.odd (((((b + 2) + 2 * Z.of_nat k')
                         - 2 * Z.of_nat k' - 4) + 2)) = true).
  { replace (((((b + 2) + 2 * Z.of_nat k')
               - 2 * Z.of_nat k' - 4) + 2))%Z with b by ring.
    exact Hodd. }
  assert (H5 : graph_steps segment_mover_program
    (encode_config
      {| snap_state := 4; snap_left := 4 :: L; snap_head := 0;
         snap_right := repeat 0 (k' + 1) ++ 1 :: rest;
         snap_base := ((((b + 2) + 2 * Z.of_nat k')
                        - 2 * Z.of_nat k' - 4) + 2)%Z |})
    (encode_config
      {| snap_state := 4;
         snap_left := repeat 0 (k' + 1 + 1) ++ 4 :: L; snap_head := 1;
         snap_right := rest;
         snap_base := (((((b + 2) + 2 * Z.of_nat k')
                         - 2 * Z.of_nat k' - 4) + 2)
                       + 2 * Z.of_nat (k' + 1 + 1))%Z |})).
  { apply (mover_skip_zeros (k' + 1) (4 :: L)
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
  assert (H6 : graph_step segment_mover_program
    (encode_config
      {| snap_state := 4;
         snap_left := repeat 0 (k' + 1 + 1) ++ 4 :: L; snap_head := 1;
         snap_right := rest;
         snap_base := (((((b + 2) + 2 * Z.of_nat k')
                         - 2 * Z.of_nat k' - 4) + 2)
                       + 2 * Z.of_nat (k' + 1 + 1))%Z |}) =
    Some (encode_config
      {| snap_state := 5;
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
  { apply (mover_rule_4_1 (repeat 0 (k' + 1 + 1) ++ 4 :: L) rest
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
