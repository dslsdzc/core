(* Raw outputs expose the entire allocated tape. This permits a decidable
   nontrivial extensional property. For the machine-level statement we fix
   an explicit searchable serialization: a unary directory entry for the
   initial (start, blank) rule bucket, then the existing lossless rule table.
   This does not claim that a native graph converts arbitrary encodings to
   this representation. *)
From Stdlib Require Import Bool List Arith.
From CoreGraphRice Require Import Base TM Graph GraphRewrite GraphCompleteness
  ProgramEncoding GraphDecider OutputLength.
Import ListNotations.
Local Open Scope nat_scope.

Definition empty_singleton (p : graph_program) : Prop :=
  exists y, graph_computes p [] y /\ length y = 1.

Lemma empty_singleton_extensional : forall p q,
  (forall x y, graph_computes p x y <-> graph_computes q x y) ->
  (empty_singleton p <-> empty_singleton q).
Proof.
  intros p q Eq. unfold empty_singleton. split;
    intros [y [Run Length]]; exists y; split; [now apply Eq|exact Length|now apply Eq|exact Length].
Qed.

Definition one_move := GraphProgram 0 [GraphRule 0 0 1 3 GoRight].

Lemma empty_singleton_nontrivial :
  empty_singleton p_short /\ ~ empty_singleton one_move.
Proof.
  split.
  - exists [0]. split; [exact p_short_computes|reflexivity].
  - intro H. apply (proj2 (empty_singleton_output_reflect one_move)) in H.
    discriminate.
Qed.

Definition initial_bucket (p : graph_program) : list graph_rule :=
  filter (fun r => rule_matches r (graph_start p) 0) (graph_rules p).

Lemma empty_bucket_find_none : forall rules q a,
  filter (fun r => rule_matches r q a) rules = [] <->
  find_rule rules q a = None.
Proof.
  intros rules q a. induction rules as [|r rest IH].
  - simpl. tauto.
  - cbn [filter find_rule].
    destruct (rule_matches r q a); [split; discriminate|exact IH].
Qed.

Definition indexed_graph_code (p : graph_program) : Input :=
  repeat 1 (length (initial_bucket p)) ++
    2 :: map code_symbol (encode_program_bits p).

Fixpoint drop_bucket (code : Input) : option Input :=
  match code with
  | 1 :: rest => drop_bucket rest
  | 2 :: rest => Some rest
  | _ => None
  end.

Definition indexed_graph_decode (code : Input) : option graph_program :=
  match drop_bucket code with
  | Some rest => decode_program_bits (map (Nat.eqb 2) rest)
  | None => None
  end.

Lemma drop_bucket_directory : forall count rest,
  drop_bucket (repeat 1 count ++ 2 :: rest) = Some rest.
Proof. induction count; intros; cbn; auto. Qed.

Theorem indexed_graph_codec_roundtrip : forall p,
  indexed_graph_decode (indexed_graph_code p) = Some p.
Proof.
  intro p. unfold indexed_graph_decode, indexed_graph_code.
  now rewrite drop_bucket_directory, code_symbol_roundtrip, decode_program_bits_encode.
Qed.

(* Move from the canonical blank to the directory. Immediate separator means
   an empty bucket, while a unary tally cell means at least one matching rule.
   Both branches leave the machine in a state with no outgoing rule. *)
Definition bucket_decider : graph_program :=
  GraphProgram 0
    [GraphRule 0 0 1 0 GoRight;
     GraphRule 1 1 2 1 GoRight;
     GraphRule 1 2 3 2 GoRight].

Lemma bucket_decider_executes : forall count rest,
  exists s,
    native_run bucket_decider
      (native_initial bucket_decider (repeat 1 count ++ 2 :: rest)) 2 = Some s /\
    (graph_state_label [3] (snap_state s) = true <-> count = 0).
Proof.
  intros [|count] rest.
  - eexists. split; [reflexivity|]. simpl. tauto.
  - eexists. split; [reflexivity|]. simpl. split; discriminate.
Qed.

Theorem raw_empty_singleton_decided_by_native_graph :
  GraphDecider indexed_graph_code empty_singleton.
Proof.
  exists bucket_decider, [3]. intro p.
  unfold indexed_graph_code.
  destruct (bucket_decider_executes (length (initial_bucket p))
      (map code_symbol (encode_program_bits p))) as [s [Run Accept]].
  exists 2, s. split; [exact Run|].
  rewrite Accept, length_zero_iff_nil.
  unfold initial_bucket.
  rewrite empty_bucket_find_none.
  unfold empty_singleton.
  rewrite <- empty_singleton_output_reflect, empty_singleton_single_lookup.
  destruct (find_rule (graph_rules p) (graph_start p) 0); [split; discriminate|tauto].
Qed.

Theorem raw_graph_rice_fails_for_indexed_code :
  ~ (forall P : graph_program -> Prop,
      (forall p q, (forall x y, graph_computes p x y <-> graph_computes q x y) ->
        (P p <-> P q)) ->
      (exists p, P p) -> (exists p, ~ P p) ->
      ~ GraphDecider indexed_graph_code P).
Proof.
  intro General.
  destruct empty_singleton_nontrivial as [Positive Negative].
  exact (General empty_singleton empty_singleton_extensional
    (ex_intro _ p_short Positive) (ex_intro _ one_move Negative)
    raw_empty_singleton_decided_by_native_graph).
Qed.
