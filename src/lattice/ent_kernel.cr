// === ent_kernel.cr ===
// Architecture-neutral kernel for entry and live-range data, the location
// registry, and register-allocation consistency checks.
//
// The kernel works on entry classes: a live interval, an opaque location, and an
// optional home slot. It does not read values and has no register names, ABI
// constants, or encoding knowledge. The x86 instance in regalloc.cr owns those
// concepts and writes its decisions into the location registry.
//
// Data:
//   grow_live_ranges, live_range_slot, live_first, live_last, compute_live_ranges
//   grow_entries, grow_func_entry_meta, ent_*, entry_start, entry_count,
//   compute_entries
//
// Location registry:
//   kern_loc_assign, kern_loc_clear, kern_loc_of, loc_registry_reset.
//   Stores one opaque location per entry. The instance registers after writing
//   its own metadata and clears when entries are rebuilt.
//
// Checks:
//   entries_coexist, coexist_version_conflicts, coexist_home_conflicts,
//   verify_regalloc_consistency, regalloc_verify_all, and the rl_report_* helpers.
//   Rule 1 is same-location mutual exclusion. Rule 2 is read coverage by an
//   active version. Violation text is neutral.
//
// Debug output:
//   dump_entries_summary, dump_existence_summary, dump_coexist_summary,
//   ir_op_kind_name.
//
// Instance side:
//   regalloc.cr owns CAG allocation, g_opt_meta writes, and the injection hooks.
//   It calls the registry API at the same points where it writes metadata.
//   The instance declaration table in the target composition root describes capabilities such as
//   eviction and call-site handling; the kernel does not implement those checks.
//
// Live-range layout:
//   One segment per function, two i64 values per function-local var
//   (first_ref and last_ref). Coordinates are function-local node indexes.
//   The segment start is the sum of var_count[0..func_i), with no fixed dense
//   factor. Unused vars have -1 in both values. Records are 16 bytes.

fn grow_live_ranges(needed: int):
    if needed < g_live_range_cap:
        return
    nc: mut = g_live_range_cap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    nb := alloc(nc * 16)
    byteCopy(g_ir_live_ranges, 0, nb, 0, g_live_range_cap * 16)
    g_ir_live_ranges = nb
    g_live_range_cap = nc

// Per-function segment start in the live-range table. live_range_slot used to
// recompute this by scanning var_count[0..func_i) on every call; compute_entries
// and the register allocator call it once per definition/use, making that scan
// quadratic in the function count. compute_live_ranges fills this prefix while
// it already walks the functions in order.
g_live_seg_start : string, mut
g_live_seg_count : int, mut
g_live_seg_cap : int, mut

fn grow_live_seg_start(needed: int):
    if needed <= g_live_seg_cap:
        return
    nc: mut = g_live_seg_cap * 2
    if nc < 64:
        nc = 64
    loop:
        if nc >= needed:
            break
        nc = nc * 2
    nb := alloc(nc * 8)
    if g_live_seg_cap > 0:
        byteCopy(g_live_seg_start, 0, nb, 0, g_live_seg_cap * 8)
    g_live_seg_start = nb
    g_live_seg_cap = nc

fn live_range_slot(func_i: int, var_i: int) -> int:
    // 函数内 var 索引 = var_i − var_start[func_i]；段起始来自前缀表。
    if func_i < 0 || func_i >= g_ir_func_count:
        return -1
    off: mut = 0
    if func_i < g_live_seg_count:
        off = decodeField(g_live_seg_start, func_i * 8, signedLittleEndianField(8))
    else:
        fi: mut = 0
        loop:
            if fi >= func_i:
                break
            off = off + decodeField(g_ir_func_var_count, fi * 8, signedLittleEndianField(8))
            fi = fi + 1
    return (off + (var_i - decodeField(g_ir_func_var_start, func_i * 8, signedLittleEndianField(8)))) * 16

fn live_first(func_i: int, var_i: int) -> int:
    if func_i < 0 || var_i < 0:
        return -1
    slot := live_range_slot(func_i, var_i)
    if slot < 0:
        return -1
    return decodeField(g_ir_live_ranges, slot, signedLittleEndianField(8))

fn live_last(func_i: int, var_i: int) -> int:
    if func_i < 0 || var_i < 0:
        return -1
    slot := live_range_slot(func_i, var_i)
    if slot < 0:
        return -1
    return decodeField(g_ir_live_ranges, slot + 8, signedLittleEndianField(8))

// Build g_ir_live_ranges. Scan each function's nodes through nod_*. If dest, s1,
// or s2 falls in [vs, vs+vc), extend [first_ref, last_ref]: first sight sets
// first_ref, later uses advance last_ref. An unused variable has -1 for both.
fn compute_live_ranges():
    // A fresh table invalidates any existence-field production layered on the
    // previous entry generation (the corec producer sets the flag after it has
    // filled the v12 fields; save_ccr then skips the rebuild).
    g_entries_prepared = 0
    total: mut = 0
    fi: mut = 0
    loop:
        if fi >= g_ir_func_count:
            break
        total = total + decodeField(g_ir_func_var_count, fi * 8, signedLittleEndianField(8))
        fi = fi + 1
    grow_live_ranges(total)
    g_live_range_count = total
    // Initialize every range to -1 (unknown or unused).
    zi: mut = 0
    loop:
        if zi >= total:
            break
        encodeField(g_ir_live_ranges, zi * 16, -1, littleEndianField(8))
        encodeField(g_ir_live_ranges, zi * 16 + 8, -1, littleEndianField(8))
        zi = zi + 1
    // Scan each function's node window. The segment offset is the running prefix,
    // matching live_range_slot. g_ir_func_instr_start/count hold NOD node
    // coordinates, and the window is [start, start+count). All node fields are read
    // through the nod_* object accessors.
    grow_live_seg_start(g_ir_func_count)
    g_live_seg_count = g_ir_func_count
    seg: mut = 0
    fi = 0
    loop:
        if fi >= g_ir_func_count:
            break
        ic := decodeField(g_ir_func_instr_count, fi * 8, signedLittleEndianField(8))
        ist := decodeField(g_ir_func_instr_start, fi * 8, signedLittleEndianField(8))
        vc := decodeField(g_ir_func_var_count, fi * 8, signedLittleEndianField(8))
        vs := decodeField(g_ir_func_var_start, fi * 8, signedLittleEndianField(8))
        encodeField(g_live_seg_start, fi * 8, seg, littleEndianField(8))
        if vc > 0:
            ii: mut = 0
            loop:
                if ii >= ic:
                    break
                inst := ist + ii
                op := nod_op(inst)
                d := nod_dest(inst)
                s1 := nod_s1(inst)
                s2 := nod_s2(inst)
                // STORE_INDEX / STORE_FIELD use dest for the baked element stride
                // or field width, not for a variable definition.
                use_d: mut = 1
                if op == IR_STORE_INDEX || op == IR_STORE_FIELD:
                    use_d = 0
                if use_d != 0 && d >= vs && d < vs + vc:
                    lv := d - vs
                    st := (seg + lv) * 16
                    if decodeField(g_ir_live_ranges, st, signedLittleEndianField(8)) < 0:
                        encodeField(g_ir_live_ranges, st, ii, littleEndianField(8))
                    encodeField(g_ir_live_ranges, st + 8, ii, littleEndianField(8))
                if s1 >= vs && s1 < vs + vc:
                    lv := s1 - vs
                    st := (seg + lv) * 16
                    if decodeField(g_ir_live_ranges, st, signedLittleEndianField(8)) < 0:
                        encodeField(g_ir_live_ranges, st, ii, littleEndianField(8))
                    encodeField(g_ir_live_ranges, st + 8, ii, littleEndianField(8))
                if op != IR_MATCH && s2 >= vs && s2 < vs + vc:
                    lv := s2 - vs
                    st := (seg + lv) * 16
                    if decodeField(g_ir_live_ranges, st, signedLittleEndianField(8)) < 0:
                        encodeField(g_ir_live_ranges, st, ii, littleEndianField(8))
                    encodeField(g_ir_live_ranges, st + 8, ii, littleEndianField(8))
                ii = ii + 1
        seg = seg + vc
        fi = fi + 1
    // Build version entries for every function in ascending order.
    // compute_entries with func_i == 0 resets the table, so this is idempotent.
    // It runs for --debug entries and for O2 allocation, independent of the
    // optimization gate.
    // When the v10 loader consumed a valid ENT segment, that table is the
    // authority. Rebuilding would replace the file's existence/version facts with
    // a mirror and make the loader's ENT validation vacuous, so keep it.
    if g_ent_loaded != 0:
        return
    ef: mut = 0
    loop:
        if ef >= g_ir_func_count:
            break
        compute_entries(ef)
        ef = ef + 1
    // A program with no functions still has global existence rows.
    if g_ir_func_count == 0:
        compute_global_entries()

// ------------------------------------------------------------------
// Entry versioning: split each variable at its definition points
// ------------------------------------------------------------------
// Core IR is not SSA; a variable can be defined many times. A definition is:
//   - IR_ALLOC, IR_ALLOC_ARRAY, IR_ALLOC_STRUCT, or any producer with dest >= 0;
//   - IR_STORE, where the target is s1 and dest is -1.
// These instructions have dest >= 0 but do not define the destination variable:
//   IR_STORE_INDEX_VAR: dest is the stored value source;
//   IR_STORE_PTR: dest carries a runtime base annotation;
//   IR_DYN_DISPATCH: dest is a placeholder, and dispatch does not write the slot.
// Each definition starts a new version.
// A version range is [def_j, min(def_{j+1}-1, last_ref)] in global instruction
// coordinates. The last version ends at last_ref. A variable with references but
// no definition gets one entry with def_instr = -1 and range
// [first_ref, last_ref]. A variable never referenced is skipped.
// Version numbers are not stored: entries for one variable are ordered by
// def_instr, and the version is the 1-based position in the group.
// compute_live_ranges must run first. Functions are processed in ascending order;
// func_i == 0 resets the table, and repeated calls are idempotent.

fn grow_entries(needed: int):
    if needed < g_entry_cap:
        return
    nc: mut = g_entry_cap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    nb := alloc(nc * ESZ_ENTRY)
    byteCopy(g_ir_entries, 0, nb, 0, g_entry_cap * ESZ_ENTRY)
    g_ir_entries = nb
    g_entry_cap = nc

fn grow_func_entry_meta(needed: int):
    if needed < g_ir_func_entry_cap:
        return
    nc: mut = g_ir_func_entry_cap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    sz := nc * 8
    n1 := alloc(sz)
    byteCopy(g_ir_func_entry_start, 0, n1, 0, g_ir_func_entry_cap * 8)
    g_ir_func_entry_start = n1
    n2 := alloc(sz)
    byteCopy(g_ir_func_entry_count, 0, n2, 0, g_ir_func_entry_cap * 8)
    g_ir_func_entry_count = n2
    g_ir_func_entry_cap = nc

// Entry accessors. Each record is 56 bytes with 4-byte little-endian fields.
// Reads use buf_read_i32, which sign-extends. Do not use r32: the bootstrap
// StackAsmGen inlines r32 as an unsigned 32-bit load, so -1 would read as
// 4294967295. Writes use w32, which stores the low 32 bits and preserves two's
// complement.
fn ent_off(e: int) -> int:
    return e * ESZ_ENTRY
fn ent_var(e: int) -> int:
    return buf_read_i32(g_ir_entries, ent_off(e) + OFF_ENTRY_VAR)
fn ent_def(e: int) -> int:
    return buf_read_i32(g_ir_entries, ent_off(e) + OFF_ENTRY_DEF)
fn ent_live_start(e: int) -> int:
    return buf_read_i32(g_ir_entries, ent_off(e) + OFF_ENTRY_LS)
fn ent_live_end(e: int) -> int:
    return buf_read_i32(g_ir_entries, ent_off(e) + OFF_ENTRY_LE)
fn ent_runtime_home(e: int) -> int:
    return buf_read_i32(g_ir_entries, ent_off(e) + OFF_ENTRY_RUNTIME_HOME)
fn ent_flags(e: int) -> int:
    return buf_read_i32(g_ir_entries, ent_off(e) + OFF_ENTRY_FLAGS)
fn ent_identity_kind(e: int) -> int:
    return buf_read_i32(g_ir_entries, ent_off(e) + OFF_ENTRY_IDENTITY_KIND)
fn ent_identity_id(e: int) -> int:
    return buf_read_i32(g_ir_entries, ent_off(e) + OFF_ENTRY_IDENTITY_ID)
fn ent_recipe(e: int) -> int:
    return buf_read_i32(g_ir_entries, ent_off(e) + OFF_ENTRY_RECIPE)
fn ent_authority(e: int) -> int:
    return buf_read_i32(g_ir_entries, ent_off(e) + OFF_ENTRY_AUTHORITY)
fn ent_location_kind(e: int) -> int:
    return buf_read_i32(g_ir_entries, ent_off(e) + OFF_ENTRY_LOCATION_KIND)
fn ent_location_ref(e: int) -> int:
    return buf_read_i32(g_ir_entries, ent_off(e) + OFF_ENTRY_LOCATION_REF)
fn ent_persistence(e: int) -> int:
    return buf_read_i32(g_ir_entries, ent_off(e) + OFF_ENTRY_PERSISTENCE)
fn ent_replicability(e: int) -> int:
    return buf_read_i32(g_ir_entries, ent_off(e) + OFF_ENTRY_REPLICABILITY)

// Fill the existence slots of entry `e` with the writer-side baseline.
// identity: a variable entry is identified by its variable; an anonymous entry
// (var_id < 0) falls back to its producing node.
// recipe: an entry with no defining node has no in-graph generating method, so
// it is unrecomputable; every other entry is recomputable for now (a def node
// that cannot be replayed needs an explicit producer, which does not exist yet).
// persistence follows the recipe: recomputable entries carry no transfer
// obligation; unrecomputable entries must transfer state before disappearing.
// authority is single (the compiler-owned semantic authority for a monolith).
// location is unassigned: placement belongs to the mapper, not the graph.
// replicability is forbidden until linear/affine analysis exists (fail closed:
// unknown ownership must not permit extra materializations).
fn ent_write_existence_defaults(e: int, ev: int, ed: int):
    eo := ent_off(e)
    ek: mut = EXIST_IDENTITY_VAR
    eid: mut = ev
    if ev < 0:
        ek = EXIST_IDENTITY_NODE
        eid = ed
    er: mut = EXIST_RECIPE_RECOMPUTABLE
    ep: mut = EXIST_PERSISTENCE_FREE
    if ed < 0:
        er = EXIST_RECIPE_UNRECOMPUTABLE
        ep = EXIST_PERSISTENCE_TRANSFER_REQUIRED
    encodeField(g_ir_entries, eo + OFF_ENTRY_IDENTITY_KIND, ek, littleEndianField(4))
    encodeField(g_ir_entries, eo + OFF_ENTRY_IDENTITY_ID, eid, littleEndianField(4))
    encodeField(g_ir_entries, eo + OFF_ENTRY_RECIPE, er, littleEndianField(4))
    encodeField(g_ir_entries, eo + OFF_ENTRY_AUTHORITY, EXIST_AUTHORITY_SINGLE, littleEndianField(4))
    encodeField(g_ir_entries, eo + OFF_ENTRY_LOCATION_KIND, EXIST_LOCATION_UNASSIGNED, littleEndianField(4))
    encodeField(g_ir_entries, eo + OFF_ENTRY_LOCATION_REF, -1, littleEndianField(4))
    encodeField(g_ir_entries, eo + OFF_ENTRY_PERSISTENCE, ep, littleEndianField(4))
    encodeField(g_ir_entries, eo + OFF_ENTRY_REPLICABILITY, EXIST_REPLICABILITY_FORBIDDEN, littleEndianField(4))

// Load-side relation check for one ENT row. Returns 1 when the existence tuple
// is in domain and satisfies both field relations; 0 means the file is rejected.
// This lives in the kernel so the writer default and the loader gate share the
// same value domains and relation names.
fn ent_existence_ok(ev: int, ed: int, ek: int, eid: int, er: int, ea: int, lk: int, lr: int, ep: int, erp: int, instr_cnt: int) -> int:
    if ek != EXIST_IDENTITY_VAR && ek != EXIST_IDENTITY_NODE && ek != EXIST_IDENTITY_EXPR:
        return 0
    if ek == EXIST_IDENTITY_VAR:
        if ev < 0:
            return 0
        if eid != ev:
            return 0
    else:
        // Anonymous entries (constant kind 1 / expression result kind 2) are
        // identified by their producing node.
        if ev >= 0:
            return 0
        if ed < 0 || eid != ed:
            return 0
        if eid >= instr_cnt:
            return 0
    if er != EXIST_RECIPE_RECOMPUTABLE && er != EXIST_RECIPE_UNRECOMPUTABLE:
        return 0
    if ea != EXIST_AUTHORITY_SINGLE && ea != EXIST_AUTHORITY_SHARED_READONLY && ea != EXIST_AUTHORITY_UNRESOLVED:
        return 0
    if lk < EXIST_LOCATION_UNASSIGNED || lk > EXIST_LOCATION_EXTERNAL_ENDPOINT:
        return 0
    if lk == EXIST_LOCATION_UNASSIGNED:
        if lr != -1:
            return 0
    else:
        if lr < 0:
            return 0
    if ep != EXIST_PERSISTENCE_FREE && ep != EXIST_PERSISTENCE_TRANSFER_REQUIRED && ep != EXIST_PERSISTENCE_EXTERNALLY_OWNED:
        return 0
    if erp != EXIST_REPLICABILITY_FREE && erp != EXIST_REPLICABILITY_READONLY_SHARE && erp != EXIST_REPLICABILITY_FORBIDDEN:
        return 0
    // Field relations from materialization-space.md. Violations are compile
    // errors, not warnings: a file that carries them is not valid input.
    if er == EXIST_RECIPE_UNRECOMPUTABLE && ep == EXIST_PERSISTENCE_FREE:
        return 0
    if erp == EXIST_REPLICABILITY_FORBIDDEN && ea != EXIST_AUTHORITY_SINGLE:
        return 0
    return 1

// 函数条目段界（全局条目下标；compute_entries 已跑过才有效）
fn entry_start(func_i: int) -> int:
    if func_i < 0 || func_i >= g_ir_func_count:
        return 0
    return decodeField(g_ir_func_entry_start, func_i * 8, signedLittleEndianField(8))

fn entry_count(func_i: int) -> int:
    if func_i < 0 || func_i >= g_ir_func_count:
        return 0
    return decodeField(g_ir_func_entry_count, func_i * 8, signedLittleEndianField(8))

// Global existence rows. Every global var is one entry with def_nod = -1,
// live_start = 0 and live_end = g_df_node_count - 1 (the whole program). Globals
// are the prefix 0..g_ir_global_count-1 of the var namespace, so the loader can
// partition them as a leading block before the per-function blocks.
fn compute_global_entries():
    if g_df_node_count <= 0:
        return
    gi: mut = 0
    loop:
        if gi >= g_ir_global_count:
            break
        grow_entries(g_entry_count + 1)
        eo := g_entry_count * ESZ_ENTRY
        encodeField(g_ir_entries, eo + OFF_ENTRY_VAR, gi, littleEndianField(4))
        encodeField(g_ir_entries, eo + OFF_ENTRY_DEF, -1, littleEndianField(4))
        encodeField(g_ir_entries, eo + OFF_ENTRY_LS, 0, littleEndianField(4))
        encodeField(g_ir_entries, eo + OFF_ENTRY_LE, g_df_node_count - 1, littleEndianField(4))
        encodeField(g_ir_entries, eo + OFF_ENTRY_RUNTIME_HOME, -1, littleEndianField(4))
        encodeField(g_ir_entries, eo + OFF_ENTRY_FLAGS, ENTRY_FLAG_GLOBAL, littleEndianField(4))
        ent_write_existence_defaults(g_entry_count, gi, -1)
        g_entry_count = g_entry_count + 1
        gi = gi + 1

fn compute_entries(func_i: int) -> int:
    if func_i == 0:
        g_entry_count = 0
        // A full table rebuild invalidates all location registrations. Entry slots
        // are reused by the new generation, so stale locations must be cleared.
        // The instance registers only after this generation is built.
        loc_registry_reset()
        compute_global_entries()
    // The function window uses the same g_ir_func_instr_start/count values as
    // compute_live_ranges: NOD node coordinates, read through nod_*.
    ic := decodeField(g_ir_func_instr_count, func_i * 8, signedLittleEndianField(8))
    ist := decodeField(g_ir_func_instr_start, func_i * 8, signedLittleEndianField(8))
    vc := decodeField(g_ir_func_var_count, func_i * 8, signedLittleEndianField(8))
    vs := decodeField(g_ir_func_var_start, func_i * 8, signedLittleEndianField(8))
    pc := decodeField(g_ir_func_param_count, func_i * 8, signedLittleEndianField(8))
    cnt: mut = 0
    if ic > 0 && vc > 0:
        // One open-entry slot per function-local variable, initialized to -1.
        // This makes definition splitting O(1) per definition.
        prev : string, mut = alloc(vc * 8)
        pz: mut = 0
        loop:
            if pz >= vc:
                break
            encodeField(prev, pz * 8, -1, littleEndianField(8))
            pz = pz + 1
        // Single scan for definitions: IR_STORE uses s1 as the target; every other
        // definition uses dest >= 0. STORE_INDEX_VAR, STORE_PTR, and DYN_DISPATCH
        // are excluded because their dest is not a variable definition.
        ii: mut = 0
        loop:
            if ii >= ic:
                break
            inst := ist + ii
            op := nod_op(inst)
            dv: mut = -1
            if op == IR_STORE:
                s1 := nod_s1(inst)
                if s1 >= vs && s1 < vs + vc:
                    dv = s1
            else if op != IR_STORE_INDEX_VAR && op != IR_STORE_INDEX && op != IR_STORE_FIELD && op != IR_STORE_PTR && op != IR_DYN_DISPATCH:
                d := nod_dest(inst)
                if d >= vs && d < vs + vc:
                    dv = d
            if dv >= 0:
                lv := dv - vs
                last_global: mut = -1
                ll := live_last(func_i, dv)
                if ll >= 0:
                    last_global = ist + ll
                // Close the previous version at min(def-1, last_ref).
                pe := decodeField(prev, lv * 8, signedLittleEndianField(8))
                if pe >= 0:
                    pend: mut = inst - 1
                    if last_global >= 0 && last_global < pend:
                        pend = last_global
                    encodeField(g_ir_entries, pe * ESZ_ENTRY + OFF_ENTRY_LE, pend, littleEndianField(4))
                // Open a new version. The initial range is [def, last_ref].
                grow_entries(g_entry_count + 1)
                eo := g_entry_count * ESZ_ENTRY
                encodeField(g_ir_entries, eo + OFF_ENTRY_VAR, dv, littleEndianField(4))
                encodeField(g_ir_entries, eo + OFF_ENTRY_DEF, inst, littleEndianField(4))
                encodeField(g_ir_entries, eo + OFF_ENTRY_LS, inst, littleEndianField(4))
                encodeField(g_ir_entries, eo + OFF_ENTRY_LE, last_global, littleEndianField(4))
                encodeField(g_ir_entries, eo + OFF_ENTRY_RUNTIME_HOME, -1, littleEndianField(4))
                efl0: mut = 0
                if lv < pc:
                    efl0 = ENTRY_FLAG_PARAM
                encodeField(g_ir_entries, eo + OFF_ENTRY_FLAGS, efl0, littleEndianField(4))
                ent_write_existence_defaults(g_entry_count, dv, inst)
                encodeField(prev, lv * 8, g_entry_count, littleEndianField(8))
                g_entry_count = g_entry_count + 1
                cnt = cnt + 1
            ii = ii + 1
        // Variables with references but no definition get one entry with def = -1.
        lv2: mut = 0
        loop:
            if lv2 >= vc:
                break
            if decodeField(prev, lv2 * 8, signedLittleEndianField(8)) < 0:
                gv := vs + lv2
                ff := live_first(func_i, gv)
                ll := live_last(func_i, gv)
                efl2: mut = 0
                if lv2 < pc:
                    efl2 = ENTRY_FLAG_PARAM
                if ff >= 0 && ll >= 0:
                    grow_entries(g_entry_count + 1)
                    eo := g_entry_count * ESZ_ENTRY
                    encodeField(g_ir_entries, eo + OFF_ENTRY_VAR, gv, littleEndianField(4))
                    encodeField(g_ir_entries, eo + OFF_ENTRY_DEF, -1, littleEndianField(4))
                    encodeField(g_ir_entries, eo + OFF_ENTRY_LS, ist + ff, littleEndianField(4))
                    encodeField(g_ir_entries, eo + OFF_ENTRY_LE, ist + ll, littleEndianField(4))
                    encodeField(g_ir_entries, eo + OFF_ENTRY_RUNTIME_HOME, -1, littleEndianField(4))
                    encodeField(g_ir_entries, eo + OFF_ENTRY_FLAGS, efl2, littleEndianField(4))
                    ent_write_existence_defaults(g_entry_count, gv, -1)
                    g_entry_count = g_entry_count + 1
                    cnt = cnt + 1
                else if lv2 < pc && ic > 0:
                    // An unreferenced parameter still exists. Spec §5 gives it
                    // def_nod = -1 and the param flag; the function node span is
                    // its existence window.
                    grow_entries(g_entry_count + 1)
                    eo := g_entry_count * ESZ_ENTRY
                    encodeField(g_ir_entries, eo + OFF_ENTRY_VAR, gv, littleEndianField(4))
                    encodeField(g_ir_entries, eo + OFF_ENTRY_DEF, -1, littleEndianField(4))
                    encodeField(g_ir_entries, eo + OFF_ENTRY_LS, ist, littleEndianField(4))
                    encodeField(g_ir_entries, eo + OFF_ENTRY_LE, ist + ic - 1, littleEndianField(4))
                    encodeField(g_ir_entries, eo + OFF_ENTRY_RUNTIME_HOME, -1, littleEndianField(4))
                    encodeField(g_ir_entries, eo + OFF_ENTRY_FLAGS, efl2, littleEndianField(4))
                    ent_write_existence_defaults(g_entry_count, gv, -1)
                    g_entry_count = g_entry_count + 1
                    cnt = cnt + 1
            lv2 = lv2 + 1
    grow_func_entry_meta(func_i + 1)
    encodeField(g_ir_func_entry_start, func_i * 8, g_entry_count - cnt, littleEndianField(8))
    encodeField(g_ir_func_entry_count, func_i * 8, cnt, littleEndianField(8))
    return cnt

// Name of a definition opcode for the --debug entries kind= field. The list covers
// opcodes that can define a variable: producers with dest >= 0 and IR_STORE(s1).
// An unlisted opcode falls back to its number; seeing one means a new definition
// form exists.
fn ir_op_kind_name(op: int) -> string:
    if op == IR_ALLOC:
        return "ALLOC"
    if op == IR_ALLOC_STRUCT:
        return "ALLOC_STRUCT"
    if op == IR_ALLOC_ARRAY:
        return "ALLOC_ARRAY"
    if op == IR_ALLOC_AT:
        return "ALLOC_AT"
    if op == IR_STORE:
        return "STORE"
    if op == IR_CONST:
        return "CONST"
    if op == IR_LOAD:
        return "LOAD"
    if op == IR_LOAD_FIELD:
        return "LOAD_FIELD"
    if op == IR_LOAD_INDEX:
        return "LOAD_INDEX"
    if op == IR_LOAD_INDEX_VAR:
        return "LOAD_INDEX_VAR"
    if op == IR_BINARY:
        return "BINARY"
    if op == IR_UNARY:
        return "UNARY"
    if op == IR_CALL:
        return "CALL"
    if op == IR_CALL_EXTERN:
        return "CALL_EXTERN"
    if op == IR_HOTPATCH_ROUTE:
        return "HOTPATCH_ROUTE"
    if op == IR_MAKE_ENUM:
        return "MAKE_ENUM"
    if op == IR_REF:
        return "REF"
    if op == IR_DEREF:
        return "DEREF"
    if op == IR_LOAD_ENUM_TAG:
        return "LOAD_ENUM_TAG"
    if op == IR_SLICE:
        return "SLICE"
    if op == IR_ADDR_INDEX:
        return "ADDR_INDEX"
    if op == IR_AWAIT:
        return "AWAIT"
    if op == IR_ARENA_NEW:
        return "ARENA_NEW"
    if op == IR_DYN_PACK:
        return "DYN_PACK"
    if op == IR_DYN_TAG:
        return "DYN_TAG"
    if op == IR_DYN_VAL:
        return "DYN_VAL"
    if op == IR_LAZY_THUNK:
        return "LAZY_THUNK"
    if op == IR_LAZY_FORCE:
        return "LAZY_FORCE"
    if op == IR_FNADDR:
        return "FNADDR"
    if op == IR_I2F:
        return "I2F"
    if op == IR_F2I:
        return "F2I"
    if op == IR_PHI:
        return "PHI"
    return "OP" + intStr(op)

// --debug entries output. One section per function and one line per entry.
// Coordinates are global instruction order and global variable index. v is the
// 1-based version within the variable group. kind is the definition opcode, or
// "-" when def is -1.
fn dump_entries_summary():
    if g_ent_loaded != 0:
        println("entries-source: loaded")
    else:
        println("entries-source: recomputed")
    fi: mut = 0
    loop:
        if fi >= g_ir_func_count:
            break
        es := entry_start(fi)
        ec := entry_count(fi)
        print("== entries func ")
        print(intStr(fi))
        print(" (")
        print(istr_get(decodeField(g_ir_func_name_idx, fi * 8, signedLittleEndianField(8))))
        print("): ")
        println(intStr(ec))
        ei: mut = 0
        loop:
            if ei >= ec:
                break
            e := es + ei
            gv := ent_var(e)
            ord: mut = 1
            ej: mut = es
            loop:
                if ej >= e:
                    break
                if ent_var(ej) == gv:
                    ord = ord + 1
                ej = ej + 1
            print(" e ")
            print(intStr(e))
            print(" var ")
            print(intStr(gv))
            vn := get_ir_var_name(gv)
            if strlen(vn) > 0:
                print(" name=")
                print(vn)
            print(" v ")
            print(intStr(ord))
            print(" def ")
            print(intStr(ent_def(e)))
            d := ent_def(e)
            if d >= 0:
                // d is a global node coordinate; read its opcode through nod_op.
                print(" kind=")
                print(ir_op_kind_name(nod_op(d)))
            else:
                print(" kind=-")
            print(" live ")
            print(intStr(ent_live_start(e)))
            print("..")
            print(intStr(ent_live_end(e)))
            print(" home ")
            print(intStr(ent_runtime_home(e)))
            print(" flags ")
            println(intStr(ent_flags(e)))
            ei = ei + 1
        fi = fi + 1

// --dump-existence output. One line per loaded entry, including the global
// prefix. The line carries the persisted existence-structure fields verbatim:
//   existence e <idx> var <var> id <kind>:<id> recipe <n> auth <n>
//             loc <kind>:<ref> persist <n> repl <n>
// `home` is deliberately absent: it is runtime mapper state, rebuilt after
// load, and has no wire slot.
fn dump_existence_summary():
    ei: mut = 0
    loop:
        if ei >= g_entry_count:
            break
        print("existence e ")
        print(intStr(ei))
        print(" var ")
        print(intStr(ent_var(ei)))
        print(" id ")
        print(intStr(ent_identity_kind(ei)))
        print(":")
        print(intStr(ent_identity_id(ei)))
        print(" recipe ")
        print(intStr(ent_recipe(ei)))
        print(" auth ")
        print(intStr(ent_authority(ei)))
        print(" loc ")
        print(intStr(ent_location_kind(ei)))
        print(":")
        print(intStr(ent_location_ref(ei)))
        print(" persist ")
        print(intStr(ent_persistence(ei)))
        print(" repl ")
        println(intStr(ent_replicability(ei)))
        ei = ei + 1

// Coexistence: two entries coexist when their closed live intervals
// [ls, le] intersect in global node coordinates. Coexistence is symmetric and
// not transitive. It is computed on demand and never stored.

// One row of the in-memory live table, read as a value.
//
// This is not `model.Entry`: that type is the wire record, whose slot 16 is
// `live_end` and which carries `version`. The in-memory row has no version and
// its slot 16 is the runtime/instance allocator home, a value that is never
// serialized. Two layouts, two types, and each name says which one it is.
type LiveEntry = <
    variable: int
    definition: int
    liveStart: int
    liveEnd: int
    runtimeHome: int
    flags: int
    identityKind: int
    identityId: int
    recipe: int
    authority: int
    locationKind: int
    locationRef: int
    persistence: int
    replicability: int
>

// Writing a row fails when there is no such row. A failure is not an answer
// (§11): it travels as an error completion, so a caller cannot ignore it by
// reading a default.
enum EntryWriteError:
    | NoSuchRow(<index: int, count: int>)

fn entryTotal() -> int:
    return g_entry_count

// The row at `index`, or `none` when there is no such row (§5.6: an optional is
// `T` plus `none`, and an absent row is the absence of a value, not a failure).
fn entryAt(index: int) -> LiveEntry?:
    if index < 0 || index >= g_entry_count:
        return none
    return <
        variable: ent_var(index)
        definition: ent_def(index)
        liveStart: ent_live_start(index)
        liveEnd: ent_live_end(index)
        runtimeHome: ent_runtime_home(index)
        flags: ent_flags(index)
        identityKind: ent_identity_kind(index)
        identityId: ent_identity_id(index)
        recipe: ent_recipe(index)
        authority: ent_authority(index)
        locationKind: ent_location_kind(index)
        locationRef: ent_location_ref(index)
        persistence: ent_persistence(index)
        replicability: ent_replicability(index)
    >

// Single-pair query: intervals intersect iff ls1 <= le2 and ls2 <= le1.
// e1 and e2 are global entry indexes. func_i is kept for call compatibility;
// intervals from different functions do not overlap, so no function filter is
// needed.
fn entries_coexist(func_i: int, e1: int, e2: int) -> int:
    // In-range indexes are the caller's precondition: every call site derives them
    // from `entry_start`/`entry_count`. A query about a row that does not exist is
    // answered by `entryAt` returning `none`, so this predicate never has to speak
    // about that case.
    if e1 < 0 || e2 < 0 || e1 >= g_entry_count || e2 >= g_entry_count:
        return 0
    if e1 == e2:
        return 0
    s1 := ent_live_start(e1)
    n1 := ent_live_end(e1)
    s2 := ent_live_start(e2)
    n2 := ent_live_end(e2)
    if s1 < 0 || s2 < 0:
        return 0
    if s1 <= n2 && s2 <= n1:
        return 1
    return 0

// Count conflicts between consecutive versions of the same variable. Version j
// ends at version j+1's definition minus 1, which is before j+1's start, so
// adjacent versions must not coexist. Zero means versioning is correct. O(n) per
// variable group.
fn coexist_version_conflicts(func_i: int) -> int:
    es := entry_start(func_i)
    ec := entry_count(func_i)
    conflicts: mut = 0
    ei: mut = 0
    loop:
        if ei >= ec:
            break
        e := es + ei
        gv := ent_var(e)
        // 找同 var 的下一版本条目（版本按定值序相邻）
        ej: mut = ei + 1
        loop:
            if ej >= ec:
                break
            if ent_var(es + ej) == gv:
                if entries_coexist(func_i, e, es + ej) != 0:
                    conflicts = conflicts + 1
                break
            ej = ej + 1
        ei = ei + 1
    return conflicts

// Count conflicts among entries with the same runtime/instance home slot.
// runtime_home = -1 is ignored. This is a simple pairwise check; when home
// assignment is enabled, replace it with a per-group sweep instead of reusing
// this function. This slot never enters `.ccr`.
fn coexist_home_conflicts(func_i: int) -> int:
    es := entry_start(func_i)
    ec := entry_count(func_i)
    conflicts: mut = 0
    ei: mut = 0
    loop:
        if ei >= ec:
            break
        e1 := es + ei
        h1 := ent_runtime_home(e1)
        if h1 >= 0:
            ej: mut = ei + 1
            loop:
                if ej >= ec:
                    break
                e2 := es + ej
                if ent_runtime_home(e2) == h1:
                    if entries_coexist(func_i, e1, e2) != 0:
                        conflicts = conflicts + 1
                ej = ej + 1
        ei = ei + 1
    return conflicts

// --dump-coexist output: per function, version conflicts (expected 0) and
// runtime/instance home conflicts (expected 0 while runtime_home is unassigned).
fn dump_coexist_summary():
    fi: mut = 0
    loop:
        if fi >= g_ir_func_count:
            break
        print("== coexist func ")
        print(intStr(fi))
        print(" (")
        print(istr_get(decodeField(g_ir_func_name_idx, fi * 8, signedLittleEndianField(8))))
        print("):")
        print(" ver_conf ")
        print(intStr(coexist_version_conflicts(fi)))
        print(" home_conf ")
        println(intStr(coexist_home_conflicts(fi)))
        fi = fi + 1
// Consistency checks. The instance writes allocation results to the location
// registry and to its own metadata at the same points. The kernel reads only the
// registry, so it has no layout knowledge of the instance metadata.
// Allocation is variable-level: one location per variable. Entries are
// version-level, so a variable's location is projected onto each of its versions.
// Rule 1: two coexisting entries must not share a location.
// Rule 2: every read of a resident variable must be covered by an active version.
// Eviction and call-site checks are declared in the instance table through
// needs_eviction and needs_call_sites, but this kernel does not implement them.

RPT_MAX : int = 8              // 规则违反诊断每函数每规则打印上限（计数不封顶）

// Location registry: entry to opaque location. The kernel only compares, sorts,
// and checks equality of these values; it has no register names or domain
// encoding. The instance registers and clears entries after writing its own
// metadata. A full entry-table rebuild resets the registry. Each slot is 4 bytes;
// -1 means unregistered.
g_loc_registry_buf : string, mut   // 4 bytes per slot; slot e is entry e location or -1
g_loc_registry_cap : int, mut      // number of slots

fn loc_registry_reset():
    // Called when the entry table is rebuilt. Clear all registered slots to -1.
    // Newly grown slots are initialized by kern_loc_assign.
    zi: mut = 0
    loop:
        if zi >= g_loc_registry_cap:
            break
        encodeField(g_loc_registry_buf, zi * 4, -1, littleEndianField(4))
        zi = zi + 1

fn kern_loc_assign(entry_idx: int, loc: int):
    if entry_idx < 0:
        return
    if entry_idx >= g_loc_registry_cap:
        nc: mut = g_loc_registry_cap * 2
        if nc < 64:
            nc = 64
        if nc <= entry_idx:
            nc = entry_idx + 64
        nb := alloc(nc * 4)
        byteCopy(g_loc_registry_buf, 0, nb, 0, g_loc_registry_cap * 4)
        zi: mut = g_loc_registry_cap
        loop:
            if zi >= nc:
                break
            encodeField(nb, zi * 4, -1, littleEndianField(4))   // -1 means unregistered
            zi = zi + 1
        g_loc_registry_buf = nb
        g_loc_registry_cap = nc
    encodeField(g_loc_registry_buf, entry_idx * 4, loc, littleEndianField(4))

fn kern_loc_clear(entry_idx: int):
    if entry_idx < 0 || entry_idx >= g_loc_registry_cap:
        return
    encodeField(g_loc_registry_buf, entry_idx * 4, -1, littleEndianField(4))

fn kern_loc_of(entry_idx: int) -> int:
    if entry_idx < 0 || entry_idx >= g_loc_registry_cap:
        return -1
    return buf_read_i32(g_loc_registry_buf, entry_idx * 4)

// Variable-level residency query. Allocation is one location per variable, so
// every version entry of a variable has the same location. Any registered entry
// means the variable is resident, and its location is that entry's location.
// The query locates the function's variable window first, then scans that entry
// segment instead of the whole table.
fn meta_reg_for_var(var_idx: int) -> int:
    fi: mut = 0
    loop:
        if fi >= g_ir_func_count:
            break
        vs := decodeField(g_ir_func_var_start, fi * 8, signedLittleEndianField(8))
        vc := decodeField(g_ir_func_var_count, fi * 8, signedLittleEndianField(8))
        if var_idx >= vs && var_idx < vs + vc:
            es := entry_start(fi)
            ec := entry_count(fi)
            ei: mut = 0
            loop:
                if ei >= ec:
                    break
                e := es + ei
                if ent_var(e) == var_idx:
                    loc := kern_loc_of(e)
                    if loc >= 0:
                        return loc
                ei = ei + 1
            return -1   // no registered entry in this window: not resident
        fi = fi + 1
    return -1   // outside every function variable window: not resident

// Compare two 16-byte records for sorting by (loc, live_start).
fn rl_rec_lt(buf: string, a: int, b: int) -> int:
    la := decodeField(buf, a * 16, signedLittleEndianField(8))
    lb := decodeField(buf, b * 16, signedLittleEndianField(8))
    if la != lb:
        if la < lb:
            return 1
        return 0
    ea := decodeField(buf, a * 16 + 8, signedLittleEndianField(8))
    eb := decodeField(buf, b * 16 + 8, signedLittleEndianField(8))
    if ent_live_start(ea) < ent_live_start(eb):
        return 1
    return 0

// Bottom-up merge sort for 16-byte {loc, entry} records. O(k log k), so the
// same-location sweep does not compare every pair.
fn rl_merge_sort(buf: string, n: int):
    if n <= 1:
        return
    tmp := alloc(n * 16)
    width: mut = 1
    loop:
        if width >= n:
            break
        left: mut = 0
        loop:
            if left >= n:
                break
            mid: mut = left + width
            if mid > n:
                mid = n
            right: mut = left + width * 2
            if right > n:
                right = n
            i: mut = left
            j: mut = mid
            k: mut = left
            loop:
                if i >= mid || j >= right:
                    break
                if rl_rec_lt(buf, i, j) != 0:
                    encodeField(tmp, k * 16, decodeField(buf, i * 16, signedLittleEndianField(8)), littleEndianField(8))
                    encodeField(tmp, k * 16 + 8, decodeField(buf, i * 16 + 8, signedLittleEndianField(8)), littleEndianField(8))
                    i = i + 1
                else:
                    encodeField(tmp, k * 16, decodeField(buf, j * 16, signedLittleEndianField(8)), littleEndianField(8))
                    encodeField(tmp, k * 16 + 8, decodeField(buf, j * 16 + 8, signedLittleEndianField(8)), littleEndianField(8))
                    j = j + 1
                k = k + 1
            loop:
                if i >= mid:
                    break
                encodeField(tmp, k * 16, decodeField(buf, i * 16, signedLittleEndianField(8)), littleEndianField(8))
                encodeField(tmp, k * 16 + 8, decodeField(buf, i * 16 + 8, signedLittleEndianField(8)), littleEndianField(8))
                i = i + 1
                k = k + 1
            loop:
                if j >= right:
                    break
                encodeField(tmp, k * 16, decodeField(buf, j * 16, signedLittleEndianField(8)), littleEndianField(8))
                encodeField(tmp, k * 16 + 8, decodeField(buf, j * 16 + 8, signedLittleEndianField(8)), littleEndianField(8))
                j = j + 1
                k = k + 1
            left = right
        zi: mut = 0
        loop:
            if zi >= n:
                break
            encodeField(buf, zi * 16, decodeField(tmp, zi * 16, signedLittleEndianField(8)), littleEndianField(8))
            encodeField(buf, zi * 16 + 8, decodeField(tmp, zi * 16 + 8, signedLittleEndianField(8)), littleEndianField(8))
            zi = zi + 1
        width = width * 2

// Print an opaque location. The kernel does not classify values as registers or
// runtime/instance home slots; that belongs to the instance. Rule 1 has two
// passes, the registry pass and the runtime-home pass, but they print the same
// report format.
fn rl_print_loc(loc: int):
    print("loc ")
    print(intStr(loc))

fn rl_func_name(fi: int):
    print("func ")
    print(intStr(fi))
    print(" (")
    print(istr_get(decodeField(g_ir_func_name_idx, fi * 8, signedLittleEndianField(8))))
    print(")")

// Rule 1 violation report. Printing is capped by RPT_MAX; the count is not
// capped. The prefix "entry-consistency" names the checked property, not the x86
// allocator.
fn rl_report_rule1(func_i: int, loc: int, e1: int, e2: int):
    print("entry-consistency: ")
    rl_func_name(func_i)
    print(": rule 1 violation: entries ")
    print(intStr(e1))
    print(" (var ")
    print(intStr(ent_var(e1)))
    print(") and ")
    print(intStr(e2))
    print(" (var ")
    print(intStr(ent_var(e2)))
    print(") both at ")
    rl_print_loc(loc)
    print(", coexist [")
    print(intStr(ent_live_start(e1)))
    print("..")
    print(intStr(ent_live_end(e1)))
    print("] x [")
    print(intStr(ent_live_start(e2)))
    print("..")
    print(intStr(ent_live_end(e2)))
    println("]")

// Rule 1 same-location sweep. Sort {loc, entry} records by (loc, live_start),
// then scan each equal-loc run while tracking the maximum live_end. If max_end
// reaches the next start, the intervals intersect and rule 1 is violated.
// cap_base is the number already printed in the other pass, so RPT_MAX applies
// across both passes.
fn rl_rule1_sweep(func_i: int, rec: string, cnt: int, cap_base: int) -> int:
    viol: mut = 0
    rl_merge_sort(rec, cnt)
    run_start: mut = 0
    loop:
        if run_start >= cnt:
            break
        run_end: mut = run_start + 1
        loop:
            if run_end >= cnt:
                break
            if decodeField(rec, run_end * 16, signedLittleEndianField(8)) != decodeField(rec, run_start * 16, signedLittleEndianField(8)):
                break
            run_end = run_end + 1
        maxj: mut = -1
        zi: mut = run_start
        loop:
            if zi >= run_end:
                break
            e := decodeField(rec, zi * 16 + 8, signedLittleEndianField(8))
            if maxj >= 0:
                mej := decodeField(rec, maxj * 16 + 8, signedLittleEndianField(8))
                if ent_live_end(mej) >= ent_live_start(e):
                    if cap_base + viol < RPT_MAX:
                        rl_report_rule1(func_i, decodeField(rec, zi * 16, signedLittleEndianField(8)), mej, e)
                    viol = viol + 1
            if maxj < 0 || ent_live_end(e) > ent_live_end(decodeField(rec, maxj * 16 + 8, signedLittleEndianField(8))):
                maxj = zi
            zi = zi + 1
        run_start = run_end
    return viol

// Rule 2 violation report: a read is not covered by any active version entry.
fn rl_report_rule2(func_i: int, gv: int, inst: int):
    print("entry-consistency: ")
    rl_func_name(func_i)
    print(": rule 2 violation: read of var ")
    print(intStr(gv))
    vn := get_ir_var_name(gv)
    if strlen(vn) > 0:
        print(" name=")
        print(vn)
    print(" at instr ")
    print(intStr(inst))
    println(" not covered by any active version entry")

// Rule 2: every read of a resident variable must be covered by an active version.
// Reads are source operands in s1 or s2. IR_STORE s1 is a write target, so it is
// excluded. The dest column is not scanned: a defining instruction writes a new
// value and does not read the old one. The three exceptional opcodes with dest >= 0
// but no definition have their reads covered by last_ref.
// The coverage obligation starts at the first versioned definition. Version ranges
// run from the definition to last_ref, so every read in the obligation window has
// a version by construction.
fn rl_rule2_func(func_i: int, vs: int, vc: int, nst: int, nc: int, es: int, ec: int) -> int:
    // vs/vc is the variable window [vs, vs+vc). nst/nc is the node window
    // [nst, nst+nc), taken from g_ir_func_instr_start/count.
    //
    // The verifier used to rescan every entry and every node once per resident
    // variable: O(vc * (ec + nc)). This pass builds var-indexed version and read
    // lists once, then walks each variable's reads in ascending order. The
    // diagnostic order (variable order, then instruction order) is unchanged.
    violations: mut = 0
    if vc <= 0 || nc <= 0:
        return 0
    resident := alloc(vc * 8)
    ver_cnt := alloc((vc + 1) * 8)
    read_cnt := alloc((vc + 1) * 8)
    zi: mut = 0
    loop:
        if zi >= vc:
            break
        encodeField(resident, zi * 8, 0, littleEndianField(8))
        encodeField(ver_cnt, zi * 8, 0, littleEndianField(8))
        encodeField(read_cnt, zi * 8, 0, littleEndianField(8))
        zi = zi + 1
    encodeField(ver_cnt, vc * 8, 0, littleEndianField(8))
    encodeField(read_cnt, vc * 8, 0, littleEndianField(8))

    // Count version entries per variable and mark resident variables. A variable
    // is resident when any of its entries has a registered location, which is
    // exactly meta_reg_for_var(gv) >= 0.
    total_ver: mut = 0
    ei: mut = 0
    loop:
        if ei >= ec:
            break
        e := es + ei
        gv := ent_var(e)
        if gv >= vs && gv < vs + vc:
            lv := gv - vs
            if kern_loc_of(e) >= 0:
                encodeField(resident, lv * 8, 1, littleEndianField(8))
            if ent_def(e) >= 0:
                encodeField(ver_cnt, lv * 8, decodeField(ver_cnt, lv * 8, signedLittleEndianField(8)) + 1, littleEndianField(8))
                total_ver = total_ver + 1
        ei = ei + 1

    ver_start := alloc((vc + 1) * 8)
    ver_cur := alloc(vc * 8)
    acc: mut = 0
    lv: mut = 0
    loop:
        if lv > vc:
            break
        encodeField(ver_start, lv * 8, acc, littleEndianField(8))
        if lv < vc:
            acc = acc + decodeField(ver_cnt, lv * 8, signedLittleEndianField(8))
            encodeField(ver_cur, lv * 8, decodeField(ver_start, lv * 8, signedLittleEndianField(8)), littleEndianField(8))
        lv = lv + 1
    vers : string, mut = ""
    if total_ver > 0:
        vers = alloc(total_ver * 8)
    ei = 0
    loop:
        if ei >= ec:
            break
        e := es + ei
        gv := ent_var(e)
        if gv >= vs && gv < vs + vc && ent_def(e) >= 0:
            lv = gv - vs
            pos := decodeField(ver_cur, lv * 8, signedLittleEndianField(8))
            encodeField(vers, pos * 8, e, littleEndianField(8))
            encodeField(ver_cur, lv * 8, pos + 1, littleEndianField(8))
        ei = ei + 1

    // Count reads per variable. IR_STORE s1 is a write target; IR_MATCH s2 is a
    // CASE table index. If one node reads the same variable through both
    // operands, it is one read obligation, matching the old rd flag.
    total_rd: mut = 0
    ii: mut = 0
    loop:
        if ii >= nc:
            break
        inst := nst + ii
        op := nod_op(inst)
        s1 := nod_s1(inst)
        s2 := nod_s2(inst)
        r1: mut = 0
        if op != IR_STORE && s1 >= vs && s1 < vs + vc:
            r1 = 1
        if r1 != 0:
            lv = s1 - vs
            encodeField(read_cnt, lv * 8, decodeField(read_cnt, lv * 8, signedLittleEndianField(8)) + 1, littleEndianField(8))
            total_rd = total_rd + 1
        if op != IR_MATCH && s2 >= vs && s2 < vs + vc:
            if r1 == 0 || s2 != s1:
                lv = s2 - vs
                encodeField(read_cnt, lv * 8, decodeField(read_cnt, lv * 8, signedLittleEndianField(8)) + 1, littleEndianField(8))
                total_rd = total_rd + 1
        ii = ii + 1

    read_start := alloc((vc + 1) * 8)
    read_cur := alloc(vc * 8)
    acc = 0
    lv = 0
    loop:
        if lv > vc:
            break
        encodeField(read_start, lv * 8, acc, littleEndianField(8))
        if lv < vc:
            acc = acc + decodeField(read_cnt, lv * 8, signedLittleEndianField(8))
            encodeField(read_cur, lv * 8, decodeField(read_start, lv * 8, signedLittleEndianField(8)), littleEndianField(8))
        lv = lv + 1
    reads : string, mut = ""
    if total_rd > 0:
        reads = alloc(total_rd * 8)
    ii = 0
    loop:
        if ii >= nc:
            break
        inst := nst + ii
        op := nod_op(inst)
        s1 := nod_s1(inst)
        s2 := nod_s2(inst)
        r1: mut = 0
        if op != IR_STORE && s1 >= vs && s1 < vs + vc:
            r1 = 1
        if r1 != 0:
            lv = s1 - vs
            pos := decodeField(read_cur, lv * 8, signedLittleEndianField(8))
            encodeField(reads, pos * 8, inst, littleEndianField(8))
            encodeField(read_cur, lv * 8, pos + 1, littleEndianField(8))
        if op != IR_MATCH && s2 >= vs && s2 < vs + vc:
            if r1 == 0 || s2 != s1:
                lv = s2 - vs
                pos := decodeField(read_cur, lv * 8, signedLittleEndianField(8))
                encodeField(reads, pos * 8, inst, littleEndianField(8))
                encodeField(read_cur, lv * 8, pos + 1, littleEndianField(8))
        ii = ii + 1

    // Variable-major obligation check. Reads for each variable are already in
    // ascending instruction order, so the version cursor only moves forward.
    lv = 0
    loop:
        if lv >= vc:
            break
        if decodeField(resident, lv * 8, signedLittleEndianField(8)) != 0:
            vstart := decodeField(ver_start, lv * 8, signedLittleEndianField(8))
            vend := decodeField(ver_start, (lv + 1) * 8, signedLittleEndianField(8))
            if vend > vstart:
                first := decodeField(vers, vstart * 8, signedLittleEndianField(8))
                first_def := ent_def(first)
                cursor: mut = 0
                m := vend - vstart
                r0 := decodeField(read_start, lv * 8, signedLittleEndianField(8))
                r1 := decodeField(read_start, (lv + 1) * 8, signedLittleEndianField(8))
                ri: mut = r0
                loop:
                    if ri >= r1:
                        break
                    inst := decodeField(reads, ri * 8, signedLittleEndianField(8))
                    if inst >= first_def:
                        loop:
                            if cursor + 1 >= m:
                                break
                            nx := decodeField(vers, (vstart + cursor + 1) * 8, signedLittleEndianField(8))
                            if ent_def(nx) > inst:
                                break
                            cursor = cursor + 1
                        cv := decodeField(vers, (vstart + cursor) * 8, signedLittleEndianField(8))
                        if ent_live_end(cv) < inst:
                            if violations < RPT_MAX:
                                rl_report_rule2(func_i, vs + lv, inst)
                            violations = violations + 1
                    ri = ri + 1
        lv = lv + 1
    return violations

// Check one function: 0 = consistent, 1 = violation. It consumes the entry table
// and the location registry. alloc_registers must have run first, and registry
// writes must be paired with metadata writes.
fn verify_regalloc_consistency(func_i: int) -> int:
    if func_i < 0 || func_i >= g_ir_func_count:
        return 0
    es := entry_start(func_i)
    ec := entry_count(func_i)
    if ec <= 0:
        return 0
    // The node window comes from g_ir_func_instr_start/count and is passed to
    // rl_rule2_func as nst/nc. Node fields are read through nod_*.
    ic := decodeField(g_ir_func_instr_count, func_i * 8, signedLittleEndianField(8))
    ist := decodeField(g_ir_func_instr_start, func_i * 8, signedLittleEndianField(8))
    vc := decodeField(g_ir_func_var_count, func_i * 8, signedLittleEndianField(8))
    vs := decodeField(g_ir_func_var_start, func_i * 8, signedLittleEndianField(8))

    // Rule 1 has two passes:
    //   1. Registry pass: entries with kern_loc_of(e) >= 0 grouped by location.
    //   2. Runtime-home pass: entries with ent_runtime_home >= 0 grouped by the
    //      instance-side slot value, skipping -1.
    // The registry pass runs first. Entries already registered are excluded from
    // the runtime-home pass; an entry with both is not produced by the current
    // paths.
    reg_cnt: mut = 0
    home_cnt: mut = 0
    ei: mut = 0
    loop:
        if ei >= ec:
            break
        e := es + ei
        if ent_live_start(e) >= 0 && ent_live_end(e) >= 0:
            if kern_loc_of(e) >= 0:
                reg_cnt = reg_cnt + 1
            else if ent_runtime_home(e) >= 0:
                home_cnt = home_cnt + 1
        ei = ei + 1
    rule1_viol: mut = 0
    // Registry pass.
    if reg_cnt > 1:
        rec : string, mut = alloc(reg_cnt * 16)
        ci: mut = 0
        ei = 0
        loop:
            if ei >= ec:
                break
            e := es + ei
            if ent_live_start(e) >= 0 && ent_live_end(e) >= 0:
                loc := kern_loc_of(e)
                if loc >= 0:
                    encodeField(rec, ci * 16, loc, littleEndianField(8))
                    encodeField(rec, ci * 16 + 8, e, littleEndianField(8))
                    ci = ci + 1
            ei = ei + 1
        rule1_viol = rl_rule1_sweep(func_i, rec, reg_cnt, 0)
    // Runtime-home pass. cap_base carries the number already printed so RPT_MAX
    // applies across both passes.
    if home_cnt > 1:
        rec : string, mut = alloc(home_cnt * 16)
        ci: mut = 0
        ei = 0
        loop:
            if ei >= ec:
                break
            e := es + ei
            if ent_live_start(e) >= 0 && ent_live_end(e) >= 0:
                h := ent_runtime_home(e)
                if h >= 0:
                    encodeField(rec, ci * 16, h, littleEndianField(8))
                    encodeField(rec, ci * 16 + 8, e, littleEndianField(8))
                    ci = ci + 1
            ei = ei + 1
        rule1_viol = rule1_viol + rl_rule1_sweep(func_i, rec, home_cnt, rule1_viol)

    // Rule 2: active-version coverage for resident variables.
    rule2_viol: mut = 0
    if vc > 0 && ic > 0:
        rule2_viol = rl_rule2_func(func_i, vs, vc, ist, ic, es, ec)

    if rule1_viol > 0 || rule2_viol > 0:
        return 1
    return 0

// Check all functions: 0 = all consistent, otherwise the number of violating
// functions. Diagnostics are printed for violations; success is silent.
// The instance can also query entries_coexist, coexist_version_conflicts, and
// coexist_home_conflicts for evidence. The kernel does not write instance
// structures.
fn regalloc_verify_all() -> int:
    bad: mut = 0
    fi: mut = 0
    loop:
        if fi >= g_ir_func_count:
            break
        bad = bad + verify_regalloc_consistency(fi)
        fi = fi + 1
    return bad

// ==================================================================
// Semantic object model: object accessors and the in-memory NOD image.
// The kernel holds the object form of the v7 carrier so accessors can read
// kernel buffers instead of rescanning a file.
//   Nodes: g_v7_nod_sem holds 32-byte semantic records with the same field
//          offsets as the on-disk record, minus adjacency. g_v7_nod_meta holds
//          16-byte {first_edge, edge_count} records.
//   Edges: g_v7_edges and g_v7_edge_count hold 8-byte {to_nod, kind} records in
//          node order. The buffer is declared in ccr_io.cr.
//   Entries: the ent_* family in this file. Regions are traversed through REG
//            rows; there is no region_of_nod object.
// load_ccr in ccr_io.cr loads and validates the object image. Linear NOD to
// g_ir_instrs reconstruction belongs to the instance in regalloc.cr.
// This file has no linear-stream accessor references. Node fields are read
// through nod_*; the loader or populate_nod_objects fills the buffers. Accessors
// use buf_read_* so signed values keep their sign; callers guarantee in-range
// indexes.
ESZ_NOD_SEM : int = 32    // 32-byte semantic record, with the on-disk adjacency fields removed
ESZ_NOD_META : int = 16   // 16-byte adjacency record {first_edge, edge_count}
OFF_NS_OP : int = 0       // semantic field offsets mirror the on-disk record
OFF_NS_DEST : int = 4
OFF_NS_S1 : int = 8
OFF_NS_S2 : int = 16
OFF_NS_S3 : int = 20
// v10 NOD semantic fields. type_id is a TYPE row (-1 = none); flags is the
// semantic feature word (CCR_NOD_FLAG_*). Neither carries a width, byte extent,
// stride, or alignment. There is no disk `item` field in v10.
OFF_NS_TYPE_ID : int = 24
OFF_NS_FLAGS : int = 28

g_v7_nod_sem : string, mut   // NOD semantic records, ESZ_NOD_SEM per node, filled by the loader
g_v7_nod_meta : string, mut  // NOD adjacency records, ESZ_NOD_META per node
g_v7_nod_count : int, mut    // number of NOD records, valid after load

// Node accessors. n is a NOD node coordinate in [0, g_v7_nod_count). Semantic
// fields come from g_v7_nod_sem and adjacency from g_v7_nod_meta. Unsigned fields
// use buf_read_u32, signed fields use buf_read_i32, and s1 uses buf_read_i64.
fn nod_op(n: int) -> int:
    return buf_read_u32(g_v7_nod_sem, n * ESZ_NOD_SEM + OFF_NS_OP)
fn nod_dest(n: int) -> int:
    return buf_read_i32(g_v7_nod_sem, n * ESZ_NOD_SEM + OFF_NS_DEST)
fn nod_s1(n: int) -> int:
    return buf_read_i64(g_v7_nod_sem, n * ESZ_NOD_SEM + OFF_NS_S1)
fn nod_s2(n: int) -> int:
    return buf_read_i32(g_v7_nod_sem, n * ESZ_NOD_SEM + OFF_NS_S2)
fn nod_s3(n: int) -> int:
    return buf_read_i32(g_v7_nod_sem, n * ESZ_NOD_SEM + OFF_NS_S3)
// Semantic type-id accessor (v10 NOD `type_id`). >= 0 is a TYPE row; -1 means
// none. It reads i32 so -1 stays -1.
fn nod_type_id(n: int) -> int:
    return buf_read_i32(g_v7_nod_sem, n * ESZ_NOD_SEM + OFF_NS_TYPE_ID)
// Semantic node feature flags (v10 NOD `flags`). Read as unsigned: the word is a
// bitset of CCR_NOD_FLAG_* features, never a width or byte offset.
fn nod_type_flags(n: int) -> int:
    return buf_read_u32(g_v7_nod_sem, n * ESZ_NOD_SEM + OFF_NS_FLAGS)
// Legacy derived-code view for diagnostics and for emit consumers that still
// read a single code word. Bounds/spawn features come from flags. Target facts
// (IR_DEREF/IR_STORE_PTR access width) are reconstructed by the instance, not
// here, so this returns type_id (-1 when the node has no semantic type).
fn nod_tk(n: int) -> int:
    op := nod_op(n)
    fl := nod_type_flags(n)
    if op == IR_BOUNDS_CHECK:
        if fl % 2 == 1:
            return 1
        return 0
    return nod_type_id(n)
fn nod_edge_first(n: int) -> int:
    return decodeField(g_v7_nod_meta, n * ESZ_NOD_META, signedLittleEndianField(8))
fn nod_edge_count(n: int) -> int:
    return decodeField(g_v7_nod_meta, n * ESZ_NOD_META + 8, signedLittleEndianField(8))

// Edge accessors. e is a global edge index in [0, g_v7_edge_count). Each 8-byte
// record packs to_nod in the low 32 bits and kind in the high 32 bits.
fn v7_edge_to(e: int) -> int:
    return buf_read_u32(g_v7_edges, e * 8)
fn v7_edge_kind(e: int) -> int:
    return buf_read_u32(g_v7_edges, e * 8 + 4)

// Query the inputs of node n by walking its outgoing edges. The adjacency
// interval is [nod_edge_first(n), nod_edge_first(n) + nod_edge_count(n)); edges
// are contiguous per node and first_edge is the prefix sum. A node with no
// outgoing edges has an empty interval. This function prints each edge for the
// object-surface dump; future consumers can read the same accessors directly.
fn nod_inputs(n: int):
    last: mut = nod_edge_first(n) + nod_edge_count(n)
    ej: mut = nod_edge_first(n)
    loop:
        if ej >= last:
            break
        print("edge ")
        print(intStr(n))
        print(" to ")
        print(intStr(v7_edge_to(ej)))
        print(" kind ")
        println(intStr(v7_edge_kind(ej)))
        ej = ej + 1
