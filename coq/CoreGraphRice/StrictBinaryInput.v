(* Strict, self-delimiting query reader at the reference-codec level.
   Both subframes share the output framing grammar. The exact remainder is
   returned unchanged; no input length or delimiter is supplied by the
   caller. This is not a native graph implementation of the parser. *)
From Stdlib Require Import List Bool PeanoNat.
From CoreGraphRice Require Import Base TM TMCode GraphRewrite ProgramEncoding
  BinaryUniversal StrictBinaryOutput.
Import ListNotations.
Local Open Scope nat_scope.

Definition strict_read_frame (raw : Input) : option (Input * Input) :=
  match strict_read_nat raw with
  | Some (n,rest) => strict_read_nats n rest
  | None => None
  end.

Theorem strict_read_frame_exact : forall raw values tail,
  strict_read_frame raw = Some (values,tail) <->
  raw = encode_binary_output values ++ tail.
Proof.
  intros raw values tail. split.
  - unfold strict_read_frame.
    destruct (strict_read_nat raw) as [[n rest]|] eqn:H; [|discriminate].
    intros Run. apply strict_read_nat_exact in H.
    apply strict_read_nats_exact in Run as [<- ->].
    rewrite <- wire_output_encode. now rewrite app_assoc in H.
  - intros ->. unfold strict_read_frame.
    rewrite <- wire_output_encode, <- app_assoc, strict_read_nat_encode.
    apply strict_read_nats_encode.
Qed.

Lemma take_opt_exact_remainder : forall k (raw head tail : list nat),
  take_opt k raw = Some (head,tail) ->
  length head = k /\ raw = head ++ tail.
Proof.
  induction k as [|k IH]; intros raw head tail H.
  - cbn [take_opt] in H. now inversion H.
  - destruct raw as [|a rest]; [discriminate|].
    cbn [take_opt] in H.
    destruct (take_opt k rest) as [[xs suffix]|] eqn:E; [|discriminate].
    injection H as <- <-. destruct (IH _ _ _ E) as [L ->]. simpl. now rewrite L.
Qed.

Lemma graph_rule_decode_canonical : forall l r,
  decode_graph_rule l = Some r -> l = encode_graph_rule r.
Proof.
  intros [|a [|b [|c [|d [|tag [|extra rest]]]]]] r H; try discriminate.
  destruct tag as [|[|tag]]; inversion H; reflexivity.
Qed.

Lemma graph_rules_decode_canonical : forall k raw rules rest,
  decode_graph_rules k raw = Some (rules,rest) ->
  length rules = k /\ raw = flat_map encode_graph_rule rules ++ rest.
Proof.
  induction k as [|k IH]; intros raw rules rest H.
  - cbn [decode_graph_rules] in H. now inversion H.
  - cbn [decode_graph_rules] in H.
    destruct (take_opt 5 raw) as [[candidate tail]|] eqn:C; [|discriminate].
    destruct (decode_graph_rule candidate) as [r|] eqn:R; [|discriminate].
    destruct (decode_graph_rules k tail) as [[rs suffix]|] eqn:T; [|discriminate].
    injection H as <- <-.
    destruct (take_opt_exact_remainder _ _ _ _ C) as [_ ->].
    apply graph_rule_decode_canonical in R as ->.
    destruct (IH _ _ _ T) as [Length ->].
    split; [cbn [length]; now rewrite Length|].
    cbn [flat_map]. now rewrite app_assoc.
Qed.

Lemma decode_program_canonical : forall code p,
  decode_program code = Some p -> code = encode_program p.
Proof.
  intros [|start [|count raw]] p H; try discriminate.
  cbn [decode_program] in H.
  destruct (decode_graph_rules count raw) as [[rules [|a tail]]|] eqn:R; try discriminate.
  injection H as <-.
  destruct (graph_rules_decode_canonical _ _ _ _ R) as [<- ->].
  unfold encode_program. simpl. now rewrite app_nil_r.
Qed.

Definition strict_read_binary_query (raw : Input)
    : option ((graph_program * Input) * Input) :=
  match strict_read_frame raw with
  | Some (code, rest) =>
      match decode_program code, strict_read_frame rest with
      | Some p, Some (x,tail) => Some ((p,x),tail)
      | _, _ => None
      end
  | None => None
  end.

Lemma binary_query_is_two_frames : forall p x,
  encode_binary_input p x =
  encode_binary_output (encode_program p) ++ encode_binary_output x.
Proof.
  intros. unfold encode_binary_input, encode_binary_output, bits_to_nats.
  now rewrite <- map_app, <- !app_assoc.
Qed.

Theorem strict_read_binary_query_exact : forall raw p x tail,
  strict_read_binary_query raw = Some ((p,x),tail) <->
  raw = encode_binary_input p x ++ tail.
Proof.
  intros raw p x tail. split.
  - unfold strict_read_binary_query.
    destruct (strict_read_frame raw) as [[code rest]|] eqn:H; [|discriminate].
    destruct (decode_program code) as [machine|] eqn:D; [|discriminate].
    destruct (strict_read_frame rest) as [[input suffix]|] eqn:R; [|discriminate].
    intros Run. injection Run as <- <- <-.
    apply strict_read_frame_exact in H, R. apply decode_program_canonical in D.
    now rewrite H, R, D, app_assoc, <- binary_query_is_two_frames.
  - intros ->. unfold strict_read_binary_query.
    rewrite binary_query_is_two_frames, <- app_assoc.
    assert (First : strict_read_frame
        (encode_binary_output (encode_program p) ++ (encode_binary_output x ++ tail)) =
        Some (encode_program p, encode_binary_output x ++ tail)).
    { now apply strict_read_frame_exact. }
    assert (Second : strict_read_frame (encode_binary_output x ++ tail) = Some (x,tail)).
    { now apply strict_read_frame_exact. }
    now rewrite First, decode_program_encode, Second.
Qed.

Corollary strict_read_binary_query_encode : forall p x,
  strict_read_binary_query (encode_binary_input p x) = Some ((p,x),[]).
Proof.
  intros. apply strict_read_binary_query_exact. now rewrite app_nil_r.
Qed.

Corollary binary_query_prefix_free : forall p x q y tail,
  encode_binary_input p x ++ tail = encode_binary_input q y ->
  p = q /\ x = y /\ tail = [].
Proof.
  intros p x q y tail E.
  assert (WithTail : strict_read_binary_query (encode_binary_input p x ++ tail) =
    Some ((p,x),tail)).
  { now apply strict_read_binary_query_exact. }
  rewrite E, strict_read_binary_query_encode in WithTail.
  now inversion WithTail.
Qed.
