(* Starting at the trigger's release head, write the two target guards and
   translate a zero-free bit word into the target's exact tape image.
   Physical zero means end of input only in this transport. Both bits are
   nonzero (1 and 2), and the left-of-input scratch is never logical data. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation GraphDecider
  NativeLengthParser NativeWitnessWindow NativeFoldIsolation
  NativeClosedSpecialization NativeOutputReachability NativeResultLink.
Import ListNotations.
Unset Implicit Arguments.
Local Open Scope nat_scope.

Definition witness_wire (bits : list bool) : Input := map (fun b : bool => if b then 2 else 1) bits.
Definition word_cells (xs : Input) := hd 0 xs :: tl xs.

Definition entry_dispatch phase a : option (nat * nat * direction) :=
  match phase with
  | 0 => if a <? 3 then Some (1,a,GoLeft) else None
  | 1 => Some (2,window_cell 0,GoLeft)
  | 2 => Some (3,1,GoRight)
  | 3 => if a =? window_cell 0 then Some (4,a,GoRight) else None
  | 4 => match a with
         | 0 => Some (5,2,GoLeft)
         | 1 | 2 => Some (4,window_cell a,GoRight)
         | _ => None end
  | 5 => if a =? 1 then Some (0,1,GoRight)
         else if (3 <=? a) && (a <=? 5) then Some (5,a,GoLeft)
         else None
  | _ => None end.


(* The only edge to the continuation is the final rightward guard move. *)
Definition entry_row base enter phase a : option graph_rule :=
  match entry_dispatch phase a with
  | Some (next,b,d) =>
    Some (GraphRule (base+phase) a
      (if (phase =? 5) && (a =? 1) then enter else base+next) b d)
  | None => None
  end.
Definition witness_entry base cap enter :=
  GraphProgram base
    (flat_map (fun phase =>
       flat_map (fun a => emit_optional (entry_row base enter phase a)) (seq 0 (max 6 cap)))
       (seq 0 6)).

Lemma entry_row_key : forall base enter phase a r,
  entry_row base enter phase a = Some r ->
  rule_state r = base+phase /\ rule_symbol r = a.
Proof.
  intros base enter phase a r E. unfold entry_row in E.
  destruct (entry_dispatch phase a) as [[[q b] d]|]; [now inversion E|discriminate].
Qed.
Lemma witness_entry_lookup : forall base cap enter phase a,
  phase < 6 -> a < max 6 cap ->
  find_rule (graph_rules (witness_entry base cap enter)) (base+phase) a =
    entry_row base enter phase a.
Proof.
  intros base cap enter phase a P A. cbn [witness_entry graph_rules].
  destruct (find_rule _ _ _) as [r|] eqn:E.
  - apply lookup_rule_found in E as [I M].
    apply in_flat_map in I as (q & Q & I). apply in_flat_map in I as (b & B & I).
    destruct (entry_row base enter q b) as [t|] eqn:R; cbn [emit_optional In] in I; [|contradiction].
    destruct I as [<-|[]]. pose proof (entry_row_key _ _ _ _ _ R) as [State Cell].
    unfold rule_matches in M. rewrite State,Cell in M.
    apply andb_true_iff in M as [S C]. apply Nat.eqb_eq in S,C.
    assert (q=phase) by lia. subst q b. now symmetry.
  - destruct (entry_row base enter phase a) as [r|] eqn:R; [|reflexivity].
    exfalso. eapply (lookup_rule_missing _ (base+phase) a r); [| |exact E].
    + apply in_flat_map. exists phase. split; [apply in_seq;lia|].
      apply in_flat_map. exists a. split; [apply in_seq;lia|]. rewrite R. now left.
    + pose proof (entry_row_key _ _ _ _ _ R) as [Q A'].
      unfold rule_matches. now rewrite Q,A',!Nat.eqb_refl.
Qed.

Definition entry_config base phase l r := Cursor (base+phase) l r.

Lemma entry_right_step : forall base cap enter phase a next b l r,
  phase < 6 -> a < max 6 cap ->
  entry_row base enter phase a = Some (GraphRule (base+phase) a next b GoRight) ->
  cursor_steps (witness_entry base cap enter) (entry_config base phase l (a::r))
    (Cursor next (b::l) r).
Proof.
  intros. econstructor; [|constructor].
  unfold entry_config,cursor_step. cbn [cur_state cur_front cur_left hd tl].
  now rewrite witness_entry_lookup,H1 by assumption.
Qed.
Lemma entry_left_step : forall base cap enter phase a next b l r,
  phase < 6 -> a < max 6 cap ->
  entry_row base enter phase a = Some (GraphRule (base+phase) a next b GoLeft) ->
  cursor_steps (witness_entry base cap enter) (entry_config base phase l (a::r))
    (Cursor next (tl l) (hd 0 l::b::r)).
Proof.
  intros. econstructor; [|constructor].
  unfold entry_config,cursor_step. cbn [cur_state cur_front cur_left hd tl].
  now rewrite witness_entry_lookup,H1 by assumption.
Qed.

Ltac entry_bounds cap :=
  unfold window_cell in *; cbn [app hd tl] in *; pose proof (Nat.le_max_l 6 cap); pose proof (Nat.le_max_r 6 cap); lia.

Definition entry_back base raw scratch tail :=
  let row := raw ++ 1::scratch in
  entry_config base 5 (tl row) (hd 0 row::tail).

Lemma entry_return_to_left : forall base cap enter raw scratch tail,
  Forall (fun a => 3 <= a <= 5) raw ->
  cursor_steps (witness_entry base cap enter) (entry_back base raw scratch tail)
    (Cursor enter (1::scratch) (rev raw ++ tail)).
Proof.
  intros base cap enter raw. induction raw as [|a raw IH]; intros scratch tail W.
  - cbn [entry_back app hd tl rev]. apply entry_right_step; [lia|entry_bounds cap|reflexivity].
  - inversion W as [|? ? A F]; subst.
    assert (Step : cursor_steps (witness_entry base cap enter)
      (entry_back base (a::raw) scratch tail) (entry_back base raw scratch (a::tail))).
    { cbn [entry_back app hd tl].
      apply entry_left_step; [lia|entry_bounds cap|].
      unfold entry_row; cbn [entry_dispatch hd tl app].
      assert (N : (a =? 1) = false) by (apply Nat.eqb_neq;lia).
      assert (L : (3 <=? a) = true) by (apply Nat.leb_le;lia).
      assert (U : (a <=? 5) = true) by (apply Nat.leb_le;lia).
      rewrite N,L,U. reflexivity. }
    eapply cursor_steps_trans; [exact Step|].
    cbn [rev]. rewrite <- app_assoc. exact (IH scratch (a::tail) F).
Qed.

Lemma entry_right_end : forall base cap enter pre scratch extra,
  (extra=[] \/ extra=[0]) ->
  cursor_steps (witness_entry base cap enter)
    (entry_config base 4 (pre++1::scratch) extra)
    (entry_back base pre scratch [2]).
Proof.
  intros base cap enter pre scratch [|a extra] H.
  - econstructor; [|constructor]. unfold cursor_step,entry_back,entry_config.
    cbn [cur_state cur_left cur_front hd tl].
    rewrite witness_entry_lookup by entry_bounds cap. reflexivity.
  - destruct H as [H|H]; [discriminate|]. inversion H; subst.
    unfold entry_back. apply entry_left_step; [lia|entry_bounds cap|reflexivity].
Qed.

Lemma entry_copy_word : forall base cap enter xs pre scratch extra,
  Forall (fun a => a=1 \/ a=2) xs -> (extra=[] \/ extra=[0]) ->
  cursor_steps (witness_entry base cap enter)
    (entry_config base 4 (pre++1::scratch) (xs++extra))
    (entry_back base (rev (map window_cell xs)++pre) scratch [2]).
Proof.
  intros base cap enter xs. induction xs as [|a xs IH]; intros pre scratch extra W X.
  - cbn [app map rev]. now apply entry_right_end.
  - inversion W as [|? ? A F]; subst. cbn [app map rev]. rewrite <- app_assoc.
    eapply cursor_steps_trans; [|exact (IH (window_cell a::pre) scratch extra F X)].
    change (cursor_steps (witness_entry base cap enter)
       (entry_config base 4 (pre++1::scratch) (a::(xs++extra)))
       (Cursor (base+4) (window_cell a::(pre++1::scratch)) (xs++extra))).
    apply entry_right_step; [lia|destruct A as [-> | ->];entry_bounds cap|].
    destruct A as [-> | ->];reflexivity.
Qed.

Lemma witness_wire_nonzero : forall bits, Forall (fun a => a=1 \/ a=2) (witness_wire bits).
Proof. induction bits as [|[] xs IH]; cbn [witness_wire map]; auto using Forall_cons,Forall_nil. Qed.

Lemma entry_copy_fits : forall xs,
  Forall (fun a => a=1 \/ a=2) xs -> Forall (fun c => 3 <= c <= 5) (map window_cell xs).
Proof. induction 1; simpl; [constructor|constructor; [unfold window_cell;lia|assumption]]. Qed.

Lemma witness_entry_from_cursor : forall base cap enter xs origin scratch,
  0 < cap -> origin < cap -> Forall (fun a => a < cap) scratch ->
  Forall (fun a => a=1 \/ a=2) xs ->
  cursor_steps (witness_entry base cap enter) (Cursor base (origin::scratch) (word_cells xs))
    (Cursor enter (1::tl scratch) (window_cell 0 :: map window_cell xs ++ [2])).
Proof.
  intros base cap enter xs origin scratch P O S W.
  pose proof (window_fit_head cap scratch P S) as A.
  assert (Initial : hd 0 xs < 3).
  { destruct xs; [cbn;lia|]. inversion W; subst. cbn [hd]. lia. }
  assert (Boot : cursor_steps (witness_entry base cap enter)
      (Cursor base (origin::scratch) (word_cells xs))
      (entry_config base 4 (window_cell 0 :: 1 :: tl scratch) (word_cells xs))).
  { replace base with (base+0) at 2 by lia.
    eapply cursor_steps_trans.
    - unfold word_cells. apply entry_left_step with (phase:=0) (next:=base+1)
        (b:=hd 0 xs); [lia|entry_bounds cap|].
      unfold entry_row; cbn [entry_dispatch hd tl app].
      assert (N : (hd 0 xs <? 3) = true) by (apply Nat.ltb_lt;exact Initial).
      now rewrite N.
    - cbn [tl hd]. eapply cursor_steps_trans.
      + apply entry_left_step with (phase:=1) (next:=base+2) (b:=window_cell 0);
          [lia|entry_bounds cap|reflexivity].
      + eapply cursor_steps_trans.
        * apply entry_right_step with (phase:=2) (next:=base+3) (b:=1);
            [lia|entry_bounds cap|reflexivity].
        * apply entry_right_step; [lia|entry_bounds cap|reflexivity]. }
  destruct xs as [|a xs].
  - eapply cursor_steps_trans; [exact Boot|].
    eapply cursor_steps_trans.
    + exact (entry_copy_word base cap enter [] [window_cell 0] (tl scratch) [0]
        (Forall_nil _) (or_intror eq_refl)).
    + apply entry_return_to_left. constructor; [unfold window_cell;lia|constructor].
  - eapply cursor_steps_trans; [exact Boot|].
    pose proof (entry_copy_word base cap enter (a::xs) [window_cell 0] (tl scratch) []
      W (or_introl eq_refl)) as Copy. rewrite app_nil_r in Copy.
    eapply cursor_steps_trans; [exact Copy|].
    pose proof (entry_return_to_left base cap enter
      (rev (map window_cell (a::xs)) ++ [window_cell 0]) (tl scratch) [2]
      ltac:(apply Forall_app;split;[apply Forall_rev;now apply entry_copy_fits|constructor;[unfold window_cell;lia|constructor]])) as Back.
    rewrite rev_app_distr,rev_involutive in Back. exact Back.
Qed.

Theorem witness_entry_installs_exact_image : forall base cap p xs origin scratch z,
  0 < cap -> origin < cap -> Forall (fun a => a < cap) scratch ->
  Forall (fun a => a=1 \/ a=2) xs -> Z.odd z = true ->
  exists offset, Z.odd (1 + offset)%Z = true /\
    graph_steps (witness_entry base cap (window_live (graph_start p)))
      (encode_config (Snapshot base (origin::scratch) (hd 0 xs) (tl xs) z))
      (encode_config (window_image (tl scratch) [] offset (native_initial p xs))).
Proof.
  intros base cap p xs origin scratch z P O S X Z.
  pose proof (witness_entry_from_cursor base cap (window_live (graph_start p))
    xs origin scratch P O S X) as Run.
  destruct (cursor_steps_native _ _ _ z Run Z) as (w & Odd & Trace).
  exists (w-1)%Z. replace (1+(w-1))%Z with w by lia. split; [exact Odd|].
  unfold window_image,native_initial. cbn [snap_left snap_right snap_state snap_head snap_base map app].
  replace (1+(w-1))%Z with w by lia. exact Trace.
Qed.

Definition entered_window p cap base :=
  append_graph_rules (witness_entry base cap (window_live (graph_start p)))
    (graph_rules (witness_window p cap)).

Lemma witness_entry_sources_at_least : forall base cap enter r,
  In r (graph_rules (witness_entry base cap enter)) -> base <= rule_state r.
Proof.
  intros base cap enter r I. cbn [witness_entry graph_rules] in I.
  apply in_flat_map in I as (phase & _ & I).
  apply in_flat_map in I as (a & _ & I).
  destruct (entry_row base enter phase a) as [t|] eqn:E;
    cbn [emit_optional In] in I; [|contradiction].
  destruct I as [<-|[]]. apply entry_row_key in E as [R _]. lia.
Qed.

Lemma witness_entry_lookup_below : forall base cap enter q a,
  q < base -> find_rule (graph_rules (witness_entry base cap enter)) q a = None.
Proof.
  intros base cap enter q a Q.
  destruct (find_rule _ _ _) as [r|] eqn:E; [|reflexivity].
  apply lookup_rule_found in E as [I M]. apply window_compare_key in M as [H _].
  pose proof (witness_entry_sources_at_least base cap enter r I). lia.
Qed.

Lemma entered_window_runs_target : forall p cap base fuel s,
  graph_sink (witness_window p cap) <= base ->
  In (snap_state s) (graph_control_states (witness_window p cap)) ->
  native_run (entered_window p cap base) s fuel = native_run (witness_window p cap) s fuel.
Proof.
  intros p cap base fuel. induction fuel as [|fuel IH]; intros s B Q.
  all: assert (Low : snap_state s < base) by
    (assert (H : snap_state s < graph_sink (witness_window p cap)) by
      (unfold graph_sink; apply Nat.lt_succ_r,graph_max_contains,in_or_app; now left); lia).
  all: rewrite !native_run_lookup;
    cbn [entered_window append_graph_rules graph_rules];
    rewrite lookup_rule_concat,witness_entry_lookup_below by exact Low.
  - reflexivity.
  - destruct (find_rule (graph_rules (witness_window p cap)) (snap_state s) (snap_head s))
      as [r|] eqn:E; [|reflexivity].
    apply IH; [exact B|].
    apply lookup_rule_found in E as [I _].
    right. unfold rule_result. destruct (rule_direction r); cbn [snap_state]; now apply in_map.
Qed.

Theorem entered_window_executes_target_exactly : forall p cap base xs origin scratch z,
  graph_sink (witness_window p cap) <= base ->
  0 < cap -> origin < cap -> Forall (fun a => a < cap) scratch ->
  Forall (fun a => a=1 \/ a=2) xs -> Z.odd z = true ->
  exists t0, valid_tm_config t0 /\
    graph_steps (entered_window p cap base)
      (encode_config (Snapshot base (origin::scratch) (hd 0 xs) (tl xs) z))
      (encode_config t0) /\
    (forall k final, native_run (entered_window p cap base) t0 k = Some final ->
      exists raw, read_window_result final = Some raw) /\
    forall raw,
      (exists k final, native_run (entered_window p cap base) t0 k = Some final /\
         read_window_result final = Some raw) <->
      (exists k final, native_run p (native_initial p xs) k = Some final /\ tape_output final = raw).
Proof.
  intros p cap base xs origin scratch z B P O S X V.
  destruct (witness_entry_installs_exact_image base cap p xs origin scratch z P O S X V)
    as (offset & Odd & Path).
  set (t0 := window_image (tl scratch) [] offset (native_initial p xs)).
  exists t0. split; [exact Odd|]. split.
  - now apply append_graph_steps.
  - assert (Q : In (snap_state t0) (graph_control_states (witness_window p cap))).
    { left. reflexivity. }
    split.
    + intros k final Run. rewrite entered_window_runs_target in Run by assumption.
      destruct (window_run_reflects_exact_output p cap offset k (native_initial p xs) final
        (tl scratch) [] ltac:(repeat split;auto using window_fit_tail,Forall_nil) Run)
        as (n & u & l' & r' & _ & _ & _ & _ & ->).
      exists (tape_output u). apply window_result_is_exact_tape.
    + intro raw. split.
      * intros (k & final & Run & Out). rewrite entered_window_runs_target in Run by assumption.
      eapply (proj1 (window_exact_observation_iff p cap offset (native_initial p xs)
        (tl scratch) [] raw ltac:(repeat split;auto using window_fit_tail,Forall_nil))).
      now exists k,final.
      * intro Result.
      destruct (proj2 (window_exact_observation_iff p cap offset (native_initial p xs)
        (tl scratch) [] raw ltac:(repeat split;auto using window_fit_tail,Forall_nil)) Result)
        as (k & final & Run & Out).
      exists k,final. split; [now rewrite entered_window_runs_target by assumption|exact Out].
Qed.
