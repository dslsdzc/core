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
  GraphCompleteness GraphRice UniversalInterpreterReader UniversalInterpreterPair.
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

Lemma counter_skip_steps_one : forall k L b rest,
  Z.odd b = true ->
  graph_steps unary_counter_program
    (encode_config
      {| snap_state := 1; snap_left := L; snap_head := 1;
         snap_right := repeat 1 k ++ 0 :: rest; snap_base := b |})
    (encode_config
      {| snap_state := 2;
         snap_left := repeat 1 k ++ L;
         snap_head := 1;
         snap_right := 0 :: rest;
         snap_base := (b + 2 * Z.of_nat k)%Z |}).
Proof.
  induction k as [| k' IH]; intros L b rest Hodd.
  - cbn [repeat app].
    assert (H1 : graph_step unary_counter_program
      (encode_config
        {| snap_state := 1; snap_left := L; snap_head := 1;
           snap_right := 0 :: rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 1; snap_left := 1 :: L; snap_head := 0;
           snap_right := rest; snap_base := (b + 2)%Z |})).
    { apply counter_skip_one_zero. exact Hodd. }
    assert (H2 : graph_step unary_counter_program
      (encode_config
        {| snap_state := 1; snap_left := 1 :: L; snap_head := 0;
           snap_right := rest; snap_base := (b + 2)%Z |}) =
      Some (encode_config
        {| snap_state := 2; snap_left := L; snap_head := 1;
           snap_right := 0 :: rest; snap_base := ((b + 2) - 2)%Z |})).
    { apply counter_skip_zero. exact (z_odd_add_two b Hodd). }
    econstructor; [exact H1|].
    econstructor; [exact H2|].
    replace ((b + 2) - 2)%Z with (b + 2 * Z.of_nat 0)%Z by ring.
    constructor.
  - cbn [repeat app].
    assert (H1 : graph_step unary_counter_program
      (encode_config
        {| snap_state := 1; snap_left := L; snap_head := 1;
           snap_right := 1 :: repeat 1 k' ++ 0 :: rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 1; snap_left := 1 :: L; snap_head := 1;
           snap_right := repeat 1 k' ++ 0 :: rest; snap_base := (b + 2)%Z |})).
    { apply counter_skip_one. exact Hodd. }
    assert (Hrec := IH (1 :: L) (b + 2)%Z rest (z_odd_add_two b Hodd)).
    econstructor; [exact H1|].
    replace (b + 2 + 2 * Z.of_nat k')%Z
      with (b + 2 * Z.of_nat (S k'))%Z in Hrec by
      (rewrite Nat2Z.inj_succ; ring).
    rewrite repeat_app_cons in Hrec.
    cbn [repeat app] in Hrec.
    exact Hrec.
Qed.

Lemma z_odd_five_plus_two : forall k : nat,
  Z.odd (5 + 2 * Z.of_nat k) = true.
Proof.
  intros k. rewrite Z.odd_add_mul_2. reflexivity.
Qed.

Lemma z_odd_seven_plus_two : forall k : nat,
  Z.odd (7 + 2 * Z.of_nat k) = true.
Proof.
  intros k. rewrite Z.odd_add_mul_2. reflexivity.
Qed.

Lemma counter_steps : forall k rest,
  graph_steps unary_counter_program
    (graph_initial unary_counter_program (repeat 1 (S k) ++ 0 :: rest))
    (encode_config
      {| snap_state := 4;
         snap_left := 0 :: 0 :: repeat 1 k ++ [0];
         snap_head := match rest with
                      | [] => 0%nat
                      | a :: _ => a
                      end;
         snap_right := match rest with
                       | [] => []
                       | _ :: r => r
                       end;
         snap_base := (2 * Z.of_nat k + 7)%Z |}).
Proof.
  destruct k as [| k']; intros rest.
  - cbn [repeat app].
    assert (Hpre : graph_steps unary_counter_program
      (graph_initial unary_counter_program (1 :: 0 :: rest))
      (encode_config
        {| snap_state := 0; snap_left := [0]; snap_head := 1;
           snap_right := 0 :: rest; snap_base := 3 |})).
    { econstructor; [apply counter_prefix|constructor]. }
    assert (H1 : graph_step unary_counter_program
      (encode_config
        {| snap_state := 0; snap_left := [0]; snap_head := 1;
           snap_right := 0 :: rest; snap_base := 3 |}) =
      Some (encode_config
        {| snap_state := 1; snap_left := 1 :: [0]; snap_head := 0;
           snap_right := rest; snap_base := 5 |})).
    { apply counter_first_one_zero. reflexivity. }
    assert (H2 : graph_step unary_counter_program
      (encode_config
        {| snap_state := 1; snap_left := 1 :: [0]; snap_head := 0;
           snap_right := rest; snap_base := 5 |}) =
      Some (encode_config
        {| snap_state := 2; snap_left := [0]; snap_head := 1;
           snap_right := 0 :: rest; snap_base := 3 |})).
    { apply counter_skip_zero. reflexivity. }
    assert (H3 : graph_step unary_counter_program
      (encode_config
        {| snap_state := 2; snap_left := [0]; snap_head := 1;
           snap_right := 0 :: rest; snap_base := 3 |}) =
      Some (encode_config
        {| snap_state := 3; snap_left := 0 :: [0]; snap_head := 0;
           snap_right := rest; snap_base := 5 |})).
    { apply counter_write_zero. reflexivity. }
    assert (H4 : graph_step unary_counter_program
      (encode_config
        {| snap_state := 3; snap_left := 0 :: [0]; snap_head := 0;
           snap_right := rest; snap_base := 5 |}) =
      Some (encode_config
        {| snap_state := 4; snap_left := 0 :: 0 :: [0];
           snap_head := match rest with
                        | [] => 0%nat
                        | a :: _ => a
                        end;
           snap_right := match rest with
                         | [] => []
                         | _ :: r => r
                         end;
           snap_base := 7 |})).
    { apply counter_finish. reflexivity. }
    eapply graph_steps_trans; [exact Hpre|].
    econstructor; [exact H1|].
    econstructor; [exact H2|].
    econstructor; [exact H3|].
    econstructor; [exact H4|].
    replace (2 * Z.of_nat 0 + 7)%Z with 7%Z by ring.
    constructor.
  - cbn [repeat app].
    assert (Hpre : graph_steps unary_counter_program
      (graph_initial unary_counter_program
         (1 :: 1 :: repeat 1 k' ++ 0 :: rest))
      (encode_config
        {| snap_state := 0; snap_left := [0]; snap_head := 1;
           snap_right := 1 :: repeat 1 k' ++ 0 :: rest; snap_base := 3 |})).
    { econstructor; [apply counter_prefix|constructor]. }
    assert (H1 : graph_step unary_counter_program
      (encode_config
        {| snap_state := 0; snap_left := [0]; snap_head := 1;
           snap_right := 1 :: repeat 1 k' ++ 0 :: rest; snap_base := 3 |}) =
      Some (encode_config
        {| snap_state := 1; snap_left := 1 :: [0]; snap_head := 1;
           snap_right := repeat 1 k' ++ 0 :: rest; snap_base := 5 |})).
    { apply counter_first_one. reflexivity. }
    assert (H2 := counter_skip_steps_one k' (1 :: [0]) 5 rest (eq_refl true)).
    assert (H3 : graph_step unary_counter_program
      (encode_config
        {| snap_state := 2; snap_left := repeat 1 k' ++ 1 :: [0];
           snap_head := 1; snap_right := 0 :: rest;
           snap_base := (5 + 2 * Z.of_nat k')%Z |}) =
      Some (encode_config
        {| snap_state := 3; snap_left := 0 :: repeat 1 k' ++ 1 :: [0];
           snap_head := 0; snap_right := rest;
           snap_base := (5 + 2 * Z.of_nat k' + 2)%Z |})).
    { apply counter_write_zero. exact (z_odd_five_plus_two k'). }
    assert (H4 : graph_step unary_counter_program
      (encode_config
        {| snap_state := 3; snap_left := 0 :: repeat 1 k' ++ 1 :: [0];
           snap_head := 0; snap_right := rest;
           snap_base := (5 + 2 * Z.of_nat k' + 2)%Z |}) =
      Some (encode_config
        {| snap_state := 4; snap_left := 0 :: 0 :: repeat 1 k' ++ 1 :: [0];
           snap_head := match rest with
                        | [] => 0%nat
                        | a :: _ => a
                        end;
           snap_right := match rest with
                         | [] => []
                         | _ :: r => r
                         end;
           snap_base := (5 + 2 * Z.of_nat k' + 2 + 2)%Z |})).
    { apply counter_finish.
      replace (5 + 2 * Z.of_nat k' + 2)%Z
        with (7 + 2 * Z.of_nat k')%Z by ring.
      exact (z_odd_seven_plus_two k'). }
    eapply graph_steps_trans; [exact Hpre|].
    econstructor; [exact H1|].
    eapply graph_steps_trans; [exact H2|].
    econstructor; [exact H3|].
    econstructor; [exact H4|].
    rewrite repeat_app_cons.
    replace (5 + 2 * Z.of_nat k' + 2 + 2)%Z
      with (2 * Z.of_nat (S k') + 7)%Z by
      (rewrite Nat2Z.inj_succ; ring).
    constructor.
Qed.

Lemma counter_step_none : forall s,
  snap_state s = 4%nat ->
  valid_tm_config s ->
  graph_step unary_counter_program (encode_config s) = None.
Proof.
  intros s Hq Hv.
  rewrite graph_step_encode_rule_cases; [|exact Hv].
  unfold unary_counter_program. simpl.
  rewrite Hq. simpl. reflexivity.
Qed.

Theorem counter_computes : forall k rest,
  graph_computes unary_counter_program
    (repeat 1 (S k) ++ 0 :: rest)
    (tape_output
      {| snap_state := 4;
         snap_left := 0 :: 0 :: repeat 1 k ++ [0];
         snap_head := match rest with
                      | [] => 0%nat
                      | a :: _ => a
                      end;
         snap_right := match rest with
                       | [] => []
                       | _ :: r => r
                       end;
         snap_base := (2 * Z.of_nat k + 7)%Z |}).
Proof.
  intros k rest.
  set (s := {| snap_state := 4;
               snap_left := 0 :: 0 :: repeat 1 k ++ [0];
               snap_head := match rest with
                            | [] => 0%nat
                            | a :: _ => a
                            end;
               snap_right := match rest with
                             | [] => []
                             | _ :: r => r
                             end;
               snap_base := (2 * Z.of_nat k + 7)%Z |}).
  assert (Hsteps : graph_steps unary_counter_program
    (graph_initial unary_counter_program (repeat 1 (S k) ++ 0 :: rest))
    (encode_config s)).
  { unfold s. apply counter_steps. }
  assert (Hv : valid_tm_config s).
  { unfold s, valid_tm_config.
    replace (2 * Z.of_nat k + 7)%Z
      with (7 + 2 * Z.of_nat k)%Z by ring.
    exact (z_odd_seven_plus_two k). }
  assert (Hnone : graph_step unary_counter_program (encode_config s) = None).
  { apply counter_step_none.
    - unfold s. reflexivity.
    - exact Hv. }
  destruct (graph_run_complete unary_counter_program
              (graph_initial unary_counter_program
                 (repeat 1 (S k) ++ 0 :: rest))
              (encode_config s) Hsteps Hnone) as [fuel Hrun].
  exists (encode_config s). split.
  - apply graph_run_sound in Hrun. exact (proj1 Hrun).
  - split.
    + apply graph_run_sound in Hrun. exact (proj2 Hrun).
    + apply decode_output_encode. exact Hv.
Qed.
