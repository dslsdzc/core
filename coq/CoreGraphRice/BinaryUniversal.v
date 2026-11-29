(* =====================================================================
   BinaryUniversal.v — 图级通用解释器的固定字母表输入/输出编码

   固定图程序只能写入有限多个 nat 常量，因此图级通用机不能直接输出
   任意 y。正确的输出目标是固定字母表（bool）编码：

     graph_computes p x y
     <->
     exists pad,
       graph_computes u (encode_binary_input p x)
                        (encode_binary_output y ++ pad)

   本文件实现编码、解码和往返引理；固定图程序 u 本身仍是待构造的
   通用解释器。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphRewrite ProgramEncoding
  GraphCompleteness FiniteAlphabet EncodedOutput UniversalProgram GraphRice.
Import ListNotations.

Definition bit_to_nat (b : bool) : nat := if b then 1%nat else 0%nat.

Definition nat_to_bit (n : nat) : bool :=
  match n with
  | 0%nat => false
  | _ => true
  end.

Definition bits_to_nats (bits : list bool) : list nat :=
  map bit_to_nat bits.

Definition nats_to_bits (xs : list nat) : list bool :=
  map nat_to_bit xs.

Lemma nats_to_bits_bits_to_nats : forall bits,
  nats_to_bits (bits_to_nats bits) = bits.
Proof.
  induction bits as [| b rest IH]; simpl.
  - reflexivity.
  - destruct b; simpl; rewrite IH; reflexivity.
Qed.

Fixpoint decode_nats_exact (k : nat) (bits : list bool)
    : option (list nat * list bool) :=
  match k with
  | 0%nat => Some ([], bits)
  | S k' =>
    match decode_nat_rest bits with
    | Some (n, rest) =>
      match decode_nats_exact k' rest with
      | Some (xs, rest') => Some (n :: xs, rest')
      | None => None
      end
    | None => None
    end
  end.

Lemma decode_nats_exact_encode : forall xs rest,
  decode_nats_exact (length xs) (encode_nats xs ++ rest) =
  Some (xs, rest).
Proof.
  induction xs as [| x xs_tail IH]; intros tail; simpl.
  - reflexivity.
  - replace ((encode_nat x ++ encode_nats xs_tail) ++ tail)
      with (encode_nat x ++ (encode_nats xs_tail ++ tail))
      by (rewrite app_assoc; reflexivity).
    rewrite decode_nat_rest_encode. simpl. rewrite IH. reflexivity.
Qed.

Definition encode_binary_output (y : Output) : Output :=
  bits_to_nats (encode_nat (length y) ++ encode_nats y).

Definition decode_binary_output (bits : Output) : option Output :=
  match decode_nat_rest (nats_to_bits bits) with
  | Some (k, rest) =>
    match decode_nats_exact k rest with
    | Some (y, _) => Some y
    | None => None
    end
  | None => None
  end.

Lemma nats_to_bits_app : forall a b,
  nats_to_bits (a ++ b) = nats_to_bits a ++ nats_to_bits b.
Proof.
  intros. unfold nats_to_bits. apply map_app.
Qed.

Lemma nats_to_bits_encode_binary_output : forall y,
  nats_to_bits (encode_binary_output y) =
  encode_nat (length y) ++ encode_nats y.
Proof.
  intros. unfold encode_binary_output. apply nats_to_bits_bits_to_nats.
Qed.

Lemma decode_binary_output_encode : forall y pad,
  decode_binary_output (encode_binary_output y ++ pad) = Some y.
Proof.
  intros y pad. unfold decode_binary_output.
  rewrite nats_to_bits_app.
  rewrite nats_to_bits_encode_binary_output.
  rewrite <- app_assoc.
  rewrite decode_nat_rest_encode. simpl.
  rewrite decode_nats_exact_encode. reflexivity.
Qed.

Definition encode_binary_input (p : graph_program) (x : Input) : Input :=
  bits_to_nats
    (encode_nat (length (encode_program p)) ++ encode_nats (encode_program p) ++
     encode_nat (length x) ++ encode_nats x).

Definition binary_universal_statement (u : graph_program) : Prop :=
  forall p x y,
    graph_computes p x y <->
    exists pad,
      graph_computes u (encode_binary_input p x)
        (encode_binary_output y ++ pad).

Definition binary_universal_exists : Prop :=
  exists u : graph_program, binary_universal_statement u.

Definition decode_binary_input (bits : Input) : option (graph_program * Input) :=
  match decode_nat_rest (nats_to_bits bits) with
  | Some (k1, rest1) =>
    match decode_nats_exact k1 rest1 with
    | Some (code, rest2) =>
      match decode_program code with
      | Some p =>
        match decode_nat_rest rest2 with
        | Some (k2, rest3) =>
          match decode_nats_exact k2 rest3 with
          | Some (x, _) => Some (p, x)
          | None => None
          end
        | None => None
        end
      | None => None
      end
    | None => None
    end
  | None => None
  end.

Lemma decode_binary_input_encode : forall p x,
  decode_binary_input (encode_binary_input p x) = Some (p, x).
Proof.
  intros p x. unfold decode_binary_input, encode_binary_input.
  rewrite nats_to_bits_bits_to_nats.
  rewrite decode_nat_rest_encode.
  assert (Hcode : decode_nats_exact (length (encode_program p))
      (encode_nats (encode_program p) ++ encode_nat (length x) ++ encode_nats x) =
      Some (encode_program p, encode_nat (length x) ++ encode_nats x)).
  { apply decode_nats_exact_encode. }
  rewrite Hcode.
  rewrite decode_program_encode. simpl.
  rewrite decode_nat_rest_encode. simpl.
  pose proof (decode_nats_exact_encode x []) as Hx.
  rewrite app_nil_r in Hx.
  rewrite Hx. reflexivity.
Qed.

Definition binary_univ_program (input_bits : Input) (fuel : nat) : option Output :=
  match decode_binary_input input_bits with
  | Some (p, x) =>
    match univ_program (encode_univ p x) fuel with
    | Some v => Some (encode_binary_output (decode_list v))
    | None => None
    end
  | None => None
  end.

Lemma decode_binary_output_encode_nil : forall y,
  decode_binary_output (encode_binary_output y) = Some y.
Proof.
  intros y. pose proof (decode_binary_output_encode y []) as H.
  rewrite app_nil_r in H. exact H.
Qed.

Lemma encode_binary_output_injective : forall y1 y2,
  encode_binary_output y1 = encode_binary_output y2 -> y1 = y2.
Proof.
  intros y1 y2 H.
  apply (f_equal decode_binary_output) in H.
  rewrite !decode_binary_output_encode_nil in H.
  injection H. auto.
Qed.

Theorem binary_univ_program_correct : forall p x y,
  graph_computes p x y <->
  exists fuel,
    binary_univ_program (encode_binary_input p x) fuel =
    Some (encode_binary_output y).
Proof.
  intros p x y. rewrite univ_program_encoded_output.
  split.
  - intros [fuel H]. exists fuel. unfold binary_univ_program.
    rewrite decode_binary_input_encode. rewrite H.
    rewrite decode_list_encode. reflexivity.
  - intros [fuel H]. unfold binary_univ_program in H.
    rewrite decode_binary_input_encode in H.
    destruct (univ_program (encode_univ p x) fuel) as [v|] eqn:E;
      [|discriminate H].
    injection H as H.
    destruct (univ_program_output_image (encode_univ p x) fuel v E) as
      [y' Hy'].
    exists fuel. rewrite Hy' in E. rewrite E.
    rewrite Hy' in H.
    rewrite decode_list_encode in H.
    assert (Hyy : y' = y) by
      (apply encode_binary_output_injective; exact H).
    subst y'. reflexivity.
Qed.
