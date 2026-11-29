(* =====================================================================
   Base.v — 基础类型与公共关系

   CoreGraphRice: Core 图计算表达完备性与 Rice 不可判定性。

   本文件只放不依赖具体模型的基础定义：
   - 方向、节点标号、边标号、节点、边
   - 输入/输出
   - 少量列表与 Z 的辅助引理
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
Import ListNotations.
Open Scope Z_scope.

(* ---------------------------------------------------------------------
   方向
   --------------------------------------------------------------------- *)

Inductive direction :=
| GoLeft
| GoRight.

Scheme Equality for direction.

(* ---------------------------------------------------------------------
   图节点与边的标号

   注意：这里只有控制节点与磁带单元节点。控制节点携带图灵机状态，
   磁带单元携带符号。边只有 NextEdge（磁带相邻）与 HeadAtEdge
   （控制节点到当前读写单元）。后续 Core HDFG 精化会另建映射，
   不会把 Data Edge / State Edge / Error Edge 混入这两个标号。
   --------------------------------------------------------------------- *)

Inductive node_label :=
| ControlNode (state : nat)
| CellNode (symbol : nat).

Scheme Equality for node_label.

Inductive edge_label :=
| NextEdge
| HeadAtEdge.

Scheme Equality for edge_label.

Record node := Node {
  node_id : Z;
  node_label_of : node_label
}.

Scheme Equality for node.

Record edge := Edge {
  edge_src : Z;
  edge_label_of : edge_label;
  edge_dst : Z
}.

Scheme Equality for edge.

(* ---------------------------------------------------------------------
   输入与输出

   输入是有限符号串；输出也是有限符号串。符号统一用 nat 编码，
   空白固定为 0。这里不引入字符编码或机器字长，语义层只关心符号序列。
   --------------------------------------------------------------------- *)

Definition Input := list nat.
Definition Output := list nat.

(* ---------------------------------------------------------------------
   基础辅助函数
   --------------------------------------------------------------------- *)

Definition is_blank (a : nat) : bool := Nat.eqb a 0.

Fixpoint all_blanks (l : list nat) : bool :=
  match l with
  | [] => true
  | a :: rest => andb (is_blank a) (all_blanks rest)
  end.

Lemma all_blanks_true : forall l,
  all_blanks l = true -> forall a, In a l -> a = 0%nat.
Proof.
  induction l as [| x xs IH]; intros H a Hin.
  - inversion Hin.
  - simpl in H. apply andb_true_iff in H. destruct H as [Hx Hxs].
    simpl in Hin. destruct Hin as [-> | Hin].
    + apply Nat.eqb_eq. exact Hx.
    + apply IH; assumption.
Qed.

Lemma all_blanks_false : forall l,
  all_blanks l = false -> exists a, In a l /\ a <> 0%nat.
Proof.
  induction l as [| x xs IH]; intros H.
  - simpl in H. discriminate.
  - simpl in H. apply andb_false_iff in H. destruct H as [Hx | Hxs].
    + exists x. split; [left; reflexivity|].
      intro E. apply Nat.eqb_neq in Hx. exact (Hx E).
    + apply IH in Hxs. destruct Hxs as [a [Hin Ha]].
      exists a. split; [right; assumption|assumption].
Qed.

(* 去掉序列末尾的空白。用于把有限磁带窗口整理成有限输出。 *)
Fixpoint drop_leading_blanks (l : list nat) : list nat :=
  match l with
  | [] => []
  | a :: rest =>
    match is_blank a with
    | true => drop_leading_blanks rest
    | false => l
    end
  end.

Definition trim_trailing_blanks (l : list nat) : list nat :=
  rev (drop_leading_blanks (rev l)).

Lemma trim_trailing_blanks_nil : trim_trailing_blanks [] = [].
Proof. reflexivity. Qed.

(* ---------------------------------------------------------------------
   Z 的小引理
   --------------------------------------------------------------------- *)

Lemma Z_odd_step_left : forall z,
  Z.odd z = true -> Z.odd (z - 2) = true.
Proof.
  intros z H. rewrite Z.odd_sub.
  rewrite H. reflexivity.
Qed.

Lemma Z_odd_step_right : forall z,
  Z.odd z = true -> Z.odd (z + 2) = true.
Proof.
  intros z H. rewrite Z.odd_add.
  rewrite H. reflexivity.
Qed.

Lemma Z_odd_one : Z.odd 1 = true.
Proof. reflexivity. Qed.

(* 两个奇数相差 2 时不可能相等。 *)
Lemma Z_odd_distinct : forall z,
  Z.odd z = true -> z <> z + 2.
Proof. intros z H E. lia. Qed.

Lemma Z_odd_distinct_left : forall z,
  Z.odd z = true -> z <> z - 2.
Proof. intros z H E. lia. Qed.
