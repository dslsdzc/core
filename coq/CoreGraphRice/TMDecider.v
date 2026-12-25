(* Route 3: decidability means execution by a concrete finite machine.
   The encoding is explicit: neither arbitrary Coq functions nor a
   Church–Turing axiom are being used as deciders. *)
From Stdlib Require Import Bool Vector.
From Undecidability Require Import TM.TM Shared.Libs.PSL.FiniteTypes.FinTypesDef.

Section ExplicitDeciders.
  Context {alphabet : finType} {tapes : nat}.
  Local Abbreviation Machine := (TM alphabet tapes).
  Local Abbreviation Tapes := (Vector.t (tape alphabet) tapes).

  Definition tm_decides {X : Type} (encode : X -> Tapes)
      (m : Machine) (accept : state m -> bool) (x : X) (p : X -> Prop) : Prop :=
    exists q t, eval m (start m) (encode x) q t /\ (accept q = true <-> p x).

  Definition TMDecider {X : Type} (encode : X -> Tapes) (p : X -> Prop) : Prop :=
    exists (m : Machine) (accept : state m -> bool),
      forall x, tm_decides encode m accept x p.

  (* Keep the configuration at a former accepting halt in a loop.  Former
     rejecting halts are the only halts of the new machine. *)
  Definition reject_to_halt (m : Machine) (accept : state m -> bool) : Machine :=
    @Build_TM alphabet tapes (state m)
      (fun '(q, symbols) =>
         if halt m q then (q, Vector.const (None, Nmove) tapes)
         else trans m (q, symbols))
      (start m) (fun q => halt m q && negb (accept q)).

  Lemma reject_to_halt_sink (m : Machine) (accept : state m -> bool) :
    forall q t r u,
      eval (reject_to_halt m accept) q t r u ->
      halt m q = true -> accept q = true -> False.
  Proof.
    intros q t r u H.
    induction H as [q t Hhalt | q t q' a r u Hhalt Hstep Hrun IH];
      intros Ehalt Eaccept.
    - change (halt m q && negb (accept q) = true) in Hhalt.
      rewrite Ehalt, Eaccept in Hhalt. discriminate.
    - simpl in Hstep. rewrite Ehalt in Hstep. inversion Hstep; subst.
      exact (IH Ehalt Eaccept).
  Qed.

  Lemma reject_to_halt_sound (m : Machine) (accept : state m -> bool) :
    forall q t r u, eval (reject_to_halt m accept) q t r u ->
      eval m q t r u /\ accept r = false.
  Proof.
    intros q t r u H.
    induction H as [q t Hhalt | q t q' a r u Hhalt Hstep Hrun IH].
    - change (halt m q && negb (accept q) = true) in Hhalt.
      apply andb_true_iff in Hhalt as [Hhalt Hreject].
      apply negb_true_iff in Hreject. split; [constructor |]; assumption.
    - simpl in Hstep, Hhalt.
      destruct (halt m q) eqn:E.
      + destruct (accept q) eqn:A; [|discriminate Hhalt].
        inversion Hstep; subst.
        exfalso. eapply reject_to_halt_sink; eassumption.
      + destruct IH as [Heval Hreject].
        split; [econstructor; eassumption | exact Hreject].
  Qed.

  Lemma reject_to_halt_complete (m : Machine) (accept : state m -> bool) :
    forall q t r u, eval m q t r u -> accept r = false ->
      eval (reject_to_halt m accept) q t r u.
  Proof.
    intros q t r u H.
    induction H as [q t Hhalt | q t q' a r u Hhalt Hstep Hrun IH];
      intro Hreject.
    - constructor. change (halt m q && negb (accept q) = true).
      now rewrite Hhalt, Hreject.
    - econstructor.
      + change (halt m q && negb (accept q) = false). now rewrite Hhalt.
      + simpl. now rewrite Hhalt, Hstep.
      + now apply IH.
  Qed.

  Lemma tm_eval_deterministic (m : Machine) :
    forall q t r u, eval m q t r u ->
    forall r' u', eval m q t r' u' -> r = r' /\ u = u'.
  Proof.
    intros q t r u H. induction H as [q t Hhalt | q t q' a r u Hhalt Hstep Hrun IH];
      intros r' u' E; inversion E; subst; try congruence.
    - split; reflexivity.
    - match goal with
      | Hstep' : trans m (q, Vector.map current t) = _ |- _ =>
          rewrite Hstep in Hstep'; inversion Hstep'; subst
      end.
      eauto.
  Qed.

  (* This is self-halting, not a claim that an arbitrary translation into
     another encoding is machine-computable.  For the usual concrete machine
     encoding it is the diagonal subproblem of general halting. *)
  Definition self_halts (encode : Machine -> Tapes) (m : Machine) : Prop :=
    HaltsTM m (encode m).

  Theorem tm_self_halting_undecidable (encode : Machine -> Tapes) :
    ~ TMDecider encode (self_halts encode).
  Proof.
    intros [m [accept Hdec]].
    pose (d := reject_to_halt m accept).
    destruct (Hdec d) as [q [t [Hrun Hcorrect]]].
    change (eval m (start m) (encode d) q t) in Hrun.
    destruct (accept q) eqn:A.
    - destruct (proj1 Hcorrect eq_refl) as [r [u Hr]].
      apply reject_to_halt_sound in Hr as [Hr F].
      destruct (tm_eval_deterministic m _ _ _ _ Hrun _ _ Hr) as [<- _].
      congruence.
    - assert (HaltD : self_halts encode d).
      { exists q, t. now apply reject_to_halt_complete. }
      discriminate (proj2 Hcorrect HaltD).
  Qed.
  (* Input format for HALT.  A self query is an explicit code convention:
     the query tape is also the machine's input.  Ordinary machine/input
     queries remain available.  No implicit pairing/preprocessor is assumed. *)
  Inductive halt_query :=
  | SelfInput (m : Machine)
  | WithInput (m : Machine) (t : Tapes).

  Definition HALT (encode : halt_query -> Tapes) (query : halt_query) : Prop :=
    match query with
    | SelfInput m => HaltsTM m (encode (SelfInput m))
    | WithInput m t => HaltsTM m t
    end.

  Theorem tm_halting_undecidable (encode : halt_query -> Tapes) :
    ~ TMDecider encode (HALT encode).
  Proof.
    intros [m [accept H]].
    apply (tm_self_halting_undecidable (fun m => encode (SelfInput m))).
    exists m, accept. intros x. exact (H (SelfInput x)).
  Qed.
End ExplicitDeciders.
