// === dyn_arr.cr ===
// Compiler table constants + grow functions + string pool.
// Byte helpers (w8/bu8/w32/r32/cell_store/cell_load/_dyncpy) live in
// src/kernel/bytes.cr; they are the low-level cell layer, not frontend semantics.

// ============================================================
// Element sizes (bytes per element)
// ============================================================
ESZ_TOKEN    : int = 64     // kind,lexeme,int_val,line,col,file,lo,hi = 8×8
ESZ_ASTNODE  : int = 64    // kind,a,b,c,int_val,type_val,data,span = 8×8
ESZ_SYMENTRY : int = 56    // name,kind,type,node,owner,pub,mut = 7×8
ESZ_IRVAR    : int = 24    // name_idx,id,type_kind = 3×8
ESZ_IRINSTR  : int = 48    // opcode,dest,src1,src2,src3,type_kind = 6×8
ESZ_FUNCINFO : int = 688
ESZ_STRUCTINFO : int = 448
ESZ_ENUMINFO : int = 4416  // name, variants[16] with payload type nodes, counts, generic names

// Token field offsets
OFF_TK_KIND : int = 0
OFF_TK_LEXEME : int = 8
OFF_TK_INTVAL : int = 16
OFF_TK_LINE : int = 24
OFF_TK_COL : int = 32
OFF_TK_FILE : int = 40
OFF_TK_LO : int = 48
OFF_TK_HI : int = 56

// ASTNode field offsets
OFF_AS_KIND : int = 0
OFF_AS_A : int = 8
OFF_AS_B : int = 16
OFF_AS_C : int = 24
OFF_AS_INTVAL : int = 32
OFF_AS_TYPEVAL : int = 40
OFF_AS_DATA : int = 48
// Byte span packed into one cell: lo + hi * 2^32. Zero means "no position".
OFF_AS_SPAN : int = 56

// SymEntry field offsets
OFF_SY_NAME : int = 0
OFF_SY_KIND : int = 8
OFF_SY_TYPE : int = 16
OFF_SY_NODE : int = 24
OFF_SY_OWNER : int = 32
OFF_SY_PUB : int = 40
OFF_SY_MUT : int = 48

// IRVar field offsets
OFF_IRV_NAME : int = 0
OFF_IRV_ID : int = 8
OFF_IRV_TYPE : int = 16

// IRInstr field offsets
OFF_IRI_OP : int = 0
OFF_IRI_DEST : int = 8
OFF_IRI_S1 : int = 16
OFF_IRI_S2 : int = 24
OFF_IRI_S3 : int = 32
OFF_IRI_TK : int = 40

// FuncInfo offsets.
// param_types is a fixed inline array between param_count and return_type. The old
// limit of 16 with unbounded writes let parameter 17 overwrite return_type and
// ast_node, producing a silent miscompile. MAX_FN_PARAMS is 64, matching the
// [int; 64] mirror in ast.cr and covering signatures with 16 stack arguments plus
// 6 register arguments. A larger signature is parser error P020, and the accessors
// below guard the array as a second layer.
MAX_FN_PARAMS : int = 64
OFF_FI_NAME : int = 0
OFF_FI_PARAM_COUNT : int = 8
OFF_FI_PARAM_TYPES : int = 16                        // 64 slots x 8B = 512 bytes, ending at 527
OFF_FI_RETURN_TYPE : int = 528
OFF_FI_AST_NODE : int = 536
OFF_FI_GENERIC_NAMES : int = 544
OFF_FI_GENERIC_COUNT : int = 672
OFF_FI_ISPURE : int = 680  // 1 = pure (no side effects), 0 = impure

// StructInfo offsets. Field storage moved to side tables: OFF_SI_FIELD_BASE is the
// starting row and OFF_SI_FIELD_TYPES / OFF_SI_FIELD_TYPE_NODES are unused padding.
// The record size is unchanged, so on-disk layout and external arithmetic are
// unaffected.
OFF_SI_NAME : int = 0
OFF_SI_FIELD_BASE : int = 8
OFF_SI_FIELD_TYPES : int = 136
OFF_SI_FIELD_TYPE_NODES : int = 264   // 保留未用
OFF_SI_FIELD_COUNT : int = 392
OFF_SI_GENERIC_NAMES : int = 400
OFF_SI_GENERIC_COUNT : int = 432
OFF_SI_DECL_LINE : int = 440
ESZ_TYPE_ALIAS : int = 24
OFF_TA_NAME : int = 0
OFF_TA_TYPE : int = 8
OFF_TA_LINE : int = 16

// DFNode sizes and offsets. Type information has one source:
//   OFF_DF_TK (40) = type-term reference (a g_type_terms row), or -1.
//   OFF_DF_AUX (64) = auxiliary code (flags, widths, counts, or an original type
//                     row code that cannot be represented as a term), or 0.
// The two slots are mutually exclusive: auxiliary code means term = -1, and a term
// means auxiliary code = 0. The splitter guarantees this.
// The stored type code in iri_tk, .ccr NOD records, and .cir snapshots is always
// derived through sh_dfn_code_of_slots(term, aux). It is not an independent source.
// Byte layout is unchanged: ESZ_DFNODE is still 72 bytes, and .ccr NOD / .cir node
// layouts are unchanged.
// The splitter is sh_tk_split in ty_shadow.cr. Consumers read the derived code.
// Write points are df_create_node and the .cir loader's rederivation; the snapshot
// stores only the derived code, never process-local term references.
ESZ_DFNODE : int = 72   // opcode,dest_var,src1,src2,src3,tk_term,first_edge,edge_count,tk_aux = 9x8
OFF_DF_OPCODE : int = 0
OFF_DF_DEST : int = 8
OFF_DF_S1 : int = 16
OFF_DF_S2 : int = 24
OFF_DF_S3 : int = 32
OFF_DF_TK : int = 40   // type-term reference (-1 = none)
OFF_DF_FIRST_EDGE : int = 48
OFF_DF_EDGE_COUNT : int = 56
OFF_DF_AUX : int = 64   // auxiliary code (0 = none)

// DFEdge sizes and offsets
ESZ_DFEDGE : int = 32   // from_node,to_node,next_out,kind = 4x8
OFF_DFE_FROM : int = 0
OFF_DFE_TO : int = 8
OFF_DFE_NEXT : int = 16
OFF_DFE_KIND : int = 24 // 0=data (def-use), 1=state (ordering/termination)

// Entry record, filled by compute_entries. It splits variables into versions at
// definition points. The in-memory record is 56 bytes, fourteen 4-byte fields,
// read and written little-endian:
//   0 var, 4 def, 8 live_start, 12 live_end, 16 runtime_home, 20 flags,
//   24 identity_kind, 28 identity_id, 32 recipe, 36 authority,
//   40 location_kind, 44 location_ref, 48 persistence, 52 replicability.
// The v12 wire ENT record is also 56 bytes but has a different slot meaning:
//   wire 0 var_id, 4 version, 8 def_nod, 12 live_start, 16 live_end, 20 flags,
//   then the same existence slots as memory 24..55.
// The wire has no home field. In particular, wire slot 16 is live_end while
// memory slot 16 is the runtime-only allocator home.
ESZ_ENTRY   : int = 56
OFF_ENTRY_VAR   : int = 0    // 全局 IR 变量索引
OFF_ENTRY_DEF   : int = 4    // 定值指令全局索引（-1 = 无定值）
OFF_ENTRY_LS    : int = 8    // 版本存在区间起点（全局指令序）
OFF_ENTRY_LE    : int = 12   // 版本存在区间终点（全局指令序）
// Runtime/instance-only allocator slot (-1 = unassigned). This is never
// serialized into `.ccr`; the v12 ENT record has no home field. The loader
// resets it to -1 and the allocator rebuilds the mapping after load.
OFF_ENTRY_RUNTIME_HOME : int = 16
OFF_ENTRY_FLAGS : int = 20   // 见 ENTRY_FLAG_*（v12 spec §5）
OFF_ENTRY_IDENTITY_KIND : int = 24  // EXIST_IDENTITY_*
OFF_ENTRY_IDENTITY_ID : int = 28    // 变量 id 或产生节点 id
OFF_ENTRY_RECIPE : int = 32         // EXIST_RECIPE_*
OFF_ENTRY_AUTHORITY : int = 36      // EXIST_AUTHORITY_*
OFF_ENTRY_LOCATION_KIND : int = 40  // EXIST_LOCATION_*
OFF_ENTRY_LOCATION_REF : int = 44   // 逻辑位置描述子（-1 = 无）
OFF_ENTRY_PERSISTENCE : int = 48    // EXIST_PERSISTENCE_*
OFF_ENTRY_REPLICABILITY : int = 52  // EXIST_REPLICABILITY_*
// v12 ENT flags. Bits 1..3 keep the v11 meaning; bit 0 is retired (recipe is a
// first-class slot) and bits 4+ are reserved. The loader rejects bit0 and
// bits 4+.
//   bit 0 retired (must be zero; use OFF_ENTRY_RECIPE)
//   bit 1 parameter
//   bit 2 global
//   bit 3 removal candidate
ENTRY_FLAG_NO_DEF : int = 1
ENTRY_FLAG_PARAM : int = 2
ENTRY_FLAG_GLOBAL : int = 4
ENTRY_FLAG_REMOVABLE : int = 8
ENTRY_FLAG_KNOWN_MASK : int = 15

// Subgraph entry (48 bytes each)
ESZ_SG   : int = 48
OFF_SG_KIND   : int = 0   // 0=func, 1=loop, 2=for, 3=flow, 4=unsafe
OFF_SG_ENTER  : int = 8   // enter seq number (instruction index)
OFF_SG_EXIT   : int = 16  // exit seq number
OFF_SG_PARENT : int = 24  // parent subgraph index
OFF_SG_NSTART : int = 32  // first DFNode index
OFF_SG_NCOUNT : int = 40  // node count

SG_FUNC   : int = 0
SG_LOOP   : int = 1
SG_FOR    : int = 2
SG_FLOW   : int = 3
SG_UNSAFE : int = 4
SG_IF     : int = 5  // conditional region: covers [condition, merge)

// InterfaceInfo: one fixed-size entry per interface.
// Header 24 bytes plus 16 method entries of 240 bytes = 3864 bytes.
ESZ_IFACEINFO : int = 3872
OFF_IF_NAME : int = 0
OFF_IF_METHOD_COUNT : int = 8
OFF_IF_GENERIC_COUNT : int = 16
OFF_IF_METHODS : int = 24  // first method entry
OFF_IF_DECL_LINE : int = 3864
// Each method entry: name_idx(8) + param_count(8) + ret_ti(8) + param_types[8](64)
//   + param_nodes[8](64) + ret_node(8) + self_mode(8) + param_terms[8](64) + ret_term(8) = 240 bytes
// Raw code slots param_types and ret_ti are kept because checker's generic-method
// return mapping uses their TY_* encoding. Type-node slots are added as the faithful
// signature source: raw code collapses non-native types to 0 (TY_INT). A node slot
// of -1 means no node; 0 is a valid node index and cannot be the sentinel. The
// receiver slot has no node on either side.
ESZ_IFMETHOD : int = 240
OFF_IFM_NAME : int = 0
OFF_IFM_PARAM_COUNT : int = 8
OFF_IFM_RET_TI : int = 16
OFF_IFM_PARAM_TYPES : int = 24   // first of up to 8 param types (8B each), covers 24..87
OFF_IFM_PARAM_NODES : int = 88   // first of up to 8 param type nodes (8B each), covers 88..151
OFF_IFM_RET_NODE : int = 152     // return type node（-1 = 无，= unit）
OFF_IFM_SELF_MODE : int = 160    // 接收者模式：0 = 无接收者（首参为普通形参）/ 1 = self /
                                  //   2 = &self / 3 = &mut self（照 EXPR_PARAM 的 int_val 约定）
// Signature type-term slots, or -1 when not buildable:
//   param_terms[8]: one signature term per parameter; the receiver uses unit.
//   ret_term: return signature term.
// Node slots are the corec-side signature source from the AST. Term slots are the
// carrier form stored in the IFACE segment and read back by corearch, which has no
// AST. The two representations are distinct and must not be reused for each other.
// ccr_iface_populate fills them; load_ccr reads them back. They are not stored in
// .cir snapshots.
OFF_IFM_PARAM_TERMS : int = 168  // first of up to 8 param terms (8B each), covers 168..231
OFF_IFM_RET_TERM : int = 232     // return signature term (-1 = 不可建)
MAX_IFACE_METHOD_PARAMS : int = 8
// Method limit. It is tied to the fixed method slots in ESZ_IFACEINFO. Exceeding it
// is a hard error, not a silent truncation. Removing the limit requires moving the
// method table to side storage and updating all readers.
MAX_IFACE_METHODS : int = 16

// Native interface entry layout. These constants live here because the IFACE
// segment loader in corearch needs them, and iface_registry.cr is corec-only.
// Each entry is {ak, ti_row, name_ni, lit_code, ops}:
//   ak: atom class (AK_*).
//   ti_row: canonical checker type row for the eight native types; -1 for
//           structural or named classes.
//   name_ni: name index for display and lookup.
//   lit_code: literal AST kind, or -1.
//   ops: operation-permission bits.
ESZ_IFACE_ENTRY : int = 40
OFF_IE_AK : int = 0
OFF_IE_TI : int = 8
OFF_IE_NAME : int = 16
OFF_IE_LIT : int = 24
OFF_IE_OPS : int = 32
// 16 entries: 13 original entries plus AK_NULL, AK_SUM, and AK_FN. The last three
// are informational and have ops = 0.
IFACE_ENTRY_COUNT : int = 16

// Grow the shape entry table. It lives here because the corearch IFACE loader also
// rebuilds g_iface_shape_*, and this file is the shared host for grow helpers.
fn iface_shape_grow(needed: int):
    if needed <= g_iface_shape_cap:
        return
    nc: mut = g_iface_shape_cap * 2
    if nc < 8:
        nc = 8
    if nc < needed:
        nc = needed + 8
    nb := alloc(nc * 8)
    byteCopy(g_iface_shape_names, 0, nb, 0, g_iface_shape_cap * 8)
    g_iface_shape_names = nb
    nt := alloc(nc * 8)
    byteCopy(g_iface_shape_terms, 0, nt, 0, g_iface_shape_cap * 8)
    g_iface_shape_terms = nt
    g_iface_shape_cap = nc

// EnumInfo offsets.
// Variant payload type nodes are stored separately from raw codes. Raw codes
// collapse non-native payloads to 0 (TY_INT), so they cannot distinguish int from
// string, a named type, or a generic parameter. The node slots hold the parse_type
// result, or -1/0 when there is no information.
// Variant storage moved to side tables: OFF_EI_VARIANTS is now variant_base, and
// OFF_EV_* and the 272-byte slot area are unused padding. The record size is
// unchanged, so external arithmetic is unaffected.
OFF_EI_NAME : int = 0
OFF_EI_VARIANTS : int = 8    // = variant_base
OFF_EI_VARIANT_COUNT : int = 4360
OFF_EI_GENERIC_NAMES : int = 4368
OFF_EI_GENERIC_COUNT : int = 4400
OFF_EI_DECL_LINE : int = 4408
OFF_EV_NAME : int = 0
OFF_EV_TYPES : int = 8
OFF_EV_TYPE_COUNT : int = 136
OFF_EV_TYPE_NODES : int = 144
OFF_EV_SIZE : int = 272

// ============================================================
// Grow helpers for all arrays
// ============================================================
// _grow is a placeholder. The language has no generics, and cap_name is passed by
// value, so each array has its own grow function. All follow the same pattern:
// double the capacity, enforce a minimum, and copy the old contents.
fn _grow(buf_name: string, cap_name: int, esz: int, min_init: int):
    return

fn grow_tokens(needed: int):
    if needed < g_tok_cap:
        return
    nc: mut = g_tok_cap * 2
    if nc < 128:
        nc = 128
    if nc < needed:
        nc = needed + 128
    nb := alloc(nc * ESZ_TOKEN)
    byteCopy(g_tokens, 0, nb, 0, g_tok_cap * ESZ_TOKEN)
    g_tokens = nb
    g_tok_cap = nc

fn grow_ast(needed: int):
    if needed < g_ast_cap:
        return
    nc: mut = g_ast_cap * 2
    if nc < 128:
        nc = 128
    if nc < needed:
        nc = needed + 128
    nb := alloc(nc * ESZ_ASTNODE)
    byteCopy(g_ast, 0, nb, 0, g_ast_cap * ESZ_ASTNODE)
    g_ast = nb
    // Inferred-type side table, one cell per AST node. It is filled only for
    // nodes whose type has to reach IR generation; unwritten rows stay 0.
    tb := alloc(nc * 8)
    if g_ast_cap > 0:
        byteCopy(g_ast_ti, 0, tb, 0, g_ast_cap * 8)
    g_ast_ti = tb
    g_ast_cap = nc

fn grow_syms(needed: int):
    if needed < g_sym_cap:
        return
    nc: mut = g_sym_cap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    nb := alloc(nc * ESZ_SYMENTRY)
    byteCopy(g_syms, 0, nb, 0, g_sym_cap * ESZ_SYMENTRY)
    g_syms = nb
    g_sym_cap = nc

fn grow_types(needed: int):
    if needed < g_type_cap:
        return
    nc: mut = g_type_cap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    // Row size comes from ESZ_TYPE_ROW in globals.cr, shared with alloc_type and
    // TYPE-segment serialization.
    nb := alloc(nc * ESZ_TYPE_ROW)
    byteCopy(g_types, 0, nb, 0, g_type_cap * ESZ_TYPE_ROW)
    g_types = nb
    g_type_cap = nc

// Type-row readers. They live here (shared by corec and corearch) because the
// target layout helpers in x86_mapping.cr consume them and corearch has no
// checker layer. Out-of-range rows return the same sentinels as before.
fn get_type_kind(ti: int) -> int:
    if ti >= 0 && ti < g_type_count:
        return decodeField(g_types, ti * ESZ_TYPE_ROW + OFF_TR_KIND, signedLittleEndianField(8))
    return -1

fn get_type_data(ti: int) -> int:
    if ti >= 0 && ti < g_type_count:
        return decodeField(g_types, ti * ESZ_TYPE_ROW + OFF_TR_DATA, signedLittleEndianField(8))
    return 0

fn get_type_extra(ti: int) -> int:
    if ti >= 0 && ti < g_type_count:
        return decodeField(g_types, ti * ESZ_TYPE_ROW + OFF_TR_EXTRA, signedLittleEndianField(8))
    return 0

// TYP_PTR extra is a two-field bit pattern: address space + 2 * mutability.
// Address space: 0 = tracked (the pointer carries a provenance root and a
// compile-time or runtime bound), 1 = external (a free pointer formed from an
// integer address; dereference requires an explicit unsafe region).
// Mutability: 0 = `*T` (read only), 1 = `*mut T` (read and write). Permission
// may only be narrowed: `*mut T` flows into `*T`, never the reverse.
fn ptr_extra(asp: int, pmut: int) -> int:
    return asp + pmut * 2
fn ptr_asp(extra: int) -> int:
    return extra % 2
fn ptr_mut(extra: int) -> int:
    return extra / 2

fn grow_funcs(needed: int):
    if needed < g_func_cap:
        return
    nc: mut = g_func_cap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    nb := alloc(nc * ESZ_FUNCINFO)
    byteCopy(g_funcs, 0, nb, 0, g_func_cap * ESZ_FUNCINFO)
    g_funcs = nb
    nbl := alloc(nc * 8)
    byteCopy(g_func_link, 0, nbl, 0, g_func_cap * 8)
    g_func_link = nbl
    g_func_cap = nc

fn grow_func_ret(needed: int):
    if needed < g_func_ret_cap:
        return
    nc: mut = g_func_ret_cap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    nb := alloc(nc * 8)
    byteCopy(g_func_ret_ti, 0, nb, 0, g_func_ret_cap * 8)
    g_func_ret_ti = nb
    g_func_ret_cap = nc

fn grow_structs(needed: int):
    if needed < g_struct_cap:
        return
    nc: mut = g_struct_cap * 2
    if nc < 32:
        nc = 32
    if nc < needed:
        nc = needed + 32
    nb := alloc(nc * ESZ_STRUCTINFO)
    byteCopy(g_structs, 0, nb, 0, g_struct_cap * ESZ_STRUCTINFO)
    g_structs = nb
    ab := alloc(nc * 8)
    if g_struct_cap > 0:
        byteCopy(g_si_layout_align, 0, ab, 0, g_struct_cap * 8)
    g_si_layout_align = ab
    g_struct_cap = nc

fn grow_enums(needed: int):
    if needed < g_enum_cap:
        return
    nc: mut = g_enum_cap * 2
    if nc < 16:
        nc = 16
    if nc < needed:
        nc = needed + 16
    nb := alloc(nc * ESZ_ENUMINFO)
    byteCopy(g_enums, 0, nb, 0, g_enum_cap * ESZ_ENUMINFO)
    g_enums = nb
    g_enum_cap = nc

fn grow_ifaces(needed: int):
    if needed < g_iface_cap:
        return
    nc: mut = g_iface_cap * 2
    if nc < 4:
        nc = 4
    if nc < needed:
        nc = needed + 4
    nb := alloc(nc * ESZ_IFACEINFO)
    byteCopy(g_ifaces, 0, nb, 0, g_iface_cap * ESZ_IFACEINFO)
    g_ifaces = nb
    g_iface_cap = nc

fn grow_ir_vars(needed: int):
    if needed < g_ir_var_cap:
        return
    nc: mut = g_ir_var_cap * 2
    if nc < 128:
        nc = 128
    if nc < needed:
        nc = needed + 128
    nb := alloc(nc * ESZ_IRVAR)
    byteCopy(g_ir_vars, 0, nb, 0, g_ir_var_cap * ESZ_IRVAR)
    g_ir_vars = nb
    g_ir_var_cap = nc

fn grow_ir_instrs(needed: int):
    if needed < g_ir_instr_cap:
        return
    nc: mut = g_ir_instr_cap * 2
    if nc < 128:
        nc = 128
    if nc < needed:
        nc = needed + 128
    nb := alloc(nc * ESZ_IRINSTR)
    byteCopy(g_ir_instrs, 0, nb, 0, g_ir_instr_cap * ESZ_IRINSTR)
    g_ir_instrs = nb
    g_ir_instr_cap = nc

fn grow_ir_locals(needed: int):
    if needed < g_ir_local_cap:
        return
    nc: mut = g_ir_local_cap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    nb := alloc(nc * 16)
    byteCopy(g_ir_locals, 0, nb, 0, g_ir_local_cap * 16)
    g_ir_locals = nb
    g_ir_local_cap = nc

fn grow_ir_globals(needed: int):
    if needed < g_ir_global_cap:
        return
    nc: mut = g_ir_global_cap * 2
    if nc < 16:
        nc = 16
    if nc < needed:
        nc = needed + 16
    nb := alloc(nc * GLOBAL_ROW_STRIDE)
    byteCopy(g_ir_globals, 0, nb, 0, g_ir_global_cap * GLOBAL_ROW_STRIDE)
    g_ir_globals = nb
    nbl := alloc(nc * 8)
    byteCopy(g_ir_global_lib, 0, nbl, 0, g_ir_global_cap * 8)
    g_ir_global_lib = nbl
    g_ir_global_cap = nc

fn grow_ir_str_consts(needed: int):
    if needed < g_ir_str_const_cap:
        return
    nc: mut = g_ir_str_const_cap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    nb := alloc(nc * 8)
    byteCopy(g_ir_str_consts, 0, nb, 0, g_ir_str_const_cap * 8)
    g_ir_str_consts = nb
    g_ir_str_const_cap = nc

fn grow_block_stmts(needed: int):
    if needed < g_block_stmt_cap:
        return
    nc: mut = g_block_stmt_cap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    nb := alloc(nc * 8)
    byteCopy(g_block_stmts, 0, nb, 0, g_block_stmt_cap * 8)
    g_block_stmts = nb
    g_block_stmt_cap = nc

fn grow_ir_func_meta(needed: int):
    if needed < g_ir_func_name_idx_cap:
        return
    if needed < g_ir_func_name_idx_cap:
        return
    nc: mut = g_ir_func_name_idx_cap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    sz := nc * 8
    n1 := alloc(sz)
    byteCopy(g_ir_func_name_idx, 0, n1, 0, g_ir_func_name_idx_cap*8)
    g_ir_func_name_idx = n1
    n2 := alloc(sz)
    byteCopy(g_ir_func_ret_type, 0, n2, 0, g_ir_func_ret_type_cap*8)
    g_ir_func_ret_type = n2
    n3 := alloc(sz)
    byteCopy(g_ir_func_instr_start, 0, n3, 0, g_ir_func_instr_start_cap*8)
    g_ir_func_instr_start = n3
    n4 := alloc(sz)
    byteCopy(g_ir_func_instr_count, 0, n4, 0, g_ir_func_instr_count_cap*8)
    g_ir_func_instr_count = n4
    n5 := alloc(sz)
    byteCopy(g_ir_func_var_start, 0, n5, 0, g_ir_func_var_start_cap*8)
    g_ir_func_var_start = n5
    n6 := alloc(sz)
    byteCopy(g_ir_func_var_count, 0, n6, 0, g_ir_func_var_count_cap*8)
    g_ir_func_var_count = n6
    n7 := alloc(sz)
    byteCopy(g_ir_func_param_count, 0, n7, 0, g_ir_func_param_count_cap*8)
    g_ir_func_param_count = n7
    g_ir_func_name_idx_cap=nc
    g_ir_func_ret_type_cap=nc
    g_ir_func_instr_start_cap=nc
    g_ir_func_instr_count_cap=nc
    g_ir_func_var_start_cap=nc
    g_ir_func_var_count_cap=nc
    g_ir_func_param_count_cap=nc

// ============================================================
// Accessor helpers for AST node fields
// ============================================================
fn ast_kind(n: int) -> int:
    return decodeField(g_ast, n * ESZ_ASTNODE + OFF_AS_KIND, signedLittleEndianField(8))
fn ast_a(n: int) -> int:
    return decodeField(g_ast, n * ESZ_ASTNODE + OFF_AS_A, signedLittleEndianField(8))
fn ast_b(n: int) -> int:
    return decodeField(g_ast, n * ESZ_ASTNODE + OFF_AS_B, signedLittleEndianField(8))
fn ast_c(n: int) -> int:
    return decodeField(g_ast, n * ESZ_ASTNODE + OFF_AS_C, signedLittleEndianField(8))
fn ast_int_val(n: int) -> int:
    return decodeField(g_ast, n * ESZ_ASTNODE + OFF_AS_INTVAL, signedLittleEndianField(8))
fn ast_type_val(n: int) -> int:
    return decodeField(g_ast, n * ESZ_ASTNODE + OFF_AS_TYPEVAL, signedLittleEndianField(8))
fn ast_data(n: int) -> int:
    return decodeField(g_ast, n * ESZ_ASTNODE + OFF_AS_DATA, signedLittleEndianField(8))
fn ast_lo(n: int) -> int:
    return decodeField(g_ast, n * ESZ_ASTNODE + OFF_AS_SPAN, signedLittleEndianField(8)) % 4294967296
fn ast_hi(n: int) -> int:
    return decodeField(g_ast, n * ESZ_ASTNODE + OFF_AS_SPAN, signedLittleEndianField(8)) / 4294967296

fn ast_set_kind(n: int, v: int):
    encodeField(g_ast, n * ESZ_ASTNODE + OFF_AS_KIND, v, littleEndianField(8))
fn ast_set_a(n: int, v: int):
    encodeField(g_ast, n * ESZ_ASTNODE + OFF_AS_A, v, littleEndianField(8))
fn ast_set_b(n: int, v: int):
    encodeField(g_ast, n * ESZ_ASTNODE + OFF_AS_B, v, littleEndianField(8))
fn ast_set_c(n: int, v: int):
    encodeField(g_ast, n * ESZ_ASTNODE + OFF_AS_C, v, littleEndianField(8))
fn ast_set_int_val(n: int, v: int):
    encodeField(g_ast, n * ESZ_ASTNODE + OFF_AS_INTVAL, v, littleEndianField(8))
fn ast_set_type_val(n: int, v: int):
    encodeField(g_ast, n * ESZ_ASTNODE + OFF_AS_TYPEVAL, v, littleEndianField(8))
fn ast_set_data(n: int, v: int):
    encodeField(g_ast, n * ESZ_ASTNODE + OFF_AS_DATA, v, littleEndianField(8))


fn ast_alloc(kind: int, a: int, b: int, c: int, iv: int, tv: int, d: int, line: int, col: int) -> int:
    idx := g_ast_count
    grow_ast(idx + 1)
    encodeField(g_ast, idx * ESZ_ASTNODE + OFF_AS_KIND, kind, littleEndianField(8))
    encodeField(g_ast, idx * ESZ_ASTNODE + OFF_AS_A, a, littleEndianField(8))
    encodeField(g_ast, idx * ESZ_ASTNODE + OFF_AS_B, b, littleEndianField(8))
    encodeField(g_ast, idx * ESZ_ASTNODE + OFF_AS_C, c, littleEndianField(8))
    encodeField(g_ast, idx * ESZ_ASTNODE + OFF_AS_INTVAL, iv, littleEndianField(8))
    encodeField(g_ast, idx * ESZ_ASTNODE + OFF_AS_TYPEVAL, tv, littleEndianField(8))
    encodeField(g_ast, idx * ESZ_ASTNODE + OFF_AS_DATA, d, littleEndianField(8))
    slo: mut = line
    if slo < 0:
        slo = 0
    shi: mut = col
    if shi < 0:
        shi = 0
    encodeField(g_ast, idx * ESZ_ASTNODE + OFF_AS_SPAN, slo + shi * 4294967296, littleEndianField(8))
    g_ast_count = idx + 1
    return idx

// SymEntry accessors. Reads check n against [0, g_sym_count) and return -1 without
// touching memory when out of range. The guard is needed because the bootstrap
// build does not short-circuit &&: a check such as `existing_si >= 0 &&
// sym_kind(existing_si)` still evaluates sym_kind(-1), which would read a negative
// offset from a NULL g_syms when no type declaration has been registered yet.
fn sym_name(n: int) -> int:
    if n < 0 || n >= g_sym_count:
        return -1
    return decodeField(g_syms, n * ESZ_SYMENTRY + OFF_SY_NAME, signedLittleEndianField(8))
fn sym_kind(n: int) -> int:
    if n < 0 || n >= g_sym_count:
        return -1
    return decodeField(g_syms, n * ESZ_SYMENTRY + OFF_SY_KIND, signedLittleEndianField(8))
fn sym_type(n: int) -> int:
    if n < 0 || n >= g_sym_count:
        return -1
    return decodeField(g_syms, n * ESZ_SYMENTRY + OFF_SY_TYPE, signedLittleEndianField(8))
fn sym_node(n: int) -> int:
    if n < 0 || n >= g_sym_count:
        return -1
    return decodeField(g_syms, n * ESZ_SYMENTRY + OFF_SY_NODE, signedLittleEndianField(8))
fn sym_set_name(n: int, v: int):
    encodeField(g_syms, n * ESZ_SYMENTRY + OFF_SY_NAME, v, littleEndianField(8))
fn sym_set_kind(n: int, v: int):
    encodeField(g_syms, n * ESZ_SYMENTRY + OFF_SY_KIND, v, littleEndianField(8))
fn sym_set_type(n: int, v: int):
    encodeField(g_syms, n * ESZ_SYMENTRY + OFF_SY_TYPE, v, littleEndianField(8))
fn sym_set_node(n: int, v: int):
    encodeField(g_syms, n * ESZ_SYMENTRY + OFF_SY_NODE, v, littleEndianField(8))
fn sym_owner_field(n: int) -> int:
    if n < 0 || n >= g_sym_count:
        return -1
    return decodeField(g_syms, n * ESZ_SYMENTRY + OFF_SY_OWNER, signedLittleEndianField(8))
fn sym_pub_field(n: int) -> int:
    if n < 0 || n >= g_sym_count:
        return 0
    return decodeField(g_syms, n * ESZ_SYMENTRY + OFF_SY_PUB, signedLittleEndianField(8))
fn sym_set_owner(n: int, v: int):
    encodeField(g_syms, n * ESZ_SYMENTRY + OFF_SY_OWNER, v, littleEndianField(8))
fn sym_set_pub(n: int, v: int):
    encodeField(g_syms, n * ESZ_SYMENTRY + OFF_SY_PUB, v, littleEndianField(8))
fn sym_mut_field(n: int) -> int:
    if n < 0 || n >= g_sym_count:
        return 0
    return decodeField(g_syms, n * ESZ_SYMENTRY + OFF_SY_MUT, signedLittleEndianField(8))
fn sym_set_mut(n: int, v: int):
    encodeField(g_syms, n * ESZ_SYMENTRY + OFF_SY_MUT, v, littleEndianField(8))

// IRVar helpers
fn irv_name(n: int) -> int:
    if n < 0 || n >= g_ir_var_count:
        return -1
    return decodeField(g_ir_vars, n * ESZ_IRVAR + OFF_IRV_NAME, signedLittleEndianField(8))
fn irv_id(n: int) -> int:
    if n < 0 || n >= g_ir_var_count:
        return -1
    return decodeField(g_ir_vars, n * ESZ_IRVAR + OFF_IRV_ID, signedLittleEndianField(8))
fn irv_type(n: int) -> int:
    // Defensive bound: the loader rejects out-of-domain operands, but a few
    // diagnostic/projection paths still call this with arbitrary ints. Returning
    // -1 keeps them from reading outside the var table.
    if n < 0 || n >= g_ir_var_count:
        return -1
    return decodeField(g_ir_vars, n * ESZ_IRVAR + OFF_IRV_TYPE, signedLittleEndianField(8))
fn irv_set_name(n: int, v: int):
    encodeField(g_ir_vars, n * ESZ_IRVAR + OFF_IRV_NAME, v, littleEndianField(8))
fn irv_set_id(n: int, v: int):
    encodeField(g_ir_vars, n * ESZ_IRVAR + OFF_IRV_ID, v, littleEndianField(8))
fn irv_set_type(n: int, v: int):
    encodeField(g_ir_vars, n * ESZ_IRVAR + OFF_IRV_TYPE, v, littleEndianField(8))

// IRInstr helpers
fn irInstrCount() -> int:
    return g_ir_instr_count

fn irVarCount() -> int:
    return g_ir_var_count

fn irCaseFlags(base: int) -> int:
    return decodeField(g_ccr_case, base + CCR_CASE_FLAGS, littleEndianField(4))

fn irCaseKind(base: int) -> int:
    return decodeField(g_ccr_case, base + CCR_CASE_KIND, littleEndianField(4))

fn irCaseTarget(base: int) -> int:
    return decodeField(g_ccr_case, base + CCR_CASE_TARGET, signedLittleEndianField(4))

fn irCaseValue(base: int) -> int:
    return decodeField(g_ccr_case, base + CCR_CASE_VALUE, signedLittleEndianField(8))

fn iri_op(n: int) -> int:
    return decodeField(g_ir_instrs, n * ESZ_IRINSTR + OFF_IRI_OP, signedLittleEndianField(8))
fn iri_dest(n: int) -> int:
    return decodeField(g_ir_instrs, n * ESZ_IRINSTR + OFF_IRI_DEST, signedLittleEndianField(8))
fn iri_s1(n: int) -> int:
    return decodeField(g_ir_instrs, n * ESZ_IRINSTR + OFF_IRI_S1, signedLittleEndianField(8))
fn iri_s2(n: int) -> int:
    return decodeField(g_ir_instrs, n * ESZ_IRINSTR + OFF_IRI_S2, signedLittleEndianField(8))
fn iri_s3(n: int) -> int:
    return decodeField(g_ir_instrs, n * ESZ_IRINSTR + OFF_IRI_S3, signedLittleEndianField(8))
fn iri_tk(n: int) -> int:
    return decodeField(g_ir_instrs, n * ESZ_IRINSTR + OFF_IRI_TK, signedLittleEndianField(8))
fn iri_set_op(n: int, v: int):
    encodeField(g_ir_instrs, n * ESZ_IRINSTR + OFF_IRI_OP, v, littleEndianField(8))
fn iri_set_dest(n: int, v: int):
    encodeField(g_ir_instrs, n * ESZ_IRINSTR + OFF_IRI_DEST, v, littleEndianField(8))
fn iri_set_s1(n: int, v: int):
    encodeField(g_ir_instrs, n * ESZ_IRINSTR + OFF_IRI_S1, v, littleEndianField(8))
fn iri_set_s2(n: int, v: int):
    encodeField(g_ir_instrs, n * ESZ_IRINSTR + OFF_IRI_S2, v, littleEndianField(8))
fn iri_set_s3(n: int, v: int):
    encodeField(g_ir_instrs, n * ESZ_IRINSTR + OFF_IRI_S3, v, littleEndianField(8))
fn iri_set_tk(n: int, v: int):
    encodeField(g_ir_instrs, n * ESZ_IRINSTR + OFF_IRI_TK, v, littleEndianField(8))

// Function-table accessors. Callers ask a function for its name index and
// instruction range; the flat table layout stays here.
fn irFunctionNameIndex(functionIndex: int) -> int:
    return decodeField(g_ir_func_name_idx, functionIndex * 8, signedLittleEndianField(8))

fn irFunctionInstrStart(functionIndex: int) -> int:
    return decodeField(g_ir_func_instr_start, functionIndex * 8, signedLittleEndianField(8))

fn irFunctionInstrCount(functionIndex: int) -> int:
    return decodeField(g_ir_func_instr_count, functionIndex * 8, signedLittleEndianField(8))

// Variable-name lookup. It lives here because regalloc.cr in corearch consumes it,
// and the corearch build does not include ir_gen.cr.
fn get_ir_var_name(var_idx: int) -> string:
    if var_idx >= 0 && var_idx < g_ir_var_count:
        ni := irv_name(var_idx)
        return istr_get(ni)
    return ""

// FuncInfo helpers
fn fi_name(n: int) -> int:
    return decodeField(g_funcs, n * ESZ_FUNCINFO + OFF_FI_NAME, signedLittleEndianField(8))
fn fi_param_count(n: int) -> int:
    return decodeField(g_funcs, n * ESZ_FUNCINFO + OFF_FI_PARAM_COUNT, signedLittleEndianField(8))
fn fi_return_type(n: int) -> int:
    return decodeField(g_funcs, n * ESZ_FUNCINFO + OFF_FI_RETURN_TYPE, signedLittleEndianField(8))
fn fn_node_is_pub(node: int) -> int:
    if node < 0:
        return 0
    return (ast_int_val(node) / 65536) % 2

fn fi_ast_node(n: int) -> int:
    return decodeField(g_funcs, n * ESZ_FUNCINFO + OFF_FI_AST_NODE, signedLittleEndianField(8))
fn fi_generic_count(n: int) -> int:
    return decodeField(g_funcs, n * ESZ_FUNCINFO + OFF_FI_GENERIC_COUNT, signedLittleEndianField(8))
fn fi_param_type(n: int, pi: int) -> int:
    if pi < 0 || pi >= MAX_FN_PARAMS:
        return 0
    // Out of range: read guard only; writes have the same guard plus parser P020.
    return decodeField(g_funcs, n * ESZ_FUNCINFO + OFF_FI_PARAM_TYPES + pi * 8, signedLittleEndianField(8))
fn fi_generic_name(n: int, gi: int) -> int:
    return decodeField(g_funcs, n * ESZ_FUNCINFO + OFF_FI_GENERIC_NAMES + gi * 8, signedLittleEndianField(8))
fn fi_set_name(n: int, v: int):
    encodeField(g_funcs, n * ESZ_FUNCINFO + OFF_FI_NAME, v, littleEndianField(8))
fn func_link(n: int) -> int:
    if n < 0 || n >= g_func_count:
        return -1
    return decodeField(g_func_link, n * 8, signedLittleEndianField(8))
fn func_set_link(n: int, v: int):
    if n < 0 || n >= g_func_cap:
        return
    encodeField(g_func_link, n * 8, v, littleEndianField(8))
fn fi_set_param_count(n: int, v: int):
    encodeField(g_funcs, n * ESZ_FUNCINFO + OFF_FI_PARAM_COUNT, v, littleEndianField(8))
fn fi_set_param_type(n: int, pi: int, v: int):
    if pi < 0 || pi >= MAX_FN_PARAMS:
        return
    // Slot guard. An out-of-range write would overwrite return_type, ast_node,
    // generic_*, and ispure.
    encodeField(g_funcs, n * ESZ_FUNCINFO + OFF_FI_PARAM_TYPES + pi*8, v, littleEndianField(8))
fn fi_set_return_type(n: int, v: int):
    encodeField(g_funcs, n * ESZ_FUNCINFO + OFF_FI_RETURN_TYPE, v, littleEndianField(8))
fn fi_set_ast_node(n: int, v: int):
    encodeField(g_funcs, n * ESZ_FUNCINFO + OFF_FI_AST_NODE, v, littleEndianField(8))
fn fi_set_generic_name(n: int, gi: int, v: int):
    encodeField(g_funcs, n * ESZ_FUNCINFO + OFF_FI_GENERIC_NAMES + gi*8, v, littleEndianField(8))
fn fi_set_generic_count(n: int, v: int):
    encodeField(g_funcs, n * ESZ_FUNCINFO + OFF_FI_GENERIC_COUNT, v, littleEndianField(8))

fn fi_ispure(n: int) -> int:
    return decodeField(g_funcs, n * ESZ_FUNCINFO + OFF_FI_ISPURE, signedLittleEndianField(8))
fn fi_set_ispure(n: int, v: int):
    encodeField(g_funcs, n * ESZ_FUNCINFO + OFF_FI_ISPURE, v, littleEndianField(8))

// StructInfo helpers
fn si_decl_line(n: int) -> int:
    if n < 0 || n >= g_struct_count:
        return -1
    return decodeField(g_structs, n * ESZ_STRUCTINFO + OFF_SI_DECL_LINE, signedLittleEndianField(8))

fn ei_decl_line(n: int) -> int:
    if n < 0 || n >= g_enum_count:
        return -1
    return decodeField(g_enums, n * ESZ_ENUMINFO + OFF_EI_DECL_LINE, signedLittleEndianField(8))

fn si_name(n: int) -> int:
    return decodeField(g_structs, n * ESZ_STRUCTINFO + OFF_SI_NAME, signedLittleEndianField(8))
fn si_field_count(n: int) -> int:
    return decodeField(g_structs, n * ESZ_STRUCTINFO + OFF_SI_FIELD_COUNT, signedLittleEndianField(8))
fn si_generic_count(n: int) -> int:
    return decodeField(g_structs, n * ESZ_STRUCTINFO + OFF_SI_GENERIC_COUNT, signedLittleEndianField(8))
// Struct field side tables. OFF_SI_FIELD_BASE is the starting row and
// OFF_SI_FIELD_COUNT is the true count. Three flat tables are addressed by record
// base + field index. si_commit_fields advances g_si_f_used, reserving the whole
// field range so records do not overlap.
fn grow_si_fields(needed: int):
    if needed <= g_si_f_cap:
        return
    nc: mut = g_si_f_cap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    nb := alloc(nc * 8)
    byteCopy(g_si_f_names, 0, nb, 0, g_si_f_cap * 8)
    g_si_f_names = nb
    tb := alloc(nc * 8)
    byteCopy(g_si_f_types, 0, tb, 0, g_si_f_cap * 8)
    g_si_f_types = tb
    ob := alloc(nc * 8)
    byteCopy(g_si_f_nodes, 0, ob, 0, g_si_f_cap * 8)
    g_si_f_nodes = ob
    pb := alloc(nc * 8)
    byteCopy(g_si_f_pub, 0, pb, 0, g_si_f_cap * 8)
    g_si_f_pub = pb
    wb := alloc(nc * 8)
    byteCopy(g_si_f_witness, 0, wb, 0, g_si_f_cap * 8)
    g_si_f_witness = wb
    g_si_f_cap = nc
fn si_field_base(n: int) -> int:
    return decodeField(g_structs, n * ESZ_STRUCTINFO + OFF_SI_FIELD_BASE, signedLittleEndianField(8))
fn si_set_field_base(n: int, v: int):
    encodeField(g_structs, n * ESZ_STRUCTINFO + OFF_SI_FIELD_BASE, v, littleEndianField(8))
// Commit the field range, advancing the high-water mark to base + count. parser and
// the ccr_io loader share this.
fn si_commit_fields(n: int, fc: int):
    b := si_field_base(n)
    if b < 0:
        return
    if fc < 0:
        return
    if b + fc > g_si_f_used:
        g_si_f_used = b + fc
// Read guard. fi outside [0, count) returns -1 without touching memory; an in-range
// read returns the side-table value.
fn si_field_row(n: int, fi: int) -> int:
    if fi < 0:
        return -1
    if fi >= si_field_count(n):
        return -1
    b := si_field_base(n)
    if b < 0:
        return -1
    return b + fi
fn si_field_name(n: int, fi: int) -> int:
    r := si_field_row(n, fi)
    if r < 0:
        return -1
    return decodeField(g_si_f_names, r * 8, signedLittleEndianField(8))
fn si_field_type(n: int, fi: int) -> int:
    r := si_field_row(n, fi)
    if r < 0:
        return -1
    return decodeField(g_si_f_types, r * 8, signedLittleEndianField(8))
fn si_field_type_node(n: int, fi: int) -> int:
    r := si_field_row(n, fi)
    if r < 0:
        return -1
    return decodeField(g_si_f_nodes, r * 8, signedLittleEndianField(8))
fn si_field_pub(n: int, fi: int) -> int:
    r := si_field_row(n, fi)
    if r < 0:
        return 0
    return decodeField(g_si_f_pub, r * 8, signedLittleEndianField(8))
fn si_field_witness(n: int, fi: int) -> int:
    r := si_field_row(n, fi)
    if r < 0:
        return 0
    return decodeField(g_si_f_witness, r * 8, signedLittleEndianField(8))
fn si_set_field_witness(n: int, fi: int, v: int):
    b := si_field_base(n)
    if b < 0 || fi < 0:
        return
    grow_si_fields(b + fi + 1)
    encodeField(g_si_f_witness, (b + fi) * 8, v, littleEndianField(8))
// Declared layout alignment for a struct row (0 = default packed layout).
fn si_layout_align(n: int) -> int:
    if n < 0 || n >= g_struct_cap:
        return 0
    return decodeField(g_si_layout_align, n * 8, signedLittleEndianField(8))
fn si_set_layout_align(n: int, v: int):
    if n < 0 || n >= g_struct_cap:
        return
    encodeField(g_si_layout_align, n * 8, v, littleEndianField(8))
// Inferred type row of an AST node (0 = no entry). Only expression roots whose
// type must survive into IR generation are recorded.
fn ast_ti_get(n: int) -> int:
    if n < 0 || n >= g_ast_cap:
        return 0
    return decodeField(g_ast_ti, n * 8, signedLittleEndianField(8))
fn ast_ti_set(n: int, ti: int):
    if n < 0:
        return
    grow_ast(n + 1)
    encodeField(g_ast_ti, n * 8, ti, littleEndianField(8))
fn si_set_field_pub(n: int, fi: int, v: int):
    if fi < 0:
        return
    b := si_field_base(n)
    if b < 0:
        return
    grow_si_fields(b + fi + 1)
    encodeField(g_si_f_pub, (b + fi) * 8, v, littleEndianField(8))
fn si_generic_name(n: int, gi: int) -> int:
    return decodeField(g_structs, n*ESZ_STRUCTINFO + OFF_SI_GENERIC_NAMES + gi*8, signedLittleEndianField(8))

// EnumInfo helpers
fn ei_name(n: int) -> int:
    return decodeField(g_enums, n * ESZ_ENUMINFO + OFF_EI_NAME, signedLittleEndianField(8))
fn ei_variant_count(n: int) -> int:
    return decodeField(g_enums, n * ESZ_ENUMINFO + OFF_EI_VARIANT_COUNT, signedLittleEndianField(8))
fn ei_generic_count(n: int) -> int:
    return decodeField(g_enums, n * ESZ_ENUMINFO + OFF_EI_GENERIC_COUNT, signedLittleEndianField(8))
fn ei_generic_name(n: int, gi: int) -> int:
    return decodeField(g_enums, n*ESZ_ENUMINFO + OFF_EI_GENERIC_NAMES + gi*8, signedLittleEndianField(8))
// Read guard: out-of-range reads return -1 for names, type codes, and type nodes,
// and 0 for counts. They never read the neighboring record.
// Enum variant side tables, the same shape as struct fields.
fn grow_ei_variants(needed: int):
    if needed <= g_ei_v_cap:
        return
    nc: mut = g_ei_v_cap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    a := alloc(nc * 8)
    byteCopy(g_ei_v_names, 0, a, 0, g_ei_v_cap * 8)
    g_ei_v_names = a
    b := alloc(nc * 8)
    byteCopy(g_ei_v_tbase, 0, b, 0, g_ei_v_cap * 8)
    g_ei_v_tbase = b
    c := alloc(nc * 8)
    byteCopy(g_ei_v_tcount, 0, c, 0, g_ei_v_cap * 8)
    g_ei_v_tcount = c
    z: mut = g_ei_v_cap
    loop:
        if z >= nc:
            break
        encodeField(b, z * 8, -1, littleEndianField(8))
        z = z + 1
    // tbase 新槽 = -1 哨兵
    g_ei_v_cap = nc
fn grow_ei_vtypes(needed: int):
    if needed <= g_ei_vt_cap:
        return
    nc: mut = g_ei_vt_cap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    a := alloc(nc * 8)
    byteCopy(g_ei_vt_types, 0, a, 0, g_ei_vt_cap * 8)
    g_ei_vt_types = a
    b := alloc(nc * 8)
    byteCopy(g_ei_vt_nodes, 0, b, 0, g_ei_vt_cap * 8)
    g_ei_vt_nodes = b
    g_ei_vt_cap = nc
fn ei_variant_base(n: int) -> int:
    return decodeField(g_enums, n * ESZ_ENUMINFO + OFF_EI_VARIANTS, signedLittleEndianField(8))
fn ei_set_variant_base(n: int, v: int):
    encodeField(g_enums, n * ESZ_ENUMINFO + OFF_EI_VARIANTS, v, littleEndianField(8))
fn ei_commit_variants(n: int, vc: int):
    b := ei_variant_base(n)
    if b < 0:
        return
    if vc < 0:
        return
    if b + vc > g_ei_v_used:
        g_ei_v_used = b + vc
fn ei_variant_row(n: int, vi: int) -> int:
    if vi < 0:
        return -1
    if vi >= ei_variant_count(n):
        return -1
    b := ei_variant_base(n)
    if b < 0:
        return -1
    return b + vi
fn ei_variant_name(n: int, vi: int) -> int:
    r := ei_variant_row(n, vi)
    if r < 0:
        return -1
    return decodeField(g_ei_v_names, r * 8, signedLittleEndianField(8))
fn ei_variant_type_count(n: int, vi: int) -> int:
    r := ei_variant_row(n, vi)
    if r < 0:
        return 0
    return decodeField(g_ei_v_tcount, r * 8, signedLittleEndianField(8))
fn ei_variant_type(n: int, vi: int, ti: int) -> int:
    r := ei_variant_row(n, vi)
    if r < 0:
        return -1
    if ti < 0 || ti >= decodeField(g_ei_v_tcount, r * 8, signedLittleEndianField(8)):
        return -1
    tb := decodeField(g_ei_v_tbase, r * 8, signedLittleEndianField(8))
    if tb < 0:
        return -1
    return decodeField(g_ei_vt_types, (tb + ti) * 8, signedLittleEndianField(8))
// Type node of payload ti, or -1/0 when there is no information. The .ccr does not
// store this column, so a loader read returns 0. Consumers must bound ti by
// type_count and must not interpret 0 as node 0.
fn ei_variant_type_node(n: int, vi: int, ti: int) -> int:
    r := ei_variant_row(n, vi)
    if r < 0:
        return -1
    if ti < 0 || ti >= decodeField(g_ei_v_tcount, r * 8, signedLittleEndianField(8)):
        return -1
    tb := decodeField(g_ei_v_tbase, r * 8, signedLittleEndianField(8))
    if tb < 0:
        return -1
    return decodeField(g_ei_vt_nodes, (tb + ti) * 8, signedLittleEndianField(8))

// Guarded enum and struct accessors.
// Field and variant storage now lives in side tables. The setters below are the
// only write points and all parser writes go through them, so a future call site
// cannot write out of bounds. Read accessors return -1 for names and nodes and 0
// for counts when out of range. User-facing rejection is parser P022/P023; this
// layer only guarantees memory safety.
// Count slots are not guarded: the true count is needed for diagnostics, and an
// over-limit declaration is rejected by the parser.
fn ei_set_variant_name(n: int, vi: int, v: int):
    if vi < 0:
        return
    b := ei_variant_base(n)
    if b < 0:
        return
    grow_ei_variants(b + vi + 1)
    if b + vi + 1 > g_ei_v_used:
        g_ei_v_used = b + vi + 1
    encodeField(g_ei_v_names, (b + vi) * 8, v, littleEndianField(8))
// Payload bases are allocated lazily: the first payload write reserves from the high-water mark.

fn ei_variant_tbase_ensure(n: int, vi: int) -> int:
    b := ei_variant_base(n)
    if b < 0:
        return -1
    grow_ei_variants(b + vi + 1)
    r := b + vi
    tb: mut = decodeField(g_ei_v_tbase, r * 8, signedLittleEndianField(8))
    if tb < 0:
        tb = g_ei_vt_used
        encodeField(g_ei_v_tbase, r * 8, tb, littleEndianField(8))
    return tb
fn ei_set_variant_type(n: int, vi: int, ti: int, v: int):
    if vi < 0 || ti < 0:
        return
    tb := ei_variant_tbase_ensure(n, vi)
    if tb < 0:
        return
    grow_ei_vtypes(tb + ti + 1)
    encodeField(g_ei_vt_types, (tb + ti) * 8, v, littleEndianField(8))
    if tb + ti + 1 > g_ei_vt_used:
        g_ei_vt_used = tb + ti + 1
fn ei_set_variant_type_count(n: int, vi: int, v: int):
    if vi < 0:
        return
    b := ei_variant_base(n)
    if b < 0:
        return
    grow_ei_variants(b + vi + 1)
    encodeField(g_ei_v_tcount, (b + vi) * 8, v, littleEndianField(8))
    if v > 0:
        tb := ei_variant_tbase_ensure(n, vi)   // 申报区间整体占位（未写槽亦不与他人重叠）
        if tb >= 0 && tb + v > g_ei_vt_used:
            g_ei_vt_used = tb + v
fn ei_set_variant_type_node(n: int, vi: int, ti: int, v: int):
    if vi < 0 || ti < 0:
        return
    tb := ei_variant_tbase_ensure(n, vi)
    if tb < 0:
        return
    grow_ei_vtypes(tb + ti + 1)
    encodeField(g_ei_vt_nodes, (tb + ti) * 8, v, littleEndianField(8))
    if tb + ti + 1 > g_ei_vt_used:
        g_ei_vt_used = tb + ti + 1
fn si_set_field_name(n: int, fi: int, v: int):
    if fi < 0:
        return
    b := si_field_base(n)
    if b < 0:
        return
    grow_si_fields(b + fi + 1)
    if b + fi + 1 > g_si_f_used:
        g_si_f_used = b + fi + 1
    encodeField(g_si_f_names, (b + fi) * 8, v, littleEndianField(8))
fn si_set_field_type(n: int, fi: int, v: int):
    if fi < 0:
        return
    b := si_field_base(n)
    if b < 0:
        return
    grow_si_fields(b + fi + 1)
    if b + fi + 1 > g_si_f_used:
        g_si_f_used = b + fi + 1
    encodeField(g_si_f_types, (b + fi) * 8, v, littleEndianField(8))
fn si_set_field_type_node(n: int, fi: int, v: int):
    if fi < 0:
        return
    b := si_field_base(n)
    if b < 0:
        return
    grow_si_fields(b + fi + 1)
    if b + fi + 1 > g_si_f_used:
        g_si_f_used = b + fi + 1
    encodeField(g_si_f_nodes, (b + fi) * 8, v, littleEndianField(8))

// ============================================================
// String table helpers (dynamic byte buffer)
// ============================================================
// Bitwise AND for the hash bucket masks. V6 has no bitwise operator; this keeps
// the exact bucket mapping the tables were built with.
fn bitAnd(a: int, b: int) -> int:
    #check(a >= 0)
    #check(b >= 0)
    left: mut = a
    right: mut = b
    result: mut = 0
    place: mut = 1
    while left > 0 && right > 0:
        if left % 2 == 1 && right % 2 == 1:
            result = result + place
        left = left / 2
        right = right / 2
        place = place * 2
    return result

fn str_hash(s: string) -> int:
    h: mut = 5381
    i: mut = 0
    loop:
        c := byteLoad(s, i)
        if c == 0:
            break
        h = h * 33 + c
        i = i + 1
    return h

// Hash arbitrary bytes (for function body content fingerprinting).
// Uses a multiplicative hash similar to str_hash but with FNV-inspired
// constants for better distribution over byte ranges.
fn hash_bytes(data: string, len: int) -> int:
    h: mut = 2166136261  // FNV offset basis
    i: mut = 0
    loop:
        if i >= len:
            break
        h = h * 16777619  // FNV prime
        h = h + (byteLoad(data, i) % 256)
        i = i + 1
    return h

fn _grow_str_hash(ncap: int):
    // Allocate new table filled with -1, rehash all existing strings
    nb := alloc(ncap * 8)
    i: mut = 0
    loop:
        if i >= ncap:
            break
        encodeField(nb, i * 8, -1, littleEndianField(8))
        i = i + 1

    // Rehash all strings already in g_strs into new table
    si: mut = 0
    loop:
        if si >= g_str_count:
            break
        s := g_strs[si]
        h := str_hash(s)
        pos: mut = h % ncap
        if pos < 0:
            pos = -pos
        loop:
            if decodeField(nb, pos * 8, signedLittleEndianField(8)) < 0:
                encodeField(nb, pos * 8, si, littleEndianField(8))
                break
            pos = (pos + 1) % ncap
        si = si + 1
    g_str_hash = nb
    g_str_hash_cap = ncap

fn str_intern(s: string) -> int:
    // Lazy init hash table
    if g_str_hash_cap == 0:
        _grow_str_hash(64)

    // Hash lookup
    h := str_hash(s)
    cap := g_str_hash_cap
    pos: mut = h % cap
    if pos < 0:
        pos = -pos
    loop:
        si := decodeField(g_str_hash, pos * 8, signedLittleEndianField(8))
        if si < 0:
            break
        // Empty slot means not found.
        if streq(g_strs[si], s) != 0:
            return si
        pos = (pos + 1) % cap

    // Not found: insert. The sequence grows itself, and its element index is the
    // string id, so the count and the table cannot drift apart.
    g_strs = [...g_strs, s]
    g_str_count = sequenceCount(g_strs)

    // This is the only insertion path for interned strings, so every new string
    // created during generation enters the journal. See globals.cr.
    if g_cir_rec_on != 0:
        cir_rec_push(g_str_count - 1)

    // Insert into hash table (pos is the empty slot we found)
    encodeField(g_str_hash, pos * 8, g_str_count - 1, littleEndianField(8))

    // Auto-rehash if load > 70%
    if g_str_count * 10 > g_str_hash_cap * 7:
        _grow_str_hash(g_str_hash_cap * 2)
    return g_str_count - 1

// Append one journal entry. The only caller is str_intern's insertion path.
// It records the local id; cir_cache.cr resolves it to the string content when
// saving, because ids are not meaningful across processes.
fn cir_rec_push(si: int):
    if g_cir_rec_count >= g_cir_rec_cap:
        nc: mut = g_cir_rec_cap * 2
        if nc < 64:
            nc = 64
        nb := alloc(nc * 8)
        byteCopy(g_cir_rec_ids, 0, nb, 0, g_cir_rec_cap * 8)
        g_cir_rec_ids = nb
        g_cir_rec_cap = nc
    encodeField(g_cir_rec_ids, g_cir_rec_count * 8, si, littleEndianField(8))
    g_cir_rec_count = g_cir_rec_count + 1

fn istr_get(idx: int) -> string:
    if idx < 0 || idx >= g_str_count:
        return ""
    return g_strs[idx]

fn istr_len(idx: int) -> int:
    if idx < 0 || idx >= g_str_count:
        return 0
    return strlen(istr_get(idx))

fn str_load8(idx: int, ci: int) -> int:
    if idx < 0 || idx >= g_str_count:
        return 0
    return byteLoad(istr_get(idx), ci)

fn grow_gen_apply_data(needed: int):
    if needed < g_gen_apply_data_cap:
        return
    nc: mut = g_gen_apply_data_cap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    nb := alloc(nc * 8)
    byteCopy(g_gen_apply_data, 0, nb, 0, g_gen_apply_data_cap * 8)
    g_gen_apply_data = nb
    g_gen_apply_data_cap = nc
fn grow_df_nodes(needed: int):
    if needed < g_df_node_cap:
        return
    nc: mut = g_df_node_cap * 2
    if nc < 128:
        nc = 128
    if nc < needed:
        nc = needed + 128
    nb := alloc(nc * ESZ_DFNODE)
    byteCopy(g_df_nodes, 0, nb, 0, g_df_node_cap * ESZ_DFNODE)
    g_df_nodes = nb
    g_df_node_cap = nc
fn grow_df_node_region(needed: int):
    if needed < g_df_node_region_cap:
        return
    nc: mut = g_df_node_region_cap * 2
    if nc < 128:
        nc = 128
    if nc < needed:
        nc = needed + 128
    nb := alloc(nc * 8)
    byteCopy(g_df_node_region, 0, nb, 0, g_df_node_region_cap * 8)
    g_df_node_region = nb
    g_df_node_region_cap = nc
fn grow_df_edges(needed: int):
    if needed < g_df_edge_cap:
        return
    nc: mut = g_df_edge_cap * 2
    if nc < 128:
        nc = 128
    if nc < needed:
        nc = needed + 128
    nb := alloc(nc * ESZ_DFEDGE)
    byteCopy(g_df_edges, 0, nb, 0, g_df_edge_cap * ESZ_DFEDGE)
    g_df_edges = nb
    g_df_edge_cap = nc
fn grow_df_arrays(needed: int):
    if needed < g_df_cap:
        return
    nc: mut = g_df_cap * 2
    if nc < 128:
        nc = 128
    if nc < needed:
        nc = needed + 128
    sz := nc * 8
    n1 := alloc(sz)
    byteCopy(g_df_var_producer, 0, n1, 0, g_df_cap * 8)
    // Initialize producer slots to -1. Newly allocated memory is not guaranteed to
    // be zeroed, and a zero would mean node 0, creating ghost edges 0->X and a
    // self-loop. The new range is filled explicitly; the copied range keeps its
    // values. df_create_node overwrites producers for variables it defines.
    zi: mut = g_df_cap
    loop:
        if zi >= nc:
            break
        encodeField(n1, zi * 8, -1, littleEndianField(8))
        zi = zi + 1
    g_df_var_producer = n1
    n2 := alloc(sz)
    byteCopy(g_df_func_node_start, 0, n2, 0, g_df_cap * 8)
    g_df_func_node_start = n2
    n3 := alloc(sz)
    byteCopy(g_df_func_node_count, 0, n3, 0, g_df_cap * 8)
    g_df_func_node_count = n3
    // Per-function edge starts grow with g_df_cap. df_begin_func overwrites the
    // slot for each function, and readers only access it afterwards.
    n4 := alloc(sz)
    byteCopy(g_df_func_edge_start, 0, n4, 0, g_df_cap * 8)
    g_df_func_edge_start = n4
    g_df_cap = nc

fn grow_gen_map(needed: int):
    if needed < g_gen_map_cap:
        return
    nc: mut = g_gen_map_cap * 2
    if nc < 8:
        nc = 8
    if nc < needed:
        nc = needed + 8
    sz := nc * 8
    n1 := alloc(sz)
    byteCopy(g_gen_map_names, 0, n1, 0, g_gen_map_cap*8)
    g_gen_map_names = n1
    n2 := alloc(sz)
    byteCopy(g_gen_map_types, 0, n2, 0, g_gen_map_cap*8)
    g_gen_map_types = n2
    g_gen_map_cap = nc
fn grow_borrow_vars(needed: int):
    if needed < g_borrow_cap:
        return
    nc: mut = g_borrow_cap * 2
    if nc < 16:
        nc = 16
    if nc < needed:
        nc = needed + 16
    sz := nc * 8
    n1 := alloc(sz)
    byteCopy(g_borrow_vars, 0, n1, 0, g_borrow_cap*8)
    g_borrow_vars = n1
    n2 := alloc(sz)
    byteCopy(g_borrow_refs, 0, n2, 0, g_borrow_cap*8)
    g_borrow_refs = n2
    n3 := alloc(sz)
    byteCopy(g_borrow_muts, 0, n3, 0, g_borrow_cap*8)
    g_borrow_muts = n3
    g_borrow_cap = nc
fn grow_holder(needed: int):
    if needed < g_holder_cap:
        return
    nc: mut = g_holder_cap * 2
    if nc < 16:
        nc = 16
    if nc < needed:
        nc = needed + 16
    sz := nc * 8
    n1 := alloc(sz)
    byteCopy(g_holder_borrowers, 0, n1, 0, g_holder_cap*8)
    g_holder_borrowers = n1
    n2 := alloc(sz)
    byteCopy(g_holder_borrowed, 0, n2, 0, g_holder_cap*8)
    g_holder_borrowed = n2
    n3 := alloc(sz)
    byteCopy(g_holder_is_mut, 0, n3, 0, g_holder_cap*8)
    g_holder_is_mut = n3
    g_holder_cap = nc

fn grow_global_lets(needed: int):
    if needed < g_global_lets_cap:
        return
    nc: mut = g_global_lets_cap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    nb := alloc(nc * 8)
    byteCopy(g_global_lets, 0, nb, 0, g_global_lets_cap * 8)
    g_global_lets = nb
    g_global_lets_cap = nc

// Top-level `@comptime:` declaration list (M4 batch 2). The parser stores the
// body node; the checker executes it once after declaration collection.
fn grow_comptime_decls(needed: int):
    if needed < g_comptime_decl_cap:
        return
    nc: mut = g_comptime_decl_cap * 2
    if nc < 16:
        nc = 16
    if nc < needed:
        nc = needed + 16
    nb := alloc(nc * 8)
    byteCopy(g_comptime_decls, 0, nb, 0, g_comptime_decl_cap * 8)
    g_comptime_decls = nb
    g_comptime_decl_cap = nc

// Function label rows: (FuncInfo index, V6_LABELS node). Used by the M4
// execution-domain and syntax-extension registration passes.
fn grow_fn_labels(needed: int):
    if needed < g_fn_label_cap:
        return
    nc: mut = g_fn_label_cap * 2
    if nc < 16:
        nc = 16
    if nc < needed:
        nc = needed + 16
    nb := alloc(nc * 16)
    byteCopy(g_fn_labels, 0, nb, 0, g_fn_label_cap * 16)
    g_fn_labels = nb
    g_fn_label_cap = nc

fn grow_region_labels(needed: int):
    return
fn grow_region_stack(needed: int):
    if needed < g_region_stack_cap:
        return
    nc: mut = g_region_stack_cap * 2
    if nc < 16:
        nc = 16
    if nc < needed:
        nc = needed + 16
    nb := alloc(nc * 8)
    byteCopy(g_region_stack, 0, nb, 0, g_region_stack_cap * 8)
    g_region_stack = nb
    g_region_stack_cap = nc

fn grow_stmt_label_items(needed: int):
    if needed < g_stmt_label_cap:
        return
    nc: mut = g_stmt_label_cap * 2
    if nc < 16:
        nc = 16
    if nc < needed:
        nc = needed + 16
    nb := alloc(nc * 8)
    byteCopy(g_stmt_label_items, 0, nb, 0, g_stmt_label_cap * 8)
    g_stmt_label_items = nb
    g_stmt_label_cap = nc

fn grow_gen_impl_bits(needed: int):
    if g_gen_impl_alloc == 0:
        g_gen_impl_bits = alloc((g_func_count + 64) * 8)
        i: mut = 0
        loop:
            if i >= g_func_count + 64:
                break
            encodeField(g_gen_impl_bits, i * 8, 0, littleEndianField(8))
            i = i + 1
        g_gen_impl_alloc = 1

fn grow_gen_type_rows(needed: int):
    if needed < g_gen_type_cap:
        return
    nc: mut = g_gen_type_cap * 2
    if nc < 16:
        nc = 16
    if nc < needed:
        nc = needed + 16
    nb := alloc(nc * 16)
    byteCopy(g_gen_type_rows, 0, nb, 0, g_gen_type_cap * 16)
    g_gen_type_rows = nb
    g_gen_type_cap = nc

fn grow_gen_enum_is(needed: int):
    if needed < g_gen_enum_cap:
        return
    nc: mut = g_gen_enum_cap * 2
    if nc < 16:
        nc = 16
    if nc < needed:
        nc = needed + 16
    nb := alloc(nc * 8)
    byteCopy(g_gen_enum_is, 0, nb, 0, g_gen_enum_cap * 8)
    g_gen_enum_is = nb
    g_gen_enum_cap = nc

fn grow_import_edges(needed: int):
    if needed < g_import_edge_cap:
        return
    nc: mut = g_import_edge_cap * 2
    if nc < 16:
        nc = 16
    if nc < needed:
        nc = needed + 16
    nf := alloc(nc * 8)
    nt := alloc(nc * 8)
    byteCopy(g_import_from_sm, 0, nf, 0, g_import_edge_cap * 8)
    byteCopy(g_import_to_sm, 0, nt, 0, g_import_edge_cap * 8)
    g_import_from_sm = nf
    g_import_to_sm = nt
    g_import_edge_cap = nc

fn grow_gen_fis(needed: int):
    if needed < g_gen_fn_cap:
        return
    nc: mut = g_gen_fn_cap * 2
    if nc < 16:
        nc = 16
    if nc < needed:
        nc = needed + 16
    nb := alloc(nc * 8)
    byteCopy(g_gen_fn_fis, 0, nb, 0, g_gen_fn_cap * 8)
    g_gen_fn_fis = nb
    g_gen_fn_cap = nc

fn grow_gen_active(needed: int):
    if needed < g_gen_fn_active_cap:
        return
    nc: mut = g_gen_fn_active_cap * 2
    if nc < 16:
        nc = 16
    if nc < needed:
        nc = needed + 16
    nb := alloc(nc * 8)
    byteCopy(g_gen_fn_active, 0, nb, 0, g_gen_fn_active_cap * 8)
    g_gen_fn_active = nb
    g_gen_fn_active_cap = nc

fn grow_sx_rules(needed: int):
    if needed < g_sx_rule_cap:
        return
    nc: mut = g_sx_rule_cap * 2
    if nc < 8:
        nc = 8
    if nc < needed:
        nc = needed + 8
    nb := alloc(nc * 9 * 8)
    byteCopy(g_sx_rules, 0, nb, 0, g_sx_rule_cap * 9 * 8)
    g_sx_rules = nb
    g_sx_rule_cap = nc

fn grow_sx_pats(needed: int):
    if needed < g_sx_pat_cap:
        return
    nc: mut = g_sx_pat_cap * 2
    if nc < 16:
        nc = 16
    if nc < needed:
        nc = needed + 16
    nk := alloc(nc * 8)
    nv := alloc(nc * 8)
    byteCopy(g_sx_pat_kind, 0, nk, 0, g_sx_pat_cap * 8)
    byteCopy(g_sx_pat_val, 0, nv, 0, g_sx_pat_cap * 8)
    g_sx_pat_kind = nk
    g_sx_pat_val = nv
    g_sx_pat_cap = nc

fn grow_type_aliases(needed: int):
    if needed < g_type_alias_cap:
        return
    nc: mut = g_type_alias_cap * 2
    if nc < 32:
        nc = 32
    if nc < needed:
        nc = needed + 32
    nb := alloc(nc * ESZ_TYPE_ALIAS)
    byteCopy(g_type_aliases, 0, nb, 0, g_type_alias_cap * ESZ_TYPE_ALIAS)
    g_type_aliases = nb
    g_type_alias_cap = nc
fn grow_scope_bounds(needed: int):
    if needed < g_scope_bounds_cap:
        return
    nc: mut = g_scope_bounds_cap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    nb := alloc(nc * 8)
    byteCopy(g_scope_bounds, 0, nb, 0, g_scope_bounds_cap * 8)
    g_scope_bounds = nb
    g_scope_bounds_cap = nc
fn grow_methods(needed: int):
    return
fn grow_decl_map(needed: int):
    if needed < g_decl_map_cap:
        return
    nc: mut = g_decl_map_cap * 2
    if nc < 32:
        nc = 32
    if nc < needed:
        nc = needed + 32
    nb := alloc(nc * 40)
    byteCopy(g_decl_map, 0, nb, 0, g_decl_map_cap * 40)
    g_decl_map = nb
    g_decl_map_cap = nc

fn grow_borrow_markers(needed: int):
    if needed < g_borrow_scope_markers_cap:
        return
    nc: mut = g_borrow_scope_markers_cap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    nb := alloc(nc * 8)
    byteCopy(g_borrow_scope_markers, 0, nb, 0, g_borrow_scope_markers_cap * 8)
    g_borrow_scope_markers = nb
    g_borrow_scope_markers_cap = nc

fn istr_eq(idx: int, lit: string) -> int:
    if idx < 0 || idx >= g_str_count:
        return 0
    if streq(istr_get(idx), lit) != 0:
        return 1
    return 0

fn grow_so_side(needed: int):
    if needed < g_so_side_cap:
        return
    nc: mut = g_so_side_cap * 2
    if nc < 32:
        nc = 32
    if nc < needed:
        nc = needed + 32
    sz := nc * 8
    while sequenceCount(g_so_side_name) < nc:
        g_so_side_name = [...g_so_side_name, ""]
    n2 := alloc(sz)
    byteCopy(g_so_side_tags, 0, n2, 0, g_so_side_cap*8)
    g_so_side_tags = n2
    n3 := alloc(sz)
    byteCopy(g_so_side_type, 0, n3, 0, g_so_side_cap*8)
    g_so_side_type = n3
    g_so_side_cap = nc

// Spec annotation side table. It grows dynamically with no fixed limit.
fn grow_spec_side(needed: int):
    if needed < g_spec_cap:
        return
    nc: mut = g_spec_cap * 2
    if nc < 16:
        nc = 16
    if nc < needed:
        nc = needed + 16
    sz := nc * 8
    n1 := alloc(sz)
    byteCopy(g_spec_fn, 0, n1, 0, g_spec_cap*8)
    g_spec_fn = n1
    n6 := alloc(sz)
    byteCopy(g_spec_fnode, 0, n6, 0, g_spec_cap*8)
    g_spec_fnode = n6
    n7 := alloc(sz)
    byteCopy(g_spec_status, 0, n7, 0, g_spec_cap*8)
    g_spec_status = n7
    n2 := alloc(sz)
    byteCopy(g_spec_kind, 0, n2, 0, g_spec_cap*8)
    g_spec_kind = n2
    n3 := alloc(sz)
    byteCopy(g_spec_expr, 0, n3, 0, g_spec_cap*8)
    g_spec_expr = n3
    n4 := alloc(sz)
    byteCopy(g_spec_line, 0, n4, 0, g_spec_cap*8)
    g_spec_line = n4
    n5 := alloc(sz)
    byteCopy(g_spec_col, 0, n5, 0, g_spec_cap*8)
    g_spec_col = n5
    n8 := alloc(sz)
    byteCopy(g_spec_site_line, 0, n8, 0, g_spec_cap*8)
    g_spec_site_line = n8
    n9 := alloc(sz)
    byteCopy(g_spec_site_col, 0, n9, 0, g_spec_cap*8)
    g_spec_site_col = n9
    n10 := alloc(sz)
    byteCopy(g_spec_callsite, 0, n10, 0, g_spec_cap*8)
    g_spec_callsite = n10
    n11 := alloc(sz)
    byteCopy(g_spec_path, 0, n11, 0, g_spec_cap*8)
    g_spec_path = n11
    n12 := alloc(sz)
    byteCopy(g_spec_loop_var, 0, n12, 0, g_spec_cap*8)
    g_spec_loop_var = n12
    n13 := alloc(sz)
    byteCopy(g_spec_cases, 0, n13, 0, g_spec_cap*8)
    g_spec_cases = n13
    n14 := alloc(sz)
    byteCopy(g_spec_simp, 0, n14, 0, g_spec_cap*8)
    g_spec_simp = n14
    g_spec_cap = nc

// Append one annotation record. This is the only write point; records are in source order.
// site_line/site_col identify the enclosing loop for invariant/variant rows and
// are 0 for function-level #check/#ensure rows.
fn spec_add(fn_ni: int, kind: int, expr: int, line: int, col: int, site_line: int, site_col: int):
    grow_spec_side(g_spec_count + 1)
    i := g_spec_count
    encodeField(g_spec_fn, i * 8, fn_ni, littleEndianField(8))
    encodeField(g_spec_fnode, i * 8, -1, littleEndianField(8))   // 由 parser 在 EXPR_FN 分配后回填（spec_set_fnode）
    encodeField(g_spec_status, i * 8, SPEC_ST_YELLOW, littleEndianField(8))
    encodeField(g_spec_kind, i * 8, kind, littleEndianField(8))
    encodeField(g_spec_expr, i * 8, expr, littleEndianField(8))
    encodeField(g_spec_line, i * 8, line, littleEndianField(8))
    encodeField(g_spec_col, i * 8, col, littleEndianField(8))
    encodeField(g_spec_site_line, i * 8, site_line, littleEndianField(8))
    encodeField(g_spec_site_col, i * 8, site_col, littleEndianField(8))
    encodeField(g_spec_callsite, i * 8, 0, littleEndianField(8))
    encodeField(g_spec_path, i * 8, 0, littleEndianField(8))
    encodeField(g_spec_loop_var, i * 8, -1, littleEndianField(8))
    encodeField(g_spec_cases, i * 8, 0, littleEndianField(8))
    encodeField(g_spec_simp, i * 8, 0, littleEndianField(8))
    g_spec_count = i + 1

// Guarded read accessors: out-of-range indexes return the sentinel and never read a neighboring record.
fn spec_fn(i: int) -> int:
    if i < 0 || i >= g_spec_count:
        return -1
    return decodeField(g_spec_fn, i * 8, signedLittleEndianField(8))
fn spec_fnode(i: int) -> int:
    if i < 0 || i >= g_spec_count:
        return -1
    return decodeField(g_spec_fnode, i * 8, signedLittleEndianField(8))
fn spec_status(i: int) -> int:
    if i < 0 || i >= g_spec_count:
        return -1
    return decodeField(g_spec_status, i * 8, signedLittleEndianField(8))
// Status write: red is sticky. A later green must not erase a hard error.
fn spec_set_status(i: int, st: int):
    if i < 0 || i >= g_spec_count:
        return
    cur := decodeField(g_spec_status, i * 8, signedLittleEndianField(8))
    if cur == SPEC_ST_RED:
        return
    encodeField(g_spec_status, i * 8, st, littleEndianField(8))
fn spec_set_fnode(i: int, v: int):
    if i < 0 || i >= g_spec_count:
        return
    encodeField(g_spec_fnode, i * 8, v, littleEndianField(8))
fn spec_kind(i: int) -> int:
    if i < 0 || i >= g_spec_count:
        return -1
    return decodeField(g_spec_kind, i * 8, signedLittleEndianField(8))
fn spec_expr(i: int) -> int:
    if i < 0 || i >= g_spec_count:
        return -1
    return decodeField(g_spec_expr, i * 8, signedLittleEndianField(8))
fn spec_line(i: int) -> int:
    if i < 0 || i >= g_spec_count:
        return -1
    return decodeField(g_spec_line, i * 8, signedLittleEndianField(8))
fn spec_col(i: int) -> int:
    if i < 0 || i >= g_spec_count:
        return -1
    return decodeField(g_spec_col, i * 8, signedLittleEndianField(8))
fn spec_site_line(i: int) -> int:
    if i < 0 || i >= g_spec_count:
        return 0
    return decodeField(g_spec_site_line, i * 8, signedLittleEndianField(8))
fn spec_site_col(i: int) -> int:
    if i < 0 || i >= g_spec_count:
        return 0
    return decodeField(g_spec_site_col, i * 8, signedLittleEndianField(8))
fn spec_callsite(i: int) -> int:
    if i < 0 || i >= g_spec_count:
        return 0
    return decodeField(g_spec_callsite, i * 8, signedLittleEndianField(8))
fn spec_set_callsite(i: int, v: int):
    if i < 0 || i >= g_spec_count:
        return
    encodeField(g_spec_callsite, i * 8, v, littleEndianField(8))
fn spec_path(i: int) -> int:
    if i < 0 || i >= g_spec_count:
        return 0
    return decodeField(g_spec_path, i * 8, signedLittleEndianField(8))
fn spec_set_path(i: int, v: int):
    if i < 0 || i >= g_spec_count:
        return
    encodeField(g_spec_path, i * 8, v, littleEndianField(8))
fn spec_loop_var(i: int) -> int:
    if i < 0 || i >= g_spec_count:
        return -1
    return decodeField(g_spec_loop_var, i * 8, signedLittleEndianField(8))
fn spec_set_loop_var(i: int, v: int):
    if i < 0 || i >= g_spec_count:
        return
    encodeField(g_spec_loop_var, i * 8, v, littleEndianField(8))
fn spec_cases(i: int) -> int:
    if i < 0 || i >= g_spec_count:
        return 0
    return decodeField(g_spec_cases, i * 8, signedLittleEndianField(8))
fn spec_set_cases(i: int, v: int):
    if i < 0 || i >= g_spec_count:
        return
    encodeField(g_spec_cases, i * 8, v, littleEndianField(8))
fn spec_simp(i: int) -> int:
    if i < 0 || i >= g_spec_count:
        return 0
    return decodeField(g_spec_simp, i * 8, signedLittleEndianField(8))
fn spec_set_simp(i: int, v: int):
    if i < 0 || i >= g_spec_count:
        return
    encodeField(g_spec_simp, i * 8, v, littleEndianField(8))
fn spec_set_expr(i: int, v: int):
    if i < 0 || i >= g_spec_count:
        return
    encodeField(g_spec_expr, i * 8, v, littleEndianField(8))
fn spec_set_line(i: int, v: int):
    if i < 0 || i >= g_spec_count:
        return
    encodeField(g_spec_line, i * 8, v, littleEndianField(8))
fn spec_set_col(i: int, v: int):
    if i < 0 || i >= g_spec_count:
        return
    encodeField(g_spec_col, i * 8, v, littleEndianField(8))

// ── Proof tactic side table ──
fn grow_tac_side(needed: int):
    if needed < g_tac_cap:
        return
    nc: mut = g_tac_cap * 2
    if nc < 16:
        nc = 16
    if nc < needed:
        nc = needed + 16
    sz := nc * 8
    n1 := alloc(sz)
    byteCopy(g_tac_fnode, 0, n1, 0, g_tac_cap * 8)
    g_tac_fnode = n1
    n2 := alloc(sz)
    byteCopy(g_tac_kind, 0, n2, 0, g_tac_cap * 8)
    g_tac_kind = n2
    n3 := alloc(sz)
    byteCopy(g_tac_name, 0, n3, 0, g_tac_cap * 8)
    g_tac_name = n3
    n4 := alloc(sz)
    byteCopy(g_tac_arg, 0, n4, 0, g_tac_cap * 8)
    g_tac_arg = n4
    n5 := alloc(sz)
    byteCopy(g_tac_line, 0, n5, 0, g_tac_cap * 8)
    g_tac_line = n5
    n6 := alloc(sz)
    byteCopy(g_tac_col, 0, n6, 0, g_tac_cap * 8)
    g_tac_col = n6
    g_tac_cap = nc

fn tac_add(kind: int, name_ni: int, arg_ni: int, line: int, col: int):
    grow_tac_side(g_tac_count + 1)
    i := g_tac_count
    encodeField(g_tac_fnode, i * 8, -1, littleEndianField(8))
    encodeField(g_tac_kind, i * 8, kind, littleEndianField(8))
    encodeField(g_tac_name, i * 8, name_ni, littleEndianField(8))
    encodeField(g_tac_arg, i * 8, arg_ni, littleEndianField(8))
    encodeField(g_tac_line, i * 8, line, littleEndianField(8))
    encodeField(g_tac_col, i * 8, col, littleEndianField(8))
    g_tac_count = i + 1

fn tac_fnode(i: int) -> int:
    if i < 0 || i >= g_tac_count:
        return -1
    return decodeField(g_tac_fnode, i * 8, signedLittleEndianField(8))
fn tac_set_fnode(i: int, v: int):
    if i < 0 || i >= g_tac_count:
        return
    encodeField(g_tac_fnode, i * 8, v, littleEndianField(8))
fn tac_kind(i: int) -> int:
    if i < 0 || i >= g_tac_count:
        return 0
    return decodeField(g_tac_kind, i * 8, signedLittleEndianField(8))
fn tac_name(i: int) -> int:
    if i < 0 || i >= g_tac_count:
        return -1
    return decodeField(g_tac_name, i * 8, signedLittleEndianField(8))
fn tac_arg(i: int) -> int:
    if i < 0 || i >= g_tac_count:
        return -1
    return decodeField(g_tac_arg, i * 8, signedLittleEndianField(8))
fn tac_line(i: int) -> int:
    if i < 0 || i >= g_tac_count:
        return 0
    return decodeField(g_tac_line, i * 8, signedLittleEndianField(8))
fn tac_col(i: int) -> int:
    if i < 0 || i >= g_tac_count:
        return 0
    return decodeField(g_tac_col, i * 8, signedLittleEndianField(8))

fn grow_pending(needed: int):
    if needed < g_pending_cap:
        return
    nc: mut = g_pending_cap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    nb := alloc(nc * 8)
    byteCopy(g_pending_pos, 0, nb, 0, g_pending_cap * 8)
    g_pending_pos = nb
    nb2 := alloc(nc * 8)
    byteCopy(g_pending_label, 0, nb2, 0, g_pending_cap * 8)
    g_pending_label = nb2
    nb3 := alloc(nc * 8)
    byteCopy(g_pending_next, 0, nb3, 0, g_pending_cap * 8)
    g_pending_next = nb3
    g_pending_cap = nc

fn grow_pending_head(needed: int):
    if needed < g_pending_head_cap:
        return
    nc: mut = g_pending_head_cap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    nb := alloc(nc * 8)
    byteCopy(g_pending_head, 0, nb, 0, g_pending_head_cap * 8)
    i: mut = g_pending_head_cap
    loop:
        if i >= nc:
            break
        encodeField(nb, i * 8, -1, littleEndianField(8))
        i = i + 1
    g_pending_head = nb
    g_pending_head_cap = nc
fn grow_opt_meta(needed: int):
    if needed <= g_opt_meta_cap:
        return
    nc: mut = g_opt_meta_cap * 2
    if nc < 16:
        nc = 16
    if nc < needed:
        nc = needed + 16
    nb := alloc(nc * OPT_META_STRIDE)
    byteCopy(g_opt_meta, 0, nb, 0, g_opt_meta_count * OPT_META_STRIDE)
    g_opt_meta = nb
    g_opt_meta_cap = nc
fn grow_ir_local_scopes(needed: int):
    if needed < g_ir_local_scopes_cap:
        return
    nc: mut = g_ir_local_scopes_cap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    nb := alloc(nc * 8)
    byteCopy(g_ir_local_scopes, 0, nb, 0, g_ir_local_scopes_cap * 8)
    g_ir_local_scopes = nb
    g_ir_local_scopes_cap = nc

fn grow_ir_loop_stacks(needed: int):
    if needed < g_ir_loop_stacks_cap:
        return
    nc: mut = g_ir_loop_stacks_cap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    n1 := alloc(nc * 8)
    byteCopy(g_ir_loop_header, 0, n1, 0, g_ir_loop_stacks_cap * 8)
    g_ir_loop_header = n1
    n2 := alloc(nc * 8)
    byteCopy(g_ir_loop_exit, 0, n2, 0, g_ir_loop_stacks_cap * 8)
    g_ir_loop_exit = n2
    g_ir_loop_stacks_cap = nc

fn grow_label_poses(needed: int):
    if needed < g_label_cap:
        return
    nc: mut = g_label_cap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    nb := alloc(nc * 8)
    byteCopy(g_label_poses, 0, nb, 0, g_label_cap * 8)
    g_label_poses = nb
    g_label_cap = nc

// ============================================================
// Grow functions for newly-converted arrays
// ============================================================

// Diag struct: code(8) + msg(8) + line(8) + col(8) + file_id(8) = 40 bytes
fn grow_diags(needed: int):
    return
// FileEntry: fileid_ni(8) + path(8) + SourceManager id(8) = 24 bytes
fn grow_files(needed: int):
    return
fn grow_import_sms(needed: int):
    if needed < g_import_cap:
        return
    nc: mut = g_import_cap * 2
    if nc < 16:
        nc = 16
    if nc < needed:
        nc = needed + 16
    nb := alloc(nc * 8)
    byteCopy(g_import_sm, 0, nb, 0, g_import_cap * 8)
    g_import_sm = nb
    g_import_cap = nc

// ModEntry: alias_ni(8) + fileid_ni(8) + path(8) = 24 bytes
fn grow_mods(needed: int):
    return
fn grow_mod_funcs(needed: int):
    if needed < g_mod_func_cap:
        return
    nc: mut = g_mod_func_cap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    sz := nc * 8
    n1 := alloc(sz)
    byteCopy(g_mod_func_fileids, 0, n1, 0, g_mod_func_cap * 8)
    g_mod_func_fileids = n1
    n2 := alloc(sz)
    byteCopy(g_mod_func_names, 0, n2, 0, g_mod_func_cap * 8)
    g_mod_func_names = n2
    n3 := alloc(sz)
    byteCopy(g_mod_func_tis, 0, n3, 0, g_mod_func_cap * 8)
    g_mod_func_tis = n3
    g_mod_func_cap = nc

// g_mod_path_names: int array, 8 bytes per element
fn grow_mod_paths(needed: int):
    if needed < g_mod_path_cap:
        return
    nc: mut = g_mod_path_cap * 2
    if nc < 32:
        nc = 32
    if nc < needed:
        nc = needed + 32
    nb := alloc(nc * 8)
    byteCopy(g_mod_path_names, 0, nb, 0, g_mod_path_cap * 8)
    g_mod_path_names = nb
    g_mod_path_cap = nc

// impl-for: pairs of (interface_ni, type_ni), 16 bytes per pair
fn grow_impl_for(needed: int):
    if needed < g_impl_for_cap:
        return
    nc: mut = g_impl_for_cap * 2
    if nc < 8:
        nc = 8
    if nc < needed:
        nc = needed + 8
    nb := alloc(nc * 16)
    byteCopy(g_impl_for, 0, nb, 0, g_impl_for_cap * 16)
    g_impl_for = nb
    nbl := alloc(nc * 8)
    byteCopy(g_impl_for_line, 0, nbl, 0, g_impl_for_cap * 8)
    g_impl_for_line = nbl
    g_impl_for_cap = nc

// Generic param name storage (for <T> syntax parsing)
fn grow_gen_params(needed: int):
    if needed < g_gen_param_cap:
        return
    nc: mut = g_gen_param_cap * 2
    if nc < 16:
        nc = 16
    if nc < needed:
        nc = needed + 16
    nb := alloc(nc * 8)
    byteCopy(g_gen_params, 0, nb, 0, g_gen_param_cap * 8)
    g_gen_params = nb
    g_gen_param_cap = nc

// Generic constraints: for each (func_idx * MAX_GENERICS + param_idx), stores iface_ni or -1
fn grow_gen_constr(needed: int):
    if needed < g_generic_constr_cap:
        return
    nc: mut = g_generic_constr_cap * 2
    if nc < 16:
        nc = 16
    if nc < needed:
        nc = needed + 16
    nb := alloc(nc * 8)
    byteCopy(g_generic_constr, 0, nb, 0, g_generic_constr_cap * 8)
    g_generic_constr = nb
    g_generic_constr_cap = nc

// Struct and enum generic constraint side tables. Key = row * MAX_GENERICS + gi,
// a separate index space from function constraints. Growth matches grow_gen_constr.
fn grow_sgen_constr(needed: int):
    if needed < g_sgen_constr_cap:
        return
    nc: mut = g_sgen_constr_cap * 2
    if nc < 16:
        nc = 16
    if nc < needed:
        nc = needed + 16
    nb := alloc(nc * 8)
    byteCopy(g_sgen_constr, 0, nb, 0, g_sgen_constr_cap * 8)
    g_sgen_constr = nb
    g_sgen_constr_cap = nc

fn grow_egen_constr(needed: int):
    if needed < g_egen_constr_cap:
        return
    nc: mut = g_egen_constr_cap * 2
    if nc < 16:
        nc = 16
    if nc < needed:
        nc = needed + 16
    nb := alloc(nc * 8)
    byteCopy(g_egen_constr, 0, nb, 0, g_egen_constr_cap * 8)
    g_egen_constr = nb
    g_egen_constr_cap = nc

// Call-site binding table growth: i64 values appended in order, with no holes, unlike the sparse constraint tables.
fn grow_gen_binds(needed: int):
    if needed < g_gen_binds_cap:
        return
    nc: mut = g_gen_binds_cap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    nb := alloc(nc * 8)
    byteCopy(g_gen_binds, 0, nb, 0, g_gen_binds_cap * 8)
    g_gen_binds = nb
    g_gen_binds_cap = nc

// Constraint name of the gi-th generic parameter for a struct or enum, or -1 when
// absent or out of range. The read guard checks gi against MAX_GENERICS and the row
// index against the table count.
fn si_gen_constr(n: int, gi: int) -> int:
    if n < 0 || gi < 0 || gi >= MAX_GENERICS:
        return -1
    idx := n * MAX_GENERICS + gi
    if idx >= g_sgen_constr_count:
        return -1
    return decodeField(g_sgen_constr, idx * 8, signedLittleEndianField(8))

fn ei_gen_constr(n: int, gi: int) -> int:
    if n < 0 || gi < 0 || gi >= MAX_GENERICS:
        return -1
    idx := n * MAX_GENERICS + gi
    if idx >= g_egen_constr_count:
        return -1
    return decodeField(g_egen_constr, idx * 8, signedLittleEndianField(8))

fn grow_sg(n: int):
    if n < g_sg_cap:
        return
    nc: mut = g_sg_cap
    if nc == 0:
        nc = 16
    loop:
        if nc > n:
            break
        nc = nc * 2
    nb := alloc(nc * ESZ_SG)
    if g_sg_cap > 0:
        byteCopy(g_sgs, 0, nb, 0, g_sg_cap * ESZ_SG)
    g_sgs = nb
    g_sg_cap = nc

fn grow_pts(n: int):
    if n < g_pts_cap:
        return
    nc: mut = g_pts_cap
    if nc == 0:
        nc = 16
    loop:
        if nc > n:
            break
        nc = nc * 2
    words: mut = g_pts_words
    if words <= 0:
        words = 1
    nb := alloc(nc * words * 8)
    if g_pts_cap > 0:
        byteCopy(g_pts, 0, nb, 0, g_pts_cap * words * 8)
    g_pts = nb
    g_pts_cap = nc

fn grow_offsets(n: int):
    if n < g_offsets_cap:
        return
    nc: mut = g_offsets_cap
    if nc == 0:
        nc = 16
    loop:
        if nc > n:
            break
        nc = nc * 2
    nb := alloc(nc * 8)
    if g_offsets_cap > 0:
        byteCopy(g_offsets, 0, nb, 0, g_offsets_cap * 8)
    g_offsets = nb
    g_offsets_cap = nc

// Explicit lexical/syntax diagnostics handle. The handle is a 3-cell allocation:
// [0]=error string-index array, [1]=count, [2]=capacity.
fn parse_diag_new() -> string:
    h := alloc(24)
    encodeField(h, 0, alloc(16 * 8), littleEndianField(8))
    encodeField(h, 8, 0, littleEndianField(8))
    encodeField(h, 16, 16, littleEndianField(8))
    return h

fn parse_diag_reset(h: string):
    if h != "":
        encodeField(h, 8, 0, littleEndianField(8))

fn parse_diag_count(h: string) -> int:
    if h == "":
        return 0
    return decodeField(h, 8, signedLittleEndianField(8))

fn grow_errors(h: string, needed: int):
    if h == "":
        return
    cap := decodeField(h, 16, signedLittleEndianField(8))
    if needed < cap:
        return
    nc: mut = cap * 2
    if nc < 16:
        nc = 16
    if nc < needed:
        nc = needed + 16
    nb := alloc(nc * 8)
    current := handleFromWord(decodeField(h, 0, signedLittleEndianField(8)))
    for ci in 0..cap:
        encodeField(nb, ci * 8, decodeField(current, ci * 8, signedLittleEndianField(8)), littleEndianField(8))
    encodeField(h, 0, handleWordOf(nb), littleEndianField(8))
    encodeField(h, 16, nc, littleEndianField(8))

fn add_error(h: string, msg: string):
    if h == "":
        return
    mi := str_intern(msg)
    cnt := decodeField(h, 8, signedLittleEndianField(8))
    grow_errors(h, cnt + 1)
    entries := handleFromWord(decodeField(h, 0, signedLittleEndianField(8)))
    encodeField(entries, cnt * 8, mi, littleEndianField(8))
    encodeField(h, 8, cnt + 1, littleEndianField(8))

// A handle stored in a runtime block: the word holds the handle's address. This
// pair is the boundary between "a block of words" and "a reference"; a reader
// below it speaks addresses, everything above speaks handles.
fn handleWordOf(handle: string) -> int:
    value: mut = 0
    unsafe:
        value = @ptr_of(handle)
    return value

fn handleFromWord(word: int) -> string:
    // A zero word is "no handle", not address zero: reconstructing a string from
    // it would read from the null page.
    if word == 0:
        return ""
    restored: mut = ""
    unsafe:
        restored = @str_of(word)
    return restored
