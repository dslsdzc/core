(* Acceptance cases for the reusable rules, not toy substitutions for the
   unfinished Core/HDFG/CCR implementation correspondence. *)
From Stdlib Require Import List Arith.PeanoNat Arith.Wf_nat.
From CoreGraphRice Require Import CoreTraceRefinement.
Import ListNotations.
Unset Implicit Arguments.

Definition test_observations : observation_algebra.
Proof.
  refine (ObservationAlgebra (list bool) [] (@app bool) _ _ _).
  - reflexivity.
  - apply app_nil_r.
  - intros. symmetry. apply app_assoc.
Defined.

Lemma test_silence_reflects : silence_reflecting test_observations.
Proof.
  intros x y H. change (x ++ y = []) in H. now apply app_eq_nil in H.
Qed.

Inductive src_test_state := Boot | Active | Returned.
Inductive tgt_test_state := Running | Done.
Inductive src_test_step : src_test_state -> list bool -> src_test_state -> Prop :=
| src_boot : src_test_step Boot [] Active
| src_tick : src_test_step Active [true] Active
| src_return : src_test_step Active [false] Returned.
Inductive tgt_test_step : tgt_test_state -> list bool -> tgt_test_state -> Prop :=
| tgt_tick : tgt_test_step Running [true] Running
| tgt_return : tgt_test_step Running [false] Done.

Definition src_test :=
  TransitionSystem test_observations nat src_test_state src_test_step
    (fun s n => s = Returned /\ n = 42).
Definition tgt_test :=
  TransitionSystem test_observations nat tgt_test_state tgt_test_step
    (fun s n => s = Done /\ n = 42).

Inductive test_matches : src_test_state -> tgt_test_state -> Prop :=
| boot_matches : test_matches Boot Running
| active_matches : test_matches Active Running
| return_matches : test_matches Returned Done.

Definition source_boot_order : (state src_test * state tgt_test) -> _ -> Prop :=
  ltof _ (fun pair => match fst pair with Boot => 1 | _ => 0 end).
Definition no_target_delays : (state tgt_test * state src_test) -> _ -> Prop :=
  ltof _ (fun _ => 0).

Lemma source_test_certificate :
  simulation_certificate src_test tgt_test test_matches source_boot_order.
Proof.
  constructor.
  - apply well_founded_ltof.
  - intros l r label next Match Move. change (src_test_step l label next) in Move.
    inversion Move; subst; inversion Match; subst.
    + exists 0,Running. split;[constructor|]. split;[constructor|right;exact (Nat.lt_0_succ 0)].
    + exists 1,Running. split.
      * change [true] with (combine_observations test_observations [true] []).
        eapply execution_step;[exact tgt_tick|constructor].
      * split;[constructor|left;discriminate].
    + exists 1,Done. split.
      * change [false] with (combine_observations test_observations [false] []).
        eapply execution_step;[exact tgt_return|constructor].
      * split;[constructor|left;discriminate].
  - intros l r n Match Finish. change (l = Returned /\ n = 42) in Finish.
    destruct Finish as [-> ->]. inversion Match; subst.
    exists 0,Done. split;[constructor|now split].
Qed.

Lemma target_test_certificate :
  simulation_certificate tgt_test src_test (fun t s => test_matches s t) no_target_delays.
Proof.
  constructor.
  - apply well_founded_ltof.
  - intros r l label next Match Move. change (tgt_test_step r label next) in Move.
    inversion Move; subst; inversion Match; subst.
    + exists 2,Active. split.
      * change [true] with (combine_observations test_observations []
          (combine_observations test_observations [true] [])).
        eapply execution_step; [exact src_boot|].
        eapply execution_step; [exact src_tick|constructor].
      * split;[constructor|left;discriminate].
    + exists 1,Active. split.
      * change [true] with (combine_observations test_observations [true] []).
        eapply execution_step; [exact src_tick|constructor].
      * split;[constructor|left;discriminate].
    + exists 2,Returned. split.
      * change [false] with (combine_observations test_observations []
          (combine_observations test_observations [false] [])).
        eapply execution_step; [exact src_boot|].
        eapply execution_step; [exact src_return|constructor].
      * split;[constructor|left;discriminate].
    + exists 1,Returned. split.
      * change [false] with (combine_observations test_observations [false] []).
        eapply execution_step; [exact src_return|constructor].
      * split;[constructor|left;discriminate].
  - intros r l n Match Finish. change (r = Done /\ n = 42) in Finish.
    destruct Finish as [-> ->]. inversion Match; subst.
    exists 0,Returned. split;[constructor|now split].
Qed.

Theorem erased_boot_keeps_checked_behaviors :
  (forall obs, finite_prefix src_test Boot obs <-> finite_prefix tgt_test Running obs) /\
  (forall obs n, completed_behavior src_test Boot obs n <->
    completed_behavior tgt_test Running obs n) /\
  (runs_forever src_test Boot <-> runs_forever tgt_test Running).
Proof.
  exact (bisimulation_observation_agreement src_test tgt_test test_matches
    source_boot_order no_target_delays source_test_certificate target_test_certificate
    Boot Running boot_matches).
Qed.

Theorem erased_boot_preserves_tick_then_result :
  completed_behavior tgt_test Running [true;false] 42.
Proof.
  destruct erased_boot_keeps_checked_behaviors as [_ [Finished _]].
  apply (proj1 (Finished [true;false] 42)).
  exists 3,Returned. split;[|now split].
  change [true;false] with (combine_observations test_observations []
    (combine_observations test_observations [true] (combine_observations test_observations [false] []))).
  eapply execution_step; [exact src_boot|].
  eapply execution_step; [exact src_tick|].
  eapply execution_step; [exact src_return|constructor].
Qed.

(* A one-state silent loop can be "matched" by the empty path in a dead
   machine at every iteration. That weak condition cannot witness T5. *)
Definition silent_loop :=
  TransitionSystem test_observations nat unit (fun _ label _ => label = [])
    (fun _ _ => False).
Definition dead_machine :=
  TransitionSystem test_observations nat unit (fun _ _ _ => False)
    (fun _ _ => False).
Definition related_units (_ _ : unit) := True.

Theorem zero_matches_alone_allow_a_false_refinement :
  (forall s t label next, related_units s t -> transition silent_loop s label next ->
    exists n after, execution dead_machine t n label after /\ related_units next after) /\
  runs_forever silent_loop tt /\ ~runs_forever dead_machine tt.
Proof.
  split.
  - intros s t label next _ Move. change (label = []) in Move. subst label.
    exists 0,t. split;[constructor|exact I].
  - split.
    + cofix Cycle. eapply forever_step with (label:=[]) (next:=tt);[reflexivity|exact Cycle].
    + intros Inf. destruct (forever_has_step dead_machine tt Inf) as (_ & _ & [] & _).
Qed.

Theorem no_ranked_certificate_for_loop_into_dead_machine : forall order,
  ~simulation_certificate silent_loop dead_machine related_units order.
Proof.
  intros order Cert.
  destruct zero_matches_alone_allow_a_false_refinement as [_ [Runs Cannot]].
  apply Cannot.
  exact (simulation_preserves_infinite_execution silent_loop dead_machine related_units
    order Cert tt tt I Runs).
Qed.
