// === ccr_io.cr ===
// .ccr binary serialization, the interface between corec and corearch.
//
// Version 12 only. The loader checks version == CCR_V12_VERSION (0x000C0000)
// and rejects v11 and every older wire id outright; there is no conversion path
// and no implicit backfill. A stale `.ccr` is rebuilt from source by the
// frontend. Old bytes survive only as negative fixtures in tests.
// The format has 8 segments in canonical order:
// STR, TYPE, IFACE, SYM, NOD, ENT, EDG, CASE (tags 1..8).
//
// Header 16B: magic "CCR1", version 0x000C0000, segment count 8, flags.
// Segment table: 8 entries of {tag u32, offset u32, size u32}. Tags are in
// canonical order, offsets are contiguous and start at the end of the table.
// The loader consumes the bodies in this same order with a forward-only cursor;
// it uses the table entries only to validate bounds and contiguity.
//
// STR(1): [count][{len, data}].
// SYM(4):
//   globals: [count][{name u32, type u32, init_val i64}] 16B each.
//   functions: [count][{name u32, param_count u32, ret_type u32,
//     instr_start u32, instr_count u32, first_ent i32, last_ent i32} 28B
//     + param_ents[param_count] i32
//     + var_count u32 + var_decls[var_count]{name u32, type u32}].
//   string constants: [count][u32...].
//   structs: [count][{name u32, field_count u32,
//     fields[field_count]{name u32, type u32}}].
//   enums: [count][{name u32, variant_count u32,
//     variants[variant_count]{name u32, type_count u32,
//     types[type_count] u32}}].
//   opt metadata: [count][{key u32, len u32, data len bytes}].
// NOD(5): [count][40B {op i32, dest i32, src1 i64, src2 i32, src3 i32,
//   type_id i32, flags u32, first_edge u32, edge_count u32}].
//   src2/src3 never carry width, byte offset, stride, or alignment.
// EDG(7): [count][8B {to_nod u32, kind u32}].
// CASE(8): [count][24B {value i64, kind u32, str_index i32, target_nod i32,
//   flags u32}]. kind is 0=value, 1=enum, 2=string, 3=default. target_nod is
//   a NOD id whose node is IR_LABEL. str_index is -1 or a STR index, and a
//   string case needs a real index. flags is reserved and zero. CASE is
//   last so every target and STR reference is already visible when it loads.
// ENT(6): [count][56B {var_id i32, version u32, def_nod i32, live_start u32,
//   live_end u32, flags u32, identity_kind u32, identity_id i32, recipe u32,
//   authority u32, location_kind u32, location_ref i32, persistence u32,
//   replicability u32}]. The last eight slots are the existence-structure
//   fields (S26/E2). location is a logical materialization description, never
//   a machine address; home is not part of the file.
// TYPE(2): type rows and the type-term DAG.
//   Layout: [row_count u32]
//           [row_count * 24B {kind i64, data i64, extra i64}]
//           [term_count u32]
//           [term_count * 40B {tag i64, a i64, b i64, c i64, d i64}]
//
//   Rows are g_types[0..row_count-1] verbatim, using the same 24B memory layout:
//   kind, data, extra. Primitive rows 0..8 and dynamic rows use the same record;
//   the loader rebuilds the table directly and does not rerun type construction.
//
//   Terms are the type-term DAG in file order. The hash slot is not stored. The
//   loader recomputes it with tt_hash5 and rebuilds g_tt_index. Field meaning by
//   tag:
//     TT_BOT(0), TT_TOP(1), TT_NIL(9): no references.
//     TT_TOP_K(2): a = atom class k.
//     TT_UNION(3), TT_INTER(4): a and b = child term indices.
//     TT_NOT(5): a = child term index.
//     TT_MU(6): a = bound variable id, b = body term index.
//     TT_ATOM(7): a = AK_* atom class; b = annotation (canonical type row, fixedness
//       marker, token value, or mut marker); c = parameter chain head or -1.
//     TT_VAR(8): a = variable id.
//     TT_CONS(10): a = head term, b = tail chain.
//
//   Validation in the loader:
//     - row_count must fit the remaining segment; every row is read as 24B.
//     - term_count must fit; tag is in 0..10; a, b, c, d are >= -1.
//     - Child references must be -1 or less than the current term row. This covers
//       UNION/INTER a and b, NOT a, MU b, CONS a and b, and every element of an
//       ATOM c chain. The DAG is therefore acyclic in file order.
//     - Annotation slots are not checked as row references: ATOM a and b, TOP_K a,
//       MU a, and VAR a store class ids, annotations, or variable ids.
//     - The segment must end exactly at its table boundary. A mismatch rejects the
//       file.
//
//   NOD.type_id is a TYPE row (-1 = none). The v10 loader checks every NOD
//   type_id after TYPE loads: it must be -1 or an existing row.
//
//   TYPE is required. An empty, truncated, or non-translatable TYPE segment rejects
//   the whole file; it is never treated as an empty table. Content is built by
//   corec-only ccr_types.cr from the type rows and interface table, independent of
//   judgment history. Hashes are omitted because they are a pure function of the
//   five fields.
//
// IFACE(3): five sections, each prefixed by a u32 count.
//   1. Native entries:
//      [count = IFACE_ENTRY_COUNT][24B {ak i32, ti_row i32, name_ni i32,
//       lit_code i32, ops i64}].
//   2. Cross-cutting shapes: [count][8B {name_ni i32, term i32}].
//   3. User interfaces:
//      [count][16B {name_ni i32, method_count i32, generic_count i32, pad i32}
//       + method_count * 80B {name_ni i32, param_count i32, self_mode i32,
//       ret_term i32, param_terms[8] i32, param_codes[8] i32}].
//   4. Impl edges: [count][8B {trait_ni i32, type_ni i32}].
//   5. Method table: [count][12B {type_ni i32, method_ni i32, mangled_ni i32}].
//   name_ni, method_ni, and mangled_ni are STR indices. ti_row is -1 or a TYPE
//   row; term is -1 or a TYPE term. Counts must fit the segment and the walk must
//   end exactly at its table boundary.
//
// Invariants:
// - Node ids are file order. Edges are stored per node in a contiguous range;
//   every to_nod is greater than the owning node.
// - ENT is the verification and semantic source. version is the 1-based
//   definition ordinal within a var group; live_end is half-open. flags bit0
//   is retired in v12 and must be zero; bits 1..3 keep their v11 meaning. ENT
//   has no home field. The existence slots are validated against their domain
//   and the two field relations before they enter the memory table.
// - SYM owns each function's NOD range (instr_start/instr_count). The ranges
//   tile [0, nod_count). REG is not part of v12; g_sgs remains frontend-only.
//   ENT may be absent, treated as an empty table.
// - TYPE and IFACE are required. The loader rejects missing segments rather
//   than treating them as empty.
//
// Memory reconstruction after load: g_ir_vars, g_ir_globals, function arrays,
// g_ir_entries, g_types, g_type_terms, g_tt_index, and interface tables. The
// loader does not rebuild g_sgs.
//
// All integers are little-endian, and offsets are relative to the file start.

// --- Byte buffer helpers ---
// No bitwise ops in Core; use arithmetic instead.

CCR_MAGIC : int = 827474755  // "CCR1" (0x31524343)

// Set by save_ccr from corec (compiler-source detection) and used to compute
// the SYSTEM header bit and to pass --raw-int to the backend. It is not a wire
// field and does not select int mode by itself.
g_ccr_emit_raw_int : int, mut

// NOD record: 40 bytes.
// {op i32, dest i32, s1 i64, src2 i32, src3 i32, type_id i32, flags u32,
//  first_edge u32, edge_count u32}.
// type_id is a TYPE row (-1 = none); flags is the semantic-node feature word
// (CCR_NOD_FLAG_*). Widths, strides, and byte extents are target facts and are
// reconstructed by corearch, never stored here. first_edge and edge_count locate
// this node's outgoing edges in EDG. The in-memory object record keeps the same
// eight semantic fields without the adjacency pair. CCR_V12_NOD_DISK = 40.

// EDG record: 8 bytes, {to_nod u32, kind u32}. The source node is implicit:
// node i's outgoing edges are the contiguous range
// [first_edge, first_edge + edge_count).

// SYM 落盘记录尺寸：
//   global records: 16B {name u32, type u32, init_val i64}.
//   函数记录 = 28B 定长头 {name, param_count, ret_type, instr_start,
//                instr_count, first_ent, last_ent}
//              + param_ents[i32 × param_count]
//              + {var_count u32} + var_decls[8B × var_count]
ESZ_GLOBAL_DISK : int = 16
ESZ_FUNC_HEAD_DISK : int = 28
ESZ_VARDECL_DISK : int = 8

// On-disk ENT record: 14 × 4B = 56 bytes (var_id/version/def_nod/live_start/
// live_end/flags + identity/recipe/authority/location/persistence/
// replicability; version + 半开 live_end 由内存 56B 表转换，见文件头注释).
// The in-memory entry table is ESZ_ENTRY (56 bytes, no version field，the
// per-var ordinal is derivable from group order); disk record != memory record.
// CCR_V12_ENT_DISK = 56.

// Local sub-phase timing for save_ccr. ccr_io.cr is also linked into
// corearch, so this cannot call main.cr's timing_mark. This keeps its own
// timestamp so the outer save_ccr timing_mark still reports the phase total.
g_ctiming_last_ms : int, mut

fn ccr_timing_now_ms() -> int:
    ts := alloc(16)
    encodeField(ts, 0, 0, littleEndianField(8))
    encodeField(ts, 8, 0, littleEndianField(8))
    r := syscall3(228, 1, ts, 0)
    if r < 0:
        return 0
    return decodeField(ts, 0, signedLittleEndianField(8)) * 1000 + decodeField(ts, 8, signedLittleEndianField(8)) / 1000000

fn ccr_timing(name: string):
    if cli_has("timing") != 0:
        now := ccr_timing_now_ms()
        if g_ctiming_last_ms == 0:
            g_ctiming_last_ms = now
        print("[ctiming] ")
        print(name)
        print(" ")
        print(intStr(now - g_ctiming_last_ms))
        println("ms")
        g_ctiming_last_ms = now

fn bw_byte(val: int, shift: int) -> int:
    if shift == 0:
        return val % 256
    if shift >= 24:
        return (val / 16777216) % 256
    if shift >= 16:
        return (val / 65536) % 256
    if shift >= 8:
        return (val / 256) % 256
    return 0

fn buf_write_u32(buf: string, pos: int, val: int):
    encodeField(buf, pos, val, littleEndianField(4))

fn buf_write_i32(buf: string, pos: int, val: int):
    encodeField(buf, pos, val, littleEndianField(4))

fn buf_write_i64(buf: string, pos: int, val: int):
    encodeField(buf, pos, val, littleEndianField(8))

fn buf_read_u32(buf: string, pos: int) -> int:
    b0 := byteLoad(buf, pos)
    b1 := byteLoad(buf, pos + 1)
    b2 := byteLoad(buf, pos + 2)
    b3 := byteLoad(buf, pos + 3)
    return b0 + b1 * 256 + b2 * 65536 + b3 * 16777216

fn buf_read_i32(buf: string, pos: int) -> int:
    b0 := byteLoad(buf, pos)
    b1 := byteLoad(buf, pos + 1)
    b2 := byteLoad(buf, pos + 2)
    b3 := byteLoad(buf, pos + 3)
    val := b0 + b1 * 256 + b2 * 65536
    if b3 >= 128:
        return val + (b3 - 256) * 16777216
    return val + b3 * 16777216

fn buf_read_i64(buf: string, pos: int) -> int:
    // Little-endian signed 64-bit. The low dword must be read UNSIGNED:
    // reading it signed (buf_read_i32) would double-subtract for negatives
    // (e.g. -7 = lo -7 + hi -1 -> -7 + -2^32, not -7).
    b0 := byteLoad(buf, pos)
    b1 := byteLoad(buf, pos + 1)
    b2 := byteLoad(buf, pos + 2)
    b3 := byteLoad(buf, pos + 3)
    lo := b0 + b1 * 256 + b2 * 65536 + b3 * 16777216
    h0 := byteLoad(buf, pos + 4)
    h1 := byteLoad(buf, pos + 5)
    h2 := byteLoad(buf, pos + 6)
    h3 := byteLoad(buf, pos + 7)
    hi: mut = h0 + h1 * 256 + h2 * 65536
    if h3 >= 128:
        hi = hi + (h3 - 256) * 16777216
    else:
        hi = hi + h3 * 16777216
    // 修复 15：h3 < 128 时漏加 h3×2^24 -> bit 56-62 丢失
    // Keep the factor within the parser's supported integer-literal range.
    hi_part: mut = hi * 65536
    hi_part = hi_part * 65536
    return lo + hi_part

// Check a byte range without forming an overflowing end position. CCR counts
// come from the file, so every variable-length section must use this helper
// before reading or growing an array from its count.
fn ccr_has_bytes(pos: int, need: int, fsize: int) -> bool:
    if pos < 0 || need < 0 || pos > fsize:
        return false
    if need > fsize - pos:
        return false
    return true

fn ccr_i32_fits(val: int) -> int:
    if val < -2147483648 || val > 2147483647:
        return 0
    return 1

fn ccr_validate_i32_fields() -> int:
    ii: mut = 0
    loop:
        if ii >= g_ir_instr_count:
            break
        if ccr_i32_fits(iri_dest(ii)) == 0 || ccr_i32_fits(iri_s2(ii)) == 0 || ccr_i32_fits(iri_s3(ii)) == 0:
            return 0
        ii = ii + 1
    return 1

// Segment size calculation. Header plus segment table = 16 + 12*8 = 112 bytes.
// Each segment carries a u32 count. The writer and size calculation must agree;
// the final segment end must equal the file size.

fn ccr_str_seg_size() -> int:
    sz: mut = 4  // str_count
    si: mut = 0
    loop:
        if si >= g_str_count:
            break
        sz = sz + 4 + istr_len(si)
        si = si + 1
    return sz

fn ccr_sym_seg_size() -> int:
    // 布局 = ccr_sym_seg_size/save_ccr/load_ccr 三方逐字节一致（见头注释）：
    //   globals(16B) -> funcs(24B 头 + param_ents + var_count + var_decls 8B)
    //   -> str_consts -> structs -> enums -> opt_meta
    sz: mut = 4 + g_ir_global_count * ESZ_GLOBAL_DISK   // global_count + globals
    sz = sz + 4  // func_count
    fi: mut = 0
    loop:
        if fi >= g_ir_func_count:
            break
        pc := decodeField(g_ir_func_param_count, fi * 8, signedLittleEndianField(8))
        vc := decodeField(g_ir_func_var_count, fi * 8, signedLittleEndianField(8))
        sz = sz + ESZ_FUNC_HEAD_DISK + pc * 4 + 4 + vc * ESZ_VARDECL_DISK
        fi = fi + 1
    sz = sz + 4 + g_ir_str_const_count * 4     // str_const_count + str_consts
    // structs: struct_count + {name, field_count, fields×8B}
    sz = sz + 4
    sti: mut = 0
    loop:
        if sti >= g_struct_count:
            break
        sz = sz + 8 + si_field_count(sti) * 8
        sti = sti + 1
    // enums: enum_count + {name, variant_count, variants×{name, tc, types×4B}}
    sz = sz + 4
    ei: mut = 0
    loop:
        if ei >= g_enum_count:
            break
        vc := ei_variant_count(ei)
        sz = sz + 8  // name + variant_count
        vi: mut = 0
        loop:
            if vi >= vc:
                break
            tc := ei_variant_type_count(ei, vi)
            sz = sz + 8 + tc * 4  // variant name + tc + types
            vi = vi + 1
        ei = ei + 1
    // opt_meta: a single zero count. v10 does not carry register/stack/CSE
    // candidates in `.ccr`; they are instance-side optimization data. The 4B
    // zero-count placeholder keeps the SYM section boundaries stable for readers
    // and size tests, and the loader rejects any nonzero count.
    sz = sz + 4
    return sz

fn ccr_nod_seg_size() -> int:
    return 4 + g_ir_instr_count * CCR_V12_NOD_DISK

fn ccr_edg_seg_size(edge_total: int) -> int:
    return 4 + edge_total * CCR_V12_EDG_DISK

fn ccr_ent_seg_size() -> int:
    return 4 + g_entry_count * CCR_V12_ENT_DISK

fn ccr_case_seg_size() -> int:
    // CASE is 4B case_count plus 24B records. Match lowering fills g_ccr_case;
    // before that the count is zero and the segment is a bare 4B zero.
    return 4 + g_ccr_case_count * CCR_V12_CASE_DISK

// Write-side CASE domain check. The in-memory table is the source of truth, so
// a malformed row must reject the save instead of producing a file the loader
// would refuse. Targets are NOD ids of LABEL nodes; the value domain is checked
// by the projection that consumes it, not here.
fn ccr_validate_cases() -> int:
    if g_ccr_case_count < 0:
        return 0
    ci: mut = 0
    loop:
        if ci >= g_ccr_case_count:
            break
        base := ci * CCR_V12_CASE_DISK
        kind := decodeField(g_ccr_case, base + CCR_CASE_KIND, littleEndianField(4))
        sidx := decodeField(g_ccr_case, base + CCR_CASE_STR, signedLittleEndianField(4))
        target := decodeField(g_ccr_case, base + CCR_CASE_TARGET, signedLittleEndianField(4))
        cflags := decodeField(g_ccr_case, base + CCR_CASE_FLAGS, littleEndianField(4))
        if kind < CCR_CASE_KIND_VALUE || kind > CCR_CASE_KIND_DEFAULT:
            return 0
        if sidx < -1 || sidx >= g_str_count:
            return 0
        if kind == CCR_CASE_KIND_STRING && sidx < 0:
            return 0
        if target < 0 || target >= g_ir_instr_count:
            return 0
        if iri_op(target) != IR_LABEL:
            return 0
        if cflags != 0:
            return 0
        ci = ci + 1
    // Every MATCH owns a contiguous CASE range with at most one DEFAULT.
    // Multiple matches in one program therefore have one default each; the
    // table itself is global.
    mi: mut = 0
    loop:
        if mi >= g_ir_instr_count:
            break
        if iri_op(mi) == IR_MATCH:
            mstart := iri_s2(mi)
            mcount := iri_s3(mi)
            if mstart < 0 || mcount < 0:
                return 0
            if mstart + mcount > g_ccr_case_count:
                return 0
            mdef: mut = 0
            menum: mut = 0
            mvalue: mut = 0
            mj: mut = 0
            loop:
                if mj >= mcount:
                    break
                mk := decodeField(g_ccr_case, (mstart + mj) * CCR_V12_CASE_DISK + CCR_CASE_KIND, littleEndianField(4))
                if mk == CCR_CASE_KIND_DEFAULT:
                    mdef = mdef + 1
                    if mdef > 1:
                        return 0
                else if mk == CCR_CASE_KIND_ENUM:
                    menum = menum + 1
                else if mk == CCR_CASE_KIND_VALUE:
                    mvalue = mvalue + 1
                mj = mj + 1
            if menum > 0 && mvalue > 0:
                // The backend selects one scrutinee form (enum tag vs value
                // slot) for the whole range.
                return 0
        mi = mi + 1
    return 1

// ── Header flag classification (spec §3.1) ──────────────────────────────
// SYSTEM boundary ops: runtime/FFI/ABI surfaces. ARENA_NEW only counts when the
// scope actually allocates (s1 == 0 means "no arena", per instr.cr); the
// matching ARENA_RESET is then a no-op and need not be counted separately.
// CONCURRENT ops: execution-policy nodes.
fn ccr_op_is_system(op: int, arena_count: int) -> int:
    if op == IR_ARENA_NEW:
        if arena_count > 0:
            return 1
        return 0
    if op == IR_YIELD || op == IR_AWAIT || op == IR_HOTPATCH_ROUTE || op == IR_FNADDR || op == IR_CALL_EXTERN || op == IR_INLINE || op == IR_PTR_OF || op == IR_STR_OF || op == IR_ALLOC_AT || op == IR_ARENA_CLEAR:
        return 1
    return 0

// Raw byte/runtime ABI builtins retained for the stdlib scheduler/arena and
// the compiler runtime. A direct IR_CALL to one of these is a SYSTEM boundary:
// the graph calls are the authority, not the g_ccr_emit_raw_int source bit.
// IR_CALL stores the callee string index in src3; ordinary arguments live in
// the argument chain rooted at s1 and must never be inspected here.
fn ccr_raw_abi_builtin(name: string) -> int:
    // Raw memory/string-header names are no longer a compiler ABI. Their
    // definitions were deleted; a graph that still names one is a plain
    // undefined call, not a SYSTEM boundary.
    // Runtime/OS execution ABI. These names are registered by the frontend ABI
    // axes (runtime_frontend_abi.cr / linuxFrontendAbi.cr) and the target
    // composition root. A direct IR_CALL is a SYSTEM boundary even when the call
    // is written as ordinary source.
    if name == "sched_call_0" || name == "sched_call_1" || name == "sched_call_2" || name == "sched_call_3" || name == "sched_call_4":
        return 1
    if name == "fiber_switch" || name == "fiber_init" || name == "sched_go" || name == "m_start_workers" || name == "g_set_curg" || name == "g_get_curg":
        return 1
    if name == "rt_m_idx" || name == "rt_set_m_idx" || name == "rt_sigreturn_stub" || name == "rt_current_arena" || name == "rt_set_current_arena" || name == "rt_arena_suspend" || name == "rt_set_arena_suspend" || name == "rt_atomic_load" || name == "rt_atomic_store" || name == "rt_atomic_xchg" || name == "rt_atomic_cas" || name == "rt_atomic_fetch_add" || name == "rt_sp":
        return 1
    if name == "get_arg" || name == "syscall3" || name == "syscall4" || name == "syscall6":
        return 1
    return 0

fn ccr_raw_abi_call(sym: int) -> int:
    if sym < 0:
        return 0
    return ccr_raw_abi_builtin(istr_get(sym))

fn ccr_op_is_concurrent(op: int) -> int:
    if op == IR_YIELD || op == IR_AWAIT:
        return 1
    return 0

// v10 opcode table. The IR opcode values are assigned densely 0..56 in ast.cr;
// anything outside that table is not a v10 operation. Rejecting unknown opcodes
// before emission also prevents emit_instr from silently falling through as a
// zero-byte instruction.
fn ccr_op_is_known(op: int) -> int:
    // 19 (IR_BRANCH) and 27 (IR_SPAWN) are retired slots. They are not v10
    // operations anymore; keeping them reserved preserves all later IDs.
    if op == 19:
        return 0
    if op == 27:
        return 0
    if op >= IR_NOP && op <= IR_CALL_IND:
        return 1
    return 0

// Operand domain helpers. -1 is the reserved "none" id; every other id must be
// inside the domain reconstructed from the earlier segments.
fn ccr_nod_var_ok(v: int) -> int:
    if v >= -1 && v < g_ir_var_count:
        return 1
    return 0

fn ccr_nod_str_ok(v: int) -> int:
    if v >= 0 && v < g_str_count:
        return 1
    return 0

fn ccr_nod_type_ok(v: int) -> int:
    if v >= -1 && v < g_type_count:
        return 1
    return 0

// Argument chain: s1 is the first var of a contiguous run of `count` argument
// vars (ir_gen packs non-contiguous calls). Zero args carries -1.
fn ccr_nod_args_ok(first: int, count: int) -> int:
    if count < 0:
        return 0
    if count == 0:
        if first == -1 || (first >= 0 && first < g_ir_var_count):
            return 1
        return 0
    if first < 0 || first + count > g_ir_var_count:
        return 0
    return 1

fn ccr_label_known(ids: string, n: int, needle: int) -> int:
    if needle < 0:
        return 0
    i: mut = 0
    loop:
        if i >= n:
            break
        if decodeField(ids, i * 8, signedLittleEndianField(8)) == needle:
            return 1
        i = i + 1
    return 0

// Validate NOD operand domains after the whole NOD segment is loaded. The
// loader is the primary rejection point; irv_type/g2_slot guards are a second
// line only. Labels are graph ids, so pass 1 collects the LABEL definitions and
// pass 2 resolves BRANCH/JUMP targets against them.
fn ccr_validate_nod_operands() -> int:
    n := g_v7_nod_count
    ids := alloc((n + 1) * 8)
    ln: mut = 0
    i: mut = 0
    loop:
        if i >= n:
            break
        if nod_op(i) == IR_LABEL:
            if nod_s1(i) < 0:
                return -1
            encodeField(ids, ln * 8, nod_s1(i), littleEndianField(8))
            ln = ln + 1
        i = i + 1
    i = 0
    loop:
        if i >= n:
            break
        op := nod_op(i)
        d := nod_dest(i)
        s1 := nod_s1(i)
        s2 := nod_s2(i)
        s3 := nod_s3(i)
        tid := nod_type_id(i)
        if tid < -1 || tid >= g_type_count:
            return -1
        if op == IR_NOP || op == IR_APPROX || op == IR_FAST || op == IR_NO_BOUNDS_CHECK || op == IR_UNROLL:
            i = i + 1
            next
        if op == IR_CONST:
            if ccr_nod_var_ok(d) == 0:
                return -1
            if tid == TI_STR && ccr_nod_str_ok(s1) == 0:
                return -1
        else if op == IR_CONST_BIG:
            if ccr_nod_var_ok(d) == 0 || ccr_nod_str_ok(s1) == 0:
                return -1
        else if op == IR_BINARY:
            if ccr_nod_var_ok(d) == 0 || ccr_nod_var_ok(s1) == 0 || ccr_nod_var_ok(s2) == 0:
                return -1
        else if op == IR_UNARY:
            if ccr_nod_var_ok(d) == 0 || ccr_nod_var_ok(s1) == 0:
                return -1
        else if op == IR_CALL:
            if ccr_nod_var_ok(d) == 0 || ccr_nod_str_ok(s3) == 0 || ccr_nod_args_ok(s1, s2) == 0:
                return -1
        else if op == IR_CALL_IND:
            if ccr_nod_var_ok(d) == 0 || ccr_nod_var_ok(s1) == 0 || ccr_nod_args_ok(s2, s3) == 0:
                return -1
        else if op == IR_RETURN:
            if ccr_nod_var_ok(s1) == 0:
                return -1
        else if op == IR_ALLOC || op == IR_ALLOC_ARRAY:
            if ccr_nod_var_ok(d) == 0:
                return -1
        else if op == IR_ALLOC_AT:
            // s1/s2/s3 are literal address/size/align fields.
            if ccr_nod_var_ok(d) == 0:
                return -1
        else if op == IR_ARENA_CLEAR:
            if ccr_nod_var_ok(s1) == 0:
                return -1
        else if op == IR_ALLOC_STRUCT:
            if ccr_nod_var_ok(d) == 0 || ccr_nod_str_ok(s3) == 0:
                return -1
        else if op == IR_STORE:
            if ccr_nod_var_ok(s1) == 0 || ccr_nod_var_ok(s2) == 0:
                return -1
        else if op == IR_LOAD || op == IR_LOAD_FIELD || op == IR_LOAD_ENUM_TAG:
            if ccr_nod_var_ok(d) == 0 || ccr_nod_var_ok(s1) == 0:
                return -1
        else if op == IR_STORE_FIELD:
            if ccr_nod_var_ok(s1) == 0 || ccr_nod_var_ok(s2) == 0:
                return -1
        else if op == IR_LOAD_INDEX:
            if ccr_nod_var_ok(d) == 0 || ccr_nod_var_ok(s1) == 0:
                return -1
        else if op == IR_STORE_INDEX:
            if ccr_nod_var_ok(s1) == 0 || ccr_nod_var_ok(s2) == 0:
                return -1
        else if op == IR_LOAD_INDEX_VAR || op == IR_STORE_INDEX_VAR:
            if ccr_nod_var_ok(d) == 0 || ccr_nod_var_ok(s1) == 0 || ccr_nod_var_ok(s2) == 0:
                return -1
        else if op == IR_MAKE_ENUM:
            if ccr_nod_var_ok(d) == 0 || ccr_nod_str_ok(s1) == 0 || s2 < 0:
                return -1
        else if op == IR_REF:
            if ccr_nod_var_ok(d) == 0 || ccr_nod_var_ok(s1) == 0:
                return -1
        else if op == IR_MATCH:
            // Minimal v10 MATCH shape: a real scrutinee var plus a non-negative
            // CASE range. -1 is the reserved "none" id and is not a scrutinee.
            // The range is checked against the CASE table after that segment
            // loads (match projection work lands with the backend).
            if s1 < 0 || ccr_nod_var_ok(s1) == 0:
                return -1
            if s2 < 0 || s3 < 0:
                return -1
        else if op == IR_JUMP || op == IR_LABEL:
            if ccr_label_known(ids, ln, s1) == 0:
                return -1
        else if op == IR_PHI:
            if ccr_nod_var_ok(d) == 0 || ccr_nod_var_ok(s1) == 0 || ccr_nod_var_ok(s2) == 0:
                return -1
        else if op == IR_SLICE:
            if ccr_nod_var_ok(d) == 0 || ccr_nod_var_ok(s1) == 0 || ccr_nod_var_ok(s2) == 0 || ccr_nod_var_ok(s3) == 0:
                return -1
        else if op == IR_DEREF:
            if ccr_nod_var_ok(d) == 0 || ccr_nod_var_ok(s1) == 0 || ccr_nod_var_ok(s2) == 0:
                return -1
        else if op == IR_STORE_PTR:
            if ccr_nod_var_ok(d) == 0 || ccr_nod_var_ok(s1) == 0 || ccr_nod_var_ok(s2) == 0:
                return -1
        else if op == IR_ADDR_INDEX:
            if ccr_nod_var_ok(d) == 0 || ccr_nod_var_ok(s1) == 0 || ccr_nod_var_ok(s2) == 0:
                return -1
        else if op == 27:
            return -1
        else if op == IR_YIELD:
            if ccr_nod_var_ok(s1) == 0:
                return -1
        else if op == IR_AWAIT:
            if ccr_nod_var_ok(d) == 0 || ccr_nod_var_ok(s1) == 0:
                return -1
        else if op == IR_BOUNDS_CHECK:
            if ccr_nod_var_ok(s1) == 0:
                return -1
        else if op == IR_ARENA_NEW:
            if ccr_nod_var_ok(d) == 0:
                return -1
        else if op == IR_ARENA_RESET:
            if ccr_nod_var_ok(s1) == 0:
                return -1
        else if op == IR_INLINE:
            if ccr_nod_var_ok(s1) == 0 && ccr_nod_str_ok(s1) == 0:
                return -1
        else if op == IR_SECTION:
            if ccr_nod_str_ok(s1) == 0:
                return -1
        else if op == IR_HOTPATCH_ROUTE || op == IR_CALL_EXTERN:
            if ccr_nod_var_ok(d) == 0 || ccr_nod_str_ok(s1) == 0 || ccr_nod_args_ok(s2, s3) == 0:
                return -1
        else if op == IR_FNADDR:
            if ccr_nod_var_ok(d) == 0 || ccr_nod_str_ok(s1) == 0:
                return -1
        else if op == IR_DYN_TAG || op == IR_DYN_VAL || op == IR_LAZY_THUNK || op == IR_LAZY_FORCE || op == IR_I2F || op == IR_F2I || op == IR_PTR_OF || op == IR_STR_OF:
            if ccr_nod_var_ok(d) == 0 || ccr_nod_var_ok(s1) == 0:
                return -1
        else if op == IR_DYN_PACK:
            if ccr_nod_var_ok(d) == 0 || ccr_nod_var_ok(s1) == 0:
                return -1
        else if op == IR_DYN_DISPATCH:
            if ccr_nod_var_ok(d) == 0 || ccr_nod_var_ok(s1) == 0 || ccr_nod_str_ok(s2) == 0:
                return -1
        i = i + 1
    return 0

// v10 src3 is an id/op/index/symbol for these ops. Every other op must carry 0
// in src3: a nonzero value would be a legacy width/scale/byte-extent target
// fact. ALLOC_ARRAY/ADDR_INDEX/DEREF/STORE_PTR are handled explicitly because
// their old src2/src3 facts are the migration's critical cases.
fn ccr_nod_src3_semantic(op: int) -> int:
    if op == IR_UNARY || op == IR_BINARY || op == IR_CALL || op == IR_CALL_IND || op == IR_ALLOC_STRUCT || op == IR_LOAD_FIELD || op == IR_STORE_FIELD || op == IR_STORE_INDEX || op == IR_STORE_INDEX_VAR || op == IR_LOAD_INDEX_VAR || op == IR_ADDR_INDEX || op == IR_MATCH || op == IR_SLICE || op == IR_HOTPATCH_ROUTE || op == IR_CALL_EXTERN || op == IR_LOAD_INDEX || op == IR_ALLOC_AT:
        return 1
    return 0

fn ccr_compute_header_flags() -> int:
    hsys: mut = 0
    hconc: mut = 0
    if g_ccr_emit_raw_int != 0:
        hsys = 1
    ii: mut = 0
    loop:
        if ii >= g_ir_instr_count:
            break
        if ccr_op_is_system(iri_op(ii), iri_s1(ii)) != 0:
            hsys = 1
        if iri_op(ii) == IR_CALL && ccr_raw_abi_call(iri_s3(ii)) != 0:
            hsys = 1
        if ccr_op_is_concurrent(iri_op(ii)) != 0:
            hconc = 1
        ii = ii + 1
    flags: mut = 0
    if hsys == 0:
        flags = flags + CCR_FLAG_PORTABLE
    else:
        flags = flags + CCR_FLAG_SYSTEM
    if hconc != 0:
        flags = flags + CCR_FLAG_CONCURRENT
    return flags

// Post-NOD validation: the header must not claim PORTABLE while the graph has a
// SYSTEM boundary, and CONCURRENT must match the graph both ways. SYSTEM without
// a boundary node is allowed because raw-int build mode also sets SYSTEM.
fn ccr_validate_header_flags(rsv: int) -> int:
    hsys := (rsv / CCR_FLAG_SYSTEM) % 2
    hconc := (rsv / CCR_FLAG_CONCURRENT) % 2
    nsys: mut = 0
    nconc: mut = 0
    ii: mut = 0
    loop:
        if ii >= g_v7_nod_count:
            break
        if ccr_op_is_system(nod_op(ii), nod_s1(ii)) != 0:
            nsys = 1
        if nod_op(ii) == IR_CALL && ccr_raw_abi_call(nod_s3(ii)) != 0:
            nsys = 1
        if ccr_op_is_concurrent(nod_op(ii)) != 0:
            nconc = 1
        ii = ii + 1
    if nsys != 0 && hsys == 0:
        return -1
    if nconc != 0 && hconc == 0:
        return -1
    if hconc != 0 && nconc == 0:
        return -1
    if hconc != 0 && hsys == 0:
        return -1
    return 0

// TYPE(2) segment size is the prepared buffer length. The content is built by
// corec-only ccr_types.cr. ccr_io.cr is shared with corearch and must not refer
// to frontend symbols. The buffer includes row_count, so segment size equals
// buffer length.
fn ccr_type_seg_size() -> int:
    return g_ccr_type_seg_len

// IFACE(3) segment size is the prepared buffer length. The five sub-sections are
// built by corec-only ccr_iface_populate and ccr_iface_seg_build in ccr_types.cr.
// This file, which corearch also links, only copies and parses the segment. The
// buffer includes native_count, so segment size equals buffer length.
fn ccr_iface_seg_size() -> int:
    return g_ccr_iface_seg_len

// Size calculation: 16B header + 8*12B segment table + segment bodies.
// edge_total = EDG 记录总数（save_ccr 先行收集，见 ccr_collect_edges）。

fn calc_ccr_size(edge_total: int) -> int:
    sz: mut = 16 + CCR_V12_SEG_COUNT * 12
    sz = sz + ccr_str_seg_size()
    sz = sz + ccr_type_seg_size()
    sz = sz + ccr_iface_seg_size()
    sz = sz + ccr_sym_seg_size()
    sz = sz + ccr_nod_seg_size()
    sz = sz + ccr_ent_seg_size()
    sz = sz + ccr_edg_seg_size(edge_total)
    sz = sz + ccr_case_seg_size()
    return sz

// EDG collection on the write side.
// g_df_edges is a per-node head-inserted out-edge list (dataflow.cr,
// OFF_DFE_NEXT). Before saving, walk nodes in order and build each node's
// contiguous out-edge range (first_edge = prefix sum) plus a flat {to, kind}
// buffer (8B per edge, packed as to + kind*2^32). The write guard matches the
// loader: a wrong owner, a backward or self edge (to_nod <= source), or
// kind > 1 rejects the file. The in-memory graph is the only source for EDG.
fn ccr_collect_edges(edge_counts: string, edge_offs: string) -> int:
    total: mut = 0
    ni: mut = 0
    loop:
        if ni >= g_ir_instr_count:
            break
        encodeField(edge_offs, ni * 8, total, littleEndianField(8))
        cnt: mut = 0
        eid: mut = decodeField(g_df_nodes, ni * ESZ_DFNODE + OFF_DF_FIRST_EDGE, signedLittleEndianField(8))
        loop:
            if eid < 0:
                break
            if eid >= g_df_edge_count:
                return -1
            // Edge record out of range; reject a corrupted cache restore.
            if decodeField(g_df_edges, eid * ESZ_DFEDGE + OFF_DFE_FROM, signedLittleEndianField(8)) != ni:
                return -1
            eto := decodeField(g_df_edges, eid * ESZ_DFEDGE + OFF_DFE_TO, signedLittleEndianField(8))
            if eto <= ni:
                return -1
            // Rule: to_nod must be greater than the source node.
            if decodeField(g_df_edges, eid * ESZ_DFEDGE + OFF_DFE_KIND, signedLittleEndianField(8)) > 1:
                return -1
            cnt = cnt + 1
            eid = decodeField(g_df_edges, eid * ESZ_DFEDGE + OFF_DFE_NEXT, signedLittleEndianField(8))
        encodeField(edge_counts, ni * 8, cnt, littleEndianField(8))
        total = total + cnt
        ni = ni + 1
    return total

// 第二遍：按节点序把出边写入扁平缓冲（slot = edge_offs[i] 起连续）
fn ccr_fill_edge_buf(buf: string, edge_offs: string):
    ni: mut = 0
    loop:
        if ni >= g_ir_instr_count:
            break
        slot: mut = decodeField(edge_offs, ni * 8, signedLittleEndianField(8))
        eid: mut = decodeField(g_df_nodes, ni * ESZ_DFNODE + OFF_DF_FIRST_EDGE, signedLittleEndianField(8))
        loop:
            if eid < 0:
                break
            eto := decodeField(g_df_edges, eid * ESZ_DFEDGE + OFF_DFE_TO, signedLittleEndianField(8))
            ekind := decodeField(g_df_edges, eid * ESZ_DFEDGE + OFF_DFE_KIND, signedLittleEndianField(8))
            encodeField(buf, slot * 8, eto + ekind * 4294967296, littleEndianField(8))
            slot = slot + 1
            eid = decodeField(g_df_edges, eid * ESZ_DFEDGE + OFF_DFE_NEXT, signedLittleEndianField(8))
        ni = ni + 1

// EDG load buffer. After validation, keep the flat edge records for the object
// API v7_edge_to and v7_edge_kind in ent_kernel.cr. The corearch build does not
// include dataflow.cr, so this is a separate buffer.
g_v7_edges : string, mut         // EDG 扁平记录（8B/条，文件序 = 节点运记录顺序）
g_v7_edge_count : int, mut

// Entry table accessors for the in-memory 56B table. These are local aliases for
// the writer and loader; ent_kernel.cr has equivalent ent_* accessors.
// buf_read_i32 sign-extends the same way as the kernel.
fn ccr_ent_var(e: int) -> int:
    return buf_read_i32(g_ir_entries, e * ESZ_ENTRY + OFF_ENTRY_VAR)
fn ccr_ent_def(e: int) -> int:
    return buf_read_i32(g_ir_entries, e * ESZ_ENTRY + OFF_ENTRY_DEF)
fn ccr_ent_ls(e: int) -> int:
    return buf_read_i32(g_ir_entries, e * ESZ_ENTRY + OFF_ENTRY_LS)
fn ccr_ent_le(e: int) -> int:
    return buf_read_i32(g_ir_entries, e * ESZ_ENTRY + OFF_ENTRY_LE)
fn ccr_ent_flags(e: int) -> int:
    return buf_read_i32(g_ir_entries, e * ESZ_ENTRY + OFF_ENTRY_FLAGS)
fn ccr_ent_identity_kind(e: int) -> int:
    return buf_read_i32(g_ir_entries, e * ESZ_ENTRY + OFF_ENTRY_IDENTITY_KIND)
fn ccr_ent_identity_id(e: int) -> int:
    return buf_read_i32(g_ir_entries, e * ESZ_ENTRY + OFF_ENTRY_IDENTITY_ID)
fn ccr_ent_recipe(e: int) -> int:
    return buf_read_i32(g_ir_entries, e * ESZ_ENTRY + OFF_ENTRY_RECIPE)
fn ccr_ent_authority(e: int) -> int:
    return buf_read_i32(g_ir_entries, e * ESZ_ENTRY + OFF_ENTRY_AUTHORITY)
fn ccr_ent_location_kind(e: int) -> int:
    return buf_read_i32(g_ir_entries, e * ESZ_ENTRY + OFF_ENTRY_LOCATION_KIND)
fn ccr_ent_location_ref(e: int) -> int:
    return buf_read_i32(g_ir_entries, e * ESZ_ENTRY + OFF_ENTRY_LOCATION_REF)
fn ccr_ent_persistence(e: int) -> int:
    return buf_read_i32(g_ir_entries, e * ESZ_ENTRY + OFF_ENTRY_PERSISTENCE)
fn ccr_ent_replicability(e: int) -> int:
    return buf_read_i32(g_ir_entries, e * ESZ_ENTRY + OFF_ENTRY_REPLICABILITY)

// Entry table growth. compute_entries_v7 and the ccr_grow_* mirrors are gone.
// The corec writer calls compute_live_ranges(), which calls compute_entries per
// function. Growth uses the kernel grow_entries and grow_func_entry_meta functions
// in ent_kernel.cr, shared by both concat builds. The corearch loader calls the
// same kernel functions.

// Entry blocks are [def>=0 entries in ascending def order] followed by the
// def=-1 existence entries. Region writers use these bounds instead of scanning
// the whole block per nested region (O(regions * entries)).
fn ccr_entry_def_ge(base: int, count: int, key: int) -> int:
    lo: mut = 0
    hi: mut = count
    loop:
        if lo >= hi:
            break
        mid := (lo + hi) / 2
        if ccr_ent_def(base + mid) < key:
            lo = mid + 1
        else:
            hi = mid
    return lo

fn ccr_entry_neg_start(base: int, count: int) -> int:
    lo: mut = 0
    hi: mut = count
    loop:
        if lo >= hi:
            break
        mid := (lo + hi) / 2
        if ccr_ent_def(base + mid) >= 0:
            lo = mid + 1
        else:
            hi = mid
    return lo

// 函数条目块 [es, es+ec) 内 var 的 def=-1 条目 id（SYM func param_ents 回填
// 用，参数入参条目 = 该参数 def=-1 条目；被重定值/从未引用 -> 无 = -1；
// def=-1 补丁每 var 至多一条）。写侧检查：返回 id 恒 >= es 且在块内。
fn ccr_param_entry_id(var_id: int, es: int, ec: int) -> int:
    e: mut = 0
    loop:
        if e >= ec:
            break
        ei: mut = es + e
        if ccr_ent_var(ei) == var_id && ccr_ent_def(ei) < 0:
            return ei
        e = e + 1
    return -1

// Write-side object mirror. corec does not load through the loader, and the
// kernel compute functions read NOD objects through nod_*. Before compute, copy
// g_ir_instrs into g_v7_nod_sem (32B semantic fields: op, dest, s1, s2, s3,
// type_id, flags). Values come from the same g_ir_instrs that save_ccr writes,
// after ccr_validate_i32_fields. The loader builds the same mirror from the file,
// so both processes call compute_entries on identical inputs and produce the same
// ENT data. type_id/flags come from the ccr_types.cr side buffers, which Task 3
// derives from the same save-time type state.
fn populate_nod_objects():
    g_v7_nod_sem = alloc((g_ir_instr_count + 8) * ESZ_NOD_SEM)
    g_v7_nod_count = g_ir_instr_count
    ii: mut = 0
    loop:
        if ii >= g_ir_instr_count:
            break
        encodeField(g_v7_nod_sem, ii * ESZ_NOD_SEM + OFF_NS_OP, iri_op(ii), littleEndianField(4))
        encodeField(g_v7_nod_sem, ii * ESZ_NOD_SEM + OFF_NS_DEST, iri_dest(ii), littleEndianField(4))
        encodeField(g_v7_nod_sem, ii * ESZ_NOD_SEM + OFF_NS_S1, iri_s1(ii), littleEndianField(8))
        encodeField(g_v7_nod_sem, ii * ESZ_NOD_SEM + OFF_NS_S2, iri_s2(ii), littleEndianField(4))
        encodeField(g_v7_nod_sem, ii * ESZ_NOD_SEM + OFF_NS_S3, iri_s3(ii), littleEndianField(4))
        tid0: mut = -1
        if ii < g_ccr_nod_type_count:
            tid0 = buf_read_i32(g_ccr_nod_type, ii * 4)
        fl0: mut = 0
        if ii < g_ccr_nod_flags_count:
            fl0 = buf_read_u32(g_ccr_nod_flags, ii * 4)
        encodeField(g_v7_nod_sem, ii * ESZ_NOD_SEM + OFF_NS_TYPE_ID, tid0, littleEndianField(4))
        encodeField(g_v7_nod_sem, ii * ESZ_NOD_SEM + OFF_NS_FLAGS, fl0, littleEndianField(4))
        ii = ii + 1

// --- Save（写侧与 calc 侧一致；段表规范序、段体连续）---

fn save_ccr(path: string) -> int:
    // The wire format stores the checked fields as signed i32. Refuse to emit a
    // lossy file instead of letting w32 keep only the low bits.
    if ccr_validate_i32_fields() == 0:
        return -1
    // CASE rows are in-memory 24B records. Reject a malformed table here so the
    // writer never emits a file the loader would reject.
    if ccr_validate_cases() == 0:
        return -1
    ccr_timing("validate")

    // ENT data is computed first. The corec writer calls compute_live_ranges(),
    // which calls compute_entries per function and fills the in-memory 24B
    // half-open table g_ir_entries, g_entry_count, and the per-function entry
    // block bounds g_ir_func_entry_start/count. The corearch verifier and
    // allocator call the same kernel. The file ENT section is the verification
    // and semantic source; the half-open conversion live_end + 1 happens at the
    // write site below.
    // Before compute, populate the NOD object mirror from g_ir_instrs. The loader
    // builds the same mirror, so ENT bytes match the loader's view.
    populate_nod_objects()
    ccr_timing("nod_mirror")
    // The corec existence-field producer builds the table (and appends the
    // anonymous entries) before save_ccr; only rebuild when no producer ran.
    if g_entries_prepared == 0:
        compute_live_ranges()
    ccr_timing("live_ranges")

    // EDG content is collected first because NOD adjacency and segment sizes
    // depend on it. g_df_edges is an in-memory head-inserted list; walking nodes
    // in order builds each node's contiguous out-edge range (first_edge is the
    // prefix sum).
    edge_counts := alloc((g_ir_instr_count + 8) * 8)
    edge_offs := alloc((g_ir_instr_count + 8) * 8)
    edge_total := ccr_collect_edges(edge_counts, edge_offs)
    if edge_total < 0:
        return -1
    edge_buf : string, mut = ""
    if edge_total > 0:
        edge_buf = alloc(edge_total * 8)
        ccr_fill_edge_buf(edge_buf, edge_offs)
    ccr_timing("edges")

    tsz := calc_ccr_size(edge_total)
    ccr_timing("size_calc")
    buf := alloc(tsz)
    pos: mut = 0

    // Header（16B）
    buf_write_u32(buf, pos, CCR_MAGIC)
    pos = pos + 4
    buf_write_u32(buf, pos, CCR_V12_VERSION)
    pos = pos + 4
    buf_write_u32(buf, pos, CCR_V12_SEG_COUNT)
    pos = pos + 4
    // Header flags describe the program, not the integer representation.
    // Raw-int build mode is a SYSTEM property and is passed to corearch via
    // --raw-int, never through this word.
    buf_write_u32(buf, pos, ccr_compute_header_flags())
    pos = pos + 4

    // 段体大小（与 calc_ccr_size 同一来源逐段一致；canonical order）
    s_str := ccr_str_seg_size()
    s_type := ccr_type_seg_size()      // 内容（缓冲长度）
    s_iface := ccr_iface_seg_size()    // 内容（缓冲长度）
    s_sym := ccr_sym_seg_size()
    s_nod := ccr_nod_seg_size()
    s_ent := ccr_ent_seg_size()
    s_edg := ccr_edg_seg_size(edge_total)
    s_case := ccr_case_seg_size()
    ccr_timing("seg_sizes")

    // Seg table（8 × 12B；offset = 前段尾，从段表后起；规范序 tag 1..8）
    o_str: mut = 16 + CCR_V12_SEG_COUNT * 12
    o_type: mut = o_str + s_str
    o_iface: mut = o_type + s_type
    o_sym: mut = o_iface + s_iface
    o_nod: mut = o_sym + s_sym
    o_ent: mut = o_nod + s_nod
    o_edg: mut = o_ent + s_ent
    o_case: mut = o_edg + s_edg

    buf_write_u32(buf, pos, CCR_V12_SEG_STR)
    buf_write_u32(buf, pos + 4, o_str)
    buf_write_u32(buf, pos + 8, s_str)
    pos = pos + 12
    buf_write_u32(buf, pos, CCR_V12_SEG_TYPE)
    buf_write_u32(buf, pos + 4, o_type)
    buf_write_u32(buf, pos + 8, s_type)
    pos = pos + 12
    buf_write_u32(buf, pos, CCR_V12_SEG_IFACE)
    buf_write_u32(buf, pos + 4, o_iface)
    buf_write_u32(buf, pos + 8, s_iface)
    pos = pos + 12
    buf_write_u32(buf, pos, CCR_V12_SEG_SYM)
    buf_write_u32(buf, pos + 4, o_sym)
    buf_write_u32(buf, pos + 8, s_sym)
    pos = pos + 12
    buf_write_u32(buf, pos, CCR_V12_SEG_NOD)
    buf_write_u32(buf, pos + 4, o_nod)
    buf_write_u32(buf, pos + 8, s_nod)
    pos = pos + 12
    buf_write_u32(buf, pos, CCR_V12_SEG_ENT)
    buf_write_u32(buf, pos + 4, o_ent)
    buf_write_u32(buf, pos + 8, s_ent)
    pos = pos + 12
    buf_write_u32(buf, pos, CCR_V12_SEG_EDG)
    buf_write_u32(buf, pos + 4, o_edg)
    buf_write_u32(buf, pos + 8, s_edg)
    pos = pos + 12
    buf_write_u32(buf, pos, CCR_V12_SEG_CASE)
    buf_write_u32(buf, pos + 4, o_case)
    buf_write_u32(buf, pos + 8, s_case)
    pos = pos + 12
    ccr_timing("header")

    // === STR: strings ===
    buf_write_u32(buf, pos, g_str_count)
    pos = pos + 4
    si: mut = 0
    loop:
        if si >= g_str_count:
            break
        sl := istr_len(si)
        buf_write_u32(buf, pos, sl)
        pos = pos + 4
        ci: mut = 0
        loop:
            if ci >= sl:
                break
            byteStore(buf, pos, str_load8(si, ci))
            pos = pos + 1
            ci = ci + 1
        si = si + 1

    ccr_timing("str")
    // === TYPE(2): copy the prepared segment buffer. Content is built by
    // corec-only ccr_types.cr ccr_type_prepare_save; this file only copies it.
    // 缓冲含首字段 row_count，因此大小 == ccr_type_seg_size()（同一来源）。空缓冲 =
    // 未装填（调用点漏调 prepare），因此拒绝落盘：不得产出两小节缺席的
    // 半成品文件（判定约定；记录表恒含原生 9 行，空缓冲只可能是程序错误）。
    if g_ccr_type_seg_len <= 0:
        return -1
    ct: mut = 0
    loop:
        if ct >= g_ccr_type_seg_len:
            break
        byteStore(buf, pos, byteLoad(g_ccr_type_seg, ct))
        pos = pos + 1
        ct = ct + 1

    ccr_timing("type")
    // === IFACE(3): copy the prepared segment buffer. Content is built by
    // corec-only ccr_iface_populate and ccr_iface_seg_build in ccr_types.cr;
    // this file only copies it.
    // 缓冲含首字段 native_count，因此大小 == ccr_iface_seg_size()（同一来源）。空缓冲 =
    // 未装填（调用点漏调 prepare），因此拒绝落盘（不得产出五小节缺席的半成品；
    // 条目表恒 16 行，因此空缓冲只可能是程序错误，判定约定）。
    if g_ccr_iface_seg_len <= 0:
        return -1
    ict: mut = 0
    loop:
        if ict >= g_ccr_iface_seg_len:
            break
        byteStore(buf, pos, byteLoad(g_ccr_iface_seg, ict))
        pos = pos + 1
        ict = ict + 1
    ccr_timing("iface")

    // === SYM: globals（16B each: name u32, type u32, init_val i64）===
    // The global record stores type, not var_idx: var_idx always equals the row
    // order because reg_one_global creates one var row per global and keeps row
    // order in lockstep. The check below rejects a mismatch, so a future layout
    // change cannot silently produce a file with the wrong row order. Global rows
    // are the prefix 0..G-1 of the var namespace.
    buf_write_u32(buf, pos, g_ir_global_count)
    pos = pos + 4
    gi: mut = 0
    loop:
        if gi >= g_ir_global_count:
            break
        if backendGlobalVarAt(gi) != gi:
            return -1
        buf_write_u32(buf, pos, backendGlobalNodeAt(gi))
        pos = pos + 4     // name
        buf_write_u32(buf, pos, irv_type(gi))
        pos = pos + 4                   // type
        buf_write_i64(buf, pos, backendGlobalInitAt(gi))
        pos = pos + 8 // init_val
        gi = gi + 1

    // === SYM: functions ===
    // Header 28B plus param_ents plus the var declaration area. The function
    // instruction range is stored directly in the header; var_start/count are
    // derived from the declaration-area cursor. Variable rows are in creation
    // order, and the first param_count rows are parameters.
    // The guard is positional: each function declaration block must start at the
    // prefix sum (global rows plus previous function var counts), and blocks must
    // cover g_ir_vars without gaps. A count-only check cannot detect a block
    // shifted by one row when the total is unchanged; that would silently shift
    // file row order and corrupt the ENT var_id namespace. A mismatch means the
    // function was not emitted in order and the file is rejected.
    vcursor: mut = g_ir_global_count
    buf_write_u32(buf, pos, g_ir_func_count)
    pos = pos + 4
    fi: mut = 0
    loop:
        if fi >= g_ir_func_count:
            break
        vc := decodeField(g_ir_func_var_count, fi * 8, signedLittleEndianField(8))
        vs := decodeField(g_ir_func_var_start, fi * 8, signedLittleEndianField(8))
        if vs != vcursor:
            return -1
        // 声明区起点 != 前缀累计 -> 记录顺序错位
        vcursor = vcursor + vc
        pc := decodeField(g_ir_func_param_count, fi * 8, signedLittleEndianField(8))
        if pc > vc:
            return -1
        // 条目块界实回填（内核 compute_live_ranges 已先行），函数条目
        // 块 = ENT 文件序连续段 [es, es+ec)（SYM func 与 REG 根记录同源双写；
        // loader 块对照消费：pcnt==0 ↔ -1、ffe == 块首、fle == 块末）
        es := decodeField(g_ir_func_entry_start, fi * 8, signedLittleEndianField(8))
        ec := decodeField(g_ir_func_entry_count, fi * 8, signedLittleEndianField(8))
        fe2: mut = -1
        le2: mut = -1
        if ec > 0:
            fe2 = es
            le2 = es + ec - 1
        buf_write_u32(buf, pos, decodeField(g_ir_func_name_idx, fi * 8, signedLittleEndianField(8)))
        pos = pos + 4
        buf_write_u32(buf, pos, pc)
        pos = pos + 4
        buf_write_u32(buf, pos, decodeField(g_ir_func_ret_type, fi * 8, signedLittleEndianField(8)))
        pos = pos + 4
        buf_write_u32(buf, pos, decodeField(g_ir_func_instr_start, fi * 8, signedLittleEndianField(8)))
        pos = pos + 4
        buf_write_u32(buf, pos, decodeField(g_ir_func_instr_count, fi * 8, signedLittleEndianField(8)))
        pos = pos + 4
        buf_write_i32(buf, pos, fe2)
        pos = pos + 4
        buf_write_i32(buf, pos, le2)
        pos = pos + 4
        // param_ents 实回填：参数入参条目 = 该参数 var 的 def=-1 条目 id
        // （函数内被重定值/从未引用 -> -1；头注释 3.2 语义）。loader 只做
        // 界拒绝（pid < -1），与 ENT 的一致性由 Python 侧/测试网对照。
        pp: mut = 0
        loop:
            if pp >= pc:
                break
            buf_write_i32(buf, pos, ccr_param_entry_id(vs + pp, es, ec))
            pos = pos + 4
            pp = pp + 1
        // var 声明区（记录顺序声明，name/type；ENT存在即声明的名称/类型投影）
        buf_write_u32(buf, pos, vc)
        pos = pos + 4
        vv: mut = 0
        loop:
            if vv >= vc:
                break
            row := vs + vv
            if row < 0 || row >= g_ir_var_count:
                return -1
            buf_write_u32(buf, pos, irv_name(row))
            pos = pos + 4
            buf_write_u32(buf, pos, irv_type(row))
            pos = pos + 4
            vv = vv + 1
        fi = fi + 1
    if vcursor != g_ir_var_count:
        return -1
    // 末块未铺满命名空间 -> 洞

    // === SYM: string constants ===
    buf_write_u32(buf, pos, g_ir_str_const_count)
    pos = pos + 4
    sci: mut = 0
    loop:
        if sci >= g_ir_str_const_count:
            break
        buf_write_u32(buf, pos, decodeField(g_ir_str_consts, sci * 8, signedLittleEndianField(8)))
        pos = pos + 4
        sci = sci + 1

    // === SYM: structs ===
    buf_write_u32(buf, pos, g_struct_count)
    pos = pos + 4
    sti: mut = 0
    loop:
        if sti >= g_struct_count:
            break
        fc := si_field_count(sti)
        buf_write_u32(buf, pos, si_name(sti))
        pos = pos + 4
        buf_write_u32(buf, pos, fc)
        pos = pos + 4
        fii: mut = 0
        loop:
            if fii >= fc:
                break
            buf_write_u32(buf, pos, si_field_name(sti, fii))
            pos = pos + 4
            buf_write_u32(buf, pos, si_field_type(sti, fii))
            pos = pos + 4
            fii = fii + 1
        sti = sti + 1

    // === SYM: enums ===
    buf_write_u32(buf, pos, g_enum_count)
    pos = pos + 4
    ei2: mut = 0
    loop:
        if ei2 >= g_enum_count:
            break
        vc := ei_variant_count(ei2)
        buf_write_u32(buf, pos, ei_name(ei2))
        pos = pos + 4
        buf_write_u32(buf, pos, vc)
        pos = pos + 4
        vi2: mut = 0
        loop:
            if vi2 >= vc:
                break
            tcnt := ei_variant_type_count(ei2, vi2)
            buf_write_u32(buf, pos, ei_variant_name(ei2, vi2))
            pos = pos + 4
            buf_write_u32(buf, pos, tcnt)
            pos = pos + 4
            tf: mut = 0
            loop:
                if tf >= tcnt:
                    break
                buf_write_u32(buf, pos, ei_variant_type(ei2, vi2, tf))
                pos = pos + 4
                tf = tf + 1
            vi2 = vi2 + 1
        ei2 = ei2 + 1

    // === SYM: opt_meta ===
    // v10 never serializes g_opt_meta. The field is a fixed zero count so the
    // SYM body remains byte-stable; nonzero counts are rejected on load. Register
    // assignments are an instance-side optimization result, not a program fact.
    buf_write_u32(buf, pos, 0)
    pos = pos + 4

    ccr_timing("sym")
    // === NOD: instructions ===
    // 40B each. NOD id is file order and equals global instruction order. Each
    // record has the eight semantic fields plus first_edge and edge_count for the
    // adjacency range. Packed layout carriers use src2/src3/dest: field byte
    // offset and storage width, array element stride, and the pre-scaled slice
    // low bound. IR_DEREF/IR_STORE_PTR still store only the runtime-base
    // reference. EDG is written from edge_buf after the NOD body.
    buf_write_u32(buf, pos, g_ir_instr_count)
    pos = pos + 4
    ii: mut = 0
    loop:
        if ii >= g_ir_instr_count:
            break
        nop := iri_op(ii)
        buf_write_u32(buf, pos, nop)
        pos = pos + 4
        buf_write_i32(buf, pos, iri_dest(ii))
        pos = pos + 4
        // s1 is 64-bit so IR_CONST large int constants and float bit patterns are
        // not truncated to 32 bits.
        buf_write_i64(buf, pos, iri_s1(ii))
        pos = pos + 8
        ns2: mut = iri_s2(ii)
        ns3: mut = iri_s3(ii)
        if nop == IR_DEREF || nop == IR_STORE_PTR:
            // allocation byte size is a target fact; the semantic flag records
            // that a runtime bound exists and corearch recomputes the size
            ns3 = 0
        buf_write_i32(buf, pos, ns2)
        pos = pos + 4
        buf_write_i32(buf, pos, ns3)
        pos = pos + 4
        // type_id: TYPE row (-1 = none). flags: semantic node features only.
        tid1: mut = -1
        if ii < g_ccr_nod_type_count:
            tid1 = buf_read_i32(g_ccr_nod_type, ii * 4)
        buf_write_i32(buf, pos, tid1)
        pos = pos + 4
        fl1: mut = 0
        if ii < g_ccr_nod_flags_count:
            fl1 = buf_read_u32(g_ccr_nod_flags, ii * 4)
        buf_write_u32(buf, pos, fl1)
        pos = pos + 4
        buf_write_u32(buf, pos, decodeField(edge_offs, ii * 8, signedLittleEndianField(8)))
        pos = pos + 4   // first_edge
        buf_write_u32(buf, pos, decodeField(edge_counts, ii * 8, signedLittleEndianField(8)))
        pos = pos + 4 // edge_count
        ii = ii + 1

    ccr_timing("nod")
    // === ENT: entries（56B each；内存闭区间 -> 盘上：version 组内序数、live_end+1 半开，
    // 后八个槽 = 存在格七字段的载体；home 不落盘）===
    // 版本序数：每 var 一张计数槽（var 全局槽 id 唯一属一个函数，组内序 = 全局序）
    buf_write_u32(buf, pos, g_entry_count)
    pos = pos + 4
    vcnt : string, mut = alloc((g_ir_var_count + 8) * 8)
    vz: mut = 0
    loop:
        if vz >= g_ir_var_count + 8:
            break
        encodeField(vcnt, vz * 8, 0, littleEndianField(8))
        vz = vz + 1
    ej: mut = 0
    loop:
        if ej >= g_entry_count:
            break
        ev := ccr_ent_var(ej)
        ed := ccr_ent_def(ej)
        els := ccr_ent_ls(ej)
        ele := ccr_ent_le(ej)
        efl := ccr_ent_flags(ej)
        // Anonymous entries (var_id = -1) use producing-node identity; their
        // version is always 1 and they must not index the per-var counter.
        ord: mut = 1
        if ev >= 0:
            ord = decodeField(vcnt, ev * 8, signedLittleEndianField(8)) + 1
            encodeField(vcnt, ev * 8, ord, littleEndianField(8))
        buf_write_i32(buf, pos, ev)
        pos = pos + 4      // var_id
        buf_write_u32(buf, pos, ord)
        pos = pos + 4     // version（1-based）
        buf_write_i32(buf, pos, ed)
        pos = pos + 4      // def_nod（-1 = 无定值）
        buf_write_u32(buf, pos, els)
        pos = pos + 4     // live_start（含定值）
        buf_write_u32(buf, pos, ele + 1)
        pos = pos + 4 // live_end（半开 = 内存闭区间 +1）
        buf_write_u32(buf, pos, efl)
        pos = pos + 4     // flags（bit0 退役 = 0）
        buf_write_u32(buf, pos, ccr_ent_identity_kind(ej))
        pos = pos + 4     // identity_kind
        buf_write_i32(buf, pos, ccr_ent_identity_id(ej))
        pos = pos + 4     // identity_id（var id 或产生节点 id）
        buf_write_u32(buf, pos, ccr_ent_recipe(ej))
        pos = pos + 4     // recipe
        buf_write_u32(buf, pos, ccr_ent_authority(ej))
        pos = pos + 4     // authority
        buf_write_u32(buf, pos, ccr_ent_location_kind(ej))
        pos = pos + 4     // location_kind（逻辑位置域）
        buf_write_i32(buf, pos, ccr_ent_location_ref(ej))
        pos = pos + 4     // location_ref（逻辑描述子，非机器地址/寄存器号）
        buf_write_u32(buf, pos, ccr_ent_persistence(ej))
        pos = pos + 4     // persistence
        buf_write_u32(buf, pos, ccr_ent_replicability(ej))
        pos = pos + 4     // replicability
        ej = ej + 1

    ccr_timing("ent")
    // === EDG: edges ===
    // 8B each: {to_nod u32, kind u32}. The source node is implicit: node i's
    // outgoing edges are the contiguous range [first_edge, first_edge+edge_count).
    // edge_buf holds the flat records from the collection pass, packed as
    // to + kind*2^32; this loop unpacks them into u32 pairs.
    buf_write_u32(buf, pos, edge_total)
    pos = pos + 4
    ei3: mut = 0
    loop:
        if ei3 >= edge_total:
            break
        ev := decodeField(edge_buf, ei3 * 8, signedLittleEndianField(8))
        buf_write_u32(buf, pos, ev % 4294967296)
        pos = pos + 4   // to_nod
        buf_write_u32(buf, pos, ev / 4294967296)
        pos = pos + 4   // kind
        ei3 = ei3 + 1

    ccr_timing("edg")
    // === CASE: 24B records from g_ccr_case. CASE is last because targets may
    // reference every NOD label and string cases may reference every STR entry.
    buf_write_u32(buf, pos, g_ccr_case_count)
    pos = pos + 4
    ci3: mut = 0
    loop:
        if ci3 >= g_ccr_case_count:
            break
        cbase := ci3 * CCR_V12_CASE_DISK
        buf_write_i64(buf, pos, decodeField(g_ccr_case, cbase + CCR_CASE_VALUE, signedLittleEndianField(8)))
        pos = pos + 8
        buf_write_u32(buf, pos, decodeField(g_ccr_case, cbase + CCR_CASE_KIND, littleEndianField(4)))
        pos = pos + 4
        buf_write_i32(buf, pos, decodeField(g_ccr_case, cbase + CCR_CASE_STR, signedLittleEndianField(4)))
        pos = pos + 4
        buf_write_i32(buf, pos, decodeField(g_ccr_case, cbase + CCR_CASE_TARGET, signedLittleEndianField(4)))
        pos = pos + 4
        buf_write_u32(buf, pos, decodeField(g_ccr_case, cbase + CCR_CASE_FLAGS, littleEndianField(4)))
        pos = pos + 4
        ci3 = ci3 + 1

    // The size calculator and the writer are two independent walks. A mismatch
    // means a section changed without updating calc_ccr_size; refuse to write a
    // truncated or over-long image.
    if pos != tsz:
        return -1

    // Use syscall directly (writeFile uses strlen which stops at null)
    fd := syscall3(2, path, 577, 420)  // open(O_WRONLY|O_CREAT|O_TRUNC, 0644)
    if fd < 0:
        return -1
    written: mut = 0
    ccr_timing("case")
    written = syscall3(1, fd, buf, tsz)  // write(fd, buf, tsz)
    r2 := syscall3(3, fd, 0, 0)  // close(fd)
    ccr_timing("write")
    if written != tsz:
        return -1
    return 0

//  测试钩子（corec ccr --inject-var-shift 测试钩子；真实构建路径永不调用）：
// func0 var 声明区起点左移 1 行（globals >= 1 时新块 [vs-1, vs-1+vc0) 恒留在
// 命名空间内，行首行被 globals 末行顶替、行尾少写 func0 末行）。Σ 计数级
// 检查（Σ func var_count == g_ir_var_count，总量守恒）察觉不到；位置级检查
// (vs == prefix sum) must reject the save; otherwise a future out-of-order
// function emission would silently shift row order.
fn inject_var_shift() -> int:
    if g_ir_func_count < 1:
        return 1
    vs := decodeField(g_ir_func_var_start, 0, signedLittleEndianField(8))
    if vs < 1:
        return 1
    // 无 globals 行可借位 -> 注入前置不满足
    encodeField(g_ir_func_var_start, 0, vs - 1, littleEndianField(8))
    return 0

// Load: v12 only. Validate the header and canonical segment table, reject
// out-of-range segments, and reject every version other than 0x000A0000 (the
// historical v9 wire id is rejected outright). The table has 9 segments in
// canonical order. All nine are required; ENT may carry an empty record table
// but its 4B count is present.
// Loader output is semantic objects plus guards. The linear NOD-to-g_ir_instrs
// rebuild is outside this file: build_linear_schedule in regalloc.cr is called by
// backendEntry.cr (targets/x86_64/linux/elf) after a successful load.
// Parse order (canonical file order, forward-only cursor):
// STR -> TYPE (rebuild type rows/terms and the term index) -> IFACE (rebuild the
// interface tables from STR indices and TYPE/term domains) -> SYM (globals and
// funcs rebuild the var namespace; fn_meta stays local for ENT/REG) -> NOD (40B;
// eight semantic fields into g_v7_nod_sem, adjacency into g_v7_nod_meta) -> ENT
// (56B to the in-memory table; version dropped, half-open live_end closed) -> case
// (derive nstart/ncount and function instruction bounds) -> EDG (contiguous
// ranges and topology checks into g_v7_edges) -> CASE.
// The segment table validates boundaries and contiguity only. Every body is
// consumed from the running cursor; there is no seek back to a table offset.
// Guards use only NOD counts, adjacency, and REG-derived bounds; the loader does
// not depend on the linear stream.

fn load_ccr(state: &mut CompilerState, data: string, fsize: int) -> int:
    if fsize < 16:
        return -1
    // header

    pos: mut = 0

    // Magic
    magic := buf_read_u32(data, pos)
    pos = pos + 4
    if magic != CCR_MAGIC:
        return -1

    // Version: v12 only, with no compatibility or conversion path.
    ver := buf_read_u32(data, pos)
    pos = pos + 4
    if ver != CCR_V12_VERSION:
        return -1

    // Seg count + header flags
    seg_cnt := buf_read_u32(data, pos)
    pos = pos + 4
    rsv := buf_read_u32(data, pos)
    pos = pos + 4
    if seg_cnt != CCR_V12_SEG_COUNT:
        return -1
    // Only PORTABLE/SYSTEM/CONCURRENT (bits 0..2) are defined; reserved bits
    // must be zero. PORTABLE excludes SYSTEM; CONCURRENT implies SYSTEM.
    if rsv > CCR_FLAG_KNOWN_MASK:
        return -1
    // Exactly one of PORTABLE/SYSTEM must be set. A zero header would leave the
    // program's system-boundary status undefined, so it is rejected rather than
    // documented as an implicit mode.
    if (rsv % 4) != CCR_FLAG_PORTABLE && (rsv % 4) != CCR_FLAG_SYSTEM:
        return -1
    if (rsv % 2 == 1) && ((rsv / CCR_FLAG_SYSTEM) % 2 == 1):
        return -1
    if (rsv % 2 == 1) && ((rsv / CCR_FLAG_CONCURRENT) % 2 == 1):
        return -1
    if ((rsv / CCR_FLAG_CONCURRENT) % 2 == 1) && ((rsv / CCR_FLAG_SYSTEM) % 2 == 0):
        return -1
    if seg_cnt > (fsize - 16) / 12:
        return -1

    // Segment table: canonical layout. tag must equal the row number (1..8),
    // offset must equal the previous segment end, and segments must stay in
    // bounds. The loader rejects any non-canonical layout.
    seg_off1: mut = 0
    seg_off2: mut = 0
    seg_off3: mut = 0
    seg_off4: mut = 0
    seg_off5: mut = 0
    seg_off6: mut = 0
    seg_off7: mut = 0
    seg_off8: mut = 0
    seg_end1: mut = 0
    seg_end2: mut = 0
    seg_end3: mut = 0
    seg_end4: mut = 0
    seg_end5: mut = 0
    seg_end6: mut = 0
    seg_end7: mut = 0
    seg_end8: mut = 0
    have1: mut = 0
    have2: mut = 0
    have3: mut = 0
    have4: mut = 0
    have5: mut = 0
    have6: mut = 0
    have7: mut = 0
    have8: mut = 0
    cursor: mut = 16 + seg_cnt * 12
    ri: mut = 0
    loop:
        if ri >= seg_cnt:
            break
        if !ccr_has_bytes(pos, 12, fsize):
            return -1
        tg := buf_read_u32(data, pos)
        pos = pos + 4
        soff := buf_read_u32(data, pos)
        pos = pos + 4
        ssz := buf_read_u32(data, pos)
        pos = pos + 4
        if tg < 1 || tg > CCR_V12_SEG_COUNT:
            return -1
        if tg != ri + 1:
            return -1
        // 规范 tag 序
        if soff != cursor:
            return -1
        // 段体连续
        if ssz > fsize - cursor:
            return -1
        // 越界拒绝
        // 重复 tag 防御（规范序下不可能，双保险）
        if tg == 1:
            if have1 != 0:
                return -1
            seg_off1 = soff
            seg_end1 = soff + ssz
            have1 = 1
        if tg == 2:
            if have2 != 0:
                return -1
            seg_off2 = soff
            seg_end2 = soff + ssz
            have2 = 1
        if tg == 3:
            if have3 != 0:
                return -1
            seg_off3 = soff
            seg_end3 = soff + ssz
            have3 = 1
        if tg == 4:
            if have4 != 0:
                return -1
            seg_off4 = soff
            seg_end4 = soff + ssz
            have4 = 1
        if tg == 5:
            if have5 != 0:
                return -1
            seg_off5 = soff
            seg_end5 = soff + ssz
            have5 = 1
        if tg == 6:
            if have6 != 0:
                return -1
            seg_off6 = soff
            seg_end6 = soff + ssz
            have6 = 1
        if tg == 7:
            if have7 != 0:
                return -1
            seg_off7 = soff
            seg_end7 = soff + ssz
            have7 = 1
        if tg == 8:
            if have8 != 0:
                return -1
            seg_off8 = soff
            seg_end8 = soff + ssz
            have8 = 1
        cursor = soff + ssz
        ri = ri + 1

    
// All eight segments are required in v12. TYPE/IFACE are content segments;
    // ENT/EDG/CASE are structural. There is no "absent = empty" variant.
    if have1 == 0 || have2 == 0 || have3 == 0 || have4 == 0 || have5 == 0:
        return -1
    if have6 == 0 || have7 == 0 || have8 == 0:
        return -1
    if cursor != fsize:
        return -1
    // 无尾随字节（最后一段尾 == 文件大小）

    // 状态重置（corearch 单次加载；保持可重入）
    g_str_count = 0
    g_ir_var_count = 0
    g_ir_instr_count = 0
    g_ir_func_count = 0
    g_ir_str_const_count = 0
    g_struct_count = 0
    g_enum_count = 0
    g_sg_count = 0
    g_ir_global_count = 0
    g_opt_meta_count = 0
    g_ent_loaded = 0
    g_entry_count = 0
    g_v7_edge_count = 0
    g_v7_nod_count = 0   // NOD 对象缓冲计数（NOD 段载入后置位）
    g_ccr_case = ""
    g_ccr_case_count = 0
    // TYPE 段有真实内存表（g_types 记录表 + 项层 g_type_terms/
    // g_tt_index），复位在 TYPE 段解析处（记录表大小随段内容，且需与项层 memo
    // 同步作废；见该段注释）。
    // IFACE 段同理有真实内存表（g_iface_entries/g_iface_shape_*/
    // g_ifaces/g_impl_for/g_methods），计数复位在此（表缓冲随段内容重建；
    // g_iface_registry_ok 清 0 = 表未建立，本段解析末尾置 1 = 段真源）。
    g_iface_count = 0
    g_iface_entry_count = 0
    g_iface_registry_ok = 0
    g_iface_shape_count = 0
    g_impl_for_count = 0
    state.methods.methodCount = 0

    // The table walk consumed exactly 16 + seg_cnt*12 bytes, so `pos` is
    // already at the first body (tag STR). Every block below continues from this
    // running cursor; the segment table only supplies boundary ends.
    // === STR: strings ===
    if !ccr_has_bytes(pos, 4, seg_end1):
        return -1
    str_cnt := buf_read_u32(data, pos)
    pos = pos + 4
    si: mut = 0
    loop:
        if si >= str_cnt:
            break
        if !ccr_has_bytes(pos, 4, seg_end1):
            return -1
        sl := buf_read_u32(data, pos)
        pos = pos + 4
        if !ccr_has_bytes(pos, sl, seg_end1):
            return -1
        // Allocate buffer for string content
        s := alloc(sl + 1)
        ci: mut = 0
        loop:
            if ci >= sl:
                break
            byteStore(s, ci, byteLoad(data, pos))
            pos = pos + 1
            ci = ci + 1
        byteStore(s, sl, 0)
        str_intern(s)
        si = si + 1
    if pos != seg_end1:
        return -1

    // === TYPE(2)：类型信息===
    //  字节：row_count -> 记录表（24B/条）-> term_count -> 项 DAG（40B/条；哈希
    // 不落盘、本处 tt_hash5 重算）。重建 = g_types 行 + g_type_terms 项 +
    // g_tt_index 索引重放（grow_tt_index -> tt_reindex）。
    // 逐条校验（违规 = 拒绝，不得当作空表或截断表，判定约定 C.5-3）：
    //   1 计数/长度自洽（计数 × 记录尺寸 <= 段余量）；2 段体恰两小节（行走完
    //   == seg_end2，无尾随字节）；3 tag in 0..10（TT_*）+ a..d >= -1；4 子项引用
    //   -1 或 < 自身行号（拓扑无环；标注槽按 tag 分派跳过，字段表见
    //   ccr_type_term_ref_ok，ATOM 的 b = 自类型表记录编号可达数千，不得误拒）。
    // 复位：记录表/项层（含引擎预算/memo/lits，见 tt_layer_reset 注记）全部作废
    // 重建（旧行号语义的缓存一并清；记录表大小随段内容，此处为唯一复位点）。
    // corearch 侧无桥接/checker 层：记录表 = 数据（消费者 = --dump-types 通道 +
    // 未来判定原语），本处不做语义解释。
    g_type_count = 0
    tt_layer_reset()
    if !ccr_has_bytes(pos, 4, seg_end2):
        return -1
    trow_cnt := buf_read_u32(data, pos)
    pos = pos + 4
    if trow_cnt > (seg_end2 - pos) / ESZ_TYPE_ROW:
        return -1
    grow_types(trow_cnt)
    trow: mut = 0
    loop:
        if trow >= trow_cnt:
            break
        if !ccr_has_bytes(pos, ESZ_TYPE_ROW, seg_end2):
            return -1
        encodeField(g_types, trow * ESZ_TYPE_ROW + OFF_TR_KIND, buf_read_i64(data, pos), littleEndianField(8))
        pos = pos + 8
        encodeField(g_types, trow * ESZ_TYPE_ROW + OFF_TR_DATA, buf_read_i64(data, pos), littleEndianField(8))
        pos = pos + 8
        encodeField(g_types, trow * ESZ_TYPE_ROW + OFF_TR_EXTRA, buf_read_i64(data, pos), littleEndianField(8))
        pos = pos + 8
        trow = trow + 1
    g_type_count = trow_cnt
    if !ccr_has_bytes(pos, 4, seg_end2):
        return -1
    tterm_cnt := buf_read_u32(data, pos)
    pos = pos + 4
    if tterm_cnt > (seg_end2 - pos) / ESZ_TYPE_TERM_DISK:
        return -1
    grow_type_terms(tterm_cnt + 1)
    tj: mut = 0
    loop:
        if tj >= tterm_cnt:
            break
        if !ccr_has_bytes(pos, ESZ_TYPE_TERM_DISK, seg_end2):
            return -1
        ttag := buf_read_i64(data, pos)
        pos = pos + 8
        ta := buf_read_i64(data, pos)
        pos = pos + 8
        tb := buf_read_i64(data, pos)
        pos = pos + 8
        tc2 := buf_read_i64(data, pos)
        pos = pos + 8
        td := buf_read_i64(data, pos)
        pos = pos + 8
        if ttag < 0 || ttag > TT_CONS:
            return -1
        if ta < -1 || tb < -1 || tc2 < -1 || td < -1:
            return -1
        if ccr_type_term_ref_ok(ttag, ta, tb, tc2, td, tj) == 0:
            return -1
        encodeField(g_type_terms, tj * ESZ_TYPE_TERM + OFF_TT_TAG, ttag, littleEndianField(8))
        encodeField(g_type_terms, tj * ESZ_TYPE_TERM + OFF_TT_A, ta, littleEndianField(8))
        encodeField(g_type_terms, tj * ESZ_TYPE_TERM + OFF_TT_B, tb, littleEndianField(8))
        encodeField(g_type_terms, tj * ESZ_TYPE_TERM + OFF_TT_C, tc2, littleEndianField(8))
        encodeField(g_type_terms, tj * ESZ_TYPE_TERM + OFF_TT_D, td, littleEndianField(8))
        encodeField(g_type_terms, tj * ESZ_TYPE_TERM + OFF_TT_HASH, tt_hash5(ttag, ta, tb, tc2, td), littleEndianField(8))
        g_type_term_count = tj + 1
        tj = tj + 1
    if pos != seg_end2:
        return -1
    // 段体恰两小节（无尾随字节）
    grow_tt_index(g_type_term_count + 1)        // 索引重建（cap 已清零 -> 必走重建）

    // === IFACE(3)：接口数据===
    // 重建 = g_iface_entries（条目表；并置 g_iface_registry_ok = 1，段 = corearch
    // 侧真源，防常量表覆盖段内容）+ g_iface_shape_names/terms + g_ifaces
    // （ESZ_IFACEINFO 布局；corearch 侧无 AST，因此节点槽恒 -1、项槽 = 段值）
    // + g_impl_for + g_methods。
    // 逐条校验（违规 = 拒绝；判定约定 C.5-3，不得当作空表或截断表）：
    //   1 五小节计数/长度自洽（计数 × 记录尺寸 <= 段余量）+ 行走完 == seg_end3（无尾随）；
    //   2 native_count == IFACE_ENTRY_COUNT（表内容 = 常量表，计数漂移 = 损坏）；
    //   3 跨段引用域：name_ni/type_ni/method_ni/mangled_ni in [0, g_str_count)（STR
    //      段先于本段解析）；ti_row in {-1} ∪ [0, g_type_count)；term in {-1} ∪ [0, tt_count())
    //      （TYPE(2) 段先于本段解析，因此两域已建立）；
    //   4 结构域：ak in 0..AK_NULL、method_count <= MAX_IFACE_METHODS、
    //      param_count <= MAX_IFACE_METHOD_PARAMS、self_mode in 0..3。
    // IFACE 段 = 纯信息（不参与 ELF 发射）；本段解析失败 = 整体拒绝（load_ccr -1）。
    if !ccr_has_bytes(pos, 4, seg_end3):
        return -1
    ifc_nat := buf_read_u32(data, pos)
    pos = pos + 4
    if ifc_nat != IFACE_ENTRY_COUNT:
        return -1
    if !ccr_has_bytes(pos, ifc_nat * 24, seg_end3):
        return -1
    g_iface_entries = alloc(ifc_nat * ESZ_IFACE_ENTRY)
    ifr: mut = 0
    loop:
        if ifr >= ifc_nat:
            break
        fak := buf_read_i32(data, pos)
        pos = pos + 4
        fti := buf_read_i32(data, pos)
        pos = pos + 4
        fname := buf_read_i32(data, pos)
        pos = pos + 4
        flit := buf_read_i32(data, pos)
        pos = pos + 4
        fops := buf_read_i64(data, pos)
        pos = pos + 8
        if fak < 0 || fak > AK_NULL:
            return -1
        // 原子类域
        if fti < -1 || fti >= g_type_count:
            return -1
        // 类型行引用域（跨段）
        if fname < 0 || fname >= g_str_count:
            return -1
        // 名字引用域（跨段）
        if flit < -1:
            return -1
        fo2 := ifr * ESZ_IFACE_ENTRY
        encodeField(g_iface_entries, fo2 + OFF_IE_AK, fak, littleEndianField(8))
        encodeField(g_iface_entries, fo2 + OFF_IE_TI, fti, littleEndianField(8))
        encodeField(g_iface_entries, fo2 + OFF_IE_NAME, fname, littleEndianField(8))
        encodeField(g_iface_entries, fo2 + OFF_IE_LIT, flit, littleEndianField(8))
        encodeField(g_iface_entries, fo2 + OFF_IE_OPS, fops, littleEndianField(8))
        ifr = ifr + 1
    g_iface_entry_count = ifc_nat
    g_iface_registry_ok = 1

    // 2 横切形状（名 ni + 形状项）
    if !ccr_has_bytes(pos, 4, seg_end3):
        return -1
    ifc_shn := buf_read_u32(data, pos)
    pos = pos + 4
    if ifc_shn > (seg_end3 - pos) / 8:
        return -1
    iface_shape_grow(ifc_shn)
    ifs: mut = 0
    loop:
        if ifs >= ifc_shn:
            break
        sname := buf_read_i32(data, pos)
        pos = pos + 4
        sterm := buf_read_i32(data, pos)
        pos = pos + 4
        if sname < 0 || sname >= g_str_count:
            return -1
        if sterm < 0 || sterm >= tt_count():
            return -1
        // 项引用域（跨段）
        encodeField(g_iface_shape_names, ifs * 8, sname, littleEndianField(8))
        encodeField(g_iface_shape_terms, ifs * 8, sterm, littleEndianField(8))
        ifs = ifs + 1
    g_iface_shape_count = ifc_shn

    // 3 用户接口（头 16B + 方法 80B × method_count）
    if !ccr_has_bytes(pos, 4, seg_end3):
        return -1
    ifc_usn := buf_read_u32(data, pos)
    pos = pos + 4
    if ifc_usn > (seg_end3 - pos) / 16:
        return -1
    grow_ifaces(ifc_usn)
    ifu: mut = 0
    loop:
        if ifu >= ifc_usn:
            break
        if !ccr_has_bytes(pos, 16, seg_end3):
            return -1
        uname := buf_read_i32(data, pos)
        pos = pos + 4
        umc := buf_read_i32(data, pos)
        pos = pos + 4
        ugc := buf_read_i32(data, pos)
        pos = pos + 4
        pos = pos + 4                                                    // pad（预留）
        if uname < 0 || uname >= g_str_count:
            return -1
        if umc < 0 || umc > MAX_IFACE_METHODS:
            return -1
        if ugc < 0:
            return -1
        if !ccr_has_bytes(pos, umc * 80, seg_end3):
            return -1
        ub := ifu * ESZ_IFACEINFO
        // 先清零整条记录（防上轮残留；节点槽/项槽的初值 = -1 由下方逐槽写）
        uz: mut = 0
        loop:
            if uz >= ESZ_IFACEINFO:
                break
            byteStore(g_ifaces, ub + uz, 0)
            uz = uz + 1
        encodeField(g_ifaces, ub + OFF_IF_NAME, uname, littleEndianField(8))
        encodeField(g_ifaces, ub + OFF_IF_METHOD_COUNT, umc, littleEndianField(8))
        encodeField(g_ifaces, ub + OFF_IF_GENERIC_COUNT, ugc, littleEndianField(8))
        ium: mut = 0
        loop:
            if ium >= umc:
                break
            mb := ub + OFF_IF_METHODS + ium * ESZ_IFMETHOD
            mname := buf_read_i32(data, pos)
            pos = pos + 4
            mpc := buf_read_i32(data, pos)
            pos = pos + 4
            msm := buf_read_i32(data, pos)
            pos = pos + 4
            mrt := buf_read_i32(data, pos)
            pos = pos + 4
            if mname < 0 || mname >= g_str_count:
                return -1
            if mpc < 0 || mpc > MAX_IFACE_METHOD_PARAMS:
                return -1
            if msm < 0 || msm > 3:
                return -1
            if mrt < -1 || mrt >= tt_count():
                return -1
            // 项引用域（跨段）
            encodeField(g_ifaces, mb + OFF_IFM_NAME, mname, littleEndianField(8))
            encodeField(g_ifaces, mb + OFF_IFM_PARAM_COUNT, mpc, littleEndianField(8))
            encodeField(g_ifaces, mb + OFF_IFM_SELF_MODE, msm, littleEndianField(8))
            encodeField(g_ifaces, mb + OFF_IFM_RET_TERM, mrt, littleEndianField(8))
            encodeField(g_ifaces, mb + OFF_IFM_RET_NODE, -1, littleEndianField(8))    // corearch 无 AST，因此节点槽恒 -1
            mq: mut = 0
            loop:
                if mq >= MAX_IFACE_METHOD_PARAMS:
                    break
                mt := buf_read_i32(data, pos)
                pos = pos + 4
                if mt < -1 || mt >= tt_count():
                    return -1
                // 项引用域（跨段）
                encodeField(g_ifaces, mb + OFF_IFM_PARAM_TERMS + mq * 8, mt, littleEndianField(8))
                encodeField(g_ifaces, mb + OFF_IFM_PARAM_NODES + mq * 8, -1, littleEndianField(8))     // 节点槽恒 -1
                mq = mq + 1
            mp: mut = 0
            loop:
                if mp >= MAX_IFACE_METHOD_PARAMS:
                    break
                mc2 := buf_read_i32(data, pos)
                pos = pos + 4            // 裸码（信息）
                if mc2 < -1:
                    return -1
                encodeField(g_ifaces, mb + OFF_IFM_PARAM_TYPES + mp * 8, mc2, littleEndianField(8))
                mp = mp + 1
            ium = ium + 1
        ifu = ifu + 1
    g_iface_count = ifc_usn

    // 4 impl 边（g_impl_for：{trait_ni, type_ni}，声明元数据）
    if !ccr_has_bytes(pos, 4, seg_end3):
        return -1
    ifc_imp := buf_read_u32(data, pos)
    pos = pos + 4
    if ifc_imp > (seg_end3 - pos) / 8:
        return -1
    grow_impl_for(ifc_imp)
    ifi: mut = 0
    loop:
        if ifi >= ifc_imp:
            break
        itr := buf_read_i32(data, pos)
        pos = pos + 4
        ity := buf_read_i32(data, pos)
        pos = pos + 4
        if itr < 0 || itr >= g_str_count:
            return -1
        if ity < 0 || ity >= g_str_count:
            return -1
        encodeField(g_impl_for, ifi * 16, itr, littleEndianField(8))
        encodeField(g_impl_for, ifi * 16 + 8, ity, littleEndianField(8))
        encodeField(g_impl_for_line, ifi * 8, 0, littleEndianField(8))
        ifi = ifi + 1
    g_impl_for_count = ifc_imp

    // 5 方法表（g_methods：{type_ni, method_ni, mangled_ni}，iface_find_method 数据源）
    if !ccr_has_bytes(pos, 4, seg_end3):
        return -1
    ifc_met := buf_read_u32(data, pos)
    pos = pos + 4
    if ifc_met > (seg_end3 - pos) / 12:
        return -1
    ifm: mut = 0
    loop:
        if ifm >= ifc_met:
            break
        mtn := buf_read_i32(data, pos)
        pos = pos + 4
        mmn := buf_read_i32(data, pos)
        pos = pos + 4
        mmg := buf_read_i32(data, pos)
        pos = pos + 4
        if mtn < 0 || mtn >= g_str_count:
            return -1
        if mmn < 0 || mmn >= g_str_count:
            return -1
        if mmg < 0 || mmg >= g_str_count:
            return -1
        methodRowSetType(state, ifm, mtn)
        methodRowSetName(state, ifm, mmn)
        methodRowSetMangled(state, ifm, mmg)
        methodRowSetLibrary(state, ifm, -1)
        ifm = ifm + 1
    state.methods.methodCount = ifc_met

    if pos != seg_end3:
        return -1
    // 五小节行走完 == 段体（无尾随字节）

    // === SYM: globals（16B each: name u32, type u32, init_val i64）===
    // var 命名空间重建（流式）：全局行 = 记录序 0..G-1（行名/型随本记录携带，
    // var rows are the same source); id = row order. Function declaration areas
    // follow in row order.
    if !ccr_has_bytes(pos, 4, seg_end4):
        return -1
    gc := buf_read_u32(data, pos)
    pos = pos + 4
    if gc > (seg_end4 - seg_off4) / ESZ_GLOBAL_DISK:
        return -1
    grow_ir_globals(gc)
    gi: mut = 0
    loop:
        if gi >= gc:
            break
        if !ccr_has_bytes(pos, ESZ_GLOBAL_DISK, seg_end4):
            return -1
        gname_ni := buf_read_i32(data, pos)
        pos = pos + 4
        gtype := buf_read_i32(data, pos)
        pos = pos + 4
        ginit_val := buf_read_i64(data, pos)
        pos = pos + 8
        // Cross-segment domains: name -> STR, type -> TYPE (-1 allowed).
        if gname_ni < 0 || gname_ni >= g_str_count:
            return -1
        if ccr_nod_type_ok(gtype) == 0:
            return -1
        grow_ir_vars(g_ir_var_count + 1)
        gvar := g_ir_var_count
        irv_set_name(gvar, gname_ni)
        irv_set_id(gvar, gvar)
        irv_set_type(gvar, gtype)
        g_ir_var_count = gvar + 1
        backendSetGlobalNode(gi, gname_ni)
        backendSetGlobalVar(gi, gvar)
        backendSetGlobalInit(gi, ginit_val)
        encodeField(g_ir_global_lib, gi * 8, -1, littleEndianField(8))
        g_ir_global_count = gi + 1
        gi = gi + 1

    // === SYM: funcs（28B 头 + param_ents + var 声明区）===
    // 头字段 = spec 3.2：name/param_count/ret_type/instr_start/instr_count/
    // first_ent/last_ent（本函数条目文件范围）。函数 NOD 范围直接落盘；
    // var_start = 声明区记录顺序游标。
    if !ccr_has_bytes(pos, 4, seg_end4):
        return -1
    func_cnt := buf_read_u32(data, pos)
    pos = pos + 4
    if func_cnt > (seg_end4 - pos) / ESZ_FUNC_HEAD_DISK:
        return -1
    grow_ir_func_meta(func_cnt)
    // func 记录临时元数据（ENT 块界校验用）：{first i64, last i64}
    fn_meta := alloc((func_cnt + 8) * 16)
    fi: mut = 0
    loop:
        if fi >= func_cnt:
            break
        if !ccr_has_bytes(pos, ESZ_FUNC_HEAD_DISK, seg_end4):
            return -1
        fname := buf_read_i32(data, pos)
        pos = pos + 4
        fpc := buf_read_u32(data, pos)
        pos = pos + 4
        fret := buf_read_i32(data, pos)
        pos = pos + 4
        fstart := buf_read_u32(data, pos)
        pos = pos + 4
        fcount := buf_read_u32(data, pos)
        pos = pos + 4
        ffe := buf_read_i32(data, pos)
        pos = pos + 4
        fle := buf_read_i32(data, pos)
        pos = pos + 4
        if fname < 0 || fname >= g_str_count:
            return -1
        if ccr_nod_type_ok(fret) == 0:
            return -1
        if fstart > 2147483647 || fcount > 2147483647:
            return -1
        if ffe < -1 || fle < -1 || (ffe == -1) != (fle == -1):
            return -1
        encodeField(g_ir_func_name_idx, fi * 8, fname, littleEndianField(8))
        encodeField(g_ir_func_param_count, fi * 8, fpc, littleEndianField(8))
        encodeField(g_ir_func_ret_type, fi * 8, fret, littleEndianField(8))
        encodeField(g_ir_func_instr_start, fi * 8, fstart, littleEndianField(8))
        encodeField(g_ir_func_instr_count, fi * 8, fcount, littleEndianField(8))
        encodeField(fn_meta, fi * 16, ffe, littleEndianField(8))
        encodeField(fn_meta, fi * 16 + 8, fle, littleEndianField(8))
        // param_ents（i32 each；内存无消费者，只做越界拒绝）
        pj: mut = 0
        loop:
            if pj >= fpc:
                break
            if !ccr_has_bytes(pos, 4, seg_end4):
                return -1
            pid := buf_read_i32(data, pos)
            pos = pos + 4
            if pid < -1:
                return -1
            pj = pj + 1
        // var 声明区（记录顺序 = 创建序，前 param_count 个 = 参数）
        if !ccr_has_bytes(pos, 4, seg_end4):
            return -1
        fvc := buf_read_u32(data, pos)
        pos = pos + 4
        if fpc > fvc:
            return -1
        if fvc > (seg_end4 - pos) / ESZ_VARDECL_DISK:
            return -1
        fvs2 := g_ir_var_count
        encodeField(g_ir_func_var_start, fi * 8, fvs2, littleEndianField(8))
        dj: mut = 0
        loop:
            if dj >= fvc:
                break
            if !ccr_has_bytes(pos, ESZ_VARDECL_DISK, seg_end4):
                return -1
            dname := buf_read_i32(data, pos)
            pos = pos + 4
            dtype := buf_read_i32(data, pos)
            pos = pos + 4
            if dname < 0 || dname >= g_str_count:
                return -1
            if ccr_nod_type_ok(dtype) == 0:
                return -1
            grow_ir_vars(g_ir_var_count + 1)
            drow := g_ir_var_count
            irv_set_name(drow, dname)
            irv_set_id(drow, drow)
            irv_set_type(drow, dtype)
            g_ir_var_count = drow + 1
            dj = dj + 1
        if g_ir_var_count - fvs2 != fvc:
            return -1
        encodeField(g_ir_func_var_count, fi * 8, fvc, littleEndianField(8))
        g_ir_func_count = fi + 1
        fi = fi + 1

    // === SYM: string constants（4B each）===
    if !ccr_has_bytes(pos, 4, seg_end4):
        return -1
    str_const_cnt := buf_read_u32(data, pos)
    pos = pos + 4
    if str_const_cnt > (seg_end4 - seg_off4) / 4:
        return -1
    grow_ir_str_consts(str_const_cnt)
    sci: mut = 0
    loop:
        if sci >= str_const_cnt:
            break
        if !ccr_has_bytes(pos, 4, seg_end4):
            return -1
        scv := buf_read_i32(data, pos)
        pos = pos + 4
        if scv < 0 || scv >= g_str_count:
            return -1
        encodeField(g_ir_str_consts, sci * 8, scv, littleEndianField(8))
        g_ir_str_const_count = sci + 1
        sci = sci + 1

    // === SYM: structs ===
    if !ccr_has_bytes(pos, 4, seg_end4):
        return -1
    struct_cnt := buf_read_u32(data, pos)
    pos = pos + 4
    if struct_cnt > (seg_end4 - seg_off4) / 8:
        return -1
    grow_structs(struct_cnt)
    g_struct_count = struct_cnt
    sti: mut = 0
    loop:
        if sti >= struct_cnt:
            break
        if !ccr_has_bytes(pos, 8, seg_end4):
            return -1
        sname_ni := buf_read_i32(data, pos)
        pos = pos + 4
        fc := buf_read_u32(data, pos)
        pos = pos + 4
        if sname_ni < 0 || sname_ni >= g_str_count:
            return -1
        // 字段数无硬上限（侧表承载），因此旧 MAX_STRUCT_FIELDS
        // 读回检查与 16 槽清零循环一并删除；段界核算保留（fc 越段，因此拒绝，判定约定）。
        if fc > (seg_end4 - pos) / 8:
            return -1
        encodeField(g_structs, sti * ESZ_STRUCTINFO + OFF_SI_NAME, sname_ni, littleEndianField(8))
        encodeField(g_structs, sti * ESZ_STRUCTINFO + OFF_SI_FIELD_COUNT, fc, littleEndianField(8))
        si_set_field_base(sti, g_si_f_used)
        // Zero generic slots
        encodeField(g_structs, sti * ESZ_STRUCTINFO + OFF_SI_GENERIC_COUNT, 0, littleEndianField(8))
        zgi: mut = 0
        loop:
            if zgi >= 4:
                break
            encodeField(g_structs, sti * ESZ_STRUCTINFO + OFF_SI_GENERIC_NAMES + zgi * 8, 0, littleEndianField(8))
            zgi = zgi + 1
        // Write field data（侧表；磁盘布局逐字段变长，格式不变）
        fi2: mut = 0
        loop:
            if fi2 >= fc:
                break
            fn_ni := buf_read_i32(data, pos)
            pos = pos + 4
            ft := buf_read_i32(data, pos)
            pos = pos + 4
            if fn_ni < 0 || fn_ni >= g_str_count:
                return -1
            if ccr_nod_type_ok(ft) == 0:
                return -1
            si_set_field_name(sti, fi2, fn_ni)
            si_set_field_type(sti, fi2, ft)
            fi2 = fi2 + 1
        si_commit_fields(sti, fc)
        sti = sti + 1

    // === SYM: enums ===
    if !ccr_has_bytes(pos, 4, seg_end4):
        return -1
    enum_cnt := buf_read_u32(data, pos)
    pos = pos + 4
    if enum_cnt > (seg_end4 - seg_off4) / 8:
        return -1
    grow_enums(enum_cnt)
    g_enum_count = enum_cnt
    ei: mut = 0
    loop:
        if ei >= enum_cnt:
            break
        if !ccr_has_bytes(pos, 8, seg_end4):
            return -1
        ename_ni := buf_read_i32(data, pos)
        pos = pos + 4
        vc := buf_read_u32(data, pos)
        pos = pos + 4
        if ename_ni < 0 || ename_ni >= g_str_count:
            return -1
        // 变体/携带值数无硬上限（侧表），因此两处旧检查与 16 槽清零
        // 循环删除；段界核算保留（判定约定）
        if vc > (seg_end4 - pos) / 8:
            return -1
        encodeField(g_enums, ei * ESZ_ENUMINFO + OFF_EI_NAME, ename_ni, littleEndianField(8))
        encodeField(g_enums, ei * ESZ_ENUMINFO + OFF_EI_VARIANT_COUNT, vc, littleEndianField(8))
        ei_set_variant_base(ei, g_ei_v_used)
        encodeField(g_enums, ei * ESZ_ENUMINFO + OFF_EI_GENERIC_COUNT, 0, littleEndianField(8))
        zgi2: mut = 0
        loop:
            if zgi2 >= 4:
                break
            encodeField(g_enums, ei * ESZ_ENUMINFO + OFF_EI_GENERIC_NAMES + zgi2 * 8, 0, littleEndianField(8))
            zgi2 = zgi2 + 1
        // Write variant data
        vi3: mut = 0
        loop:
            if vi3 >= vc:
                break
            vni := buf_read_i32(data, pos)
            pos = pos + 4
            tc := buf_read_u32(data, pos)
            pos = pos + 4
            if vni < 0 || vni >= g_str_count:
                return -1
            if tc > (seg_end4 - pos) / 4:
                return -1
            ei_set_variant_name(ei, vi3, vni)
            ei_set_variant_type_count(ei, vi3, tc)
            tf: mut = 0
            loop:
                if tf >= tc:
                    break
                tval := buf_read_i32(data, pos)
                pos = pos + 4
                if ccr_nod_type_ok(tval) == 0:
                    return -1
                ei_set_variant_type(ei, vi3, tf, tval)
                tf = tf + 1
            vi3 = vi3 + 1
        ei = ei + 1

    // === SYM: opt_meta ===
    // v10 has no optimization metadata channel. Only the zero-count placeholder
    // is legal; any nonzero count (or payload) is a target/instance fact smuggled
    // into the program carrier and must be rejected. g_opt_meta stays empty and is
    // populated in memory only by the instance allocator.
    if !ccr_has_bytes(pos, 4, seg_end4):
        return -1
    mc := buf_read_u32(data, pos)
    pos = pos + 4
    if mc != 0:
        return -1
    if pos != seg_end4:
        return -1

    // === NOD: instructions（40B each）===
    // loader 产出 = 对象载入 + 检查，32B
    // Semantic fields go to the kernel object buffer g_v7_nod_sem (the in-memory
    // record mirrors the disk record without adjacency, with the same offsets).
    // type_id is a TYPE row (-1 = none); flags is the semantic feature word.
    // src2/src3/dest are layout carriers for packed field/index operations and
    // opaque auxiliary ids elsewhere. Adjacency first_edge/edge_count go to
    // g_v7_nod_meta.
    // （EDG 段校验 + 对象数据 nod_edge_first/count 消费）。NOD->g_ir_instrs
    // 线性重建段已移出本函数（调度重建 = 实例事务 build_linear_schedule，
    // regalloc.cr，load 返回后、发射/分派前由入口调用）；g_ir_instrs/
    // g_ir_instr_count 本段不再触碰（重建段原写点全清）。
    if !ccr_has_bytes(pos, 4, seg_end5):
        return -1
    // instr_cnt consumers: ENT (live_end domain), REG (root span upper bound),
    // EDG (to_nod domain). It stays a local until those segments are consumed.
    instr_cnt := buf_read_u32(data, pos)
    pos = pos + 4
    if instr_cnt > (seg_end5 - seg_off5) / CCR_V12_NOD_DISK:
        return -1
    g_v7_nod_sem = alloc((instr_cnt + 8) * ESZ_NOD_SEM)
    g_v7_nod_meta = alloc((instr_cnt + 8) * ESZ_NOD_META)
    ii: mut = 0
    loop:
        if ii >= instr_cnt:
            break
        if !ccr_has_bytes(pos, CCR_V12_NOD_DISK, seg_end5):
            return -1
        opcode := buf_read_u32(data, pos)
        pos = pos + 4
        // v10 opcode table gate. Unknown or out-of-range opcodes are rejected
        // before any operand is interpreted; emit_instr has no generic fallthrough.
        if ccr_op_is_known(opcode) == 0:
            return -1
        dest := buf_read_i32(data, pos)
        pos = pos + 4
        s1 := buf_read_i64(data, pos)
        pos = pos + 8   // 修复 14：s1 64 位
        s2 := buf_read_i32(data, pos)
        pos = pos + 4
        s3 := buf_read_i32(data, pos)
        pos = pos + 4
        tid2 := buf_read_i32(data, pos)
        pos = pos + 4  // type_id（TYPE row；-1 = 无）
        fl2 := buf_read_u32(data, pos)
        pos = pos + 4  // flags（语义特性；非目标事实）
        // src2/src3 may not carry legacy v9 target facts. The writer normalizes
        // them; the loader rejects old/foreign files instead of silently accepting.
        if opcode == IR_ALLOC_ARRAY:
            if s2 < 0 || s3 != 0:
                return -1
        else if opcode == IR_ADDR_INDEX:
            if s3 < 0:
                return -1
        else if opcode == IR_DEREF || opcode == IR_STORE_PTR:
            if s3 != 0:
                return -1
        else if ccr_nod_src3_semantic(opcode) == 0:
            if s3 != 0:
                return -1
        nfe := buf_read_u32(data, pos)
        pos = pos + 4  // first_edge（邻接索引）
        nec := buf_read_u32(data, pos)
        pos = pos + 4  // edge_count
        // Reserved flag bits must be zero. A future feature bit needs a reader,
        // so rejecting here keeps old loaders from silently ignoring meaning.
        if fl2 > CCR_NOD_FLAG_KNOWN_MASK:
            return -1
        // 对象缓冲写（语义字段 = 盘字节镜像，由 cell_store/cell_store32 存储，
        // 存取经 nod_* 访问器 buf_read_* 符号扩展，数值与原重建段消费完全一致）
        encodeField(g_v7_nod_sem, ii * ESZ_NOD_SEM + OFF_NS_OP, opcode, littleEndianField(4))
        encodeField(g_v7_nod_sem, ii * ESZ_NOD_SEM + OFF_NS_DEST, dest, littleEndianField(4))
        encodeField(g_v7_nod_sem, ii * ESZ_NOD_SEM + OFF_NS_S1, s1, littleEndianField(8))
        encodeField(g_v7_nod_sem, ii * ESZ_NOD_SEM + OFF_NS_S2, s2, littleEndianField(4))
        encodeField(g_v7_nod_sem, ii * ESZ_NOD_SEM + OFF_NS_S3, s3, littleEndianField(4))
        encodeField(g_v7_nod_sem, ii * ESZ_NOD_SEM + OFF_NS_TYPE_ID, tid2, littleEndianField(4))
        encodeField(g_v7_nod_sem, ii * ESZ_NOD_SEM + OFF_NS_FLAGS, fl2, littleEndianField(4))
        encodeField(g_v7_nod_meta, ii * ESZ_NOD_META, nfe, littleEndianField(8))
        encodeField(g_v7_nod_meta, ii * ESZ_NOD_META + 8, nec, littleEndianField(8))
        ii = ii + 1
    g_v7_nod_count = instr_cnt
    if pos != seg_end5:
        return -1
    // Operand domains (vars, labels, strings, symbols) are graph facts that the
    // NOD segment must prove before any projection runs. This is the primary
    // rejection point; emitter-side guards are defensive only.
    if ccr_validate_nod_operands() != 0:
        return -1

    // Header SYSTEM/CONCURRENT bits must agree with the graph. This needs NOD
    // only, so it runs here (TYPE is already rebuilt; ENT/REG/EDG are not).
    if ccr_validate_header_flags(rsv) != 0:
        return -1

    // SYM owns the function node ranges in v12. The ranges must tile the whole
    // NOD space; a gap, overlap, or out-of-range span would make emission read
    // outside the graph. Zero-length functions are allowed and share a start.
    expected: mut = 0
    bfi: mut = 0
    loop:
        if bfi >= func_cnt:
            break
        fs := decodeField(g_ir_func_instr_start, bfi * 8, signedLittleEndianField(8))
        fc := decodeField(g_ir_func_instr_count, bfi * 8, signedLittleEndianField(8))
        if fs != expected:
            return -1
        if fc < 0 || fs + fc > instr_cnt:
            return -1
        expected = fs + fc
        bfi = bfi + 1
    if expected != instr_cnt:
        return -1

    // === ENT: entries（56B each -> 内存 56B 表）===
    // 盘上半开 live_end -> 内存闭区间 −1；version 字段不入内存（组内序可推）。
    // The last eight slots are the existence-structure fields (S26/E2): identity,
    // recipe, authority, location, persistence, replicability. They are loaded
    // verbatim after domain and relation validation. OFF_ENTRY_RUNTIME_HOME is
    // an instance-side allocator slot only: the loader initializes it to -1 and
    // never consumes a disk byte for it. Rebuilding that mapping is the
    // allocator's job after load.
    if have6 != 0:
        if !ccr_has_bytes(pos, 4, seg_end6):
            return -1
        ent_cnt := buf_read_u32(data, pos)
        pos = pos + 4
        if ent_cnt > (seg_end6 - seg_off6) / CCR_V12_ENT_DISK:
            return -1
        grow_entries(ent_cnt)
        eii: mut = 0
        loop:
            if eii >= ent_cnt:
                break
            if !ccr_has_bytes(pos, CCR_V12_ENT_DISK, seg_end6):
                return -1
            ev := buf_read_i32(data, pos)
            pos = pos + 4   // var_id
            evr := buf_read_u32(data, pos)
            pos = pos + 4  // version（盘上仅校验用）
            ed := buf_read_i32(data, pos)
            pos = pos + 4   // def_nod
            els := buf_read_u32(data, pos)
            pos = pos + 4  // live_start（含定值）
            ele := buf_read_u32(data, pos)
            pos = pos + 4  // live_end（半开）
            efl := buf_read_u32(data, pos)
            pos = pos + 4  // flags
            eik := buf_read_u32(data, pos)
            pos = pos + 4  // identity_kind
            eid := buf_read_i32(data, pos)
            pos = pos + 4  // identity_id
            erc := buf_read_u32(data, pos)
            pos = pos + 4  // recipe
            eau := buf_read_u32(data, pos)
            pos = pos + 4  // authority
            elk := buf_read_u32(data, pos)
            pos = pos + 4  // location_kind
            elr := buf_read_i32(data, pos)
            pos = pos + 4  // location_ref
            epn := buf_read_u32(data, pos)
            pos = pos + 4  // persistence
            erp := buf_read_u32(data, pos)
            pos = pos + 4  // replicability
            // Semantic validation: reject out-of-range values.
            if evr < 1:
                return -1
            if efl > 15:
                return -1
            // Bit0 is retired in v12 (recipe is a first-class slot); bits 4+
            // are reserved.
            if (efl % 2) != 0:
                return -1
            // var_id -1 is the anonymous identity path (producing-node
            // identity, tail block only). Any other negative id is corruption.
            if ev < -1 || ev >= g_ir_var_count:
                return -1
            if ev == -1 && efl != 0:
                return -1
            // var 命名空间 = SYM 行重建总量
            if els >= ele || ele > instr_cnt:
                return -1
            if ed >= 0:
                if ed >= instr_cnt:
                    return -1
                if ed != els:
                    return -1
                // 定值条目 live_start == def
            // Existence tuple: domain + the two field relations. A stale v11
            // file cannot reach this point because the version gate rejects it.
            if ent_existence_ok(ev, ed, eik, eid, erc, eau, elk, elr, epn, erp, instr_cnt) == 0:
                return -1
            // 内存闭区间表
            mo2 := eii * ESZ_ENTRY
            encodeField(g_ir_entries, mo2 + OFF_ENTRY_VAR, ev, littleEndianField(4))
            encodeField(g_ir_entries, mo2 + OFF_ENTRY_DEF, ed, littleEndianField(4))
            encodeField(g_ir_entries, mo2 + OFF_ENTRY_LS, els, littleEndianField(4))
            encodeField(g_ir_entries, mo2 + OFF_ENTRY_LE, ele - 1, littleEndianField(4))
            encodeField(g_ir_entries, mo2 + OFF_ENTRY_RUNTIME_HOME, -1, littleEndianField(4))
            encodeField(g_ir_entries, mo2 + OFF_ENTRY_FLAGS, efl, littleEndianField(4))
            encodeField(g_ir_entries, mo2 + OFF_ENTRY_IDENTITY_KIND, eik, littleEndianField(4))
            encodeField(g_ir_entries, mo2 + OFF_ENTRY_IDENTITY_ID, eid, littleEndianField(4))
            encodeField(g_ir_entries, mo2 + OFF_ENTRY_RECIPE, erc, littleEndianField(4))
            encodeField(g_ir_entries, mo2 + OFF_ENTRY_AUTHORITY, eau, littleEndianField(4))
            encodeField(g_ir_entries, mo2 + OFF_ENTRY_LOCATION_KIND, elk, littleEndianField(4))
            encodeField(g_ir_entries, mo2 + OFF_ENTRY_LOCATION_REF, elr, littleEndianField(4))
            encodeField(g_ir_entries, mo2 + OFF_ENTRY_PERSISTENCE, epn, littleEndianField(4))
            encodeField(g_ir_entries, mo2 + OFF_ENTRY_REPLICABILITY, erp, littleEndianField(4))
            g_entry_count = eii + 1
            eii = eii + 1
        // The record walk must consume the ENT body exactly (no trailing bytes).
        if pos != seg_end6:
            return -1
        // 函数条目段界重建：条目按函数升序成块落盘（compute_entries func_i 升序），
        // 每函数一段 [start, count)，块判定 = var 槽 in 该函数 var 区间（var 槽
        // 全属唯一函数，段序与函数序一致）。重建结果与 SYM func 记录
        // first_ent/last_ent 逐函数对照（同信息双写，失配 = 格式不一致）。
        grow_func_entry_meta(func_cnt)
        // Global existence rows form a leading block: one row per global var, in
        // namespace order, with the global flag and def_nod = -1. Function blocks
        // start after this prefix.
        pe: mut = 0
        gg: mut = 0
        loop:
            if pe >= g_entry_count:
                break
            pgv := buf_read_i32(g_ir_entries, pe * ESZ_ENTRY + OFF_ENTRY_VAR)
            if pgv == -1 || pgv >= g_ir_global_count:
                break
            if pgv != gg:
                return -1
            if ccr_ent_flags(pe) != ENTRY_FLAG_GLOBAL:
                return -1
            if ccr_ent_def(pe) != -1:
                return -1
            gg = gg + 1
            pe = pe + 1
        if gg != g_ir_global_count:
            return -1
        pf: mut = 0
        loop:
            if pf >= func_cnt:
                break
            fvs := decodeField(g_ir_func_var_start, pf * 8, signedLittleEndianField(8))
            fvc := decodeField(g_ir_func_var_count, pf * 8, signedLittleEndianField(8))
            pstart := pe
            encodeField(g_ir_func_entry_start, pf * 8, pe, littleEndianField(8))
            loop:
                if pe >= g_entry_count:
                    break
                pv := buf_read_i32(g_ir_entries, pe * ESZ_ENTRY + OFF_ENTRY_VAR)
                if fvc <= 0 || pv < fvs || pv >= fvs + fvc:
                    break
                pe = pe + 1
            pcnt := pe - pstart
            encodeField(g_ir_func_entry_count, pf * 8, pcnt, littleEndianField(8))
            ffe := decodeField(fn_meta, pf * 16, signedLittleEndianField(8))
            fle := decodeField(fn_meta, pf * 16 + 8, signedLittleEndianField(8))
            if pcnt == 0:
                if ffe != -1 || fle != -1:
                    return -1
            else:
                if ffe != pstart || fle != pstart + pcnt - 1:
                    return -1
            pf = pf + 1
        if pe != g_entry_count:
            // Anonymous entries (var_id = -1, producing-node identity) form a
            // tail block after every function block. They are existence facts
            // only and are not part of any function's entry range. kind 1 =
            // constant node, kind 2 = non-constant expression result node.
            te: mut = pe
            loop:
                if te >= g_entry_count:
                    break
                if ccr_ent_var(te) != -1:
                    return -1
                ek := ccr_ent_identity_kind(te)
                if ek != EXIST_IDENTITY_NODE && ek != EXIST_IDENTITY_EXPR:
                    return -1
                if ccr_ent_identity_id(te) != ccr_ent_def(te):
                    return -1
                td := ccr_ent_def(te)
                if td < 0 || td >= instr_cnt:
                    return -1
                // Constant vs expression identity must agree with the node.
                if ek == EXIST_IDENTITY_NODE && nod_op(td) != IR_CONST:
                    return -1
                if ek == EXIST_IDENTITY_EXPR && nod_op(td) == IR_CONST:
                    return -1
                te = te + 1
        // ENT is now the loaded existence table. compute_live_ranges must not
        // rebuild it from the NOD mirror; the file is the authority.
        g_ent_loaded = 1

    // === EDG: edges（v7 必落；8B each {to_nod u32, kind u32}，所属节点 =
    // 邻接隐含：节点 i 出边连续段 [first_edge, first_edge+edge_count)，first_edge
    // = 前缀累计（spec 3.3 邻接约定）。校验（spec 4 + 检查强度保持）：
    //   1 连续段与 NOD 邻接域逐节点对照（first_edge == 前缀累计；段界不出 EDG）
    //   2 Σ edge_count == edg_count（规则 3；行走完 == 段体大小）
    //   3 每条边 to_nod < instr_cnt（NOD 引用界内）+ to_nod > 所属节点
    //      （规则 1 拓扑不变量，数据/state 边前向；自环/后向 = 文件损坏拒绝）
    //   4 kind <= 1（0=数据、1=state；2+ 预留 = 未知边类拒绝）
    // 校验通过后边表入 g_v7_edges 缓冲（文件序连续段，图语义消费通道/调试）。
    // branch/jump 目标 = 操作数引用非边（v7 4 边界声明），NOD 操作数不参与
    // 本段校验。
    if !ccr_has_bytes(pos, 4, seg_end7):
        return -1
    edg_cnt := buf_read_u32(data, pos)
    pos = pos + 4
    if edg_cnt > (seg_end7 - seg_off7) / CCR_V12_EDG_DISK:
        return -1
    v7_buf : string, mut = ""
    if edg_cnt > 0:
        v7_buf = alloc(edg_cnt * 8)
    g_v7_edges = v7_buf
    g_v7_edge_count = edg_cnt
    ei4: mut = 0
    run_off: mut = 0
    loop:
        if ei4 >= instr_cnt:
            break
        // 邻接域读内核对象缓冲 g_v7_nod_meta（原 nod_edge_meta loader 局部，
        // 对象 = 内核持有物，EDG 检查
        // 与对象数据 nod_edge_first/count 同源；检查逻辑零改动）
        nfe := decodeField(g_v7_nod_meta, ei4 * ESZ_NOD_META, signedLittleEndianField(8))
        nec := decodeField(g_v7_nod_meta, ei4 * ESZ_NOD_META + 8, signedLittleEndianField(8))
        if nfe != run_off:
            return -1
        // 1 前缀累计失配（段错位/伪造）
        if run_off + nec > edg_cnt:
            return -1
        // 1 节点段越出 EDG 空间
        rec: mut = 0
        loop:
            if rec >= nec:
                break
            if !ccr_has_bytes(pos, CCR_V12_EDG_DISK, seg_end7):
                return -1
            eto := buf_read_u32(data, pos)
            pos = pos + 4
            ekind := buf_read_u32(data, pos)
            pos = pos + 4
            if ekind > 1:
                return -1
            // 4 未知边类
            if eto >= instr_cnt:
                return -1
            // 3 to 出 NOD 空间
            if eto <= ei4:
                return -1
            // 3 后向/自环（拓扑不变量）
            encodeField(v7_buf, (run_off + rec) * 8, eto + ekind * 4294967296, littleEndianField(8))
            rec = rec + 1
        run_off = run_off + nec
        ei4 = ei4 + 1
    if run_off != edg_cnt:
        return -1
    // 2 Σ edge_count == edg_count
    if pos != seg_end7:
        return -1
    // 2 行走完 == 段体大小

    // === CASE: [case_count][24B records] ===
    // Targets are NOD ids of LABEL nodes; CASE loads after NOD, so the whole
    // graph is visible. Records are bounds-checked before each read and the
    // walk must end exactly at the segment boundary.
    if !ccr_has_bytes(pos, 4, seg_end8):
        return -1
    case_cnt := buf_read_u32(data, pos)
    pos = pos + 4
    if case_cnt > (seg_end8 - pos) / CCR_V12_CASE_DISK:
        return -1
    case_buf : string, mut = ""
    if case_cnt > 0:
        case_buf = alloc(case_cnt * CCR_V12_CASE_DISK)
    ci4: mut = 0
    loop:
        if ci4 >= case_cnt:
            break
        if !ccr_has_bytes(pos, CCR_V12_CASE_DISK, seg_end8):
            return -1
        cbase := ci4 * CCR_V12_CASE_DISK
        cval := buf_read_i64(data, pos)
        pos = pos + 8
        ckind := buf_read_u32(data, pos)
        pos = pos + 4
        csidx := buf_read_i32(data, pos)
        pos = pos + 4
        ctarget := buf_read_i32(data, pos)
        pos = pos + 4
        cflags := buf_read_u32(data, pos)
        pos = pos + 4
        if ckind < CCR_CASE_KIND_VALUE || ckind > CCR_CASE_KIND_DEFAULT:
            return -1
        if csidx < -1 || csidx >= g_str_count:
            return -1
        if ckind == CCR_CASE_KIND_STRING && csidx < 0:
            return -1
        if ctarget < 0 || ctarget >= g_v7_nod_count:
            return -1
        if nod_op(ctarget) != IR_LABEL:
            return -1
        // v10 defines no CASE flag bits yet; reject unknown meaning.
        if cflags != 0:
            return -1
        encodeField(case_buf, cbase + CCR_CASE_VALUE, cval, littleEndianField(8))
        encodeField(case_buf, cbase + CCR_CASE_KIND, ckind, littleEndianField(4))
        encodeField(case_buf, cbase + CCR_CASE_STR, csidx, littleEndianField(4))
        encodeField(case_buf, cbase + CCR_CASE_TARGET, ctarget, littleEndianField(4))
        encodeField(case_buf, cbase + CCR_CASE_FLAGS, cflags, littleEndianField(4))
        ci4 = ci4 + 1
    if pos != seg_end8:
        return -1
    // MATCH ranges are slices of the global table. Each range must fit and may
    // contain at most one DEFAULT; different matches may each have one.
    mi4: mut = 0
    loop:
        if mi4 >= g_v7_nod_count:
            break
        if nod_op(mi4) == IR_MATCH:
            mstart4 := nod_s2(mi4)
            mcount4 := nod_s3(mi4)
            if mstart4 < 0 || mcount4 < 0:
                return -1
            if mstart4 + mcount4 > case_cnt:
                return -1
            mdef4: mut = 0
            menum4: mut = 0
            mvalue4: mut = 0
            mj4: mut = 0
            loop:
                if mj4 >= mcount4:
                    break
                mk4 := decodeField(case_buf, (mstart4 + mj4) * CCR_V12_CASE_DISK + CCR_CASE_KIND, littleEndianField(4))
                if mk4 == CCR_CASE_KIND_DEFAULT:
                    mdef4 = mdef4 + 1
                    if mdef4 > 1:
                        return -1
                else if mk4 == CCR_CASE_KIND_ENUM:
                    menum4 = menum4 + 1
                else if mk4 == CCR_CASE_KIND_VALUE:
                    mvalue4 = mvalue4 + 1
                mj4 = mj4 + 1
            if menum4 > 0 && mvalue4 > 0:
                return -1
        mi4 = mi4 + 1
    g_ccr_case = case_buf
    g_ccr_case_count = case_cnt

    // === NOD type_id domain check ===
    // TYPE is consumed before NOD, so the row domain is already rebuilt. The
    // check stays at the end as one summary gate over g_v7_nod_sem. type_id is
    // -1 or a TYPE row; anything else is an unknown type domain and rejects the
    // file.
    ni: mut = 0
    loop:
        if ni >= g_v7_nod_count:
            break
        tidv := nod_type_id(ni)
        if tidv < -1 || tidv >= g_type_count:
            return -1
        ni = ni + 1

    return 0

// ─── TYPE 段项引用拓扑───
// 项引用 = -1（无）或 < 自身行号（DAG 由 tt_term 追加式构造，因此子项恒先建）。
// 字段表按 tag 分派（不得全槽施检，标注槽会被误拒）：
//   TT_UNION/TT_INTER/TT_CONS：a, b          （两子项）
//   TT_NOT：a                                 ；TT_MU：b（a = 绑定变量标注）
//   TT_ATOM：c（参数列表首项，-1 = 无参）         ；a = ak、b = 标注（自类型表记录编号/固定性位/
//                                               令牌值/mut 标记，可达数千）、d = 保留
//   TT_BOT/TT_TOP/TT_NIL：无引用槽           ；TT_TOP_K：a = k；TT_VAR：a = 绑定变量
// 构造点单源见 ty_shadow.cr 的 sh_ref_mut_marker/sh_name_token/sh_seq_term 三处注记。
fn ccr_type_ref_before(r: int, row: int) -> int:
    if r < 0:
        return 1
    // -1 = 无引用
    if r < row:
        return 1
    // 子项恒先建（DAG 无环）
    return 0

fn ccr_type_term_ref_ok(tag: int, a: int, b: int, c: int, d: int, row: int) -> int:
    if tag == TT_UNION || tag == TT_INTER || tag == TT_CONS:
        if ccr_type_ref_before(a, row) == 0:
            return 0
        return ccr_type_ref_before(b, row)
    if tag == TT_NOT:
        return ccr_type_ref_before(a, row)
    if tag == TT_MU:
        return ccr_type_ref_before(b, row)
    if tag == TT_ATOM:
        return ccr_type_ref_before(c, row)
    return 1   // ⊥ / ⊤ / ⊤ₖ / VAR / NIL：无引用槽（a 为标注）

// ─── --dump-types 通道（段内容打印 ───
// 写侧（corec `ccr --dump-types`，经 ccr_types.cr 的 ccr_type_selftest_dump 调
// 本函数）与读侧（corearch `--dump-types`）共用同一条打印路径，跨进程行
// 格式零分歧；行格式契约见 tests/selfhost/test_ccr_types.py:parse_type_dump。
// 读侧意义 = 6.3 的读回证据：载入段重建后的记录表/项 DAG 与写侧逐条记录一致，
// 且 probe 行的跨进程同值 = 项层原语（tt_norm/tt_is_dnf/tt_is_literal）在同构
// 重建表上逐点同值（下标含新建项，因此索引重建/去重行为的实证）。
CCR_TYPE_PROBE_N : int = 16   // probe 窗口（前 N 项）

fn ccr_type_surface_dump():
    print("rows: ")
    print("${g_type_count}")
    println("")
    i: mut = 0
    loop:
        if i >= g_type_count:
            break
        print("row ")
        print("${i}")
        print(" kind ")
        print("${decodeField(g_types, i * ESZ_TYPE_ROW + OFF_TR_KIND, signedLittleEndianField(8))}")
        print(" data ")
        print("${decodeField(g_types, i * ESZ_TYPE_ROW + OFF_TR_DATA, signedLittleEndianField(8))}")
        print(" extra ")
        print("${decodeField(g_types, i * ESZ_TYPE_ROW + OFF_TR_EXTRA, signedLittleEndianField(8))}")
        println("")
        i = i + 1
    print("terms: ")
    print("${tt_count()}")
    println("")
    j: mut = 0
    loop:
        if j >= tt_count():
            break
        print("term ")
        print("${j}")
        print(" tag ")
        print("${tt_tag(j)}")
        print(" a ")
        print("${tt_a(j)}")
        print(" b ")
        print("${tt_b(j)}")
        print(" c ")
        print("${tt_c(j)}")
        print(" d ")
        print("${tt_d(j)}")
        println("")
        j = j + 1
    ccr_type_probe_dump()

// 项层原语跨进程同值检查（项层，type_terms.cr 数据；判定原语 ty_sub 族不入
// corearch 清单，见 build_selfhost_native.py 的 backend_support_nodes 注记）：
// 预算状态复位（两侧同起点）-> 前 N 项逐个 tt_norm（规范化 = 判定算法输入形态，
// spec 1.3）-> 折叠规范化结果的项下标 + 形态位（tt_is_dnf/tt_is_literal）
// 成摘要。两侧表同构（记录表/项表/probe 前各节逐条记录同），因此调用序、步数消耗、
// 新建项的下标逐点同，因此摘要同。下标入摘要即重建后的索引（g_tt_index）
// 与去重行为的实证：索引未重建/重建错位，因此tt_norm 的去重退化/错配，因此新建项
// 下标漂移，因此摘要变。
// 本检查会向项表追加规范化新项（tt_norm 的构造），在 dump 的 terms 节
// 之后运行，故不影响打印输出（序列化缓冲早在 dump 前已生成，见 ccr_type_prepare_save）。
// ─── --dump-ifaces 通道（IFACE 段内容打印 ───
// 写侧（corec `ccr --dump-ifaces`，经 ccr_types.cr 的 ccr_iface_selftest_dump 调本
// 函数）与读侧（corearch `--dump-ifaces`）共用同一条打印路径，跨进程行格式零
// 分歧；行格式契约见 tests/selfhost/test_ccr_types.py:parse_iface_dump。
// 读侧意义 = 6.3 的读回证据：载入段重建后的条目表/形状表/接口表/impl 边/方法表与
// 写侧逐条记录一致；`ifaceprobe` 行 = 跨段引用域的可解析性（每个项槽在重建的项表上
// 解析：tag/a/c 折叠成摘要，两侧同值即段内项索引在 corearch 侧解析到同构项）。
// 零建项（纯读：不动项表/预算/memo，与 TYPE 的 probe 不同，本处无需构造项）。
fn ccr_iface_surface_dump(state: &CompilerState):
    print("ifacenative: ")
    print("${g_iface_entry_count}")
    println("")
    ei2: mut = 0
    loop:
        if ei2 >= g_iface_entry_count:
            break
        eo2 := ei2 * ESZ_IFACE_ENTRY
        print("native ")
        print("${ei2}")
        print(" ak ")
        print("${decodeField(g_iface_entries, eo2 + OFF_IE_AK, signedLittleEndianField(8))}")
        print(" ti ")
        print("${decodeField(g_iface_entries, eo2 + OFF_IE_TI, signedLittleEndianField(8))}")
        print(" name ")
        print("${decodeField(g_iface_entries, eo2 + OFF_IE_NAME, signedLittleEndianField(8))}")
        print(" lit ")
        print("${decodeField(g_iface_entries, eo2 + OFF_IE_LIT, signedLittleEndianField(8))}")
        print(" ops ")
        print("${decodeField(g_iface_entries, eo2 + OFF_IE_OPS, signedLittleEndianField(8))}")
        println("")
        ei2 = ei2 + 1
    print("ifaceshapes: ")
    print("${g_iface_shape_count}")
    println("")
    sh2: mut = 0
    loop:
        if sh2 >= g_iface_shape_count:
            break
        print("shape ")
        print("${sh2}")
        print(" name ")
        print("${decodeField(g_iface_shape_names, sh2 * 8, signedLittleEndianField(8))}")
        print(" term ")
        print("${decodeField(g_iface_shape_terms, sh2 * 8, signedLittleEndianField(8))}")
        println("")
        sh2 = sh2 + 1
    print("ifaceuser: ")
    print("${g_iface_count}")
    println("")
    iu2: mut = 0
    loop:
        if iu2 >= g_iface_count:
            break
        bo := iu2 * ESZ_IFACEINFO
        mc3 := decodeField(g_ifaces, bo + OFF_IF_METHOD_COUNT, signedLittleEndianField(8))
        print("iface ")
        print("${iu2}")
        print(" name ")
        print("${decodeField(g_ifaces, bo + OFF_IF_NAME, signedLittleEndianField(8))}")
        print(" methods ")
        print("${mc3}")
        print(" generics ")
        print("${decodeField(g_ifaces, bo + OFF_IF_GENERIC_COUNT, signedLittleEndianField(8))}")
        println("")
        mj2: mut = 0
        loop:
            if mj2 >= mc3:
                break
            mbo := bo + OFF_IF_METHODS + mj2 * ESZ_IFMETHOD
            mpc := decodeField(g_ifaces, mbo + OFF_IFM_PARAM_COUNT, signedLittleEndianField(8))
            print("method ")
            print("${iu2}")
            print(" ")
            print("${mj2}")
            print(" name ")
            print("${decodeField(g_ifaces, mbo + OFF_IFM_NAME, signedLittleEndianField(8))}")
            print(" params ")
            print("${mpc}")
            print(" self ")
            print("${decodeField(g_ifaces, mbo + OFF_IFM_SELF_MODE, signedLittleEndianField(8))}")
            print(" ret ")
            print("${decodeField(g_ifaces, mbo + OFF_IFM_RET_TERM, signedLittleEndianField(8))}")
            println("")
            mq2: mut = 0
            loop:
                if mq2 >= MAX_IFACE_METHOD_PARAMS:
                    break
                print("mparam ")
                print("${iu2}")
                print(" ")
                print("${mj2}")
                print(" ")
                print("${mq2}")
                print(" code ")
                print("${decodeField(g_ifaces, mbo + OFF_IFM_PARAM_TYPES + mq2 * 8, signedLittleEndianField(8))}")
                print(" term ")
                print("${decodeField(g_ifaces, mbo + OFF_IFM_PARAM_TERMS + mq2 * 8, signedLittleEndianField(8))}")
                println("")
                mq2 = mq2 + 1
            mj2 = mj2 + 1
        iu2 = iu2 + 1
    print("ifaceimpl: ")
    print("${g_impl_for_count}")
    println("")
    ip2: mut = 0
    loop:
        if ip2 >= g_impl_for_count:
            break
        print("impl ")
        print("${ip2}")
        print(" trait ")
        print("${decodeField(g_impl_for, ip2 * 16, signedLittleEndianField(8))}")
        print(" type ")
        print("${decodeField(g_impl_for, ip2 * 16 + 8, signedLittleEndianField(8))}")
        println("")
        ip2 = ip2 + 1
    print("ifacemethods: ")
    print("${state.methods.methodCount}")
    println("")
    im2: mut = 0
    loop:
        if im2 >= state.methods.methodCount:
            break
        print("gmethod ")
        print("${im2}")
        print(" type ")
        print("${methodRowType(state, im2)}")
        print(" method ")
        print("${methodRowName(state, im2)}")
        print(" mangled ")
        print("${methodRowMangled(state, im2)}")
        println("")
        im2 = im2 + 1
    // 跨段引用域检查：逐接口/方法/有效形参的项槽
    //   resolved = 0 <= t < tt_count()（在重建项表上可解析）；unbuilt = t == -1；
    //   bad = t < -1 || t >= tt_count()（必须为 0，写侧不产、loader 拒绝）。
    //   摘要 = Σ (tt_tag×31 + tt_a) 与 (tt_c×31 + 2) 的混入（两侧同值 = 段内项索引
    //   解析到同构项；TYPE 段的跨进程同构由 --dump-types 的 probe 行独立承担）。
    slots: mut = 0
    built: mut = 0
    unbuilt: mut = 0
    bad: mut = 0
    hsh: mut = 0
    ipc: mut = 0
    loop:
        if ipc >= g_iface_count:
            break
        boc := ipc * ESZ_IFACEINFO
        mcc := decodeField(g_ifaces, boc + OFF_IF_METHOD_COUNT, signedLittleEndianField(8))
        mic: mut = 0
        loop:
            if mic >= mcc:
                break
            mbc := boc + OFF_IF_METHODS + mic * ESZ_IFMETHOD
            pcc := decodeField(g_ifaces, mbc + OFF_IFM_PARAM_COUNT, signedLittleEndianField(8))
            slots = slots + 1
            rtc := decodeField(g_ifaces, mbc + OFF_IFM_RET_TERM, signedLittleEndianField(8))
            if rtc == -1:
                unbuilt = unbuilt + 1
            if rtc >= 0:
                if rtc >= tt_count():
                    bad = bad + 1
                if rtc < tt_count():
                    built = built + 1
                    hsh = hsh * 31 + tt_tag(rtc)
                    hsh = hsh * 31 + tt_a(rtc)
                    hsh = hsh * 31 + tt_c(rtc)
            if rtc < -1:
                bad = bad + 1
            pqc: mut = 0
            loop:
                if pqc >= pcc:
                    break
                slots = slots + 1
                ptc := decodeField(g_ifaces, mbc + OFF_IFM_PARAM_TERMS + pqc * 8, signedLittleEndianField(8))
                if ptc == -1:
                    unbuilt = unbuilt + 1
                if ptc >= 0:
                    if ptc >= tt_count():
                        bad = bad + 1
                    if ptc < tt_count():
                        built = built + 1
                        hsh = hsh * 31 + tt_tag(ptc)
                        hsh = hsh * 31 + tt_a(ptc)
                        hsh = hsh * 31 + tt_c(ptc)
                if ptc < -1:
                    bad = bad + 1
                pqc = pqc + 1
            mic = mic + 1
        ipc = ipc + 1
    print("ifaceprobe: slots ")
    print("${slots}")
    print(" built ")
    print("${built}")
    print(" unbuilt ")
    print("${unbuilt}")
    print(" bad ")
    print("${bad}")
    print(" digest ")
    println(intStr(hsh))

fn ccr_type_probe_dump():
    n: mut = tt_count()
    if n > CCR_TYPE_PROBE_N:
        n = CCR_TYPE_PROBE_N
    tt_budget_state_reset()
    nn_ok: mut = 0
    nn_bad: mut = 0
    dnf_ok: mut = 0
    lit_ok: mut = 0
    h: mut = 0
    i: mut = 0
    loop:
        if i >= n:
            break
        norm := tt_norm(i)
        if norm < 0:
            nn_bad = nn_bad + 1
        else:
            nn_ok = nn_ok + 1
        d: mut = -1
        if norm >= 0:
            d = tt_is_dnf(norm)
        if d == 1:
            dnf_ok = dnf_ok + 1
        if tt_is_literal(i) == 1:
            lit_ok = lit_ok + 1
        // 摘要 = 规范化结果下标 + DNF 位（-1 = 预算耗尽，下标用 -1 表示）
        h = h * 31 + (norm + 2)
        h = h * 31 + (d + 2)
        i = i + 1
    print("probe: n ")
    print("${n}")
    print(" norm_ok ")
    print("${nn_ok}")
    print(" norm_unknown ")
    print("${nn_bad}")
    print(" dnf_ok ")
    print("${dnf_ok}")
    print(" lit_ok ")
    print("${lit_ok}")
    print(" exhausted ")
    print("${g_ty_exhausted}")
    print(" digest ")
    println(intStr(h))
