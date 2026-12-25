(* Append a compile-time literal to the true right edge and return to the
   same tape fence. Finite, arbitrarily long precompiled constants (entry
   state, base rows, final input-length terminator) share this implementation. *)
From Stdlib Require Import List Bool PeanoNat Lia.
From CoreGraphRice Require Import Base TM GraphRewrite GraphDecider NativeLengthParser
  NativeTapeAssembly NativeTaggedCopy NativeProgramRowEmitter NativeClosedSpecialization.
Import ListNotations.
Unset Implicit Arguments.
Local Open Scope nat_scope.

Definition code_suffix_back (xs : list nat) := S (length xs).
Definition code_suffix_exit (xs : list nat) := S (code_suffix_back xs).
Definition code_suffix_rules alphabet fence xs :=
  copy_walk 0 GoRight alphabet ++
  row_write_literal 0 (code_suffix_back xs) xs ++
  copy_walk (code_suffix_back xs) GoLeft alphabet ++
  [GraphRule (code_suffix_back xs) fence (code_suffix_exit xs) fence GoRight].
Definition code_suffix_machine alphabet fence xs :=
  GraphProgram 0 (code_suffix_rules alphabet fence xs).

Lemma copy_walk_key : forall q a alphabet dir,
  In a alphabet -> find_rule (copy_walk q dir alphabet) q a = Some (GraphRule q a q a dir).
Proof.
  intros q a alphabet dir. induction alphabet as [|b alphabet IH];intro I;[contradiction|].
  cbn [copy_walk map find_rule]. unfold rule_matches at 1. cbn [rule_state rule_symbol].
  rewrite Nat.eqb_refl. cbn [andb].
  destruct (b=?a) eqn:E.
  - apply Nat.eqb_eq in E. now subst.
  - apply IH. destruct I as [I|I];[apply Nat.eqb_neq in E;contradiction|exact I].
Qed.
Lemma copy_walk_off_control : forall q other a alphabet dir,
  q<>other -> find_rule (copy_walk q dir alphabet) other a = None.
Proof.
  intros q other a alphabet dir N. induction alphabet; [reflexivity|].
  cbn [copy_walk map find_rule]. unfold rule_matches at 1. cbn [rule_state rule_symbol].
  assert (E : (q=?other)=false) by now apply Nat.eqb_neq.
  now rewrite E.
Qed.
Lemma copy_walk_off_symbol : forall q other a alphabet dir,
  ~In a alphabet -> find_rule (copy_walk q dir alphabet) other a = None.
Proof.
  intros q other a alphabet dir N.
  destruct (find_rule _ _ _) as [r|] eqn:E;[|reflexivity].
  apply lookup_rule_found in E as [I M]. unfold copy_walk in I.
  apply in_map_iff in I as (b & <- & B). unfold rule_matches in M.
  apply andb_true_iff in M as [_ M]. cbn [rule_symbol] in M.
  apply Nat.eqb_eq in M. subst b. contradiction.
Qed.
Lemma literal_row_source_range : forall q final xs r,
  In r (row_write_literal q final xs) -> q <= rule_state r < q+length xs.
Proof.
  intros q final xs. revert q. induction xs as [|a xs IH];intros q r I;[contradiction|].
  destruct xs as [|b xs].
  - cbn [row_write_literal In] in I. destruct I as [<-|[]]. cbn [rule_state length]. lia.
  - cbn [row_write_literal In] in I. destruct I as [<-|I].
    + cbn [rule_state length]. lia.
    + pose proof (IH _ _ I). cbn [length] in *. lia.
Qed.
Lemma literal_row_read_blank : forall q final xs r,
  In r (row_write_literal q final xs) -> rule_symbol r=0.
Proof.
  intros q final xs. revert q. induction xs as [|a xs IH]; intros q r I; [contradiction|].
  destruct xs as [|b xs]; cbn [row_write_literal In] in I.
  - destruct I as [<-|[]]. reflexivity.
  - destruct I as [<-|I]; [reflexivity|now apply IH in I].
Qed.
Lemma literal_row_lookup : forall q finish xs r,
  In r (row_write_literal q finish xs) ->
  find_rule (row_write_literal q finish xs) (rule_state r) (rule_symbol r) = Some r.
Proof.
  intros q finish xs. revert q. induction xs as [|a xs IH]; intros q r I;[contradiction|].
  destruct xs as [|b xs]; cbn [row_write_literal In] in I.
  - destruct I as [<-|[]]. cbn [row_write_literal find_rule].
    unfold rule_matches. cbn [rule_state rule_symbol]. now rewrite Nat.eqb_refl.
  - destruct I as [<-|I].
    + cbn [row_write_literal find_rule]. unfold rule_matches at 1.
      cbn [rule_state rule_symbol]. now rewrite Nat.eqb_refl.
    + pose proof (literal_row_source_range (S q) finish (b::xs) r I) as Q.
      cbn [row_write_literal find_rule]. unfold rule_matches at 1. cbn [rule_state rule_symbol].
      assert (N : (q=?rule_state r)=false) by (apply Nat.eqb_neq;lia).
      rewrite N. now apply IH.
Qed.

Lemma code_suffix_writer : forall q back more last m,
  (forall r, In r (row_write_literal q back (more++[last])) ->
    t_lookup m (rule_state r) (rule_symbol r) = Some r) ->
  t_literal_writer m q back more last.
Proof.
  intros q back more. revert q. induction more as [|a more IH]; intros q last m H.
  - apply t_literal_last. apply (H (GraphRule q 0 back last GoLeft)). now left.
  - apply t_literal_cons with (k:=S q).
    + apply (H (GraphRule q 0 (S q) a GoRight)).
      cbn [app]. now destruct (more++[last]) eqn:E;[apply app_eq_nil in E as [_ E];discriminate|left].
    + apply IH. intros r I. apply H. cbn [app].
      destruct (more++[last]) eqn:E; [apply app_eq_nil in E as [_ E];discriminate|now right].
Qed.

Theorem code_suffix_appends : forall alphabet fence xs old before,
  ~In 0 alphabet -> ~In fence alphabet ->
  Forall (fun a => In a alphabet) before ->
  Forall (fun a => In a alphabet) xs ->
  forall last,
  cursor_steps (code_suffix_machine alphabet fence (xs++[last]))
    (Cursor 0 (fence::old) before)
    (Cursor (code_suffix_exit (xs++[last])) (fence::old) (before++xs++[last])).
Proof.
  intros alphabet fence xs old before NoZero NoFence Buf New last.
  set (body := xs++[last]).
  set (back := code_suffix_back body).
  set (m := code_suffix_machine alphabet fence body).
  assert (W : t_literal_writer m 0 back xs last).
  { apply code_suffix_writer. intros r I. fold body in I.
    unfold t_lookup,m,code_suffix_machine,code_suffix_rules. cbn [graph_rules].
    rewrite lookup_rule_concat.
    rewrite (literal_row_read_blank _ _ _ _ I),copy_walk_off_symbol by exact NoZero.
    rewrite lookup_rule_concat.
    pose proof (literal_row_lookup _ _ _ _ I) as E.
    rewrite (literal_row_read_blank _ _ _ _ I) in E. fold back. now rewrite E. }
  assert (F : Forall (fun a => tR m 0 a 0 a) before).
  { eapply Forall_impl; [|exact Buf]. intros a A. unfold tR,t_lookup,m,code_suffix_machine,code_suffix_rules.
    cbn [graph_rules]. rewrite lookup_rule_concat. now rewrite copy_walk_key by exact A. }
  assert (BL : forall a, find_rule (row_write_literal 0 back body) back a = None).
  { intro a. apply below_rules_none. intros r I. pose proof (literal_row_source_range _ _ _ _ I).
    unfold back,code_suffix_back. lia. }
  assert (R : Forall (fun a => tL m back a back a) (before++xs)).
  { assert (G : Forall (fun a => In a alphabet) (before++xs)) by (apply Forall_app;now split); eapply Forall_impl; [|exact G]. intros a A.
    unfold tL,t_lookup,m,code_suffix_machine,code_suffix_rules. cbn [graph_rules].
    rewrite !lookup_rule_concat,copy_walk_off_control,BL by (unfold back,code_suffix_back;lia).
    now rewrite copy_walk_key by exact A. }
  assert (End : tR m back fence (code_suffix_exit body) fence).
  { unfold tR,t_lookup,m,code_suffix_machine,code_suffix_rules. cbn [graph_rules].
    rewrite !lookup_rule_concat,copy_walk_off_control,BL,copy_walk_off_symbol
      by (assumption || unfold back,code_suffix_back;lia).
    cbn [find_rule]. unfold rule_matches. cbn [rule_state rule_symbol]. now rewrite !Nat.eqb_refl. }
  exact (t_suffix_returns m 0 back (code_suffix_exit body) fence [] before xs last old F W R End).
Qed.

Lemma code_suffix_exit_no_rule : forall alphabet fence xs a,
  find_rule (graph_rules (code_suffix_machine alphabet fence xs)) (code_suffix_exit xs) a = None.
Proof.
  intros. unfold code_suffix_machine,code_suffix_rules. cbn [graph_rules].
  rewrite !lookup_rule_concat,!copy_walk_off_control by (unfold code_suffix_exit,code_suffix_back;lia).
  rewrite (below_rules_none (row_write_literal 0 (code_suffix_back xs) xs)) by
    (intros r I;pose proof (literal_row_source_range _ _ _ _ I);unfold code_suffix_exit,code_suffix_back;lia).
  cbn [find_rule]. unfold rule_matches. cbn [rule_state rule_symbol].
  assert (N : (code_suffix_back xs =? code_suffix_exit xs) = false)
    by (apply Nat.eqb_neq;unfold code_suffix_exit;lia).
  now rewrite N.
Qed.
