(* =====================================================================
   BinaryCompiler.v — 把位级通用解释器编译成固定图程序的接口

   `binary_univ_program` 已经完成并证明正确。
   `binary_universal_statement` 要求固定图程序 u 满足：

     implements : Program 返回 output 时，u 在同样的输入上输出 output ++ pad；
     reflects   : u 输出 output ++ pad 时，Program 返回 output。

   本文件保留原始定义，并证明这个联合义务不可满足。原因是 reflects 的
   output 是任意列表：取 u 的任意停机输出 out，令 output = []、pad = out，
   前提成立，但 binary_univ_program 的成功输出总是非空的
   encode_binary_output，不可能等于 []。因此不存在满足两个义务的 u。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphRewrite GraphCompleteness
  FiniteAlphabet UniversalProgram BinaryUniversal OutputLength.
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

(* ---------------------------------------------------------------------
   1. binary_univ_program 的成功输出非空
   --------------------------------------------------------------------- *)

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

(* ---------------------------------------------------------------------
   2. binary_univ_program 对同一输入至多一个成功输出
   --------------------------------------------------------------------- *)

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

(* ---------------------------------------------------------------------
   3. 原始联合义务不可满足
   --------------------------------------------------------------------- *)

Theorem binary_compiler_obligation_unsatisfiable :
  ~ binary_compiler_obligation.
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

(* The semantic observation is the decoded frame, not an arbitrary prefix of
   the allocated tape. Reflection is over all halts on encoded queries:
   even a halt with a malformed output must not be silently discarded. *)
Definition binary_decoded_universal (u : graph_program) : Prop :=
  (forall p x y, graph_computes p x y ->
    exists raw, graph_computes u (encode_binary_input p x) raw /\
                decode_binary_output raw = Some y) /\
  (forall p x raw, graph_computes u (encode_binary_input p x) raw ->
    exists y, decode_binary_output raw = Some y /\ graph_computes p x y).

Theorem binary_decoded_universal_correct : forall u,
  binary_decoded_universal u ->
  forall p x y, graph_computes p x y <->
    exists raw, graph_computes u (encode_binary_input p x) raw /\
                decode_binary_output raw = Some y.
Proof.
  intros u [Complete Reflect] p x y. split; [apply Complete|].
  intros [raw [Run Decode]].
  destruct (Reflect p x raw Run) as [observed [E Sem]].
  rewrite Decode in E. now injection E as <-.
Qed.

Definition binary_decoded_reflects (u : graph_program) : Prop :=
  forall p x raw, graph_computes u (encode_binary_input p x) raw ->
  exists y fuel, decode_binary_output raw = Some y /\
    binary_univ_program (encode_binary_input p x) fuel =
      Some (encode_binary_output y).

Theorem binary_decoded_universal_of_implementation : forall u,
  binary_program_implements u ->
  binary_decoded_reflects u ->
  binary_decoded_universal u.
Proof.
  intros u Implements Reflects. split.
  - intros p x y Computes.
    destruct (proj1 (binary_univ_program_correct p x y) Computes) as [fuel Run].
    destruct (Implements _ _ _ Run) as [pad Graph].
    exists (encode_binary_output y ++ pad).
    split; [exact Graph|apply decode_binary_output_encode].
  - intros p x raw Run.
    destruct (Reflects p x raw Run) as [y [fuel [Decode Reflected]]].
    exists y. split; [exact Decode|].
    apply (proj2 (binary_univ_program_correct p x y)).
    now exists fuel.
Qed.
