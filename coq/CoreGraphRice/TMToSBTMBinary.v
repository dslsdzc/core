(* =====================================================================
   TMToSBTM.v — 二进制 TM 到 SBTM 的输出保持编译

   复用 HaltTM_1_to_SBTM_HALT.SBTM_simulation：
   bool TM 的最终磁带 t' 被 SBTM 最终磁带 t''' 以 almost_eq 方式保留：

     almost_eq_tape t''' (encode_tape (Vector.hd t'))

   这是自建通用解释器编译链的第二段。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat Vectors.Fin Vectors.Vector.
From Undecidability.TM Require Import TM.
From Undecidability.TM.Reductions Require Import HaltTM_1_to_SBTM_HALT.
From Undecidability.TM.Util Require Import SBTM_facts.
From Undecidability.Shared.Libs.PSL.FiniteTypes Require Import FinTypesDef.
From CoreGraphRice Require Import Base TM SBTMExternal TMToExternal TMToBinary.
Import ListNotations VectorNotations.
Unset Implicit Arguments.

Definition sbtm_of_bool_tm (M : Undecidability.TM.TM.TM (finType_CS bool) 1)
    : SBTMExternal.SBTM :=
  projT1 (HaltTM_1_to_SBTM_HALT.SBTM_simulation M).

Definition sbtm_start_of_bool_tm
    (M : Undecidability.TM.TM.TM (finType_CS bool) 1)
    : Fin.t (SBTMExternal.num_states (sbtm_of_bool_tm M)) :=
  proj1_sig (projT2 (HaltTM_1_to_SBTM_HALT.SBTM_simulation M)).

Lemma sbtm_of_bool_tm_spec :
  forall (M : Undecidability.TM.TM.TM (finType_CS bool) 1)
    (q : Undecidability.TM.TM.state M)
    (t t' : Vector.t (Undecidability.TM.TM.tape (finType_CS bool)) 1),
  Undecidability.TM.TM.eval M (Undecidability.TM.TM.start M) t q t' ->
  exists k q' t'',
    SBTMExternal.steps (sbtm_of_bool_tm M) k
      (sbtm_start_of_bool_tm M,
       HaltTM_1_to_SBTM_HALT.encode_tape (Vector.hd t)) = Some (q', t'') /\
    SBTMExternal.steps (sbtm_of_bool_tm M) (S k)
      (sbtm_start_of_bool_tm M,
       HaltTM_1_to_SBTM_HALT.encode_tape (Vector.hd t)) = None /\
    SBTM_facts.almost_eq_tape t''
      (HaltTM_1_to_SBTM_HALT.encode_tape (Vector.hd t')).
Proof.
  intros M q t t' H.
  destruct (proj2_sig (projT2 (HaltTM_1_to_SBTM_HALT.SBTM_simulation M))) as
    [Hout _].
  specialize (Hout q t t'
    (HaltTM_1_to_SBTM_HALT.encode_tape (Vector.hd t))
    H
    (SBTM_facts.almost_eq_tape_refl _)).
  destruct Hout as [k [q' [t'' [Hsome [Hnone Heq]]]]].
  exists k, q', t''. split; [exact Hsome|]. split; assumption.
Qed.

Theorem bool_tm_to_sbtm_output :
  forall (M : Undecidability.TM.TM.TM (finType_CS bool) 1)
    (q : Undecidability.TM.TM.state M)
    (t t' : Vector.t (Undecidability.TM.TM.tape (finType_CS bool)) 1),
  Undecidability.TM.TM.eval M (Undecidability.TM.TM.start M) t q t' ->
  exists k t'',
    SBTMExternal.steps (sbtm_of_bool_tm M) k
      (sbtm_start_of_bool_tm M,
       HaltTM_1_to_SBTM_HALT.encode_tape (Vector.hd t)) = None /\
    SBTM_facts.almost_eq_tape t''
      (HaltTM_1_to_SBTM_HALT.encode_tape (Vector.hd t')).
Proof.
  intros M q t t' H.
  destruct (sbtm_of_bool_tm_spec M q t t' H) as [k [q' [t'' [_ [Hnone Heq]]]]].
  exists (S k), t''. split; assumption.
Qed.
