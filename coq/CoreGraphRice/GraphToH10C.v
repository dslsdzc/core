(* =====================================================================
   GraphToH10C.v — 图程序停机 -> 外部 H10C/RA_UNIV_HALT 的完整连接

   链条：
     graph_halts_on p x
       <-> tm_halts (compile_graph_program p) (tm_initial ...)
       <-> HaltsTM (ext_tm (compile_graph_program p) x) (enc_tape ...)
       <-> H10C_SAT (graph_to_h10c p x)
       <-> RA_UNIV_HALT (graph_to_h10c p x)
       <-> graph_halts_snapshot universal_graph_program_ra
             (ra_input (graph_to_h10c p x))
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat Vectors.Fin Vectors.Vector.
From Undecidability.TM Require Import TM.
From Undecidability.TM.Util Require Import TM_facts.
From Undecidability.Synthetic Require Import Definitions.
From Undecidability.MuRec.Util Require Import RA_UNIV_HALT.
From CoreGraphRice Require Import Base TM Graph GraphRewrite GraphCompleteness
  GraphTMCompile GraphHalting GraphHaltingSynthetic TMToExternal HaltTMToH10C UniversalRA.
Import ListNotations VectorNotations.
Local Open Scope nat_scope.
Unset Implicit Arguments.

Lemma tm_halts_iff_exists_computes : forall (m : tm) (x : Input),
  tm_halts m (tm_initial m x) <->
  exists y, tm_computes m x y.
Proof.
  intros m x. split.
  - intros [s' [Hsteps Hnone]].
    exists (tape_output s'). exists s'. split; [exact Hsteps|].
    split; [exact Hnone|reflexivity].
  - intros [y [s' [Hsteps [Hnone Hout]]]].
    exists s'. split; assumption.
Qed.

Lemma graph_halts_on_iff_tm_halts_compile : forall (p : graph_program)
    (x : Input),
  graph_halts_on p x <->
  tm_halts (compile_graph_program p)
    (tm_initial (compile_graph_program p) x).
Proof.
  intros p x.
  rewrite graph_halts_on_iff_computes.
  rewrite (tm_halts_iff_exists_computes (compile_graph_program p) x).
  split.
  - intros [y Hy]. exists y.
    apply (proj1 (graph_computes_iff_tm_computes p x y)). exact Hy.
  - intros [y Hy]. exists y.
    apply (proj2 (graph_computes_iff_tm_computes p x y)). exact Hy.
Qed.

Definition tm_to_haltTM (m : tm) (x : Input) : HaltTM_package 1 :=
  existT2 _ _ (ext_sigma (tm_input_bound m x)) (ext_tm m x)
    (Vector.cons (Undecidability.TM.TM.tape
       (Fin.t (tm_input_bound m x)))
       (enc_tape (ext_b m x) (tm_initial m x)) 0 (Vector.nil _)).

Lemma tm_halts_iff_HaltTM_package : forall (m : tm) (x : Input),
  tm_halts m (tm_initial m x) <->
  Undecidability.TM.TM.HaltTM 1 (tm_to_haltTM m x).
Proof.
  intros m x. unfold tm_to_haltTM, Undecidability.TM.TM.HaltTM. simpl.
  apply tm_halts_iff_HaltsTM.
Qed.

Definition graph_to_h10c (p : graph_program) (x : Input) : nat :=
  h10c_ra_index (h10c_reduce
    (tm_to_haltTM (compile_graph_program p) x)).

Theorem graph_halts_on_iff_RA_UNIV_HALT : forall (p : graph_program)
    (x : Input),
  graph_halts_on p x <-> RA_UNIV_HALT (graph_to_h10c p x).
Proof.
  intros p x. unfold graph_to_h10c.
  rewrite <- h10c_ra_index_correct.
  rewrite <- h10c_reduce_correct.
  rewrite <- tm_halts_iff_HaltTM_package.
  apply graph_halts_on_iff_tm_halts_compile.
Qed.

Theorem graph_halts_on_iff_universal_graph_snapshot :
  forall (p : graph_program) (x : Input),
  graph_halts_on p x <->
  graph_halts_snapshot universal_graph_program_ra
    (ra_input (graph_to_h10c p x)).
Proof.
  intros p x.
  rewrite graph_halts_on_iff_RA_UNIV_HALT.
  apply ra_univ_halt_iff_universal_graph_snapshot.
Qed.
