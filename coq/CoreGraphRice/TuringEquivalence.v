(* =====================================================================
   TuringEquivalence.v — 结论的准确表述

   本工程证明的不是“任意图重写系统都图灵完备”。准确结论是：

     一种有限标号路径图上的局部图重写系统，具有与确定性图灵机
     等价的计算表达能力（每个图灵机计算都能由某个有限图程序表达）。

   第二个合取项是表达完备性；第一个合取项是逐机器的编码保持。
   这里没有声称每个图程序都能反向编译成图灵机。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphFacts GraphRewrite Encoding
                                        Simulation GraphCompleteness.
Import ListNotations.
Open Scope Z_scope.

Theorem path_graph_rewrite_turing_equivalent :
  (forall m : tm,
     exists p : graph_program,
       forall x y, graph_computes p x y <-> tm_computes m x y) /\
  (forall f : Input -> option Output,
     partial_computable f ->
     exists p : graph_program,
       forall x y, graph_computes p x y <-> f x = Some y).
Proof.
  split.
  - intro m. exists (compile_tm m). intros x y.
    apply graph_tm_semantics_equiv.
  - apply graph_computational_completeness.
Qed.
