(* =====================================================================
   GraphRice.v — 图程序上的 Rice 定理

   本文件复用 RiceExternal.v（Brossard 的 Rice 形式化），把图程序
   的 step-indexed 语义嵌入其 Program 空间：

     Program := nat -> nat -> option nat

   图的输入/输出都是 list nat，使用 Cantor 配对做有限编码。这样
   graph_computes 的“存在有限步停机”语义就变成 Program 的
   “存在 fuel 返回 Some”语义。

   本文件只保留可复用的 step-indexed 语义及其与图语义的对应。
   旧的 Rice 结论将任意 Rocq 函数视为判定器，不能用于显式机器路线。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat Classical_Prop.
From CoreGraphRice Require Import Base TM Graph GraphFacts GraphRewrite
  Encoding Simulation GraphCompleteness RiceExternal.
Import ListNotations.
Local Open Scope nat_scope.

(* ---------------------------------------------------------------------
   1. 有限输入/输出的 nat 编码

   用 Cantor 配对做列表编码：
     []       -> 0
     x :: xs  -> S (pair x (encode xs))
   解码是左逆。这里的 nat 编码只用于嵌入 Program 空间，不改变
   graph_computes 的语义。
   --------------------------------------------------------------------- *)

Fixpoint encode_list (l : list nat) : nat :=
  match l with
  | [] => 0%nat
  | x :: xs => S (RiceExternal.cantor_pair x (encode_list xs))
  end.

Fixpoint decode_list (n : nat) : list nat :=
  match n with
  | 0%nat => []
  | S k =>
    RiceExternal.cantor_unpair_fst k ::
    decode_list (RiceExternal.cantor_unpair_snd k)
  end.

Lemma decode_list_encode : forall l : list nat,
  decode_list (encode_list l) = l.
Proof.
  induction l as [| x xs IH]; simpl.
  - reflexivity.
  - rewrite RiceExternal.cantor_fst_pair.
    rewrite RiceExternal.cantor_snd_pair.
    rewrite IH. reflexivity.
Qed.

Lemma encode_list_injective : forall l1 l2 : list nat,
  encode_list l1 = encode_list l2 -> l1 = l2.
Proof.
  intros l1 l2 H.
  rewrite <- (decode_list_encode l1).
  rewrite <- (decode_list_encode l2).
  rewrite H. reflexivity.
Qed.

(* ---------------------------------------------------------------------
   2. 图程序的 step-indexed 语义
   --------------------------------------------------------------------- *)

Fixpoint graph_run (p : graph_program) (g : graph) (fuel : nat) : option graph :=
  match fuel with
  | 0%nat =>
    match graph_step p g with
    | Some _ => None
    | None => Some g
    end
  | S k =>
    match graph_step p g with
    | Some g' => graph_run p g' k
    | None => Some g
    end
  end.

Lemma graph_run_stopped : forall p g,
  graph_step p g = None ->
  forall fuel, graph_run p g fuel = Some g.
Proof.
  intros p g Hstep [| k]; simpl; rewrite Hstep; reflexivity.
Qed.

Lemma graph_run_sound : forall p g fuel g',
  graph_run p g fuel = Some g' ->
  graph_steps p g g' /\ graph_step p g' = None.
Proof.
  intros p g fuel. revert g. induction fuel as [| k IH]; intros g g' H.
  - simpl in H.
    destruct (graph_step p g) as [g1|] eqn:E; [discriminate H|].
    injection H as H. subst g'. split; [constructor|exact E].
  - simpl in H.
    destruct (graph_step p g) as [g1|] eqn:E.
    + pose proof (IH g1 g' H) as Hres. destruct Hres as [Hsteps Hnone].
      split; [econstructor; eauto|exact Hnone].
    + injection H as H. subst g'. split; [constructor|exact E].
Qed.

Lemma graph_run_complete : forall p g g',
  graph_steps p g g' ->
  graph_step p g' = None ->
  exists fuel, graph_run p g fuel = Some g'.
Proof.
  intros p g g' Hsteps. induction Hsteps as [g | g g1 g' Hstep Hsteps IH];
    intros Hnone.
  - exists 0%nat. simpl. rewrite Hnone. reflexivity.
  - destruct (IH Hnone) as [k Hk].
    exists (S k). simpl. rewrite Hstep. exact Hk.
Qed.

Lemma graph_run_stable : forall p g fuel g',
  graph_run p g fuel = Some g' ->
  forall k, graph_run p g (fuel + k) = Some g'.
Proof.
  intros p g fuel. revert g. induction fuel as [| f IH]; intros g g' H k.
  - simpl in H.
    destruct (graph_step p g) as [g1|] eqn:E; [discriminate H|].
    injection H as H. subst g'.
    rewrite Nat.add_0_l. apply graph_run_stopped; exact E.
  - simpl in H.
    destruct (graph_step p g) as [g1|] eqn:E.
    + pose proof (IH g1 g' H k) as Hrec.
      rewrite Nat.add_succ_l. simpl. rewrite E. exact Hrec.
    + injection H as H. subst g'.
      rewrite Nat.add_succ_l. simpl. rewrite E. reflexivity.
Qed.

Definition run_graph (p : graph_program) (x : nat) (fuel : nat) : option nat :=
  match graph_run p (graph_initial p (decode_list x)) fuel with
  | Some g => option_map encode_list (decode_output g)
  | None => None
  end.

Definition run_program (p : graph_program) : RiceExternal.Program :=
  fun x fuel => run_graph p x fuel.

Lemma run_graph_stable : forall p x fuel v,
  run_graph p x fuel = Some v ->
  forall k, fuel <= k -> run_graph p x k = Some v.
Proof.
  intros p x fuel v H k Hle.
  unfold run_graph in *.
  destruct (graph_run p (graph_initial p (decode_list x)) fuel) as [g|] eqn:E;
    [|discriminate H].
  replace k with (fuel + (k - fuel)) by lia.
  rewrite (graph_run_stable p (graph_initial p (decode_list x)) fuel g E
             (k - fuel)).
  exact H.
Qed.

Lemma run_program_stable : forall p x fuel v,
  run_program p x fuel = Some v ->
  forall k, fuel <= k -> run_program p x k = Some v.
Proof.
  intros p x fuel v H k Hle. unfold run_program in *.
  eapply run_graph_stable; eauto.
Qed.

Lemma run_graph_input_irrel : forall p x,
  run_graph p x = run_graph p (encode_list (decode_list x)).
Proof.
  intros p x. unfold run_graph. rewrite decode_list_encode. reflexivity.
Qed.

Lemma run_graph_output_image : forall p x fuel v,
  run_graph p x fuel = Some v ->
  encode_list (decode_list v) = v.
Proof.
  intros p x fuel v H. unfold run_graph in H.
  destruct (graph_run p (graph_initial p (decode_list x)) fuel) as [g|] eqn:E;
    [|discriminate H].
  destruct (decode_output g) as [o|] eqn:Eo; [|discriminate H].
  simpl in H. injection H as Heq. subst v.
  rewrite decode_list_encode. reflexivity.
Qed.

(* ---------------------------------------------------------------------
   3. graph_computes 与 fuel 语义一致
   --------------------------------------------------------------------- *)

Lemma graph_computes_iff_run : forall (p : graph_program) (x : Input) (y : Output),
  graph_computes p x y <->
  exists fuel, run_graph p (encode_list x) fuel = Some (encode_list y).
Proof.
  intros p x y. split.
  - intros [g [Hsteps [Hnone Hout]]].
    pose proof (graph_run_complete p (graph_initial p x) g Hsteps Hnone)
      as [fuel Hfuel].
    exists fuel. unfold run_graph.
    rewrite decode_list_encode.
    rewrite Hfuel.
    rewrite Hout. reflexivity.
  - intros [fuel H].
    unfold run_graph in H.
    rewrite decode_list_encode in H.
    destruct (graph_run p (graph_initial p x) fuel) as [g|] eqn:E;
      [|discriminate H].
    pose proof (graph_run_sound p (graph_initial p x) fuel g E)
      as [Hsteps Hnone].
    exists g. split; [exact Hsteps|split; [exact Hnone|]].
    destruct (decode_output g) as [o|] eqn:Eo.
    + simpl in H. injection H as Heq.
      apply encode_list_injective in Heq. subst o. reflexivity.
    + simpl in H. discriminate H.
Qed.

(* ---------------------------------------------------------------------
   4. 图的输入输出语义 = Program 的最终稳定语义
   --------------------------------------------------------------------- *)

Definition same_semantics (p q : graph_program) : Prop :=
  forall x y, graph_computes p x y <-> graph_computes q x y.

Lemma same_semantics_refl : forall p, same_semantics p p.
Proof. intros p x y. reflexivity. Qed.

Lemma same_semantics_sym : forall p q,
  same_semantics p q -> same_semantics q p.
Proof. intros p q H x y. symmetry. apply H. Qed.

Lemma same_semantics_trans : forall p q r,
  same_semantics p q -> same_semantics q r -> same_semantics p r.
Proof.
  intros p q r Hpq Hqr x y. transitivity (graph_computes q x y);
    [apply Hpq|apply Hqr].
Qed.

Lemma same_semantics_run_transfer : forall p q x fuel v,
  same_semantics p q ->
  run_program p x fuel = Some v ->
  exists fuel', run_program q x fuel' = Some v.
Proof.
  intros p q x fuel v Hsem Hrun.
  unfold run_program in Hrun.
  pose proof (run_graph_output_image p x fuel v Hrun) as Himg.
  pose (xi := decode_list x).
  assert (Hp : run_graph p (encode_list xi) fuel = Some v).
  { unfold xi. rewrite <- (run_graph_input_irrel p x). exact Hrun. }
  assert (Hcp : graph_computes p xi (decode_list v)).
  { apply (proj2 (graph_computes_iff_run p xi (decode_list v))).
    exists fuel. rewrite Himg. exact Hp. }
  assert (Hcq : graph_computes q xi (decode_list v)).
  { apply (proj1 (Hsem xi (decode_list v))). exact Hcp. }
  destruct (proj1 (graph_computes_iff_run q xi (decode_list v)) Hcq)
    as [fuel' Hq].
  rewrite Himg in Hq.
  exists fuel'. unfold run_program.
  unfold xi in Hq.
  rewrite (run_graph_input_irrel q x). exact Hq.
Qed.

Lemma same_semantics_iff_obs_equiv : forall p q,
  same_semantics p q <->
  RiceExternal.obs_equiv (run_program p) (run_program q).
Proof.
  intros p q. split.
  - intros Hsem x.
    destruct (classic (exists fuel v, run_program p x fuel = Some v))
      as [[fuel [v Hv]] | Hdiv].
    + (* p 在该输入上停机，输出 v *)
      destruct (same_semantics_run_transfer p q x fuel v Hsem Hv)
        as [fuel' Hq'].
      exists (fuel + fuel' + (fuel + fuel')).
      intros k Hk.
      assert (Hpk : run_program p x k = Some v).
      { apply run_program_stable with (fuel := fuel); [exact Hv|lia]. }
      assert (Hqk : run_program q x k = Some v).
      { apply run_program_stable with (fuel := fuel'); [exact Hq'|lia]. }
      rewrite Hpk. rewrite Hqk. reflexivity.
    + (* p 在该输入上发散 *)
      assert (Hqdiv : forall fuel, run_program q x fuel = None).
      { intro fuel. destruct (run_program q x fuel) as [v|] eqn:E;
          [|reflexivity].
        exfalso. apply Hdiv.
        destruct (same_semantics_run_transfer q p x fuel v
                    (same_semantics_sym p q Hsem) E) as [fuel' Hp].
        exists fuel', v. exact Hp. }
      assert (Hpdiv : forall fuel, run_program p x fuel = None).
      { intro fuel. destruct (run_program p x fuel) as [v|] eqn:E;
          [|reflexivity].
        exfalso. apply Hdiv. exists fuel, v. exact E. }
      exists 0%nat. intros k Hk.
      rewrite Hpdiv. rewrite Hqdiv. reflexivity.
  - intros Hob x y. split; intro Hc.
    + destruct (proj1 (graph_computes_iff_run p x y) Hc) as [fuel Hfuel].
      destruct (Hob (encode_list x)) as [N HN].
      assert (Hpk : run_program p (encode_list x) (fuel + N) =
                    Some (encode_list y)).
      { apply run_program_stable with (fuel := fuel);
          [exact Hfuel|lia]. }
      assert (Hqk : run_program q (encode_list x) (fuel + N) =
                    Some (encode_list y)).
      { rewrite <- HN; [exact Hpk|lia]. }
      apply (proj2 (graph_computes_iff_run q x y)). exists (fuel + N). exact Hqk.
    + destruct (proj1 (graph_computes_iff_run q x y) Hc) as [fuel Hfuel].
      destruct (Hob (encode_list x)) as [N HN].
      assert (Hqk : run_program q (encode_list x) (fuel + N) =
                    Some (encode_list y)).
      { apply run_program_stable with (fuel := fuel);
          [exact Hfuel|lia]. }
      assert (Hpk : run_program p (encode_list x) (fuel + N) =
                    Some (encode_list y)).
      { rewrite HN; [exact Hqk|lia]. }
      apply (proj2 (graph_computes_iff_run p x y)). exists (fuel + N). exact Hpk.
Qed.
