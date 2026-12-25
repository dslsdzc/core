(* A bootstrap rule cannot intercept, or be re-entered from, the private
   execution zone. This transfers the exact private halt criterion. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphRewrite GraphDecider GraphCompleteness Simulation
  NativeLengthParser NativeBinaryIO BinaryUniversal NativeSnapshotResume NativeResultLink
  NativeRoundAssembler NativeRoundMacro NativeRoundEquivalence NativeMacroRefinement
  NativePublicBoot.
Import ListNotations.
Local Open Scope nat_scope.
Set Warnings "-abstract-large-number".

Definition private_graph g :=
  exists s, valid_tm_config s /\ snap_state s < 6000 /\ g = encode_config s.

Lemma boot_rules_are_high : forall r,
  In r bootstrap_rule_table -> 6000 <= rule_state r.
Proof.
  assert (C : forallb (fun r => 6000 <=? rule_state r) bootstrap_rule_table = true)
    by (vm_compute;reflexivity).
  intros r I. rewrite forallb_forall in C. apply Nat.leb_le. now apply C.
Qed.
Lemma private_rules_stay_low : forall r,
  In r (graph_rules native_round_interpreter) -> rule_next_state r < 6000.
Proof.
  assert (C : forallb (fun r => rule_next_state r <? 6000)
      (graph_rules native_round_interpreter) = true) by (vm_compute; reflexivity).
  intros r I. rewrite forallb_forall in C. apply Nat.ltb_lt. now apply C.
Qed.
Lemma boot_table_no_low_rule : forall q a, q < 6000 ->
  find_rule bootstrap_rule_table q a = None.
Proof.
  intros q a Q. destruct (find_rule bootstrap_rule_table q a) as [r|] eqn:E; [|reflexivity].
  destruct (found_rule_has_source _ _ _ _ E) as [I S].
  pose proof (boot_rules_are_high _ I). lia.
Qed.

Lemma boot_does_not_intercept_private : forall g, private_graph g ->
  graph_step native_public_input_interpreter g = graph_step native_round_interpreter g.
Proof.
  intros g (s & V & Low & ->).
  rewrite !graph_step_encode_rule_cases by exact V.
  cbn [native_public_input_interpreter graph_rules].
  rewrite lookup_rule_concat, boot_table_no_low_rule by exact Low.
  now destruct (find_rule (graph_rules native_round_interpreter) (snap_state s) (snap_head s)).
Qed.

Lemma private_step_shape : forall g h,
  private_graph g ->
  graph_step native_round_interpreter g = Some h ->
  private_graph h.
Proof.
  intros g h (s & V & Low & ->) Step.
  rewrite graph_step_encode_rule_cases in Step by exact V.
  destruct (find_rule (graph_rules native_round_interpreter) (snap_state s) (snap_head s))
    as [r|] eqn:E; [|discriminate].
  inversion Step; subst h. exists (rule_result s r). split; [now apply rule_result_valid|].
  split; [|reflexivity].
  assert (I := proj1 (found_rule_has_source _ _ _ _ E)).
  pose proof (private_rules_stay_low _ I) as B.
  unfold rule_result. now destruct (rule_direction r).
Qed.

Lemma public_private_exact_map : forall n g h,
  private_graph g ->
  (exact_path (graph_step native_public_input_interpreter) n g h \/
   exact_path (graph_step native_round_interpreter) n g h) ->
  private_graph h /\
  exact_path (graph_step native_public_input_interpreter) n g h /\
  exact_path (graph_step native_round_interpreter) n g h.
Proof.
  intros n g h Low [P|P]; revert Low.
  - induction P as [g|n g mid h E Tail IH]; intros Low.
    + split; [exact Low|split;constructor].
    + assert (E' := E). rewrite boot_does_not_intercept_private in E' by exact Low.
      destruct (IH (private_step_shape _ _ Low E')) as (H & L & R).
      split; [exact H|]. split; [eapply exact_more;[exact E|exact L]|eapply exact_more;[exact E'|exact R]].
  - induction P as [g|n g mid h E Tail IH]; intros Low.
    + split; [exact Low|split;constructor].
    + assert (E' : graph_step native_public_input_interpreter g = Some mid).
      { now rewrite boot_does_not_intercept_private by exact Low. }
      destruct (IH (private_step_shape _ _ Low E)) as (H & L & R).
      split; [exact H|]. split; [eapply exact_more;[exact E'|exact L]|eapply exact_more;[exact E|exact R]].
Qed.

Lemma public_halt_from_private_zone : forall g, private_graph g ->
  (graph_halts native_public_input_interpreter g <-> graph_halts native_round_interpreter g).
Proof.
  intros g Low. split; intros (h & Path & Stop);
    apply exact_paths_of_graph in Path as (n & Trace).
  - destruct (public_private_exact_map _ _ _ Low (or_introl Trace)) as (H & _ & T).
    exists h. split; [apply exact_paths_of_graph; now exists n|].
    now rewrite boot_does_not_intercept_private in Stop by exact H.
  - destruct (public_private_exact_map _ _ _ Low (or_intror Trace)) as (H & T & _).
    exists h. split; [apply exact_paths_of_graph; now exists n|].
    now rewrite boot_does_not_intercept_private by exact H.
Qed.

Lemma graph_halt_after_prefix : forall p g h,
  graph_steps p g h -> (graph_halts p g <-> graph_halts p h).
Proof.
  intros p g h Prefix. apply exact_paths_of_graph in Prefix as (k & P).
  split; intros (stop & Steps & Done);
    apply exact_paths_of_graph in Steps as (n & S).
  - destruct (exact_path_cancel_to_stop _ _ _ _ P _ _ S Done) as (rest & _ & Tail).
    exists stop. split; [apply exact_paths_of_graph; now exists rest|exact Done].
  - exists stop. split; [|exact Done].
    apply exact_paths_of_graph. exists (k+n). eapply exact_path_join; eassumption.
Qed.

Lemma active_related_graph_is_private : forall rules older s g,
  graph_round_relation rules older s g -> private_graph g.
Proof.
  intros rules older s g (c & z & Odd & R & ->).
  exists (cursor_snapshot c z). split; [exact Odd|split;[|reflexivity]].
  unfold round_relation in R.
  destruct (find_rule rules (snap_state s) (snap_head s)).
  - destruct R as [n ->]. change (216 < 6000). apply Nat.ltb_lt; vm_compute; reflexivity.
  - destruct R as (n & extra & ->). change (4910 < 6000). apply Nat.ltb_lt; vm_compute; reflexivity.
Qed.

Theorem public_boot_prefix_halt_equivalence : forall p x older g,
  graph_steps native_public_input_interpreter
    (graph_initial native_public_input_interpreter (encode_binary_input p x)) g ->
  graph_round_relation (graph_rules p) older (Snapshot (graph_start p) [] 0 x 1%Z) g ->
  (graph_halts_on native_public_input_interpreter (encode_binary_input p x) <->
   graph_halts_on p x).
Proof.
  intros p x older g Ready Related.
  unfold graph_halts_on.
  rewrite (graph_halt_after_prefix _ _ _ Ready).
  rewrite (public_halt_from_private_zone _ (active_related_graph_is_private _ _ _ _ Related)).
  exact (native_private_matches_original_halt p older
    (Snapshot (graph_start p) [] 0 x 1%Z) g eq_refl Related).
Qed.
