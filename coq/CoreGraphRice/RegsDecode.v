(* =====================================================================
   RegsDecode.v — 从 L 输出体解回 MMA 寄存器向量

   `L_to_UTM_output` 的末态是 `lam (cbv_cbn body)`，其中
   `enc_regs w = lam body`。`CPSDecode` 已能把 `lam (cbv_cbn body)`
   解回 `body`；本文件继续把 `body` 解回字面的寄存器向量 `w`。

   `enc_regs w = lam (apps (var 0) (map nat_enc (to_list w)))`，
   因此只需要：
     - 解析应用脊柱 `apps (var 0) args`；
     - 解码每个 Scott 自然数 `nat_enc n`。
   ===================================================================== *)

From Stdlib Require Import List PeanoNat Lia Bool.
Import ListNotations.
From Undecidability.L Require Import L Util.term_facts.
From Undecidability.L.Reductions Require Import MMA_HALTING_to_HaltLclosed.
From CoreGraphRice Require Import Base CPSDecode MMAToLLOutput.
Import L (term, var, app, lam, nat_enc).
Local Open Scope nat_scope.

(* ---------------------------------------------------------------------
   1. Scott 自然数解码
   --------------------------------------------------------------------- *)

Fixpoint decode_nat_enc (t : term) : option nat :=
  match t with
  | lam (lam (var 1)) => Some 0
  | lam (lam (app (var 0) u)) =>
    match decode_nat_enc u with
    | Some n => Some (S n)
    | None => None
    end
  | _ => None
  end.

Lemma decode_nat_enc_nat_enc : forall n,
  decode_nat_enc (nat_enc n) = Some n.
Proof.
  induction n as [| n IH]; simpl.
  - reflexivity.
  - rewrite IH. reflexivity.
Qed.

(* ---------------------------------------------------------------------
   2. 应用脊柱与寄存器列表
   --------------------------------------------------------------------- *)

Fixpoint app_spine (t : term) : term * list term :=
  match t with
  | app f a =>
    let '(h, args) := app_spine f in (h, args ++ [a])
  | _ => (t, [])
  end.

Lemma app_spine_fold_left : forall args h,
  app_spine (fold_left app args h) =
  let '(h', args') := app_spine h in (h', args' ++ args).
Proof.
  induction args as [| a rest IH]; intros h.
  - simpl. destruct (app_spine h) as [h' args'].
    rewrite app_nil_r. reflexivity.
  - change (app_spine (fold_left app rest (app h a)) =
            let '(h', args') := app_spine h in
            (h', args' ++ (a :: rest))).
    rewrite (IH (app h a)).
    cbn [app_spine].
    destruct (app_spine h) as [h' args'] eqn:E.
    cbn. f_equal.
    replace (args' ++ a :: rest)
      with (args' ++ ([a] ++ rest)) by reflexivity.
    rewrite <- app_assoc. reflexivity.
Qed.

Lemma app_spine_apps_var0 : forall args,
  app_spine (apps (var 0) args) = (var 0, args).
Proof.
  intros args. unfold apps.
  rewrite app_spine_fold_left.
  simpl. reflexivity.
Qed.

Fixpoint decode_nat_list (args : list term) : option (list nat) :=
  match args with
  | [] => Some []
  | a :: rest =>
    match decode_nat_enc a with
    | Some n =>
      match decode_nat_list rest with
      | Some ns => Some (n :: ns)
      | None => None
      end
    | None => None
    end
  end.

Lemma decode_nat_list_map_nat_enc : forall xs,
  decode_nat_list (List.map nat_enc xs) = Some xs.
Proof.
  induction xs as [| x xs IH]; simpl.
  - reflexivity.
  - rewrite decode_nat_enc_nat_enc. rewrite IH. reflexivity.
Qed.

Definition decode_regs_body (t : term) : option (list nat) :=
  match app_spine t with
  | (var 0, args) => decode_nat_list args
  | _ => None
  end.

Lemma decode_regs_body_apps : forall xs,
  decode_regs_body (apps (var 0) (List.map nat_enc xs)) = Some xs.
Proof.
  intros xs. unfold decode_regs_body.
  rewrite app_spine_apps_var0. simpl.
  apply decode_nat_list_map_nat_enc.
Qed.

(* ---------------------------------------------------------------------
   3. `enc_regs` 的展开与解码
   --------------------------------------------------------------------- *)

Lemma enc_regs_eq : forall n (w : Vector.t nat (S n)),
  (@MMA_HALTING_to_HaltLclosed.enc_regs n w) =
  lam (apps (var 0)
    (Vector.to_list (Vector.map nat_enc w))).
Proof.
  intros n w. unfold MMA_HALTING_to_HaltLclosed.enc_regs.
  reflexivity.
Qed.

Lemma vector_to_list_map_nat_enc : forall n (w : Vector.t nat n),
  Vector.to_list (Vector.map nat_enc w) =
  List.map nat_enc (Vector.to_list w).
Proof.
  intros n w. apply Vector.to_list_map.
Qed.

Lemma decode_regs_body_enc_regs : forall n (w : Vector.t nat (S n)),
  decode_regs_body
    (apps (var 0) (Vector.to_list (Vector.map nat_enc w))) =
  Some (Vector.to_list w).
Proof.
  intros n w. rewrite vector_to_list_map_nat_enc.
  apply decode_regs_body_apps.
Qed.

Lemma decode_regs_body_of_enc_regs : forall n (w : Vector.t nat (S n)) body,
  (@MMA_HALTING_to_HaltLclosed.enc_regs n w) = lam body ->
  decode_regs_body body = Some (Vector.to_list w).
Proof.
  intros n w body H.
  rewrite enc_regs_eq in H.
  injection H as Hbody. subst body.
  apply decode_regs_body_enc_regs.
Qed.

(* ---------------------------------------------------------------------
   4. 与 UTM 输出解码的组合
   --------------------------------------------------------------------- *)

Definition decode_utm_regs (fuel : nat) (u : term) : option (list nat) :=
  match decode_utm_output fuel u with
  | Some body => decode_regs_body body
  | None => None
  end.

Theorem decode_utm_regs_cbv_cbn : forall n (w : Vector.t nat (S n)),
  decode_utm_regs
    (S (term_size (apps (var 0)
      (Vector.to_list (Vector.map nat_enc w)))))
    (lam (HC.cbv_cbn
      (apps (var 0) (Vector.to_list (Vector.map nat_enc w)))))
  = Some (Vector.to_list w).
Proof.
  intros n w. unfold decode_utm_regs.
  rewrite decode_utm_output_cbv_cbn.
  apply decode_regs_body_enc_regs.
Qed.
