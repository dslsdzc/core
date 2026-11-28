(* =====================================================================
   UniversalInterpreterSegment.v — 方案 2 的段循环（scheme 2 cycle）

   segment_mover_program 完成一段 4 1^n 0 的搬移后停在状态 5。
   本文件在规则表末尾追加一条循环规则

     (5,4) -> (0,4,R)

   使得状态 5 遇到下一段的分界标记 4 时回到状态 0，继续搬移下一段。
   状态 5 读其他符号仍然没有规则，因此段序列处理完时自然停机。

   本文件证明：
     - 状态不是 5 时，循环程序的单步与原 mover 相同；
     - 状态 5 读 4 的单步；
     - 原 mover 的整段搬移在循环程序上同样成立（cycle_first_steps）；
     - 一段接一段的两段组合（cycle_next_steps）。
   ===================================================================== *)

From Stdlib Require Import ZArith List Lia Bool PeanoNat.
From CoreGraphRice Require Import Base TM Graph GraphRewrite Simulation
  GraphCompleteness GraphRice UniversalInterpreterReader
  UniversalInterpreterPair UniversalInterpreterLoop UniversalInterpreterMover.
Import ListNotations.
Local Open Scope nat_scope.

Definition segment_loop_rule : graph_rule :=
  {| rule_state := 5; rule_symbol := 4; rule_next_state := 0;
     rule_write_symbol := 4; rule_direction := GoRight |}.

Definition segment_cycle_program : graph_program :=
  {| graph_start := 6;
     graph_rules := graph_rules segment_mover_program ++ [segment_loop_rule] |}.

Lemma cycle_rules_eq :
  graph_rules segment_cycle_program =
  graph_rules segment_mover_program ++ [segment_loop_rule].
Proof. reflexivity. Qed.

(* ---------------------------------------------------------------------
   1. 状态不是 5 时，循环规则的查找不影响结果
   --------------------------------------------------------------------- *)

Lemma cycle_find_rule_mover : forall q a,
  q <> 5 ->
  find_rule (graph_rules segment_cycle_program) q a =
  find_rule (graph_rules segment_mover_program) q a.
Proof.
  intros q a Hne.
  unfold segment_cycle_program. cbn [graph_rules].
  rewrite find_rule_app.
  destruct (find_rule (graph_rules segment_mover_program) q a) as [r|].
  - reflexivity.
  - cbn [find_rule segment_loop_rule rule_matches].
    destruct (Nat.eqb 5 q) eqn:E.
    + apply Nat.eqb_eq in E. exfalso. apply Hne. symmetry. exact E.
    + unfold rule_matches, segment_loop_rule. cbn [rule_state rule_symbol].
      rewrite E. reflexivity.
Qed.

Lemma cycle_step_mover : forall s,
  valid_tm_config s ->
  snap_state s <> 5 ->
  graph_step segment_cycle_program (encode_config s) =
  graph_step segment_mover_program (encode_config s).
Proof.
  intros s Hv Hne.
  rewrite graph_step_encode_rule_cases; [|exact Hv].
  rewrite graph_step_encode_rule_cases; [|exact Hv].
  rewrite cycle_find_rule_mover; [reflexivity|exact Hne].
Qed.

Lemma graph_steps_one : forall p g g',
  graph_step p g = Some g' -> graph_steps p g g'.
Proof.
  intros p g g' H.
  econstructor; [exact H|constructor].
Qed.

(* ---------------------------------------------------------------------
   2. 原 mover 在状态 5 无规则，因此状态 5 之后没有多步
   --------------------------------------------------------------------- *)

Lemma mover_state5_no_step : forall s,
  valid_tm_config s ->
  snap_state s = 5 ->
  graph_step segment_mover_program (encode_config s) = None.
Proof.
  intros s Hv Hq.
  rewrite graph_step_encode_rule_cases; [|exact Hv].
  unfold segment_mover_program. cbn [graph_rules].
  rewrite Hq.
  reflexivity.
Qed.

Lemma mover_state5_no_steps : forall s g,
  valid_tm_config s ->
  snap_state s = 5 ->
  graph_steps segment_mover_program (encode_config s) g ->
  g = encode_config s.
Proof.
  intros s g Hv Hq Hsteps.
  remember (encode_config s) as start eqn:Estart.
  destruct Hsteps as [g0 | g0 g' g'' Hstep Hsteps].
  - subst. reflexivity.
  - subst g0.
    rewrite (mover_state5_no_step s Hv Hq) in Hstep.
    discriminate.
Qed.

(* ---------------------------------------------------------------------
   3. mover 的整条多步轨迹可以搬到循环程序上
   --------------------------------------------------------------------- *)

Lemma cycle_steps_mover : forall s g,
  valid_tm_config s ->
  snap_state s <> 5 ->
  graph_steps segment_mover_program (encode_config s) g ->
  graph_steps segment_cycle_program (encode_config s) g.
Proof.
  intros s g Hv Hne Hsteps.
  remember (encode_config s) as start eqn:Estart.
  revert s Hv Hne Estart.
  induction Hsteps as [g | g g' g'' Hstep Hsteps IH];
    intros s Hv Hne Estart.
  - subst g. constructor.
  - subst g.
    rewrite graph_step_encode_rule_cases in Hstep; [|exact Hv].
    destruct (find_rule (graph_rules segment_mover_program)
                (snap_state s) (snap_head s)) as [r|] eqn:Er.
    + injection Hstep as <-.
      destruct (Nat.eq_dec (snap_state (rule_result s r)) 5) as [H5|Hne'].
      * assert (Hg'' : g'' = encode_config (rule_result s r)).
        { eapply mover_state5_no_steps; [|exact H5|exact Hsteps].
          apply rule_result_valid. exact Hv. }
        subst g''.
        econstructor.
        -- rewrite (cycle_step_mover s Hv Hne).
           rewrite graph_step_encode_rule_cases; [|exact Hv].
           rewrite Er. reflexivity.
        -- constructor.
      * econstructor.
        -- rewrite (cycle_step_mover s Hv Hne).
           rewrite graph_step_encode_rule_cases; [|exact Hv].
           rewrite Er. reflexivity.
        -- eapply IH; [apply rule_result_valid; exact Hv|exact Hne'|reflexivity].
    + discriminate Hstep.
Qed.

(* ---------------------------------------------------------------------
   4. 第一段的完整搬移（状态 6 入口）
   --------------------------------------------------------------------- *)

Lemma segment_block : forall n,
  (match n with 0%nat => 0 | _ => 1 end) :: repeat 0 n =
  match n with
  | 0%nat => [0]
  | _ => 1 :: repeat 0 n
  end.
Proof. intros n. destruct n; reflexivity. Qed.

Lemma cycle_first_steps : forall n L b rest,
  Z.odd b = true ->
  graph_steps segment_cycle_program
    (encode_config
      {| snap_state := 6; snap_left := L; snap_head := 0;
         snap_right := 4 :: repeat 1 n ++ 0 :: rest; snap_base := b |})
    (encode_config
      {| snap_state := 5;
         snap_left := match n with
                      | 0%nat => 0
                      | _ => 1
                      end :: repeat 0 n ++ 4 :: 0 :: L;
         snap_head := match rest with
                      | [] => 0%nat
                      | a :: _ => a
                      end;
         snap_right := match rest with
                       | [] => []
                       | _ :: r => r
                       end;
         snap_base := (b + 2 * Z.of_nat n + 6)%Z |}).
Proof.
  intros n L b rest Hodd.
  apply cycle_steps_mover.
  - exact Hodd.
  - discriminate.
  - apply mover_all_steps. exact Hodd.
Qed.

(* ---------------------------------------------------------------------
   5. 循环规则：状态 5 读到 4，回到状态 0
   --------------------------------------------------------------------- *)

Lemma cycle_loop_step : forall L rest b,
  Z.odd b = true ->
  graph_step segment_cycle_program
    (encode_config
      {| snap_state := 5; snap_left := L; snap_head := 4;
         snap_right := rest; snap_base := b |}) =
  Some (encode_config
    {| snap_state := 0; snap_left := 4 :: L;
       snap_head := match rest with
                    | [] => 0%nat
                    | a :: _ => a
                    end;
       snap_right := match rest with
                     | [] => []
                     | _ :: r => r
                     end;
       snap_base := (b + 2)%Z |}).
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  cbn [graph_rules find_rule rule_matches rule_result segment_loop_rule].
  reflexivity.
Qed.

(* ---------------------------------------------------------------------
   6. 循环后处理下一段：状态 5、头在分界标记 4 上
   --------------------------------------------------------------------- *)

Definition segment_next_block (n : nat) : list nat :=
  match n with
  | 0%nat => [0; 4]
  | _ => 1 :: repeat 0 n ++ [4]
  end.

Lemma cycle_next_steps : forall n L rest b,
  Z.odd b = true ->
  graph_steps segment_cycle_program
    (encode_config
      {| snap_state := 5; snap_left := L; snap_head := 4;
         snap_right := repeat 1 n ++ 0 :: rest; snap_base := b |})
    (encode_config
      {| snap_state := 5;
         snap_left := segment_next_block n ++ L;
         snap_head := match rest with
                      | [] => 0%nat
                      | a :: _ => a
                      end;
         snap_right := match rest with
                       | [] => []
                       | _ :: r => r
                       end;
         snap_base := (b + 2 * Z.of_nat n + 4)%Z |}).
Proof.
  intros n L rest b Hodd.
  destruct n as [| [| n'']].
  - (* n = 0 *)
    cbn [repeat segment_next_block].
    assert (H1 : graph_step segment_cycle_program
      (encode_config
        {| snap_state := 5; snap_left := L; snap_head := 4;
           snap_right := 0 :: rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 0; snap_left := 4 :: L; snap_head := 0;
           snap_right := rest; snap_base := (b + 2)%Z |})).
    { apply cycle_loop_step. exact Hodd. }
    assert (H2 : graph_step segment_mover_program
      (encode_config
        {| snap_state := 0; snap_left := 4 :: L; snap_head := 0;
           snap_right := rest; snap_base := (b + 2)%Z |}) =
      Some (encode_config
        {| snap_state := 5; snap_left := 0 :: 4 :: L;
           snap_head := match rest with
                        | [] => 0%nat
                        | a :: _ => a
                        end;
           snap_right := match rest with
                         | [] => []
                         | _ :: r => r
                         end;
           snap_base := ((b + 2) + 2)%Z |})).
    { apply (mover_rule_0_0 (4 :: L) rest (b + 2)).
      apply z_odd_add_two. exact Hodd. }
    assert (H2' : graph_steps segment_cycle_program
      (encode_config
        {| snap_state := 0; snap_left := 4 :: L; snap_head := 0;
           snap_right := rest; snap_base := (b + 2)%Z |})
      (encode_config
        {| snap_state := 5; snap_left := 0 :: 4 :: L;
           snap_head := match rest with
                        | [] => 0%nat
                        | a :: _ => a
                        end;
           snap_right := match rest with
                         | [] => []
                         | _ :: r => r
                         end;
           snap_base := (b + 4)%Z |})).
    { replace (b + 4)%Z with ((b + 2) + 2)%Z by ring.
      apply graph_steps_one.
      assert (Hv : Z.odd (b + 2) = true)
        by (apply z_odd_add_two; exact Hodd).
      rewrite (cycle_step_mover
        {| snap_state := 0; snap_left := 4 :: L; snap_head := 0;
           snap_right := rest; snap_base := (b + 2)%Z |} Hv).
      - exact H2.
      - discriminate. }
    econstructor; [exact H1|].
    replace ([0; 4] ++ L) with (0 :: 4 :: L) by reflexivity.
    replace (b + 2 * Z.of_nat 0 + 4)%Z with (b + 4)%Z by ring.
    exact H2'.
  - (* n = 1 *)
    cbn [repeat segment_next_block].
    assert (H1 : graph_step segment_cycle_program
      (encode_config
        {| snap_state := 5; snap_left := L; snap_head := 4;
           snap_right := 1 :: 0 :: rest; snap_base := b |}) =
      Some (encode_config
        {| snap_state := 0; snap_left := 4 :: L; snap_head := 1;
           snap_right := 0 :: rest; snap_base := (b + 2)%Z |})).
    { apply cycle_loop_step. exact Hodd. }
    assert (H2 : graph_steps segment_mover_program
      (encode_config
        {| snap_state := 0; snap_left := 4 :: L; snap_head := 1;
           snap_right := 0 :: rest; snap_base := (b + 2)%Z |})
      (encode_config
        {| snap_state := 5; snap_left := 1 :: 0 :: 4 :: L;
           snap_head := match rest with
                        | [] => 0%nat
                        | a :: _ => a
                        end;
           snap_right := match rest with
                         | [] => []
                         | _ :: r => r
                         end;
           snap_base := ((b + 2) + 4)%Z |})).
    { apply (mover_segment_one_bare L (b + 2) rest).
      apply z_odd_add_two. exact Hodd. }
    assert (H2' : graph_steps segment_cycle_program
      (encode_config
        {| snap_state := 0; snap_left := 4 :: L; snap_head := 1;
           snap_right := 0 :: rest; snap_base := (b + 2)%Z |})
      (encode_config
        {| snap_state := 5; snap_left := 1 :: 0 :: 4 :: L;
           snap_head := match rest with
                        | [] => 0%nat
                        | a :: _ => a
                        end;
           snap_right := match rest with
                         | [] => []
                         | _ :: r => r
                         end;
           snap_base := ((b + 2) + 4)%Z |})).
    { apply cycle_steps_mover.
      - apply z_odd_add_two. exact Hodd.
      - discriminate.
      - exact H2. }
    econstructor; [exact H1|].
    eapply graph_steps_trans; [exact H2'|].
    replace ((b + 2) + 4)%Z with (b + 2 * Z.of_nat 1 + 4)%Z by ring.
    constructor.
  - (* n = S (S n'') *)
    cbn [repeat segment_next_block].
    assert (H1 : graph_step segment_cycle_program
      (encode_config
        {| snap_state := 5; snap_left := L; snap_head := 4;
           snap_right := 1 :: 1 :: repeat 1 n'' ++ 0 :: rest;
           snap_base := b |}) =
      Some (encode_config
        {| snap_state := 0; snap_left := 4 :: L; snap_head := 1;
           snap_right := 1 :: repeat 1 n'' ++ 0 :: rest;
           snap_base := (b + 2)%Z |})).
    { apply cycle_loop_step. exact Hodd. }
    assert (H2 : graph_steps segment_mover_program
      (encode_config
        {| snap_state := 0; snap_left := 4 :: L; snap_head := 1;
           snap_right := 1 :: repeat 1 n'' ++ 0 :: rest;
           snap_base := (b + 2)%Z |})
      (encode_config
        {| snap_state := 5;
           snap_left := 1 :: repeat 0 (n'' + 1 + 1) ++ 4 :: L;
           snap_head := match rest with
                        | [] => 0%nat
                        | a :: _ => a
                        end;
           snap_right := match rest with
                         | [] => []
                         | _ :: r => r
                         end;
           snap_base := (((b + 2) + 2 * Z.of_nat n'') + 6)%Z |})).
    { apply (mover_segment_succ_bare n'' L (b + 2) rest).
      apply z_odd_add_two. exact Hodd. }
    assert (H2' : graph_steps segment_cycle_program
      (encode_config
        {| snap_state := 0; snap_left := 4 :: L; snap_head := 1;
           snap_right := 1 :: repeat 1 n'' ++ 0 :: rest;
           snap_base := (b + 2)%Z |})
      (encode_config
        {| snap_state := 5;
           snap_left := 1 :: repeat 0 (n'' + 1 + 1) ++ 4 :: L;
           snap_head := match rest with
                        | [] => 0%nat
                        | a :: _ => a
                        end;
           snap_right := match rest with
                         | [] => []
                         | _ :: r => r
                         end;
           snap_base := (((b + 2) + 2 * Z.of_nat n'') + 6)%Z |})).
    { apply cycle_steps_mover.
      - apply z_odd_add_two. exact Hodd.
      - discriminate.
      - exact H2. }
    econstructor; [exact H1|].
    eapply graph_steps_trans; [exact H2'|].
    replace (n'' + 1 + 1) with (S (S n'')) by lia.
    replace (b + 2 * Z.of_nat (S (S n'')) + 4)%Z
      with (((b + 2) + 2 * Z.of_nat n'') + 6)%Z by
      (rewrite !Nat2Z.inj_succ; ring).
    cbn [repeat app].
    assert (Hleft : (1 :: 0 :: 0 :: (repeat 0 n'' ++ [4]) ++ L)
                    = (1 :: repeat 0 (S (S n'')) ++ 4 :: L)).
    { change (((1 :: 0 :: 0 :: repeat 0 n'') ++ [4]) ++ L
              = (1 :: 0 :: 0 :: repeat 0 n'') ++ (4 :: L)).
      rewrite <- app_assoc. cbn [app]. reflexivity. }
    rewrite Hleft.
    constructor.
Qed.

(* ---------------------------------------------------------------------
   7. 多段组合：从状态 5、头在分界标记 4 上开始，处理整条段列表
   --------------------------------------------------------------------- *)

Definition block_first (n : nat) (L : list nat) : list nat :=
  (match n with 0%nat => 0 | _ => 1 end) :: repeat 0 n ++ 4 :: 0 :: L.

Fixpoint segments (ns : list nat) : list nat :=
  match ns with
  | [] => []
  | n :: ns' => 4 :: repeat 1 n ++ 0 :: segments ns'
  end.

Definition segments_tail (ns : list nat) : list nat :=
  match ns with
  | [] => []
  | n :: ns' => repeat 1 n ++ 0 :: segments ns'
  end.

Fixpoint tail_left (ns : list nat) (L : list nat) : list nat :=
  match ns with
  | [] => L
  | n :: ns' => tail_left ns' (segment_next_block n ++ L)
  end.

Fixpoint tail_cost (ns : list nat) : Z :=
  match ns with
  | [] => 0
  | n :: ns' => (2 * Z.of_nat n + 4) + tail_cost ns'
  end.

Lemma cycle_tail_segments : forall ns L b,
  Z.odd b = true ->
  ns <> [] ->
  graph_steps segment_cycle_program
    (encode_config
      {| snap_state := 5; snap_left := L; snap_head := 4;
         snap_right := segments_tail ns; snap_base := b |})
    (encode_config
      {| snap_state := 5;
         snap_left := tail_left ns L;
         snap_head := 0;
         snap_right := [];
         snap_base := (b + tail_cost ns)%Z |}).
Proof.
  induction ns as [| n1 ns' IH]; intros L b Hodd Hne.
  - exfalso. apply Hne. reflexivity.
  - destruct ns' as [| n2 ns''].
    + cbn [segments_tail tail_left tail_cost].
      replace (b + ((2 * Z.of_nat n1 + 4) + 0))%Z
        with (b + 2 * Z.of_nat n1 + 4)%Z by ring.
      apply (cycle_next_steps n1 L [] b Hodd).
    + cbn [segments_tail tail_left tail_cost].
      assert (Hodd2 : Z.odd (b + 2 * Z.of_nat n1 + 4) = true).
      { replace (b + 2 * Z.of_nat n1 + 4)%Z
          with (b + 2 * Z.of_nat (n1 + 2))%Z by
          (rewrite Nat2Z.inj_add; ring).
        apply z_odd_add_two_n. exact Hodd. }
      assert (H1 : graph_steps segment_cycle_program
        (encode_config
          {| snap_state := 5; snap_left := L; snap_head := 4;
             snap_right := repeat 1 n1 ++ 0 ::
                           4 :: repeat 1 n2 ++ 0 :: segments ns'';
             snap_base := b |})
        (encode_config
          {| snap_state := 5;
             snap_left := segment_next_block n1 ++ L;
             snap_head := 4;
             snap_right := repeat 1 n2 ++ 0 :: segments ns'';
             snap_base := (b + 2 * Z.of_nat n1 + 4)%Z |})).
      { apply (cycle_next_steps n1 L
                 (4 :: repeat 1 n2 ++ 0 :: segments ns'') b Hodd). }
      assert (H2 := IH (segment_next_block n1 ++ L)
                       (b + 2 * Z.of_nat n1 + 4)%Z Hodd2
                       (fun Hnil => match Hnil with end)).
      eapply graph_steps_trans; [exact H1|].
      eapply graph_steps_trans; [exact H2|].
      replace ((b + 2 * Z.of_nat n1 + 4) + tail_cost (n2 :: ns''))%Z
        with (b + ((2 * Z.of_nat n1 + 4) + tail_cost (n2 :: ns'')))%Z by ring.
      constructor.
Qed.

Definition all_left (n : nat) (ns : list nat) (L : list nat) : list nat :=
  match ns with
  | [] => block_first n L
  | _ => tail_left ns (block_first n L)
  end.

Definition all_cost (n : nat) (ns : list nat) : Z :=
  match ns with
  | [] => 2 * Z.of_nat n + 6
  | _ => 2 * Z.of_nat n + 6 + tail_cost ns
  end.

Lemma cycle_all_segments : forall n ns L b,
  Z.odd b = true ->
  graph_steps segment_cycle_program
    (encode_config
      {| snap_state := 6; snap_left := L; snap_head := 0;
         snap_right := segments (n :: ns); snap_base := b |})
    (encode_config
      {| snap_state := 5;
         snap_left := all_left n ns L;
         snap_head := 0;
         snap_right := [];
         snap_base := (b + all_cost n ns)%Z |}).
Proof.
  intros n ns L b Hodd.
  destruct ns as [| n2 ns'].
  - unfold all_left, all_cost, block_first.
    cbn [segments].
    replace (b + (2 * Z.of_nat n + 6))%Z
      with (b + 2 * Z.of_nat n + 6)%Z by ring.
    apply (cycle_first_steps n L b [] Hodd).
  - unfold all_left, all_cost, block_first.
    cbn [segments].
    assert (Hodd2 : Z.odd (b + 2 * Z.of_nat n + 6) = true).
    { replace (b + 2 * Z.of_nat n + 6)%Z
        with (b + 2 * Z.of_nat (n + 3))%Z by
        (rewrite Nat2Z.inj_add; ring).
      apply z_odd_add_two_n. exact Hodd. }
    assert (H1 : graph_steps segment_cycle_program
      (encode_config
        {| snap_state := 6; snap_left := L; snap_head := 0;
           snap_right := 4 :: repeat 1 n ++ 0 ::
                         4 :: repeat 1 n2 ++ 0 :: segments ns';
           snap_base := b |})
      (encode_config
        {| snap_state := 5;
           snap_left := (match n with 0%nat => 0 | _ => 1 end)
                        :: repeat 0 n ++ 4 :: 0 :: L;
           snap_head := 4;
           snap_right := repeat 1 n2 ++ 0 :: segments ns';
           snap_base := (b + 2 * Z.of_nat n + 6)%Z |})).
    { apply (cycle_first_steps n L b
               (4 :: repeat 1 n2 ++ 0 :: segments ns') Hodd). }
    assert (H2 := cycle_tail_segments (n2 :: ns')
                     ((match n with 0%nat => 0 | _ => 1 end)
                      :: repeat 0 n ++ 4 :: 0 :: L)
                     (b + 2 * Z.of_nat n + 6)%Z Hodd2
                     (fun Hnil => match Hnil with end)).
    eapply graph_steps_trans; [exact H1|].
    eapply graph_steps_trans; [exact H2|].
    replace ((b + 2 * Z.of_nat n + 6) + tail_cost (n2 :: ns'))%Z
      with (b + (2 * Z.of_nat n + 6 + tail_cost (n2 :: ns')))%Z by ring.
    constructor.
Qed.

Corollary cycle_all_segments_initial : forall n ns,
  graph_steps segment_cycle_program
    (graph_initial segment_cycle_program (segments (n :: ns)))
    (encode_config
      {| snap_state := 5;
         snap_left := all_left n ns [];
         snap_head := 0;
         snap_right := [];
         snap_base := (1 + all_cost n ns)%Z |}).
Proof.
  intros n ns.
  unfold graph_initial.
  apply (cycle_all_segments n ns [] 1).
  reflexivity.
Qed.

(* ---------------------------------------------------------------------
   8. 段列表处理完后的停机
   --------------------------------------------------------------------- *)

Lemma tail_cost_even : forall ns,
  exists m : nat, tail_cost ns = (2 * Z.of_nat m)%Z.
Proof.
  induction ns as [| n ns' IH].
  - exists 0%nat. reflexivity.
  - destruct IH as [m Hm].
    exists (n + 2 + m)%nat.
    cbn [tail_cost].
    rewrite Hm.
    rewrite Nat2Z.inj_add.
    rewrite Nat2Z.inj_add.
    ring.
Qed.

Lemma all_cost_even : forall n ns,
  exists m : nat, all_cost n ns = (2 * Z.of_nat m)%Z.
Proof.
  intros n ns.
  destruct ns as [| n2 ns'].
  - exists (n + 3)%nat.
    unfold all_cost.
    rewrite Nat2Z.inj_add.
    ring.
  - unfold all_cost.
    destruct (tail_cost_even (n2 :: ns')) as [m Hm].
    exists (n + 3 + m)%nat.
    rewrite Hm.
    rewrite Nat2Z.inj_add.
    rewrite Nat2Z.inj_add.
    ring.
Qed.

Lemma z_odd_one_add_even : forall m : nat,
  Z.odd (1 + 2 * Z.of_nat m)%Z = true.
Proof.
  intros m.
  apply z_odd_add_two_n.
  reflexivity.
Qed.

Lemma cycle_state5_head0_step_none : forall L rest b,
  Z.odd b = true ->
  graph_step segment_cycle_program
    (encode_config
      {| snap_state := 5; snap_left := L; snap_head := 0;
         snap_right := rest; snap_base := b |}) = None.
Proof.
  intros L rest b Hodd.
  rewrite graph_step_encode_rule_cases; [|exact Hodd].
  cbn [graph_rules find_rule rule_matches rule_result
       segment_cycle_program segment_loop_rule].
  reflexivity.
Qed.

Theorem cycle_segments_halts : forall n ns,
  graph_halts segment_cycle_program
    (graph_initial segment_cycle_program (segments (n :: ns))).
Proof.
  intros n ns.
  destruct (all_cost_even n ns) as [m Hm].
  exists (encode_config
    {| snap_state := 5;
       snap_left := all_left n ns [];
       snap_head := 0;
       snap_right := [];
       snap_base := (1 + all_cost n ns)%Z |}).
  split.
  - apply cycle_all_segments_initial.
  - apply cycle_state5_head0_step_none.
    rewrite Hm. apply z_odd_one_add_even.
Qed.
