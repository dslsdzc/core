(* =====================================================================
   UniversalPrefixOutput.v — 前缀图程序的输出保持

   把一步前缀与 universal_graph_program_utm 的输出定理组合：
   固定图程序 universal_graph_program_prefix 在输入
     utm_input_code t = 1 :: map encode_bool (sbtm_right (encode_tape (utm_input t)))
   上输出 sbtm_tape_output t''，其中 t'' 是 universal_sbtm 的精确末带。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From Undecidability.L Require Import L.
From Undecidability.TM Require Import TM TM_facts UTM.
From Undecidability.TM.Reductions Require Import HaltTM_1_to_SBTM_HALT.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation
  GraphCompleteness GraphHalting GraphRice GraphProgramOfTMOutput UniversalGraphProgramOutput
  UniversalPrefix UniversalPrefixComplete UniversalPrefixUMT UTMInputShape
  SBTMToTM SBTMToTMSim UniversalSBTM SBTMExternal ChainToUTM LToUTMOutput
  TMToUTMDecode.
Import ListNotations.
Import L (term).
Local Open Scope nat_scope.

Definition utm_input_code (t : term) : Input :=
  1 :: map encode_bool (sbtm_right (encode_tape (utm_input t))).

Lemma same_tape_except_base_prefix : forall (t : term),
  same_tape_except_base
    {| snap_state := fin_to_nat universal_start;
       snap_left := [0];
       snap_head := 1;
       snap_right := map encode_bool (sbtm_right (encode_tape (utm_input t)));
       snap_base := 3 |}
    (snapshot_of_sbtm universal_start (encode_tape (utm_input t))).
Proof.
  intros t.
  unfold same_tape_except_base, snapshot_of_sbtm.
  rewrite utm_input_left, utm_input_head.
  simpl. repeat split; reflexivity.
Qed.

Theorem universal_prefix_output : forall (t : term) y,
  graph_computes_snapshot universal_graph_program_utm
    (snapshot_of_sbtm universal_start (encode_tape (utm_input t))) y ->
  graph_computes universal_graph_program_prefix (utm_input_code t) y.
Proof.
  intros t y Hcomp.
  set (s_utm := snapshot_of_sbtm universal_start (encode_tape (utm_input t))).
  set (s0 := {| snap_state := fin_to_nat universal_start;
                snap_left := [0];
                snap_head := 1;
                snap_right := map encode_bool
                  (sbtm_right (encode_tape (utm_input t)));
                snap_base := 3 |}).
  assert (Hstep : graph_step universal_graph_program_prefix
                    (graph_initial universal_graph_program_prefix
                       (utm_input_code t)) = Some (encode_config s0)).
  { unfold utm_input_code, s0. apply universal_prefix_step. }
  assert (Hsame : same_tape_except_base s0 s_utm).
  { unfold s0, s_utm. apply same_tape_except_base_prefix. }
  assert (Hsame' : same_tape_except_base s_utm s0).
  { unfold same_tape_except_base in Hsame |- *.
    destruct Hsame as [Hq [Hl [Hh Hr]]].
    repeat split; symmetry; assumption. }
  assert (Hv0 : valid_tm_config s0).
  { unfold s0, valid_tm_config. reflexivity. }
  assert (Hvutm : valid_tm_config s_utm).
  { unfold s_utm, snapshot_of_sbtm, valid_tm_config. reflexivity. }
  assert (Hlt : snap_state s0 < universal_prefix_start).
  { unfold s0, universal_prefix_start.
    eapply Nat.le_lt_trans.
    - apply Nat.le_max_r.
    - apply Nat.lt_succ_diag_r. }
  destruct (graph_computes_snapshot_same_tape_except_base
              (p := universal_graph_program_utm)
              (s1 := s_utm) (s2 := s0) (y := y)
              Hvutm Hv0 Hsame' Hcomp) as [g' [Hsteps' [Hnone' Hout']]].
  destruct (graph_run_complete universal_graph_program_utm
              (encode_config s0) g' Hsteps' Hnone') as [fuel Hrun].
  assert (Hrun_prefix : graph_run universal_graph_program_prefix
                          (encode_config s0) fuel = Some g').
  { rewrite (@graph_run_prefix_eq_utm s0 fuel Hv0 Hlt). exact Hrun. }
  apply graph_run_sound in Hrun_prefix.
  destruct Hrun_prefix as [Hsteps_prefix Hnone_prefix].
  exists g'. split.
  - econstructor; [exact Hstep|exact Hsteps_prefix].
  - split; [exact Hnone_prefix|exact Hout'].
Qed.

Theorem universal_graph_program_prefix_output :
  forall (t_input : term) (t' : Vector.t universal_tape 1) (q : state UTM),
  TM.eval UTM (start UTM) (singleton_tape (utm_input t_input)) q t' ->
  exists (k : nat)
         (q' : Fin.t (SBTMExternal.num_states universal_sbtm))
         (t'' : sbtm_tape),
    SBTMExternal.steps universal_sbtm k
      (universal_start, encode_tape (utm_input t_input)) = Some (q', t'') /\
    SBTMExternal.steps universal_sbtm (S k)
      (universal_start, encode_tape (utm_input t_input)) = None /\
    graph_computes universal_graph_program_prefix
      (utm_input_code t_input)
      (sbtm_tape_output t'').
Proof.
  intros t_input t' q Heval.
  destruct (universal_graph_program_utm_output
              (t := singleton_tape (utm_input t_input))
              (t' := t') (q := q) Heval) as
    [k [q' [t'' [Hsome [Hnone Hcomp]]]]].
  exists k, q', t''. split; [exact Hsome|].
  split; [exact Hnone|].
  apply universal_prefix_output. exact Hcomp.
Qed.

(* Any halt on the prefixed tape is a halt of the same fixed UTM simulation.
   The only prefix step changes the starting head/base, not the UTM program. *)
Theorem universal_prefix_output_iff : forall (t : term) y,
  graph_computes universal_graph_program_prefix (utm_input_code t) y <->
  graph_computes_snapshot universal_graph_program_utm
    (snapshot_of_sbtm universal_start (encode_tape (utm_input t))) y.
Proof.
  intros t y. split; [|apply universal_prefix_output].
  intros [g [Steps [Stop Out]]].
  set (s0 := {| snap_state := fin_to_nat universal_start;
                snap_left := [0]; snap_head := 1;
                snap_right := map encode_bool
                  (sbtm_right (encode_tape (utm_input t)));
                snap_base := 3 |}).
  assert (Step : graph_step universal_graph_program_prefix
    (graph_initial universal_graph_program_prefix (utm_input_code t)) =
    Some (encode_config s0)).
  { unfold utm_input_code, s0. apply universal_prefix_step. }
  assert (Rest : graph_steps universal_graph_program_prefix (encode_config s0) g).
  { inversion Steps as [g0 | g0 next last First Tail]; subst.
    - congruence.
    - rewrite Step in First. injection First as <-. exact Tail. }
  destruct (graph_run_complete _ _ _ Rest Stop) as [fuel Run].
  assert (V : valid_tm_config s0) by reflexivity.
  assert (Lt : snap_state s0 < universal_prefix_start).
  { unfold s0, universal_prefix_start. simpl.
    eapply Nat.le_lt_trans; [apply Nat.le_max_r|apply Nat.lt_succ_diag_r]. }
  rewrite (@graph_run_prefix_eq_utm s0 fuel V Lt) in Run.
  apply graph_run_sound in Run as [Simulating Stopped].
  eapply graph_computes_snapshot_same_tape_except_base; [exact V|reflexivity| |].
  - unfold s0. apply same_tape_except_base_prefix.
  - exists g. now repeat split.
Qed.

Theorem universal_prefix_halts_iff_utm : forall (t : term),
  graph_halts_on universal_graph_program_prefix (utm_input_code t) <->
  HaltUTM (utm_input t).
Proof.
  intro t. rewrite <- universal_tm_halts_iff_HaltUTM.
  rewrite graph_halts_on_iff_computes.
  assert (V : valid_tm_config
    (snapshot_of_sbtm universal_start (encode_tape (utm_input t)))) by reflexivity.
  split.
  - intros [y Run]. apply universal_prefix_output_iff in Run.
    unfold universal_graph_program_utm in Run.
    destruct (proj1 (@graph_computes_snapshot_graph_program_of_tm_iff
      universal_tm _ y V) Run) as [s [Steps [Stop _]]]. now exists s.
  - intros [s [Steps Stop]]. exists (tape_output s).
    apply universal_prefix_output_iff. unfold universal_graph_program_utm.
    apply (proj2 (@graph_computes_snapshot_graph_program_of_tm_iff universal_tm _ _ V)).
    exists s. repeat split; assumption || reflexivity.
Qed.
