(* The target's allocated tape is represented exactly, not modulo blank
   padding. Encoded logical cells occupy the interval between two guards.
   A move past a guard claims one logical blank; physical scratch beyond
   the guard is overwritten rather than read as a logical value. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation GraphDecider
  GraphCompleteness NativeFoldSimulation NativeClosedSpecialization StrictBinaryOutput.
Import ListNotations.
Unset Implicit Arguments.
Local Open Scope nat_scope.

Definition window_cell a := 3 + a.
Definition window_live q := 3*q.
Definition window_left q := 3*q+1.
Definition window_right q := 3*q+2.
Definition window_translate r :=
  GraphRule (window_live (rule_state r)) (window_cell (rule_symbol r))
    (window_live (rule_next_state r)) (window_cell (rule_write_symbol r)) (rule_direction r).
Definition window_check_left q := GraphRule (window_live q) 1 (window_left q) (window_cell 0) GoLeft.
Definition window_check_right q := GraphRule (window_live q) 2 (window_right q) (window_cell 0) GoRight.
Definition window_seed_left q a := GraphRule (window_left q) a (window_live q) 1 GoRight.
Definition window_seed_right q a := GraphRule (window_right q) a (window_live q) 2 GoLeft.

Definition window_guard_rules p cap :=
  flat_map (fun q =>
    window_check_left q :: window_check_right q ::
    flat_map (fun a => [window_seed_left q a; window_seed_right q a]) (seq 0 cap))
    (graph_control_states p).
Definition witness_window p cap :=
  GraphProgram (window_live (graph_start p))
    (map window_translate (graph_rules p) ++ window_guard_rules p cap).

Lemma window_translate_lookup : forall rules q a,
  find_rule (map window_translate rules) (window_live q) (window_cell a) =
    option_map window_translate (find_rule rules q a).
Proof.
  induction rules as [|r rules IH]; intros q a; [reflexivity|].
  cbn [map find_rule].
  assert (M : rule_matches (window_translate r) (window_live q) (window_cell a) = rule_matches r q a).
  { unfold rule_matches,window_translate,window_live,window_cell. cbn [rule_state rule_symbol].
    assert (E : (3 * rule_state r =? 3 * q) = (rule_state r =? q)).
    { destruct (rule_state r =? q) eqn:K.
      - apply Nat.eqb_eq in K. now rewrite K,Nat.eqb_refl.
      - apply Nat.eqb_neq in K. apply Nat.eqb_neq. lia. }
    assert (F : (3 + rule_symbol r =? 3 + a) = (rule_symbol r =? a)).
    { destruct (rule_symbol r =? a) eqn:K.
      - apply Nat.eqb_eq in K. now rewrite K,Nat.eqb_refl.
      - apply Nat.eqb_neq in K. apply Nat.eqb_neq. lia. }
    now rewrite E,F. }
  rewrite M. destruct (rule_matches r q a); [reflexivity|apply IH].
Qed.

Lemma guard_rule_cases : forall p cap r,
  In r (window_guard_rules p cap) ->
  (exists q, r = window_check_left q) \/ (exists q, r = window_check_right q) \/
  (exists q a, r = window_seed_left q a) \/ (exists q a, r = window_seed_right q a).
Proof.
  intros p cap r I. apply in_flat_map in I as (q & _ & I).
  cbn [In] in I. destruct I as [<-|[<-|I]]; eauto 8.
  apply in_flat_map in I as (a & _ & [<-|[<-|[]]]); eauto 8.
Qed.

Lemma window_compare_key : forall q a r,
  rule_matches r q a = true <-> rule_state r = q /\ rule_symbol r = a.
Proof. intros. unfold rule_matches. rewrite andb_true_iff, !Nat.eqb_eq. reflexivity. Qed.

Lemma guard_never_matches_data : forall p cap q a,
  find_rule (window_guard_rules p cap) (window_live q) (window_cell a) = None.
Proof.
  intros p cap q a. destruct (find_rule _ _ _) as [r|] eqn:E; [|reflexivity].
  apply lookup_rule_found in E as [I M]. apply window_compare_key in M as [Q A].
  destruct (guard_rule_cases p cap r I) as [(k & ->)|[(k & ->)|[(k & b & ->)|(k & b & ->)]]];
    cbn [window_check_left window_check_right window_seed_left window_seed_right rule_state rule_symbol] in *;
    unfold window_live,window_left,window_right,window_cell in *; lia.
Qed.

Theorem window_data_lookup : forall p cap q a,
  find_rule (graph_rules (witness_window p cap)) (window_live q) (window_cell a) =
    option_map window_translate (find_rule (graph_rules p) q a).
Proof.
  intros. cbn [witness_window graph_rules]. rewrite lookup_rule_concat,window_translate_lookup.
  destruct (find_rule (graph_rules p) q a); [reflexivity|apply guard_never_matches_data].
Qed.

Lemma translated_guard_absent : forall rules q a,
  (a < 3 \/ (exists k, q = window_left k) \/ (exists k, q = window_right k)) ->
  find_rule (map window_translate rules) q a = None.
Proof.
  intros rules q a H. destruct (find_rule _ _ _) as [r|] eqn:E; [|reflexivity].
  apply lookup_rule_found in E as [I M]. apply in_map_iff in I as (r' & <- & _).
  apply window_compare_key in M as [Q A].
  cbn [window_translate rule_state rule_symbol] in *.
  destruct H as [A'|[(k & ->)|(k & ->)]];
    unfold window_live,window_left,window_right,window_cell in *; lia.
Qed.

Ltac wkey :=
  cbn [window_check_left window_check_right window_seed_left window_seed_right rule_state rule_symbol] in *;
  unfold window_live,window_left,window_right in *; try (f_equal; lia); try lia.

Lemma window_guard_lookup_key : forall p cap q a r,
  In r (window_guard_rules p cap) ->
  rule_state r = q -> rule_symbol r = a ->
  (forall t, In t (window_guard_rules p cap) -> rule_state t = q -> rule_symbol t = a -> t=r) ->
  find_rule (graph_rules (witness_window p cap)) q a = Some r.
Proof.
  intros p cap q a r I Q A Unique. cbn [witness_window graph_rules].
  rewrite lookup_rule_concat, translated_guard_absent.
  2: { destruct (guard_rule_cases p cap r I) as [(k & ->)|[(k & ->)|[(k & b & ->)|(k & b & ->)]]];
       subst q a; cbn [window_check_left window_check_right window_seed_left window_seed_right rule_state rule_symbol];
       eauto 8; try lia. }
  destruct (find_rule (window_guard_rules p cap) q a) as [t|] eqn:E.
  - apply lookup_rule_found in E as [J K]. apply window_compare_key in K as [K L].
    now rewrite (Unique t J K L).
  - exfalso. eapply (lookup_rule_missing _ q a r); [exact I|apply window_compare_key;now split|exact E].
Qed.

Lemma window_left_check_lookup : forall p cap q,
  In q (graph_control_states p) ->
  find_rule (graph_rules (witness_window p cap)) (window_live q) 1 = Some (window_check_left q).
Proof.
  intros p cap q Q. apply window_guard_lookup_key; try reflexivity.
  - apply in_flat_map. exists q. split; [exact Q|now left].
  - intros r I K A.
    destruct (guard_rule_cases p cap r I) as [(k & ->)|[(k & ->)|[(k & b & ->)|(k & b & ->)]]]; wkey.
Qed.
Lemma window_right_check_lookup : forall p cap q,
  In q (graph_control_states p) ->
  find_rule (graph_rules (witness_window p cap)) (window_live q) 2 = Some (window_check_right q).
Proof.
  intros p cap q Q. apply window_guard_lookup_key; try reflexivity.
  - apply in_flat_map. exists q. split; [exact Q|right;now left].
  - intros r I K A.
    destruct (guard_rule_cases p cap r I) as [(k & ->)|[(k & ->)|[(k & b & ->)|(k & b & ->)]]]; wkey.
Qed.
Lemma window_left_seed_lookup : forall p cap q a,
  In q (graph_control_states p) -> a < cap ->
  find_rule (graph_rules (witness_window p cap)) (window_left q) a = Some (window_seed_left q a).
Proof.
  intros p cap q a Q A. apply window_guard_lookup_key; try reflexivity.
  - apply in_flat_map. exists q. split; [exact Q|].
    right;right. apply in_flat_map. exists a. split; [apply in_seq;lia|now left].
  - intros r I K B.
    destruct (guard_rule_cases p cap r I) as [(k & ->)|[(k & ->)|[(k & b & ->)|(k & b & ->)]]]; wkey.
Qed.
Lemma window_right_seed_lookup : forall p cap q a,
  In q (graph_control_states p) -> a < cap ->
  find_rule (graph_rules (witness_window p cap)) (window_right q) a = Some (window_seed_right q a).
Proof.
  intros p cap q a Q A. apply window_guard_lookup_key; try reflexivity.
  - apply in_flat_map. exists q. split; [exact Q|].
    right;right. apply in_flat_map. exists a. split; [apply in_seq;lia|right;now left].
  - intros r I K B.
    destruct (guard_rule_cases p cap r I) as [(k & ->)|[(k & ->)|[(k & b & ->)|(k & b & ->)]]]; wkey.
Qed.

Definition window_image (left_scratch right_scratch : list nat) (offset : Z) (s : snapshot) :=
  Snapshot (window_live (snap_state s))
    (map window_cell (snap_left s) ++ 1 :: left_scratch) (window_cell (snap_head s))
    (map window_cell (snap_right s) ++ 2 :: right_scratch) (snap_base s + offset)%Z.

Definition window_scratch_fit cap l r :=
  0 < cap /\ Forall (fun a => a < cap) l /\ Forall (fun a => a < cap) r.
Definition window_left_rest s (l : list nat) r :=
  match rule_direction r, snap_left s with GoLeft, [] => tl l | _,_ => l end.
Definition window_right_rest s (right : list nat) r :=
  match rule_direction r, snap_right s with GoRight, [] => tl right | _,_ => right end.

Lemma window_fit_head : forall cap scratch, 0 < cap ->
  Forall (fun a => a < cap) scratch -> hd 0 scratch < cap.
Proof. intros cap [|a xs] P F; [exact P|now inversion F]. Qed.
Lemma window_fit_tail : forall cap scratch,
  Forall (fun a => a < cap) scratch -> Forall (fun a => a < cap) (tl scratch).
Proof. intros cap [|a xs] H; [constructor|now inversion H]. Qed.
Lemma window_scratch_next : forall cap s l right r,
  window_scratch_fit cap l right ->
  window_scratch_fit cap (window_left_rest s l r) (window_right_rest s right r).
Proof.
  intros cap [q l a rr z] scratch right r [P [L R]].
  unfold window_left_rest,window_right_rest. cbn [snap_left snap_right].
  destruct (rule_direction r),l,rr; repeat split; auto using window_fit_tail.
Qed.

Lemma window_claim_left : forall p cap q scratch right z,
  In q (graph_control_states p) -> 0 < cap -> Forall (fun a => a < cap) scratch ->
  physical_prefix (witness_window p cap) 2 (Snapshot (window_live q) scratch 1 right z) =
    Some (Snapshot (window_live q) (1::tl scratch) (window_cell 0) right z).
Proof.
  intros p cap q l r z Q P F.
  cbn [physical_prefix]. unfold physical_tick at 1. cbn [snap_state snap_head].
  rewrite window_left_check_lookup by exact Q. cbn [option_map].
  set (mid := rule_result (Snapshot (window_live q) l 1 r z) (window_check_left q)).
  assert (S : snap_state mid = window_left q) by reflexivity.
  assert (A : snap_head mid = hd 0 l) by now destruct l.
  unfold physical_tick. rewrite S,A, window_left_seed_lookup by (auto using window_fit_head).
  cbn [option_map].
  destruct l as [|a l]; unfold mid,rule_result,window_check_left,window_seed_left;
    cbn [hd tl rule_direction rule_write_symbol rule_next_state snap_state snap_head snap_left snap_right snap_base];
    replace (z-2+2)%Z with z by lia; reflexivity.
Qed.
Lemma window_claim_right : forall p cap q left scratch z,
  In q (graph_control_states p) -> 0 < cap -> Forall (fun a => a < cap) scratch ->
  physical_prefix (witness_window p cap) 2 (Snapshot (window_live q) left 2 scratch z) =
    Some (Snapshot (window_live q) left (window_cell 0) (2::tl scratch) z).
Proof.
  intros p cap q l r z Q P F.
  cbn [physical_prefix]. unfold physical_tick at 1. cbn [snap_state snap_head].
  rewrite window_right_check_lookup by exact Q. cbn [option_map].
  set (mid := rule_result (Snapshot (window_live q) l 2 r z) (window_check_right q)).
  assert (S : snap_state mid = window_right q) by reflexivity.
  assert (A : snap_head mid = hd 0 r) by now destruct r.
  unfold physical_tick. rewrite S,A, window_right_seed_lookup by (auto using window_fit_head).
  cbn [option_map].
  destruct r as [|a r]; unfold mid,rule_result,window_check_right,window_seed_right;
    cbn [hd tl rule_direction rule_write_symbol rule_next_state snap_state snap_head snap_left snap_right snap_base];
    replace (z+2-2)%Z with z by lia; reflexivity.
Qed.

Theorem window_exact_step : forall p cap s l right offset r,
  window_scratch_fit cap l right ->
  find_rule (graph_rules p) (snap_state s) (snap_head s) = Some r ->
  exists n, (n=1 \/ n=3) /\
    physical_prefix (witness_window p cap) n (window_image l right offset s) =
      Some (window_image (window_left_rest s l r) (window_right_rest s right r) offset
        (rule_result s r)).
Proof.
  intros p cap [q ls a rs z] l right offset r [P [L R]] E.
  pose proof (lookup_rule_found _ _ _ _ E) as [I _].
  assert (Next : In (rule_next_state r) (graph_control_states p))
    by (right; now apply in_map).
  unfold window_left_rest,window_right_rest.
  cbn [snap_state snap_head snap_left snap_right] in *.
  assert (Lookup :
    find_rule (graph_rules (witness_window p cap))
      (snap_state (window_image l right offset (Snapshot q ls a rs z)))
      (snap_head (window_image l right offset (Snapshot q ls a rs z))) =
    Some (window_translate r)).
  { change (find_rule (graph_rules (witness_window p cap)) (window_live q) (window_cell a) =
       Some (window_translate r)).
    now rewrite window_data_lookup,E. }
  destruct (rule_direction r) eqn:D.
  - destruct ls as [|b ls].
    + exists 3. split; [auto|].
      lazymatch goal with |- _ = ?rhs =>
      change (match physical_tick (witness_window p cap)
             (window_image l right offset (Snapshot q [] a rs z)) with
              | Some m => physical_prefix (witness_window p cap) 2 m | None => None end = rhs) end.
      unfold physical_tick at 1. rewrite Lookup.
      cbn [option_map]. unfold window_translate at 1. unfold rule_result at 1.
      cbn [rule_direction]. rewrite D.
      unfold window_image at 1. cbn [snap_state snap_head snap_left snap_right snap_base
        rule_next_state rule_write_symbol map app].
      rewrite window_claim_left by assumption.
      unfold window_image,rule_result. rewrite D.
      cbn [snap_state snap_head snap_left snap_right snap_base map app].
      replace (z + offset - 2)%Z with (z - 2 + offset)%Z by lia. reflexivity.
    + exists 1. split; [auto|].
      cbn [physical_prefix]. unfold physical_tick. rewrite Lookup.
      cbn [option_map]. unfold window_translate,window_image,rule_result. cbn [rule_direction].
      rewrite D. cbn [snap_state snap_head snap_left snap_right snap_base map app
        rule_next_state rule_write_symbol].
      replace (z + offset - 2)%Z with (z - 2 + offset)%Z by lia. reflexivity.
  - destruct rs as [|b rs].
    + exists 3. split; [auto|].
      lazymatch goal with |- _ = ?rhs =>
      change (match physical_tick (witness_window p cap)
             (window_image l right offset (Snapshot q ls a [] z)) with
              | Some m => physical_prefix (witness_window p cap) 2 m | None => None end = rhs) end.
      unfold physical_tick at 1. rewrite Lookup.
      cbn [option_map]. unfold window_translate at 1. unfold rule_result at 1.
      cbn [rule_direction]. rewrite D.
      unfold window_image at 1. cbn [snap_state snap_head snap_left snap_right snap_base
        rule_next_state rule_write_symbol map app].
      rewrite window_claim_right by assumption.
      unfold window_image,rule_result. rewrite D.
      cbn [snap_state snap_head snap_left snap_right snap_base map app].
      replace (z + offset + 2)%Z with (z + 2 + offset)%Z by lia. reflexivity.
    + exists 1. split; [auto|].
      cbn [physical_prefix]. unfold physical_tick. rewrite Lookup.
      cbn [option_map]. unfold window_translate,window_image,rule_result. cbn [rule_direction].
      rewrite D. cbn [snap_state snap_head snap_left snap_right snap_base map app
        rule_next_state rule_write_symbol].
      replace (z + offset + 2)%Z with (z + 2 + offset)%Z by lia. reflexivity.
Qed.

Definition suffix_of (l s : list nat) := exists before, l = before ++ s.
Lemma suffix_refl : forall l, suffix_of l l.
Proof. intros. now exists []. Qed.
Lemma suffix_tail : forall l, suffix_of l (tl l).
Proof. intros [|a l]; [apply suffix_refl|now exists [a]]. Qed.
Lemma suffix_trans : forall l m s, suffix_of l m -> suffix_of m s -> suffix_of l s.
Proof. intros l m s [a ->] [b ->]. exists (a++b). now rewrite app_assoc. Qed.
Lemma window_consumes_only_scratch : forall s l right r,
  suffix_of l (window_left_rest s l r) /\ suffix_of right (window_right_rest s right r).
Proof.
  intros [q ls a rs z] l right r.
  unfold window_left_rest,window_right_rest. cbn [snap_left snap_right].
  destruct (rule_direction r),ls,rs; auto using suffix_refl,suffix_tail.
Qed.

Lemma window_native_miss : forall p cap s l r offset,
  find_rule (graph_rules p) (snap_state s) (snap_head s) = None ->
  find_rule (graph_rules (witness_window p cap)) (snap_state (window_image l r offset s))
     (snap_head (window_image l r offset s)) = None.
Proof.
  intros p cap s l r offset E. cbn [window_image snap_state snap_head].
  now rewrite window_data_lookup,E.
Qed.

Theorem window_run_preserves_exact_output : forall p cap offset k s t l r,
  window_scratch_fit cap l r -> native_run p s k = Some t ->
  exists n l' r', n <= 3*k /\ suffix_of l l' /\ suffix_of r r' /\
    native_run (witness_window p cap) (window_image l r offset s) n =
      Some (window_image l' r' offset t).
Proof.
  intros p cap offset k. induction k as [|k IH]; intros s t l right F R;
    rewrite native_run_lookup in R;
    destruct (find_rule (graph_rules p) (snap_state s) (snap_head s)) as [row|] eqn:E;
    try discriminate.
  all: try (injection R as <-; exists 0,l,right; repeat split; try lia;
            auto using suffix_refl; now rewrite native_run_lookup,window_native_miss by exact E).
  destruct (window_exact_step p cap s l right offset row F E) as (n & Cost & Prefix).
  destruct (window_consumes_only_scratch s l right row) as [L Rt].
  destruct (IH _ _ _ _ (window_scratch_next cap s l right row F) R)
    as (j & l' & r' & K & Lt & Right & Done).
  exists (n+j),l',r'. repeat split; eauto using suffix_trans; [destruct Cost;lia|].
  now rewrite (physical_prefix_run_after _ _ _ _ j Prefix).
Qed.

Theorem window_run_reflects_exact_output : forall p cap offset k s t l r,
  window_scratch_fit cap l r ->
  native_run (witness_window p cap) (window_image l r offset s) k = Some t ->
  exists n u l' r', n <= k /\ suffix_of l l' /\ suffix_of r r' /\
    native_run p s n = Some u /\ t = window_image l' r' offset u.
Proof.
  intros p cap offset k. induction k as [k IH] using lt_wf_ind.
  intros s t l right F R.
  destruct (find_rule (graph_rules p) (snap_state s) (snap_head s)) as [row|] eqn:E.
  - destruct (window_exact_step p cap s l right offset row F E) as (n & Cost & Prefix).
    assert (Enough : n <= k).
    { destruct (Nat.le_gt_cases n k); [assumption|].
      rewrite (physical_prefix_short_not_halted _ _ _ _ _ Prefix H) in R. discriminate. }
    assert (Run : native_run (witness_window p cap)
      (window_image (window_left_rest s l row) (window_right_rest s right row) offset
        (rule_result s row)) (k-n) = Some t).
    { rewrite <- (physical_prefix_run_after _ _ _ _ _ Prefix).
      replace (n+(k-n)) with k by lia. exact R. }
    destruct (window_consumes_only_scratch s l right row) as [L Rt].
    destruct (IH (k-n) ltac:(destruct Cost;lia) _ _ _ _
      (window_scratch_next cap s l right row F) Run)
      as (j & u & l' & r' & K & Lt & Right & Done & Eq).
    exists (S j),u,l',r'. repeat split; eauto using suffix_trans;
      [destruct Cost;lia|now rewrite native_run_lookup,E].
  - rewrite native_run_lookup,window_native_miss in R by exact E.
    injection R as <-. exists 0,s,l,right. repeat split; try lia; auto using suffix_refl.
    now rewrite native_run_lookup,E.
Qed.

Fixpoint read_window_half guard raw : option (list nat) :=
  match raw with
  | [] => None
  | a::rest =>
    if a =? guard then Some [] else
    match a with
    | S (S (S n)) => option_map (cons n) (read_window_half guard rest)
    | _ => None
    end
  end.

Definition read_window_result (s : snapshot) : option Output :=
  match snap_head s,read_window_half 1 (snap_left s),read_window_half 2 (snap_right s) with
  | S (S (S a)),Some l,Some r => Some (rev l ++ a::r)
  | _,_,_ => None
  end.

Lemma read_window_half_exact : forall guard raw scratch,
  guard < 3 ->
  read_window_half guard (map window_cell raw ++ guard::scratch) = Some raw.
Proof.
  intros guard raw. induction raw as [|a raw IH]; intros scratch G; cbn [map app read_window_half].
  - now rewrite Nat.eqb_refl.
  - assert (N : (window_cell a =? guard) = false).
    { apply Nat.eqb_neq. unfold window_cell. lia. }
    rewrite N. change (option_map (cons a) (read_window_half guard
      (map window_cell raw ++ guard::scratch)) = Some (a::raw)).
    now rewrite IH.
Qed.

Theorem window_result_is_exact_tape : forall l r offset s,
  read_window_result (window_image l r offset s) = Some (tape_output s).
Proof.
  intros l r offset s. unfold read_window_result,window_image,tape_output.
  cbn [snap_left snap_head snap_right]. rewrite !read_window_half_exact by lia.
  reflexivity.
Qed.

Corollary window_strict_result_unchanged : forall l r offset s,
  (match read_window_result (window_image l r offset s) with
   | Some raw => strict_decode_binary_output raw | None => None end) =
    strict_decode_binary_output (tape_output s).
Proof. intros. now rewrite window_result_is_exact_tape. Qed.

Theorem window_exact_observation_iff : forall p cap offset s l r raw,
  window_scratch_fit cap l r ->
  (exists k final,
      native_run (witness_window p cap) (window_image l r offset s) k = Some final /\
      read_window_result final = Some raw)
  <-> (exists k final, native_run p s k = Some final /\ tape_output final = raw).
Proof.
  intros p cap offset s l r raw F. split.
  - intros (k & final & Run & Out).
    destruct (window_run_reflects_exact_output p cap offset k s final l r F Run)
      as (n & u & l' & r' & _ & _ & _ & U & ->).
    rewrite window_result_is_exact_tape in Out. injection Out as <-.
    now exists n,u.
  - intros (k & final & Run & <-).
    destruct (window_run_preserves_exact_output p cap offset k s final l r F Run)
      as (n & l' & r' & _ & _ & _ & U).
    exists n,(window_image l' r' offset final). split; [exact U|apply window_result_is_exact_tape].
Qed.
