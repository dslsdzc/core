(* Produce the two dynamic lookup keys from an encoded snapshot, without
   a host decode. This standalone reader uses the canonical unpadded tape
   payload and places both tagged fields at its physical right edge. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphRewrite GraphDecider Simulation
  GraphCompleteness NativeBinaryIO NativeLengthParser NativeUnaryCompare NativeTaggedCopy
  TaggedRuleDispatch NativeResultLink NativeRuleFeed NativeRuleLoop NativeSnapshotAction.
Import ListNotations.
Local Open Scope nat_scope.

Definition key_setup :=
  [GraphRule 30 0 31 8 GoRight; GraphRule 31 8 32 4 GoRight;
   GraphRule 32 17 33 5 GoRight; GraphRule 33 9 34 9 GoRight;
   GraphRule 34 0 35 16 GoLeft; GraphRule 35 8 0 8 GoRight;
   GraphRule 20 4 36 4 GoRight; GraphRule 36 5 37 5 GoLeft;
   GraphRule 37 7 100 8 GoRight; GraphRule 37 4 100 8 GoRight;
   GraphRule 38 16 39 16 GoRight; GraphRule 39 0 90 7 GoLeft]
  ++ flat_map (fun q => copy_walk q GoRight src_alphabet) [31;32;33;20;36;39]
  ++ copy_walk 35 GoLeft [4;5;6;7;9]
  ++ copy_walk 37 GoLeft [6] ++ copy_walk 38 GoRight [6;7;9].
Definition key_prefix := GraphProgram 30 (graph_rules tagged_block_copier ++ key_setup).
Definition key_link := append_graph_rules key_prefix
  (map (offset_rule 100) (graph_rules tagged_block_copier)).
Definition native_snapshot_key := append_graph_rules key_link
  ([GraphRule 120 5 38 5 GoRight] ++ copy_walk 120 GoRight [6]).
Definition krun := cursor_steps native_snapshot_key.
Definition kread q a := find_rule (graph_rules native_snapshot_key) q a.
Definition kR q a n b := kread q a = Some (GraphRule q a n b GoRight).
Definition kL q a n b := kread q a = Some (GraphRule q a n b GoLeft).

Lemma k_right : forall q a n b l r, kR q a n b ->
  krun (Cursor q l (a::r)) (Cursor n (b::l) r).
Proof.
  intros. econstructor; [|constructor]. unfold cursor_step.
  cbn [cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_snapshot_key) q a) with (kread q a).
  now rewrite H.
Qed.
Lemma k_left : forall q a n b l r, l <> [] -> kL q a n b ->
  krun (L q (a::l) r) (L n l (b::r)).
Proof.
  intros q a n b [|c l] r N H; [contradiction|].
  econstructor; [|constructor]. unfold cursor_step, L.
  cbn [C cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_snapshot_key) q a) with (kread q a).
  now rewrite H.
Qed.
Lemma k_edge : forall q n b l, l <> [] -> kL q 0 n b ->
  krun (Cursor q l []) (L n l [b]).
Proof.
  intros q n b [|c l] N H; [contradiction|].
  econstructor; [|constructor]. unfold cursor_step, L.
  cbn [C cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules native_snapshot_key) q 0) with (kread q 0).
  now rewrite H.
Qed.
Lemma k_right_walk : forall q xs l r,
  Forall (fun a => kR q a q a) xs ->
  krun (Cursor q l (xs++r)) (Cursor q (rev xs++l) r).
Proof.
  intros q xs l r H. revert l r.
  induction H as [|a xs M R IH]; intros; [constructor|].
  cbn [rev app]. rewrite <- app_assoc. cbn [app].
  eapply cursor_steps_trans; [apply k_right; exact M|apply IH].
Qed.
Lemma k_left_walk : forall q xs l r,
  l <> [] -> Forall (fun a => kL q a q a) xs ->
  krun (L q (rev xs++l) r) (L q l (xs++r)).
Proof.
  intros q xs l r N H. revert l r N.
  induction H as [|a xs M R IH]; intros l r N; [constructor|].
  cbn [rev]. rewrite <- app_assoc. cbn [app].
  eapply cursor_steps_trans with (b:=L q (a::l) (xs++r));
    [apply IH; discriminate|now apply k_left].
Qed.
#[local] Ltac hop mid tac := eapply cursor_steps_trans with (b:=mid); [tac|].
#[local] Ltac knonempty := let N := fresh in intro N;
  repeat (apply app_eq_nil in N; destruct N as [_ N]); discriminate.
#[local] Ltac rr := cbn [L C hd tl]; apply k_right; vm_compute; reflexivity.
#[local] Ltac ll := apply k_left; [knonempty|vm_compute; reflexivity].
#[local] Ltac normalize_app := repeat (rewrite <- app_assoc || cbn [app]).
#[local] Ltac normalize_rev := repeat (rewrite rev_app_distr || cbn [rev app]); normalize_app.

Lemma key_copy_first : forall c d, cp_run c d -> krun c d.
Proof.
  intros c d Run. apply append_cursor_steps, append_cursor_steps.
  induction Run as [c|c m d Step Tail IH]; [constructor|].
  eapply cursor_more; [|exact IH]. unfold cursor_step in *. cbn [key_prefix graph_rules].
  rewrite lookup_rule_concat. destruct (find_rule (graph_rules tagged_block_copier)
    (cur_state c) (hd 0 (cur_front c))); [exact Step|discriminate].
Qed.

Lemma key_copy_head_stage : forall c d, cp_run c d ->
  krun (offset_cursor 100 c) (offset_cursor 100 d).
Proof.
  intros c d Run. apply append_cursor_steps.
  assert (H : forallb (fun r => rule_state r <? 100) (graph_rules key_prefix) = true)
    by (vm_compute; reflexivity).
  eapply block_at_offset; [|exact Run].
  intros r I. apply Nat.ltb_lt. rewrite forallb_forall in H. now apply H.
Qed.

Lemma keep_key_tags : forall q xs l tail,
  In q [31;32;33;20;36;38;39] -> src_ok xs ->
  krun (Cursor q l (xs++tail)) (Cursor q (rev xs++l) tail).
Proof.
  intros q xs l tail Q H. apply k_right_walk. eapply Forall_impl; [|exact H].
  intros a A. apply src_two in A. destruct A as [-> | ->];
    cbn [In] in Q; repeat (destruct Q as [<-|Q]; [vm_compute; reflexivity|]); contradiction.
Qed.

Lemma walk_head_left : forall n left tail,
  left <> [] ->
  krun (L 37 (repeat 6 n ++ left) tail)
       (L 37 left (repeat 6 n ++ tail)).
Proof.
  intros. rewrite <- (rev_repeat n 6) at 1.
  apply k_left_walk; [assumption|].
  apply Forall_forall. intros a A; apply repeat_spec in A; subst; vm_compute; reflexivity.
Qed.

Lemma key_old_walk : forall xs l r,
  l <> [] -> Forall (fun a => In a [4;5;6;7;9]) xs ->
  krun (L 35 (rev xs++l) r) (L 35 l (xs++r)).
Proof.
  intros xs l r N H. apply k_left_walk; [exact N|].
  eapply Forall_impl; [|exact H]. intros a A. cbn [In] in A.
  repeat (destruct A as [<-|A]; [vm_compute; reflexivity|]); contradiction.
Qed.

Lemma canonical_gap_properties : forall left h right,
  let gap := tagged_values left ++ repeat 6 h ++ 5 :: tagged_values right ++ [9] in
  gap_ok gap /\ Forall (fun a => In a [4;5;6;7;9]) gap.
Proof.
  intros left h right gap.
  assert (Src : src_ok (tagged_values left ++ repeat 6 h)).
  { apply Forall_app. split; [apply tagged_values_src_ok|apply tag_sixes]. }
  assert (T : src_ok (tagged_values right)) by apply tagged_values_src_ok.
  assert (Snd : forall xs, src_ok xs -> Forall (fun a => In a [4;5;6;7;9]) xs).
  { intros xs M. eapply Forall_impl; [|exact M]. intros a A; apply src_two in A;
    destruct A as [-> | ->]; simpl; tauto. }
  unfold gap. rewrite app_assoc.
  split.
  - apply Forall_app. split; [now apply src_sub_gap|].
    constructor; [unfold gap_alphabet; simpl; tauto|].
    apply Forall_app. split; [now apply src_sub_gap|].
    constructor; [unfold gap_alphabet; simpl; tauto|constructor].
  - apply Forall_app. split; [now apply Snd|].
    constructor; [simpl; tauto|]. apply Forall_app. split; [now apply Snd|].
    constructor; [simpl; tauto|constructor].
Qed.

Definition raw_key_gap l h r :=
  tagged_values (rev l) ++ repeat 6 h ++ 5 :: tagged_values r ++ [9].
Definition key_loaded q l h r older :=
  Cursor 20 (8::older) (copy_payload 4 (tagged_nat q) (raw_key_gap l h r) (tagged_nat q)).

Lemma stage_key_source : forall q l h r older,
  krun (Cursor 30 older (0 :: snapshot_payload q l h r)) (key_loaded q l h r older).
Proof.
  intros q l h r older.
  set (Q := tagged_nat q). set (A := tagged_values (rev l) ++ repeat 6 h).
  set (R := tagged_values r). set (gap := raw_key_gap l h r).
  assert (qok : src_ok Q) by apply tagged_one_ok.
  assert (aok : src_ok A).
  { unfold A. apply Forall_app. split; [apply tagged_values_src_ok|apply tag_sixes]. }
  assert (rok : src_ok R) by apply tagged_values_src_ok.
  destruct (canonical_gap_properties (rev l) h r) as [G Rail].
  unfold snapshot_payload, head_block. normalize_app. fold Q R A.
  hop (Cursor 31 (8::older) (Q ++ 8 :: A ++ 17 :: R ++ [9]))
      ltac:(unfold A; normalize_app; rr).
  hop (Cursor 31 (rev Q ++ 8::older) (8 :: A ++ 17 :: R ++ [9]))
      ltac:(apply keep_key_tags; [simpl; tauto|exact qok]).
  hop (Cursor 32 (4 :: rev Q ++ 8::older) (A ++ 17 :: R ++ [9])) rr.
  hop (Cursor 32 (rev A ++ 4 :: rev Q ++ 8::older) (17 :: R ++ [9]))
      ltac:(apply keep_key_tags; [simpl; tauto|exact aok]).
  hop (Cursor 33 (5 :: rev A ++ 4 :: rev Q ++ 8::older) (R ++ [9])) rr.
  hop (Cursor 33 (rev R ++ 5 :: rev A ++ 4 :: rev Q ++ 8::older) [9])
      ltac:(apply keep_key_tags; [simpl; tauto|exact rok]).
  hop (Cursor 34 (9 :: rev R ++ 5 :: rev A ++ 4 :: rev Q ++ 8::older) []) rr.
  set (source := Q ++ 4 :: gap).
  assert (LHS : rev source ++ 8 :: older = 9 :: rev R ++ 5 :: rev A ++ 4 :: rev Q ++ 8 :: older).
  { unfold source,gap,raw_key_gap. rewrite app_assoc. fold A R.
    normalize_rev. reflexivity. }
  rewrite <- LHS.
  hop (L 35 (rev source ++ 8::older) [16])
      ltac:(apply k_edge; [knonempty|vm_compute; reflexivity]).
  hop (L 35 (8::older) (source ++ [16])) ltac:(
    apply key_old_walk; [discriminate|];
    unfold source; apply Forall_app; split;
    [eapply Forall_impl; [|exact qok]; intros b B; apply src_two in B;
     destruct B as [-> | ->]; simpl; tauto
    |constructor; [simpl; tauto|exact Rail]]).
  unfold source. normalize_app.
  hop (Cursor 0 (8::older) (copy_payload 4 Q gap [])) rr.
  apply key_copy_first, native_copy_block_cursor; [now left|exact qok|exact G|constructor].
Qed.

Lemma left_key_predecessor : forall l q older,
  exists b rest, (b=4 \/ b=7) /\
     rev (tagged_values (rev l)) ++ 4 :: rev (tagged_nat q) ++ 8 :: older = b :: rest.
Proof.
  intros [|a l] q older.
  - exists 4, (rev (tagged_nat q) ++ 8::older). split; [now left|reflexivity].
  - cbn [rev]. rewrite tagged_values_app. unfold tagged_values at 2.
    cbn [flat_map]. rewrite app_nil_r. unfold tagged_nat at 1.
    normalize_rev.
    eexists 7, _. split; [now right|reflexivity].
Qed.

Definition key_return q h older :=
  L 90 (rev (tagged_nat q ++ repeat 6 h) ++ 16 :: older) [7].

Theorem native_snapshot_key_cursor_shape : forall q l h r prefix,
  exists b past, (b = 4 \/ b = 7) /\
    rev (tagged_values (rev l)) ++ 4 :: rev (tagged_nat q) ++ 8 :: prefix = b :: past /\
    krun (Cursor 30 prefix (0 :: snapshot_payload q l h r))
      (key_return q h (rev (tagged_values r ++ [9]) ++ 5 :: repeat 6 h ++ 8 :: past)).
Proof.
  intros q l h r prefix.
  set (Q := tagged_nat q). set (A := tagged_values (rev l) ++ repeat 6 h).
  set (H := repeat 6 h). set (R := tagged_values r ++ [9]).
  assert (qok : src_ok Q) by apply tagged_one_ok.
  assert (hok : src_ok H) by apply tag_sixes.
  assert (aok : src_ok A).
  { unfold A. apply Forall_app. split; [apply tagged_values_src_ok|apply tag_sixes]. }
  assert (rightok : gap_ok R).
  { unfold R. apply Forall_app. split; [apply src_sub_gap, tagged_values_src_ok|].
    constructor; [unfold gap_alphabet; simpl; tauto|constructor]. }
  destruct (left_key_predecessor l q prefix) as [b [past [B Ledge]]].
  set (Z := rev R ++ 5 :: rev H ++ 8 :: past).
  exists b, past. split; [exact B|]. split; [exact Ledge|].
  fold R H. replace H with (rev H) at 1 by (unfold H; rewrite rev_repeat; reflexivity). fold Z.
  hop (key_loaded q l h r prefix) ltac:(apply stage_key_source).
  assert (Input : key_loaded q l h r prefix =
    Cursor 20 (8::prefix) (Q ++ 4 :: A ++ 5 :: R ++ 16 :: Q)).
  { unfold key_loaded, copy_payload, raw_key_gap, A, R. fold Q H. normalize_app. reflexivity. }
  rewrite Input.
  hop (Cursor 20 (rev Q ++ 8 :: prefix) (4 :: A ++ 5 :: R ++ 16 :: Q))
     ltac:(apply keep_key_tags; [simpl; tauto|exact qok]).
  hop (Cursor 36 (4 :: rev Q ++ 8::prefix) (A ++ 5 :: R ++ 16 :: Q)) rr.
  hop (Cursor 36 (rev A ++ 4 :: rev Q ++ 8 :: prefix) (5 :: R ++ 16 :: Q))
     ltac:(apply keep_key_tags; [simpl; tauto|exact aok]).
  assert (E : rev A ++ 4 :: rev Q ++ 8 :: prefix = H ++ b :: past).
  { unfold A. rewrite rev_app_distr, rev_repeat, <- app_assoc. exact (f_equal (app H) Ledge). }
  rewrite E.
  hop (L 37 (H ++ b :: past) (5 :: R ++ 16 :: Q)) ll.
  hop (L 37 (b::past) (copy_payload 5 H R Q)) ltac:(apply walk_head_left; discriminate).
  hop (Cursor 100 (8::past) (copy_payload 5 H R Q))
     ltac:(destruct B as [-> | ->]; rr).
  hop (Cursor 120 (8::past) (copy_payload 5 H R (Q++H)))
     ltac:(exact (key_copy_head_stage _ _ (native_copy_block_cursor 5 H R Q past
       (or_intror (or_introl eq_refl)) hok rightok qok))).
  unfold copy_payload.
  hop (Cursor 120 (rev H ++ 8 :: past) (5 :: R ++ 16 :: Q ++ H))
     ltac:(apply k_right_walk; unfold H; apply Forall_forall; intros b' P;
       apply repeat_spec in P; subst; vm_compute; reflexivity).
  hop (Cursor 38 (5 :: rev H ++ 8 :: past) (R ++ 16 :: Q ++ H)) rr.
  hop (Cursor 38 Z (16 :: Q ++ H)) ltac:(
    apply k_right_walk; unfold R; apply Forall_app; split;
    [eapply Forall_impl; [|apply tagged_values_src_ok]; intros b' P; apply src_two in P;
     destruct P as [-> | ->]; vm_compute; reflexivity|constructor; [vm_compute; reflexivity|constructor]]).
  hop (Cursor 39 (16::Z) (Q++H)) rr.
  assert (M : src_ok (Q ++ H)) by (apply Forall_app; tauto).
  pose proof (keep_key_tags 39 (Q++H) (16::Z) [] ltac:(simpl;tauto) M) as W.
  rewrite app_nil_r in W.
  hop (Cursor 39 (rev (Q++H) ++ 16::Z) []) ltac:(exact W).
  apply k_edge; [knonempty|vm_compute; reflexivity].
Qed.

Theorem native_snapshot_key_cursor : forall q l h r prefix,
  exists older, krun (Cursor 30 prefix (0 :: snapshot_payload q l h r))
                      (key_return q h older).
Proof.
  intros q l h r prefix.
  destruct (native_snapshot_key_cursor_shape q l h r prefix) as (b & past & _ & _ & Run).
  eauto.
Qed.

Lemma key_return_bytes : forall q h older z,
  tape_output (cursor_snapshot (key_return q h older) z) =
  rev older ++ 16 :: tagged_values [q;h].
Proof.
  intros q h older z. unfold key_return, cursor_snapshot, L, C, tape_front, tape_output.
  set (xs := rev (tagged_nat q ++ repeat 6 h) ++ 16 :: older).
  assert (NE : xs <> []) by (unfold xs; knonempty).
  assert (E : hd 0 xs :: tl xs = xs) by (destruct xs; [contradiction|reflexivity]).
  change (rev (tl xs) ++ hd 0 xs :: [7] = rev older ++ 16 :: tagged_values [q;h]).
  change (rev (tl xs) ++ [hd 0 xs] ++ [7] = rev older ++ 16 :: tagged_values [q;h]).
  rewrite app_assoc. change (rev (hd 0 xs :: tl xs) ++ [7] = rev older ++ 16 :: tagged_values [q;h]).
  rewrite E. unfold xs. rewrite rev_app_distr, rev_involutive.
  normalize_rev. repeat rewrite tagged_values_cons_action. cbn [tagged_values flat_map app].
  unfold tagged_nat at 3. normalize_app. reflexivity.
Qed.

Theorem native_snapshot_key_graph : forall q l h r,
  exists older,
  graph_computes native_snapshot_key (snapshot_payload q l h r)
    (older ++ 16 :: tagged_values [q;h]).
Proof.
  intros q l h r.
  destruct (native_snapshot_key_cursor q l h r []) as [older Trace].
  destruct (cursor_steps_native _ _ _ 1%Z Trace eq_refl) as [z [Odd Steps]].
  set (finish := cursor_snapshot (key_return q h older) z) in *.
  exists (rev older), (encode_config finish). split; [exact Steps|]. split.
  - rewrite graph_step_encode_rule_cases by exact Odd.
    change (match kread 90 (snap_head finish) with
      | Some action => Some (encode_config (rule_result finish action))
      | None => None end = None). reflexivity.
  - rewrite decode_output_encode by exact Odd. f_equal. apply key_return_bytes.
Qed.

Fixpoint take_key_digits xs :=
  match xs with [] => [] | 16 :: _ => [] | a :: rest => a :: take_key_digits rest end.
Definition observe_snapshot_key raw :=
  match read_tagged_fields 2 (rev (take_key_digits (rev raw))) with
  | Some ([q;a],[]) => Some (q,a)
  | _ => None
  end.

Lemma take_key_digits_exact : forall xs tail,
  src_ok xs -> take_key_digits (xs ++ 16 :: tail) = xs.
Proof.
  intros xs tail X. induction X as [|a xs A W IH]; [reflexivity|].
  apply src_two in A. destruct A as [-> | ->]; cbn [app take_key_digits]; now rewrite IH.
Qed.

Theorem native_snapshot_key_exact : forall q l h r raw,
  graph_computes native_snapshot_key (snapshot_payload q l h r) raw ->
  observe_snapshot_key raw = Some (q,h).
Proof.
  intros q l h r raw Run.
  destruct (native_snapshot_key_graph q l h r) as [older R].
  assert (Eq : raw = older ++ 16 :: tagged_values [q;h])
    by (eapply native_graph_output_unique; eassumption).
  subst raw. unfold observe_snapshot_key.
  normalize_rev.
  rewrite take_key_digits_exact.
  - rewrite rev_involutive. pose proof (read_tagged_fields_exact [q;h] []) as E.
    rewrite app_nil_r in E. cbn [length] in E. now rewrite E.
  - unfold src_ok. apply Forall_rev, tagged_values_src_ok.
Qed.

(* At the observation boundary the next key comes from the updated head.
   [read_active_bytes] here is a mathematical normalization; this theorem
   does not make it a native transition between the two programs. *)
Corollary key_after_observed_native_action : forall s rule,
  exists raw key_raw,
    graph_computes native_snapshot_action (staged_snapshot s rule) raw /\
    graph_computes native_snapshot_key (read_active_bytes raw) key_raw /\
    observe_snapshot_key key_raw =
      Some (snap_state (rule_result s rule), snap_head (rule_result s rule)).
Proof.
  intros s rule.
  destruct (native_snapshot_action_graph s rule) as [raw [Act Equal]].
  set (next := rule_result s rule) in *.
  destruct (native_snapshot_key_graph (snap_state next) (snap_left next)
    (snap_head next) (snap_right next)) as [older Key].
  exists raw, (older ++ 16 :: tagged_values [snap_state next; snap_head next]). split; [exact Act|].
  rewrite Equal. split; [exact Key|eapply native_snapshot_key_exact; exact Key].
Qed.
