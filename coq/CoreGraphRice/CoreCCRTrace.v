(* Observable control trace for the CASE/LABEL fragment of interp.cr.
   Instructions outside the fragment are boundaries, not invented semantics.
   The comparison predicate abstracts a supplied scrutinee at each pc, shared
   between semantic and wire views. This is not a proof of Core execution,
   runtime integer tagging, or execution in the native backend. *)
From Stdlib Require Import List ZArith.
From CoreGraphRice Require Import CoreCCRCase.
Import ListNotations.
Local Open Scope nat_scope.

Inductive ccr_case_event :=
| CaseJump (local_pc : nat)
| CaseTrap
| LabelFallthrough
| LeaveFragment.

Definition case_event_successor (pc : nat) (event : ccr_case_event) : option nat :=
  match event with
  | CaseJump target => Some target
  | LabelFallthrough => Some (S pc)
  | CaseTrap | LeaveFragment => None
  end.

Definition case_event_of_target (start count : nat) (target : option nat) : ccr_case_event :=
  match match_next_pc start count target with
  | Some next => CaseJump next
  | None => CaseTrap
  end.

Definition case_fragment_step {T} (labels : list (option Z))
    (start count : nat) (ops : list (option match_slots)) (table : list (case_row T))
    (resolve : T -> option nat) (matches : nat -> case_key -> bool)
    (pc : nat) : ccr_case_event :=
  match nth_error ops pc with
  | Some (Some (offset, size)) =>
      case_event_of_target start count
        (join_target (option_map resolve
          (scan_cases (matches pc) (semantic_slice offset size table) None)))
  | Some None =>
      match nth_error labels (start + pc) with
      | Some (Some _) => LabelFallthrough
      | _ => LeaveFragment
      end
  | None => LeaveFragment
  end.

Fixpoint case_fragment_trace (step : nat -> ccr_case_event) (fuel pc : nat)
    : list ccr_case_event :=
  match fuel with
  | 0 => []
  | S rest =>
      let event := step pc in
      event :: match case_event_successor pc event with
               | Some next => case_fragment_trace step rest next
               | None => []
               end
  end.

Lemma related_nth_error : forall A B (rel : A -> B -> Prop) xs ys,
  Forall2 rel xs ys -> forall i,
    match nth_error xs i, nth_error ys i with
    | Some x, Some y => rel x y
    | None, None => True
    | _, _ => False
    end.
Proof.
  intros A B rel xs ys Corr.
  induction Corr as [|x y xs ys Head Tail IH]; intros [|i]; simpl.
  - exact I.
  - exact I.
  - exact Head.
  - exact (IH i).
Qed.

Lemma join_option_map_id : forall A (x : option (option A)),
  option_map (fun y => y) x = x.
Proof. intros A [x|]; reflexivity. Qed.

Theorem ccr_case_fragment_step_preserved : forall labels start count
    (before after : list (option match_slots)) source wire matches pc,
  let resolve := resolve_in_function start count labels in
  Forall2 (case_range_correspondence resolve source wire) before after ->
  case_fragment_step labels start count before source resolve matches pc =
  case_fragment_step labels start count after wire (fun x => x) matches pc.
Proof.
  intros labels start count before after source wire matches pc resolve Corr.
  pose proof (related_nth_error _ _ _ _ _ Corr pc) as Slot.
  unfold case_fragment_step.
  destruct (nth_error before pc) as [[[ms mn]|]|],
           (nth_error after pc) as [[[ws wn]|]|]; simpl in Slot; try contradiction;
    try reflexivity.
  destruct Slot as [_ [_ Rows]].
  rewrite Rows, join_option_map_id.
  now rewrite <- (scan_cases_translate Z (option nat) resolve (matches pc)
                   (semantic_slice ms mn source) None).
Qed.

Lemma case_fragment_trace_equal : forall lhs rhs fuel,
  (forall pc, lhs pc = rhs pc) ->
  forall pc, case_fragment_trace lhs fuel pc = case_fragment_trace rhs fuel pc.
Proof.
  intros lhs rhs fuel. induction fuel as [|n IH]; intros Same pc; cbn.
  - reflexivity.
  - rewrite Same. destruct (case_event_successor pc (rhs pc)) as [next|];
      [now rewrite IH|reflexivity].
Qed.

(* Every finite prefix of the observed control trace agrees. A loop is not
   declared an exit merely because the chosen observation fuel is exhausted. *)
Theorem ccr_lower_case_fragment_trace_preserved : forall labels start count ops source wire matches,
  Forall (valid_match_slots source) ops ->
  let '(lowered, final) := lower_function_matches labels start count source ops wire in
  forall fuel pc,
  case_fragment_trace
    (case_fragment_step labels start count ops source
      (resolve_in_function start count labels) matches) fuel pc =
  case_fragment_trace
    (case_fragment_step labels start count lowered final (fun x => x) matches) fuel pc.
Proof.
  intros labels start count ops source wire matches Valid.
  pose proof (lower_function_matches_correct labels start count source ops wire Valid) as P.
  destruct (lower_function_matches labels start count source ops wire) as [lowered final].
  intros fuel pc. destruct P as [_ Corr].
  apply case_fragment_trace_equal. intro index.
  now apply ccr_case_fragment_step_preserved.
Qed.

Definition trace_default_key := CaseKey 0%Z 3 (-1)%Z 0%Z.

Example lowered_case_trace_jumps_then_falls_through :
  case_fragment_trace
    (case_fragment_step [None; Some 7%Z; None] 0 3
      [Some (0,1); None; None] [(trace_default_key, Some 1)] (fun x => x)
      (fun _ _ => false)) 3 0 =
  [CaseJump 1; LabelFallthrough; LeaveFragment].
Proof. reflexivity. Qed.

Example lowered_case_trace_missing_target_traps :
  case_fragment_trace
    (case_fragment_step [None] 0 1 [Some (0,1)] [(trace_default_key, @None nat)]
      (fun x => x) (fun _ _ => false)) 3 0 = [CaseTrap].
Proof. reflexivity. Qed.

Example case_with_back_edge_continues_until_observation_limit :
  case_fragment_trace
    (case_fragment_step [Some 42%Z; None] 0 2 [None; Some (0,1)]
      [(trace_default_key, Some 0)] (fun x => x) (fun _ _ => false)) 4 1 =
  [CaseJump 0; LabelFallthrough; CaseJump 0; LabelFallthrough].
Proof. reflexivity. Qed.

CoInductive case_fragment_diverges (step : nat -> ccr_case_event) (pc : nat) : Prop :=
| CaseFragmentDivergesStep : forall next,
    case_event_successor pc (step pc) = Some next ->
    case_fragment_diverges step next ->
    case_fragment_diverges step pc.

Lemma equal_case_steps_preserve_divergence : forall lhs rhs,
  (forall pc, lhs pc = rhs pc) ->
  forall pc, case_fragment_diverges lhs pc -> case_fragment_diverges rhs pc.
Proof.
  intros lhs rhs Same. cofix CIH.
  intros pc H. destruct H as [next Continue Tail].
  apply (CaseFragmentDivergesStep rhs pc next).
  - now rewrite <- Same.
  - now apply CIH.
Qed.

Theorem ccr_lower_case_fragment_divergence_iff : forall labels start count ops source wire matches,
  Forall (valid_match_slots source) ops ->
  let '(lowered, final) := lower_function_matches labels start count source ops wire in
  forall pc,
  case_fragment_diverges
    (case_fragment_step labels start count ops source
      (resolve_in_function start count labels) matches) pc <->
  case_fragment_diverges
    (case_fragment_step labels start count lowered final (fun x => x) matches) pc.
Proof.
  intros labels start count ops source wire matches Valid.
  pose proof (lower_function_matches_correct labels start count source ops wire Valid) as P.
  destruct (lower_function_matches labels start count source ops wire) as [lowered final].
  destruct P as [_ Corr]. intro pc. split; apply equal_case_steps_preserve_divergence;
    intro index; [|symmetry]; now apply ccr_case_fragment_step_preserved.
Qed.
