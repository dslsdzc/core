(* =====================================================================
   BinaryCompiler.v — 把位级通用解释器编译成固定图程序的接口

   `binary_univ_program` 已经完成并证明正确。
   剩下的唯一对象是固定图程序 u，它必须实现两件事：

     implements : Program 返回 output 时，u 在同样的输入上输出 output ++ pad；
     reflects   : u 输出 encode_binary_output y ++ pad 时，
                  Program 返回同一个 encode_binary_output y。

   注意：本文件早期版本的 reflects 写成“对任意 output，若 u 输出
   output ++ pad，则 Program 返回 output”。这个定义在逻辑上不可满足：
   取 u 的任意停机输出 out，令 output = []、pad = out，则前提成立，
   但 binary_univ_program 的输出总是非空的 encode_binary_output，
   不可能等于 []。定理 binary_program_reflects_old_unsatisfiable 形式化
   了这一点。现在的 reflects 只对编码后的输出 encode_binary_output y
   去掉 pad，这与 binary_universal_statement 的目标一致，也是可满足的。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphRewrite GraphCompleteness
  FiniteAlphabet UniversalProgram BinaryUniversal OutputLength.
Import ListNotations.

Definition binary_program_implements (u : graph_program) : Prop :=
  forall input fuel output,
    binary_univ_program input fuel = Some output ->
    exists pad, graph_computes u input (output ++ pad).

(* ---------------------------------------------------------------------
   1. 早期 reflects 定义及其不可满足性
   --------------------------------------------------------------------- *)

Definition binary_program_reflects_old (u : graph_program) : Prop :=
  forall input output pad,
    graph_computes u input (output ++ pad) ->
    exists fuel, binary_univ_program input fuel = Some output.

Lemma map_eq_nil_inv : forall (A B : Type) (f : A -> B) (l : list A),
  map f l = [] -> l = [].
Proof.
  intros A B f l. destruct l; simpl; [reflexivity|discriminate].
Qed.

Lemma encode_nat_nonempty : forall n,
  encode_nat n <> [].
Proof.
  intros n H. unfold encode_nat in H.
  assert (Hlen : length (repeat true n ++ [false]) = S n).
  { rewrite length_app, repeat_length. simpl. lia. }
  rewrite H in Hlen. simpl in Hlen. discriminate.
Qed.

Lemma encode_binary_output_nonempty : forall y,
  encode_binary_output y <> [].
Proof.
  intros y H.
  unfold encode_binary_output, bits_to_nats in H.
  apply map_eq_nil_inv in H.
  apply app_eq_nil in H. destruct H as [H1 _].
  exact (encode_nat_nonempty (length y) H1).
Qed.

Lemma binary_univ_program_functional : forall input fuel1 fuel2 out1 out2,
  binary_univ_program input fuel1 = Some out1 ->
  binary_univ_program input fuel2 = Some out2 ->
  out1 = out2.
Proof.
  intros input fuel1 fuel2 out1 out2 H1 H2.
  unfold binary_univ_program in H1, H2.
  destruct (decode_binary_input input) as [[p x]|] eqn:E; [|discriminate H1].
  destruct (univ_program (encode_univ p x) fuel1) as [v1|] eqn:E1;
    [|discriminate H1].
  destruct (univ_program (encode_univ p x) fuel2) as [v2|] eqn:E2;
    [|discriminate H2].
  injection H1 as H1. injection H2 as H2.
  assert (Hv : v1 = v2).
  { destruct (Nat.le_ge_cases fuel1 fuel2) as [Hle|Hle].
    - rewrite (univ_program_stable (encode_univ p x) fuel1 v1 E1 fuel2 Hle)
        in E2.
      injection E2 as ->. reflexivity.
    - rewrite (univ_program_stable (encode_univ p x) fuel2 v2 E2 fuel1 Hle)
        in E1.
      injection E1 as ->. reflexivity. }
  subst v2. congruence.
Qed.

Theorem binary_program_reflects_old_unsatisfiable :
  ~ (exists u : graph_program,
       binary_program_implements u /\ binary_program_reflects_old u).
Proof.
  intros [u [Himpl Hrefl]].
  destruct (proj1 (binary_univ_program_correct p_short [] [0%nat])
              p_short_computes) as [fuel0 Hf0].
  destruct (Himpl (encode_binary_input p_short []) fuel0
              (encode_binary_output [0%nat]) Hf0) as [pad Hpad].
  assert (Hc : graph_computes u (encode_binary_input p_short [])
               ([] ++ (encode_binary_output [0%nat] ++ pad))).
  { rewrite app_nil_l. exact Hpad. }
  destruct (Hrefl (encode_binary_input p_short []) []
              (encode_binary_output [0%nat] ++ pad) Hc) as [fuel1 Hf1].
  pose proof (binary_univ_program_functional _
                fuel1 fuel0 [] (encode_binary_output [0%nat]) Hf1 Hf0)
    as Heq.
  exact (encode_binary_output_nonempty [0%nat] (eq_sym Heq)).
Qed.

(* ---------------------------------------------------------------------
   2. 修复后的 reflects 与主定理
   --------------------------------------------------------------------- *)

Definition binary_program_reflects (u : graph_program) : Prop :=
  forall input y pad,
    graph_computes u input (encode_binary_output y ++ pad) ->
    exists fuel, binary_univ_program input fuel = Some (encode_binary_output y).

Theorem binary_universal_of_implementation :
  forall u : graph_program,
    binary_program_implements u ->
    binary_program_reflects u ->
    binary_universal_statement u.
Proof.
  intros u Himpl Hrefl p x y. split.
  - intros Hc.
    destruct (proj1 (binary_univ_program_correct p x y) Hc) as [fuel Hf].
    destruct (Himpl (encode_binary_input p x) fuel
                (encode_binary_output y) Hf) as [pad Hp].
    exists pad. exact Hp.
  - intros [pad Hp].
    destruct (Hrefl (encode_binary_input p x) y pad Hp) as [fuel Hf].
    apply (proj2 (binary_univ_program_correct p x y)). exists fuel. exact Hf.
Qed.

Definition binary_compiler_obligation : Prop :=
  exists u : graph_program,
    binary_program_implements u /\ binary_program_reflects u.
