(* Fixed native comparator for adjacent unary operands. The tape itself holds
   both values: successful pairing marks one digit on each side of the separator.
   Both exits restore the original operands and leave surrounding cells alone. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphFacts GraphRewrite Simulation GraphDecider NativeBinaryIO NativeLengthParser.
Import ListNotations.
Local Open Scope nat_scope.

Definition cmp_restore (q exit : nat) : list graph_rule :=
  map (fun '(a,b) => GraphRule q a q b GoLeft)
      [(6,6);(7,7);(10,6);(11,6)] ++
  [GraphRule q 8 exit 8 GoRight].

Definition unary_comparator : graph_program := GraphProgram 30
  ([GraphRule 30 0 0 8 GoRight; GraphRule 0 6 0 6 GoRight; GraphRule 0 7 1 7 GoLeft;
    GraphRule 1 10 1 10 GoLeft; GraphRule 1 6 2 10 GoRight;
    GraphRule 1 8 5 8 GoRight;
    GraphRule 2 10 2 10 GoRight; GraphRule 2 7 3 7 GoRight;
    GraphRule 3 11 3 11 GoRight; GraphRule 3 6 4 11 GoLeft;
    GraphRule 3 9 8 9 GoLeft;
    GraphRule 4 11 4 11 GoLeft; GraphRule 4 7 1 7 GoLeft;
    GraphRule 5 10 5 10 GoRight; GraphRule 5 7 6 7 GoRight;
    GraphRule 6 11 6 11 GoRight; GraphRule 6 6 8 6 GoLeft;
    GraphRule 6 9 7 9 GoLeft] ++ cmp_restore 7 20 ++ cmp_restore 8 21).

Definition C := Cursor.
Definition run := cursor_steps unary_comparator.
Definition read_rule q a := find_rule (graph_rules unary_comparator) q a.

Lemma cmp_right : forall q a q' b l r,
  read_rule q a = Some (GraphRule q a q' b GoRight) ->
  run (C q l (a :: r)) (C q' (b :: l) r).
Proof.
  intros. econstructor; [|constructor].
  change (match read_rule q a with
    | None => None
    | Some r' => Some (match rule_direction r' with
       | GoRight => C (rule_next_state r') (rule_write_symbol r' :: l) r
       | GoLeft => C (rule_next_state r') (tl l) (hd 0 l :: rule_write_symbol r' :: r)
       end)
    end = Some (C q' (b :: l) r)).
  now rewrite H.
Qed.

Lemma cmp_left : forall q a q' b l c r,
  read_rule q a = Some (GraphRule q a q' b GoLeft) ->
  run (C q (c :: l) (a :: r)) (C q' l (c :: b :: r)).
Proof.
  intros. econstructor; [|constructor].
  change (match read_rule q a with
    | None => None
    | Some r' => Some (match rule_direction r' with
       | GoRight => C (rule_next_state r') (rule_write_symbol r' :: c :: l) r
       | GoLeft => C (rule_next_state r') l (c :: rule_write_symbol r' :: r)
       end)
    end = Some (C q' l (c :: b :: r))).
  now rewrite H.
Qed.

Lemma repeat_push : forall a k (r : list nat),
  repeat a k ++ a :: r = repeat a (S k) ++ r.
Proof. intros. rewrite <- repeat_succ_right, <- app_assoc. reflexivity. Qed.

Lemma cmp_right_repeat : forall q a b count l r,
  read_rule q a = Some (GraphRule q a q b GoRight) ->
  run (C q l (repeat a count ++ r)) (C q (repeat b count ++ l) r).
Proof.
  intros q a b count. induction count; intros l r Rule; [constructor|].
  cbn [repeat app]. eapply cursor_steps_trans; [apply cmp_right; exact Rule | ].
  change (run (C q (b :: l) (repeat a count ++ r))
              (C q (repeat b (S count) ++ l) r)).
  rewrite <- repeat_push. now apply IHcount.
Qed.

(* L keeps the head one cell to the left of the swept segment. The
   distinguished predecessor prevents a hidden allocation at the boundary. *)
Definition L q l r := C q (tl l) (hd 0 l :: r).
Lemma cmp_left_L : forall q a q' b l r,
  l <> [] ->
  read_rule q a = Some (GraphRule q a q' b GoLeft) ->
  run (L q (a :: l) r) (L q' l (b :: r)).
Proof. intros ? ? ? ? [|c l] ? Ne Rule; [contradiction|now apply cmp_left]. Qed.

Lemma cmp_left_repeat : forall q a b count l r,
  l <> [] ->
  read_rule q a = Some (GraphRule q a q b GoLeft) ->
  run (L q (repeat a count ++ l) r) (L q l (repeat b count ++ r)).
Proof.
  intros q a b count. induction count; intros l r Nie Rule; [constructor|].
  cbn [repeat app]. eapply cursor_steps_trans.
  { apply cmp_left_L; [|exact Rule]. destruct count; cbn [repeat app]; congruence. }
  change (run (L q (repeat a count ++ l) (b :: r))
              (L q l (repeat b (S count) ++ r))).
  rewrite <- repeat_push. now apply IHcount.
Qed.

Definition cmp_interior k n m l r :=
  L 1 (repeat 10 k ++ repeat 6 n ++ 8 :: l) (7 :: repeat 11 k ++ repeat 6 m ++ 9 :: r).
Definition cmp_answer (same : bool) n m l r :=
  C (if same then 20 else 21) (8 :: l)
    (repeat 6 n ++ 7 :: repeat 6 m ++ 9 :: r).

Lemma cmp_boundary : forall (prefix : list nat) a suffix, prefix ++ a :: suffix <> [].
Proof. destruct prefix; discriminate. Qed.
#[local] Hint Resolve cmp_boundary : core.
#[local] Ltac rr := cbn [L tl hd]; apply cmp_right; reflexivity.
#[local] Ltac ll := apply cmp_left_L; [solve [discriminate|congruence|auto]|reflexivity].
#[local] Ltac scanR := apply cmp_right_repeat; reflexivity.
#[local] Ltac scanL := apply cmp_left_repeat; [solve [discriminate|congruence|auto]|reflexivity].
#[local] Ltac step_to mid tactic := eapply cursor_steps_trans with (b:=mid); [tactic|].
Lemma cmp_anchor_nonempty : forall n k l, repeat 10 k ++ repeat 6 n ++ 8 :: l <> [].
Proof. destruct n,k; discriminate. Qed.
#[local] Hint Resolve cmp_anchor_nonempty : core.

Lemma compare_pair : forall k n m l r,
  run (cmp_interior k (S n) (S m) l r)
      (cmp_interior (S k) n m l r).
Proof.
  intros k n m l r.
  unfold cmp_interior. cbn [repeat app].
  set (A := repeat 6 n ++ 8 :: l).
  set (R := repeat 6 m ++ 9 :: r).
  step_to (L 1 (6 :: A) (repeat 10 k ++ 7 :: repeat 11 k ++ 6 :: R)) scanL.
  step_to (C 2 (10 :: A) (repeat 10 k ++ 7 :: repeat 11 k ++ 6 :: R)) rr.
  step_to (C 2 (repeat 10 k ++ 10 :: A) (7 :: repeat 11 k ++ 6 :: R)) scanR.
  rewrite repeat_push.
  step_to (C 3 (7 :: 10 :: repeat 10 k ++ A) (repeat 11 k ++ 6 :: R)) rr.
  step_to (C 3 (repeat 11 k ++ 7 :: 10 :: repeat 10 k ++ A) (6 :: R)) scanR.
  step_to (L 4 (repeat 11 k ++ 7 :: 10 :: repeat 10 k ++ A) (11 :: R)) ll.
  step_to (L 4 (7 :: 10 :: repeat 10 k ++ A) (repeat 11 k ++ 11 :: R)) scanL.
  rewrite repeat_push. ll.
Qed.

Lemma restore_compare : forall (same : bool) k j n l r,
  run (L (if same then 7 else 8)
         (repeat 11 k ++ 7 :: repeat 10 j ++ repeat 6 n ++ 8 :: l) r)
      (C (if same then 20 else 21) (8 :: l)
         (repeat 6 (j+n) ++ 7 :: repeat 6 k ++ r)).
Proof.
  intros [] k j n l r; cbn.
  all: let q := lazymatch goal with |- run (L ?q _ _) _ => q end in
    step_to (L q (7 :: repeat 10 j ++ repeat 6 n ++ 8 :: l) (repeat 6 k ++ r)) scanL;
    step_to (L q (repeat 10 j ++ repeat 6 n ++ 8 :: l) (7 :: repeat 6 k ++ r)) ll;
    step_to (L q (repeat 6 n ++ 8 :: l) (repeat 6 j ++ 7 :: repeat 6 k ++ r)) scanL;
    step_to (L q (8 :: l) (repeat 6 n ++ repeat 6 j ++ 7 :: repeat 6 k ++ r)) scanL;
    replace (j+n) with (n+j) by lia;
    rewrite repeat_app, <- app_assoc;
    rr.
Qed.

Lemma compare_left_exhausted : forall k m l r,
  run (cmp_interior k 0 m l r) (cmp_answer (0 =? m) k (k+m) l r).
Proof.
  intros k m l r.
  unfold cmp_interior, cmp_answer. cbn [repeat app].
  set (R := repeat 6 m ++ 9 :: r).
  step_to (L 1 (8 :: l) (repeat 10 k ++ 7 :: repeat 11 k ++ R)) scanL.
  step_to (C 5 (8 :: l) (repeat 10 k ++ 7 :: repeat 11 k ++ R)) rr.
  step_to (C 5 (repeat 10 k ++ 8 :: l) (7 :: repeat 11 k ++ R)) scanR.
  step_to (C 6 (7 :: repeat 10 k ++ 8 :: l) (repeat 11 k ++ R)) rr.
  step_to (C 6 (repeat 11 k ++ 7 :: repeat 10 k ++ 8 :: l) R) scanR.
  destruct m; subst R; cbn [Nat.eqb repeat app].
  - step_to (L 7 (repeat 11 k ++ 7 :: repeat 10 k ++ 8 :: l) (9 :: r)) ll.
    rewrite Nat.add_0_r.
    pose proof (restore_compare true k k 0 l (9 :: r)) as H.
    now rewrite Nat.add_0_r in H.
  - step_to (L 8 (repeat 11 k ++ 7 :: repeat 10 k ++ 8 :: l) (6 :: repeat 6 m ++ 9 :: r)) ll.
    pose proof (restore_compare false k k 0 l (6 :: repeat 6 m ++ 9 :: r)) as H.
    rewrite Nat.add_0_r in H. rewrite repeat_app, <- app_assoc. exact H.
Qed.

Lemma compare_right_exhausted : forall k n l r,
  run (cmp_interior k (S n) 0 l r) (cmp_answer false (k+S n) k l r).
Proof.
  intros k n l r.
  unfold cmp_interior, cmp_answer. cbn [repeat app].
  set (A := repeat 6 n ++ 8 :: l).
  step_to (L 1 (6 :: A) (repeat 10 k ++ 7 :: repeat 11 k ++ 9 :: r)) scanL.
  step_to (C 2 (10 :: A) (repeat 10 k ++ 7 :: repeat 11 k ++ 9 :: r)) rr.
  step_to (C 2 (repeat 10 k ++ 10 :: A) (7 :: repeat 11 k ++ 9 :: r)) scanR.
  rewrite repeat_push.
  step_to (C 3 (7 :: repeat 10 (S k) ++ A) (repeat 11 k ++ 9 :: r)) rr.
  step_to (C 3 (repeat 11 k ++ 7 :: repeat 10 (S k) ++ A) (9 :: r)) scanR.
  step_to (L 8 (repeat 11 k ++ 7 :: repeat 10 (S k) ++ A) (9 :: r)) ll.
  replace (k + S n) with (S k + n) by lia. apply (restore_compare false).
Qed.

Lemma compare_iteration : forall n m k l r,
  run (cmp_interior k n m l r) (cmp_answer (n =? m) (k+n) (k+m) l r).
Proof.
  induction n as [|n IH]; intros m k l r.
  - rewrite Nat.add_0_r. apply compare_left_exhausted.
  - destruct m as [|m].
    + rewrite Nat.add_0_r. apply compare_right_exhausted.
    + step_to (cmp_interior (S k) n m l r) ltac:(apply compare_pair).
      change (S n =? S m) with (n =? m).
      replace (k+S n) with (S k+n) by lia.
      replace (k+S m) with (S k+m) by lia. apply IH.
Qed.

Theorem native_unary_comparator_cursor : forall n m l r,
  run (C 0 (8 :: l) (repeat 6 n ++ 7 :: repeat 6 m ++ 9 :: r))
      (cmp_answer (n =? m) n m l r).
Proof.
  intros n m l r.
  step_to (C 0 (repeat 6 n ++ 8 :: l) (7 :: repeat 6 m ++ 9 :: r)) scanR.
  step_to (cmp_interior 0 n m l r) ll.
  exact (compare_iteration n m 0 l r).
Qed.

Definition unary_compare_input n m tail :=
  repeat 6 n ++ 7 :: repeat 6 m ++ 9 :: tail.
Definition unary_compare_exit n m := if n =? m then 20 else 21.

Lemma unary_compare_exit_has_no_rule : forall n m a,
  read_rule (unary_compare_exit n m) a = None.
Proof. intros. unfold unary_compare_exit. destruct (n =? m); reflexivity. Qed.

Lemma comparator_run_valid : forall p fuel s t,
  valid_tm_config s -> native_run p s fuel = Some t -> valid_tm_config t.
Proof.
  intros p fuel. induction fuel; intros s t V H; rewrite native_run_lookup in H;
    destruct (find_rule (graph_rules p) (snap_state s) (snap_head s));
    try discriminate; try (now inversion H; subst).
  eapply IHfuel; [|exact H]; now apply rule_result_valid.
Qed.

Theorem native_unary_comparator_terminates : forall n m tail,
  exists fuel z,
    native_run unary_comparator (native_initial unary_comparator (unary_compare_input n m tail)) fuel =
    Some (cursor_snapshot (cmp_answer (n =? m) n m [] tail) z).
Proof.
  intros n m tail.
  assert (Run : run (C 30 [] (0 :: unary_compare_input n m tail))
             (cmp_answer (n =? m) n m [] tail)).
  { step_to (C 0 [8] (unary_compare_input n m tail)) rr.
    apply native_unary_comparator_cursor. }
  destruct (cursor_steps_native _ _ _ 1%Z Run eq_refl) as [z [Odd Steps]].
  set (finish := cursor_snapshot (cmp_answer (n =? m) n m [] tail) z) in *.
  assert (Halt : graph_step unary_comparator (encode_config finish) = None).
  { rewrite graph_step_encode_rule_cases by exact Odd.
    change (match read_rule (unary_compare_exit n m) (snap_head finish) with
      | Some rule => Some (encode_config (rule_result finish rule))
      | None => None
      end = None).
    now rewrite unary_compare_exit_has_no_rule. }
  pose (init := native_initial unary_comparator (unary_compare_input n m tail)).
  change (graph_steps unary_comparator (encode_config init) (encode_config finish)) in Steps.
  destruct (native_run_complete _ _ _ Steps Halt init eq_refl eq_refl)
    as [fuel [last [Result Equal]]].
  exists fuel, z.
  assert (VLast : valid_tm_config last).
  { eapply comparator_run_valid; [|exact Result]; reflexivity. }
  pose proof (decode_encode _ VLast) as DLast.
  pose proof (decode_encode finish Odd) as DFinish.
  rewrite Equal, DLast in DFinish. assert (last = finish) as E by congruence.
  change (native_run unary_comparator init fuel = Some finish). now rewrite <- E.
Qed.

Theorem native_unary_comparator_exact : forall n m tail fuel last,
  native_run unary_comparator (native_initial unary_comparator (unary_compare_input n m tail)) fuel =
    Some last ->
  snap_state last = unary_compare_exit n m /\
  tape_output last = 8 :: unary_compare_input n m tail.
Proof.
  intros n m tail fuel last Run.
  destruct (native_unary_comparator_terminates n m tail) as [k [z Known]].
  pose proof (native_run_unique _ _ _ _ _ _ Run Known) as ->.
  split; [reflexivity|].
  unfold unary_compare_input, cursor_snapshot, cmp_answer, C, tape_front, tape_output.
  destruct (repeat 6 n ++ 7 :: repeat 6 m ++ 9 :: tail) eqn:Shape;
    [destruct n; discriminate Shape|reflexivity].
Qed.

Corollary native_unary_comparator_equal_exit : forall n m tail fuel last,
  native_run unary_comparator (native_initial unary_comparator (unary_compare_input n m tail)) fuel =
    Some last ->
  (snap_state last = 20 <-> n = m).
Proof.
  intros n m tail fuel last H.
  rewrite (proj1 (native_unary_comparator_exact _ _ _ _ _ H)).
  unfold unary_compare_exit. destruct (n =? m) eqn:Eq.
  - apply Nat.eqb_eq in Eq. tauto.
  - apply Nat.eqb_neq in Eq. split; [discriminate|contradiction].
Qed.
