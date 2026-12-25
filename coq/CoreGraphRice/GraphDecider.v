(* Route 3 directly in the graph rewrite model. A decider is a finite rule
   table whose final control label supplies an answer, not a Rocq function
   taking a graph program as input. The diagonal adds finitely many rules. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation
  FiniteAlphabet TMCode ProgramEncoding GraphCompleteness.
Import ListNotations.
Local Open Scope nat_scope.

Definition graph_control_states (p : graph_program) : list nat :=
  graph_start p :: map rule_next_state (graph_rules p).

Definition graph_symbols (p : graph_program) (alphabet : list nat) : list nat :=
  0 :: alphabet ++ map rule_write_symbol (graph_rules p).

Definition graph_sink (p : graph_program) : nat :=
  S (fold_right Nat.max 0
    (graph_control_states p ++ map rule_state (graph_rules p))).

Definition sink_rule (p : graph_program) (q a : nat) : graph_rule :=
  GraphRule q a (graph_sink p) 0 GoRight.

Definition sink_rules (p : graph_program) (alphabet : list nat)
    (accept : nat -> bool) : list graph_rule :=
  flat_map (fun q => map (sink_rule p q) (graph_symbols p alphabet))
    (graph_sink p :: filter accept (graph_control_states p)).

Definition reject_graph_to_halt (p : graph_program) (alphabet : list nat)
    (accept : nat -> bool) : graph_program :=
  GraphProgram (graph_start p) (graph_rules p ++ sink_rules p alphabet accept).

Lemma graph_max_contains : forall l a, In a l -> a <= fold_right Nat.max 0 l.
Proof.
  induction l as [|x xs IH]; intros a H; simpl in *; [contradiction|].
  destruct H as [<-|H].
  - apply Nat.le_max_l.
  - eapply Nat.le_trans; [now apply IH | apply Nat.le_max_r].
Qed.

Lemma graph_sink_fresh : forall p r, In r (graph_rules p) -> rule_state r <> graph_sink p.
Proof.
  intros p r H E.
  assert (I: In (rule_state r)
      (graph_control_states p ++ map rule_state (graph_rules p))).
  { apply in_app_iff. right. now apply in_map. }
  pose proof (graph_max_contains _ _ I). unfold graph_sink in E. lia.
Qed.

Lemma lookup_rule_found : forall rules q a r,
  find_rule rules q a = Some r -> In r rules /\ rule_matches r q a = true.
Proof.
  induction rules as [|h tl IH]; intros q a r E; simpl in E; [discriminate|].
  destruct (rule_matches h q a) eqn:H.
  - inversion E; subst. split; [now left|exact H].
  - destruct (IH _ _ _ E) as [I M]. split; [now right|exact M].
Qed.

Lemma lookup_rule_missing : forall rules q a r,
  In r rules -> rule_matches r q a = true -> find_rule rules q a <> None.
Proof.
  induction rules as [|h tl IH]; intros q a r I M E; simpl in I; [contradiction|].
  simpl in E. destruct I as [<-|I]; [now rewrite M in E|].
  destruct (rule_matches h q a); [discriminate|].
  exact (IH _ _ _ I M E).
Qed.

Lemma lookup_rule_concat : forall l k q a,
  find_rule (l ++ k) q a =
  match find_rule l q a with Some r => Some r | None => find_rule k q a end.
Proof.
  induction l as [|r l IH]; intros k q a; simpl; [reflexivity|].
  destruct (rule_matches r q a); [reflexivity|apply IH].
Qed.

Lemma lookup_sink_exists : forall p alphabet accept q a,
  In q (graph_sink p :: filter accept (graph_control_states p)) ->
  In a (graph_symbols p alphabet) ->
  exists r, find_rule (sink_rules p alphabet accept) q a = Some r.
Proof.
  intros p alphabet accept q a Q A.
  assert (I : In (sink_rule p q a) (sink_rules p alphabet accept)).
  { unfold sink_rules. apply in_flat_map. exists q. split; [exact Q|now apply in_map]. }
  assert (M : rule_matches (sink_rule p q a) q a = true).
  { unfold rule_matches, sink_rule. simpl. now rewrite !Nat.eqb_refl. }
  destruct (find_rule (sink_rules p alphabet accept) q a) eqn:E; [eauto|].
  exfalso. exact (lookup_rule_missing _ _ _ _ I M E).
Qed.

Lemma lookup_sink_target : forall p alphabet accept q a r,
  find_rule (sink_rules p alphabet accept) q a = Some r ->
  rule_next_state r = graph_sink p /\ rule_write_symbol r = 0.
Proof.
  intros p alphabet accept q a r E.
  apply lookup_rule_found in E as [I _].
  unfold sink_rules in I. apply in_flat_map in I as [q' [_ I]].
  apply in_map_iff in I as [a' [<- _]]. split; reflexivity.
Qed.

Definition snapshot_symbols (symbols : list nat) (s : snapshot) : Prop :=
  Forall (fun a => In a symbols) (snap_left s) /\
  In (snap_head s) symbols /\ Forall (fun a => In a symbols) (snap_right s).

Lemma rule_result_keeps_symbols : forall symbols s r,
  In 0 symbols -> In (rule_write_symbol r) symbols ->
  snapshot_symbols symbols s -> snapshot_symbols symbols (rule_result s r).
Proof.
  intros symbols [q l a rs z] r Z W [L [A R]].
  destruct (rule_direction r) eqn:D; unfold rule_result; rewrite D;
    unfold snapshot_symbols; simpl in *.
  - destruct l as [|i tl]; [repeat split; auto using Forall_nil, Forall_cons|].
    inversion L; repeat split; auto using Forall_nil, Forall_cons.
  - destruct rs as [|i tl]; [repeat split; auto using Forall_nil, Forall_cons|].
    inversion R; repeat split; auto using Forall_nil, Forall_cons.
Qed.

Fixpoint native_run (p : graph_program) (s : snapshot) (fuel : nat) : option snapshot :=
  match fuel with
  | 0 => match find_rule (graph_rules p) (snap_state s) (snap_head s) with
         | None => Some s | Some _ => None end
  | S k => match find_rule (graph_rules p) (snap_state s) (snap_head s) with
           | None => Some s | Some r => native_run p (rule_result s r) k end
  end.

Lemma native_run_lookup : forall p s fuel,
  native_run p s fuel =
    match find_rule (graph_rules p) (snap_state s) (snap_head s), fuel with
    | None, _ => Some s
    | Some _, 0 => None
    | Some r, S k => native_run p (rule_result s r) k
    end.
Proof. intros p s [|k]; reflexivity. Qed.

Lemma lookup_reject_still_halts : forall p alphabet accept q a,
  In q (graph_control_states p) -> accept q = false ->
  find_rule (sink_rules p alphabet accept) q a = None.
Proof.
  intros p alphabet accept q a Q A.
  destruct (find_rule (sink_rules p alphabet accept) q a) as [r|] eqn:R;
    [|reflexivity].
  exfalso. apply lookup_rule_found in R as [I M].
  unfold sink_rules in I. apply in_flat_map in I as [q' [I J]].
  apply in_map_iff in J as [a' [<- _]].
  unfold rule_matches, sink_rule in M. simpl in M.
  apply andb_true_iff in M as [M _]. apply Nat.eqb_eq in M. subst q'.
  destruct I as [F|I].
  - assert (H : In q (graph_control_states p ++ map rule_state (graph_rules p))).
    { apply in_app_iff. now left. }
    pose proof (graph_max_contains _ _ H). unfold graph_sink in F. lia.
  - apply filter_In in I as [_ I]. congruence.
Qed.

Lemma lookup_original_sink_none : forall p a,
  find_rule (graph_rules p) (graph_sink p) a = None.
Proof.
  intros p a.
  destruct (find_rule (graph_rules p) (graph_sink p) a) as [r|] eqn:F;
    [|reflexivity].
  apply lookup_rule_found in F as [I M].
  unfold rule_matches in M. apply andb_true_iff in M as [M _].
  apply Nat.eqb_eq in M. exfalso. exact (graph_sink_fresh p r I M).
Qed.

Lemma native_sink_run_none : forall p alphabet accept fuel s,
  snap_state s = graph_sink p ->
  snapshot_symbols (graph_symbols p alphabet) s ->
  native_run (reject_graph_to_halt p alphabet accept) s fuel = None.
Proof.
  intros p alphabet accept fuel. induction fuel as [|k IH]; intros s Q T;
    destruct (lookup_sink_exists p alphabet accept (snap_state s) (snap_head s))
      as [r R]; try solve [now left | exact (proj1 (proj2 T))].
  all: assert (E: find_rule (graph_rules p) (snap_state s) (snap_head s) = None)
    by (rewrite Q; apply lookup_original_sink_none).
  all: rewrite native_run_lookup; simpl graph_rules; rewrite lookup_rule_concat, E, R.
  - reflexivity.
  - apply lookup_sink_target in R as [N W].
    apply IH.
    + unfold rule_result. now destruct (rule_direction r).
    + apply rule_result_keeps_symbols; [now left|rewrite W; now left|exact T].
Qed.

Lemma native_reject_run : forall p alphabet accept fuel s,
  In (snap_state s) (graph_control_states p) ->
  snapshot_symbols (graph_symbols p alphabet) s ->
  native_run (reject_graph_to_halt p alphabet accept) s fuel =
    match native_run p s fuel with
    | Some last => if accept (snap_state last) then None else Some last
    | None => None
    end.
Proof.
  intros p alphabet accept fuel. induction fuel as [|k IH]; intros s Q T;
    rewrite (native_run_lookup (reject_graph_to_halt p alphabet accept)),
            (native_run_lookup p);
    simpl graph_rules; rewrite lookup_rule_concat;
    destruct (find_rule (graph_rules p) (snap_state s) (snap_head s))
      as [r|] eqn:E.
  - reflexivity.
  - destruct (accept (snap_state s)) eqn:A.
    + destruct (lookup_sink_exists p alphabet accept (snap_state s) (snap_head s))
        as [r R]; [right; now apply filter_In|exact (proj1 (proj2 T))|].
      now rewrite R.
    + now rewrite (lookup_reject_still_halts p alphabet accept _ _ Q A).
  - apply IH.
    + apply lookup_rule_found in E as [I _].
      unfold rule_result, graph_control_states. destruct (rule_direction r);
        simpl; right; now apply in_map.
    + apply rule_result_keeps_symbols; [now left| |exact T].
      apply lookup_rule_found in E as [I _].
      right. apply in_app_iff. right. now apply in_map.
  - destruct (accept (snap_state s)) eqn:A.
    + destruct (lookup_sink_exists p alphabet accept (snap_state s) (snap_head s))
        as [r R]; [right; now apply filter_In|exact (proj1 (proj2 T))|].
      rewrite R. apply lookup_sink_target in R as [N W].
      apply native_sink_run_none.
      * unfold rule_result. now destruct (rule_direction r).
      * apply rule_result_keeps_symbols; [now left|rewrite W; now left|exact T].
    + now rewrite (lookup_reject_still_halts p alphabet accept _ _ Q A).
Qed.

Lemma native_run_sound : forall p fuel s t,
  valid_tm_config s -> native_run p s fuel = Some t ->
  graph_steps p (encode_config s) (encode_config t) /\
  graph_step p (encode_config t) = None.
Proof.
  intros p fuel. induction fuel as [|k IH]; intros s t V H;
    rewrite native_run_lookup in H;
    destruct (find_rule (graph_rules p) (snap_state s) (snap_head s))
      as [r|] eqn:E.
  - discriminate.
  - inversion H; subst. split; [constructor|].
    rewrite graph_step_encode_rule_cases; [now rewrite E | exact V].
  - apply IH in H as [P F]; [|now apply rule_result_valid].
    split; [|exact F]. eapply GraphStepsStep; [|exact P].
    rewrite graph_step_encode_rule_cases; [now rewrite E | exact V].
  - inversion H; subst. split; [constructor|].
    rewrite graph_step_encode_rule_cases; [now rewrite E | exact V].
Qed.

Lemma native_run_complete : forall p g g',
  graph_steps p g g' -> graph_step p g' = None ->
  forall s, g = encode_config s -> valid_tm_config s ->
  exists fuel t, native_run p s fuel = Some t /\ g' = encode_config t.
Proof.
  intros p g g' P. induction P as [g|g g1 g' E P IH]; intros F s G V.
  - subst g. rewrite graph_step_encode_rule_cases in F; [|exact V].
    exists 0, s. split; [|reflexivity].
    rewrite native_run_lookup.
    destruct (find_rule (graph_rules p) (snap_state s) (snap_head s));
      [discriminate F|reflexivity].
  - subst g. rewrite graph_step_encode_rule_cases in E; [|exact V].
    destruct (find_rule (graph_rules p) (snap_state s) (snap_head s))
      as [r|] eqn:R; [|discriminate E].
    injection E as E. symmetry in E.
    destruct (IH F _ E (rule_result_valid _ _ V)) as [k [t [H T]]].
    exists (S k), t. split; [|exact T].
    rewrite native_run_lookup, R. exact H.
Qed.

Lemma native_run_stable : forall p fuel s t,
  native_run p s fuel = Some t ->
  forall k, native_run p s (fuel + k) = Some t.
Proof.
  intros p fuel. induction fuel as [|f IH]; intros s t H k;
    rewrite native_run_lookup in H;
    rewrite native_run_lookup;
    destruct (find_rule (graph_rules p) (snap_state s) (snap_head s))
      as [r|] eqn:E; simpl in *.
  - discriminate H.
  - exact H.
  - now apply IH.
  - exact H.
Qed.

Lemma native_run_unique : forall p s k l a b,
  native_run p s k = Some a -> native_run p s l = Some b -> a = b.
Proof.
  intros p s k l a b A B.
  pose proof (native_run_stable p k s a A l) as H.
  pose proof (native_run_stable p l s b B k) as K.
  rewrite (Nat.add_comm l k) in K. congruence.
Qed.

Definition native_initial (p : graph_program) (x : Input) : snapshot :=
  Snapshot (graph_start p) [] 0 x 1%Z.

Lemma native_initial_valid : forall p x, valid_tm_config (native_initial p x).
Proof. reflexivity. Qed.

Lemma native_halts_iff_graph : forall p x,
  graph_halts_on p x <->
  exists fuel s, native_run p (native_initial p x) fuel = Some s.
Proof.
  intros p x. split.
  - intros [g [P F]].
    destruct (native_run_complete p _ g P F (native_initial p x)
      eq_refl (native_initial_valid p x)) as [fuel [s [H _]]]. eauto.
  - intros [fuel [s H]].
    exists (encode_config s).
    apply (native_run_sound p fuel (native_initial p x) s
      (native_initial_valid p x) H).
Qed.

Definition graph_state_label (accepting : list nat) (state : nat) : bool :=
  existsb (Nat.eqb state) accepting.

Definition GraphDecider {X : Type} (encode : X -> Input) (property : X -> Prop) : Prop :=
  exists (decider : graph_program) (accepting : list nat),
    forall x, exists fuel s,
      native_run decider (native_initial decider (encode x)) fuel = Some s /\
      (graph_state_label accepting (snap_state s) = true <-> property x).

Theorem graph_self_halting_no_decider :
  forall encode alphabet,
    (forall p, Forall (fun a => In a alphabet) (encode p)) ->
    ~ GraphDecider encode (fun p => graph_halts_on p (encode p)).
Proof.
  intros encode alphabet B [m [accepting D]].
  pose (accept := graph_state_label accepting).
  pose (d := reject_graph_to_halt m alphabet accept).
  destruct (D d) as [fuel [s [R C]]].
  change (accept (snap_state s) = true <-> graph_halts_on d (encode d)) in C.
  assert (T : snapshot_symbols (graph_symbols m alphabet) (native_initial m (encode d))).
  { unfold snapshot_symbols, native_initial, graph_symbols. simpl.
    split; [constructor|]. split; [now left|].
    eapply Forall_impl; [|apply B].
    intros x I. right. apply in_app_iff. now left. }
  assert (F : forall k,
    native_run d (native_initial d (encode d)) k =
      match native_run m (native_initial m (encode d)) k with
      | Some last => if accept (snap_state last) then None else Some last
      | None => None
      end).
  { intro k. unfold d at 1. change (native_initial d (encode d))
      with (native_initial m (encode d)).
    apply native_reject_run; [now left|exact T]. }
  destruct (accept (snap_state s)) eqn:A.
  - assert (H : graph_halts_on d (encode d)).
    { apply (proj1 C). first [exact A | reflexivity]. }
    apply native_halts_iff_graph in H as [k [t H]].
    rewrite F in H.
    destruct (native_run m (native_initial m (encode d)) k)
      as [u|] eqn:U; [|discriminate].
    pose proof (native_run_unique _ _ _ _ _ _ R U) as S. subst u.
    now rewrite A in H.
  - assert (H : graph_halts_on d (encode d)).
    { apply native_halts_iff_graph. exists fuel, s. now rewrite F, R, A. }
    pose proof (proj2 C H) as K. try rewrite A in K. discriminate K.
Qed.

Definition code_symbol (b : bool) : nat := if b then 2 else 1.

Definition graph_self_code (p : graph_program) : Input :=
  1 :: map code_symbol (encode_program_bits p).

Lemma graph_self_code_alphabet : forall p,
  Forall (fun a => In a [1; 2]) (graph_self_code p).
Proof.
  intros p. unfold graph_self_code. constructor; [now left|].
  rewrite Forall_forall.
  intros a I. apply in_map_iff in I as [b [<- _]].
  destruct b; simpl; auto.
Qed.

Theorem native_graph_self_halting_undecidable :
  ~ GraphDecider graph_self_code (fun p => graph_halts_on p (graph_self_code p)).
Proof. eapply graph_self_halting_no_decider. apply graph_self_code_alphabet. Qed.


(* Ordinary (program,input) queries, with a canonical compact form for
   self-input. The distinct tags and the length frame give a left inverse;
   the self query is not an extra proposition in the problem's domain. *)
Definition graph_query_code (query : graph_program * Input) : Input :=
  let '(p, x) := query in
  if list_eq_dec Nat.eq_dec x (graph_self_code p)
  then graph_self_code p
  else 2 :: map code_symbol (encode_nats
    (length (encode_program p) :: encode_program p ++ x)).

Definition graph_query_decode (code : Input) : option (graph_program * Input) :=
  match code with
  | 1 :: rest =>
    match decode_program_bits (map (Nat.eqb 2) rest) with
    | Some p => Some (p, graph_self_code p)
    | None => None
    end
  | 2 :: rest =>
    match decode_nats (map (Nat.eqb 2) rest) with
    | Some (k :: frame) =>
      match take_opt k frame with
      | Some (p, x) =>
        match decode_program p with Some program => Some (program, x) | None => None end
      | None => None
      end
    | _ => None
    end
  | _ => None
  end.

Lemma code_symbol_roundtrip : forall bits, map (Nat.eqb 2) (map code_symbol bits) = bits.
Proof.
  induction bits as [|b bs IH]; [reflexivity|].
  destruct b; cbn [map code_symbol]; now rewrite IH.
Qed.

Theorem graph_query_codec_roundtrip : forall query,
  graph_query_decode (graph_query_code query) = Some query.
Proof.
  intros [p x]. unfold graph_query_code.
  destruct (list_eq_dec Nat.eq_dec x (graph_self_code p)) as [->|N].
  - unfold graph_self_code at 1. cbn [graph_query_decode].
    now rewrite code_symbol_roundtrip, decode_program_bits_encode.
  - cbn [graph_query_decode].
    rewrite code_symbol_roundtrip, decode_nats_encode, take_opt_encode.
    now rewrite decode_program_encode.
Qed.

Theorem native_graph_halting_undecidable :
  ~ GraphDecider graph_query_code (fun '(p, x) => graph_halts_on p x).
Proof.
  intros [m [accepting D]].
  apply native_graph_self_halting_undecidable.
  exists m, accepting. intro p.
  pose proof (D (p, graph_self_code p)) as E.
  unfold graph_query_code in E.
  destruct (list_eq_dec Nat.eq_dec (graph_self_code p) (graph_self_code p))
    as [_|F]; [exact E | contradiction].
Qed.


Module GraphDeciderExamples.
  Definition immediate_halt := GraphProgram 3 [].
  Definition accept_start := Nat.eqb 3.
  Definition keep_rejecting := reject_graph_to_halt immediate_halt [1; 2] (fun _ => false).
  Definition loop_after_accept := reject_graph_to_halt immediate_halt [1; 2] accept_start.

  Example false_answer_keeps_immediate_halt :
    native_run keep_rejecting (native_initial keep_rejecting [1; 2]) 0 =
      Some (native_initial keep_rejecting [1; 2]).
  Proof. reflexivity. Qed.

  Example true_answer_keeps_running_after_input_exhaustion :
    native_run loop_after_accept (native_initial loop_after_accept [1; 2]) 20 = None.
  Proof. reflexivity. Qed.

  Definition old_rule_takes_priority := GraphProgram 3 [GraphRule 3 0 4 2 GoRight].
  Definition preferential := reject_graph_to_halt old_rule_takes_priority [1; 2] accept_start.

  Example old_rule_is_not_shadowed :
    option_map snap_state (native_run preferential (native_initial preferential [1; 2]) 1) =
      Some 4.
  Proof. reflexivity. Qed.

  Example ordinary_query_roundtrip :
    graph_query_decode (graph_query_code (immediate_halt, [0; 150])) =
      Some (immediate_halt, [0; 150]).
  Proof. apply graph_query_codec_roundtrip. Qed.
End GraphDeciderExamples.
