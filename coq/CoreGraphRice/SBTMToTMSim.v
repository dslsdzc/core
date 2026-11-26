(* =====================================================================
   SBTMToTMSim.v — SBTM 到 tm 的单步模拟（构造路线阶段 1b）

   关系 sbtm_rel 忽略 snap_base；snap_base 只是图的编码元数据。
   本文件证明 tm_step 与 SBTM.step 同步，为下一步的多步/停机模拟
   提供基础。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat Vectors.Fin.
From CoreGraphRice Require Import Base TM SBTMExternal SBTMToTM.
Import ListNotations.
Local Open Scope nat_scope.

Definition sbtm_tape := (list bool * bool * list bool)%type.

Definition sbtm_config (M : SBTMExternal.SBTM) :=
  (Fin.t (SBTMExternal.num_states M) * sbtm_tape)%type.

Definition sbtm_left (t : sbtm_tape) : list bool := fst (fst t).
Definition sbtm_head (t : sbtm_tape) : bool := snd (fst t).
Definition sbtm_right (t : sbtm_tape) : list bool := snd t.

Arguments sbtm_left : simpl never.
Arguments sbtm_head : simpl never.
Arguments sbtm_right : simpl never.
Arguments SBTMExternal.mv : simpl never.

Definition snapshot_of_sbtm {n : nat} (q : Fin.t n)
    (t : sbtm_tape) : snapshot :=
  {| snap_state := fin_to_nat q;
     snap_left  := map encode_bool (sbtm_left t);
     snap_head  := encode_bool (sbtm_head t);
     snap_right := map encode_bool (sbtm_right t);
     snap_base  := 1 |}.

Definition sbtm_rel (M : SBTMExternal.SBTM) (s : snapshot)
    (c : sbtm_config M) : Prop :=
  snap_state s = fin_to_nat (fst c) /\
  snap_left s = map encode_bool (sbtm_left (snd c)) /\
  snap_head s = encode_bool (sbtm_head (snd c)) /\
  snap_right s = map encode_bool (sbtm_right (snd c)).

Lemma sbtm_left_triple : forall (ls : list bool) a rs,
  sbtm_left (ls, a, rs) = ls.
Proof. reflexivity. Qed.

Lemma sbtm_head_triple : forall (ls : list bool) a rs,
  sbtm_head (ls, a, rs) = a.
Proof. reflexivity. Qed.

Lemma sbtm_right_triple : forall (ls : list bool) a rs,
  sbtm_right (ls, a, rs) = rs.
Proof. reflexivity. Qed.

Lemma sbtm_rel_snapshot : forall M (q : Fin.t (SBTMExternal.num_states M))
    (t : sbtm_tape),
  sbtm_rel M (snapshot_of_sbtm q t) (q, t).
Proof. intros. unfold sbtm_rel, snapshot_of_sbtm. simpl. auto. Qed.

Lemma map_tail_encode : forall l : list bool,
  tail (map encode_bool l) = map encode_bool (tail l).
Proof. intros [| b bs]; reflexivity. Qed.

Lemma map_tail_match : forall l : list bool,
  (match map encode_bool l with
   | [] => []
   | _ :: rest => rest
   end) = map encode_bool (tail l).
Proof. intros [| b bs]; reflexivity. Qed.

Lemma map_head_encode : forall l : list bool,
  (match map encode_bool l with
   | [] => 0%nat
   | x :: _ => x
   end) =
  encode_bool (match l with [] => false | x :: _ => x end).
Proof. intros [| b bs]; reflexivity. Qed.

Lemma sbtm_mv_left_left : forall (ls : list bool) a rs,
  sbtm_left (SBTMExternal.mv SBTMExternal.go_left (ls, a, rs)) = tail ls.
Proof. intros [| l ls] a rs; reflexivity. Qed.

Lemma sbtm_mv_left_head : forall (ls : list bool) a rs,
  sbtm_head (SBTMExternal.mv SBTMExternal.go_left (ls, a, rs)) =
  match ls with [] => false | l :: _ => l end.
Proof. intros [| l ls] a rs; reflexivity. Qed.

Lemma sbtm_mv_left_right : forall (ls : list bool) a rs,
  sbtm_right (SBTMExternal.mv SBTMExternal.go_left (ls, a, rs)) = a :: rs.
Proof. intros [| l ls] a rs; reflexivity. Qed.

Lemma sbtm_mv_right_left : forall (ls : list bool) a rs,
  sbtm_left (SBTMExternal.mv SBTMExternal.go_right (ls, a, rs)) = a :: ls.
Proof. intros ls a [| r rs]; reflexivity. Qed.

Lemma sbtm_mv_right_head : forall (ls : list bool) a rs,
  sbtm_head (SBTMExternal.mv SBTMExternal.go_right (ls, a, rs)) =
  match rs with [] => false | r :: _ => r end.
Proof. intros ls a [| r rs]; reflexivity. Qed.

Lemma sbtm_mv_right_right : forall (ls : list bool) a rs,
  sbtm_right (SBTMExternal.mv SBTMExternal.go_right (ls, a, rs)) = tail rs.
Proof. intros ls a [| r rs]; reflexivity. Qed.

Lemma tm_step_sbtm_rel : forall M (s : snapshot)
    (c : sbtm_config M),
  sbtm_rel M s c ->
  match tm_step (compile_sbtm M (fst c)) s with
  | None => SBTMExternal.step M c = None
  | Some s' =>
    exists c', SBTMExternal.step M c = Some c' /\ sbtm_rel M s' c'
  end.
Proof.
  intros M s [q t] Hrel.
  destruct t as [[ls a] rs].
  unfold sbtm_rel in Hrel. simpl in Hrel.
  destruct Hrel as [Hs [Hl [Hh Hr]]].
  destruct s as [st sl sh sr sb]. simpl in *.
  subst st. subst sl. subst sh. subst sr.
  rewrite sbtm_left_triple, sbtm_head_triple, sbtm_right_triple.
  unfold compile_sbtm. simpl.
  unfold tm_step. simpl.
  unfold SBTMExternal.step.
  change (sbtm_head (ls, a, rs)) with a.
  destruct (SBTMExternal.trans' M (q, a)) as [[[q' a'] d]|] eqn:Etrans.
  - (* 有转移 *)
    pose (i := {| ins_state  := fin_to_nat q;
                  ins_symbol := encode_bool a;
                  ins_next   := fin_to_nat q';
                  ins_write  := encode_bool a';
                  ins_dir    := sbtm_dir_to_direction d |}).
    assert (Hi : instruction_of M q a = Some i).
    { unfold instruction_of, i. rewrite Etrans. reflexivity. }
    rewrite (find_instruction_of_some M q a i Hi).
    destruct d.
    + (* go_left *)
      simpl. exists (q', SBTMExternal.mv SBTMExternal.go_left (ls, a', rs)).
      split; [reflexivity|].
      unfold sbtm_rel. simpl.
      split; [reflexivity|]. split.
      * rewrite sbtm_mv_left_left. rewrite map_tail_match. reflexivity.
      * split.
        -- rewrite sbtm_mv_left_head. rewrite map_head_encode. reflexivity.
        -- rewrite sbtm_mv_left_right. simpl. reflexivity.
    + (* go_right *)
      simpl. exists (q', SBTMExternal.mv SBTMExternal.go_right (ls, a', rs)).
      split; [reflexivity|].
      unfold sbtm_rel. simpl.
      split; [reflexivity|]. split.
      * rewrite sbtm_mv_right_left. simpl. reflexivity.
      * split.
        -- rewrite sbtm_mv_right_head. rewrite map_head_encode. reflexivity.
        -- rewrite sbtm_mv_right_right. rewrite map_tail_match. reflexivity.
  - (* 无转移 *)
    assert (Hi : instruction_of M q a = None).
    { unfold instruction_of. rewrite Etrans. reflexivity. }
    rewrite (find_instruction_of_none M q a Hi).
    reflexivity.
Qed.

Lemma tm_step_sbtm_some_inv : forall M s c s',
  sbtm_rel M s c ->
  tm_step (compile_sbtm M (fst c)) s = Some s' ->
  exists c', SBTMExternal.step M c = Some c' /\ sbtm_rel M s' c'.
Proof.
  intros. pose proof (tm_step_sbtm_rel M s c H) as Hsim.
  rewrite H0 in Hsim. simpl in Hsim. exact Hsim.
Qed.

Lemma tm_step_sbtm_none_inv : forall M s c,
  sbtm_rel M s c ->
  tm_step (compile_sbtm M (fst c)) s = None ->
  SBTMExternal.step M c = None.
Proof.
  intros. pose proof (tm_step_sbtm_rel M s c H) as Hsim.
  rewrite H0 in Hsim. simpl in Hsim. exact Hsim.
Qed.

(* ---------------------------------------------------------------------
   4. 多步与停机
   --------------------------------------------------------------------- *)

Lemma steps_succ : forall M k c,
  SBTMExternal.steps M (S k) c =
  match SBTMExternal.steps M k c with
  | Some c' => SBTMExternal.step M c'
  | None => None
  end.
Proof.
  intros. unfold SBTMExternal.steps. simpl. reflexivity.
Qed.

Lemma steps_step : forall M k c c',
  SBTMExternal.step M c = Some c' ->
  SBTMExternal.steps M (S k) c = SBTMExternal.steps M k c'.
Proof.
  intros M k. induction k as [| k IH]; intros c c' Hstep.
  - rewrite steps_succ. simpl. rewrite Hstep. reflexivity.
  - rewrite steps_succ.
    rewrite (IH c c' Hstep).
    rewrite <- steps_succ. reflexivity.
Qed.

Lemma tm_steps_snoc : forall m s t u,
  tm_steps m s t -> tm_step m t = Some u -> tm_steps m s u.
Proof.
  intros m s t u Hsteps Hstep.
  induction Hsteps as [s | s s1 t Hstep1 Hsteps IH].
  - econstructor; [exact Hstep|constructor].
  - econstructor; [exact Hstep1|apply IH; exact Hstep].
Qed.

(* 若 SBTM 在 k 步内停机，则 tm 也停机；否则给出对应的 tm 路径。 *)
Lemma sbtm_steps_sim : forall M k c s,
  sbtm_rel M s c ->
  match SBTMExternal.steps M k c with
  | None => tm_halts (compile_sbtm M (fst c)) s
  | Some c' =>
    exists s', tm_steps (compile_sbtm M (fst c)) s s' /\ sbtm_rel M s' c'
  end.
Proof.
  intros M k. induction k as [| k IH]; intros c s Hrel.
  - unfold SBTMExternal.steps. simpl.
    exists s. split; [constructor|exact Hrel].
  - rewrite steps_succ.
    destruct (SBTMExternal.steps M k c) as [c0|] eqn:E.
    + pose proof (IH c s Hrel) as Hsim. rewrite E in Hsim.
      destruct Hsim as [s0 [Hsteps Hrel0]].
      destruct (tm_step (compile_sbtm M (fst c0)) s0) as [s1|] eqn:Etm.
      * destruct (tm_step_sbtm_some_inv M s0 c0 s1 Hrel0 Etm)
          as [c1 [Hsbtm Hrel1]].
        rewrite Hsbtm. simpl. exists s1. split.
        -- eapply tm_steps_snoc; [exact Hsteps|exact Etm].
        -- exact Hrel1.
      * pose proof (tm_step_sbtm_none_inv M s0 c0 Hrel0 Etm) as Hsbtm.
        rewrite Hsbtm. unfold tm_halts. exists s0. split.
        -- exact Hsteps.
        -- exact Etm.
    + pose proof (IH c s Hrel) as Hsim. rewrite E in Hsim.
      exact Hsim.
Qed.

(* 反向：tm 的有限运行路径对应一个 SBTM 燃料步数。 *)
Lemma tm_steps_sbtm_steps : forall M s s' c,
  sbtm_rel M s c ->
  tm_steps (compile_sbtm M (fst c)) s s' ->
  exists k c',
    SBTMExternal.steps M k c = Some c' /\ sbtm_rel M s' c'.
Proof.
  intros M s s' c Hrel Hsteps.
  remember (compile_sbtm M (fst c)) as m eqn:Em.
  revert c Hrel Em.
  induction Hsteps as [s | s s1 s' Hstep Hsteps IH]; intros c Hrel Em.
  - exists 0%nat, c. split; [reflexivity|exact Hrel].
  - rewrite Em in Hstep.
    destruct (tm_step_sbtm_some_inv M s c s1 Hrel Hstep)
      as [c1 [Hsbtm Hrel1]].
    assert (Em1 : m = compile_sbtm M (fst c1)).
    { rewrite Em. reflexivity. }
    destruct (IH c1 Hrel1 Em1) as [k [c' [Hsteps' Hrel']]].
    exists (S k), c'. split.
    + rewrite (steps_step M k c c1 Hsbtm). exact Hsteps'.
    + exact Hrel'.
Qed.

Definition sbtm_halts (M : SBTMExternal.SBTM) (c : sbtm_config M) : Prop :=
  exists k, SBTMExternal.steps M k c = None.

Theorem sbtm_halts_iff_tm_halts : forall M c s,
  sbtm_rel M s c ->
  sbtm_halts M c <-> tm_halts (compile_sbtm M (fst c)) s.
Proof.
  intros M c s Hrel. split.
  - intros [k Hk].
    pose proof (sbtm_steps_sim M k c s Hrel) as Hsim.
    rewrite Hk in Hsim. exact Hsim.
  - intros [s' [Hsteps Hnone]].
    destruct (tm_steps_sbtm_steps M s s' c Hrel Hsteps)
      as [k [c' [Hsteps' Hrel']]].
    pose proof (tm_step_sbtm_none_inv M s' c' Hrel' Hnone) as Hsbtm.
    exists (S k).
    rewrite steps_succ. rewrite Hsteps'. simpl. exact Hsbtm.
Qed.
