(* =====================================================================
   SBTMToTM.v — 单带二进制机到本项目 tm 的编译

   构造路线第一阶段：把 coq-library-undecidability 的 SBTM
   （单带、二进制、左右移动）编译成本项目的 tm（自然数符号、单带）。
   语义对应使用关系 sbtm_rel；snap_base 只是图的编码元数据，不参与
   这个关系。

   本文件只做 SBTM -> tm。通用 SBTM/UTM、图级解释器和 wait_then
   在后续阶段构建；这里的编译是它们的共同基础。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat Vectors.Fin.
From CoreGraphRice Require Import Base TM SBTMExternal.
Import ListNotations.
Local Open Scope nat_scope.

(* ---------------------------------------------------------------------
   1. 状态、符号与规则表
   --------------------------------------------------------------------- *)

Definition fin_to_nat {n : nat} (q : Fin.t n) : nat :=
  proj1_sig (Fin.to_nat q).

Fixpoint fin_list (n : nat) : list (Fin.t n) :=
  match n with
  | 0%nat => []
  | S k => @Fin.F1 k :: List.map (@Fin.FS k) (fin_list k)
  end.

Definition encode_bool (b : bool) : nat :=
  if b then 1%nat else 0%nat.

Lemma encode_bool_inj : forall a b,
  encode_bool a = encode_bool b -> a = b.
Proof.
  intros [] []; simpl; congruence.
Qed.

Definition sbtm_dir_to_direction (d : SBTMExternal.direction) : direction :=
  match d with
  | SBTMExternal.go_left => GoLeft
  | SBTMExternal.go_right => GoRight
  end.

Definition instruction_of (M : SBTMExternal.SBTM)
    (q : Fin.t (SBTMExternal.num_states M)) (a : bool) : option instruction :=
  match SBTMExternal.trans' M (q, a) with
  | None => None
  | Some (q', a', d) =>
    Some {| ins_state  := fin_to_nat q;
            ins_symbol := encode_bool a;
            ins_next   := fin_to_nat q';
            ins_write  := encode_bool a';
            ins_dir    := sbtm_dir_to_direction d |}
  end.

Definition instructions_of_state (M : SBTMExternal.SBTM)
    (q : Fin.t (SBTMExternal.num_states M)) : list instruction :=
  match instruction_of M q false, instruction_of M q true with
  | None, None => []
  | Some i, None => [i]
  | None, Some i => [i]
  | Some i, Some j => [i; j]
  end.

Definition code_of (M : SBTMExternal.SBTM) : list instruction :=
  flat_map (instructions_of_state M) (fin_list (SBTMExternal.num_states M)).

(* tm_start 不参与 tm_step；初始状态由 snapshot 的 snap_state 携带。
   固定为 0 使 compile_sbtm M q 对 q 定义上无关，便于多步模拟。 *)
Definition compile_sbtm (M : SBTMExternal.SBTM)
    (q : Fin.t (SBTMExternal.num_states M)) : tm :=
  {| tm_start  := 0%nat;
     tm_finals := [];
     tm_code   := code_of M |}.

Lemma fin_list_complete : forall n (q : Fin.t n),
  In q (fin_list n).
Proof.
  induction n as [| k IH]; intros q.
  - exact (Fin.case0 (fun q => In q (fin_list 0)) q).
  - apply (Fin.caseS' q (fun q => In q (fin_list (S k)))).
    + simpl. left. reflexivity.
    + intros p. simpl. right. apply List.in_map. apply IH.
Qed.

(* ---------------------------------------------------------------------
   2. 规则表的成员关系
   --------------------------------------------------------------------- *)

Lemma in_instructions_of_state_iff : forall M q i,
  In i (instructions_of_state M q) <->
  instruction_of M q false = Some i \/
  instruction_of M q true = Some i.
Proof.
  intros M q i. unfold instructions_of_state.
  destruct (instruction_of M q false) as [i0|] eqn:E0;
  destruct (instruction_of M q true) as [i1|] eqn:E1;
  simpl; intuition congruence.
Qed.

Lemma in_code_of_iff : forall M i,
  In i (code_of M) <->
  exists q, In q (fin_list (SBTMExternal.num_states M)) /\
            In i (instructions_of_state M q).
Proof.
  intros M i. unfold code_of. rewrite in_flat_map. reflexivity.
Qed.

Lemma instruction_of_some_state : forall M q a i,
  instruction_of M q a = Some i -> ins_state i = fin_to_nat q.
Proof.
  intros M q a i H. unfold instruction_of in H.
  destruct (SBTMExternal.trans' M (q, a)) as [[[q' a'] d]|] eqn:E;
    [|discriminate H].
  inversion H. subst i. reflexivity.
Qed.

Lemma instruction_of_some_symbol : forall M q a i,
  instruction_of M q a = Some i -> ins_symbol i = encode_bool a.
Proof.
  intros M q a i H. unfold instruction_of in H.
  destruct (SBTMExternal.trans' M (q, a)) as [[[q' a'] d]|] eqn:E;
    [|discriminate H].
  inversion H. subst i. reflexivity.
Qed.

(* 规则表对 (状态, 符号) 是函数性的。 *)
Lemma functional_code_code_of : forall M,
  functional_code (code_of M).
Proof.
  intros M i j q a Hi Hj Hmi Hmj.
  unfold matches in Hmi, Hmj.
  destruct Hmi as [Hsi Hami].
  destruct Hmj as [Hsj Hamj].
  apply in_code_of_iff in Hi. destruct Hi as [qi [Hinqi Hini]].
  apply in_code_of_iff in Hj. destruct Hj as [qj [Hinqj Hinj]].
  apply in_instructions_of_state_iff in Hini.
  apply in_instructions_of_state_iff in Hinj.
  destruct Hini as [Hi0 | Hi1]; destruct Hinj as [Hj0 | Hj1].
  - (* false / false *)
    pose proof (instruction_of_some_state _ _ _ _ Hi0) as Hsi'.
    pose proof (instruction_of_some_state _ _ _ _ Hj0) as Hsj'.
    assert (Hq : qi = qj).
    { apply (Fin.to_nat_inj). unfold fin_to_nat in *.
      rewrite <- Hsi', <- Hsj'. rewrite Hsi, Hsj. reflexivity. }
    subst qj.
    rewrite Hi0 in Hj0. inversion Hj0. reflexivity.
  - (* false / true：符号 0 与 1 冲突 *)
    pose proof (instruction_of_some_state _ _ _ _ Hi0) as Hsi'.
    pose proof (instruction_of_some_symbol _ _ _ _ Hi0) as Hami'.
    pose proof (instruction_of_some_symbol _ _ _ _ Hj1) as Hamj'.
    rewrite Hsi' in Hsi. rewrite Hami' in Hami.
    rewrite Hamj' in Hamj.
    assert (0%nat = 1%nat) by (transitivity a; [exact Hami|symmetry; exact Hamj]).
    discriminate.
  - (* true / false *)
    pose proof (instruction_of_some_state _ _ _ _ Hi1) as Hsi'.
    pose proof (instruction_of_some_symbol _ _ _ _ Hi1) as Hami'.
    pose proof (instruction_of_some_symbol _ _ _ _ Hj0) as Hamj'.
    rewrite Hsi' in Hsi. rewrite Hami' in Hami.
    rewrite Hamj' in Hamj.
    assert (1%nat = 0%nat) by (transitivity a; [exact Hami|symmetry; exact Hamj]).
    discriminate.
  - (* true / true *)
    pose proof (instruction_of_some_state _ _ _ _ Hi1) as Hsi'.
    pose proof (instruction_of_some_state _ _ _ _ Hj1) as Hsj'.
    assert (Hq : qi = qj).
    { apply (Fin.to_nat_inj). unfold fin_to_nat in *.
      rewrite <- Hsi', <- Hsj'. rewrite Hsi, Hsj. reflexivity. }
    subst qj.
    rewrite Hi1 in Hj1. inversion Hj1. reflexivity.
Qed.

(* 命中存在的规则时，find_instruction 返回同一条规则。 *)
Lemma find_instruction_of_some : forall M q a i,
  instruction_of M q a = Some i ->
  find_instruction (code_of M) (fin_to_nat q) (encode_bool a) = Some i.
Proof.
  intros M q a i Hi.
  (* 先把 i 放进代码表 *)
  assert (Hin : In i (code_of M)).
  { apply in_code_of_iff. exists q. split.
    - apply fin_list_complete.
    - apply in_instructions_of_state_iff. destruct a; [right|left]; exact Hi. }
  destruct (find_instruction (code_of M) (fin_to_nat q) (encode_bool a))
    as [j|] eqn:Efind.
  - pose proof (find_instruction_sound _ _ _ _ Efind) as Hsound.
    destruct Hsound as [Hinj Hmj].
    pose proof (find_instruction_functional (code_of M) (fin_to_nat q)
                  (encode_bool a) j i (functional_code_code_of M) Efind Hin) as H.
    assert (Hmi : matches i (fin_to_nat q) (encode_bool a)).
    { unfold matches. split.
      - apply instruction_of_some_state in Hi. exact Hi.
      - apply instruction_of_some_symbol in Hi. exact Hi. }
    specialize (H Hmi). subst j. reflexivity.
  - exfalso.
    pose proof (find_instruction_complete (code_of M) (fin_to_nat q)
                  (encode_bool a) i Hin) as Hcomp.
    assert (Hmi : matches i (fin_to_nat q) (encode_bool a)).
    { unfold matches. split.
      - apply instruction_of_some_state in Hi. exact Hi.
      - apply instruction_of_some_symbol in Hi. exact Hi. }
    specialize (Hcomp Hmi).
    destruct Hcomp as [j [Hj _]]. rewrite Efind in Hj. discriminate.
Qed.

(* 没有规则时，find_instruction 返回 None。 *)
Lemma find_instruction_of_none : forall M q a,
  instruction_of M q a = None ->
  find_instruction (code_of M) (fin_to_nat q) (encode_bool a) = None.
Proof.
  intros M q a Hnone.
  destruct (find_instruction (code_of M) (fin_to_nat q) (encode_bool a))
    as [j|] eqn:E; [|reflexivity].
  exfalso.
  apply find_instruction_sound in E. destruct E as [Hinj Hmj].
  unfold matches in Hmj. destruct Hmj as [Hsj Hamj].
  apply in_code_of_iff in Hinj. destruct Hinj as [q0 [Hinq0 Hin0]].
  apply in_instructions_of_state_iff in Hin0.
  destruct Hin0 as [H0 | H0].
  - pose proof (instruction_of_some_state _ _ _ _ H0) as Hs0.
    pose proof (instruction_of_some_symbol _ _ _ _ H0) as Ha0.
    rewrite Hs0 in Hsj. rewrite Ha0 in Hamj.
    assert (Hq : q0 = q).
    { apply (Fin.to_nat_inj). unfold fin_to_nat in *.
      rewrite <- Hsj. rewrite <- Hs0. reflexivity. }
    subst q0.
    assert (Ha : false = a) by (apply encode_bool_inj; exact Hamj).
    subst a. rewrite H0 in Hnone. discriminate.
  - pose proof (instruction_of_some_state _ _ _ _ H0) as Hs0.
    pose proof (instruction_of_some_symbol _ _ _ _ H0) as Ha0.
    rewrite Hs0 in Hsj. rewrite Ha0 in Hamj.
    assert (Hq : q0 = q).
    { apply (Fin.to_nat_inj). unfold fin_to_nat in *.
      rewrite <- Hsj. rewrite <- Hs0. reflexivity. }
    subst q0.
    assert (Ha : true = a) by (apply encode_bool_inj; exact Hamj).
    subst a. rewrite H0 in Hnone. discriminate.
Qed.

