(* =====================================================================
   TapeDecode.v — 从 MMA2 寄存器解回 SBTM 末带

   编码链的最后一段：
     encode_state (j', 0##bsm_state_enc (encode_tape t'))
   用 `decode_state`、`stack_enc` 的逆向和 `encode_tape` 的模式匹配
   解回 t' = (ls, a, rs)。

   `decode_state` 与 `decode_stack` 使用经典选择从存在性中取值；
   对应的往返定理由 `encode_state_inj` 和 `stack_enc_inj` 给出。
   ===================================================================== *)

From Stdlib Require Import List Arith Lia Bool
  ClassicalDescription ClassicalEpsilon.
Import ListNotations.
From Undecidability.StackMachines Require Import BSM BSM_sss.
From Undecidability.MinskyMachines Require Import MM MM_sss.
From Undecidability.MinskyMachines.MM Require Import mm_comp mm_utils.
From Undecidability.FRACTRAN.FRACTRAN Require Import mm_fractran.
From Undecidability.StackMachines.Reductions Require Import
  SBTM_HALT_to_HaltBSM.
From Undecidability.Shared.Libs.DLW.Vec Require Import pos vec.
From CoreGraphRice Require Import Base.
Import vec_notations.
Local Open Scope nat_scope.

Definition sbtm_tape := (list bool * bool * list bool)%type.

(* ---------------------------------------------------------------------
   1. stack_enc 的解码
   --------------------------------------------------------------------- *)

Lemma stack_enc_pos : forall s, 1 <= stack_enc s.
Proof. induction s as [|[] s IH]; simpl; lia. Qed.

Lemma stack_enc_inj : forall s1 s2,
  stack_enc s1 = stack_enc s2 -> s1 = s2.
Proof.
  induction s1 as [|[] s1 IH]; intros [|[] s2] H; simpl in *.
  - reflexivity.
  - exfalso. pose proof (stack_enc_pos s2). lia.
  - exfalso. pose proof (stack_enc_pos s2). lia.
  - exfalso. pose proof (stack_enc_pos s1). lia.
  - f_equal. apply IH. lia.
  - exfalso. lia.
  - exfalso. pose proof (stack_enc_pos s1). lia.
  - exfalso. lia.
  - f_equal. apply IH. lia.
Qed.

Definition decode_stack (n : nat) : option (list bool) :=
  match excluded_middle_informative (exists s, stack_enc s = n) with
  | left H => Some (proj1_sig (constructive_indefinite_description _ H))
  | right _ => None
  end.

Lemma decode_stack_encode : forall s,
  decode_stack (stack_enc s) = Some s.
Proof.
  intros s. unfold decode_stack.
  destruct (excluded_middle_informative
    (exists s0, stack_enc s0 = stack_enc s)) as [H | H].
  - destruct (constructive_indefinite_description
      (fun s0 => stack_enc s0 = stack_enc s) H) as [s' Hs'].
    simpl. f_equal. apply stack_enc_inj. exact Hs'.
  - exfalso. apply H. exists s. reflexivity.
Qed.

(* ---------------------------------------------------------------------
   2. encode_state 的解码
   --------------------------------------------------------------------- *)

Definition decode_state (n : nat) (x : nat)
    : option (nat * Vector.t nat n) :=
  match excluded_middle_informative
    (exists st : nat * Vector.t nat n, @mm_fractran.encode_state n st = x) with
  | left H => Some (proj1_sig (constructive_indefinite_description _ H))
  | right _ => None
  end.

Lemma decode_state_encode : forall n (st : nat * Vector.t nat n),
  decode_state n (@mm_fractran.encode_state n st) = Some st.
Proof.
  intros n st. unfold decode_state.
  destruct (excluded_middle_informative
    (exists st0, @mm_fractran.encode_state n st0 = @mm_fractran.encode_state n st)) as [H | H].
  - destruct (constructive_indefinite_description
      (fun st0 => @mm_fractran.encode_state n st0 = @mm_fractran.encode_state n st) H) as [st' Hs'].
    simpl. f_equal. apply (@mm_fractran.encode_state_inj n st' st). exact Hs'.
  - exfalso. apply H. exists st. reflexivity.
Qed.

(* ---------------------------------------------------------------------
   3. BSM 栈向量与磁带
   --------------------------------------------------------------------- *)

Fixpoint decode_stack_vec (m : nat) (w : Vector.t nat m)
    : option (Vector.t (list bool) m) :=
  match m as m' return Vector.t nat m' -> option (Vector.t (list bool) m') with
  | 0 => fun _ => Some (Vector.nil (list bool))
  | S m' =>
    fun w =>
      match decode_stack (Vector.hd w) with
      | Some s =>
        match decode_stack_vec m' (Vector.tl w) with
        | Some v => Some (Vector.cons (list bool) s m' v)
        | None => None
        end
      | None => None
      end
  end w.

Lemma decode_stack_vec_map : forall m (v : Vector.t (list bool) m),
  decode_stack_vec m (Vector.map stack_enc v) = Some v.
Proof.
  intros m v. induction v as [| m x xs IH]; simpl.
  - reflexivity.
  - rewrite decode_stack_encode. rewrite IH. reflexivity.
Qed.

Definition decode_bsm_state (m : nat) (w : Vector.t nat (2 + m))
    : option (Vector.t (list bool) m) :=
  decode_stack_vec m (Vector.tl (Vector.tl w)).

Lemma decode_bsm_state_enc : forall m (v : Vector.t (list bool) m),
  decode_bsm_state m (bsm_state_enc v) = Some v.
Proof.
  intros m v. unfold decode_bsm_state, bsm_state_enc.
  simpl. apply decode_stack_vec_map.
Qed.


Lemma bsm_state_equiv_eq : forall m (v : Vector.t (list bool) m)
    (w : Vector.t nat (2 + m)),
  bsm_state_equiv v w -> w = bsm_state_enc v.
Proof.
  intros m v w [H0 [H1 Hreg]].
  apply vec_pos_ext. intros p.
  destruct (pos_S_inv p) as [Hp | [p1 Hp]].
  - subst p. rewrite H0. symmetry. apply vec_pos0.
  - subst p. destruct (pos_S_inv p1) as [Hp1 | [q Hq]].
    + subst p1. rewrite H1. symmetry. apply vec_pos1.
    + subst p1. rewrite Hreg.
      change (stack_enc (v#>q) = vec_pos (vec_map stack_enc v) q).
      rewrite vec_pos_map. reflexivity.
Qed.

Definition decode_bsm_tape (v : Vector.t (list bool) 4)
    : option sbtm_tape :=
  match Vector.to_list v with
  | ls :: a :: rs :: tail :: [] =>
    match a, tail with
    | [b], [] => Some (ls, b, rs)
    | _, _ => None
    end
  | _ => None
  end.

Lemma decode_bsm_tape_encode : forall t : sbtm_tape,
  decode_bsm_tape (SBTM_HALT_to_HaltBSM.encode_tape t) = Some t.
Proof.
  intros [[ls a] rs]. reflexivity.
Qed.

(* ---------------------------------------------------------------------
   4. MMA2 寄存器 -> SBTM 末带
   --------------------------------------------------------------------- *)

Definition decode_mma2_state (x : nat) : option sbtm_tape :=
  match decode_state 7 x with
  | Some (j', v) =>
    match decode_bsm_state 4 (Vector.tl v) with
    | Some vbsm => decode_bsm_tape vbsm
    | None => None
    end
  | None => None
  end.

Lemma decode_mma2_state_encode : forall (j' : nat) (t : sbtm_tape),
  decode_mma2_state
    (@mm_fractran.encode_state 7
      (j', Vector.cons nat 0 6
        (bsm_state_enc (m:=4) (SBTM_HALT_to_HaltBSM.encode_tape t))))
  = Some t.
Proof.
  intros j' t. unfold decode_mma2_state.
  rewrite decode_state_encode. simpl.
  rewrite decode_bsm_state_enc.
  apply decode_bsm_tape_encode.
Qed.
