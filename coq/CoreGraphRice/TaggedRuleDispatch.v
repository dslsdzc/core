(* Reference dispatch over the physical tag layout emitted by the parser.
   Do not confuse this executable Rocq reference with native graph rules:
   NativeUnaryCompare provides the separately verified native comparison. *)
From Stdlib Require Import List Bool PeanoNat.
From CoreGraphRice Require Import Base TM TMCode GraphRewrite ProgramEncoding GraphCompleteness BinaryUniversal NativeBinaryIO NativeLengthParser.
Import ListNotations.
Local Open Scope nat_scope.

Fixpoint read_tagged_nat (cells : list nat) : option (nat * list nat) :=
  match cells with
  | 7 :: rest => Some (0, rest)
  | 6 :: rest =>
      match read_tagged_nat rest with
      | Some (n, suffix) => Some (S n, suffix)
      | None => None
      end
  | _ => None
  end.

Lemma read_tagged_nat_exact : forall n suffix,
  read_tagged_nat (tagged_nat n ++ suffix) = Some (n,suffix).
Proof.
  unfold tagged_nat. induction n; intro suffix; cbn [repeat app read_tagged_nat].
  - reflexivity.
  - now rewrite IHn.
Qed.

Fixpoint read_tagged_fields (count : nat) (cells : list nat)
  : option (list nat * list nat) :=
  match count with
  | 0 => Some ([], cells)
  | S k =>
      match read_tagged_nat cells with
      | None => None
      | Some (n, rest) =>
          match read_tagged_fields k rest with
          | Some (fields, suffix) => Some (n :: fields, suffix)
          | None => None
          end
      end
  end.

Lemma read_tagged_fields_exact : forall fields suffix,
  read_tagged_fields (length fields) (tagged_values fields ++ suffix) =
  Some (fields,suffix).
Proof.
  induction fields as [|n fields IH]; intro suffix; [reflexivity|].
  change (read_tagged_fields (S (length fields))
    ((tagged_nat n ++ tagged_values fields) ++ suffix) = Some (n :: fields,suffix)).
  rewrite <- app_assoc. cbn [read_tagged_fields]. now rewrite read_tagged_nat_exact, IH.
Qed.

(* Outer option reports invalid rows; the inner option distinguishes a
   well-formed comparison that found no match from one that did. *)
Fixpoint dispatch_tagged_rows (count q a : nat) (cells : list nat)
  : option (option graph_rule) :=
  match count with
  | 0 => Some None
  | S k =>
      match read_tagged_fields 5 cells with
      | None => None
      | Some (fields, suffix) =>
          match decode_graph_rule fields with
          | None => None
          | Some r =>
              if rule_matches r q a then Some (Some r)
              else dispatch_tagged_rows k q a suffix
          end
      end
  end.

Theorem dispatch_tagged_rows_exact : forall rules q a tail,
  dispatch_tagged_rows (length rules) q a
    (tagged_values (flat_map encode_graph_rule rules) ++ tail) =
  Some (find_rule rules q a).
Proof.
  induction rules as [|r rules IH]; intros q a tail; [reflexivity|].
  change (dispatch_tagged_rows (S (length rules)) q a
    (tagged_values (encode_graph_rule r ++ flat_map encode_graph_rule rules) ++ tail)
    = Some (if rule_matches r q a then Some r else find_rule rules q a)).
  unfold tagged_values at 1. rewrite flat_map_app, <- app_assoc.
  cbn [dispatch_tagged_rows].
  replace 5 with (length (encode_graph_rule r)) at 1
    by (symmetry; exact (encode_graph_rule_length r)).
  rewrite read_tagged_fields_exact, decode_graph_rule_encode.
  destruct (rule_matches r q a); [reflexivity|apply IH].
Qed.

Fixpoint row_frame_payload (cells : list nat) : option (list nat) :=
  match cells with
  | 4 :: rest => Some rest
  | 5 :: rest => row_frame_payload rest
  | _ => None
  end.

Lemma row_frame_payload_exact : forall n rest,
  row_frame_payload (repeat 5 n ++ 4 :: rest) = Some rest.
Proof. induction n; intros; [reflexivity|apply IHn]. Qed.

Definition dispatch_tagged_frame (q a : nat) (cells : list nat)
  : option (option graph_rule) :=
  (* On parser output the outer frame length has already been checked.
     Start state is independent of the key used for the current step. *)
  match row_frame_payload cells with
  | None => None
  | Some rest =>
      match read_tagged_fields 2 rest with
      | Some ([_;count], rows) => dispatch_tagged_rows count q a rows
      | _ => None
      end
  end.

Lemma tagged_values_app : forall l r,
  tagged_values (l ++ r) = tagged_values l ++ tagged_values r.
Proof. intros; apply flat_map_app. Qed.

Theorem dispatch_tagged_frame_exact : forall p q a tail,
  dispatch_tagged_frame q a (tagged_frame (encode_program p) ++ tail) =
  Some (find_rule (graph_rules p) q a).
Proof.
  intros p q a tail. unfold dispatch_tagged_frame, tagged_frame.
  rewrite <- app_assoc. cbn [app]. rewrite row_frame_payload_exact.
  replace (encode_program p) with
    ([graph_start p; length (graph_rules p)] ++ flat_map encode_graph_rule (graph_rules p))
    by reflexivity.
  rewrite tagged_values_app, <- app_assoc.
  change (match read_tagged_fields (length [graph_start p; length (graph_rules p)])
      (tagged_values [graph_start p; length (graph_rules p)] ++
        (tagged_values (flat_map encode_graph_rule (graph_rules p)) ++ tail)) with
    | Some ([_;count], rows) => dispatch_tagged_rows count q a rows
    | _ => None
    end = Some (find_rule (graph_rules p) q a)).
  rewrite read_tagged_fields_exact. apply dispatch_tagged_rows_exact.
Qed.

Theorem native_parser_output_dispatches_exactly : forall p x q a tail raw,
  binary_tape tail ->
  graph_computes native_length_parser (encode_binary_input p x ++ tail) raw ->
  dispatch_tagged_frame q a (tl raw) = Some (find_rule (graph_rules p) q a).
Proof.
  intros p x q a tail raw Binary Run.
  pose proof (native_graph_output_unique _ _ _ _ Run
    (native_length_parser_marks_query p x tail Binary)) as E.
  subst raw. apply dispatch_tagged_frame_exact.
Qed.

Example duplicate_rule_first_wins :
  let first := GraphRule 2 3 4 5 GoLeft in
  let second := GraphRule 2 3 6 7 GoRight in
  let frame := tagged_frame (encode_program (GraphProgram 0 [first;second])) in
  dispatch_tagged_frame 2 3 frame = Some (Some first).
Proof. vm_compute. reflexivity. Qed.

Example dispatch_skips_only_matching_state_or_symbol :
  let wrongSymbol := GraphRule 2 7 8 9 GoRight in
  let wrongState := GraphRule 8 3 6 7 GoLeft in
  let good := GraphRule 2 3 5 4 GoRight in
  let frame := tagged_frame (encode_program (GraphProgram 0 [wrongSymbol;wrongState;good])) in
  dispatch_tagged_frame 2 3 frame = Some (Some good).
Proof. vm_compute. reflexivity. Qed.
