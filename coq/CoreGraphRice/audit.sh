#!/usr/bin/env bash
# Build Audit.v and check the axiom set against the allowlist.
#
# Usage: ./audit.sh [coqc]
#
# 允许清单只列当前审计确认的依赖。新增公理必须先审计并更新本文件；
set -euo pipefail
cd "$(dirname "$0")"
COQC="${1:-coqc}"

EXTERNAL="${EXTERNAL:-}"
if [ -z "$EXTERNAL" ]; then
  EXTERNAL="$(pwd)/external/coq-library-undecidability/theories"
fi
if [ ! -f "$EXTERNAL/TM/UTM.vo" ]; then
  echo "missing external library: $EXTERNAL/TM/UTM.vo" >&2
  echo "run ./external.sh first, or set EXTERNAL" >&2
  exit 1
fi

LOG="./.audit.log"
trap 'rm -f "$LOG"' EXIT
echo "building Audit.v..."
if ! "$COQC" -R "$EXTERNAL" Undecidability -R . CoreGraphRice Audit.v >"$LOG" 2>&1; then
  cat "$LOG" >&2
  exit 1
fi
cat "$LOG"

python3 - "$LOG" <<'PY'
import re
import sys

ALLOWED = {
    "Classical_Prop.classic",
    "ClassicalEpsilon.constructive_indefinite_description",
    "Description.constructive_definite_description",
}

lines = open(sys.argv[1], encoding="utf-8").read().splitlines()
found = set()
reports = 0
for i, line in enumerate(lines):
    if line == "Closed under the global context":
        reports += 1
    if line != "Axioms:":
        continue
    reports += 1
    j = i + 1
    block = set()
    while j < len(lines):
        row = lines[j]
        match = re.match(r"^([A-Za-z0-9_.]+)(?: +:|$)", row)
        if match:
            if ":" not in row and not (
                j + 1 < len(lines) and re.match(r"^\s+:", lines[j + 1])
            ):
                break
            block.add(match.group(1))
        elif not row.startswith((" ", "\t")):
            break
        j += 1
    if not block:
        sys.exit(f"could not parse axiom report at line {i + 1}")
    found.update(block)

if not reports:
    sys.exit("no Print Assumptions output found")
for name in (
    "tm_self_halting_undecidable", "tm_halting_undecidable",
    "native_graph_self_halting_undecidable",
    "graph_query_codec_roundtrip",
    "native_graph_halting_undecidable",
    "empty_singleton_output_reflect",
    "checked_core_to_formal_graph_iff",
    "binary_decoded_universal_correct",
    "binary_decoded_universal_of_implementation",
    "universal_prefix_output_iff",
    "graph_computes_snapshot_graph_program_of_tm_iff",
    "universal_prefix_halts_iff_utm",
    "resolve_in_function_sound",
    "resolve_in_function_iff",
    "single_tape_to_sbtm_correct",
    "sbtm_to_register_input_correct",
    "mma_search_term_correct",
    "cbv_halt_iff_krivine",
    "graph_halt_input_correct",
    "adapt_binary_halting_query_correct",
    "ccr_case_fragment_step_preserved",
    "ccr_lower_case_fragment_trace_preserved",
    "ccr_lower_case_fragment_divergence_iff",
    "strict_decode_binary_output_exact",
    "binary_universal_iff_strict_observation",
    "strict_read_binary_query_exact",
    "binary_query_prefix_free",
    "native_graph_output_unique",
    "native_delimited_retagger_correct",
    "native_retagger_preserves_binary_query",
    "native_retagger_requires_delimiter",
    "native_frame_writer_correct",
    "native_frame_writer_strict",
    "native_frame_writer_on_binary_query",
    "cursor_steps_native",
    "parse_native_frame",
    "native_length_parser_cursor",
    "native_length_parser_marks_query",
    "native_length_parser_recovers_query",
    "native_length_parser_consumed_cells",
    "native_result_framer_cursor",
    "native_result_framer_correct",
    "native_result_framer_exact",
    "native_result_framer_decodes",
    "linked_result_framer_correct",
    "appended_graph_halt_implies_prefix_halt",
    "linked_result_framer_observes_exactly_producer",
    "fixed_runtime_producer_to_binary_universal",
    "native_unary_comparator_cursor",
    "native_unary_comparator_terminates",
    "native_unary_comparator_exact",
    "native_unary_comparator_equal_exit",
    "dispatch_tagged_rows_exact",
    "dispatch_tagged_frame_exact",
    "native_parser_output_dispatches_exactly",
    "native_scan_one_row",
    "native_scan_first_row_cursor",
    "first_row_is_find_rule",
    "first_row_is_earliest",
    "scanner_has_run",
    "native_scan_first_row_exact",
    "native_scan_dispatch_agrees_with_find_rule",
    "native_copy_block_cursor",
    "native_copy_query_program_cursor",
    "native_copy_query_program_exact",
    "native_copy_query_program_unique",
    "scan_cursor_observes_selected_fields",
    "field_phase",
    "native_arrange_row_cursor",
    "native_arrange_and_dispatch_cursor",
    "native_arrange_and_dispatch_total",
    "native_arrange_and_dispatch_exact",
    "walk_full_fields",
    "native_feed_first_row_cursor",
    "native_feed_empty_cursor",
    "native_feed_dispatch_cursor",
    "native_feed_dispatch_total",
    "native_feed_dispatch_exact",
    "native_retry_after_miss",
    "native_lookup_loop_cursor",
    "native_lookup_loop_total",
    "native_lookup_loop_exact",
    "native_stage_snapshot_action",
    "native_snapshot_action_cursor",
    "native_snapshot_action_graph",
    "native_snapshot_action_exact",
    "native_action_agrees_with_canonical_graph_step",
    "action_allocates_exactly_at_boundary",
    "decode_snapshot_payload_exact",
    "native_snapshot_action_decodes",
    "native_snapshot_key_cursor",
    "native_snapshot_key_graph",
    "native_snapshot_key_exact",
    "key_after_observed_native_action",
    "native_stage_snapshot_action_framed",
    "native_snapshot_action_framed_cursor",
    "native_snapshot_compacts_cursor",
    "native_padded_snapshot_key_cursor",
    "native_staged_next_key_cursor",
    "native_staged_next_key_graph",
    "native_staged_next_key_exact",
    "native_snapshot_key_cursor_shape",
    "native_retaining_key_cursor",
    "native_action_to_canonical_cursor",
    "native_staged_resume_cursor",
    "native_staged_resume_graph",
    "native_action_to_canonical_shape",
    "native_staged_resume_shape",
    "native_key_prepares_rule_loop",
    "native_bridge_lookup_cursor",
    "native_staged_next_lookup",
    "native_retry_after_miss_framed",
    "native_lookup_loop_framed_exit",
    "native_staged_lookup_entry_physical",
    "native_staged_next_lookup_framed",
    "prepare_return_action",
    "native_staged_lookup_return_cursor",
    "positive_macro_forward",
    "positive_macro_reflects_halt",
    "positive_macro_no_false_halt",
    "native_resume_lookup_exit",
    "native_banded_lookup_start",
    "native_banded_lookup_return",
    "native_interpreter_preserves_banded_lookup",
    "native_cleanup_reenters_writeback",
    "native_assembler_link_transparent",
    "linked_native_cleanup_reenters_writeback",
    "native_assembly_window_copies",
    "native_exhaustion_keeps_final_configuration",
    "native_concrete_assembly_window_copies",
    "native_locates_all_six_windows",
    "native_assembly_job_success",
    "native_first_state_job",
    "native_round_exact_probe_dispatch",
    "native_matched_round_reaches_second_job",
    "native_round_exact_first_or_exhausted",
    "checked_rules_exact",
    "take_plans_certified",
    "certified_take_after_origin",
    "native_after_last_job_returns",
    "certified_skip_left_after_origin",
    "native_run_remaining_five_jobs",
    "native_matched_frame_reenters",
    "native_one_round_reenters_or_exhausts",
    "native_private_round_halts_iff",
    "native_private_round_no_false_halt",
    "native_preloaded_matches_original_halt",
    "native_private_final_matches_original",
    "public_boot_prefix_halt_equivalence",
    "public_binary_input_halts_iff_original",
    "native_public_binary_universal_exists",
    "raw_wait_gate_would_decide_fixed_halt",
    "machine_decider_is_synthetic",
    "specialize_closed_graph_halts",
    "halt_handoff_exact_run",
    "halt_handoff_halts_iff",
    "attached_handoff_exact_checkpoint",
    "attached_graph_reaches_handoff_iff",
    "closed_trigger_reaches_handoff_iff",
    "strict_decode_sealed_tape",
    "fold_lookup_dispatch",
    "fold_pack_roundtrip",
    "folded_trigger_preserves_runtime",
    "fold_boot_preserves_entry_input",
    "booted_fold_preserves_runtime",
    "fold_release_returns_runtime",
    "isolated_halt_releases_runtime",
    "isolated_trigger_halts_iff_folded_trigger",
    "layout_tick_source_matches",
    "layout_physical_step",
    "folded_run_from_source",
    "source_run_from_folded",
    "booted_fold_halts_iff_source",
    "isolated_fixed_trigger_halts_iff",
    "isolated_fixed_trigger_releases_iff_halts",
    "window_data_lookup",
    "window_exact_step",
    "window_run_preserves_exact_output",
    "window_run_reflects_exact_output",
    "window_result_is_exact_tape",
    "window_strict_result_unchanged",
    "window_exact_observation_iff",
    "witness_entry_installs_exact_image",
    "entered_window_executes_target_exactly",
    "bridge_executes_without_touching_tape",
    "guarded_wait_reaches_exact_target",
    "guarded_wait_cannot_halt_before_trigger",
    "guarded_wait_exact_internal_result",
    "publish_places_exact_strict_prefix",
    "strict_decode_clamp",
    "published_tape_strict_observation",
    "envelope_prepares_at_physical_edges",
    "envelope_ready_exact_terminal",
    "public_wait_publishes_raw",
    "public_wait_strict_gate",
    "literal_prefix_enters_exactly",
    "literal_prefix_preserves_output",
    "native_row_emits_standard_fields",
    "row_stream_emits_all",
    "native_row_stream_at_public_entry",
    "native_row_stream_exit_has_no_rule",
    "literal_specializer_standard_code",
    "native_length_appends_outer_header",
    "code_suffix_appends",
    "stage_link_executes_both",
    "code_finish_publishes",
    "native_assembler_from_prepared_bank",
    "native_code_loop_publishes",
    "recycle_tally_ready",
    "native_counted_passes_publish_code",
    "count_word_preserves_and_counts",
    "native_binary_specializer_publishes",
    "native_binary_specializer_standard_parse",
    "standard_raw_empty_singleton_decidable",
    "standard_raw_graph_rice_counterexample",
    "unconditional_standard_raw_rice_is_false",
    "native_public_binary_universal",
    "public_graph_halting_equivalence",
    "public_graph_computes_iff_framed",
    "public_output_exists_after_source_halt",
    "actual_public_retained_output",
    "delivery_materializes_retained_values",
    "public_input_enters_exact_round_invariant",
    "public_input_enters_verified_round_invariant",
    "public_boot_installs_first_configuration",
    "bootstrap_plans_certified",
    "public_input_copied",
    "public_start_copied",
    "public_rows_copied",
    "public_boot_selects_its_first_action",
    "native_public_marks_initial_sources",
    "exact_universal_run_halts_iff",
    "exact_universal_run_no_false_halt",
    "fixed_runtime_producer_to_exact_universal",
    "lower_ccr_case_dispatch",
    "resolved_case_next_pc",
    "lower_function_matches_correct",
    "krivine_halt_iff_fixed_graph",
    "krivine_reduces_to_fixed_graph_halt",
    "fixed_graph_halt_synthetic_undec",
    "ordinary_graph_halt_reduces_to_fixed_graph",
    "native_self_frame_pass",
    "self_round_exact",
    "self_query_encoder_cursor",
    "self_query_word_matches_standard_query",
    "self_query_enters_exact_standard_decider",
    "standard_query_decider_would_decide_self_halting",
    "standard_trigger_query_native_halting_undecidable",
    "simulation_matches_execution",
    "simulation_preserves_finite_prefix",
    "simulation_preserves_completed_behavior",
    "simulation_preserves_infinite_execution",
    "bisimulation_observation_agreement",
    "simulation_preserves_divergence_after",
    "simulation_preserves_observation_stream",
    "simulation_yields_behavior_inclusion",
    "behavior_inclusion_composes",
    "simulation_preserves_silent_divergence",
    "erased_boot_keeps_checked_behaviors",
    "erased_boot_preserves_tick_then_result",
    "zero_matches_alone_allow_a_false_refinement",
    "no_ranked_certificate_for_loop_into_dead_machine",
    "empty_singleton_extensional",
    "empty_singleton_nontrivial",
    "indexed_graph_codec_roundtrip",
    "raw_empty_singleton_decided_by_native_graph",
    "raw_graph_rice_fails_for_indexed_code",
):
    try:
        start = lines.index("BEGIN " + name)
        end = lines.index("END " + name, start + 1)
    except ValueError:
        sys.exit("missing assumption report: " + name)
    if lines[start + 1:end] != ["Closed under the global context"]:
        sys.exit("expected a closed assumption report: " + name)

# The only logical axiom permitted for the completed strict-frame Rice reduction.
name = "strict_framed_native_graph_rice"
try:
    start = lines.index("BEGIN " + name)
    end = lines.index("END " + name, start + 1)
except ValueError:
    sys.exit("missing assumption report: " + name)
rice_report = lines[start + 1:end]
if rice_report not in (
    ["Closed under the global context"],
    ["Axioms:", r"Classical_Prop.classic : forall P : Prop, P \/ ~ P"],
):
    sys.exit("expected only classical excluded middle in: " + name)

unexpected = sorted(found - ALLOWED)
if unexpected:
    print("unexpected axioms:", ", ".join(unexpected), file=sys.stderr)
    sys.exit(1)
print("audit ok; axioms:", ", ".join(sorted(found)) if found else "(none)")
PY
