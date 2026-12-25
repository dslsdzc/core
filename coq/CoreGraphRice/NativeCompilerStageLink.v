(* Compose native passes without relying on a host-side tape transfer.
   At an actual exit, a one-cell left/right bounce enters a fresh state
   band. The two cells are rewritten with their original values; the
   complete cursor tape is preserved. *)
From Stdlib Require Import List Bool PeanoNat Lia.
From CoreGraphRice Require Import Base TM GraphRewrite GraphDecider NativeLengthParser
  NativeResultLink NativeClosedSpecialization NativeWitnessLink.
Import ListNotations.
Unset Implicit Arguments.
Local Open Scope nat_scope.

Definition stage_mid p exit := S (max (graph_sink p) exit).
Definition stage_offset p exit := S (stage_mid p exit).
Definition stage_bridge p exit heads fence next :=
  map (fun a => GraphRule exit a (stage_mid p exit) a GoLeft) heads ++
  [GraphRule (stage_mid p exit) fence (stage_offset p exit + graph_start next) fence GoRight].
Definition stage_link p exit heads fence next :=
  append_graph_rules p
    (stage_bridge p exit heads fence next ++ map (offset_rule (stage_offset p exit)) (graph_rules next)).

Lemma stage_next_lookup : forall p exit heads fence next q a,
  find_rule (graph_rules (stage_link p exit heads fence next)) (stage_offset p exit+q) a =
  option_map (offset_rule (stage_offset p exit)) (find_rule (graph_rules next) q a).
Proof.
  intros p exit heads fence next q a.
  assert (Low : controls_below p (stage_offset p exit)).
  { intros r I. pose proof (old_source_low p r I). unfold stage_offset,stage_mid. lia. }
  unfold stage_link,stage_bridge. cbn [append_graph_rules graph_rules].
  rewrite !lookup_rule_concat,producer_lookup_above by exact Low.
  rewrite bridge_no_other_control by (unfold stage_offset,stage_mid;lia).
  cbn [find_rule]. unfold rule_matches at 1. cbn [rule_state rule_symbol].
  assert (E : (stage_mid p exit =? stage_offset p exit+q) = false)
    by (apply Nat.eqb_neq;unfold stage_offset;lia).
  rewrite E. apply offset_lookup.
Qed.

Lemma stage_next_trace : forall p exit heads fence next a b,
  cursor_steps next a b ->
  cursor_steps (stage_link p exit heads fence next)
    (offset_cursor (stage_offset p exit) a) (offset_cursor (stage_offset p exit) b).
Proof.
  intros p exit heads fence next a b T. induction T as [a|a mid b Step T IH];[constructor|].
  eapply cursor_more;[|exact IH].
  unfold cursor_step,offset_cursor in *. cbn [cur_state cur_front cur_left].
  destruct (find_rule (graph_rules next) (cur_state a) (hd 0 (cur_front a)))
    as [r|] eqn:E;[|discriminate].
  rewrite stage_next_lookup,E. injection Step as <-.
  cbn [option_map]. unfold offset_rule. cbn [rule_direction rule_next_state rule_write_symbol].
  now destruct (rule_direction r).
Qed.

Lemma stage_bridge_exact : forall p exit heads fence next a l r,
  In a heads -> find_rule (graph_rules p) exit a = None ->
  cursor_steps (stage_link p exit heads fence next)
    (Cursor exit (fence::l) (a::r))
    (offset_cursor (stage_offset p exit) (Cursor (graph_start next) (fence::l) (a::r))).
Proof.
  intros p exit heads fence next a l r I E.
  eapply cursor_more with (d:=Cursor (stage_mid p exit) l (fence::a::r)).
  - unfold cursor_step,stage_link,stage_bridge. cbn [cur_state cur_left cur_front hd tl append_graph_rules graph_rules].
    rewrite !lookup_rule_concat,E,bridge_table_lookup by exact I. reflexivity.
  - econstructor;[|constructor].
    unfold cursor_step,stage_link,stage_bridge,offset_cursor.
    cbn [cur_state cur_front cur_left hd tl append_graph_rules graph_rules].
    rewrite !lookup_rule_concat,below_rules_none by
      (intros u U;pose proof (old_source_low _ _ U);unfold stage_mid;lia).
    rewrite bridge_no_other_control by (unfold stage_mid;lia).
    cbn [find_rule]. unfold rule_matches at 1. cbn [rule_state rule_symbol].
    now rewrite !Nat.eqb_refl.
Qed.

Theorem stage_link_executes_both : forall p exit heads fence next start a l r final,
  cursor_steps p start (Cursor exit (fence::l) (a::r)) ->
  In a heads -> find_rule (graph_rules p) exit a = None ->
  cursor_steps next (Cursor (graph_start next) (fence::l) (a::r)) final ->
  cursor_steps (stage_link p exit heads fence next) start
    (offset_cursor (stage_offset p exit) final).
Proof.
  intros p exit heads fence next start a l r final T I E U.
  eapply cursor_steps_trans with (b:=Cursor exit (fence::l) (a::r)); [unfold stage_link; exact (append_cursor_steps p _ _ _ T)|].
  eapply cursor_steps_trans; [exact (stage_bridge_exact p exit heads fence next a l r I E)|].
  now apply stage_next_trace.
Qed.

Lemma stage_exit_ignores_low_producer : forall p exit heads fence next q a,
  find_rule (graph_rules next) q a = None ->
  find_rule (graph_rules (stage_link p exit heads fence next)) (stage_offset p exit+q) a = None.
Proof. intros. now rewrite stage_next_lookup,H. Qed.

Lemma stage_link_executes_nonempty : forall p exit heads fence next start l tape final,
  tape <> [] -> In (hd 0 tape) heads -> find_rule (graph_rules p) exit (hd 0 tape) = None ->
  cursor_steps p start (Cursor exit (fence::l) tape) ->
  cursor_steps next (Cursor (graph_start next) (fence::l) tape) final ->
  cursor_steps (stage_link p exit heads fence next) start
    (offset_cursor (stage_offset p exit) final).
Proof.
  intros p exit heads fence next start l [|a r] final N I E T U;[contradiction|].
  exact (stage_link_executes_both p exit heads fence next start a l r final T I E U).
Qed.

Lemma stage_link_shifted_exit : forall p exit heads fence next q a,
  find_rule (graph_rules next) q a = None ->
  find_rule (graph_rules (stage_link p exit heads fence next)) (stage_offset p exit+q) a = None.
Proof. exact stage_exit_ignores_low_producer. Qed.
