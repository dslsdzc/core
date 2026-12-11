(* 逻辑公理审计与关键定理签名。编译本文件会打印依赖。 *)
From CoreGraphRice Require Import Base RiceExternal SBTMExternal FiniteAlphabet TM SBTMToTM SBTMToTMSim SBTMOutput TMToSBTM UniversalSBTM UniversalUndecidable TMCode UTMEncoding Graph GraphFacts GraphRewrite
                                        ProgramEncoding Encoding Simulation PathValidity GraphStepPreservation PathCounterexample
                                        GraphCompleteness OutputLength UniversalInterpreter UniversalInterpreterReader UniversalInterpreterPair UniversalInterpreterCounter UniversalInterpreterLoop UniversalInterpreterCycle UniversalInterpreterMover UniversalInterpreterSegment UniversalInterpreterRound GraphRice GraphTMCompile GraphHaltingSynthetic
                                        TuringEquivalence Diverge GraphHalting UniversalProgram EncodedOutput BinaryUniversal BinaryCompiler HaltTMToH10C UniversalRA TMToExternal TMToBinary TMToSBTMBinary SBTMToBSMOutput BSMToMMOutput MMToMMAOutput MMAToLLOutput KrivineMMAExact LToUTMOutput CPSDecode RegsDecode TapeDecode UTMTapeDecode TMToBinaryDecode MMADecode ChainToUTM TMToUTMDecode GraphProgramOfTMOutput UniversalGraphProgramOutput UniversalPrefix UniversalPrefixComplete UniversalPrefixUMT UTMInputShape UniversalPrefixOutput UniversalPrefixTerm UTMDecode GraphToH10C
                                        CoreHDFGRefinement TMDecider GraphDecider
                                        CoreCCRCase CoreCCRTrace FixedGraphHalting FixedGraphHostEncoding RawGraphRiceBoundary
                                        StrictBinaryOutput StrictBinaryInput NativeBinaryIO NativeLengthParser
                                        NativeResultFraming NativeResultLink NativeUnaryCompare TaggedRuleDispatch NativeRuleScan NativeTaggedCopy NativeRowArrange NativeRuleFeed NativeRuleLoop NativeSnapshotAction NativeSnapshotKey NativeSnapshotCompact NativeSnapshotCycle NativeSnapshotRetain NativeSnapshotResume NativeLookupBridge NativeStagedLookup NativeLookupReturn NativeUniversalAcceptance NativeMacroRefinement NativeRoundAssembler NativeRoundReentry NativeRoundBand NativeRoundTerminal NativeRoundWindows NativeRoundProbe NativeRoundDriver NativeRoundFirst NativeRoundProbeLink NativeRoundFast NativeRoundPlans NativeRoundCleanup NativeRoundSkip NativeRoundFields NativeRoundClosure NativeRoundMacro NativeRoundEquivalence NativePublicBootProof NativePublicFirstRound NativeBootTransfers NativeBootHalt NativeBootPacking NativeBootLink NativeOutputTransport NativePublicOutput NativePublicOutputProof StandardRawGraphRiceBoundary NativeClosedSpecialization ClosedObservationRice NativeHaltHandoff NativeObservationSeal NativeFoldIsolation NativeFoldSimulation NativeWitnessWindow NativeWitnessEntry NativeWitnessLink NativeWindowPublish NativeOutputEnvelope NativePublicWait NativeLiteralPrefix NativeProgramRowEmitter NativeProgramRowStream NativeProgramLength NativeCodeSuffix NativeCompilerStageLink NativeCodeAssembly NativeCountedCode NativeCodeInputCount NativeSealedDecider NativeRuntimeTrigger NativeRuntimeWait NativeRuntimeEnvelope NativeRuntimePublication NativeSelfFramePass NativeSelfQueryEncoder NativeSelfQueryLink CoreTraceRefinement CoreTraceRefinementExamples.
Set Printing Width 120.

Check compile_sbtm.
Check functional_code_code_of.
Check find_instruction_of_some.
Check find_instruction_of_none.
Check tm_step_sbtm_rel.
Check compile_tm_sbtm.
Check sbtm_trans_of_snapshot.
Check sbtm_step_of_tm_step.
Check tm_step_none_iff_sbtm_step_none.
Check tm_step_preserves_binary.
Check sbtm_step_some_inv.
Check sbtm_steps_correspond.
Check tm_halts_implies_sbtm_halts.
Check sbtm_halts_implies_tm_halts.
Check sbtm_halts_iff_tm_halts_binary.
Check sbtm_halts_iff_tm_halts.
Check universal_sbtm_halts_iff_HaltUTM.
Check universal_tm_halts_iff_HaltUTM.
Check universal_tm_halt_synthetic_undec.
Check decode_tm_encode.
Check decode_tm_bits_encode.
Check decode_config_encode.
Check decode_config_bits_encode.
Check tm_deterministic.
Check decode_encode_nat.
Check decode_nats_encode.
Check one_step_simulation.
Check one_step_reflection.
Check tm_steps_simulate_graph.
Check graph_steps_reflect_tm.
Check graph_halts_iff_tm_halts.
Check graph_tm_semantics_equiv.
Check graph_computational_completeness.
Check graph_step_preserves_canonical_valid.
Check graph_step_preserves_valid_of_canonical.
Check graph_step_preserves_valid.
Check graph_step_mod_iso_preserves_valid.
Check cex_fixed_step.
Check cex_g_fixed_valid.
Check graph_step_canonical_function_preserves_path_false.
Check graph_iso_refl.
Check encode_config_valid.
Check path_graph_rewrite_turing_equivalent.
Check diverge_never_returns.
Check same_semantics_refl.
Check same_semantics_sym.
Check same_semantics_trans.
Check same_semantics_iff_obs_equiv.
Check graph_step_compile.
Check graph_computes_iff_tm_computes.
Check graph_halting_synthetic_undec.
Check univ_program_correct.
Check universal_interpreter_correct.
Check ra_univ_halt_iff_universal_tm.
Check ra_univ_halt_iff_universal_graph_snapshot.
Check universal_tm_ra_halts_iff_HaltTM_1.
Check graph_halts_on_iff_RA_UNIV_HALT.
Check graph_halts_on_iff_universal_graph_snapshot.
Check tm_halts_iff_HaltsTM.
Check graph_steps_cell_count_ge.
Check no_exact_output_universal.
Check univ_program_encoded_output.
Check decode_binary_output_encode.
Check binary_univ_program_correct.
Check binary_universal_of_implementation.
Check binary_compiler_obligation_unsatisfiable.
Check binary_universal_statement.
Check tm_computes_iff_HaltsTM_output.
Check tm_computes_to_bool_tm_output.
Check bool_tm_to_sbtm_output.
Check sbtm_to_bsm_output.
Check bsm_to_mm_output.
Check mm_to_mma2_output.
Check mma_to_L_output.
Check L_to_UTM_output.
Check MMA_to_UTM_output.
Check MM_to_UTM_output.
Check BSM_to_UTM_output.
Check SBTM_to_UTM_output.
Check decode_counters_spec.
Check decode_string_encode.
Check decode_tape'_encode_mid.
Check utm_final_spec_decodes.
Check decode_utm_counters_encode.
Check utm_final_spec_decode_counters.
Check cps_decode.
Check decode_utm_output_cbv_cbn.
Check decode_regs_body_of_enc_regs.
Check decode_utm_regs_cbv_cbn.
Check decode_mma2_state_encode.
Check decode_utm_tape_cbv_cbn.
Check SBTM_to_UTM_output_decodes.
Check SBTM_to_UTM_output_decodes_tape.
Check sbtm_tape_output_of_snapshot.
Check binary_tm_to_UTM_output_decodes.
Check graph_computes_snapshot_graph_program_of_tm.
Check universal_graph_program_utm_output.
Check universal_prefix_step.
Check graph_computes_snapshot_same_tape_except_base.
Check utm_input_left.
Check utm_input_head.
Check graph_step_prefix_eq_utm.
Check graph_steps_prefix_eq_utm.
Check universal_prefix_output.
Check universal_graph_program_prefix_output.
Check utm_input_for_tm_eq.
Check universal_graph_program_prefix_of_binary_tm.
Check decode_sbtm_tape_encode.
Check HaltTM_1_to_H10C_SAT.
Check ra_mm_iff_mma2_halting.
Check ra_mma2_iff_haltTM2.
Check decode_program_prefix_encode.
Check decode_program_prefix_sound.
Check universal_interpreter_statement.
Check unary_reader_prefix_step_any.
Check unary_reader_loop.
Check unary_reader_decode.
Check pair_second_one.
Check pair_third_zero.
Check pair_first_steps.
Check pair_second_steps.
Check pair_third_steps.
Check graph_steps_trans.
Check pair_reader_steps_zero_zero.
Check pair_reader_steps_zero_succ.
Check pair_reader_steps_succ_zero.
Check pair_reader_steps_succ_succ.
Check pair_reader_steps.
Check z_odd_pair_base.
Check pair_reader_step_none.
Check pair_reader_computes.
Check counter_prefix.
Check counter_skip_zero.
Check counter_finish.
Check counter_skip_steps_one.
Check counter_steps.
Check counter_computes.
Check unary_loop_program.
Check loop_counter_step.
Check unary_reader_shifted_program.
Check loop_reader_step_6.
Check loop_reader_step_8.
Check unary_cycle_program.
Check cycle_rule_11_0.
Check cycle_rule_9_2.
Check cycle_rule_1_0.
Check cycle_rule_8_2.
Check cycle_rule_2_0.
Check cycle_skip_steps.
Check z_odd_add_two_mul.
Check cycle_rule_3_0.
Check cycle_count_steps_v2.
Check z_odd_sub_two.
Check cycle_dec_steps_v2_nonempty.
Check cycle_dec_steps_v2_empty.
Check segment_mover_program.
Check segment_cycle_program.
Check cycle_step_mover.
Check cycle_steps_mover.
Check cycle_first_steps.
Check cycle_loop_step.
Check cycle_next_steps.
Check segments.
Check segments_tail.
Check cycle_tail_segments.
Check cycle_all_segments.
Check cycle_all_segments_initial.
Check cycle_segments_halts.
Check unary_cycle_segment_program.
Check round_rule_0_2.
Check round_rule_20_4.
Check round_segment_one_bare.
Check round_segment_succ_bare.
Check round_count_steps.
Check round_dec_steps_nonempty.
Check round_segment_steps.
Check round_skip_left7.
Check round_skip_zeros_state1.
Check round_skip_zeros_left2.
Check round_skip_zeros_state3.
Check round_count_steps_zeros.
Check round_dec_steps_zeros.
Check z_odd_sub_two_n.
Check in_repeat_zero.
Check in_repeat_one.
Check repeat_succ_app.
Check rev_xs1.
Check rev_xs7.
Check length_xs1.
Check length_xs7.
Check round_return_zero_4.
Check round_return_two_2.
Check round_skip_zeros30.
Check round_skip_old_map.
Check round_skip_zeros_to4.
Check two_rounds_progress.
Check round_skip_records30.
Check round_skip_records20.
Check round_skip_left6_gen.
Check round_skip_zeros_to4_gen.
Check round_skip_segment_map_gen.
Check round_return_gen.
Check round_return_gen0.
Check round_records.
Check round_segments.
Check round_start.
Check round_records_ok.
Check round_step_nil.
Check round_step_cons.
Check round_step.
Check round_segments_exists.
Check round_process.
Check round_state10_no_step.
Check round_finish_halts.
Check round_segments_halts.
Check round_skip_zeros_to4.
Check round_skip_segment_map.
Check mover_rule_0_1.
Check mover_rule_4_1.
Check mover_rule_0_0.
Check mover_skip_right.
Check mover_skip_left.
Check mover_one_steps_zero.
Check mover_skip_zeros.
Check mover_skip_left_bare.
Check mover_segment_one_bare.
Check mover_segment_succ_bare.
Check mover_one_steps_succ.
Check mover_all_steps.
Check z_odd_add_two_n.
Check cycle_count_steps.
Check cycle_dec_steps.
Check cycle_seg_steps.
Check universal_interpreter_computes_some.
Check universal_interpreter_reduces_halting.
Check wait_then_program_correct.
Check wait_then_graph_correct.
Check tm_self_halting_undecidable.
Check tm_halting_undecidable.
Check encode_program.
Check decode_program_encode.
Check encode_program_injective.
Check decode_program_bits_encode.
Check graph_halts_on_iff_computes.
Check core_to_formal_graph.
Check checked_core_to_formal_graph_sound.
Check RefinementObligations.
Check core_to_formal_graph_preserves_data.
Check core_to_formal_graph_preserves_regions.
Check core_to_formal_graph_preserves_annotations.

Print Assumptions graph_step_preserves_valid.
Print Assumptions checked_core_to_formal_graph_sound.
Print Assumptions graph_step_mod_iso_preserves_valid.
Print Assumptions graph_step_canonical_function_preserves_path_false.
Print Assumptions path_graph_rewrite_turing_equivalent.
Print Assumptions graph_computational_completeness.
Print Assumptions graph_halts_iff_tm_halts.
Print Assumptions diverge_never_returns.
Goal True.
  idtac "BEGIN tm_self_halting_undecidable". exact I.
Qed.
Print Assumptions tm_self_halting_undecidable.
Goal True.
  idtac "END tm_self_halting_undecidable". exact I.
Qed.
Goal True.
  idtac "BEGIN tm_halting_undecidable". exact I.
Qed.
Print Assumptions tm_halting_undecidable.
Goal True.
  idtac "END tm_halting_undecidable". exact I.
Qed.
Print Assumptions same_semantics_iff_obs_equiv.
Print Assumptions sbtm_halts_iff_tm_halts.
Print Assumptions sbtm_step_of_tm_step.
Print Assumptions tm_step_none_iff_sbtm_step_none.
Print Assumptions sbtm_step_some_inv.
Print Assumptions sbtm_halts_iff_tm_halts_binary.
Print Assumptions graph_computes_iff_tm_computes.
Print Assumptions graph_halting_synthetic_undec.
Print Assumptions univ_program_correct.
Print Assumptions universal_interpreter_correct.
Print Assumptions ra_univ_halt_iff_universal_tm.
Print Assumptions ra_univ_halt_iff_universal_graph_snapshot.
Print Assumptions universal_tm_ra_halts_iff_HaltTM_1.
Print Assumptions graph_halts_on_iff_RA_UNIV_HALT.
Print Assumptions graph_halts_on_iff_universal_graph_snapshot.
Print Assumptions tm_halts_iff_HaltsTM.
Print Assumptions graph_steps_cell_count_ge.
Print Assumptions no_exact_output_universal.
Print Assumptions univ_program_encoded_output.
Print Assumptions decode_binary_output_encode.
Print Assumptions binary_univ_program_correct.
Print Assumptions binary_universal_of_implementation.
Print Assumptions binary_compiler_obligation_unsatisfiable.
Print Assumptions tm_computes_iff_HaltsTM_output.
Print Assumptions tm_computes_to_bool_tm_output.
Print Assumptions bool_tm_to_sbtm_output.
Print Assumptions sbtm_to_bsm_output.
Print Assumptions bsm_to_mm_output.
Print Assumptions mm_to_mma2_output.
Print Assumptions mma_to_L_output.
Print Assumptions L_to_UTM_output.
Print Assumptions MMA_to_UTM_output.
Print Assumptions MM_to_UTM_output.
Print Assumptions BSM_to_UTM_output.
Print Assumptions SBTM_to_UTM_output.
Print Assumptions decode_counters_spec.
Print Assumptions decode_tape'_encode_mid.
Print Assumptions utm_final_spec_decodes.
Print Assumptions decode_utm_counters_encode.
Print Assumptions utm_final_spec_decode_counters.
Print Assumptions cps_decode.
Print Assumptions decode_utm_output_cbv_cbn.
Print Assumptions decode_regs_body_of_enc_regs.
Print Assumptions decode_utm_regs_cbv_cbn.
Print Assumptions decode_mma2_state_encode.
Print Assumptions decode_utm_tape_cbv_cbn.
Print Assumptions SBTM_to_UTM_output_decodes.
Print Assumptions SBTM_to_UTM_output_decodes_tape.
Print Assumptions sbtm_tape_output_of_snapshot.
Print Assumptions binary_tm_to_UTM_output_decodes.
Print Assumptions graph_computes_snapshot_graph_program_of_tm.
Print Assumptions universal_graph_program_utm_output.
Print Assumptions universal_prefix_step.
Print Assumptions graph_computes_snapshot_same_tape_except_base.
Print Assumptions utm_input_left.
Print Assumptions utm_input_head.
Print Assumptions graph_step_prefix_eq_utm.
Print Assumptions graph_steps_prefix_eq_utm.
Print Assumptions universal_prefix_output.
Print Assumptions universal_graph_program_prefix_output.
Print Assumptions utm_input_for_tm_eq.
Print Assumptions universal_graph_program_prefix_of_binary_tm.
Print Assumptions decode_sbtm_tape_encode.
Print Assumptions decode_program_prefix_sound.
Print Assumptions universal_interpreter_computes_some.
Print Assumptions wait_then_program_correct.
Print Assumptions wait_then_graph_correct.
Print Assumptions round_segments_halts.

Print Assumptions universal_sbtm_halts_iff_HaltUTM.
Print Assumptions universal_tm_halts_iff_HaltUTM.
Print Assumptions universal_tm_halt_synthetic_undec.

Goal True. idtac "BEGIN native_graph_self_halting_undecidable". exact I. Qed.
Print Assumptions native_graph_self_halting_undecidable.
Goal True. idtac "END native_graph_self_halting_undecidable". exact I. Qed.

Goal True. idtac "BEGIN graph_query_codec_roundtrip". exact I. Qed.
Print Assumptions graph_query_codec_roundtrip.
Goal True. idtac "END graph_query_codec_roundtrip". exact I. Qed.

Goal True. idtac "BEGIN native_graph_halting_undecidable". exact I. Qed.
Print Assumptions native_graph_halting_undecidable.
Goal True. idtac "END native_graph_halting_undecidable". exact I. Qed.

Goal True. idtac "BEGIN empty_singleton_output_reflect". exact I. Qed.
Print Assumptions empty_singleton_output_reflect.
Goal True. idtac "END empty_singleton_output_reflect". exact I. Qed.

Goal True. idtac "BEGIN checked_core_to_formal_graph_iff". exact I. Qed.
Print Assumptions checked_core_to_formal_graph_iff.
Goal True. idtac "END checked_core_to_formal_graph_iff". exact I. Qed.

Goal True. idtac "BEGIN binary_decoded_universal_correct". exact I. Qed.
Print Assumptions binary_decoded_universal_correct.
Goal True. idtac "END binary_decoded_universal_correct". exact I. Qed.

Goal True. idtac "BEGIN binary_decoded_universal_of_implementation". exact I. Qed.
Print Assumptions binary_decoded_universal_of_implementation.
Goal True. idtac "END binary_decoded_universal_of_implementation". exact I. Qed.

Goal True. idtac "BEGIN universal_prefix_output_iff". exact I. Qed.
Print Assumptions universal_prefix_output_iff.
Goal True. idtac "END universal_prefix_output_iff". exact I. Qed.

Goal True. idtac "BEGIN graph_computes_snapshot_graph_program_of_tm_iff". exact I. Qed.
Print Assumptions graph_computes_snapshot_graph_program_of_tm_iff.
Goal True. idtac "END graph_computes_snapshot_graph_program_of_tm_iff". exact I. Qed.

Goal True. idtac "BEGIN universal_prefix_halts_iff_utm". exact I. Qed.
Print Assumptions universal_prefix_halts_iff_utm.
Goal True. idtac "END universal_prefix_halts_iff_utm". exact I. Qed.

Goal True. idtac "BEGIN resolve_in_function_sound". exact I. Qed.
Print Assumptions resolve_in_function_sound.
Goal True. idtac "END resolve_in_function_sound". exact I. Qed.

Goal True. idtac "BEGIN lower_ccr_case_dispatch". exact I. Qed.
Print Assumptions lower_ccr_case_dispatch.
Goal True. idtac "END lower_ccr_case_dispatch". exact I. Qed.

Goal True. idtac "BEGIN resolved_case_next_pc". exact I. Qed.
Print Assumptions resolved_case_next_pc.
Goal True. idtac "END resolved_case_next_pc". exact I. Qed.

Goal True. idtac "BEGIN lower_function_matches_correct". exact I. Qed.
Print Assumptions lower_function_matches_correct.
Goal True. idtac "END lower_function_matches_correct". exact I. Qed.

Goal True. idtac "BEGIN krivine_halt_iff_fixed_graph". exact I. Qed.
Print Assumptions krivine_halt_iff_fixed_graph.
Goal True. idtac "END krivine_halt_iff_fixed_graph". exact I. Qed.

Goal True. idtac "BEGIN krivine_reduces_to_fixed_graph_halt". exact I. Qed.
Print Assumptions krivine_reduces_to_fixed_graph_halt.
Goal True. idtac "END krivine_reduces_to_fixed_graph_halt". exact I. Qed.

Goal True. idtac "BEGIN fixed_graph_halt_synthetic_undec". exact I. Qed.
Print Assumptions fixed_graph_halt_synthetic_undec.
Goal True. idtac "END fixed_graph_halt_synthetic_undec". exact I. Qed.

Goal True. idtac "BEGIN empty_singleton_extensional". exact I. Qed.
Print Assumptions empty_singleton_extensional.
Goal True. idtac "END empty_singleton_extensional". exact I. Qed.

Goal True. idtac "BEGIN empty_singleton_nontrivial". exact I. Qed.
Print Assumptions empty_singleton_nontrivial.
Goal True. idtac "END empty_singleton_nontrivial". exact I. Qed.

Goal True. idtac "BEGIN indexed_graph_codec_roundtrip". exact I. Qed.
Print Assumptions indexed_graph_codec_roundtrip.
Goal True. idtac "END indexed_graph_codec_roundtrip". exact I. Qed.

Goal True. idtac "BEGIN raw_empty_singleton_decided_by_native_graph". exact I. Qed.
Print Assumptions raw_empty_singleton_decided_by_native_graph.
Goal True. idtac "END raw_empty_singleton_decided_by_native_graph". exact I. Qed.

Goal True. idtac "BEGIN raw_graph_rice_fails_for_indexed_code". exact I. Qed.
Print Assumptions raw_graph_rice_fails_for_indexed_code.
Goal True. idtac "END raw_graph_rice_fails_for_indexed_code". exact I. Qed.

Goal True. idtac "BEGIN ordinary_graph_halt_reduces_to_fixed_graph". exact I. Qed.
Print Assumptions ordinary_graph_halt_reduces_to_fixed_graph.
Goal True. idtac "END ordinary_graph_halt_reduces_to_fixed_graph". exact I. Qed.

Goal True. idtac "BEGIN resolve_in_function_iff". exact I. Qed.
Print Assumptions resolve_in_function_iff.
Goal True. idtac "END resolve_in_function_iff". exact I. Qed.

Goal True. idtac "BEGIN single_tape_to_sbtm_correct". exact I. Qed.
Print Assumptions single_tape_to_sbtm_correct.
Goal True. idtac "END single_tape_to_sbtm_correct". exact I. Qed.

Goal True. idtac "BEGIN sbtm_to_register_input_correct". exact I. Qed.
Print Assumptions sbtm_to_register_input_correct.
Goal True. idtac "END sbtm_to_register_input_correct". exact I. Qed.

Goal True. idtac "BEGIN mma_search_term_correct". exact I. Qed.
Print Assumptions mma_search_term_correct.
Goal True. idtac "END mma_search_term_correct". exact I. Qed.

Goal True. idtac "BEGIN cbv_halt_iff_krivine". exact I. Qed.
Print Assumptions cbv_halt_iff_krivine.
Goal True. idtac "END cbv_halt_iff_krivine". exact I. Qed.

Goal True. idtac "BEGIN graph_halt_input_correct". exact I. Qed.
Print Assumptions graph_halt_input_correct.
Goal True. idtac "END graph_halt_input_correct". exact I. Qed.

Goal True. idtac "BEGIN adapt_binary_halting_query_correct". exact I. Qed.
Print Assumptions adapt_binary_halting_query_correct.
Goal True. idtac "END adapt_binary_halting_query_correct". exact I. Qed.

Goal True. idtac "BEGIN ccr_case_fragment_step_preserved". exact I. Qed.
Print Assumptions ccr_case_fragment_step_preserved.
Goal True. idtac "END ccr_case_fragment_step_preserved". exact I. Qed.

Goal True. idtac "BEGIN ccr_lower_case_fragment_trace_preserved". exact I. Qed.
Print Assumptions ccr_lower_case_fragment_trace_preserved.
Goal True. idtac "END ccr_lower_case_fragment_trace_preserved". exact I. Qed.

Goal True. idtac "BEGIN ccr_lower_case_fragment_divergence_iff". exact I. Qed.
Print Assumptions ccr_lower_case_fragment_divergence_iff.
Goal True. idtac "END ccr_lower_case_fragment_divergence_iff". exact I. Qed.

Goal True. idtac "BEGIN strict_decode_binary_output_exact". exact I. Qed.
Print Assumptions strict_decode_binary_output_exact.
Goal True. idtac "END strict_decode_binary_output_exact". exact I. Qed.

Goal True. idtac "BEGIN binary_universal_iff_strict_observation". exact I. Qed.
Print Assumptions binary_universal_iff_strict_observation.
Goal True. idtac "END binary_universal_iff_strict_observation". exact I. Qed.

Goal True. idtac "BEGIN strict_read_binary_query_exact". exact I. Qed.
Print Assumptions strict_read_binary_query_exact.
Goal True. idtac "END strict_read_binary_query_exact". exact I. Qed.

Goal True. idtac "BEGIN binary_query_prefix_free". exact I. Qed.
Print Assumptions binary_query_prefix_free.
Goal True. idtac "END binary_query_prefix_free". exact I. Qed.

Goal True. idtac "BEGIN native_graph_output_unique". exact I. Qed.
Print Assumptions native_graph_output_unique.
Goal True. idtac "END native_graph_output_unique". exact I. Qed.

Goal True. idtac "BEGIN native_delimited_retagger_correct". exact I. Qed.
Print Assumptions native_delimited_retagger_correct.
Goal True. idtac "END native_delimited_retagger_correct". exact I. Qed.

Goal True. idtac "BEGIN native_retagger_preserves_binary_query". exact I. Qed.
Print Assumptions native_retagger_preserves_binary_query.
Goal True. idtac "END native_retagger_preserves_binary_query". exact I. Qed.

Goal True. idtac "BEGIN native_retagger_requires_delimiter". exact I. Qed.
Print Assumptions native_retagger_requires_delimiter.
Goal True. idtac "END native_retagger_requires_delimiter". exact I. Qed.

Goal True. idtac "BEGIN native_frame_writer_correct". exact I. Qed.
Print Assumptions native_frame_writer_correct.
Goal True. idtac "END native_frame_writer_correct". exact I. Qed.

Goal True. idtac "BEGIN native_frame_writer_strict". exact I. Qed.
Print Assumptions native_frame_writer_strict.
Goal True. idtac "END native_frame_writer_strict". exact I. Qed.

Goal True. idtac "BEGIN native_frame_writer_on_binary_query". exact I. Qed.
Print Assumptions native_frame_writer_on_binary_query.
Goal True. idtac "END native_frame_writer_on_binary_query". exact I. Qed.

Goal True. idtac "BEGIN cursor_steps_native". exact I. Qed.
Print Assumptions cursor_steps_native.
Goal True. idtac "END cursor_steps_native". exact I. Qed.

Goal True. idtac "BEGIN parse_native_frame". exact I. Qed.
Print Assumptions parse_native_frame.
Goal True. idtac "END parse_native_frame". exact I. Qed.

Goal True. idtac "BEGIN native_length_parser_cursor". exact I. Qed.
Print Assumptions native_length_parser_cursor.
Goal True. idtac "END native_length_parser_cursor". exact I. Qed.

Goal True. idtac "BEGIN native_length_parser_marks_query". exact I. Qed.
Print Assumptions native_length_parser_marks_query.
Goal True. idtac "END native_length_parser_marks_query". exact I. Qed.

Goal True. idtac "BEGIN native_length_parser_recovers_query". exact I. Qed.
Print Assumptions native_length_parser_recovers_query.
Goal True. idtac "END native_length_parser_recovers_query". exact I. Qed.

Goal True. idtac "BEGIN native_length_parser_consumed_cells". exact I. Qed.
Print Assumptions native_length_parser_consumed_cells.
Goal True. idtac "END native_length_parser_consumed_cells". exact I. Qed.

Goal True. idtac "BEGIN native_result_framer_cursor". exact I. Qed.
Print Assumptions native_result_framer_cursor.
Goal True. idtac "END native_result_framer_cursor". exact I. Qed.

Goal True. idtac "BEGIN native_result_framer_correct". exact I. Qed.
Print Assumptions native_result_framer_correct.
Goal True. idtac "END native_result_framer_correct". exact I. Qed.

Goal True. idtac "BEGIN native_result_framer_exact". exact I. Qed.
Print Assumptions native_result_framer_exact.
Goal True. idtac "END native_result_framer_exact". exact I. Qed.

Goal True. idtac "BEGIN native_result_framer_decodes". exact I. Qed.
Print Assumptions native_result_framer_decodes.
Goal True. idtac "END native_result_framer_decodes". exact I. Qed.

Goal True. idtac "BEGIN linked_result_framer_correct". exact I. Qed.
Print Assumptions linked_result_framer_correct.
Goal True. idtac "END linked_result_framer_correct". exact I. Qed.

Goal True. idtac "BEGIN appended_graph_halt_implies_prefix_halt". exact I. Qed.
Print Assumptions appended_graph_halt_implies_prefix_halt.
Goal True. idtac "END appended_graph_halt_implies_prefix_halt". exact I. Qed.

Goal True. idtac "BEGIN linked_result_framer_observes_exactly_producer". exact I. Qed.
Print Assumptions linked_result_framer_observes_exactly_producer.
Goal True. idtac "END linked_result_framer_observes_exactly_producer". exact I. Qed.

Goal True. idtac "BEGIN fixed_runtime_producer_to_binary_universal". exact I. Qed.
Print Assumptions fixed_runtime_producer_to_binary_universal.
Goal True. idtac "END fixed_runtime_producer_to_binary_universal". exact I. Qed.

(* Native unary equality and reference dispatch over the original query. *)
Check native_unary_comparator_cursor.
Check native_unary_comparator_terminates.
Check native_unary_comparator_exact.
Check native_unary_comparator_equal_exit.
Check dispatch_tagged_rows_exact.
Check dispatch_tagged_frame_exact.
Check native_parser_output_dispatches_exactly.
Goal True. idtac "BEGIN native_unary_comparator_cursor". exact I. Qed.
Print Assumptions native_unary_comparator_cursor.
Goal True. idtac "END native_unary_comparator_cursor". exact I. Qed.
Goal True. idtac "BEGIN native_unary_comparator_terminates". exact I. Qed.
Print Assumptions native_unary_comparator_terminates.
Goal True. idtac "END native_unary_comparator_terminates". exact I. Qed.
Goal True. idtac "BEGIN native_unary_comparator_exact". exact I. Qed.
Print Assumptions native_unary_comparator_exact.
Goal True. idtac "END native_unary_comparator_exact". exact I. Qed.
Goal True. idtac "BEGIN native_unary_comparator_equal_exit". exact I. Qed.
Print Assumptions native_unary_comparator_equal_exit.
Goal True. idtac "END native_unary_comparator_equal_exit". exact I. Qed.
Goal True. idtac "BEGIN dispatch_tagged_rows_exact". exact I. Qed.
Print Assumptions dispatch_tagged_rows_exact.
Goal True. idtac "END dispatch_tagged_rows_exact". exact I. Qed.
Goal True. idtac "BEGIN dispatch_tagged_frame_exact". exact I. Qed.
Print Assumptions dispatch_tagged_frame_exact.
Goal True. idtac "END dispatch_tagged_frame_exact". exact I. Qed.
Goal True. idtac "BEGIN native_parser_output_dispatches_exactly". exact I. Qed.
Print Assumptions native_parser_output_dispatches_exactly.
Goal True. idtac "END native_parser_output_dispatches_exactly". exact I. Qed.

(* Dispatch by a fixed native scanner on an explicitly arranged rule table. *)
Check native_scan_one_row.
Check native_scan_first_row_cursor.
Check first_row_is_find_rule.
Check first_row_is_earliest.
Check scanner_has_run.
Check native_scan_first_row_exact.
Check native_scan_dispatch_agrees_with_find_rule.

Goal True. idtac "BEGIN native_scan_one_row". exact I. Qed.
Print Assumptions native_scan_one_row.
Goal True. idtac "END native_scan_one_row". exact I. Qed.

Goal True. idtac "BEGIN native_scan_first_row_cursor". exact I. Qed.
Print Assumptions native_scan_first_row_cursor.
Goal True. idtac "END native_scan_first_row_cursor". exact I. Qed.

Goal True. idtac "BEGIN first_row_is_find_rule". exact I. Qed.
Print Assumptions first_row_is_find_rule.
Goal True. idtac "END first_row_is_find_rule". exact I. Qed.

Goal True. idtac "BEGIN first_row_is_earliest". exact I. Qed.
Print Assumptions first_row_is_earliest.
Goal True. idtac "END first_row_is_earliest". exact I. Qed.

Goal True. idtac "BEGIN scanner_has_run". exact I. Qed.
Print Assumptions scanner_has_run.
Goal True. idtac "END scanner_has_run". exact I. Qed.

Goal True. idtac "BEGIN native_scan_first_row_exact". exact I. Qed.
Print Assumptions native_scan_first_row_exact.
Goal True. idtac "END native_scan_first_row_exact". exact I. Qed.

Goal True. idtac "BEGIN native_scan_dispatch_agrees_with_find_rule". exact I. Qed.
Print Assumptions native_scan_dispatch_agrees_with_find_rule.
Goal True. idtac "END native_scan_dispatch_agrees_with_find_rule". exact I. Qed.

(* Native original-query parsing and transfer into scratch. *)
Check native_copy_block_cursor.
Check native_copy_query_program_cursor.
Check native_copy_query_program_exact.
Check native_copy_query_program_unique.

Goal True. idtac "BEGIN native_copy_block_cursor". exact I. Qed.
Print Assumptions native_copy_block_cursor.
Goal True. idtac "END native_copy_block_cursor". exact I. Qed.

Goal True. idtac "BEGIN native_copy_query_program_cursor". exact I. Qed.
Print Assumptions native_copy_query_program_cursor.
Goal True. idtac "END native_copy_query_program_cursor". exact I. Qed.

Goal True. idtac "BEGIN native_copy_query_program_exact". exact I. Qed.
Print Assumptions native_copy_query_program_exact.
Goal True. idtac "END native_copy_query_program_exact". exact I. Qed.

Goal True. idtac "BEGIN native_copy_query_program_unique". exact I. Qed.
Print Assumptions native_copy_query_program_unique.
Goal True. idtac "END native_copy_query_program_unique". exact I. Qed.

(* One native row from unarranged tagged fields to selected actions. *)
Check scan_cursor_observes_selected_fields.
Check field_phase.
Check native_arrange_row_cursor.
Check native_arrange_and_dispatch_cursor.
Check native_arrange_and_dispatch_total.
Check native_arrange_and_dispatch_exact.

Goal True. idtac "BEGIN scan_cursor_observes_selected_fields". exact I. Qed.
Print Assumptions scan_cursor_observes_selected_fields.
Goal True. idtac "END scan_cursor_observes_selected_fields". exact I. Qed.

Goal True. idtac "BEGIN field_phase". exact I. Qed.
Print Assumptions field_phase.
Goal True. idtac "END field_phase". exact I. Qed.

Goal True. idtac "BEGIN native_arrange_row_cursor". exact I. Qed.
Print Assumptions native_arrange_row_cursor.
Goal True. idtac "END native_arrange_row_cursor". exact I. Qed.

Goal True. idtac "BEGIN native_arrange_and_dispatch_cursor". exact I. Qed.
Print Assumptions native_arrange_and_dispatch_cursor.
Goal True. idtac "END native_arrange_and_dispatch_cursor". exact I. Qed.

Goal True. idtac "BEGIN native_arrange_and_dispatch_total". exact I. Qed.
Print Assumptions native_arrange_and_dispatch_total.
Goal True. idtac "END native_arrange_and_dispatch_total". exact I. Qed.

Goal True. idtac "BEGIN native_arrange_and_dispatch_exact". exact I. Qed.
Print Assumptions native_arrange_and_dispatch_exact.
Goal True. idtac "END native_arrange_and_dispatch_exact". exact I. Qed.

(* Read the first raw rule, preserve its suffix, and link native dispatch. *)
Check walk_full_fields.
Check native_feed_first_row_cursor.
Check native_feed_empty_cursor.
Check native_feed_dispatch_cursor.
Check native_feed_dispatch_total.
Check native_feed_dispatch_exact.

Goal True. idtac "BEGIN walk_full_fields". exact I. Qed.
Print Assumptions walk_full_fields.
Goal True. idtac "END walk_full_fields". exact I. Qed.

Goal True. idtac "BEGIN native_feed_first_row_cursor". exact I. Qed.
Print Assumptions native_feed_first_row_cursor.
Goal True. idtac "END native_feed_first_row_cursor". exact I. Qed.

Goal True. idtac "BEGIN native_feed_empty_cursor". exact I. Qed.
Print Assumptions native_feed_empty_cursor.
Goal True. idtac "END native_feed_empty_cursor". exact I. Qed.

Goal True. idtac "BEGIN native_feed_dispatch_cursor". exact I. Qed.
Print Assumptions native_feed_dispatch_cursor.
Goal True. idtac "END native_feed_dispatch_cursor". exact I. Qed.

Goal True. idtac "BEGIN native_feed_dispatch_total". exact I. Qed.
Print Assumptions native_feed_dispatch_total.
Goal True. idtac "END native_feed_dispatch_total". exact I. Qed.

Goal True. idtac "BEGIN native_feed_dispatch_exact". exact I. Qed.
Print Assumptions native_feed_dispatch_exact.
Goal True. idtac "END native_feed_dispatch_exact". exact I. Qed.

(* Whole-table first-match loop over the original five-field order. *)
Check native_retry_after_miss.
Check native_lookup_loop_cursor.
Check native_lookup_loop_total.
Check native_lookup_loop_exact.

Goal True. idtac "BEGIN native_retry_after_miss". exact I. Qed.
Print Assumptions native_retry_after_miss.
Goal True. idtac "END native_retry_after_miss". exact I. Qed.

Goal True. idtac "BEGIN native_lookup_loop_cursor". exact I. Qed.
Print Assumptions native_lookup_loop_cursor.
Goal True. idtac "END native_lookup_loop_cursor". exact I. Qed.

Goal True. idtac "BEGIN native_lookup_loop_total". exact I. Qed.
Print Assumptions native_lookup_loop_total.
Goal True. idtac "END native_lookup_loop_total". exact I. Qed.

Goal True. idtac "BEGIN native_lookup_loop_exact". exact I. Qed.
Print Assumptions native_lookup_loop_exact.
Goal True. idtac "END native_lookup_loop_exact". exact I. Qed.

(* Execution of staged actions and exact allocated-tape observation. *)
Check native_stage_snapshot_action.
Check native_snapshot_action_cursor.
Check native_snapshot_action_graph.
Check native_snapshot_action_exact.
Check native_action_agrees_with_canonical_graph_step.
Check action_allocates_exactly_at_boundary.
Check decode_snapshot_payload_exact.
Check native_snapshot_action_decodes.

Goal True. idtac "BEGIN native_stage_snapshot_action". exact I. Qed.
Print Assumptions native_stage_snapshot_action.
Goal True. idtac "END native_stage_snapshot_action". exact I. Qed.

Goal True. idtac "BEGIN native_snapshot_action_cursor". exact I. Qed.
Print Assumptions native_snapshot_action_cursor.
Goal True. idtac "END native_snapshot_action_cursor". exact I. Qed.

Goal True. idtac "BEGIN native_snapshot_action_graph". exact I. Qed.
Print Assumptions native_snapshot_action_graph.
Goal True. idtac "END native_snapshot_action_graph". exact I. Qed.

Goal True. idtac "BEGIN native_snapshot_action_exact". exact I. Qed.
Print Assumptions native_snapshot_action_exact.
Goal True. idtac "END native_snapshot_action_exact". exact I. Qed.

Goal True. idtac "BEGIN native_action_agrees_with_canonical_graph_step". exact I. Qed.
Print Assumptions native_action_agrees_with_canonical_graph_step.
Goal True. idtac "END native_action_agrees_with_canonical_graph_step". exact I. Qed.

Goal True. idtac "BEGIN action_allocates_exactly_at_boundary". exact I. Qed.
Print Assumptions action_allocates_exactly_at_boundary.
Goal True. idtac "END action_allocates_exactly_at_boundary". exact I. Qed.

Goal True. idtac "BEGIN decode_snapshot_payload_exact". exact I. Qed.
Print Assumptions decode_snapshot_payload_exact.
Goal True. idtac "END decode_snapshot_payload_exact". exact I. Qed.

Goal True. idtac "BEGIN native_snapshot_action_decodes". exact I. Qed.
Print Assumptions native_snapshot_action_decodes.
Goal True. idtac "END native_snapshot_action_decodes". exact I. Qed.

(* Extract the live lookup key in native scratch. *)
Check native_snapshot_key_cursor.
Check native_snapshot_key_graph.
Check native_snapshot_key_exact.

Goal True. idtac "BEGIN native_snapshot_key_cursor". exact I. Qed.
Print Assumptions native_snapshot_key_cursor.
Goal True. idtac "END native_snapshot_key_cursor". exact I. Qed.

Goal True. idtac "BEGIN native_snapshot_key_graph". exact I. Qed.
Print Assumptions native_snapshot_key_graph.
Goal True. idtac "END native_snapshot_key_graph". exact I. Qed.

Goal True. idtac "BEGIN native_snapshot_key_exact". exact I. Qed.
Print Assumptions native_snapshot_key_exact.
Goal True. idtac "END native_snapshot_key_exact". exact I. Qed.

Check key_after_observed_native_action.
Goal True. idtac "BEGIN key_after_observed_native_action". exact I. Qed.
Print Assumptions key_after_observed_native_action.
Goal True. idtac "END key_after_observed_native_action". exact I. Qed.

Check native_stage_snapshot_action_framed.
Goal True. idtac "BEGIN native_stage_snapshot_action_framed". exact I. Qed.
Print Assumptions native_stage_snapshot_action_framed.
Goal True. idtac "END native_stage_snapshot_action_framed". exact I. Qed.

Check native_snapshot_action_framed_cursor.
Goal True. idtac "BEGIN native_snapshot_action_framed_cursor". exact I. Qed.
Print Assumptions native_snapshot_action_framed_cursor.
Goal True. idtac "END native_snapshot_action_framed_cursor". exact I. Qed.

Check native_snapshot_compacts_cursor.
Goal True. idtac "BEGIN native_snapshot_compacts_cursor". exact I. Qed.
Print Assumptions native_snapshot_compacts_cursor.
Goal True. idtac "END native_snapshot_compacts_cursor". exact I. Qed.

Check native_padded_snapshot_key_cursor.
Goal True. idtac "BEGIN native_padded_snapshot_key_cursor". exact I. Qed.
Print Assumptions native_padded_snapshot_key_cursor.
Goal True. idtac "END native_padded_snapshot_key_cursor". exact I. Qed.

Check native_staged_next_key_cursor.
Goal True. idtac "BEGIN native_staged_next_key_cursor". exact I. Qed.
Print Assumptions native_staged_next_key_cursor.
Goal True. idtac "END native_staged_next_key_cursor". exact I. Qed.

Check native_staged_next_key_graph.
Goal True. idtac "BEGIN native_staged_next_key_graph". exact I. Qed.
Print Assumptions native_staged_next_key_graph.
Goal True. idtac "END native_staged_next_key_graph". exact I. Qed.

Check native_staged_next_key_exact.
Goal True. idtac "BEGIN native_staged_next_key_exact". exact I. Qed.
Print Assumptions native_staged_next_key_exact.
Goal True. idtac "END native_staged_next_key_exact". exact I. Qed.

Check native_snapshot_key_cursor_shape.
Goal True. idtac "BEGIN native_snapshot_key_cursor_shape". exact I. Qed.
Print Assumptions native_snapshot_key_cursor_shape.
Goal True. idtac "END native_snapshot_key_cursor_shape". exact I. Qed.

Check native_retaining_key_cursor.
Goal True. idtac "BEGIN native_retaining_key_cursor". exact I. Qed.
Print Assumptions native_retaining_key_cursor.
Goal True. idtac "END native_retaining_key_cursor". exact I. Qed.

Check native_action_to_canonical_cursor.
Goal True. idtac "BEGIN native_action_to_canonical_cursor". exact I. Qed.
Print Assumptions native_action_to_canonical_cursor.
Goal True. idtac "END native_action_to_canonical_cursor". exact I. Qed.

Check native_staged_resume_cursor.
Goal True. idtac "BEGIN native_staged_resume_cursor". exact I. Qed.
Print Assumptions native_staged_resume_cursor.
Goal True. idtac "END native_staged_resume_cursor". exact I. Qed.

Check native_staged_resume_graph.
Goal True. idtac "BEGIN native_staged_resume_graph". exact I. Qed.
Print Assumptions native_staged_resume_graph.
Goal True. idtac "END native_staged_resume_graph". exact I. Qed.

Check native_action_to_canonical_shape.
Goal True. idtac "BEGIN native_action_to_canonical_shape". exact I. Qed.
Print Assumptions native_action_to_canonical_shape.
Goal True. idtac "END native_action_to_canonical_shape". exact I. Qed.

Check native_staged_resume_shape.
Goal True. idtac "BEGIN native_staged_resume_shape". exact I. Qed.
Print Assumptions native_staged_resume_shape.
Goal True. idtac "END native_staged_resume_shape". exact I. Qed.

Check native_key_prepares_rule_loop.
Goal True. idtac "BEGIN native_key_prepares_rule_loop". exact I. Qed.
Print Assumptions native_key_prepares_rule_loop.
Goal True. idtac "END native_key_prepares_rule_loop". exact I. Qed.

Check native_bridge_lookup_cursor.
Goal True. idtac "BEGIN native_bridge_lookup_cursor". exact I. Qed.
Print Assumptions native_bridge_lookup_cursor.
Goal True. idtac "END native_bridge_lookup_cursor". exact I. Qed.

Check native_staged_next_lookup.
Goal True. idtac "BEGIN native_staged_next_lookup". exact I. Qed.
Print Assumptions native_staged_next_lookup.
Goal True. idtac "END native_staged_next_lookup". exact I. Qed.

Check exact_universal_run_halts_iff.
Goal True. idtac "BEGIN exact_universal_run_halts_iff". exact I. Qed.
Print Assumptions exact_universal_run_halts_iff.
Goal True. idtac "END exact_universal_run_halts_iff". exact I. Qed.

Check exact_universal_run_no_false_halt.
Goal True. idtac "BEGIN exact_universal_run_no_false_halt". exact I. Qed.
Print Assumptions exact_universal_run_no_false_halt.
Goal True. idtac "END exact_universal_run_no_false_halt". exact I. Qed.

Check fixed_runtime_producer_to_exact_universal.
Goal True. idtac "BEGIN fixed_runtime_producer_to_exact_universal". exact I. Qed.
Print Assumptions fixed_runtime_producer_to_exact_universal.
Goal True. idtac "END fixed_runtime_producer_to_exact_universal". exact I. Qed.

Check native_retry_after_miss_framed.
Goal True. idtac "BEGIN native_retry_after_miss_framed". exact I. Qed.
Print Assumptions native_retry_after_miss_framed.
Goal True. idtac "END native_retry_after_miss_framed". exact I. Qed.

Check native_lookup_loop_framed_exit.
Goal True. idtac "BEGIN native_lookup_loop_framed_exit". exact I. Qed.
Print Assumptions native_lookup_loop_framed_exit.
Goal True. idtac "END native_lookup_loop_framed_exit". exact I. Qed.

Check native_staged_lookup_entry_physical.
Goal True. idtac "BEGIN native_staged_lookup_entry_physical". exact I. Qed.
Print Assumptions native_staged_lookup_entry_physical.
Goal True. idtac "END native_staged_lookup_entry_physical". exact I. Qed.

Check native_staged_next_lookup_framed.
Goal True. idtac "BEGIN native_staged_next_lookup_framed". exact I. Qed.
Print Assumptions native_staged_next_lookup_framed.
Goal True. idtac "END native_staged_next_lookup_framed". exact I. Qed.

Check prepare_return_action.
Goal True. idtac "BEGIN prepare_return_action". exact I. Qed.
Print Assumptions prepare_return_action.
Goal True. idtac "END prepare_return_action". exact I. Qed.

Check native_staged_lookup_return_cursor.
Goal True. idtac "BEGIN native_staged_lookup_return_cursor". exact I. Qed.
Print Assumptions native_staged_lookup_return_cursor.
Goal True. idtac "END native_staged_lookup_return_cursor". exact I. Qed.

Check positive_macro_forward.
Goal True. idtac "BEGIN positive_macro_forward". exact I. Qed.
Print Assumptions positive_macro_forward.
Goal True. idtac "END positive_macro_forward". exact I. Qed.

Check positive_macro_reflects_halt.
Goal True. idtac "BEGIN positive_macro_reflects_halt". exact I. Qed.
Print Assumptions positive_macro_reflects_halt.
Goal True. idtac "END positive_macro_reflects_halt". exact I. Qed.

Check positive_macro_no_false_halt.
Goal True. idtac "BEGIN positive_macro_no_false_halt". exact I. Qed.
Print Assumptions positive_macro_no_false_halt.
Goal True. idtac "END positive_macro_no_false_halt". exact I. Qed.

Check native_resume_lookup_exit.
Goal True. idtac "BEGIN native_resume_lookup_exit". exact I. Qed.
Print Assumptions native_resume_lookup_exit.
Goal True. idtac "END native_resume_lookup_exit". exact I. Qed.

Check native_banded_lookup_start.
Goal True. idtac "BEGIN native_banded_lookup_start". exact I. Qed.
Print Assumptions native_banded_lookup_start.
Goal True. idtac "END native_banded_lookup_start". exact I. Qed.

Check native_banded_lookup_return.
Goal True. idtac "BEGIN native_banded_lookup_return". exact I. Qed.
Print Assumptions native_banded_lookup_return.
Goal True. idtac "END native_banded_lookup_return". exact I. Qed.

Check native_interpreter_preserves_banded_lookup.
Goal True. idtac "BEGIN native_interpreter_preserves_banded_lookup". exact I. Qed.
Print Assumptions native_interpreter_preserves_banded_lookup.
Goal True. idtac "END native_interpreter_preserves_banded_lookup". exact I. Qed.

Check native_cleanup_reenters_writeback.
Goal True. idtac "BEGIN native_cleanup_reenters_writeback". exact I. Qed.
Print Assumptions native_cleanup_reenters_writeback.
Goal True. idtac "END native_cleanup_reenters_writeback". exact I. Qed.

Check native_assembler_link_transparent.
Goal True. idtac "BEGIN native_assembler_link_transparent". exact I. Qed.
Print Assumptions native_assembler_link_transparent.
Goal True. idtac "END native_assembler_link_transparent". exact I. Qed.

Check linked_native_cleanup_reenters_writeback.
Goal True. idtac "BEGIN linked_native_cleanup_reenters_writeback". exact I. Qed.
Print Assumptions linked_native_cleanup_reenters_writeback.
Goal True. idtac "END linked_native_cleanup_reenters_writeback". exact I. Qed.

Check native_assembly_window_copies.
Goal True. idtac "BEGIN native_assembly_window_copies". exact I. Qed.
Print Assumptions native_assembly_window_copies.
Goal True. idtac "END native_assembly_window_copies". exact I. Qed.

Check native_exhaustion_keeps_final_configuration.
Goal True. idtac "BEGIN native_exhaustion_keeps_final_configuration". exact I. Qed.
Print Assumptions native_exhaustion_keeps_final_configuration.
Goal True. idtac "END native_exhaustion_keeps_final_configuration". exact I. Qed.

Check native_concrete_assembly_window_copies.
Goal True. idtac "BEGIN native_concrete_assembly_window_copies". exact I. Qed.
Print Assumptions native_concrete_assembly_window_copies.
Goal True. idtac "END native_concrete_assembly_window_copies". exact I. Qed.

Check native_locates_all_six_windows.
Goal True. idtac "BEGIN native_locates_all_six_windows". exact I. Qed.
Print Assumptions native_locates_all_six_windows.
Goal True. idtac "END native_locates_all_six_windows". exact I. Qed.

Check native_assembly_job_success.
Goal True. idtac "BEGIN native_assembly_job_success". exact I. Qed.
Print Assumptions native_assembly_job_success.
Goal True. idtac "END native_assembly_job_success". exact I. Qed.

Check native_first_state_job.
Goal True. idtac "BEGIN native_first_state_job". exact I. Qed.
Print Assumptions native_first_state_job.
Goal True. idtac "END native_first_state_job". exact I. Qed.

Check native_round_exact_probe_dispatch.
Goal True. idtac "BEGIN native_round_exact_probe_dispatch". exact I. Qed.
Print Assumptions native_round_exact_probe_dispatch.
Goal True. idtac "END native_round_exact_probe_dispatch". exact I. Qed.

Check native_matched_round_reaches_second_job.
Goal True. idtac "BEGIN native_matched_round_reaches_second_job". exact I. Qed.
Print Assumptions native_matched_round_reaches_second_job.
Goal True. idtac "END native_matched_round_reaches_second_job". exact I. Qed.

Check native_round_exact_first_or_exhausted.
Goal True. idtac "BEGIN native_round_exact_first_or_exhausted". exact I. Qed.
Print Assumptions native_round_exact_first_or_exhausted.
Goal True. idtac "END native_round_exact_first_or_exhausted". exact I. Qed.

Check checked_rules_exact.
Goal True. idtac "BEGIN checked_rules_exact". exact I. Qed.
Print Assumptions checked_rules_exact.
Goal True. idtac "END checked_rules_exact". exact I. Qed.

Check take_plans_certified.
Goal True. idtac "BEGIN take_plans_certified". exact I. Qed.
Print Assumptions take_plans_certified.
Goal True. idtac "END take_plans_certified". exact I. Qed.

Check certified_take_after_origin.
Goal True. idtac "BEGIN certified_take_after_origin". exact I. Qed.
Print Assumptions certified_take_after_origin.
Goal True. idtac "END certified_take_after_origin". exact I. Qed.

Check native_after_last_job_returns.
Goal True. idtac "BEGIN native_after_last_job_returns". exact I. Qed.
Print Assumptions native_after_last_job_returns.
Goal True. idtac "END native_after_last_job_returns". exact I. Qed.

Check certified_skip_left_after_origin.
Goal True. idtac "BEGIN certified_skip_left_after_origin". exact I. Qed.
Print Assumptions certified_skip_left_after_origin.
Goal True. idtac "END certified_skip_left_after_origin". exact I. Qed.

Check native_run_remaining_five_jobs.
Goal True. idtac "BEGIN native_run_remaining_five_jobs". exact I. Qed.
Print Assumptions native_run_remaining_five_jobs.
Goal True. idtac "END native_run_remaining_five_jobs". exact I. Qed.

Check native_matched_frame_reenters.
Goal True. idtac "BEGIN native_matched_frame_reenters". exact I. Qed.
Print Assumptions native_matched_frame_reenters.
Goal True. idtac "END native_matched_frame_reenters". exact I. Qed.

Check native_one_round_reenters_or_exhausts.
Goal True. idtac "BEGIN native_one_round_reenters_or_exhausts". exact I. Qed.
Print Assumptions native_one_round_reenters_or_exhausts.
Goal True. idtac "END native_one_round_reenters_or_exhausts". exact I. Qed.

Check native_private_round_halts_iff.
Goal True. idtac "BEGIN native_private_round_halts_iff". exact I. Qed.
Print Assumptions native_private_round_halts_iff.
Goal True. idtac "END native_private_round_halts_iff". exact I. Qed.

Check native_private_round_no_false_halt.
Goal True. idtac "BEGIN native_private_round_no_false_halt". exact I. Qed.
Print Assumptions native_private_round_no_false_halt.
Goal True. idtac "END native_private_round_no_false_halt". exact I. Qed.

Check native_preloaded_matches_original_halt.
Goal True. idtac "BEGIN native_preloaded_matches_original_halt". exact I. Qed.
Print Assumptions native_preloaded_matches_original_halt.
Goal True. idtac "END native_preloaded_matches_original_halt". exact I. Qed.

Check native_private_final_matches_original.
Goal True. idtac "BEGIN native_private_final_matches_original". exact I. Qed.
Print Assumptions native_private_final_matches_original.
Goal True. idtac "END native_private_final_matches_original". exact I. Qed.

Check native_public_marks_initial_sources.
Goal True. idtac "BEGIN native_public_marks_initial_sources". exact I. Qed.
Print Assumptions native_public_marks_initial_sources.
Goal True. idtac "END native_public_marks_initial_sources". exact I. Qed.

Check public_boot_selects_its_first_action.
Goal True. idtac "BEGIN public_boot_selects_its_first_action". exact I. Qed.
Print Assumptions public_boot_selects_its_first_action.
Goal True. idtac "END public_boot_selects_its_first_action". exact I. Qed.

Check bootstrap_plans_certified.
Goal True. idtac "BEGIN bootstrap_plans_certified". exact I. Qed.
Print Assumptions bootstrap_plans_certified.
Goal True. idtac "END bootstrap_plans_certified". exact I. Qed.

Check public_boot_prefix_halt_equivalence.
Goal True. idtac "BEGIN public_boot_prefix_halt_equivalence". exact I. Qed.
Print Assumptions public_boot_prefix_halt_equivalence.
Goal True. idtac "END public_boot_prefix_halt_equivalence". exact I. Qed.

Check public_rows_copied.
Goal True. idtac "BEGIN public_rows_copied". exact I. Qed.
Print Assumptions public_rows_copied.
Goal True. idtac "END public_rows_copied". exact I. Qed.

Check public_start_copied.
Goal True. idtac "BEGIN public_start_copied". exact I. Qed.
Print Assumptions public_start_copied.
Goal True. idtac "END public_start_copied". exact I. Qed.

Check public_input_copied.
Goal True. idtac "BEGIN public_input_copied". exact I. Qed.
Print Assumptions public_input_copied.
Goal True. idtac "END public_input_copied". exact I. Qed.

Check public_boot_installs_first_configuration.
Goal True. idtac "BEGIN public_boot_installs_first_configuration". exact I. Qed.
Print Assumptions public_boot_installs_first_configuration.
Goal True. idtac "END public_boot_installs_first_configuration". exact I. Qed.

Check public_input_enters_verified_round_invariant.
Goal True. idtac "BEGIN public_input_enters_verified_round_invariant". exact I. Qed.
Print Assumptions public_input_enters_verified_round_invariant.
Goal True. idtac "END public_input_enters_verified_round_invariant". exact I. Qed.

Check public_binary_input_halts_iff_original.
Goal True. idtac "BEGIN public_binary_input_halts_iff_original". exact I. Qed.
Print Assumptions public_binary_input_halts_iff_original.
Goal True. idtac "END public_binary_input_halts_iff_original". exact I. Qed.

Check public_input_enters_exact_round_invariant.
Goal True. idtac "BEGIN public_input_enters_exact_round_invariant". exact I. Qed.
Print Assumptions public_input_enters_exact_round_invariant.
Goal True. idtac "END public_input_enters_exact_round_invariant". exact I. Qed.

Check delivery_materializes_retained_values.
Goal True. idtac "BEGIN delivery_materializes_retained_values". exact I. Qed.
Print Assumptions delivery_materializes_retained_values.
Goal True. idtac "END delivery_materializes_retained_values". exact I. Qed.

Check actual_public_retained_output.
Goal True. idtac "BEGIN actual_public_retained_output". exact I. Qed.
Print Assumptions actual_public_retained_output.
Goal True. idtac "END actual_public_retained_output". exact I. Qed.

Check public_output_exists_after_source_halt.
Goal True. idtac "BEGIN public_output_exists_after_source_halt". exact I. Qed.
Print Assumptions public_output_exists_after_source_halt.
Goal True. idtac "END public_output_exists_after_source_halt". exact I. Qed.

Check public_graph_computes_iff_framed.
Goal True. idtac "BEGIN public_graph_computes_iff_framed". exact I. Qed.
Print Assumptions public_graph_computes_iff_framed.
Goal True. idtac "END public_graph_computes_iff_framed". exact I. Qed.

Check public_graph_halting_equivalence.
Goal True. idtac "BEGIN public_graph_halting_equivalence". exact I. Qed.
Print Assumptions public_graph_halting_equivalence.
Goal True. idtac "END public_graph_halting_equivalence". exact I. Qed.

Check native_public_binary_universal.
Goal True. idtac "BEGIN native_public_binary_universal". exact I. Qed.
Print Assumptions native_public_binary_universal.
Goal True. idtac "END native_public_binary_universal". exact I. Qed.

Check native_public_binary_universal_exists.
Goal True. idtac "BEGIN native_public_binary_universal_exists". exact I. Qed.
Print Assumptions native_public_binary_universal_exists.
Goal True. idtac "END native_public_binary_universal_exists". exact I. Qed.

Check standard_raw_graph_rice_counterexample.
Goal True. idtac "BEGIN standard_raw_graph_rice_counterexample". exact I. Qed.
Print Assumptions standard_raw_graph_rice_counterexample.
Goal True. idtac "END standard_raw_graph_rice_counterexample". exact I. Qed.

Check standard_raw_empty_singleton_decidable.
Goal True. idtac "BEGIN standard_raw_empty_singleton_decidable". exact I. Qed.
Print Assumptions standard_raw_empty_singleton_decidable.
Goal True. idtac "END standard_raw_empty_singleton_decidable". exact I. Qed.

Check specialize_closed_graph_halts.
Goal True. idtac "BEGIN specialize_closed_graph_halts". exact I. Qed.
Print Assumptions specialize_closed_graph_halts.
Goal True. idtac "END specialize_closed_graph_halts". exact I. Qed.

Check machine_decider_is_synthetic.
Goal True. idtac "BEGIN machine_decider_is_synthetic". exact I. Qed.
Print Assumptions machine_decider_is_synthetic.
Goal True. idtac "END machine_decider_is_synthetic". exact I. Qed.

Check raw_wait_gate_would_decide_fixed_halt.
Goal True. idtac "BEGIN raw_wait_gate_would_decide_fixed_halt". exact I. Qed.
Print Assumptions raw_wait_gate_would_decide_fixed_halt.
Goal True. idtac "END raw_wait_gate_would_decide_fixed_halt". exact I. Qed.

Check native_rice_closed_halting_observation.
Goal True. idtac "BEGIN native_rice_closed_halting_observation". exact I. Qed.
Print Assumptions native_rice_closed_halting_observation.
Goal True. idtac "END native_rice_closed_halting_observation". exact I. Qed.
Check framed_rice_from_native_wait_gate.
Goal True. idtac "BEGIN framed_rice_from_native_wait_gate". exact I. Qed.
Print Assumptions framed_rice_from_native_wait_gate.
Goal True. idtac "END framed_rice_from_native_wait_gate". exact I. Qed.

Check unconditional_standard_raw_rice_is_false.
Goal True. idtac "BEGIN unconditional_standard_raw_rice_is_false". exact I. Qed.
Print Assumptions unconditional_standard_raw_rice_is_false.
Goal True. idtac "END unconditional_standard_raw_rice_is_false". exact I. Qed.

Check halt_handoff_exact_run.
Goal True. idtac "BEGIN halt_handoff_exact_run". exact I. Qed.
Print Assumptions halt_handoff_exact_run.
Goal True. idtac "END halt_handoff_exact_run". exact I. Qed.

Check halt_handoff_halts_iff.
Goal True. idtac "BEGIN halt_handoff_halts_iff". exact I. Qed.
Print Assumptions halt_handoff_halts_iff.
Goal True. idtac "END halt_handoff_halts_iff". exact I. Qed.

Check attached_handoff_exact_checkpoint.
Goal True. idtac "BEGIN attached_handoff_exact_checkpoint". exact I. Qed.
Print Assumptions attached_handoff_exact_checkpoint.
Goal True. idtac "END attached_handoff_exact_checkpoint". exact I. Qed.

Check attached_graph_reaches_handoff_iff.
Goal True. idtac "BEGIN attached_graph_reaches_handoff_iff". exact I. Qed.
Print Assumptions attached_graph_reaches_handoff_iff.
Goal True. idtac "END attached_graph_reaches_handoff_iff". exact I. Qed.

Check closed_trigger_reaches_handoff_iff.
Goal True. idtac "BEGIN closed_trigger_reaches_handoff_iff". exact I. Qed.
Print Assumptions closed_trigger_reaches_handoff_iff.
Goal True. idtac "END closed_trigger_reaches_handoff_iff". exact I. Qed.

Check strict_decode_sealed_tape.
Goal True. idtac "BEGIN strict_decode_sealed_tape". exact I. Qed.
Print Assumptions strict_decode_sealed_tape.
Goal True. idtac "END strict_decode_sealed_tape". exact I. Qed.

Check fold_lookup_dispatch.
Goal True. idtac "BEGIN fold_lookup_dispatch". exact I. Qed.
Print Assumptions fold_lookup_dispatch.
Goal True. idtac "END fold_lookup_dispatch". exact I. Qed.

Check fold_pack_roundtrip.
Goal True. idtac "BEGIN fold_pack_roundtrip". exact I. Qed.
Print Assumptions fold_pack_roundtrip.
Goal True. idtac "END fold_pack_roundtrip". exact I. Qed.

Check folded_trigger_preserves_runtime.
Goal True. idtac "BEGIN folded_trigger_preserves_runtime". exact I. Qed.
Print Assumptions folded_trigger_preserves_runtime.
Goal True. idtac "END folded_trigger_preserves_runtime". exact I. Qed.

Check fold_boot_preserves_entry_input.
Goal True. idtac "BEGIN fold_boot_preserves_entry_input". exact I. Qed.
Print Assumptions fold_boot_preserves_entry_input.
Goal True. idtac "END fold_boot_preserves_entry_input". exact I. Qed.

Check booted_fold_preserves_runtime.
Goal True. idtac "BEGIN booted_fold_preserves_runtime". exact I. Qed.
Print Assumptions booted_fold_preserves_runtime.
Goal True. idtac "END booted_fold_preserves_runtime". exact I. Qed.

Check fold_release_returns_runtime.
Goal True. idtac "BEGIN fold_release_returns_runtime". exact I. Qed.
Print Assumptions fold_release_returns_runtime.
Goal True. idtac "END fold_release_returns_runtime". exact I. Qed.

Check isolated_halt_releases_runtime.
Goal True. idtac "BEGIN isolated_halt_releases_runtime". exact I. Qed.
Print Assumptions isolated_halt_releases_runtime.
Goal True. idtac "END isolated_halt_releases_runtime". exact I. Qed.

Check isolated_trigger_halts_iff_folded_trigger.
Goal True. idtac "BEGIN isolated_trigger_halts_iff_folded_trigger". exact I. Qed.
Print Assumptions isolated_trigger_halts_iff_folded_trigger.
Goal True. idtac "END isolated_trigger_halts_iff_folded_trigger". exact I. Qed.

Check layout_tick_source_matches.
Goal True. idtac "BEGIN layout_tick_source_matches". exact I. Qed.
Print Assumptions layout_tick_source_matches.
Goal True. idtac "END layout_tick_source_matches". exact I. Qed.

Check layout_physical_step.
Goal True. idtac "BEGIN layout_physical_step". exact I. Qed.
Print Assumptions layout_physical_step.
Goal True. idtac "END layout_physical_step". exact I. Qed.

Check folded_run_from_source.
Goal True. idtac "BEGIN folded_run_from_source". exact I. Qed.
Print Assumptions folded_run_from_source.
Goal True. idtac "END folded_run_from_source". exact I. Qed.

Check source_run_from_folded.
Goal True. idtac "BEGIN source_run_from_folded". exact I. Qed.
Print Assumptions source_run_from_folded.
Goal True. idtac "END source_run_from_folded". exact I. Qed.

Check booted_fold_halts_iff_source.
Goal True. idtac "BEGIN booted_fold_halts_iff_source". exact I. Qed.
Print Assumptions booted_fold_halts_iff_source.
Goal True. idtac "END booted_fold_halts_iff_source". exact I. Qed.

Check isolated_fixed_trigger_halts_iff.
Goal True. idtac "BEGIN isolated_fixed_trigger_halts_iff". exact I. Qed.
Print Assumptions isolated_fixed_trigger_halts_iff.
Goal True. idtac "END isolated_fixed_trigger_halts_iff". exact I. Qed.

Check isolated_fixed_trigger_releases_iff_halts.
Goal True. idtac "BEGIN isolated_fixed_trigger_releases_iff_halts". exact I. Qed.
Print Assumptions isolated_fixed_trigger_releases_iff_halts.
Goal True. idtac "END isolated_fixed_trigger_releases_iff_halts". exact I. Qed.

Check window_data_lookup.
Goal True. idtac "BEGIN window_data_lookup". exact I. Qed.
Print Assumptions window_data_lookup.
Goal True. idtac "END window_data_lookup". exact I. Qed.

Check window_exact_step.
Goal True. idtac "BEGIN window_exact_step". exact I. Qed.
Print Assumptions window_exact_step.
Goal True. idtac "END window_exact_step". exact I. Qed.

Check window_run_preserves_exact_output.
Goal True. idtac "BEGIN window_run_preserves_exact_output". exact I. Qed.
Print Assumptions window_run_preserves_exact_output.
Goal True. idtac "END window_run_preserves_exact_output". exact I. Qed.

Check window_run_reflects_exact_output.
Goal True. idtac "BEGIN window_run_reflects_exact_output". exact I. Qed.
Print Assumptions window_run_reflects_exact_output.
Goal True. idtac "END window_run_reflects_exact_output". exact I. Qed.

Check window_result_is_exact_tape.
Goal True. idtac "BEGIN window_result_is_exact_tape". exact I. Qed.
Print Assumptions window_result_is_exact_tape.
Goal True. idtac "END window_result_is_exact_tape". exact I. Qed.

Check window_strict_result_unchanged.
Goal True. idtac "BEGIN window_strict_result_unchanged". exact I. Qed.
Print Assumptions window_strict_result_unchanged.
Goal True. idtac "END window_strict_result_unchanged". exact I. Qed.

Check window_exact_observation_iff.
Goal True. idtac "BEGIN window_exact_observation_iff". exact I. Qed.
Print Assumptions window_exact_observation_iff.
Goal True. idtac "END window_exact_observation_iff". exact I. Qed.

Check witness_entry_installs_exact_image.
Goal True. idtac "BEGIN witness_entry_installs_exact_image". exact I. Qed.
Print Assumptions witness_entry_installs_exact_image.
Goal True. idtac "END witness_entry_installs_exact_image". exact I. Qed.

Check entered_window_executes_target_exactly.
Goal True. idtac "BEGIN entered_window_executes_target_exactly". exact I. Qed.
Print Assumptions entered_window_executes_target_exactly.
Goal True. idtac "END entered_window_executes_target_exactly". exact I. Qed.

Check bridge_executes_without_touching_tape.
Goal True. idtac "BEGIN bridge_executes_without_touching_tape". exact I. Qed.
Print Assumptions bridge_executes_without_touching_tape.
Goal True. idtac "END bridge_executes_without_touching_tape". exact I. Qed.

Check guarded_wait_reaches_exact_target.
Goal True. idtac "BEGIN guarded_wait_reaches_exact_target". exact I. Qed.
Print Assumptions guarded_wait_reaches_exact_target.
Goal True. idtac "END guarded_wait_reaches_exact_target". exact I. Qed.

Check guarded_wait_cannot_halt_before_trigger.
Goal True. idtac "BEGIN guarded_wait_cannot_halt_before_trigger". exact I. Qed.
Print Assumptions guarded_wait_cannot_halt_before_trigger.
Goal True. idtac "END guarded_wait_cannot_halt_before_trigger". exact I. Qed.

Check guarded_wait_exact_internal_result.
Goal True. idtac "BEGIN guarded_wait_exact_internal_result". exact I. Qed.
Print Assumptions guarded_wait_exact_internal_result.
Goal True. idtac "END guarded_wait_exact_internal_result". exact I. Qed.

Check publish_places_exact_strict_prefix.
Goal True. idtac "BEGIN publish_places_exact_strict_prefix". exact I. Qed.
Print Assumptions publish_places_exact_strict_prefix.
Goal True. idtac "END publish_places_exact_strict_prefix". exact I. Qed.

Check strict_decode_clamp.
Goal True. idtac "BEGIN strict_decode_clamp". exact I. Qed.
Print Assumptions strict_decode_clamp.
Goal True. idtac "END strict_decode_clamp". exact I. Qed.

Check published_tape_strict_observation.
Goal True. idtac "BEGIN published_tape_strict_observation". exact I. Qed.
Print Assumptions published_tape_strict_observation.
Goal True. idtac "END published_tape_strict_observation". exact I. Qed.

Check envelope_prepares_at_physical_edges.
Goal True. idtac "BEGIN envelope_prepares_at_physical_edges". exact I. Qed.
Print Assumptions envelope_prepares_at_physical_edges.
Goal True. idtac "END envelope_prepares_at_physical_edges". exact I. Qed.

Check envelope_ready_exact_terminal.
Goal True. idtac "BEGIN envelope_ready_exact_terminal". exact I. Qed.
Print Assumptions envelope_ready_exact_terminal.
Goal True. idtac "END envelope_ready_exact_terminal". exact I. Qed.

Check public_wait_publishes_raw.
Goal True. idtac "BEGIN public_wait_publishes_raw". exact I. Qed.
Print Assumptions public_wait_publishes_raw.
Goal True. idtac "END public_wait_publishes_raw". exact I. Qed.

Check public_wait_strict_gate.
Goal True. idtac "BEGIN public_wait_strict_gate". exact I. Qed.
Print Assumptions public_wait_strict_gate.
Goal True. idtac "END public_wait_strict_gate". exact I. Qed.

Check native_strict_binary_rice.
Goal True. idtac "BEGIN native_strict_binary_rice". exact I. Qed.
Print Assumptions native_strict_binary_rice.
Goal True. idtac "END native_strict_binary_rice". exact I. Qed.

Check literal_prefix_enters_exactly.
Goal True. idtac "BEGIN literal_prefix_enters_exactly". exact I. Qed.
Print Assumptions literal_prefix_enters_exactly.
Goal True. idtac "END literal_prefix_enters_exactly". exact I. Qed.

Check literal_prefix_preserves_output.
Goal True. idtac "BEGIN literal_prefix_preserves_output". exact I. Qed.
Print Assumptions literal_prefix_preserves_output.
Goal True. idtac "END literal_prefix_preserves_output". exact I. Qed.

Check native_row_emits_standard_fields.
Goal True. idtac "BEGIN native_row_emits_standard_fields". exact I. Qed.
Print Assumptions native_row_emits_standard_fields.
Goal True. idtac "END native_row_emits_standard_fields". exact I. Qed.

Check row_stream_emits_all.
Goal True. idtac "BEGIN row_stream_emits_all". exact I. Qed.
Print Assumptions row_stream_emits_all.
Goal True. idtac "END row_stream_emits_all". exact I. Qed.

Check native_row_stream_at_public_entry.
Goal True. idtac "BEGIN native_row_stream_at_public_entry". exact I. Qed.
Print Assumptions native_row_stream_at_public_entry.
Goal True. idtac "END native_row_stream_at_public_entry". exact I. Qed.

Check native_row_stream_exit_has_no_rule.
Goal True. idtac "BEGIN native_row_stream_exit_has_no_rule". exact I. Qed.
Print Assumptions native_row_stream_exit_has_no_rule.
Goal True. idtac "END native_row_stream_exit_has_no_rule". exact I. Qed.

Check literal_specializer_standard_code.
Goal True. idtac "BEGIN literal_specializer_standard_code". exact I. Qed.
Print Assumptions literal_specializer_standard_code.
Goal True. idtac "END literal_specializer_standard_code". exact I. Qed.

Check native_length_appends_outer_header.
Goal True. idtac "BEGIN native_length_appends_outer_header". exact I. Qed.
Print Assumptions native_length_appends_outer_header.
Goal True. idtac "END native_length_appends_outer_header". exact I. Qed.

Check code_suffix_appends.
Goal True. idtac "BEGIN code_suffix_appends". exact I. Qed.
Print Assumptions code_suffix_appends.
Goal True. idtac "END code_suffix_appends". exact I. Qed.

Check stage_link_executes_both.
Goal True. idtac "BEGIN stage_link_executes_both". exact I. Qed.
Print Assumptions stage_link_executes_both.
Goal True. idtac "END stage_link_executes_both". exact I. Qed.

Check code_finish_publishes.
Goal True. idtac "BEGIN code_finish_publishes". exact I. Qed.
Print Assumptions code_finish_publishes.
Goal True. idtac "END code_finish_publishes". exact I. Qed.

Check native_assembler_from_prepared_bank.
Goal True. idtac "BEGIN native_assembler_from_prepared_bank". exact I. Qed.
Print Assumptions native_assembler_from_prepared_bank.
Goal True. idtac "END native_assembler_from_prepared_bank". exact I. Qed.

Check native_code_loop_publishes.
Goal True. idtac "BEGIN native_code_loop_publishes". exact I. Qed.
Print Assumptions native_code_loop_publishes.
Goal True. idtac "END native_code_loop_publishes". exact I. Qed.

Check recycle_tally_ready.
Goal True. idtac "BEGIN recycle_tally_ready". exact I. Qed.
Print Assumptions recycle_tally_ready.
Goal True. idtac "END recycle_tally_ready". exact I. Qed.

Check native_counted_passes_publish_code.
Goal True. idtac "BEGIN native_counted_passes_publish_code". exact I. Qed.
Print Assumptions native_counted_passes_publish_code.
Goal True. idtac "END native_counted_passes_publish_code". exact I. Qed.

Check count_word_preserves_and_counts.
Goal True. idtac "BEGIN count_word_preserves_and_counts". exact I. Qed.
Print Assumptions count_word_preserves_and_counts.
Goal True. idtac "END count_word_preserves_and_counts". exact I. Qed.

Check native_binary_specializer_publishes.
Goal True. idtac "BEGIN native_binary_specializer_publishes". exact I. Qed.
Print Assumptions native_binary_specializer_publishes.
Goal True. idtac "END native_binary_specializer_publishes". exact I. Qed.

Check native_binary_specializer_standard_parse.
Goal True. idtac "BEGIN native_binary_specializer_standard_parse". exact I. Qed.
Print Assumptions native_binary_specializer_standard_parse.
Goal True. idtac "END native_binary_specializer_standard_parse". exact I. Qed.

Check native_binary_specializer_cursor.
Goal True. idtac "BEGIN native_binary_specializer_cursor". exact I. Qed.
Print Assumptions native_binary_specializer_cursor.
Goal True. idtac "END native_binary_specializer_cursor". exact I. Qed.

Check sealed_loader_installs_exact_input.
Goal True. idtac "BEGIN sealed_loader_installs_exact_input". exact I. Qed.
Print Assumptions sealed_loader_installs_exact_input.
Goal True. idtac "END sealed_loader_installs_exact_input". exact I. Qed.

Check specialization_runner_enters_exact_decider.
Goal True. idtac "BEGIN specialization_runner_enters_exact_decider". exact I. Qed.
Print Assumptions specialization_runner_enters_exact_decider.
Goal True. idtac "END specialization_runner_enters_exact_decider". exact I. Qed.

Check specialization_runner_exact_execution.
Goal True. idtac "BEGIN specialization_runner_exact_execution". exact I. Qed.
Print Assumptions specialization_runner_exact_execution.
Goal True. idtac "END specialization_runner_exact_execution". exact I. Qed.

Check specialization_runner_exact_terminal_state.
Goal True. idtac "BEGIN specialization_runner_exact_terminal_state". exact I. Qed.
Print Assumptions specialization_runner_exact_terminal_state.
Goal True. idtac "END specialization_runner_exact_terminal_state". exact I. Qed.

Check specialization_preserves_graph_decidability.
Goal True. idtac "BEGIN specialization_preserves_graph_decidability". exact I. Qed.
Print Assumptions specialization_preserves_graph_decidability.
Goal True. idtac "END specialization_preserves_graph_decidability". exact I. Qed.

Check runtime_loader_prepares_cursor.
Goal True. idtac "BEGIN runtime_loader_prepares_cursor". exact I. Qed.
Print Assumptions runtime_loader_prepares_cursor.
Goal True. idtac "END runtime_loader_prepares_cursor". exact I. Qed.

Check runtime_trigger_loads_exact_layout.
Goal True. idtac "BEGIN runtime_trigger_loads_exact_layout". exact I. Qed.
Print Assumptions runtime_trigger_loads_exact_layout.
Goal True. idtac "END runtime_trigger_loads_exact_layout". exact I. Qed.

Check runtime_isolated_releases_exact_suffix.
Goal True. idtac "BEGIN runtime_isolated_releases_exact_suffix". exact I. Qed.
Print Assumptions runtime_isolated_releases_exact_suffix.
Goal True. idtac "END runtime_isolated_releases_exact_suffix". exact I. Qed.

Check runtime_isolated_halts_iff_source.
Goal True. idtac "BEGIN runtime_isolated_halts_iff_source". exact I. Qed.
Print Assumptions runtime_isolated_halts_iff_source.
Goal True. idtac "END runtime_isolated_halts_iff_source". exact I. Qed.

Check runtime_wait_exact_internal_result.
Goal True. idtac "BEGIN runtime_wait_exact_internal_result". exact I. Qed.
Print Assumptions runtime_wait_exact_internal_result.
Goal True. idtac "END runtime_wait_exact_internal_result". exact I. Qed.

Check runtime_public_interpreter_wait_exact.
Goal True. idtac "BEGIN runtime_public_interpreter_wait_exact". exact I. Qed.
Print Assumptions runtime_public_interpreter_wait_exact.
Goal True. idtac "END runtime_public_interpreter_wait_exact". exact I. Qed.

Check literal_specialized_runtime_public_wait_exact.
Goal True. idtac "BEGIN literal_specialized_runtime_public_wait_exact". exact I. Qed.
Print Assumptions literal_specialized_runtime_public_wait_exact.
Goal True. idtac "END literal_specialized_runtime_public_wait_exact". exact I. Qed.

Check runtime_envelope_installs_exact_word.
Goal True. idtac "BEGIN runtime_envelope_installs_exact_word". exact I. Qed.
Print Assumptions runtime_envelope_installs_exact_word.
Goal True. idtac "END runtime_envelope_installs_exact_word". exact I. Qed.

Check runtime_envelope_preserves_terminal.
Goal True. idtac "BEGIN runtime_envelope_preserves_terminal". exact I. Qed.
Print Assumptions runtime_envelope_preserves_terminal.
Goal True. idtac "END runtime_envelope_preserves_terminal". exact I. Qed.

Check runtime_envelope_reflects_terminal.
Goal True. idtac "BEGIN runtime_envelope_reflects_terminal". exact I. Qed.
Print Assumptions runtime_envelope_reflects_terminal.
Goal True. idtac "END runtime_envelope_reflects_terminal". exact I. Qed.

Check public_runtime_wait_publishes_raw.
Goal True. idtac "BEGIN public_runtime_wait_publishes_raw". exact I. Qed.
Print Assumptions public_runtime_wait_publishes_raw.
Goal True. idtac "END public_runtime_wait_publishes_raw". exact I. Qed.

Check public_runtime_wait_strict_gate.
Goal True. idtac "BEGIN public_runtime_wait_strict_gate". exact I. Qed.
Print Assumptions public_runtime_wait_strict_gate.
Goal True. idtac "END public_runtime_wait_strict_gate". exact I. Qed.

Check specialized_runtime_query_gate_strict.
Goal True. idtac "BEGIN specialized_runtime_query_gate_strict". exact I. Qed.
Print Assumptions specialized_runtime_query_gate_strict.
Goal True. idtac "END specialized_runtime_query_gate_strict". exact I. Qed.

Check native_runtime_rice_transfers_decider.
Goal True. idtac "BEGIN native_runtime_rice_transfers_decider". exact I. Qed.
Print Assumptions native_runtime_rice_transfers_decider.
Goal True. idtac "END native_runtime_rice_transfers_decider". exact I. Qed.

Check graph_decider_closed_under_complement.
Goal True. idtac "BEGIN graph_decider_closed_under_complement". exact I. Qed.
Print Assumptions graph_decider_closed_under_complement.
Goal True. idtac "END graph_decider_closed_under_complement". exact I. Qed.

Check native_runtime_rice_transfers_nontrivial_decider.
Goal True. idtac "BEGIN native_runtime_rice_transfers_nontrivial_decider". exact I. Qed.
Print Assumptions native_runtime_rice_transfers_nontrivial_decider.
Goal True. idtac "END native_runtime_rice_transfers_nontrivial_decider". exact I. Qed.

Check native_self_frame_pass.
Goal True. idtac "BEGIN native_self_frame_pass". exact I. Qed.
Print Assumptions native_self_frame_pass.
Goal True. idtac "END native_self_frame_pass". exact I. Qed.

Check self_round_exact.
Goal True. idtac "BEGIN self_round_exact". exact I. Qed.
Print Assumptions self_round_exact.
Goal True. idtac "END self_round_exact". exact I. Qed.

Check self_query_encoder_cursor.
Goal True. idtac "BEGIN self_query_encoder_cursor". exact I. Qed.
Print Assumptions self_query_encoder_cursor.
Goal True. idtac "END self_query_encoder_cursor". exact I. Qed.

Check self_query_word_matches_standard_query.
Goal True. idtac "BEGIN self_query_word_matches_standard_query". exact I. Qed.
Print Assumptions self_query_word_matches_standard_query.
Goal True. idtac "END self_query_word_matches_standard_query". exact I. Qed.

Check self_query_enters_exact_standard_decider.
Goal True. idtac "BEGIN self_query_enters_exact_standard_decider". exact I. Qed.
Print Assumptions self_query_enters_exact_standard_decider.
Goal True. idtac "END self_query_enters_exact_standard_decider". exact I. Qed.

Check standard_query_decider_would_decide_self_halting.
Goal True. idtac "BEGIN standard_query_decider_would_decide_self_halting". exact I. Qed.
Print Assumptions standard_query_decider_would_decide_self_halting.
Goal True. idtac "END standard_query_decider_would_decide_self_halting". exact I. Qed.

Check standard_trigger_query_native_halting_undecidable.
Goal True. idtac "BEGIN standard_trigger_query_native_halting_undecidable". exact I. Qed.
Print Assumptions standard_trigger_query_native_halting_undecidable.
Goal True. idtac "END standard_trigger_query_native_halting_undecidable". exact I. Qed.

Check strict_framed_native_graph_rice.
Goal True. idtac "BEGIN strict_framed_native_graph_rice". exact I. Qed.
Print Assumptions strict_framed_native_graph_rice.
Goal True. idtac "END strict_framed_native_graph_rice". exact I. Qed.

Check simulation_matches_execution.
Goal True. idtac "BEGIN simulation_matches_execution". exact I. Qed.
Print Assumptions simulation_matches_execution.
Goal True. idtac "END simulation_matches_execution". exact I. Qed.

Check simulation_preserves_finite_prefix.
Goal True. idtac "BEGIN simulation_preserves_finite_prefix". exact I. Qed.
Print Assumptions simulation_preserves_finite_prefix.
Goal True. idtac "END simulation_preserves_finite_prefix". exact I. Qed.

Check simulation_preserves_completed_behavior.
Goal True. idtac "BEGIN simulation_preserves_completed_behavior". exact I. Qed.
Print Assumptions simulation_preserves_completed_behavior.
Goal True. idtac "END simulation_preserves_completed_behavior". exact I. Qed.

Check simulation_preserves_infinite_execution.
Goal True. idtac "BEGIN simulation_preserves_infinite_execution". exact I. Qed.
Print Assumptions simulation_preserves_infinite_execution.
Goal True. idtac "END simulation_preserves_infinite_execution". exact I. Qed.

Check bisimulation_observation_agreement.
Goal True. idtac "BEGIN bisimulation_observation_agreement". exact I. Qed.
Print Assumptions bisimulation_observation_agreement.
Goal True. idtac "END bisimulation_observation_agreement". exact I. Qed.

Check simulation_preserves_divergence_after.
Goal True. idtac "BEGIN simulation_preserves_divergence_after". exact I. Qed.
Print Assumptions simulation_preserves_divergence_after.
Goal True. idtac "END simulation_preserves_divergence_after". exact I. Qed.

Check simulation_preserves_observation_stream.
Goal True. idtac "BEGIN simulation_preserves_observation_stream". exact I. Qed.
Print Assumptions simulation_preserves_observation_stream.
Goal True. idtac "END simulation_preserves_observation_stream". exact I. Qed.

Check simulation_yields_behavior_inclusion.
Goal True. idtac "BEGIN simulation_yields_behavior_inclusion". exact I. Qed.
Print Assumptions simulation_yields_behavior_inclusion.
Goal True. idtac "END simulation_yields_behavior_inclusion". exact I. Qed.

Check behavior_inclusion_composes.
Goal True. idtac "BEGIN behavior_inclusion_composes". exact I. Qed.
Print Assumptions behavior_inclusion_composes.
Goal True. idtac "END behavior_inclusion_composes". exact I. Qed.

Check simulation_preserves_silent_divergence.
Goal True. idtac "BEGIN simulation_preserves_silent_divergence". exact I. Qed.
Print Assumptions simulation_preserves_silent_divergence.
Goal True. idtac "END simulation_preserves_silent_divergence". exact I. Qed.

Check erased_boot_keeps_checked_behaviors.
Goal True. idtac "BEGIN erased_boot_keeps_checked_behaviors". exact I. Qed.
Print Assumptions erased_boot_keeps_checked_behaviors.
Goal True. idtac "END erased_boot_keeps_checked_behaviors". exact I. Qed.

Check erased_boot_preserves_tick_then_result.
Goal True. idtac "BEGIN erased_boot_preserves_tick_then_result". exact I. Qed.
Print Assumptions erased_boot_preserves_tick_then_result.
Goal True. idtac "END erased_boot_preserves_tick_then_result". exact I. Qed.

Check zero_matches_alone_allow_a_false_refinement.
Goal True. idtac "BEGIN zero_matches_alone_allow_a_false_refinement". exact I. Qed.
Print Assumptions zero_matches_alone_allow_a_false_refinement.
Goal True. idtac "END zero_matches_alone_allow_a_false_refinement". exact I. Qed.

Check no_ranked_certificate_for_loop_into_dead_machine.
Goal True. idtac "BEGIN no_ranked_certificate_for_loop_into_dead_machine". exact I. Qed.
Print Assumptions no_ranked_certificate_for_loop_into_dead_machine.
Goal True. idtac "END no_ranked_certificate_for_loop_into_dead_machine". exact I. Qed.
