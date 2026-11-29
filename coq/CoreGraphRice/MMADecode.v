(* =====================================================================
   MMADecode.v — MMA 计数器带向量的字面解码

   把 5 带 TM 的末带向量解码回 MMA 计数器向量。只处理
   MMA_HALTING_n_to_HaltTM_n 的 encodes_counter 关系覆盖的规范形状。
   ===================================================================== *)

From Stdlib Require Import List PeanoNat Lia Bool Vectors.Vector Vectors.Fin.
From Coq Require Import Program.Equality.
Import ListNotations.
From Undecidability.TM Require Import TM TM_facts.
From Undecidability.TM.Reductions Require Import MMA_HALTING_n_to_HaltTM_n.
From Undecidability.Shared.Libs.PSL.Vectors Require Import Vectors.
Import VectorNotations2.
Local Open Scope vector.
Local Open Scope nat_scope.
Module MMA_TM := MMA_HALTING_n_to_HaltTM_n.Argument.

Definition decode_counter (t : tape MMA_TM.Σ) : nat :=
  match t with
  | midtape ls _ _ => length ls
  | rightof _ rs => S (length rs)
  | _ => 0
  end.

Lemma decode_counter_spec : forall c t,
  MMA_TM.encodes_counter c t ->
  decode_counter t = c.
Proof.
  intros c t H. inversion H; subst; simpl.
  - reflexivity.
  - rewrite app_length, repeat_length. simpl. lia.
  - reflexivity.
  - rewrite app_length, repeat_length. simpl. lia.
Qed.

Definition decode_counters {n : nat}
    (ts : Vector.t (tape MMA_TM.Σ) n) : Vector.t nat n :=
  Vector.map decode_counter ts.

Lemma decode_counters_spec : forall {n : nat}
    (cs : Vector.t nat n) (ts : Vector.t (tape MMA_TM.Σ) n),
  Vector.Forall2 MMA_TM.encodes_counter cs ts ->
  decode_counters ts = cs.
Proof.
  intros n cs ts H.
  induction H using Vector.Forall2_ind.
  - reflexivity.
  - simpl. rewrite (@decode_counter_spec x1 x2 H). rewrite IHForall2. reflexivity.
Qed.
