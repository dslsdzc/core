(* =====================================================================
   UniversalInterpreter.v — 图级通用解释器的输入/输出接口

   本文件实现通用解释器所需的“程序 + 输入”有限编码与解码，
   并给出图级通用解释器的精确规格：

     universal_interpreter_statement u :=
       forall p x y,
         graph_computes u (encode_program p ++ x) y
         <->
         graph_computes p x y

   `decode_program_prefix` 与 `decode_program` 共用同一套规则表解码，
   但允许程序编码后面紧跟输入串。这样通用解释器可以直接在初始
   磁带上读取“程序区 + 输入区”。

   注意：本文件完成的是编码接口与解码正确性；固定 UTM 的解释循环
   是另一个待构造对象，不在此文件中冒充完成。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphRewrite ProgramEncoding
  GraphCompleteness TMCode.
Import ListNotations.

(* ---------------------------------------------------------------------
   1. 方向与规则表解码的正确性
   --------------------------------------------------------------------- *)

Lemma decode_direction_sound : forall n d,
  decode_direction n = Some d -> n = encode_direction d.
Proof.
  intros n d H.
  destruct n as [|[|n]]; simpl in H; try discriminate;
    inversion H; subst d; reflexivity.
Qed.

Lemma decode_graph_rules_sound : forall n l rules rest,
  decode_graph_rules n l = Some (rules, rest) ->
  l = flat_map encode_graph_rule rules ++ rest /\ length rules = n.
Proof.
  induction n as [| k IH]; intros l rules rest H.
  - simpl in H. inversion H. subst rules rest. simpl. split; reflexivity.
  - destruct l as [|a [|b [|c [|d [|dir rest0]]]]];
      simpl in H; try discriminate.
    destruct (decode_direction dir) as [dir'|] eqn:Ed;
      simpl in H; try discriminate.
    destruct (decode_graph_rules k rest0) as [[rs rest1]|] eqn:Ers;
      simpl in H; try discriminate.
    inversion H. subst rules rest.
    apply decode_direction_sound in Ed. subst dir.
    apply IH in Ers. destruct Ers as [Hl Hlen].
    subst rest0. split.
    + simpl. reflexivity.
    + simpl. f_equal. exact Hlen.
Qed.

(* ---------------------------------------------------------------------
   2. “程序 + 输入”编码
   --------------------------------------------------------------------- *)

Definition decode_program_prefix (l : Input)
    : option (graph_program * Input) :=
  match l with
  | start :: len :: rest =>
    match decode_graph_rules len rest with
    | Some (rules, rest') =>
      Some ({| graph_start := start; graph_rules := rules |}, rest')
    | None => None
    end
  | _ => None
  end.

Lemma decode_program_prefix_encode : forall p x,
  decode_program_prefix (encode_program p ++ x) = Some (p, x).
Proof.
  intros p x. unfold decode_program_prefix, encode_program. simpl.
  rewrite decode_graph_rules_encode.
  destruct p. reflexivity.
Qed.

Lemma decode_program_prefix_sound : forall l p x,
  decode_program_prefix l = Some (p, x) ->
  l = encode_program p ++ x.
Proof.
  intros l p x H. unfold decode_program_prefix in H.
  destruct l as [| start [| len rest]]; try discriminate.
  destruct (decode_graph_rules len rest) as [[rules rest']|] eqn:E;
    try discriminate.
  inversion H. subst p x.
  apply decode_graph_rules_sound in E. destruct E as [Hl Hlen].
  unfold encode_program. simpl.
  rewrite Hlen. rewrite Hl. simpl. reflexivity.
Qed.

(* ---------------------------------------------------------------------
   3. 通用解释器规格
   --------------------------------------------------------------------- *)

Definition universal_interpreter_statement (u : graph_program) : Prop :=
  forall (p : graph_program) (x : Input) (y : Output),
    graph_computes u (encode_program p ++ x) y <->
    graph_computes p x y.

(* 固定通用图程序的规格：存在一个图程序满足上述陈述。 *)
Definition universal_interpreter_exists : Prop :=
  exists u : graph_program, universal_interpreter_statement u.

(* ---------------------------------------------------------------------
   4. 由通用性规格直接得到的停机/输出归约
   --------------------------------------------------------------------- *)

Definition graph_computes_some (p : graph_program) (x : Input) : Prop :=
  exists y, graph_computes p x y.

Theorem universal_interpreter_computes_some :
  forall u, universal_interpreter_statement u ->
  forall p x,
    graph_computes_some u (encode_program p ++ x) <->
    graph_computes_some p x.
Proof.
  intros u Hu p x. unfold graph_computes_some. split.
  - intros [y Hy]. exists y. apply (proj1 (Hu p x y)). exact Hy.
  - intros [y Hy]. exists y. apply (proj2 (Hu p x y)). exact Hy.
Qed.

(* 若通用解释器存在，则任意图程序的停机问题都归约到它的停机问题。 *)
Theorem universal_interpreter_reduces_halting :
  forall u, universal_interpreter_statement u ->
  forall p x,
    graph_computes_some p x <->
    graph_computes_some u (encode_program p ++ x).
Proof.
  intros u Hu p x. symmetry. apply universal_interpreter_computes_some. exact Hu.
Qed.
