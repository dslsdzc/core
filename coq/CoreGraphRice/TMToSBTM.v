(* =====================================================================
   TMToSBTM.v — 本项目 tm 到单带二进制 SBTM 的编译

   目标：把符号限制在 {0,1} 的 tm 编译为 SBTM，并证明单步/停机语义
   保持。它是构造路线阶段 3c-b 的第一块：有了 tm -> SBTM，才能把
   tm/graph 程序接入库中的通用 SBTM/UTM 输入编码。

   输入/输出符号为 nat；本文件只处理二进制符号 0/1。若机器写符号
   不在 {0,1}，编译仍可定义，但模拟定理需要 binary_tm 前提。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat Vectors.Fin Vectors.Vector.
From Undecidability.TM Require Import SBTM.
From Undecidability.TM.Util Require Import SBTM_facts.
From CoreGraphRice Require Import Base TM SBTMExternal.
Import ListNotations.
Local Open Scope nat_scope.

(* ---------------------------------------------------------------------
   1. 二进制符号与状态上界
   --------------------------------------------------------------------- *)

Definition nat_of_bool (b : bool) : nat := if b then 1%nat else 0%nat.

Definition bool_of_nat (n : nat) : bool := Nat.eqb n 1%nat.

Lemma nat_of_bool_inj : forall a b,
  nat_of_bool a = nat_of_bool b -> a = b.
Proof. intros [] []; simpl; congruence. Qed.

Lemma bool_of_nat_nat_of_bool : forall b,
  bool_of_nat (nat_of_bool b) = b.
Proof. intros []; reflexivity. Qed.

Lemma nat_of_bool_bool_of_nat : forall n,
  n = 0%nat \/ n = 1%nat ->
  nat_of_bool (bool_of_nat n) = n.
Proof.
  intros n [-> | ->]; reflexivity.
Qed.

Fixpoint sum_nat (l : list nat) : nat :=
  match l with
  | [] => 0%nat
  | x :: xs => x + sum_nat xs
  end.

Lemma In_sum_nat : forall (l : list nat) (x : nat),
  List.In x l -> x <= sum_nat l.
Proof.
  induction l as [| y ys IH]; intros x Hin.
  - inversion Hin.
  - simpl. destruct Hin as [-> | Hin].
    + lia.
    + specialize (IH x Hin). lia.
Qed.

Lemma In_sum_nat_map : forall (A : Type) (f : A -> nat) (l : list A) (x : A),
  List.In x l -> f x <= sum_nat (List.map f l).
Proof.
  intros A f l. induction l as [| y ys IH]; intros x Hin.
  - inversion Hin.
  - simpl. destruct Hin as [-> | Hin].
    + lia.
    + specialize (IH x Hin). lia.
Qed.

Definition instruction_bound (i : instruction) : nat :=
  ins_state i + ins_symbol i + ins_next i + ins_write i.

Definition tm_bound (m : tm) : nat :=
  S (tm_start m + sum_nat (tm_finals m) +
     sum_nat (List.map instruction_bound (tm_code m))).

Lemma tm_start_lt_bound : forall m, tm_start m < tm_bound m.
Proof. intros. unfold tm_bound. lia. Qed.

Lemma tm_final_lt_bound : forall m q,
  List.In q (tm_finals m) -> q < tm_bound m.
Proof.
  intros m q Hin. unfold tm_bound.
  pose proof (In_sum_nat (tm_finals m) q Hin). lia.
Qed.

Lemma instruction_state_lt_bound : forall m i,
  List.In i (tm_code m) -> ins_state i < tm_bound m.
Proof.
  intros m i Hin. unfold tm_bound.
  pose proof (@In_sum_nat_map instruction instruction_bound (tm_code m) i Hin) as Hle.
  assert (Hle' : ins_state i <= sum_nat (List.map instruction_bound (tm_code m))).
  { eapply Nat.le_trans; [|exact Hle]. unfold instruction_bound. lia. }
  lia.
Qed.

Lemma instruction_next_lt_bound : forall m i,
  List.In i (tm_code m) -> ins_next i < tm_bound m.
Proof.
  intros m i Hin. unfold tm_bound.
  pose proof (@In_sum_nat_map instruction instruction_bound (tm_code m) i Hin) as Hle.
  assert (Hle' : ins_next i <= sum_nat (List.map instruction_bound (tm_code m))).
  { eapply Nat.le_trans; [|exact Hle]. unfold instruction_bound. lia. }
  lia.
Qed.

(* ---------------------------------------------------------------------
   2. 转移函数
   --------------------------------------------------------------------- *)

Definition sbtm_dir_of_direction (d : direction) : SBTMExternal.direction :=
  match d with
  | GoLeft => SBTMExternal.go_left
  | GoRight => SBTMExternal.go_right
  end.

Definition fin_default (m : tm) : Fin.t (tm_bound m).
Proof.
  unfold tm_bound. exact (Fin.of_nat_lt (Nat.lt_0_succ _)).
Defined.

Definition sbtm_next_state (m : tm) (i : instruction) : Fin.t (tm_bound m) :=
  match lt_dec (ins_next i) (tm_bound m) with
  | left H => Fin.of_nat_lt H
  | right _ => fin_default m
  end.

Lemma sbtm_next_state_correct : forall (m : tm) (i : instruction)
    (Hin : List.In i (tm_code m)),
  sbtm_next_state m i =
  Fin.of_nat_lt (instruction_next_lt_bound m i Hin).
Proof.
  intros m i Hin.
  unfold sbtm_next_state.
  destruct (lt_dec (ins_next i) (tm_bound m)) as [Hlt|Hnlt].
  - apply Fin.of_nat_ext.
  - exfalso. exact (Hnlt (instruction_next_lt_bound m i Hin)).
Qed.

Definition sbtm_trans_opt (m : tm) (q : nat) (a : bool)
    : option (Fin.t (tm_bound m) * bool * SBTMExternal.direction) :=
  match find_instruction (tm_code m) q (nat_of_bool a) with
  | Some i =>
      Some (sbtm_next_state m i,
            bool_of_nat (ins_write i),
            sbtm_dir_of_direction (ins_dir i))
  | None => None
  end.

Definition sbtm_trans_fun (m : tm)
    (x : Fin.t (tm_bound m) * bool)
    : option (Fin.t (tm_bound m) * bool * SBTMExternal.direction) :=
  let q := proj1_sig (Fin.to_nat (fst x)) in
  if is_final m q then None
  else sbtm_trans_opt m q (snd x).

Definition compile_tm_sbtm (m : tm) : SBTMExternal.SBTM :=
  {| SBTMExternal.num_states := tm_bound m;
     SBTMExternal.trans := construct_trans (sbtm_trans_fun m) |}.

Lemma compile_tm_sbtm_trans : forall m (q : Fin.t (tm_bound m)) a,
  SBTMExternal.trans' (compile_tm_sbtm m) (q, a) = sbtm_trans_fun m (q, a).
Proof.
  intros. unfold compile_tm_sbtm. apply construct_trans_spec.
Qed.

(* ---------------------------------------------------------------------
   3. 二进制配置与 SBTM 配置映射
   --------------------------------------------------------------------- *)

Definition binary_nat (n : nat) : Prop := n = 0%nat \/ n = 1%nat.

Fixpoint binary_list (l : list nat) : Prop :=
  match l with
  | [] => True
  | x :: xs => binary_nat x /\ binary_list xs
  end.

Definition binary_snapshot (s : snapshot) : Prop :=
  binary_list (snap_left s) /\ binary_nat (snap_head s) /\ binary_list (snap_right s).

Lemma binary_list_of_bool_map : forall (l : list bool),
  binary_list (List.map nat_of_bool l).
Proof.
  induction l as [| b bs IH]; simpl.
  - exact I.
  - split.
    + destruct b; simpl.
      * right. reflexivity.
      * left. reflexivity.
    + exact IH.
Qed.

Lemma binary_list_nat_of_bool_map : forall l,
  binary_list l -> List.map nat_of_bool (List.map bool_of_nat l) = l.
Proof.
  induction l as [| x xs IH]; intros H.
  - reflexivity.
  - simpl in H. destruct H as [Hx Hxs].
    simpl. rewrite (nat_of_bool_bool_of_nat x Hx). rewrite IH; [reflexivity|exact Hxs].
Qed.

Lemma binary_list_head : forall x xs,
  binary_list (x :: xs) -> binary_nat x.
Proof. intros. simpl in H. tauto. Qed.

Lemma binary_list_tail : forall x xs,
  binary_list (x :: xs) -> binary_list xs.
Proof. intros. simpl in H. tauto. Qed.

Definition sbtm_tape_of_snapshot (s : snapshot) : (list bool * bool * list bool) :=
  (List.map bool_of_nat (snap_left s),
   bool_of_nat (snap_head s),
   List.map bool_of_nat (snap_right s)).

Definition sbtm_config_of_snapshot (m : tm) (s : snapshot)
    (H : snap_state s < tm_bound m) : (Fin.t (tm_bound m) * (list bool * bool * list bool)) :=
  (Fin.of_nat_lt H, sbtm_tape_of_snapshot s).

Lemma fin_to_nat_of_nat : forall n k (H : k < n),
  proj1_sig (Fin.to_nat (Fin.of_nat_lt H)) = k.
Proof. intros. rewrite Fin.to_nat_of_nat. reflexivity. Qed.

Lemma sbtm_trans_fun_final : forall (m : tm) (q : Fin.t (tm_bound m)) a,
  is_final m (proj1_sig (Fin.to_nat q)) = true ->
  sbtm_trans_fun m (q, a) = None.
Proof.
  intros. unfold sbtm_trans_fun. simpl. rewrite H. reflexivity.
Qed.

Lemma sbtm_trans_fun_instruction : forall (m : tm) (q : Fin.t (tm_bound m)) a i
    (Hfinal : is_final m (proj1_sig (Fin.to_nat q)) = false)
    (Hfind : find_instruction (tm_code m) (proj1_sig (Fin.to_nat q)) (nat_of_bool a) = Some i),
  sbtm_trans_fun m (q, a) =
  Some (sbtm_next_state m i,
        bool_of_nat (ins_write i),
        sbtm_dir_of_direction (ins_dir i)).
Proof.
  intros m q a i Hfinal Hfind.
  unfold sbtm_trans_fun. simpl. rewrite Hfinal. unfold sbtm_trans_opt.
  rewrite Hfind. reflexivity.
Qed.

Lemma compile_tm_sbtm_trans_fun : forall (m : tm) (q : Fin.t (tm_bound m)) a,
  SBTMExternal.trans' (compile_tm_sbtm m) (q, a) = sbtm_trans_fun m (q, a).
Proof. intros. apply compile_tm_sbtm_trans. Qed.

Lemma bool_of_nat_zero : bool_of_nat 0%nat = false.
Proof. reflexivity. Qed.

Lemma bool_of_nat_one : bool_of_nat 1%nat = true.
Proof. reflexivity. Qed.

(* ---------------------------------------------------------------------
   4. 单步模拟
   --------------------------------------------------------------------- *)

Lemma tm_step_state_bound : forall (m : tm) (s s' : snapshot),
  snap_state s < tm_bound m ->
  tm_step m s = Some s' ->
  snap_state s' < tm_bound m.
Proof.
  intros m s s' Hq Hstep.
  unfold tm_step in Hstep.
  destruct (is_final m (snap_state s)) eqn:Efinal; [discriminate Hstep|].
  destruct (find_instruction (tm_code m) (snap_state s) (snap_head s))
    as [i|] eqn:Efind; [|discriminate Hstep].
  destruct (ins_dir i) eqn:Hdir; inversion Hstep as [Hs']; subst s'.
  - apply instruction_next_lt_bound.
    apply (proj1 (find_instruction_sound _ _ _ _ Efind)).
  - apply instruction_next_lt_bound.
    apply (proj1 (find_instruction_sound _ _ _ _ Efind)).
Qed.

Lemma sbtm_config_of_snapshot_state : forall (m : tm) (s : snapshot)
    (H : snap_state s < tm_bound m),
  proj1_sig (Fin.to_nat (fst (sbtm_config_of_snapshot m s H))) = snap_state s.
Proof.
  intros. simpl. apply fin_to_nat_of_nat.
Qed.

Lemma sbtm_config_of_snapshot_tape : forall (m : tm) (s : snapshot)
    (H : snap_state s < tm_bound m),
  snd (sbtm_config_of_snapshot m s H) = sbtm_tape_of_snapshot s.
Proof. intros. reflexivity. Qed.

Lemma sbtm_trans_of_snapshot : forall (m : tm) (s : snapshot)
    (Hq : snap_state s < tm_bound m) (i : instruction),
  binary_nat (snap_head s) ->
  is_final m (snap_state s) = false ->
  find_instruction (tm_code m) (snap_state s) (snap_head s) = Some i ->
  SBTMExternal.trans' (compile_tm_sbtm m)
    (Fin.of_nat_lt Hq, bool_of_nat (snap_head s)) =
  Some (sbtm_next_state m i,
        bool_of_nat (ins_write i),
        sbtm_dir_of_direction (ins_dir i)).
Proof.
  intros m s Hq i Hbin Hfinal Hfind.
  rewrite compile_tm_sbtm_trans.
  unfold sbtm_trans_fun. simpl.
  rewrite fin_to_nat_of_nat.
  rewrite Hfinal.
  unfold sbtm_trans_opt.
  rewrite (nat_of_bool_bool_of_nat (snap_head s) Hbin).
  rewrite Hfind. reflexivity.
Qed.

Lemma sbtm_step_of_tm_step : forall (m : tm) (s s' : snapshot)
    (Hq : snap_state s < tm_bound m),
  binary_nat (snap_head s) ->
  tm_step m s = Some s' ->
  forall (Hnext : snap_state s' < tm_bound m),
  SBTMExternal.step (compile_tm_sbtm m)
    (sbtm_config_of_snapshot m s Hq) =
  Some (sbtm_config_of_snapshot m s' Hnext).
Proof.
  intros m s s' Hq HheadBin Hstep Hnext.
  unfold tm_step in Hstep.
  destruct (is_final m (snap_state s)) eqn:Efinal; [discriminate Hstep|].
  destruct (find_instruction (tm_code m) (snap_state s) (snap_head s))
    as [i|] eqn:Efind; [|discriminate Hstep].
  pose proof (proj1 (find_instruction_sound _ _ _ _ Efind)) as Hin.
  destruct (ins_dir i) eqn:Hdir.
  - (* GoLeft *)
    destruct (snap_left s) as [| l ls] eqn:Hleft.
    + inversion Hstep as [Hs']. subst s'.
      unfold SBTMExternal.step. unfold sbtm_config_of_snapshot. simpl. unfold sbtm_config_of_snapshot. simpl.
      rewrite (sbtm_trans_of_snapshot m s Hq i HheadBin Efinal Efind).
      rewrite Hdir, Hleft. simpl. f_equal. f_equal.
      * rewrite (sbtm_next_state_correct m i Hin). apply Fin.of_nat_ext.
    + inversion Hstep as [Hs']. subst s'.
      unfold SBTMExternal.step. unfold sbtm_config_of_snapshot. simpl. unfold sbtm_config_of_snapshot. simpl.
      rewrite (sbtm_trans_of_snapshot m s Hq i HheadBin Efinal Efind).
      rewrite Hdir, Hleft. simpl. f_equal. f_equal.
      * rewrite (sbtm_next_state_correct m i Hin). apply Fin.of_nat_ext.
  - (* GoRight *)
    destruct (snap_right s) as [| r rs] eqn:Hright.
    + inversion Hstep as [Hs']. subst s'.
      unfold SBTMExternal.step. unfold sbtm_config_of_snapshot. simpl. unfold sbtm_config_of_snapshot. simpl.
      rewrite (sbtm_trans_of_snapshot m s Hq i HheadBin Efinal Efind).
      rewrite Hdir, Hright. simpl. f_equal. f_equal.
      * rewrite (sbtm_next_state_correct m i Hin). apply Fin.of_nat_ext.
    + inversion Hstep as [Hs']. subst s'.
      unfold SBTMExternal.step. unfold sbtm_config_of_snapshot. simpl. unfold sbtm_config_of_snapshot. simpl.
      rewrite (sbtm_trans_of_snapshot m s Hq i HheadBin Efinal Efind).
      rewrite Hdir, Hright. simpl. f_equal. f_equal.
      * rewrite (sbtm_next_state_correct m i Hin). apply Fin.of_nat_ext.
Qed.

Lemma tm_step_none_iff_sbtm_step_none : forall (m : tm) (s : snapshot)
    (Hq : snap_state s < tm_bound m),
  binary_nat (snap_head s) ->
  (tm_step m s = None <->
   SBTMExternal.step (compile_tm_sbtm m)
     (sbtm_config_of_snapshot m s Hq) = None).
Proof.
  intros m s Hq Hbin.
  unfold tm_step, SBTMExternal.step, sbtm_config_of_snapshot. simpl.
  rewrite compile_tm_sbtm_trans.
  unfold sbtm_trans_fun. cbn [fst snd].
  rewrite fin_to_nat_of_nat.
  unfold sbtm_trans_opt.
  rewrite (nat_of_bool_bool_of_nat (snap_head s) Hbin).
  simpl.
  destruct (is_final m (snap_state s)) eqn:Efinal; simpl.
  - split; intro H; reflexivity.
  - destruct (find_instruction (tm_code m) (snap_state s) (snap_head s))
      as [i|] eqn:Efind; simpl.
    + destruct (ins_dir i); split; intro H; discriminate.
    + split; intro H; reflexivity.
Qed.

(* ---------------------------------------------------------------------
   5. 二进制性与多步/停机
   --------------------------------------------------------------------- *)

Definition binary_tm (m : tm) : Prop :=
  forall i, List.In i (tm_code m) -> binary_nat (ins_write i).

Lemma binary_list_cons : forall x xs,
  binary_nat x -> binary_list xs -> binary_list (x :: xs).
Proof. intros. simpl. auto. Qed.

Lemma binary_list_map_bool_nat : forall l,
  binary_list l -> List.map nat_of_bool (List.map bool_of_nat l) = l.
Proof.
  intros l H. apply binary_list_nat_of_bool_map. exact H.
Qed.

Lemma binary_nat_zero : binary_nat 0%nat.
Proof. left. reflexivity. Qed.

Lemma tm_step_preserves_binary : forall (m : tm) (s s' : snapshot),
  binary_tm m ->
  binary_snapshot s ->
  tm_step m s = Some s' ->
  binary_snapshot s'.
Proof.
  intros m s s' Htm Hsnap Hstep.
  destruct Hsnap as [Hleft [Hhead Hright]].
  unfold tm_step in Hstep.
  destruct (is_final m (snap_state s)) eqn:Efinal; [discriminate Hstep|].
  destruct (find_instruction (tm_code m) (snap_state s) (snap_head s))
    as [i|] eqn:Efind; [|discriminate Hstep].
  pose proof (proj1 (find_instruction_sound _ _ _ _ Efind)) as Hin.
  pose proof (Htm i Hin) as Hwrite.
  destruct (ins_dir i) eqn:Hdir; inversion Hstep as [Hs']; subst s'.
  - (* GoLeft *)
    destruct (snap_left s) as [| l ls] eqn:Hleft'.
    + unfold binary_snapshot; simpl. repeat split; auto; exact binary_nat_zero.
    + unfold binary_snapshot; simpl. repeat split.
      * apply binary_list_tail in Hleft. exact Hleft.
      * apply binary_list_head in Hleft. exact Hleft.
      * exact Hwrite.
      * exact Hright.
  - (* GoRight *)
    destruct (snap_right s) as [| r rs] eqn:Hright'.
    + unfold binary_snapshot; simpl. repeat split; auto; exact binary_nat_zero.
    + unfold binary_snapshot; simpl. repeat split.
      * exact Hwrite.
      * exact Hleft.
      * apply binary_list_head in Hright. exact Hright.
      * apply binary_list_tail in Hright. exact Hright.
Qed.

Lemma sbtm_step_some_inv : forall (m : tm) (s : snapshot)
    (Hq : snap_state s < tm_bound m),
  binary_tm m ->
  binary_snapshot s ->
  forall (cfg' : Fin.t (tm_bound m) * (list bool * bool * list bool)),
  SBTMExternal.step (compile_tm_sbtm m)
    (sbtm_config_of_snapshot m s Hq) = Some cfg' ->
  exists (s' : snapshot) (Hnext : snap_state s' < tm_bound m),
    tm_step m s = Some s' /\
    cfg' = sbtm_config_of_snapshot m s' Hnext.
Proof.
  intros m s Hq Htm Hsnap cfg' Hstep.
  destruct Hsnap as [Hleft [Hhead Hright]].
  unfold SBTMExternal.step, sbtm_config_of_snapshot in Hstep. simpl in Hstep.
  rewrite compile_tm_sbtm_trans in Hstep.
  unfold sbtm_trans_fun in Hstep. cbn [fst snd] in Hstep.
  rewrite fin_to_nat_of_nat in Hstep.
  unfold sbtm_trans_opt in Hstep.
  rewrite (nat_of_bool_bool_of_nat (snap_head s) Hhead) in Hstep.
  destruct (is_final m (snap_state s)) eqn:Efinal; [discriminate Hstep|].
  destruct (find_instruction (tm_code m) (snap_state s) (snap_head s))
    as [i|] eqn:Efind; [|discriminate Hstep].
  pose proof (proj1 (find_instruction_sound _ _ _ _ Efind)) as Hin.
  pose proof (Htm i Hin) as Hwrite.
  destruct (ins_dir i) eqn:Hdir.
  - (* GoLeft *)
    destruct (snap_left s) as [| l ls] eqn:Hleft'.
    + inversion Hstep as [Hcfg]. subst cfg'.
      exists {| snap_state := ins_next i;
                snap_left := [];
                snap_head := 0%nat;
                snap_right := ins_write i :: snap_right s;
                snap_base := snap_base s - 2 |}.
      assert (HtmStep : tm_step m s =
        Some {| snap_state := ins_next i;
                snap_left := [];
                snap_head := 0%nat;
                snap_right := ins_write i :: snap_right s;
                snap_base := snap_base s - 2 |}).
      { unfold tm_step. rewrite Efinal, Efind, Hdir, Hleft'. reflexivity. }
      exists (tm_step_state_bound m s _ Hq HtmStep).
      split; [exact HtmStep|].
      unfold sbtm_config_of_snapshot. simpl. f_equal.
      * rewrite (sbtm_next_state_correct m i Hin). apply Fin.of_nat_ext.
    + inversion Hstep as [Hcfg]. subst cfg'.
      exists {| snap_state := ins_next i;
                snap_left := ls;
                snap_head := l;
                snap_right := ins_write i :: snap_right s;
                snap_base := snap_base s - 2 |}.
      assert (HtmStep : tm_step m s =
        Some {| snap_state := ins_next i;
                snap_left := ls;
                snap_head := l;
                snap_right := ins_write i :: snap_right s;
                snap_base := snap_base s - 2 |}).
      { unfold tm_step. rewrite Efinal, Efind, Hdir, Hleft'. reflexivity. }
      exists (tm_step_state_bound m s _ Hq HtmStep).
      split; [exact HtmStep|].
      unfold sbtm_config_of_snapshot. simpl. f_equal.
      * rewrite (sbtm_next_state_correct m i Hin). apply Fin.of_nat_ext.
  - (* GoRight *)
    destruct (snap_right s) as [| r rs] eqn:Hright'.
    + inversion Hstep as [Hcfg]. subst cfg'.
      exists {| snap_state := ins_next i;
                snap_left := ins_write i :: snap_left s;
                snap_head := 0%nat;
                snap_right := [];
                snap_base := snap_base s + 2 |}.
      assert (HtmStep : tm_step m s =
        Some {| snap_state := ins_next i;
                snap_left := ins_write i :: snap_left s;
                snap_head := 0%nat;
                snap_right := [];
                snap_base := snap_base s + 2 |}).
      { unfold tm_step. rewrite Efinal, Efind, Hdir, Hright'. reflexivity. }
      exists (tm_step_state_bound m s _ Hq HtmStep).
      split; [exact HtmStep|].
      unfold sbtm_config_of_snapshot. simpl. f_equal.
      * rewrite (sbtm_next_state_correct m i Hin). apply Fin.of_nat_ext.
    + inversion Hstep as [Hcfg]. subst cfg'.
      exists {| snap_state := ins_next i;
                snap_left := ins_write i :: snap_left s;
                snap_head := r;
                snap_right := rs;
                snap_base := snap_base s + 2 |}.
      assert (HtmStep : tm_step m s =
        Some {| snap_state := ins_next i;
                snap_left := ins_write i :: snap_left s;
                snap_head := r;
                snap_right := rs;
                snap_base := snap_base s + 2 |}).
      { unfold tm_step. rewrite Efinal, Efind, Hdir, Hright'. reflexivity. }
      exists (tm_step_state_bound m s _ Hq HtmStep).
      split; [exact HtmStep|].
      unfold sbtm_config_of_snapshot. simpl. f_equal.
      * rewrite (sbtm_next_state_correct m i Hin). apply Fin.of_nat_ext.
Qed.

(* ---------------------------------------------------------------------
   6. 多步模拟与停机等价
   --------------------------------------------------------------------- *)

Lemma steps_succ : forall M k c,
  SBTMExternal.steps M (S k) c =
  match SBTMExternal.steps M k c with
  | Some c' => SBTMExternal.step M c'
  | None => None
  end.
Proof. intros. unfold SBTMExternal.steps. simpl. reflexivity. Qed.

Lemma steps_step : forall M k c c',
  SBTMExternal.step M c = Some c' ->
  SBTMExternal.steps M (S k) c = SBTMExternal.steps M k c'.
Proof.
  intros M k. induction k as [| k IH]; intros c c' Hstep.
  - rewrite steps_succ. simpl. rewrite Hstep. reflexivity.
  - rewrite steps_succ.
    rewrite (IH c c' Hstep).
    rewrite <- steps_succ. reflexivity.
Qed.

Lemma tm_steps_preserves_binary : forall (m : tm) (s t : snapshot),
  binary_tm m ->
  binary_snapshot s ->
  tm_steps m s t ->
  binary_snapshot t.
Proof.
  intros m s t Htm Hsnap Hsteps.
  revert Hsnap.
  induction Hsteps as [s | s s1 t Hstep Hsteps IH]; intros Hsnap.
  - exact Hsnap.
  - apply IH. eapply tm_step_preserves_binary; eauto.
Qed.

Lemma sbtm_steps_of_tm_steps : forall (m : tm) (s t : snapshot)
    (Hq : snap_state s < tm_bound m),
  binary_tm m ->
  binary_snapshot s ->
  tm_steps m s t ->
  exists (k : nat) (Ht : snap_state t < tm_bound m),
    SBTMExternal.steps (compile_tm_sbtm m) k
      (sbtm_config_of_snapshot m s Hq) =
    Some (sbtm_config_of_snapshot m t Ht).
Proof.
  intros m s t Hq Htm Hsnap Hsteps.
  induction Hsteps as [s | s s1 t Hstep Hsteps IH].
  - exists 0%nat, Hq. reflexivity.
  - destruct Hsnap as [Hleft [Hhead Hright]].
    pose proof (tm_step_preserves_binary m s s1 Htm
                  (conj Hleft (conj Hhead Hright)) Hstep) as Hbin1.
    pose proof (tm_step_state_bound m s s1 Hq Hstep) as Hq1.
    pose proof (sbtm_step_of_tm_step m s s1 Hq Hhead Hstep Hq1) as Hsim.
    destruct (IH Hq1 Hbin1) as [k [Ht Hsteps_sbtm]].
    exists (S k), Ht.
    rewrite (steps_step (compile_tm_sbtm m) k
               (sbtm_config_of_snapshot m s Hq)
               (sbtm_config_of_snapshot m s1 Hq1) Hsim).
    exact Hsteps_sbtm.
Qed.

Lemma steps_zero : forall M c, SBTMExternal.steps M 0 c = Some c.
Proof. reflexivity. Qed.

Lemma tm_steps_snoc : forall (m : tm) (s t u : snapshot),
  tm_steps m s t -> tm_step m t = Some u -> tm_steps m s u.
Proof.
  intros m s t u Hsteps Hstep.
  induction Hsteps as [s | s s1 t Hstep1 Hsteps IH].
  - econstructor; [exact Hstep|constructor].
  - econstructor; [exact Hstep1|apply IH; exact Hstep].
Qed.

Lemma sbtm_steps_correspond : forall (m : tm) (s : snapshot)
    (Hq : snap_state s < tm_bound m) k cfg,
  binary_tm m ->
  binary_snapshot s ->
  SBTMExternal.steps (compile_tm_sbtm m) k
    (sbtm_config_of_snapshot m s Hq) = Some cfg ->
  exists (t : snapshot) (Ht : snap_state t < tm_bound m),
    tm_steps m s t /\ cfg = sbtm_config_of_snapshot m t Ht.
Proof.
  intros m s Hq k. revert s Hq.
  induction k as [| k IH]; intros s Hq cfg Htm Hsnap Hsteps.
  - exists s, Hq. split; [constructor|].
    rewrite steps_zero in Hsteps. injection Hsteps as Hcfg. symmetry. exact Hcfg.
  - rewrite steps_succ in Hsteps.
    destruct (SBTMExternal.steps (compile_tm_sbtm m) k
                (sbtm_config_of_snapshot m s Hq)) as [cfg1|] eqn:E;
      [|discriminate Hsteps].
    destruct (IH s Hq cfg1 Htm Hsnap E) as (t & Ht & Htm_steps & Hcfg1).
    subst cfg1.
    assert (Hbin_t : binary_snapshot t).
    { eapply tm_steps_preserves_binary; eauto. }
    destruct Hbin_t as [Hleft [Hhead Hright]].
    destruct (sbtm_step_some_inv m t Ht Htm
                (conj Hleft (conj Hhead Hright)) cfg Hsteps)
      as (t' & Ht' & Htm_step & Hcfg).
    exists t', Ht'. split.
    + apply (tm_steps_snoc m s t t' Htm_steps Htm_step).
    + exact Hcfg.
Qed.

Lemma tm_halts_implies_sbtm_halts : forall (m : tm) (s : snapshot)
    (Hq : snap_state s < tm_bound m),
  binary_tm m ->
  binary_snapshot s ->
  tm_halts m s ->
  exists k,
    SBTMExternal.steps (compile_tm_sbtm m) k
      (sbtm_config_of_snapshot m s Hq) = None.
Proof.
  intros m s Hq Htm Hsnap [t [Hsteps Hnone]].
  destruct (sbtm_steps_of_tm_steps m s t Hq Htm Hsnap Hsteps)
    as (k & Ht & Hsteps_sbtm).
  assert (Hbin_t : binary_snapshot t).
  { eapply tm_steps_preserves_binary; eauto. }
  destruct Hbin_t as [Hleft [Hhead Hright]].
  assert (HstepNone : SBTMExternal.step (compile_tm_sbtm m)
                       (sbtm_config_of_snapshot m t Ht) = None).
  { apply (proj1 (tm_step_none_iff_sbtm_step_none m t Ht Hhead)). exact Hnone. }
  exists (S k).
  rewrite steps_succ. rewrite Hsteps_sbtm. simpl. exact HstepNone.
Qed.

Lemma sbtm_halts_implies_tm_halts : forall (m : tm) (s : snapshot)
    (Hq : snap_state s < tm_bound m),
  binary_tm m ->
  binary_snapshot s ->
  (exists k,
    SBTMExternal.steps (compile_tm_sbtm m) k
      (sbtm_config_of_snapshot m s Hq) = None) ->
  tm_halts m s.
Proof.
  intros m s Hq Htm Hsnap [k Hk].
  revert s Hq Hsnap Hk.
  induction k as [| k IH]; intros s Hq Hsnap Hk.
  - rewrite steps_zero in Hk. discriminate.
  - rewrite steps_succ in Hk.
    destruct (SBTMExternal.steps (compile_tm_sbtm m) k
                (sbtm_config_of_snapshot m s Hq)) as [cfg|] eqn:E.
    + destruct (sbtm_steps_correspond m s Hq k cfg Htm Hsnap E)
        as (t & Ht & Htm_steps & Hcfg).
      subst cfg.
      assert (Hbin_t : binary_snapshot t).
      { eapply tm_steps_preserves_binary; eauto. }
      destruct Hbin_t as [Hleft [Hhead Hright]].
      assert (HstepNone : tm_step m t = None).
      { apply (proj2 (tm_step_none_iff_sbtm_step_none m t Ht Hhead)). exact Hk. }
      exists t. split; [exact Htm_steps|exact HstepNone].
    + apply (IH s Hq Hsnap E).
Qed.

Theorem sbtm_halts_iff_tm_halts_binary : forall (m : tm) (s : snapshot)
    (Hq : snap_state s < tm_bound m),
  binary_tm m ->
  binary_snapshot s ->
  (exists k,
    SBTMExternal.steps (compile_tm_sbtm m) k
      (sbtm_config_of_snapshot m s Hq) = None) <->
  tm_halts m s.
Proof.
  intros m s Hq Htm Hsnap. split.
  - apply sbtm_halts_implies_tm_halts; assumption.
  - apply tm_halts_implies_sbtm_halts; assumption.
Qed.
