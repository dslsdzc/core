(* Public bytes are parsed and assembled entirely by the native table,
   before its first actual lookup supplies the private round invariant. *)
From Stdlib Require Import List Bool PeanoNat ZArith.
From CoreGraphRice Require Import Base TM GraphRewrite GraphCompleteness Simulation
  NativeLengthParser NativeUnaryCompare NativeTaggedCopy NativeRuleLoop NativeSnapshotAction BinaryUniversal
  NativeRoundAssembler NativeRoundPlans NativeRoundFields NativeRoundFast NativeRoundMacro
  NativeTapeAssembly NativePublicBoot NativePublicBootProof NativeBootTransfers NativeBootPacking NativePublicFirstRound NativeBootHalt.
Import ListNotations.
Local Open Scope nat_scope.
Set Warnings "-abstract-large-number".

#[local] Ltac go m t := eapply cursor_steps_trans with (b:=m); [t|].
#[local] Ltac nf := repeat (rewrite rev_app_distr || rewrite rev_involutive ||
  rewrite <- app_assoc || cbn [rev app]).
#[local] Ltac rr := cbn [L C hd tl]; apply b_right,input_move_sound;vm_compute;reflexivity.
#[local] Ltac ll := apply b_left;[discriminate|apply input_move_sound;vm_compute;reflexivity].
Definition boot_old q count padding (rows data : list nat) long :=
  repeat 52 q ++ 45::repeat 6 count ++ 43::repeat 51 (length rows) ++
  header_mark padding long ++ repeat 53 (length data).
Definition boot_ledger q count padding rows data long origin :=
  40::rev (boot_old q count padding rows data long) ++42::origin.

Local Opaque native_public_input_interpreter.
Lemma boot_seek_right : forall q xs l r,
  Forall (fun a => bR q a q a) xs ->
  brun (Cursor q l (xs++r)) (Cursor q (rev xs++l) r).
Proof. exact (t_seek_same native_public_input_interpreter). Qed.

Definition boot_gate_cursor s rules older :=
  Cursor 6502 (0::29::12::rev (raw_rule_cells rules)++8::older) (payload_of s).

Lemma bank_to_initial_gate : forall q rules x old origin,
  on_rail old (without [40] assembly_alphabet) ->
  brun
    (Cursor 6404 (42::origin)
      (old++40::8::raw_rule_cells rules++12::29::41::payload_of (Snapshot q [] 0 x 1%Z)))
    (boot_gate_cursor (Snapshot q [] 0 x 1%Z) rules
       (40::rev old++42::origin)).
Proof.
  intros q rules x old origin Safe.
  set (s := Snapshot q [] 0 x 1%Z).
  set (data := payload_of s).
  set (rows := raw_rule_cells rules).
  set (older := 40::rev old++42::origin).
  set (prefix := 8::rows++[12]).
  assert (Walk : ar_test_walk input_index 6404 GoRight (without [40] assembly_alphabet) = true)
      by (vm_compute;reflexivity).
  go (Cursor 6404 (rev old++42::origin) (40::8::rows++12::29::41::data))
      ltac:(exact (boot_seek_right 6404 old (42::origin) (40::8::rows++12::29::41::data)
        (boot_check_right_walk _ _ _ Walk Safe))).
  go (Cursor 6500 older (prefix++29::41::data)) ltac:(unfold prefix;nf;rr).
  assert (P : on_rail prefix [8;6;7;12]).
  { unfold prefix,on_rail. constructor; [simpl;tauto|].
    apply Forall_app. split; [|constructor;[simpl;tauto|constructor]].
    eapply Forall_impl; [|apply tagged_values_src_ok].
    intros a A. apply src_two in A. destruct A as [-> | ->];simpl;tauto. }
  assert (Rails : ar_test_walk input_index 6500 GoRight [8;6;7;12] = true)
      by (vm_compute;reflexivity).
  go (Cursor 6500 (rev prefix++older) (29::41::data))
    ltac:(exact (boot_seek_right 6500 prefix older (29::41::data)
        (boot_check_right_walk _ _ _ Rails P))).
  go (Cursor 6501 (29::rev prefix++older) (41::data)) rr.
  go (Cursor 6502 (0::29::rev prefix++older) data) rr.

  unfold boot_gate_cursor.
  assert (Pfx : rev prefix++older = 12::rev rows++8::older).
  { unfold prefix. nf. reflexivity. }
  change (brun (Cursor 6502 (0::29::rev prefix++older) data)
    (Cursor 6502 (0::29::12::rev rows++8::older) data)).
  rewrite Pfx. exact (cursor_refl native_public_input_interpreter _).
Qed.

Lemma boot_gate_to_key : forall q rules x older,
  let s := Snapshot q [] 0 x 1%Z in
  brun (boot_gate_cursor s rules older) (boot_canonical_cursor s rules older).
Proof.
  intros q rules x older s. set (rows := raw_rule_cells rules).
  unfold boot_gate_cursor,boot_canonical_cursor. fold rows.
  unfold payload_of,snapshot_payload,s,tagged_nat.
  cbn [snap_state snap_head snap_left snap_right rev tagged_values flat_map].
  nf.
  destruct q; cbn [repeat app];
  match goal with |- ?rel {| cur_front := ?a::?rest |} _ =>
    change (brun (L 6502 (a::0::29::12::rev rows++8::older) rest)
                 (L 30 (0::29::12::rev rows++8::older) (a::rest))); ll end.
Qed.

Lemma bank_to_initial_key_cursor : forall q rules x old origin,
  on_rail old (without [40] assembly_alphabet) ->
  brun
    (Cursor 6404 (42::origin)
      (old++40::8::raw_rule_cells rules++12::29::41::payload_of (Snapshot q [] 0 x 1%Z)))
    (boot_canonical_cursor (Snapshot q [] 0 x 1%Z) rules
       (40::rev old++42::origin)).
Proof.
  intros. eapply cursor_steps_trans; [now apply bank_to_initial_gate|apply boot_gate_to_key].
Qed.

#[local] Ltac safe_field :=
  first [solve [apply Forall_nil] |assumption
    |solve [eapply rail_subset;[eassumption|vm_compute;reflexivity]]
    |solve [apply rail_repeat;vm_compute;tauto]
    |solve [apply Forall_app;split;safe_field]
    |solve [apply Forall_cons;[vm_compute;tauto|safe_field]]].
Lemma boot_old_rail : forall q k pad rows data long,
  on_rail (boot_old q k pad rows data long) (without [40] assembly_alphabet).
Proof.
  intros. unfold boot_old,header_mark,on_rail. destruct long;nf;safe_field.
Qed.

Definition public_boot_ledger p x :=
  boot_ledger (graph_start p) (length (graph_rules p)) (pred (length x))
    (raw_rule_cells (graph_rules p)) (tagged_values x)
    (match x with [] => false | _::_ => true end) (public_origin p).

Theorem public_boot_installs_exact_gate : forall p x,
  brun (Cursor 6000 [] (0::encode_binary_input p x))
    (boot_gate_cursor (Snapshot (graph_start p) [] 0 x 1%Z) (graph_rules p)
       (public_boot_ledger p x)).
Proof.
  intros p x.
  set (q := graph_start p). set (rules := graph_rules p).
  set (k := length rules). set (rows := raw_rule_cells rules).
  set (data := tagged_values x). set (origin := public_origin p).
  set (n := pred (length x)).
  set (long := match x with []=>false | _::_=>true end).
  set (stale := boot_old q k n rows data long).
  change (brun (Cursor 6000 [] (0::encode_binary_input p x))
    (boot_gate_cursor (Snapshot q [] 0 x 1%Z) rules
      (boot_ledger q k n rows data long origin))).
  assert (R : src_ok rows) by apply tagged_values_src_ok.
  assert (D : src_ok data) by apply tagged_values_src_ok.
  go (Cursor 6200 origin (public_assembly_source p x)) ltac:(apply native_public_marks_initial_sources).
  replace (public_assembly_source p x) with (source0 q k n rows data long).
  2:{ unfold public_assembly_source,source0,q_and_count,header_mark,n,long,data.
      fold q k rows. destruct x;cbn [public_header_tail length Nat.pred];nf;reflexivity. }
  go (Cursor 6300 origin (source1 q k n rows data long))
    ltac:(now apply public_rows_copied).
  go (Cursor 6400 origin (source2 q k n rows data long))
    ltac:(now apply public_start_copied).
  go (Cursor 6404 (42::origin) (source3 q k n rows data long))
    ltac:(now apply public_input_copied).
  assert (Shape : source3 q k n rows data long =
    stale++40::8::rows++12::29::41::payload_of (Snapshot q [] 0 x 1%Z)).
  { unfold source3,stale,boot_old,old_q,after_q,old_bank,old_x,bank_frame,state_frame.
    unfold payload_of,snapshot_payload,head_block,tagged_nat.
    cbn [snap_state snap_left snap_head snap_right rev tagged_values flat_map repeat].
    nf. fold data. reflexivity. }
  rewrite Shape. unfold boot_ledger. apply bank_to_initial_gate.
  apply boot_old_rail.
Qed.

Theorem public_boot_installs_exact_configuration : forall p x,
  brun (Cursor 6000 [] (0::encode_binary_input p x))
    (boot_canonical_cursor (Snapshot (graph_start p) [] 0 x 1%Z) (graph_rules p)
       (public_boot_ledger p x)).
Proof.
  intros. eapply cursor_steps_trans; [apply public_boot_installs_exact_gate|apply boot_gate_to_key].
Qed.

Theorem public_boot_installs_first_configuration : forall p x,
  exists older,
  brun (Cursor 6000 [] (0::encode_binary_input p x))
    (boot_canonical_cursor (Snapshot (graph_start p) [] 0 x 1%Z) (graph_rules p) older).
Proof. intros; eexists; apply public_boot_installs_exact_configuration. Qed.

Theorem public_input_enters_exact_round_invariant : forall p x,
  exists c, brun (Cursor 6000 [] (0::encode_binary_input p x)) c /\
    round_relation (graph_rules p) (public_boot_ledger p x)
      (Snapshot (graph_start p) [] 0 x 1%Z) c.
Proof.
  intros p x.
  pose proof (public_boot_installs_exact_configuration p x) as Ready.
  destruct (public_boot_selects_its_first_action (graph_start p) x (graph_rules p)
      (public_boot_ledger p x)) as (c & Path & R).
  exists c. split; [eapply cursor_steps_trans;eassumption|exact R].
Qed.

Theorem public_input_enters_verified_round_invariant : forall p x,
  exists older c,
  brun (Cursor 6000 [] (0::encode_binary_input p x)) c /\
    round_relation (graph_rules p) older (Snapshot (graph_start p) [] 0 x 1%Z) c.
Proof.
  intros p x.
  destruct (public_boot_installs_first_configuration p x) as [older Ready].
  destruct (public_boot_selects_its_first_action (graph_start p) x (graph_rules p) older)
    as (c & Path & R).
  exists older,c. split; [eapply cursor_steps_trans;eassumption|exact R].
Qed.

Theorem public_binary_input_halts_iff_original : forall p x,
  graph_halts_on native_public_input_interpreter (encode_binary_input p x) <->
  graph_halts_on p x.
Proof.
  intros p x.
  destruct (public_input_enters_verified_round_invariant p x) as (older & c & Start & Related).
  destruct (cursor_steps_native _ _ _ 1%Z Start eq_refl) as (z & Odd & Native).
  apply (public_boot_prefix_halt_equivalence p x older (Graph.encode_config (cursor_snapshot c z))).
  - unfold graph_initial. cbn [native_public_input_interpreter graph_start]. exact Native.
  - now exists c,z.
Qed.
