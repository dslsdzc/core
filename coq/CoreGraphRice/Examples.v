(* =====================================================================
   Examples.v — 具体图灵机与有限执行检查

   这些例子只验证具体计算，不替代一般定理。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphFacts GraphRewrite Encoding
                                        Simulation GraphCompleteness Diverge.
Import ListNotations.
Local Open Scope nat_scope.

(* ---------------------------------------------------------------------
   1. 立即停机的机器：输出带有一个前导空白
   --------------------------------------------------------------------- *)

Definition tm_halt : tm :=
  {| tm_start := 0%nat;
     tm_finals := [0%nat];
     tm_code := [] |}.

Example tm_halt_step_none :
  tm_step tm_halt (tm_initial tm_halt [1; 2]) = None.
Proof. reflexivity. Qed.

Example tm_halt_computes :
  tm_computes tm_halt [1; 2] [0; 1; 2].
Proof.
  unfold tm_computes.
  exists (tm_initial tm_halt [1; 2]).
  split; [apply TMStepsRefl|].
  split; [reflexivity|reflexivity].
Qed.

Example graph_halt_computes :
  graph_computes (compile_tm tm_halt) [1; 2] [0; 1; 2].
Proof.
  apply graph_tm_semantics_equiv. apply tm_halt_computes.
Qed.

Example graph_halt_step_none :
  graph_step (compile_tm tm_halt)
    (encode_config (tm_initial tm_halt [1; 2])) = None.
Proof. reflexivity. Qed.

(* ---------------------------------------------------------------------
   2. 单步递增：1 -> 2，然后进入终态
   --------------------------------------------------------------------- *)

Definition tm_inc : tm :=
  {| tm_start := 0%nat;
     tm_finals := [2%nat];
     tm_code := [Instruction 0%nat 0%nat 1%nat 0%nat GoRight;
                 Instruction 1%nat 1%nat 2%nat 2%nat GoRight] |}.

Example tm_inc_computes :
  tm_computes tm_inc [1] [0; 2; 0].
Proof.
  unfold tm_computes.
  exists {| snap_state := 2%nat;
            snap_left  := [2%nat; 0%nat];
            snap_head  := 0%nat;
            snap_right := [];
            snap_base  := 5%Z |}.
  split.
  - eapply TMStepsStep with
      (t := {| snap_state := 1%nat;
               snap_left  := [0%nat];
               snap_head  := 1%nat;
               snap_right := [];
               snap_base  := 3%Z |}).
    + vm_compute. reflexivity.
    + eapply TMStepsStep.
      * vm_compute. reflexivity.
      * apply TMStepsRefl.
  - split; [vm_compute; reflexivity|reflexivity].
Qed.

Example graph_inc_computes :
  graph_computes (compile_tm tm_inc) [1] [0; 2; 0].
Proof.
  apply graph_tm_semantics_equiv. apply tm_inc_computes.
Qed.

(* 输入不同，输出不同：0 没有匹配规则，原地停机。 *)
Example tm_inc_zero_computes :
  tm_computes tm_inc [0] [0; 0].
Proof.
  unfold tm_computes.
  exists {| snap_state := 1%nat;
            snap_left  := [0%nat];
            snap_head  := 0%nat;
            snap_right := [];
            snap_base  := 3%Z |}.
  split.
  - eapply TMStepsStep.
    + vm_compute. reflexivity.
    + apply TMStepsRefl.
  - split; [vm_compute; reflexivity|reflexivity].
Qed.

(* ---------------------------------------------------------------------
   3. 无限循环的图灵机
   --------------------------------------------------------------------- *)

Definition tm_loop : tm :=
  {| tm_start := 0%nat;
     tm_finals := [];
     tm_code := [Instruction 0%nat 0%nat 0%nat 0%nat GoLeft] |}.

Example tm_loop_first_step :
  exists s, tm_step tm_loop (tm_initial tm_loop [1]) = Some s.
Proof. eexists. reflexivity. Qed.

Example graph_loop_first_step :
  exists g, graph_step (compile_tm tm_loop)
                 (encode_config (tm_initial tm_loop [1])) = Some g.
Proof. eexists. reflexivity. Qed.

(* ---------------------------------------------------------------------
   4. 发散图程序
   --------------------------------------------------------------------- *)

Example diverge_first_step :
  graph_step diverge (graph_initial diverge [1; 2]) <> None.
Proof. discriminate. Qed.

Example diverge_never_returns_example :
  ~ graph_computes diverge [1; 2] [].
Proof. apply diverge_never_returns. Qed.

(* ---------------------------------------------------------------------
   5. 解码/编码往返
   --------------------------------------------------------------------- *)

Example decode_encode_example :
  decode_config (encode_config (tm_initial tm_inc [1])) =
  Some (tm_initial tm_inc [1]).
Proof.
  apply decode_encode. apply tm_initial_valid.
Qed.

(* ---------------------------------------------------------------------
   6. 图重写与图灵机单步一致的具体检查
   --------------------------------------------------------------------- *)

Example graph_step_matches_tm :
  graph_step (compile_tm tm_inc)
    (encode_config (tm_initial tm_inc [1])) =
  Some (encode_config
    {| snap_state := 1%nat;
       snap_left  := [0%nat];
       snap_head  := 1%nat;
       snap_right := [];
       snap_base  := 3%Z |}).
Proof. vm_compute. reflexivity. Qed.
