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
  BinaryUniversal StrictBinaryOutput.
Import ListNotations.
Local Open Scope nat_scope.
Set Warnings "-abstract-large-number".

Definition output_cross := [0;1;2;3;4;5] ++ assembly_alphabet.
Definition public_output_yield := 6612.
Definition public_output_framer_base := 6700.
Definition output_delivery_rules :=
  [GraphRule 4910 8 6600 8 GoRight;
   GraphRule 6600 8 6601 8 GoRight;
   GraphRule 6601 17 6601 7 GoRight;
   GraphRule 6601 9 6602 62 GoLeft;
   GraphRule 6602 2 6603 2 GoLeft;
   GraphRule 6603 0 6604 63 GoRight;
   GraphRule 6604 62 6605 62 GoLeft;
   GraphRule 6605 6 6606 61 GoLeft;
   GraphRule 6605 7 6607 61 GoLeft;
   GraphRule 6605 8 6610 8 GoLeft;
   GraphRule 6606 63 6608 1 GoLeft;
   GraphRule 6607 63 6608 0 GoLeft;
   GraphRule 6608 0 6609 63 GoRight;
   GraphRule 6609 61 6605 61 GoLeft;
   GraphRule 6610 63 6611 0 GoRight;
   GraphRule 6611 0 public_output_yield 0 GoLeft;
   GraphRule 6611 1 public_output_yield 1 GoLeft]
  ++ copy_walk 6600 GoRight [6;7]
  ++ copy_walk 6601 GoRight [6;7]
  ++ copy_walk 6602 GoLeft (without [2] output_cross)
  ++ copy_walk 6604 GoRight output_cross
  ++ flat_map (fun q => copy_walk q GoLeft output_cross) [6606;6607;6610]
  ++ copy_walk 6609 GoRight output_cross.
Definition public_result_producer :=
  append_graph_rules native_public_input_interpreter output_delivery_rules.
Definition native_public_interpreter :=
  with_result_framer public_result_producer public_output_yield public_output_framer_base.

Definition delivery_machine := GraphProgram 4910 output_delivery_rules.
Definition outrun := cursor_steps delivery_machine.
Definition oR := tR delivery_machine.
Definition oL := tL delivery_machine.
Definition bit_of_tag a := if a =? 6 then 1 else 0.
Definition bits_ok := Forall (fun a => In a [0;1]).
Definition tags_ok := Forall (fun a => In a [6;7]).
Definition crosses := Forall (fun a => In a output_cross).
Definition origin_crosses := Forall (fun a => In a (without [2] output_cross)).

Lemma output_left_any : forall q a k b ls rs,
  oL q a k b -> outrun (L q (a::ls) rs) (L k ls (b::rs)).
Proof.
  intros q a k b [|c ls] rs E; [|now apply t_left].
  econstructor; [|constructor]. unfold cursor_step, L, C.
  cbn [cur_left cur_front cur_state hd tl].
  change (find_rule (graph_rules delivery_machine) q a) with (t_lookup delivery_machine q a).
  now rewrite E.
Qed.

#[local] Ltac go m t := eapply cursor_steps_trans with (b:=m); [t|].
#[local] Ltac nf := repeat (rewrite rev_app_distr || rewrite rev_involutive || rewrite rev_repeat ||
  rewrite <- app_assoc || cbn [rev app]).
#[local] Ltac nf_in H := repeat (rewrite rev_app_distr in H || rewrite rev_involutive in H || rewrite rev_repeat in H || rewrite <- app_assoc in H || cbn [rev app] in H).
#[local] Ltac rr := apply (t_right delivery_machine); vm_compute;reflexivity.
#[local] Ltac ll := apply output_left_any; vm_compute;reflexivity.
#[local] Ltac case_in H := vm_compute in H; repeat (destruct H as [<-|H]; [vm_compute;reflexivity|]); contradiction.

Lemma out_rewind : forall q bytes ls rs,
  Forall (fun a => oL q a q a) bytes ->
  outrun (L q (bytes++ls) rs) (L q ls (rev bytes++rs)).
Proof.
  intros q bytes ls rs F. revert rs.
  induction F as [|a bytes A F IH]; intro rs; [constructor|].
  nf. eapply cursor_steps_trans; [apply output_left_any;exact A|apply IH].
Qed.

Lemma rail_to_cross : forall xs, origin_crosses xs -> crosses xs.
Proof.
  intros xs. unfold origin_crosses,crosses,without.
  eapply Forall_impl. intros a H. now apply filter_In in H as [H _].
Qed.
Lemma bits_cross : forall xs, bits_ok xs -> crosses xs.
Proof.
  intros xs. eapply Forall_impl. intros a [<-|[<-|[]]];vm_compute;tauto.
Qed.
Lemma tags_cross : forall xs, tags_ok xs -> crosses xs.
Proof.
  intros xs. eapply Forall_impl. intros a [<-|[<-|[]]];vm_compute;tauto.
Qed.
Lemma bits_map : forall xs, bits_ok (map bit_of_tag xs).
Proof.
  intro xs. induction xs;constructor;[unfold bit_of_tag;destruct (a =? 6);simpl;tauto|exact IHxs].
Qed.
Lemma tagged_bits : forall xs, tags_ok (tagged_values xs).
Proof.
  intro xs. apply tagged_values_src_ok.
Qed.
Lemma tagged_nat_bits : forall q, tags_ok (tagged_nat q).
Proof. intro q. pose proof (tagged_bits [q]) as T.
  change (tags_ok (tagged_nat q++[])) in T. now rewrite app_nil_r in T. Qed.
Lemma wire_nats_cat : forall a b, wire_nats (a++b) = wire_nats a++wire_nats b.
Proof. induction a as [|x a IH]; intro b; [reflexivity|].
  cbn [app wire_nats]. now rewrite IH, app_assoc. Qed.
Lemma tag_to_wire : forall xs, map bit_of_tag (tagged_values xs) = wire_nats xs.
Proof.
  induction xs as [|a xs IH]; [reflexivity|].
  rewrite tagged_values_cons_action,map_app,IH.
  change (map bit_of_tag (repeat 6 a++[7])++wire_nats xs =
            wire_nat a ++ wire_nats xs).
  rewrite map_app,map_repeat. reflexivity.
Qed.

Lemma copy_one_output_byte : forall a gap rs,
  In a [6;7] -> crosses gap ->
  outrun (L 6605 (a::gap++[63]) rs)
         (L 6605 (gap++[bit_of_tag a;63]) (61::rs)).
Proof.
  intros a gap rs A G. set (k := if a =? 6 then 6606 else 6607).
  go (L k (gap++[63]) (61::rs)) ltac:(destruct A as [<-|[<-|[]]];ll).
  go (L k [63] (rev gap++61::rs)) ltac:(
    apply out_rewind; eapply Forall_impl; [|exact G];
    intros x M; destruct A as [<-|[<-|[]]];unfold k;case_in M).
  go (L 6608 [] (bit_of_tag a::rev gap++61::rs))
    ltac:(destruct A as [<-|[<-|[]]];ll).
  go (Cursor 6609 [63] (bit_of_tag a::rev gap++61::rs)) rr.
  assert (Walk : Forall (fun x => oR 6609 x 6609 x) (bit_of_tag a::rev gap)).
  { constructor.
    - destruct A as [<-|[<-|[]]];vm_compute;reflexivity.
    - apply Forall_rev. eapply Forall_impl; [|exact G]. intros x M;case_in M. }
  go (Cursor 6609 (gap++[bit_of_tag a;63]) (61::rs)) ltac:(
    pose proof (t_seek_same delivery_machine 6609 (bit_of_tag a::rev gap) [63] (61::rs) Walk) as H;
    cbn [rev] in H; rewrite rev_involutive, <- app_assoc in H; exact H).
  change (outrun (L 6609 (61::gap++[bit_of_tag a;63]) rs)
                 (L 6605 (gap++[bit_of_tag a;63]) (61::rs))). ll.
Qed.

Lemma copy_output_bytes : forall bytes prefix done rs,
  tags_ok bytes -> crosses prefix -> bits_ok done ->
  outrun (L 6605 (bytes++prefix++done++[63]) rs)
         (L 6605 (prefix++done++map bit_of_tag bytes++[63])
           (repeat 61 (length bytes)++rs)).
Proof.
  intros bytes prefix done rs B. revert done rs.
  induction B as [|a bytes A B IH]; intros done rs P D; [constructor|].
  cbn [app map length repeat].
  assert (Cross : crosses (bytes++prefix++done)).
  { apply Forall_app. split; [now apply tags_cross|].
    apply Forall_app. split; [exact P|now apply bits_cross]. }
  pose proof (copy_one_output_byte a (bytes++prefix++done) rs A Cross) as Copy.
  nf_in Copy.
  eapply cursor_steps_trans;[exact Copy|].
  pose proof (IH (done++[bit_of_tag a]) (61::rs) P) as Next.
  assert (ND : bits_ok (done++[bit_of_tag a])).
  { apply Forall_app. split; [exact D|exact (bits_map [a])]. }
  specialize (Next ND).
  rewrite repeat_push in Next. cbn [repeat app] in Next.
  nf_in Next. exact Next.
Qed.

Lemma tags_origin : forall xs, tags_ok xs -> origin_crosses xs.
Proof.
  intros xs. eapply Forall_impl. intros a [<-|[<-|[]]];vm_compute;tauto.
Qed.
Lemma output_tag_sweep : forall q bytes l r,
  (q = 6600 \/ q = 6601) -> tags_ok bytes ->
  outrun (Cursor q l (bytes++r)) (Cursor q (rev bytes++l) r).
Proof.
  intros q bytes l r Q B.
  apply (t_seek_same delivery_machine); eapply Forall_impl; [|exact B].
  intros a H; destruct Q as [-> | ->]; case_in H.
Qed.
Lemma output_rail_sweep : forall q bytes l r,
  (q = 6604 \/ q = 6609) -> crosses bytes ->
  outrun (Cursor q l (bytes++r)) (Cursor q (rev bytes++l) r).
Proof.
  intros q bytes l r Q B.
  apply (t_seek_same delivery_machine); eapply Forall_impl; [|exact B].
  intros a H; destruct Q as [-> | ->]; case_in H.
Qed.
