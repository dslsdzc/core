(* The fixed finite rule table has a hard halting set on ordinary Input,
   not only on hand-built snapshots. Here undecidability is the library's
   synthetic notion. The reduction uses the explicit host-side UTM code of a
   closed lambda term; it does not implement the binary-query preprocessor
   as a graph machine or transfer the explicit-machine diagonal to it. *)
From Undecidability Require Import Synthetic.Definitions Synthetic.Undecidability
  LambdaCalculus.Krivine LambdaCalculus.Krivine_undec TM.UTM.
From Undecidability Require TM.Reductions.KrivineMclosed_HALT_to_HaltUTM.
From CoreGraphRice Require Import Base GraphCompleteness UniversalPrefix
  UniversalPrefixOutput LToUTMOutput.

Module K := KrivineMclosed_HALT_to_HaltUTM.

Theorem krivine_halt_iff_fixed_graph : forall t,
  (forall sigma, Lambda.subst sigma t = t) ->
  KrivineM_HALT t <->
  graph_halts_on universal_graph_program_prefix (utm_input_code t).
Proof.
  intros t Closed.
  rewrite universal_prefix_halts_iff_utm.
  eapply iff_trans; [exact (K.KM_MMA_iff Closed)|].
  eapply iff_trans; [apply K.MMA_TM_iff|].
  eapply iff_trans; [apply K.MTM_TM_iff|].
  apply K.TM_BTM_iff.
Qed.

Definition fixed_graph_halt : Input -> Prop :=
  graph_halts_on universal_graph_program_prefix.

Theorem krivine_reduces_to_fixed_graph_halt :
  reduces KrivineMclosed_HALT fixed_graph_halt.
Proof.
  exists (fun t => utm_input_code (proj1_sig t)).
  intros [t Closed]. exact (@krivine_halt_iff_fixed_graph t Closed).
Qed.

Theorem fixed_graph_halt_synthetic_undec :
  undecidable fixed_graph_halt.
Proof.
  eapply undecidability_from_reducibility.
  - exact KrivineMclosed_HALT_undec.
  - exact krivine_reduces_to_fixed_graph_halt.
Qed.

From Undecidability Require Import Synthetic.ReducibilityFacts
  MinskyMachines.Reductions.HaltTM_1_to_MM MinskyMachines.Reductions.MM_to_MMA2.
From Undecidability Require L.Reductions.MMA_HALTING_to_HaltLclosed
  LambdaCalculus.Reductions.HaltLclosed_to_wCBNclosed
  LambdaCalculus.Reductions.wCBNclosed_to_KrivineMclosed_HALT.
From CoreGraphRice Require Import GraphRewrite GraphTMCompile GraphToH10C.

(* Lift the host-side reduction chain into the ordinary input interface of
   the fixed graph. It preserves halting, not exact tape output. This is
   stated as reducibility, without using choice to extract a witness from
   Prop or silently interpreting that witness as a native preprocessor. *)
Theorem ordinary_graph_halt_reduces_to_fixed_graph :
  reduces (fun '(p, x) => graph_halts_on p x) fixed_graph_halt.
Proof.
  assert (ToTM : reduces (fun '(p, x) => graph_halts_on p x)
                  (Undecidability.TM.TM.HaltTM 1)).
  { exists (fun '(p, x) => tm_to_haltTM (compile_graph_program p) x).
    intros [p x]. rewrite graph_halts_on_iff_tm_halts_compile.
    apply tm_halts_iff_HaltTM_package. }
  eapply reduces_transitive; [exact ToTM|].
  eapply reduces_transitive; [exact HaltTM_to_MM_HALTING|].
  eapply reduces_transitive; [exact MM_MMA2_HALTING|].
  eapply reduces_transitive; [exact (MMA_HALTING_to_HaltLclosed.reduction 2)|].
  eapply reduces_transitive; [exact HaltLclosed_to_wCBNclosed.reduction|].
  eapply reduces_transitive; [exact wCBNclosed_to_KrivineMclosed_HALT.reduction|].
  exact krivine_reduces_to_fixed_graph_halt.
Qed.
