(* The fixed interpreter now accepts the original public wire grammar.
   The existing two-frame parser supplies actual bytes on its own tape.
   Three finite transfer jobs lay out the original program and initial
   snapshot; the already verified native interpreter does the lookup. *)
From Stdlib Require Import List Bool PeanoNat.
From CoreGraphRice Require Import Base TM GraphRewrite NativeLengthParser NativeTaggedCopy
  NativeResultLink NativeRoundAssembler NativeRoundEquivalence.
Import ListNotations.
Local Open Scope nat_scope.
Set Warnings "-abstract-large-number".

Definition boot_jobs :=
  [Assemble 6200 42 51 [43] [6;7] [(56,[12;29;41]); (57,[12;29;41])] [];
   Assemble 6300 42 52 [42] [6] [(45,[7;8;17])] [];
   Assemble 6400 42 53 [57] [6;7] [(40,[9])] []].

(* The input counter is padding after parsing. Its first 5 is replaced
   by a row fence (56). If it is empty, the input marker 57 also serves
   as the row fence. 45/43 replace the start/count field terminators. *)
Definition boot_mark_rules :=
  [GraphRule 6028 0 6100 40 GoRight; GraphRule 6100 0 6101 8 GoLeft;
   GraphRule 6101 40 6102 40 GoLeft; GraphRule 6102 4 6103 57 GoLeft;
   GraphRule 6103 5 6103 28 GoLeft; GraphRule 6103 7 6104 7 GoRight;
   GraphRule 6104 28 6105 56 GoLeft; GraphRule 6104 57 6105 57 GoLeft;
   GraphRule 6105 4 6106 42 GoRight;
   GraphRule 6106 7 6107 45 GoRight; GraphRule 6107 7 6108 43 GoLeft;
   GraphRule 6108 42 6199 42 GoRight;
   GraphRule 6199 6 6200 6 GoLeft; GraphRule 6199 45 6200 45 GoLeft]
  ++ copy_walk 6102 GoLeft [6;7]
  ++ copy_walk 6105 GoLeft [6;7] ++ copy_walk 6106 GoRight [6]
  ++ copy_walk 6107 GoRight [6] ++ copy_walk 6108 GoLeft [6;45].

Definition boot_jobs_rules :=
  flat_map assembly_code boot_jobs ++ reenter 6200 6300 ++ reenter 6300 6400.

Definition boot_gate_rules :=
  [GraphRule 6404 40 6500 40 GoRight; GraphRule 6500 29 6501 29 GoRight;
   GraphRule 6501 41 6502 0 GoRight;
   GraphRule 6502 6 30 6 GoLeft; GraphRule 6502 7 30 7 GoLeft]
  ++ copy_walk 6404 GoRight (without [40] assembly_alphabet)
  ++ copy_walk 6500 GoRight [8;6;7;12].

Definition bootstrap_rule_table :=
  map (offset_rule 6000) (graph_rules native_length_parser) ++
  boot_mark_rules ++ boot_jobs_rules ++ boot_gate_rules.

Definition native_public_input_interpreter :=
  GraphProgram 6000 (graph_rules native_round_interpreter ++ bootstrap_rule_table).
