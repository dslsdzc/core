(* =====================================================================
   UniversalInterpreterReader.v — 解释器规则表的第一个构造块

   图程序的规则只能匹配具体的符号（rule_symbol : nat），不能通配任意
   nat。因此通用解释器必须工作在 0/1 位串上。本文件先构造并证明一个
   最小的 unary 读取器：

     输入 1^n 0 rest（从 graph_initial 的空白头开始）
     规则 (0,0) 跳过初始空白
     规则 (1,1) 连续读取 n 个 1
     规则 (1,0) 读到分隔符 0，进入无规则的停机状态 2

   这是后续“程序区读取器 / 规则查找器”的规则表基础。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation
  GraphCompleteness GraphRice FiniteAlphabet BinaryUniversal.
Import ListNotations.
Local Open Scope nat_scope.

Definition unary_reader_program : graph_program :=
  {| graph_start := 0;
     graph_rules :=
       [ {| rule_state := 0; rule_symbol := 0; rule_next_state := 1;
            rule_write_symbol := 0; rule_direction := GoRight |};
         {| rule_state := 1; rule_symbol := 1; rule_next_state := 1;
            rule_write_symbol := 1; rule_direction := GoRight |};
         {| rule_state := 1; rule_symbol := 0; rule_next_state := 2;
            rule_write_symbol := 0; rule_direction := GoRight |} ] |}.

Lemma unary_reader_prefix_step : forall rest,
  graph_step unary_reader_program
    (graph_initial unary_reader_program (1 :: rest)) =
  Some (encode_config
    {| snap_state := 1;
       snap_left := [0];
       snap_head := 1;
       snap_right := rest;
       snap_base := 3 |}).
Proof.
  intros rest.
  unfold graph_initial, unary_reader_program. simpl.
  rewrite graph_step_encode_rule_cases.
  - simpl. reflexivity.
  - unfold valid_tm_config. reflexivity.
Qed.

Lemma unary_reader_read_one : forall L rest b,
  Z.odd b = true ->
  graph_step unary_reader_program
    (encode_config
      {| snap_state := 1;
         snap_left := L;
         snap_head := 1;
         snap_right := 1 :: rest;
         snap_base := b |}) =
  Some (encode_config
    {| snap_state := 1;
       snap_left := 1 :: L;
       snap_head := 1;
       snap_right := rest;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_reader_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma unary_reader_read_zero : forall L rest b,
  Z.odd b = true ->
  graph_step unary_reader_program
    (encode_config
      {| snap_state := 1;
         snap_left := L;
         snap_head := 0;
         snap_right := rest;
         snap_base := b |}) =
  Some (encode_config
    {| snap_state := 2;
       snap_left := 0 :: L;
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
  unfold unary_reader_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma z_odd_add_two : forall b : Z,
  Z.odd b = true -> Z.odd (b + 2) = true.
Proof.
  intros b H.
  replace (b + 2)%Z with (b + 2 * 1)%Z by ring.
  rewrite Z.odd_add_mul_2.
  exact H.
Qed.

Lemma unary_reader_read_one_zero : forall L rest b,
  Z.odd b = true ->
  graph_step unary_reader_program
    (encode_config
      {| snap_state := 1;
         snap_left := L;
         snap_head := 1;
         snap_right := 0 :: rest;
         snap_base := b |}) =
  Some (encode_config
    {| snap_state := 1;
       snap_left := 1 :: L;
       snap_head := 0;
       snap_right := rest;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_reader_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma repeat_app_cons : forall (A : Type) (a : A) n (l : list A),
  repeat a n ++ a :: l = a :: repeat a n ++ l.
Proof.
  intros A a n. induction n as [| k IH]; intros l; simpl.
  - reflexivity.
  - rewrite IH. reflexivity.
Qed.

Lemma unary_reader_loop : forall n L b rest,
  Z.odd b = true ->
  graph_run unary_reader_program
    (encode_config
      {| snap_state := 1;
         snap_left := L;
         snap_head := 1;
         snap_right := repeat 1 n ++ 0 :: rest;
         snap_base := b |})
    (n + 2) =
  Some (encode_config
    {| snap_state := 2;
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
  - simpl. rewrite unary_reader_read_one_zero.
    + simpl. rewrite unary_reader_read_zero.
      * simpl. rewrite graph_step_encode_rule_cases.
        -- unfold unary_reader_program. simpl.
           replace (b + 2 + 2)%Z with (b + 2 * Z.of_nat 0 + 4)%Z by ring.
           reflexivity.
        -- simpl. unfold valid_tm_config.
           exact (z_odd_add_two (b + 2) (z_odd_add_two b Hodd)).
      * exact (z_odd_add_two b Hodd).
    + exact Hodd.
  - simpl. rewrite unary_reader_read_one.
    + simpl. rewrite (IH (1 :: L) (b + 2)%Z rest (z_odd_add_two b Hodd)).
      replace (b + 2 + 2 * Z.of_nat k + 4)%Z
        with (b + 2 * Z.of_nat (S k) + 4)%Z by
        (rewrite Nat2Z.inj_succ; ring).
      rewrite repeat_app_cons. reflexivity.
    + exact Hodd.
Qed.

Lemma unary_reader_prefix_step_any : forall a rest,
  graph_step unary_reader_program
    (graph_initial unary_reader_program (a :: rest)) =
  Some (encode_config
    {| snap_state := 1;
       snap_left := [0];
       snap_head := a;
       snap_right := rest;
       snap_base := 3 |}).
Proof.
  intros a rest.
  unfold graph_initial, unary_reader_program. simpl.
  rewrite graph_step_encode_rule_cases.
  - simpl. reflexivity.
  - unfold valid_tm_config. reflexivity.
Qed.


Lemma nats_to_bits_repeat_one : forall n rest,
  nats_to_bits (repeat 1 n ++ 0 :: rest) =
  repeat true n ++ false :: nats_to_bits rest.
Proof.
  intros n rest.
  induction n as [| k IH]; simpl.
  - reflexivity.
  - rewrite IH. reflexivity.
Qed.

Lemma unary_reader_decode : forall n rest,
  decode_nat_rest (nats_to_bits (repeat 1 n ++ 0 :: rest)) =
  Some (n, nats_to_bits rest).
Proof.
  intros n rest.
  rewrite nats_to_bits_repeat_one.
  replace (repeat true n ++ false :: nats_to_bits rest)
    with ((repeat true n ++ [false]) ++ nats_to_bits rest).
  - change (decode_nat_rest (encode_nat n ++ nats_to_bits rest) =
            Some (n, nats_to_bits rest)).
    apply decode_nat_rest_encode.
  - rewrite <- app_assoc. simpl. reflexivity.
Qed.
