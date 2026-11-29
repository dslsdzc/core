(* =====================================================================
   GraphCompleteness.v — 图计算的表达完备性

   图程序的输入语义：从规范初始图开始，控制状态取 graph_start p，
   当前单元为 0 号符号，磁带右侧是输入串，编号从 1 开始。

   这里用关系语义 graph_computes p x y，而不是 Coq 函数
   Input -> option Output。原因：部分计算不终止，要把“发散”表示成
   函数需要 Classical.choice；关系语义是标准做法，也避免额外公理。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphFacts GraphRewrite Encoding Simulation.
Import ListNotations.
Open Scope Z_scope.

Definition graph_initial (p : graph_program) (x : Input) : graph :=
  encode_config
    {| snap_state := graph_start p;
       snap_left  := [];
       snap_head  := 0%nat;
       snap_right := x;
       snap_base  := 1 |}.

Definition graph_halts_on (p : graph_program) (x : Input) : Prop :=
  graph_halts p (graph_initial p x).

Definition decode_output (g : graph) : option Output :=
  option_map tape_output (decode_config g).

Definition graph_computes (p : graph_program) (x : Input) (y : Output) : Prop :=
  exists g,
    graph_steps p (graph_initial p x) g /\
    graph_step p g = None /\
    decode_output g = Some y.

Definition graph_semantics (p : graph_program) (x : Input) (y : Output) : Prop :=
  graph_computes p x y.

Lemma graph_initial_compile : forall m x,
  graph_initial (compile_tm m) x = encode_config (tm_initial m x).
Proof. intros. reflexivity. Qed.

Lemma decode_output_encode : forall s,
  valid_tm_config s ->
  decode_output (encode_config s) = Some (tape_output s).
Proof.
  intros s H. unfold decode_output. rewrite decode_encode; [reflexivity|exact H].
Qed.

(* ---------------------------------------------------------------------
   图计算与图灵机计算在输入/输出语义上等价
   --------------------------------------------------------------------- *)

Theorem graph_tm_semantics_equiv : forall m x y,
  graph_computes (compile_tm m) x y <-> tm_computes m x y.
Proof.
  intros m x y. split.
  - intros [g [Hsteps [Hnone Hout]]].
    rewrite graph_initial_compile in Hsteps.
    pose proof (graph_steps_reflect_tm m (tm_initial m x) g
                  (tm_initial_valid m x) Hsteps) as Href.
    destruct Href as [t [Heq HtmSteps]]. subst g.
    assert (Hvalid_t : valid_tm_config t).
    { eapply tm_steps_preserves_base_odd; [apply tm_initial_valid|exact HtmSteps]. }
    exists t. split; [exact HtmSteps|].
    split.
    + apply (graph_step_encode_none_reflect m t Hvalid_t). exact Hnone.
    + rewrite decode_output_encode in Hout; [|exact Hvalid_t].
      inversion Hout. reflexivity.
  - intros [s [Hsteps [Hnone Hout]]].
    exists (encode_config s). split.
    + rewrite graph_initial_compile.
      apply tm_steps_simulate_graph; [apply tm_initial_valid|exact Hsteps].
    + split.
      * apply graph_step_encode_none.
        -- eapply tm_steps_preserves_base_odd; [apply tm_initial_valid|exact Hsteps].
        -- exact Hnone.
      * rewrite decode_output_encode.
        -- rewrite Hout. reflexivity.
        -- eapply tm_steps_preserves_base_odd; [apply tm_initial_valid|exact Hsteps].
Qed.

(* ---------------------------------------------------------------------
   表达完备性
   --------------------------------------------------------------------- *)

Definition partial_computable (f : Input -> option Output) : Prop :=
  exists m, forall x y, tm_computes m x y <-> f x = Some y.

Theorem graph_computational_completeness : forall f,
  partial_computable f ->
  exists p,
    forall x y, graph_computes p x y <-> f x = Some y.
Proof.
  intros f [m Hm].
  exists (compile_tm m).
  intros x y. rewrite graph_tm_semantics_equiv. apply Hm.
Qed.
