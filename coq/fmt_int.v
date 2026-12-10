(* =====================================================================
   fmt_int.v — 用 Coq (Rocq) 验证 Core stdlib 的 int_str ↔ str_int 互逆

   源码: src/stdlib/fmt.cr (int_str, str_int)
   文档: docs/coq/README.md

   建模约定 (见 docs/coq/README.md 第①步):
   - 先在 nat 上证明十进制位转换，再用 list nat 表示 ASCII 字节和符号
   - 有符号算术建模为 Z；不建模机器溢出、最小整数取负或内存行为

   翻译对照:
   - int_str 循环1 (数位数, 决定 buffer 大小) → 消去 (list 自动增长)
   - int_str 循环2 (从高位往低位填位) → digits_rev (低位在前递归)
   - str_int 主循环 (res = res*10 + d) → parse_fwd (累加器递归)

   验证目标:
   Theorem roundtrip : forall n, parse_fwd 0 (digits n) = n.
   Theorem signed_decimal_roundtrip : forall n, str_int_bytes (int_str_bytes n) = n.
   ===================================================================== *)

From Stdlib Require Import List PeanoNat Recdef Lia ZArith Bool.
From Stdlib Require Import Wf_nat.
Import ListNotations.
Local Open Scope nat_scope.

(* ---- int_str 循环2 的翻译: 逆序 digits (低位在前) ----
   除法递归, 结构上不递减, 需 measure + 终止性证明 *)
Function digits_rev (n : nat) {measure (fun x => x) n} : list nat :=
  match n with
  | 0 => nil
  | S _ => (n mod 10) :: digits_rev (n / 10)
  end.
(* 终止性义务: n/10 < n (n ≠ 0) *)
Proof.
  intros.
  apply Nat.div_lt; lia.
Qed.

(* ---- str_int 的翻译: 从左往右解析 (累加器递归, 结构递减, 直接通过) ---- *)
Fixpoint parse_fwd (acc : nat) (ds : list nat) : nat :=
  match ds with
  | nil => acc
  | d :: rest => parse_fwd (acc * 10 + d) rest
  end.

(* ---- 逆序解析: 对应 digits_rev 的逆序列表 (低位系数小) ---- *)
Fixpoint parse_rev (ds : list nat) : nat :=
  match ds with
  | nil => 0
  | d :: rest => d + 10 * parse_rev rest
  end.

(* ---- int_str 的输出: 正序 digits (n=0 特例 "0") ---- *)
Definition digits (n : nat) : list nat :=
  match n with
  | 0 => [0]
  | _ => rev (digits_rev n)
  end.

(* =====================================================================
   引理① (核心): 逆序 digits 解析回来等于原数
   parse_rev (digits_rev n) = n
   证明: 良基归纳 (m < n 的假设), 关键步用 Nat.div_mod 展开 n
   ===================================================================== *)
Lemma parse_rev_digits_rev : forall n : nat, parse_rev (digits_rev n) = n.
Proof.
  induction n as [n IHn] using lt_wf_ind.
  destruct n as [| m].
  - rewrite (digits_rev_equation 0). simpl. reflexivity.
  - (* 用 equation 引理精确展开 digits_rev (S m)，避免 simpl 展开 wf 包装 *)
    rewrite (digits_rev_equation (S m)).
    Opaque Nat.div Nat.modulo Nat.mul.  (* 锁住 div/mod/mul，保持文字形态 *)
    simpl.
    (* parse_rev ((S m) mod 10 :: digits_rev ((S m)/10))
       = (S m) mod 10 + 10 * parse_rev (digits_rev ((S m)/10)) *)
    rewrite IHn; [| apply Nat.div_lt; lia].
    (* 目标: (S m) mod 10 + 10 * ((S m)/10) = S m
       由 Nat.div_mod: S m = 10 * (S m / 10) + S m mod 10 *)
    symmetry.
    (* at 1: 只替换最外层的 S m，不动 mod/div 参数里的 *)
    rewrite (Nat.div_mod (S m) 10) at 1; [ lia | lia ].
Qed.

(* =====================================================================
   引理② (桥): 正序解析 = 逆序解析
   先证 append 一步的展开, 再用它推全列表
   ===================================================================== *)
Lemma parse_fwd_snoc : forall (acc : nat) (l : list nat) (x : nat),
  parse_fwd acc (l ++ [x]) = parse_fwd acc l * 10 + x.
Proof.
  intros acc l x.
  induction l as [| y l' IH] in acc |- *; simpl.
  - reflexivity.
  - rewrite IH. reflexivity.
Qed.

Lemma parse_fwd_rev : forall l : list nat, parse_fwd 0 (rev l) = parse_rev l.
Proof.
  induction l as [| x l' IH]; simpl.
  - reflexivity.
  - rewrite parse_fwd_snoc. rewrite IH. lia.
Qed.

(* =====================================================================
   主定理: 对任意自然数 n, 先转 digits 再解析回来, 等于 n
   ===================================================================== *)
Theorem roundtrip : forall n : nat, parse_fwd 0 (digits n) = n.
Proof.
  intros n.
  unfold digits.
  destruct n as [| n'].
  - simpl. reflexivity.                 (* n = 0: parse_fwd 0 [0] = 0 *)
  - rewrite parse_fwd_rev.              (* 正序解析 = 逆序解析 *)
    apply parse_rev_digits_rev.         (* 核心引理 *)
Qed.


(* Formatter and parser at the byte-sequence boundary.  The optional leading
   minus is handled once; parsing stops at the first non-decimal byte.  The
   accumulator is unbounded here, unlike the production machine integer. *)

Lemma digits_rev_range : forall n, Forall (fun d => d < 10) (digits_rev n).
Proof.
  induction n as [n IH] using lt_wf_ind.
  destruct n as [| n]; rewrite digits_rev_equation.
  - constructor.
  - constructor.
    + apply Nat.mod_upper_bound; lia.
    + apply IH. apply Nat.div_lt; lia.
Qed.

Lemma digits_range : forall n, Forall (fun d => d < 10) (digits n).
Proof.
  intros [| n].
  - unfold digits. constructor; [lia | constructor].
  - change (Forall (fun d => d < 10) (rev (digits_rev (S n)))).
    apply Forall_rev. apply digits_rev_range.
Qed.

Definition ascii_digits (ds : list nat) : list nat := map (Nat.add 48) ds.

Fixpoint parse_ascii_prefix (acc : nat) (bs : list nat) : nat :=
  match bs with
  | [] => acc
  | b :: rest =>
      if (48 <=? b) && (b <=? 57)
      then parse_ascii_prefix (acc * 10 + (b - 48)) rest
      else acc
  end.

Lemma parse_ascii_digits : forall ds acc suffix,
  Forall (fun d => d < 10) ds ->
  parse_ascii_prefix acc (ascii_digits ds ++ suffix) =
  parse_ascii_prefix (parse_fwd acc ds) suffix.
Proof.
  intros ds acc suffix Hdigits.
  revert acc.
  induction Hdigits as [| d ds Hd Hds IH]; intro acc.
  - reflexivity.
  - change
      ((if (48 <=? 48 + d) && (48 + d <=? 57)
        then parse_ascii_prefix (acc * 10 + (48 + d - 48))
               (ascii_digits ds ++ suffix)
        else acc) =
       parse_ascii_prefix (parse_fwd (acc * 10 + d) ds) suffix).
    assert (Hlo : (48 <=? 48 + d) = true) by (apply Nat.leb_le; lia).
    assert (Hhi : (48 + d <=? 57) = true) by (apply Nat.leb_le; lia).
    rewrite Hlo, Hhi.
    replace (48 + d - 48) with d by lia.
    exact (IH (acc * 10 + d)).
Qed.

Lemma parse_decimal_digits : forall n,
  parse_ascii_prefix 0 (ascii_digits (digits n)) = n.
Proof.
  intro n.
  pose proof (parse_ascii_digits (digits n) 0 [] (digits_range n)) as H.
  rewrite app_nil_r, roundtrip in H.
  exact H.
Qed.

Definition int_str_bytes (n : Z) : list nat :=
  if Z.ltb n 0
  then 45 :: ascii_digits (digits (Z.to_nat (Z.opp n)))
  else ascii_digits (digits (Z.to_nat n)).

Definition str_int_bytes (bs : list nat) : Z :=
  if Nat.eqb (hd 0 bs) 45
  then Z.opp (Z.of_nat (parse_ascii_prefix 0 (tl bs)))
  else Z.of_nat (parse_ascii_prefix 0 bs).

Lemma ascii_digits_no_sign : forall ds,
  Nat.eqb (hd 0 (ascii_digits ds)) 45 = false.
Proof. intros [| d ds]; reflexivity. Qed.

Theorem signed_decimal_roundtrip : forall n : Z,
  str_int_bytes (int_str_bytes n) = n.
Proof.
  intro n.
  unfold int_str_bytes, str_int_bytes.
  destruct (Z.ltb n 0) eqn:Hn.
  - change (Z.opp (Z.of_nat
                  (parse_ascii_prefix 0 (ascii_digits (digits (Z.to_nat (Z.opp n))))))
            = n).
    apply Z.ltb_lt in Hn.
    rewrite parse_decimal_digits, Z2Nat.id by lia. lia.
  - apply Z.ltb_ge in Hn.
    rewrite ascii_digits_no_sign, parse_decimal_digits.
    apply Z2Nat.id. exact Hn.
Qed.

Example decimal_parse_sign_only : str_int_bytes [45] = 0%Z.
Proof. reflexivity. Qed.

Example decimal_parse_empty : str_int_bytes [] = 0%Z.
Proof. reflexivity. Qed.

Lemma parse_ascii_stop : forall acc b suffix,
  b < 48 \/ 57 < b -> parse_ascii_prefix acc (b :: suffix) = acc.
Proof.
  intros acc b suffix [Hlo | Hhi].
  - assert (E : (48 <=? b) = false) by (apply Nat.leb_gt; lia).
    change ((if (48 <=? b) && (b <=? 57)
      then parse_ascii_prefix (acc * 10 + (b - 48)) suffix
      else acc) = acc).
    rewrite E. reflexivity.
  - assert (E : (b <=? 57) = false) by (apply Nat.leb_gt; lia).
    change ((if (48 <=? b) && (b <=? 57)
      then parse_ascii_prefix (acc * 10 + (b - 48)) suffix
      else acc) = acc).
    rewrite E. destruct (48 <=? b); reflexivity.
Qed.

(* CI checks these contracts are both closed under the global context. *)
Print Assumptions signed_decimal_roundtrip.
Print Assumptions parse_ascii_stop.
