(* Route-independent T5 proof rules. No Core syntax, graph representation,
   instruction format, scheduling policy or observation alphabet is selected
   here. A concrete pass must supply semantics and inhabit the premises. *)
From Stdlib Require Import Arith.Wf_nat.
Unset Implicit Arguments.

Record observation_algebra := ObservationAlgebra {
  observation : Type;
  no_observation : observation;
  combine_observations : observation -> observation -> observation;
  combine_empty_left : forall x, combine_observations no_observation x = x;
  combine_empty_right : forall x, combine_observations x no_observation = x;
  combine_assoc : forall x y z,
    combine_observations (combine_observations x y) z =
      combine_observations x (combine_observations y z)
}.

Record transition_system (A : observation_algebra) (Outcome : Type) := TransitionSystem {
  state : Type;
  transition : state -> observation A -> state -> Prop;
  finished : state -> Outcome -> Prop
}.
Arguments state {A Outcome} _.
Arguments transition {A Outcome} _ _ _ _.
Arguments finished {A Outcome} _ _ _.

Section Steps.
Context {A : observation_algebra} {Outcome : Type} (M : transition_system A Outcome).

Inductive execution : state M -> nat -> observation A -> state M -> Prop :=
| execution_empty : forall s, execution s 0 (no_observation A) s
| execution_step : forall s next stop count first rest,
    transition M s first next -> execution next count rest stop ->
    execution s (S count) (combine_observations A first rest) stop.

Lemma execution_compose : forall s count first mid more rest stop,
  execution s count first mid -> execution mid more rest stop ->
  execution s (count + more) (combine_observations A first rest) stop.
Proof.
  intros s count first mid more rest stop Prefix. induction Prefix; intro Tail.
  - cbn. now rewrite combine_empty_left.
  - cbn [Nat.add]. rewrite combine_assoc. eapply execution_step; eauto.
Qed.

Lemma execution_zero_exact : forall s label t,
  execution s 0 label t -> s = t /\ label = no_observation A.
Proof. intros s label t P. inversion P; subst; auto. Qed.

Lemma execution_positive_split : forall s n label t,
  execution s (S n) label t ->
  exists mid first rest, transition M s first mid /\ execution mid n rest t /\
    label = combine_observations A first rest.
Proof. intros s n label t P. inversion P; subst. eauto 8. Qed.

Definition finite_prefix s label :=
  exists n u, execution s n label u.

Definition completed_behavior s label result :=
  exists n u, execution s n label u /\ finished M u result.

CoInductive runs_forever : state M -> Prop :=
| forever_step : forall s label next,
    transition M s label next -> runs_forever next -> runs_forever s.

Lemma forever_has_step : forall s,
  runs_forever s -> exists label next, transition M s label next /\ runs_forever next.
Proof. intros s H. inversion H; subst; eauto. Qed.

Lemma serial_invariant_runs_forever : forall (I : state M -> Prop),
  (forall s, I s -> exists label next, transition M s label next /\ I next) ->
  forall s, I s -> runs_forever s.
Proof.
  intros I Step. cofix Continue. intros s Inv.
  destruct (Step s Inv) as (label & next & Move & Next).
  eapply forever_step; [exact Move|now apply Continue].
Qed.
End Steps.
Arguments execution {A Outcome} M _ _ _ _.
Arguments finite_prefix {A Outcome} M _ _.
Arguments completed_behavior {A Outcome} M _ _ _.
Arguments runs_forever {A Outcome} M _.

Section Directional.
Context {A : observation_algebra} {Outcome : Type}.
Context (L R : transition_system A Outcome).
Context (related : state L -> state R -> Prop).
Context (delay_order : (state L * state R) -> (state L * state R) -> Prop).

(* A step may be represented by several steps, or none at all. A zero-step
   match is justified by a strict decrease on the pair, not by assuming
   that either whole system terminates. Outcomes have their own contract;
   an instance decides which returns, errors, traps, etc. are observable. *)
Record simulation_certificate : Prop := {
  delay_order_wf : well_founded delay_order;
  matching_step : forall l r label next,
    related l r -> transition L l label next ->
    exists count after, execution R r count label after /\
      related next after /\ (count <> 0 \/ delay_order (next, after) (l, r));
  matching_finish : forall l r result,
    related l r -> finished L l result ->
    exists count after, execution R r count (no_observation A) after /\
      finished R after result
}.

Hypothesis Cert : simulation_certificate.

Theorem simulation_matches_execution : forall l count label next,
  execution L l count label next -> forall r, related l r ->
  exists more after, execution R r more label after /\ related next after.
Proof.
  intros l count label next Run.
  induction Run as [s|s mid stop n first rest Move Tail IH]; intros r Rel.
  - exists 0,r. split;[constructor|exact Rel].
  - destruct (matching_step Cert _ _ _ _ Rel Move) as (a & u & Prefix & Match & _).
    destruct (IH u Match) as (b & v & Suffix & Matches).
    exists (a+b),v. split;[eapply execution_compose; eassumption|exact Matches].
Qed.

Theorem simulation_preserves_finite_prefix : forall l r label,
  related l r -> finite_prefix L l label -> finite_prefix R r label.
Proof.
  intros l r label Rel (n & next & P).
  destruct (simulation_matches_execution _ _ _ _ P r Rel) as (m & after & Q & _).
  now exists m,after.
Qed.

Theorem simulation_preserves_completed_behavior : forall l r label result,
  related l r -> completed_behavior L l label result -> completed_behavior R r label result.
Proof.
  intros l r label result Rel (n & next & P & End).
  destruct (simulation_matches_execution _ _ _ _ P r Rel) as (m & after & Q & Match).
  destruct (matching_finish Cert _ _ _ Match End) as (k & last & Drain & Done).
  exists (m+k),last. split;[|exact Done].
  rewrite <- (combine_empty_right A label) at 1.
  eapply execution_compose; eassumption.
Qed.

(* From a genuinely infinite left execution, a finite number of decreasing
   zero-step matches must expose a nonempty right execution. *)
Lemma simulation_exposes_progress : forall l r,
  related l r -> runs_forever L l ->
  exists next after n label, execution R r (S n) label after /\
    related next after /\ runs_forever L next.
Proof.
  assert (Step : forall pair : state L * state R,
    related (fst pair) (snd pair) -> runs_forever L (fst pair) ->
    exists next after n label, execution R (snd pair) (S n) label after /\
      related next after /\ runs_forever L next).
  { refine (well_founded_induction (delay_order_wf Cert)
      (fun pair : state L * state R =>
        related (fst pair) (snd pair) -> runs_forever L (fst pair) ->
        exists next after n label, execution R (snd pair) (S n) label after /\
          related next after /\ runs_forever L next) _).
    intros [l r] IH Rel Inf. cbn [fst snd] in *.
    destruct (forever_has_step L l Inf) as (label & next & Move & Future).
    destruct (matching_step Cert _ _ _ _ Rel Move) as ([|n] & after & Run & Match & Dec).
    - destruct Dec as [Impossible|Decreases]; [contradiction|].
      destruct (execution_zero_exact R _ _ _ Run) as [Same _]. subst after.
      exact (IH (next,r) Decreases Match Future).
    - exists next,after,n,label. now repeat split. }
  intros l r. exact (Step (l,r)).
Qed.

Theorem simulation_preserves_infinite_execution : forall l r,
  related l r -> runs_forever L l -> runs_forever R r.
Proof.
  set (Inv := fun r => exists l after n label,
    execution R r n label after /\ related l after /\ runs_forever L l).
  assert (Serial : forall r, Inv r ->
    exists label next, transition R r label next /\ Inv next).
  { intros r (l & after & [|n] & label & Run & Match & Inf).
    - destruct (execution_zero_exact R _ _ _ Run) as [Same _]. subst after.
      destruct (simulation_exposes_progress l r Match Inf)
        as (l' & after & n & label' & Chunk & Match' & Inf').
      destruct (execution_positive_split R _ _ _ _ Chunk)
        as (mid & first & rest & Move & Tail & _).
      exists first,mid. split;[exact Move|].
      exists l',after,n,rest. now repeat split.
    - destruct (execution_positive_split R _ _ _ _ Run)
        as (mid & first & rest & Move & Tail & _).
      exists first,mid. split;[exact Move|].
      exists l,after,n,rest. now repeat split. }
  intros l r Match Inf. apply (serial_invariant_runs_forever R Inv Serial).
  exists l,r,0,(no_observation A). repeat split; try assumption. constructor.
Qed.
End Directional.

Section Bidirectional.
Context {A : observation_algebra} {Outcome : Type}.
Context (L R : transition_system A Outcome).
Context (matches : state L -> state R -> Prop).
Context (left_delay : (state L * state R) -> (state L * state R) -> Prop).
Context (right_delay : (state R * state L) -> (state R * state L) -> Prop).
Context (Left : simulation_certificate L R matches left_delay).
Context (Right : simulation_certificate R L (fun r l => matches l r) right_delay).

(* This stronger equivalence is available only when both certificates
   exist. It is not a decision to require both directions for every pass. *)
Theorem bisimulation_observation_agreement : forall l r,
  matches l r ->
  (forall label, finite_prefix L l label <-> finite_prefix R r label) /\
  (forall label outcome, completed_behavior L l label outcome <-> completed_behavior R r label outcome) /\
  (runs_forever L l <-> runs_forever R r).
Proof.
  intros l r Rel. split;[|split].
  - intro label. split.
    + exact (simulation_preserves_finite_prefix L R matches left_delay Left l r label Rel).
    + exact (simulation_preserves_finite_prefix R L _ right_delay Right r l label Rel).
  - intros label result. split.
    + exact (simulation_preserves_completed_behavior L R matches left_delay Left l r label result Rel).
    + exact (simulation_preserves_completed_behavior R L _ right_delay Right r l label result Rel).
  - split.
    + exact (simulation_preserves_infinite_execution L R matches left_delay Left l r Rel).
    + exact (simulation_preserves_infinite_execution R L _ right_delay Right r l Rel).
Qed.
End Bidirectional.

(* These results preserve a finite observation prefix and a divergent
   continuation in the SAME run, not merely two independent existentials. *)
Definition divergence_after {A Outcome} (M : transition_system A Outcome) s label :=
  exists n tail, execution M s n label tail /\ runs_forever M tail.

CoInductive observation_stream (A : observation_algebra) :=
| observe_more : observation A -> observation_stream A -> observation_stream A.

CoInductive observes_stream {A Outcome} (M : transition_system A Outcome) :
  state M -> observation_stream A -> Prop :=
| observes_chunk : forall s tail n label stream,
    label <> no_observation A ->
    execution M s n label tail ->
    observes_stream M tail stream ->
    observes_stream M s (observe_more A label stream).

Section LongerBehaviors.
Context {A : observation_algebra} {Outcome : Type}.
Context (L R : transition_system A Outcome).
Context (Rel : state L -> state R -> Prop).
Context (order : (state L * state R) -> (state L * state R) -> Prop).
Context (Cert : simulation_certificate L R Rel order).

Theorem simulation_preserves_divergence_after : forall l r label,
  Rel l r -> divergence_after L l label -> divergence_after R r label.
Proof.
  intros l r label Match (n & tail & Run & Inf).
  destruct (simulation_matches_execution L R Rel order Cert _ _ _ _ Run r Match)
    as (m & last & Path & At).
  exists m,last. split;[exact Path|].
  eapply simulation_preserves_infinite_execution; eassumption.
Qed.

Theorem simulation_preserves_observation_stream : forall l r stream,
  Rel l r -> observes_stream L l stream -> observes_stream R r stream.
Proof.
  cofix Continue. intros l r stream Match Seen.
  destruct Seen as [l tail n label rest Visible Run Future].
  destruct (simulation_matches_execution L R Rel order Cert _ _ _ _ Run r Match)
    as (m & after & Path & Related).
  eapply observes_chunk; [exact Visible|exact Path|].
  eapply Continue; eassumption.
Qed.
End LongerBehaviors.

(* A semantic inclusion can later be chained across any intermediate
   representations. This theorem does not prescribe such representations. *)
Definition behavior_inclusion {A Outcome} (L R : transition_system A Outcome)
    (Rel : state L -> state R -> Prop) :=
  forall l r, Rel l r ->
  (forall label, finite_prefix L l label -> finite_prefix R r label) /\
  (forall label result, completed_behavior L l label result ->
    completed_behavior R r label result) /\
  (forall label, divergence_after L l label -> divergence_after R r label) /\
  (forall stream, observes_stream L l stream -> observes_stream R r stream).

Theorem simulation_yields_behavior_inclusion : forall A Outcome (L R : transition_system A Outcome)
    Rel order,
  simulation_certificate L R Rel order -> behavior_inclusion L R Rel.
Proof.
  intros A Outcome L R Rel order Cert l r Match.
  split; [|split;[|split]].
  - intro label. exact (simulation_preserves_finite_prefix L R Rel order Cert l r label Match).
  - intros label result. exact (simulation_preserves_completed_behavior L R Rel order Cert l r label result Match).
  - intro label. exact (simulation_preserves_divergence_after L R Rel order Cert l r label Match).
  - intro stream. exact (simulation_preserves_observation_stream L R Rel order Cert l r stream Match).
Qed.

Theorem behavior_inclusion_composes : forall A Outcome (L M R : transition_system A Outcome) LM MR,
  behavior_inclusion L M LM -> behavior_inclusion M R MR ->
  behavior_inclusion L R (fun l r => exists m, LM l m /\ MR m r).
Proof.
  intros A Outcome L M R LM MR Left Right l r (m & LinkL & LinkR).
  destruct (Left l m LinkL) as (PrefixesL & EndsL & DivL & StreamsL).
  destruct (Right m r LinkR) as (PrefixesR & EndsR & DivR & StreamsR).
  split; [|split;[|split]].
  - intros label H. now apply PrefixesR,PrefixesL.
  - intros label outcome H. now apply EndsR,EndsL.
  - intros label H. now apply DivR,DivL.
  - intros stream H. now apply StreamsR,StreamsL.
Qed.

(* Optional: when the chosen observation algebra cannot hide two
   non-neutral observations in a neutral aggregate, the same proof rules
   also preserve executions whose every step is silent. *)
Definition silence_reflecting (A : observation_algebra) :=
  forall a b, combine_observations A a b = no_observation A ->
    a = no_observation A /\ b = no_observation A.

Definition silent_system {A Outcome} (M : transition_system A Outcome) : transition_system A Outcome :=
  TransitionSystem A Outcome (state M)
    (fun x label y => label = no_observation A /\ transition M x label y)
    (finished M).

Lemma neutral_execution_is_silent : forall A Outcome (M : transition_system A Outcome),
  silence_reflecting A ->
  forall s n label tail, execution M s n label tail -> label = no_observation A ->
    execution (silent_system M) s n label tail.
Proof.
  intros A Outcome M NoCancel s n label tail Run.
  induction Run as [s|s mid stop k first rest Move Path IH]; intro Neutral.
  - constructor.
  - destruct (NoCancel first rest Neutral) as [Head End].
    eapply execution_step;[|now apply IH].
    now split.
Qed.

Theorem simulation_restricts_to_silence : forall A Outcome (L R : transition_system A Outcome)
    Rel order,
  silence_reflecting A -> simulation_certificate L R Rel order ->
  simulation_certificate (silent_system L) (silent_system R) Rel order.
Proof.
  intros A Outcome L R Rel order NoCancel Cert. constructor.
  - exact (delay_order_wf L R Rel order Cert).
  - intros l r label next Match [Neutral Move].
    destruct (matching_step L R Rel order Cert _ _ _ _ Match Move)
      as (n & tail & Run & At & Dec).
    exists n,tail. split;[eapply neutral_execution_is_silent; eassumption|now split].
  - intros l r result Match End.
    destruct (matching_finish L R Rel order Cert _ _ _ Match End) as (n & tail & Run & Done).
    exists n,tail. split;[eapply neutral_execution_is_silent; eauto|exact Done].
Qed.

Theorem simulation_preserves_silent_divergence : forall A Outcome (L R : transition_system A Outcome)
    Rel order,
  silence_reflecting A -> simulation_certificate L R Rel order ->
  forall l r, Rel l r -> runs_forever (silent_system L) l -> runs_forever (silent_system R) r.
Proof.
  intros A Outcome L R Rel order NoCancel Cert l r Match Inf.
  exact (simulation_preserves_infinite_execution (silent_system L) (silent_system R) Rel order
    (simulation_restricts_to_silence A Outcome L R Rel order NoCancel Cert) l r Match Inf).
Qed.
