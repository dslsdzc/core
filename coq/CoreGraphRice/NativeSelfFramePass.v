(* Four finite sweeps over the self-code payload. Each marked source cell
   appends its contribution at the real output edge, then resumes at the
   original next source cell. A disjoint colour records visited cells. *)
From Stdlib Require Import List Bool PeanoNat Lia.
From CoreGraphRice Require Import Base TM GraphRewrite GraphDecider NativeLengthParser
  NativeCodeSuffix NativeCountedCode NativeTaggedCopy NativeTapeAssembly NativeResultLink.
Import ListNotations.
Unset Implicit Arguments.
Local Open Scope nat_scope.

Inductive self_pass := CountValues | CopyBits | CountInput | EncodeInput.
Definition self_blue b := if b : bool then 2 else 1.
Definition self_red b := if b : bool then 5 else 4.
Definition source_colour p :=
  match p with CountValues | CountInput => self_blue | _ => self_red end.
Definition result_colour p :=
  match p with CountValues | CountInput => self_red | _ => self_blue end.
Definition pass_chunk p (b : bool) :=
  match p with
  | CountValues => if b then [] else [2]
  | CopyBits => [self_blue b]
  | CountInput => [2]
  | EncodeInput => if b then [2;2;1] else [2;1]
  end.
Definition pass_append_alphabet := [1;2;3;4;5;8].
Definition pass_append p b := code_suffix_machine pass_append_alphabet 7 (pass_chunk p b).
Definition pass_delta (b : bool) := if b then 30 else 10.
Definition pass_branch_stop p b := pass_delta b + code_suffix_exit (pass_chunk p b).
Definition pass_branch_back (b : bool) := pass_delta b + 8.
Definition pass_branch p b :=
  match pass_chunk p b with [] => []
  | _ => map (offset_rule (pass_delta b)) (graph_rules (pass_append p b)) ++
       map (fun a => GraphRule (pass_branch_stop p b) a (pass_branch_back b) a GoLeft)
         [1;2;3;4;5] ++
       [GraphRule (pass_branch_back b) 7 0 (result_colour p b) GoRight] end.
Definition pass_select p b :=
  match pass_chunk p b with
  | [] => GraphRule 0 (source_colour p b) 0 (result_colour p b) GoRight
  | _ => GraphRule 0 (source_colour p b) (pass_delta b) 7 GoRight
  end.
Definition self_frame_pass p :=
  GraphProgram 0 ([pass_select p false;pass_select p true;GraphRule 0 3 1 3 GoRight]
                  ++ pass_branch p false ++ pass_branch p true).

Lemma pass_branch_lookup : forall p b r,
  pass_chunk p b <> [] -> In r (graph_rules (pass_append p b)) ->
  find_rule (graph_rules (self_frame_pass p)) (pass_delta b+rule_state r) (rule_symbol r) =
    Some (offset_rule (pass_delta b) r).
Proof.
  intros [] [] r N I; try (exfalso;apply N;reflexivity).
  all: vm_compute in I;
    repeat (destruct I as [<-|I];[vm_compute;reflexivity|]); contradiction.
Qed.

Lemma pass_append_trace : forall p b c d,
  pass_chunk p b<>[] -> cursor_steps (pass_append p b) c d ->
  cursor_steps (self_frame_pass p) (offset_cursor (pass_delta b) c) (offset_cursor (pass_delta b) d).
Proof.
  intros p b c d N T. induction T as [c|c m d Step T IH];[constructor|].
  eapply cursor_more;[|exact IH].
  unfold cursor_step,offset_cursor in *. cbn [cur_state cur_left cur_front].
  destruct (find_rule (graph_rules (pass_append p b)) (cur_state c) (hd 0 (cur_front c)))
    as [r|] eqn:E;[|discriminate].
  apply lookup_rule_found in E as [I K]. unfold rule_matches in K.
  apply andb_true_iff in K as [Q A]. apply Nat.eqb_eq in Q,A.
  rewrite <- Q,<- A,pass_branch_lookup by assumption.
  injection Step as <-. unfold offset_rule.
  now destruct (rule_direction r).
Qed.

Lemma pass_symbol_in_alphabet : forall p b, In (source_colour p b) pass_append_alphabet.
Proof. intros [] []; cbn;tauto. Qed.
Lemma pass_symbol_not_output_marker : forall p b,
  In (source_colour p b) [1;2;3;4;5].
Proof. intros [] []; cbn;tauto. Qed.
Lemma pass_chunks_fit : forall p b, Forall (fun a => In a pass_append_alphabet) (pass_chunk p b).
Proof. intros [] []; cbn [pass_chunk self_blue]; repeat (apply Forall_cons; [cbn;tauto|]); constructor. Qed.
Lemma pass_output_chunks_fit : forall p b, Forall (fun a => In a [1;2;8]) (pass_chunk p b).
Proof. intros [] []; cbn [pass_chunk self_blue]; repeat (apply Forall_cons; [cbn;tauto|]); constructor. Qed.

Lemma pass_start_chunk : forall p b l r,
  pass_chunk p b<>[] ->
  cursor_steps (self_frame_pass p) (Cursor 0 l (source_colour p b::r))
    (Cursor (pass_delta b) (7::l) r).
Proof.
  intros [] [] l r N; try (exfalso;apply N;reflexivity).
  all: eapply cursor_more;[reflexivity|apply cursor_refl].
Qed.

Lemma pass_return_chunk : forall p b a l r,
  pass_chunk p b<>[] -> In a [1;2;3;4;5] ->
  cursor_steps (self_frame_pass p) (Cursor (pass_branch_stop p b) (7::l) (a::r))
    (Cursor 0 (result_colour p b::l) (a::r)).
Proof.
  intros [] [] a l r N A;try (exfalso;apply N;reflexivity);
    cbn [In] in A; repeat (destruct A as [<-|A];[do 2 (eapply cursor_more;[reflexivity|]);apply cursor_refl|]);
      contradiction.
Qed.

Lemma pass_chunk_empty : forall p b l r,
  pass_chunk p b=[] ->
  cursor_steps (self_frame_pass p) (Cursor 0 l (source_colour p b::r))
    (Cursor 0 (result_colour p b::l) r).
Proof.
  intros [] [] l r E; try discriminate. eapply cursor_more;[reflexivity|apply cursor_refl].
Qed.

Local Ltac self_nf := repeat (progress (cbn [app map rev flat_map]) || rewrite <- app_assoc).
Local Ltac self_nf_in H := repeat (progress (cbn [app map rev flat_map] in H) || rewrite <- app_assoc in H).
Lemma alphabet_output_in_pass : forall x,
  In x [1;2;8] -> In x pass_append_alphabet.
Proof. unfold pass_append_alphabet. cbn. tauto. Qed.

Theorem native_self_frame_pass : forall p bits l out,
  Forall (fun a => In a [1;2;8]) out ->
  cursor_steps (self_frame_pass p) (Cursor 0 l (map (source_colour p) bits++3::out))
    (Cursor 1 (3::rev (map (result_colour p) bits)++l) (out++flat_map (pass_chunk p) bits)).
Proof.
  intros p bits. induction bits as [|b bits IH]; intros l out O.
  - cbn [map rev app flat_map]. rewrite app_nil_r. destruct p; (eapply cursor_more;[reflexivity|apply cursor_refl]).
  - cbn [map app]. set (r := map (source_colour p) bits++3::out).
    set (chunk := pass_chunk p b).
    assert (Move : cursor_steps (self_frame_pass p)
      (Cursor 0 l (source_colour p b::r))
      (Cursor 0 (result_colour p b::l) (r++chunk))).
    { destruct chunk as [|u us] eqn:E.
      - rewrite app_nil_r. now apply pass_chunk_empty.
      - assert (N : pass_chunk p b <> []) by (fold chunk;rewrite E;discriminate).
        eapply cursor_steps_trans;[now apply pass_start_chunk|].
        assert (R : Forall (fun a => In a pass_append_alphabet) r).
        { unfold r. apply Forall_app. split.
          - apply Forall_map,Forall_forall. intros; apply pass_symbol_in_alphabet.
          - constructor;[cbn;tauto|eapply Forall_impl;[apply alphabet_output_in_pass|exact O]]. }
        pose proof (static_appends_nonempty pass_append_alphabet 7 (pass_chunk p b) r l
          ltac:(cbn;intuition discriminate) ltac:(cbn;intuition discriminate) N R (pass_chunks_fit p b)) as Append.
        fold (pass_append p b) in Append.
        pose proof (pass_append_trace p b _ _ N Append) as Path.
        unfold offset_cursor in Path; cbn [cur_state cur_left cur_front] in Path. try rewrite Nat.add_0_r in Path.
        eapply cursor_steps_trans;[exact Path|].
         rewrite <- E. fold chunk. unfold r. destruct bits as [|a bits]; cbn [map app] in *.
        + apply pass_return_chunk;[exact N|cbn;tauto].
        + apply pass_return_chunk;[exact N|apply pass_symbol_not_output_marker]. }
    unfold r in Move. self_nf_in Move.
    eapply cursor_steps_trans;[exact Move|].
    assert (Q : Forall (fun a => In a [1;2;8]) (out++chunk)).
    { apply Forall_app. split;[exact O|unfold chunk;apply pass_output_chunks_fit]. }
    pose proof (IH (result_colour p b::l) (out++chunk) Q) as F.
    fold chunk. self_nf. self_nf_in F. exact F.
Qed.

Lemma self_frame_pass_exit_none : forall p a,
  find_rule (graph_rules (self_frame_pass p)) 1 a = None.
Proof. intros [] a; reflexivity. Qed.
