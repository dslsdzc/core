(* Physical output transport for a nested guarded witness.  The outer
   envelope's guard 1 denotes the actual left edge.  Inner guard symbols
   become 4 and 5, and inner data a becomes 6+a.  Copy from right to left,
   using the old outer guard as the seal.  The movable frontier carries
   the most recent output byte, so it needs no extra leading marker. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation GraphDecider
  NativeLengthParser NativeUnaryCompare NativeTapeAssembly NativeRoundAssembler NativeFoldIsolation
  NativeWitnessWindow NativeObservationSeal StrictBinaryOutput.
Import ListNotations.
Unset Implicit Arguments.
Local Open Scope nat_scope.

Definition clamp_bit a := min a 2.
Definition publish_mark (cap : nat) := cap.
Definition publish_tag cap v := S cap + v.
Definition publish_byte a := window_cell (window_cell a).
Definition pub_left q (cells tail : list nat) := Cursor q (tl cells) (hd 0 cells::tail).
Definition publish_move q a next b d := Some (GraphRule q a next b d).

Definition publish_dispatch cap q a :=
  let mark := publish_mark cap in
  let tagged := (S cap <=? a) && (a <=? cap+3) in
  let clean := a <? cap in
  let data := (6 <=? a) && clean in
  let value := a - S cap in
  match q with
  | 0 => if a =? 5 then publish_move q a 1 mark GoLeft
         else if data then publish_move q a 0 a GoRight else None
  | 1 => if a =? 1 then publish_move q a 2 (publish_tag cap 2) GoRight
         else if clean then publish_move q a 1 a GoLeft else None
  | 2 => if a =? mark then publish_move q a 3 mark GoLeft
         else if clean then publish_move q a 2 a GoRight else None
  | 3 => if a =? 4 then publish_move q a 4 a GoLeft
         else if data then publish_move q a (5 + clamp_bit (a-6)) mark GoLeft else None
  | 4 => if tagged then publish_move q a 12 value GoRight
         else if clean then publish_move q a 4 a GoLeft else None
  | 5 | 6 | 7 => if tagged then publish_move q a (q+3) value GoLeft
                  else if clean then publish_move q a q a GoLeft else None
  | 8 | 9 | 10 => if a =? 0 then publish_move q a 2 (publish_tag cap (q-8)) GoRight else None
  | _ => None end.
Definition publish_machine cap :=
  GraphProgram 0
    (flat_map (fun q => flat_map (fun a => emit_optional (publish_dispatch cap q a))
      (seq 0 (cap+4))) (seq 0 12)).
Definition pub_run cap := cursor_steps (publish_machine cap).
Definition pubL cap := tL (publish_machine cap).
Definition pubR cap := tR (publish_machine cap).

Lemma publish_dispatch_key : forall cap q a r,
  publish_dispatch cap q a = Some r -> rule_state r = q /\ rule_symbol r = a.
Proof.
  intros cap q a r H. unfold publish_dispatch in H.
  destruct q as [|[|[|[|[|[|[|[|[|[|[|q]]]]]]]]]]]; try discriminate.
  all: repeat match type of H with context [if ?b then _ else _] => destruct b end;
    try discriminate; unfold publish_move in H; inversion H; now split.
Qed.

Lemma publish_lookup : forall cap q a,
  q < 12 -> a < cap+4 ->
  t_lookup (publish_machine cap) q a = publish_dispatch cap q a.
Proof.
  intros cap q a Q A. unfold t_lookup; cbn [publish_machine graph_rules].
  destruct (find_rule _ _ _) as [r|] eqn:E.
  - apply lookup_rule_found in E as [I M]. apply in_flat_map in I as (j & _ & I).
    apply in_flat_map in I as (b & _ & I).
    destruct (publish_dispatch cap j b) as [u|] eqn:R; cbn [emit_optional In] in I; [|contradiction].
    destruct I as [<-|[]]. pose proof (publish_dispatch_key cap j b u R) as [S C].
    unfold rule_matches in M; rewrite S,C in M.
    apply andb_true_iff in M as [G K]. apply Nat.eqb_eq in G,K. subst j b. now symmetry.
  - destruct (publish_dispatch cap q a) as [u|] eqn:R; [|reflexivity].
    exfalso. eapply (lookup_rule_missing _ q a u); [| |exact E].
    + apply in_flat_map. exists q. split; [apply in_seq;lia|].
      apply in_flat_map. exists a. split; [apply in_seq;lia|]. rewrite R. now left.
    + pose proof (publish_dispatch_key cap q a u R) as [S C].
      unfold rule_matches. now rewrite S,C,!Nat.eqb_refl.
Qed.

Lemma pub_move_left : forall cap q a n b l r,
  pubL cap q a n b ->
  pub_run cap (pub_left q (a::l) r) (pub_left n l (b::r)).
Proof.
  intros cap q a n b l r H.
  econstructor; [|constructor]. unfold cursor_step,pub_left. cbn [cur_state cur_left cur_front hd tl].
  change (find_rule (graph_rules (publish_machine cap)) q a) with (t_lookup (publish_machine cap) q a).
  now rewrite H.
Qed.

Lemma pub_walk_left : forall cap q rail past future,
  Forall (fun a => pubL cap q a q a) rail ->
  pub_run cap (pub_left q (rail++past) future) (pub_left q past (rev rail++future)).
Proof.
  intros cap q rail past future H. revert future.
  induction H as [|a rail A H IH]; intro future; [constructor|].
  cbn [rev]. rewrite <- app_assoc. cbn [app].
  eapply cursor_steps_trans; [exact (pub_move_left cap q a q a (rail++past) future A)|apply IH].
Qed.
Lemma pub_walk_right : forall cap q rail past future,
  Forall (fun a => pubR cap q a q a) rail ->
  pub_run cap (Cursor q past (rail++future)) (Cursor q (rev rail++past) future).
Proof. intros cap q rail past future H. exact (t_seek_same (publish_machine cap) q rail past future H). Qed.

Ltac pub_key :=
  unfold pubL,pubR,tL,tR;
  rewrite publish_lookup by (unfold publish_mark,publish_tag in *;lia).
Ltac pub_hop m tac := eapply cursor_steps_trans with (b:=m); [tac|].
Ltac pub_nf := repeat (rewrite rev_app_distr || rewrite rev_involutive ||
  rewrite <- app_assoc || cbn [app rev]).
Ltac pub_nf_in H := repeat (rewrite rev_app_distr in H || rewrite rev_involutive in H ||
  rewrite <- app_assoc in H || cbn [app rev] in H).

Lemma pub_byte_value : forall a, clamp_bit (publish_byte a - 6) = clamp_bit a.
Proof. intro a. unfold publish_byte,window_cell. now replace (3 + (3 + a) - 6) with a by lia. Qed.
Lemma clamp_bit_bound : forall a, clamp_bit a <= 2.
Proof. intro a. apply Nat.le_min_r. Qed.
Lemma pub_clean_test : forall cap a, a < cap ->
  (a <? cap) = true /\ (a =? publish_mark cap) = false /\
  ((S cap <=? a) && (a <=? cap+3)) = false.
Proof.
  intros cap a A. split; [now apply Nat.ltb_lt|].
  split; [apply Nat.eqb_neq;unfold publish_mark;lia|].
  apply andb_false_iff. left. apply Nat.leb_gt. lia.
Qed.
Lemma pub_tag_test : forall cap v, v <= 2 ->
  ((S cap <=? publish_tag cap v) && (publish_tag cap v <=? cap+3)) = true.
Proof.
  intros cap v V. apply andb_true_iff. split; apply Nat.leb_le; unfold publish_tag;lia.
Qed.
Lemma pub_tag_value : forall cap v, publish_tag cap v - S cap = v.
Proof. intros. unfold publish_tag. lia. Qed.

Lemma pub_seek_data : forall cap a,
  publish_byte a < cap -> pubR cap 0 (publish_byte a) 0 (publish_byte a).
Proof.
  intros cap a H. pub_key. cbn [publish_dispatch].
  assert (Not : (publish_byte a =? 5) = false)
    by (apply Nat.eqb_neq;unfold publish_byte,window_cell;lia).
  assert (Min : (6 <=? publish_byte a) = true)
    by (apply Nat.leb_le;unfold publish_byte,window_cell;lia).
  rewrite Not,Min,(proj1 (pub_clean_test cap _ H)). reflexivity.
Qed.
Lemma pub_start_mark : forall cap, 6 < cap -> pubL cap 0 5 1 (publish_mark cap).
Proof. intros. pub_key. reflexivity. Qed.
Lemma pub_find_origin : forall cap a, 1 < a -> a < cap -> pubL cap 1 a 1 a.
Proof.
  intros cap a N B. pub_key. cbn [publish_dispatch].
  assert (C : (a =? 1) = false) by (apply Nat.eqb_neq;lia).
  now rewrite C,(proj1 (pub_clean_test cap a B)).
Qed.
Lemma pub_put_seal : forall cap, 6 < cap -> pubR cap 1 1 2 (publish_tag cap 2).
Proof. intros. pub_key. reflexivity. Qed.
Lemma pub_seek_mark : forall cap a, a < cap -> pubR cap 2 a 2 a.
Proof.
  intros cap a B. pub_key. cbn [publish_dispatch].
  destruct (pub_clean_test cap a B) as [C [N _]]. now rewrite N,C.
Qed.
Lemma pub_from_mark : forall cap, pubL cap 2 (publish_mark cap) 3 (publish_mark cap).
Proof. intro cap. pub_key. cbn [publish_dispatch]. now rewrite Nat.eqb_refl. Qed.
Lemma pub_take_byte : forall cap a, publish_byte a < cap ->
  pubL cap 3 (publish_byte a) (5+clamp_bit a) (publish_mark cap).
Proof.
  intros cap a H. pub_key. cbn [publish_dispatch].
  assert (Not : (publish_byte a =? 4) = false)
    by (apply Nat.eqb_neq;unfold publish_byte,window_cell;lia).
  assert (Min : (6 <=? publish_byte a) = true)
    by (apply Nat.leb_le;unfold publish_byte,window_cell;lia).
  now rewrite Not,Min,(proj1 (pub_clean_test cap _ H)),pub_byte_value.
Qed.
Lemma pub_carry_rail : forall cap v a, v <= 2 -> a < cap -> pubL cap (5+v) a (5+v) a.
Proof.
  intros cap v a V A. pub_key.
  destruct (pub_clean_test cap a A) as [C [_ N]].
  destruct v as [|[|[|v]]]; try lia; cbn [Nat.add publish_dispatch]; now rewrite N,C.
Qed.
Lemma pub_write_frontier : forall cap v old,
  v <= 2 -> old <= 2 -> pubL cap (5+v) (publish_tag cap old) (8+v) old.
Proof.
  intros cap v old V O. pub_key.
  pose proof (pub_tag_test cap old O) as T.
  destruct v as [|[|[|v]]]; try lia; cbn [Nat.add publish_dispatch];
    now rewrite T,pub_tag_value.
Qed.
Lemma pub_place_frontier : forall cap v,
  v <= 2 -> pubR cap (8+v) 0 2 (publish_tag cap v).
Proof.
  intros cap v V. pub_key.
  destruct v as [|[|[|v]]]; try lia; reflexivity.
Qed.
Lemma pub_finish_from_left : forall cap, 6 < cap -> pubL cap 3 4 4 4.
Proof. intros. pub_key. reflexivity. Qed.
Lemma pub_finish_rail : forall cap a, a < cap -> pubL cap 4 a 4 a.
Proof.
  intros cap a H. pub_key. cbn [publish_dispatch].
  destruct (pub_clean_test cap a H) as [C [_ N]]. now rewrite N,C.
Qed.
Lemma pub_finish_tag : forall cap v, v<=2 ->
  pubR cap 4 (publish_tag cap v) 12 v.
Proof.
  intros cap v V. pub_key. cbn [publish_dispatch].
  now rewrite pub_tag_test,pub_tag_value.
Qed.

Lemma pub_copy_one : forall cap a rail old tail,
  6 < cap -> publish_byte a < cap -> old <= 2 ->
  Forall (fun x => x < cap) rail ->
  pub_run cap (pub_left 3 (publish_byte a::rail++[publish_tag cap old]) tail)
    (pub_left 3 (rail++[old;publish_tag cap (clamp_bit a)]) (publish_mark cap::tail)).
Proof.
  intros cap a rail old tail P A O Rail.
  set (v := clamp_bit a). assert (V : v<=2) by apply clamp_bit_bound.
  set (m := publish_mark cap).
  pub_hop (pub_left (5+v) (rail++[publish_tag cap old]) (m::tail))
    ltac:(apply pub_move_left;now apply pub_take_byte).
  pub_hop (pub_left (5+v) [publish_tag cap old] (rev rail++m::tail))
    ltac:(apply pub_walk_left; eapply Forall_impl; [|exact Rail]; intros; now apply pub_carry_rail).
  pub_hop (pub_left (8+v) [] (old::rev rail++m::tail))
    ltac:(apply pub_move_left;now apply pub_write_frontier).
  pub_hop (Cursor 2 [publish_tag cap v] (old::rev rail++m::tail))
    ltac:(apply (t_right (publish_machine cap));now apply pub_place_frontier).
  pub_hop (Cursor 2 (rail++[old;publish_tag cap v]) (m::tail)) ltac:(
    pose proof (pub_walk_right cap 2 (old::rev rail) [publish_tag cap v] (m::tail)
      ltac:(constructor;[apply pub_seek_mark;lia|apply Forall_rev; eapply Forall_impl;
        [|exact Rail]; intros; now apply pub_seek_mark])) as W;
    pub_nf_in W; exact W).
  change (pub_run cap (pub_left 2 (m::rail++[old;publish_tag cap v]) tail)
    (pub_left 3 (rail++[old;publish_tag cap v]) (m::tail))).
  apply pub_move_left, pub_from_mark.
Qed.


Definition published_rail cap old bytes :=
  let produced := rev (map clamp_bit bytes) ++ old in
  rev (tl produced) ++ [publish_tag cap (hd 2 produced)].

Lemma published_rail_push : forall cap packed front a bytes,
  published_rail cap (front::packed) (a::bytes) =
    published_rail cap (clamp_bit a::front::packed) bytes.
Proof.
  intros. unfold published_rail. cbn [map rev]. now rewrite <- app_assoc.
Qed.

Lemma pub_copy_all : forall cap bytes rail packed front tail,
  6 < cap -> Forall (fun a => publish_byte a < cap) bytes ->
  Forall (fun a => a < cap) rail -> Forall (fun a => a<=2) packed -> front<=2 ->
  pub_run cap
    (pub_left 3 (map publish_byte bytes++rail++rev packed++[publish_tag cap front]) tail)
    (pub_left 3 (rail++published_rail cap (front::packed) bytes)
      (repeat (publish_mark cap) (length bytes)++tail)).
Proof.
  intros cap bytes. induction bytes as [|a bytes IH]; intros rail packed front tail P B C D Front.
  - cbn [map repeat app length published_rail rev tl hd]. constructor.
  - inversion B as [|? ? A Rest]; subst.
    assert (Safe : Forall (fun x => x < cap) (map publish_byte bytes++rail++rev packed)).
    { apply Forall_app. split; [now apply Forall_map|].
      apply Forall_app. split; [exact C|].
      apply Forall_rev. eapply Forall_impl; [|exact D]. intros x H; change (x <= 2) in H; lia. }
    pose proof (pub_copy_one cap a (map publish_byte bytes++rail++rev packed)
      front tail P A Front Safe) as One.
    pose proof (IH rail (front::packed) (clamp_bit a) (publish_mark cap::tail)
      P Rest C (Forall_cons _ Front D) (clamp_bit_bound a)) as More.
    rewrite published_rail_push. cbn [map repeat length app].
    repeat rewrite <- app_assoc in One. cbn [app] in One.
    eapply cursor_steps_trans; [exact One|].
    rewrite repeat_push in More. cbn [rev app] in More.
    repeat rewrite <- app_assoc in More. cbn [app] in More. exact More.
Qed.

Lemma pub_finish_at_origin : forall cap front rail padding tail,
  6 < cap -> front<=2 ->
  Forall (fun a => a < cap) (rail++padding) ->
  pub_run cap (pub_left 3 (4::rail++padding++[publish_tag cap front]) tail)
    (Cursor 12 [front] (rev padding ++ rev rail ++ 4::tail)).
Proof.
  intros cap front rail padding tail P V F.
  pub_hop (pub_left 4 (rail++padding++[publish_tag cap front]) (4::tail))
    ltac:(apply pub_move_left;now apply pub_finish_from_left).
  pub_hop (pub_left 4 [publish_tag cap front] (rev (rail++padding)++4::tail))
    ltac:(rewrite app_assoc;apply pub_walk_left;eapply Forall_impl;[|exact F];
      intros;now apply pub_finish_rail).
  unfold pub_left. cbn [hd tl]. rewrite rev_app_distr,<-app_assoc.
  apply (t_right (publish_machine cap)). now apply pub_finish_tag.
Qed.

Lemma pub_mark_and_seek_left : forall cap left right gap tail,
  6 < cap ->
  Forall (fun a => publish_byte a < cap) (left++right) ->
  Forall (fun a => 1 < a /\ a < cap) gap ->
  pub_run cap
    (Cursor 0 (map publish_byte left++4::gap++[1]) (map publish_byte right++5::tail))
    (pub_left 3 (map publish_byte (rev right++left)++4::gap++[publish_tag cap 2])
      (publish_mark cap::tail)).
Proof.
  intros cap left right gap tail P B G. apply Forall_app in B as [Bl Br].
  set (rail := map publish_byte (rev right++left)++4::gap).
  set (m := publish_mark cap).
  assert (Rail : Forall (fun a => 1 < a /\ a < cap) rail).
  { unfold rail. apply Forall_app. split.
    - apply Forall_map. eapply Forall_impl.
      + intros a H. split; [unfold publish_byte,window_cell;lia|exact H].
      + apply Forall_app. split; [now apply Forall_rev|exact Bl].
    - constructor; [lia|exact G]. }
  pub_hop (Cursor 0 (rail++[1]) (5::tail)) ltac:(
    pose proof (pub_walk_right cap 0 (map publish_byte right) (map publish_byte left++4::gap++[1])
      (5::tail) ltac:(apply Forall_map; eapply Forall_impl; [|exact Br]; intros;now apply pub_seek_data)) as W;
    unfold rail; rewrite map_app,map_rev; pub_nf; pub_nf_in W;exact W).
  pub_hop (pub_left 1 (rail++[1]) (m::tail)) ltac:(
    change (pub_run cap (pub_left 0 (5::rail++[1]) tail) (pub_left 1 (rail++[1]) (m::tail)));
    apply pub_move_left;now apply pub_start_mark).
  pub_hop (pub_left 1 [1] (rev rail++m::tail)) ltac:(
    apply pub_walk_left; eapply Forall_impl; [|exact Rail];
    intros a [L R]; now apply pub_find_origin).
  pub_hop (Cursor 2 [publish_tag cap 2] (rev rail++m::tail)) ltac:(
    unfold pub_left;cbn [hd tl];apply (t_right (publish_machine cap));now apply pub_put_seal).
  pub_hop (Cursor 2 (rail++[publish_tag cap 2]) (m::tail)) ltac:(
    pose proof (pub_walk_right cap 2 (rev rail) [publish_tag cap 2] (m::tail)
      ltac:(apply Forall_rev;eapply Forall_impl;[|exact Rail];intros a [_ B];now apply pub_seek_mark)) as W;
    now rewrite rev_involutive in W).
  replace (map publish_byte (rev right++left)++4::gap++[publish_tag cap 2])
     with (rail++[publish_tag cap 2]) by (unfold rail;pub_nf;reflexivity).
  change (pub_run cap (pub_left 2 (m::rail++[publish_tag cap 2]) tail)
    (pub_left 3 (rail++[publish_tag cap 2]) (m::tail))).
  apply pub_move_left,pub_from_mark.
Qed.

Theorem publish_places_exact_strict_prefix : forall cap left right gap tail,
  6 < cap ->
  Forall (fun a => publish_byte a < cap) (left++right) ->
  Forall (fun a => 1 < a /\ a < cap) gap ->
  exists first rest scratch,
  pub_run cap
    (Cursor 0 (map publish_byte left++4::gap++[1]) (map publish_byte right++5::tail))
    (Cursor 12 [first] rest) /\
  rest <> [] /\ first::rest = sealed_tape (map clamp_bit (rev left++right)) scratch.
Proof.
  intros cap left right gap tail Pos B G.
  set (raw_rev := rev right++left).
  set (out := rev (map clamp_bit raw_rev) ++ [2]).
  assert (Ex : out <> []) by (unfold out;intro E;apply app_eq_nil in E as [_ E];discriminate).
  assert (Bytes : Forall (fun a => publish_byte a < cap) raw_rev).
  { unfold raw_rev. apply Forall_app in B as [Bl Br]. apply Forall_app;split; [now apply Forall_rev|exact Bl]. }
  assert (Ga : Forall (fun a => a < cap) gap).
  { eapply Forall_impl; [|exact G]. intros a [_ C]. exact C. }
  assert (TailOut : Forall (fun a => a<=2) out).
  { unfold out. apply Forall_app. split; [apply Forall_rev,Forall_map,Forall_forall;intros;apply clamp_bit_bound|].
    constructor; [lia|constructor]. }
  destruct out as [|first remain] eqn:Output; [contradiction|].
  inversion TailOut as [|? ? A' O']; subst.
  set (rest := remain ++ rev gap ++ 4 :: repeat (publish_mark cap) (length raw_rev) ++ publish_mark cap :: tail).
  exists first,rest,(rev gap ++ 4 :: repeat (publish_mark cap) (length raw_rev) ++ publish_mark cap :: tail).
  split.
  - eapply cursor_steps_trans; [now apply pub_mark_and_seek_left|].
    pose proof (pub_copy_all cap raw_rev (4::gap) [] 2 (publish_mark cap::tail)
      Pos Bytes ltac:(constructor;[lia|exact Ga]) (Forall_nil _) ltac:(lia)) as C.
    cbn [rev app] in C. unfold published_rail in C.
    unfold out in Output.
    rewrite Output in C. cbn [tl hd] in C.
    eapply cursor_steps_trans; [exact C|].
    pose proof (pub_finish_at_origin cap first gap (rev remain)
      (repeat (publish_mark cap) (length raw_rev) ++ publish_mark cap::tail)
      Pos A' ltac:(apply Forall_app;split;[exact Ga|apply Forall_rev;
        eapply Forall_impl;[|exact O'];intros a H;change (a<=2) in H;lia])) as W.
    rewrite rev_involutive in W. unfold rest. exact W.
  - split.
    + unfold rest. intro N. repeat (apply app_eq_nil in N as [_ N]); discriminate.
    + unfold rest,sealed_tape.
      assert (Math : first::remain = map clamp_bit (rev left++right) ++ [2]).
      { rewrite <- Output. unfold out,raw_rev. now rewrite <- map_rev,rev_app_distr,rev_involutive. }
      replace (first :: remain ++ rev gap ++ 4 :: repeat (publish_mark cap) (length raw_rev) ++ publish_mark cap :: tail)
        with ((first::remain) ++ (rev gap ++ 4 :: repeat (publish_mark cap) (length raw_rev) ++ publish_mark cap :: tail)) by reflexivity.
      rewrite Math,<-app_assoc. reflexivity.
Qed.

Definition clamp_rest {A : Type} (v : A * list nat) :=
  (fst v,map clamp_bit (snd v)).

Lemma strict_nat_clamp : forall raw,
  strict_read_nat (map clamp_bit raw) = option_map clamp_rest (strict_read_nat raw).
Proof.
  induction raw as [|[|[|a]] raw IH]; try reflexivity.
  change (match strict_read_nat (map clamp_bit raw) with
          | Some (n,rest) => Some (S n,rest) | None => None end =
    option_map clamp_rest
        (match strict_read_nat raw with
         | Some (n,rest) => Some (S n,rest) | None => None end)).
  rewrite IH. now destruct (strict_read_nat raw) as [[n rest]|].
Qed.
Lemma strict_nats_clamp : forall k raw,
  strict_read_nats k (map clamp_bit raw) = option_map clamp_rest (strict_read_nats k raw).
Proof.
  induction k as [|k IH]; intros raw; [reflexivity|].
  cbn [strict_read_nats]. rewrite strict_nat_clamp.
  destruct (strict_read_nat raw) as [[n rest]|]; [|reflexivity].
  cbn [option_map clamp_rest fst snd]. rewrite IH.
  now destruct (strict_read_nats k rest) as [[xs tail]|].
Qed.
Theorem strict_decode_clamp : forall raw,
  strict_decode_binary_output (map clamp_bit raw) = strict_decode_binary_output raw.
Proof.
  intro raw. unfold strict_decode_binary_output. rewrite strict_nat_clamp.
  destruct (strict_read_nat raw) as [[k rest]|]; [|reflexivity].
  cbn [option_map clamp_rest fst snd]. rewrite strict_nats_clamp.
  now destruct (strict_read_nats k rest) as [[xs tail]|].
Qed.

Corollary published_tape_strict_observation : forall raw scratch,
  strict_decode_binary_output (sealed_tape (map clamp_bit raw) scratch) =
  strict_decode_binary_output raw.
Proof. intros. now rewrite strict_decode_sealed_tape,strict_decode_clamp. Qed.
