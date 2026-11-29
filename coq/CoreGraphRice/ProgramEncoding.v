(* =====================================================================
   ProgramEncoding.v — 图程序的有限编码与解码

   任务书 7.5：encode_program : graph_program -> list nat。
   编码是纯 Coq 函数，因此按合成可计算性约定是可计算的；这里证明
   往返、单射，以及到有限字母表 bool 的编码往返。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM TMCode GraphRewrite FiniteAlphabet.
Import ListNotations.

(* 一条规则编码为 5 个自然数。 *)
Definition encode_graph_rule (r : graph_rule) : list nat :=
  [ rule_state r;
    rule_symbol r;
    rule_next_state r;
    rule_write_symbol r;
    encode_direction (rule_direction r) ].

Definition decode_graph_rule (l : list nat) : option graph_rule :=
  match l with
  | a :: b :: c :: d :: dir :: [] =>
    match decode_direction dir with
    | Some dir' => Some (GraphRule a b c d dir')
    | None => None
    end
  | _ => None
  end.

Lemma decode_graph_rule_encode : forall r,
  decode_graph_rule (encode_graph_rule r) = Some r.
Proof.
  intros r. destruct r as [a b c d dir]. destruct dir; reflexivity.
Qed.

Lemma encode_graph_rule_length : forall r,
  length (encode_graph_rule r) = 5%nat.
Proof. intros r. reflexivity. Qed.

(* 从 nat 串中读取 count 条规则。 *)
Fixpoint decode_graph_rules (count : nat) (l : list nat)
    : option (list graph_rule * list nat) :=
  match count with
  | 0%nat => Some ([], l)
  | S k =>
    match take_opt 5 l with
    | Some (r5, rest) =>
      match decode_graph_rule r5 with
      | Some r =>
        match decode_graph_rules k rest with
        | Some (rs, rest') => Some (r :: rs, rest')
        | None => None
        end
      | None => None
      end
    | None => None
    end
  end.

Lemma decode_graph_rules_encode : forall rules rest,
  decode_graph_rules (length rules)
    (flat_map encode_graph_rule rules ++ rest) =
  Some (rules, rest).
Proof.
  induction rules as [| r rs IH]; intros rest.
  - reflexivity.
  - destruct r as [a b c d dir]; destruct dir; simpl;
      rewrite IH; reflexivity.
Qed.

Lemma decode_graph_rules_encode_nil : forall rules,
  decode_graph_rules (length rules) (flat_map encode_graph_rule rules) =
  Some (rules, []).
Proof.
  intros rules. pose proof (decode_graph_rules_encode rules []) as H.
  rewrite app_nil_r in H. exact H.
Qed.

Definition encode_program (p : graph_program) : list nat :=
  graph_start p :: length (graph_rules p) ::
  flat_map encode_graph_rule (graph_rules p).

Definition decode_program (l : list nat) : option graph_program :=
  match l with
  | start :: len :: rest =>
    match decode_graph_rules len rest with
    | Some (rules, []) =>
      Some {| graph_start := start; graph_rules := rules |}
    | _ => None
    end
  | _ => None
  end.

Lemma decode_program_encode : forall p,
  decode_program (encode_program p) = Some p.
Proof.
  intros p. unfold encode_program, decode_program. simpl.
  rewrite decode_graph_rules_encode_nil. simpl.
  destruct p. reflexivity.
Qed.

Lemma encode_program_injective : forall p q,
  encode_program p = encode_program q -> p = q.
Proof.
  intros p q H.
  apply (f_equal decode_program) in H.
  rewrite decode_program_encode in H.
  rewrite decode_program_encode in H.
  injection H as H. exact H.
Qed.

(* 有限字母表版本：list nat -> list bool -> list nat。 *)
Definition encode_program_bits (p : graph_program) : list bool :=
  encode_nats (encode_program p).

Definition decode_program_bits (bits : list bool) : option graph_program :=
  match decode_nats bits with
  | Some ns => decode_program ns
  | None => None
  end.

Theorem decode_program_bits_encode : forall p,
  decode_program_bits (encode_program_bits p) = Some p.
Proof.
  intros p. unfold decode_program_bits, encode_program_bits.
  rewrite decode_nats_encode. apply decode_program_encode.
Qed.
