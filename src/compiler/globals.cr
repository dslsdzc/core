// === globals.cr ===
// ALL arrays are dynamic byte buffers (grow as needed, no MAX_* limits).

// String table (dynamic byte buffer containing `string` pointers)
// The interned string table. One element per interned string, so the element
// index is the string id: no byte-offset arithmetic, no capacity to keep in step.
g_strs : [string], mut = []
g_str_count : int, mut

// String interning hash table: maps a hash to a g_strs index (-1 = empty slot).
// Open addressing with linear probing.
g_str_hash : string, mut
g_str_hash_cap : int, mut

// Dynamic byte buffers (all arrays, no MAX_* limits)
g_funcs : string, mut
g_func_count : int, mut
g_func_cap : int, mut
// Link name per function. Source name stays in FuncInfo for lookup/export;
// this name is what IR_CALL and the .ccr function table carry. It differs from
// the source name only when two libraries declare the same function/method name.
g_func_link : string, mut
g_structs : string, mut
g_struct_count : int, mut
g_struct_cap : int, mut
g_enums : string, mut
g_enum_count : int, mut
g_enum_cap : int, mut
g_syms : string, mut
g_sym_count : int, mut
g_sym_cap : int, mut
g_types : string, mut
g_type_count : int, mut
g_type_cap : int, mut
// Function/graph signature side table. Function types are represented as
// TYP_NAMED rows with a canonical name; this table maps the row back to its
// parameter/return types. Record = {ti, ret_ti, param_count, params...}.
// It is checker-only: graph composition never becomes a runtime value.
G_FN_SIG_REC : int = 35
G_FN_SIG_MAX_PARAMS : int = 32
g_fn_sig_ti : string, mut
g_fn_sig_count : int, mut
g_fn_sig_hash : string, mut
g_fn_sig_next : string, mut
g_fn_sig_hash_cap : int, mut
g_fn_sig_indexed : int, mut
g_fn_sig_cap : int, mut
// Hidden graph functions (lambdas/compositions) get unique names.
g_fn_graph_seq : int, mut
// Active lambda body inference: capture of an outer local/parameter is rejected.
g_lambda_capture_active : int, mut
g_lambda_param_names : string, mut
g_lambda_param_count : int, mut
g_lambda_param_cap : int, mut
// Type row layout: 24 bytes per row, {kind, data, extra} as three i64 values.
// alloc_type, grow_types, and TYPE-segment serialization all use these constants.
ESZ_TYPE_ROW : int = 24
OFF_TR_KIND : int = 0
OFF_TR_DATA : int = 8
OFF_TR_EXTRA : int = 16

// TYPE segment buffer. Construction lives in ccr_types.cr, which is corec-only
// because it uses the type bridge. ccr_io.cr, which corearch also links, only
// copies and parses the segment. The buffer includes the row_count field, so the
// segment size equals the buffer length.
// These globals must stay in this file because it is first in both concatenated
// builds. Moving them to a corec-only file would leave ccr_io references undefined
// in corearch.
g_ccr_type_seg : string, mut
g_ccr_type_seg_len : int, mut
// IFACE segment buffer. Construction lives in ccr_types.cr; ccr_io.cr only copies
// and parses it. The buffer includes native_count, so the segment size equals the
// buffer length.
g_ccr_iface_seg : string, mut
g_ccr_iface_seg_len : int, mut
// NOD semantic type-id side buffer (v10 NOD `type_id`). Filling happens in
// ccr_types.cr:ccr_nod_type_populate during the save path; the wire writes the
// 40B NOD record with `type_id` at +24 and `flags` at +28.
// Value semantics: >= 0 is a TYPE row (face 0 = the row's item is reversible);
// -1 means no type row. `g_ccr_nod_flags` is the companion semantic-flags word
// (CCR_NOD_FLAG_*): dynamic bounds/spawn markers and the runtime-pointer-bound
// marker. It never carries a width, byte extent, stride, or alignment.
// This file is first in both builds, so these globals must stay here.
g_ccr_nod_type : string, mut
g_ccr_nod_type_count : int, mut
g_ccr_nod_flags : string, mut
g_ccr_nod_flags_count : int, mut
// Semantic v10 CASE model. Rows are 24B records with the same field layout as
// the wire (value, kind, str index, target, flags), but `target` is the IR body
// *label number* rather than a NOD id. ir_gen fills this model; ccr_lower is
// the only step that turns it into g_ccr_case (the wire table), and the CIR
// cache persists this model rather than the derived wire. This file is first in
// both builds, so these globals must stay here.
g_lat_case : string, mut
g_lat_case_count : int, mut
// Capacity of g_lat_case in 24B rows. Compiler-private and never serialized.
g_lat_case_cap : int, mut
// In-memory CASE table for v10 segment tag 9. Rows are 24B records with the
// layout named by CCR_CASE_* (value, kind, str index, target NOD, flags).
// This is a derived buffer: ccr_lower builds it from g_lat_case, and ccr_io /
// interp read it as wire. The empty program keeps count zero and the wire
// writes a bare 4B zero count. The loader rebuilds the same rows from disk.
// This file is first in both builds, so it must stay here.
g_ccr_case : string, mut
g_ccr_case_count : int, mut
// Capacity of g_ccr_case in 24B rows. ccr_lower appends rows while deriving the
// wire; the capacity is compiler-private and never serialized.
g_ccr_case_cap : int, mut
// Set by ir_gen when the current function lowered a match to IR_MATCH. The
// .cir snapshot carries the semantic CASE range, so this is a diagnostic flag,
// not a cache-save gate.
g_cir_has_match : int, mut
g_ast : string, mut
g_ast_count : int, mut
g_ast_cap : int, mut
g_tokens : string, mut
g_token_count : int, mut
g_tok_cap : int, mut
g_block_stmts : string, mut
g_block_stmt_count : int, mut
g_block_stmt_cap : int, mut
g_ir_vars : string, mut
g_ir_var_count : int, mut
g_ir_var_cap : int, mut
g_ir_instrs : string, mut
g_ir_instr_count : int, mut
g_ir_instr_cap : int, mut
g_ir_locals : string, mut
g_ir_local_count : int, mut
g_ir_local_cap : int, mut
g_ir_globals : string, mut
g_ir_global_count : int, mut
g_ir_global_cap : int, mut
// Owner library per IR global slot (parallel to g_ir_globals, not serialized).
g_ir_global_lib : string, mut
g_ir_str_consts : string, mut
g_ir_str_const_count : int, mut
g_ir_str_const_cap : int, mut

// Intern journal for the cache generation window.
// The string table grows during IR generation, but a cache hit skips generation, so
// absolute intern ids in a snapshot can be interpreted with the wrong numbers.
// The journal records the contents of each new string during the window, and the
// loader replays them in order before restoring any id. Record order is insertion
// order because dyn_arr.cr has a single insertion path through str_intern.
g_cir_rec_on      : int, mut   // 1 = 正在记录（仅 corec 的缓存生成窗口内打开）
g_cir_rec_ids     : string, mut // 本窗口新 intern 的 id 序列（8B/条；落盘时解析为内容）
g_cir_rec_count   : int, mut
g_cir_rec_cap     : int, mut
g_cir_rec_base    : int, mut   // g_str_count at window start; stored as the baseline witness
g_cir_skip_journal : int, mut  // 隐藏 debug（仅调试判断用）：1 = 装载期跳过重放（突变自证）

// Optional runtime representation.
// Some(1) and None use IR_MAKE_ENUM objects ([tag][payload...]), while a bare value
// in a T? slot stays bare. The same T? value can therefore have two representations.
// Each optional slot gets a representation bit, stored as an ordinary int IR
// variable: 0 = bare, 1 = boxed. Write points set it (a constant when statically
// known, otherwise copied from the source slot), and unpack points dispatch on it
// (Some/None arms of match, and ?). This is pure IR: no new opcode and no ABI
// change, so the ELF backend and interpreter share the behavior.
// g_ir_var_rep maps an IR var to its representation variable, or -1 when absent.
// Slots without a representation bit use the existing boxed assumption.
g_ir_var_rep : string, mut
g_ir_var_rep_cap : int, mut
// g_ir_var_decl_ti maps an IR var to its declared type index, or -1 when there is
// no annotation or the type is unknown. It is used when boxing writes to optional
// aggregate slots: an array or slice element type is reliable only from the
// declaration, because literal inference degrades optional elements to an object
// placeholder. This is process-local state; non-optional programs never read it.
g_ir_var_decl_ti : string, mut
g_ir_var_decl_cap : int, mut
// Names whose address is taken: the name indexes of ident operands of
// EXPR_UNARY + UOP_REF, collected by a pre-scan. Matching is by name index, so the
// same name elsewhere is also marked. This is conservative: extra marking only adds
// boxing and cannot lose correctness.
g_addr_taken_names : string, mut
g_addr_taken_cap : int, mut
g_addr_taken_count : int, mut
// Struct field side tables. Field slots moved out of the fixed struct record; the
// record's OFF_SI_FIELD_BASE slot is the starting row here. Record size and offsets
// are unchanged. Three flat tables are indexed by global field row, with high-water
// mark g_si_f_used. This is process-local state; the .ccr on-disk layout is
// unchanged because fields were already variable-length.
g_si_f_names : string, mut
g_si_f_types : string, mut
g_si_f_nodes : string, mut
g_si_f_pub : string, mut
// Per-field witness mark. A generic-parameter field that is never read or
// written has size zero and is omitted from construction. The mark is derived
// after type checking; it is process-local and not serialized.
g_si_f_witness : string, mut
g_si_f_used : int, mut
g_si_f_cap : int, mut
// Per-struct declared layout alignment (`layout(packed, align(n))`). 0 means the
// default packed layout. Process-local, like the other declaration tables.
g_si_layout_align : string, mut
// Per-AST-node inferred type row. Only expression nodes whose type must survive
// into IR generation are written (struct literals, array literals, tuples).
g_ast_ti : string, mut
// Inferred type-variable solver. Each omitted generic struct field gets a
// fresh TYP_GENERIC_PARAM row; the apply-data slot it occupies is registered
// here so a later binding updates every alias of the same value.
g_solve_rows : string, mut
g_solve_slots : string, mut
g_solve_used : string, mut
g_solve_lines : string, mut
g_solve_cols : string, mut
g_solve_count : int, mut
g_solve_cap : int, mut
g_solve_seq : int, mut
// Method-body constraints: `self.field = value` recorded while checking the
// template. At a call site they bind the receiver's solver slots.
g_rel_fi : string, mut
g_rel_struct : string, mut
g_rel_field : string, mut
g_rel_val : string, mut
g_rel_count : int, mut
g_rel_cap : int, mut
// Receiver type row for a method-call AST node. ir_gen passes it to
// monomorphization so the instance's `self` parameter is the concrete apply.
g_call_recv : string, mut
g_call_recv_cap : int, mut
// Enum variant side tables, the same shape as struct fields. The OFF_EI_VARIANTS
// slot now holds variant_base. Three tables describe variants (name, payload base,
// payload count) and two describe payloads (raw code, type node).
g_ei_v_names : string, mut
g_ei_v_tbase : string, mut
g_ei_v_tcount : string, mut
g_ei_vt_types : string, mut
g_ei_vt_nodes : string, mut
g_ei_v_used : int, mut
g_ei_vt_used : int, mut
g_ei_v_cap : int, mut
g_ei_vt_cap : int, mut
// Match coverage bitmap with no fixed limit. The old single-int bitmap overflowed at
// 63 variants. Bits are addressed by variant index. g_cov_len is the current used
// length. mc_begin saves the length and mc_end clears and restores it, so nested
// matches are safe.
g_source_name : string, mut
g_cur_lib : int, mut
g_cov_bits : string, mut
g_cov_cap : int, mut
g_cov_len : int, mut
g_cov_base : int, mut
// g_optrep_on is 1 when this compilation unit uses optional representations. The
// AST pre-scan sets it for EXPR_OPTIONAL, Some, or None. When off, no hidden globals
// are registered and no representation instructions are emitted, so non-optional
// programs produce identical output.
g_optrep_on : int, mut
// g_dump_params_on enables the hidden --dump-params channel. When set, the
// parameter prologue prints one line per parameter:
//   PARAM <function> p<i> <name> slot=<type code> decl=<node type_val>
// The flag is rc-neutral and leaves output unchanged. It only reads irv_type and
// ast_type_val and uses the existing istr_get for the function name.
g_dump_params_on : int, mut
// g_optrep_ret_cell is the return-representation channel (an IR global var, or -1
// when unregistered). Return points write it and call points read it. The read
// immediately follows IR_CALL, so a nested call cannot overwrite it; the write
// happens after the value is evaluated.
g_optrep_ret_cell : int, mut
g_m2_on : int, mut
g_m2_err_flag : int, mut
g_m2_err_value : int, mut
g_m2_suppress : int, mut
g_m2_in_main : int, mut
g_m2_err_names : string, mut
g_m2_handled : string, mut
g_m2_call_edges : string, mut
g_m2_call_edge_count : int, mut
g_m2_errsum_on : int, mut
g_m2_err_count : int, mut
g_m2_handled_count : int, mut
g_m2_scratch : string, mut
g_m2_scratch_count : int, mut
g_m2_visited : string, mut
g_closure_caps : string, mut
g_closure_cap_count : int, mut
g_closure_sigs : string, mut
g_closure_sig_count : int, mut
g_capture_record : int, mut
g_lambda_cap_names : string, mut
g_lambda_cap_tis : string, mut
g_lambda_cap_muts : string, mut
g_lambda_cap_count : int, mut
g_lambda_cap_alloc : int, mut
g_lambda_outer_sym_count : int, mut
g_closure_caps_alloc : int, mut
g_closure_sigs_alloc : int, mut
g_fn_cell_names : string, mut
g_fn_cell_vars : string, mut
g_fn_cell_count : int, mut
g_fn_cell_alloc : int, mut
g_fnuse_names : string, mut
g_fnuse_flags : string, mut
g_fnuse_count : int, mut
g_fnval_cand_names : string, mut
g_fnval_cand_targets : string, mut
g_fnval_cand_count : int, mut
g_fnuse_alloc : int, mut
g_fnval_cand_alloc : int, mut
// Closure environment materialization decisions (semantic layer only; no ABI
// change). One record per lambda creation site, in creation order:
//   fi: hidden function, bound: receiving local name (-1 unknown),
//   decision: 0 eliminated / 1 local / 2 long.
g_closure_mat_fi : string, mut
g_closure_mat_bound : string, mut
g_closure_mat_decision : string, mut
g_closure_mat_count : int, mut
g_closure_mat_cap : int, mut
// g_optrep_arg_cell0 / g_optrep_arg_count：形参表示信道（每形参位一个 IR 全局 var，
//   连续分配）。调用点写、被调序言读（先于任何可能改写信道的调用）。
g_optrep_arg_cell0 : int, mut
g_optrep_arg_count : int, mut
// g_cur_ret_opt：当前函数的返回类型是否可选（ir_gen_func 设置；返回点写信道用）。
g_cur_ret_opt : int, mut
// g_cur_ret_dex_opt is 1 when the current function returns dex?. ir_gen_func sets it
// from the return type node. For `-> dex?`, g_cur_ret_ti and type_val are both 0
// because unpack_type collapses EXPR_OPTIONAL, so this flag supplies the dex
// boundary conversion at return points.
g_cur_ret_dex_opt : int, mut
// Representation codes returned by rep_enc_of_expr: >= 0 means copy from that
// representation slot; oe_bare() = -1 means a bare constant; oe_boxed() = -2 means a
// boxed constant. They are functions, not file-level constants, because the Python
// bootstrap records constant_value only for bare literals. A negative literal such
// as -1 becomes a UnaryOp, loses its initial value, and the backend emits .quad 0.
// Negative file-level constants therefore read as 0 in the bootstrap-built binary.
// Return expressions are not affected.
fn oe_bare() -> int:
    return 0 - 1
fn oe_boxed() -> int:
    return 0 - 2

// Parser/checker dynamic arrays (shared between corec and corearch builds)
g_global_lets : string, mut
g_global_let_count : int, mut
g_global_lets_cap : int, mut
g_loop_depth : int, mut
g_type_aliases : string, mut
g_type_alias_count : int, mut
g_type_alias_cap : int, mut
g_method_hash : string, mut       // (type_ni, method_ni) hash buckets
g_method_next : string, mut       // intrusive next per method row
g_method_hash_cap : int, mut
g_method_indexed_count : int, mut // method count covered by the hash
g_enum_hash : string, mut
g_enum_next : string, mut
g_enum_hash_cap : int, mut
g_enum_indexed_count : int, mut
g_iface_hash : string, mut
g_iface_next : string, mut
g_iface_hash_cap : int, mut
g_iface_indexed_count : int, mut
g_struct_hash : string, mut
g_struct_next : string, mut
g_struct_hash_cap : int, mut
g_struct_indexed_count : int, mut
g_func_hash : string, mut
g_func_next : string, mut
g_func_hash_cap : int, mut
g_func_indexed_count : int, mut
// Declaration owner per method row (parser-side only; not serialized).
// Library declaration map: source name, declaration kind, owner library,
// internal unique name, type index. Used to give colliding declarations
// distinct type identities without putting visibility into the type records.
g_decl_map : string, mut
g_decl_map_count : int, mut
// Hash indexes over g_decl_map: key = (src, kind, lib); unique = unique name.
g_decl_key_hash : string, mut
g_decl_key_next : string, mut
g_decl_key_cap : int, mut
g_decl_key_indexed : int, mut
g_decl_uniq_hash : string, mut
g_decl_uniq_next : string, mut
g_decl_uniq_cap : int, mut
g_decl_uniq_indexed : int, mut
g_decl_map_cap : int, mut
g_scope_bounds : string, mut
g_scope_depth : int, mut
g_scope_bounds_cap : int, mut
g_borrow_scope_markers : string, mut
g_borrow_scope_depth : int, mut
g_borrow_scope_markers_cap : int, mut

// Interface system
g_ifaces : string, mut
g_iface_count : int, mut
g_iface_cap : int, mut
g_impl_for : string, mut
g_impl_for_count : int, mut
g_impl_for_cap : int, mut
// Declaration line per impl edge. Kept out of .ccr: it is frontend metadata
// used only to attribute visibility diagnostics to the impl site.
g_impl_for_line : string, mut
g_generic_constr : string, mut
g_generic_constr_count : int, mut
g_generic_constr_cap : int, mut
// Struct and enum generic constraint side tables. They use a separate index space
// from g_generic_constr, whose key is fi * MAX_GENERICS + gi; sharing one buffer
// would let struct, enum, and function row numbers overwrite each other.
// Keys are si * MAX_GENERICS + gi for structs and ei * MAX_GENERICS + gi for enums.
// The value is a constraint name index, or -1 for no constraint. The table is
// sparse; unwritten slots are not read.
// Whether T satisfies a constraint goes through iface_satisfies. The instantiation
// point calls gen_inst_constr_satisfied and reports TG02 for a provable violation.
// Function call sites still use check_iface. See the gen_constr_* section in
// checker.cr.
g_sgen_constr : string, mut
g_sgen_constr_count : int, mut
g_sgen_constr_cap : int, mut
g_egen_constr : string, mut
g_egen_constr_count : int, mut
g_egen_constr_cap : int, mut
// Cross-cutting shape table: name index to shape type term. This is route A of
// iface_satisfies. It is parallel to g_ifaces, which holds user interfaces as method
// sets. Each entry here is one type term, such as sequence -> top_k(AK_SEQUENCE),
// and satisfaction is one containment check.
// iface_shape_register adds entries. Registered names must already be interned
// source identifiers; the initialization path must not call str_intern, because the
// .ccr STR segment is checked byte for byte.
g_iface_shape_names : string, mut
g_iface_shape_terms : string, mut
g_iface_shape_count : int, mut
g_iface_shape_cap : int, mut
// Call-site generic bindings, used to build monomorph instance keys from types.
// infer_gen_call records one slot per callee generic parameter in declaration
// order. The value is the inferred type row, or -1 when unbound. The start index is
// stored in the call node's ast_int_val. ir_gen uses these rows to build canonical
// instance keys through inst_key_of_ti and to substitute types through
// g_gen_subst_tis instead of replacing names as text.
g_gen_binds : string, mut
g_gen_binds_count : int, mut
g_gen_binds_cap : int, mut
// Deduplication table for constraint-violation diagnostics. Open addressing,
// 16 bytes per entry {key, 1}; key = node * MAX_GENERICS + gi. Its lifetime matches
// g_named_dedup: init_types sets cap to 0 and the table is rebuilt lazily. The key
// contains an AST node index, so it must not survive a compilation. See
// gen_constr_seen_* in checker.cr.
g_constr_seen : string, mut
g_constr_seen_cap : int, mut
g_constr_seen_count : int, mut
g_gen_params : string, mut
g_gen_param_count : int, mut
g_gen_param_cap : int, mut
g_checker_current_fi : int, mut
// S1' tracing switch, default 0. main.cr sets it when CORE_S1P=1. When on, checker
// call sites print line, column, parameter index, parameter type, argument type,
// and callee name. The trace calls intStr and println, which create strings and
// change the .ccr STR segment, so it must stay off by default to keep output
// byte-identical.
g_s1p_on : int, mut        // S1′ 打点开关：0 = 关（默认行为）· 1 = 开（`CORE_S1P=1`）
g_s1p_seen : int, mut      // 0 = environment variable not read yet. The sentinel must be
                            // zero: non-literal global initializers are stored as 0 by the
                            // Python bootstrap build, so `= -1` cannot be relied on.

g_unsafe_depth : int, mut
g_alloc_pts : string, mut
g_alloc_pts_cap : int, mut
g_borrow_vars : string, mut
g_borrow_refs : string, mut
g_borrow_muts : string, mut
g_borrow_count : int, mut
g_borrow_cap : int, mut
g_holder_borrowers : string, mut
g_holder_borrowed : string, mut
g_holder_is_mut : string, mut
g_holder_count : int, mut
g_holder_cap : int, mut
g_gen_map_names : string, mut
g_gen_map_types : string, mut
g_gen_map_count : int, mut
// Per-function inferred return row (-2 = explicit/not inferred, >= 0 = type row).
// The parser synthesizes a `__ret` generic parameter when `->` is omitted; the
// checker stores the body-derived row here and call inference substitutes it.
g_func_ret_ti : string, mut
g_func_ret_count : int, mut
g_func_ret_cap : int, mut
g_alloc_at_ptr_ti : int, mut = -1
// Cached pointer rows for `allocat` results: read_only -> *int, read_write ->
// *mut int. Both are tracked (address space 0) because allocat establishes a
// provenance root; only integer-built free pointers are external.
g_allocat_ptr_ro_ti : int, mut = -1
g_allocat_ptr_rw_ti : int, mut = -1
g_infer_ret_active : int, mut
g_infer_ret_ti : int, mut
// Globally unique suffix for synthesized `__inferN` / `__retN` names. Function
// and struct parameters share g_gen_map, so per-declaration numbering collides
// during nested inference (e.g. a generic struct literal inside a generic call).
g_infer_name_seq : int, mut
g_gen_map_cap : int, mut
g_dyn_type_sets : string, mut
g_dyn_type_set_count : int, mut
g_dyn_type_set_cap : int, mut

g_ir_func_reachable : string, mut
g_ir_func_name_idx : string, mut
g_ir_func_name_idx_cap : int, mut
g_ir_func_ret_type : string, mut
g_ir_func_ret_type_cap : int, mut
g_ir_func_instr_start : string, mut
g_ir_func_instr_start_cap : int, mut
g_ir_func_instr_count : string, mut
g_ir_func_instr_count_cap : int, mut
g_ir_func_var_start : string, mut
g_ir_func_var_start_cap : int, mut
g_ir_func_var_count : string, mut
g_ir_func_var_count_cap : int, mut
g_ir_func_param_count : string, mut
g_ir_func_param_count_cap : int, mut
g_ir_func_count : int, mut

// Live-range table, filled by compute_live_ranges in ent_kernel.cr and read by
// alloc_registers. corec calls compute_live_ranges and compute_entries while saving
// a .ccr; corearch reads the table during allocation.
// Each function has one segment. Each function-local var has two i64 values,
// first_ref and last_ref, in function-local instruction coordinates
// (0 .. instr_count-1). The segment start for func_i is the sum of var_count[0..i),
// with no fixed dense factor. An unused var is -1.
// Records are 16 bytes; grow_live_ranges is in ent_kernel.cr.
g_ir_live_ranges : string, mut
g_live_range_count : int, mut
g_live_range_cap : int, mut

// Entry table, filled by compute_entries, which compute_live_ranges calls after
// processing all functions. Each .ccr ENT record is one entry. corec calls the fill
// functions before saving; corearch reads the table.
// Each record is 24 bytes: six 4-byte fields, read and written little-endian. Read
// with buf_read_i32 because r32 reads lose sign extension in the bootstrap build.
// Field offsets:
//   var_idx(0)    u32: global IR variable index, in g_ir_vars order.
//   def_instr(4)  i32: global index of the defining instruction, either
//                 IR_ALLOC(dest=var) or IR_STORE(s1=var). For the store form,
//                 rho(s1) := rho(s2), the destination is s1 and dest is -1.
//                 -1 means there is no defining entry.
//   live_start(8) / live_end(12) i32: version live range as a closed interval in
//                 global instruction order, [def_j, min(def_{j+1}-1, last_ref)].
//                 Without a defining entry, [first_ref, last_ref].
//   runtime_home(16) i32: allocator/instance slot, or -1 if unassigned. Never
//                 serialized into `.ccr`; v10 ENT has no home field.
//   flags(20)     u32: 0; bit 0 is reserved.
// Each function has one segment, appended in func_i order. Segment bounds are in
// g_ir_func_entry_start and g_ir_func_entry_count (8 bytes each).
// Version numbers are not stored: entries for the same var are ordered by
// def_instr, and the version is the 1-based position within the group.
g_ir_entries : string, mut
g_entry_count : int, mut
g_entries_prepared : int, mut = 0
g_entry_cap : int, mut
// 1 = the entry table came from the v10 ENT segment. compute_live_ranges keeps
// those entries instead of rebuilding them, so allocation and diagnostics consume
// the loaded existence lattice rather than a recomputed mirror. The corec save
// path leaves this 0 and computes entries from the IR.
g_ent_loaded : int, mut
g_ir_func_entry_start : string, mut
g_ir_func_entry_count : string, mut
g_ir_func_entry_cap : int, mut

// Module system arrays (dynamic byte buffers)
DIAG_REC_SIZE : int = 72   // g_diags 记录字节数：[ec msg line col module_fid sm_file sm_lo sm_hi severity(8)]
// 前 40 字节为历史布局，LSP 仍按这些偏移读取。sm_file/lo/hi 是 SourceManager
// 的归属与范围；sm_file < 0 表示该诊断没有可归属的源文件，渲染时回退到 line/col。
// Scope labels for the diagnostic exemption table. The hard-decision loop in main.cr
// calls diag_gate_exempt(ec, scope); the table itself is in diag.cr. run_frontend
// uses GATE_SCOPE_BUILD only. The check path uses its own count > 0 rule and does
// not consult this table.
GATE_SCOPE_BUILD : int = 1   // build, ccr, cir, and run paths (through run_frontend)
GATE_SCOPE_CHECK : int = 2   // check path; registered but not consumed by the exemption table
// One diagnostic as a row: its code, its message, where it was written, and whether
// it blocks. A message is a string, which is a word, so the row holds no list.
type DiagRow = <
    code: int
    message: string
    line: int
    column: int
    moduleFile: int
    sourceFile: int
    low: int
    high: int
    severity: int
>
g_diags : [DiagRow], mut = []
g_diag_count : int, mut
g_diag_cap : int, mut
// Import graph: SourceManager ids in parse order (main first, then imports in
// discovery order). Manifests are scanned for edges only and never enter here.
g_import_sm : string, mut
g_import_count : int, mut
g_import_cap : int, mut
// Direct source-level import edges (SourceManager ids) and the file currently
// being import-scanned. Used by syntax-rule visibility.
g_import_from_sm : string, mut
g_import_to_sm : string, mut
g_import_edge_count : int, mut
g_import_edge_cap : int, mut
g_import_scan_sm : int, mut
g_main_sm : int, mut
g_main_fni : int, mut
g_source_path : string, mut
// Static builds parse rt.cr before the main file. The prelude is a real
// SourceManager file but has no fileid and is not an import module.
g_prelude_sm : int, mut
// 1 = parse_all is continuing an already-reset multi-file parse.
g_parse_multi_keep : int, mut
// LSP open documents: path to source text. Records are 24 bytes:
// {path_ptr, src_ptr, src_len}. Both strings are stable heap strings supplied by
// the caller.
// LSP silent mode: 1 suppresses progress and warning output on stdout so the
// protocol channel stays clean.
g_silent_stdout : int, mut      // 默认 0：corec 命令行行为不变
g_mod_func_fileids : string, mut
g_mod_func_names : string, mut
g_mod_func_tis : string, mut
g_mod_func_count : int, mut
g_mod_func_cap : int, mut
g_mod_path_names : string, mut
g_mod_path_count : int, mut
g_mod_path_cap : int, mut

// Dynamic stacks (byte buffers)
g_ir_local_scopes : string, mut
g_ir_local_scopes_cap : int, mut
g_ir_local_depth : int, mut
g_ir_loop_header : string, mut
g_ir_loop_exit : string, mut
g_ir_loop_depth : int, mut
g_ir_loop_stacks_cap : int, mut
g_label_poses : string, mut
g_label_cap : int, mut
g_label_count : int, mut
// Interpreter loop-region table: per SG_LOOP/SG_FOR region, the enter/exit
// DF-node offsets (function-relative).  Loop iteration in the interpreter is
// driven by these region boundaries, not by label-table back-jumps.
g_loop_region_enter : string, mut
g_loop_region_exit : string, mut
g_loop_region_count : int, mut
g_loop_region_cap : int, mut
// Pre-computed interned string indices for builtin function name matching
// Single-pass backpatching: pending forward jumps
g_pending_pos : string, mut        // rel32 buffer positions to patch
g_pending_label : string, mut      // target label indices
g_pending_count : int, mut
g_pending_cap : int, mut
g_pending_next : string, mut       // intrusive next index per pending item
g_pending_head : string, mut       // label -> first pending item
g_pending_head_cap : int, mut
g_next_label : int, mut

// .so extension index side tables. Parsed entries land here first, not directly in
// the string or symbol table. Only names referenced by the program are materialized
// by so_materialize in module.cr, so unreferenced entries leave no output trace.
// name holds the original string, not an intern index: interning during
// registration was the leak this table avoids. tags and type hold ints with the
// same meaning as sym_type and sym_node in an SO_FN symbol entry.
// One element per shared-object side entry, so the entry index is the element
// index and there is no byte capacity to keep in step.
g_so_side_name : [string], mut = []
g_so_side_tags : string, mut
g_so_side_type : string, mut
g_so_side_count : int, mut
g_so_side_cap : int, mut
// Hash index over side-table names. Keys are original strings (not interned),
// so this does not add host index names to the output string table.
g_so_side_hash : string, mut
g_so_side_next : string, mut
g_so_side_hash_cap : int, mut
// Spec annotation side table for #check/#ensure/#invariant/#variant, appended
// in source order, 8 bytes per row.
// Annotations do not use EXPR_FN's a/b/c slots. Their expression nodes land in
// g_ast but are not referenced by the body, so IR generation never reaches them and
// output is unchanged. The table resets with frontend state because fi and ni
// indexes are reused across compilations; stale rows would otherwise be hit.
g_spec_fn : string, mut                // function name index (parse_body fn_ni; used in messages)
g_spec_fnode : string, mut             // EXPR_FN node index (unique key; same-named
                                        // functions or methods do not collide; parser backfills it)
g_spec_kind : string, mut              // 0 = #check, 1 = #ensure, 2 = #invariant, 3 = #variant
g_spec_expr : string, mut              // AST node index of the annotation expression
g_spec_line : string, mut              // line of the annotation `#`
g_spec_col : string, mut               // column of the annotation `#`
g_spec_site_line : string, mut         // enclosing loop site line for invariant/variant; 0 for fn VCs
g_spec_site_col : string, mut          // enclosing loop site column for invariant/variant; 0 for fn VCs
g_spec_callsite : string, mut          // 1 = call-site precondition VC, 0 = declaration-level
g_spec_path : string, mut              // 1 = per-return-path postcondition VC
g_spec_loop_var : string, mut          // for-loop binding name ni, -1 = none
g_spec_cases : string, mut              // 1 = VC produced by #cases(bool) expansion
g_spec_simp : string, mut               // 1 = VC gated by #simp closed simplification
g_spec_status : string, mut            // 0 = yellow (unproved, default), 1 = green (constant true),
                                        // 2 = red (hard error). Red is sticky and is not overwritten by green.
g_spec_count : int, mut
g_spec_cap : int, mut
// V6 M3 spec-expression parser state. `==>` is a spec-layer operator, so it is
// accepted only while g_spec_expr_mode != 0. The other four globals carry the
// owning function and the enclosing loop site for #invariant/#variant rows.
g_spec_expr_mode : int, mut
g_spec_result_active : int, mut         // 1 while checking an #ensure row (result bound)
// Quantifier instantiation bindings for spec folding. Rows are (name ni, int
// value); the fold evaluator consults them for bound identifiers.
g_spec_bind_names : string, mut
g_spec_bind_vals : string, mut
g_spec_bind_count : int, mut
g_spec_bind_cap : int, mut
// Call nodes already scanned for call-site preconditions (per check run).
g_callsite_seen : string, mut
g_callsite_seen_count : int, mut
g_callsite_seen_cap : int, mut
g_callsite_enabled : int, mut          // 1 only while checking a function body
// Return-path collection for #ensure path expansion.
g_check_return_paths : string, mut
g_check_return_path_count : int, mut
g_check_return_path_cap : int, mut
g_check_return_conds : string, mut      // parallel AST condition per return path, -1 = none
g_check_return_loopvars : string, mut   // parallel for-loop binding name ni, -1 = none
// Callee error payloads for propagated `return f()` Err paths.
g_callee_err_payloads : string, mut
g_callee_err_count : int, mut
g_callee_err_cap : int, mut
g_parse_cur_fn_ni : int, mut
g_parse_loop_ann_ok : int, mut         // 1 only for the direct body of a loop
g_parse_loop_line : int, mut
g_parse_loop_col : int, mut
g_parse_loop_var_ni : int, mut
// V6 M3 (.csr sidecar): per-VC HDFG node interval. Allocated on the build path
// before IR generation and filled after each function's HDFG is built; the
// check path leaves the buffers empty and reports hdfg=pending.
g_vc_df_start : string, mut            // HDFG start node per VC id, -1 = no graph
g_vc_df_count : string, mut            // HDFG node count per VC id

// Optimization levels and metadata (extensible key-value store)
g_opt_level : int, mut     // 0=none, 1=regalloc, 2=stackshare, 3=cse
g_cfg_arena_zero_on_reset : int, mut  // V2.4 deployment switch (default off)
g_cfg_region_plan_max_nodes : int, mut = 200000  // V2 plan two-phase guard; 0 = unlimited
g_arena_pool_limit_cfg : int, mut = 0
// Platform regions from Core.toml `[regions.<ID>]` (S13). The config is a
// compile-time input: no default address, capacity, or access is invented.
// access: 0 = absent, 1 = read_only, 2 = read_write, 3 = invalid configuration.
g_plat_region_count : int, mut = 0
g_plat_region_cap : int, mut = 0
g_plat_region_name : string, mut        // logical resource id (interned)
g_plat_region_base : string, mut        // target address space start
g_plat_region_capacity : string, mut    // region capacity in bytes
g_plat_region_access : string, mut      // 1 read_only / 2 read_write / 3 invalid
g_plat_config_found : int, mut = 0
g_plat_config_error : int, mut = 0
g_plat_config_hash : int, mut = 0
g_opt_meta : string, mut   // metadata buffer for .ccr v3+
g_opt_meta_count : int, mut
g_opt_meta_cap : int, mut

// Subgraph table (for RegionCheck pass lifetime tracking)
g_sgs : string, mut
g_sg_count : int, mut
g_sg_cap : int, mut
g_df_node_region : string, mut
g_df_node_region_cap : int, mut  // per DFNode: owning region id (-1 = none)
g_cur_sg : int, mut              // currently open region id (-1 = none)
g_cur_ret_ti : int, mut          // current function return type index, used for dex conversion
g_last_state_node : int, mut     // last side-effect DFNode id in the VSDG state chain; -1 = none
g_df_state_finalized : int, mut  // df_state_finalize idempotence flag; 0 = not run

// Plugin extension registry: tags and return types from .so/stdlib plugins
// Each entry: 24 bytes = [ns_ni, name_ni, data_ni]

// Pointer analysis storage.
// Each points-to set is a fixed-width bitset of `g_pts_words` 63-lane cells.
// The width is derived from a pre-scan of all allocation nodes, so the analysis
// is not limited to 64 allocations. `g_pts_cap`/`g_alloc_pts_cap` count sets,
// not cells.
g_pts : string, mut
g_pts_count : int, mut
g_pts_cap : int, mut
g_pts_force_rebuild : int, mut
g_pts_words : int, mut
g_pa_alloc_max : int, mut
g_offsets : string, mut
g_offsets_cap : int, mut
// Allocation sequence number to DF node index. The provenance pass uses it to look
// up the allocation size.
g_pa_alloc_count : int, mut
g_pa_alloc_nodes : string, mut
g_pa_alloc_nodes_cap : int, mut
g_node_unsafe : string, mut

// Type-term engine: DAG table, structural hash index, judgment memo, and budget
// state. Each term is 48 bytes: {tag, a, b, c, d, hash}; see type_terms.cr.
// grow_type_terms and grow_tt_index are also there.
// g_tt_top and g_tt_nil are lazy memo slots. Their ready flags use zero as
// "not built" because the bootstrap backend stores non-literal global initializers,
// including `= -1`, as 0.
g_type_terms : string, mut
g_type_term_count : int, mut
g_type_term_cap : int, mut
g_tt_index : string, mut
g_tt_index_cap : int, mut
g_tt_index_count : int, mut
g_tt_nil : int, mut
g_tt_nil_ok : int, mut
g_tt_top : int, mut
g_tt_top_ok : int, mut
g_ty_memo_keys : string, mut
g_ty_memo_vals : string, mut
g_ty_memo_count : int, mut
g_ty_memo_cap : int, mut
g_ty_memo_ok : int, mut
g_ty_steps : int, mut
g_ty_budget_max : int, mut
g_ty_exhausted : int, mut
g_ty_lits : string, mut
g_ty_lits_cap : int, mut
g_ty_lits_count : int, mut
g_ty_uncovered : int, mut         // set when an unimplemented case is hit, such as an unexpanded named row

// Native interface entry table. Each entry is 40 bytes with five fields:
// {ak, ti_row, name_ni, lit_code, ops}. The layout constants, the table itself, and
// the iface_* query API are in iface_registry.cr. These globals must be declared
// here because bootstrap name resolution is declaration-order and does not allow
// forward references across files.
// The table does not allocate g_types rows or consume type row numbers, so the .ccr
// type segment is unaffected. g_iface_registry_ok marks lazy initialization.
g_iface_entries : string, mut
g_iface_entry_count : int, mut
g_iface_registry_ok : int, mut

// Operation-permission bit indexes. The table data is the ops column in
// iface_registry.cr; checker.cr consumes it at three gates.
// Bit assignments:
//   OP_* 1..14 use their own values directly. OP_AND is 12 and OP_OR is 13, so
//   there is no separate IP_LOGIC constant; logic checks call
//   iface_permits(kind, OP_AND). OP_ASSIGN (14) is unused because assignment
//   compatibility goes through type_compat_strict.
//   UOP_* 1..4 are offset by IP_UOP_BIAS: UOP_NEG=21, UOP_NOT=22, UOP_REF=23,
//   UOP_DEREF=24.
//   New families start at 25: IP_INDEX=25, IP_INDEX_RANGE=26, IP_FIELD=27,
//   IP_METHOD=28, IP_AS=29, IP_COND=30. IP_COND accepts bool only and gates
//   both if and while conditions.
// These constants must be declared here because checker.cr is earlier in the
// concatenated build and cannot reference constants from a later file. Functions
// may be forward-referenced.
IP_UOP_BIAS : int = 20
IP_INDEX : int = 25
IP_INDEX_RANGE : int = 26
IP_FIELD : int = 27
IP_METHOD : int = 28
IP_AS : int = 29
IP_COND : int = 30

// Bridge cache from checker type row to type term. Each entry is 16 bytes
// {ti, term}. ty_shadow.cr owns probing, load-factor checks, and rehash replay.
// This is production state: the judgment path always calls sh_term_of_ti.
// entries counts occupied slots. It never decreases and doubles as the load factor
// input, so there is no separate count.
g_term_map : string, mut
g_term_map_cap : int, mut
g_term_map_entries : int, mut

// Output slots for DFNode type splitting plus the build-failure counter.
// The language has no multiple return values, so sh_tk_split writes the term
// reference and auxiliary code through these globals after setting defaults.
// ir_gen's emit and cir_cache's loader are the consumers.
// g_tk_face_fail increments when a type-op tk cannot be translated (row out of
// range or a bridge gap). The save path then refuses to write a snapshot and emits
// a diagnostic. A composite row that is translatable but not reversible does not
// set it. init_types resets it.
g_sh_slot_term : int, mut
g_sh_slot_aux : int, mut
g_tk_face_fail : int, mut



// Deduplication table for named types. Open addressing, 16 bytes per entry
// {name_idx, ti}. alloc_named_type is the only allocation point: a name already in
// the table reuses its row, so the same type name always occupies one row.
// Two rows for one name would make the bridge create two different named atoms and
// the engine could not judge them equivalent.
// Probing, load-factor checks, rehash replay, and re-probe before insert are in
// checker.cr. init_types sets cap to 0, so the table rebuilds lazily when the type
// table resets and row numbers are reused.
g_named_dedup : string, mut
g_named_dedup_cap : int, mut
g_named_dedup_count : int, mut

// Per-row cache of expanded terms. Open addressing, 16 bytes per entry
// {ti, expanded_term}. It has the same key space as g_term_map but different values:
// this table stores structural terms (struct to AK_PRODUCT, enum to AK_SUM), while
// the bridge table stores nominal atoms. They must not share one table, because
// expanded terms entering equivalence checks would make structurally equal but
// differently named types compare equal.
// Its lifecycle matches g_term_map: init_types resets cap to 0 and the table
// rebuilds lazily. ty_shadow.cr owns probing and rehash replay.
g_unf_map : string, mut
g_unf_map_cap : int, mut
g_unf_entries : int, mut
g_unf_hits : int, mut

// Generic instance to source mapping. Each entry is 24 bytes
// {src_fi, type_args_ni, inst_fi}; this is the shared prefix of the instance
// cache record in monomorph.cr (which adds a solution-key string). Parser,
// checker, and purity consumers only read these three fields.
// gen_create_instance appends an entry, and compute_all_purity reads it to fill
// the purity of the generic source function from its instances.
// This table must be declared here because checker.cr uses it and bootstrap name
// resolution does not allow forward references across files. Grow helpers live in
// monomorph.cr, where function forward references are allowed.

// The old fallback counters g_replace_unknown and g_replace_bridge were removed.
// Unknown judgments now report EC_ICE_TY_INDET; see ty_indeterminate_report in
// checker.cr.

fn grow_plugin_tags(needed: int):
    return
fn grow_plugin_rtypes(needed: int):
    return
fn find_plugin_tag(state: &CompilerState, count: int, name_ni: int, ns_ni: int) -> int:
    i: mut = 0
    while i < count:
        row := state.pluginTags[i]
        if row.name == name_ni && row.namespace == ns_ni:
            return i
        if row.name == name_ni && ns_ni < 0 && row.namespace < 0:
            return i
        i = i + 1
    return -1

fn find_plugin_rtype(state: &CompilerState, count: int, name_ni: int, ns_ni: int) -> int:
    i: mut = 0
    while i < count:
        row := state.pluginRtypes[i]
        if row.rtypeName == name_ni && row.rtypeNamespace == ns_ni:
            return i
        if row.rtypeName == name_ni && ns_ni < 0 && row.rtypeNamespace < 0:
            return i
        i = i + 1
    return -1

fn register_plugin_tag(state: &mut CompilerState, ns_ni: int, name_ni: int, data: int) -> int:
    count := sequenceCount(state.pluginTags)
    if find_plugin_tag(state, count, name_ni, ns_ni) >= 0:
        return -2
    if ns_ni >= 0 && find_plugin_tag(state, count, name_ni, -1) >= 0:
        return -3
    pluginTagSet(state, count, ns_ni, name_ni, data)
    return 0

fn register_plugin_rtype(state: &mut CompilerState, ns_ni: int, name_ni: int, data: int) -> int:
    count := sequenceCount(state.pluginRtypes)
    if find_plugin_rtype(state, count, name_ni, ns_ni) >= 0:
        return -2
    if ns_ni >= 0 && find_plugin_rtype(state, count, name_ni, -1) >= 0:
        return -3
    pluginRtypeSet(state, count, ns_ni, name_ni, data)
    return 0

// Reset frontend state for repeated checks in one process, such as LSP requests.
// Counts are cleared and capacities are kept for buffer reuse. The string table and
// its hash table are not reset. This complements the resets inside tokenize,
// res_imports, parse_all, and check_all, and removes stale diagnostics when a parse
// failure skips check_all. g_open_docs persists across checks and is not cleared.
fn reset_frontend_state(state: &mut CompilerState):
    // String globals must be valid empty strings: library lookup reads them
    // before the CLI/LSP sets a source name.
    g_source_name = ""
    g_token_count = 0
    g_ast_count = 0
    g_diag_count = 0
    g_block_stmt_count = 0
    g_func_count = 0
    g_struct_count = 0
    g_enum_count = 0
    g_sym_count = 0
    g_type_count = 0
    g_alloc_at_ptr_ti = -1
    g_allocat_ptr_ro_ti = -1
    g_allocat_ptr_rw_ti = -1
    g_iface_count = 0
    g_impl_for_count = 0
    state.methods.methodCount = 0
    g_decl_map_count = 0
    g_decl_key_cap = 0
    g_decl_key_indexed = 0
    g_decl_uniq_cap = 0
    g_decl_uniq_indexed = 0
    g_type_alias_count = 0
    g_generic_constr_count = 0
    g_gen_param_count = 0
    // These side tables share the declaration-table lifetime. Struct, enum, and
    // call-site indexes are reused across compilations, so stale rows must be
    // cleared.
    g_sgen_constr_count = 0
    g_egen_constr_count = 0
    g_gen_binds_count = 0
    // Shape entries share the declaration-table lifetime. Registered names are
    // interned indexes reused across compilations; stale entries must be cleared.
    // The string table itself is not reset.
    g_iface_shape_count = 0
    // Spec annotations share the declaration-table lifetime. Function name and AST
    // indexes are reused across compilations, so stale rows must be cleared.
    g_spec_count = 0
    g_tac_count = 0
    g_tac_bad_count = 0
    g_spec_expr_mode = 0
    g_spec_result_active = 0
    g_spec_bind_names = ""
    g_spec_bind_vals = ""
    g_spec_bind_count = 0
    g_spec_bind_cap = 0
    g_callsite_seen = ""
    g_callsite_seen_count = 0
    g_callsite_seen_cap = 0
    g_callsite_enabled = 0
    g_check_return_paths = ""
    g_check_return_path_count = 0
    g_check_return_path_cap = 0
    g_callee_err_payloads = ""
    g_callee_err_count = 0
    g_callee_err_cap = 0
    g_parse_cur_fn_ni = -1
    g_parse_loop_ann_ok = 0
    g_parse_loop_line = 0
    g_parse_loop_col = 0
    g_parse_loop_var_ni = -1
    // The .csr HDFG identity table is allocated only on the build path; the
    // check path reads it as the valid empty string (hdfg=pending).
    g_vc_df_start = ""
    g_vc_df_count = ""
    g_global_let_count = 0
    g_loop_depth = 0
    g_scope_depth = 0
    g_borrow_count = 0
    g_holder_count = 0
    g_borrow_scope_depth = 0
    g_gen_map_count = 0
    g_infer_name_seq = 0
    g_dyn_type_set_count = 0
    g_mod_func_count = 0
    g_mod_path_count = 0
    state.files.fileCount = 0
    state.mods.moduleCount = 0
    // The purity instance table shares g_func_count's lifetime. Function indexes are
    // reused, so stale mappings must be cleared.
    state.purityInstances.purityInstCount = 0
    g_df_state_finalized = 0   // state chain is rebuilt once per compilation
    g_line_count = 0
    g_unsafe_depth = 0
    g_pts_count = 0
    g_pa_alloc_max = 0
    g_pa_alloc_count = 0
    g_checker_current_fi = 0

// ── V6 M0 frontend globals ──────────────────────────────────────────────────
// g_v6_mode selects the V6 lexer/parser path. It is 0 for every existing v4
// invocation, so the v4 frontend and the self-host build are unchanged. M0 is
// syntax only: the v6 path accepts source and builds an AST, and is deliberately
// NOT wired into name resolution, type checking, IR generation, or the backend.
g_v6_mode : int, mut
// Λ0 build path: a `@[!pub]` label group parsed immediately before a top-level
// function declaration. The legacy parser consumes the label and carries the
// public bit through this one-shot flag.
g_v6_pending_pub : int, mut
// V6 continuous declaration group continuation. The build path reads
// `type A = ...` / `and B = ...` in one branch, but interfaces and enums
// return after one declaration; this one-shot flag tells the next
// parse_declaration call to parse the name after a consumed `and` without a
// category keyword. kind: 1 = interface, 2 = enum.
g_v6_cont_pending : int, mut
g_v6_cont_kind : int, mut
// Panic flag for the v6 recursive-descent parser. The v6 path has no exception
// unwinding, so the first syntax error records a diagnostic and raises this flag;
// every parse function returns -1 immediately afterwards. That gives a clean
// "reject" verdict without inventing local error recovery.
g_v6_panic : int, mut
// Depth counter for a top-level bare `>` that closes a named relation member
// value (`<a: x > y>` needs parentheses for the comparison). Mirrors the
// bootstrap parser's _stop_gt counter.
g_v6_gt_depth : int, mut
// Indent levels opened by cross-line expression continuation (§1.6).
g_v6_cont_indents : int, mut
g_go_thunk_fis : string, mut
g_go_thunk_origs : string, mut
g_go_thunk_argcs : string, mut
g_go_thunk_count : int, mut
g_go_thunk_alloc : int, mut

// ── M4 first batch: `@comptime` compile-time evaluator state ────────────────
// The evaluator is synchronous and non-reentrant (it never calls the checker),
// so one block is reset per `@comptime` site instead of being threaded through
// every recursive call. All names are compile-time values, not AST slots.
g_ct_value : int, mut
g_ct_env_names : string, mut
g_ct_env_values : string, mut
// CORE_COMPTIME_TRACE=1 enables a deterministic evaluator trace on stderr
// stdout; it is a debugging channel, not part of the language semantics.
g_ct_trace : int, mut
// Compile-time value arena (M4 batch 2). A value handle is an index into these
// parallel cell arrays; -1 means "no value". Records use g_ct_fields, lists use
// g_ct_elems. Schema records carry a c-tag from the CT_RT_* table.
g_ct_val_kind : string, mut
g_ct_val_a : string, mut
g_ct_val_b : string, mut
g_ct_val_c : string, mut
g_ct_val_count : int, mut
g_ct_val_cap : int, mut
// `@comptime` resource policy. -2 = derive from the expression (default),
// -1 = unbounded (explicit opt-in only), >=0 = explicit fuel. Depth <=0 =
// derive from fuel. Overrides are part of the incremental-cache identity.
g_ct_fuel_override : int, mut
g_ct_depth_override : int, mut
// Budget derivation scratch (reset for each `@comptime` site).
g_ct_meas_visited : string, mut
g_ct_meas_alloc : int, mut
g_ct_meas_vcount : int, mut
g_ct_meas_nodes : int, mut
g_ct_meas_stop : int, mut
g_ct_fields : string, mut
g_ct_field_count : int, mut
g_ct_field_cap : int, mut
g_ct_elems : string, mut
g_ct_elem_count : int, mut
g_ct_elem_cap : int, mut
// Top-level `@comptime:` declarations (M4 batch 2), stored by the parser and
// executed once by the checker after declaration facts are established.
g_comptime_decls : string, mut
g_comptime_decl_count : int, mut
g_comptime_decl_cap : int, mut
// M4 batch 3: function label groups waiting for their function declaration.
// -1 means none. Rows in g_fn_labels are (func info index, V6_LABELS node).
g_v6_pending_labels : int, mut
g_fn_labels : string, mut
g_fn_label_count : int, mut
g_fn_label_cap : int, mut
// Proof tactic side table (`#induct/#cases/#simp` and unsupported tactics).
// Rows are appended in source order and backfilled with the function node.
g_tac_fnode : string, mut
g_tac_kind : string, mut                // 1 induct, 2 cases, 3 simp, 4 unsupported
g_tac_name : string, mut                // tactic name ni
g_tac_arg : string, mut                 // bound identifier ni, -1 = none
g_tac_line : string, mut
g_tac_col : string, mut
g_tac_count : int, mut
g_tac_cap : int, mut
g_tac_bad_fnode : string, mut
g_tac_bad_count : int, mut
g_tac_bad_cap : int, mut
// `corec vc-smt` quantifier binder scope (read-only export; no frontend use).
g_smt_bound_name : string, mut
g_smt_bound_text : string, mut
g_smt_bound_count : int, mut
g_smt_bound_cap : int, mut
g_smt_ok : int, mut
// Execution-domain registry (deployment input). Comma-separated names from
// CORE_EXECUTION_DOMAINS; "cpu" is always present.
g_exec_domain_count : int, mut
g_exec_domains_ready : int, mut
// Core.toml [execution] configuration (task-26).
g_exec_cfg_found : int, mut
g_exec_cfg_error : int, mut
g_exec_cfg_default_ni : int, mut
// One row per execution domain. The five arrays that had to stay index-aligned
// are gone; a domain is a row, and the index multiplies nothing.
type ExecDomain = <
    name: int
    backend: string
    device: string
    alias: string
    available: bool
>
g_exec_domains : [ExecDomain], mut = []
// M4 batch 3 minimal syntax rules. Rule rows hold
// (name ni, category ni, first literal ni, pattern start, pattern count,
//  expansion node, owner fileid ni, line, col). Pattern rows hold
// (kind 0 literal / 1 capture, name-or-literal ni).
g_sx_rules : string, mut
g_sx_rule_count : int, mut
g_sx_rule_cap : int, mut
g_sx_pat_kind : string, mut
g_sx_pat_val : string, mut
g_sx_pat_count : int, mut
g_sx_pat_cap : int, mut
g_sx_expansions : int, mut
// Region/statement-level execution-domain labels (M4 batch 3 of task-12).
// Rows: (region AST node, V6_LABELS node, owning FuncInfo or -1).
g_pending_stmt_labels : int, mut
g_stmt_label_items : string, mut
g_stmt_label_count : int, mut
g_stmt_label_cap : int, mut
g_pending_stmt_start : int, mut
g_region_pending_row : int, mut
g_region_stack : string, mut
g_region_stack_count : int, mut
g_region_stack_cap : int, mut
// M4 batch 4: declaration generation inside top-level `@comptime:` blocks.
g_comptime_region_depth : int, mut
g_gen_fn_fis : string, mut
g_gen_fn_count : int, mut
g_gen_fn_cap : int, mut
g_gen_fn_active : string, mut
g_gen_fn_active_count : int, mut
g_gen_fn_active_cap : int, mut
g_hidden_fis : string, mut
g_hidden_alloc : int, mut
g_gen_fn_keep : string, mut
g_gen_keep_alloc : int, mut
// Materialized generated impl methods: activated impl markers set these fi
// bits; ir_gen materializes them as a group, bypassing reference scanning.
g_gen_impl_bits : string, mut
g_gen_impl_alloc : int, mut
g_gen_enum_is : string, mut
g_gen_enum_count : int, mut
g_gen_enum_cap : int, mut
g_hidden_enums : string, mut
g_hidden_enum_alloc : int, mut
g_gen_type_rows : string, mut
g_gen_type_count : int, mut
g_gen_type_cap : int, mut
g_hidden_structs : string, mut
g_hidden_aliases : string, mut
g_hidden_ifaces : string, mut
g_hidden_type_alloc : int, mut
g_legacy_mode : int, mut
g_chan_local_names : string, mut
g_chan_local_count : int, mut
g_chan_local_alloc : int, mut

g_diag_hard_count : int, mut

// Legacy flat-AST buffers still consumed by backend-support code.
g_gen_apply_data : string, mut
g_gen_apply_data_count : int, mut
g_gen_apply_data_cap : int, mut
g_line_count : int, mut
g_source_dir : string, mut  // directory of the main source file (for _import.core lookup)
g_df_nodes : string, mut
g_df_node_count : int, mut
g_df_node_cap : int, mut
g_df_edges : string, mut
g_df_edge_count : int, mut
g_df_edge_cap : int, mut
g_df_var_producer : string, mut
g_df_func_node_start : string, mut
g_df_func_node_count : string, mut
g_df_func_edge_start : string, mut
g_df_cap : int, mut
g_var_use_count : string, mut
g_var_use_count_cap : int, mut
