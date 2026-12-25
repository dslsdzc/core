(* A real output continuation for the public graph interpreter. The old
   tape stays as padding; the public frame begins at the leftmost cell.
   Values are copied backwards so the original left/head/right order is
   preserved, including zero cells. 61 marks consumed source cells, 62
   marks the source boundary, and 63 is the current left output frontier. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphRewrite GraphCompleteness
  Simulation NativeLengthParser NativeUnaryCompare NativeTaggedCopy
  NativeRoundAssembler NativeTapeAssembly NativeBinaryIO NativeResultLink
  NativeLookupReturn NativeSnapshotAction NativeRoundMacro NativeBootLink
  NativePublicBoot NativePublicBootProof NativeBootPacking NativeRoundFields
  BinaryUniversal StrictBinaryOutput NativeResultFraming.
Import ListNotations.
Local Open Scope nat_scope.
Set Warnings "-abstract-large-number".

From CoreGraphRice Require Export NativeOutputTransport.

#[local] Ltac go m t := eapply cursor_steps_trans with (b:=m); [t|].
#[local] Ltac nf := repeat (rewrite rev_app_distr || rewrite rev_involutive || rewrite rev_repeat ||
  rewrite <- app_assoc || cbn [rev app]).
#[local] Ltac nf_in H := repeat (rewrite rev_app_distr in H || rewrite rev_involutive in H || rewrite rev_repeat in H || rewrite <- app_assoc in H || cbn [rev app] in H).
#[local] Ltac rr := apply (t_right delivery_machine); vm_compute;reflexivity.
#[local] Ltac ll := apply output_left_any; vm_compute;reflexivity.
#[local] Ltac case_in H := vm_compute in H; repeat (destruct H as [<-|H]; [vm_compute;reflexivity|]); contradiction.

Definition output_prefix (s : snapshot) guard :=
  8::rev (tagged_nat (snap_state s))++8::guard.
Definition output_values (s : snapshot) := tape_output s.
Lemma recover_final_payload : forall s guard tail,
  origin_crosses guard ->
  outrun
    (Cursor 4910 (guard++[2]) (return_frame s tail None))
    (L 6605
      (rev (tagged_values (output_values s))++output_prefix s guard++[2;63])
      (62::rev tail++[32])).
Proof.
  intros [q l h r z] guard tail Safe.
  set (key := tagged_nat q).
  set (before := tagged_values (rev l)++repeat 6 h).
  set (after := tagged_values r).
  set (carry := rev tail++[32]).
  set (out := tagged_values (output_values (Snapshot q l h r z))).
  assert (O : out = before++7::after).
  { unfold out,before,after,output_values,tape_output. cbn [snap_left snap_head snap_right].
    unfold tagged_values. rewrite flat_map_app. cbn [flat_map]. unfold tagged_nat. nf. reflexivity. }
  assert (K : tags_ok key).
  { unfold key;apply tagged_nat_bits. }
  assert (B : tags_ok before).
  { apply Forall_app. split; [apply tagged_bits|]. apply rail_repeat; simpl;tauto. }
  assert (A : tags_ok after) by apply tagged_bits.
  assert (F : tags_ok out) by apply tagged_bits.
  replace (return_frame (Snapshot q l h r z) tail None)
    with (8::key++8::before++17::after++9::carry).
  2:{ unfold return_frame,payload_of,snapshot_payload,head_block,key,before,after,carry.
      cbn [snap_state snap_left snap_head snap_right]. nf. reflexivity. }
  go (Cursor 6600 (8::guard++[2]) (key++8::before++17::after++9::carry)) rr.
  go (Cursor 6600 (rev key++8::guard++[2]) (8::before++17::after++9::carry))
      ltac:(now apply output_tag_sweep; [left|]).
  go (Cursor 6601 (8::rev key++8::guard++[2]) (before++17::after++9::carry)) rr.
  go (Cursor 6601 (rev before++8::rev key++8::guard++[2]) (17::after++9::carry))
      ltac:(now apply output_tag_sweep; [right|]).
  go (Cursor 6601 (7::rev before++8::rev key++8::guard++[2]) (after++9::carry)) rr.
  go (Cursor 6601 (rev after++7::rev before++8::rev key++8::guard++[2]) (9::carry))
      ltac:(now apply output_tag_sweep; [right|]).
  set (rail := rev out++8::rev key++8::guard).
  assert (Rail : origin_crosses rail).
  { unfold rail. apply Forall_app. split; [apply tags_origin,Forall_rev;exact F|].
    constructor; [vm_compute;tauto|]. apply Forall_app. split;[apply tags_origin,Forall_rev;exact K|].
    constructor; [vm_compute;tauto|exact Safe]. }
  go (L 6602 (rail++[2]) (62::carry)) ltac:(
    unfold rail; rewrite O; nf;
    change (outrun (L 6601 (9::rev after++7::rev before++8::rev key++8::guard++[2]) carry)
                   (L 6602 (rev after++7::rev before++8::rev key++8::guard++[2]) (62::carry))); ll).
  go (L 6602 [2] (rev rail++62::carry)) ltac:(
    apply out_rewind; eapply Forall_impl; [|exact Rail]; intros a H;case_in H).
  go (L 6603 [] (2::rev rail++62::carry)) ll.
  go (Cursor 6604 [63] (2::rev rail++62::carry)) rr.
  assert (Rail2 : crosses (2::rev rail)).
  { constructor; [vm_compute;tauto|]. apply Forall_rev. now apply rail_to_cross. }
  go (Cursor 6604 (rail++[2;63]) (62::carry)) ltac:(
    pose proof (output_rail_sweep 6604 (2::rev rail) [63] (62::carry)
      (or_introl eq_refl) Rail2) as T; nf_in T;exact T).
  unfold rail,output_prefix;fold key out carry; nf.
  match goal with |- ?rel (Cursor _ ?xs (62::?rs)) _ =>
    change (outrun (L 6604 (62::xs) rs) (L 6605 xs (62::rs))); ll end.
Qed.

Lemma park_at_public_origin : forall bits gap rs,
  bits_ok bits -> bits <> [] -> crosses gap ->
  outrun (L 6610 (gap++2::rev bits++[63]) rs)
         (Cursor public_output_yield [] (0::bits++2::rev gap++rs)).
Proof.
  intros bits gap rs B N G.
  set (rail := gap++2::rev bits).
  assert (Cross : crosses rail).
  { unfold rail. apply Forall_app. split; [exact G|].
    constructor; [vm_compute;tauto|apply Forall_rev;now apply bits_cross]. }
  replace (gap++2::rev bits++[63]) with (rail++[63]) by (unfold rail;nf;reflexivity).
  go (L 6610 [63] (rev rail++rs)) ltac:(
    apply out_rewind; eapply Forall_impl; [|exact Cross]; intros a H;case_in H).
  unfold rail; nf.
  go (Cursor 6611 [0] (bits++2::rev gap++rs)) rr.
  destruct bits as [|a bits]; [contradiction|].
  inversion B as [|? ? A _]; subst.
  change (outrun (L 6611 (a::[0]) (bits++2::rev gap++rs))
      (L public_output_yield [0] (a::bits++2::rev gap++rs))).
  apply output_left_any. destruct A as [<-|[<-|[]]];vm_compute;reflexivity.
Qed.

Theorem delivery_materializes_retained_values : forall s guard trail,
  origin_crosses guard ->
  exists tail, outrun (Cursor 4910 (guard++[2]) (return_frame s trail None))
    (Cursor public_output_yield [] (0::runtime_result_tape (tape_output s) tail)).
Proof.
  intros s guard trail Safe.
  set (bytes := tagged_values (tape_output s)).
  set (gap := output_prefix s guard).
  set (rest := 62::rev trail++[32]).
  assert (G : crosses gap).
  { apply rail_to_cross. unfold gap,output_prefix.
    constructor; [vm_compute;tauto|]. apply Forall_app. split.
    - apply tags_origin,Forall_rev. apply tagged_nat_bits.
    - constructor; [vm_compute;tauto|exact Safe]. }
  assert (Ends : crosses (gap++[2])).
  { apply Forall_app. split; [exact G|]. constructor; [vm_compute;tauto|constructor]. }
  assert (Tagged : tags_ok (rev bytes)) by (apply Forall_rev,tagged_bits).
  assert (Bits : bits_ok (wire_nats (tape_output s))).
  { rewrite <- tag_to_wire. apply bits_map. }
  assert (Nonempty : wire_nats (tape_output s) <> []).
  { unfold tape_output. rewrite wire_nats_cat. intro E. apply app_eq_nil in E as [_ E].
    change (wire_nat (snap_head s) ++ wire_nats (snap_right s) = []) in E.
    apply app_eq_nil in E as [E _]. unfold wire_nat in E.
    apply app_eq_nil in E as [_ E]. discriminate. }
  set (rem := repeat 61 (length (rev bytes))++rest).
  set (below := rev (tagged_nat (snap_state s))++8::guard).
  assert (Below : crosses below) by (unfold gap,output_prefix in G; inversion G; assumption).
  exists (rev below++8::rem).
  go (L 6605 (rev bytes++gap++[2;63]) rest) ltac:(now apply recover_final_payload).
  pose proof (copy_output_bytes (rev bytes) (gap++[2]) [] rest Tagged Ends (Forall_nil _)) as T.
  assert (Map : map bit_of_tag (rev bytes) = rev (wire_nats (tape_output s))).
  { rewrite map_rev. unfold bytes. now rewrite tag_to_wire. }
  rewrite Map in T. nf_in T.
  eapply cursor_steps_trans; [exact T|].
  go (L 6610 (below++2::rev (wire_nats (tape_output s))++[63]) (8::rem)) ltac:(
    unfold gap, output_prefix; fold below; apply output_left_any;vm_compute;reflexivity).
  unfold runtime_result_tape. nf.
  apply park_at_public_origin;assumption.
Qed.
