(* =====================================================================
   FiniteAlphabet.v — 自然数到有限字母表字符串的有效编码

   抽象磁带仍使用 list nat（符号集合不预设有限）。本文件给出一个
   可计算、可解码的有限字母表编码：
   - 有限字母表固定为 bool（两个符号）；
   - 自然数 n 编码为 true^n false（一元码）；
   - 列表编码用 false 作为每个数的终止符，因此拼接可唯一解码。

   这个编码是“有效”的（可计算、单射、可解码），但不是最优长度。
   若要换成二进制码，只需替换 encode_nat/decode_nat_rest 并保持
   同样的往返接口。
   ===================================================================== *)

From Stdlib Require Import List Lia Bool PeanoNat.
Import ListNotations.

(* 有限字母表。 *)
Definition FiniteSymbol := bool.

(* 单个自然数：true^n false。 *)
Definition encode_nat (n : nat) : list FiniteSymbol :=
  repeat true n ++ [false].

(* 解码一个数，并返回剩余的位串。 *)
Fixpoint decode_nat_rest (bits : list FiniteSymbol) : option (nat * list FiniteSymbol) :=
  match bits with
  | [] => None
  | false :: rest => Some (0%nat, rest)
  | true :: rest =>
    match decode_nat_rest rest with
    | Some (n, rest') => Some (S n, rest')
    | None => None
    end
  end.

Definition decode_nat (bits : list FiniteSymbol) : option nat :=
  option_map fst (decode_nat_rest bits).

(* 关键往返引理：编码后面接任意后缀，解码都恰好吃掉编码并返回后缀。 *)
Lemma decode_nat_rest_encode : forall n rest,
  decode_nat_rest (encode_nat n ++ rest) = Some (n, rest).
Proof.
  induction n as [| n IH]; intros rest.
  - simpl. reflexivity.
  - simpl. rewrite IH. reflexivity.
Qed.

Theorem decode_encode_nat : forall n,
  decode_nat (encode_nat n) = Some n.
Proof.
  intros n. unfold decode_nat.
  rewrite <- (app_nil_r (encode_nat n)).
  rewrite decode_nat_rest_encode. reflexivity.
Qed.

Theorem encode_nat_injective : forall n m,
  encode_nat n = encode_nat m -> n = m.
Proof.
  intros n m H.
  pose proof (decode_encode_nat n) as Hn.
  pose proof (decode_encode_nat m) as Hm.
  rewrite H in Hn. rewrite Hm in Hn. inversion Hn. reflexivity.
Qed.

(* ---------------------------------------------------------------------
   序列编码：磁带内容 list nat -> list bool
   --------------------------------------------------------------------- *)

Definition encode_nats (xs : list nat) : list FiniteSymbol :=
  flat_map encode_nat xs.

(* 带燃料的解码，避免在 Coq 里为“解码器消费至少一位”做终止性证明。 *)
Fixpoint decode_nats_fuel (fuel : nat) (bits : list FiniteSymbol) : option (list nat) :=
  match fuel with
  | 0%nat =>
    match bits with
    | [] => Some []
    | _ => None
    end
  | S f =>
    match bits with
    | [] => Some []
    | _ =>
      match decode_nat_rest bits with
      | Some (n, rest) =>
        match decode_nats_fuel f rest with
        | Some ns => Some (n :: ns)
        | None => None
        end
      | None => None
      end
    end
  end.

Definition decode_nats (bits : list FiniteSymbol) : option (list nat) :=
  decode_nats_fuel (length bits) bits.

Lemma length_encode_nat : forall n,
  length (encode_nat n) = S n.
Proof.
  intros. unfold encode_nat. rewrite length_app, repeat_length. simpl. lia.
Qed.

Lemma length_flat_map_encode_ge : forall xs,
  length xs <= length (encode_nats xs).
Proof.
  induction xs as [| x xs IH]; simpl.
  - lia.
  - assert (Hlen' : length (encode_nat x ++ encode_nats xs) =
                   length (encode_nat x) + length (encode_nats xs))
      by apply length_app.
    rewrite Hlen'. rewrite length_encode_nat. lia.
Qed.

Lemma decode_nats_fuel_cons : forall fuel bits n rest,
  decode_nat_rest bits = Some (n, rest) ->
  decode_nats_fuel (S fuel) bits =
  match decode_nats_fuel fuel rest with
  | Some ns => Some (n :: ns)
  | None => None
  end.
Proof.
  intros fuel bits n rest H.
  destruct bits as [| b bs].
  - simpl in H. discriminate.
  - cbn [decode_nats_fuel]. rewrite H. reflexivity.
Qed.

Theorem decode_nats_encode : forall xs,
  decode_nats (encode_nats xs) = Some xs.
Proof.
  intros xs. unfold decode_nats.
  assert (H : forall ys fuel,
    length (encode_nats ys) <= fuel ->
    decode_nats_fuel fuel (encode_nats ys) = Some ys).
  { induction ys as [| y ys IH]; intros fuel Hlen.
    - destruct fuel; simpl; reflexivity.
    - destruct fuel as [| f].
      + pose proof (length_flat_map_encode_ge (y :: ys)) as Hge.
        apply Nat.le_0_r in Hlen.
        rewrite Hlen in Hge. inversion Hge.
      + change (decode_nats_fuel (S f) (encode_nat y ++ encode_nats ys) = Some (y :: ys)).
        rewrite (decode_nats_fuel_cons f (encode_nat y ++ encode_nats ys) y (encode_nats ys)).
        * assert (Hlen' : length (encode_nats ys) <= f).
          { simpl in Hlen. rewrite length_app, length_encode_nat in Hlen. lia. }
          rewrite (IH f Hlen'). reflexivity.
        * apply decode_nat_rest_encode. }
  apply H. apply Nat.le_refl.
Qed.

(* 具体检查。 *)
Example encode_zero : encode_nat 0 = [false].
Proof. reflexivity. Qed.

Example encode_three : encode_nat 3 = [true; true; true; false].
Proof. reflexivity. Qed.

Example decode_three : decode_nat [true; true; true; false] = Some 3.
Proof. reflexivity. Qed.

Example decode_list_example :
  decode_nats (encode_nats [0; 3; 1]) = Some [0; 3; 1].
Proof. reflexivity. Qed.
