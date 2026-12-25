(* Outer transport for the runtime wait gate. Zero within the word is
   meaningful: the first zero after the initial blank separates the trigger
   from the runtime suffix; the next zero ends that suffix. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation GraphDecider
  GraphCompleteness NativeLengthParser NativeRuntimeTrigger NativeWitnessEntry
  NativeWitnessWindow NativeOutputEnvelope NativeCompilerStageLink NativeWitnessLink NativeResultLink NativeBootHalt NativeFoldSimulation.
Import ListNotations.
Unset Implicit Arguments.
Local Open Scope nat_scope.

Definition runtime_envelope_loader := GraphProgram 0 [
  GraphRule 0 0 1 3 GoLeft;
  GraphRule 1 0 2 1 GoRight;
  GraphRule 2 3 3 3 GoRight;
  GraphRule 3 1 3 4 GoRight; GraphRule 3 2 3 5 GoRight; GraphRule 3 0 4 3 GoRight;
  GraphRule 4 1 4 4 GoRight; GraphRule 4 2 4 5 GoRight; GraphRule 4 0 5 2 GoLeft;
  GraphRule 5 3 5 3 GoLeft; GraphRule 5 4 5 4 GoLeft; GraphRule 5 5 5 5 GoLeft;
  GraphRule 5 1 6 1 GoRight
].

Local Ltac env_step := eapply cursor_more;[reflexivity|].
Definition runtime_envelope_letters xs := Forall (fun a => a=1 \/ a=2) xs.

Lemma runtime_envelope_scan : forall q xs left suffix,
  (q=3 \/ q=4) -> runtime_envelope_letters xs ->
  cursor_steps runtime_envelope_loader (Cursor q left (xs++suffix))
    (Cursor q (rev (map window_cell xs)++left) suffix).
Proof.
  intros q xs. induction xs as [|a xs IH]; intros left suffix Q F;[constructor|].
  inversion F as [|? ? A B]; subst. cbn [map rev app]. rewrite <- app_assoc.
  destruct Q as [->| ->], A as [->| ->]; env_step;
    exact (IH (_::left) suffix ltac:(auto) B).
Qed.

Lemma runtime_envelope_rewind : forall visited suffix,
  Forall (fun a => 3 <= a <= 5) visited ->
  let cells := visited ++ [1] in
  cursor_steps runtime_envelope_loader (Cursor 5 (tl cells) (hd 0 cells::suffix))
    (Cursor 6 [1] (rev visited++suffix)).
Proof.
  intro visited. induction visited as [|a visited IH]; intros suffix F; cbn zeta.
  - env_step. constructor.
  - inversion F as [|? ? A B]; subst. cbn [tl hd app rev]. rewrite <- app_assoc.
    assert (Cases : a=3 \/ a=4 \/ a=5) by lia.
    destruct Cases as [->|[->| ->]]; env_step; exact (IH (_::suffix) B).
Qed.

Theorem runtime_envelope_loader_exact : forall pref tail,
  runtime_envelope_letters pref -> runtime_envelope_letters tail ->
  cursor_steps runtime_envelope_loader (Cursor 0 [] (0::pref++0::tail))
    (Cursor 6 [1] (window_cell 0::map window_cell (pref++0::tail)++[2])).
Proof.
  intros pref tail Prefix Suffix. do 3 env_step.
  pose proof (runtime_envelope_scan 3 pref [3;1] (0::tail) (or_introl eq_refl) Prefix) as P.
  eapply cursor_steps_trans;[exact P|]. env_step.
  pose proof (runtime_envelope_scan 4 tail (3::rev (map window_cell pref)++[3;1])
    [] (or_intror eq_refl) Suffix) as T.
  rewrite app_nil_r in T. eapply cursor_steps_trans;[exact T|].
  set (visited := rev (map window_cell tail)++3::rev (map window_cell pref)++[3]).
  assert (Shape : visited++[1] = rev (map window_cell tail)++3::rev (map window_cell pref)++[3;1]).
  { unfold visited. rewrite <- app_assoc. cbn [app]. rewrite <- app_assoc. reflexivity. }
  eapply cursor_more with (d:=Cursor 5 (tl (visited++[1])) (hd 0 (visited++[1])::[2])).
  - rewrite Shape. reflexivity.
  - assert (Tags : Forall (fun a => 3 <= a <= 5) visited).
    { unfold visited. apply Forall_app. split;[|constructor;[lia|apply Forall_app;split]].
      - apply Forall_rev,entry_copy_fits. exact Suffix.
      - apply Forall_rev,entry_copy_fits. exact Prefix.
      - constructor;[lia|constructor]. }
    pose proof (runtime_envelope_rewind visited [2] Tags) as R.
    replace (rev visited++[2]) with (window_cell 0::map window_cell (pref++0::tail)++[2]) in R.
    + exact R.
    + unfold visited. rewrite !rev_app_distr,!rev_involutive.
      cbn [rev app]. rewrite rev_app_distr,rev_involutive.
      cbn [rev app window_cell]. repeat rewrite <- app_assoc.
      rewrite map_app. cbn [map]. rewrite <- app_assoc. reflexivity.
Qed.

Definition runtime_envelope p :=
  stage_link runtime_envelope_loader 6 [3] 1 (witness_window p 1).

Theorem runtime_envelope_installs_exact_word : forall p trigger_bits runtime_bits,
  let x := runtime_trigger_word trigger_bits (witness_wire runtime_bits) in
  exists offset, Z.odd (1+offset)%Z=true /\
    graph_steps (runtime_envelope p) (graph_initial (runtime_envelope p) x)
      (encode_config (offset_snapshot (stage_offset runtime_envelope_loader 6)
        (window_image [] [] offset (native_initial p x)))).
Proof.
  intros p trigger_bits runtime_bits. cbv zeta.
  set (pref := 1::witness_wire (rev trigger_bits)).
  set (suffix := witness_wire runtime_bits).
  set (x := runtime_trigger_word trigger_bits suffix).
  assert (P : runtime_envelope_letters pref).
  { constructor;[now left|apply witness_wire_nonzero]. }
  pose proof (runtime_envelope_loader_exact pref suffix P (witness_wire_nonzero runtime_bits)) as Prep.
  change (cursor_steps runtime_envelope_loader (Cursor 0 [] (0::x))
    (Cursor 6 [1] (window_cell 0::map window_cell x++[2]))) in Prep.
  pose proof (stage_link_executes_both runtime_envelope_loader 6 [3] 1
    (witness_window p 1) (Cursor 0 [] (0::x)) 3 [] (map window_cell x++[2])
    (Cursor (window_live (graph_start p)) [1] (3::map window_cell x++[2]))
    Prep (or_introl eq_refl) eq_refl (cursor_refl _ _)) as Both.
  fold (runtime_envelope p) in Both.
  destruct (cursor_steps_native _ _ _ 1%Z Both eq_refl) as (z & Odd & Path).
  exists (z-1)%Z. replace (1+(z-1))%Z with z by lia. split;[exact Odd|].
  unfold offset_snapshot,window_image,native_initial.
  cbn [snap_state snap_left snap_head snap_right snap_base map app].
  replace (1+(z-1))%Z with z by lia. exact Path.
Qed.

Definition runtime_envelope_shift := stage_offset runtime_envelope_loader 6.
Definition runtime_envelope_image offset s :=
  offset_snapshot runtime_envelope_shift (window_image [] [] offset s).

Lemma runtime_envelope_run_inside : forall p fuel s,
  native_run (runtime_envelope p) (offset_snapshot runtime_envelope_shift s) fuel =
  option_map (offset_snapshot runtime_envelope_shift) (native_run (witness_window p 1) s fuel).
Proof.
  intros p fuel. induction fuel as [|fuel IH]; intro s;
    rewrite !native_run_lookup; cbn [offset_snapshot snap_state snap_head];
    unfold runtime_envelope_shift; change (runtime_envelope p) with
      (stage_link runtime_envelope_loader 6 [3] 1 (witness_window p 1)) at 1;
    rewrite stage_next_lookup;
    destruct (find_rule (graph_rules (witness_window p 1)) (snap_state s) (snap_head s)) as [r|];
    try reflexivity.
  cbn [option_map]. rewrite offset_result. apply IH.
Qed.

Lemma runtime_envelope_initial_control : forall p offset x,
  In (snap_state (runtime_envelope_image offset (native_initial p x)))
    (graph_control_states (runtime_envelope p)).
Proof.
  intros p offset x. right. apply in_map_iff.
  exists (GraphRule (stage_mid runtime_envelope_loader 6) 1
    (runtime_envelope_shift + window_live (graph_start p)) 1 GoRight).
  split;[reflexivity|].
  unfold runtime_envelope,stage_link,stage_bridge,runtime_envelope_shift.
  cbn [append_graph_rules graph_rules]. apply in_or_app; right.
  apply in_or_app; left. cbn [map In]. simpl. right. now left.
Qed.

Lemma empty_envelope_scratch_fits : window_scratch_fit 1 [] [].
Proof. repeat split; auto using Forall_nil; lia. Qed.

Theorem runtime_envelope_preserves_terminal : forall p x offset fuel t,
  native_run p (native_initial p x) fuel = Some t ->
  exists n, native_run (runtime_envelope p) (runtime_envelope_image offset (native_initial p x)) n =
    Some (runtime_envelope_image offset t).
Proof.
  intros p x offset fuel t R.
  destruct (window_run_preserves_exact_output p 1 offset fuel _ _ [] [] empty_envelope_scratch_fits R)
    as (n & ls & rs & _ & L & Rt & Run).
  apply suffix_empty in L as ->. apply suffix_empty in Rt as ->.
  exists n. unfold runtime_envelope_image. now rewrite runtime_envelope_run_inside,Run.
Qed.

Theorem runtime_envelope_reflects_terminal : forall p x offset n t,
  native_run (runtime_envelope p) (runtime_envelope_image offset (native_initial p x)) n = Some t ->
  exists k s, native_run p (native_initial p x) k = Some s /\
    t = runtime_envelope_image offset s.
Proof.
  intros p x offset n t R. unfold runtime_envelope_image in R.
  rewrite runtime_envelope_run_inside in R.
  destruct (native_run (witness_window p 1) (window_image [] [] offset (native_initial p x)) n)
    as [u|] eqn:E;[|discriminate].
  injection R as <-.
  destruct (window_run_reflects_exact_output p 1 offset n _ _ [] [] empty_envelope_scratch_fits E)
    as (k & s & ls & rs & _ & L & Rt & Run & ->).
  apply suffix_empty in L as ->. apply suffix_empty in Rt as ->.
  exists k,s. now split.
Qed.
