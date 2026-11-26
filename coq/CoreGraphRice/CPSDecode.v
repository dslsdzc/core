(* =====================================================================
   CPSDecode.v — cbv_cbn 的左逆

   cbv_cbn 是 HaltLclosed_to_wCBNclosed 的 CPS 翻译。这里实现它的
   左逆 uncbv：在 cbv_cbn 的像上恢复原始 L 项。
   ===================================================================== *)

From Stdlib Require Import List PeanoNat Lia Bool.
Import ListNotations.
From Undecidability.L Require Import L Util.term_facts.
From Undecidability.LambdaCalculus Require Import Lambda.
From Undecidability.LambdaCalculus.Reductions Require Import
  HaltLclosed_to_wCBNclosed.
Import L (term, var, app, lam).
Import Lambda (subst, ren).
Module HC := HaltLclosed_to_wCBNclosed.Argument.
Local Open Scope nat_scope.

Definition shift (k n : nat) : nat :=
  if n <? k then n else S n.

Lemma shift_S : forall n, shift 0 n = S n.
Proof. intros n. unfold shift. reflexivity. Qed.

Fixpoint unren (k : nat) (t : term) : option term :=
  match t with
  | var n =>
    if n <? k then Some (var n)
    else match n with
         | 0 => None
         | S m => Some (var m)
         end
  | app s t =>
    match unren k s, unren k t with
    | Some s', Some t' => Some (app s' t')
    | _, _ => None
    end
  | lam s =>
    match unren (S k) s with
    | Some s' => Some (lam s')
    | None => None
    end
  end.

Lemma shift_scons : forall k n,
  scons 0 (funcomp S (shift k)) n = shift (S k) n.
Proof.
  intros k n. destruct n as [| n].
  - reflexivity.
  - unfold shift, funcomp, scons. simpl.
    assert (H : (S n <? S k) = (n <? k)).
    { destruct (n <? k) eqn:E.
      - apply Nat.ltb_lt in E. apply Nat.ltb_lt. lia.
      - apply Nat.ltb_ge in E. apply Nat.ltb_ge. lia. }
    rewrite H. destruct (n <? k); reflexivity.
Qed.

Lemma ren_ext : forall (xi xi' : nat -> nat),
  (forall n, xi n = xi' n) -> forall t, ren xi t = ren xi' t.
Proof.
  intros xi xi' Hxy t. revert xi xi' Hxy.
  induction t as [n | s IH1 t IH2 | s IH]; intros xi xi' Hxy.
  - simpl. rewrite Hxy. reflexivity.
  - simpl. rewrite (IH1 xi xi' Hxy). rewrite (IH2 xi xi' Hxy).
    reflexivity.
  - simpl. f_equal. apply IH. intros [| n].
    + reflexivity.
    + unfold funcomp, scons. simpl. rewrite Hxy. reflexivity.
Qed.

Lemma unren_ren_shift : forall k t,
  unren k (ren (shift k) t) = Some t.
Proof.
  intros k t. revert k.
  induction t as [n | s IH1 t IH2 | s IH]; intros k.
  - simpl. unfold shift. simpl.
    destruct (n <? k) eqn:E; simpl.
    + rewrite E. reflexivity.
    + assert (Hlt : (S n <? k) = false) by (apply Nat.ltb_ge; apply Nat.ltb_ge in E; lia).
      rewrite Hlt. reflexivity.
  - simpl. rewrite IH1, IH2. reflexivity.
  - simpl.
    change (match unren (S k)
                    (ren (scons 0 (funcomp S (shift k))) s) with
            | Some s' => Some (lam s')
            | None => None
            end = Some (lam s)).
    rewrite (@ren_ext (scons 0 (funcomp S (shift k))) (shift (S k))
                    (shift_scons k)).
    rewrite (IH (S k)). reflexivity.
Qed.

Lemma unren_ren_S : forall t, unren 0 (ren S t) = Some t.
Proof.
  intros t.
  change (unren 0 (ren (shift 0) t) = Some t).
  apply unren_ren_shift.
Qed.

Fixpoint term_size (t : term) : nat :=
  match t with
  | var n => n
  | app s t => 1 + term_size s + term_size t
  | lam s => 1 + term_size s
  end.

Fixpoint uncbv_fuel (fuel : nat) (t : term) : option term :=
  match fuel with
  | 0 => None
  | S fuel' =>
    match t with
    | lam (app (var 0) (var (S n))) => Some (var n)
    | lam (app (var 0) b) =>
      match unren 0 b with
      | Some (lam s) =>
        match uncbv_fuel fuel' s with
        | Some s' => Some (lam s')
        | None => None
        end
      | _ => None
      end
    | lam (app a (lam (app u (lam (app (app (var 1) (var 0)) (var 2)))))) =>
      match unren 0 a with
      | Some a0 =>
        match uncbv_fuel fuel' a0 with
        | Some s =>
          match unren 0 u with
          | Some u0 =>
            match unren 0 u0 with
            | Some u1 =>
              match uncbv_fuel fuel' u1 with
              | Some t0 => Some (app s t0)
              | None => None
              end
            | None => None
            end
          | None => None
          end
        | None => None
        end
      | None => None
      end
    | _ => None
    end
  end.


Definition cbv_cbn_body (s : term) : term :=
  match s with
  | var n => app (var 0) (var (S n))
  | app s t =>
      app (ren S (HC.cbv_cbn s))
        (lam (app (ren S (ren S (HC.cbv_cbn t)))
               (lam (app (app (var 1) (var 0)) (var 2)))))
  | lam s => app (var 0) (ren S (lam (HC.cbv_cbn s)))
  end.

Lemma cbv_cbn_eq_lam : forall s, HC.cbv_cbn s = lam (cbv_cbn_body s).
Proof.
  intros [n | s t | s]; reflexivity.
Qed.

Lemma uncbv_fuel_cbv_cbn : forall t fuel,
  S (term_size t) <= fuel ->
  uncbv_fuel fuel (HC.cbv_cbn t) = Some t.
Proof.
  induction t as [n | s IH1 t IH2 | s IH]; intros fuel Hfuel.
  - destruct fuel as [| fuel'].
    + exfalso. simpl in Hfuel. lia.
    + cbn [HC.cbv_cbn uncbv_fuel]. reflexivity.
  - (* app s t *)
    destruct fuel as [| fuel'].
    + exfalso. simpl in Hfuel. lia.
    + rewrite (cbv_cbn_eq_lam (app s t)).
      cbn [cbv_cbn_body].
      rewrite (cbv_cbn_eq_lam s).
      rewrite (cbv_cbn_eq_lam t).
      rewrite (cbv_cbn_eq_lam s) in IH1.
      rewrite (cbv_cbn_eq_lam t) in IH2.
      change (match unren 0 (ren S (lam (cbv_cbn_body s))) with
              | Some a0 =>
                match uncbv_fuel fuel' a0 with
                | Some s0 =>
                  match unren 0 (ren S (ren S (lam (cbv_cbn_body t)))) with
                  | Some u0 =>
                    match unren 0 u0 with
                    | Some u1 =>
                      match uncbv_fuel fuel' u1 with
                      | Some t0 => Some (app s0 t0)
                      | None => None
                      end
                    | None => None
                    end
                  | None => None
                  end
                | None => None
                end
              | None => None
              end = Some (app s t)).
      rewrite unren_ren_S. cbn beta iota.
      rewrite (IH1 fuel').
      * cbn beta iota.
        rewrite unren_ren_S. cbn beta iota.
        rewrite unren_ren_S. cbn beta iota.
        rewrite (IH2 fuel').
        -- cbn beta iota. reflexivity.
        -- simpl in Hfuel. lia.
      * simpl in Hfuel. lia.
  - (* lam s *)
    destruct fuel as [| fuel'].
    + exfalso. simpl in Hfuel. lia.
    + rewrite (cbv_cbn_eq_lam (lam s)).
      cbn [cbv_cbn_body].
      rewrite (cbv_cbn_eq_lam s).
      rewrite (cbv_cbn_eq_lam s) in IH.
      change (match unren 0 (ren S (lam (lam (cbv_cbn_body s)))) with
              | Some (lam s0) =>
                match uncbv_fuel fuel' s0 with
                | Some s' => Some (lam s')
                | None => None
                end
              | _ => None
              end = Some (lam s)).
      rewrite unren_ren_S. cbn beta iota.
      rewrite (IH fuel').
      * cbn beta iota. reflexivity.
      * simpl in Hfuel. lia.
Qed.

Theorem cps_decode : forall t,
  uncbv_fuel (S (term_size t)) (HC.cbv_cbn t) = Some t.
Proof.
  intros t. apply uncbv_fuel_cbv_cbn. lia.
Qed.

Definition decode_utm_output (fuel : nat) (u : term) : option term :=
  match u with
  | lam b => uncbv_fuel fuel b
  | _ => None
  end.

Theorem decode_utm_output_cbv_cbn : forall body,
  decode_utm_output (S (term_size body)) (lam (HC.cbv_cbn body)) = Some body.
Proof.
  intros body. unfold decode_utm_output. apply cps_decode.
Qed.
