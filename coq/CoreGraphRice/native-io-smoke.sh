#!/usr/bin/env bash
# Extract native graph IO, linked interpreter and handoff components,
# then exercise their actual finite rule tables with machine integers.
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd)"
external="${EXTERNAL:-$root/external/coq-library-undecidability/theories}"
external="$(cd "$external" && pwd)"
coqc="$(command -v "${1:-coqc}")"
ocamlc="$(command -v "${OCAMLC:-ocamlc}")"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cp "$root/native_io_smoke.ml" "$tmp/smoke.ml"
cd "$tmp"

cat >Smoke.v <<'COQ'
From Stdlib Require Import Extraction ExtrOcamlBasic ExtrOcamlNatInt ExtrOcamlZInt.
From CoreGraphRice Require Import Base TM GraphRewrite GraphDecider NativeBinaryIO
  StrictBinaryOutput StrictBinaryInput BinaryUniversal NativeLengthParser NativeResultFraming NativeResultLink
  NativeUnaryCompare TaggedRuleDispatch NativeRuleScan NativeTaggedCopy NativeRowArrange NativeRuleFeed NativeRuleLoop NativeSnapshotAction NativeSnapshotKey NativeSnapshotCycle NativeSnapshotResume NativeStagedLookup NativeRuleLoop NativeLookupReturn NativeRoundAssembler NativePublicBoot NativePublicOutput StandardRawGraphRiceBoundary NativeClosedSpecialization NativeHaltHandoff NativeObservationSeal NativeFoldIsolation NativeFoldSimulation NativeWitnessWindow NativeWitnessEntry NativeWitnessLink NativeWindowPublish NativeOutputEnvelope NativePublicWait NativeLiteralPrefix NativeProgramRowEmitter NativeProgramRowStream NativeProgramLength NativeCodeSuffix NativeCompilerStageLink NativeCodeAssembly NativeCountedCode NativeCodeInputCount NativeSealedDecider NativeRuntimeTrigger NativeRuntimeWait NativeRuntimeEnvelope NativeRuntimePublication NativeSelfFramePass NativeSelfQueryEncoder NativeSelfQueryLink.
Extraction Language OCaml.
Extraction "native_io.ml"
  native_run native_initial tape_output native_delimited_retagger delimited_binary_query
  decode_tagged_query native_frame_writer strict_decode_binary_output strict_read_binary_query
  encode_binary_input encode_binary_output native_length_parser observe_native_query
  runtime_result_tape native_result_framer linked_bit_result with_result_framer
  unary_comparator unary_compare_input dispatch_tagged_frame
  native_rule_scanner scan_input observe_scanned_row
  tagged_block_copier copy_payload native_query_program_copy copied_query_tape
  row_arrange_input native_arranged_row_dispatch observe_linked_row
  feed_input native_feed_and_dispatch decode_feed_dispatch native_rule_loop
  native_snapshot_action staged_snapshot snapshot_action_observe payload_of decode_snapshot_payload
  native_snapshot_key snapshot_payload observe_snapshot_key staged_next_key_program staged_resume_program
  staged_lookup_program staged_lookup_entry cursor_snapshot decode_staged_lookup
  staged_return_program raw_rule_cells return_action native_assembly_only native_round_interpreter native_public_input_interpreter native_public_interpreter
  standard_closed_graph_code closed_lookup_machine specialize_closed_graph
  graph_sink halt_handoff attach_handoff inspect_checkpoint sealed_tape
  booted_fold fold_boot_state fold_mark fold_low fold_high fold_release isolated_release folded_trigger layout_source layout_native layout_tick physical_prefix
  witness_window window_image window_left_rest window_right_rest read_window_result entered_window witness_wire wait_for_target
  publish_machine clamp_bit publish_byte public_envelope publish_attached publish_cap
  literal_prefix_program literal_prefix_payload native_row_stream row_stream_input stream_literal_tags
  specialized_code_header specialized_fixed_prefix specialized_fixed_finish bit_of_tag length_header_machine
  code_assembler prepared_assembly_input native_binary_specializer specialization_runner specialization_decider_shift
  runtime_trigger_word runtime_isolated_trigger runtime_trigger_bound runtime_release_control runtime_wait trigger_wire_bits public_runtime_wait
  self_query_encoder self_query_exit self_query_word standard_trigger_query_wire graph_self_code
  with_standard_query_on_self_code self_consumer_shift.
COQ

"$coqc" -R "$root" CoreGraphRice -R "$external" Undecidability Smoke.v
"$ocamlc" -w -a -c native_io.mli
"$ocamlc" -w -a -c native_io.ml
"$ocamlc" -o smoke native_io.cmo smoke.ml
./smoke
