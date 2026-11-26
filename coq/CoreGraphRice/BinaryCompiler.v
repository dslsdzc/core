(* =====================================================================
   BinaryCompiler.v — 把位级通用解释器编译成固定图程序的接口

   `binary_univ_program` 已经完成并证明正确。
   剩下的唯一对象是固定图程序 u，它必须实现两件事：

     implements : Program 返回 output 时，u 在同样的输入上输出 output ++ pad；
     reflects   : u 输出 output ++ pad 时，Program 也返回同一个 output。

   本文件把 binary_universal_statement 精确归约到这两个义务。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphRewrite GraphCompleteness
  BinaryUniversal.
Import ListNotations.

Definition binary_program_implements (u : graph_program) : Prop :=
  forall input fuel output,
    binary_univ_program input fuel = Some output ->
    exists pad, graph_computes u input (output ++ pad).

Definition binary_program_reflects (u : graph_program) : Prop :=
  forall input output pad,
    graph_computes u input (output ++ pad) ->
    exists fuel, binary_univ_program input fuel = Some output.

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
    destruct (Hrefl (encode_binary_input p x)
                (encode_binary_output y) pad Hp) as [fuel Hf].
    apply (proj2 (binary_univ_program_correct p x y)). exists fuel. exact Hf.
Qed.

Definition binary_compiler_obligation : Prop :=
  exists u : graph_program,
    binary_program_implements u /\ binary_program_reflects u.
