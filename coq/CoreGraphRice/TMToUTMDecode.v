(* =====================================================================
   TMToUTMDecode.v — 二进制 tm 的端到端输出解码

   输入一个二进制 tm m 与二进制输入 x。把 m 编译成 SBTM，走
   SBTM -> BSM -> MM -> MMA2 -> L -> UTM 的输出保持链，最后把 UTM 的
   L 输出解回 SBTM 末带，再转成原 tm 的输出 y。
   ===================================================================== *)

From Stdlib Require Import List PeanoNat Lia Bool.
Import ListNotations.
From Undecidability.L Require Import L Util.term_facts.
From Undecidability.TM Require Import TM TM_facts UTM.
From Undecidability.LambdaCalculus Require Import Lambda Krivine.
From Undecidability.Shared.Libs.PSL.Vectors Require Import Vectors.
Import VectorNotations2.
Local Open Scope vector.
From CoreGraphRice Require Import Base TM SBTMExternal TMToSBTM
  ChainToUTM UTMTapeDecode TapeDecode CPSDecode RegsDecode MMAToLLOutput
  MMToMMAOutput BSMToMMOutput SBTMToBSMOutput MMADecode.
Import L (term, var, app, lam, nat_enc).
Local Open Scope nat_scope.

Definition sbtm_tape_output (t : sbtm_tape) : Output :=
  match t with
  | (ls, a, rs) =>
    rev (List.map nat_of_bool ls) ++
    nat_of_bool a :: List.map nat_of_bool rs
  end.

Lemma sbtm_tape_output_of_snapshot : forall s,
  binary_snapshot s ->
  sbtm_tape_output (sbtm_tape_of_snapshot s) = tape_output s.
Proof.
  intros s [Hleft [Hhead Hright]].
  destruct s as [q l h r]. simpl in *.
  unfold sbtm_tape_output, sbtm_tape_of_snapshot, tape_output. simpl.
  rewrite (binary_list_nat_of_bool_map l Hleft).
  rewrite (binary_list_nat_of_bool_map r Hright).
  rewrite (nat_of_bool_bool_of_nat h Hhead).
  reflexivity.
Qed.

Definition decode_utm_nats (fuel : nat) (u : term) : option Output :=
  option_map sbtm_tape_output (decode_utm_tape fuel u).

Definition utm_input_for_tm (m : tm) (x : Input) : tape bool :=
  let s := tm_initial m x in
  let Hq := tm_start_lt_bound m in
  let cfg := sbtm_config_of_snapshot m s Hq in
  mma2_utm_input
    (mma2_program_of_mm
      (mm_program_of_bsm 0
        (bsm_program_of_sbtm (compile_tm_sbtm m) (fst cfg) 0)))
    [| prime_seq.str prime_seq.ps 1 * prime_seq.exp 1
         (mm_comp.bsm_state_enc
            (SBTM_HALT_to_HaltBSM.encode_tape (snd cfg))); 0 |].

Theorem binary_tm_to_UTM_output_decodes : forall (m : tm) (x y : Input),
  binary_tm m ->
  binary_snapshot (tm_initial m x) ->
  tm_computes m x y ->
  exists (p : state UTM) (t_final : tape bool)
         (ctx' : list eterm) (t'0 body : term),
    TM.eval UTM (start UTM)
      [| utm_input_for_tm m x |] p [| t_final |] /\
    decode_utm_output (S (term_size body))
      (Krivine_facts.flatten (closure ctx' (lam t'0))) = Some body /\
    decode_utm_nats (S (term_size body))
      (Krivine_facts.flatten (closure ctx' (lam t'0))) = Some y.
Proof.
  intros m x y Hbin Hx [s [Hsteps [Hnone Hout]]].
  set (s0 := tm_initial m x).
  set (Hq0 := tm_start_lt_bound m).
  set (cfg0 := sbtm_config_of_snapshot m s0 Hq0).
  set (q0 := fst cfg0).
  set (t0 := snd cfg0).
  destruct (@sbtm_steps_of_tm_steps m s0 s Hq0 Hbin Hx Hsteps)
    as [k [Ht Hsome]].
  set (cfgt := sbtm_config_of_snapshot m s Ht).
  set (q' := fst cfgt).
  set (t' := snd cfgt).
  assert (Hbin_s : binary_snapshot s).
  { eapply tm_steps_preserves_binary; eauto. }
  destruct Hbin_s as [Hleft [Hhead Hright]].
  assert (Hnone' : SBTMExternal.steps (compile_tm_sbtm m) (S k)
      (sbtm_config_of_snapshot m s0 Hq0) = None).
  { rewrite steps_succ. rewrite Hsome. simpl.
    apply (proj1 (tm_step_none_iff_sbtm_step_none m s Ht Hhead)).
    exact Hnone. }
  destruct (@SBTM_to_UTM_output_decodes_tape (compile_tm_sbtm m)
    q0 0 q' t0 t' k Hsome Hnone')
    as [w' [j' [p [t_final [ctx' [t'0 [body
        [ts5 [Heq [Hbody [Heval [Houtb [Hregs [Htape _]]]]]]]]]]]]]].
  assert (Ht'_eq : t' = sbtm_tape_of_snapshot s).
  { unfold t', cfgt. apply sbtm_config_of_snapshot_tape. }
  assert (Hy : sbtm_tape_output t' = y).
  { rewrite Ht'_eq. rewrite sbtm_tape_output_of_snapshot.
    - exact Hout.
    - exact (conj Hleft (conj Hhead Hright)). }
  exists p, t_final, ctx', t'0, body.
  split.
  - unfold utm_input_for_tm, q0, t0, cfg0, s0, Hq0.
    exact Heval.
  - split; [exact Houtb|].
    unfold decode_utm_nats. rewrite Htape.
    change (Some (sbtm_tape_output t') = Some y).
    rewrite Hy. reflexivity.
Qed.
