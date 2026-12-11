(* Reference model of the CASE part of src/compiler/ccr_lower.cr and
   interp_match_target in src/compiler/interp.cr. Indices are mathematical
   naturals, source labels signed integers. Bounds, allocator correctness,
   word-width arithmetic and the implementation/reference bridge are separate
   obligations. The matching predicate abstracts the already-evaluated
   scrutinee comparison (including tagging/enum representation). *)
From Stdlib Require Import Bool List Lia ZArith.
Import ListNotations.
Local Open Scope nat_scope.

Record case_key := CaseKey {
  case_value : Z;
  case_kind : nat;
  case_string : Z;
  case_flags : Z
}.

Definition is_default (k : case_key) : bool := Nat.eqb (case_kind k) 3.
Definition case_row (T : Type) := (case_key * T)%type.

Fixpoint resolve_case_label (label : Z) (index : nat)
    (function_nodes : list (option Z)) : option nat :=
  match function_nodes with
  | [] => None
  | candidate :: rest =>
      match candidate with
      | Some id =>
          if Z.eqb id label then Some index
          else resolve_case_label label (S index) rest
      | None => resolve_case_label label (S index) rest
      end
  end.

Definition resolve_in_function (start count : nat) (nodes : list (option Z))
    (label : Z) : option nat :=
  if Z.ltb label 0 then None
  else resolve_case_label label start (firstn count (skipn start nodes)).

(* Defaults update the fallback, so the last default wins if no explicit row
   matches. The first explicit match returns immediately. *)
Fixpoint scan_cases {T : Type} (matches : case_key -> bool)
    (rows : list (case_row T)) (fallback : option T) : option T :=
  match rows with
  | [] => fallback
  | (key, target) :: rest =>
      if is_default key then scan_cases matches rest (Some target)
      else if matches key then Some target else scan_cases matches rest fallback
  end.

Definition translate_target {A B : Type} (f : A -> B) (r : case_row A)
    : case_row B := (fst r, f (snd r)).

Lemma scan_cases_translate : forall (A B : Type) (f : A -> B) matches rows fallback,
  scan_cases matches (map (translate_target f) rows) (option_map f fallback) =
  option_map f (scan_cases matches rows fallback).
Proof.
  intros A B f matches rows. induction rows as [| [key target] rest IH]; intro fb.
  - reflexivity.
  - cbn [map translate_target fst snd scan_cases].
    destruct (is_default key); [exact (IH (Some target))|].
    destruct (matches key); [reflexivity|exact (IH fb)].
Qed.

Lemma resolve_case_label_sound : forall label base nodes absolute,
  resolve_case_label label base nodes = Some absolute ->
  exists relative, absolute = base + relative /\
    nth_error nodes relative = Some (Some label).
Proof.
  intros label base nodes. revert base.
  induction nodes as [| [id|] rest IH]; intros base absolute H; cbn in H.
  - discriminate.
  - destruct (Z.eqb id label) eqn:E.
    + apply Z.eqb_eq in E. injection H as <-. subst id.
      exists 0. split; [lia|reflexivity].
    + destruct (IH _ _ H) as [n [At Label]].
      exists (S n). split; [lia|exact Label].
  - destruct (IH _ _ H) as [n [At Label]].
    exists (S n). split; [lia|exact Label].
Qed.

Theorem resolve_in_function_sound : forall start count nodes label absolute,
  resolve_in_function start count nodes label = Some absolute ->
  start <= absolute < start + count /\
  nth_error nodes absolute = Some (Some label).
Proof.
  intros start count nodes label absolute H.
  unfold resolve_in_function in H.
  destruct (Z.ltb label 0); [discriminate|].
  destruct (resolve_case_label_sound _ _ _ _ H) as [n [-> Nth]].
  assert (Lt : n < length (firstn count (skipn start nodes))).
  { apply nth_error_Some. rewrite Nth. discriminate. }
  rewrite length_firstn in Lt.
  apply Nat.min_glb_lt_iff in Lt as [Lt _].
  split; [lia|].
  rewrite nth_error_firstn in Nth.
  assert (InRange : (n <? count) = true) by now apply Nat.ltb_lt.
  rewrite InRange, nth_error_skipn in Nth. exact Nth.
Qed.

Definition semantic_slice {T} (start count : nat) (rows : list (case_row T)) :=
  firstn count (skipn start rows).

Definition append_match (nodes : list (option Z)) (function_start function_count
    source_start count : nat) (semantic : list (case_row Z))
    (wire : list (case_row (option nat))) :=
  let resolve := resolve_in_function function_start function_count nodes in
  wire ++ map (translate_target resolve) (semantic_slice source_start count semantic).

Definition join_target (x : option (option nat)) : option nat :=
  match x with Some y => y | None => None end.

Lemma semantic_slice_length : forall T start count (rows : list (case_row T)),
  start + count <= length rows ->
  length (semantic_slice start count rows) = count.
Proof.
  intros. unfold semantic_slice. rewrite length_firstn, length_skipn.
  apply Nat.min_l. lia.
Qed.

(* One well-bounded MATCH gets a contiguous range appended to the CASE
   table, leaves existing ranges as a prefix, and dispatches to the same
   first matching label after resolving that label in the current function. *)
Theorem lower_ccr_case_dispatch : forall nodes fstart fcount ms count semantic wire matches,
  ms + count <= length semantic ->
  let lower := append_match nodes fstart fcount ms count semantic wire in
  let resolve := resolve_in_function fstart fcount nodes in
  length lower = length wire + count /\
  firstn (length wire) lower = wire /\
  join_target (scan_cases matches (semantic_slice (length wire) count lower) None) =
  join_target (option_map resolve
     (scan_cases matches (semantic_slice ms count semantic) None)).
Proof.
  intros nodes fs fc ms count source wire matches Bound.
  cbn zeta; unfold append_match.
  set (rs := semantic_slice ms count source).
  assert (L : length rs = count) by (unfold rs; now apply semantic_slice_length).
  assert (W : length (map (translate_target (resolve_in_function fs fc nodes)) rs) = count)
    by now rewrite length_map.
  split; [now rewrite length_app, W|].
  split.
  - rewrite firstn_app, firstn_all, Nat.sub_diag. cbn. now rewrite app_nil_r.
  - unfold semantic_slice at 1.
    rewrite skipn_app, skipn_all, Nat.sub_diag. cbn [skipn app].
    rewrite <- W at 1. rewrite firstn_all.
    now rewrite <- (scan_cases_translate Z (option nat) _ matches rs None).
Qed.

Definition match_next_pc (start count : nat) (target : option nat) : option nat :=
  match target with
  | Some n => if (start <=? n) && (n <? start + count) then Some (n - start) else None
  | None => None
  end.

Theorem resolved_case_next_pc : forall start count nodes label absolute,
  resolve_in_function start count nodes label = Some absolute ->
  match_next_pc start count (Some absolute) = Some (absolute - start).
Proof.
  intros start count nodes label absolute Res.
  destruct (resolve_in_function_sound _ _ _ _ _ Res) as [[Lo Hi] _].
  unfold match_next_pc.
  apply Nat.leb_le in Lo. apply Nat.ltb_lt in Hi. now rewrite Lo, Hi.
Qed.

Example local_label_not_captured_by_another_function :
  resolve_in_function 2 2 [Some 7%Z; None; None; Some 7%Z] 7%Z = Some 3.
Proof. reflexivity. Qed.

Example duplicate_label_selects_first_node :
  resolve_in_function 0 3 [Some 7%Z; None; Some 7%Z] 7%Z = Some 0.
Proof. reflexivity. Qed.

Example negative_label_is_not_a_jump :
  resolve_in_function 0 1 [Some (-1)%Z] (-1)%Z = None.
Proof. reflexivity. Qed.

Lemma semantic_slice_append_left : forall T start count (wire tail : list (case_row T)),
  start + count <= length wire ->
  semantic_slice start count (wire ++ tail) = semantic_slice start count wire.
Proof.
  intros T start count wire tail Bound. unfold semantic_slice.
  rewrite skipn_app, firstn_app, length_skipn.
  replace (start - length wire) with 0 by lia.
  replace (count - (length wire - start)) with 0 by lia.
  cbn [firstn]. now rewrite app_nil_r.
Qed.

Definition match_slots := (nat * nat)%type.
Definition valid_match_slots (source : list (case_row Z)) (x : option match_slots) :=
  match x with None => True | Some (ms, mn) => ms + mn <= length source end.

(* A function's NOD range in creation order. [None] represents non-MATCH
   nodes; the production loop leaves those CASE operands alone. The
   interesting contract is that a later append never invalidates an earlier
   instruction's derived global CASE range. *)
Fixpoint lower_function_matches (nodes : list (option Z)) (fs fc : nat)
    (source : list (case_row Z)) (ops : list (option match_slots))
    (wire : list (case_row (option nat))) :
    list (option match_slots) * list (case_row (option nat)) :=
  match ops with
  | [] => ([], wire)
  | None :: rest =>
      let '(tail, final) := lower_function_matches nodes fs fc source rest wire in
      (None :: tail, final)
  | Some (ms, mn) :: rest =>
      if ms + mn <=? length source then
        let more := append_match nodes fs fc ms mn source wire in
        let '(tail, final) := lower_function_matches nodes fs fc source rest more in
        (Some (length wire, mn) :: tail, final)
      else
        let '(tail, final) := lower_function_matches nodes fs fc source rest wire in
        (Some (ms, mn) :: tail, final)
  end.

Definition case_range_correspondence (resolve : Z -> option nat)
    (source : list (case_row Z)) (wire : list (case_row (option nat)))
    (in_slots out_slots : option match_slots) : Prop :=
  match in_slots, out_slots with
  | None, None => True
  | Some (ms, mn), Some (ws, wn) =>
      wn = mn /\ ws + wn <= length wire /\
      semantic_slice ws wn wire =
      map (translate_target resolve) (semantic_slice ms mn source)
  | _, _ => False
  end.

Theorem lower_function_matches_correct : forall nodes fs fc source ops wire,
  Forall (valid_match_slots source) ops ->
  let '(out, final) := lower_function_matches nodes fs fc source ops wire in
  (exists suffix, final = wire ++ suffix) /\
  Forall2 (case_range_correspondence (resolve_in_function fs fc nodes) source final)
    ops out.
Proof.
  intros nodes fs fc source ops wire Valid. revert wire.
  induction Valid as [| [[ms mn]|] rest Bound All IH]; intro wire.
  - split; [exists []; now rewrite app_nil_r|constructor].
  - cbn [valid_match_slots] in Bound.
    cbn [lower_function_matches]. apply Nat.leb_le in Bound as Test. rewrite Test.
    set (payload := map (translate_target (resolve_in_function fs fc nodes))
      (semantic_slice ms mn source)).
    change (append_match nodes fs fc ms mn source wire) with (wire ++ payload).
    specialize (IH (wire ++ payload)).
    destruct (lower_function_matches nodes fs fc source rest (wire ++ payload))
      as [out final].
    cbn zeta.
    destruct IH as [[suffix ->] Corr].
    assert (Count : length payload = mn).
    { unfold payload. rewrite length_map. now apply semantic_slice_length. }
    split.
    + exists (payload ++ suffix). now rewrite app_assoc.
    + constructor; [|exact Corr].
      cbn [case_range_correspondence]. repeat split; try reflexivity.
      * repeat rewrite length_app. lia.
      * rewrite semantic_slice_append_left by (rewrite length_app, Count; lia).
        unfold semantic_slice at 1. rewrite skipn_app, skipn_all, Nat.sub_diag.
        cbn [skipn app]. rewrite <- Count at 1. apply firstn_all.
  - cbn [lower_function_matches].
    specialize (IH wire).
    destruct (lower_function_matches nodes fs fc source rest wire) as [out final].
    destruct IH as [Prefix Corr]. split; [exact Prefix|].
    constructor; [exact I|exact Corr].
Qed.

Lemma resolve_case_label_complete : forall nodes label base relative,
  nth_error nodes relative = Some (Some label) ->
  exists absolute, resolve_case_label label base nodes = Some absolute.
Proof.
  induction nodes as [| head rest IH]; intros label base [|relative] E;
    cbn in E; try discriminate.
  - injection E as ->. simpl. rewrite Z.eqb_refl. now eexists.
  - destruct head as [id|]; cbn [resolve_case_label].
    + destruct (Z.eqb id label); [now eexists|eapply IH; exact E].
    + eapply IH; exact E.
Qed.

Theorem resolve_in_function_iff : forall start count nodes label,
  (exists absolute, resolve_in_function start count nodes label = Some absolute) <->
  (0 <= label)%Z /\
  exists absolute, start <= absolute < start + count /\
    nth_error nodes absolute = Some (Some label).
Proof.
  intros start count nodes label. split.
  - intros [absolute Resolve]. split.
    + unfold resolve_in_function in Resolve. destruct (Z.ltb label 0) eqn:E;
        [discriminate|now apply Z.ltb_ge].
    + exists absolute. now eapply resolve_in_function_sound.
  - intros [Nonnegative [absolute [[Lower Upper] Nth]]].
    assert (E : (label <? 0)%Z = false) by now apply Z.ltb_ge.
    unfold resolve_in_function. rewrite E.
    apply (resolve_case_label_complete _ label start (absolute - start)).
    rewrite nth_error_firstn.
    assert (Within : (absolute - start <? count) = true) by (apply Nat.ltb_lt; lia).
    rewrite Within, nth_error_skipn.
    replace (start + (absolute - start)) with absolute by lia. exact Nth.
Qed.
