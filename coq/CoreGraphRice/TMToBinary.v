(* =====================================================================
   TMToBinary.v — 外部 TM 到二进制 TM 的输出保持编译

   复用 Arbitrary_to_Binary.binary_simulation：
   外部 TM M 的最终磁带 t' 被映射为 encode_tape' t'。
   这是自建通用解释器编译链的第一段。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat Vectors.Fin Vectors.Vector.
From Undecidability.TM Require Import TM.
From Undecidability.TM.Reductions Require Import Arbitrary_to_Binary.
From Undecidability.TM.Util Require Import TM_facts.
From CoreGraphRice Require Import Base TM TMToExternal.
Import ListNotations VectorNotations.
Unset Implicit Arguments.

Lemma hd_nth_1 : forall {A : Type} (v : Vector.t A 1),
  Vector.hd v = Vector.nth v (@Fin.F1 0).
Proof.
  intros A v.
  apply (Vector.caseS' v). intros a v0.
  inversion v0. reflexivity.
Qed.

Definition bool_tm_of_external {Σ : finType}
    (M : Undecidability.TM.TM.TM Σ 1)
    : Undecidability.TM.TM.TM (finType_CS bool) 1 :=
  proj1_sig (Arbitrary_to_Binary.binary_simulation M).

Lemma bool_tm_of_external_output : forall {Σ : finType}
    (M : Undecidability.TM.TM.TM Σ 1)
    (q : Undecidability.TM.TM.state M)
    (t t' : Vector.t (Undecidability.TM.TM.tape Σ) 1),
  Undecidability.TM.TM.eval M (Undecidability.TM.TM.start M) t q t' ->
  exists q',
    Undecidability.TM.TM.eval (bool_tm_of_external M)
      (Undecidability.TM.TM.start (bool_tm_of_external M))
      [| Arbitrary_to_Binary.encode_tape' (Vector.nth t Fin0) |] q'
      [| Arbitrary_to_Binary.encode_tape' (Vector.nth t' (@Fin.F1 0)) |].
Proof.
  intros Σ M q t t' H.
  destruct (proj2_sig (Arbitrary_to_Binary.binary_simulation M)) as
    [Hout _].
  unfold bool_tm_of_external. exact (Hout q t t' H).
Qed.

Theorem tm_computes_to_bool_tm_output : forall (m : tm) (x : Input) (y : Output),
  tm_computes m x y ->
  exists t' q',
    Undecidability.TM.TM.eval
      (bool_tm_of_external (ext_tm m x))
      (Undecidability.TM.TM.start (bool_tm_of_external (ext_tm m x)))
      [| Arbitrary_to_Binary.encode_tape'
           (enc_tape (ext_b m x) (tm_initial m x)) |]
      q'
      [| Arbitrary_to_Binary.encode_tape' (Vector.nth t' (@Fin.F1 0)) |] /\
    proj_tape (ext_b m x) (Vector.nth t' (@Fin.F1 0)) = y.
Proof.
  intros m x y Hcomp.
  destruct (tm_computes_implies_HaltsTM_output m x y Hcomp)
    as [t' [Heval Hproj]].
  destruct (bool_tm_of_external_output (ext_tm m x) None
              (Vector.cons (Undecidability.TM.TM.tape
                 (ext_sigma (tm_input_bound m x)))
                 (enc_tape (ext_b m x) (tm_initial m x)) 0 (Vector.nil _))
              t' Heval) as [q' Hbool].
  assert (Hproj' : proj_tape (ext_b m x) (Vector.nth t' (@Fin.F1 0)) = y).
  { rewrite <- hd_nth_1. exact Hproj. }
  exists t', q'. split.
  - exact Hbool.
  - exact Hproj'.
Qed.
