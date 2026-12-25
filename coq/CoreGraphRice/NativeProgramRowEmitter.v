(* Emit one graph rule in the standard unary fields, on a real finite
   rule table. The source state is present at runtime as a unary counter;
   no Rocq computation supplies that state to this emitter's transition list. *)
From Stdlib Require Import List Bool PeanoNat Lia.
From CoreGraphRice Require Import Base TM TMCode GraphRewrite ProgramEncoding NativeRoundAssembler NativeLengthParser
  NativeTaggedCopy NativeTapeAssembly NativeUnaryCompare NativeResultLink StrictBinaryOutput
  NativePublicOutput NativeLiteralPrefix.
Import ListNotations.
Unset Implicit Arguments.
Local Open Scope nat_scope.

Definition row_rail := [1;2;4;5;6;7;8;12;13;14;15;16;17].
Definition row_cross a := In a row_rail.
Definition row_rail_ok := Forall row_cross.
Definition unary_field n := repeat 6 n.
Definition row_copy_phase base next :=
  [GraphRule base 6 (base+1) 10 GoRight;
   GraphRule (base+1) 0 (base+2) 6 GoLeft;
   GraphRule (base+2) 10 base 10 GoRight;
   GraphRule base 8 (base+3) 8 GoLeft;
   GraphRule (base+3) 10 (base+3) 6 GoLeft;
   GraphRule (base+3) 9 next 9 GoRight]
  ++ copy_walk (base+1) GoRight row_rail
  ++ copy_walk (base+2) GoLeft row_rail.

Fixpoint row_write_literal q finish xs :=
  match xs with
  | [] => []
  | a::rest =>
    match rest with
    | [] => [GraphRule q 0 finish a GoLeft]
    | _ => GraphRule q 0 (S q) a GoRight :: row_write_literal (S q) finish rest
    end
  end.
Definition row_middle := [7;7;6].
Definition row_value (bit : bool) := if bit then 2 else 1.
Definition row_end (bit : bool) :=
  7 :: tagged_nat (row_value bit) ++ tagged_nat (encode_direction GoLeft).
Definition runtime_row q bit :=
  GraphRule q 0 (S q) (row_value bit) GoLeft.
Definition native_row_emitter bit :=
  GraphProgram 0 (row_copy_phase 0 4
    ++ copy_walk 4 GoRight row_rail
    ++ row_write_literal 4 8 row_middle
    ++ copy_walk 8 GoLeft row_rail
    ++ [GraphRule 8 9 20 9 GoRight]
    ++ row_copy_phase 20 24
    ++ copy_walk 24 GoRight row_rail
    ++ row_write_literal 24 36 (row_end bit)
    ++ copy_walk 36 GoLeft row_rail
    ++ [GraphRule 36 9 40 9 GoRight]).
Definition row_run bit := cursor_steps (native_row_emitter bit).
Definition row_R bit := tR (native_row_emitter bit).
Definition row_L bit := tL (native_row_emitter bit).

Ltac row_nf := repeat (rewrite rev_app_distr || rewrite rev_involutive || rewrite <-app_assoc || cbn [app rev]).
Ltac row_nf_in H := repeat (rewrite rev_app_distr in H || rewrite rev_involutive in H ||
  rewrite <-app_assoc in H || cbn [app rev] in H).
Ltac row_hop c by_tac := eapply cursor_steps_trans with (b:=c); [by_tac|].
Ltac row_solve := vm_compute; reflexivity.
Ltac row_cases H :=
  unfold row_cross,row_rail in H; cbn in H;
  repeat (destruct H as [<-|H];[row_solve|]); contradiction.

Lemma row_field_ok : forall n, row_rail_ok (unary_field n).
Proof.
  intro n. induction n; cbn [unary_field repeat]; [constructor|].
  constructor; [unfold row_cross,row_rail;simpl;tauto|exact IHn].
Qed.

Lemma row_copy_pass : forall bit base next count body,
  (base=0 /\ next=4 \/ base=20 /\ next=24) ->
  row_rail_ok body ->
  row_run bit
    (Cursor base [9] (unary_field count++8::body))
    (Cursor next [9] (unary_field count++8::body++unary_field count)).
Proof.
  intros bit base next count body Side Body.
  assert (U : Forall (fun a => a=6) (unary_field count)).
  { induction count; cbn [unary_field repeat]; auto. }
  assert (Gap : row_rail_ok (8::body)).
  { constructor; [unfold row_cross,row_rail;simpl;tauto|exact Body]. }
  assert (One : row_run bit (Cursor base [9] (unary_field count++8::body))
    (Cursor base (repeat 10 count++[9]) ((8::body)++unary_field count))).
  { change (unary_field count++8::body) with
      (unary_field count++(8::body)++[] ) || idtac.
    pose proof (@t_window_copies (native_row_emitter bit) base (base+2) 10 (fun _ => base+1)
      (fun a => a=6) row_cross
      ltac:(intros a ->;unfold row_cross,row_rail;simpl;tauto)
      ltac:(intros a ->;destruct bit;destruct Side as [[-> ->]|[-> ->]];row_solve)
      ltac:(intros a x -> X;destruct bit;destruct Side as [[-> ->]|[-> ->]];row_cases X)
      ltac:(intros a X;destruct bit;destruct Side as [[-> ->]|[-> ->]];row_cases X)
      ltac:(intros a ->;destruct bit;destruct Side as [[-> ->]|[-> ->]];row_solve)
      ltac:(destruct bit;destruct Side as [[-> ->]|[-> ->]];row_solve)
      (unary_field count) (8::body) [] [9] U Gap (Forall_nil _)) as T.
    rewrite !app_nil_r in T. unfold unary_field in T. rewrite repeat_length in T.
    exact T. }
  row_hop (Cursor base (repeat 10 count++[9]) (8::body++unary_field count)) ltac:(exact One).
  row_hop (L (base+3) (repeat 10 count++[9]) (8::body++unary_field count)) ltac:(
    change (row_run bit (L base (8::repeat 10 count++[9]) (body++unary_field count))
      (L (base+3) (repeat 10 count++[9]) (8::body++unary_field count)));
    apply (t_left (native_row_emitter bit)); [intro E;apply app_eq_nil in E as [_ E];discriminate|];
    destruct bit;destruct Side as [[-> ->]|[-> ->]];row_solve).
  assert (Re : row_L bit (base+3) 10 (base+3) 6).
  { destruct bit;destruct Side as [[-> ->]|[-> ->]];row_solve. }
  assert (Restore : forall n, Forall2 (fun a b => row_L bit (base+3) a (base+3) b)
      (repeat 10 n) (unary_field n)).
  { induction n; cbn [repeat unary_field]; [constructor|]. now constructor. }
  pose proof (t_left_walk (native_row_emitter bit) (base+3) (repeat 10 count)
    (unary_field count) [9] (8::body++unary_field count) ltac:(discriminate) (Restore count)) as W.
  unfold unary_field in W. rewrite rev_repeat in W. fold (unary_field count) in W.
  eapply cursor_steps_trans; [exact W|].
  apply (t_right (native_row_emitter bit)).
  destruct bit;destruct Side as [[-> ->]|[-> ->]];row_solve.
Qed.

Lemma row_tagged_nat_ok : forall n, row_rail_ok (tagged_nat n).
Proof.
  intro n. unfold tagged_nat. apply Forall_app. split; [apply row_field_ok|].
  constructor; [unfold row_cross,row_rail;simpl;tauto|constructor].
Qed.
Lemma row_middle_ok : row_rail_ok row_middle.
Proof. unfold row_middle. repeat constructor; unfold row_cross,row_rail;simpl;tauto. Qed.
Lemma row_end_ok : forall bit, row_rail_ok (row_end bit).
Proof.
  intro bit. unfold row_end. constructor; [unfold row_cross,row_rail;simpl;tauto|].
  apply Forall_app. split; apply row_tagged_nat_ok.
Qed.

Lemma row_suffix_first : forall bit rail,
  row_rail_ok rail ->
  row_run bit (Cursor 4 [9] rail) (Cursor 20 [9] (rail++row_middle)).
Proof.
  intros bit rail Safe.
  pose proof (@t_suffix_returns (native_row_emitter bit) 4 8 20 9 [] rail [7;7] 6 []
    ltac:(eapply Forall_impl; [|exact Safe];intros a A;destruct bit;row_cases A)
    ltac:(eapply t_literal_cons with (k:=5);[destruct bit;row_solve|];
      eapply t_literal_cons with (k:=6);[destruct bit;row_solve|];apply t_literal_last;destruct bit;row_solve)
    ltac:(cbn [app];apply Forall_app; split;
      [eapply Forall_impl;[|exact Safe];intros a A;destruct bit;row_cases A|
       repeat constructor;destruct bit;row_solve])
    ltac:(destruct bit;row_solve)) as T.
  change (row_run bit (Cursor 4 [9] rail) (Cursor 20 [9] (rail++[7;7]++[6]))) in T.
  exact T.
Qed.

Lemma row_suffix_last : forall bit rail,
  row_rail_ok rail ->
  row_run bit (Cursor 24 [9] rail) (Cursor 40 [9] (rail++row_end bit)).
Proof.
  intros [] rail Safe.
  - pose proof (@t_suffix_returns (native_row_emitter true) 24 36 40 9 [] rail [7;6;6;7] 7 []
    ltac:(eapply Forall_impl; [|exact Safe];intros a A;row_cases A)
    ltac:(eapply t_literal_cons with (k:=25);[row_solve|];
      eapply t_literal_cons with (k:=26);[row_solve|];
      eapply t_literal_cons with (k:=27);[row_solve|];
      eapply t_literal_cons with (k:=28);[row_solve|];apply t_literal_last;row_solve)
    ltac:(cbn [app];apply Forall_app;split;
      [eapply Forall_impl;[|exact Safe];intros a A;row_cases A|
       repeat constructor;row_solve])
    ltac:(row_solve)) as T. exact T.
  - pose proof (@t_suffix_returns (native_row_emitter false) 24 36 40 9 [] rail [7;6;7] 7 []
    ltac:(eapply Forall_impl; [|exact Safe];intros a A;row_cases A)
    ltac:(eapply t_literal_cons with (k:=25);[row_solve|];
      eapply t_literal_cons with (k:=26);[row_solve|];
      eapply t_literal_cons with (k:=27);[row_solve|];apply t_literal_last;row_solve)
    ltac:(cbn [app];apply Forall_app;split;
      [eapply Forall_impl;[|exact Safe];intros a A;row_cases A|
       repeat constructor;row_solve])
    ltac:(row_solve)) as T. exact T.
Qed.

Lemma rule_fields_as_emitted : forall q bit,
  tagged_values (encode_graph_rule (runtime_row q bit)) =
    unary_field q ++ row_middle ++ unary_field q ++ row_end bit.
Proof.
  intros q bit. unfold runtime_row,encode_graph_rule,tagged_values,row_middle,row_end,unary_field.
  cbn [rule_state rule_symbol rule_next_state rule_write_symbol rule_direction flat_map tagged_nat repeat].
  unfold tagged_nat. cbn [repeat app]. rewrite app_nil_r. row_nf. reflexivity.
Qed.

Theorem native_row_emission_correct : forall q bit prior,
  row_rail_ok prior ->
  row_run bit (Cursor 0 [9] (unary_field q++8::prior))
    (Cursor 40 [9] (unary_field q++8::prior++tagged_values (encode_graph_rule (runtime_row q bit)))).
Proof.
  intros q bit prior Prior.
  assert (U := row_field_ok q).
  set (mid := prior++unary_field q++row_middle).
  assert (Safe : row_rail_ok mid).
  { unfold mid. apply Forall_app. split; [exact Prior|]. apply Forall_app. now split; [|apply row_middle_ok]. }
  row_hop (Cursor 4 [9] (unary_field q++8::prior++unary_field q))
    ltac:(apply row_copy_pass; [auto|exact Prior]).
  row_hop (Cursor 20 [9] (unary_field q++8::mid)) ltac:(
    unfold mid; rewrite !app_assoc || idtac;
    pose proof (row_suffix_first bit (unary_field q++8::prior++unary_field q)
      ltac:(apply Forall_app;split;[exact U|constructor;[unfold row_cross,row_rail;simpl;tauto|];
        apply Forall_app;now split])) as T; row_nf_in T;row_nf;exact T).
  row_hop (Cursor 24 [9] (unary_field q++8::mid++unary_field q))
    ltac:(apply row_copy_pass; [auto|exact Safe]).
  pose proof (row_suffix_last bit (unary_field q++8::mid++unary_field q)
    ltac:(apply Forall_app;split;[exact U|constructor;[unfold row_cross,row_rail;simpl;tauto|];
      apply Forall_app;now split])) as T.
  rewrite rule_fields_as_emitted. unfold mid in T |- *. row_nf;row_nf_in T. exact T.
Qed.

Definition standard_runtime_row q bit := wire_nats (encode_graph_rule (runtime_row q bit)).
Theorem native_row_emits_standard_fields : forall q bit prior,
  row_rail_ok prior ->
  exists generated,
    row_run bit (Cursor 0 [9] (unary_field q++8::prior))
      (Cursor 40 [9] (unary_field q++8::prior++generated)) /\
    map bit_of_tag generated = standard_runtime_row q bit.
Proof.
  intros q bit prior P. exists (tagged_values (encode_graph_rule (runtime_row q bit))).
  split; [now apply native_row_emission_correct|apply tag_to_wire].
Qed.
