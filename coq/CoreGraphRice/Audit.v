(* 逻辑公理审计与关键定理签名。编译本文件会打印依赖。 *)
From CoreGraphRice Require Import Base RiceExternal SBTMExternal FiniteAlphabet TM SBTMToTM SBTMToTMSim SBTMOutput TMToSBTM UniversalSBTM UniversalUndecidable TMCode UTMEncoding Graph GraphFacts GraphRewrite
                                        ProgramEncoding Encoding Simulation PathValidity GraphStepPreservation PathCounterexample
                                        GraphCompleteness OutputLength UniversalInterpreter UniversalInterpreterReader UniversalInterpreterPair UniversalInterpreterCounter UniversalInterpreterLoop UniversalInterpreterCycle UniversalInterpreterMover UniversalInterpreterSegment UniversalInterpreterRound GraphRice GraphTMCompile GraphHaltingSynthetic
                                        TuringEquivalence Diverge GraphHalting UniversalProgram EncodedOutput BinaryUniversal BinaryCompiler HaltTMToH10C UniversalRA TMToExternal TMToBinary TMToSBTMBinary SBTMToBSMOutput BSMToMMOutput MMToMMAOutput MMAToLLOutput KrivineMMAExact LToUTMOutput CPSDecode RegsDecode TapeDecode UTMTapeDecode TMToBinaryDecode MMADecode ChainToUTM TMToUTMDecode GraphProgramOfTMOutput UniversalGraphProgramOutput UniversalPrefix UniversalPrefixComplete UniversalPrefixUMT UTMInputShape UniversalPrefixOutput UniversalPrefixTerm UTMDecode GraphToH10C
                                        CoreHDFGRefinement TMDecider.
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
