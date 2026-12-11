(* The proof of a driver pass is independent of the six field positions:
   a finite seeker reaches the given edge, a verified byte-window worker
   copies field bytes, the literal writer appends a suffix, and a left
   sweep returns to the given protected fence. *)
From Stdlib Require Import List Bool PeanoNat.
From CoreGraphRice Require Import Base GraphRewrite NativeLengthParser
  NativeUnaryCompare NativeTaggedCopy NativeRoundAssembler NativeRoundReentry NativeRoundWindows.
Import ListNotations.
Local Open Scope nat_scope.

#[local] Ltac go m t := eapply cursor_steps_trans with (b:=m); [t|].
#[local] Ltac norm := repeat (rewrite rev_app_distr || rewrite rev_involutive ||
  rewrite rev_repeat || rewrite <- app_assoc || cbn [rev app]).
#[local] Ltac ne := let E := fresh in intro E;
  repeat (apply app_eq_nil in E; destruct E as [_ E]); discriminate.

Lemma ar_edge_right : forall q n b l, arR q 0 n b ->
  arun (Cursor q l []) (Cursor n (b::l) []).
Proof.
  intros q n b l E. econstructor; [|constructor]. unfold cursor_step.
  cbn [cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_assembly_only) q 0) with (aread q 0).
  now rewrite E.
Qed.

Inductive literal_writer : nat -> nat -> list nat -> nat -> Prop :=
| literal_last : forall q next a, arL q 0 next a ->
    literal_writer q next [] a
| literal_cons : forall q k next a xs last,
    arR q 0 k a -> literal_writer k next xs last ->
    literal_writer q next (a::xs) last.

Lemma native_append_literals : forall q back more last l,
  l <> [] ->
  literal_writer q back more last ->
  arun (Cursor q l []) (L back (rev more++l) [last]).
Proof.
  intros q back more last l N W. revert l N.
  induction W as [q next a E|q k next a xs last E W IH]; intros l N.
  - now apply ar_append_at_edge.
  - cbn [rev]. rewrite <- app_assoc. cbn [app].
    eapply cursor_steps_trans; [eapply ar_edge_right; exact E|apply IH;discriminate].
Qed.

Lemma seek_right_same : forall q bytes l r,
  Forall (fun a => arR q a q a) bytes ->
  arun (Cursor q l (bytes++r)) (Cursor q (rev bytes++l) r).
Proof.
  intros. apply ar_right_forall. eapply cp_keep; [eassumption|].
  auto.
Qed.

Lemma rewind_left_same : forall q bytes l r,
  l <> [] -> Forall (fun a => arL q a q a) bytes ->
  arun (L q (rev bytes++l) r) (L q l (bytes++r)).
Proof.
  intros q bytes l r N X.
  rewrite <- (rev_involutive bytes) at 2.
  apply ar_left_forall; [exact N|now apply Forall_rev].
Qed.

Theorem native_literal_suffix_returns : forall q back next fence passed before more last old,
  Forall (fun a => arR q a q a) before ->
  literal_writer q back more last ->
  Forall (fun a => arL back a back a) (passed++before++more) ->
  arR back fence next fence ->
  arun (Cursor q (rev passed++fence::old) before)
      (Cursor next (fence::old) (passed++before++more++[last])).
Proof.
  intros q back next fence passed before more last old R W Lf E.
  go (Cursor q (rev before++rev passed++fence::old) []) ltac:(
    replace before with (before++[]) at 1 by apply app_nil_r; now apply seek_right_same).
  go (L back (rev more++rev before++rev passed++fence::old) [last]) ltac:(
    rewrite (app_assoc (rev before)) || idtac;
    apply native_append_literals; [ne|exact W]).
  replace (rev more++rev before++rev passed++fence::old)
    with (rev (passed++before++more)++fence::old) by (norm; reflexivity).
  go (L back (fence::old) ((passed++before++more)++[last]))
    ltac:(apply rewind_left_same; [discriminate|exact Lf]).
  repeat rewrite <- app_assoc.
  cbn [L C hd tl]. now apply ar_right.
Qed.

(* One runner of the real finite lookup job from its search position
   through its return position. It does not take a host-decoded value. *)
Theorem native_assembly_job_success : forall j opening closing arm destination
  fence old prefix bits gap out more last,
  In j jobs ->
  Forall (fun a => arR (job_control j) a (job_control j) a) prefix ->
  arR (job_control j) opening (job_control j+1) opening ->
  Forall (fun a => In a (job_copy j)) bits ->
  In closing (asm_job_rail j) ->
  Forall (fun a => In a (asm_job_rail j)) gap ->
  Forall (fun a => In a (asm_job_rail j)) out ->
  arR (job_control j+1) closing arm closing ->
  Forall (fun a => arR arm a arm a) (gap++out++bits) ->
  literal_writer arm (job_control j+3) more last ->
  Forall (fun a => arL (job_control j+3) a (job_control j+3) a)
    (prefix++opening::repeat (job_mark j) (length bits)++
      closing::(gap++out++bits)++more) ->
  arR (job_control j+3) fence destination fence ->
  arun (Cursor (job_control j) (fence::old)
          (prefix++opening::bits++closing::gap++out))
       (Cursor destination (fence::old)
          (prefix++opening::repeat (job_mark j) (length bits)++
            closing::gap++out++bits++more++[last])).
Proof.
  intros j opening closing arm destination fence old prefix bits gap out more last
    J S A B K G O Select Carry Lit Back Return.
  set (origin := rev prefix++fence::old).
  go (Cursor (job_control j) origin (opening::bits++closing::gap++out))
    ltac:(now apply seek_right_same).
  go (Cursor (job_control j+1) (opening::origin) (bits++closing::gap++out))
    ltac:(now apply ar_right).
  assert (OK : Forall (fun a => In a (asm_job_rail j)) (closing::gap))
    by now constructor.
  go (Cursor (job_control j+1) (repeat (job_mark j) (length bits)++opening::origin)
    (closing::gap++out++bits)) ltac:(
    change (arun (Cursor (job_control j+1) (opening::origin) (bits++(closing::gap)++out))
      (Cursor (job_control j+1) (repeat (job_mark j) (length bits)++opening::origin)
        ((closing::gap)++out++bits)));
    now apply native_concrete_assembly_window_copies).
  set (passed := prefix++opening::repeat (job_mark j) (length bits)++[closing]).
  go (Cursor arm (rev passed++fence::old) (gap++out++bits)) ltac:(
    replace (rev passed++fence::old) with
      (closing::repeat (job_mark j) (length bits)++opening::origin)
      by (unfold passed,origin;norm;reflexivity);
    now apply ar_right).
  pose proof (native_literal_suffix_returns arm (job_control j+3) destination fence passed (gap++out++bits)
    more last old Carry Lit) as F.
  unfold passed in F.
  repeat (rewrite <- app_assoc in F || cbn [app] in F).
  repeat (rewrite <- app_assoc in Back || cbn [app] in Back).
  norm. eapply F; eassumption.
Qed.
