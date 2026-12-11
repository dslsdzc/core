(* The private, already-initialized interpreter is an exact halting
   simulation. Positivity is witnessed by the physical round boundary;
   the public wire initializer and result materializer are separate. *)
From Stdlib Require Import List Bool PeanoNat ZArith.
From CoreGraphRice Require Import Base TM Graph GraphRewrite GraphDecider Simulation NativeLengthParser
  NativeBinaryIO NativeResultLink NativeRuleLoop NativeRoundBand NativeRoundClosure NativeRoundTerminal
  NativeLookupReturn NativeRoundAssembler NativeMacroRefinement NativeSnapshotResume.
Import ListNotations.
Local Open Scope nat_scope.
Set Warnings "-abstract-large-number".

Definition simulated_step rules s :=
  option_map (rule_result s) (find_rule rules (snap_state s) (snap_head s)).
Definition retained_exit s rules n extra older :=
  Cursor 4910 (29::repeat 28 n++12::rev (raw_rule_cells rules)++8::older)
    (return_frame s extra None).
Definition round_relation rules older s c :=
  match find_rule rules (snap_state s) (snap_head s) with
  | Some r => exists n, c = banded_writeback s r rules n older
  | None => exists n extra, c = retained_exit s rules n extra older
  end.
Definition graph_round_relation rules older s g :=
  exists c z, Z.odd z = true /\ round_relation rules older s c /\
    g = encode_config (cursor_snapshot c z).
Definition final_configuration rules older s g :=
  exists n extra z, Z.odd z = true /\
    g = encode_config (cursor_snapshot (retained_exit s rules n extra older) z).

Lemma private_round_exit_no_rule : forall a,
  find_rule (graph_rules native_round_interpreter) 4910 a = None.
Proof.
  intro a.
  assert (C : forallb (fun r => negb (rule_state r =? 4910))
    (graph_rules native_round_interpreter) = true) by (vm_compute; reflexivity).
  destruct (find_rule (graph_rules native_round_interpreter) 4910 a) as [r|] eqn:E; [|reflexivity].
  destruct (found_rule_has_source _ _ _ _ E) as [I Eq].
  rewrite forallb_forall in C. specialize (C r I).
  now rewrite Eq, Nat.eqb_refl in C.
Qed.

Lemma graph_depth_of_cursor_execution : forall p n c d z,
  exact_path (cursor_step p) n c d -> Z.odd z = true ->
  exists w, Z.odd w = true /\
    exact_path (graph_step p) n (encode_config (cursor_snapshot c z))
                               (encode_config (cursor_snapshot d w)).
Proof.
  intros p n c d z Run. revert z.
  induction Run as [c|n c d e First Tail IH]; intros z Odd.
  - exists z. split; [exact Odd|constructor].
  - pose proof (graph_step_encode_rule_cases p (cursor_snapshot c z) Odd) as E.
    unfold cursor_step in First.
    destruct (find_rule (graph_rules p) (cur_state c) (hd 0 (cur_front c))) as [r|] eqn:Rule;
      [|discriminate].
    injection First as <-.
    change (snap_state (cursor_snapshot c z)) with (cur_state c) in E.
    change (snap_head (cursor_snapshot c z)) with (hd 0 (cur_front c)) in E.
    rewrite Rule in E.
    destruct (rule_direction r) eqn:D.
    + destruct (IH (z-2)%Z (Z_odd_step_left z Odd)) as (w & W & Path).
      exists w. split; [exact W|]. econstructor; [|exact Path].
      rewrite E. unfold cursor_snapshot,tape_front,rule_result. now rewrite D.
    + destruct (IH (z+2)%Z (Z_odd_step_right z Odd)) as (w & W & Path).
      exists w. split; [exact W|]. econstructor; [|exact Path].
      rewrite E. unfold cursor_snapshot,tape_front,rule_result.
      rewrite D. simpl. now destruct (tl (cur_front c)).
Qed.

Lemma native_positive_cycle : forall rules older s c t,
  round_relation rules older s c ->
  simulated_step rules s = Some t ->
  exists n d,
    exact_path (cursor_step native_round_interpreter) (S n) c d /\
    round_relation rules older t d.
Proof.
  intros rules older s c t Related Step.
  unfold simulated_step,round_relation in *.
  destruct (find_rule rules (snap_state s) (snap_head s)) as [r|] eqn:F; [|discriminate].
  inversion Step as [Eq]. subst t. destruct Related as [n ->].
  destruct (native_interpreter_preserves_banded_lookup s r rules n older) as (j & extra & Safe & Native).
  set (t := rule_result s r) in *.
  apply exact_graph_cursor_paths in Native as (before & Prefix).
  destruct before as [|k]; [inversion Prefix|].
  destruct (find_rule rules (snap_state t) (snap_head t)) as [chosen|].
  - destruct (native_matched_frame_reenters t chosen extra j
      (rev (raw_rule_cells rules)++8::older) Safe) as (d & Reenter).
    apply exact_graph_cursor_paths in Reenter as (after & Suffix).
    exists (k+after), (banded_writeback t chosen rules d older).
    split; [exact (exact_path_join _ (S k) after _ _ _ Prefix Suffix)|now exists d].
  - pose proof (native_exhaustion_keeps_final_configuration t extra
      (repeat 28 j++12::rev (raw_rule_cells rules)++8::older) Safe) as Stop.
    apply exact_graph_cursor_paths in Stop as (after & Suffix).
    exists (k+after), (retained_exit t rules j extra older).
    split; [exact (exact_path_join _ (S k) after _ _ _ Prefix Suffix)|now exists j,extra].
Qed.

Lemma native_graph_positive_cycle : forall rules older s g t,
  graph_round_relation rules older s g -> simulated_step rules s = Some t ->
  exists n h, exact_path (graph_step native_round_interpreter) (S n) g h /\
    graph_round_relation rules older t h.
Proof.
  intros rules older s g t (c & z & Odd & Rel & ->) Step.
  destruct (native_positive_cycle _ _ _ _ _ Rel Step) as (n & d & Path & New).
  destruct (graph_depth_of_cursor_execution _ _ _ _ _ Path Odd) as (w & Valid & Graph).
  exists n, (encode_config (cursor_snapshot d w)). split; [exact Graph|].
  now exists d,w.
Qed.

Lemma native_graph_terminal_cycle : forall rules older s g,
  graph_round_relation rules older s g -> simulated_step rules s = None ->
  exists n h, exact_path (graph_step native_round_interpreter) n g h /\
    graph_step native_round_interpreter h = None /\ final_configuration rules older s h.
Proof.
  intros rules older s g (c & z & Odd & Rel & ->) Stop.
  unfold simulated_step,round_relation in *.
  destruct (find_rule rules (snap_state s) (snap_head s)); [discriminate|].
  destruct Rel as (n & extra & ->).
  eexists 0, _. split; [constructor|]. split.
  - rewrite graph_step_encode_rule_cases by exact Odd.
    change (match find_rule (graph_rules native_round_interpreter) 4910
          (snap_head (cursor_snapshot (retained_exit s rules n extra older) z)) with
      | Some r => Some (encode_config (rule_result (cursor_snapshot (retained_exit s rules n extra older) z) r))
      | None => None end = None).
    now rewrite private_round_exit_no_rule.
  - now exists n,extra,z.
Qed.

Lemma exact_paths_of_graph : forall p g h,
  graph_steps p g h <-> exists n, exact_path (graph_step p) n g h.
Proof.
  intros p g h. split.
  - intro R. induction R as [g|g h t Step Rest [n Path]].
    + exists 0. constructor.
    + exists (S n). eapply exact_more; eassumption.
  - intros [n Path]. induction Path; [constructor|].
    eapply GraphStepsStep; eassumption.
Qed.

Theorem native_private_round_halts_iff : forall rules older s g,
  graph_round_relation rules older s g ->
  (graph_halts native_round_interpreter g <->
   exists n last, exact_path (simulated_step rules) n s last /\ simulated_step rules last = None).
Proof.
  intros rules older s g Related. split.
  - intros (h & P & Done). apply exact_paths_of_graph in P as (n & Path).
    destruct (positive_macro_reflects_halt
       (simulated_step rules) (graph_step native_round_interpreter)
       (graph_round_relation rules older) (final_configuration rules older)
       (fun a b t => native_graph_positive_cycle rules older a t b) (native_graph_terminal_cycle rules older)
       n g h Path Done s Related) as (m & t & Source & Stop & _).
    now exists m,t.
  - intros (n & t & Path & Last).
    destruct (positive_macro_forward (simulated_step rules) (graph_step native_round_interpreter)
       (graph_round_relation rules older) (final_configuration rules older)
       (fun a b t => native_graph_positive_cycle rules older a t b) (native_graph_terminal_cycle rules older)
       n s t g Path Last Related) as (m & h & Run & Stop & _).
    exists h. split; [apply exact_paths_of_graph; now exists m|exact Stop].
Qed.

Corollary native_private_round_no_false_halt : forall rules older s g,
  graph_round_relation rules older s g ->
  (forall n t, exact_path (simulated_step rules) n s t -> simulated_step rules t <> None) ->
  ~ graph_halts native_round_interpreter g.
Proof.
  intros rules older s g Rel Live Halt.
  apply (native_private_round_halts_iff _ _ _ _ Rel) in Halt.
  destruct Halt as (n & t & Run & Stop). exact (Live n t Run Stop).
Qed.
