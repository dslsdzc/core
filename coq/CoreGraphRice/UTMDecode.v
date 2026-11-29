(* =====================================================================
   UTMDecode.v — 固定 UTM 二进制末带的字面解码

   把 UTM 末带（encode_tape' 的内层单带）解回
   EncodeTapes.encode_tapes 的 5 带向量，再解回 MMA 计数器。
   只处理 MMA 计数器实际使用的 midtape / rightof 形态。
   ===================================================================== *)

From Stdlib Require Import List PeanoNat Lia Bool Vectors.Vector Vectors.Fin.
Import ListNotations.
From Undecidability.TM Require Import TM TM_facts.
From Undecidability.TM.Reductions Require Import MMA_HALTING_n_to_HaltTM_n
  mTM_to_TM Arbitrary_to_Binary.
From Undecidability.Shared.Libs.PSL.Vectors Require Import Vectors.
From CoreGraphRice Require Import TMToBinaryDecode MMADecode LToUTMOutput.
Import VectorNotations2.
Local Open Scope vector.
Local Open Scope nat_scope.
Module MMA_TM := MMA_HALTING_n_to_HaltTM_n.Argument.

(* ---------------------------------------------------------------------
   1. sigTape 列表的解析（EncodeTapes.encode_tape 的逆）
   --------------------------------------------------------------------- *)

Lemma last_snoc' {A : Type} (l : list A) (x : A) :
  forall d : A, last (l ++ [x]) d = x.
Proof. intros d. apply last_last. Qed.

Lemma removelast_snoc' {A : Type} (l : list A) (x : A) :
  removelast (l ++ [x]) = l.
Proof. apply removelast_last. Qed.

Fixpoint take_unmarked {Σ : Type} (l : list (EncodeTapes.sigTape Σ))
    : list Σ * list (EncodeTapes.sigTape Σ) :=
  match l with
  | EncodeTapes.UnmarkedSymbol s :: rest =>
    let '(ss, rest') := take_unmarked rest in (s :: ss, rest')
  | _ => ([], l)
  end.

Lemma take_unmarked_map_marked {Σ : Type} (ss : list Σ) (m : Σ)
    (rest : list (EncodeTapes.sigTape Σ)) :
  take_unmarked
    (map EncodeTapes.UnmarkedSymbol ss ++
     EncodeTapes.MarkedSymbol m :: rest) =
  (ss, EncodeTapes.MarkedSymbol m :: rest).
Proof.
  induction ss as [| s ss IH]; simpl.
  - reflexivity.
  - rewrite IH. reflexivity.
Qed.

Lemma take_unmarked_map_right {Σ : Type} (ss : list Σ) (b : bool) :
  take_unmarked
    (map EncodeTapes.UnmarkedSymbol ss ++ [EncodeTapes.RightBlank b]) =
  (ss, [EncodeTapes.RightBlank b]).
Proof.
  induction ss as [| s ss IH]; simpl.
  - reflexivity.
  - rewrite IH. reflexivity.
Qed.

Definition decode_sigTape {Σ : Type} (l : list (EncodeTapes.sigTape Σ))
    : option (tape Σ) :=
  match l with
  | EncodeTapes.NilBlank :: [] => Some niltape
  | EncodeTapes.LeftBlank true :: rest =>
    let '(ss, rest') := take_unmarked rest in
    match ss, rest' with
    | r :: rs, EncodeTapes.RightBlank false :: [] => Some (leftof r rs)
    | _, _ => None
    end
  | EncodeTapes.LeftBlank false :: rest =>
    let '(ss, rest') := take_unmarked rest in
    match rest' with
    | EncodeTapes.MarkedSymbol m :: rest2 =>
      let '(rs, rest3) := take_unmarked rest2 in
      match rest3 with
      | EncodeTapes.RightBlank false :: [] => Some (midtape (rev ss) m rs)
      | _ => None
      end
    | EncodeTapes.RightBlank true :: [] =>
      match ss with
      | [] => None
      | l0 :: _ => Some (rightof (last ss l0) (rev (removelast ss)))
      end
    | _ => None
    end
  | _ => None
  end.

Lemma take_unmarked_map_unmarked_right {Σ : Type} (ss : list Σ) (x : Σ) (b : bool) :
  take_unmarked
    (map EncodeTapes.UnmarkedSymbol ss ++
     EncodeTapes.UnmarkedSymbol x :: [EncodeTapes.RightBlank b]) =
  (ss ++ [x], [EncodeTapes.RightBlank b]).
Proof.
  induction ss as [| s ss IH]; simpl.
  - reflexivity.
  - rewrite IH. reflexivity.
Qed.

Lemma decode_sigTape_encode_mid {Σ : Type} (ls : list Σ) (m : Σ) (rs : list Σ) :
  decode_sigTape (EncodeTapes.encode_tape (midtape ls m rs)) =
  Some (midtape ls m rs).
Proof.
  unfold decode_sigTape, EncodeTapes.encode_tape. simpl.
  rewrite take_unmarked_map_marked. simpl.
  rewrite take_unmarked_map_right. simpl.
  rewrite rev_involutive. reflexivity.
Qed.

Lemma decode_sigTape_encode_right {Σ : Type} (l : Σ) (ls : list Σ) :
  decode_sigTape (EncodeTapes.encode_tape (rightof l ls)) =
  Some (rightof l ls).
Proof.
  unfold decode_sigTape, EncodeTapes.encode_tape. simpl.
  rewrite take_unmarked_map_unmarked_right. simpl.
  remember (rev ls ++ [l]) as ss eqn:E.
  destruct ss as [| l0 ss'].
  - exfalso. symmetry in E.
    apply (app_eq_nil (rev ls) [l]) in E.
    destruct E as [_ H]. discriminate H.
  - rewrite E.
    rewrite (@last_snoc' Σ (rev ls) l l0).
    rewrite removelast_snoc'. rewrite rev_involutive. reflexivity.
Qed.

Lemma decode_sigTape_encode_nil {Σ : Type} :
  decode_sigTape (EncodeTapes.encode_tape (niltape : tape Σ)) = Some niltape.
Proof. reflexivity. Qed.

Lemma decode_sigTape_encode_left {Σ : Type} (r : Σ) (rs : list Σ) :
  decode_sigTape (EncodeTapes.encode_tape (leftof r rs)) = Some (leftof r rs).
Proof.
  unfold decode_sigTape, EncodeTapes.encode_tape. simpl.
  rewrite take_unmarked_map_right. simpl. reflexivity.
Qed.

Lemma decode_sigTape_encode {Σ : Type} (t : tape Σ) :
  decode_sigTape (EncodeTapes.encode_tape t) = Some t.
Proof.
  destruct t as [| r rs | l ls | ls m rs].
  - apply decode_sigTape_encode_nil.
  - apply decode_sigTape_encode_left.
  - apply decode_sigTape_encode_right.
  - apply decode_sigTape_encode_mid.
Qed.

(* ---------------------------------------------------------------------
   2. sigList 嵌套列表的解析（Code.encode_list 的逆）
   --------------------------------------------------------------------- *)

Fixpoint decode_siglist {Σ : Type}
    (l : list (EncodeTapes.boundary + Code.sigList (EncodeTapes.sigTape Σ))) {struct l}
    : option (list (EncodeTapes.sigTape Σ) *
              list (EncodeTapes.boundary + Code.sigList (EncodeTapes.sigTape Σ))) :=
  match l with
  | inr (Code.sigList_X s) :: rest =>
    match decode_siglist rest with
    | Some (ss, rest') => Some (s :: ss, rest')
    | None => None
    end
  | _ => Some ([], l)
  end.

Lemma decode_siglist_map_X_cons {Σ : Type} (ss : list (EncodeTapes.sigTape Σ))
    (rest : list (EncodeTapes.boundary + Code.sigList (EncodeTapes.sigTape Σ))) :
  decode_siglist
    (map (fun s => inr (Code.sigList_X s)) ss ++
     inr Code.sigList_cons :: rest) =
  Some (ss, inr Code.sigList_cons :: rest).
Proof.
  induction ss as [| s ss IH]; simpl.
  - reflexivity.
  - rewrite IH. reflexivity.
Qed.

Lemma decode_siglist_map_X_nil {Σ : Type} (ss : list (EncodeTapes.sigTape Σ))
    (rest : list (EncodeTapes.boundary + Code.sigList (EncodeTapes.sigTape Σ))) :
  decode_siglist
    (map (fun s => inr (Code.sigList_X s)) ss ++
     inr Code.sigList_nil :: rest) =
  Some (ss, inr Code.sigList_nil :: rest).
Proof.
  induction ss as [| s ss IH]; simpl.
  - reflexivity.
  - rewrite IH. reflexivity.
Qed.

Fixpoint decode_tapes_aux (fuel : nat) {Σ : Type}
    (l : list (EncodeTapes.boundary + Code.sigList (EncodeTapes.sigTape Σ)))
    : option (list (tape Σ)) :=
  match fuel with
  | 0 => None
  | S fuel' =>
    match l with
    | inl EncodeTapes.STOP :: [] => Some []
    | inr Code.sigList_cons :: rest =>
      match decode_siglist rest with
      | Some (ss, rest') =>
        match decode_sigTape ss with
        | Some tp =>
          match decode_tapes_aux fuel' rest' with
          | Some tps => Some (tp :: tps)
          | None => None
          end
        | None => None
        end
      | None => None
      end
    | inr Code.sigList_nil :: inl EncodeTapes.STOP :: [] => Some []
    | _ => None
    end
  end.

Definition decode_tapes_aux_step {Σ : Type} (fuel : nat)
    (l : list (EncodeTapes.boundary + Code.sigList (EncodeTapes.sigTape Σ)))
    : option (list (tape Σ)) :=
  match l with
  | inl EncodeTapes.STOP :: [] => Some []
  | inr Code.sigList_cons :: rest =>
    match decode_siglist rest with
    | Some (ss, rest') =>
      match decode_sigTape ss with
      | Some tp =>
        match decode_tapes_aux fuel rest' with
        | Some tps => Some (tp :: tps)
        | None => None
        end
      | None => None
      end
    | None => None
    end
  | inr Code.sigList_nil :: inl EncodeTapes.STOP :: [] => Some []
  | _ => None
  end.

Lemma decode_tapes_aux_encode {Σ : Type} (xs : list (tape Σ)) :
  decode_tapes_aux (S (length xs))
    (map inr (Code.encode_list (@EncodeTapes.encode_tape Σ) xs) ++
     [inl EncodeTapes.STOP]) = Some xs.
Proof.
  induction xs as [| x xs IH].
  - reflexivity.
  - destruct xs as [| y ys].
    + cbn [decode_tapes_aux Code.encode_list List.map List.app].
      assert (Hsig : decode_siglist
        (map inr (map Code.sigList_X (EncodeTapes.encode_tape x) ++
                  [Code.sigList_nil]) ++ [inl EncodeTapes.STOP]) =
        Some (EncodeTapes.encode_tape x,
              [inr Code.sigList_nil; inl EncodeTapes.STOP])).
      { rewrite map_app. rewrite map_map. rewrite <- app_assoc. simpl.
        apply decode_siglist_map_X_nil. }
      rewrite Hsig.
      cbn [decode_tapes_aux].
      rewrite decode_sigTape_encode. reflexivity.
    + cbn [decode_tapes_aux Code.encode_list List.map List.app].
      assert (Hsig : decode_siglist
        (map inr (map Code.sigList_X (EncodeTapes.encode_tape x) ++
                  Code.sigList_cons ::
                  map Code.sigList_X (EncodeTapes.encode_tape y) ++
                  Code.encode_list (@EncodeTapes.encode_tape Σ) ys) ++
         [inl EncodeTapes.STOP]) =
        Some (EncodeTapes.encode_tape x,
              inr Code.sigList_cons ::
              map inr (map Code.sigList_X (EncodeTapes.encode_tape y) ++
                       Code.encode_list (@EncodeTapes.encode_tape Σ) ys) ++
              [inl EncodeTapes.STOP])).
      { rewrite map_app. rewrite map_map. simpl.
        rewrite <- app_assoc. simpl.
        apply decode_siglist_map_X_cons. }
      rewrite Hsig.
      rewrite decode_sigTape_encode.
      assert (Hrec : decode_tapes_aux (| x :: y :: ys |)
        (inr Code.sigList_cons ::
         map inr (map Code.sigList_X (EncodeTapes.encode_tape y) ++
                  Code.encode_list (@EncodeTapes.encode_tape Σ) ys) ++
         [inl EncodeTapes.STOP]) = Some (y :: ys)).
      { change (decode_tapes_aux (S (| y :: ys |))
          (map inr (Code.encode_list (@EncodeTapes.encode_tape Σ) (y :: ys)) ++
           [inl EncodeTapes.STOP]) = Some (y :: ys)).
        exact IH. }
      rewrite Hrec. cbn. reflexivity.
Qed.

Lemma decode_tapes_aux_S {Σ : Type}
    (fuel : nat)
    (l : list (EncodeTapes.boundary + Code.sigList (EncodeTapes.sigTape Σ)))
    (xs : list (tape Σ)) :
  decode_tapes_aux fuel l = Some xs ->
  decode_tapes_aux (S fuel) l = Some xs.
Proof.
  revert l xs.
  induction fuel as [| fuel IH]; intros l xs H.
  - simpl in H. discriminate H.
  - assert (Heq : decode_tapes_aux (S (S fuel)) l =
                      decode_tapes_aux_step (S fuel) l) by reflexivity.
    rewrite Heq.
    unfold decode_tapes_aux_step.
    assert (HeqH : decode_tapes_aux (S fuel) l =
                       decode_tapes_aux_step fuel l) by reflexivity.
    rewrite HeqH in H.
    unfold decode_tapes_aux_step in H.
    destruct l as [| [b|s] l].
    + discriminate H.
    + destruct b.
      * destruct l as [| a' l']; [|simpl in H; discriminate H].
        simpl in H. discriminate H.
      * destruct l as [| a' l']; [|simpl in H; discriminate H].
        simpl in H. injection H as ->. reflexivity.
      * destruct l as [| a' l']; [|simpl in H; discriminate H].
        simpl in H. discriminate H.
    + destruct s.
      * simpl in H. discriminate H.
      * destruct l as [| a' l'].
        -- simpl in H. discriminate H.
        -- destruct a' as [b'|s'].
           ++ destruct b'.
              ** simpl in H. discriminate H.
              ** destruct l' as [| a'' l'']; [|simpl in H; discriminate H].
                 simpl in H. injection H as ->. reflexivity.
              ** simpl in H. discriminate H.
           ++ simpl in H. discriminate H.
      * simpl in H.
        destruct (decode_siglist l) as [[ss rest']|] eqn:E; [|discriminate H].
        destruct (decode_sigTape ss) as [tp|] eqn:E2; [|discriminate H].
        destruct (decode_tapes_aux fuel rest') as [tps|] eqn:E3; [|discriminate H].
        simpl in H. injection H as Hxs. subst xs.
        rewrite (IH rest' tps E3). reflexivity.
Qed.

Lemma decode_tapes_aux_mono {Σ : Type}
    (l : list (EncodeTapes.boundary + Code.sigList (EncodeTapes.sigTape Σ)))
    (k k' : nat) (xs : list (tape Σ)) :
  decode_tapes_aux k l = Some xs -> k <= k' ->
  decode_tapes_aux k' l = Some xs.
Proof.
  intros H Hle. induction Hle as [| k' Hle IH].
  - exact H.
  - apply decode_tapes_aux_S. exact IH.
Qed.

Lemma length_encode_list_ge (tps : list (tape MMA_TM.Σ)) :
  length tps <= length
    (map inr (Code.encode_list (@EncodeTapes.encode_tape MMA_TM.Σ) tps) ++
     [inl EncodeTapes.STOP]).
Proof.
  induction tps as [| t tps IH]; simpl.
  - lia.
  - rewrite app_length. simpl.
    rewrite length_map. rewrite app_length, length_map. simpl.
    rewrite app_length in IH. rewrite length_map in IH. simpl in IH.
    lia.
Qed.


Definition decode_utm_counters (t : tape bool) : option (list nat) :=
  match decode_tape' (mTM_to_TM.sig' MMA_TM.Σ) t with
  | Some (midtape [] (inl EncodeTapes.START) rest) =>
    match decode_tapes_aux (S (length rest)) rest with
    | Some tps => Some (map MMADecode.decode_counter tps)
    | None => None
    end
  | _ => None
  end.

Lemma decode_utm_counters_encode (tps : list (tape MMA_TM.Σ)) :
  decode_utm_counters
    (@Arbitrary_to_Binary.encode_tape' (mTM_to_TM.sig' MMA_TM.Σ)
      (@midtape
        (EncodeTapes.boundary + Code.sigList (EncodeTapes.sigTape MMA_TM.Σ))
        [] (inl EncodeTapes.START)
        (map inr (Code.encode_list (@EncodeTapes.encode_tape MMA_TM.Σ) tps) ++
         [inl EncodeTapes.STOP]))) =
  Some (map MMADecode.decode_counter tps).
Proof.
  unfold decode_utm_counters.
  rewrite decode_tape'_encode_mid.
  change (match
            decode_tapes_aux
              (S (length
                (map inr (Code.encode_list (@EncodeTapes.encode_tape MMA_TM.Σ) tps) ++
                 [inl EncodeTapes.STOP])))
              (map inr (Code.encode_list (@EncodeTapes.encode_tape MMA_TM.Σ) tps) ++
               [inl EncodeTapes.STOP]) with
          | Some tps0 => Some (map MMADecode.decode_counter tps0)
          | None => None
          end = Some (map MMADecode.decode_counter tps)).
  rewrite (@decode_tapes_aux_mono
    MMA_TM.Σ
    (map inr (Code.encode_list (@EncodeTapes.encode_tape MMA_TM.Σ) tps) ++
     [inl EncodeTapes.STOP])
    (S (length tps))
    (S (length (map inr (Code.encode_list (@EncodeTapes.encode_tape MMA_TM.Σ) tps) ++
                       [inl EncodeTapes.STOP])))
    tps
    (decode_tapes_aux_encode tps)).
  - reflexivity.
  - pose proof (length_encode_list_ge tps). lia.
Qed.

Corollary utm_final_spec_decode_counters (t_final : tape bool)
    (w : Vector.t nat 5) :
  utm_final_spec t_final w ->
  decode_utm_counters t_final = Some (Vector.to_list w).
Proof.
  intros [ts5 [Henc Ht]].
  rewrite Ht.
  change (decode_utm_counters
    (@Arbitrary_to_Binary.encode_tape' (mTM_to_TM.sig' MMA_TM.Σ)
      (@midtape
        (EncodeTapes.boundary + Code.sigList (EncodeTapes.sigTape MMA_TM.Σ))
        [] (inl EncodeTapes.START)
        (map inr (Code.encode_list (@EncodeTapes.encode_tape MMA_TM.Σ)
                     (Vector.to_list ts5)) ++
         [inl EncodeTapes.STOP]))) = Some (Vector.to_list w)).
  rewrite (decode_utm_counters_encode (Vector.to_list ts5)).
  rewrite <- (decode_counters_spec Henc).
  rewrite <- Vector.to_list_map.
  reflexivity.
Qed.
