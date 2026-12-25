(* A deterministic interpreter may implement one source transition by a
   positive number of graph steps. This rule is constructive and derives
   reflection of halting; it rules out a target stopping in a live round.
   It does not assert that any particular tape assembler meets the rule. *)
From Stdlib Require Import Lia Arith.Wf_nat.
From CoreGraphRice Require Import GraphRewrite NativeLengthParser.

Section ExactPaths.
Context {A : Type} (step : A -> option A).

Inductive exact_path : nat -> A -> A -> Prop :=
| exact_refl : forall x, exact_path 0 x x
| exact_more : forall n x y z, step x = Some y ->
    exact_path n y z -> exact_path (S n) x z.

Lemma exact_path_join : forall n m a b c,
  exact_path n a b -> exact_path m b c -> exact_path (n+m) a c.
Proof.
  intros n m a b c T U. induction T; [exact U|].
  cbn. econstructor; eauto.
Qed.

(* In a deterministic machine an actually halted path cannot end inside
   a prefix that still has a next transition. *)
Lemma exact_path_cancel_to_stop : forall k a b,
  exact_path k a b -> forall n z,
  exact_path n a z -> step z = None ->
  exists rest, n = k+rest /\ exact_path rest b z.
Proof.
  intros k a b P. induction P as [a|k a b c First Tail IH]; intros n z T Stop.
  - exists n. now split.
  - inversion T as [x|j x y w Other Rest]; subst.
    + congruence.
    + assert (E : b = y) by congruence. subst y.
      destruct (IH _ _ Rest Stop) as (r & Eq & R).
      exists r. split; [simpl; lia|exact R].
Qed.

Lemma exact_terminal_unique : forall n a b, exact_path n a b ->
  step b = None -> forall m c, exact_path m a c -> step c = None -> b = c.
Proof.
  intros n a b P B m c Q C.
  destruct (exact_path_cancel_to_stop _ _ _ P _ _ Q C) as (rest & _ & Path).
  inversion Path; subst; [reflexivity|congruence].
Qed.

End ExactPaths.

Section MacroRule.
Context {A B : Type} (source : A -> option A) (target : B -> option B).
Context (rep : A -> B -> Prop) (output : A -> B -> Prop).

Hypothesis positive_round : forall a b t,
  rep a t -> source a = Some b ->
  exists n u, exact_path target (S n) t u /\ rep b u.
Hypothesis terminal_round : forall a t, rep a t -> source a = None ->
  exists n u, exact_path target n t u /\ target u = None /\ output a u.

Theorem positive_macro_forward : forall n a final t,
  exact_path source n a final -> source final = None -> rep a t ->
  exists m u, exact_path target m t u /\ target u = None /\ output final u.
Proof.
  intros n a final t Path. revert t.
  induction Path as [a|n a b c First Tail IH]; intros t Stop R.
  - now apply terminal_round.
  - destruct (positive_round _ _ _ R First) as (k & u & P & RU).
    destruct (IH u Stop RU) as (m & w & W & Halt & Out).
    exists (S k+m), w. split; [eapply exact_path_join; eassumption|now split].
Qed.

Theorem positive_macro_reflects_halt : forall n t u,
  exact_path target n t u -> target u = None -> forall a, rep a t ->
  exists m final, exact_path source m a final /\ source final = None /\ output final u.
Proof.
  induction n using lt_wf_ind.
  intros t u Path Stop a R.
  destruct (source a) as [b|] eqn:Step.
  - destruct (positive_round _ _ _ R Step) as (k & v & P & RV).
    destruct (exact_path_cancel_to_stop _ _ _ _ P _ _ Path Stop) as (rem & Eq & Rest).
    assert (D : rem < n) by lia.
    destruct (H rem D _ _ Rest Stop _ RV) as (m & final & Run & Halt & Out).
    exists (S m), final. split; [econstructor; eassumption|now split].
  - destruct (terminal_round _ _ R Step) as (k & v & P & Halt & Out).
    assert (E : v = u) by (eapply exact_terminal_unique; eassumption).
    exists 0, a. subst v. split; [constructor|now split].
Qed.

Corollary positive_macro_no_false_halt : forall a t,
  rep a t ->
  (forall n s, exact_path source n a s -> source s <> None) ->
  forall n u, exact_path target n t u -> target u <> None.
Proof.
  intros a t R Live n u Run Stop.
  destruct (positive_macro_reflects_halt _ _ _ Run Stop _ R) as (m & s & Path & Halt & _).
  exact (Live m s Path Halt).
Qed.
End MacroRule.

Lemma exact_graph_cursor_paths : forall p a b,
  cursor_steps p a b <-> exists n, exact_path (cursor_step p) n a b.
Proof.
  intros p a b. split.
  - intro T. induction T as [c|c d e Step Tail [n P]].
    + exists 0. constructor.
    + exists (S n). eapply exact_more; eassumption.
  - intros [n T]. induction T; [constructor|]. eapply cursor_more; eassumption.
Qed.
