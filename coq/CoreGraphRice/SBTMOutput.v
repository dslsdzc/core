(* =====================================================================
   SBTMOutput.v — SBTM 磁带编码的解码

   HaltTM_1_to_SBTM_HALT.encode_tape 把外部 TM 磁带编码成 SBTM 磁带：
     每个符号 a 编码为 [a; true]。
   本文件给出逆向解码，并证明 decode_tape (encode_tape t) = Some t。

   这是把外部 TM 的最终输出穿过 SBTM 编译链所需的解码器。
   ===================================================================== *)

From Stdlib Require Import List Bool Lia PeanoNat.
From Undecidability.TM Require Import TM.
From Undecidability.TM.Reductions Require Import HaltTM_1_to_SBTM_HALT.
From CoreGraphRice Require Import Base.
Import ListNotations.
Local Open Scope list_scope.

Definition sbtm_tape := (list bool * bool * list bool)%type.

Fixpoint decode_pairs (l : list bool) : option (list bool) :=
  match l with
  | [] => Some []
  | a :: b :: rest =>
    match b with
    | true =>
      match decode_pairs rest with
      | Some xs => Some (a :: xs)
      | None => None
      end
    | false => None
    end
  | _ => None
  end.

Fixpoint decode_rev_pairs (l : list bool) : option (list bool) :=
  match l with
  | [] => Some []
  | b :: a :: rest =>
    match b with
    | true =>
      match decode_rev_pairs rest with
      | Some xs => Some (a :: xs)
      | None => None
      end
    | false => None
    end
  | _ => None
  end.

Lemma decode_pairs_flat_map : forall l,
  decode_pairs (flat_map HaltTM_1_to_SBTM_HALT.encode_symbol l) = Some l.
Proof.
  induction l as [| a l IH].
  - simpl. reflexivity.
  - destruct a.
    + change (decode_pairs
        (true :: true :: flat_map HaltTM_1_to_SBTM_HALT.encode_symbol l)
        = Some (true :: l)).
      cbn [decode_pairs].
      destruct (decode_pairs
        (flat_map HaltTM_1_to_SBTM_HALT.encode_symbol l)) as [xs|] eqn:E.
      * assert (xs = l) by congruence. subst. reflexivity.
      * exfalso. congruence.
    + change (decode_pairs
        (false :: true :: flat_map HaltTM_1_to_SBTM_HALT.encode_symbol l)
        = Some (false :: l)).
      cbn [decode_pairs].
      destruct (decode_pairs
        (flat_map HaltTM_1_to_SBTM_HALT.encode_symbol l)) as [xs|] eqn:E.
      * assert (xs = l) by congruence. subst. reflexivity.
      * exfalso. congruence.
Qed.

Lemma decode_rev_pairs_flat_map : forall l,
  decode_rev_pairs
    (flat_map (fun a => rev (HaltTM_1_to_SBTM_HALT.encode_symbol a)) l) = Some l.
Proof.
  induction l as [| a l IH].
  - simpl. reflexivity.
  - destruct a.
    + change (decode_rev_pairs
        (true :: true ::
         flat_map (fun a => rev (HaltTM_1_to_SBTM_HALT.encode_symbol a)) l)
        = Some (true :: l)).
      cbn [decode_rev_pairs].
      destruct (decode_rev_pairs
        (flat_map (fun a => rev (HaltTM_1_to_SBTM_HALT.encode_symbol a)) l))
        as [xs|] eqn:E.
      * assert (xs = l) by congruence. subst. reflexivity.
      * exfalso. congruence.
    + change (decode_rev_pairs
        (true :: false ::
         flat_map (fun a => rev (HaltTM_1_to_SBTM_HALT.encode_symbol a)) l)
        = Some (false :: l)).
      cbn [decode_rev_pairs].
      destruct (decode_rev_pairs
        (flat_map (fun a => rev (HaltTM_1_to_SBTM_HALT.encode_symbol a)) l))
        as [xs|] eqn:E.
      * assert (xs = l) by congruence. subst. reflexivity.
      * exfalso. congruence.
Qed.

Definition decode_sbtm_tape (t : sbtm_tape) : option (TM.tape bool) :=
  match t with
  | ([], false, rs) =>
    match decode_pairs rs with
    | Some [] => Some TM.niltape
    | Some (a :: rest) => Some (TM.leftof a rest)
    | None => None
    end
  | (false :: rest, false, []) =>
    match decode_rev_pairs rest with
    | Some [] => Some TM.niltape
    | Some (a :: ls) => Some (TM.rightof a ls)
    | None => None
    end
  | (a :: rest, true, rs) =>
    match decode_rev_pairs rest with
    | Some ls =>
      match decode_pairs rs with
      | Some rs' => Some (TM.midtape ls a rs')
      | None => None
      end
    | None => None
    end
  | _ => None
  end.

Lemma decode_sbtm_tape_encode : forall t,
  decode_sbtm_tape (HaltTM_1_to_SBTM_HALT.encode_tape t) = Some t.
Proof.
  intros t. destruct t as [| a rs | a ls | ls a rs].
  - simpl. reflexivity.
  - change (decode_sbtm_tape
        ([], false,
         flat_map HaltTM_1_to_SBTM_HALT.encode_symbol (a :: rs))
        = Some (TM.leftof a rs)).
    cbn [decode_sbtm_tape].
    rewrite decode_pairs_flat_map. reflexivity.
  - change (decode_sbtm_tape
        (false ::
         flat_map (fun a => rev (HaltTM_1_to_SBTM_HALT.encode_symbol a))
           (a :: ls), false, [])
        = Some (TM.rightof a ls)).
    cbn [decode_sbtm_tape].
    rewrite decode_rev_pairs_flat_map. reflexivity.
  - destruct a.
    + change (decode_sbtm_tape
          (true ::
           flat_map (fun a => rev (HaltTM_1_to_SBTM_HALT.encode_symbol a)) ls,
           true, flat_map HaltTM_1_to_SBTM_HALT.encode_symbol rs)
          = Some (TM.midtape ls true rs)).
      cbn [decode_sbtm_tape].
      rewrite decode_rev_pairs_flat_map.
      rewrite decode_pairs_flat_map.
      reflexivity.
    + change (decode_sbtm_tape
          (false ::
           flat_map (fun a => rev (HaltTM_1_to_SBTM_HALT.encode_symbol a)) ls,
           true, flat_map HaltTM_1_to_SBTM_HALT.encode_symbol rs)
          = Some (TM.midtape ls false rs)).
      cbn [decode_sbtm_tape].
      rewrite decode_rev_pairs_flat_map.
      rewrite decode_pairs_flat_map.
      reflexivity.
Qed.
