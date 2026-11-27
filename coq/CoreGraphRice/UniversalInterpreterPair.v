(* =====================================================================
   UniversalInterpreterPair.v — 两段 unary 读取器

   在 unary_reader_program 的基础上增加第二段的规则：
     (2,1) -> (3,1,R)   开始读第二段
     (2,0) -> (4,0,R)   第二段长度为 0，停机
     (3,1) -> (3,1,R)   继续读第二段的 1
     (3,0) -> (4,0,R)   第二段结束，停机

   本文件证明：输入 1^n 0 1^m 0 rest 被读成两段，最终停在状态 4，
   左带保留两段的 unary 计数。这是多段读取器的第一个拼接步骤。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation
  GraphCompleteness GraphRice UniversalInterpreterReader.
Import ListNotations.
Local Open Scope nat_scope.

Definition unary_pair_reader_program : graph_program :=
  {| graph_start := 0;
     graph_rules :=
       [ {| rule_state := 0; rule_symbol := 0; rule_next_state := 1;
            rule_write_symbol := 0; rule_direction := GoRight |};
         {| rule_state := 1; rule_symbol := 1; rule_next_state := 1;
            rule_write_symbol := 1; rule_direction := GoRight |};
         {| rule_state := 1; rule_symbol := 0; rule_next_state := 2;
            rule_write_symbol := 0; rule_direction := GoRight |};
         {| rule_state := 2; rule_symbol := 1; rule_next_state := 3;
            rule_write_symbol := 1; rule_direction := GoRight |};
         {| rule_state := 2; rule_symbol := 0; rule_next_state := 4;
            rule_write_symbol := 0; rule_direction := GoRight |};
         {| rule_state := 3; rule_symbol := 1; rule_next_state := 3;
            rule_write_symbol := 1; rule_direction := GoRight |};
         {| rule_state := 3; rule_symbol := 0; rule_next_state := 4;
            rule_write_symbol := 0; rule_direction := GoRight |} ] |}.

Lemma pair_prefix_step : forall a rest,
  graph_step unary_pair_reader_program
    (graph_initial unary_pair_reader_program (a :: rest)) =
  Some (encode_config
    {| snap_state := 1;
       snap_left := [0];
       snap_head := a;
       snap_right := rest;
       snap_base := 3 |}).
Proof.
  intros a rest.
  unfold graph_initial, unary_pair_reader_program. simpl.
  rewrite graph_step_encode_rule_cases.
  - simpl. reflexivity.
  - unfold valid_tm_config. reflexivity.
Qed.

Lemma pair_first_one : forall L rest b,
  Z.odd b = true ->
  graph_step unary_pair_reader_program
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
  unfold unary_pair_reader_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma pair_first_one_zero : forall L rest b,
  Z.odd b = true ->
  graph_step unary_pair_reader_program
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
  unfold unary_pair_reader_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma pair_first_zero : forall L rest b,
  Z.odd b = true ->
  graph_step unary_pair_reader_program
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
  unfold unary_pair_reader_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma pair_second_one : forall L rest b,
  Z.odd b = true ->
  graph_step unary_pair_reader_program
    (encode_config
      {| snap_state := 2;
         snap_left := L;
         snap_head := 1;
         snap_right := 1 :: rest;
         snap_base := b |}) =
  Some (encode_config
    {| snap_state := 3;
       snap_left := 1 :: L;
       snap_head := 1;
       snap_right := rest;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_pair_reader_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma pair_second_one_zero : forall L rest b,
  Z.odd b = true ->
  graph_step unary_pair_reader_program
    (encode_config
      {| snap_state := 2;
         snap_left := L;
         snap_head := 1;
         snap_right := 0 :: rest;
         snap_base := b |}) =
  Some (encode_config
    {| snap_state := 3;
       snap_left := 1 :: L;
       snap_head := 0;
       snap_right := rest;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_pair_reader_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma pair_second_zero : forall L rest b,
  Z.odd b = true ->
  graph_step unary_pair_reader_program
    (encode_config
      {| snap_state := 2;
         snap_left := L;
         snap_head := 0;
         snap_right := rest;
         snap_base := b |}) =
  Some (encode_config
    {| snap_state := 4;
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
  unfold unary_pair_reader_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma pair_third_one : forall L rest b,
  Z.odd b = true ->
  graph_step unary_pair_reader_program
    (encode_config
      {| snap_state := 3;
         snap_left := L;
         snap_head := 1;
         snap_right := 1 :: rest;
         snap_base := b |}) =
  Some (encode_config
    {| snap_state := 3;
       snap_left := 1 :: L;
       snap_head := 1;
       snap_right := rest;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_pair_reader_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma pair_third_one_zero : forall L rest b,
  Z.odd b = true ->
  graph_step unary_pair_reader_program
    (encode_config
      {| snap_state := 3;
         snap_left := L;
         snap_head := 1;
         snap_right := 0 :: rest;
         snap_base := b |}) =
  Some (encode_config
    {| snap_state := 3;
       snap_left := 1 :: L;
       snap_head := 0;
       snap_right := rest;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  unfold unary_pair_reader_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma pair_third_zero : forall L rest b,
  Z.odd b = true ->
  graph_step unary_pair_reader_program
    (encode_config
      {| snap_state := 3;
         snap_left := L;
         snap_head := 0;
         snap_right := rest;
         snap_base := b |}) =
  Some (encode_config
    {| snap_state := 4;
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
  unfold unary_pair_reader_program. simpl.
  unfold rule_result. simpl. reflexivity.
Qed.

Lemma pair_first_steps : forall n L b rest,
  Z.odd b = true ->
  graph_steps unary_pair_reader_program
    (encode_config
      {| snap_state := 1;
         snap_left := L;
         snap_head := 1;
         snap_right := repeat 1 n ++ 0 :: rest;
         snap_base := b |})
    (encode_config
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
  - cbn [repeat app].
    econstructor.
    + apply pair_first_one_zero. exact Hodd.
    + econstructor.
      * apply pair_first_zero. exact (z_odd_add_two b Hodd).
      * replace (b + 2 + 2)%Z
          with (b + 2 * Z.of_nat 0 + 4)%Z by ring.
        constructor.
  - cbn [repeat app].
    econstructor.
    + apply pair_first_one. exact Hodd.
    + assert (HIH := IH (1 :: L) (b + 2)%Z rest (z_odd_add_two b Hodd)).
      replace ((b + 2) + 2 * Z.of_nat k + 4)%Z
        with (b + 2 * Z.of_nat (S k) + 4)%Z in HIH by
        (rewrite Nat2Z.inj_succ; ring).
      rewrite repeat_app_cons in HIH.
      exact HIH.
Qed.

Lemma pair_third_steps : forall n L b rest,
  Z.odd b = true ->
  graph_steps unary_pair_reader_program
    (encode_config
      {| snap_state := 3;
         snap_left := L;
         snap_head := 1;
         snap_right := repeat 1 n ++ 0 :: rest;
         snap_base := b |})
    (encode_config
      {| snap_state := 4;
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
    econstructor.
    + apply pair_third_one_zero. exact Hodd.
    + econstructor.
      * apply pair_third_zero. exact (z_odd_add_two b Hodd).
      * replace (b + 2 + 2)%Z
          with (b + 2 * Z.of_nat 0 + 4)%Z by ring.
        constructor.
  - cbn [repeat app].
    econstructor.
    + apply pair_third_one. exact Hodd.
    + assert (HIH := IH (1 :: L) (b + 2)%Z rest (z_odd_add_two b Hodd)).
      replace ((b + 2) + 2 * Z.of_nat k + 4)%Z
        with (b + 2 * Z.of_nat (S k) + 4)%Z in HIH by
        (rewrite Nat2Z.inj_succ; ring).
      rewrite repeat_app_cons in HIH.
      exact HIH.
Qed.

Lemma pair_second_steps : forall m L b rest,
  Z.odd b = true ->
  graph_steps unary_pair_reader_program
    (encode_config
      {| snap_state := 2;
         snap_left := L;
         snap_head := 1;
         snap_right := repeat 1 m ++ 0 :: rest;
         snap_base := b |})
    (encode_config
      {| snap_state := 4;
         snap_left := 0 :: repeat 1 (m + 1) ++ L;
         snap_head := match rest with
                      | [] => 0%nat
                      | a :: _ => a
                      end;
         snap_right := match rest with
                       | [] => []
                       | _ :: r => r
                       end;
         snap_base := (b + 2 * Z.of_nat m + 4)%Z |}).
Proof.
  induction m as [| k IH]; intros L b rest Hodd.
  - cbn [repeat app].
    econstructor.
    + apply pair_second_one_zero. exact Hodd.
    + econstructor.
      * apply pair_third_zero. exact (z_odd_add_two b Hodd).
      * replace (b + 2 + 2)%Z
          with (b + 2 * Z.of_nat 0 + 4)%Z by ring.
        constructor.
  - cbn [repeat app].
    econstructor.
    + apply pair_second_one. exact Hodd.
    + assert (HIH := pair_third_steps k (1 :: L) (b + 2)%Z rest
                     (z_odd_add_two b Hodd)).
      replace ((b + 2) + 2 * Z.of_nat k + 4)%Z
        with (b + 2 * Z.of_nat (S k) + 4)%Z in HIH by
        (rewrite Nat2Z.inj_succ; ring).
      rewrite repeat_app_cons in HIH.
      rewrite repeat_app_cons in HIH.
      replace (S k + 1) with (S (S k)) by lia.
      cbn [repeat app].
      exact HIH.
Qed.

Lemma graph_steps_trans : forall p g1 g2 g3,
  graph_steps p g1 g2 ->
  graph_steps p g2 g3 ->
  graph_steps p g1 g3.
Proof.
  intros p g1 g2 g3 H12 H23.
  induction H12 as [g | g g1' g2' Hstep Hsteps IH].
  - exact H23.
  - econstructor; [exact Hstep | apply IH; exact H23].
Qed.

Lemma pair_reader_steps_zero_zero : forall rest,
  graph_steps unary_pair_reader_program
    (graph_initial unary_pair_reader_program (0 :: 0 :: rest))
    (encode_config
      {| snap_state := 4;
         snap_left := [0; 0; 0];
         snap_head := match rest with
                      | [] => 0%nat
                      | a :: _ => a
                      end;
         snap_right := match rest with
                       | [] => []
                       | _ :: r => r
                       end;
         snap_base := 7%Z |}).
Proof.
  intros rest.
  assert (Hpre : graph_steps unary_pair_reader_program
    (graph_initial unary_pair_reader_program (0 :: 0 :: rest))
    (encode_config
      {| snap_state := 1; snap_left := [0]; snap_head := 0;
         snap_right := 0 :: rest; snap_base := 3 |})).
  { econstructor; [apply pair_prefix_step|constructor]. }
  assert (Hfirst : graph_steps unary_pair_reader_program
    (encode_config
      {| snap_state := 1; snap_left := [0]; snap_head := 0;
         snap_right := 0 :: rest; snap_base := 3 |})
    (encode_config
      {| snap_state := 2; snap_left := [0; 0]; snap_head := 0;
         snap_right := rest; snap_base := 5 |})).
  { econstructor; [apply pair_first_zero; reflexivity|constructor]. }
  assert (Hsecond : graph_steps unary_pair_reader_program
    (encode_config
      {| snap_state := 2; snap_left := [0; 0]; snap_head := 0;
         snap_right := rest; snap_base := 5 |})
    (encode_config
      {| snap_state := 4; snap_left := [0; 0; 0];
         snap_head := match rest with
                      | [] => 0%nat
                      | a :: _ => a
                      end;
         snap_right := match rest with
                       | [] => []
                       | _ :: r => r
                       end;
         snap_base := 7 |})).
  { econstructor; [apply pair_second_zero; reflexivity|constructor]. }
  eapply graph_steps_trans; [exact Hpre|].
  eapply graph_steps_trans; [exact Hfirst|exact Hsecond].
Qed.

Lemma pair_reader_steps_zero_succ : forall m' rest,
  graph_steps unary_pair_reader_program
    (graph_initial unary_pair_reader_program
       (0 :: 1 :: repeat 1 m' ++ 0 :: rest))
    (encode_config
      {| snap_state := 4;
         snap_left := 0 :: repeat 1 (S m') ++ 0 :: [0];
         snap_head := match rest with
                      | [] => 0%nat
                      | a :: _ => a
                      end;
         snap_right := match rest with
                       | [] => []
                       | _ :: r => r
                       end;
         snap_base := (2 * Z.of_nat (S m') + 7)%Z |}).
Proof.
  intros m' rest.
  assert (Hpre : graph_steps unary_pair_reader_program
    (graph_initial unary_pair_reader_program
       (0 :: 1 :: repeat 1 m' ++ 0 :: rest))
    (encode_config
      {| snap_state := 1; snap_left := [0]; snap_head := 0;
         snap_right := 1 :: repeat 1 m' ++ 0 :: rest; snap_base := 3 |})).
  { econstructor; [apply pair_prefix_step|constructor]. }
  assert (Hfirst : graph_steps unary_pair_reader_program
    (encode_config
      {| snap_state := 1; snap_left := [0]; snap_head := 0;
         snap_right := 1 :: repeat 1 m' ++ 0 :: rest; snap_base := 3 |})
    (encode_config
      {| snap_state := 2; snap_left := [0; 0]; snap_head := 1;
         snap_right := repeat 1 m' ++ 0 :: rest; snap_base := 5 |})).
  { econstructor; [apply pair_first_zero; reflexivity|constructor]. }
  assert (Hsecond := pair_second_steps m' [0; 0] 5 rest (eq_refl true)).
  replace (5 + 2 * Z.of_nat m' + 4)%Z
    with (2 * Z.of_nat (S m') + 7)%Z in Hsecond by
    (rewrite Nat2Z.inj_succ; ring).
  replace (m' + 1) with (S m') in Hsecond by lia.
  eapply graph_steps_trans; [exact Hpre|].
  eapply graph_steps_trans; [exact Hfirst|exact Hsecond].
Qed.


Lemma z_odd_two_n_plus_seven : forall n : nat,
  Z.odd (3 + 2 * Z.of_nat n + 4) = true.
Proof.
  intros n.
  replace (3 + 2 * Z.of_nat n + 4)%Z
    with (7 + 2 * Z.of_nat n)%Z by ring.
  rewrite Z.odd_add_mul_2.
  reflexivity.
Qed.

Lemma pair_reader_steps_succ_zero : forall n' rest,
  graph_steps unary_pair_reader_program
    (graph_initial unary_pair_reader_program
       (1 :: repeat 1 n' ++ 0 :: 0 :: rest))
    (encode_config
      {| snap_state := 4;
         snap_left := 0 :: 0 :: 1 :: repeat 1 n' ++ [0];
         snap_head := match rest with
                      | [] => 0%nat
                      | a :: _ => a
                      end;
         snap_right := match rest with
                       | [] => []
                       | _ :: r => r
                       end;
         snap_base := (2 * Z.of_nat (S n') + 7)%Z |}).
Proof.
  intros n' rest.
  assert (Hpre : graph_steps unary_pair_reader_program
    (graph_initial unary_pair_reader_program
       (1 :: repeat 1 n' ++ 0 :: 0 :: rest))
    (encode_config
      {| snap_state := 1; snap_left := [0]; snap_head := 1;
         snap_right := repeat 1 n' ++ 0 :: 0 :: rest; snap_base := 3 |})).
  { econstructor; [apply pair_prefix_step|constructor]. }
  assert (Hfirst := pair_first_steps n' [0] 3 (0 :: rest) (eq_refl true)).
  assert (Hstep : graph_step unary_pair_reader_program
    (encode_config
      {| snap_state := 2; snap_left := 0 :: repeat 1 n' ++ [1; 0];
         snap_head := 0; snap_right := rest;
         snap_base := (3 + 2 * Z.of_nat n' + 4)%Z |})
    = Some (encode_config
      {| snap_state := 4; snap_left := 0 :: 0 :: repeat 1 n' ++ [1; 0];
         snap_head := match rest with
                      | [] => 0%nat
                      | a :: _ => a
                      end;
         snap_right := match rest with
                       | [] => []
                       | _ :: r => r
                       end;
         snap_base := (3 + 2 * Z.of_nat n' + 4 + 2)%Z |})).
  { apply pair_second_zero. exact (z_odd_two_n_plus_seven n'). }
  assert (Hsecond : graph_steps unary_pair_reader_program
    (encode_config
      {| snap_state := 2; snap_left := 0 :: repeat 1 n' ++ [1; 0];
         snap_head := 0; snap_right := rest;
         snap_base := (3 + 2 * Z.of_nat n' + 4)%Z |})
    (encode_config
      {| snap_state := 4; snap_left := 0 :: 0 :: 1 :: repeat 1 n' ++ [0];
         snap_head := match rest with
                      | [] => 0%nat
                      | a :: _ => a
                      end;
         snap_right := match rest with
                       | [] => []
                       | _ :: r => r
                       end;
         snap_base := (3 + 2 * Z.of_nat n' + 4 + 2)%Z |})).
  { econstructor; [exact Hstep|].
    rewrite repeat_app_cons. constructor. }
  replace (3 + 2 * Z.of_nat n' + 4 + 2)%Z
    with (2 * Z.of_nat (S n') + 7)%Z in Hsecond by
    (rewrite Nat2Z.inj_succ; ring).
  eapply graph_steps_trans; [exact Hpre|].
  eapply graph_steps_trans; [exact Hfirst|exact Hsecond].
Qed.

Lemma pair_reader_steps_succ_succ : forall n' m' rest,
  graph_steps unary_pair_reader_program
    (graph_initial unary_pair_reader_program
       (1 :: repeat 1 n' ++ 0 :: 1 :: repeat 1 m' ++ 0 :: rest))
    (encode_config
      {| snap_state := 4;
         snap_left := 0 :: 1 :: repeat 1 m' ++ 0 :: repeat 1 n' ++ [1; 0];
         snap_head := match rest with
                      | [] => 0%nat
                      | a :: _ => a
                      end;
         snap_right := match rest with
                       | [] => []
                       | _ :: r => r
                       end;
         snap_base := (2 * Z.of_nat (S n') + 2 * Z.of_nat (S m') + 7)%Z |}).
Proof.
  intros n' m' rest.
  assert (Hpre : graph_steps unary_pair_reader_program
    (graph_initial unary_pair_reader_program
       (1 :: repeat 1 n' ++ 0 :: 1 :: repeat 1 m' ++ 0 :: rest))
    (encode_config
      {| snap_state := 1; snap_left := [0]; snap_head := 1;
         snap_right := repeat 1 n' ++ 0 :: 1 :: repeat 1 m' ++ 0 :: rest;
         snap_base := 3 |})).
  { econstructor; [apply pair_prefix_step|constructor]. }
  assert (Hfirst := pair_first_steps n' [0] 3
                     (1 :: repeat 1 m' ++ 0 :: rest) (eq_refl true)).
  assert (Hsecond := pair_second_steps m' (0 :: repeat 1 n' ++ [1; 0])
                       (3 + 2 * Z.of_nat n' + 4) rest
                       (z_odd_two_n_plus_seven n')).
  replace (3 + 2 * Z.of_nat n' + 4 + 2 * Z.of_nat m' + 4)%Z
    with (2 * Z.of_nat (S n') + 2 * Z.of_nat (S m') + 7)%Z in Hsecond by
    (repeat rewrite Nat2Z.inj_succ; ring).
  replace (m' + 1) with (S m') in Hsecond by lia.
  cbn [repeat app] in Hsecond.
  eapply graph_steps_trans; [exact Hpre|].
  eapply graph_steps_trans; [exact Hfirst|exact Hsecond].
Qed.

Lemma pair_reader_steps : forall n m rest,
  graph_steps unary_pair_reader_program
    (graph_initial unary_pair_reader_program
       (repeat 1 n ++ 0 :: repeat 1 m ++ 0 :: rest))
    (encode_config
      {| snap_state := 4;
         snap_left := 0 :: repeat 1 m ++ 0 :: repeat 1 n ++ [0];
         snap_head := match rest with
                      | [] => 0%nat
                      | a :: _ => a
                      end;
         snap_right := match rest with
                       | [] => []
                       | _ :: r => r
                       end;
         snap_base := (2 * Z.of_nat n + 2 * Z.of_nat m + 7)%Z |}).
Proof.
  intros n m rest.
  destruct n as [| n']; destruct m as [| m'].
  - cbn [repeat app]. apply pair_reader_steps_zero_zero.
  - cbn [repeat app]. apply pair_reader_steps_zero_succ.
  - cbn [repeat app]. apply pair_reader_steps_succ_zero.
  - cbn [repeat app].
    replace (1 :: repeat 1 n' ++ [0])
      with (repeat 1 n' ++ [1; 0]) by
      (rewrite repeat_app_cons; reflexivity).
    apply pair_reader_steps_succ_succ.
Qed.

Lemma z_odd_pair_base : forall n m : nat,
  Z.odd (2 * Z.of_nat n + 2 * Z.of_nat m + 7) = true.
Proof.
  intros n m.
  replace (2 * Z.of_nat n + 2 * Z.of_nat m + 7)%Z
    with (7 + 2 * (Z.of_nat n + Z.of_nat m))%Z by ring.
  rewrite Z.odd_add_mul_2.
  reflexivity.
Qed.

Lemma pair_reader_step_none : forall s,
  snap_state s = 4%nat ->
  valid_tm_config s ->
  graph_step unary_pair_reader_program (encode_config s) = None.
Proof.
  intros s Hq Hv.
  rewrite graph_step_encode_rule_cases; [|exact Hv].
  unfold unary_pair_reader_program. simpl.
  rewrite Hq. simpl. reflexivity.
Qed.

Theorem pair_reader_computes : forall n m rest,
  graph_computes unary_pair_reader_program
    (repeat 1 n ++ 0 :: repeat 1 m ++ 0 :: rest)
    (tape_output
      {| snap_state := 4;
         snap_left := 0 :: repeat 1 m ++ 0 :: repeat 1 n ++ [0];
         snap_head := match rest with
                      | [] => 0%nat
                      | a :: _ => a
                      end;
         snap_right := match rest with
                       | [] => []
                       | _ :: r => r
                       end;
         snap_base := (2 * Z.of_nat n + 2 * Z.of_nat m + 7)%Z |}).
Proof.
  intros n m rest.
  set (s := {| snap_state := 4;
               snap_left := 0 :: repeat 1 m ++ 0 :: repeat 1 n ++ [0];
               snap_head := match rest with
                            | [] => 0%nat
                            | a :: _ => a
                            end;
               snap_right := match rest with
                             | [] => []
                             | _ :: r => r
                             end;
               snap_base := (2 * Z.of_nat n + 2 * Z.of_nat m + 7)%Z |}).
  assert (Hsteps : graph_steps unary_pair_reader_program
    (graph_initial unary_pair_reader_program
       (repeat 1 n ++ 0 :: repeat 1 m ++ 0 :: rest))
    (encode_config s)).
  { unfold s. apply pair_reader_steps. }
  assert (Hv : valid_tm_config s).
  { unfold s, valid_tm_config. apply z_odd_pair_base. }
  assert (Hnone : graph_step unary_pair_reader_program (encode_config s) = None).
  { apply pair_reader_step_none.
    - unfold s. reflexivity.
    - exact Hv. }
  destruct (graph_run_complete unary_pair_reader_program
              (graph_initial unary_pair_reader_program
                 (repeat 1 n ++ 0 :: repeat 1 m ++ 0 :: rest))
              (encode_config s) Hsteps Hnone) as [fuel Hrun].
  exists (encode_config s). split.
  - apply graph_run_sound in Hrun. exact (proj1 Hrun).
  - split.
    + apply graph_run_sound in Hrun. exact (proj2 Hrun).
    + apply decode_output_encode. exact Hv.
Qed.
