// === existence_fields.cr ===
// Producer for the `.ccr v12` ENT existence-structure fields (S26/E2).
//
// The v12 wire slots existed before this pass but the writer only emitted a
// uniform baseline. This pass derives the fields from graph facts that the
// frontend already computes:
//
//   recipe        def = -1 (parameter/global) or an external boundary
//                 (extern/dynamic call, scheduler receive, read through a free
//                 pointer, read from a platform `allocat` region) has no
//                 replayable generating method -> unrecomputable.
//   persistence   free for recomputable entries; transfer-required for a
//                 function-local input (parameter/no-def); externally-owned for
//                 globals and external/platform-owned sources.
//   authority     single for ordinary/graph-owned values; shared-readonly for
//                 read-only platform regions and string constant materializations
//                 (multiple read-only materializations are semantically equal).
//   location      logical class only: frame-local, shared/static cell, platform
//                 device endpoint, or external endpoint. The descriptor is a
//                 logical ordinal (local slot index / global index / region row /
//                 producing node), never a physical address or stack offset.
//   replicability free for ordinary values; readonly-share for read-only
//                 materializations; forbidden for writable platform regions
//                 whose state is owned by the device (fail closed: no extra
//                 materializations).
//
// Anonymous entries (var_id = -1, identity = producing node) materialize string
// constants: the literal has a rodata materialization but no variable identity.
// They are appended as a tail block after all function blocks; loaders treat
// them as existence facts outside every function's entry range.
//
// This is a corec-only pass. The shared ENT kernel and ccr_io loader stay
// analysis-neutral; corearch never produces fields (it loads them).

fn ef_write(e: int, ek: int, eid: int, er: int, ea: int, lk: int, lr: int, ep: int, erp: int):
    eo := e * ESZ_ENTRY
    encodeField(g_ir_entries, eo + OFF_ENTRY_IDENTITY_KIND, ek, littleEndianField(4))
    encodeField(g_ir_entries, eo + OFF_ENTRY_IDENTITY_ID, eid, littleEndianField(4))
    encodeField(g_ir_entries, eo + OFF_ENTRY_RECIPE, er, littleEndianField(4))
    encodeField(g_ir_entries, eo + OFF_ENTRY_AUTHORITY, ea, littleEndianField(4))
    encodeField(g_ir_entries, eo + OFF_ENTRY_LOCATION_KIND, lk, littleEndianField(4))
    encodeField(g_ir_entries, eo + OFF_ENTRY_LOCATION_REF, lr, littleEndianField(4))
    encodeField(g_ir_entries, eo + OFF_ENTRY_PERSISTENCE, ep, littleEndianField(4))
    encodeField(g_ir_entries, eo + OFF_ENTRY_REPLICABILITY, erp, littleEndianField(4))

// Entry -> owning function row, or -1 for global/anonymous rows.
fn ef_func_of_entry(e: int) -> int:
    fi: mut = 0
    loop:
        if fi >= g_ir_func_count:
            return -1
        st := entry_start(fi)
        ct := entry_count(fi)
        if e >= st && e < st + ct:
            return fi
        fi = fi + 1
    return -1

// Logical local-slot ordinal within the owning function (not a stack offset).
fn ef_local_ord(e: int) -> int:
    v := ent_var(e)
    fi := ef_func_of_entry(e)
    if fi < 0:
        if v >= 0:
            return v
        return 0
    vs := decodeField(g_ir_func_var_start, fi * 8, signedLittleEndianField(8))
    ord := v - vs
    if ord < 0:
        return v
    return ord

fn ef_var_is_string(v: int) -> int:
    if v < 0:
        return 0
    return irv_type(v) == TI_STR

fn ef_var_is_int(v: int) -> int:
    if v < 0:
        return 0
    return irv_type(v) == TI_INT

// Region row whose `allocat` allocation is in the pointer's points-to set.
// -1 = not a platform allocation, -2 = legacy fixed placement (`alloc_at`)
// without a platform region row, >= 0 = region row.
fn ef_platform_of_ptr(pv: int) -> int:
    ai: mut = 0
    loop:
        if ai >= g_pa_alloc_count:
            return -1
        if pa_pts_has(pv, ai) != 0:
            an := decodeField(g_pa_alloc_nodes, ai * 8, signedLittleEndianField(8))
            aop := decodeField(g_df_nodes, an * ESZ_DFNODE + OFF_DF_OPCODE, signedLittleEndianField(8))
            if aop == IR_ALLOC_AT:
                abase := decodeField(g_df_nodes, an * ESZ_DFNODE + OFF_DF_S1, signedLittleEndianField(8))
                ri := platform_region_find_base(abase)
                if ri >= 0:
                    return ri
                return -2
        ai = ai + 1
    return -1

// A pointer value with no tracked allocation (external address) or an explicit
// external address space.
fn ef_external_ptr(pv: int) -> int:
    if pv < 0:
        return 1
    pt := irv_type(pv)
    if pt >= 0 && get_type_kind(pt) == TYP_PTR && ptr_asp(get_type_extra(pt)) != 0:
        return 1
    if pa_pts_empty(pv) != 0:
        return 1
    return 0

// Origin class. 0 = ordinary graph value, 1 = global, 2 = function input
// (parameter/no-def), 3 = external input, 4 = scheduler input, 5 = read-only
// platform region, 6 = writable platform region, 7 = read-only constant.
fn ef_origin(e: int) -> int:
    fl := ent_flags(e)
    if (fl / 4) % 2 == 1:
        return 1
    d := ent_def(e)
    if d < 0:
        return 2
    op := iri_op(d)
    if op == IR_CALL_EXTERN || op == IR_CALL_IND || op == IR_HOTPATCH_ROUTE:
        return 3
    if op == IR_YIELD || op == IR_AWAIT:
        return 4
    if op == IR_DEREF:
        pv := iri_s1(d)
        if pv >= 0:
            ri := ef_platform_of_ptr(pv)
            if ri >= 0:
                if platform_region_access(ri) == 1:
                    return 5
                return 6
            if ri == -2:
                return 6
            if ef_external_ptr(pv) != 0:
                return 3
    if op == IR_CONST && ef_var_is_string(ent_var(e)) != 0:
        return 7
    return 0

fn ef_apply(e: int):
    v := ent_var(e)
    d := ent_def(e)
    origin := ef_origin(e)
    er: mut = EXIST_RECIPE_RECOMPUTABLE
    ep: mut = EXIST_PERSISTENCE_FREE
    ea: mut = EXIST_AUTHORITY_SINGLE
    erp: mut = EXIST_REPLICABILITY_FREE
    lk: mut = EXIST_LOCATION_FRAME
    lr: mut = ef_local_ord(e)
    if origin != 0 && origin != 7:
        er = EXIST_RECIPE_UNRECOMPUTABLE
    if origin == 1 || origin == 3 || origin == 5 || origin == 6:
        ep = EXIST_PERSISTENCE_EXTERNALLY_OWNED
    else if origin == 2 || origin == 4:
        ep = EXIST_PERSISTENCE_TRANSFER_REQUIRED
    if origin == 5 || origin == 7:
        ea = EXIST_AUTHORITY_SHARED_READONLY
    if origin == 5 || origin == 7:
        erp = EXIST_REPLICABILITY_READONLY_SHARE
    else if origin == 6:
        erp = EXIST_REPLICABILITY_FORBIDDEN
    // Logical location class.
    if origin == 1:
        lk = EXIST_LOCATION_SHARED_CELL
        lr = v
    else if origin == 5 || origin == 6:
        lk = EXIST_LOCATION_DEVICE_ENDPOINT
        ri2: mut = -1
        if d >= 0 && iri_op(d) == IR_DEREF:
            ri2 = ef_platform_of_ptr(iri_s1(d))
        if ri2 >= 0:
            lr = ri2
        else if d >= 0:
            lr = d
    else if origin == 7:
        lk = EXIST_LOCATION_SHARED_CELL
        lr = d
    else if origin == 3 && d >= 0:
        lk = EXIST_LOCATION_EXTERNAL_ENDPOINT
        lr = d
    ef_write(e, EXIST_IDENTITY_VAR, v, er, ea, lk, lr, ep, erp)

// Anonymous constant entry. `kind` 0 = string literal (read-only rodata
// materialization), 1 = int literal (rematerializable immediate/register
// class). Identity is the producing node, so two equal literal values get two
// distinct entries; no value-based dedup is performed.
fn ef_anonymous_entry(d: int, kind: int):
    grow_entries(g_entry_count + 1)
    eo := g_entry_count * ESZ_ENTRY
    encodeField(g_ir_entries, eo + OFF_ENTRY_VAR, -1, littleEndianField(4))
    encodeField(g_ir_entries, eo + OFF_ENTRY_DEF, d, littleEndianField(4))
    encodeField(g_ir_entries, eo + OFF_ENTRY_LS, d, littleEndianField(4))
    encodeField(g_ir_entries, eo + OFF_ENTRY_LE, d, littleEndianField(4))
    encodeField(g_ir_entries, eo + OFF_ENTRY_RUNTIME_HOME, -1, littleEndianField(4))
    encodeField(g_ir_entries, eo + OFF_ENTRY_FLAGS, 0, littleEndianField(4))
    ea: mut = EXIST_AUTHORITY_SINGLE
    lk: mut = EXIST_LOCATION_REGISTER_CLASS
    erp: mut = EXIST_REPLICABILITY_FREE
    if kind == 0:
        ea = EXIST_AUTHORITY_SHARED_READONLY
        lk = EXIST_LOCATION_SHARED_CELL
        erp = EXIST_REPLICABILITY_READONLY_SHARE
    ef_write(g_entry_count, EXIST_IDENTITY_NODE, d, EXIST_RECIPE_RECOMPUTABLE, ea, lk, d, EXIST_PERSISTENCE_FREE, erp)
    g_entry_count = g_entry_count + 1

// Value-producing nodes whose result is an expression value (not a constant,
// store, control, annotation, or arena event). These get identity_kind=2.
fn ef_is_expr_result(op: int) -> int:
    if op == IR_BINARY || op == IR_UNARY || op == IR_CALL || op == IR_CALL_IND || op == IR_CALL_EXTERN:
        return 1
    if op == IR_ALLOC || op == IR_ALLOC_STRUCT || op == IR_ALLOC_ARRAY || op == IR_ALLOC_AT:
        return 1
    if op == IR_LOAD || op == IR_LOAD_FIELD || op == IR_LOAD_INDEX || op == IR_LOAD_INDEX_VAR || op == IR_LOAD_ENUM_TAG:
        return 1
    if op == IR_MAKE_ENUM || op == IR_REF || op == IR_PHI || op == IR_SLICE || op == IR_DEREF || op == IR_ADDR_INDEX:
        return 1
    if op == IR_AWAIT || op == IR_HOTPATCH_ROUTE || op == IR_DYN_TAG || op == IR_DYN_VAL || op == IR_DYN_PACK:
        return 1
    if op == IR_LAZY_THUNK || op == IR_LAZY_FORCE || op == IR_FNADDR || op == IR_I2F || op == IR_F2I:
        return 1
    if op == IR_PTR_OF || op == IR_STR_OF || op == IR_MATCH || op == IR_DYN_DISPATCH:
        return 1
    return 0

// Anonymous non-constant expression result: identity is the producing node,
// it is rematerializable (recipe=recomputable), and its logical materialization
// class is register/immediate (authority=single, replicability=free).
fn ef_anonymous_expr_entry(d: int):
    grow_entries(g_entry_count + 1)
    eo := g_entry_count * ESZ_ENTRY
    encodeField(g_ir_entries, eo + OFF_ENTRY_VAR, -1, littleEndianField(4))
    encodeField(g_ir_entries, eo + OFF_ENTRY_DEF, d, littleEndianField(4))
    encodeField(g_ir_entries, eo + OFF_ENTRY_LS, d, littleEndianField(4))
    encodeField(g_ir_entries, eo + OFF_ENTRY_LE, d, littleEndianField(4))
    encodeField(g_ir_entries, eo + OFF_ENTRY_RUNTIME_HOME, -1, littleEndianField(4))
    encodeField(g_ir_entries, eo + OFF_ENTRY_FLAGS, 0, littleEndianField(4))
    ef_write(g_entry_count, EXIST_IDENTITY_EXPR, d, EXIST_RECIPE_RECOMPUTABLE, EXIST_AUTHORITY_SINGLE, EXIST_LOCATION_REGISTER_CLASS, d, EXIST_PERSISTENCE_FREE, EXIST_REPLICABILITY_FREE)
    g_entry_count = g_entry_count + 1

// Materialize constants as anonymous entries. A string literal has a rodata
// materialization even when no variable identity is needed; an int literal is
// rematerializable but still an existence fact when it appears as a NOD value.
// Both use producing-node identity (equal values are not merged).
fn ef_append_anonymous_consts():
    d: mut = 0
    loop:
        if d >= g_ir_instr_count:
            break
        if iri_op(d) == IR_CONST:
            dv := iri_dest(d)
            if ef_var_is_string(dv) != 0:
                ef_anonymous_entry(d, 0)
            else if ef_var_is_int(dv) != 0:
                ef_anonymous_entry(d, 1)
        d = d + 1

// Materialize non-constant expression result nodes with identity_kind=2. This
// is an additional existence fact keyed by the producing node; it does not
// replace the variable entries and does not change recipe classification.
fn ef_append_anonymous_exprs():
    d: mut = 0
    loop:
        if d >= g_ir_instr_count:
            break
        if iri_op(d) != IR_CONST && ef_is_expr_result(iri_op(d)) != 0:
            if iri_dest(d) >= 0:
                ef_anonymous_expr_entry(d)
        d = d + 1

// Called by main.cr after the safety passes and before save_ccr. Builds the
// entry table, fills the v12 fields from graph/analysis facts, appends the
// anonymous tail, and tells save_ccr that the table is already prepared.
fn prepare_existence_fields():
    populate_nod_objects()
    compute_live_ranges()
    n := g_entry_count
    e: mut = 0
    loop:
        if e >= n:
            break
        ef_apply(e)
        e = e + 1
    ef_append_anonymous_consts()
    ef_append_anonymous_exprs()
    g_entries_prepared = 1
