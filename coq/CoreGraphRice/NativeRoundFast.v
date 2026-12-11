(* Binary state keys accelerate finite table certificates; lookup order is
   unchanged, including the graph's first-match rule. *)
From Stdlib Require Import List Bool PeanoNat NArith.
From CoreGraphRice Require Import Base GraphRewrite NativeRoundAssembler NativeRoundReentry.
Import ListNotations.
Local Open Scope nat_scope.
Definition checked_rules rows :=
  map (fun r => (N.of_nat (rule_state r), N.of_nat (rule_symbol r), r)) rows.
Definition lookup_checked (rows : list (N * N * graph_rule)) q a :=
  let Q := N.of_nat q in let A := N.of_nat a in
  option_map snd
    (find (fun '(p,b,_) => N.eqb p Q && N.eqb b A) rows).
Lemma n_eqb_nat : forall a b, N.eqb (N.of_nat a) (N.of_nat b) = (a =? b).
Proof.
  intros a b. destruct (a =? b) eqn:E.
  - apply Nat.eqb_eq in E as ->. now rewrite N.eqb_refl.
  - apply N.eqb_neq. intro S. apply Nat2N.inj in S.
    subst b. now rewrite Nat.eqb_refl in E.
Qed.
Lemma checked_rules_exact : forall rows q a,
  lookup_checked (checked_rules rows) q a = find_rule rows q a.
Proof.
  induction rows as [|r rows IH]; intros; [reflexivity|].
  unfold lookup_checked,checked_rules in *. cbn [map find find_rule].
  rewrite !n_eqb_nat. unfold rule_matches.
  now destruct ((rule_state r =? q) && (rule_symbol r =? a)).
Qed.

Definition driver_index := checked_rules (graph_rules native_assembly_only).
Definition move_test idx q a n b d :=
  match lookup_checked idx q a with
  | Some r => (rule_state r =? q) && (rule_symbol r =? a) && (rule_next_state r =? n) &&
              (rule_write_symbol r =? b) &&
              (if direction_eq_dec (rule_direction r) d then true else false)
  | _ => false
  end.
Lemma move_test_sound : forall q a n b d, move_test driver_index q a n b d = true ->
  aread q a = Some (GraphRule q a n b d).
Proof.
  intros q a n b d. unfold move_test, driver_index. rewrite checked_rules_exact.
  change (find_rule (graph_rules native_assembly_only) q a) with (aread q a).
  destruct (aread q a) as [[u v p w dd]|]; [|discriminate].
  cbn [rule_state rule_symbol rule_next_state rule_write_symbol rule_direction].
  intros H. repeat (apply andb_true_iff in H as [H ?]).
  repeat match goal with E : (_ =? _) = true |- _ => apply Nat.eqb_eq in E; subst end.
  destruct (direction_eq_dec dd d); [now subst|discriminate].
Qed.
