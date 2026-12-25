(* Exact observation of a binary output frame. Reject non-bits consumed by
   the frame, but deliberately leave arbitrary tape padding after that frame.
   The earlier permissive decoder treated all nonzero symbols as one. *)
From Stdlib Require Import List Bool PeanoNat.
From CoreGraphRice Require Import Base FiniteAlphabet BinaryUniversal GraphCompleteness.
Import ListNotations.
Local Open Scope nat_scope.

Definition wire_nat (n : nat) : list nat := repeat 1 n ++ [0].

Fixpoint strict_read_nat (raw : Output) : option (nat * Output) :=
  match raw with
  | 0 :: rest => Some (0,rest)
  | 1 :: rest =>
      match strict_read_nat rest with
      | Some (n,tail) => Some (S n,tail)
      | None => None
      end
  | _ => None
  end.

Lemma wire_nat_encode : forall n,
  wire_nat n = bits_to_nats (encode_nat n).
Proof.
  induction n; [reflexivity|].
  change (1 :: wire_nat n = 1 :: bits_to_nats (encode_nat n)).
  now rewrite IHn.
Qed.

Lemma strict_read_nat_encode : forall n tail,
  strict_read_nat (wire_nat n ++ tail) = Some (n,tail).
Proof.
  induction n; intro tail; [reflexivity|].
  change (match strict_read_nat (wire_nat n ++ tail) with
          | Some (k,r) => Some (S k,r) | None => None end = Some (S n,tail)).
  now rewrite IHn.
Qed.

Lemma strict_read_nat_exact : forall raw n tail,
  strict_read_nat raw = Some (n,tail) <-> raw = wire_nat n ++ tail.
Proof.
  intros raw n tail. split; [|intros ->; apply strict_read_nat_encode].
  revert n tail. induction raw as [|[|[|a]] rest IH]; intros n tail H; try discriminate.
  - cbn in H. now inversion H.
  - cbn in H. destruct (strict_read_nat rest) as [[k suffix]|] eqn:E; [|discriminate].
    injection H as <- <-. change (1 :: rest = 1 :: (wire_nat k ++ suffix)).
    f_equal. apply IH. reflexivity.
Qed.

Fixpoint strict_read_nats (count : nat) (raw : Output) : option (Output * Output) :=
  match count with
  | 0 => Some ([],raw)
  | S k =>
      match strict_read_nat raw with
      | Some (n,rest) =>
          match strict_read_nats k rest with
          | Some (values,tail) => Some (n :: values,tail)
          | None => None
          end
      | None => None
      end
  end.

Fixpoint wire_nats (xs : Output) : Output :=
  match xs with
  | [] => []
  | n :: rest => wire_nat n ++ wire_nats rest
  end.

Lemma wire_nats_encode : forall xs,
  wire_nats xs = bits_to_nats (encode_nats xs).
Proof.
  induction xs as [|n rest IH]; [reflexivity|].
  cbn [wire_nats encode_nats].
  rewrite wire_nat_encode, IH. unfold bits_to_nats.
  change (map bit_to_nat (encode_nat n) ++ map bit_to_nat (encode_nats rest) =
          map bit_to_nat (encode_nat n ++ encode_nats rest)).
  now rewrite map_app.
Qed.

Lemma strict_read_nats_encode : forall xs tail,
  strict_read_nats (length xs) (wire_nats xs ++ tail) = Some (xs,tail).
Proof.
  induction xs as [|n rest IH]; intro tail; [reflexivity|].
  cbn [length wire_nats strict_read_nats].
  now rewrite <- app_assoc, strict_read_nat_encode, IH.
Qed.

Lemma strict_read_nats_exact : forall k raw values tail,
  strict_read_nats k raw = Some (values,tail) <->
  length values = k /\ raw = wire_nats values ++ tail.
Proof.
  intros k raw values tail. split.
  2: intros [<- ->]; apply strict_read_nats_encode.
  revert raw values tail. induction k as [|k IH]; intros raw values tail Run.
  - cbn [strict_read_nats] in Run. now inversion Run.
  - cbn [strict_read_nats] in Run.
    destruct (strict_read_nat raw) as [[n rest]|] eqn:Head; [|discriminate].
    destruct (strict_read_nats k rest) as [[xs suffix]|] eqn:Tail; [|discriminate].
    injection Run as <- <-.
    apply strict_read_nat_exact in Head. destruct (IH _ _ _ Tail) as [Size Rest].
    split; [cbn [length]; now rewrite Size|].
    cbn [wire_nats]. now rewrite Head, Rest, app_assoc.
Qed.

Definition strict_decode_binary_output (raw : Output) : option Output :=
  match strict_read_nat raw with
  | Some (count,rest) => option_map fst (strict_read_nats count rest)
  | None => None
  end.

Lemma wire_output_encode : forall xs,
  wire_nat (length xs) ++ wire_nats xs = encode_binary_output xs.
Proof.
  intros. unfold encode_binary_output.
  rewrite wire_nat_encode, wire_nats_encode. unfold bits_to_nats. now rewrite map_app.
Qed.

Theorem strict_decode_binary_output_exact : forall raw y,
  strict_decode_binary_output raw = Some y <->
  exists pad, raw = encode_binary_output y ++ pad.
Proof.
  intros raw y. split.
  - unfold strict_decode_binary_output.
    destruct (strict_read_nat raw) as [[count xs]|] eqn:H; [|discriminate].
    destruct (strict_read_nats count xs) as [[ys pad]|] eqn:R; [|discriminate].
    cbn [option_map fst]. intros E. injection E as <-.
    apply strict_read_nat_exact in H. apply strict_read_nats_exact in R as [<- ->].
    exists pad. rewrite <- wire_output_encode. now rewrite app_assoc in H.
  - intros [pad ->]. rewrite <- wire_output_encode, <- app_assoc.
    unfold strict_decode_binary_output.
    now rewrite strict_read_nat_encode, strict_read_nats_encode.
Qed.

(* Bridge to the repository's earlier prefix requirement without allowing a
   scratch marker inside the accepted frame. *)
Theorem binary_universal_iff_strict_observation : forall u,
  binary_universal_statement u <->
  forall p x y, graph_computes p x y <->
    exists raw, graph_computes u (encode_binary_input p x) raw /\
                strict_decode_binary_output raw = Some y.
Proof.
  intro u. unfold binary_universal_statement.
  assert (Bridge : forall p x y,
    (exists pad, graph_computes u (encode_binary_input p x) (encode_binary_output y ++ pad)) <->
    (exists raw, graph_computes u (encode_binary_input p x) raw /\
                 strict_decode_binary_output raw = Some y)).
  { intros p x y. split.
    - intros [pad G]. exists (encode_binary_output y ++ pad). split; [exact G|].
      apply strict_decode_binary_output_exact. now exists pad.
    - intros [raw [G D]]. apply strict_decode_binary_output_exact in D as [pad ->].
      now exists pad. }
  split; intros H p x y.
  - exact (iff_trans (H p x y) (Bridge p x y)).
  - exact (iff_trans (H p x y) (iff_sym (Bridge p x y))).
Qed.

Example strict_rejects_marker_in_frame :
  strict_decode_binary_output [1;0;2;0] = None.
Proof. reflexivity. Qed.

Example strict_ignores_marker_after_frame :
  strict_decode_binary_output [1;0;1;0;2] = Some [1].
Proof. reflexivity. Qed.

Lemma strict_binary_output_agrees_on_accepted_frames : forall raw y,
  strict_decode_binary_output raw = Some y ->
  decode_binary_output raw = Some y.
Proof.
  intros raw y Strict. apply strict_decode_binary_output_exact in Strict as [pad ->].
  apply decode_binary_output_encode.
Qed.
