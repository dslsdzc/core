(* Strict result observations may be undefined even after the source halts.
   A non-bit seal separates the exact logical result from physical scratch:
   ignored cells cannot complete a truncated frame or repair a bad byte. *)
From Stdlib Require Import List.
From CoreGraphRice Require Import StrictBinaryOutput.
Import ListNotations.
Local Open Scope nat_scope.

Definition sealed_tape (raw scratch : list nat) := raw ++ 2 :: scratch.
Definition seal_rest {A : Type} (scratch : list nat) (parsed : A * list nat) :=
  (fst parsed, sealed_tape (snd parsed) scratch).

Lemma strict_read_nat_sealed : forall raw scratch,
  strict_read_nat (sealed_tape raw scratch) =
    option_map (seal_rest scratch) (strict_read_nat raw).
Proof.
  induction raw as [|[|[|a]] raw IH]; intro scratch; try reflexivity.
  change ((match strict_read_nat (sealed_tape raw scratch) with
     | Some (n,rest) => Some (S n,rest) | None => None end) =
    option_map (seal_rest scratch)
      (match strict_read_nat raw with
       | Some (n,rest) => Some (S n,rest) | None => None end)).
  rewrite IH. now destruct (strict_read_nat raw) as [[n rest]|].
Qed.

Lemma strict_read_nats_sealed : forall count raw scratch,
  strict_read_nats count (sealed_tape raw scratch) =
    option_map (seal_rest scratch) (strict_read_nats count raw).
Proof.
  induction count as [|count IH]; intros raw scratch; [reflexivity|].
  cbn [strict_read_nats]. rewrite strict_read_nat_sealed.
  destruct (strict_read_nat raw) as [[n rest]|]; [|reflexivity].
  cbn [option_map seal_rest fst snd]. rewrite IH.
  now destruct (strict_read_nats count rest) as [[values tail]|].
Qed.

Theorem strict_decode_sealed_tape : forall raw scratch,
  strict_decode_binary_output (sealed_tape raw scratch) =
    strict_decode_binary_output raw.
Proof.
  intros raw scratch. unfold strict_decode_binary_output. rewrite strict_read_nat_sealed.
  destruct (strict_read_nat raw) as [[count rest]|]; [|reflexivity].
  cbn [option_map seal_rest fst snd]. rewrite strict_read_nats_sealed.
  now destruct (strict_read_nats count rest) as [[values tail]|].
Qed.

(* In contrast, arbitrary zero padding is observably different on truncation. *)
Example unsealed_padding_can_complete_a_frame :
  strict_decode_binary_output [1;0] = None /\
  strict_decode_binary_output [1;0;0] = Some [0].
Proof. now split. Qed.
