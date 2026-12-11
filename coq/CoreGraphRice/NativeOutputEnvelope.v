(* Wrap the existing machine, not its semantics, in a second exact window.
   The outer two guards are always at the actual physical ends because
   there is no scratch outside that window. The old trigger strategy and
   the exact inner witness window need no changes. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation GraphDecider
  GraphCompleteness NativeClosedSpecialization NativeResultLink NativeOutputReachability
  NativeFoldIsolation NativeFoldSimulation NativeWitnessWindow NativeWitnessEntry.
Import ListNotations.
Unset Implicit Arguments.
Local Open Scope nat_scope.

Definition envelope_base p := graph_sink (witness_window p 1).
Definition envelope_inside p := entered_window p 1 (envelope_base p).
Definition envelope_start p := graph_sink (envelope_inside p).
Definition envelope_boot_row p :=
  GraphRule (envelope_start p) 0 (envelope_base p) 0 GoRight.
Definition public_envelope p :=
  GraphProgram (envelope_start p) (graph_rules (envelope_inside p) ++ [envelope_boot_row p]).

Lemma steps_same_rules : forall p q g h,
  graph_rules p = graph_rules q -> graph_steps p g h -> graph_steps q g h.
Proof.
  intros [sp rp] [sq rq] g h E T. cbn [graph_rules] in E. subst rq.
  induction T; [constructor|]. econstructor; [exact H|exact IHT].
Qed.

Lemma envelope_path_preserved : forall p g h,
  graph_steps (envelope_inside p) g h -> graph_steps (public_envelope p) g h.
Proof.
  intros p g h T. eapply steps_same_rules; [|eapply append_graph_steps;exact T].
  reflexivity.
Qed.

Theorem envelope_prepares_at_physical_edges : forall p x,
  Forall (fun a => a=1 \/ a=2) x ->
  exists offset, Z.odd (1 + offset)%Z = true /\
  graph_steps (public_envelope p) (graph_initial (public_envelope p) x)
    (encode_config (window_image [] [] offset (native_initial p x))).
Proof.
  intros p x X.
  destruct (witness_entry_installs_exact_image (envelope_base p) 1 p x 0 [] 3%Z
    ltac:(lia) ltac:(lia) (Forall_nil _) X eq_refl) as (offset & Odd & Path).
  exists offset. split; [exact Odd|].
  change (graph_steps (public_envelope p) (encode_config (native_initial (public_envelope p) x))
    (encode_config (window_image [] [] offset (native_initial p x)))).
  eapply GraphStepsStep with
    (g':=encode_config (Snapshot (envelope_base p) [0] (hd 0 x) (tl x) 3%Z)).
  - rewrite graph_step_encode_rule_cases by apply native_initial_valid.
    cbn [native_initial public_envelope snap_state snap_head graph_rules graph_start].
    rewrite lookup_rule_concat. unfold envelope_start at 1.
    rewrite lookup_original_sink_none. cbn [envelope_boot_row find_rule].
    unfold rule_matches. cbn [rule_state rule_symbol].
    rewrite Nat.eqb_refl. destruct x;reflexivity.
  - apply envelope_path_preserved. now apply append_graph_steps.
Qed.

Lemma envelope_inside_control_low : forall p q,
  In q (graph_control_states (envelope_inside p)) -> q < envelope_start p.
Proof.
  intros p q Q. unfold envelope_start,graph_sink. apply Nat.lt_succ_r,graph_max_contains,in_or_app.
  now left.
Qed.
Lemma envelope_boot_lookup_below : forall p q a,
  q < envelope_start p -> find_rule [envelope_boot_row p] q a = None.
Proof.
  intros p q a H. cbn [find_rule]. unfold rule_matches,envelope_boot_row.
  cbn [rule_state rule_symbol].
  assert (N : (envelope_start p =? q) = false) by (apply Nat.eqb_neq;lia).
  now rewrite N.
Qed.

Lemma envelope_run_inside : forall p k s,
  In (snap_state s) (graph_control_states (envelope_inside p)) ->
  native_run (public_envelope p) s k = native_run (envelope_inside p) s k.
Proof.
  intros p k. induction k as [|k IH]; intros s Q;
    rewrite !native_run_lookup; cbn [public_envelope graph_rules];
    rewrite lookup_rule_concat,envelope_boot_lookup_below by now apply envelope_inside_control_low.
  - now destruct (find_rule (graph_rules (envelope_inside p)) (snap_state s) (snap_head s)).
  - destruct (find_rule (graph_rules (envelope_inside p)) (snap_state s) (snap_head s)) as [r|] eqn:E.
    + apply IH. apply lookup_rule_found in E as [I _].
      right. unfold rule_result. destruct (rule_direction r); cbn [snap_state]; now apply in_map.
    + reflexivity.
Qed.

Lemma envelope_target_entry_control : forall p,
  In (window_live (graph_start p)) (graph_control_states (envelope_inside p)).
Proof.
  intro p. right. unfold envelope_inside,entered_window.
  cbn [append_graph_rules graph_rules]. apply in_map_iff.
  exists (GraphRule (envelope_base p + 5) 1 (window_live (graph_start p)) 1 GoRight).
  split; [reflexivity|]. apply in_or_app. left.
  unfold witness_entry. cbn [graph_rules]. apply in_flat_map.
  exists 5. split; [apply in_seq;lia|]. apply in_flat_map.
  exists 1. split; [apply in_seq;lia|]. cbn [entry_row entry_dispatch emit_optional]. now left.
Qed.

Lemma envelope_ready_run : forall p x z k,
  native_run (public_envelope p) (window_image [] [] z (native_initial p x)) k =
  native_run (witness_window p 1) (window_image [] [] z (native_initial p x)) k.
Proof.
  intros p x z k. rewrite envelope_run_inside by apply envelope_target_entry_control.
  apply entered_window_runs_target; [unfold envelope_base;lia|left;reflexivity].
Qed.

Lemma suffix_empty : forall xs, suffix_of [] xs -> xs = [].
Proof. intros xs [pre E]. symmetry in E. now apply app_eq_nil in E as [_ ->]. Qed.

Theorem envelope_ready_exact_terminal : forall p x offset k s,
  native_run (public_envelope p) (window_image [] [] offset (native_initial p x)) k = Some s ->
  exists n t, native_run p (native_initial p x) n = Some t /\ s = window_image [] [] offset t.
Proof.
  intros p x z k s R. rewrite envelope_ready_run in R.
  destruct (window_run_reflects_exact_output p 1 z k (native_initial p x) s [] []
      ltac:(repeat split;try lia;constructor) R) as (n & t & l & r & _ & L & R' & T & Eq).
  apply suffix_empty in L,R'. now subst l r; exists n,t.
Qed.
Theorem envelope_source_exact_terminal : forall p x offset n t,
  native_run p (native_initial p x) n = Some t ->
  exists k, native_run (public_envelope p) (window_image [] [] offset (native_initial p x)) k =
    Some (window_image [] [] offset t).
Proof.
  intros p x z n t R.
  destruct (window_run_preserves_exact_output p 1 z n (native_initial p x) t [] []
    ltac:(repeat split;try lia;constructor) R) as (k & l & r & _ & L & Right & T).
  apply suffix_empty in L,Right. subst l r. exists k. now rewrite envelope_ready_run.
Qed.
