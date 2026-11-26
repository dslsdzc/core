(* =====================================================================
   UTMEncoding.v — 通用图灵机的配置与程序带编码（阶段 2）

   本文件只完成“模拟状态 + 左带 + 当前符号 + 右带”的有限编码与解码。
   通用机的有限转移表和解释循环仍未构造。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM TMCode FiniteAlphabet.
Import ListNotations.

Record tape_config := TapeConfig {
  tc_state : nat;
  tc_left  : list nat;
  tc_head  : nat;
  tc_right : list nat
}.

Definition encode_config (c : tape_config) : list nat :=
  tc_state c :: length (tc_left c) :: tc_left c
  ++ tc_head c :: length (tc_right c) :: tc_right c.

Definition decode_config (l : list nat) : option tape_config :=
  match l with
  | st :: lenl :: rest =>
    match take_opt lenl rest with
    | Some (lft, rest') =>
      match rest' with
      | h :: lenr :: rest'' =>
        match take_opt lenr rest'' with
        | Some (rgt, []) =>
          Some {| tc_state := st; tc_left := lft; tc_head := h; tc_right := rgt |}
        | _ => None
        end
      | _ => None
      end
    | None => None
    end
  | _ => None
  end.

Lemma take_opt_encode_nil : forall l,
  take_opt (length l) l = Some (l, []).
Proof.
  induction l as [| x xs IH]; simpl.
  - reflexivity.
  - rewrite IH. reflexivity.
Qed.

Lemma decode_config_encode : forall c,
  decode_config (encode_config c) = Some c.
Proof.
  intros c. unfold encode_config. simpl.
  rewrite (take_opt_encode (tc_left c)
    (tc_head c :: length (tc_right c) :: tc_right c)). simpl.
  rewrite take_opt_encode_nil. simpl.
  destruct c. reflexivity.
Qed.

Definition encode_config_bits (c : tape_config) : list bool :=
  encode_nats (encode_config c).

Definition decode_config_bits (bits : list bool) : option tape_config :=
  match decode_nats bits with
  | Some ns => decode_config ns
  | None => None
  end.

Theorem decode_config_bits_encode : forall c,
  decode_config_bits (encode_config_bits c) = Some c.
Proof.
  intros. unfold decode_config_bits, encode_config_bits.
  rewrite decode_nats_encode. apply decode_config_encode.
Qed.
