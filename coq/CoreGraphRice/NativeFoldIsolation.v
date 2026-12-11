(* A finite graph-rule compiler for a protected left-hand workspace.
   A physical cell stores both logical half-tape symbols. Its low bit marks
   the unique origin pair. Crossing the logical origin changes tracks via
   an outward-and-back bounce, never by stepping into the protected suffix. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphFacts GraphRewrite Simulation
  GraphDecider GraphCompleteness NativeHaltHandoff NativeBootHalt
  NativeOutputReachability NativeResultLink NativeUnaryCompare NativeClosedSpecialization.
Import ListNotations.
Unset Implicit Arguments.
Local Open Scope nat_scope.

Definition fold_bit (b : bool) := if b then 1 else 0.
Definition fold_pack B mark a b := 2 * (a + B * b) + fold_bit mark.
Definition fold_mark (c : nat) := Nat.odd c.
Definition fold_low B c := (c / 2) mod B.
Definition fold_high B c := (c / 2) / B.
Definition fold_read B (side : bool) c := if side then fold_high B c else fold_low B c.
Definition fold_write B (side : bool) c w :=
  if side then fold_pack B (fold_mark c) (fold_low B c) w
  else fold_pack B (fold_mark c) w (fold_high B c).

Definition fold_ctrl (phase side : bool) q := 4*q + (if phase then 2 else 0) + fold_bit side.
Definition fold_key := (bool * bool * nat * nat)%type.
Definition fold_key_ctrl (k : fold_key) :=
  let '(phase, side, q, _) := k in fold_ctrl phase side q.
Definition fold_key_cell (k : fold_key) := snd k.

Definition fold_away side d :=
  match d with GoLeft => side | GoRight => negb side end.

Definition fold_dispatch p B (k : fold_key) : option graph_rule :=
  let '(phase, side, q, c) := k in
  let state := fold_ctrl phase side q in
  if phase then Some (GraphRule state c (fold_ctrl false side q) c GoRight)
  else match find_rule (graph_rules p) q (fold_read B side c) with
    | None => None
    | Some r =>
      let w := fold_write B side c (rule_write_symbol r) in
      let q' := rule_next_state r in
      if fold_away side (rule_direction r)
      then Some (GraphRule state c (fold_ctrl false side q') w GoLeft)
      else if fold_mark c
           then Some (GraphRule state c (fold_ctrl true (negb side) q') w GoLeft)
           else Some (GraphRule state c (fold_ctrl false side q') w GoRight)
    end.

Definition fold_span B := 2 * B * B.
Definition fold_keys p B : list fold_key :=
  flat_map (fun phase => flat_map (fun side =>
    flat_map (fun q => map (fun c => (phase,side,q,c)) (seq 0 (fold_span B)))
      (graph_control_states p)) [false;true]) [false;true].
Definition emit_optional {A} (r : option A) :=
  match r with Some r => [r] | None => [] end.
Definition folded_trigger p B :=
  GraphProgram (fold_ctrl false false (graph_start p))
    (flat_map (fun k => emit_optional (fold_dispatch p B k)) (fold_keys p B)).

Lemma fold_ctrl_inj : forall f s q f' s' q',
    fold_ctrl f s q = fold_ctrl f' s' q' -> f=f' /\ s=s' /\ q=q'.
Proof. intros [] [] q [] [] q'; cbv [fold_ctrl fold_bit]; intros; repeat split; congruence || lia. Qed.

Lemma fold_dispatch_key : forall p B k r,
  fold_dispatch p B k = Some r ->
  rule_state r = fold_key_ctrl k /\ rule_symbol r = fold_key_cell k.
Proof.
  intros p B [[[[] s] q] c] r E; cbn [fold_dispatch] in E.
  - now inversion E.
  - destruct (find_rule (graph_rules p) q (fold_read B s c)) as [t|]; [|discriminate].
    destruct (fold_away s (rule_direction t)), (fold_mark c); now inversion E.
Qed.

Lemma fold_key_in : forall p B f s q c,
  In q (graph_control_states p) -> c < fold_span B -> In (f,s,q,c) (fold_keys p B).
Proof.
  intros p B f s q c Q C. unfold fold_keys.
  apply in_flat_map. exists f. split; [destruct f; simpl; auto|].
  apply in_flat_map. exists s. split; [destruct s; simpl; auto|].
  apply in_flat_map. exists q. split; [exact Q|].
  apply in_map. apply in_seq. lia.
Qed.

Theorem fold_lookup_dispatch : forall p B f s q c,
  In q (graph_control_states p) -> c < fold_span B ->
  find_rule (graph_rules (folded_trigger p B)) (fold_ctrl f s q) c =
    fold_dispatch p B (f,s,q,c).
Proof.
  intros p B f s q c Q C. cbn [folded_trigger graph_rules].
  destruct (find_rule _ (fold_ctrl f s q) c) as [r|] eqn:E.
  - apply lookup_rule_found in E as [I M].
    apply in_flat_map in I as ([[[f' s'] q'] c'] & _ & I).
    destruct (fold_dispatch p B (f',s',q',c')) as [r'|] eqn:R;
      cbn [emit_optional In] in I; [|contradiction].
    destruct I as [<-|[]]. pose proof (fold_dispatch_key _ _ _ _ R) as [K V].
    cbn [fold_key_ctrl fold_key_cell snd] in K,V.
    unfold rule_matches in M. rewrite K,V in M.
    apply andb_true_iff in M as [M1 M2]; apply Nat.eqb_eq in M1,M2.
    apply fold_ctrl_inj in M1 as [-> [-> ->]]. subst c'. now symmetry.
  - destruct (fold_dispatch p B (f,s,q,c)) as [r|] eqn:R; [|reflexivity].
    exfalso. eapply lookup_rule_missing; [| |exact E].
    + apply in_flat_map. exists (f,s,q,c). split; [now apply fold_key_in|].
      rewrite R. now left.
    + apply fold_dispatch_key in R as [K V].
      unfold rule_matches. rewrite K,V. cbn [fold_key_ctrl fold_key_cell snd].
      now rewrite !Nat.eqb_refl.
Qed.

Lemma fold_pack_mark : forall B m a b, fold_mark (fold_pack B m a b) = m.
Proof.
  intros B [] a b; unfold fold_mark, fold_pack, fold_bit;
    rewrite Nat.odd_add, Nat.odd_mul; reflexivity.
Qed.

Lemma fold_pack_bound : forall B m a b,
  a < B -> b < B -> fold_pack B m a b < fold_span B.
Proof. intros B [] a b; cbv [fold_pack fold_span fold_bit]; nia. Qed.

Lemma fold_low_bound : forall B c, 0 < B -> fold_low B c < B.
Proof. intros; unfold fold_low; apply Nat.mod_upper_bound; lia. Qed.
Lemma fold_high_bound : forall B c, 0 < B -> c < fold_span B -> fold_high B c < B.
Proof.
  intros B c P C. unfold fold_span in C. unfold fold_high.
  apply Nat.Div0.div_lt_upper_bound.
  apply Nat.Div0.div_lt_upper_bound; nia.
Qed.

Lemma fold_write_safe : forall B s c w, 0 < B -> c < fold_span B -> w < B ->
  fold_mark (fold_write B s c w) = fold_mark c /\ fold_write B s c w < fold_span B.
Proof.
  intros B [] c w P C W; cbn [fold_write]; split;
    try apply fold_pack_mark; apply fold_pack_bound;
    auto using fold_low_bound, fold_high_bound.
Qed.

Definition fold_plain B c := fold_mark c = false /\ c < fold_span B.
Definition fold_origin B c := fold_mark c = true /\ c < fold_span B.
Definition fold_protects B runtime s :=
  Forall (fold_plain B) (snap_left s) /\
  ((fold_origin B (snap_head s) /\ snap_right s = runtime) \/
   (fold_plain B (snap_head s) /\
    exists between origin, Forall (fold_plain B) between /\ fold_origin B origin /\
      snap_right s = between ++ origin :: runtime)).

Lemma fold_protects_bound : forall B runtime s,
  fold_protects B runtime s -> snap_head s < fold_span B.
Proof. intros B x s [_ [[[_ C] _]|[[_ C] _]]]; exact C. Qed.

Lemma fold_plain_blank : forall B, 0 < B -> fold_plain B 0.
Proof. intros B P; split; [reflexivity|unfold fold_span; nia]. Qed.

Lemma fold_protects_left : forall B runtime s r,
  0 < B -> fold_protects B runtime s -> rule_direction r = GoLeft ->
  fold_mark (rule_write_symbol r) = fold_mark (snap_head s) ->
  rule_write_symbol r < fold_span B ->
  fold_protects B runtime (rule_result s r) /\
  fold_plain B (snap_head (rule_result s r)).
Proof.
  intros B x [q l a rr z] r Bpos [L H] D Mark Bound.
  unfold rule_result. rewrite D. cbn [snap_left snap_head snap_right] in *.
  assert (Pop : Forall (fold_plain B) (tl l) /\ fold_plain B (hd 0 l)).
  { destruct l; cbn [tl hd]; [split; [constructor|now apply fold_plain_blank]|].
    now inversion L. }
  destruct Pop as [Tail Read].
  split; [split; [exact Tail|right; split; [exact Read|]]|exact Read].
  destruct H as [[[O _] ->]|[[P _] (between & origin & Bet & Orig & ->)]].
  - exists [], (rule_write_symbol r). repeat split; auto using Forall_nil. congruence.
  - exists (rule_write_symbol r :: between), origin. split; [constructor|].
    + now split; [congruence|].
    + exact Bet.
    + now split.
Qed.

Lemma fold_protects_right : forall B runtime s r,
  fold_protects B runtime s -> rule_direction r = GoRight ->
  fold_mark (snap_head s) = false -> fold_plain B (rule_write_symbol r) ->
  fold_protects B runtime (rule_result s r).
Proof.
  intros B x [q l a rr z] r [L H] D A W.
  unfold rule_result. rewrite D. cbn [snap_left snap_head snap_right] in *.
  split; [now constructor|].
  destruct H as [[[O _] _]|[_ ([|b between] & origin & Bet & Orig & ->)]].
  - congruence.
  - left. now split.
  - right. inversion Bet as [|? ? Read Rest]; subst. split; [exact Read|].
    exists between, origin. now split.
Qed.

Definition fold_live p B runtime s :=
  fold_protects B runtime s /\
  exists f side q, snap_state s = fold_ctrl f side q /\
    In q (graph_control_states p) /\ (f = true -> fold_mark (snap_head s) = false).

Definition fold_writes_fit p B :=
  forall r, In r (graph_rules p) -> rule_write_symbol r < B.

Lemma fold_graph_step_live : forall p B runtime s g,
  0 < B -> fold_writes_fit p B -> fold_live p B runtime s -> valid_tm_config s ->
  graph_step (folded_trigger p B) (encode_config s) = Some g ->
  exists t, g = encode_config t /\ fold_live p B runtime t /\ valid_tm_config t.
Proof.
  intros p B runtime s g Pos Fit [Safe (f & side & q & Q & Reach & Phase)] Valid E.
  rewrite graph_step_encode_rule_cases, Q, fold_lookup_dispatch in E
    by (auto using fold_protects_bound with core; eauto using fold_protects_bound).
  destruct f; cbn [fold_dispatch] in E.
  - let r := constr:(GraphRule (fold_ctrl true side q) (snap_head s)
                      (fold_ctrl false side q) (snap_head s) GoRight) in
    exists (rule_result s r).
    split; [now injection E as <-|]. split; [split|now apply rule_result_valid].
    + eapply fold_protects_right; [exact Safe|reflexivity|now apply Phase|].
      split; [now apply Phase|eauto using fold_protects_bound].
    + exists false,side,q. repeat split; try reflexivity; [exact Reach|discriminate].
  - destruct (find_rule (graph_rules p) q (fold_read B side (snap_head s))) as [r|] eqn:R;
      [|discriminate].
    pose proof (lookup_rule_found _ _ _ _ R) as [I _].
    assert (N : In (rule_next_state r) (graph_control_states p)).
    { right. now apply in_map. }
    pose proof (fold_write_safe B side (snap_head s) (rule_write_symbol r)
      Pos (fold_protects_bound B runtime s Safe) (Fit _ I)) as [M W].
    destruct (fold_away side (rule_direction r)), (fold_mark (snap_head s)) eqn:O.
    all: injection E as <-; eexists; split; [reflexivity|];
      split; [split|apply rule_result_valid; exact Valid].
    all: try match goal with
      | |- fold_protects _ _ (rule_result _ ?rnew) =>
        exact (proj1 (fold_protects_left B runtime s rnew Pos Safe eq_refl (eq_trans M (eq_sym O)) W))
      end.
    + exists false, side, (rule_next_state r). repeat split; try reflexivity; [exact N|discriminate].
    + exists false, side, (rule_next_state r). repeat split; try reflexivity; [exact N|discriminate].
    + exists true, (negb side), (rule_next_state r). repeat split; try reflexivity; [exact N|].
      intros _. match goal with
        | |- fold_mark (snap_head (rule_result _ ?rnew)) = false =>
          exact (proj1 (proj2 (fold_protects_left B runtime s rnew Pos Safe eq_refl (eq_trans M (eq_sym O)) W)))
        end.
    + eapply fold_protects_right; [exact Safe|reflexivity|exact O|]. now split.
    + exists false, side, (rule_next_state r). repeat split; try reflexivity; [exact N|discriminate].
Qed.

Theorem folded_trigger_preserves_runtime : forall p B runtime s g,
  0 < B -> fold_writes_fit p B -> fold_live p B runtime s -> valid_tm_config s ->
  graph_steps (folded_trigger p B) (encode_config s) g ->
  exists t, g = encode_config t /\ fold_live p B runtime t /\ valid_tm_config t.
Proof.
  intros p B x s g P W L V T.
  remember (encode_config s) as initial eqn:I. revert s I L V.
  induction T; intros s I L V; subst.
  - now exists s.
  - destruct (fold_graph_step_live p B x s g' P W L V H) as (m & Em & ML & MV).
    exact (IHT m Em ML MV).
Qed.

(* Boot from the ordinary graph entry [0 :: runtime]. This writes the
   origin mark in the original head cell, not in the runtime input. *)
Definition fold_boot_state p := 4 * graph_sink p.
Definition fold_boot_rules p :=
  [GraphRule (fold_boot_state p) 0 (S (fold_boot_state p)) 1 GoLeft;
   GraphRule (S (fold_boot_state p)) 0
     (fold_ctrl false false (graph_start p)) 0 GoRight].
Definition booted_fold p B := GraphProgram (fold_boot_state p)
  (graph_rules (folded_trigger p B) ++ fold_boot_rules p).

Lemma fold_control_below_boot : forall p f side q,
  In q (graph_control_states p) -> fold_ctrl f side q < fold_boot_state p.
Proof.
  intros p [] [] q Q.
  all: assert (H : q < graph_sink p).
    all: try (unfold graph_sink; apply Nat.lt_succ_r, graph_max_contains, in_or_app; now left).
  all: cbv [fold_boot_state fold_ctrl fold_bit]; lia.
Qed.

Lemma folded_rules_below_boot : forall p B r,
  In r (graph_rules (folded_trigger p B)) -> rule_state r < fold_boot_state p.
Proof.
  intros p B r H. cbn [folded_trigger graph_rules] in H.
  apply in_flat_map in H as ([[[f side] q] c] & I & J).
  unfold fold_keys in I.
  apply in_flat_map in I as (f' & _ & I).
  apply in_flat_map in I as (side' & _ & I).
  apply in_flat_map in I as (q' & Q & I).
  apply in_map_iff in I as (c' & E & _). injection E as _ _ <- <-.
  destruct (fold_dispatch p B (f,side,q',c')) as [r'|] eqn:D;
    cbn [emit_optional In] in J; [|contradiction].
  destruct J as [<-|[]]. apply fold_dispatch_key in D as [K _].
  rewrite K. now apply fold_control_below_boot.
Qed.

Lemma fold_boot_bypasses_trigger : forall p B q a,
  fold_boot_state p <= q -> find_rule (graph_rules (folded_trigger p B)) q a = None.
Proof.
  intros p B q a Q.
  destruct (find_rule (graph_rules (folded_trigger p B)) q a) as [r|] eqn:E; [|reflexivity].
  apply lookup_rule_found in E as [I M]. unfold rule_matches in M.
  apply andb_true_iff in M as [M _]. apply Nat.eqb_eq in M.
  pose proof (folded_rules_below_boot p B r I). lia.
Qed.

Lemma fold_boot_cannot_intervene : forall p q a,
  q < fold_boot_state p -> find_rule (fold_boot_rules p) q a = None.
Proof.
  intros p q a Q. unfold fold_boot_rules. cbn [find_rule]. unfold rule_matches. cbn [rule_state rule_symbol].
  assert (A : (fold_boot_state p =? q) = false) by (apply Nat.eqb_neq;lia).
  assert (C : (S (fold_boot_state p) =? q) = false) by (apply Nat.eqb_neq;lia).
  now rewrite A,C.
Qed.

Definition fold_entry_snapshot p runtime :=
  Snapshot (fold_ctrl false false (graph_start p)) [0] 1 runtime 1%Z.
Lemma fold_entry_live : forall p B runtime,
  0 < B -> fold_live p B runtime (fold_entry_snapshot p runtime).
Proof.
  intros p B x P. split.
  - split; [constructor; [now apply fold_plain_blank|constructor]|].
    left. split; [|reflexivity].
    split; [reflexivity|]. unfold fold_span. cbn [fold_entry_snapshot snap_head]. nia.
  - exists false,false,(graph_start p). repeat split; try reflexivity; [now left|discriminate].
Qed.

Theorem fold_boot_preserves_entry_input : forall p B runtime,
  graph_steps (booted_fold p B) (graph_initial (booted_fold p B) runtime)
    (encode_config (fold_entry_snapshot p runtime)).
Proof.
  intros p B x.
  change (graph_steps (booted_fold p B)
    (encode_config (native_initial (booted_fold p B) x)) (encode_config (fold_entry_snapshot p x))).
  eapply GraphStepsStep with
    (g' := encode_config (Snapshot (S (fold_boot_state p)) [] 0 (1::x) (-1)%Z)).
  - rewrite graph_step_encode_rule_cases by apply native_initial_valid.
    cbn [booted_fold native_initial snap_state snap_head graph_rules graph_start].
    rewrite lookup_rule_concat, fold_boot_bypasses_trigger by lia.
    cbn [fold_boot_rules find_rule]. unfold rule_matches. cbn [rule_state rule_symbol].
    now rewrite Nat.eqb_refl.
  - eapply GraphStepsStep; [|constructor].
    rewrite graph_step_encode_rule_cases by reflexivity.
    cbn [booted_fold snap_state snap_head graph_rules].
    rewrite lookup_rule_concat, fold_boot_bypasses_trigger by lia.
    cbn [fold_boot_rules find_rule]. unfold rule_matches. cbn [rule_state rule_symbol].
    assert (N : (fold_boot_state p =? S (fold_boot_state p)) = false) by (apply Nat.eqb_neq;lia).
    now rewrite N,!Nat.eqb_refl.
Qed.

Lemma booted_fold_step_after_entry : forall p B runtime s,
  fold_live p B runtime s -> valid_tm_config s ->
  graph_step (booted_fold p B) (encode_config s) =
  graph_step (folded_trigger p B) (encode_config s).
Proof.
  intros p B x s [_ (f & side & q & Q & R & _)] V.
  rewrite !graph_step_encode_rule_cases by exact V.
  cbn [booted_fold graph_rules]. rewrite lookup_rule_concat, Q.
  destruct (find_rule (graph_rules (folded_trigger p B)) (fold_ctrl f side q) (snap_head s));
    [reflexivity|].
  now rewrite fold_boot_cannot_intervene by now apply fold_control_below_boot.
Qed.

Theorem booted_fold_preserves_runtime : forall p B runtime g,
  0 < B -> fold_writes_fit p B ->
  graph_steps (booted_fold p B) (encode_config (fold_entry_snapshot p runtime)) g ->
  exists t, g = encode_config t /\ fold_live p B runtime t /\ valid_tm_config t.
Proof.
  intros p B x g P W T.
  pose proof (fold_entry_live p B x P) as L.
  assert (V : valid_tm_config (fold_entry_snapshot p x)) by reflexivity.
  remember (fold_entry_snapshot p x) as s in T,L,V. clear Heqs.
  remember (encode_config s) as initial eqn:E.
  revert s E L V. induction T; intros s E L V; subst.
  - now exists s.
  - rewrite (booted_fold_step_after_entry p B x s L V) in H.
    destruct (fold_graph_step_live p B x s g' P W L V H) as (m & Em & ML & MV).
    exact (IHT m Em ML MV).
Qed.

(* Explicit handoff traversal. The first move across the origin enters the
   original runtime word (or its blank if empty); no runtime cell is written.
   The continuation still has to establish its own logical tape on entry. *)
Definition fold_release_row scan finish a :=
  GraphRule scan a (if fold_mark a then finish else scan) a GoRight.
Definition fold_release B scan finish :=
  GraphProgram scan (map (fold_release_row scan finish) (seq 0 (fold_span B))).

Lemma fold_release_lookup : forall B scan finish a,
  a < fold_span B -> find_rule (graph_rules (fold_release B scan finish)) scan a =
    Some (fold_release_row scan finish a).
Proof.
  intros B scan finish a C. cbn [fold_release graph_rules].
  destruct (find_rule _ scan a) as [r|] eqn:E.
  - apply lookup_rule_found in E as [I M].
    apply in_map_iff in I as [b [<- _]].
    unfold rule_matches, fold_release_row in M. cbn [rule_state rule_symbol] in M.
    rewrite Nat.eqb_refl in M. apply Nat.eqb_eq in M. now subst b.
  - exfalso. eapply (lookup_rule_missing _ scan a (fold_release_row scan finish a)); [| |exact E].
    + apply in_map, in_seq. lia.
    + unfold fold_release_row, rule_matches. cbn [rule_state rule_symbol]. now rewrite !Nat.eqb_refl.
Qed.

Lemma fold_release_right_trace : forall B scan finish runtime between origin s,
  valid_tm_config s -> snap_state s = scan -> snap_right s = between ++ origin :: runtime ->
  Forall (fold_plain B) (snap_left s) -> fold_plain B (snap_head s) -> Forall (fold_plain B) between -> fold_origin B origin ->
  exists u, graph_steps (fold_release B scan finish) (encode_config s) (encode_config u) /\
    snap_state u = scan /\ snap_head u = origin /\ snap_right u = runtime /\ valid_tm_config u /\ Forall (fold_plain B) (snap_left u).
Proof.
  intros B scan finish runtime between. induction between as [|b bs IH];
    intros origin s V Q Tail Left [Mark Bound] P O;
    set (next := rule_result s (fold_release_row scan finish (snap_head s)));
    assert (Step : graph_step (fold_release B scan finish) (encode_config s) =
        Some (encode_config next)) by
      (rewrite graph_step_encode_rule_cases, Q, fold_release_lookup by assumption; reflexivity);
    assert (NQ : snap_state next = scan) by
      (unfold next,rule_result,fold_release_row; cbn [rule_direction snap_state rule_next_state];
       now rewrite Mark);
    assert (NV : valid_tm_config next) by (apply rule_result_valid; exact V);
    assert (Tape : (snap_head next, snap_right next) =
      (hd 0 (snap_right s), tl (snap_right s))) by
      (unfold next,rule_result,fold_release_row;
       cbn [rule_direction snap_head snap_right]; now destruct (snap_right s)).
  all: assert (NLeft : Forall (fold_plain B) (snap_left next)) by
    (unfold next,rule_result,fold_release_row;
    cbn [rule_direction snap_left rule_write_symbol]; constructor; [now split|exact Left]).
  - rewrite Tail in Tape. cbn [app hd tl] in Tape. injection Tape as A R.
    exists next. repeat split; auto. eapply GraphStepsStep; [exact Step|constructor].
  - rewrite Tail in Tape. cbn [app hd tl] in Tape. injection Tape as A R.
    inversion P as [|? ? PB PS]; subst.
    destruct (IH origin next NV NQ R NLeft PB PS O) as (u & T & U).
    exists u. split; [eapply GraphStepsStep; eassumption|exact U].
Qed.

Definition released_left_shape B t :=
  exists origin scratch, snap_left t = origin::scratch /\
    fold_origin B origin /\ Forall (fold_plain B) scratch.

Theorem fold_release_returns_runtime : forall B scan finish runtime s,
  fold_protects B runtime s -> valid_tm_config s -> snap_state s = scan ->
  exists t, graph_steps (fold_release B scan finish) (encode_config s) (encode_config t) /\
    snap_state t = finish /\ snap_head t = hd 0 runtime /\ snap_right t = tl runtime /\
    valid_tm_config t /\ released_left_shape B t.
Proof.
  intros B scan finish runtime s [L H] V Q.
  assert (End : forall u, valid_tm_config u -> snap_state u = scan ->
    fold_origin B (snap_head u) -> snap_right u = runtime ->
    Forall (fold_plain B) (snap_left u) ->
    exists t, graph_steps (fold_release B scan finish) (encode_config u) (encode_config t) /\
      snap_state t = finish /\ snap_head t = hd 0 runtime /\ snap_right t = tl runtime /\
      valid_tm_config t /\ released_left_shape B t).
  { intros u U S [Mark Bound] R Left.
    exists (rule_result u (fold_release_row scan finish (snap_head u))).
    split.
    - eapply GraphStepsStep; [|constructor].
      rewrite graph_step_encode_rule_cases, S, fold_release_lookup by assumption. reflexivity.
    - split; [|split; [|split; [|split]]];
        try (unfold rule_result,fold_release_row;
          cbn [rule_direction snap_state snap_head snap_right rule_next_state];
          try rewrite Mark; try rewrite R; destruct runtime; reflexivity).
      + now apply rule_result_valid.
      + exists (snap_head u),(snap_left u). split; [reflexivity|].
        split; [now split|exact Left]. }
  destruct H as [[Origin R]|[Plain (between & origin & Bet & O & R)]].
  - now apply End.
  - destruct (fold_release_right_trace B scan finish runtime between origin s V Q R L Plain Bet O)
      as (u & T & A & Head & Rest & Val & Left).
    destruct (End u Val A ltac:(now rewrite Head) Rest Left) as (t & C & D).
    exists t. split; [induction T; [exact C|econstructor; eauto]|exact D].
Qed.

Theorem fold_pack_roundtrip : forall B mark a b,
  a < B ->
  fold_low B (fold_pack B mark a b) = a /\
  fold_high B (fold_pack B mark a b) = b /\
  fold_mark (fold_pack B mark a b) = mark.
Proof.
  intros B mark a b A.
  assert (D : fold_pack B mark a b / 2 = a + B*b).
  { symmetry. eapply Nat.div_unique with (r:=fold_bit mark).
    - destruct mark; cbn [fold_bit]; lia.
    - reflexivity. }
  unfold fold_low,fold_high. rewrite D. repeat split.
  - symmetry. eapply Nat.mod_unique with (q:=b); [exact A|lia].
  - symmetry. eapply Nat.div_unique with (r:=a); [exact A|lia].
  - apply fold_pack_mark.
Qed.

Definition isolated_release p B :=
  let m := booted_fold p B in
  let checkpoint := graph_sink m in
  attach_handoff m (seq 0 (fold_span B)) GoLeft
    (graph_rules (fold_release B checkpoint (S checkpoint))).

Lemma native_run_terminal_control : forall p k s t,
  In (snap_state s) (graph_control_states p) -> native_run p s k = Some t ->
  In (snap_state t) (graph_control_states p).
Proof.
  intros p k. induction k as [|k IH]; intros s t D R; rewrite native_run_lookup in R;
    destruct (find_rule (graph_rules p) (snap_state s) (snap_head s)) as [r|] eqn:E;
      try discriminate; try (now injection R as <-).
  eapply IH; [|exact R].
  apply lookup_rule_found in E as [I _]. right.
  unfold rule_result. destruct (rule_direction r); cbn [snap_state]; now apply in_map.
Qed.

Lemma release_trace_in_isolated_trigger : forall p B s g,
  valid_tm_config s ->
  graph_steps (fold_release B (graph_sink (booted_fold p B)) (S (graph_sink (booted_fold p B))))
    (encode_config s) g ->
  graph_steps (isolated_release p B) (encode_config s) g.
Proof.
  intros p B s g V T.
  set (m := booted_fold p B) in *.
  set (scan := graph_sink m) in *.
  set (release := fold_release B scan (S scan)) in *.
  remember (encode_config s) as initial eqn:E.
  revert s E V. induction T; intros s E V; subst.
  - constructor.
  - rewrite graph_step_encode_rule_cases in H by exact V.
    destruct (find_rule (graph_rules release) (snap_state s) (snap_head s)) as [r|] eqn:R;
      [|discriminate].
    assert (Q : snap_state s = scan).
    { apply lookup_rule_found in R as [I K].
      apply in_map_iff in I as [a [<- _]].
      unfold rule_matches,fold_release_row in K. cbn [rule_state rule_symbol] in K.
      apply andb_true_iff in K as [K _]. apply Nat.eqb_eq in K. now symmetry. }
    injection H as <-. eapply GraphStepsStep.
    + rewrite graph_step_encode_rule_cases by exact V.
      unfold isolated_release. fold m scan release.
      cbn [attach_handoff graph_rules]. rewrite lookup_rule_concat,Q.
      rewrite halt_handoff_sink. rewrite Q in R. now rewrite R.
    + eapply IHT; [reflexivity|now apply rule_result_valid].
Qed.

Theorem isolated_halt_releases_runtime : forall p B runtime,
  0 < B -> fold_writes_fit p B ->
  graph_halts_on (booted_fold p B) runtime ->
  exists t, graph_steps (isolated_release p B) (graph_initial (isolated_release p B) runtime)
      (encode_config t) /\
    snap_state t = S (graph_sink (booted_fold p B)) /\
    snap_head t = hd 0 runtime /\ snap_right t = tl runtime /\ valid_tm_config t /\ released_left_shape B t.
Proof.
  intros p B x Pos Fit H.
  set (m := booted_fold p B) in *.
  set (s := fold_entry_snapshot p x).
  assert (SV : valid_tm_config s) by reflexivity.
  pose proof (fold_boot_preserves_entry_input p B x) as Boot.
  fold m s in Boot. unfold graph_halts_on in H.
  apply (proj1 (graph_halt_after_prefix _ _ _ Boot)) in H.
  destruct H as (g & Trace & End).
  destruct (native_run_complete _ _ _ Trace End s eq_refl SV) as (k & t & Run & E).
  subst g. destruct (booted_fold_preserves_runtime p B x _ Pos Fit Trace)
    as (t' & E & Live & Valid).
  assert (TV : valid_tm_config t) by (exact (@comparator_run_valid m k s t SV Run)).
  assert (Same : t = t') by (now apply encode_config_injective).
  subst t'.
  rewrite graph_step_encode_rule_cases in End by exact TV.
  destruct (find_rule (graph_rules m) (snap_state t) (snap_head t)) as [r|] eqn:Miss;
    [discriminate|].
  assert (Control : In (snap_state t) (graph_control_states m)).
  { eapply native_run_terminal_control; [|exact Run].
    right. cbn [s fold_entry_snapshot snap_state m booted_fold graph_rules].
    apply in_map_iff. exists (GraphRule (S (fold_boot_state p)) 0
       (fold_ctrl false false (graph_start p)) 0 GoRight). split; [reflexivity|].
    apply in_or_app. right. cbn [fold_boot_rules]. right. now left. }
  assert (Cell : In (snap_head t) (graph_symbols m (seq 0 (fold_span B)))).
  { right. apply in_or_app. left. apply in_seq.
    pose proof (fold_protects_bound B x t (proj1 Live)). lia. }
  set (scan := graph_sink m).
  set (from_halt := handoff_snapshot m GoLeft t).
  assert (Enter : graph_step (isolated_release p B) (encode_config t) =
    Some (encode_config from_halt)).
  { rewrite graph_step_encode_rule_cases by exact TV.
    unfold isolated_release. fold m scan.
    cbn [attach_handoff graph_rules].
    rewrite lookup_rule_concat, halt_handoff_lookup, Miss by assumption. reflexivity. }
  assert (Safe : fold_protects B x from_halt).
  { unfold from_halt,handoff_snapshot.
    apply (proj1 (fold_protects_left B x t
       (halt_handoff_rule m GoLeft (snap_state t) (snap_head t))
       Pos (proj1 Live) eq_refl eq_refl (fold_protects_bound B x t (proj1 Live)))). }
  assert (FV : valid_tm_config from_halt) by (apply rule_result_valid; exact TV).
  destruct (fold_release_returns_runtime B scan (S scan) x from_halt Safe FV
      (handoff_snapshot_control m GoLeft t)) as (u & U & Exit).
  exists u. split; [|exact Exit].
  assert (Pre : graph_steps (isolated_release p B)
    (graph_initial (isolated_release p B) x) (encode_config t)).
  { unfold graph_initial. change (graph_steps (isolated_release p B)
       (graph_initial m x) (encode_config t)).
    unfold isolated_release. fold m scan.
    unfold attach_handoff. cbn [halt_handoff graph_rules].
    rewrite <- app_assoc.
    change (graph_steps (append_graph_rules m
      (halt_handoff_rules m (seq 0 (fold_span B)) GoLeft ++
       graph_rules (fold_release B scan (S scan)))) (graph_initial m x) (encode_config t)).
    apply append_graph_steps.
    eapply graph_steps_join_output; eassumption. }
  eapply graph_steps_join_output; [exact Pre|].
  eapply GraphStepsStep; [exact Enter|].
  eapply release_trace_in_isolated_trigger; eassumption.
Qed.

Lemma isolated_exit_stops : forall p B s,
  valid_tm_config s -> snap_state s = S (graph_sink (booted_fold p B)) ->
  graph_step (isolated_release p B) (encode_config s) = None.
Proof.
  intros p B s V State. rewrite graph_step_encode_rule_cases, State by exact V.
  unfold isolated_release. cbn [attach_handoff halt_handoff graph_rules]. rewrite !lookup_rule_concat.
  rewrite (below_rules_none _ (S (graph_sink (booted_fold p B)))).
  2: { intros r I.
       assert (Below : In (rule_state r) (graph_control_states (booted_fold p B) ++
           map rule_state (graph_rules (booted_fold p B)))) by
         (apply in_or_app; right; now apply in_map).
       pose proof (graph_max_contains _ _ Below). unfold graph_sink. lia. }
  rewrite (below_rules_none _ (S (graph_sink (booted_fold p B)))).
  2: { intros r I. unfold halt_handoff_rules in I.
       apply in_flat_map in I as (q & Q & I).
       apply in_map_iff in I as (a & <- & _). cbn [halt_handoff_rule rule_state].
       assert (Below : In q (graph_control_states (booted_fold p B) ++
         map rule_state (graph_rules (booted_fold p B)))) by (apply in_or_app; left;now apply nodup_In in Q).
       pose proof (graph_max_contains _ _ Below). unfold graph_sink. lia. }
  rewrite (below_rules_none _ (S (graph_sink (booted_fold p B)))).
  - reflexivity.
  - intros r I. cbn [fold_release graph_rules] in I.
    apply in_map_iff in I as (a & <- & _). cbn [fold_release_row rule_state]. lia.
Qed.

Theorem isolated_trigger_halts_iff_folded_trigger : forall p B runtime,
  0 < B -> fold_writes_fit p B ->
  graph_halts_on (isolated_release p B) runtime <->
  graph_halts_on (booted_fold p B) runtime.
Proof.
  intros p B x P W. split.
  - unfold graph_halts_on.
    change (graph_halts (isolated_release p B) (graph_initial (booted_fold p B) x) ->
            graph_halts (booted_fold p B) (graph_initial (booted_fold p B) x)).
    unfold isolated_release,attach_handoff. cbn [halt_handoff graph_rules].
    rewrite <- app_assoc. apply append_halt_reflects.
  - intros H.
    destruct (isolated_halt_releases_runtime p B x P W H) as (s & Path & Q & _ & _ & V & _).
    unfold graph_halts_on. exists (encode_config s). split; [exact Path|].
    now apply isolated_exit_stops.
Qed.
