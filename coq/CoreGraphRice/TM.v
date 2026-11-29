(* =====================================================================
   TM.v — 确定性图灵机及其计算语义

   约定：
   - 状态、符号均为 nat；空白符号固定为 0。
   - 转移表是有限列表，valid_tm 要求同一 (状态, 符号) 至多一条规则。
   - snapshot 是有限磁带窗口。snap_base 是当前单元在图中的稳定编号，
     它是编码用的元数据：图灵机语义不读取它，只在左右移动时同步 ±2。
     没有这个字段，图重写每移动一次头都要给整条磁带重新编号，
     图重写就不再是局部操作。
   - 停机语义与执行器完全一致：tm_step 返回 None 当且仅当进入终态，
     或者当前 (状态, 符号) 没有转移。tm_halts 定义为“到达一个
     tm_step = None 的配置”，不再另立“进入终态”作为唯一停机条件。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base.
Import ListNotations.
Open Scope Z_scope.

(* ---------------------------------------------------------------------
   指令与图灵机
   --------------------------------------------------------------------- *)

Record instruction := Instruction {
  ins_state  : nat;
  ins_symbol : nat;
  ins_next   : nat;
  ins_write  : nat;
  ins_dir    : direction
}.

Record tm := TM {
  tm_start  : nat;
  tm_finals : list nat;
  tm_code   : list instruction
}.

(* ---------------------------------------------------------------------
   合法性
   --------------------------------------------------------------------- *)

Definition matchesb (i : instruction) (q a : nat) : bool :=
  andb (Nat.eqb (ins_state i) q) (Nat.eqb (ins_symbol i) a).

Definition matches (i : instruction) (q a : nat) : Prop :=
  ins_state i = q /\ ins_symbol i = a.

Lemma matchesb_true_iff : forall i q a,
  matchesb i q a = true <-> matches i q a.
Proof.
  intros i q a. unfold matchesb, matches.
  rewrite andb_true_iff, !Nat.eqb_eq. tauto.
Qed.

Definition instruction_at (m : tm) (q a : nat) (i : instruction) : Prop :=
  In i (tm_code m) /\ matches i q a.

Definition functional_code (code : list instruction) : Prop :=
  forall i j q a,
    In i code -> In j code ->
    matches i q a -> matches j q a -> i = j.

Definition valid_tm (m : tm) : Prop :=
  functional_code (tm_code m).

Theorem tm_deterministic : forall m q a i j,
  valid_tm m ->
  instruction_at m q a i ->
  instruction_at m q a j ->
  i = j.
Proof.
  intros m q a i j Hv [Hi Hmi] [Hj Hmj].
  unfold valid_tm, functional_code in Hv.
  eapply Hv; eauto.
Qed.

(* ---------------------------------------------------------------------
   终态与转移查找
   --------------------------------------------------------------------- *)

Definition is_final (m : tm) (q : nat) : bool :=
  existsb (fun f => Nat.eqb q f) (tm_finals m).

Lemma is_final_true_iff : forall m q,
  is_final m q = true <-> In q (tm_finals m).
Proof.
  intros m q. unfold is_final.
  rewrite existsb_exists. split.
  - intros [f [Hin Heq]]. apply Nat.eqb_eq in Heq. subst. exact Hin.
  - intros Hin. exists q. split; [exact Hin|apply Nat.eqb_refl].
Qed.

Lemma is_final_false_iff : forall m q,
  is_final m q = false <-> ~ In q (tm_finals m).
Proof.
  intros m q. split.
  - intros H Hin.
    pose proof (proj2 (is_final_true_iff m q) Hin) as Ht.
    rewrite H in Ht. discriminate.
  - intros Hnin.
    destruct (is_final m q) eqn:E; [|reflexivity].
    apply is_final_true_iff in E. contradiction.
Qed.

Fixpoint find_instruction (code : list instruction) (q a : nat) : option instruction :=
  match code with
  | [] => None
  | i :: rest =>
    if matchesb i q a then Some i else find_instruction rest q a
  end.

Lemma find_instruction_sound : forall code q a i,
  find_instruction code q a = Some i ->
  In i code /\ matches i q a.
Proof.
  induction code as [| j rest IH]; intros q a i H.
  - simpl in H. discriminate.
  - simpl in H. destruct (matchesb j q a) eqn:E.
    + inversion H. subst. split; [left; reflexivity|].
      apply matchesb_true_iff. exact E.
    + apply IH in H. destruct H as [Hin Hm]. split; [right; exact Hin|exact Hm].
Qed.

Lemma find_instruction_complete : forall code q a i,
  In i code -> matches i q a ->
  exists j, find_instruction code q a = Some j /\ matches j q a.
Proof.
  induction code as [| j rest IH]; intros q a i Hin Hm.
  - inversion Hin.
  - simpl. destruct (matchesb j q a) eqn:E.
    + exists j. split; [reflexivity|apply matchesb_true_iff; exact E].
    + destruct Hin as [-> | Hin].
      * apply matchesb_true_iff in Hm. rewrite E in Hm. discriminate.
      * apply (IH q a i); assumption.
Qed.

Lemma find_instruction_functional : forall code q a i j,
  functional_code code ->
  find_instruction code q a = Some i ->
  In j code -> matches j q a -> i = j.
Proof.
  intros code q a i j Hf Hi Hj Hmj.
  apply find_instruction_sound in Hi. destruct Hi as [Hii Hmi].
  unfold functional_code in Hf. eapply Hf; eauto.
Qed.

(* ---------------------------------------------------------------------
   配置与单步
   --------------------------------------------------------------------- *)

Record snapshot := Snapshot {
  snap_state : nat;
  snap_left  : list nat;   (* 最靠近读写头的单元在前 *)
  snap_head  : nat;
  snap_right : list nat;   (* 最靠近读写头的单元在前 *)
  snap_base  : Z           (* 当前单元在图中的稳定编号；始终为奇数 *)
}.

Definition valid_tm_config (s : snapshot) : Prop :=
  Z.odd (snap_base s) = true.

Definition tape_output (s : snapshot) : Output :=
  rev (snap_left s) ++ snap_head s :: snap_right s.

Definition tm_step (m : tm) (s : snapshot) : option snapshot :=
  if is_final m (snap_state s) then None
  else
    match find_instruction (tm_code m) (snap_state s) (snap_head s) with
    | None => None
    | Some i =>
      match ins_dir i with
      | GoRight =>
        Some {| snap_state := ins_next i;
                snap_left  := ins_write i :: snap_left s;
                snap_head  := match snap_right s with
                              | [] => 0%nat
                              | a :: _ => a
                              end;
                snap_right := match snap_right s with
                              | [] => []
                              | _ :: rest => rest
                              end;
                snap_base  := snap_base s + 2 |}
      | GoLeft =>
        Some {| snap_state := ins_next i;
                snap_left  := match snap_left s with
                              | [] => []
                              | _ :: rest => rest
                              end;
                snap_head  := match snap_left s with
                              | [] => 0%nat
                              | a :: _ => a
                              end;
                snap_right := ins_write i :: snap_right s;
                snap_base  := snap_base s - 2 |}
      end
    end.

Lemma tm_step_preserves_base_odd : forall m s s',
  valid_tm_config s ->
  tm_step m s = Some s' ->
  valid_tm_config s'.
Proof.
  intros m s s' Hv Hstep.
  unfold valid_tm_config in *.
  unfold tm_step in Hstep.
  destruct (is_final m (snap_state s)) eqn:Ef; [discriminate|].
  destruct (find_instruction (tm_code m) (snap_state s) (snap_head s)) as [i|] eqn:Ei;
    [|discriminate].
  destruct (ins_dir i).
  - inversion Hstep. subst. apply Z_odd_step_left. exact Hv.
  - inversion Hstep. subst. apply Z_odd_step_right. exact Hv.
Qed.

(* ---------------------------------------------------------------------
   多步执行、停机、计算
   --------------------------------------------------------------------- *)

Inductive tm_steps (m : tm) : snapshot -> snapshot -> Prop :=
| TMStepsRefl : forall s,
    tm_steps m s s
| TMStepsStep : forall s t u,
    tm_step m s = Some t ->
    tm_steps m t u ->
    tm_steps m s u.

Definition tm_halts (m : tm) (s : snapshot) : Prop :=
  exists t, tm_steps m s t /\ tm_step m t = None.

Definition tm_initial (m : tm) (x : Input) : snapshot :=
  {| snap_state := tm_start m;
     snap_left  := [];
     snap_head  := 0%nat;
     snap_right := x;
     snap_base  := 1 |}.

Definition tm_computes (m : tm) (x : Input) (y : Output) : Prop :=
  exists s,
    tm_steps m (tm_initial m x) s /\
    tm_step m s = None /\
    tape_output s = y.

Lemma tm_initial_valid : forall m x,
  valid_tm_config (tm_initial m x).
Proof.
  intros m x. unfold valid_tm_config, tm_initial. simpl. reflexivity.
Qed.

Lemma tm_steps_preserves_base_odd : forall m s t,
  valid_tm_config s ->
  tm_steps m s t ->
  valid_tm_config t.
Proof.
  intros m s t Hv Hsteps.
  induction Hsteps.
  - exact Hv.
  - apply IHHsteps. eapply tm_step_preserves_base_odd; eauto.
Qed.

(* 停机与“执行器返回 None”完全一致。 *)
Lemma tm_halts_iff_step_none : forall m s,
  tm_halts m s <-> exists t, tm_steps m s t /\ tm_step m t = None.
Proof. intros m s. unfold tm_halts. reflexivity. Qed.
