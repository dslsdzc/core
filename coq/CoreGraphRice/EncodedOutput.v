(* =====================================================================
   EncodedOutput.v — 编码输出层的 Program 版本与图级目标

   `univ_program` 是固定 Program 通用解释器，输出 nat 编码 `encode_list y`。
   这已经给出 Program 层的编码输出定理。

   图级编码输出需要固定图程序 u，并允许输入编码作为 padding：
     graph_computes p x y
     <-> exists pad,
           graph_computes u (encode_program p ++ x) (y ++ pad)

   本文件只固定这个目标；图级 u 仍是待构造的通用图解释器。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphRewrite ProgramEncoding
  GraphCompleteness GraphRice UniversalProgram.
Import ListNotations.

Definition encode_output (y : Output) : nat := encode_list y.

Definition decode_output_nat (n : nat) : Output := decode_list n.

Lemma decode_encode_output : forall y,
  decode_output_nat (encode_output y) = y.
Proof. intros. apply decode_list_encode. Qed.

Theorem univ_program_encoded_output : forall p x y,
  graph_computes p x y <->
  exists fuel,
    univ_program (encode_univ p x) fuel = Some (encode_output y).
Proof.
  intros p x y. apply univ_program_correct.
Qed.

Definition graph_encoded_universal_statement (u : graph_program) : Prop :=
  forall p x y,
    graph_computes p x y <->
    exists pad,
      graph_computes u (encode_program p ++ x) (y ++ pad).

Definition graph_encoded_universal_exists : Prop :=
  exists u : graph_program, graph_encoded_universal_statement u.
