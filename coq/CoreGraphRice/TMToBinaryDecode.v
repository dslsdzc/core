(* =====================================================================
   TMToBinaryDecode.v — Arbitrary_to_Binary.encode_tape 的输出解码

   先实现 encode_string/encode_sym 的逆向，再扩展到整条磁带。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat Vectors.Fin Vectors.Vector.
From Undecidability.TM Require Import TM TM_facts.
From Undecidability.TM.Reductions Require Import Arbitrary_to_Binary.
From Undecidability.Shared.Libs.PSL.FiniteTypes Require Import FinTypes.
From CoreGraphRice Require Import Base.
Import ListNotations.
Local Open Scope nat_scope.

Definition tape_output_lib {Σ : Type} (t : TM.tape Σ) : list Σ :=
  match t with
  | TM.niltape => []
  | TM.leftof a rs => (a :: rs)%list
  | TM.rightof a ls => (List.rev ls ++ List.cons a List.nil)%list
  | TM.midtape ls a rs => (List.rev ls ++ (a :: rs))%list
  end.

Fixpoint take_bits (n : nat) (bits : list bool) : option (list bool * list bool) :=
  match n with
  | 0 => Some ([], bits)
  | S k =>
    match bits with
    | [] => None
    | b :: rest =>
      match take_bits k rest with
      | Some (bs, rest') => Some (b :: bs, rest')
      | None => None
      end
    end
  end.

Lemma take_bits_app : forall n (a b : list bool),
  length a = n -> take_bits n (a ++ b) = Some (a, b).
Proof.
  induction n as [| n IH]; intros a b Hlen.
  - destruct a; [reflexivity|simpl in Hlen; discriminate].
  - destruct a as [| x xs]; [simpl in Hlen; discriminate|].
    assert (Hlen' : length xs = n) by (injection Hlen; auto).
    simpl. rewrite (IH xs b Hlen'). reflexivity.
Qed.

Fixpoint count_false (bits : list bool) (k : nat) : nat * list bool :=
  match bits with
  | false :: rest => count_false rest (S k)
  | _ => (k, bits)
  end.

Lemma count_false_repeat_false : forall i (bits : list bool) k,
  count_false (repeat false i ++ bits) k = count_false bits (i + k).
Proof.
  induction i as [| i IH]; intros bits k; simpl.
  - replace (0 + k) with k by lia. reflexivity.
  - rewrite IH. f_equal. lia.
Qed.

Lemma count_false_repeat_true : forall m k,
  count_false (repeat true m) k = (k, repeat true m).
Proof.
  induction m as [| m IH]; intros k; simpl.
  - reflexivity.
  - reflexivity.
Qed.

Definition decode_sym (n : nat) (bits : list bool)
    : option (Fin.t n * list bool) :=
  match take_bits n bits with
  | Some (block, rest) =>
    let '(k, _) := count_false block 0 in
    match lt_dec k n with
    | Specif.left H => Some (Fin.of_nat_lt H, rest)
    | Specif.right _ => None
    end
  | None => None
  end.

Lemma decode_sym_encode : forall n (a : Fin.t n) rest,
  decode_sym n (Arbitrary_to_Binary.encode_sym a ++ rest) = Some (a, rest).
Proof.
  intros n a rest. unfold decode_sym.
  rewrite take_bits_app.
  - simpl. unfold Arbitrary_to_Binary.encode_sym.
    destruct (Fin.to_nat a) as [i Hi] eqn:Ea. simpl.
    rewrite count_false_repeat_false.
    rewrite count_false_repeat_true.
    replace (i + 0) with i by lia.
    simpl.
    destruct (lt_dec i n) as [H|H]; [|lia].
    assert (Hfin : Fin.of_nat_lt H = a).
    { rewrite <- (Fin.of_nat_to_nat_inv a). rewrite Ea.
      simpl. apply Fin.of_nat_ext. }
    rewrite Hfin. reflexivity.
  - apply Arbitrary_to_Binary.length_encode_sym.
Qed.

Fixpoint decode_string_fuel (n fuel : nat) (bits : list bool)
    : option (list (Fin.t n) * list bool) :=
  match fuel with
  | 0 =>
    match bits with
    | [] => Some ([], [])
    | _ => None
    end
  | S fuel' =>
    match bits with
    | [] => Some ([], [])
    | false :: rest =>
      match decode_sym n rest with
      | Some (a, rest1) =>
        match rest1 with
        | true :: rest2 =>
          match decode_string_fuel n fuel' rest2 with
          | Some (s, rest3) => Some (a :: s, rest3)
          | None => None
          end
        | _ => None
        end
      | None => None
      end
    | _ => None
    end
  end.

Definition decode_string (n : nat) (bits : list bool)
    : option (list (Fin.t n) * list bool) :=
  decode_string_fuel n (length bits + 1) bits.

Lemma length_encode_string_ge : forall n (s : list (Fin.t n)),
  length s <= length (Arbitrary_to_Binary.encode_string s).
Proof.
  intros n s. induction s as [| a s IH]; simpl.
  - lia.
  - rewrite length_app, length_encode_sym. simpl. lia.
Qed.

Lemma decode_string_fuel_encode : forall n (s : list (Fin.t n)) fuel,
  length s <= fuel ->
  decode_string_fuel n fuel (Arbitrary_to_Binary.encode_string s) =
  Some (s, []).
Proof.
  intros n s. induction s as [| a s IH]; intros fuel Hfuel.
  - destruct fuel; cbn; reflexivity.
  - destruct fuel as [| fuel']; [inversion Hfuel|].
    cbn [Arbitrary_to_Binary.encode_string decode_string_fuel].
    rewrite decode_sym_encode.
    cbn.
    assert (Hlen : length s <= fuel') by (simpl in Hfuel; lia).
    rewrite (IH fuel' Hlen). reflexivity.
Qed.

Arguments decode_string_fuel_encode n s fuel _ : clear implicits.
Lemma decode_string_encode : forall n (s : list (Fin.t n)),
  decode_string n (Arbitrary_to_Binary.encode_string s) = Some (s, []).
Proof.
  intros n s. unfold decode_string.
  set (fuel := length (Arbitrary_to_Binary.encode_string s) + 1).
  apply (decode_string_fuel_encode n s fuel).
  pose proof (length_encode_string_ge (n:=n) s). lia.
Qed.

(* ---------------------------------------------------------------------
   Arbitrary_to_Binary.encode_tape 的 midtape [] 形态解码
   --------------------------------------------------------------------- *)

Definition decode_tape_mid (n : nat) (t : tape bool) : option (tape (Fin.t n)) :=
  match t with
  | midtape [] false rest =>
    match decode_sym n rest with
    | Some (c, true :: rest2) =>
      match decode_string n rest2 with
      | Some (rs, []) => Some (midtape [] c rs)
      | _ => None
      end
    | _ => None
    end
  | _ => None
  end.

Lemma decode_tape_mid_encode : forall n (c : Fin.t n) rs,
  decode_tape_mid n
    (midtape [] false
      (Arbitrary_to_Binary.encode_sym c ++ true ::
        Arbitrary_to_Binary.encode_string rs)) =
  Some (midtape [] c rs).
Proof.
  intros n c rs. unfold decode_tape_mid.
  rewrite decode_sym_encode. simpl.
  rewrite decode_string_encode. reflexivity.
Qed.

(* ---------------------------------------------------------------------
   encode_tape' 的有限字母表逆映射
   --------------------------------------------------------------------- *)

Definition fin_n (Σ : finType) : nat := projT1 (finite_n Σ).

Lemma fin_g_f : forall (Σ : finType) (x : Σ),
  proj1_sig (projT2 (projT2 (finite_n Σ)))
    (projT1 (projT2 (finite_n Σ)) x) = x.
Proof.
  intros Σ x.
  exact (proj2 (proj2_sig (projT2 (projT2 (finite_n Σ)))) x).
Qed.

Definition decode_tape' (Σ : finType) (t : tape bool) : option (tape Σ) :=
  match decode_tape_mid (fin_n Σ) t with
  | Some t' => Some (mapTape (proj1_sig (projT2 (projT2 (finite_n Σ)))) t')
  | None => None
  end.

Lemma decode_tape'_encode_mid : forall (Σ : finType) (c : Σ) rs,
  decode_tape' Σ
    (Arbitrary_to_Binary.encode_tape' (midtape [] c rs)) =
  Some (midtape [] c rs).
Proof.
  intros Σ c rs. unfold decode_tape', fin_n.
  unfold Arbitrary_to_Binary.encode_tape', mapTape. cbn.
  rewrite decode_sym_encode. cbn.
  rewrite decode_string_encode. cbn.
  rewrite fin_g_f.
  f_equal. f_equal.
  rewrite map_map.
  transitivity (map (fun x : Σ => x) rs).
  - apply map_ext. intros x. apply fin_g_f.
  - apply map_id.
Qed.
