(* Quotient only trailing blanks on each logical half-tape. This module
   proves halting equivalence; it does not quotient the observed output of
   the eventual witness machine. Its allocated-cell boundaries still matter. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation
  GraphDecider GraphCompleteness NativeFoldIsolation NativeBootHalt
  NativeClosedSpecialization FixedGraphHalting UniversalPrefix.
Import ListNotations.
Unset Implicit Arguments.
Local Open Scope nat_scope.

Definition padding_eq (l r : list nat) :=
  forall i, nth i l 0 = nth i r 0.

Lemma padding_eq_refl : forall l, padding_eq l l.
Proof. intros l i; reflexivity. Qed.
Lemma padding_eq_sym : forall l r, padding_eq l r -> padding_eq r l.
Proof. intros l r P i. symmetry. apply P. Qed.
Lemma padding_eq_trans : forall l r s, padding_eq l r -> padding_eq r s -> padding_eq l s.
Proof. intros l r s P Q i. now rewrite P,Q. Qed.
Lemma padding_cons : forall a l r, padding_eq l r -> padding_eq (a::l) (a::r).
Proof. intros a l r P [|i]; [reflexivity|apply P]. Qed.
Lemma padding_nil_zero : padding_eq [] [0].
Proof. intros [|i]; [reflexivity|now destruct i]. Qed.
Lemma padding_append : forall prefix l r, padding_eq l r ->
  padding_eq (prefix++l) (prefix++r).
Proof. induction prefix; cbn; intros; auto using padding_cons. Qed.
Lemma padding_end_zero : forall l, padding_eq (l++[0]) l.
Proof.
  intro l. rewrite <- (app_nil_r l) at 2.
  apply padding_append, padding_eq_sym, padding_nil_zero.
Qed.
Lemma padding_head : forall l r, padding_eq l r -> hd 0 l = hd 0 r.
Proof. intros [|a l] [|b r] P; exact (P 0). Qed.
Lemma padding_tail : forall l r, padding_eq l r -> padding_eq (tl l) (tl r).
Proof. intros [|a l] [|b r] P [|i]; first [reflexivity|exact (P 1)|exact (P (S (S i)))]. Qed.

Definition snapshot_padding s t :=
  snap_state s = snap_state t /\ snap_head s = snap_head t /\
  padding_eq (snap_left s) (snap_left t) /\ padding_eq (snap_right s) (snap_right t).
Lemma snapshot_padding_trans : forall a b c,
  snapshot_padding a b -> snapshot_padding b c -> snapshot_padding a c.
Proof.
  intros a b c [Q [H [L R]]] [Q' [H' [L' R']]]; repeat split;
    try congruence; eauto using padding_eq_trans.
Qed.
Lemma snapshot_padding_step : forall s t r,
  snapshot_padding s t -> snapshot_padding (rule_result s r) (rule_result t r).
Proof.
  intros s t r [_ [_ [L R]]]. unfold rule_result.
  destruct (rule_direction r); repeat split; cbn [snap_head snap_left snap_right].
  - exact (padding_head _ _ L).
  - exact (padding_tail _ _ L).
  - exact (padding_cons _ _ _ R).
  - exact (padding_head _ _ R).
  - exact (padding_cons _ _ _ L).
  - exact (padding_tail _ _ R).
Qed.

Definition tracks := (nat * nat)%type.
Definition zeros : tracks := (0,0).
Definition track (side : bool) (c : tracks) := if side then snd c else fst c.
Definition track_write (side : bool) (c : tracks) w : tracks :=
  if side then (fst c,w) else (w,snd c).
Definition pack_tracks B mark (c : tracks) := fold_pack B mark (fst c) (snd c).
Definition fits B (c : tracks) := fst c < B /\ snd c < B.
Definition origin_at (near : list tracks) := match near with []=>true | _=>false end.
Fixpoint pack_near B near : list nat :=
  match near with
  | [] => []
  | c::rest => pack_tracks B (origin_at rest) c :: pack_near B rest
  end.

Record fold_layout := Layout {
  layout_state : nat;
  layout_side : bool;
  layout_far : list tracks;
  layout_cell : tracks;
  layout_near : list tracks;
  layout_base : Z
}.
Definition layout_fits B l :=
  fits B (layout_cell l) /\ Forall (fits B) (layout_far l) /\ Forall (fits B) (layout_near l).
Definition layout_native B runtime l :=
  Snapshot (fold_ctrl false (layout_side l) (layout_state l))
    (map (pack_tracks B false) (layout_far l))
    (pack_tracks B (origin_at (layout_near l)) (layout_cell l))
    (pack_near B (layout_near l) ++ runtime) (layout_base l).
Definition layout_source l :=
  let '(Layout q side far c near _) := l in
  let positive := map fst near ++ map snd (rev near ++ c::far) in
  let negative := map snd near ++ map fst (rev near ++ c::far) in
  if side then Snapshot q (map snd far) (snd c) negative 1%Z
  else Snapshot q positive (fst c) (map fst far) 1%Z.
Definition track_pad_far (l : list tracks) := match l with [] => [zeros] | _ => l end.
Definition layout_tick l r :=
  let '(Layout _ side far c near z) := l in
  let c' := track_write side c (rule_write_symbol r) in
  let q' := rule_next_state r in
  if fold_away side (rule_direction r) then
    Layout q' side (tl far) (hd zeros far) (c'::near) (z-2)%Z
  else match near with
  | [] => Layout q' (negb side) (track_pad_far far) c' [] z
  | n::rest => Layout q' side (c'::far) n rest (z+2)%Z
  end.

Lemma track_write_fit : forall B side c w,
  fits B c -> w < B -> fits B (track_write side c w).
Proof. intros B [] [a b] w [A C] W; now split. Qed.
Lemma far_pop_fit : forall B far, 0 < B ->
  Forall (fits B) far -> fits B (hd zeros far) /\ Forall (fits B) (tl far).
Proof.
  intros B [|c far] P F; cbn [hd tl].
  - split; [now split|constructor].
  - now inversion F.
Qed.
Lemma far_pad_fit : forall B far, 0 < B ->
  Forall (fits B) far -> Forall (fits B) (track_pad_far far).
Proof.
  intros B [|c far] P F; [|exact F]. cbn [track_pad_far].
  constructor; [now split|constructor].
Qed.
Lemma layout_tick_fit : forall B l r,
  0 < B -> layout_fits B l -> rule_write_symbol r < B -> layout_fits B (layout_tick l r).
Proof.
  intros B [q side far c near z] r Pos [C [F N]] W.
  pose proof (track_write_fit B side c _ C W) as Wr.
  unfold layout_tick,layout_fits. cbn [layout_cell layout_far layout_near] in *.
  destruct (fold_away side (rule_direction r)).
  - destruct (far_pop_fit B far Pos F) as [Head Tail].
    split; [exact Head|]. split; [exact Tail|now constructor].
  - destruct near as [|n near]; cbn [layout_cell layout_far layout_near].
    + split; [exact Wr|]. split; [now apply far_pad_fit|constructor].
    + inversion N; subst. split; [assumption|]. split; [now constructor|assumption].
Qed.

Lemma layout_tick_source_matches : forall l r,
  snapshot_padding (layout_source (layout_tick l r)) (rule_result (layout_source l) r).
Proof.
  intros [q [] far [a b] near z] r; destruct (rule_direction r) eqn:D;
    cbn [layout_tick fold_away negb track_write layout_source];
    unfold rule_result; rewrite D;
    cbn [snap_state snap_left snap_head snap_right].
  all: try (destruct near as [|[na nb] near]).
  all: destruct far as [|[fa fb] far];
    cbn [fold_away negb layout_source snap_state snap_left snap_head snap_right hd tl map fst snd rev app zeros track_pad_far];
    repeat rewrite map_app;
    cbn [map fst snd app];
    repeat rewrite <- app_assoc;
    cbn [app];
    repeat split; cbn [snap_left snap_right snap_head snap_state fst snd zeros]; try reflexivity;
    eauto 10 using padding_eq_refl,padding_nil_zero,padding_eq_sym,padding_cons,padding_append,padding_end_zero.
Qed.

Lemma track_pack_observe : forall B mark side c,
  fits B c ->
  fold_read B side (pack_tracks B mark c) = track side c /\
  fold_mark (pack_tracks B mark c) = mark.
Proof.
  intros B mark [] [a b] [A _]; destruct (fold_pack_roundtrip B mark a b A) as [L [H M]];
    unfold fold_read,pack_tracks,track; cbn [fst snd]; now split.
Qed.
Lemma track_pack_write : forall B mark side c w,
  fits B c ->
  fold_write B side (pack_tracks B mark c) w = pack_tracks B mark (track_write side c w).
Proof.
  intros B mark [] [a b] w [A _]; destruct (fold_pack_roundtrip B mark a b A) as [L [H M]];
    unfold fold_write,pack_tracks,track_write; cbn [fst snd]; now rewrite M,?L,?H.
Qed.

Lemma track_pack_zero : forall B, pack_tracks B false zeros = 0.
Proof. intro B. unfold pack_tracks,fold_pack,zeros. cbn [fst snd]. now rewrite Nat.mul_0_r. Qed.

Definition physical_tick p s :=
  option_map (rule_result s) (find_rule (graph_rules p) (snap_state s) (snap_head s)).
Fixpoint physical_prefix p k s :=
  match k with
  | 0 => Some s
  | S n => match physical_tick p s with
           | Some t => physical_prefix p n t | None => None end
  end.
Lemma physical_prefix_run_after : forall p n s t k,
  physical_prefix p n s = Some t ->
  native_run p s (n+k) = native_run p t k.
Proof.
  intros p n. induction n as [|n IH]; intros s t k P.
  - now injection P as <-.
  - cbn [physical_prefix] in P. unfold physical_tick in P.
    cbn [Nat.add]. rewrite native_run_lookup.
    destruct (find_rule (graph_rules p) (snap_state s) (snap_head s)); [|discriminate].
    now apply IH.
Qed.
Lemma physical_prefix_short_not_halted : forall p n s t k,
  physical_prefix p n s = Some t -> k < n -> native_run p s k = None.
Proof.
  intros p n. induction n as [|n IH]; intros s t [|k] P L; try lia.
  all: cbn [physical_prefix] in P; unfold physical_tick in P; rewrite native_run_lookup;
    destruct (find_rule (graph_rules p) (snap_state s) (snap_head s)); try discriminate.
  - reflexivity.
  - eapply IH; [exact P|lia].
Qed.

Lemma layout_dispatch : forall p B runtime l,
  In (layout_state l) (graph_control_states p) -> layout_fits B l ->
  find_rule (graph_rules (folded_trigger p B))
    (snap_state (layout_native B runtime l)) (snap_head (layout_native B runtime l)) =
  fold_dispatch p B (false, layout_side l, layout_state l,
    pack_tracks B (origin_at (layout_near l)) (layout_cell l)).
Proof.
  intros p B x [q side far [a b] near z] Q [[A C] _].
  cbn [layout_native snap_state snap_head layout_state layout_side layout_near layout_cell].
  apply fold_lookup_dispatch; [exact Q|now apply fold_pack_bound].
Qed.

Lemma layout_source_key : forall l,
  snap_state (layout_source l) = layout_state l /\
  snap_head (layout_source l) = track (layout_side l) (layout_cell l).
Proof. intros [q [] far [a b] near z]; now split. Qed.

Lemma layout_no_rule : forall p B runtime l,
  In (layout_state l) (graph_control_states p) -> layout_fits B l ->
  find_rule (graph_rules p) (snap_state (layout_source l)) (snap_head (layout_source l)) = None ->
  find_rule (graph_rules (folded_trigger p B))
    (snap_state (layout_native B runtime l)) (snap_head (layout_native B runtime l)) = None.
Proof.
  intros p B x l Q F R.
  rewrite layout_dispatch by assumption. cbn [fold_dispatch].
  destruct (layout_source_key l) as [S H]. rewrite S,H in R.
  rewrite (proj1 (track_pack_observe B _ _ _ (proj1 F))),R. reflexivity.
Qed.

Theorem layout_physical_step : forall p B runtime l r,
  0 < B -> In (layout_state l) (graph_control_states p) -> layout_fits B l ->
  find_rule (graph_rules p) (snap_state (layout_source l)) (snap_head (layout_source l)) = Some r ->
  exists n, 0 < n /\ n <= 2 /\
    physical_prefix (folded_trigger p B) n (layout_native B runtime l) =
      Some (layout_native B runtime (layout_tick l r)).
Proof.
  intros p B x [q side far c near z] r Pos Q F R.
  pose proof (layout_dispatch p B x (Layout q side far c near z) Q F) as Dispatch.
  pose proof (layout_source_key (Layout q side far c near z)) as [SQ SH].
  rewrite SQ,SH in R.
  cbn [layout_state layout_side layout_cell layout_near] in R,Dispatch.
  cbn [fold_dispatch] in Dispatch.
  pose proof (track_pack_observe B (origin_at near) side c (proj1 F)) as [Read Mark].
  rewrite Read,R,Mark,(track_pack_write B (origin_at near) side c _ (proj1 F)) in Dispatch.
  unfold layout_tick.
  destruct (fold_away side (rule_direction r)) eqn:E.
  - exists 1. split; [lia|]. split; [lia|].
    cbn [physical_prefix]. unfold physical_tick. rewrite Dispatch.
    destruct far as [|f far]; [|reflexivity].
    cbn [option_map]. unfold layout_native,rule_result. cbn [layout_state layout_cell layout_near hd tl origin_at snap_left snap_right snap_head snap_state snap_base pack_near rule_direction rule_next_state rule_write_symbol].
    rewrite track_pack_zero. reflexivity.
  - destruct near as [|u near].
    + exists 2. split; [lia|]. split; [lia|].
      cbn [physical_prefix]. unfold physical_tick at 1. rewrite Dispatch.
      cbn [origin_at option_map].
      set (row := GraphRule (fold_ctrl false side q) (pack_tracks B true c)
        (fold_ctrl true (negb side) (rule_next_state r))
        (pack_tracks B true (track_write side c (rule_write_symbol r))) GoLeft).
      set (mid := rule_result (layout_native B x (Layout q side far c [] z)) row).
      assert (MS : snap_state mid = fold_ctrl true (negb side) (rule_next_state r)) by reflexivity.
      assert (MC : snap_head mid < fold_span B).
      { change (hd 0 (map (pack_tracks B false) far) < fold_span B).
        destruct (far_pop_fit B far Pos (proj1 (proj2 F))) as [Head _].
        destruct far; [unfold fold_span; cbn; nia|].
        cbn [map hd] in *. unfold pack_tracks. apply fold_pack_bound; exact (proj1 Head) || exact (proj2 Head). }
      assert (Next : In (rule_next_state r) (graph_control_states p)).
      { apply lookup_rule_found in R as [I _]. right. now apply in_map. }
      unfold physical_tick. rewrite MS, fold_lookup_dispatch by assumption.
      cbn [fold_dispatch option_map].
      destruct far as [|f far].
      * unfold mid,row,rule_result. cbn [layout_native layout_tick layout_far track_pad_far
          layout_cell layout_near layout_side layout_base layout_state origin_at pack_near
          rule_direction snap_left snap_right snap_state snap_head snap_base
          rule_state rule_symbol rule_next_state rule_write_symbol map].
        unfold layout_native; cbn [layout_far layout_cell layout_near layout_base layout_side layout_state map origin_at pack_near]; rewrite track_pack_zero. replace (z - 2 + 2)%Z with z by lia. reflexivity.
      * unfold mid,row,rule_result. cbn [layout_native layout_tick rule_direction snap_base
          snap_state snap_left snap_head snap_right map pack_near origin_at layout_base
          layout_state layout_side layout_cell layout_far layout_near rule_next_state rule_write_symbol track_pad_far].
        replace (z - 2 + 2)%Z with z by lia. reflexivity.
    + exists 1. split; [lia|]. split; [lia|].
      cbn [physical_prefix]. unfold physical_tick. rewrite Dispatch.
      cbn [origin_at option_map].
      reflexivity.
Qed.

Lemma layout_tick_state : forall l r, layout_state (layout_tick l r) = rule_next_state r.
Proof.
  intros [q side far c [|u near] z] r; unfold layout_tick.
  all: now destruct (fold_away side (rule_direction r)).
Qed.
Lemma layout_tick_control : forall p l r,
  find_rule (graph_rules p) (snap_state (layout_source l)) (snap_head (layout_source l)) = Some r ->
  In (layout_state (layout_tick l r)) (graph_control_states p).
Proof.
  intros p l r R. rewrite layout_tick_state. right.
  apply lookup_rule_found in R as [I _]. now apply in_map.
Qed.

Section ExactHalting.
Context (p : graph_program) (B : nat) (runtime : list nat).
Hypothesis Pos : 0 < B.
Hypothesis Fit : fold_writes_fit p B.

Lemma layout_relation_key : forall s l,
  snapshot_padding (layout_source l) s ->
  find_rule (graph_rules p) (snap_state (layout_source l)) (snap_head (layout_source l)) =
  find_rule (graph_rules p) (snap_state s) (snap_head s).
Proof. intros s l [Q [H _]]. now rewrite Q,H. Qed.

Lemma layout_fit_after : forall l r,
  layout_fits B l ->
  find_rule (graph_rules p) (snap_state (layout_source l)) (snap_head (layout_source l)) = Some r ->
  layout_fits B (layout_tick l r).
Proof.
  intros l r F R. apply layout_tick_fit; [exact Pos|exact F|apply Fit].
  now apply lookup_rule_found in R as [I _].
Qed.

Lemma folded_run_from_source : forall fuel s t l,
  In (layout_state l) (graph_control_states p) -> layout_fits B l ->
  snapshot_padding (layout_source l) s ->
  native_run p s fuel = Some t ->
  exists n u, n <= 2*fuel /\
    native_run (folded_trigger p B) (layout_native B runtime l) n = Some u.
Proof.
  induction fuel as [|fuel IH]; intros s t l Q F P R;
    rewrite native_run_lookup in R;
    destruct (find_rule (graph_rules p) (snap_state s) (snap_head s)) as [r|] eqn:E;
    try discriminate.
  all: pose proof (layout_relation_key s l P) as Key; rewrite E in Key.
  all: try (exists 0,(layout_native B runtime l); split; [lia|];
    rewrite native_run_lookup, layout_no_rule by assumption; reflexivity).
  destruct (layout_physical_step p B runtime l r Pos Q F Key) as (n & NP & NB & Phys).
  assert (Mapped : snapshot_padding (layout_source (layout_tick l r)) (rule_result s r)).
  { eapply snapshot_padding_trans; [apply layout_tick_source_matches|now apply snapshot_padding_step]. }
  destruct (IH _ _ _ (layout_tick_control p l r Key) (layout_fit_after l r F Key) Mapped R)
    as (k & u & Bound & Run).
  exists (n+k),u. split; [lia|].
  now rewrite (physical_prefix_run_after _ n _ _ k Phys).
Qed.

Lemma source_run_from_folded : forall fuel s t l,
  In (layout_state l) (graph_control_states p) -> layout_fits B l ->
  snapshot_padding (layout_source l) s ->
  native_run (folded_trigger p B) (layout_native B runtime l) fuel = Some t ->
  exists n u, n <= fuel /\ native_run p s n = Some u.
Proof.
  intro fuel. induction fuel as [fuel IH] using lt_wf_ind.
  intros s t l Q F P R.
  pose proof (layout_relation_key s l P) as Key.
  destruct (find_rule (graph_rules p) (snap_state s) (snap_head s)) as [r|] eqn:E.
  - destruct (layout_physical_step p B runtime l r Pos Q F Key) as (n & NP & NB & Phys).
    assert (Enough : n <= fuel).
    { destruct (Nat.le_gt_cases n fuel); [assumption|].
      rewrite (physical_prefix_short_not_halted _ n _ _ fuel Phys H) in R. discriminate. }
    assert (Run : native_run (folded_trigger p B) (layout_native B runtime (layout_tick l r)) (fuel-n) = Some t).
    { rewrite <- (physical_prefix_run_after _ n _ _ _ Phys).
      replace (n+(fuel-n)) with fuel by lia. exact R. }
    assert (Mapped : snapshot_padding (layout_source (layout_tick l r)) (rule_result s r)).
    { eapply snapshot_padding_trans; [apply layout_tick_source_matches|now apply snapshot_padding_step]. }
    destruct (IH (fuel-n) ltac:(lia) _ _ _ (layout_tick_control p l r Key)
      (layout_fit_after l r F Key) Mapped Run) as (k & u & Bound & Ur).
    exists (S k),u. split; [lia|]. now rewrite native_run_lookup,E.
  - exists 0,s. split; [lia|]. now rewrite native_run_lookup,E.
Qed.
End ExactHalting.

Definition fold_start_layout p :=
  Layout (graph_start p) false [zeros] zeros [] 1%Z.
Lemma fold_entry_is_layout_native : forall p B runtime,
  layout_native B runtime (fold_start_layout p) = fold_entry_snapshot p runtime.
Proof.
  intros. unfold layout_native,fold_start_layout,fold_entry_snapshot.
  cbn [layout_state layout_side layout_far layout_cell layout_near layout_base map app pack_near origin_at].
  rewrite track_pack_zero. unfold pack_tracks,fold_pack,zeros. cbn [fst snd].
  now rewrite Nat.mul_0_r.
Qed.
Lemma fold_initial_projection : forall p,
  snapshot_padding (layout_source (fold_start_layout p)) (native_initial p []).
Proof. intros p. repeat split; intros [|[|[|i]]]; reflexivity. Qed.
Lemma fold_initial_fit : forall p B, 0 < B -> layout_fits B (fold_start_layout p).
Proof.
  intros p B Pos. split; [now split|]. split; [constructor; [now split|constructor]|constructor].
Qed.

Lemma folded_halt_from_snapshot : forall p s,
  valid_tm_config s ->
  graph_halts p (encode_config s) <->
  exists fuel final, native_run p s fuel = Some final.
Proof.
  intros p s V. split.
  - intros (g & T & N). destruct (native_run_complete _ _ _ T N s eq_refl V) as (k & final & R & _).
    now exists k, final.
  - intros (k & final & R). exists (encode_config final). now apply (native_run_sound _ _ _ _ V R).
Qed.

Lemma fold_boot_trace_equivalence : forall p B runtime g,
  0 < B -> fold_writes_fit p B ->
  graph_steps (booted_fold p B) (encode_config (fold_entry_snapshot p runtime)) g <->
  graph_steps (folded_trigger p B) (encode_config (fold_entry_snapshot p runtime)) g.
Proof.
  intros p B x g Pos Fit. split; intro T;
    pose proof (fold_entry_live p B x Pos) as L;
    assert (V : valid_tm_config (fold_entry_snapshot p x)) by reflexivity;
    set (entry := fold_entry_snapshot p x) in *;
    remember (encode_config entry) as initial eqn:E;
    generalize dependent entry;
    induction T; intros s E L V; subst.
  - constructor.
  - rewrite (booted_fold_step_after_entry p B x s L V) in H.
    destruct (fold_graph_step_live p B x s g' Pos Fit L V H) as (m & Em & Ml & Mv).
    eapply GraphStepsStep; [exact H|exact (IHT m Em Ml Mv)].
  - constructor.
  - destruct (fold_graph_step_live p B x s g' Pos Fit L V H) as (m & Em & Ml & Mv).
    eapply GraphStepsStep; [rewrite (booted_fold_step_after_entry p B x s L V); exact H|].
    exact (IHT m Em Ml Mv).
Qed.

Lemma fold_booted_halt_at_entry : forall p B runtime,
  0 < B -> fold_writes_fit p B ->
  graph_halts (booted_fold p B) (encode_config (fold_entry_snapshot p runtime)) <->
  graph_halts (folded_trigger p B) (encode_config (fold_entry_snapshot p runtime)).
Proof.
  intros p B x Pos Fit. split; intros (g & T & N); exists g.
  - apply fold_boot_trace_equivalence in T as Tf; try assumption. split; [exact Tf|].
    destruct (folded_trigger_preserves_runtime p B x _ _ Pos Fit
      (fold_entry_live p B x Pos) eq_refl Tf) as (t & -> & L & V).
    now rewrite <- (booted_fold_step_after_entry p B x t L V).
  - apply fold_boot_trace_equivalence in T as Tb; try assumption. split; [exact Tb|].
    destruct (folded_trigger_preserves_runtime p B x _ _ Pos Fit
      (fold_entry_live p B x Pos) eq_refl T) as (t & -> & L & V).
    now rewrite (booted_fold_step_after_entry p B x t L V).
Qed.

Theorem booted_fold_halts_iff_source : forall p B runtime,
  0 < B -> fold_writes_fit p B ->
  graph_halts_on (booted_fold p B) runtime <-> graph_halts_on p [].
Proof.
  intros p B x Pos Fit.
  unfold graph_halts_on at 1.
  rewrite (graph_halt_after_prefix _ _ _ (fold_boot_preserves_entry_input p B x)),
    (fold_booted_halt_at_entry p B x Pos Fit).
  rewrite folded_halt_from_snapshot by reflexivity.
  rewrite native_halts_iff_graph, <- (fold_entry_is_layout_native p B x).
  pose proof (fold_initial_fit p B Pos) as F.
  pose proof (fold_initial_projection p) as P.
  assert (Q : In (layout_state (fold_start_layout p)) (graph_control_states p)) by now left.
  split; intros (k & t & R).
  - destruct (source_run_from_folded p B x Pos Fit k _ t _ Q F P R) as (n & u & _ & U).
    now exists n,u.
  - destruct (folded_run_from_source p B x Pos Fit k _ t _ Q F P R) as (n & u & _ & U).
    now exists n,u.
Qed.

Definition trigger_alphabet_bound p :=
  S (fold_right Nat.max 0 (map rule_write_symbol (graph_rules p))).
Lemma trigger_writes_fit : forall p, fold_writes_fit p (trigger_alphabet_bound p).
Proof.
  intros p r I. unfold trigger_alphabet_bound.
  apply Nat.lt_succ_r,graph_max_contains. now apply in_map.
Qed.
Definition isolated_fixed_trigger query :=
  let p := specialize_closed_graph universal_graph_program_prefix query in
  isolated_release p (trigger_alphabet_bound p).
Theorem isolated_fixed_trigger_halts_iff : forall query runtime,
  graph_halts_on (isolated_fixed_trigger query) runtime <-> fixed_graph_halt query.
Proof.
  intros query runtime. unfold isolated_fixed_trigger.
  rewrite isolated_trigger_halts_iff_folded_trigger, booted_fold_halts_iff_source
    by (try apply trigger_writes_fit; unfold trigger_alphabet_bound; lia).
  apply specialize_closed_graph_halts.
Qed.

Definition fixed_trigger_checkpoint query :=
  let p := specialize_closed_graph universal_graph_program_prefix query in
  S (graph_sink (booted_fold p (trigger_alphabet_bound p))).

Theorem isolated_fixed_trigger_releases_iff_halts : forall query runtime,
  (exists t,
    graph_steps (isolated_fixed_trigger query)
      (graph_initial (isolated_fixed_trigger query) runtime) (encode_config t) /\
    valid_tm_config t /\ snap_state t = fixed_trigger_checkpoint query /\
    snap_head t = hd 0 runtime /\ snap_right t = tl runtime) <->
  fixed_graph_halt query.
Proof.
  intros query x. split.
  - intros (t & T & V & Q & _).
    apply (proj1 (isolated_fixed_trigger_halts_iff query x)).
    exists (encode_config t). split; [exact T|].
    now apply isolated_exit_stops.
  - intros H. unfold isolated_fixed_trigger, fixed_trigger_checkpoint.
    set (p := specialize_closed_graph universal_graph_program_prefix query).
    set (B := trigger_alphabet_bound p).
    assert (P : 0 < B) by (unfold B,trigger_alphabet_bound; lia).
    pose proof (trigger_writes_fit p) as W.
    assert (F : graph_halts_on (booted_fold p B) x).
    { apply booted_fold_halts_iff_source; [exact P|exact W|].
      now apply specialize_closed_graph_halts. }
    destruct (isolated_halt_releases_runtime p B x P W F) as (t & T & Q & A & R & V & _).
    exists t. repeat split; assumption.
Qed.
