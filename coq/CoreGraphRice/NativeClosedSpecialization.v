(* A concrete finite program specializes an arbitrary literal input.
   It writes the input, returns to the original blank, and hands off to
   the original rule table. The code generator never executes the source. *)
From Stdlib Require Import List Bool PeanoNat Lia ZArith.
From CoreGraphRice Require Import Base TM Graph GraphRewrite GraphDecider GraphCompleteness
  Simulation NativeLengthParser NativeResultLink NativeBootHalt NativeRoundMacro.
Import ListNotations.
Local Open Scope nat_scope.
Record script_move := Motion { read_cell : nat; write_cell : nat; move_head_dir : direction }.
Definition scripted_tape := (list nat * list nat)%type.
Definition script_tick (m : script_move) (t : scripted_tape) : option scripted_tape :=
  let '(l,r) := t in
  if hd 0 r =? read_cell m then
    Some (match move_head_dir m with
      | GoRight => (write_cell m::l,tl r)
      | GoLeft => (tl l,hd 0 l::write_cell m::tl r)
      end)
  else None.
Fixpoint eval_script (moves : list script_move) t :=
  match moves with
  | [] => Some t
  | m::rest => match script_tick m t with
    | Some mid => eval_script rest mid | None=>None end
  end.
Lemma script_app : forall a b t,
  eval_script (a++b) t =
    match eval_script a t with Some m=>eval_script b m | None=>None end.
Proof.
  induction a as [|m a IH]; intros b t; [reflexivity|].
  cbn [app eval_script]. now destruct (script_tick m t).
Qed.
Fixpoint literal_script (bytes : list nat) : list script_move :=
  match bytes with
  | [] => []
  | a::rest => match rest with
    | [] => [Motion 0 a GoLeft]
    | _::_ => Motion 0 a GoRight :: literal_script rest ++ [Motion a a GoLeft]
    end
  end.
Lemma literal_script_correct : forall a rest left,
  eval_script (literal_script (a::rest)) (left,[]) =
    Some (tl left,hd 0 left::a::rest).
Proof.
  assert (H : forall xs left, xs <> [] ->
    eval_script (literal_script xs) (left,[]) = Some (tl left,hd 0 left::xs)).
  { induction xs as [|a xs IH]; intros left N; [contradiction|].
    destruct xs as [|b xs];[reflexivity|].
    change (eval_script (literal_script (b::xs) ++ [Motion a a GoLeft]) (a::left,[]) =
      Some (tl left,hd 0 left::a::b::xs)).
    rewrite script_app, IH by discriminate.
    cbn [tl hd eval_script script_tick read_cell write_cell move_head_dir].
    now rewrite Nat.eqb_refl. }
  intros; apply H;discriminate.
Qed.

Definition code_motion q next m :=
  GraphRule q (read_cell m) next (write_cell m) (move_head_dir m).
Fixpoint script_rules q finish moves :=
  match moves with
  | [] => []
  | m::rest => match rest with
    | [] => [code_motion q finish m]
    | _::_ => code_motion q (S q) m :: script_rules (S q) finish rest
    end
  end.
Lemma script_sources_ge : forall q finish script r,
  In r (script_rules q finish script) -> q <= rule_state r.
Proof.
  intros q finish script. revert q.
  induction script as [|m rest IH]; intros q r R; [inversion R|].
  destruct rest as [|a tail].
  - simpl in R. destruct R as [<-|[]]. reflexivity.
  - simpl in R. destruct R as [<-|R]; [reflexivity|].
    eapply Nat.le_trans; [apply Nat.le_succ_diag_r|apply IH;exact R].
Qed.
Lemma below_rules_none : forall rules q a,
  (forall r, In r rules -> rule_state r < q) -> find_rule rules q a = None.
Proof.
  intros rules q a B. destruct (find_rule rules q a) as [r|] eqn:E;[|reflexivity].
  apply lookup_rule_found in E as [I M]. unfold rule_matches in M.
  apply andb_true_iff in M as [Q _]. apply Nat.eqb_eq in Q.
  specialize (B _ I). lia.
Qed.
Lemma run_head_motion : forall rules q q' m l f t,
  find_rule rules q (hd 0 f) = Some (code_motion q q' m) ->
  script_tick m (l,f) = Some t ->
  cursor_step (GraphProgram q rules) (Cursor q l f) =
  Some (Cursor q' (fst t) (snd t)).
Proof.
  intros rules q q' [r w d] l f t H T.
  unfold cursor_step. cbn [graph_rules cur_state cur_front cur_left]. rewrite H.
  simpl in T. destruct (hd 0 f =? r); [|discriminate].
  destruct d; inversion T;reflexivity.
Qed.
Lemma script_rules_execute : forall script q finish l f t prefix,
  script <> [] -> (forall r, In r prefix -> rule_state r < q) ->
  eval_script script (l,f) = Some t ->
  cursor_steps (GraphProgram q (prefix++script_rules q finish script))
    (Cursor q l f) (Cursor finish (fst t) (snd t)).
Proof.
  induction script as [|m rest IH]; intros q finish l f t prefix N B E;[contradiction|].
  assert (Head : hd 0 f = read_cell m).
  { cbn [eval_script] in E. destruct m. simpl in *.
    destruct (hd 0 f =? read_cell0) eqn:K;[now apply Nat.eqb_eq|discriminate]. }
  assert (Hit : forall next rs,
    find_rule (prefix++code_motion q next m::rs) q (hd 0 f) =
      Some (code_motion q next m)).
  { intros. rewrite lookup_rule_concat, below_rules_none by exact B.
    cbn [find_rule]. unfold rule_matches,code_motion. cbn [rule_state rule_symbol].
    now rewrite Nat.eqb_refl,Head,Nat.eqb_refl. }
  destruct rest as [|a tail].
  - cbn [script_rules eval_script] in *. destruct (script_tick m (l,f)) eqn:Step;
      [|discriminate]. inversion E; subst s.
    econstructor;[eapply run_head_motion;[exact (Hit finish [])|exact Step]|constructor].
  - cbn [eval_script] in E. destruct (script_tick m (l,f)) as [[ml mf]|] eqn:Step;[|discriminate].
    change (cursor_steps (GraphProgram q
      (prefix++code_motion q (S q) m::script_rules (S q) finish (a::tail)))
      (Cursor q l f) (Cursor finish (fst t) (snd t))).
    eapply cursor_more with (d:=Cursor (S q) ml mf).
    + exact (run_head_motion _ _ _ _ _ _ (ml,mf) (Hit (S q) _) Step).
    + replace (prefix++code_motion q (S q) m::script_rules (S q) finish (a::tail))
        with ((prefix++[code_motion q (S q) m])++script_rules (S q) finish (a::tail))
        by now rewrite <- app_assoc.
      change (cursor_steps (GraphProgram q
           ((prefix++[code_motion q (S q) m])++script_rules (S q) finish (a::tail)))
         (Cursor (S q) ml mf) (Cursor finish (fst t) (snd t))).
      (* cursor steps do not consult the start state. *)
      pose proof (IH (S q) finish ml mf t (prefix++[code_motion q (S q) m])
        ltac:(discriminate)
        ltac:(intros r I; apply in_app_or in I as [I|[<-|[]]];
          [specialize (B _ I);lia|cbn [code_motion rule_state];lia]) E) as T.
      clear IH E. induction T; [constructor|].
      econstructor;[exact H|exact IHT].
Qed.

Definition write_input_script x := Motion 0 0 GoRight :: literal_script x.
Definition specialize_closed_graph (p : graph_program) (x : Input) :=
  match x with
  | [] => p
  | _::_ => GraphProgram (graph_sink p)
     (graph_rules p ++ script_rules (graph_sink p) (graph_start p) (write_input_script x))
  end.
Lemma old_start_low : forall p, graph_start p < graph_sink p.
Proof.
  intros p. unfold graph_sink. apply Nat.lt_succ_r,graph_max_contains.
  simpl. now left.
Qed.
Lemma old_source_low : forall p r, In r (graph_rules p) -> rule_state r < graph_sink p.
Proof.
  intros p r I. unfold graph_sink. apply Nat.lt_succ_r,graph_max_contains.
  apply in_or_app;right. now apply in_map.
Qed.
Lemma old_next_low : forall p r, In r (graph_rules p) -> rule_next_state r < graph_sink p.
Proof.
  intros p r I. unfold graph_sink. apply Nat.lt_succ_r,graph_max_contains.
  apply in_or_app;left. simpl. right. now apply in_map.
Qed.
Lemma specialized_low_lookup : forall p x q a,
  q < graph_sink p -> find_rule (graph_rules (specialize_closed_graph p x)) q a =
    find_rule (graph_rules p) q a.
Proof.
  intros p [|v x] q a Q; [reflexivity|].
  cbn [specialize_closed_graph graph_rules]. rewrite lookup_rule_concat.
  destruct (find_rule (graph_rules p) q a); [reflexivity|].
  destruct (find_rule (script_rules (graph_sink p) (graph_start p) (write_input_script (v::x))) q a)
    as [r|] eqn:R;[|reflexivity].
  apply lookup_rule_found in R as (I & M). unfold rule_matches in M.
  apply andb_true_iff in M as [M _]. apply Nat.eqb_eq in M.
  pose proof (script_sources_ge _ _ _ _ I) as L. lia.
Qed.
Lemma specialized_native_matches : forall p x fuel s,
  snap_state s < graph_sink p ->
  native_run (specialize_closed_graph p x) s fuel = native_run p s fuel.
Proof.
  intros p x fuel. induction fuel as [|fuel IH];intros s Q;
    rewrite !native_run_lookup,specialized_low_lookup by exact Q.
  - reflexivity.
  - destruct (find_rule (graph_rules p) (snap_state s) (snap_head s)) as [r|] eqn:R;[|reflexivity].
    apply IH. apply lookup_rule_found in R as (I & _).
    pose proof (old_next_low _ _ I) as N.
    unfold rule_result. now destruct (rule_direction r).
Qed.
Definition rebase_snapshot s z :=
  Snapshot (snap_state s) (snap_left s) (snap_head s) (snap_right s) z.
Lemma run_rebased : forall p fuel s z,
  option_map (fun t => rebase_snapshot t 1%Z) (native_run p (rebase_snapshot s z) fuel) =
  option_map (fun t => rebase_snapshot t 1%Z) (native_run p s fuel).
Proof.
  intros p fuel. induction fuel as [|fuel IH];intros s z;
    rewrite !native_run_lookup;
    cbn [rebase_snapshot snap_state snap_head];
    destruct (find_rule (graph_rules p) (snap_state s) (snap_head s)) as [r|].
  - reflexivity.
  - reflexivity.
  - assert (E : rule_result (rebase_snapshot s z) r =
        rebase_snapshot (rule_result s r) (snap_base (rule_result (rebase_snapshot s z) r))).
    { unfold rule_result,rebase_snapshot. destruct s; destruct (rule_direction r); reflexivity. }
    rewrite E. apply IH.
  - reflexivity.
Qed.
Lemma run_halt_rebased : forall p s z,
 (exists fuel t, native_run p (rebase_snapshot s z) fuel = Some t) <->
 (exists fuel t, native_run p s fuel = Some t).
Proof.
  intros p s z. split;intros (fuel & t & E);
    pose proof (run_rebased p fuel s z) as Eq; rewrite E in Eq.
  - destruct (native_run p s fuel) as [u|] eqn:U;[now exists fuel,u|discriminate].
  - destruct (native_run p (rebase_snapshot s z) fuel) as [u|] eqn:U;[now exists fuel,u|discriminate].
Qed.

Theorem specialize_closed_graph_halts : forall p x,
  graph_halts_on (specialize_closed_graph p x) [] <-> graph_halts_on p x.
Proof.
  intros p [|a x];[reflexivity|].
  set (input := a::x).
  set (q := graph_sink p).
  set (m := specialize_closed_graph p input).
  set (init := native_initial p input).
  assert (Script : eval_script (write_input_script input) ([],[0]) = Some ([],0::input)).
  { unfold write_input_script. change (eval_script (literal_script (a::x)) ([0],[]) = Some ([],0::input)).
    now rewrite literal_script_correct. }
  pose proof (script_rules_execute (write_input_script input) q (graph_start p)
     [] [0] ([],0::input) (graph_rules p) ltac:(discriminate) (old_source_low p) Script) as T.
  change (cursor_steps m (Cursor q [] [0]) (Cursor (graph_start p) [] (0::input))) in T.
  destruct (cursor_steps_native _ _ _ 1%Z T eq_refl) as (z & Odd & Trace).
  assert (Init : graph_start m = q) by reflexivity.
  assert (Path : graph_steps m (graph_initial m []) (encode_config (rebase_snapshot init z))).
  { unfold graph_initial. rewrite Init. exact Trace. }
  change (graph_halts_on m [] <-> graph_halts_on p input).
  unfold graph_halts_on at 1.
  rewrite (graph_halt_after_prefix _ _ _ Path), native_halts_iff_graph.
  assert (Halt : graph_halts m (encode_config (rebase_snapshot init z)) <->
      exists fuel t, native_run m (rebase_snapshot init z) fuel = Some t).
  { split.
    - intros (g & R & F). destruct (native_run_complete _ _ _ R F
        (rebase_snapshot init z) eq_refl Odd) as (fuel & t & E & _). now exists fuel,t.
    - intros (fuel & t & E). exists (encode_config t).
      now apply (native_run_sound m fuel (rebase_snapshot init z) t Odd E). }
  rewrite Halt.
  change ((exists fuel t, native_run m (rebase_snapshot init z) fuel = Some t) <->
    (exists fuel t, native_run p init fuel = Some t)).
  rewrite <- (run_halt_rebased p init z).
  assert (Eq : forall fuel, native_run m (rebase_snapshot init z) fuel =
     native_run p (rebase_snapshot init z) fuel).
  { intro fuel. unfold m. apply specialized_native_matches. apply old_start_low. }
  split; intros (fuel & t & E);exists fuel,t;[now rewrite <- Eq|now rewrite Eq].
Qed.
