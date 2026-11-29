(* =====================================================================
   GraphTMCompile.v — 图程序到 tm 的编译（构造路线阶段 3a）

   graph_computes 从 graph_initial p x 出发，它是 encode_config 的规范图。
   规范图上的 graph_step 与 tm_step 使用同一套 snapshot 语义；因此图程序
   的规则表可以直接翻译成 tm 的指令表：

     graph_rule_to_instruction
     compile_graph_program : graph_program -> tm

   本文件证明图程序与其编译 tm 的计算语义等价：
     graph_computes p x y <-> tm_computes (compile_graph_program p) x y.

   这给出了图程序 -> tm 的语义编译。图级通用解释器/固定通用 tm 的
   输入编码在阶段 3b 继续。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphFacts GraphRewrite
  Encoding Simulation GraphCompleteness GraphRice.
Import ListNotations.
Local Open Scope nat_scope.
Open Scope Z_scope.

(* ---------------------------------------------------------------------
   1. 规则表编译
   --------------------------------------------------------------------- *)

Definition graph_rule_to_instruction (r : graph_rule) : instruction :=
  {| ins_state  := rule_state r;
     ins_symbol := rule_symbol r;
     ins_next   := rule_next_state r;
     ins_write  := rule_write_symbol r;
     ins_dir    := rule_direction r |}.

Definition compile_graph_program (p : graph_program) : tm :=
  {| tm_start  := graph_start p;
     tm_finals := [];
     tm_code   := map graph_rule_to_instruction (graph_rules p) |}.

Lemma graph_rule_matches : forall r q a,
  matchesb (graph_rule_to_instruction r) q a = rule_matches r q a.
Proof. intros. reflexivity. Qed.

Lemma find_instruction_map_graph_rules : forall rules q a,
  find_instruction (map graph_rule_to_instruction rules) q a =
  option_map graph_rule_to_instruction (find_rule rules q a).
Proof.
  induction rules as [| r rs IH]; intros q a; simpl.
  - reflexivity.
  - rewrite graph_rule_matches.
    destruct (rule_matches r q a); simpl; [reflexivity|apply IH].
Qed.

Lemma tm_step_compile_graph : forall p s,
  tm_step (compile_graph_program p) s =
  match find_rule (graph_rules p) (snap_state s) (snap_head s) with
  | Some r => Some (rule_result s r)
  | None => None
  end.
Proof.
  intros p s. unfold tm_step, compile_graph_program. simpl.
  rewrite find_instruction_map_graph_rules.
  destruct (find_rule (graph_rules p) (snap_state s) (snap_head s))
    as [r|] eqn:E; simpl.
  - unfold rule_result. destruct (rule_direction r); reflexivity.
  - reflexivity.
Qed.

Lemma graph_step_compile : forall p s,
  valid_tm_config s ->
  graph_step p (encode_config s) =
  option_map encode_config (tm_step (compile_graph_program p) s).
Proof.
  intros p s Hvalid.
  rewrite graph_step_encode_rule_cases; [|exact Hvalid].
  rewrite tm_step_compile_graph.
  destruct (find_rule (graph_rules p) (snap_state s) (snap_head s));
    reflexivity.
Qed.

(* ---------------------------------------------------------------------
   2. tm 的 fuel 语义
   --------------------------------------------------------------------- *)

Fixpoint tm_run (m : tm) (s : snapshot) (fuel : nat) : option snapshot :=
  match fuel with
  | 0%nat =>
    match tm_step m s with
    | None => Some s
    | Some _ => None
    end
  | S k =>
    match tm_step m s with
    | None => Some s
    | Some s' => tm_run m s' k
    end
  end.

Lemma tm_run_stopped : forall m s,
  tm_step m s = None ->
  forall fuel, tm_run m s fuel = Some s.
Proof.
  intros m s Hstep [| k]; simpl; rewrite Hstep; reflexivity.
Qed.

Lemma tm_run_sound : forall m s fuel s',
  tm_run m s fuel = Some s' ->
  tm_steps m s s' /\ tm_step m s' = None.
Proof.
  intros m s fuel. revert s. induction fuel as [| k IH];
    intros s s' Hrun.
  - simpl in Hrun.
    destruct (tm_step m s) as [s1|] eqn:E; [discriminate Hrun|].
    injection Hrun as Hrun. subst s'.
    split; [constructor|exact E].
  - simpl in Hrun.
    destruct (tm_step m s) as [s1|] eqn:E.
    + pose proof (IH s1 s' Hrun) as [Hsteps Hnone].
      split; [econstructor; eauto|exact Hnone].
    + injection Hrun as Hrun. subst s'.
      split; [constructor|exact E].
Qed.

Lemma tm_run_complete : forall m s s',
  tm_steps m s s' ->
  tm_step m s' = None ->
  exists fuel, tm_run m s fuel = Some s'.
Proof.
  intros m s s' Hsteps. induction Hsteps as [s | s s1 s' Hstep Hsteps IH];
    intros Hnone.
  - exists 0%nat. simpl. rewrite Hnone. reflexivity.
  - destruct (IH Hnone) as [k Hk].
    exists (S k). simpl. rewrite Hstep. exact Hk.
Qed.

Lemma tm_run_valid : forall m s fuel s',
  valid_tm_config s ->
  tm_run m s fuel = Some s' ->
  valid_tm_config s'.
Proof.
  intros m s fuel. revert s. induction fuel as [| k IH];
    intros s s' Hvalid Hrun.
  - simpl in Hrun.
    destruct (tm_step m s) as [s1|] eqn:E; [discriminate Hrun|].
    injection Hrun as Hrun. subst s'. exact Hvalid.
  - simpl in Hrun.
    destruct (tm_step m s) as [s1|] eqn:E.
    + apply (IH s1 s').
      * eapply tm_step_preserves_base_odd; eauto.
      * exact Hrun.
    + injection Hrun as Hrun. subst s'. exact Hvalid.
Qed.

Lemma tm_initial_compile_graph : forall p x,
  tm_initial (compile_graph_program p) x =
  {| snap_state := graph_start p;
     snap_left  := [];
     snap_head  := 0%nat;
     snap_right := x;
     snap_base  := 1 |}.
Proof. reflexivity. Qed.

Lemma graph_initial_compile_tm : forall p x,
  graph_initial p x =
  encode_config (tm_initial (compile_graph_program p) x).
Proof. reflexivity. Qed.

(* ---------------------------------------------------------------------
   3. graph_run 与 tm_run 同步
   --------------------------------------------------------------------- *)

Lemma graph_run_compile : forall p s fuel,
  valid_tm_config s ->
  graph_run p (encode_config s) fuel =
  option_map encode_config
    (tm_run (compile_graph_program p) s fuel).
Proof.
  intros p s fuel. revert s. induction fuel as [| k IH];
    intros s Hvalid.
  - simpl. rewrite graph_step_compile; [|exact Hvalid].
    destruct (tm_step (compile_graph_program p) s) as [s'|] eqn:E;
      simpl; reflexivity.
  - simpl. rewrite graph_step_compile; [|exact Hvalid].
    destruct (tm_step (compile_graph_program p) s) as [s'|] eqn:E;
      simpl.
    + apply (IH s').
      eapply tm_step_preserves_base_odd; eauto.
    + reflexivity.
Qed.

(* ---------------------------------------------------------------------
   4. 计算语义等价
   --------------------------------------------------------------------- *)

Lemma graph_computes_iff_graph_run : forall p x y,
  graph_computes p x y <->
  exists fuel g,
    graph_run p (graph_initial p x) fuel = Some g /\
    decode_output g = Some y.
Proof.
  intros p x y. split.
  - intros [g [Hsteps [Hnone Hout]]].
    destruct (graph_run_complete p (graph_initial p x) g Hsteps Hnone)
      as [fuel Hrun].
    exists fuel, g. split; [exact Hrun|exact Hout].
  - intros [fuel [g [Hrun Hout]]].
    apply graph_run_sound in Hrun. destruct Hrun as [Hsteps Hnone].
    exists g. split; [exact Hsteps|split; [exact Hnone|exact Hout]].
Qed.

Lemma tm_computes_run_direct : forall m x y,
  tm_computes m x y <->
  exists fuel s,
    tm_run m (tm_initial m x) fuel = Some s /\ tape_output s = y.
Proof.
  intros m x y. split.
  - intros [s [Hsteps [Hnone Hout]]].
    destruct (tm_run_complete m (tm_initial m x) s Hsteps Hnone)
      as [fuel Hrun].
    exists fuel, s. split; [exact Hrun|exact Hout].
  - intros [fuel [s [Hrun Hout]]].
    apply tm_run_sound in Hrun. destruct Hrun as [Hsteps Hnone].
    exists s. split; [exact Hsteps|split; [exact Hnone|exact Hout]].
Qed.

Theorem graph_computes_iff_tm_computes : forall p x y,
  graph_computes p x y <->
  tm_computes (compile_graph_program p) x y.
Proof.
  intros p x y.
  rewrite graph_computes_iff_graph_run.
  rewrite tm_computes_run_direct.
  split.
  - intros [fuel [g [Hrun Hout]]].
    rewrite graph_initial_compile_tm in Hrun.
    pose proof (tm_initial_valid (compile_graph_program p) x) as Hv.
    pose proof (graph_run_compile p (tm_initial (compile_graph_program p) x)
                  fuel Hv) as Hcompile.
    rewrite Hcompile in Hrun.
    destruct (tm_run (compile_graph_program p)
                (tm_initial (compile_graph_program p) x) fuel) as [s|] eqn:E.
    + injection Hrun as Hg. subst g.
      exists fuel, s. split; [exact E|].
      pose proof (tm_run_valid (compile_graph_program p)
                    (tm_initial (compile_graph_program p) x) fuel s Hv E)
        as Hs.
      apply decode_output_encode in Hs.
      rewrite Hs in Hout. injection Hout as Hout. exact Hout.
    + discriminate Hrun.
  - intros [fuel [s [Hrun Hout]]].
    exists fuel, (encode_config s). split.
    + rewrite graph_initial_compile_tm.
      pose proof (tm_initial_valid (compile_graph_program p) x) as Hv.
      pose proof (graph_run_compile p (tm_initial (compile_graph_program p) x)
                    fuel Hv) as Hcompile.
      rewrite Hcompile. rewrite Hrun. reflexivity.
    + rewrite <- Hout.
      apply decode_output_encode.
      eapply tm_run_valid; eauto.
      apply tm_initial_valid.
Qed.

(* =====================================================================
   5. tm -> 图程序（反向编译）
   ===================================================================== *)

Definition graph_rule_of_instruction (i : instruction) : graph_rule :=
  {| rule_state        := ins_state i;
     rule_symbol       := ins_symbol i;
     rule_next_state   := ins_next i;
     rule_write_symbol := ins_write i;
     rule_direction    := ins_dir i |}.

Lemma graph_rule_roundtrip : forall i,
  graph_rule_to_instruction (graph_rule_of_instruction i) = i.
Proof. intros []; reflexivity. Qed.

Definition graph_program_of_tm (m : tm) : graph_program :=
  {| graph_start := tm_start m;
     graph_rules  :=
       filter (fun r => negb (is_final m (ins_state (graph_rule_to_instruction r))))
         (map graph_rule_of_instruction (tm_code m)) |}.

Lemma compile_graph_program_of_tm_code : forall m,
  tm_code (compile_graph_program (graph_program_of_tm m)) =
  filter (fun i => negb (is_final m (ins_state i))) (tm_code m).
Proof.
  intros m. unfold compile_graph_program, graph_program_of_tm. simpl.
  induction (tm_code m) as [| i rest IH]; simpl.
  - reflexivity.
  - destruct (is_final m (ins_state i)) eqn:E; simpl.
    + exact IH.
    + f_equal; [apply graph_rule_roundtrip|exact IH].
Qed.

Lemma find_instruction_skip_final : forall m code q a,
  is_final m q = false ->
  find_instruction
    (filter (fun i => negb (is_final m (ins_state i))) code) q a =
  find_instruction code q a.
Proof.
  intros m code. induction code as [| i rest IH]; intros q a Hq; simpl.
  - reflexivity.
  - destruct (is_final m (ins_state i)) eqn:Ei; simpl.
    + (* 丢弃 final 状态的指令；它不可能匹配非 final 的 q *)
      assert (Hm : matchesb i q a = false).
      { unfold matchesb. apply andb_false_iff. left.
        apply Nat.eqb_neq. intro H. subst q. rewrite Ei in Hq. discriminate. }
      rewrite Hm. apply IH; exact Hq.
    + destruct (matchesb i q a); [reflexivity|apply IH; exact Hq].
Qed.

Lemma find_instruction_filter_final_none : forall m code q a,
  is_final m q = true ->
  find_instruction
    (filter (fun i => negb (is_final m (ins_state i))) code) q a = None.
Proof.
  intros m code. induction code as [| i rest IH]; intros q a Hq; simpl.
  - reflexivity.
  - destruct (is_final m (ins_state i)) eqn:Ei; simpl.
    + apply IH; exact Hq.
    + destruct (matchesb i q a) eqn:Em.
      * apply matchesb_true_iff in Em. destruct Em as [Hs _].
        rewrite Hs in Ei. rewrite Hq in Ei. discriminate.
      * apply IH; exact Hq.
Qed.

Lemma tm_step_graph_program_of_tm : forall m s,
  tm_step (compile_graph_program (graph_program_of_tm m)) s = tm_step m s.
Proof.
  intros m s. unfold tm_step.
  rewrite compile_graph_program_of_tm_code.
  destruct (is_final m (snap_state s)) eqn:E.
  - rewrite (find_instruction_filter_final_none m (tm_code m)
               (snap_state s) (snap_head s) E).
    reflexivity.
  - rewrite (find_instruction_skip_final m (tm_code m)
               (snap_state s) (snap_head s) E).
    reflexivity.
Qed.

Lemma tm_run_graph_program_of_tm : forall m s fuel,
  tm_run (compile_graph_program (graph_program_of_tm m)) s fuel =
  tm_run m s fuel.
Proof.
  intros m s fuel. revert s. induction fuel as [| k IH]; intros s.
  - simpl. rewrite tm_step_graph_program_of_tm. reflexivity.
  - simpl. rewrite tm_step_graph_program_of_tm.
    destruct (tm_step m s) as [s'|]; simpl; [apply IH|reflexivity].
Qed.

Lemma tm_initial_graph_program_of_tm : forall m x,
  tm_initial (compile_graph_program (graph_program_of_tm m)) x =
  tm_initial m x.
Proof. reflexivity. Qed.

Theorem tm_computes_graph_program_of_tm : forall m x y,
  tm_computes m x y <->
  tm_computes (compile_graph_program (graph_program_of_tm m)) x y.
Proof.
  intros m x y.
  rewrite (tm_computes_run_direct m x y).
  rewrite (tm_computes_run_direct
             (compile_graph_program (graph_program_of_tm m)) x y).
  symmetry.
  split.
  - intros [fuel [s [Hrun Hout]]].
    exists fuel, s. split; [|exact Hout].
    rewrite tm_initial_graph_program_of_tm in Hrun.
    rewrite tm_run_graph_program_of_tm in Hrun.
    exact Hrun.
  - intros [fuel [s [Hrun Hout]]].
    exists fuel, s. split; [|exact Hout].
    rewrite tm_initial_graph_program_of_tm.
    rewrite tm_run_graph_program_of_tm.
    exact Hrun.
Qed.

Theorem graph_computes_graph_program_of_tm : forall m x y,
  graph_computes (graph_program_of_tm m) x y <-> tm_computes m x y.
Proof.
  intros m x y.
  rewrite graph_computes_iff_tm_computes.
  symmetry. apply tm_computes_graph_program_of_tm.
Qed.
