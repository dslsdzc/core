(* Positive boundary: predicates of the empty-input halting observation.
   This is not Rice for the full decoded partial function. The reduction
   uses a proved finite initializer, and the decider hypothesis refers
   only to real finite graph programs. The conclusion uses the library's
   synthetic undecidability formulation. *)
From Stdlib Require Import List Bool PeanoNat Classical_Prop
  Logic.ConstructiveEpsilon.
From Undecidability Require Import Synthetic.Definitions Synthetic.Undecidability TM.SBTM.
From CoreGraphRice Require Import Base TM GraphRewrite GraphDecider GraphCompleteness
  FixedGraphHalting UniversalPrefix GraphHalting Diverge NativeClosedSpecialization.
Import ListNotations.
Local Open Scope nat_scope.

Definition closed_halts (p : graph_program) : Prop := graph_halts_on p [].
Definition closed_extensional (P : graph_program -> Prop) :=
  forall p q, (closed_halts p <-> closed_halts q) -> (P p <-> P q).

Definition stops_by p s fuel :=
  match native_run p s fuel with Some _ => true | None => false end.
Lemma stops_by_domain : forall p s,
  (exists fuel t, native_run p s fuel = Some t) ->
  {fuel | stops_by p s fuel = true}.
Proof.
  intros p s H.
  apply constructive_indefinite_ground_description_nat.
  - intro n. destruct (stops_by p s n); [left|right];congruence.
  - destruct H as (fuel & t & R). exists fuel. unfold stops_by. now rewrite R.
Qed.
Definition run_total_answer p labels s
    (H : exists fuel t, native_run p s fuel = Some t) :=
  match native_run p s (proj1_sig (@stops_by_domain p s H)) with
  | Some t => graph_state_label labels (snap_state t)
  | None => false
  end.
Lemma machine_decider_is_synthetic : forall X (enc : X -> Input) P,
  GraphDecider enc P -> decidable P.
Proof.
  intros X enc P (m & labels & D).
  assert (Total : forall x, exists fuel t, native_run m (native_initial m (enc x)) fuel = Some t).
  { intro x. destruct (D x) as (fuel & t & R & _). now exists fuel,t. }
  exists (fun x => @run_total_answer m labels (native_initial m (enc x)) (Total x)).
  intro x. destruct (D x) as (fuel & t & R & Answer).
  unfold run_total_answer.
  destruct (@stops_by_domain m (native_initial m (enc x)) (Total x)) as (k & K).
  cbn. unfold stops_by in K.
  destruct (native_run m (native_initial m (enc x)) k) as [u|] eqn:U;[|discriminate].
  pose proof (native_run_unique _ _ _ _ _ _ R U) as ->.
  unfold reflects. symmetry;exact Answer.
Qed.

Lemma closed_halting_synthetic_undec : undecidable closed_halts.
Proof.
  eapply undecidability_from_reducibility;[exact fixed_graph_halt_synthetic_undec|].
  exists (fun x => specialize_closed_graph universal_graph_program_prefix x).
  intro x. unfold fixed_graph_halt,closed_halts. symmetry. apply specialize_closed_graph_halts.
Qed.

Lemma two_closed_classes : forall P,
  closed_extensional P ->
  (exists p q, P p /\ ~ P q) ->
  decidable P -> decidable closed_halts.
Proof.
  intros P Ext (p & q & PP & NQ) (d & Dec).
  unfold decider,reflects in Dec.
  assert (Div : ~ closed_halts diverge) .
  { unfold closed_halts. intro H. apply graph_halts_on_iff_computes in H as [y Y].
    now apply (diverge_never_returns [] y). }
  assert (Classes : forall a b, closed_halts a -> closed_halts b -> (P a <-> P b)).
  { intros a b A B. apply Ext. now split. }
  assert (Empty : forall a, ~ closed_halts a -> (P a <-> P diverge)).
  { intros a A. apply Ext. split;intro H;[contradiction|contradiction]. }
  destruct (d diverge) eqn:B.
  - assert (DP : P diverge) by now apply Dec.
    assert (Q : closed_halts q).
    { destruct (classic (closed_halts q)) as [H|N];[exact H|].
      exfalso;apply NQ. now apply Empty. }
    exists (fun a => negb (d a)). intro a. unfold reflects. symmetry. rewrite negb_true_iff. split.
    + intro F. destruct (classic (closed_halts a)) as [H|N];[exact H|].
      assert (A : P a) by (apply (proj2 (Empty a N));exact DP).
      apply Dec in A;congruence.
    + intro H. destruct (d a) eqn:A;[|reflexivity].
      exfalso;apply NQ. apply (proj1 (Classes a q H Q)). now apply Dec.
  - assert (DP : ~ P diverge).
    { intro H. apply Dec in H;congruence. }
    assert (Q : closed_halts p).
    { destruct (classic (closed_halts p)) as [H|N];[exact H|].
      exfalso;apply DP. apply (proj1 (Empty p N));exact PP. }
    exists d. intro a. unfold reflects. rewrite <- Dec. symmetry. split.
    + intro A. destruct (classic (closed_halts a)) as [H|N];[exact H|].
      exfalso;apply DP. apply (proj1 (Empty a N));exact A.
    + intro H. now apply (proj1 (Classes p a Q H)).
Qed.

Theorem native_rice_closed_halting_observation : forall enc P,
  closed_extensional P -> (exists p q, P p /\ ~ P q) ->
  GraphDecider enc P -> enumerable (complement SBTM_HALT).
Proof.
  intros enc P Ext Non D. apply closed_halting_synthetic_undec.
  eapply two_closed_classes;[exact Ext|exact Non|exact (@machine_decider_is_synthetic _ enc P D)].
Qed.

(* General constructive obligation for the useful full observation (e.g.
   strict result frames). A Rocq-level choice of the postcondition is not
   the adapter. [wait] must return a finite graph program, and its contract
   is on that program's observations at every runtime input. This section
   proves the reduction once that actual gate has been shown correct. *)
Section FramedGeneralRice.
Context {X Y : Type} (wire_input : X -> Input) (decode : Output -> option Y).
Definition program_observes p x y :=
  exists raw, graph_computes p (wire_input x) raw /\ decode raw = Some y.
Definition framed_extensional (P : graph_program -> Prop) :=
  forall p q, (forall x y, program_observes p x y <-> program_observes q x y) ->
    (P p <-> P q).
Definition native_wait_gate (wait : Input -> graph_program -> graph_program) :=
  forall trigger p x y, program_observes (wait trigger p) x y <->
    fixed_graph_halt trigger /\ program_observes p x y.

Lemma wait_with_failed_gate_is_diverge : forall wait,
  native_wait_gate wait -> forall trigger p, ~ fixed_graph_halt trigger ->
    forall x y, program_observes (wait trigger p) x y <-> program_observes diverge x y.
Proof.
  intros wait Gate t p N x y. unfold native_wait_gate in Gate. rewrite (Gate t p x y). split.
  - intros [H _]. contradiction.
  - intros (raw & R & _). exfalso. exact (diverge_never_returns (wire_input x) raw R).
Qed.
Lemma wait_with_successful_gate_is_witness : forall wait,
  native_wait_gate wait -> forall trigger p, fixed_graph_halt trigger ->
    forall x y, program_observes (wait trigger p) x y <-> program_observes p x y.
Proof. intros wait Gate t p H x y. unfold native_wait_gate in Gate. rewrite (Gate t p x y). tauto. Qed.

Theorem framed_rice_from_native_wait_gate : forall wait enc P,
  native_wait_gate wait -> framed_extensional P -> (exists p q, P p /\ ~ P q) ->
  GraphDecider enc P -> enumerable (complement SBTM_HALT).
Proof.
  intros wait enc P Gate Ext (p & q & PP & NQ) D.
  apply fixed_graph_halt_synthetic_undec.
  destruct (@machine_decider_is_synthetic _ enc P D) as (d & Dec).
  unfold decider,reflects in Dec.
  destruct (d diverge) eqn:F.
  - assert (PD : P diverge) by now apply Dec.
    exists (fun trigger => negb (d (wait trigger q))).
    intro t. unfold reflects. rewrite negb_true_iff.
    split.
    + intro H. destruct (d (wait t q)) eqn:A;[|reflexivity].
      exfalso; apply NQ.
      apply (proj1 (Ext _ _ (@wait_with_successful_gate_is_witness wait Gate t q H))).
      now apply Dec.
    + intro B. destruct (classic (fixed_graph_halt t)) as [H|N];[exact H|].
      assert (A : P (wait t q)).
      { apply (proj2 (Ext _ _ (@wait_with_failed_gate_is_diverge wait Gate t q N))). exact PD. }
      apply Dec in A. congruence.
  - assert (PD : ~ P diverge).
    { intro H. apply Dec in H. congruence. }
    exists (fun trigger => d (wait trigger p)).
    intro t. unfold reflects. rewrite <- Dec. split.
    + intro H. apply (proj2 (Ext _ _ (@wait_with_successful_gate_is_witness wait Gate t p H))). exact PP.
    + intro A. destruct (classic (fixed_graph_halt t)) as [H|N];[exact H|].
      exfalso; apply PD. apply (proj1 (Ext _ _ (@wait_with_failed_gate_is_diverge wait Gate t p N))). exact A.
Qed.
End FramedGeneralRice.

(* Why the original gate contract cannot simply be assumed for raw tapes:
   an exact successful gate to the one-cell witness would make HALT
   equivalent to a single lookup on the compiled rule table. *)
From CoreGraphRice Require Import OutputLength RawGraphRiceBoundary.
Definition raw_wait_gate (wait : Input -> graph_program -> graph_program) :=
  forall trigger p x y, graph_computes (wait trigger p) x y <->
    fixed_graph_halt trigger /\ graph_computes p x y.

Theorem raw_wait_gate_would_decide_fixed_halt : forall wait,
  raw_wait_gate wait -> decidable fixed_graph_halt.
Proof.
  intros wait G.
  exists (fun trigger =>
    let m := wait trigger p_short in
    match find_rule (graph_rules m) (graph_start m) 0 with
    | None => true | Some _ => false end).
  intro trigger. unfold reflects.
  change (fixed_graph_halt trigger <->
    match find_rule (graph_rules (wait trigger p_short))
      (graph_start (wait trigger p_short)) 0 with None => true | Some _ => false end = true).
  rewrite <- empty_singleton_single_lookup, empty_singleton_output_reflect.
  split.
  - intro H. exists [0]. split;[apply G;now split;[|apply p_short_computes]|reflexivity].
  - intros (y & C & _). now apply G in C as [H _].
Qed.
