(* =====================================================================
   TMToExternal.v — 本项目 tm 到外部单带 TM 的翻译

   外部模型：Undecidability.TM.TM（有限字母表、单带、halt 状态）。
   本项目 tm：nat 状态/nat 符号、单带、snap_left/snap_head/snap_right。

   编码：
   - 机器状态 q 编码为外部状态 Some (Fin.of_nat_lt q)；
   - 停机用外部状态 None；
   - 项目快照按 head/left/right 编码为外部 tape；
     当 head = 0 且 left = [] 时，允许用 leftof 表示左侧空白；
     当 head = 0 且 right = [] 时，允许用 rightof 表示右侧空白。

   本文件先完成状态/字母表界、编码和单步模拟，再给停机等价。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat Vectors.Fin Vectors.Vector.
From Undecidability.TM Require Import TM.
From Undecidability.TM.Util Require Import TM_facts.
From Undecidability.Shared.Libs.PSL Require Import FinTypes EqDec.
From Undecidability.Shared.Libs.PSL.FiniteTypes Require Import
  FinTypesDef BasicFinTypes CompoundFinTypes VectorFin.
From CoreGraphRice Require Import Base TM TMToSBTM.
Import ListNotations VectorNotations.
Local Open Scope nat_scope.
Unset Implicit Arguments.

(* ---------------------------------------------------------------------
   1. 界与辅助函数
   --------------------------------------------------------------------- *)

Definition max_nat_list (l : list nat) : nat :=
  fold_right max 0 l.

Lemma max_nat_list_ge : forall l a,
  In a l -> a <= max_nat_list l.
Proof.
  induction l as [| x xs IH]; intros a Hin.
  - inversion Hin.
  - simpl. destruct Hin as [-> | Hin].
    + apply Nat.le_max_l.
    + eapply Nat.le_trans; [|apply Nat.le_max_r]. apply IH. exact Hin.
Qed.

Definition tm_input_bound (m : tm) (x : Input) : nat :=
  S (max (tm_bound m) (max_nat_list x)).

Lemma tm_bound_lt_input_bound : forall m x,
  tm_bound m < tm_input_bound m x.
Proof.
  intros. unfold tm_input_bound. apply Nat.lt_succ_r.
  apply Nat.le_max_l.
Qed.

Lemma input_lt_input_bound : forall m x a,
  In a x -> a < tm_input_bound m x.
Proof.
  intros. unfold tm_input_bound. apply Nat.lt_succ_r.
  eapply Nat.le_trans; [|apply Nat.le_max_r].
  apply (@max_nat_list_ge x a H).
Qed.

Lemma instruction_write_lt_bound : forall m i,
  In i (tm_code m) -> ins_write i < tm_bound m.
Proof.
  intros m i Hin. unfold tm_bound.
  pose proof (@In_sum_nat_map instruction instruction_bound
                (tm_code m) i Hin) as Hle.
  assert (Hle' : ins_write i <=
                 sum_nat (List.map instruction_bound (tm_code m))).
  { eapply Nat.le_trans; [|exact Hle]. unfold instruction_bound. lia. }
  lia.
Qed.

Lemma instruction_symbol_lt_bound : forall m i,
  In i (tm_code m) -> ins_symbol i < tm_bound m.
Proof.
  intros m i Hin. unfold tm_bound.
  pose proof (@In_sum_nat_map instruction instruction_bound
                (tm_code m) i Hin) as Hle.
  assert (Hle' : ins_symbol i <=
                 sum_nat (List.map instruction_bound (tm_code m))).
  { eapply Nat.le_trans; [|exact Hle]. unfold instruction_bound. lia. }
  lia.
Qed.

Definition fin_of_nat (n b : nat) : Fin.t (S b).
Proof.
  destruct (lt_dec n (S b)) as [H|H].
  - exact (Fin.of_nat_lt H).
  - exact Fin.F1.
Defined.

Lemma fin_of_nat_to_nat : forall n b,
  n < S b -> proj1_sig (Fin.to_nat (fin_of_nat n b)) = n.
Proof.
  intros n b H. unfold fin_of_nat.
  destruct (lt_dec n (S b)) as [H'|H']; [|contradiction].
  rewrite Fin.to_nat_of_nat. reflexivity.
Qed.

Definition dir_of_direction (d : direction) : move :=
  match d with
  | GoLeft => Lmove
  | GoRight => Rmove
  end.

Definition ext_halt (b : nat) (q : option (Fin.t (S b))) : bool :=
  match q with
  | None => true
  | Some _ => false
  end.

(* ---------------------------------------------------------------------
   2. 外部转移函数与机器
   --------------------------------------------------------------------- *)

Definition ext_b (m : tm) (x : Input) : nat :=
  max (tm_bound m) (max_nat_list x).

Definition ext_sigma (n : nat) : finType :=
  finType_CS (Fin.t n).

Definition ext_state_fin (n : nat) : finType :=
  finType_CS (option (Fin.t n)).

Definition ext_trans (m : tm) (b : nat)
    (c : option (Fin.t (S b)) * Vector.t (option (Fin.t (S b))) 1)
    : option (Fin.t (S b)) *
      Vector.t (option (Fin.t (S b)) * move) 1 :=
  match c with
  | (q, v) =>
    match q with
    | None =>
        (None, Vector.cons (option (Fin.t (S b)) * move)
                 (None, Nmove) 0 (Vector.nil _))
    | Some qf =>
        let qn := proj1_sig (Fin.to_nat qf) in
        let a := match Vector.hd v with
                 | Some af => proj1_sig (Fin.to_nat af)
                 | None => 0%nat
                 end in
        if is_final m qn then
          (None, Vector.cons (option (Fin.t (S b)) * move)
                   (None, Nmove) 0 (Vector.nil _))
        else
          match find_instruction (tm_code m) qn a with
          | None =>
              (None, Vector.cons (option (Fin.t (S b)) * move)
                       (None, Nmove) 0 (Vector.nil _))
          | Some i =>
              (Some (fin_of_nat (ins_next i) b),
               Vector.cons (option (Fin.t (S b)) * move)
                 (Some (fin_of_nat (ins_write i) b),
                  dir_of_direction (ins_dir i)) 0 (Vector.nil _))
          end
    end
  end.

Definition ext_tm (m : tm) (x : Input)
    : Undecidability.TM.TM.TM (ext_sigma (tm_input_bound m x)) 1 :=
  {| state := ext_state_fin (tm_input_bound m x);
     trans := ext_trans m (ext_b m x);
     start := Some (fin_of_nat (tm_start m) (ext_b m x));
     halt := ext_halt (ext_b m x) |}.

(* ---------------------------------------------------------------------
   3. 快照界、编码与关系
   --------------------------------------------------------------------- *)

Definition bounded_list (n : nat) (l : list nat) : Prop :=
  forall a, In a l -> a < n.

Definition bounded_snapshot (n : nat) (s : snapshot) : Prop :=
  bounded_list n (snap_left s) /\
  snap_state s < n /\
  snap_head s < n /\
  bounded_list n (snap_right s).

Lemma bounded_list_nil : forall n, bounded_list n [].
Proof. intros n a Hin. inversion Hin. Qed.

Lemma bounded_list_tl : forall n a l,
  bounded_list n (a :: l) -> bounded_list n l.
Proof.
  intros n a l H b Hin. apply H. right. exact Hin.
Qed.

Lemma bounded_list_cons : forall n a l,
  a < n -> bounded_list n l -> bounded_list n (a :: l).
Proof.
  intros n a l Ha H b Hin. destruct Hin as [-> | Hin].
  - exact Ha.
  - apply H. exact Hin.
Qed.

Lemma bounded_list_map : forall n l,
  bounded_list n l ->
  bounded_list (S n) (map (fun a => a) l).
Proof.
  intros n l H a Hin. apply in_map_iff in Hin.
  destruct Hin as [b [<- Hin]]. apply H in Hin. lia.
Qed.

Lemma bounded_snapshot_initial : forall m x,
  bounded_snapshot (tm_input_bound m x) (tm_initial m x).
Proof.
  intros m x. unfold bounded_snapshot, tm_initial. simpl.
  split; [apply bounded_list_nil|].
  split.
  - apply Nat.lt_trans with (tm_bound m).
    + apply tm_start_lt_bound.
    + apply tm_bound_lt_input_bound.
  - split; [apply Nat.lt_0_succ|].
    intros a Hin. apply input_lt_input_bound. exact Hin.
Qed.

Definition enc_symbol (b n : nat) : Fin.t (S b) :=
  fin_of_nat n b.

Definition enc_tape (b : nat) (s : snapshot) : tape (Fin.t (S b)) :=
  midtape (map (enc_symbol b) (snap_left s))
          (enc_symbol b (snap_head s))
          (map (enc_symbol b) (snap_right s)).

Inductive enc_tape_rel (b : nat) (s : snapshot)
    : tape (Fin.t (S b)) -> Prop :=
| enc_rel_exact :
    enc_tape_rel b s (enc_tape b s)
| enc_rel_left : forall (a : nat) (rs : list nat),
    snap_head s = 0%nat ->
    snap_left s = @nil nat ->
    snap_right s = List.cons a rs ->
    enc_tape_rel b s
      (leftof (enc_symbol b a) (map (enc_symbol b) rs))
| enc_rel_right : forall (a : nat) (ls : list nat),
    snap_head s = 0%nat ->
    snap_right s = @nil nat ->
    snap_left s = List.cons a ls ->
    enc_tape_rel b s
      (rightof (enc_symbol b a) (map (enc_symbol b) ls)).

Definition enc_state (b : nat) (s : snapshot)
    : option (Fin.t (S b)) :=
  Some (enc_symbol b (snap_state s)).

Lemma enc_tape_rel_refl : forall b s,
  enc_tape_rel b s (enc_tape b s).
Proof. intros. constructor. Qed.


Lemma enc_symbol_to_nat : forall b n,
  n < S b -> proj1_sig (Fin.to_nat (enc_symbol b n)) = n.
Proof. intros. apply fin_of_nat_to_nat. exact H. Qed.

Lemma current_enc_tape : forall b s,
  Undecidability.TM.TM.current (enc_tape b s) =
  Some (enc_symbol b (snap_head s)).
Proof. intros. reflexivity. Qed.

(* ---------------------------------------------------------------------
   4. 停机分支的单步
   --------------------------------------------------------------------- *)

Lemma step_ext_halt : forall (m : tm) (x : Input) (s : snapshot),
  bounded_snapshot (tm_input_bound m x) s ->
  is_final m (snap_state s) = true ->
  @TM_facts.step (ext_sigma (tm_input_bound m x)) 1 (ext_tm m x)
    (TM_facts.mk_mconfig (enc_state (ext_b m x) s)
       (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
          (enc_tape (ext_b m x) s) 0 (Vector.nil _))) =
  TM_facts.mk_mconfig None
    (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
       (enc_tape (ext_b m x) s) 0 (Vector.nil _)).
Proof.
  intros m x s Hbound Hfinal.
  destruct Hbound as [Hl [Hs [Hh Hr]]].
  assert (Hs' : snap_state s < S (ext_b m x)).
  { unfold tm_input_bound in Hs. exact Hs. }
  assert (Hh' : snap_head s < S (ext_b m x)).
  { unfold tm_input_bound in Hh. exact Hh. }
  unfold TM_facts.step.
  unfold ext_tm.
  simpl.
  rewrite (enc_symbol_to_nat (ext_b m x) (snap_state s) Hs').
  rewrite (enc_symbol_to_nat (ext_b m x) (snap_head s) Hh').
  rewrite Hfinal.
  simpl. reflexivity.
Qed.

Lemma step_ext_stuck : forall (m : tm) (x : Input) (s : snapshot),
  bounded_snapshot (tm_input_bound m x) s ->
  tm_step m s = None ->
  @TM_facts.step (ext_sigma (tm_input_bound m x)) 1 (ext_tm m x)
    (TM_facts.mk_mconfig (enc_state (ext_b m x) s)
       (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
          (enc_tape (ext_b m x) s) 0 (Vector.nil _))) =
  TM_facts.mk_mconfig None
    (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
       (enc_tape (ext_b m x) s) 0 (Vector.nil _)).
Proof.
  intros m x s Hbound Hnone.
  destruct Hbound as [Hl [Hs [Hh Hr]]].
  assert (Hs' : snap_state s < S (ext_b m x)).
  { unfold tm_input_bound in Hs. exact Hs. }
  assert (Hh' : snap_head s < S (ext_b m x)).
  { unfold tm_input_bound in Hh. exact Hh. }
  unfold tm_step in Hnone.
  destruct (is_final m (snap_state s)) eqn:Ef.
  - unfold TM_facts.step. unfold ext_tm. simpl.
    rewrite (enc_symbol_to_nat (ext_b m x) (snap_state s) Hs').
    rewrite (enc_symbol_to_nat (ext_b m x) (snap_head s) Hh').
    rewrite Ef. simpl. reflexivity.
  - destruct (find_instruction (tm_code m) (snap_state s) (snap_head s))
      as [i|] eqn:Ei.
    + destruct (ins_dir i); discriminate Hnone.
    + unfold TM_facts.step. unfold ext_tm. simpl.
      rewrite (enc_symbol_to_nat (ext_b m x) (snap_state s) Hs').
      rewrite (enc_symbol_to_nat (ext_b m x) (snap_head s) Hh').
      rewrite Ef. simpl. rewrite Ei. simpl. reflexivity.
Qed.

(* ---------------------------------------------------------------------
   5. 写/移分支：GoRight
   --------------------------------------------------------------------- *)

Lemma step_ext_go_right : forall (m : tm) (x : Input) (s : snapshot)
    (i : instruction),
  bounded_snapshot (tm_input_bound m x) s ->
  is_final m (snap_state s) = false ->
  find_instruction (tm_code m) (snap_state s) (snap_head s) = Some i ->
  ins_dir i = GoRight ->
  exists s' t',
    tm_step m s = Some s' /\
    @TM_facts.step (ext_sigma (tm_input_bound m x)) 1 (ext_tm m x)
      (TM_facts.mk_mconfig (enc_state (ext_b m x) s)
         (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
            (enc_tape (ext_b m x) s) 0 (Vector.nil _))) =
      TM_facts.mk_mconfig (enc_state (ext_b m x) s')
        (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
           t' 0 (Vector.nil _)) /\
    enc_tape_rel (ext_b m x) s' t'.
Proof.
  intros m x s i Hbound Hf Hfind Hdir.
  destruct Hbound as [Hl [Hs [Hh Hr]]].
  assert (Hs' : snap_state s < S (ext_b m x)).
  { unfold tm_input_bound in Hs. exact Hs. }
  assert (Hh' : snap_head s < S (ext_b m x)).
  { unfold tm_input_bound in Hh. exact Hh. }
  remember {| snap_state := ins_next i;
              snap_left := List.cons (ins_write i) (snap_left s);
              snap_head := match snap_right s with
                           | List.nil => 0%nat
                           | List.cons a _ => a
                           end;
              snap_right := match snap_right s with
                            | List.nil => @nil nat
                            | List.cons _ rest => rest
                            end;
              snap_base := snap_base s + 2 |} as s'.
  exists s'.
  assert (Hstep : tm_step m s = Some s').
  { unfold tm_step. rewrite Hf, Hfind, Hdir. subst s'. reflexivity. }
  subst s'.
  destruct (snap_right s) as [| a rs] eqn:Er.
  - exists (rightof (enc_symbol (ext_b m x) (ins_write i))
              (map (enc_symbol (ext_b m x)) (snap_left s))).
    split.
    + exact Hstep.
    + split.
      * unfold TM_facts.step. unfold ext_tm. simpl.
        rewrite (enc_symbol_to_nat (ext_b m x) (snap_state s) Hs').
        rewrite (enc_symbol_to_nat (ext_b m x) (snap_head s) Hh').
        rewrite Hf, Hfind, Hdir. simpl.
        unfold enc_tape. simpl.
        rewrite Er. simpl.
        unfold enc_state, enc_symbol. simpl.
        unfold TM_facts.doAct, TM_facts.tape_write, TM_facts.tape_move,
          TM_facts.tape_move_right, TM_facts.tape_move_right'.
        simpl. reflexivity.
      * apply enc_rel_right; reflexivity.
  - exists (midtape
              (List.cons (enc_symbol (ext_b m x) (ins_write i))
                (map (enc_symbol (ext_b m x)) (snap_left s)))
              (enc_symbol (ext_b m x) a)
              (map (enc_symbol (ext_b m x)) rs)).
    split.
    + exact Hstep.
    + split.
      * unfold TM_facts.step. unfold ext_tm. simpl.
        rewrite (enc_symbol_to_nat (ext_b m x) (snap_state s) Hs').
        rewrite (enc_symbol_to_nat (ext_b m x) (snap_head s) Hh').
        rewrite Hf, Hfind, Hdir. simpl.
        unfold enc_tape. simpl.
        rewrite Er. simpl.
        unfold enc_state, enc_symbol. simpl.
        unfold TM_facts.doAct, TM_facts.tape_write, TM_facts.tape_move,
          TM_facts.tape_move_right, TM_facts.tape_move_right'.
        simpl. reflexivity.
      * apply enc_rel_exact.
Qed.

(* ---------------------------------------------------------------------
   6. 写/移分支：GoLeft
   --------------------------------------------------------------------- *)

Lemma step_ext_go_left : forall (m : tm) (x : Input) (s : snapshot)
    (i : instruction),
  bounded_snapshot (tm_input_bound m x) s ->
  is_final m (snap_state s) = false ->
  find_instruction (tm_code m) (snap_state s) (snap_head s) = Some i ->
  ins_dir i = GoLeft ->
  exists s' t',
    tm_step m s = Some s' /\
    @TM_facts.step (ext_sigma (tm_input_bound m x)) 1 (ext_tm m x)
      (TM_facts.mk_mconfig (enc_state (ext_b m x) s)
         (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
            (enc_tape (ext_b m x) s) 0 (Vector.nil _))) =
      TM_facts.mk_mconfig (enc_state (ext_b m x) s')
        (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
           t' 0 (Vector.nil _)) /\
    enc_tape_rel (ext_b m x) s' t'.
Proof.
  intros m x s i Hbound Hf Hfind Hdir.
  destruct Hbound as [Hl [Hs [Hh Hr]]].
  assert (Hs' : snap_state s < S (ext_b m x)).
  { unfold tm_input_bound in Hs. exact Hs. }
  assert (Hh' : snap_head s < S (ext_b m x)).
  { unfold tm_input_bound in Hh. exact Hh. }
  remember {| snap_state := ins_next i;
              snap_left := match snap_left s with
                           | List.nil => @nil nat
                           | List.cons _ rest => rest
                           end;
              snap_head := match snap_left s with
                           | List.nil => 0%nat
                           | List.cons a _ => a
                           end;
              snap_right := List.cons (ins_write i) (snap_right s);
              snap_base := snap_base s - 2 |} as s'.
  exists s'.
  assert (Hstep : tm_step m s = Some s').
  { unfold tm_step. rewrite Hf, Hfind, Hdir. subst s'. reflexivity. }
  subst s'.
  destruct (snap_left s) as [| a ls] eqn:El.
  - exists (leftof (enc_symbol (ext_b m x) (ins_write i))
              (map (enc_symbol (ext_b m x)) (snap_right s))).
    split.
    + exact Hstep.
    + split.
      * unfold TM_facts.step. unfold ext_tm. simpl.
        rewrite (enc_symbol_to_nat (ext_b m x) (snap_state s) Hs').
        rewrite (enc_symbol_to_nat (ext_b m x) (snap_head s) Hh').
        rewrite Hf, Hfind, Hdir. simpl.
        unfold enc_tape. simpl.
        rewrite El. simpl.
        unfold enc_state, enc_symbol. simpl.
        unfold TM_facts.doAct, TM_facts.tape_write, TM_facts.tape_move,
          TM_facts.tape_move_left, TM_facts.tape_move_left'.
        simpl. reflexivity.
      * apply enc_rel_left; reflexivity.
  - exists (midtape
              (map (enc_symbol (ext_b m x)) ls)
              (enc_symbol (ext_b m x) a)
              (List.cons (enc_symbol (ext_b m x) (ins_write i))
                (map (enc_symbol (ext_b m x)) (snap_right s)))).
    split.
    + exact Hstep.
    + split.
      * unfold TM_facts.step. unfold ext_tm. simpl.
        rewrite (enc_symbol_to_nat (ext_b m x) (snap_state s) Hs').
        rewrite (enc_symbol_to_nat (ext_b m x) (snap_head s) Hh').
        rewrite Hf, Hfind, Hdir. simpl.
        unfold enc_tape. simpl.
        rewrite El. simpl.
        unfold enc_state, enc_symbol. simpl.
        unfold TM_facts.doAct, TM_facts.tape_write, TM_facts.tape_move,
          TM_facts.tape_move_left, TM_facts.tape_move_left'.
        simpl. reflexivity.
      * apply enc_rel_exact.
Qed.


(* ---------------------------------------------------------------------
   7. 合并单步模拟
   --------------------------------------------------------------------- *)

Lemma step_ext : forall (m : tm) (x : Input) (s : snapshot),
  bounded_snapshot (tm_input_bound m x) s ->
  (match tm_step m s with
   | Some s' =>
       exists t',
         @TM_facts.step (ext_sigma (tm_input_bound m x)) 1 (ext_tm m x)
           (TM_facts.mk_mconfig (enc_state (ext_b m x) s)
              (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
                 (enc_tape (ext_b m x) s) 0 (Vector.nil _))) =
           TM_facts.mk_mconfig (enc_state (ext_b m x) s')
             (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
                t' 0 (Vector.nil _)) /\
         enc_tape_rel (ext_b m x) s' t'
   | None =>
       @TM_facts.step (ext_sigma (tm_input_bound m x)) 1 (ext_tm m x)
         (TM_facts.mk_mconfig (enc_state (ext_b m x) s)
            (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
               (enc_tape (ext_b m x) s) 0 (Vector.nil _))) =
       TM_facts.mk_mconfig None
         (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
            (enc_tape (ext_b m x) s) 0 (Vector.nil _))
   end).
Proof.
  intros m x s Hbound.
  destruct (tm_step m s) as [s'|] eqn:E.
  - pose proof E as E0.
    unfold tm_step in E.
    destruct (is_final m (snap_state s)) eqn:Ef.
    + discriminate E.
    + destruct (find_instruction (tm_code m) (snap_state s) (snap_head s))
        as [i|] eqn:Ei.
      * destruct (ins_dir i) eqn:Ed.
        -- destruct (step_ext_go_left m x s i Hbound Ef Ei Ed)
             as [s'' [t' [Hstep [Hstep_eq Hrel]]]].
           assert (s'' = s') as Hs''
             by (rewrite Hstep in E0; injection E0; auto).
           subst s''. exists t'. split; assumption.
        -- destruct (step_ext_go_right m x s i Hbound Ef Ei Ed)
             as [s'' [t' [Hstep [Hstep_eq Hrel]]]].
           assert (s'' = s') as Hs''
             by (rewrite Hstep in E0; injection E0; auto).
           subst s''. exists t'. split; assumption.
      * discriminate E.
  - apply step_ext_stuck; [exact Hbound|exact E].
Qed.


(* ---------------------------------------------------------------------
   8. 边界带的 tape_write / tape_move 辅助等式
   --------------------------------------------------------------------- *)

Lemma tape_write_leftof : forall {Σ : Type} (a w : Σ) (rs : list Σ),
  TM_facts.tape_write (Undecidability.TM.TM.leftof a rs) (Some w) =
  Undecidability.TM.TM.midtape List.nil w (List.cons a rs).
Proof. intros. reflexivity. Qed.

Lemma tape_write_rightof : forall {Σ : Type} (a w : Σ) (ls : list Σ),
  TM_facts.tape_write (Undecidability.TM.TM.rightof a ls) (Some w) =
  Undecidability.TM.TM.midtape (List.cons a ls) w List.nil.
Proof. intros. reflexivity. Qed.

Lemma tape_move_left_leftof : forall {Σ : Type} (w a : Σ) (rs : list Σ),
  TM_facts.tape_move
    (Undecidability.TM.TM.midtape List.nil w (List.cons a rs))
    Undecidability.TM.TM.Lmove =
  Undecidability.TM.TM.leftof w (List.cons a rs).
Proof. intros. reflexivity. Qed.

Lemma tape_move_right_rightof : forall {Σ : Type} (w a : Σ) (ls : list Σ),
  TM_facts.tape_move
    (Undecidability.TM.TM.midtape (List.cons a ls) w List.nil)
    Undecidability.TM.TM.Rmove =
  Undecidability.TM.TM.rightof w (List.cons a ls).
Proof. intros. reflexivity. Qed.

Lemma tape_write_midtape : forall {Σ : Type} (ls : list Σ) (a w : Σ)
    (rs : list Σ),
  TM_facts.tape_write (Undecidability.TM.TM.midtape ls a rs) (Some w) =
  Undecidability.TM.TM.midtape ls w rs.
Proof. intros. reflexivity. Qed.

Lemma doAct_multi_one : forall {Σ : Type} (t : Undecidability.TM.TM.tape Σ)
    (c : option Σ) (m : Undecidability.TM.TM.move),
  TM_facts.doAct_multi
    (Vector.cons (Undecidability.TM.TM.tape Σ) t 0 (Vector.nil _))
    (Vector.cons (option Σ * Undecidability.TM.TM.move) (c, m) 0 (Vector.nil _)) =
  Vector.cons (Undecidability.TM.TM.tape Σ)
    (TM_facts.doAct t (c, m)) 0 (Vector.nil _).
Proof. intros. reflexivity. Qed.


(* ---------------------------------------------------------------------
   9. ext_trans 在边界空白（current = None）下的化简
   --------------------------------------------------------------------- *)

Lemma ext_trans_none : forall (m : tm) (b : nat) (qn : nat) (i : instruction),
  qn < S b ->
  is_final m qn = false ->
  find_instruction (tm_code m) qn 0%nat = Some i ->
  ext_trans m b
    (Some (fin_of_nat qn b),
     Vector.cons (option (Fin.t (S b))) None 0 (Vector.nil _)) =
  (Some (fin_of_nat (ins_next i) b),
   Vector.cons (option (Fin.t (S b)) * move)
     (Some (fin_of_nat (ins_write i) b),
      dir_of_direction (ins_dir i)) 0 (Vector.nil _)).
Proof.
  intros m b qn i Hqn Hf Hfind.
  unfold ext_trans. simpl.
  rewrite (fin_of_nat_to_nat qn b Hqn).
  rewrite Hf, Hfind. simpl. reflexivity.
Qed.

Lemma ext_trans_some : forall (m : tm) (b : nat) (qn a : nat)
    (i : instruction),
  qn < S b ->
  a < S b ->
  is_final m qn = false ->
  find_instruction (tm_code m) qn a = Some i ->
  ext_trans m b
    (Some (fin_of_nat qn b),
     Vector.cons (option (Fin.t (S b)))
       (Some (fin_of_nat a b)) 0 (Vector.nil _)) =
  (Some (fin_of_nat (ins_next i) b),
   Vector.cons (option (Fin.t (S b)) * move)
     (Some (fin_of_nat (ins_write i) b),
      dir_of_direction (ins_dir i)) 0 (Vector.nil _)).
Proof.
  intros m b qn a i Hqn Ha Hf Hfind.
  unfold ext_trans. simpl.
  rewrite (fin_of_nat_to_nat qn b Hqn).
  rewrite (fin_of_nat_to_nat a b Ha).
  rewrite Hf, Hfind. simpl. reflexivity.
Qed.


Lemma enc_tape_unfold : forall (b : nat) (s : snapshot),
  enc_tape b s =
  Undecidability.TM.TM.midtape
    (map (enc_symbol b) (snap_left s))
    (enc_symbol b (snap_head s))
    (map (enc_symbol b) (snap_right s)).
Proof. intros. reflexivity. Qed.

Lemma doAct_leftof_enc : forall (b : nat) (s : snapshot)
    (a w : nat) (rs : list nat) (d : Undecidability.TM.TM.move),
  snap_head s = 0%nat ->
  snap_left s = @nil nat ->
  snap_right s = List.cons a rs ->
  TM_facts.doAct
    (Undecidability.TM.TM.leftof (enc_symbol b a)
       (map (enc_symbol b) rs))
    (Some (enc_symbol b w), d) =
  TM_facts.doAct (enc_tape b s) (Some (enc_symbol b w), d).
Proof.
  intros b s a w rs d Hh Hl Hr.
  change
    (TM_facts.tape_move
       (TM_facts.tape_write
          (Undecidability.TM.TM.leftof (enc_symbol b a)
             (map (enc_symbol b) rs))
          (Some (enc_symbol b w))) d =
     TM_facts.tape_move
       (TM_facts.tape_write (enc_tape b s)
          (Some (enc_symbol b w))) d).
  rewrite enc_tape_unfold.
  rewrite Hh, Hl, Hr.
  rewrite tape_write_leftof.
  rewrite tape_write_midtape.
  simpl. reflexivity.
Qed.

Lemma doAct_rightof_enc : forall (b : nat) (s : snapshot)
    (a w : nat) (ls : list nat) (d : Undecidability.TM.TM.move),
  snap_head s = 0%nat ->
  snap_right s = @nil nat ->
  snap_left s = List.cons a ls ->
  TM_facts.doAct
    (Undecidability.TM.TM.rightof (enc_symbol b a)
       (map (enc_symbol b) ls))
    (Some (enc_symbol b w), d) =
  TM_facts.doAct (enc_tape b s) (Some (enc_symbol b w), d).
Proof.
  intros b s a w ls d Hh Hr Hl.
  change
    (TM_facts.tape_move
       (TM_facts.tape_write
          (Undecidability.TM.TM.rightof (enc_symbol b a)
             (map (enc_symbol b) ls))
          (Some (enc_symbol b w))) d =
     TM_facts.tape_move
       (TM_facts.tape_write (enc_tape b s)
          (Some (enc_symbol b w))) d).
  rewrite enc_tape_unfold.
  rewrite Hh, Hr, Hl.
  rewrite tape_write_rightof.
  rewrite tape_write_midtape.
  simpl. reflexivity.
Qed.


Lemma doAct_leftof_enc_fin : forall (b : nat) (s : snapshot)
    (a w : nat) (rs : list nat) (d : Undecidability.TM.TM.move),
  snap_head s = 0%nat ->
  snap_left s = @nil nat ->
  snap_right s = List.cons a rs ->
  TM_facts.doAct
    (Undecidability.TM.TM.leftof (fin_of_nat a b)
       (map (fun x => fin_of_nat x b) rs))
    (Some (fin_of_nat w b), d) =
  TM_facts.doAct (enc_tape b s) (Some (fin_of_nat w b), d).
Proof.
  intros b s a w rs d Hh Hl Hr.
  change
    (TM_facts.tape_move
       (TM_facts.tape_write
          (Undecidability.TM.TM.leftof (fin_of_nat a b)
             (map (fun x => fin_of_nat x b) rs))
          (Some (fin_of_nat w b))) d =
     TM_facts.tape_move
       (TM_facts.tape_write (enc_tape b s)
          (Some (fin_of_nat w b))) d).
  rewrite enc_tape_unfold.
  unfold enc_symbol.
  rewrite Hh, Hl, Hr.
  rewrite tape_write_leftof.
  rewrite tape_write_midtape.
  simpl. reflexivity.
Qed.

Lemma doAct_rightof_enc_fin : forall (b : nat) (s : snapshot)
    (a w : nat) (ls : list nat) (d : Undecidability.TM.TM.move),
  snap_head s = 0%nat ->
  snap_right s = @nil nat ->
  snap_left s = List.cons a ls ->
  TM_facts.doAct
    (Undecidability.TM.TM.rightof (fin_of_nat a b)
       (map (fun x => fin_of_nat x b) ls))
    (Some (fin_of_nat w b), d) =
  TM_facts.doAct (enc_tape b s) (Some (fin_of_nat w b), d).
Proof.
  intros b s a w ls d Hh Hr Hl.
  change
    (TM_facts.tape_move
       (TM_facts.tape_write
          (Undecidability.TM.TM.rightof (fin_of_nat a b)
             (map (fun x => fin_of_nat x b) ls))
          (Some (fin_of_nat w b))) d =
     TM_facts.tape_move
       (TM_facts.tape_write (enc_tape b s)
          (Some (fin_of_nat w b))) d).
  rewrite enc_tape_unfold.
  unfold enc_symbol.
  rewrite Hh, Hr, Hl.
  rewrite tape_write_rightof.
  rewrite tape_write_midtape.
  simpl. reflexivity.
Qed.

Lemma step_left_some : forall (m : tm) (x : Input) (s : snapshot)
    (a : nat) (rs : list nat) (i : instruction),
  bounded_snapshot (tm_input_bound m x) s ->
  snap_head s = 0%nat ->
  snap_left s = @nil nat ->
  snap_right s = List.cons a rs ->
  is_final m (snap_state s) = false ->
  find_instruction (tm_code m) (snap_state s) (snap_head s) = Some i ->
  @TM_facts.step (ext_sigma (tm_input_bound m x)) 1 (ext_tm m x)
    (TM_facts.mk_mconfig (enc_state (ext_b m x) s)
       (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
          (Undecidability.TM.TM.leftof (enc_symbol (ext_b m x) a)
             (map (enc_symbol (ext_b m x)) rs)) 0 (Vector.nil _))) =
  @TM_facts.step (ext_sigma (tm_input_bound m x)) 1 (ext_tm m x)
    (TM_facts.mk_mconfig (enc_state (ext_b m x) s)
       (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
          (enc_tape (ext_b m x) s) 0 (Vector.nil _))).
Proof.
  intros m x s a rs i Hbound Hh Hl Hr Hf Hfind.
  destruct Hbound as [Hlb [Hs [Hhb Hrb]]].
  assert (Hs' : snap_state s < S (ext_b m x)).
  { unfold tm_input_bound in Hs. exact Hs. }
  assert (Hfind0 : find_instruction (tm_code m) (snap_state s) 0 = Some i).
  { rewrite <- Hh. exact Hfind. }
  unfold TM_facts.step. unfold ext_tm. unfold ext_trans, enc_state, enc_symbol.
  simpl.
  rewrite (fin_of_nat_to_nat (snap_state s) (ext_b m x) Hs').
  rewrite Hh.
  rewrite Hf, Hfind0. simpl.
  transitivity
    (TM_facts.mk_mconfig
       (Some (fin_of_nat (ins_next i) (ext_b m x)))
       (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
          (TM_facts.doAct (enc_tape (ext_b m x) s)
             (Some (fin_of_nat (ins_write i) (ext_b m x)),
              dir_of_direction (ins_dir i))) 0 (Vector.nil _))).
  - apply (f_equal (fun t =>
      TM_facts.mk_mconfig
        (Some (fin_of_nat (ins_next i) (ext_b m x)))
        (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
           t 0 (Vector.nil _)))).
    apply (doAct_leftof_enc_fin (ext_b m x) s a (ins_write i) rs
             (dir_of_direction (ins_dir i)) Hh Hl Hr).
  - rewrite Hfind0. simpl. reflexivity.
Qed.

Lemma step_right_some : forall (m : tm) (x : Input) (s : snapshot)
    (a : nat) (ls : list nat) (i : instruction),
  bounded_snapshot (tm_input_bound m x) s ->
  snap_head s = 0%nat ->
  snap_right s = @nil nat ->
  snap_left s = List.cons a ls ->
  is_final m (snap_state s) = false ->
  find_instruction (tm_code m) (snap_state s) (snap_head s) = Some i ->
  @TM_facts.step (ext_sigma (tm_input_bound m x)) 1 (ext_tm m x)
    (TM_facts.mk_mconfig (enc_state (ext_b m x) s)
       (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
          (Undecidability.TM.TM.rightof (enc_symbol (ext_b m x) a)
             (map (enc_symbol (ext_b m x)) ls)) 0 (Vector.nil _))) =
  @TM_facts.step (ext_sigma (tm_input_bound m x)) 1 (ext_tm m x)
    (TM_facts.mk_mconfig (enc_state (ext_b m x) s)
       (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
          (enc_tape (ext_b m x) s) 0 (Vector.nil _))).
Proof.
  intros m x s a ls i Hbound Hh Hr Hl Hf Hfind.
  destruct Hbound as [Hlb [Hs [Hhb Hrb]]].
  assert (Hs' : snap_state s < S (ext_b m x)).
  { unfold tm_input_bound in Hs. exact Hs. }
  assert (Hfind0 : find_instruction (tm_code m) (snap_state s) 0 = Some i).
  { rewrite <- Hh. exact Hfind. }
  unfold TM_facts.step. unfold ext_tm. unfold ext_trans, enc_state, enc_symbol.
  simpl.
  rewrite (fin_of_nat_to_nat (snap_state s) (ext_b m x) Hs').
  rewrite Hh.
  rewrite Hf, Hfind0. simpl.
  transitivity
    (TM_facts.mk_mconfig
       (Some (fin_of_nat (ins_next i) (ext_b m x)))
       (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
          (TM_facts.doAct (enc_tape (ext_b m x) s)
             (Some (fin_of_nat (ins_write i) (ext_b m x)),
              dir_of_direction (ins_dir i))) 0 (Vector.nil _))).
  - apply (f_equal (fun t =>
      TM_facts.mk_mconfig
        (Some (fin_of_nat (ins_next i) (ext_b m x)))
        (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
           t 0 (Vector.nil _)))).
    apply (doAct_rightof_enc_fin (ext_b m x) s a (ins_write i) ls
             (dir_of_direction (ins_dir i)) Hh Hr Hl).
  - rewrite Hfind0. simpl. reflexivity.
Qed.

Lemma ext_trans_none_halt : forall (m : tm) (b : nat) (qn : nat),
  qn < S b ->
  (is_final m qn = true \/
   find_instruction (tm_code m) qn 0%nat = None) ->
  ext_trans m b
    (Some (fin_of_nat qn b),
     Vector.cons (option (Fin.t (S b))) None 0 (Vector.nil _)) =
  (None,
   Vector.cons (option (Fin.t (S b)) * move)
     (None, Nmove) 0 (Vector.nil _)).
Proof.
  intros m b qn Hqn Hstop.
  unfold ext_trans. simpl.
  rewrite (fin_of_nat_to_nat qn b Hqn).
  destruct Hstop as [Hfinal | Hnone].
  - rewrite Hfinal. reflexivity.
  - destruct (is_final m qn) eqn:Ef.
    + reflexivity.
    + rewrite Hnone. reflexivity.
Qed.


Lemma current_leftof : forall {Σ : Type} (a : Σ) (rs : list Σ),
  Undecidability.TM.TM.current (Undecidability.TM.TM.leftof a rs) = None.
Proof. intros. reflexivity. Qed.

Lemma current_rightof : forall {Σ : Type} (a : Σ) (ls : list Σ),
  Undecidability.TM.TM.current (Undecidability.TM.TM.rightof a ls) = None.
Proof. intros. reflexivity. Qed.



Lemma current_chars_one : forall {Σ : Type}
    (t : Undecidability.TM.TM.tape Σ),
  TM_facts.current_chars
    (Vector.cons (Undecidability.TM.TM.tape Σ) t 0 (Vector.nil _)) =
  Vector.cons (option Σ) (Undecidability.TM.TM.current t) 0 (Vector.nil _).
Proof. intros. reflexivity. Qed.



Lemma step_mk_mconfig : forall (m : tm) (x : Input)
    (q : option (Fin.t (S (ext_b m x))))
    (t : Undecidability.TM.TM.tape (Fin.t (S (ext_b m x)))),
  @TM_facts.step (ext_sigma (tm_input_bound m x)) 1 (ext_tm m x)
    (TM_facts.mk_mconfig q
       (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
          t 0 (Vector.nil _))) =
  (let '(news, actions) :=
     Undecidability.TM.TM.trans (ext_tm m x)
       (q, Vector.cons (option (Fin.t (S (ext_b m x))))
             (Undecidability.TM.TM.current t) 0 (Vector.nil _)) in
   TM_facts.mk_mconfig news
     (TM_facts.doAct_multi
        (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
           t 0 (Vector.nil _)) actions)).
Proof. intros. reflexivity. Qed.

Lemma step_stuck_of_trans : forall (m : tm) (x : Input)
    (q : option (Fin.t (S (ext_b m x))))
    (t : Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
    (actions : Vector.t
       (option (Fin.t (S (ext_b m x))) * Undecidability.TM.TM.move) 1),
  Undecidability.TM.TM.trans (ext_tm m x)
    (q, Vector.cons (option (Fin.t (S (ext_b m x))))
          (Undecidability.TM.TM.current t) 0 (Vector.nil _)) =
  (None, actions) ->
  actions = Vector.cons
    (option (Fin.t (S (ext_b m x))) * Undecidability.TM.TM.move)
    (None, Undecidability.TM.TM.Nmove) 0 (Vector.nil _) ->
  @TM_facts.step (ext_sigma (tm_input_bound m x)) 1 (ext_tm m x)
    (TM_facts.mk_mconfig q
       (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
          t 0 (Vector.nil _))) =
  TM_facts.mk_mconfig None
    (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
       t 0 (Vector.nil _)).
Proof.
  intros m x q t actions Htrans Hactions.
  rewrite step_mk_mconfig.
  rewrite Htrans. simpl.
  rewrite Hactions. simpl.
  unfold TM_facts.doAct. simpl. reflexivity.
Qed.

Lemma step_stuck_left : forall (m : tm) (x : Input) (s : snapshot)
    (a : nat) (rs : list nat),
  bounded_snapshot (tm_input_bound m x) s ->
  snap_head s = 0%nat ->
  snap_left s = @nil nat ->
  snap_right s = List.cons a rs ->
  tm_step m s = None ->
  @TM_facts.step (ext_sigma (tm_input_bound m x)) 1 (ext_tm m x)
    (TM_facts.mk_mconfig (enc_state (ext_b m x) s)
       (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
          (Undecidability.TM.TM.leftof (enc_symbol (ext_b m x) a)
             (map (enc_symbol (ext_b m x)) rs)) 0 (Vector.nil _))) =
  TM_facts.mk_mconfig None
    (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
       (Undecidability.TM.TM.leftof (enc_symbol (ext_b m x) a)
          (map (enc_symbol (ext_b m x)) rs)) 0 (Vector.nil _)).
Proof.
  intros m x s a rs Hbound Hh Hl Hr Hnone.
  destruct Hbound as [Hlb [Hs [Hhb Hrb]]].
  assert (Hs' : snap_state s < S (ext_b m x)).
  { unfold tm_input_bound in Hs. exact Hs. }
  assert (Hstop : is_final m (snap_state s) = true \/
                  find_instruction (tm_code m) (snap_state s) 0 = None).
  { unfold tm_step in Hnone.
    destruct (is_final m (snap_state s)) eqn:Ef; [left; reflexivity|right].
    destruct (find_instruction (tm_code m) (snap_state s) (snap_head s))
      as [i|] eqn:Ei.
    - destruct (ins_dir i); discriminate Hnone.
    - rewrite <- Hh. exact Ei. }
  assert (Htrans : Undecidability.TM.TM.trans (ext_tm m x)
    (enc_state (ext_b m x) s,
     Vector.cons (option (Fin.t (S (ext_b m x))))
       (Undecidability.TM.TM.current
          (Undecidability.TM.TM.leftof (enc_symbol (ext_b m x) a)
             (map (enc_symbol (ext_b m x)) rs))) 0 (Vector.nil _)) =
    (None,
     Vector.cons (option (Fin.t (S (ext_b m x))) * Undecidability.TM.TM.move)
       (None, Undecidability.TM.TM.Nmove) 0 (Vector.nil _))).
  { rewrite current_leftof.
    unfold ext_tm, ext_trans, enc_state, enc_symbol. simpl.
    rewrite (fin_of_nat_to_nat (snap_state s) (ext_b m x) Hs').
    destruct Hstop as [Hfinal | Hnonei].
    - rewrite Hfinal. reflexivity.
    - destruct (is_final m (snap_state s)) eqn:Ef; [reflexivity|].
      rewrite Hnonei. reflexivity. }
  eapply step_stuck_of_trans; [exact Htrans | reflexivity].
Qed.

Lemma step_stuck_right : forall (m : tm) (x : Input) (s : snapshot)
    (a : nat) (ls : list nat),
  bounded_snapshot (tm_input_bound m x) s ->
  snap_head s = 0%nat ->
  snap_right s = @nil nat ->
  snap_left s = List.cons a ls ->
  tm_step m s = None ->
  @TM_facts.step (ext_sigma (tm_input_bound m x)) 1 (ext_tm m x)
    (TM_facts.mk_mconfig (enc_state (ext_b m x) s)
       (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
          (Undecidability.TM.TM.rightof (enc_symbol (ext_b m x) a)
             (map (enc_symbol (ext_b m x)) ls)) 0 (Vector.nil _))) =
  TM_facts.mk_mconfig None
    (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
       (Undecidability.TM.TM.rightof (enc_symbol (ext_b m x) a)
          (map (enc_symbol (ext_b m x)) ls)) 0 (Vector.nil _)).
Proof.
  intros m x s a ls Hbound Hh Hr Hl Hnone.
  destruct Hbound as [Hlb [Hs [Hhb Hrb]]].
  assert (Hs' : snap_state s < S (ext_b m x)).
  { unfold tm_input_bound in Hs. exact Hs. }
  assert (Hstop : is_final m (snap_state s) = true \/
                  find_instruction (tm_code m) (snap_state s) 0 = None).
  { unfold tm_step in Hnone.
    destruct (is_final m (snap_state s)) eqn:Ef; [left; reflexivity|right].
    destruct (find_instruction (tm_code m) (snap_state s) (snap_head s))
      as [i|] eqn:Ei.
    - destruct (ins_dir i); discriminate Hnone.
    - rewrite <- Hh. exact Ei. }
  assert (Htrans : Undecidability.TM.TM.trans (ext_tm m x)
    (enc_state (ext_b m x) s,
     Vector.cons (option (Fin.t (S (ext_b m x))))
       (Undecidability.TM.TM.current
          (Undecidability.TM.TM.rightof (enc_symbol (ext_b m x) a)
             (map (enc_symbol (ext_b m x)) ls))) 0 (Vector.nil _)) =
    (None,
     Vector.cons (option (Fin.t (S (ext_b m x))) * Undecidability.TM.TM.move)
       (None, Undecidability.TM.TM.Nmove) 0 (Vector.nil _))).
  { rewrite current_rightof.
    unfold ext_tm, ext_trans, enc_state, enc_symbol. simpl.
    rewrite (fin_of_nat_to_nat (snap_state s) (ext_b m x) Hs').
    destruct Hstop as [Hfinal | Hnonei].
    - rewrite Hfinal. reflexivity.
    - destruct (is_final m (snap_state s)) eqn:Ef; [reflexivity|].
      rewrite Hnonei. reflexivity. }
  eapply step_stuck_of_trans; [exact Htrans | reflexivity].
Qed.

Lemma step_ext_stuck_rel : forall (m : tm) (x : Input) (s : snapshot)
    (t : Undecidability.TM.TM.tape (Fin.t (S (ext_b m x)))),
  bounded_snapshot (tm_input_bound m x) s ->
  enc_tape_rel (ext_b m x) s t ->
  tm_step m s = None ->
  @TM_facts.step (ext_sigma (tm_input_bound m x)) 1 (ext_tm m x)
    (TM_facts.mk_mconfig (enc_state (ext_b m x) s)
       (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
          t 0 (Vector.nil _))) =
  TM_facts.mk_mconfig None
    (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
       t 0 (Vector.nil _)).
Proof.
  intros m x s t Hbound Hrel Hnone.
  destruct Hrel.
  - apply step_ext_stuck; assumption.
  - eapply step_stuck_left; eassumption.
  - eapply step_stuck_right; eassumption.
Qed.

Lemma step_ext_rel : forall (m : tm) (x : Input) (s : snapshot)
    (t : Undecidability.TM.TM.tape (Fin.t (S (ext_b m x)))),
  bounded_snapshot (tm_input_bound m x) s ->
  enc_tape_rel (ext_b m x) s t ->
  (match tm_step m s with
   | Some s' =>
       exists t',
         @TM_facts.step (ext_sigma (tm_input_bound m x)) 1 (ext_tm m x)
           (TM_facts.mk_mconfig (enc_state (ext_b m x) s)
              (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
                 t 0 (Vector.nil _))) =
           TM_facts.mk_mconfig (enc_state (ext_b m x) s')
             (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
                t' 0 (Vector.nil _)) /\
         enc_tape_rel (ext_b m x) s' t'
   | None =>
       @TM_facts.step (ext_sigma (tm_input_bound m x)) 1 (ext_tm m x)
         (TM_facts.mk_mconfig (enc_state (ext_b m x) s)
            (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
               t 0 (Vector.nil _))) =
       TM_facts.mk_mconfig None
         (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
            t 0 (Vector.nil _))
   end).
Proof.
  intros m x s t Hbound Hrel.
  destruct Hrel as [| a rs Hh Hl Hr | a ls Hh Hr Hl].
  - apply step_ext. exact Hbound.
  - destruct (tm_step m s) as [s'|] eqn:E.
    + pose proof (step_ext m x s Hbound) as Hex.
      rewrite E in Hex. destruct Hex as [t' [Hstep Hrel']].
      exists t'. split.
      * unfold tm_step in E.
        destruct (is_final m (snap_state s)) eqn:Ef; [discriminate E|].
        destruct (find_instruction (tm_code m) (snap_state s) (snap_head s))
          as [i|] eqn:Ei; [|discriminate E].
        rewrite (step_left_some m x s a rs i Hbound Hh Hl Hr Ef Ei).
        exact Hstep.
      * exact Hrel'.
    + eapply step_ext_stuck_rel.
      * exact Hbound.
      * apply enc_rel_left; assumption.
      * exact E.
  - destruct (tm_step m s) as [s'|] eqn:E.
    + pose proof (step_ext m x s Hbound) as Hex.
      rewrite E in Hex. destruct Hex as [t' [Hstep Hrel']].
      exists t'. split.
      * unfold tm_step in E.
        destruct (is_final m (snap_state s)) eqn:Ef; [discriminate E|].
        destruct (find_instruction (tm_code m) (snap_state s) (snap_head s))
          as [i|] eqn:Ei; [|discriminate E].
        rewrite (step_right_some m x s a ls i Hbound Hh Hr Hl Ef Ei).
        exact Hstep.
      * exact Hrel'.
    + eapply step_ext_stuck_rel.
      * exact Hbound.
      * apply enc_rel_right; assumption.
      * exact E.
Qed.

Lemma bounded_snapshot_step : forall (m : tm) (x : Input)
    (s s' : snapshot),
  bounded_snapshot (tm_input_bound m x) s ->
  tm_step m s = Some s' ->
  bounded_snapshot (tm_input_bound m x) s'.
Proof.
  intros m x s s' Hbound Hstep.
  destruct Hbound as [Hl [Hs [Hh Hr]]].
  unfold tm_step in Hstep.
  destruct (is_final m (snap_state s)) eqn:Ef; [discriminate Hstep|].
  destruct (find_instruction (tm_code m) (snap_state s) (snap_head s))
    as [i|] eqn:Ei; [|discriminate Hstep].
  destruct (find_instruction_sound (tm_code m) (snap_state s)
              (snap_head s) i Ei) as [Hin _].
  assert (Hnext : ins_next i < tm_input_bound m x).
  { apply Nat.lt_trans with (tm_bound m).
    - apply instruction_next_lt_bound. exact Hin.
    - apply tm_bound_lt_input_bound. }
  assert (Hwrite : ins_write i < tm_input_bound m x).
  { apply Nat.lt_trans with (tm_bound m).
    - apply instruction_write_lt_bound. exact Hin.
    - apply tm_bound_lt_input_bound. }
  destruct (ins_dir i) eqn:Ed.
  - (* GoLeft *)
    inversion Hstep; subst s'. simpl.
    split.
    + destruct (snap_left s) as [| a ls] eqn:El.
      * apply bounded_list_nil.
      * apply bounded_list_tl in Hl. exact Hl.
    + split; [exact Hnext|].
      split.
      * destruct (snap_left s) as [| a ls] eqn:El.
        -- apply Nat.lt_0_succ.
        -- apply Hl. left. reflexivity.
      * apply bounded_list_cons; [exact Hwrite|exact Hr].
  - (* GoRight *)
    inversion Hstep; subst s'. simpl.
    split.
    + apply bounded_list_cons; [exact Hwrite|exact Hl].
    + split; [exact Hnext|].
      split.
      * destruct (snap_right s) as [| a rs] eqn:Er.
        -- apply Nat.lt_0_succ.
        -- apply Hr. left. reflexivity.
      * destruct (snap_right s) as [| a rs] eqn:Er.
        -- apply bounded_list_nil.
        -- apply bounded_list_tl in Hr. exact Hr.
Qed.

Lemma bounded_snapshot_steps : forall (m : tm) (x : Input)
    (s s' : snapshot),
  bounded_snapshot (tm_input_bound m x) s ->
  tm_steps m s s' ->
  bounded_snapshot (tm_input_bound m x) s'.
Proof.
  intros m x s s' Hb Hsteps. induction Hsteps as [s0 | s0 s1 s2 Hstep Hrest IH].
  - exact Hb.
  - apply IH. eapply bounded_snapshot_step; eassumption.
Qed.

Lemma step_to_trans : forall (m : tm) (x : Input)
    (q q' : option (Fin.t (S (ext_b m x))))
    (t t' : Undecidability.TM.TM.tape (Fin.t (S (ext_b m x)))),
  @TM_facts.step (ext_sigma (tm_input_bound m x)) 1 (ext_tm m x)
    (TM_facts.mk_mconfig q
       (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
          t 0 (Vector.nil _))) =
  TM_facts.mk_mconfig q'
    (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
       t' 0 (Vector.nil _)) ->
  exists actions,
    Undecidability.TM.TM.trans (ext_tm m x)
      (q, Vector.cons (option (Fin.t (S (ext_b m x))))
            (Undecidability.TM.TM.current t) 0 (Vector.nil _)) =
    (q', actions) /\
    TM_facts.doAct_multi
      (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
         t 0 (Vector.nil _)) actions =
    Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
      t' 0 (Vector.nil _) /\
    True.
Proof.
  intros m x q q' t t' Hstep.
  rewrite step_mk_mconfig in Hstep.
  destruct (Undecidability.TM.TM.trans (ext_tm m x)
    (q, Vector.cons (option (Fin.t (S (ext_b m x))))
          (Undecidability.TM.TM.current t) 0 (Vector.nil _)))
    as [q'' actions] eqn:E.
  simpl in Hstep.
  injection Hstep as Hq Ht.
  subst q''.
  exists actions. split; [reflexivity|].
  split.
  - simpl. simpl in Ht. exact Ht.
  - exact I.
Qed.


Lemma doAct_eq_mv_wr : forall {Σ : Type}
    (t : Undecidability.TM.TM.tape Σ) (c : option Σ)
    (m : Undecidability.TM.TM.move),
  TM_facts.doAct t (c, m) =
  Undecidability.TM.TM.mv m (Undecidability.TM.TM.wr c t).
Proof.
  intros Σ t c m.
  destruct t, c, m; reflexivity.
Qed.

Lemma map2_mvwr_doAct : forall {Σ : Type}
    (t : Undecidability.TM.TM.tape Σ)
    (actions : Vector.t
       (option Σ * Undecidability.TM.TM.move) 1),
  Vector.map2
    (fun (tp : Undecidability.TM.TM.tape Σ) '(c, m) =>
       Undecidability.TM.TM.mv m (Undecidability.TM.TM.wr c tp))
    (Vector.cons (Undecidability.TM.TM.tape Σ) t 0 (Vector.nil _))
    actions =
  TM_facts.doAct_multi
    (Vector.cons (Undecidability.TM.TM.tape Σ) t 0 (Vector.nil _))
    actions.
Proof.
  intros Σ t actions.
  unfold TM_facts.doAct_multi.
  apply TM_facts.Vector_map2_ext.
  intros tp [c m].
  symmetry. apply doAct_eq_mv_wr.
Qed.


Lemma map2_mvwr_doAct_fin : forall (m : tm) (x : Input)
    (t : Undecidability.TM.TM.tape (ext_sigma (tm_input_bound m x)))
    (actions : Vector.t
       (option (ext_sigma (tm_input_bound m x)) *
        Undecidability.TM.TM.move) 1),
  Vector.map2
    (fun (tp : Undecidability.TM.TM.tape (ext_sigma (tm_input_bound m x)))
         '(c, m0) =>
       Undecidability.TM.TM.mv m0 (Undecidability.TM.TM.wr c tp))
    (Vector.cons
       (Undecidability.TM.TM.tape (ext_sigma (tm_input_bound m x)))
       t 0 (Vector.nil _)) actions =
  TM_facts.doAct_multi
    (Vector.cons
       (Undecidability.TM.TM.tape (ext_sigma (tm_input_bound m x)))
       t 0 (Vector.nil _)) actions.
Proof.
  intros m x t actions.
  unfold TM_facts.doAct_multi.
  apply TM_facts.Vector_map2_ext.
  intros tp [c m0].
  symmetry. apply doAct_eq_mv_wr.
Qed.


Lemma project_halts_implies_loop : forall (m : tm) (x : Input)
    (s : snapshot)
    (t : Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
    (s' : snapshot),
  bounded_snapshot (tm_input_bound m x) s ->
  enc_tape_rel (ext_b m x) s t ->
  tm_steps m s s' ->
  tm_step m s' = None ->
  exists k t_final,
    @TM_facts.loopM (ext_sigma (tm_input_bound m x)) 1 (ext_tm m x)
      (TM_facts.mk_mconfig (enc_state (ext_b m x) s)
         (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
            t 0 (Vector.nil _))) k =
    Some (TM_facts.mk_mconfig None
      (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
         t_final 0 (Vector.nil _))).
Proof.
  intros m x s t s' Hbound Hrel Hsteps.
  revert t Hbound Hrel.
  induction Hsteps as [s0 | s0 s1 s2 Hstep Hrest IH];
    intros t Hbound Hrel Hstuck.
  - pose proof (step_ext_rel m x s0 t Hbound Hrel) as Hext.
    rewrite Hstuck in Hext.
    exists 1, t.
    unfold TM_facts.loopM.
    erewrite loop_step; [|reflexivity].
    rewrite Hext.
    apply loop_0. reflexivity.
  - pose proof (step_ext_rel m x s0 t Hbound Hrel) as Hext.
    rewrite Hstep in Hext.
    destruct Hext as [t1 [Hstep_ext Hrel1]].
    assert (Hb1 : bounded_snapshot (tm_input_bound m x) s1).
    { eapply bounded_snapshot_step; eassumption. }
    destruct (IH t1 Hb1 Hrel1 Hstuck) as [k [t_final Hloop]].
    unfold TM_facts.loopM in Hloop.
    exists (S k), t_final.
    unfold TM_facts.loopM.
    erewrite loop_step; [|reflexivity].
    rewrite Hstep_ext.
    exact Hloop.
Qed.

Lemma project_halts_implies_eval : forall (m : tm) (x : Input)
    (s : snapshot)
    (t : Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
    (s' : snapshot),
  bounded_snapshot (tm_input_bound m x) s ->
  enc_tape_rel (ext_b m x) s t ->
  tm_steps m s s' ->
  tm_step m s' = None ->
  exists q' t',
    Undecidability.TM.TM.eval (ext_tm m x)
      (enc_state (ext_b m x) s)
      (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
         t 0 (Vector.nil _)) q' t'.
Proof.
  intros m x s t s' Hbound Hrel Hsteps Hstuck.
  destruct (project_halts_implies_loop m x s t s'
              Hbound Hrel Hsteps Hstuck) as [k [t_final Hloop]].
  exists None.
  exists (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x)))) t_final 0 (Vector.nil _)).
  apply Undecidability.TM.Util.TM_facts.TM_eval_iff.
  exists k. exact Hloop.
Qed.

Theorem tm_halts_implies_HaltsTM : forall (m : tm) (x : Input),
  tm_halts m (tm_initial m x) ->
  HaltsTM (ext_tm m x)
    (Vector.cons (Undecidability.TM.TM.tape
       (Fin.t (tm_input_bound m x)))
       (enc_tape (ext_b m x) (tm_initial m x)) 0 (Vector.nil _)).
Proof.
  intros m x Hhalt.
  destruct Hhalt as [s' [Hsteps Hstuck]].
  destruct (project_halts_implies_eval m x (tm_initial m x)
    (enc_tape (ext_b m x) (tm_initial m x)) s'
    (bounded_snapshot_initial m x) (enc_rel_exact (ext_b m x) (tm_initial m x))
    Hsteps Hstuck) as [q' [t' Heval]].
  exists q', t'.
  change (Undecidability.TM.TM.eval (ext_tm m x)
    (Undecidability.TM.TM.start (ext_tm m x))
    (Vector.cons (Undecidability.TM.TM.tape
       (Fin.t (tm_input_bound m x)))
       (enc_tape (ext_b m x) (tm_initial m x)) 0 (Vector.nil _)) q' t').
  exact Heval.
Qed.


Lemma loop_zero_false : forall (A : Type) (f : A -> A) (p : A -> bool) (a : A),
  p a = false ->
  Undecidability.TM.Util.Prelim.loop f p a 0 = None.
Proof.
  intros A f p a H. cbn. rewrite H. reflexivity.
Qed.

Lemma loopM_zero_false : forall (m : tm) (x : Input) (s : snapshot)
    (t : Undecidability.TM.TM.tape (Fin.t (S (ext_b m x)))),
  Undecidability.TM.TM.halt (ext_tm m x)
    (enc_state (ext_b m x) s) = false ->
  TM_facts.loopM (M := ext_tm m x)
    (TM_facts.mk_mconfig (enc_state (ext_b m x) s)
       (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
          t 0 (Vector.nil _))) 0 = None.
Proof.
  intros m x s t Hhalt.
  unfold TM_facts.loopM. unfold TM_facts.haltConf.
  cbn. reflexivity.
Qed.




Lemma loop_halts_implies_project : forall (m : tm) (x : Input)
    (s : snapshot)
    (t : Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
    (k : nat)
    (tf : Vector.t (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x)))) 1),
  bounded_snapshot (tm_input_bound m x) s ->
  enc_tape_rel (ext_b m x) s t ->
  TM_facts.loopM (M := ext_tm m x)
    (TM_facts.mk_mconfig (enc_state (ext_b m x) s)
       (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
          t 0 (Vector.nil _))) k =
  Some (TM_facts.mk_mconfig None tf) ->
  exists s', tm_steps m s s' /\ tm_step m s' = None.
Proof.
  intros m x s t k tf.
  revert s t.
  induction k as [| k IH]; intros s t Hbound Hrel Hloop.
  - assert (Hhalt : Undecidability.TM.TM.halt (ext_tm m x)
        (enc_state (ext_b m x) s) = false) by reflexivity.
    rewrite (loopM_zero_false m x s t Hhalt) in Hloop.
    inversion Hloop.
  - destruct (tm_step m s) as [s1|] eqn:E.
    + pose proof (step_ext_rel m x s t Hbound Hrel) as Hext.
      rewrite E in Hext.
      destruct Hext as [t1 [Hstep_ext Hrel1]].
      unfold TM_facts.loopM in Hloop.
      erewrite loop_step in Hloop; [|reflexivity].
      rewrite Hstep_ext in Hloop.
      assert (Hb1 : bounded_snapshot (tm_input_bound m x) s1).
      { eapply bounded_snapshot_step; eassumption. }
      destruct (IH s1 t1 Hb1 Hrel1 Hloop) as [s' [Hsteps Hnone]].
      exists s'. split.
      * eapply TMStepsStep; eassumption.
      * exact Hnone.
    + exists s. split; [constructor|exact E].
Qed.

Lemma ext_halt_none : forall (m : tm) (x : Input)
    (q : option (Fin.t (S (ext_b m x)))),
  Undecidability.TM.TM.halt (ext_tm m x) q = true -> q = None.
Proof.
  intros m x q H.
  destruct q; [simpl in H; discriminate|reflexivity].
Qed.

Theorem HaltsTM_implies_tm_halts : forall (m : tm) (x : Input),
  HaltsTM (ext_tm m x)
    (Vector.cons (Undecidability.TM.TM.tape
       (Fin.t (tm_input_bound m x)))
       (enc_tape (ext_b m x) (tm_initial m x)) 0 (Vector.nil _)) ->
  tm_halts m (tm_initial m x).
Proof.
  intros m x H.
  destruct H as [q' [tf Heval]].
  apply Undecidability.TM.Util.TM_facts.TM_eval_iff in Heval.
  destruct Heval as [k Hloop].
  unfold TM_facts.loopM in Hloop.
  pose proof (loop_fulfills Hloop) as Hhalt.
  unfold TM_facts.haltConf in Hhalt.
  assert (Hq : q' = None) by (eapply ext_halt_none; exact Hhalt).
  subst q'.
  change (TM_facts.loopM (M := ext_tm m x)
    (TM_facts.mk_mconfig (enc_state (ext_b m x) (tm_initial m x))
       (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
          (enc_tape (ext_b m x) (tm_initial m x)) 0 (Vector.nil _))) k =
    Some (TM_facts.mk_mconfig None tf)) in Hloop.
  destruct (loop_halts_implies_project m x (tm_initial m x)
    (enc_tape (ext_b m x) (tm_initial m x)) k tf
    (bounded_snapshot_initial m x)
    (enc_rel_exact (ext_b m x) (tm_initial m x)) Hloop)
    as [s' [Hsteps Hnone]].
  exists s'. split; assumption.
Qed.

Theorem tm_halts_iff_HaltsTM : forall (m : tm) (x : Input),
  tm_halts m (tm_initial m x) <->
  HaltsTM (ext_tm m x)
    (Vector.cons (Undecidability.TM.TM.tape
       (Fin.t (tm_input_bound m x)))
       (enc_tape (ext_b m x) (tm_initial m x)) 0 (Vector.nil _)).
Proof.
  intros m x. split.
  - apply tm_halts_implies_HaltsTM.
  - apply HaltsTM_implies_tm_halts.
Qed.

(* ---------------------------------------------------------------------
   10. 输出保持：external TM 的最终磁带投影回项目 snapshot
   --------------------------------------------------------------------- *)

Definition proj_symbol (b : nat) (z : Fin.t (S b)) : nat :=
  proj1_sig (Fin.to_nat z).

Definition proj_tape (b : nat)
    (t : Undecidability.TM.TM.tape (Fin.t (S b))) : Output :=
  match t with
  | midtape ls a rs =>
      (rev (map (proj_symbol b) ls) ++
       (proj_symbol b a :: map (proj_symbol b) rs))%list
  | leftof a rs =>
      (0%nat :: proj_symbol b a :: map (proj_symbol b) rs)%list
  | rightof a ls =>
      (rev (map (proj_symbol b) ls) ++ [proj_symbol b a; 0%nat])%list
  | niltape => (0%nat :: nil)%list
  end.

Lemma proj_symbol_enc : forall b n,
  n < S b -> proj_symbol b (enc_symbol b n) = n.
Proof.
  intros b n H. unfold proj_symbol, enc_symbol.
  apply fin_of_nat_to_nat. exact H.
Qed.

Lemma bounded_list_rev : forall n l,
  bounded_list n l -> bounded_list n (rev l).
Proof.
  intros n l H a Hin. apply H. apply in_rev. exact Hin.
Qed.

Lemma map_proj_enc : forall b l,
  bounded_list (S b) l ->
  map (proj_symbol b) (map (enc_symbol b) l) = l.
Proof.
  intros b l H. induction l as [| a l IH]; simpl.
  - reflexivity.
  - f_equal.
    + apply proj_symbol_enc. apply H. left. reflexivity.
    + apply IH. intros x Hx. apply H. right. exact Hx.
Qed.

Lemma rev_map_proj_enc : forall b l,
  bounded_list (S b) l ->
  rev (map (proj_symbol b) (map (enc_symbol b) l)) = rev l.
Proof.
  intros b l H.
  rewrite <- map_rev.
  rewrite <- (map_rev (enc_symbol b)).
  apply map_proj_enc.
  apply bounded_list_rev. exact H.
Qed.

Lemma enc_tape_rel_output : forall b s t,
  bounded_snapshot (S b) s ->
  enc_tape_rel b s t ->
  proj_tape b t = tape_output s.
Proof.
  intros b s t Hb Hrel.
  destruct Hrel as [| a rs Hh Hl Hr | a ls Hh Hr Hl].
  - unfold proj_tape, enc_tape, tape_output.
    destruct Hb as [Hbl [Hs [Hhh Hbr]]].
    rewrite map_proj_enc; [|exact Hbl].
    rewrite map_proj_enc; [|exact Hbr].
    rewrite proj_symbol_enc; [|exact Hhh].
    reflexivity.
  - subst. unfold proj_tape, tape_output. simpl.
    destruct Hb as [Hbl [Hs [Hhh Hbr]]].
    rewrite Hr in Hbr.
    rewrite Hh, Hl, Hr. simpl.
    rewrite proj_symbol_enc.
    + rewrite map_proj_enc.
      * reflexivity.
      * eapply bounded_list_tl. exact Hbr.
    + apply Hbr. left. reflexivity.
  - subst. unfold proj_tape, tape_output. simpl.
    destruct Hb as [Hbl [Hs [Hhh Hbr]]].
    rewrite Hl in Hbl.
    rewrite Hh, Hr, Hl. simpl.
    rewrite rev_map_proj_enc.
    + rewrite proj_symbol_enc.
      * rewrite <- app_assoc. reflexivity.
      * apply Hbl. left. reflexivity.
    + eapply bounded_list_tl. exact Hbl.
Qed.

Lemma project_computes_loop_rel : forall (m : tm) (x : Input)
    (s s' : snapshot)
    (t : Undecidability.TM.TM.tape (Fin.t (S (ext_b m x)))),
  bounded_snapshot (tm_input_bound m x) s ->
  enc_tape_rel (ext_b m x) s t ->
  tm_steps m s s' ->
  tm_step m s' = None ->
  exists k t_final,
    @TM_facts.loopM (ext_sigma (tm_input_bound m x)) 1 (ext_tm m x)
      (TM_facts.mk_mconfig (enc_state (ext_b m x) s)
         (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
            t 0 (Vector.nil _))) k =
    Some (TM_facts.mk_mconfig None
      (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
         t_final 0 (Vector.nil _))) /\
    enc_tape_rel (ext_b m x) s' t_final.
Proof.
  intros m x s s' t Hb Hrel Hsteps.
  revert t Hb Hrel.
  induction Hsteps as [s0 | s0 s1 s2 Hstep Hrest IH];
    intros t Hb Hrel Hstuck.
  - exists 1, t. split.
    + unfold TM_facts.loopM.
      erewrite loop_step; [|reflexivity].
      pose proof (step_ext_rel m x s0 t Hb Hrel) as Hext.
      rewrite Hstuck in Hext.
      rewrite Hext.
      apply loop_0. reflexivity.
    + exact Hrel.
  - pose proof (step_ext_rel m x s0 t Hb Hrel) as Hext.
    rewrite Hstep in Hext.
    destruct Hext as [t1 [Hstep_ext Hrel1]].
    assert (Hb1 : bounded_snapshot (tm_input_bound m x) s1).
    { eapply bounded_snapshot_step; eassumption. }
    destruct (IH t1 Hb1 Hrel1 Hstuck) as [k [t_final [Hloop Hrelf]]].
    exists (S k), t_final. split.
    + unfold TM_facts.loopM.
      erewrite loop_step; [|reflexivity].
      rewrite Hstep_ext.
      exact Hloop.
    + exact Hrelf.
Qed.

Theorem tm_computes_implies_HaltsTM_output : forall (m : tm) (x : Input) (y : Output),
  tm_computes m x y ->
  exists t',
    Undecidability.TM.TM.eval (ext_tm m x)
      (enc_state (ext_b m x) (tm_initial m x))
      (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
         (enc_tape (ext_b m x) (tm_initial m x)) 0 (Vector.nil _))
      None t' /\
    proj_tape (ext_b m x) (Vector.hd t') = y.
Proof.
  intros m x y Hcomp.
  destruct Hcomp as [s' [Hsteps [Hnone Hout]]].
  destruct (project_computes_loop_rel m x (tm_initial m x) s'
    (enc_tape (ext_b m x) (tm_initial m x))
    (bounded_snapshot_initial m x)
    (enc_tape_rel_refl (ext_b m x) (tm_initial m x))
    Hsteps Hnone) as [k [t_final [Hloop Hrel]]].
  exists (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
            t_final 0 (Vector.nil _)).
  split.
  - apply Undecidability.TM.Util.TM_facts.TM_eval_iff.
    exists k. exact Hloop.
  - simpl. rewrite <- Hout.
    apply enc_tape_rel_output.
    + eapply bounded_snapshot_steps; [apply bounded_snapshot_initial|exact Hsteps].
    + exact Hrel.
Qed.

Lemma loop_halts_implies_project_rel : forall (m : tm) (x : Input)
    (s : snapshot)
    (t : Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
    (k : nat)
    (tf : Vector.t (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x)))) 1),
  bounded_snapshot (tm_input_bound m x) s ->
  enc_tape_rel (ext_b m x) s t ->
  @TM_facts.loopM (ext_sigma (tm_input_bound m x)) 1 (ext_tm m x)
    (TM_facts.mk_mconfig (enc_state (ext_b m x) s)
       (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
          t 0 (Vector.nil _))) k =
  Some (TM_facts.mk_mconfig None tf) ->
  exists s',
    tm_steps m s s' /\
    tm_step m s' = None /\
    enc_tape_rel (ext_b m x) s' (Vector.hd tf).
Proof.
  intros m x s t k tf.
  revert s t.
  induction k as [| k IH]; intros s t Hbound Hrel Hloop.
  - assert (Hnone : TM_facts.loopM (M := ext_tm m x)
        (TM_facts.mk_mconfig (enc_state (ext_b m x) s)
           (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
              t 0 (Vector.nil _))) 0 = None).
    { unfold TM_facts.loopM. unfold TM_facts.haltConf.
      cbn. reflexivity. }
    rewrite Hnone in Hloop. inversion Hloop.
  - destruct (tm_step m s) as [s1|] eqn:E.
    + pose proof (step_ext_rel m x s t Hbound Hrel) as Hext.
      rewrite E in Hext.
      destruct Hext as [t1 [Hstep_ext Hrel1]].
      unfold TM_facts.loopM in Hloop.
      erewrite loop_step in Hloop; [|reflexivity].
      rewrite Hstep_ext in Hloop.
      assert (Hb1 : bounded_snapshot (tm_input_bound m x) s1).
      { eapply bounded_snapshot_step; eassumption. }
      destruct (IH s1 t1 Hb1 Hrel1 Hloop) as [s' [Hsteps [Hnone Hrelf]]].
      exists s'. split.
      * eapply TMStepsStep; eassumption.
      * split; assumption.
    + pose proof (step_ext_rel m x s t Hbound Hrel) as Hext.
      rewrite E in Hext.
      unfold TM_facts.loopM in Hloop.
      erewrite loop_step in Hloop; [|reflexivity].
      rewrite Hext in Hloop.
      assert (Hsome : TM_facts.loopM (M := ext_tm m x)
                 (TM_facts.mk_mconfig None
                    (Vector.cons (Undecidability.TM.TM.tape
                       (Fin.t (S (ext_b m x)))) t 0 (Vector.nil _))) k =
               Some (TM_facts.mk_mconfig None
                    (Vector.cons (Undecidability.TM.TM.tape
                       (Fin.t (S (ext_b m x)))) t 0 (Vector.nil _)))).
      { unfold TM_facts.loopM. apply loop_0. reflexivity. }
      unfold TM_facts.loopM in Hsome.
      rewrite Hsome in Hloop.
      inversion Hloop. subst.
      exists s. split; [constructor|].
      split; [exact E|].
      simpl. exact Hrel.
Qed.

Theorem HaltsTM_output_implies_tm_computes :
  forall (m : tm) (x : Input) (y : Output),
  (exists t',
    Undecidability.TM.TM.eval (ext_tm m x)
      (enc_state (ext_b m x) (tm_initial m x))
      (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
         (enc_tape (ext_b m x) (tm_initial m x)) 0 (Vector.nil _))
      None t' /\
    proj_tape (ext_b m x) (Vector.hd t') = y) ->
  tm_computes m x y.
Proof.
  intros m x y [t' [Heval Hproj]].
  apply Undecidability.TM.Util.TM_facts.TM_eval_iff in Heval.
  destruct Heval as [k Hloop].
  destruct (loop_halts_implies_project_rel m x (tm_initial m x)
    (enc_tape (ext_b m x) (tm_initial m x)) k t'
    (bounded_snapshot_initial m x)
    (enc_tape_rel_refl (ext_b m x) (tm_initial m x)) Hloop)
    as [s' [Hsteps [Hnone Hrel]]].
  exists s'. split; [exact Hsteps|].
  split; [exact Hnone|].
  rewrite <- Hproj.
  symmetry.
  apply enc_tape_rel_output.
  - eapply bounded_snapshot_steps; [apply bounded_snapshot_initial|exact Hsteps].
  - exact Hrel.
Qed.

Theorem tm_computes_iff_HaltsTM_output : forall (m : tm) (x : Input) (y : Output),
  tm_computes m x y <->
  exists t',
    Undecidability.TM.TM.eval (ext_tm m x)
      (enc_state (ext_b m x) (tm_initial m x))
      (Vector.cons (Undecidability.TM.TM.tape (Fin.t (S (ext_b m x))))
         (enc_tape (ext_b m x) (tm_initial m x)) 0 (Vector.nil _))
      None t' /\
    proj_tape (ext_b m x) (Vector.hd t') = y.
Proof.
  intros m x y. split.
  - apply tm_computes_implies_HaltsTM_output.
  - apply HaltsTM_output_implies_tm_computes.
Qed.
