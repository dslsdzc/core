// === classify.cr ===
// HDFG four-dimensional classification (V6 M1 graph-fact subset).
//
// Scope: this module classifies the graph facts the M1 bootstrap compiler
// already has -- regions, data edges, state edges, and intra-function control
// edges (IR_JUMP / IR_MATCH case targets). It deliberately does NOT implement
// the full relation, property, or mapping semantics of later milestones.
//
// The four orthogonal dimensions are the S23 model:
//   dependency structure : DAG | CYCLIC | UNKNOWN
//   loop semantics       : ITER | FIXPT | UNKNOWN | N/A
//   relation form        : MUTUAL | NONMUTUAL | UNKNOWN | N/A
//   knowledge state      : FULL | PARTIAL | UNKNOWN
//
// S16 judgement rules used here:
//   * SCC/region decomposition first. A region is DAG when its intra-region
//     graph (data + state + control edges) is acyclic; otherwise CYCLIC.
//   * A cycle only makes the loop dimension "pending". ITER needs explicit
//     state-progression evidence: a loop/for region with a back edge AND a
//     variable that is both stored and read inside the region.
//   * FIXPT is never emitted: M1 has no lattice/operator/monotonicity proof.
//     Absence of that proof stays UNKNOWN, never a negative conclusion.
//   * A loop/while shape is not FIXPT evidence; a parent region never copies a
//     child's loop/relation conclusion. Parent and child profiles are separate.
//   * MUTUAL needs an explicit joint constraint predicate node. M1 builds no
//     such node. A cross-coupled mutable-state pattern is reported only as a
//     candidate (mutual_candidates=1) while the form stays UNKNOWN.
//
// Storage shape: the compiler's DFNode/DFEdge/SG tables are flat byte buffers
// with named offsets, and the backend consumes that flat form. Profiles follow
// the same convention: GraphClassificationProfile is the schema (the `type`
// below) and one fixed-size record per region lives in g_cls_prof. Keeping the
// record flat avoids a parallel struct layout/ABI that would have to be kept in
// sync with the SG table. Consumers use the named CLS_P_* offsets/accessors.

// --- Dimension values ---

CLS_DEP_DAG     : int = 0
CLS_DEP_CYCLIC  : int = 1
CLS_DEP_UNKNOWN : int = 2

CLS_LOOP_ITER    : int = 0
CLS_LOOP_FIXPT   : int = 1   // not emitted in M1 (no proof)
CLS_LOOP_UNKNOWN : int = 2
CLS_LOOP_NA      : int = 3

CLS_REL_MUTUAL     : int = 0   // not emitted in M1 (no predicate node)
CLS_REL_NONMUTUAL  : int = 1
CLS_REL_UNKNOWN    : int = 2
CLS_REL_NA         : int = 3

CLS_KNOW_FULL    : int = 0
CLS_KNOW_PARTIAL : int = 1
CLS_KNOW_UNKNOWN : int = 2

// --- Reason codes (stable machine-readable evidence) ---

CLS_R_DEP_ACYCLIC : int = 0
CLS_R_DEP_CYCLE   : int = 1
CLS_R_DEP_INVALID : int = 2

CLS_R_LOOP_NO_CYCLE    : int = 0
CLS_R_LOOP_PROGRESS    : int = 1
CLS_R_LOOP_NO_PROGRESS : int = 2
CLS_R_LOOP_NOT_OWNED   : int = 3
CLS_R_LOOP_INVALID     : int = 4
CLS_R_LOOP_FIXPT_PROOF : int = 5

CLS_R_REL_NO_DEP           : int = 0
CLS_R_REL_ONE_WAY          : int = 1
CLS_R_REL_STATE_FEEDBACK   : int = 2
CLS_R_REL_MUTUAL_CANDIDATE : int = 3
CLS_R_REL_INVALID          : int = 4
CLS_R_REL_MUTUAL_PROOF     : int = 5

// --- Profile schema ---

type GraphClassificationProfile = <
    region: int
    owner_func: int
    region_kind: int
    node_start: int
    node_end: int
    parent: int
    dep_structure: int
    loop_semantics: int
    relation_form: int
    knowledge: int
    dep_reason: int
    loop_reason: int
    relation_reason: int
    data_edges: int
    state_edges: int
    control_edges: int
    stores: int
    feedback_vars: int
    mutual_candidates: int
    control_back_edges: int
    cycle_processed: int
    cycle_nodes: int
>

// Flat record offsets. Keep in field order and 8-byte aligned.
CLS_P_REGION             : int = 0
CLS_P_OWNER_FUNC         : int = 8
CLS_P_REGION_KIND        : int = 16
CLS_P_NODE_START         : int = 24
CLS_P_NODE_END           : int = 32
CLS_P_PARENT             : int = 40
CLS_P_DEP                : int = 48
CLS_P_LOOP               : int = 56
CLS_P_RELATION           : int = 64
CLS_P_KNOWLEDGE          : int = 72
CLS_P_DEP_REASON         : int = 80
CLS_P_LOOP_REASON        : int = 88
CLS_P_RELATION_REASON    : int = 96
CLS_P_DATA_EDGES         : int = 104
CLS_P_STATE_EDGES        : int = 112
CLS_P_CONTROL_EDGES      : int = 120
CLS_P_STORES             : int = 128
CLS_P_FEEDBACK_VARS      : int = 136
CLS_P_MUTUAL_CANDIDATES  : int = 144
CLS_P_CONTROL_BACK       : int = 152
CLS_P_CYCLE_PROCESSED    : int = 160
CLS_P_CYCLE_NODES        : int = 168
ESZ_CLS_PROFILE          : int = 176

// --- Tables ---

g_cls_prof : string, mut
g_cls_prof_cap : int, mut
g_cls_region_count : int, mut

// Per-function label index. Label ids are unique inside one generated function
// but are NOT globally unique after an incremental `.cir` cache load: a cached
// function keeps generation-time label ids while a cold function starts a new
// allocation sequence at 1. Keying by (function, label) keeps control targets
// correct in both cold and warm runs.
g_cls_label_head : string, mut
g_cls_label_next : string, mut
g_cls_label_id : string, mut
g_cls_label_node : string, mut

// DFNode index -> IR function index (-1 outside every function body).
g_cls_node_func : string, mut
g_cls_node_func_cap : int, mut

// Kahn workspace, sized once to the current DF node count.
g_cls_indeg : string, mut
g_cls_indeg_cap : int, mut
g_cls_queue : string, mut
g_cls_queue_cap : int, mut

// Per-variable store/read markers. A marker is valid only when its stamp equals
// the current region stamp; this avoids clearing a whole variable table per
// region while keeping nested regions independent.
g_cls_read_stamp : string, mut
g_cls_is_read : string, mut
g_cls_store_stamp : string, mut
g_cls_is_stored : string, mut
g_cls_var_cap : int, mut
g_cls_stored : string, mut
g_cls_stored_cap : int, mut
g_cls_stored_count : int, mut
g_cls_stamp : int, mut
g_cls_last_processed : int, mut
g_cls_last_nodes : int, mut

// --- Table growth ---

fn cls_grow_prof(needed: int):
    if needed < g_cls_prof_cap:
        return
    nc: mut = g_cls_prof_cap * 2
    if nc < 16:
        nc = 16
    if nc < needed:
        nc = needed + 16
    nb := alloc(nc * ESZ_CLS_PROFILE)
    i: mut = 0
    loop:
        if i >= nc * ESZ_CLS_PROFILE:
            break
        encodeField(nb, i, 0, littleEndianField(8))
        i = i + 8
    if g_cls_prof_cap > 0:
        byteCopy(g_cls_prof, 0, nb, 0, g_cls_prof_cap * ESZ_CLS_PROFILE)
    g_cls_prof = nb
    g_cls_prof_cap = nc

fn cls_grow_indeg(needed: int):
    if needed < g_cls_indeg_cap:
        return
    nc: mut = g_cls_indeg_cap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    nb := alloc(nc * 8)
    g_cls_indeg = nb
    g_cls_indeg_cap = nc

fn cls_grow_queue(needed: int):
    if needed < g_cls_queue_cap:
        return
    nc: mut = g_cls_queue_cap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    nb := alloc(nc * 8)
    g_cls_queue = nb
    g_cls_queue_cap = nc

fn cls_grow_var(needed: int):
    if needed < g_cls_var_cap:
        return
    nc: mut = g_cls_var_cap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    nr := alloc(nc * 8)
    ni := alloc(nc * 8)
    nst := alloc(nc * 8)
    nis := alloc(nc * 8)
    i: mut = 0
    loop:
        if i >= nc:
            break
        encodeField(nr, i * 8, 0, littleEndianField(8))
        encodeField(ni, i * 8, 0, littleEndianField(8))
        encodeField(nst, i * 8, 0, littleEndianField(8))
        encodeField(nis, i * 8, 0, littleEndianField(8))
        i = i + 1
    if g_cls_var_cap > 0:
        byteCopy(g_cls_read_stamp, 0, nr, 0, g_cls_var_cap * 8)
        byteCopy(g_cls_is_read, 0, ni, 0, g_cls_var_cap * 8)
        byteCopy(g_cls_store_stamp, 0, nst, 0, g_cls_var_cap * 8)
        byteCopy(g_cls_is_stored, 0, nis, 0, g_cls_var_cap * 8)
    g_cls_read_stamp = nr
    g_cls_is_read = ni
    g_cls_store_stamp = nst
    g_cls_is_stored = nis
    g_cls_var_cap = nc

fn cls_grow_stored(needed: int):
    if needed < g_cls_stored_cap:
        return
    nc: mut = g_cls_stored_cap * 2
    if nc < 16:
        nc = 16
    if nc < needed:
        nc = needed + 16
    nb := alloc(nc * 8)
    if g_cls_stored_cap > 0:
        byteCopy(g_cls_stored, 0, nb, 0, g_cls_stored_cap * 8)
    g_cls_stored = nb
    g_cls_stored_cap = nc

// --- Profile accessors ---

fn cls_prof_set(si: int, foff: int, val: int):
    encodeField(g_cls_prof, si * ESZ_CLS_PROFILE + foff, val, littleEndianField(8))

fn cls_prof_get(si: int, foff: int) -> int:
    return decodeField(g_cls_prof, si * ESZ_CLS_PROFILE + foff, signedLittleEndianField(8))

fn classification_region_count() -> int:
    return g_cls_region_count

fn classification_region_dep(si: int) -> int:
    if si < 0 || si >= g_cls_region_count:
        return CLS_DEP_UNKNOWN
    return cls_prof_get(si, CLS_P_DEP)

fn classification_region_loop(si: int) -> int:
    if si < 0 || si >= g_cls_region_count:
        return CLS_LOOP_UNKNOWN
    return cls_prof_get(si, CLS_P_LOOP)

fn classification_region_relation(si: int) -> int:
    if si < 0 || si >= g_cls_region_count:
        return CLS_REL_UNKNOWN
    return cls_prof_get(si, CLS_P_RELATION)

fn classification_region_knowledge(si: int) -> int:
    if si < 0 || si >= g_cls_region_count:
        return CLS_KNOW_UNKNOWN
    return cls_prof_get(si, CLS_P_KNOWLEDGE)

// --- Label / function maps ---

// Labels are unique within one generated function, but a warm `.cir` cache can
// mix cached functions (old label ids) with cold functions (new ids starting at
// 1). A global label->node table would therefore collide across functions, so
// each function gets a linked list of its own labels. The index requires the
// node->function map, so cls_build_node_func must run first.
fn cls_build_label_index():
    nf: mut = g_ir_func_count
    if nf < 1:
        nf = 1
    g_cls_label_head = alloc(nf * 8)
    i: mut = 0
    loop:
        if i >= nf:
            break
        encodeField(g_cls_label_head, i * 8, -1, littleEndianField(8))
        i = i + 1
    ni: mut = g_ir_instr_count
    if ni < 1:
        ni = 1
    g_cls_label_next = alloc(ni * 8)
    g_cls_label_id = alloc(ni * 8)
    g_cls_label_node = alloc(ni * 8)
    k: mut = 0
    loop:
        if k >= g_ir_instr_count:
            break
        if iri_op(k) == IR_LABEL:
            f := cls_owner_of_node(k)
            if f >= 0 && f < nf:
                old := decodeField(g_cls_label_head, f * 8, signedLittleEndianField(8))
                encodeField(g_cls_label_next, k * 8, old, littleEndianField(8))
                encodeField(g_cls_label_id, k * 8, iri_s1(k), littleEndianField(8))
                encodeField(g_cls_label_node, k * 8, k, littleEndianField(8))
                encodeField(g_cls_label_head, f * 8, k, littleEndianField(8))
        k = k + 1

fn cls_label_lookup(f: int, lbl: int) -> int:
    if f < 0 || f >= g_ir_func_count:
        return -1
    x: mut = decodeField(g_cls_label_head, f * 8, signedLittleEndianField(8))
    loop:
        if x < 0:
            break
        if decodeField(g_cls_label_id, x * 8, signedLittleEndianField(8)) == lbl:
            return decodeField(g_cls_label_node, x * 8, signedLittleEndianField(8))
        x = decodeField(g_cls_label_next, x * 8, signedLittleEndianField(8))
    return -1

fn cls_build_node_func():
    n := g_df_node_count
    g_cls_node_func = alloc((n + 1) * 8)
    g_cls_node_func_cap = n + 1
    i: mut = 0
    loop:
        if i > n:
            break
        encodeField(g_cls_node_func, i * 8, -1, littleEndianField(8))
        i = i + 1
    f: mut = 0
    loop:
        if f >= g_ir_func_count:
            break
        start := decodeField(g_ir_func_instr_start, f * 8, signedLittleEndianField(8))
        cnt := decodeField(g_ir_func_instr_count, f * 8, signedLittleEndianField(8))
        j: mut = start
        loop:
            if j >= start + cnt:
                break
            if j >= 0 && j < n:
                encodeField(g_cls_node_func, j * 8, f, littleEndianField(8))
            j = j + 1
        f = f + 1

fn cls_owner_of_node(n: int) -> int:
    if n < 0 || n >= g_cls_node_func_cap:
        return -1
    return decodeField(g_cls_node_func, n * 8, signedLittleEndianField(8))

// --- Control edges ---
//
// The dataflow table stores def-use (kind 0) and state (kind 1) edges only.
// Region topology still needs control transfer, so IR_JUMP / IR_MATCH targets
// and ordinary fall-through sequencing are added for the intra-region
// SCC/topology judgement. Without fall-through, a loop back edge is not a graph
// cycle when the loop body has no dense data/state chain. These control edges
// are not written back into g_df_edges.

fn cls_control_count(n: int) -> int:
    op := iri_op(n)
    if op == IR_JUMP:
        return 1
    if op == IR_MATCH:
        cnt := iri_s3(n)
        if cnt < 0:
            return 0
        return cnt
    if op == IR_RETURN:
        return 0
    return 1   // fall-through to n + 1

fn cls_control_label(n: int, k: int) -> int:
    op := iri_op(n)
    if op == IR_JUMP:
        if k == 0:
            return iri_s1(n)
        return -1
    if op == IR_MATCH:
        base := iri_s2(n)
        idx := base + k
        if idx < 0 || idx >= g_lat_case_count:
            return -1
        return decodeField(g_lat_case, idx * CCR_V12_CASE_DISK + CCR_CASE_TARGET, signedLittleEndianField(4))
    return -1

fn cls_control_target(n: int, k: int) -> int:
    op := iri_op(n)
    if op != IR_JUMP && op != IR_MATCH && op != IR_RETURN:
        if k == 0:
            return n + 1   // fall-through
        return -1
    lbl := cls_control_label(n, k)
    if lbl < 0:
        return -1
    return cls_label_lookup(cls_owner_of_node(n), lbl)

// --- Acyclicity (Kahn) ---
//
// Returns 1 when the region subgraph has a cycle, 0 when it is a DAG.
// Only edges with both endpoints inside [start, end) participate; nested
// regions are included because their node ranges are contiguous subranges.
fn cls_region_cyclic(start: int, end: int) -> int:
    nr := end - start
    g_cls_last_processed = 0
    g_cls_last_nodes = nr
    if nr <= 0:
        return 0
    // Reset indegrees for this range only.
    i: mut = start
    loop:
        if i >= end:
            break
        encodeField(g_cls_indeg, i * 8, 0, littleEndianField(8))
        i = i + 1
    // Indegree pass.
    i = start
    loop:
        if i >= end:
            break
        e: mut = decodeField(g_df_nodes, i * ESZ_DFNODE + OFF_DF_FIRST_EDGE, signedLittleEndianField(8))
        loop:
            if e < 0:
                break
            to := decodeField(g_df_edges, e * ESZ_DFEDGE + OFF_DFE_TO, signedLittleEndianField(8))
            if to >= start && to < end:
                encodeField(g_cls_indeg, to * 8, decodeField(g_cls_indeg, to * 8, signedLittleEndianField(8)) + 1, littleEndianField(8))
            e = decodeField(g_df_edges, e * ESZ_DFEDGE + OFF_DFE_NEXT, signedLittleEndianField(8))
        cc := cls_control_count(i)
        k: mut = 0
        loop:
            if k >= cc:
                break
            t := cls_control_target(i, k)
            if t >= start && t < end:
                encodeField(g_cls_indeg, t * 8, decodeField(g_cls_indeg, t * 8, signedLittleEndianField(8)) + 1, littleEndianField(8))
            k = k + 1
        i = i + 1
    // Seed queue with indegree-zero nodes.
    head: mut = 0
    tail: mut = 0
    i = start
    loop:
        if i >= end:
            break
        if decodeField(g_cls_indeg, i * 8, signedLittleEndianField(8)) == 0:
            encodeField(g_cls_queue, tail * 8, i, littleEndianField(8))
            tail = tail + 1
        i = i + 1
    processed: mut = 0
    loop:
        if head >= tail:
            break
        n := decodeField(g_cls_queue, head * 8, signedLittleEndianField(8))
        head = head + 1
        processed = processed + 1
        e: mut = decodeField(g_df_nodes, n * ESZ_DFNODE + OFF_DF_FIRST_EDGE, signedLittleEndianField(8))
        loop:
            if e < 0:
                break
            to := decodeField(g_df_edges, e * ESZ_DFEDGE + OFF_DFE_TO, signedLittleEndianField(8))
            if to >= start && to < end:
                d := decodeField(g_cls_indeg, to * 8, signedLittleEndianField(8)) - 1
                encodeField(g_cls_indeg, to * 8, d, littleEndianField(8))
                if d == 0:
                    encodeField(g_cls_queue, tail * 8, to, littleEndianField(8))
                    tail = tail + 1
            e = decodeField(g_df_edges, e * ESZ_DFEDGE + OFF_DFE_NEXT, signedLittleEndianField(8))
        cc := cls_control_count(n)
        k: mut = 0
        loop:
            if k >= cc:
                break
            t := cls_control_target(n, k)
            if t >= start && t < end:
                d := decodeField(g_cls_indeg, t * 8, signedLittleEndianField(8)) - 1
                encodeField(g_cls_indeg, t * 8, d, littleEndianField(8))
                if d == 0:
                    encodeField(g_cls_queue, tail * 8, t, littleEndianField(8))
                    tail = tail + 1
            k = k + 1
    if processed < nr:
        g_cls_last_processed = processed
        return 1
    g_cls_last_processed = processed
    return 0

// --- Variable read/write evidence ---

fn cls_mark_read(v: int):
    if v < 0:
        return
    if v >= g_cls_var_cap:
        cls_grow_var(v + 1)
    if decodeField(g_cls_read_stamp, v * 8, signedLittleEndianField(8)) != g_cls_stamp:
        encodeField(g_cls_read_stamp, v * 8, g_cls_stamp, littleEndianField(8))
        encodeField(g_cls_is_read, v * 8, 0, littleEndianField(8))
    encodeField(g_cls_is_read, v * 8, 1, littleEndianField(8))

fn cls_mark_store(v: int):
    if v < 0:
        return
    if v >= g_cls_var_cap:
        cls_grow_var(v + 1)
    if decodeField(g_cls_store_stamp, v * 8, signedLittleEndianField(8)) != g_cls_stamp:
        encodeField(g_cls_store_stamp, v * 8, g_cls_stamp, littleEndianField(8))
        encodeField(g_cls_is_stored, v * 8, 0, littleEndianField(8))
        cls_grow_stored(g_cls_stored_count + 1)
        encodeField(g_cls_stored, g_cls_stored_count * 8, v, littleEndianField(8))
        g_cls_stored_count = g_cls_stored_count + 1
    encodeField(g_cls_is_stored, v * 8, 1, littleEndianField(8))

// Mark every variable value read by one instruction. The operand table mirrors
// df_connect_srcs in dataflow.cr: STORE's first operand is a write location, not
// a value read, so only its second operand is marked here. PHI is not emitted
// by the current frontend and df_connect_srcs records no edges for it.
fn cls_mark_reads(n: int):
    op := iri_op(n)
    s1 := iri_s1(n)
    s2 := iri_s2(n)
    s3 := iri_s3(n)
    if op == IR_BINARY:
        cls_mark_read(s1)
        cls_mark_read(s2)
        return
    if op == IR_UNARY:
        cls_mark_read(s1)
        return
    if op == IR_CALL:
        ac: mut = 0
        loop:
            if ac >= s2:
                break
            cls_mark_read(s1 + ac)
            ac = ac + 1
        return
    if op == IR_CALL_EXTERN:
        cls_mark_read(s2)
        return
    if op == IR_RETURN:
        cls_mark_read(s1)
        return
    if op == IR_STORE:
        cls_mark_read(s2)
        return
    if op == IR_LOAD:
        cls_mark_read(s1)
        return
    if op == IR_LOAD_FIELD:
        cls_mark_read(s1)
        return
    if op == IR_STORE_FIELD:
        cls_mark_read(s1)
        cls_mark_read(s2)
        return
    if op == IR_LOAD_INDEX:
        cls_mark_read(s1)
        return
    if op == IR_STORE_INDEX:
        cls_mark_read(s1)
        cls_mark_read(s2)
        return
    if op == IR_LOAD_INDEX_VAR:
        cls_mark_read(s1)
        cls_mark_read(s2)
        return
    if op == IR_STORE_INDEX_VAR:
        cls_mark_read(iri_dest(n))
        cls_mark_read(s1)
        cls_mark_read(s2)
        return
    if op == IR_MATCH:
        cls_mark_read(s1)
        return
    if op == IR_BOUNDS_CHECK:
        cls_mark_read(s1)
        if decodeField(g_df_nodes, n * ESZ_DFNODE + OFF_DF_AUX, signedLittleEndianField(8)) != 0:
            cls_mark_read(s2)
        return
    if op == IR_REF:
        cls_mark_read(s1)
        return
    if op == IR_DEREF:
        cls_mark_read(s1)
        return
    if op == IR_SLICE:
        cls_mark_read(s1)
        cls_mark_read(s2)
        cls_mark_read(s3)
        return
    if op == IR_STORE_PTR:
        cls_mark_read(s1)
        cls_mark_read(s2)
        return
    if op == IR_LOAD_ENUM_TAG:
        cls_mark_read(s1)
        return
    if op == IR_ARENA_NEW:
        cls_mark_read(s1)
        return
    if op == IR_ARENA_RESET:
        cls_mark_read(s1)
        return
    if op == IR_ARENA_CLEAR:
        cls_mark_read(s1)
        return
    if op == IR_INLINE:
        cls_mark_read(s1)
        return
    if op == IR_HOTPATCH_ROUTE:
        cls_mark_read(s2)
        return
    if op == IR_DYN_TAG:
        cls_mark_read(s1)
        return
    if op == IR_DYN_VAL:
        cls_mark_read(s1)
        return
    if op == IR_DYN_PACK:
        cls_mark_read(s1)
        return
    if op == IR_DYN_DISPATCH:
        cls_mark_read(s1)
        return
    if op == IR_LAZY_THUNK:
        cls_mark_read(s1)
        return
    if op == IR_LAZY_FORCE:
        cls_mark_read(s1)
        return

// Single-variable read query used by the cross-coupled candidate check. It must
// stay aligned with cls_mark_reads; keeping it separate avoids a closures/temp
// callback mechanism the compiler source does not use.
fn cls_instr_reads_var(n: int, v: int) -> int:
    if v < 0:
        return 0
    op := iri_op(n)
    s1 := iri_s1(n)
    s2 := iri_s2(n)
    s3 := iri_s3(n)
    if op == IR_BINARY:
        if s1 == v || s2 == v:
            return 1
        return 0
    if op == IR_UNARY:
        return cls_eq(s1, v)
    if op == IR_CALL:
        ac: mut = 0
        loop:
            if ac >= s2:
                break
            if s1 + ac == v:
                return 1
            ac = ac + 1
        return 0
    if op == IR_CALL_EXTERN:
        return cls_eq(s2, v)
    if op == IR_RETURN:
        return cls_eq(s1, v)
    if op == IR_STORE:
        return cls_eq(s2, v)
    if op == IR_LOAD:
        return cls_eq(s1, v)
    if op == IR_LOAD_FIELD:
        return cls_eq(s1, v)
    if op == IR_STORE_FIELD:
        if s1 == v || s2 == v:
            return 1
        return 0
    if op == IR_LOAD_INDEX:
        return cls_eq(s1, v)
    if op == IR_STORE_INDEX:
        if s1 == v || s2 == v:
            return 1
        return 0
    if op == IR_LOAD_INDEX_VAR:
        if s1 == v || s2 == v:
            return 1
        return 0
    if op == IR_STORE_INDEX_VAR:
        if iri_dest(n) == v || s1 == v || s2 == v:
            return 1
        return 0
    if op == IR_MATCH:
        return cls_eq(s1, v)
    if op == IR_BOUNDS_CHECK:
        if s1 == v:
            return 1
        if decodeField(g_df_nodes, n * ESZ_DFNODE + OFF_DF_AUX, signedLittleEndianField(8)) != 0 && s2 == v:
            return 1
        return 0
    if op == IR_REF:
        return cls_eq(s1, v)
    if op == IR_DEREF:
        return cls_eq(s1, v)
    if op == IR_SLICE:
        if s1 == v || s2 == v || s3 == v:
            return 1
        return 0
    if op == IR_STORE_PTR:
        if s1 == v || s2 == v:
            return 1
        return 0
    if op == IR_LOAD_ENUM_TAG:
        return cls_eq(s1, v)
    if op == IR_ARENA_NEW:
        return cls_eq(s1, v)
    if op == IR_ARENA_RESET:
        return cls_eq(s1, v)
    if op == IR_ARENA_CLEAR:
        return cls_eq(s1, v)
    if op == IR_INLINE:
        return cls_eq(s1, v)
    if op == IR_HOTPATCH_ROUTE:
        return cls_eq(s2, v)
    if op == IR_DYN_TAG:
        return cls_eq(s1, v)
    if op == IR_DYN_VAL:
        return cls_eq(s1, v)
    if op == IR_DYN_PACK:
        return cls_eq(s1, v)
    if op == IR_DYN_DISPATCH:
        return cls_eq(s1, v)
    if op == IR_LAZY_THUNK:
        return cls_eq(s1, v)
    if op == IR_LAZY_FORCE:
        return cls_eq(s1, v)
    return 0

fn cls_eq(a: int, b: int) -> int:
    if a == b:
        return 1
    return 0

fn cls_is_feedback_var(v: int) -> int:
    if v < 0 || v >= g_cls_var_cap:
        return 0
    if decodeField(g_cls_read_stamp, v * 8, signedLittleEndianField(8)) != g_cls_stamp:
        return 0
    if decodeField(g_cls_is_read, v * 8, signedLittleEndianField(8)) == 0:
        return 0
    if decodeField(g_cls_store_stamp, v * 8, signedLittleEndianField(8)) != g_cls_stamp:
        return 0
    if decodeField(g_cls_is_stored, v * 8, signedLittleEndianField(8)) == 0:
        return 0
    return 1

// Cross-coupled candidate check: does a store to `a` read `b`, and does a store
// to `b` read `a`, inside [start, end)? A cross-couple is only a candidate: the
// M1 graph has no joint constraint predicate node, so the relation form stays
// UNKNOWN.
fn cls_cross_couple(start: int, end: int, a: int, b: int) -> int:
    a_reads_b: mut = 0
    b_reads_a: mut = 0
    i: mut = start
    loop:
        if i >= end:
            break
        if iri_op(i) == IR_STORE:
            target := iri_s1(i)
            val := iri_s2(i)
            if target == a:
                if val == b:
                    a_reads_b = 1
                else if val >= 0:
                    p := decodeField(g_df_var_producer, val * 8, signedLittleEndianField(8))
                    if p >= start && p < end && cls_instr_reads_var(p, b) != 0:
                        a_reads_b = 1
            if target == b:
                if val == a:
                    b_reads_a = 1
                else if val >= 0:
                    p := decodeField(g_df_var_producer, val * 8, signedLittleEndianField(8))
                    if p >= start && p < end && cls_instr_reads_var(p, a) != 0:
                        b_reads_a = 1
        i = i + 1
    if a_reads_b != 0 && b_reads_a != 0:
        return 1
    return 0

// --- One region ---

fn cls_classify_region(si: int):
    kind := decodeField(g_sgs, si * ESZ_SG + OFF_SG_KIND, signedLittleEndianField(8))
    start := decodeField(g_sgs, si * ESZ_SG + OFF_SG_NSTART, signedLittleEndianField(8))
    end := decodeField(g_sgs, si * ESZ_SG + OFF_SG_EXIT, signedLittleEndianField(8))
    parent := decodeField(g_sgs, si * ESZ_SG + OFF_SG_PARENT, signedLittleEndianField(8))
    owner := cls_owner_of_node(start)
    cls_prof_set(si, CLS_P_REGION, si)
    cls_prof_set(si, CLS_P_OWNER_FUNC, owner)
    cls_prof_set(si, CLS_P_REGION_KIND, kind)
    cls_prof_set(si, CLS_P_NODE_START, start)
    cls_prof_set(si, CLS_P_NODE_END, end)
    cls_prof_set(si, CLS_P_PARENT, parent)

    // Defaults keep every field initialized even on the invalid-bounds path.
    cls_prof_set(si, CLS_P_DEP, CLS_DEP_UNKNOWN)
    cls_prof_set(si, CLS_P_LOOP, CLS_LOOP_UNKNOWN)
    cls_prof_set(si, CLS_P_RELATION, CLS_REL_UNKNOWN)
    cls_prof_set(si, CLS_P_KNOWLEDGE, CLS_KNOW_UNKNOWN)
    cls_prof_set(si, CLS_P_DEP_REASON, CLS_R_DEP_INVALID)
    cls_prof_set(si, CLS_P_LOOP_REASON, CLS_R_LOOP_INVALID)
    cls_prof_set(si, CLS_P_RELATION_REASON, CLS_R_REL_INVALID)
    cls_prof_set(si, CLS_P_DATA_EDGES, 0)
    cls_prof_set(si, CLS_P_STATE_EDGES, 0)
    cls_prof_set(si, CLS_P_CONTROL_EDGES, 0)
    cls_prof_set(si, CLS_P_STORES, 0)
    cls_prof_set(si, CLS_P_FEEDBACK_VARS, 0)
    cls_prof_set(si, CLS_P_MUTUAL_CANDIDATES, 0)
    cls_prof_set(si, CLS_P_CONTROL_BACK, 0)
    cls_prof_set(si, CLS_P_CYCLE_PROCESSED, 0)
    cls_prof_set(si, CLS_P_CYCLE_NODES, 0)

    if start < 0 || end < start || end > g_df_node_count:
        return

    // Dependency structure and edge evidence.
    cyclic := cls_region_cyclic(start, end)
    dep: mut = CLS_DEP_DAG
    dep_reason: mut = CLS_R_DEP_ACYCLIC
    if cyclic != 0:
        dep = CLS_DEP_CYCLIC
        dep_reason = CLS_R_DEP_CYCLE

    data_edges: mut = 0
    state_edges: mut = 0
    control_edges: mut = 0
    control_back: mut = 0
    stores: mut = 0
    g_cls_stamp = g_cls_stamp + 1
    g_cls_stored_count = 0
    i: mut = start
    loop:
        if i >= end:
            break
        // Outgoing data/state edges that stay inside the region.
        e: mut = decodeField(g_df_nodes, i * ESZ_DFNODE + OFF_DF_FIRST_EDGE, signedLittleEndianField(8))
        loop:
            if e < 0:
                break
            to := decodeField(g_df_edges, e * ESZ_DFEDGE + OFF_DFE_TO, signedLittleEndianField(8))
            if to >= start && to < end:
                ek := decodeField(g_df_edges, e * ESZ_DFEDGE + OFF_DFE_KIND, signedLittleEndianField(8))
                if ek == 0:
                    data_edges = data_edges + 1
                else:
                    state_edges = state_edges + 1
            e = decodeField(g_df_edges, e * ESZ_DFEDGE + OFF_DFE_NEXT, signedLittleEndianField(8))
        // Control targets inside the region.
        cc := cls_control_count(i)
        k: mut = 0
        loop:
            if k >= cc:
                break
            t := cls_control_target(i, k)
            if t >= start && t < end:
                control_edges = control_edges + 1
                if t <= i:
                    control_back = control_back + 1
            k = k + 1
        // State writes and value reads.
        if iri_op(i) == IR_STORE:
            target := iri_s1(i)
            if target >= 0:
                stores = stores + 1
                cls_mark_store(target)
        cls_mark_reads(i)
        i = i + 1

    feedback: mut = 0
    j: mut = 0
    loop:
        if j >= g_cls_stored_count:
            break
        v := decodeField(g_cls_stored, j * 8, signedLittleEndianField(8))
        if cls_is_feedback_var(v) != 0:
            feedback = feedback + 1
        j = j + 1

    // Loop semantics. A loop/for shape is a candidate, not a conclusion: ITER
    // additionally requires state progression inside the region (a variable
    // both stored and read). FIXPT is never emitted in M1.
    loop_sem: mut = CLS_LOOP_UNKNOWN
    loop_reason: mut = CLS_R_LOOP_NO_CYCLE
    if dep == CLS_DEP_DAG:
        loop_sem = CLS_LOOP_NA
        loop_reason = CLS_R_LOOP_NO_CYCLE
    else if kind == SG_LOOP || kind == SG_FOR:
        if feedback > 0:
            loop_sem = CLS_LOOP_ITER
            loop_reason = CLS_R_LOOP_PROGRESS
        else:
            loop_sem = CLS_LOOP_UNKNOWN
            loop_reason = CLS_R_LOOP_NO_PROGRESS
    else:
        loop_sem = CLS_LOOP_UNKNOWN
        loop_reason = CLS_R_LOOP_NOT_OWNED

    // Relation form. M1 has no joint constraint predicate node, so a mutable
    // state feedback stays UNKNOWN. A cross-coupled two-variable update is
    // reported as a candidate (S23 structural hint), never as MUTUAL.
    relation: mut = CLS_REL_NA
    relation_reason: mut = CLS_R_REL_NO_DEP
    mutual_candidate: mut = 0
    if feedback >= 2:
        relation = CLS_REL_UNKNOWN
        relation_reason = CLS_R_REL_STATE_FEEDBACK
        fb: mut = 0
        loop:
            if fb >= g_cls_stored_count:
                break
            v := decodeField(g_cls_stored, fb * 8, signedLittleEndianField(8))
            if cls_is_feedback_var(v) != 0:
                f2: mut = fb + 1
                loop:
                    if f2 >= g_cls_stored_count:
                        break
                    w := decodeField(g_cls_stored, f2 * 8, signedLittleEndianField(8))
                    if w != v && cls_is_feedback_var(w) != 0:
                        if cls_cross_couple(start, end, v, w) != 0:
                            mutual_candidate = 1
                            relation_reason = CLS_R_REL_MUTUAL_CANDIDATE
                    f2 = f2 + 1
            fb = fb + 1
    else if feedback == 1:
        relation = CLS_REL_UNKNOWN
        relation_reason = CLS_R_REL_STATE_FEEDBACK
    else if data_edges == 0:
        relation = CLS_REL_NA
        relation_reason = CLS_R_REL_NO_DEP
    else:
        relation = CLS_REL_NONMUTUAL
        relation_reason = CLS_R_REL_ONE_WAY

    // M4-PC: the only way to upgrade FIXPT/MUTUAL beyond the M1 graph facts is a
    // VerifiedProofReceipt whose graph/constraint/solution identities all match
    // this region's facts. No receipt, unproven/unsupported, candidate-only, or
    // identity mismatch leaves the UNKNOWN values untouched.
    cert := pc_certify_region(si, dep, loop_sem, relation, feedback)
    if cert.certified != 0:
        if cert.loop_semantics == CLS_LOOP_FIXPT:
            loop_sem = CLS_LOOP_FIXPT
            loop_reason = CLS_R_LOOP_FIXPT_PROOF
        if cert.relation_form == CLS_REL_MUTUAL:
            relation = CLS_REL_MUTUAL
            relation_reason = CLS_R_REL_MUTUAL_PROOF

    // Knowledge state = coverage of this region and its subregions for the M1
    // graph-fact subset. A definite dimension is one that is not UNKNOWN; N/A
    // counts as definite (the dimension does not apply), never as unanalyzed.
    know: mut = CLS_KNOW_FULL
    if dep == CLS_DEP_UNKNOWN || loop_sem == CLS_LOOP_UNKNOWN || relation == CLS_REL_UNKNOWN:
        know = CLS_KNOW_PARTIAL

    cls_prof_set(si, CLS_P_DEP, dep)
    cls_prof_set(si, CLS_P_LOOP, loop_sem)
    cls_prof_set(si, CLS_P_RELATION, relation)
    cls_prof_set(si, CLS_P_KNOWLEDGE, know)
    cls_prof_set(si, CLS_P_DEP_REASON, dep_reason)
    cls_prof_set(si, CLS_P_LOOP_REASON, loop_reason)
    cls_prof_set(si, CLS_P_RELATION_REASON, relation_reason)
    cls_prof_set(si, CLS_P_DATA_EDGES, data_edges)
    cls_prof_set(si, CLS_P_STATE_EDGES, state_edges)
    cls_prof_set(si, CLS_P_CONTROL_EDGES, control_edges)
    cls_prof_set(si, CLS_P_STORES, stores)
    cls_prof_set(si, CLS_P_FEEDBACK_VARS, feedback)
    cls_prof_set(si, CLS_P_MUTUAL_CANDIDATES, mutual_candidate)
    cls_prof_set(si, CLS_P_CONTROL_BACK, control_back)
    cls_prof_set(si, CLS_P_CYCLE_PROCESSED, g_cls_last_processed)
    cls_prof_set(si, CLS_P_CYCLE_NODES, g_cls_last_nodes)

// --- Analysis entry ---

// Builds one profile per SG region in region-index order. Parent and child
// profiles are computed independently; knowledge is the only field that also
// folds in descendants (a parent cannot claim complete coverage when a child is
// incomplete). No dimension is inherited from a child.
fn classification_analyze():
    g_cls_region_count = g_sg_count
    cls_grow_prof(g_sg_count)
    cls_build_node_func()
    cls_build_label_index()
    cls_grow_indeg(g_df_node_count + 1)
    cls_grow_queue(g_df_node_count + 1)
    // The read/store marker tables are stamp-based and the stamp restarts at 0
    // on every analysis. Invalidate old stamps, otherwise a second analysis in
    // the same process (proof-carrying self-test re-analysis) would keep stale
    // read/store bits and report a different feedback count.
    if g_cls_var_cap > 0:
        vi: mut = 0
        loop:
            if vi >= g_cls_var_cap:
                break
            encodeField(g_cls_read_stamp, vi * 8, -1, littleEndianField(8))
            encodeField(g_cls_store_stamp, vi * 8, -1, littleEndianField(8))
            vi = vi + 1
    g_cls_stamp = 0
    si: mut = 0
    loop:
        if si >= g_sg_count:
            break
        cls_classify_region(si)
        si = si + 1
    // Children always have a higher SG index than their parent (sg_push appends),
    // so one reverse sweep propagates child knowledge to every ancestor.
    si = g_sg_count - 1
    loop:
        if si < 0:
            break
        p := cls_prof_get(si, CLS_P_PARENT)
        if p >= 0 && p < g_sg_count:
            pk := cls_prof_get(p, CLS_P_KNOWLEDGE)
            ck := cls_prof_get(si, CLS_P_KNOWLEDGE)
            if ck > pk:
                cls_prof_set(p, CLS_P_KNOWLEDGE, ck)
        si = si - 1

// --- Hand-off to the V6 M4 non-causal objects ---
//
// Named relation for one region's M1 facts. It is assembled on demand from the
// flat profile table so M4 consumers do not depend on the CLS_P_* offsets or on
// the table layout; the M1 classifier stays the only writer of that table.

type GraphRegionFacts = <
    region: int
    owner_func: int
    kind: int
    node_start: int
    node_end: int
    parent: int
    dep: int
    loop_semantics: int
    relation: int
    knowledge: int
    data_edges: int
    state_edges: int
    control_edges: int
    stores: int
    feedback_vars: int
    mutual_candidates: int
    control_back_edges: int
>

fn classification_region_facts(si: int) -> GraphRegionFacts:
    if si < 0 || si >= g_cls_region_count:
        return <
            region: si
            owner_func: -1
            kind: -1
            node_start: -1
            node_end: -1
            parent: -1
            dep: CLS_DEP_UNKNOWN
            loop_semantics: CLS_LOOP_UNKNOWN
            relation: CLS_REL_UNKNOWN
            knowledge: CLS_KNOW_UNKNOWN
            data_edges: 0
            state_edges: 0
            control_edges: 0
            stores: 0
            feedback_vars: 0
            mutual_candidates: 0
            control_back_edges: 0
        >
    return <
        region: cls_prof_get(si, CLS_P_REGION)
        owner_func: cls_prof_get(si, CLS_P_OWNER_FUNC)
        kind: cls_prof_get(si, CLS_P_REGION_KIND)
        node_start: cls_prof_get(si, CLS_P_NODE_START)
        node_end: cls_prof_get(si, CLS_P_NODE_END)
        parent: cls_prof_get(si, CLS_P_PARENT)
        dep: cls_prof_get(si, CLS_P_DEP)
        loop_semantics: cls_prof_get(si, CLS_P_LOOP)
        relation: cls_prof_get(si, CLS_P_RELATION)
        knowledge: cls_prof_get(si, CLS_P_KNOWLEDGE)
        data_edges: cls_prof_get(si, CLS_P_DATA_EDGES)
        state_edges: cls_prof_get(si, CLS_P_STATE_EDGES)
        control_edges: cls_prof_get(si, CLS_P_CONTROL_EDGES)
        stores: cls_prof_get(si, CLS_P_STORES)
        feedback_vars: cls_prof_get(si, CLS_P_FEEDBACK_VARS)
        mutual_candidates: cls_prof_get(si, CLS_P_MUTUAL_CANDIDATES)
        control_back_edges: cls_prof_get(si, CLS_P_CONTROL_BACK)
    >

// --- Dump ---

fn cls_dep_name(v: int) -> string:
    if v == CLS_DEP_DAG:
        return "DAG"
    if v == CLS_DEP_CYCLIC:
        return "CYCLIC"
    return "UNKNOWN"

fn cls_loop_name(v: int) -> string:
    if v == CLS_LOOP_ITER:
        return "ITER"
    if v == CLS_LOOP_FIXPT:
        return "FIXPT"
    if v == CLS_LOOP_NA:
        return "N/A"
    return "UNKNOWN"

fn cls_relation_name(v: int) -> string:
    if v == CLS_REL_MUTUAL:
        return "MUTUAL"
    if v == CLS_REL_NONMUTUAL:
        return "NONMUTUAL"
    if v == CLS_REL_NA:
        return "N/A"
    return "UNKNOWN"

fn cls_knowledge_name(v: int) -> string:
    if v == CLS_KNOW_FULL:
        return "FULL"
    if v == CLS_KNOW_PARTIAL:
        return "PARTIAL"
    return "UNKNOWN"

fn cls_kind_name(k: int) -> string:
    if k == SG_FUNC:
        return "func"
    if k == SG_IF:
        return "if"
    if k == SG_LOOP:
        return "loop"
    if k == SG_FOR:
        return "for"
    if k == SG_FLOW:
        return "flow"
    if k == SG_UNSAFE:
        return "unsafe"
    return "unknown"

fn cls_dep_reason_name(v: int) -> string:
    if v == CLS_R_DEP_ACYCLIC:
        return "acyclic"
    if v == CLS_R_DEP_CYCLE:
        return "cycle"
    return "invalid-bounds"

fn cls_loop_reason_name(v: int) -> string:
    if v == CLS_R_LOOP_NO_CYCLE:
        return "no-cycle"
    if v == CLS_R_LOOP_PROGRESS:
        return "state-progression"
    if v == CLS_R_LOOP_NO_PROGRESS:
        return "cycle-without-state-progression"
    if v == CLS_R_LOOP_NOT_OWNED:
        return "cycle-not-owned-by-region"
    if v == CLS_R_LOOP_FIXPT_PROOF:
        return "verified-fixpoint-receipt"
    return "invalid-bounds"

fn cls_relation_reason_name(v: int) -> string:
    if v == CLS_R_REL_NO_DEP:
        return "no-dependence"
    if v == CLS_R_REL_ONE_WAY:
        return "one-way-def-use"
    if v == CLS_R_REL_STATE_FEEDBACK:
        return "state-feedback-no-joint-predicate"
    if v == CLS_R_REL_MUTUAL_CANDIDATE:
        return "cross-coupled-candidate-no-joint-predicate"
    if v == CLS_R_REL_MUTUAL_PROOF:
        return "verified-joint-receipt"
    return "invalid-bounds"

fn cls_owner_name(owner: int) -> string:
    if owner < 0 || owner >= g_ir_func_count:
        return "-"
    return istr_get(decodeField(g_ir_func_name_idx, owner * 8, signedLittleEndianField(8)))

// Stable text channel. One header line, one values line, then one line per
// region in ascending SG order. The channel is read-only and produces no
// artifact; it requires the frontend IR/DF tables (call from the `cir` path
// before lower_to_ccr rewrites label slots).
fn classification_dump() -> string:
    classification_analyze()
    dump_buf_reset()
    dump_buf_append("[classification] schema=1 regions=")
    dump_buf_append(intStr(g_sg_count))
    dump_buf_append(" funcs=")
    dump_buf_append(intStr(g_ir_func_count))
    dump_buf_append(" nodes=")
    dump_buf_append(intStr(g_df_node_count))
    dump_buf_append(" edges=")
    dump_buf_append(intStr(g_df_edge_count))
    dump_buf_append(" scope=m1-graph-facts\n")
    dump_buf_append("[classification] values dep=DAG|CYCLIC|UNKNOWN loop=ITER|FIXPT|UNKNOWN|N/A relation=MUTUAL|NONMUTUAL|UNKNOWN|N/A knowledge=FULL|PARTIAL|UNKNOWN\n")
    si: mut = 0
    loop:
        if si >= g_cls_region_count:
            break
        dump_buf_append("[classification] sg=")
        dump_buf_append(intStr(si))
        dump_buf_append(" fn=")
        dump_buf_append(cls_owner_name(cls_prof_get(si, CLS_P_OWNER_FUNC)))
        dump_buf_append(" kind=")
        dump_buf_append(cls_kind_name(cls_prof_get(si, CLS_P_REGION_KIND)))
        dump_buf_append(" nodes=")
        dump_buf_append(intStr(cls_prof_get(si, CLS_P_NODE_START)))
        dump_buf_append("..")
        dump_buf_append(intStr(cls_prof_get(si, CLS_P_NODE_END)))
        dump_buf_append(" parent=")
        dump_buf_append(intStr(cls_prof_get(si, CLS_P_PARENT)))
        dump_buf_append(" dep=")
        dump_buf_append(cls_dep_name(cls_prof_get(si, CLS_P_DEP)))
        dump_buf_append(" loop=")
        dump_buf_append(cls_loop_name(cls_prof_get(si, CLS_P_LOOP)))
        dump_buf_append(" relation=")
        dump_buf_append(cls_relation_name(cls_prof_get(si, CLS_P_RELATION)))
        dump_buf_append(" knowledge=")
        dump_buf_append(cls_knowledge_name(cls_prof_get(si, CLS_P_KNOWLEDGE)))
        dump_buf_append(" data_edges=")
        dump_buf_append(intStr(cls_prof_get(si, CLS_P_DATA_EDGES)))
        dump_buf_append(" state_edges=")
        dump_buf_append(intStr(cls_prof_get(si, CLS_P_STATE_EDGES)))
        dump_buf_append(" control_edges=")
        dump_buf_append(intStr(cls_prof_get(si, CLS_P_CONTROL_EDGES)))
        dump_buf_append(" stores=")
        dump_buf_append(intStr(cls_prof_get(si, CLS_P_STORES)))
        dump_buf_append(" feedback_vars=")
        dump_buf_append(intStr(cls_prof_get(si, CLS_P_FEEDBACK_VARS)))
        dump_buf_append(" mutual_candidates=")
        dump_buf_append(intStr(cls_prof_get(si, CLS_P_MUTUAL_CANDIDATES)))
        dump_buf_append(" control_back_edges=")
        dump_buf_append(intStr(cls_prof_get(si, CLS_P_CONTROL_BACK)))
        dump_buf_append(" cycle_processed=")
        dump_buf_append(intStr(cls_prof_get(si, CLS_P_CYCLE_PROCESSED)))
        dump_buf_append(" cycle_nodes=")
        dump_buf_append(intStr(cls_prof_get(si, CLS_P_CYCLE_NODES)))
        dump_buf_append(" reason=dep:")
        dump_buf_append(cls_dep_reason_name(cls_prof_get(si, CLS_P_DEP_REASON)))
        dump_buf_append(",loop:")
        dump_buf_append(cls_loop_reason_name(cls_prof_get(si, CLS_P_LOOP_REASON)))
        dump_buf_append(",relation:")
        dump_buf_append(cls_relation_reason_name(cls_prof_get(si, CLS_P_RELATION_REASON)))
        dump_buf_append("\n")
        si = si + 1
    // V6 M4 skeleton: solution space, mapping-plan tree, and the special
    // semantics registry. Distinct prefixes keep the M1 channel parseable.
    noncausal_append_dump()
    return dump_buf_finish()
