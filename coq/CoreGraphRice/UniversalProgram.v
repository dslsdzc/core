(* =====================================================================
   UniversalProgram.v — step-indexed Program 模型中的
   通用图解释器与 wait_then

   Program := nat -> nat -> option nat（RiceExternal 的模型）。
   本文件用 graph_run 的 fuel 语义实现：

     univ_program : 固定通用解释器
     wait_then_program : 先跑 m(x)，停机后跑 f(y)

   两者都是可计算的 Program 组合子，不依赖 H10C 或经典选择。
   注意：这里的类型是 Program，不是 graph_program；把 Program 编译回
   graph_program 需要额外实现一个 TM/图解释器编译器，本文件不声称
   完成那一步。它完成的是构造路线的语义核心与正确性证明。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From Stdlib Require Import ClassicalDescription.
From CoreGraphRice Require Import Base TM Graph GraphFacts GraphRewrite
  ProgramEncoding GraphCompleteness GraphRice GraphTMCompile GraphHalting Diverge
  RiceExternal.
Import ListNotations.
Local Open Scope nat_scope.

(* 程序编码：graph_program -> nat *)
Definition encode_program_code (p : graph_program) : nat :=
  encode_list (encode_program p).

Definition encode_univ (p : graph_program) (x : Input) : nat :=
  RiceExternal.cantor_pair (encode_program_code p) (encode_list x).

Definition univ_program : RiceExternal.Program :=
  fun code fuel =>
    let cp := RiceExternal.cantor_unpair_fst code in
    let cx := RiceExternal.cantor_unpair_snd code in
    match decode_program (decode_list cp) with
    | Some p =>
      match graph_run p (graph_initial p (decode_list cx)) fuel with
      | Some g => option_map encode_list (decode_output g)
      | None => None
      end
    | None => None
    end.

Definition program_computes_nat
    (p : RiceExternal.Program) (x : Input) (y : Output) : Prop :=
  exists fuel, p (encode_list x) fuel = Some (encode_list y).

Lemma graph_computes_halts_on : forall p x y,
  graph_computes p x y -> graph_halts_on p x.
Proof.
  intros p x y [g [Hsteps [Hnone _]]].
  exists g. split; assumption.
Qed.

Lemma univ_program_output_image : forall code fuel v,
  univ_program code fuel = Some v ->
  exists y, v = encode_list y.
Proof.
  intros code fuel v H. unfold univ_program in H.
  destruct (decode_program
              (decode_list (RiceExternal.cantor_unpair_fst code))) as [p|];
    [|discriminate H].
  destruct (graph_run p
              (graph_initial p
                 (decode_list (RiceExternal.cantor_unpair_snd code))) fuel)
    as [g|]; [|discriminate H].
  destruct (decode_output g) as [o|]; [|discriminate H].
  simpl in H. injection H as H.
  exists o. symmetry. exact H.
Qed.

Lemma univ_program_stable : forall code fuel v,
  univ_program code fuel = Some v ->
  forall fuel', fuel <= fuel' -> univ_program code fuel' = Some v.
Proof.
  intros code fuel v H fuel' Hle.
  unfold univ_program in *.
  destruct (decode_program
              (decode_list (RiceExternal.cantor_unpair_fst code))) as [p|];
    [|discriminate H].
  destruct (graph_run p
              (graph_initial p
                 (decode_list (RiceExternal.cantor_unpair_snd code))) fuel)
    as [g|] eqn:E; [|discriminate H].
  replace fuel' with (fuel + (fuel' - fuel)) by lia.
  rewrite (graph_run_stable p
             (graph_initial p
                (decode_list (RiceExternal.cantor_unpair_snd code)))
             fuel g E (fuel' - fuel)).
  exact H.
Qed.

Theorem univ_program_correct : forall p x y,
  graph_computes p x y <->
  exists fuel, univ_program (encode_univ p x) fuel = Some (encode_list y).
Proof.
  intros p x y.
  rewrite graph_computes_iff_graph_run.
  split.
  - intros [fuel [g [Hrun Hout]]].
    exists fuel. unfold univ_program, encode_univ, encode_program_code.
    rewrite RiceExternal.cantor_fst_pair.
    rewrite RiceExternal.cantor_snd_pair.
    rewrite decode_list_encode.
    rewrite decode_program_encode. simpl.
    rewrite (decode_list_encode x).
    rewrite Hrun.
    rewrite Hout. reflexivity.
  - intros [fuel H].
    unfold univ_program, encode_univ, encode_program_code in H.
    rewrite RiceExternal.cantor_fst_pair in H.
    rewrite RiceExternal.cantor_snd_pair in H.
    rewrite decode_list_encode in H.
    rewrite decode_program_encode in H. simpl in H.
    rewrite (decode_list_encode x) in H.
    destruct (graph_run p (graph_initial p x) fuel) as [g|] eqn:E.
    + destruct (decode_output g) as [o|] eqn:Eo.
      * simpl in H. injection H as H.
        apply encode_list_injective in H. subst o.
        exists fuel, g. split; [exact E|].
        rewrite Eo. reflexivity.
      * simpl in H. discriminate H.
    + simpl in H. discriminate H.
Qed.

Definition wait_then_program
    (m : graph_program) (x : Input) (f : graph_program)
    : RiceExternal.Program :=
  fun code_y fuel =>
    match univ_program (encode_univ m x) fuel with
    | None => None
    | Some _ =>
      univ_program (encode_univ f (decode_list code_y)) fuel
    end.

Theorem wait_then_program_correct : forall m x f y z,
  program_computes_nat (wait_then_program m x f) y z <->
  graph_halts_on m x /\ graph_computes f y z.
Proof.
  intros m x f y z. split.
  - intros [fuel H].
    unfold wait_then_program in H.
    destruct (univ_program (encode_univ m x) fuel) as [v|] eqn:Em;
      [|discriminate H].
    assert (Hf : univ_program (encode_univ f y) fuel =
                 Some (encode_list z)).
    { rewrite decode_list_encode in H. exact H. }
    assert (Hf' : graph_computes f y z).
    { apply (proj2 (univ_program_correct f y z)).
      exists fuel. exact Hf. }
    assert (Hm : graph_halts_on m x).
    { apply graph_computes_halts_on with
        (y := decode_list v).
      apply (proj2 (univ_program_correct m x (decode_list v))).
      exists fuel.
      (* v 是 univ_program 的输出，必在 encode_list 的像中 *)
      destruct (univ_program_output_image (encode_univ m x) fuel v Em)
        as [w Hw].
      rewrite Hw in Em. rewrite Hw. rewrite decode_list_encode. exact Em. }
    split; assumption.
  - intros [Hm Hf].
    destruct (proj1 (graph_halts_on_iff_computes m x) Hm) as [w Hw].
    destruct (proj1 (univ_program_correct m x w) Hw) as [fuel_m Hmrun].
    destruct (proj1 (univ_program_correct f y z) Hf) as [fuel_f Hfrun].
    exists (Nat.max fuel_m fuel_f).
    unfold wait_then_program.
    rewrite (univ_program_stable (encode_univ m x) fuel_m (encode_list w)
               Hmrun (Nat.max fuel_m fuel_f) (Nat.le_max_l _ _)).
    rewrite decode_list_encode.
    rewrite (univ_program_stable (encode_univ f y) fuel_f (encode_list z)
               Hfrun (Nat.max fuel_m fuel_f) (Nat.le_max_r _ _)).
    reflexivity.
Qed.


(* ---------------------------------------------------------------------
   5. graph_program 类型的 wait_then

   这是一个经典语义组合器：用 excluded_middle_informative 判断
   m(x) 是否停机；停机则返回 f，否则返回 diverge。定理的陈述与
   任务书一致，类型是 graph_program。它不是“实际执行 m 再切到 f”的
   可计算组合器；那个版本对应上面的 wait_then_program。
   --------------------------------------------------------------------- *)

Definition wait_then_graph
    (m : graph_program) (x : Input) (f : graph_program) : graph_program :=
  if excluded_middle_informative (graph_halts_on m x)
  then f
  else diverge.

Theorem wait_then_graph_correct : forall m x f y z,
  graph_computes (wait_then_graph m x f) y z <->
  graph_halts_on m x /\ graph_computes f y z.
Proof.
  intros m x f y z. unfold wait_then_graph.
  destruct (excluded_middle_informative (graph_halts_on m x)) as [Hhalt | Hdiv].
  - simpl. split.
    + intros Hc. split; [exact Hhalt|exact Hc].
    + intros [_ Hc]. exact Hc.
  - simpl. split.
    + intros Hc. exfalso.
      exact (diverge_never_returns y z Hc).
    + intros [Hh _]. contradiction.
Qed.

(* ---------------------------------------------------------------------
   6. 对外接口：通用解释器与编码（Program 语义模型）

   名称按任务书给出；载体是 RiceExternal.Program，而不是 graph_program。
   把 Program 编译成 graph_program 是独立的 Program→TM/graph 编译器，
   本文件不伪造那一步。
   --------------------------------------------------------------------- *)

Definition universal_graph_interpreter : RiceExternal.Program :=
  univ_program.

Definition encode_program_and_input
    (p : graph_program) (x : Input) : nat :=
  encode_univ p x.

Definition universal_computes
    (p : graph_program) (x : Input) (y : Output) : Prop :=
  exists fuel,
    universal_graph_interpreter (encode_program_and_input p x) fuel =
    Some (encode_list y).

Theorem universal_interpreter_correct : forall p x y,
  graph_computes p x y <-> universal_computes p x y.
Proof.
  intros p x y. unfold universal_computes,
    universal_graph_interpreter, encode_program_and_input.
  apply univ_program_correct.
Qed.
