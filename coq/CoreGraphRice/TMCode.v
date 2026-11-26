(* =====================================================================
   TMCode.v — 图灵机程序的有限编码与解码

   通用图灵机的第一步：给任意有限 tm 一个可计算、可解码的编码。
   这里先用 list nat；随后用 FiniteAlphabet.encode_nats 变成有限字母表。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM FiniteAlphabet.
Import ListNotations.

Definition encode_direction (d : direction) : nat :=
  match d with
  | GoLeft => 0%nat
  | GoRight => 1%nat
  end.

Definition decode_direction (n : nat) : option direction :=
  match n with
  | 0%nat => Some GoLeft
  | 1%nat => Some GoRight
  | _ => None
  end.

Lemma decode_direction_encode : forall d,
  decode_direction (encode_direction d) = Some d.
Proof. intros []; reflexivity. Qed.

Definition encode_instruction (i : instruction) : list nat :=
  [ins_state i; ins_symbol i; ins_next i; ins_write i; encode_direction (ins_dir i)].

Definition encode_tm (m : tm) : list nat :=
  tm_start m :: length (tm_finals m) :: tm_finals m
  ++ length (tm_code m) :: flat_map encode_instruction (tm_code m).

Fixpoint take_opt (n : nat) (l : list nat) : option (list nat * list nat) :=
  match n with
  | 0%nat => Some ([], l)
  | S k =>
    match l with
    | [] => None
    | x :: xs =>
      match take_opt k xs with
      | Some (ys, rest) => Some (x :: ys, rest)
      | None => None
      end
    end
  end.

Lemma take_opt_encode : forall l rest,
  take_opt (length l) (l ++ rest) = Some (l, rest).
Proof.
  induction l as [| x xs IH]; intros rest.
  - reflexivity.
  - simpl. rewrite IH. reflexivity.
Qed.

Fixpoint decode_instructions (count : nat) (l : list nat)
    : option (list instruction * list nat) :=
  match count with
  | 0%nat => Some ([], l)
  | S k =>
    match l with
    | a :: b :: c :: d :: dir :: rest =>
      match decode_direction dir with
      | Some dir' =>
        match decode_instructions k rest with
        | Some (is, rest') => Some (Instruction a b c d dir' :: is, rest')
        | None => None
        end
      | None => None
      end
    | _ => None
    end
  end.

Definition decode_tm (l : list nat) : option tm :=
  match l with
  | start :: lenf :: rest =>
    match take_opt lenf rest with
    | Some (fins, rest') =>
      match rest' with
      | lenc :: rest'' =>
        match decode_instructions lenc rest'' with
        | Some (code, []) =>
          Some {| tm_start := start; tm_finals := fins; tm_code := code |}
        | _ => None
        end
      | [] => None
      end
    | None => None
    end
  | _ => None
  end.

Lemma decode_instructions_encode : forall code rest,
  decode_instructions (length code) (flat_map encode_instruction code ++ rest) =
  Some (code, rest).
Proof.
  induction code as [| i is IH]; intros rest.
  - reflexivity.
  - destruct i as [a b c d dir]. destruct dir; simpl; rewrite IH; reflexivity.
Qed.

Lemma decode_tm_encode : forall m,
  decode_tm (encode_tm m) = Some m.
Proof.
  intros m. unfold encode_tm.
  simpl. rewrite take_opt_encode. simpl.
  rewrite <- (app_nil_r (flat_map encode_instruction (tm_code m))).
  rewrite decode_instructions_encode. destruct m. reflexivity.
Qed.

(* 有限字母表版本：list nat -> list bool -> list nat。 *)
Definition encode_tm_bits (m : tm) : list bool :=
  encode_nats (encode_tm m).

Definition decode_tm_bits (bits : list bool) : option tm :=
  match decode_nats bits with
  | Some ns => decode_tm ns
  | None => None
  end.

Theorem decode_tm_bits_encode : forall m,
  decode_tm_bits (encode_tm_bits m) = Some m.
Proof.
  intros. unfold decode_tm_bits, encode_tm_bits.
  rewrite decode_nats_encode. apply decode_tm_encode.
Qed.
