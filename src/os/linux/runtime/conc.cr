// conc — cross-paradigm concurrency substrate (CP-1).
//
// This module is deliberately independent of sched/chan/arena. It implements:
//   - owner-region bump allocation for runtime objects;
//   - typed MessageRef channels (payload bytes follow a 32-byte header);
//   - a target-neutral fixture plan (bodies, channels, edges);
//   - host and lane executors that consume the same plan.
//
// No source syntax is added here. The plan carries structure only; executors
// are mappings, not semantics.

// ── Constants ──────────────────────────────────────────────────────────────

import byteOps
CONC_BODY_TASK : int = 1
CONC_BODY_DATA_PARALLEL : int = 2
CONC_BODY_PIPELINE : int = 3

CONC_EDGE_SPAWN : int = 1
CONC_EDGE_SEND : int = 2
CONC_EDGE_JOIN : int = 3
CONC_EDGE_RECV : int = 4

// Channel ordering. The host runtime supports both; MPMC is validated in the
// plan and executed by the conc scheduler's multi-waiter queues.
CONC_PC_SPSC : int = 1
CONC_PC_MPMC : int = 2

CONC_SLOT_THREAD : int = 1
CONC_SLOT_FIBER : int = 2

CONC_TRANSFER_MOVE : int = 1
CONC_TRANSFER_LOAN : int = 2
CONC_TRANSFER_SPLIT : int = 3
CONC_TRANSFER_FILL : int = 4
CONC_TRANSFER_COPY : int = 5

CONC_STAGE_BLOCKING : int = 0
CONC_STAGE_BOUNDED : int = 1

CONC_BUDGET_PROGRESSIVE : int = 1
CONC_BUDGET_COUNT : int = 2
CONC_BUDGET_WAIT : int = 3

// Certificate kinds used by conc_plan_cert_prove. Unknown kinds are accepted
// as opaque certificates, but the known kinds are re-derived from the plan.
CONC_CERT_ACYCLIC : int = 1
CONC_CERT_DETERMINISTIC : int = 2
CONC_CERT_BUDGET : int = 3
CONC_CERT_TRANSFER : int = 4
CONC_CERT_SHARED_MAPPING : int = 5
CONC_CERT_EQUIVALENCE : int = 6

CONC_STATUS_PROVED : int = 1
CONC_STATUS_UNKNOWN : int = 2
CONC_STATUS_VIOLATED : int = 3
CONC_STATUS_MEASURED : int = 4

// Status codes for conc_send/conc_recv and conc_last_error.
CONC_OK : int = 0
CONC_ERR_INVALID : int = -1
CONC_ERR_FULL : int = 1
CONC_ERR_EMPTY : int = 2
CONC_ERR_NOMEM : int = 3

// The same 1 TiB ceiling the arena allocator uses; keeps size arithmetic well
// inside the raw 64-bit range.
CONC_MAX_ALLOC : int = 1099511627776
CONC_MAX_ENTRIES : int = 64
CONC_MAX_BODIES : int = 64
CONC_MAX_CHANNELS : int = 64
CONC_MAX_EDGES : int = 256
CONC_MAX_BINDS : int = 32
CONC_MAX_PARAMS : int = 1048576

CONC_MSG_MAGIC : int = 1129270851       // 0x434F4E43; LE bytes are "CNOC"
CONC_CHANNEL_MAGIC : int = 1129270856   // 0x434F4E48; LE bytes are "HNOC"
CONC_CHANNEL_REF_MAGIC : int = 1129270861 // descriptor-carrying channel
CONC_MSG_HEADER : int = 32
CONC_REF_MAGIC : int = 1129270860
CONC_REF_MOVED_MAGIC : int = 1129270862
CONC_REF_LOAN_MAGIC : int = 1129270863
CONC_REF_SHARED_MAGIC : int = 1129270864
CONC_REF_SPACE_OFF : int = 56
CONC_REF_SIZE : int = 64
CONC_REF_NONCE : int = 48
CONC_MAX_LAYOUTS : int = 64
CONC_MAX_LAYOUT_FIELDS : int = 16

CONC_SPACE_HOST : int = 0
CONC_SPACE_DEVICE : int = 1
CONC_SPACE_REMOTE : int = 2
CONC_MAX_SPACES : int = 16
CONC_MAX_LOANS : int = 64

// Region table. Each region owns a global-heap block and a bump cursor.
// One row per region. The row carries every fact about the region, so the four
// arrays that had to stay index-aligned are gone and the index multiplies nothing.
type ConcRegion = <
    block: string
    capacity: int
    cursor: int
    epoch: int
>
g_conc_regions : [ConcRegion], mut = []

// Plan table. A plan record points at three growable descriptor arrays.
g_conc_plans : string, mut
g_conc_plan_count : int, mut = 0
g_conc_plan_array_cap : int, mut = 0
// Plan -> TargetProfile binding (indexed by plan id, -1 = unbound).
g_conc_plan_profile : string, mut

// Versioned TargetProfile artifacts and MappingPlan bindings. These are
// deliberately separate from the 256B plan record: a plan is target-neutral,
// and the mapping is a side artifact.
g_conc_profiles : string, mut
g_conc_profile_count : int, mut = 0
g_conc_mappings : string, mut
g_conc_mapping_count : int, mut = 0

// A single 8-byte table used by sched_call_*. CP-1 executes one body at a
// time; concurrent mappings will eventually own their own call tables.
g_conc_call_table : string, mut

// 0 / CONC_ERR_* for the most recent send/recv. This lets recv distinguish an
// empty queue from an output-allocation failure without changing its string
// return type.
g_conc_last_error : int, mut = 0
g_conc_alloc_fail_after : int, mut = -1
g_conc_alloc_failures : int, mut = 0

// Layout identity table: layout id -> element size + user hash. Populated by
// conc_layout_declare; consumers can check that a descriptor's layout is known
// before crossing a region boundary.
g_conc_layout_size : string, mut
g_conc_layout_hash : string, mut
g_conc_layout_fields : string, mut
g_conc_layout_field_count : string, mut
g_conc_layout_count : int, mut = 0
g_conc_layout_version : int, mut = 1

// Host-simulated memory spaces. A space owns a region and an accounting
// cursor; DEVICE/REMOTE currently use the same local mapping, while the
// transfer executor records the physical byte movement and source/dest space.
g_conc_space_count : int, mut = 0
g_conc_space_kind : string, mut
g_conc_space_capacity : string, mut
g_conc_space_region : string, mut
g_conc_space_used : string, mut
g_conc_space_bytes : string, mut
g_conc_transfer_bytes : int, mut = 0
g_conc_transfer_count : int, mut = 0
g_conc_transfer_failures : int, mut = 0
g_conc_xfer_move_bytes : int, mut = 0
g_conc_xfer_copy_bytes : int, mut = 0
g_conc_xfer_loan_bytes : int, mut = 0
g_conc_xfer_split_bytes : int, mut = 0
g_conc_space_in : string, mut
g_conc_space_out : string, mut
g_conc_loans_src : string, mut
g_conc_loans_ref : string, mut
g_conc_loans_nonce : string, mut
g_conc_loan_count : int, mut = 0
g_conc_loan_seq : int, mut = 0
g_conc_shared_maps : int, mut = 0

// Cursor for the plan-text tokenizer. CP-2 loads one plan at a time.
g_conc_plan_parse_pos : int, mut = 0

// ── Raw pointer helpers ───────────────────────────────────────────────────

@[!pub]
fn _conc_addr(s: string) -> int:
    v: mut = 0
    unsafe:
        v = runtimeStringWord(s)
    return v

@[!pub]
fn _conc_ptr(v: int) -> string:
    p: mut = ""
    if v == 0:
        return p
    unsafe:
        p = runtimeWordString(v)
    return p

// In a static ELF, runtimeStringWord("") is not zero; the empty string is a real rodata
// object. Allocation failure therefore has to be detected by its zero length,
// not only by a null pointer.
@[!pub]
fn _conc_is_null(p: string) -> int:
    if _conc_addr(p) == 0:
        return 1
    if strlen(p) <= 0:
        return 1
    return 0

// Allocate outside the current compiler function arena. Runtime objects must
// live in owner regions, never in a function arena.
fn _conc_global_alloc(size: int) -> string:
    // Owner regions are process-wide and must be usable from any worker M. A
    // private anonymous mapping is independent of every arena partition and of
    // the (single-owner) bump heap. Regions live until process exit, matching
    // the previous "never reset" global-heap behavior.
    if size <= 0:
        return _conc_ptr(0)
    if g_conc_alloc_fail_after >= 0:
        if g_conc_alloc_fail_after == 0:
            g_conc_alloc_failures = g_conc_alloc_failures + 1
            return _conc_ptr(0)
        g_conc_alloc_fail_after = g_conc_alloc_fail_after - 1
    // Ask for size + 8 so the payload can carry the Core string length word
    // immediately before its data pointer, like the heap allocator does.
    raw := syscall6(9, 0, size + 8, 3, 34, -1, 0)
    if raw <= 0:
        return _conc_ptr(0)
    base := _conc_ptr(raw)
    encodeField(base, 0, size, littleEndianField(8))
    return _conc_ptr(raw + 8)

// Byte copy. The 8-byte path keeps layout copies cheap; the tail path keeps
// arbitrary element sizes correct instead of assuming every message is 8B.
fn _conc_copy(dst: string, src: string, n: int):
    i: mut = 0
    loop:
        if i + 8 > n:
            break
        encodeField(dst, i, decodeField(src, i, signedLittleEndianField(8)), littleEndianField(8))
        i = i + 8
    loop:
        if i >= n:
            break
        byteStore(dst, i, byteLoad(src, i))
        i = i + 1

// ── Owner regions ─────────────────────────────────────────────────────────

// The table grows with the sequence; the step is kept so the create path has one
// explicit "there must be room" point.
fn _conc_region_ensure(needed: int) -> int:
    return 0

fn _conc_region_valid(region: int) -> int:
    if region < 0:
        return 0
    if region >= sequenceCount(g_conc_regions):
        return 0
    base := g_conc_regions[region].block
    if _conc_addr(base) == 0:
        return 0
    return 1

// Create a process-lifetime owner region. The block is oversized by 16 bytes
// so the payload base can be rounded up to 16-byte alignment; the bump cursor
// starts at zero and the epoch at 1.
@[!pub]
fn conc_region_new(size: int) -> int:
    // A region smaller than one message header is not useful and makes
    // capacity tests confusing.
    if size < 64:
        return -1
    if size > CONC_MAX_ALLOC - 16:
        return -1
    if _conc_region_ensure(sequenceCount(g_conc_regions) + 1) != 0:
        return -1
    raw := _conc_global_alloc(size + 16)
    if _conc_is_null(raw) != 0:
        return -1
    // alloc() only guarantees 8-byte data alignment. Payloads are promised
    // 16-byte alignment, so align the region base once, here.
    a := _conc_addr(raw)
    aligned: mut = (a + 15) / 16 * 16
    block := _conc_ptr(aligned)
    id := sequenceCount(g_conc_regions)
    g_conc_regions = [...g_conc_regions, <block: block, capacity: size, cursor: 0, epoch: 1>]
    return id

// Allocate a typed message payload. Header layout (32 bytes):
//   0 magic, 8 region id, 16 epoch, 24 string length (payload size + 1).
// The length word is also the Core string header for the returned payload, so
// strlen(payload) == requested size and normal string ops stay valid.
// The bump cursor only moves forward until conc_region_reset; messages are not
// reclaimed individually. A full or invalid region returns a null payload
// instead of wrapping or overwriting earlier allocations.
@[!pub]
fn conc_alloc(region: int, size: int) -> string:
    if _conc_region_valid(region) == 0:
        return _conc_ptr(0)
    if size <= 0:
        return _conc_ptr(0)
    if size > CONC_MAX_ALLOC:
        return _conc_ptr(0)
    // Reserve one extra byte for the Core string NUL terminator.
    aligned: mut = (size + 1 + 15) / 16 * 16
    total := CONC_MSG_HEADER + aligned
    if total > CONC_MAX_ALLOC:
        return _conc_ptr(0)
    cap := g_conc_regions[region].capacity
    cursor := g_conc_regions[region].cursor
    if cursor < 0:
        return _conc_ptr(0)
    if total > cap:
        return _conc_ptr(0)
    if cursor > cap - total:
        return _conc_ptr(0)
    base := g_conc_regions[region].block
    if _conc_addr(base) == 0:
        return _conc_ptr(0)
    hdr := _conc_ptr(_conc_addr(base) + cursor)
    encodeField(hdr, 0, CONC_MSG_MAGIC, littleEndianField(8))
    encodeField(hdr, 8, region, littleEndianField(8))
    encodeField(hdr, 16, g_conc_regions[region].epoch, littleEndianField(8))
    encodeField(hdr, 24, size + 1, littleEndianField(8))
    byteStore(hdr, CONC_MSG_HEADER + size, 0)
    g_conc_regions = replaceItem(g_conc_regions, region, g_conc_regions[region]... {cursor: cursor + total})
    return _conc_ptr(_conc_addr(hdr) + CONC_MSG_HEADER)

// Reset the bump cursor and advance the region epoch. Every payload allocated
// before the reset fails the epoch check afterwards, so stale pointers are
// rejected rather than reading reused bytes.
@[!pub]
fn conc_region_reset(region: int) -> int:
    if _conc_region_valid(region) == 0:
        return -1
    g_conc_regions = replaceItem(g_conc_regions, region, g_conc_regions[region]... {cursor: 0})
    e := g_conc_regions[region].epoch
    g_conc_regions = replaceItem(g_conc_regions, region, g_conc_regions[region]... {epoch: e + 1})
    return 0

@[!pub]
fn conc_region_owner(region: int) -> int:
    if _conc_region_valid(region) == 0:
        return -1
    return 0

// Find the region containing address a, or -1. This is checked before reading
// a payload header, so conc_is_ok("ordinary string") does not read before the
// string's data.
fn _conc_region_of_addr(a: int) -> int:
    i: mut = 0
    loop:
        if i >= sequenceCount(g_conc_regions):
            break
        base := g_conc_regions[i].block
        lo := _conc_addr(base)
        if lo != 0:
            cap := g_conc_regions[i].capacity
            if a >= lo + CONC_MSG_HEADER:
                if a < lo + cap:
                    return i
        i = i + 1
    return -1

// Full MessageRef header check: containment, magic, region identity, epoch,
// size, and payload bounds. It deliberately does not recurse through the
// public API.
fn _conc_header_ok(p: string) -> int:
    a := _conc_addr(p)
    if a == 0:
        return 0
    rid := _conc_region_of_addr(a)
    if rid < 0:
        return 0
    if strlen(p) <= 0:
        return 0
    hdr := _conc_ptr(a - CONC_MSG_HEADER)
    if decodeField(hdr, 0, signedLittleEndianField(8)) != CONC_MSG_MAGIC:
        return 0
    if decodeField(hdr, 8, signedLittleEndianField(8)) != rid:
        return 0
    if decodeField(hdr, 16, signedLittleEndianField(8)) != g_conc_regions[rid].epoch:
        return 0
    sz := decodeField(hdr, 24, signedLittleEndianField(8)) - 1
    if sz <= 0:
        return 0
    cap := g_conc_regions[rid].capacity
    if sz > cap:
        return 0
    base := g_conc_regions[rid].block
    lo := _conc_addr(base)
    if a > lo + cap - sz:
        return 0
    return 1

@[!pub]
fn conc_is_ok(p: string) -> int:
    return _conc_header_ok(p)

@[!pub]
fn conc_is_aligned(p: string, align: int) -> int:
    if align <= 0:
        return 0
    if _conc_is_null(p) != 0:
        return 0
    if _conc_addr(p) % align == 0:
        return 1
    return 0

@[!pub]
fn conc_set_alloc_fail_after(n: int) -> int:
    if n < 0:
        n = -1
    g_conc_alloc_fail_after = n
    return 0

@[!pub]
fn conc_alloc_failures() -> int:
    return g_conc_alloc_failures

@[!pub]
fn conc_last_error() -> int:
    return g_conc_last_error

// ── Memory spaces, transfers, and loans ──────────────────────────────────

// Lazily allocate the seven parallel space table arrays. They are indexed by
// space id and must stay aligned. Allocation is keyed off g_conc_space_kind
// alone, so a failure after that table is installed leaves the remaining
// tables null.
fn _conc_space_ensure() -> int:
    if _conc_is_null(g_conc_space_kind) != 0:
        g_conc_space_kind = _conc_global_alloc(CONC_MAX_SPACES * 8)
        g_conc_space_capacity = _conc_global_alloc(CONC_MAX_SPACES * 8)
        g_conc_space_region = _conc_global_alloc(CONC_MAX_SPACES * 8)
        g_conc_space_used = _conc_global_alloc(CONC_MAX_SPACES * 8)
        g_conc_space_bytes = _conc_global_alloc(CONC_MAX_SPACES * 8)
        g_conc_space_in = _conc_global_alloc(CONC_MAX_SPACES * 8)
        g_conc_space_out = _conc_global_alloc(CONC_MAX_SPACES * 8)
        if _conc_is_null(g_conc_space_kind) != 0:
            return -1
        if _conc_is_null(g_conc_space_capacity) != 0:
            return -1
        if _conc_is_null(g_conc_space_region) != 0:
            return -1
        if _conc_is_null(g_conc_space_used) != 0:
            return -1
        if _conc_is_null(g_conc_space_bytes) != 0:
            return -1
        if _conc_is_null(g_conc_space_in) != 0:
            return -1
        if _conc_is_null(g_conc_space_out) != 0:
            return -1
    return 0

// A space owns exactly one region. Capacity is reserved up front; `used` is
// the cumulative bytes handed out by conc_ref_alloc_space, while `bytes` and
// `in`/`out` track physical transfer traffic.
@[!pub]
fn conc_space_create(kind: int, capacity: int) -> int:
    if kind != CONC_SPACE_HOST && kind != CONC_SPACE_DEVICE && kind != CONC_SPACE_REMOTE:
        return -1
    if capacity <= 0:
        return -1
    if _conc_space_ensure() != 0:
        return -1
    if g_conc_space_count >= CONC_MAX_SPACES:
        return -1
    region := conc_region_new(capacity)
    if region < 0:
        return -1
    id := g_conc_space_count
    encodeField(g_conc_space_kind, id * 8, kind, littleEndianField(8))
    encodeField(g_conc_space_capacity, id * 8, capacity, littleEndianField(8))
    encodeField(g_conc_space_region, id * 8, region, littleEndianField(8))
    encodeField(g_conc_space_used, id * 8, 0, littleEndianField(8))
    encodeField(g_conc_space_bytes, id * 8, 0, littleEndianField(8))
    encodeField(g_conc_space_in, id * 8, 0, littleEndianField(8))
    encodeField(g_conc_space_out, id * 8, 0, littleEndianField(8))
    g_conc_space_count = id + 1
    return id

@[!pub]
fn conc_space_ok(space: int) -> int:
    if space < 0 || space >= g_conc_space_count:
        return 0
    if _conc_is_null(g_conc_space_kind) != 0:
        return 0
    return 1

@[!pub]
fn conc_space_kind(space: int) -> int:
    if conc_space_ok(space) == 0:
        return -1
    return decodeField(g_conc_space_kind, space * 8, signedLittleEndianField(8))

@[!pub]
fn conc_space_capacity(space: int) -> int:
    if conc_space_ok(space) == 0:
        return -1
    return decodeField(g_conc_space_capacity, space * 8, signedLittleEndianField(8))

@[!pub]
fn conc_space_used(space: int) -> int:
    if conc_space_ok(space) == 0:
        return -1
    return decodeField(g_conc_space_used, space * 8, signedLittleEndianField(8))

@[!pub]
fn conc_space_bytes(space: int) -> int:
    if conc_space_ok(space) == 0:
        return -1
    return decodeField(g_conc_space_bytes, space * 8, signedLittleEndianField(8))

@[!pub]
fn conc_space_region(space: int) -> int:
    if conc_space_ok(space) == 0:
        return -1
    return decodeField(g_conc_space_region, space * 8, signedLittleEndianField(8))

@[!pub]
fn conc_space_of_region(region: int) -> int:
    if _conc_is_null(g_conc_space_region) != 0:
        return -1
    i: mut = 0
    loop:
        if i >= g_conc_space_count:
            break
        if decodeField(g_conc_space_region, i * 8, signedLittleEndianField(8)) == region:
            return i
        i = i + 1
    return -1

@[!pub]
fn conc_transfer_bytes() -> int:
    return g_conc_transfer_bytes

@[!pub]
fn conc_transfer_count() -> int:
    return g_conc_transfer_count

@[!pub]
fn conc_transfer_failures() -> int:
    return g_conc_transfer_failures

@[!pub]
fn conc_loan_count() -> int:
    return g_conc_loan_count

@[!pub]
fn conc_xfer_move_bytes() -> int:
    return g_conc_xfer_move_bytes

@[!pub]
fn conc_xfer_copy_bytes() -> int:
    return g_conc_xfer_copy_bytes

@[!pub]
fn conc_xfer_loan_bytes() -> int:
    return g_conc_xfer_loan_bytes

@[!pub]
fn conc_xfer_split_bytes() -> int:
    return g_conc_xfer_split_bytes

@[!pub]
fn conc_space_in(space: int) -> int:
    if conc_space_ok(space) == 0:
        return -1
    return decodeField(g_conc_space_in, space * 8, signedLittleEndianField(8))

@[!pub]
fn conc_space_out(space: int) -> int:
    if conc_space_ok(space) == 0:
        return -1
    return decodeField(g_conc_space_out, space * 8, signedLittleEndianField(8))

fn _conc_xfer_fail() -> string:
    g_conc_transfer_failures = g_conc_transfer_failures + 1
    return _conc_ptr(0)

fn _conc_xfer_fail_i() -> int:
    g_conc_transfer_failures = g_conc_transfer_failures + 1
    return -1

fn _conc_loans_ensure() -> int:
    if _conc_is_null(g_conc_loans_src) != 0:
        g_conc_loans_src = _conc_global_alloc(CONC_MAX_LOANS * 8)
        g_conc_loans_ref = _conc_global_alloc(CONC_MAX_LOANS * 8)
        g_conc_loans_nonce = _conc_global_alloc(CONC_MAX_LOANS * 8)
        if _conc_is_null(g_conc_loans_src) != 0:
            return -1
        if _conc_is_null(g_conc_loans_ref) != 0:
            return -1
        if _conc_is_null(g_conc_loans_nonce) != 0:
            return -1
    return 0

fn _conc_loan_can() -> int:
    if _conc_loans_ensure() != 0:
        return 0
    if g_conc_loan_count >= CONC_MAX_LOANS:
        return 0
    return 1

// Record the source/loan descriptor pair with a fresh nonce written into both
// headers. A return must present the same nonce, so a stale loan cannot be
// matched against a newer transfer of the same pair.
fn _conc_loan_add(src: string, loan: string) -> int:
    if _conc_loan_can() == 0:
        return 0
    g_conc_loan_seq = g_conc_loan_seq + 1
    nonce := g_conc_loan_seq
    encodeField(src, CONC_REF_NONCE, nonce, littleEndianField(8))
    encodeField(loan, CONC_REF_NONCE, nonce, littleEndianField(8))
    i := g_conc_loan_count
    encodeField(g_conc_loans_src, i * 8, _conc_addr(src), littleEndianField(8))
    encodeField(g_conc_loans_ref, i * 8, _conc_addr(loan), littleEndianField(8))
    encodeField(g_conc_loans_nonce, i * 8, nonce, littleEndianField(8))
    g_conc_loan_count = i + 1
    return nonce

// Drop the matching loan entry and clear both nonces. The swap-with-last keeps
// the table dense; a missing or nonce-mismatched pair is not removed.
fn _conc_loan_take(src: string, loan: string) -> int:
    if _conc_loans_ensure() != 0:
        return 0
    sa := _conc_addr(src)
    la := _conc_addr(loan)
    nonce := decodeField(src, CONC_REF_NONCE, signedLittleEndianField(8))
    if nonce <= 0:
        return 0
    if decodeField(loan, CONC_REF_NONCE, signedLittleEndianField(8)) != nonce:
        return 0
    i: mut = 0
    loop:
        if i >= g_conc_loan_count:
            return 0
        if decodeField(g_conc_loans_src, i * 8, signedLittleEndianField(8)) == sa:
            if decodeField(g_conc_loans_ref, i * 8, signedLittleEndianField(8)) == la:
                if decodeField(g_conc_loans_nonce, i * 8, signedLittleEndianField(8)) == nonce:
                    last := g_conc_loan_count - 1
                    if i != last:
                        encodeField(g_conc_loans_src, i * 8, decodeField(g_conc_loans_src, last * 8, signedLittleEndianField(8)), littleEndianField(8))
                        encodeField(g_conc_loans_ref, i * 8, decodeField(g_conc_loans_ref, last * 8, signedLittleEndianField(8)), littleEndianField(8))
                        encodeField(g_conc_loans_nonce, i * 8, decodeField(g_conc_loans_nonce, last * 8, signedLittleEndianField(8)), littleEndianField(8))
                    g_conc_loan_count = last
                    encodeField(src, CONC_REF_NONCE, 0, littleEndianField(8))
                    encodeField(loan, CONC_REF_NONCE, 0, littleEndianField(8))
                    return 1
        i = i + 1
    return 0

// Resolve a descriptor's space. A shared-map descriptor carries its target
// space in the descriptor; a normal ref derives it from the owning region.
@[!pub]
fn conc_ref_space(ref: string) -> int:
    if conc_ref_ok(ref) == 0:
        return -1
    if decodeField(ref, 0, signedLittleEndianField(8)) == CONC_REF_SHARED_MAGIC:
        return decodeField(ref, CONC_REF_SPACE_OFF, signedLittleEndianField(8))
    return conc_space_of_region(decodeField(ref, 8, signedLittleEndianField(8)))

// Allocate the payload and its descriptor in the space's region, then account
// the requested size as used. Accounting happens only on success.
@[!pub]
fn conc_ref_alloc_space(space: int, size: int, layout: int) -> string:
    if conc_space_ok(space) == 0:
        return _conc_ptr(0)
    region := decodeField(g_conc_space_region, space * 8, signedLittleEndianField(8))
    ref := conc_ref_alloc(region, size, layout)
    if _conc_is_null(ref) == 0:
        encodeField(g_conc_space_used, space * 8, decodeField(g_conc_space_used, space * 8, signedLittleEndianField(8)) + size, littleEndianField(8))
    return ref

@[!pub]
fn conc_shared_map(ref: string, dst_space: int) -> string:
    // Host shared-mapping model: a descriptor that aliases the source payload
    // in the destination space. No bytes are copied; writes through either
    // descriptor are visible through the other.
    if conc_ref_ok(ref) == 0:
        return _conc_ptr(0)
    if conc_space_ok(dst_space) == 0:
        return _conc_ptr(0)
    p := _conc_global_alloc(CONC_REF_SIZE)
    if _conc_is_null(p) != 0:
        return _conc_ptr(0)
    encodeField(p, 0, CONC_REF_SHARED_MAGIC, littleEndianField(8))
    encodeField(p, 8, -1, littleEndianField(8))
    encodeField(p, 16, _conc_addr(conc_ref_payload(ref)), littleEndianField(8))
    encodeField(p, 24, decodeField(ref, 24, signedLittleEndianField(8)), littleEndianField(8))
    encodeField(p, 32, decodeField(ref, 32, signedLittleEndianField(8)), littleEndianField(8))
    encodeField(p, 40, 0, littleEndianField(8))
    encodeField(p, CONC_REF_SPACE_OFF, dst_space, littleEndianField(8))
    g_conc_shared_maps = g_conc_shared_maps + 1
    return p

@[!pub]
fn conc_shared_map_count() -> int:
    return g_conc_shared_maps

// Account one physical transfer. Global totals and per-kind byte counters are
// cumulative, so copying the same payload N times counts N times. An invalid
// space id still counts globally but has no per-space row to update.
fn _conc_space_note_xfer(src_space: int, dst_space: int, size: int, kind: int):
    g_conc_transfer_bytes = g_conc_transfer_bytes + size
    g_conc_transfer_count = g_conc_transfer_count + 1
    if kind == CONC_TRANSFER_MOVE:
        g_conc_xfer_move_bytes = g_conc_xfer_move_bytes + size
    else:
        if kind == CONC_TRANSFER_COPY:
            g_conc_xfer_copy_bytes = g_conc_xfer_copy_bytes + size
        else:
            if kind == CONC_TRANSFER_LOAN:
                g_conc_xfer_loan_bytes = g_conc_xfer_loan_bytes + size
            else:
                if kind == CONC_TRANSFER_SPLIT:
                    g_conc_xfer_split_bytes = g_conc_xfer_split_bytes + size
    if conc_space_ok(dst_space) != 0:
        encodeField(g_conc_space_bytes, dst_space * 8, decodeField(g_conc_space_bytes, dst_space * 8, signedLittleEndianField(8)) + size, littleEndianField(8))
        encodeField(g_conc_space_in, dst_space * 8, decodeField(g_conc_space_in, dst_space * 8, signedLittleEndianField(8)) + size, littleEndianField(8))
    if conc_space_ok(src_space) != 0:
        encodeField(g_conc_space_bytes, src_space * 8, decodeField(g_conc_space_bytes, src_space * 8, signedLittleEndianField(8)) + size, littleEndianField(8))
        encodeField(g_conc_space_out, src_space * 8, decodeField(g_conc_space_out, src_space * 8, signedLittleEndianField(8)) + size, littleEndianField(8))

// Shared move/copy/loan path: allocate in the destination space and copy the
// full payload, then invalidate the source for MOVE/LOAN only after the copy
// succeeded. Failure leaves the source untouched and bumps the failure count.
fn _conc_ref_space_xfer(ref: string, dst_space: int, mode: int) -> string:
    if conc_ref_ok(ref) == 0:
        return _conc_xfer_fail()
    if conc_space_ok(dst_space) == 0:
        return _conc_xfer_fail()
    src_space := conc_ref_space(ref)
    if src_space < 0:
        return _conc_xfer_fail()
    size := decodeField(ref, 24, signedLittleEndianField(8))
    layout := decodeField(ref, 32, signedLittleEndianField(8))
    dst := conc_ref_alloc_space(dst_space, size, layout)
    if _conc_is_null(dst) != 0:
        return _conc_xfer_fail()
    _conc_copy(conc_ref_payload(dst), conc_ref_payload(ref), size)
    if mode == CONC_TRANSFER_MOVE || mode == CONC_TRANSFER_LOAN:
        magic: mut = CONC_REF_LOAN_MAGIC
        if mode == CONC_TRANSFER_MOVE:
            magic = CONC_REF_MOVED_MAGIC
        _conc_ref_invalidate(ref, magic)
    _conc_space_note_xfer(src_space, dst_space, size, mode)
    return dst

@[!pub]
fn conc_space_move(ref: string, dst_space: int) -> string:
    return _conc_ref_space_xfer(ref, dst_space, CONC_TRANSFER_MOVE)

@[!pub]
fn conc_space_copy(ref: string, dst_space: int) -> string:
    return _conc_ref_space_xfer(ref, dst_space, CONC_TRANSFER_COPY)

// A loan is a transfer that records a return obligation. The source is
// invalidated as LOAN; only a matching return restores it.
@[!pub]
fn conc_space_loan(ref: string, dst_space: int) -> string:
    if _conc_loan_can() == 0:
        return _conc_xfer_fail()
    out := _conc_ref_space_xfer(ref, dst_space, CONC_TRANSFER_LOAN)
    if _conc_is_null(out) != 0:
        return _conc_ptr(0)
    if _conc_loan_add(ref, out) == 0:
        // The transfer already invalidated the source. Keep the loan usable
        // rather than losing the payload, but report the bookkeeping failure.
        g_conc_transfer_failures = g_conc_transfer_failures + 1
    return out

@[!pub]
fn conc_space_return(src_ref: string, loan: string) -> int:
    // Return a loan from its device/remote space to the source space.
    if _conc_is_null(src_ref) != 0:
        return _conc_xfer_fail_i()
    if decodeField(src_ref, 0, signedLittleEndianField(8)) != CONC_REF_LOAN_MAGIC:
        return _conc_xfer_fail_i()
    if conc_ref_ok(loan) == 0:
        return _conc_xfer_fail_i()
    size := decodeField(src_ref, 24, signedLittleEndianField(8))
    if decodeField(loan, 24, signedLittleEndianField(8)) != size:
        return _conc_xfer_fail_i()
    rid := decodeField(src_ref, 8, signedLittleEndianField(8))
    if _conc_region_valid(rid) == 0:
        return _conc_xfer_fail_i()
    if decodeField(src_ref, 40, signedLittleEndianField(8)) != g_conc_regions[rid].epoch:
        return _conc_xfer_fail_i()
    if _conc_loan_take(src_ref, loan) == 0:
        return _conc_xfer_fail_i()
    base := g_conc_regions[rid].block
    dst := _conc_ptr(_conc_addr(base) + decodeField(src_ref, 16, signedLittleEndianField(8)))
    _conc_copy(dst, conc_ref_payload(loan), size)
    encodeField(src_ref, 0, CONC_REF_MAGIC, littleEndianField(8))
    src_space := conc_space_of_region(rid)
    loan_space := conc_space_of_region(decodeField(loan, 8, signedLittleEndianField(8)))
    _conc_space_note_xfer(loan_space, src_space, size, CONC_TRANSFER_LOAN)
    return 0

@[!pub]
fn conc_space_fill(space: int, size: int, layout: int) -> string:
    return conc_ref_alloc_space(space, size, layout)

@[!pub]
fn conc_space_copy_set(ref: string, dst_space: int) -> string:
    // Cross-space CopySet: allocate the destination in the target space, zero
    // fields outside the declared layout, then copy only declared fields.
    if conc_ref_ok(ref) == 0:
        return _conc_xfer_fail()
    if conc_space_ok(dst_space) == 0:
        return _conc_xfer_fail()
    size := decodeField(ref, 24, signedLittleEndianField(8))
    layout := decodeField(ref, 32, signedLittleEndianField(8))
    src_space := conc_space_of_region(decodeField(ref, 8, signedLittleEndianField(8)))
    dst := conc_ref_alloc_space(dst_space, size, layout)
    if _conc_is_null(dst) != 0:
        return _conc_xfer_fail()
    sp := conc_ref_payload(ref)
    dp := conc_ref_payload(dst)
    nf: mut = 0
    if conc_layout_ok(layout) != 0:
        nf = decodeField(g_conc_layout_field_count, layout * 8, signedLittleEndianField(8))
    if nf <= 0:
        _conc_copy(dp, sp, size)
        _conc_space_note_xfer(src_space, dst_space, size, CONC_TRANSFER_COPY)
        return dst
    zi: mut = 0
    loop:
        if zi >= size:
            break
        byteStore(dp, zi, 0)
        zi = zi + 1
    copied: mut = 0
    i: mut = 0
    loop:
        if i >= nf:
            break
        off := conc_layout_field_offset(layout, i)
        fsz := conc_layout_field_size(layout, i)
        if off >= 0 && fsz > 0:
            _conc_copy(_conc_ptr(_conc_addr(dp) + off), _conc_ptr(_conc_addr(sp) + off), fsz)
            copied = copied + fsz
        i = i + 1
    _conc_space_note_xfer(src_space, dst_space, copied, CONC_TRANSFER_COPY)
    return dst

// MoveSet copies declared fields into zeroed destination bytes, then
// invalidates the source. Accounting uses the number of fields actually
// copied, not the descriptor size.
@[!pub]
fn conc_space_move_set(ref: string, dst_space: int) -> string:
    if conc_ref_ok(ref) == 0:
        return _conc_xfer_fail()
    if conc_space_ok(dst_space) == 0:
        return _conc_xfer_fail()
    size := decodeField(ref, 24, signedLittleEndianField(8))
    layout := decodeField(ref, 32, signedLittleEndianField(8))
    src_space := conc_space_of_region(decodeField(ref, 8, signedLittleEndianField(8)))
    dst := conc_ref_alloc_space(dst_space, size, layout)
    if _conc_is_null(dst) != 0:
        return _conc_xfer_fail()
    sp := conc_ref_payload(ref)
    dp := conc_ref_payload(dst)
    nf: mut = 0
    if conc_layout_ok(layout) != 0:
        nf = decodeField(g_conc_layout_field_count, layout * 8, signedLittleEndianField(8))
    copied: mut = 0
    if nf <= 0:
        _conc_copy(dp, sp, size)
        copied = size
    else:
        zi: mut = 0
        loop:
            if zi >= size:
                break
            byteStore(dp, zi, 0)
            zi = zi + 1
        i: mut = 0
        loop:
            if i >= nf:
                break
            off := conc_layout_field_offset(layout, i)
            fsz := conc_layout_field_size(layout, i)
            if off >= 0 && fsz > 0:
                _conc_copy(_conc_ptr(_conc_addr(dp) + off), _conc_ptr(_conc_addr(sp) + off), fsz)
                copied = copied + fsz
            i = i + 1
    _conc_ref_invalidate(ref, CONC_REF_MOVED_MAGIC)
    _conc_space_note_xfer(src_space, dst_space, copied, CONC_TRANSFER_MOVE)
    return dst

// Split copies one contiguous slice into the destination space. Only the last
// slice invalidates the source, so requesting it first makes the remaining
// slices unavailable.
@[!pub]
fn conc_space_split_part(ref: string, dst_space: int, index: int, count: int) -> string:
    if conc_ref_ok(ref) == 0:
        return _conc_xfer_fail()
    if conc_space_ok(dst_space) == 0:
        return _conc_xfer_fail()
    if index < 0 || count <= 0 || index >= count:
        return _conc_xfer_fail()
    total := decodeField(ref, 24, signedLittleEndianField(8))
    part: mut = total / count
    if index == count - 1:
        part = total - part * (count - 1)
    layout := decodeField(ref, 32, signedLittleEndianField(8))
    src := conc_ref_payload(ref)
    dst := conc_ref_alloc_space(dst_space, part, layout)
    if _conc_is_null(dst) != 0:
        return _conc_xfer_fail()
    s := _conc_ptr(_conc_addr(src) + index * (total / count))
    _conc_copy(conc_ref_payload(dst), s, part)
    if index == count - 1:
        _conc_ref_invalidate(ref, CONC_REF_MOVED_MAGIC)
    src_space := conc_space_of_region(decodeField(ref, 8, signedLittleEndianField(8)))
    _conc_space_note_xfer(src_space, dst_space, part, CONC_TRANSFER_SPLIT)
    return dst

// Allocate a payload in `region` plus a fixed-size descriptor outside it. The
// descriptor stores the region id, payload offset, size, layout, and region
// epoch; the offset is relative to the region base, not the message header.
@[!pub]
fn conc_ref_alloc(region: int, size: int, layout: int) -> string:
    if _conc_region_valid(region) == 0:
        return _conc_ptr(0)
    p := conc_alloc(region, size)
    if _conc_is_null(p) != 0:
        return _conc_ptr(0)
    base := g_conc_regions[region].block
    off := _conc_addr(p) - _conc_addr(base)
    ref := _conc_global_alloc(CONC_REF_SIZE)
    if _conc_is_null(ref) != 0:
        return _conc_ptr(0)
    encodeField(ref, 0, CONC_REF_MAGIC, littleEndianField(8))
    encodeField(ref, 8, region, littleEndianField(8))
    encodeField(ref, 16, off, littleEndianField(8))
    encodeField(ref, 24, size, littleEndianField(8))
    encodeField(ref, 32, layout, littleEndianField(8))
    encodeField(ref, 40, g_conc_regions[region].epoch, littleEndianField(8))
    return ref

// A normal descriptor is valid only while its region is live and its captured
// epoch matches; a shared-map descriptor instead validates the aliased payload
// and reported size. Both paths must pass before any payload access.
@[!pub]
fn conc_ref_ok(ref: string) -> int:
    if _conc_is_null(ref) != 0:
        return 0
    magic := decodeField(ref, 0, signedLittleEndianField(8))
    if magic == CONC_REF_SHARED_MAGIC:
        sz := decodeField(ref, 24, signedLittleEndianField(8))
        if sz <= 0:
            return 0
        sp := _conc_ptr(decodeField(ref, 16, signedLittleEndianField(8)))
        if _conc_header_ok(sp) == 0:
            return 0
        if _conc_msg_size(sp) != sz:
            return 0
        return 1
    if magic != CONC_REF_MAGIC:
        return 0
    rid := decodeField(ref, 8, signedLittleEndianField(8))
    if _conc_region_valid(rid) == 0:
        return 0
    if decodeField(ref, 40, signedLittleEndianField(8)) != g_conc_regions[rid].epoch:
        return 0
    off := decodeField(ref, 16, signedLittleEndianField(8))
    sz := decodeField(ref, 24, signedLittleEndianField(8))
    if off < CONC_MSG_HEADER:
        return 0
    if sz <= 0:
        return 0
    cap := g_conc_regions[rid].capacity
    if sz > cap:
        return 0
    if off > cap - sz:
        return 0
    base := g_conc_regions[rid].block
    p := _conc_ptr(_conc_addr(base) + off)
    if _conc_header_ok(p) == 0:
        return 0
    if _conc_msg_size(p) != sz:
        return 0
    return 1

// Resolve a validated descriptor to its payload without allocating. The result
// points into the owning region; for a shared map, that is the source payload.
@[!pub]
fn conc_ref_payload(ref: string) -> string:
    if conc_ref_ok(ref) == 0:
        return _conc_ptr(0)
    if decodeField(ref, 0, signedLittleEndianField(8)) == CONC_REF_SHARED_MAGIC:
        return _conc_ptr(decodeField(ref, 16, signedLittleEndianField(8)))
    rid := decodeField(ref, 8, signedLittleEndianField(8))
    off := decodeField(ref, 16, signedLittleEndianField(8))
    base := g_conc_regions[rid].block
    return _conc_ptr(_conc_addr(base) + off)

@[!pub]
fn conc_ref_region(ref: string) -> int:
    if _conc_is_null(ref) != 0:
        return -1
    if decodeField(ref, 0, signedLittleEndianField(8)) == CONC_REF_SHARED_MAGIC:
        return -1
    return decodeField(ref, 8, signedLittleEndianField(8))

@[!pub]
fn conc_ref_offset(ref: string) -> int:
    if _conc_is_null(ref) != 0:
        return -1
    if decodeField(ref, 0, signedLittleEndianField(8)) == CONC_REF_SHARED_MAGIC:
        return -1
    return decodeField(ref, 16, signedLittleEndianField(8))

@[!pub]
fn conc_ref_size(ref: string) -> int:
    if _conc_is_null(ref) != 0:
        return -1
    return decodeField(ref, 24, signedLittleEndianField(8))

@[!pub]
fn conc_ref_layout(ref: string) -> int:
    if _conc_is_null(ref) != 0:
        return -1
    return decodeField(ref, 32, signedLittleEndianField(8))

// ── Layout identity table ────────────────────────────────────────────────

// Declare or overwrite one layout id. The table is fixed at CONC_MAX_LAYOUTS
// entries; fields are appended separately by conc_layout_add_field.
@[!pub]
fn conc_layout_declare(layout: int, size: int, hash: int) -> int:
    if layout < 0 || layout >= CONC_MAX_LAYOUTS:
        return -1
    if size <= 0:
        return -1
    if _conc_is_null(g_conc_layout_size) != 0:
        g_conc_layout_size = _conc_global_alloc(CONC_MAX_LAYOUTS * 8)
        g_conc_layout_hash = _conc_global_alloc(CONC_MAX_LAYOUTS * 8)
        g_conc_layout_fields = _conc_global_alloc(CONC_MAX_LAYOUTS * CONC_MAX_LAYOUT_FIELDS * 16)
        g_conc_layout_field_count = _conc_global_alloc(CONC_MAX_LAYOUTS * 8)
        if _conc_is_null(g_conc_layout_size) != 0:
            return -1
        if _conc_is_null(g_conc_layout_hash) != 0:
            return -1
        if _conc_is_null(g_conc_layout_fields) != 0:
            return -1
        if _conc_is_null(g_conc_layout_field_count) != 0:
            return -1
    encodeField(g_conc_layout_size, layout * 8, size, littleEndianField(8))
    encodeField(g_conc_layout_hash, layout * 8, hash, littleEndianField(8))
    if layout >= g_conc_layout_count:
        g_conc_layout_count = layout + 1
    return layout

@[!pub]
fn conc_layout_ok(layout: int) -> int:
    if layout < 0 || layout >= CONC_MAX_LAYOUTS:
        return 0
    if _conc_is_null(g_conc_layout_size) != 0:
        return 0
    if decodeField(g_conc_layout_size, layout * 8, signedLittleEndianField(8)) <= 0:
        return 0
    return 1

@[!pub]
fn conc_layout_size(layout: int) -> int:
    if conc_layout_ok(layout) == 0:
        return -1
    return decodeField(g_conc_layout_size, layout * 8, signedLittleEndianField(8))

@[!pub]
fn conc_layout_hash(layout: int) -> int:
    if conc_layout_ok(layout) == 0:
        return -1
    return decodeField(g_conc_layout_hash, layout * 8, signedLittleEndianField(8))

@[!pub]
fn conc_layout_count() -> int:
    return g_conc_layout_count

@[!pub]
fn conc_layout_table_version() -> int:
    return g_conc_layout_version

@[!pub]
fn conc_layout_set_version(v: int) -> int:
    if v < g_conc_layout_version:
        return -1
    g_conc_layout_version = v
    return v

// Append a field to the layout's fixed-size field array. Offsets and sizes are
// user supplied; the only structural check is that the field fits inside the
// declared layout size.
@[!pub]
fn conc_layout_add_field(layout: int, offset: int, size: int) -> int:
    if conc_layout_ok(layout) == 0:
        return -1
    if offset < 0 || size <= 0:
        return -1
    if offset + size > conc_layout_size(layout):
        return -1
    n := decodeField(g_conc_layout_field_count, layout * 8, signedLittleEndianField(8))
    if n >= CONC_MAX_LAYOUT_FIELDS:
        return -1
    base := (layout * CONC_MAX_LAYOUT_FIELDS + n) * 16
    encodeField(g_conc_layout_fields, base, offset, littleEndianField(8))
    encodeField(g_conc_layout_fields, base + 8, size, littleEndianField(8))
    encodeField(g_conc_layout_field_count, layout * 8, n + 1, littleEndianField(8))
    return n

@[!pub]
fn conc_layout_field_count(layout: int) -> int:
    if conc_layout_ok(layout) == 0:
        return -1
    return decodeField(g_conc_layout_field_count, layout * 8, signedLittleEndianField(8))

@[!pub]
fn conc_layout_field_offset(layout: int, i: int) -> int:
    if conc_layout_ok(layout) == 0:
        return -1
    n := decodeField(g_conc_layout_field_count, layout * 8, signedLittleEndianField(8))
    if i < 0 || i >= n:
        return -1
    return decodeField(g_conc_layout_fields, (layout * CONC_MAX_LAYOUT_FIELDS + i) * 16, signedLittleEndianField(8))

@[!pub]
fn conc_layout_field_size(layout: int, i: int) -> int:
    if conc_layout_ok(layout) == 0:
        return -1
    n := decodeField(g_conc_layout_field_count, layout * 8, signedLittleEndianField(8))
    if i < 0 || i >= n:
        return -1
    return decodeField(g_conc_layout_fields, (layout * CONC_MAX_LAYOUT_FIELDS + i) * 16 + 8, signedLittleEndianField(8))

@[!pub]
fn conc_ref_copy_set(ref: string, dst_region: int) -> string:
    // Copy only the declared CopySet fields. A layout with no fields falls back
    // to a full payload copy (the conservative behavior).
    if conc_ref_ok(ref) == 0:
        return _conc_ptr(0)
    if _conc_region_valid(dst_region) == 0:
        return _conc_ptr(0)
    size := decodeField(ref, 24, signedLittleEndianField(8))
    layout := decodeField(ref, 32, signedLittleEndianField(8))
    src := conc_ref_payload(ref)
    dst := conc_ref_alloc(dst_region, size, layout)
    if _conc_is_null(dst) != 0:
        return _conc_ptr(0)
    dp := conc_ref_payload(dst)
    nf: mut = 0
    if conc_layout_ok(layout) != 0:
        nf = decodeField(g_conc_layout_field_count, layout * 8, signedLittleEndianField(8))
    if nf <= 0:
        _conc_copy(dp, src, size)
        return dst
    // CopySet semantics leave non-copied fields undefined; this host mapping
    // zeroes them so the result is deterministic.
    zi: mut = 0
    loop:
        if zi >= size:
            break
        byteStore(dp, zi, 0)
        zi = zi + 1
    i: mut = 0
    loop:
        if i >= nf:
            break
        off := conc_layout_field_offset(layout, i)
        fsz := conc_layout_field_size(layout, i)
        if off >= 0 && fsz > 0:
            _conc_copy(_conc_ptr(_conc_addr(dp) + off), _conc_ptr(_conc_addr(src) + off), fsz)
        i = i + 1
    return dst

// Move = CopySet followed by source invalidation. If the copy fails, the
// source stays valid and the null destination is returned.
@[!pub]
fn conc_ref_move_set(ref: string, dst_region: int) -> string:
    dst := conc_ref_copy_set(ref, dst_region)
    if _conc_is_null(dst) != 0:
        return _conc_ptr(0)
    _conc_ref_invalidate(ref, CONC_REF_MOVED_MAGIC)
    return dst

@[!pub]
fn conc_ref_layout_check(ref: string) -> int:
    if conc_ref_ok(ref) == 0:
        return 0
    layout := decodeField(ref, 32, signedLittleEndianField(8))
    if conc_layout_ok(layout) == 0:
        return 0
    if conc_layout_size(layout) != decodeField(ref, 24, signedLittleEndianField(8)):
        return 0
    return 1

// Invalidate by changing the magic word only. Payload bytes stay in the region
// until a reset, so old pointers must be rejected by magic and epoch checks,
// not by unmapping.
fn _conc_ref_invalidate(ref: string, magic: int):
    encodeField(ref, 0, magic, littleEndianField(8))

// Full-payload move: copy first, invalidate second. A failed destination
// allocation leaves the source valid.
@[!pub]
fn conc_ref_move(ref: string, dst_region: int) -> string:
    if conc_ref_ok(ref) == 0:
        return _conc_ptr(0)
    if _conc_region_valid(dst_region) == 0:
        return _conc_ptr(0)
    size := decodeField(ref, 24, signedLittleEndianField(8))
    layout := decodeField(ref, 32, signedLittleEndianField(8))
    src := conc_ref_payload(ref)
    dst := conc_ref_alloc(dst_region, size, layout)
    if _conc_is_null(dst) != 0:
        return _conc_ptr(0)
    _conc_copy(conc_ref_payload(dst), src, size)
    _conc_ref_invalidate(ref, CONC_REF_MOVED_MAGIC)
    return dst

// Full-payload copy into another region. The destination gets its own
// descriptor and captures the destination region's epoch.
@[!pub]
fn conc_ref_copy(ref: string, dst_region: int) -> string:
    if conc_ref_ok(ref) == 0:
        return _conc_ptr(0)
    if _conc_region_valid(dst_region) == 0:
        return _conc_ptr(0)
    size := decodeField(ref, 24, signedLittleEndianField(8))
    layout := decodeField(ref, 32, signedLittleEndianField(8))
    src := conc_ref_payload(ref)
    dst := conc_ref_alloc(dst_region, size, layout)
    if _conc_is_null(dst) != 0:
        return _conc_ptr(0)
    _conc_copy(conc_ref_payload(dst), src, size)
    return dst

// Loan a full payload into another region: copy, invalidate the source as
// LOAN, and register the return pair. A failed bookkeeping add is counted but
// the copied destination is still returned.
@[!pub]
fn conc_ref_loan(ref: string, dst_region: int) -> string:
    if conc_ref_ok(ref) == 0:
        return _conc_xfer_fail()
    if _conc_region_valid(dst_region) == 0:
        return _conc_xfer_fail()
    if _conc_loan_can() == 0:
        return _conc_xfer_fail()
    size := decodeField(ref, 24, signedLittleEndianField(8))
    layout := decodeField(ref, 32, signedLittleEndianField(8))
    src := conc_ref_payload(ref)
    dst := conc_ref_alloc(dst_region, size, layout)
    if _conc_is_null(dst) != 0:
        return _conc_ptr(0)
    _conc_copy(conc_ref_payload(dst), src, size)
    _conc_ref_invalidate(ref, CONC_REF_LOAN_MAGIC)
    if _conc_loan_add(ref, dst) == 0:
        g_conc_transfer_failures = g_conc_transfer_failures + 1
    return dst

// Return a loan by copying the payload back into the source region and
// restoring the source magic. Both descriptors must carry the same nonce and
// the source epoch must still match; otherwise the return fails.
@[!pub]
fn conc_ref_return(src_ref: string, loan: string) -> int:
    if _conc_is_null(src_ref) != 0:
        return _conc_xfer_fail_i()
    if decodeField(src_ref, 0, signedLittleEndianField(8)) != CONC_REF_LOAN_MAGIC:
        return _conc_xfer_fail_i()
    if conc_ref_ok(loan) == 0:
        return _conc_xfer_fail_i()
    size := decodeField(src_ref, 24, signedLittleEndianField(8))
    if decodeField(loan, 24, signedLittleEndianField(8)) != size:
        return _conc_xfer_fail_i()
    rid := decodeField(src_ref, 8, signedLittleEndianField(8))
    if _conc_region_valid(rid) == 0:
        return _conc_xfer_fail_i()
    if decodeField(src_ref, 40, signedLittleEndianField(8)) != g_conc_regions[rid].epoch:
        return _conc_xfer_fail_i()
    if _conc_loan_take(src_ref, loan) == 0:
        return _conc_xfer_fail_i()
    base := g_conc_regions[rid].block
    dst := _conc_ptr(_conc_addr(base) + decodeField(src_ref, 16, signedLittleEndianField(8)))
    _conc_copy(dst, conc_ref_payload(loan), size)
    encodeField(src_ref, 0, CONC_REF_MAGIC, littleEndianField(8))
    return 0

// Split one payload slice into another region. The last slice invalidates the
// source; earlier slices leave it valid.
@[!pub]
fn conc_ref_split_part(ref: string, dst_region: int, index: int, count: int) -> string:
    if conc_ref_ok(ref) == 0:
        return _conc_ptr(0)
    if index < 0 || count <= 0 || index >= count:
        return _conc_ptr(0)
    if _conc_region_valid(dst_region) == 0:
        return _conc_ptr(0)
    total := decodeField(ref, 24, signedLittleEndianField(8))
    part: mut = total / count
    if index == count - 1:
        part = total - part * (count - 1)
    layout := decodeField(ref, 32, signedLittleEndianField(8))
    src := conc_ref_payload(ref)
    dst := conc_ref_alloc(dst_region, part, layout)
    if _conc_is_null(dst) != 0:
        return _conc_ptr(0)
    s := _conc_ptr(_conc_addr(src) + index * (total / count))
    _conc_copy(conc_ref_payload(dst), s, part)
    if index == count - 1:
        _conc_ref_invalidate(ref, CONC_REF_MOVED_MAGIC)
    return dst

@[!pub]
fn conc_ref_fill(dst_region: int, size: int, layout: int) -> string:
    // Reserve the target; the producer constructs the payload through
    // conc_ref_payload(ref).
    return conc_ref_alloc(dst_region, size, layout)

// Compare raw payload addresses only. Equal addresses mean the same object;
// region and epoch are not consulted.
@[!pub]
fn conc_same(a: string, b: string) -> int:
    if _conc_addr(a) == _conc_addr(b):
        return 1
    return 0

fn _conc_msg_size(p: string) -> int:
    // Only called after _conc_header_ok/_conc_msg_valid has accepted p.
    a := _conc_addr(p)
    if a < CONC_MSG_HEADER:
        return -1
    hdr := _conc_ptr(a - CONC_MSG_HEADER)
    return decodeField(hdr, 24, signedLittleEndianField(8)) - 1

// A message is valid only while its owner region is live, its epoch matches,
// and its stated size fits inside that region. region_reset advances the
// epoch, so stale payload pointers stop being accepted by send/recv.
fn _conc_msg_valid(p: string) -> int:
    return _conc_header_ok(p)

// ── Typed channel ─────────────────────────────────────────────────────────
//
// Channel header (64 bytes):
//   0 magic, 8 buf, 16 cap, 24 len, 32 head, 40 esize,
//   48 owner_region, 56 owner_epoch.
// The buffer is the payload tail after the 64-byte header.

// Validate a channel against its expected magic. Besides the normal message
// header, this checks the owning region's epoch, the ring bounds
// (len <= cap, head < cap), and that the buffer is exactly the 64-byte tail of
// the channel allocation.
fn _conc_channel_valid_magic(ch: string, magic: int) -> int:
    if _conc_msg_valid(ch) == 0:
        return 0
    if decodeField(ch, 0, signedLittleEndianField(8)) != magic:
        return 0
    rid := decodeField(ch, 48, signedLittleEndianField(8))
    if _conc_region_valid(rid) == 0:
        return 0
    if decodeField(ch, 56, signedLittleEndianField(8)) != g_conc_regions[rid].epoch:
        return 0
    esize := decodeField(ch, 40, signedLittleEndianField(8))
    if esize <= 0:
        return 0
    cap := decodeField(ch, 16, signedLittleEndianField(8))
    if cap < 0:
        return 0
    n := decodeField(ch, 24, signedLittleEndianField(8))
    if n < 0:
        return 0
    if n > cap:
        return 0
    head := decodeField(ch, 32, signedLittleEndianField(8))
    if head < 0:
        return 0
    if cap > 0:
        if head >= cap:
            return 0
    else:
        if head != 0:
            return 0
    buf := _conc_handle_from_word(decodeField(ch, 8, signedLittleEndianField(8)))
    b := _conc_addr(buf)
    if b == 0:
        return 0
    if b != _conc_addr(ch) + 64:
        return 0
    total := _conc_msg_size(ch)
    if total < 64:
        return 0
    if cap > (total - 64) / esize:
        return 0
    return 1

fn _conc_channel_valid(ch: string) -> int:
    return _conc_channel_valid_magic(ch, CONC_CHANNEL_MAGIC)

fn _conc_ref_channel_valid(ch: string) -> int:
    return _conc_channel_valid_magic(ch, CONC_CHANNEL_REF_MAGIC)

// Allocate the header and ring buffer as one region payload. The buffer is the
// payload tail at +64 and never moves; capacity is fixed at creation, so a
// later send can fail with FULL but never reallocates.
@[!pub]
fn conc_channel_new(region: int, elem_size: int, cap: int) -> string:
    if _conc_region_valid(region) == 0:
        return _conc_ptr(0)
    if elem_size <= 0:
        return _conc_ptr(0)
    if cap < 0:
        return _conc_ptr(0)
    if cap > CONC_MAX_ALLOC:
        return _conc_ptr(0)
    total: mut = 64
    if cap > 0:
        if elem_size > CONC_MAX_ALLOC / cap:
            return _conc_ptr(0)
        total = 64 + cap * elem_size
    if total > CONC_MAX_ALLOC:
        return _conc_ptr(0)
    ch := conc_alloc(region, total)
    if _conc_is_null(ch) != 0:
        return _conc_ptr(0)
    buf := _conc_ptr(_conc_addr(ch) + 64)
    encodeField(ch, 0, CONC_CHANNEL_MAGIC, littleEndianField(8))
    encodeField(ch, 8, _conc_handle_word(buf), littleEndianField(8))
    encodeField(ch, 16, cap, littleEndianField(8))
    encodeField(ch, 24, 0, littleEndianField(8))
    encodeField(ch, 32, 0, littleEndianField(8))
    encodeField(ch, 40, elem_size, littleEndianField(8))
    encodeField(ch, 48, region, littleEndianField(8))
    encodeField(ch, 56, g_conc_regions[region].epoch, littleEndianField(8))
    return ch

@[!pub]
fn conc_channel_len(ch: string) -> int:
    if _conc_channel_valid(ch) == 0:
        return -1
    return decodeField(ch, 24, signedLittleEndianField(8))

@[!pub]
fn conc_channel_elemsize(ch: string) -> int:
    if _conc_channel_valid(ch) == 0:
        return -1
    return decodeField(ch, 40, signedLittleEndianField(8))

// A ref channel stores fixed-size 64-byte descriptors instead of arbitrary
// elements; only the magic differs from a normal channel.
@[!pub]
fn conc_channel_new_ref(region: int, cap: int) -> string:
    ch := conc_channel_new(region, CONC_REF_SIZE, cap)
    if _conc_is_null(ch) != 0:
        return _conc_ptr(0)
    encodeField(ch, 0, CONC_CHANNEL_REF_MAGIC, littleEndianField(8))
    return ch

@[!pub]
fn conc_channel_is_ref(ch: string) -> int:
    if _conc_ref_channel_valid(ch) != 0:
        return 1
    return 0

// Enqueue a descriptor by value. The slot is (head + len) % cap, so len is the
// occupancy counter and head is the oldest element.
@[!pub]
fn conc_send_ref(ch: string, ref: string) -> int:
    g_conc_last_error = CONC_ERR_INVALID
    if _conc_ref_channel_valid(ch) == 0:
        return CONC_ERR_INVALID
    if conc_ref_ok(ref) == 0:
        return CONC_ERR_INVALID
    cap := decodeField(ch, 16, signedLittleEndianField(8))
    n := decodeField(ch, 24, signedLittleEndianField(8))
    if n >= cap:
        g_conc_last_error = CONC_ERR_FULL
        return CONC_ERR_FULL
    head := decodeField(ch, 32, signedLittleEndianField(8))
    buf := _conc_handle_from_word(decodeField(ch, 8, signedLittleEndianField(8)))
    slot: mut = head + n
    if slot >= cap:
        slot = slot - cap
    dst := _conc_ptr(_conc_addr(buf) + slot * CONC_REF_SIZE)
    _conc_copy(dst, ref, CONC_REF_SIZE)
    encodeField(ch, 24, n + 1, littleEndianField(8))
    g_conc_last_error = CONC_OK
    return CONC_OK

// Dequeue into a fresh descriptor allocated outside the channel region. The
// copied descriptor is revalidated before it is returned, so a ref that went
// stale while queued is reported as invalid instead of being handed out.
@[!pub]
fn conc_recv_ref(ch: string) -> string:
    g_conc_last_error = CONC_ERR_INVALID
    if _conc_ref_channel_valid(ch) == 0:
        return _conc_ptr(0)
    n := decodeField(ch, 24, signedLittleEndianField(8))
    if n <= 0:
        g_conc_last_error = CONC_ERR_EMPTY
        return _conc_ptr(0)
    out := _conc_global_alloc(CONC_REF_SIZE)
    if _conc_is_null(out) != 0:
        g_conc_last_error = CONC_ERR_NOMEM
        return _conc_ptr(0)
    head: mut = decodeField(ch, 32, signedLittleEndianField(8))
    buf := _conc_handle_from_word(decodeField(ch, 8, signedLittleEndianField(8)))
    src := _conc_ptr(_conc_addr(buf) + head * CONC_REF_SIZE)
    _conc_copy(out, src, CONC_REF_SIZE)
    head = head + 1
    if head >= decodeField(ch, 16, signedLittleEndianField(8)):
        head = 0
    encodeField(ch, 32, head, littleEndianField(8))
    encodeField(ch, 24, n - 1, littleEndianField(8))
    if conc_ref_ok(out) == 0:
        g_conc_last_error = CONC_ERR_INVALID
        return _conc_ptr(0)
    g_conc_last_error = CONC_OK
    return out

// Enqueue one fixed-size element. Channel, message, and element size are all
// validated before the ring is touched; on FULL the queue is unchanged.
@[!pub]
fn conc_send(ch: string, msg: string) -> int:
    g_conc_last_error = CONC_ERR_INVALID
    if _conc_channel_valid(ch) == 0:
        return CONC_ERR_INVALID
    if _conc_msg_valid(msg) == 0:
        return CONC_ERR_INVALID
    esize := decodeField(ch, 40, signedLittleEndianField(8))
    if _conc_msg_size(msg) != esize:
        return CONC_ERR_INVALID
    cap := decodeField(ch, 16, signedLittleEndianField(8))
    n := decodeField(ch, 24, signedLittleEndianField(8))
    if n >= cap:
        g_conc_last_error = CONC_ERR_FULL
        return CONC_ERR_FULL
    head := decodeField(ch, 32, signedLittleEndianField(8))
    buf := _conc_handle_from_word(decodeField(ch, 8, signedLittleEndianField(8)))
    slot: mut = head + n
    if slot >= cap:
        slot = slot - cap
    dst := _conc_ptr(_conc_addr(buf) + slot * esize)
    _conc_copy(dst, msg, esize)
    encodeField(ch, 24, n + 1, littleEndianField(8))
    g_conc_last_error = CONC_OK
    return CONC_OK

// Dequeue one element by allocating a new message in the channel's owning
// region, then advancing head/len. Allocation failure reports NOMEM and leaves
// the queue unchanged.
@[!pub]
fn conc_recv(ch: string) -> string:
    g_conc_last_error = CONC_ERR_INVALID
    if _conc_channel_valid(ch) == 0:
        return _conc_ptr(0)
    n := decodeField(ch, 24, signedLittleEndianField(8))
    if n <= 0:
        g_conc_last_error = CONC_ERR_EMPTY
        return _conc_ptr(0)
    esize := decodeField(ch, 40, signedLittleEndianField(8))
    rid := decodeField(ch, 48, signedLittleEndianField(8))
    out := conc_alloc(rid, esize)
    if _conc_is_null(out) != 0:
        g_conc_last_error = CONC_ERR_NOMEM
        return _conc_ptr(0)
    head: mut = decodeField(ch, 32, signedLittleEndianField(8))
    buf := _conc_handle_from_word(decodeField(ch, 8, signedLittleEndianField(8)))
    src := _conc_ptr(_conc_addr(buf) + head * esize)
    _conc_copy(out, src, esize)
    head = head + 1
    if head >= decodeField(ch, 16, signedLittleEndianField(8)):
        head = 0
    encodeField(ch, 32, head, littleEndianField(8))
    encodeField(ch, 24, n - 1, littleEndianField(8))
    g_conc_last_error = CONC_OK
    return out

// ── Fixture plan ──────────────────────────────────────────────────────────
//
// Plan record (80 bytes):
//   0 body_count, 8 channel_count, 16 edge_count,
//   24 body_cap, 32 channel_cap, 40 edge_cap,
//   48 body_base, 56 channel_base, 64 edge_base, 72 reserved.
// Body/channel/edge records are 32 bytes each and contain structure only:
// no target-specific slot/memory values.

// Grow the plan pointer table and its parallel profile table. New plan ids are
// initialized to unbound (-1). If the second allocation fails, the plan table
// may already have been replaced; the recorded capacity is not raised, so the
// extra slots stay unreachable.
fn _conc_plan_ensure(needed: int) -> int:
    if needed <= g_conc_plan_array_cap:
        return 0
    nc: mut = g_conc_plan_array_cap * 2
    if nc < 8:
        nc = 8
    if nc < needed:
        nc = needed + 8
    nb := _conc_global_alloc(nc * 8)
    if _conc_is_null(nb) != 0:
        return -1
    if g_conc_plan_array_cap > 0:
        _conc_copy(nb, g_conc_plans, g_conc_plan_array_cap * 8)
    g_conc_plans = nb
    // Parallel plan -> profile table, initialized to unbound.
    pb := _conc_global_alloc(nc * 8)
    if _conc_is_null(pb) != 0:
        return -1
    if g_conc_plan_array_cap > 0:
        _conc_copy(pb, g_conc_plan_profile, g_conc_plan_array_cap * 8)
    oldcap: mut = g_conc_plan_array_cap
    pi: mut = oldcap
    loop:
        if pi >= nc:
            break
        encodeField(pb, pi * 8, -1, littleEndianField(8))
        pi = pi + 1
    g_conc_plan_profile = pb
    g_conc_plan_array_cap = nc
    return 0

fn _conc_plan_valid(plan: int) -> int:
    if plan < 0:
        return 0
    if plan >= g_conc_plan_count:
        return 0
    p := _conc_handle_from_word(decodeField(g_conc_plans, plan * 8, signedLittleEndianField(8)))
    if _conc_is_null(p) != 0:
        return 0
    return 1

fn _conc_plan_at(plan: int) -> string:
    if _conc_plan_valid(plan) == 0:
        return _conc_ptr(0)
    return _conc_handle_from_word(decodeField(g_conc_plans, plan * 8, signedLittleEndianField(8)))

// Per-plan descriptor arrays grow by doubling. The old contents are copied
// into the new array and the old array is simply abandoned on success.
fn _conc_plan_grow_bodies(p: string, cap: int) -> int:
    nc: mut = cap * 2
    if nc < 8:
        nc = 8
    nb := _conc_global_alloc(nc * 32)
    if _conc_is_null(nb) != 0:
        return -1
    old := _conc_handle_from_word(decodeField(p, 48, signedLittleEndianField(8)))
    if _conc_is_null(old) == 0:
        _conc_copy(nb, old, decodeField(p, 0, signedLittleEndianField(8)) * 32)
    encodeField(p, 48, _conc_handle_word(nb), littleEndianField(8))
    encodeField(p, 24, nc, littleEndianField(8))
    return 0

fn _conc_plan_grow_channels(p: string, cap: int) -> int:
    nc: mut = cap * 2
    if nc < 8:
        nc = 8
    nb := _conc_global_alloc(nc * 32)
    if _conc_is_null(nb) != 0:
        return -1
    old := _conc_handle_from_word(decodeField(p, 56, signedLittleEndianField(8)))
    if _conc_is_null(old) == 0:
        _conc_copy(nb, old, decodeField(p, 8, signedLittleEndianField(8)) * 32)
    encodeField(p, 56, _conc_handle_word(nb), littleEndianField(8))
    encodeField(p, 32, nc, littleEndianField(8))
    return 0

fn _conc_plan_grow_edges(p: string, cap: int) -> int:
    nc: mut = cap * 2
    if nc < 8:
        nc = 8
    nb := _conc_global_alloc(nc * 32)
    if _conc_is_null(nb) != 0:
        return -1
    old := _conc_handle_from_word(decodeField(p, 64, signedLittleEndianField(8)))
    if _conc_is_null(old) == 0:
        _conc_copy(nb, old, decodeField(p, 16, signedLittleEndianField(8)) * 32)
    encodeField(p, 64, _conc_handle_word(nb), littleEndianField(8))
    encodeField(p, 40, nc, littleEndianField(8))
    return 0

// Create a plan with fixed-capacity sidecar arrays. All arrays are owned by
// the plan for process lifetime; v2 records follow the 80-byte v1 header at
// fixed offsets. Failure to allocate any sidecar returns -1 before the plan is
// published in the plan table.
@[!pub]
fn conc_plan_new() -> int:
    if _conc_plan_ensure(g_conc_plan_count + 1) != 0:
        return -1
    // v2 record: the v1 fields stay at 0..72, new sidecar fields follow.
    p := _conc_global_alloc(256)
    if _conc_is_null(p) != 0:
        return -1
    bodies := _conc_global_alloc(8 * 32)
    channels := _conc_global_alloc(8 * 32)
    edges := _conc_global_alloc(8 * 32)
    binds := _conc_global_alloc(16 + CONC_MAX_BINDS * 24)
    ranges := _conc_global_alloc(64 * 32)
    slots := _conc_global_alloc(64 * 32)
    transfers := _conc_global_alloc(64 * 40)
    budgets := _conc_global_alloc(64 * 40)
    certs := _conc_global_alloc(64 * 32)
    stages := _conc_global_alloc(64 * 32)
    plan_layouts := _conc_global_alloc(64 * 32)
    plan_spaces := _conc_global_alloc(CONC_MAX_SPACES * 32)
    plan_xfers := _conc_global_alloc(64 * 56)
    if _conc_is_null(bodies) != 0:
        return -1
    if _conc_is_null(channels) != 0:
        return -1
    if _conc_is_null(edges) != 0:
        return -1
    if _conc_is_null(binds) != 0:
        return -1
    if _conc_is_null(ranges) != 0:
        return -1
    if _conc_is_null(slots) != 0:
        return -1
    if _conc_is_null(transfers) != 0:
        return -1
    if _conc_is_null(budgets) != 0:
        return -1
    if _conc_is_null(certs) != 0:
        return -1
    if _conc_is_null(stages) != 0:
        return -1
    if _conc_is_null(plan_layouts) != 0:
        return -1
    if _conc_is_null(plan_spaces) != 0:
        return -1
    if _conc_is_null(plan_xfers) != 0:
        return -1
    encodeField(p, 48, _conc_handle_word(bodies), littleEndianField(8))
    encodeField(p, 56, _conc_handle_word(channels), littleEndianField(8))
    encodeField(p, 64, _conc_handle_word(edges), littleEndianField(8))
    encodeField(p, 72, _conc_handle_word(binds), littleEndianField(8))
    encodeField(p, 88, _conc_handle_word(""), littleEndianField(8))
    encodeField(p, 136, _conc_handle_word(ranges), littleEndianField(8))
    encodeField(p, 144, _conc_handle_word(slots), littleEndianField(8))
    encodeField(p, 152, _conc_handle_word(transfers), littleEndianField(8))
    encodeField(p, 160, _conc_handle_word(budgets), littleEndianField(8))
    encodeField(p, 168, _conc_handle_word(certs), littleEndianField(8))
    encodeField(p, 200, _conc_handle_word(stages), littleEndianField(8))
    encodeField(p, 216, _conc_handle_word(plan_layouts), littleEndianField(8))
    encodeField(p, 232, _conc_handle_word(plan_spaces), littleEndianField(8))
    encodeField(p, 248, _conc_handle_word(plan_xfers), littleEndianField(8))
    encodeField(p, 192, 0, littleEndianField(8))     // stage_count
    encodeField(p, 208, 0, littleEndianField(8))     // plan layout_count
    encodeField(p, 224, 0, littleEndianField(8))     // plan space_count
    encodeField(p, 240, 0, littleEndianField(8))     // plan xfer_count
    encodeField(p, 80, 1, littleEndianField(8))      // version
    encodeField(p, 96, 0, littleEndianField(8))      // slot_count
    encodeField(p, 104, 0, littleEndianField(8))     // range_count
    encodeField(p, 112, 0, littleEndianField(8))     // transfer_count
    encodeField(p, 120, 0, littleEndianField(8))     // budget_count
    encodeField(p, 128, 0, littleEndianField(8))     // cert_count
    encodeField(p, 176, 0, littleEndianField(8))     // target slots
    encodeField(p, 184, 0, littleEndianField(8))     // target memory spaces
    encodeField(p, 24, 8, littleEndianField(8))
    encodeField(p, 32, 8, littleEndianField(8))
    encodeField(p, 40, 8, littleEndianField(8))
    encodeField(binds, 0, 0, littleEndianField(8))
    encodeField(binds, 8, CONC_MAX_BINDS, littleEndianField(8))
    id := g_conc_plan_count
    encodeField(g_conc_plans, id * 8, _conc_handle_word(p), littleEndianField(8))
    g_conc_plan_count = id + 1
    return id

// Append a body record. TASK and PIPELINE are limited to one parameter;
// DATA_PARALLEL may carry many. Body ids are assigned in append order.
@[!pub]
fn conc_plan_add_body(plan: int, kind: int, entry: int, params: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    if kind != CONC_BODY_TASK && kind != CONC_BODY_DATA_PARALLEL && kind != CONC_BODY_PIPELINE:
        return -1
    if entry < 0:
        return -1
    if params < 0:
        return -1
    // CP-1 host TASK entries take zero or one argument. More parameters need
    // a param layout/lowering step that belongs to CP-2.
    if kind == CONC_BODY_TASK && params > 1:
        return -1
    if kind == CONC_BODY_PIPELINE && params > 1:
        return -1
    p := _conc_plan_at(plan)
    n := decodeField(p, 0, signedLittleEndianField(8))
    cap := decodeField(p, 24, signedLittleEndianField(8))
    if n >= cap:
        if _conc_plan_grow_bodies(p, cap) != 0:
            return -1
    base := _conc_handle_from_word(decodeField(p, 48, signedLittleEndianField(8)))
    off := n * 32
    encodeField(base, off, kind, littleEndianField(8))
    encodeField(base, off + 8, entry, littleEndianField(8))
    encodeField(base, off + 16, params, littleEndianField(8))
    encodeField(base, off + 24, 0, littleEndianField(8))
    encodeField(p, 0, n + 1, littleEndianField(8))
    return n

// Append a channel descriptor. SPSC requires a positive capacity; MPMC may be
// unbuffered (cap 0). No buffer is allocated here; the plan is structural only.
@[!pub]
fn conc_plan_add_channel(plan: int, elem_size: int, cap: int, pc: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    if elem_size <= 0:
        return -1
    if cap < 0:
        return -1
    if pc == CONC_PC_SPSC && cap <= 0:
        return -1
    if pc != CONC_PC_SPSC && pc != CONC_PC_MPMC:
        return -1
    if elem_size > CONC_MAX_ALLOC:
        return -1
    if cap > CONC_MAX_ALLOC:
        return -1
    p := _conc_plan_at(plan)
    n := decodeField(p, 8, signedLittleEndianField(8))
    cc := decodeField(p, 32, signedLittleEndianField(8))
    if n >= cc:
        if _conc_plan_grow_channels(p, cc) != 0:
            return -1
    base := _conc_handle_from_word(decodeField(p, 56, signedLittleEndianField(8)))
    off := n * 32
    encodeField(base, off, elem_size, littleEndianField(8))
    encodeField(base, off + 8, cap, littleEndianField(8))
    encodeField(base, off + 16, pc, littleEndianField(8))
    encodeField(base, off + 24, 0, littleEndianField(8))
    encodeField(p, 8, n + 1, littleEndianField(8))
    return n

// Append an edge. SEND/RECV carry a channel id; SPAWN/JOIN must use -1, which
// _conc_plan_validate_edges enforces later. Both endpoints must already exist.
fn _conc_plan_add_edge_ch(plan: int, from_body: int, to_body: int, kind: int, channel: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    n := decodeField(p, 16, signedLittleEndianField(8))
    if from_body < 0 || from_body >= decodeField(p, 0, signedLittleEndianField(8)):
        return -1
    if to_body < 0 || to_body >= decodeField(p, 0, signedLittleEndianField(8)):
        return -1
    if kind != CONC_EDGE_SPAWN && kind != CONC_EDGE_SEND && kind != CONC_EDGE_JOIN && kind != CONC_EDGE_RECV:
        return -1
    if channel < -1:
        return -1
    ec := decodeField(p, 40, signedLittleEndianField(8))
    if n >= ec:
        if _conc_plan_grow_edges(p, ec) != 0:
            return -1
    base := _conc_handle_from_word(decodeField(p, 64, signedLittleEndianField(8)))
    off := n * 32
    encodeField(base, off, from_body, littleEndianField(8))
    encodeField(base, off + 8, to_body, littleEndianField(8))
    encodeField(base, off + 16, kind, littleEndianField(8))
    encodeField(base, off + 24, channel, littleEndianField(8))
    encodeField(p, 16, n + 1, littleEndianField(8))
    return n

@[!pub]
fn conc_plan_add_edge(plan: int, from_body: int, to_body: int, kind: int) -> int:
    return _conc_plan_add_edge_ch(plan, from_body, to_body, kind, -1)

@[!pub]
fn conc_plan_add_edge_ch(plan: int, from_body: int, to_body: int, kind: int, channel: int) -> int:
    return _conc_plan_add_edge_ch(plan, from_body, to_body, kind, channel)

@[!pub]
fn conc_plan_edge_channel(plan: int, edge: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if edge < 0 || edge >= decodeField(p, 16, signedLittleEndianField(8)):
        return -1
    base := _conc_handle_from_word(decodeField(p, 64, signedLittleEndianField(8)))
    return decodeField(base, edge * 32 + 24, signedLittleEndianField(8))

@[!pub]
fn conc_plan_edge_from(plan: int, edge: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if edge < 0 || edge >= decodeField(p, 16, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 64, signedLittleEndianField(8))), edge * 32, signedLittleEndianField(8))

@[!pub]
fn conc_plan_edge_to(plan: int, edge: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if edge < 0 || edge >= decodeField(p, 16, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 64, signedLittleEndianField(8))), edge * 32 + 8, signedLittleEndianField(8))

@[!pub]
fn conc_plan_acyclic(plan: int) -> int:
    // Kahn over SPAWN edges. A cycle means the mapping has no legal schedule.
    if _conc_plan_valid(plan) == 0:
        return 0
    p := _conc_plan_at(plan)
    n := decodeField(p, 0, signedLittleEndianField(8))
    if n <= 0:
        return 1
    indeg := alloc(n * 8)
    i: mut = 0
    loop:
        if i >= n:
            break
        encodeField(indeg, i * 8, 0, littleEndianField(8))
        i = i + 1
    ne := decodeField(p, 16, signedLittleEndianField(8))
    ebase := _conc_handle_from_word(decodeField(p, 64, signedLittleEndianField(8)))
    e: mut = 0
    loop:
        if e >= ne:
            break
        if decodeField(ebase, e * 32 + 16, signedLittleEndianField(8)) == CONC_EDGE_SPAWN:
            to := decodeField(ebase, e * 32 + 8, signedLittleEndianField(8))
            if to >= 0 && to < n:
                encodeField(indeg, to * 8, decodeField(indeg, to * 8, signedLittleEndianField(8)) + 1, littleEndianField(8))
        e = e + 1
    q := alloc(n * 8)
    head: mut = 0
    tail: mut = 0
    i = 0
    loop:
        if i >= n:
            break
        if decodeField(indeg, i * 8, signedLittleEndianField(8)) == 0:
            encodeField(q, tail * 8, i, littleEndianField(8))
            tail = tail + 1
        i = i + 1
    seen: mut = 0
    loop:
        if head >= tail:
            break
        v := decodeField(q, head * 8, signedLittleEndianField(8))
        head = head + 1
        seen = seen + 1
        e = 0
        loop:
            if e >= ne:
                break
            if decodeField(ebase, e * 32 + 16, signedLittleEndianField(8)) == CONC_EDGE_SPAWN:
                if decodeField(ebase, e * 32, signedLittleEndianField(8)) == v:
                    to := decodeField(ebase, e * 32 + 8, signedLittleEndianField(8))
                    if to >= 0 && to < n:
                        d := decodeField(indeg, to * 8, signedLittleEndianField(8)) - 1
                        encodeField(indeg, to * 8, d, littleEndianField(8))
                        if d == 0:
                            encodeField(q, tail * 8, to, littleEndianField(8))
                            tail = tail + 1
            e = e + 1
    if seen == n:
        return 1
    return 0

// Full structural validation. Every referenced index, count, kind, and status
// is range-checked, then SPAWN cycles are rejected by conc_plan_acyclic. A
// return of 0 means the plan must not be executed at all.
@[!pub]
fn conc_plan_validate(plan: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return 0
    p := _conc_plan_at(plan)
    ver := decodeField(p, 80, signedLittleEndianField(8))
    if ver != 1 && ver != 2:
        return 0
    n := decodeField(p, 0, signedLittleEndianField(8))
    if n <= 0:
        return 0
    if n > CONC_MAX_BODIES:
        return 0
    if decodeField(p, 8, signedLittleEndianField(8)) > CONC_MAX_CHANNELS:
        return 0
    if decodeField(p, 16, signedLittleEndianField(8)) > CONC_MAX_EDGES:
        return 0
    bbase := _conc_handle_from_word(decodeField(p, 48, signedLittleEndianField(8)))
    i: mut = 0
    loop:
        if i >= n:
            break
        kind := decodeField(bbase, i * 32, signedLittleEndianField(8))
        params := decodeField(bbase, i * 32 + 16, signedLittleEndianField(8))
        if kind < CONC_BODY_TASK || kind > CONC_BODY_PIPELINE:
            return 0
        if kind != CONC_BODY_DATA_PARALLEL && params > 1:
            return 0
        if params < 0:
            return 0
        i = i + 1
    nch := decodeField(p, 8, signedLittleEndianField(8))
    chbase := _conc_handle_from_word(decodeField(p, 56, signedLittleEndianField(8)))
    c: mut = 0
    loop:
        if c >= nch:
            break
        elem := decodeField(chbase, c * 32, signedLittleEndianField(8))
        cap := decodeField(chbase, c * 32 + 8, signedLittleEndianField(8))
        pc := decodeField(chbase, c * 32 + 16, signedLittleEndianField(8))
        if elem <= 0 || cap < 0:
            return 0
        if pc != CONC_PC_SPSC && pc != CONC_PC_MPMC:
            return 0
        if pc == CONC_PC_SPSC && cap <= 0:
            return 0
        if ver == 1 && pc == CONC_PC_MPMC:
            return 0
        c = c + 1
    if _conc_plan_validate_edges(plan) != 0:
        return 0
    nr := decodeField(p, 104, signedLittleEndianField(8))
    if nr > 64:
        return 0
    rbase := _conc_handle_from_word(decodeField(p, 136, signedLittleEndianField(8)))
    r: mut = 0
    loop:
        if r >= nr:
            break
        if decodeField(rbase, r * 32, signedLittleEndianField(8)) < 0 || decodeField(rbase, r * 32, signedLittleEndianField(8)) >= n:
            return 0
        if decodeField(rbase, r * 32 + 16, signedLittleEndianField(8)) <= 0:
            return 0
        r = r + 1
    ns := decodeField(p, 96, signedLittleEndianField(8))
    sbase := _conc_handle_from_word(decodeField(p, 144, signedLittleEndianField(8)))
    s: mut = 0
    loop:
        if s >= ns:
            break
        kind := decodeField(sbase, s * 32, signedLittleEndianField(8))
        parent := decodeField(sbase, s * 32 + 8, signedLittleEndianField(8))
        count := decodeField(sbase, s * 32 + 16, signedLittleEndianField(8))
        if kind != CONC_SLOT_THREAD && kind != CONC_SLOT_FIBER:
            return 0
        if parent < -1 || parent >= s:
            return 0
        if count <= 0:
            return 0
        s = s + 1
    nt := decodeField(p, 112, signedLittleEndianField(8))
    tbase := _conc_handle_from_word(decodeField(p, 152, signedLittleEndianField(8)))
    t: mut = 0
    loop:
        if t >= nt:
            break
        kind := decodeField(tbase, t * 40, signedLittleEndianField(8))
        src := decodeField(tbase, t * 40 + 8, signedLittleEndianField(8))
        dst := decodeField(tbase, t * 40 + 16, signedLittleEndianField(8))
        size := decodeField(tbase, t * 40 + 24, signedLittleEndianField(8))
        if kind < CONC_TRANSFER_MOVE || kind > CONC_TRANSFER_COPY:
            return 0
        if src < 0 || src >= n || dst < 0 || dst >= n || size <= 0:
            return 0
        t = t + 1
    nb := decodeField(p, 120, signedLittleEndianField(8))
    bbase2 := _conc_handle_from_word(decodeField(p, 160, signedLittleEndianField(8)))
    b: mut = 0
    loop:
        if b >= nb:
            break
        kind := decodeField(bbase2, b * 40, signedLittleEndianField(8))
        st := decodeField(bbase2, b * 40 + 16, signedLittleEndianField(8))
        if kind < CONC_BUDGET_PROGRESSIVE || kind > CONC_BUDGET_WAIT:
            return 0
        if st < CONC_STATUS_PROVED || st > CONC_STATUS_MEASURED:
            return 0
        bd := decodeField(bbase2, b * 40 + 32, signedLittleEndianField(8))
        if bd < -1 || bd >= n:
            return 0
        b = b + 1
    nc := decodeField(p, 128, signedLittleEndianField(8))
    cbase := _conc_handle_from_word(decodeField(p, 168, signedLittleEndianField(8)))
    cc: mut = 0
    loop:
        if cc >= nc:
            break
        st := decodeField(cbase, cc * 32 + 8, signedLittleEndianField(8))
        if st < CONC_STATUS_PROVED || st > CONC_STATUS_MEASURED:
            return 0
        cc = cc + 1
    nsp := decodeField(p, 224, signedLittleEndianField(8))
    spbase := _conc_handle_from_word(decodeField(p, 232, signedLittleEndianField(8)))
    sp: mut = 0
    loop:
        if sp >= nsp:
            break
        kind := decodeField(spbase, sp * 32, signedLittleEndianField(8))
        cap := decodeField(spbase, sp * 32 + 8, signedLittleEndianField(8))
        if kind != CONC_SPACE_HOST && kind != CONC_SPACE_DEVICE && kind != CONC_SPACE_REMOTE:
            return 0
        if cap <= 0:
            return 0
        sp = sp + 1
    nx := decodeField(p, 240, signedLittleEndianField(8))
    xbase := _conc_handle_from_word(decodeField(p, 248, signedLittleEndianField(8)))
    x: mut = 0
    loop:
        if x >= nx:
            break
        kind := decodeField(xbase, x * 56, signedLittleEndianField(8))
        src := decodeField(xbase, x * 56 + 8, signedLittleEndianField(8))
        dst := decodeField(xbase, x * 56 + 16, signedLittleEndianField(8))
        size := decodeField(xbase, x * 56 + 24, signedLittleEndianField(8))
        ss := decodeField(xbase, x * 56 + 32, signedLittleEndianField(8))
        ds := decodeField(xbase, x * 56 + 40, signedLittleEndianField(8))
        if kind < CONC_TRANSFER_MOVE || kind > CONC_TRANSFER_COPY:
            return 0
        if src < 0 || src >= n || dst < 0 || dst >= n || size <= 0:
            return 0
        if ss < -1 || ss >= nsp || ds < -1 || ds >= nsp:
            return 0
        x = x + 1
    nl := decodeField(p, 208, signedLittleEndianField(8))
    lbase := _conc_handle_from_word(decodeField(p, 216, signedLittleEndianField(8)))
    l: mut = 0
    loop:
        if l >= nl:
            break
        if decodeField(lbase, l * 32, signedLittleEndianField(8)) != l:
            return 0
        if decodeField(lbase, l * 32 + 8, signedLittleEndianField(8)) <= 0:
            return 0
        l = l + 1
    nst := decodeField(p, 192, signedLittleEndianField(8))
    stbase := _conc_handle_from_word(decodeField(p, 200, signedLittleEndianField(8)))
    st: mut = 0
    loop:
        if st >= nst:
            break
        body := decodeField(stbase, st * 32, signedLittleEndianField(8))
        in_ch := decodeField(stbase, st * 32 + 8, signedLittleEndianField(8))
        out_ch := decodeField(stbase, st * 32 + 16, signedLittleEndianField(8))
        policy := decodeField(stbase, st * 32 + 24, signedLittleEndianField(8))
        if body < 0 || body >= n:
            return 0
        if conc_plan_body_kind(plan, body) != CONC_BODY_PIPELINE:
            return 0
        if conc_plan_body_params(plan, body) != 1:
            return 0
        if in_ch < -1 || in_ch >= nch:
            return 0
        if out_ch < -1 || out_ch >= nch:
            return 0
        if policy != CONC_STAGE_BLOCKING && policy != CONC_STAGE_BOUNDED:
            return 0
        st = st + 1
    if conc_plan_acyclic(plan) == 0:
        return 0
    return 1

@[!pub]
fn _conc_num_str(n: int) -> string:
    if n == 0:
        return "0"
    buf := alloc(24)
    v: mut = n
    neg: mut = 0
    if v < 0:
        neg = 1
        v = 0 - v
    pos: mut = 23
    byteStore(buf, pos, 0)
    loop:
        if v <= 0:
            break
        pos = pos - 1
        byteStore(buf, pos, 48 + v % 10)
        v = v / 10
    if neg != 0:
        pos = pos - 1
        byteStore(buf, pos, 45)
    return substr(buf, pos, 23 - pos)

@[!pub]
fn conc_plan_explain(plan: int) -> string:
    if _conc_plan_valid(plan) == 0:
        return "invalid plan"
    p := _conc_plan_at(plan)
    out: mut = "v" + _conc_num_str(decodeField(p, 80, signedLittleEndianField(8)))
    out = out + " bodies " + _conc_num_str(decodeField(p, 0, signedLittleEndianField(8)))
    out = out + " channels " + _conc_num_str(decodeField(p, 8, signedLittleEndianField(8)))
    out = out + " edges " + _conc_num_str(decodeField(p, 16, signedLittleEndianField(8)))
    out = out + " slots " + _conc_num_str(decodeField(p, 96, signedLittleEndianField(8)))
    out = out + " stages " + _conc_num_str(decodeField(p, 192, signedLittleEndianField(8)))
    out = out + " layouts " + _conc_num_str(decodeField(p, 208, signedLittleEndianField(8)))
    out = out + " spaces " + _conc_num_str(decodeField(p, 224, signedLittleEndianField(8)))
    out = out + " xfers " + _conc_num_str(decodeField(p, 240, signedLittleEndianField(8)))
    out = out + " ranges " + _conc_num_str(decodeField(p, 104, signedLittleEndianField(8)))
    out = out + " transfers " + _conc_num_str(decodeField(p, 112, signedLittleEndianField(8)))
    out = out + " budgets " + _conc_num_str(decodeField(p, 120, signedLittleEndianField(8)))
    out = out + " certs " + _conc_num_str(decodeField(p, 128, signedLittleEndianField(8)))
    out = out + " legal " + _conc_num_str(conc_plan_validate(plan))
    out = out + " budget_ok " + _conc_num_str(conc_plan_budget_ok(plan))
    out = out + " cert_ok " + _conc_num_str(conc_plan_cert_ok(plan))
    out = out + " deterministic " + _conc_num_str(conc_plan_deterministic(plan))
    return out

@[!pub]
fn conc_plan_body_count(plan: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    return decodeField(_conc_plan_at(plan), 0, signedLittleEndianField(8))

@[!pub]
fn conc_plan_channel_count(plan: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    return decodeField(_conc_plan_at(plan), 8, signedLittleEndianField(8))

@[!pub]
fn conc_plan_edge_count(plan: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    return decodeField(_conc_plan_at(plan), 16, signedLittleEndianField(8))

@[!pub]
fn conc_plan_bind_count(plan: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    binds := _conc_handle_from_word(decodeField(_conc_plan_at(plan), 72, signedLittleEndianField(8)))
    if _conc_is_null(binds) != 0:
        return 0
    return decodeField(binds, 0, signedLittleEndianField(8))

// Bind one body parameter to a channel. A (body, param) pair may be bound only
// once; a duplicate is rejected rather than overwritten. The bind table has a
// fixed capacity set at plan creation.
@[!pub]
fn conc_plan_bind_param(plan: int, body: int, param: int, channel: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if body < 0 || body >= decodeField(p, 0, signedLittleEndianField(8)):
        return -1
    b := _conc_body_at(plan, body)
    if param < 0 || param >= decodeField(b, 16, signedLittleEndianField(8)):
        return -1
    if channel < 0 || channel >= decodeField(p, 8, signedLittleEndianField(8)):
        return -1
    binds := _conc_handle_from_word(decodeField(p, 72, signedLittleEndianField(8)))
    if _conc_is_null(binds) != 0:
        return -1
    n := decodeField(binds, 0, signedLittleEndianField(8))
    cap := decodeField(binds, 8, signedLittleEndianField(8))
    if n < 0 || n >= cap:
        return -1
    i: mut = 0
    loop:
        if i >= n:
            break
        off := 16 + i * 24
        if decodeField(binds, off, signedLittleEndianField(8)) == body:
            if decodeField(binds, off + 8, signedLittleEndianField(8)) == param:
                return -1
        i = i + 1
    off2 := 16 + n * 24
    encodeField(binds, off2, body, littleEndianField(8))
    encodeField(binds, off2 + 8, param, littleEndianField(8))
    encodeField(binds, off2 + 16, channel, littleEndianField(8))
    encodeField(binds, 0, n + 1, littleEndianField(8))
    return n

@[!pub]
fn conc_plan_param_channel(plan: int, body: int, param: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    binds := _conc_handle_from_word(decodeField(_conc_plan_at(plan), 72, signedLittleEndianField(8)))
    if _conc_is_null(binds) != 0:
        return -1
    n := decodeField(binds, 0, signedLittleEndianField(8))
    i: mut = 0
    loop:
        if i >= n:
            break
        off := 16 + i * 24
        if decodeField(binds, off, signedLittleEndianField(8)) == body:
            if decodeField(binds, off + 8, signedLittleEndianField(8)) == param:
                return decodeField(binds, off + 16, signedLittleEndianField(8))
        i = i + 1
    return -1

// Deep-copy a string into owner-region memory. Plan records must not retain
// pointers into a caller's function arena, which dies when that call returns.
fn _conc_global_str(s: string) -> string:
    n := strlen(s)
    p := _conc_global_alloc(n + 1)
    if _conc_is_null(p) != 0:
        return _conc_ptr(0)
    _conc_copy(p, s, n)
    byteStore(p, n, 0)
    return p

@[!pub]
fn conc_plan_version(plan: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    return decodeField(_conc_plan_at(plan), 80, signedLittleEndianField(8))

@[!pub]
fn conc_plan_set_version(plan: int, ver: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    if ver != 1 && ver != 2:
        return -1
    encodeField(_conc_plan_at(plan), 80, ver, littleEndianField(8))
    return 0

// Copy the target name into owner memory and store the slot/memory request.
// Retargeting drops the previous name (owner regions are never reclaimed).
@[!pub]
fn conc_plan_set_target(plan: int, name: string, slots: int, memory: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    copy := _conc_global_str(name)
    if _conc_is_null(copy) != 0:
        return -1
    encodeField(p, 88, _conc_handle_word(copy), littleEndianField(8))
    encodeField(p, 176, slots, littleEndianField(8))
    encodeField(p, 184, memory, littleEndianField(8))
    return 0

@[!pub]
fn conc_plan_target_name(plan: int) -> string:
    if _conc_plan_valid(plan) == 0:
        return _conc_ptr(0)
    return _conc_handle_from_word(decodeField(_conc_plan_at(plan), 88, signedLittleEndianField(8)))

@[!pub]
fn conc_plan_target_slots(plan: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    return decodeField(_conc_plan_at(plan), 176, signedLittleEndianField(8))

@[!pub]
fn conc_plan_target_memory(plan: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    return decodeField(_conc_plan_at(plan), 184, signedLittleEndianField(8))

// ── TargetProfile / MappingPlan ───────────────────────────────────────────
//
// TargetProfile text (versioned; separate from the plan):
//   v 1
//   slot THREAD <min> <max> <preemptive:0|1>
//   slot FIBER  <min> <max> <preemptive:0|1>
//   space HOST|DEVICE|REMOTE <capacity>
//   xfer <src_space> <dst_space> <supported:0|1>
//   sched <cooperative:0|preemptive:1>
//
// A MappingPlan is a validated binding of one plan to one profile. The plan
// itself stays target-neutral; this side artifact is what a deployment stores.

fn _conc_profile_slot_kind(name: string) -> int:
    if name == "THREAD":
        return CONC_SLOT_THREAD
    if name == "FIBER":
        return CONC_SLOT_FIBER
    return -1

fn _conc_profile_space_kind(name: string) -> int:
    if name == "HOST":
        return CONC_SPACE_HOST
    if name == "DEVICE":
        return CONC_SPACE_DEVICE
    if name == "REMOTE":
        return CONC_SPACE_REMOTE
    return -1

fn _conc_profile_valid(id: int) -> int:
    if id < 0 || id >= g_conc_profile_count:
        return 0
    if _conc_is_null(g_conc_profiles) != 0:
        return 0
    p := _conc_handle_from_word(decodeField(g_conc_profiles, id * 8, signedLittleEndianField(8)))
    if _conc_is_null(p) != 0:
        return 0
    return 1

fn _conc_profile_at(id: int) -> string:
    if _conc_profile_valid(id) == 0:
        return _conc_ptr(0)
    return _conc_handle_from_word(decodeField(g_conc_profiles, id * 8, signedLittleEndianField(8)))

// Parse one profile text into a fixed record (8 slot rows, 8 space rows, 16
// transfer rows). Parsing uses the shared cursor, so only one text may be
// loaded at a time. On a malformed token the partially built profile is not
// published; its owner-region allocations remain until process exit.
@[!pub]
fn conc_target_profile_load(text: string) -> int:
    if g_conc_profile_count >= 8:
        return -1
    if _conc_is_null(g_conc_profiles) != 0:
        g_conc_profiles = _conc_global_alloc(8 * 8)
        if _conc_is_null(g_conc_profiles) != 0:
            return -1
    p := _conc_global_alloc(96)
    slots := _conc_global_alloc(8 * 32)
    spaces := _conc_global_alloc(8 * 24)
    xfers := _conc_global_alloc(16 * 24)
    if _conc_is_null(p) != 0 || _conc_is_null(slots) != 0 || _conc_is_null(spaces) != 0 || _conc_is_null(xfers) != 0:
        return -1
    encodeField(p, 0, 0, littleEndianField(8))
    encodeField(p, 8, 0, littleEndianField(8))
    encodeField(p, 24, 0, littleEndianField(8))
    encodeField(p, 40, 0, littleEndianField(8))
    encodeField(p, 56, 0, littleEndianField(8))
    encodeField(p, 16, _conc_handle_word(slots), littleEndianField(8))
    encodeField(p, 32, _conc_handle_word(spaces), littleEndianField(8))
    encodeField(p, 48, _conc_handle_word(xfers), littleEndianField(8))
    g_conc_plan_parse_pos = 0
    loop:
        tok := _conc_plan_next(text)
        if tok == "":
            break
        if tok == "v":
            v := _conc_plan_read_int(text)
            if v <= 0:
                return -1
            encodeField(p, 0, v, littleEndianField(8))
        else:
            if tok == "slot":
                kind := _conc_profile_slot_kind(_conc_plan_next(text))
                if kind < 0:
                    return -1
                mn := _conc_plan_read_int(text)
                mx := _conc_plan_read_int(text)
                pre := _conc_plan_read_int(text)
                if mn < 0 || mx < 0 || pre < 0 || pre > 1:
                    return -1
                n := decodeField(p, 8, signedLittleEndianField(8))
                if n >= 8:
                    return -1
                base := _conc_handle_from_word(decodeField(p, 16, signedLittleEndianField(8)))
                encodeField(base, n * 32, kind, littleEndianField(8))
                encodeField(base, n * 32 + 8, mn, littleEndianField(8))
                encodeField(base, n * 32 + 16, mx, littleEndianField(8))
                encodeField(base, n * 32 + 24, pre, littleEndianField(8))
                encodeField(p, 8, n + 1, littleEndianField(8))
            else:
                if tok == "space":
                    kind := _conc_profile_space_kind(_conc_plan_next(text))
                    if kind < 0:
                        return -1
                    cap := _conc_plan_read_int(text)
                    if cap <= 0:
                        return -1
                    n := decodeField(p, 24, signedLittleEndianField(8))
                    if n >= 8:
                        return -1
                    base := _conc_handle_from_word(decodeField(p, 32, signedLittleEndianField(8)))
                    encodeField(base, n * 24, kind, littleEndianField(8))
                    encodeField(base, n * 24 + 8, cap, littleEndianField(8))
                    encodeField(p, 24, n + 1, littleEndianField(8))
                else:
                    if tok == "xfer":
                        src := _conc_profile_space_kind(_conc_plan_next(text))
                        dst := _conc_profile_space_kind(_conc_plan_next(text))
                        sup := _conc_plan_read_int(text)
                        if src < 0 || dst < 0 || sup < 0 || sup > 1:
                            return -1
                        n := decodeField(p, 40, signedLittleEndianField(8))
                        if n >= 16:
                            return -1
                        base := _conc_handle_from_word(decodeField(p, 48, signedLittleEndianField(8)))
                        encodeField(base, n * 24, src, littleEndianField(8))
                        encodeField(base, n * 24 + 8, dst, littleEndianField(8))
                        encodeField(base, n * 24 + 16, sup, littleEndianField(8))
                        encodeField(p, 40, n + 1, littleEndianField(8))
                    else:
                        if tok == "sched":
                            s := _conc_plan_read_int(text)
                            if s < 0 || s > 1:
                                return -1
                            encodeField(p, 56, s, littleEndianField(8))
                        else:
                            return -1
    if decodeField(p, 0, signedLittleEndianField(8)) <= 0 || decodeField(p, 8, signedLittleEndianField(8)) <= 0 || decodeField(p, 24, signedLittleEndianField(8)) <= 0:
        return -1
    id := g_conc_profile_count
    encodeField(g_conc_profiles, id * 8, _conc_handle_word(p), littleEndianField(8))
    g_conc_profile_count = id + 1
    return id

@[!pub]
fn conc_target_profile_count() -> int:
    return g_conc_profile_count

@[!pub]
fn conc_target_profile_version(id: int) -> int:
    if _conc_profile_valid(id) == 0:
        return -1
    return decodeField(_conc_profile_at(id), 0, signedLittleEndianField(8))

@[!pub]
fn conc_target_profile_slot_count(id: int) -> int:
    if _conc_profile_valid(id) == 0:
        return -1
    return decodeField(_conc_profile_at(id), 8, signedLittleEndianField(8))

@[!pub]
fn conc_target_profile_slot_kind(id: int, i: int) -> int:
    if _conc_profile_valid(id) == 0:
        return -1
    p := _conc_profile_at(id)
    if i < 0 || i >= decodeField(p, 8, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 16, signedLittleEndianField(8))), i * 32, signedLittleEndianField(8))

@[!pub]
fn conc_target_profile_slot_min(id: int, i: int) -> int:
    if _conc_profile_valid(id) == 0:
        return -1
    p := _conc_profile_at(id)
    if i < 0 || i >= decodeField(p, 8, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 16, signedLittleEndianField(8))), i * 32 + 8, signedLittleEndianField(8))

@[!pub]
fn conc_target_profile_slot_max(id: int, i: int) -> int:
    if _conc_profile_valid(id) == 0:
        return -1
    p := _conc_profile_at(id)
    if i < 0 || i >= decodeField(p, 8, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 16, signedLittleEndianField(8))), i * 32 + 16, signedLittleEndianField(8))

@[!pub]
fn conc_target_profile_slot_preemptive(id: int, i: int) -> int:
    if _conc_profile_valid(id) == 0:
        return -1
    p := _conc_profile_at(id)
    if i < 0 || i >= decodeField(p, 8, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 16, signedLittleEndianField(8))), i * 32 + 24, signedLittleEndianField(8))

@[!pub]
fn conc_target_profile_space_count(id: int) -> int:
    if _conc_profile_valid(id) == 0:
        return -1
    return decodeField(_conc_profile_at(id), 24, signedLittleEndianField(8))

@[!pub]
fn conc_target_profile_space_kind(id: int, i: int) -> int:
    if _conc_profile_valid(id) == 0:
        return -1
    p := _conc_profile_at(id)
    if i < 0 || i >= decodeField(p, 24, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 32, signedLittleEndianField(8))), i * 24, signedLittleEndianField(8))

@[!pub]
fn conc_target_profile_space_capacity(id: int, i: int) -> int:
    if _conc_profile_valid(id) == 0:
        return -1
    p := _conc_profile_at(id)
    if i < 0 || i >= decodeField(p, 24, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 32, signedLittleEndianField(8))), i * 24 + 8, signedLittleEndianField(8))

@[!pub]
fn conc_target_profile_xfer_supported(id: int, src_kind: int, dst_kind: int) -> int:
    if _conc_profile_valid(id) == 0:
        return -1
    p := _conc_profile_at(id)
    n := decodeField(p, 40, signedLittleEndianField(8))
    base := _conc_handle_from_word(decodeField(p, 48, signedLittleEndianField(8)))
    i: mut = 0
    loop:
        if i >= n:
            return 0
        if decodeField(base, i * 24, signedLittleEndianField(8)) == src_kind && decodeField(base, i * 24 + 8, signedLittleEndianField(8)) == dst_kind:
            return decodeField(base, i * 24 + 16, signedLittleEndianField(8))
        i = i + 1

@[!pub]
fn conc_target_profile_scheduling(id: int) -> int:
    if _conc_profile_valid(id) == 0:
        return -1
    return decodeField(_conc_profile_at(id), 56, signedLittleEndianField(8))

fn _conc_profile_slot_name(kind: int) -> string:
    if kind == CONC_SLOT_THREAD:
        return "THREAD"
    if kind == CONC_SLOT_FIBER:
        return "FIBER"
    return "UNKNOWN"

fn _conc_profile_space_name(kind: int) -> string:
    if kind == CONC_SPACE_HOST:
        return "HOST"
    if kind == CONC_SPACE_DEVICE:
        return "DEVICE"
    if kind == CONC_SPACE_REMOTE:
        return "REMOTE"
    return "UNKNOWN"

@[!pub]
fn conc_target_profile_export(id: int) -> string:
    // Text round-trip of a profile, suitable for a deployment file.
    if _conc_profile_valid(id) == 0:
        return ""
    p := _conc_profile_at(id)
    out: mut = "v " + _conc_num_str(decodeField(p, 0, signedLittleEndianField(8))) + "\n"
    ns := decodeField(p, 8, signedLittleEndianField(8))
    sbase := _conc_handle_from_word(decodeField(p, 16, signedLittleEndianField(8)))
    si: mut = 0
    loop:
        if si >= ns:
            break
        out = out + "slot " + _conc_profile_slot_name(decodeField(sbase, si * 32, signedLittleEndianField(8)))
        out = out + " " + _conc_num_str(decodeField(sbase, si * 32 + 8, signedLittleEndianField(8)))
        out = out + " " + _conc_num_str(decodeField(sbase, si * 32 + 16, signedLittleEndianField(8)))
        out = out + " " + _conc_num_str(decodeField(sbase, si * 32 + 24, signedLittleEndianField(8))) + "\n"
        si = si + 1
    nsp := decodeField(p, 24, signedLittleEndianField(8))
    spbase := _conc_handle_from_word(decodeField(p, 32, signedLittleEndianField(8)))
    spi: mut = 0
    loop:
        if spi >= nsp:
            break
        out = out + "space " + _conc_profile_space_name(decodeField(spbase, spi * 24, signedLittleEndianField(8)))
        out = out + " " + _conc_num_str(decodeField(spbase, spi * 24 + 8, signedLittleEndianField(8))) + "\n"
        spi = spi + 1
    nx := decodeField(p, 40, signedLittleEndianField(8))
    xbase := _conc_handle_from_word(decodeField(p, 48, signedLittleEndianField(8)))
    xi: mut = 0
    loop:
        if xi >= nx:
            break
        out = out + "xfer " + _conc_profile_space_name(decodeField(xbase, xi * 24, signedLittleEndianField(8)))
        out = out + " " + _conc_profile_space_name(decodeField(xbase, xi * 24 + 8, signedLittleEndianField(8)))
        out = out + " " + _conc_num_str(decodeField(xbase, xi * 24 + 16, signedLittleEndianField(8))) + "\n"
        xi = xi + 1
    out = out + "sched " + _conc_num_str(decodeField(p, 56, signedLittleEndianField(8))) + "\n"
    return out

fn _conc_profile_slot_max_for(profile: int, kind: int) -> int:
    p := _conc_profile_at(profile)
    n := decodeField(p, 8, signedLittleEndianField(8))
    base := _conc_handle_from_word(decodeField(p, 16, signedLittleEndianField(8)))
    i: mut = 0
    loop:
        if i >= n:
            return -1
        if decodeField(base, i * 32, signedLittleEndianField(8)) == kind:
            return decodeField(base, i * 32 + 16, signedLittleEndianField(8))
        i = i + 1

fn _conc_profile_space_cap_for(profile: int, kind: int) -> int:
    p := _conc_profile_at(profile)
    n := decodeField(p, 24, signedLittleEndianField(8))
    base := _conc_handle_from_word(decodeField(p, 32, signedLittleEndianField(8)))
    i: mut = 0
    loop:
        if i >= n:
            return -1
        if decodeField(base, i * 24, signedLittleEndianField(8)) == kind:
            return decodeField(base, i * 24 + 8, signedLittleEndianField(8))
        i = i + 1

// Compatibility is a conjunction of static checks: every requested slot kind
// exists and fits its max, every space kind exists and fits capacity, every
// concrete transfer pair is supported, and the target thread/memory request
// fits the profile. Any mismatch returns 0.
@[!pub]
fn conc_target_profile_compatible(profile: int, plan: int) -> int:
    if _conc_profile_valid(profile) == 0:
        return 0
    if conc_plan_validate(plan) == 0:
        return 0
    // Slots: kind must exist; requested count must fit max (0 = unlimited).
    ns := conc_plan_slot_count(plan)
    si: mut = 0
    loop:
        if si >= ns:
            break
        kind := conc_plan_slot_kind(plan, si)
        mx := _conc_profile_slot_max_for(profile, kind)
        if mx < 0:
            return 0
        cnt := conc_plan_slot_len(plan, si)
        if mx > 0 && cnt > mx:
            return 0
        si = si + 1
    // Spaces: kind must exist and fit the declared capacity.
    nsp := conc_plan_space_count(plan)
    spi: mut = 0
    loop:
        if spi >= nsp:
            break
        kind := conc_plan_space_kind(plan, spi)
        cap := _conc_profile_space_cap_for(profile, kind)
        if cap < 0:
            return 0
        if conc_plan_space_capacity(plan, spi) > cap:
            return 0
        spi = spi + 1
    // Physical transfers: every concrete space pair must have a path.
    nx := conc_plan_xfer_count(plan)
    xi: mut = 0
    loop:
        if xi >= nx:
            break
        ss := conc_plan_xfer_src_space(plan, xi)
        ds := conc_plan_xfer_dst_space(plan, xi)
        if ss >= 0 && ds >= 0:
            sk := conc_plan_space_kind(plan, ss)
            dk := conc_plan_space_kind(plan, ds)
            if conc_target_profile_xfer_supported(profile, sk, dk) != 1:
                return 0
        xi = xi + 1
    // OS thread budget for the runtime's M count.
    tmax := _conc_profile_slot_max_for(profile, CONC_SLOT_THREAD)
    slots := conc_plan_target_slots(plan)
    if slots > 0 && tmax > 0 && slots > tmax:
        return 0
    mem := conc_plan_target_memory(plan)
    hcap := _conc_profile_space_cap_for(profile, CONC_SPACE_HOST)
    if mem > 0 && hcap > 0 && mem > hcap:
        return 0
    return 1

// Bind a validated profile to a plan id. The plan stays target-neutral; the
// binding lives in the parallel profile table.
@[!pub]
fn conc_plan_bind_profile(plan: int, profile: int) -> int:
    if conc_target_profile_compatible(profile, plan) == 0:
        return -1
    if _conc_is_null(g_conc_plan_profile) != 0:
        return -1
    encodeField(g_conc_plan_profile, plan * 8, profile, littleEndianField(8))
    return 0

@[!pub]
fn conc_plan_profile(plan: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    if _conc_is_null(g_conc_plan_profile) != 0:
        return -1
    return decodeField(g_conc_plan_profile, plan * 8, signedLittleEndianField(8))

fn _conc_mapping_valid(id: int) -> int:
    if id < 0 || id >= g_conc_mapping_count:
        return 0
    if _conc_is_null(g_conc_mappings) != 0:
        return 0
    p := _conc_handle_from_word(decodeField(g_conc_mappings, id * 8, signedLittleEndianField(8)))
    if _conc_is_null(p) != 0:
        return 0
    return 1

// Create a MappingPlan only for a compatible plan/profile pair. The record
// stores the pair and an applied flag; the plan binding is a side effect.
@[!pub]
fn conc_mapping_plan_new(plan: int, profile: int) -> int:
    if conc_target_profile_compatible(profile, plan) == 0:
        return -1
    if g_conc_mapping_count >= 8:
        return -1
    if _conc_is_null(g_conc_mappings) != 0:
        g_conc_mappings = _conc_global_alloc(8 * 8)
        if _conc_is_null(g_conc_mappings) != 0:
            return -1
    p := _conc_global_alloc(24)
    if _conc_is_null(p) != 0:
        return -1
    encodeField(p, 0, plan, littleEndianField(8))
    encodeField(p, 8, profile, littleEndianField(8))
    encodeField(p, 16, 0, littleEndianField(8))
    id := g_conc_mapping_count
    encodeField(g_conc_mappings, id * 8, _conc_handle_word(p), littleEndianField(8))
    g_conc_mapping_count = id + 1
    conc_plan_bind_profile(plan, profile)
    return id

@[!pub]
fn conc_mapping_plan_count() -> int:
    return g_conc_mapping_count

@[!pub]
fn conc_mapping_plan_plan(id: int) -> int:
    if _conc_mapping_valid(id) == 0:
        return -1
    return decodeField(_conc_handle_from_word(decodeField(g_conc_mappings, id * 8, signedLittleEndianField(8))), 0, signedLittleEndianField(8))

@[!pub]
fn conc_mapping_plan_profile(id: int) -> int:
    if _conc_mapping_valid(id) == 0:
        return -1
    return decodeField(_conc_handle_from_word(decodeField(g_conc_mappings, id * 8, signedLittleEndianField(8))), 8, signedLittleEndianField(8))

@[!pub]
fn conc_mapping_plan_validate(id: int) -> int:
    if _conc_mapping_valid(id) == 0:
        return 0
    p := _conc_handle_from_word(decodeField(g_conc_mappings, id * 8, signedLittleEndianField(8)))
    return conc_target_profile_compatible(decodeField(p, 8, signedLittleEndianField(8)), decodeField(p, 0, signedLittleEndianField(8)))

@[!pub]
fn conc_mapping_plan_budget_ok(id: int) -> int:
    if _conc_mapping_valid(id) == 0:
        return 0
    p := _conc_handle_from_word(decodeField(g_conc_mappings, id * 8, signedLittleEndianField(8)))
    return conc_plan_budget_ok(decodeField(p, 0, signedLittleEndianField(8)))

@[!pub]
fn conc_mapping_plan_cert_ok(id: int) -> int:
    if _conc_mapping_valid(id) == 0:
        return 0
    p := _conc_handle_from_word(decodeField(g_conc_mappings, id * 8, signedLittleEndianField(8)))
    return conc_plan_cert_ok(decodeField(p, 0, signedLittleEndianField(8)))

@[!pub]
fn conc_mapping_plan_cert_prove(id: int, kind: int) -> int:
    if _conc_mapping_valid(id) == 0:
        return -1
    p := _conc_handle_from_word(decodeField(g_conc_mappings, id * 8, signedLittleEndianField(8)))
    return conc_plan_cert_prove(decodeField(p, 0, signedLittleEndianField(8)), kind)

@[!pub]
fn conc_mapping_plan_explain(id: int) -> string:
    if _conc_mapping_valid(id) == 0:
        return ""
    p := _conc_handle_from_word(decodeField(g_conc_mappings, id * 8, signedLittleEndianField(8)))
    plan := decodeField(p, 0, signedLittleEndianField(8))
    prof := decodeField(p, 8, signedLittleEndianField(8))
    out: mut = "mapping plan=" + _conc_num_str(plan)
    out = out + " profile=" + _conc_num_str(prof)
    out = out + " legal=" + _conc_num_str(conc_mapping_plan_validate(id))
    out = out + " budgets=" + _conc_num_str(conc_mapping_plan_budget_ok(id))
    out = out + " certs=" + _conc_num_str(conc_mapping_plan_cert_ok(id))
    out = out + " applied=" + _conc_num_str(conc_mapping_plan_applied(id))
    return out

@[!pub]
fn conc_mapping_plan_choose_slot(id: int, body: int) -> int:
    // Concrete mapping decision: TASK/PIPE prefer a THREAD slot; PAR prefers a
    // FIBER slot. Missing kinds make the mapping illegal instead of silently
    // falling back to another execution model.
    if _conc_mapping_valid(id) == 0:
        return -1
    p := _conc_handle_from_word(decodeField(g_conc_mappings, id * 8, signedLittleEndianField(8)))
    plan := decodeField(p, 0, signedLittleEndianField(8))
    prof := decodeField(p, 8, signedLittleEndianField(8))
    kind := conc_plan_body_kind(plan, body)
    if kind < 0:
        return -1
    first: mut = CONC_SLOT_FIBER
    second: mut = CONC_SLOT_THREAD
    if kind != CONC_BODY_DATA_PARALLEL:
        first = CONC_SLOT_THREAD
        second = CONC_SLOT_FIBER
    if _conc_profile_slot_max_for(prof, first) >= 0:
        return first
    if _conc_profile_slot_max_for(prof, second) >= 0:
        return second
    return -1

@[!pub]
fn conc_mapping_plan_choose_space(id: int, space_i: int) -> int:
    if _conc_mapping_valid(id) == 0:
        return -1
    p := _conc_handle_from_word(decodeField(g_conc_mappings, id * 8, signedLittleEndianField(8)))
    plan := decodeField(p, 0, signedLittleEndianField(8))
    prof := decodeField(p, 8, signedLittleEndianField(8))
    kind := conc_plan_space_kind(plan, space_i)
    if kind < 0:
        return -1
    if _conc_profile_space_cap_for(prof, kind) >= 0:
        return kind
    return -1

@[!pub]
fn conc_mapping_plan_apply(id: int) -> int:
    // Materialize the mapping decisions and reject any body/space that the
    // target profile cannot host.
    if _conc_mapping_valid(id) == 0:
        return 0
    p := _conc_handle_from_word(decodeField(g_conc_mappings, id * 8, signedLittleEndianField(8)))
    plan := decodeField(p, 0, signedLittleEndianField(8))
    n := conc_plan_body_count(plan)
    b: mut = 0
    loop:
        if b >= n:
            break
        if conc_mapping_plan_choose_slot(id, b) < 0:
            return 0
        b = b + 1
    nsp := conc_plan_space_count(plan)
    s: mut = 0
    loop:
        if s >= nsp:
            break
        if conc_mapping_plan_choose_space(id, s) < 0:
            return 0
        s = s + 1
    encodeField(p, 16, 1, littleEndianField(8))
    return 1

@[!pub]
fn conc_mapping_plan_applied(id: int) -> int:
    if _conc_mapping_valid(id) == 0:
        return 0
    return decodeField(_conc_handle_from_word(decodeField(g_conc_mappings, id * 8, signedLittleEndianField(8))), 16, signedLittleEndianField(8))

@[!pub]
fn conc_mapping_plan_export(id: int) -> string:
    if _conc_mapping_valid(id) == 0:
        return ""
    p := _conc_handle_from_word(decodeField(g_conc_mappings, id * 8, signedLittleEndianField(8)))
    return "mapping " + _conc_num_str(decodeField(p, 0, signedLittleEndianField(8))) + " " + _conc_num_str(decodeField(p, 8, signedLittleEndianField(8))) + "\n"

// ── Plan v2 records ──────────────────────────────────────────────────────
//
// Ranges, slots, transfers, budgets, certificates, stages, layouts, spaces,
// and physical transfers are fixed-capacity sidecar arrays. Add functions
// validate before writing; accessors return -1 for an invalid plan or index.

// Range rows bind a DATA_PARALLEL body to an index interval
// [start, start+count). The executor runs exactly that interval, not the
// body's full param count.
@[!pub]
fn conc_plan_add_range(plan: int, body: int, start: int, count: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if body < 0 || body >= decodeField(p, 0, signedLittleEndianField(8)):
        return -1
    if start < 0 || count <= 0:
        return -1
    n := decodeField(p, 104, signedLittleEndianField(8))
    if n >= 64:
        return -1
    base := _conc_handle_from_word(decodeField(p, 136, signedLittleEndianField(8)))
    off := n * 32
    encodeField(base, off, body, littleEndianField(8))
    encodeField(base, off + 8, start, littleEndianField(8))
    encodeField(base, off + 16, count, littleEndianField(8))
    encodeField(p, 104, n + 1, littleEndianField(8))
    return n

@[!pub]
fn conc_plan_range_count(plan: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    return decodeField(_conc_plan_at(plan), 104, signedLittleEndianField(8))

@[!pub]
fn conc_plan_range_body(plan: int, i: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if i < 0 || i >= decodeField(p, 104, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 136, signedLittleEndianField(8))), i * 32, signedLittleEndianField(8))

@[!pub]
fn conc_plan_range_start(plan: int, i: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if i < 0 || i >= decodeField(p, 104, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 136, signedLittleEndianField(8))), i * 32 + 8, signedLittleEndianField(8))

@[!pub]
fn conc_plan_range_len(plan: int, i: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if i < 0 || i >= decodeField(p, 104, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 136, signedLittleEndianField(8))), i * 32 + 16, signedLittleEndianField(8))

// Slot rows describe the logical execution hierarchy. A parent must refer to an
// earlier row, so the array is a forest in creation order.
@[!pub]
fn conc_plan_add_slot(plan: int, kind: int, parent: int, count: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    if kind != CONC_SLOT_THREAD && kind != CONC_SLOT_FIBER:
        return -1
    if count <= 0:
        return -1
    p := _conc_plan_at(plan)
    n := decodeField(p, 96, signedLittleEndianField(8))
    if parent < -1 || parent >= n:
        return -1
    if n >= 64:
        return -1
    base := _conc_handle_from_word(decodeField(p, 144, signedLittleEndianField(8)))
    off := n * 32
    encodeField(base, off, kind, littleEndianField(8))
    encodeField(base, off + 8, parent, littleEndianField(8))
    encodeField(base, off + 16, count, littleEndianField(8))
    encodeField(p, 96, n + 1, littleEndianField(8))
    return n

@[!pub]
fn conc_plan_slot_count(plan: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    return decodeField(_conc_plan_at(plan), 96, signedLittleEndianField(8))

@[!pub]
fn conc_plan_slot_kind(plan: int, i: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if i < 0 || i >= decodeField(p, 96, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 144, signedLittleEndianField(8))), i * 32, signedLittleEndianField(8))

@[!pub]
fn conc_plan_slot_parent(plan: int, i: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if i < 0 || i >= decodeField(p, 96, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 144, signedLittleEndianField(8))), i * 32 + 8, signedLittleEndianField(8))

@[!pub]
fn conc_plan_slot_len(plan: int, i: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if i < 0 || i >= decodeField(p, 96, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 144, signedLittleEndianField(8))), i * 32 + 16, signedLittleEndianField(8))

// Logical transfer rows move a body's result from src to dst. Physical space
// ids are added separately by conc_plan_add_xfer; this row stays
// target-neutral.
@[!pub]
fn conc_plan_add_transfer(plan: int, kind: int, src: int, dst: int, size: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    if kind < CONC_TRANSFER_MOVE || kind > CONC_TRANSFER_COPY:
        return -1
    p := _conc_plan_at(plan)
    if src < 0 || src >= decodeField(p, 0, signedLittleEndianField(8)):
        return -1
    if dst < 0 || dst >= decodeField(p, 0, signedLittleEndianField(8)):
        return -1
    if size <= 0:
        return -1
    n := decodeField(p, 112, signedLittleEndianField(8))
    if n >= 64:
        return -1
    base := _conc_handle_from_word(decodeField(p, 152, signedLittleEndianField(8)))
    off := n * 40
    encodeField(base, off, kind, littleEndianField(8))
    encodeField(base, off + 8, src, littleEndianField(8))
    encodeField(base, off + 16, dst, littleEndianField(8))
    encodeField(base, off + 24, size, littleEndianField(8))
    encodeField(base, off + 32, 0, littleEndianField(8))
    encodeField(p, 112, n + 1, littleEndianField(8))
    return n

@[!pub]
fn conc_plan_transfer_count(plan: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    return decodeField(_conc_plan_at(plan), 112, signedLittleEndianField(8))

@[!pub]
fn conc_plan_transfer_kind(plan: int, i: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if i < 0 || i >= decodeField(p, 112, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 152, signedLittleEndianField(8))), i * 40, signedLittleEndianField(8))

@[!pub]
fn conc_plan_transfer_src(plan: int, i: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if i < 0 || i >= decodeField(p, 112, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 152, signedLittleEndianField(8))), i * 40 + 8, signedLittleEndianField(8))

@[!pub]
fn conc_plan_transfer_dst(plan: int, i: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if i < 0 || i >= decodeField(p, 112, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 152, signedLittleEndianField(8))), i * 40 + 16, signedLittleEndianField(8))

@[!pub]
fn conc_plan_transfer_size(plan: int, i: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if i < 0 || i >= decodeField(p, 112, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 152, signedLittleEndianField(8))), i * 40 + 24, signedLittleEndianField(8))

@[!pub]
fn conc_plan_add_budget(plan: int, kind: int, bound: int, status: int) -> int:
    return _conc_plan_add_budget_body(plan, kind, bound, status, -1)

// Scoped budget row: body >= 0 makes the budget an execution obligation for
// that body; body == -1 keeps it global/advisory. The bound must be
// non-negative.
fn _conc_plan_add_budget_body(plan: int, kind: int, bound: int, status: int, body: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    if kind < CONC_BUDGET_PROGRESSIVE || kind > CONC_BUDGET_WAIT:
        return -1
    if bound < 0:
        return -1
    if status < CONC_STATUS_PROVED || status > CONC_STATUS_MEASURED:
        return -1
    p := _conc_plan_at(plan)
    if body < -1 || body >= decodeField(p, 0, signedLittleEndianField(8)):
        return -1
    n := decodeField(p, 120, signedLittleEndianField(8))
    if n >= 64:
        return -1
    base := _conc_handle_from_word(decodeField(p, 160, signedLittleEndianField(8)))
    off := n * 40
    encodeField(base, off, kind, littleEndianField(8))
    encodeField(base, off + 8, bound, littleEndianField(8))
    encodeField(base, off + 16, status, littleEndianField(8))
    encodeField(base, off + 24, 0, littleEndianField(8))
    encodeField(base, off + 32, body, littleEndianField(8))
    encodeField(p, 120, n + 1, littleEndianField(8))
    return n

@[!pub]
fn conc_plan_add_budget_body(plan: int, kind: int, bound: int, status: int, body: int) -> int:
    return _conc_plan_add_budget_body(plan, kind, bound, status, body)

@[!pub]
fn conc_plan_budget_body(plan: int, i: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if i < 0 || i >= decodeField(p, 120, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 160, signedLittleEndianField(8))), i * 40 + 32, signedLittleEndianField(8))

@[!pub]
fn conc_plan_budget_count(plan: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    return decodeField(_conc_plan_at(plan), 120, signedLittleEndianField(8))

@[!pub]
fn conc_plan_budget_kind(plan: int, i: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if i < 0 || i >= decodeField(p, 120, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 160, signedLittleEndianField(8))), i * 40, signedLittleEndianField(8))

@[!pub]
fn conc_plan_budget_bound(plan: int, i: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if i < 0 || i >= decodeField(p, 120, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 160, signedLittleEndianField(8))), i * 40 + 8, signedLittleEndianField(8))

@[!pub]
fn conc_plan_budget_status(plan: int, i: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if i < 0 || i >= decodeField(p, 120, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 160, signedLittleEndianField(8))), i * 40 + 16, signedLittleEndianField(8))

// Record an observed value and switch the row to MEASURED. This is evidence
// produced by an executor, not a proof.
@[!pub]
fn conc_plan_budget_measure(plan: int, i: int, value: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if i < 0 || i >= decodeField(p, 120, signedLittleEndianField(8)):
        return -1
    if value < 0:
        return -1
    base := _conc_handle_from_word(decodeField(p, 160, signedLittleEndianField(8)))
    encodeField(base, i * 40 + 24, value, littleEndianField(8))
    encodeField(base, i * 40 + 16, CONC_STATUS_MEASURED, littleEndianField(8))
    return 0

@[!pub]
fn conc_plan_budget_value(plan: int, i: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if i < 0 || i >= decodeField(p, 120, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 160, signedLittleEndianField(8))), i * 40 + 24, signedLittleEndianField(8))

// Certificate rows are appended with the caller-supplied status.
// conc_plan_cert_prove later re-derives known kinds and updates the matching
// row in place.
@[!pub]
fn conc_plan_add_cert(plan: int, kind: int, status: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    if kind < 0:
        return -1
    if status < CONC_STATUS_PROVED || status > CONC_STATUS_MEASURED:
        return -1
    p := _conc_plan_at(plan)
    n := decodeField(p, 128, signedLittleEndianField(8))
    if n >= 64:
        return -1
    base := _conc_handle_from_word(decodeField(p, 168, signedLittleEndianField(8)))
    off := n * 32
    encodeField(base, off, kind, littleEndianField(8))
    encodeField(base, off + 8, status, littleEndianField(8))
    encodeField(base, off + 16, 0, littleEndianField(8))
    encodeField(base, off + 24, 0, littleEndianField(8))
    encodeField(p, 128, n + 1, littleEndianField(8))
    return n

@[!pub]
fn conc_plan_cert_count(plan: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    return decodeField(_conc_plan_at(plan), 128, signedLittleEndianField(8))

@[!pub]
fn conc_plan_cert_kind(plan: int, i: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if i < 0 || i >= decodeField(p, 128, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 168, signedLittleEndianField(8))), i * 32, signedLittleEndianField(8))

@[!pub]
fn conc_plan_cert_status(plan: int, i: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if i < 0 || i >= decodeField(p, 128, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 168, signedLittleEndianField(8))), i * 32 + 8, signedLittleEndianField(8))

fn _conc_plan_cert_find(plan: int, kind: int) -> int:
    n := conc_plan_cert_count(plan)
    i: mut = 0
    loop:
        if i >= n:
            return -1
        if conc_plan_cert_kind(plan, i) == kind:
            return i
        i = i + 1
    return -1

@[!pub]
fn conc_plan_shared_mapping_supported() -> int:
    // Host shared mapping is implemented through conc_shared_map: descriptors
    // alias the source payload across spaces without copying.
    return 1

@[!pub]
fn conc_plan_cert_prove(plan: int, kind: int) -> int:
    // Re-derive a known certificate from the plan. Unknown/unimplemented
    // certificate kinds stay UNKNOWN; they are never silently accepted.
    if _conc_plan_valid(plan) == 0:
        return -1
    if kind < 0:
        return -1
    st: mut = CONC_STATUS_UNKNOWN
    if kind == CONC_CERT_ACYCLIC:
        if conc_plan_acyclic(plan) != 0:
            st = CONC_STATUS_PROVED
        else:
            st = CONC_STATUS_VIOLATED
    else:
        if kind == CONC_CERT_DETERMINISTIC:
            if conc_plan_deterministic(plan) != 0:
                st = CONC_STATUS_PROVED
            else:
                st = CONC_STATUS_VIOLATED
        else:
            if kind == CONC_CERT_BUDGET:
                if conc_plan_budget_ok(plan) != 0:
                    st = CONC_STATUS_PROVED
                else:
                    st = CONC_STATUS_VIOLATED
            else:
                if kind == CONC_CERT_TRANSFER:
                    if conc_plan_validate(plan) != 0 && conc_plan_xfer_bytes(plan) >= 0:
                        st = CONC_STATUS_PROVED
                    else:
                        st = CONC_STATUS_VIOLATED
                else:
                    // Shared mapping/equivalence are only provable when no
                    // aliasing shared map exists. A live conc_shared_map makes
                    // the plan conservatively UNKNOWN: the current host model
                    // has no equivalence proof for it.
                    if kind == CONC_CERT_SHARED_MAPPING || kind == CONC_CERT_EQUIVALENCE:
                        if g_conc_shared_maps == 0 && conc_plan_validate(plan) != 0:
                            st = CONC_STATUS_PROVED
                        else:
                            st = CONC_STATUS_UNKNOWN
    // Store the derived status back into the certificate table: update the
    // first row of the same kind, or append a new row when none exists.
    i := _conc_plan_cert_find(plan, kind)
    if i >= 0:
        p := _conc_plan_at(plan)
        encodeField(_conc_handle_from_word(decodeField(p, 168, signedLittleEndianField(8))), i * 32 + 8, st, littleEndianField(8))
        return i
    return conc_plan_add_cert(plan, kind, st)

@[!pub]
fn conc_plan_obligations_ok(plan: int) -> int:
    // Scoped budgets are execution obligations. Global budgets remain
    // advisory metadata. A scoped obligation passes only when its status is
    // PROVED or MEASURED and its structural bound is satisfied.
    if _conc_plan_valid(plan) == 0:
        return 0
    n := conc_plan_budget_count(plan)
    i: mut = 0
    loop:
        if i >= n:
            break
        body := conc_plan_budget_body(plan, i)
        if body >= 0:
            st := conc_plan_budget_status(plan, i)
            if st != CONC_STATUS_PROVED && st != CONC_STATUS_MEASURED:
                return 0
            kind := conc_plan_budget_kind(plan, i)
            bound := conc_plan_budget_bound(plan, i)
            if kind == CONC_BUDGET_COUNT:
                if bound < conc_plan_body_params(plan, body):
                    return 0
            else:
                if bound < 0:
                    return 0
        i = i + 1
    return 1

@[!pub]
fn conc_plan_explain_full(plan: int) -> string:
    out: mut = conc_plan_explain(plan)
    out = out + " budget_ok " + _conc_num_str(conc_plan_budget_ok(plan))
    out = out + " cert_ok " + _conc_num_str(conc_plan_cert_ok(plan))
    out = out + " deterministic " + _conc_num_str(conc_plan_deterministic(plan))
    out = out + " obligations " + _conc_num_str(conc_plan_obligations_ok(plan))
    nb := conc_plan_budget_count(plan)
    b: mut = 0
    loop:
        if b >= nb:
            break
        out = out + "\nbudget " + _conc_num_str(b)
        out = out + " kind " + _conc_num_str(conc_plan_budget_kind(plan, b))
        out = out + " bound " + _conc_num_str(conc_plan_budget_bound(plan, b))
        out = out + " status " + _conc_num_str(conc_plan_budget_status(plan, b))
        out = out + " value " + _conc_num_str(conc_plan_budget_value(plan, b))
        out = out + " body " + _conc_num_str(conc_plan_budget_body(plan, b))
        b = b + 1
    nc := conc_plan_cert_count(plan)
    c: mut = 0
    loop:
        if c >= nc:
            break
        out = out + "\ncert " + _conc_num_str(c)
        out = out + " kind " + _conc_num_str(conc_plan_cert_kind(plan, c))
        out = out + " status " + _conc_num_str(conc_plan_cert_status(plan, c))
        c = c + 1
    nx := conc_plan_xfer_count(plan)
    x: mut = 0
    loop:
        if x >= nx:
            break
        out = out + "\nxfer " + _conc_num_str(x)
        out = out + " kind " + _conc_num_str(conc_plan_xfer_kind(plan, x))
        out = out + " size " + _conc_num_str(conc_plan_xfer_size(plan, x))
        out = out + " src " + _conc_num_str(conc_plan_xfer_src_space(plan, x))
        out = out + " dst " + _conc_num_str(conc_plan_xfer_dst_space(plan, x))
        x = x + 1
    return out

// Declare one logical memory space. Capacity is a planning constraint; no
// runtime region is created until conc_plan_apply_spaces runs.
@[!pub]
fn conc_plan_add_space(plan: int, kind: int, capacity: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    if kind != CONC_SPACE_HOST && kind != CONC_SPACE_DEVICE && kind != CONC_SPACE_REMOTE:
        return -1
    if capacity <= 0:
        return -1
    p := _conc_plan_at(plan)
    n := decodeField(p, 224, signedLittleEndianField(8))
    if n >= CONC_MAX_SPACES:
        return -1
    base := _conc_handle_from_word(decodeField(p, 232, signedLittleEndianField(8)))
    off := n * 32
    encodeField(base, off, kind, littleEndianField(8))
    encodeField(base, off + 8, capacity, littleEndianField(8))
    encodeField(base, off + 16, 0, littleEndianField(8))
    encodeField(base, off + 24, 0, littleEndianField(8))
    encodeField(p, 224, n + 1, littleEndianField(8))
    return n

@[!pub]
fn conc_plan_space_count(plan: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    return decodeField(_conc_plan_at(plan), 224, signedLittleEndianField(8))

@[!pub]
fn conc_plan_space_kind(plan: int, i: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if i < 0 || i >= decodeField(p, 224, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 232, signedLittleEndianField(8))), i * 32, signedLittleEndianField(8))

@[!pub]
fn conc_plan_space_capacity(plan: int, i: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if i < 0 || i >= decodeField(p, 224, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 232, signedLittleEndianField(8))), i * 32 + 8, signedLittleEndianField(8))

// Physical transfer row: kind, src/dst bodies, byte count, and optional source
// and destination space ids. A space id of -1 means the transfer is not bound
// to a concrete space yet.
@[!pub]
fn conc_plan_add_xfer(plan: int, kind: int, src: int, dst: int, size: int, src_space: int, dst_space: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    if kind < CONC_TRANSFER_MOVE || kind > CONC_TRANSFER_COPY:
        return -1
    p := _conc_plan_at(plan)
    if src < 0 || src >= decodeField(p, 0, signedLittleEndianField(8)):
        return -1
    if dst < 0 || dst >= decodeField(p, 0, signedLittleEndianField(8)):
        return -1
    if size <= 0:
        return -1
    ns := decodeField(p, 224, signedLittleEndianField(8))
    if src_space < -1 || src_space >= ns:
        return -1
    if dst_space < -1 || dst_space >= ns:
        return -1
    n := decodeField(p, 240, signedLittleEndianField(8))
    if n >= 64:
        return -1
    base := _conc_handle_from_word(decodeField(p, 248, signedLittleEndianField(8)))
    off := n * 56
    encodeField(base, off, kind, littleEndianField(8))
    encodeField(base, off + 8, src, littleEndianField(8))
    encodeField(base, off + 16, dst, littleEndianField(8))
    encodeField(base, off + 24, size, littleEndianField(8))
    encodeField(base, off + 32, src_space, littleEndianField(8))
    encodeField(base, off + 40, dst_space, littleEndianField(8))
    encodeField(base, off + 48, 0, littleEndianField(8))
    encodeField(p, 240, n + 1, littleEndianField(8))
    return n

@[!pub]
fn conc_plan_xfer_count(plan: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    return decodeField(_conc_plan_at(plan), 240, signedLittleEndianField(8))

@[!pub]
fn conc_plan_xfer_kind(plan: int, i: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if i < 0 || i >= decodeField(p, 240, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 248, signedLittleEndianField(8))), i * 56, signedLittleEndianField(8))

@[!pub]
fn conc_plan_xfer_size(plan: int, i: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if i < 0 || i >= decodeField(p, 240, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 248, signedLittleEndianField(8))), i * 56 + 24, signedLittleEndianField(8))

@[!pub]
fn conc_plan_xfer_src_space(plan: int, i: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if i < 0 || i >= decodeField(p, 240, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 248, signedLittleEndianField(8))), i * 56 + 32, signedLittleEndianField(8))

@[!pub]
fn conc_plan_xfer_dst_space(plan: int, i: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if i < 0 || i >= decodeField(p, 240, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 248, signedLittleEndianField(8))), i * 56 + 40, signedLittleEndianField(8))

// Sum the declared transfer sizes. This is the planner's byte-cost estimate,
// not a measurement of actual physical movement.
@[!pub]
fn conc_plan_xfer_bytes(plan: int) -> int:
    n := conc_plan_xfer_count(plan)
    total: mut = 0
    i: mut = 0
    loop:
        if i >= n:
            break
        total = total + conc_plan_xfer_size(plan, i)
        i = i + 1
    return total

// Materialize the plan's spaces in declaration order. Runtime space ids must
// match plan ids exactly; a mismatch aborts, leaving any earlier spaces
// created.
@[!pub]
fn conc_plan_apply_spaces(plan: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    n := conc_plan_space_count(plan)
    if n < 0:
        return -1
    i: mut = 0
    loop:
        if i >= n:
            break
        kind := conc_plan_space_kind(plan, i)
        cap := conc_plan_space_capacity(plan, i)
        sid := conc_space_create(kind, cap)
        if sid != i:
            return -1
        i = i + 1
    return n

// A stage binds a PIPE body to optional input/output channels and a blocking
// policy. The body must already exist and take exactly one parameter.
@[!pub]
fn conc_plan_add_stage(plan: int, body: int, in_ch: int, out_ch: int, policy: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if body < 0 || body >= decodeField(p, 0, signedLittleEndianField(8)):
        return -1
    if conc_plan_body_kind(plan, body) != CONC_BODY_PIPELINE:
        return -1
    if conc_plan_body_params(plan, body) != 1:
        return -1
    nch := decodeField(p, 8, signedLittleEndianField(8))
    if in_ch < -1 || in_ch >= nch:
        return -1
    if out_ch < -1 || out_ch >= nch:
        return -1
    if policy != CONC_STAGE_BLOCKING && policy != CONC_STAGE_BOUNDED:
        return -1
    n := decodeField(p, 192, signedLittleEndianField(8))
    if n >= 64:
        return -1
    base := _conc_handle_from_word(decodeField(p, 200, signedLittleEndianField(8)))
    off := n * 32
    encodeField(base, off, body, littleEndianField(8))
    encodeField(base, off + 8, in_ch, littleEndianField(8))
    encodeField(base, off + 16, out_ch, littleEndianField(8))
    encodeField(base, off + 24, policy, littleEndianField(8))
    encodeField(p, 192, n + 1, littleEndianField(8))
    return n

@[!pub]
fn conc_plan_stage_count(plan: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    return decodeField(_conc_plan_at(plan), 192, signedLittleEndianField(8))

@[!pub]
fn conc_plan_stage_body(plan: int, i: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if i < 0 || i >= decodeField(p, 192, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 200, signedLittleEndianField(8))), i * 32, signedLittleEndianField(8))

@[!pub]
fn conc_plan_stage_in(plan: int, i: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if i < 0 || i >= decodeField(p, 192, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 200, signedLittleEndianField(8))), i * 32 + 8, signedLittleEndianField(8))

@[!pub]
fn conc_plan_stage_out(plan: int, i: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if i < 0 || i >= decodeField(p, 192, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 200, signedLittleEndianField(8))), i * 32 + 16, signedLittleEndianField(8))

@[!pub]
fn conc_plan_stage_policy(plan: int, i: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if i < 0 || i >= decodeField(p, 192, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 200, signedLittleEndianField(8))), i * 32 + 24, signedLittleEndianField(8))

// Layout rows must be appended with id == current count, so the plan's layout
// ids form a dense 0..n-1 sequence that conc_plan_apply_layouts can install.
@[!pub]
fn conc_plan_add_layout(plan: int, layout: int, size: int, hash: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    if layout < 0 || layout >= CONC_MAX_LAYOUTS || size <= 0:
        return -1
    p := _conc_plan_at(plan)
    n := decodeField(p, 208, signedLittleEndianField(8))
    if n >= 64:
        return -1
    if n != layout:
        return -1
    base := _conc_handle_from_word(decodeField(p, 216, signedLittleEndianField(8)))
    off := n * 32
    encodeField(base, off, layout, littleEndianField(8))
    encodeField(base, off + 8, size, littleEndianField(8))
    encodeField(base, off + 16, hash, littleEndianField(8))
    encodeField(base, off + 24, 0, littleEndianField(8))
    encodeField(p, 208, n + 1, littleEndianField(8))
    return n

@[!pub]
fn conc_plan_layout_count(plan: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    return decodeField(_conc_plan_at(plan), 208, signedLittleEndianField(8))

@[!pub]
fn conc_plan_layout_id(plan: int, i: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if i < 0 || i >= decodeField(p, 208, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 216, signedLittleEndianField(8))), i * 32, signedLittleEndianField(8))

@[!pub]
fn conc_plan_layout_size(plan: int, i: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if i < 0 || i >= decodeField(p, 208, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 216, signedLittleEndianField(8))), i * 32 + 8, signedLittleEndianField(8))

@[!pub]
fn conc_plan_layout_hash(plan: int, i: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if i < 0 || i >= decodeField(p, 208, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 216, signedLittleEndianField(8))), i * 32 + 16, signedLittleEndianField(8))

// Install the plan's layouts into the runtime layout table. Declaration order
// and ids must match; a mismatch aborts before the plan executes.
@[!pub]
fn conc_plan_apply_layouts(plan: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    n := conc_plan_layout_count(plan)
    i: mut = 0
    loop:
        if i >= n:
            break
        lid := conc_plan_layout_id(plan, i)
        sz := conc_plan_layout_size(plan, i)
        h := conc_plan_layout_hash(plan, i)
        if conc_layout_declare(lid, sz, h) != lid:
            return -1
        i = i + 1
    return n

@[!pub]
fn conc_plan_body_kind(plan: int, body: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if body < 0 || body >= decodeField(p, 0, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 48, signedLittleEndianField(8))), body * 32, signedLittleEndianField(8))

@[!pub]
fn conc_plan_body_entry(plan: int, body: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if body < 0 || body >= decodeField(p, 0, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 48, signedLittleEndianField(8))), body * 32 + 8, signedLittleEndianField(8))

@[!pub]
fn conc_plan_body_params(plan: int, body: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if body < 0 || body >= decodeField(p, 0, signedLittleEndianField(8)):
        return -1
    return decodeField(_conc_handle_from_word(decodeField(p, 48, signedLittleEndianField(8))), body * 32 + 16, signedLittleEndianField(8))

@[!pub]
fn conc_plan_channel_elemsize(plan: int, channel: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if channel < 0 || channel >= decodeField(p, 8, signedLittleEndianField(8)):
        return -1
    base := _conc_handle_from_word(decodeField(p, 56, signedLittleEndianField(8)))
    return decodeField(base, channel * 32, signedLittleEndianField(8))

@[!pub]
fn conc_plan_channel_cap(plan: int, channel: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if channel < 0 || channel >= decodeField(p, 8, signedLittleEndianField(8)):
        return -1
    base := _conc_handle_from_word(decodeField(p, 56, signedLittleEndianField(8)))
    return decodeField(base, channel * 32 + 8, signedLittleEndianField(8))

@[!pub]
fn conc_plan_edge_kind(plan: int, edge: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    p := _conc_plan_at(plan)
    if edge < 0 || edge >= decodeField(p, 16, signedLittleEndianField(8)):
        return -1
    base := _conc_handle_from_word(decodeField(p, 64, signedLittleEndianField(8)))
    return decodeField(base, edge * 32 + 16, signedLittleEndianField(8))

// Edge-kind rules: SEND/RECV must name an existing channel; SPAWN/JOIN must
// use -1. Unknown kinds are rejected.
fn _conc_plan_validate_edges(plan: int) -> int:
    p := _conc_plan_at(plan)
    n := decodeField(p, 16, signedLittleEndianField(8))
    chn := decodeField(p, 8, signedLittleEndianField(8))
    base := _conc_handle_from_word(decodeField(p, 64, signedLittleEndianField(8)))
    i: mut = 0
    loop:
        if i >= n:
            break
        kind := decodeField(base, i * 32 + 16, signedLittleEndianField(8))
        ch := decodeField(base, i * 32 + 24, signedLittleEndianField(8))
        if kind == CONC_EDGE_SEND || kind == CONC_EDGE_RECV:
            if ch < 0 || ch >= chn:
                return -1
        else:
            if kind == CONC_EDGE_SPAWN || kind == CONC_EDGE_JOIN:
                if ch != -1:
                    return -1
            else:
                return -1
        i = i + 1
    return 0

fn _conc_body_at(plan: int, idx: int) -> string:
    p := _conc_plan_at(plan)
    base := _conc_handle_from_word(decodeField(p, 48, signedLittleEndianField(8)))
    return _conc_ptr(_conc_addr(base) + idx * 32)

// ── Executors ─────────────────────────────────────────────────────────────
//
// Both executors consume the same plan's body list. Channel/edge descriptors
// are validated by the fixture but are not executed in CP-1. The host mapping
// is a single logical slot with a serial fallback for DATA_PARALLEL; lanes are a host-side
// index-domain mapping. Neither executor invents target capabilities.

// Host call table: one 8-byte word holding the current entry address. The host
// executor runs bodies serially on this thread, so the table is reused without
// a lock; concurrent mappings must not share this path.
fn _conc_call_ready() -> int:
    if _conc_is_null(g_conc_call_table) != 0:
        g_conc_call_table = _conc_global_alloc(8)
        if _conc_is_null(g_conc_call_table) != 0:
            return 0
    return 1

fn _conc_call0(entry: int) -> int:
    if entry <= 0:
        return -1
    if _conc_call_ready() == 0:
        return -1
    encodeField(g_conc_call_table, 0, entry, littleEndianField(8))
    return sched_call_0(_conc_addr(g_conc_call_table), 0)

fn _conc_call_str(entry: int, arg: string) -> int:
    if entry <= 0:
        return -1
    if _conc_call_ready() == 0:
        return -1
    encodeField(g_conc_call_table, 0, entry, littleEndianField(8))
    return sched_call_1(_conc_addr(g_conc_call_table), 0, _conc_addr(arg))

fn _conc_call_int(entry: int, arg: int) -> int:
    if entry <= 0:
        return -1
    if _conc_call_ready() == 0:
        return -1
    encodeField(g_conc_call_table, 0, entry, littleEndianField(8))
    return sched_call_1(_conc_addr(g_conc_call_table), 0, arg)

// Serial host executor. Bodies run in plan order; TASK/PIPELINE take zero or
// one string argument, and DATA_PARALLEL fans the same entry out over
// 0..params-1. The first non-zero body result aborts the run.
@[!pub]
fn conc_run_host(plan: int, arg: string) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    n := decodeField(_conc_plan_at(plan), 0, signedLittleEndianField(8))
    i: mut = 0
    loop:
        if i >= n:
            break
        b := _conc_body_at(plan, i)
        kind := decodeField(b, 0, signedLittleEndianField(8))
        entry := decodeField(b, 8, signedLittleEndianField(8))
        params := decodeField(b, 16, signedLittleEndianField(8))
        if kind == CONC_BODY_TASK || kind == CONC_BODY_PIPELINE:
            if params == 0:
                rc := _conc_call0(entry)
                if rc != 0:
                    return rc
            else:
                if params == 1:
                    rc := _conc_call_str(entry, arg)
                    if rc != 0:
                        return rc
                else:
                    return -1
        else:
            if kind == CONC_BODY_DATA_PARALLEL:
                j: mut = 0
                loop:
                    if j >= params:
                        break
                    rc := _conc_call_int(entry, j)
                    if rc != 0:
                        return rc
                    j = j + 1
            else:
                return -1
        i = i + 1
    return 0

// Execute exactly one body. The body kind selects the argument convention;
// unsupported parameter counts and kinds return -1.
@[!pub]
fn conc_run_body(plan: int, body: int, arg: string) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    n := decodeField(_conc_plan_at(plan), 0, signedLittleEndianField(8))
    if body < 0 || body >= n:
        return -1
    b := _conc_body_at(plan, body)
    kind := decodeField(b, 0, signedLittleEndianField(8))
    entry := decodeField(b, 8, signedLittleEndianField(8))
    params := decodeField(b, 16, signedLittleEndianField(8))
    if kind == CONC_BODY_TASK || kind == CONC_BODY_PIPELINE:
        if params == 0:
            return _conc_call0(entry)
        if params == 1:
            return _conc_call_str(entry, arg)
        return -1
    if kind == CONC_BODY_DATA_PARALLEL:
        j: mut = 0
        loop:
            if j >= params:
                break
            rc := _conc_call_int(entry, j)
            if rc != 0:
                return rc
            j = j + 1
        return 0
    return -1

// Like conc_run_body, but a one-parameter TASK/PIPELINE body receives the
// channel handle bound to param 0. An unbound or missing handle is an error.
@[!pub]
fn conc_run_body_bound(plan: int, body: int, channels: string) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    n := decodeField(_conc_plan_at(plan), 0, signedLittleEndianField(8))
    if body < 0 || body >= n:
        return -1
    if _conc_is_null(channels) != 0:
        return -1
    b := _conc_body_at(plan, body)
    kind := decodeField(b, 0, signedLittleEndianField(8))
    entry := decodeField(b, 8, signedLittleEndianField(8))
    params := decodeField(b, 16, signedLittleEndianField(8))
    if kind == CONC_BODY_TASK || kind == CONC_BODY_PIPELINE:
        if params == 0:
            return _conc_call0(entry)
        if params == 1:
            ch := conc_plan_param_channel(plan, body, 0)
            if ch < 0:
                return -1
            handle := _conc_handle_from_word(decodeField(channels, ch * 8, signedLittleEndianField(8)))
            if _conc_is_null(handle) != 0:
                return -1
            return _conc_call_str(entry, handle)
        return -1
    if kind == CONC_BODY_DATA_PARALLEL:
        j: mut = 0
        loop:
            if j >= params:
                break
            rc := _conc_call_int(entry, j)
            if rc != 0:
                return rc
            j = j + 1
        return 0
    return -1

// Index-domain lane executor: every body must be DATA_PARALLEL, and the same
// [start, end) interval is run on each body's entry. This is a mapping, not a
// second semantics; bodies still execute serially here.
@[!pub]
fn conc_run_lanes(plan: int, start: int, end: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return -1
    if start < 0:
        return -1
    if end < start:
        return -1
    n := decodeField(_conc_plan_at(plan), 0, signedLittleEndianField(8))
    i: mut = 0
    loop:
        if i >= n:
            break
        b := _conc_body_at(plan, i)
        kind := decodeField(b, 0, signedLittleEndianField(8))
        if kind != CONC_BODY_DATA_PARALLEL:
            return -1
        params := decodeField(b, 16, signedLittleEndianField(8))
        if end > params:
            return -1
        entry := decodeField(b, 8, signedLittleEndianField(8))
        j: mut = start
        loop:
            if j >= end:
                break
            rc := _conc_call_int(entry, j)
            if rc != 0:
                return rc
            j = j + 1
        i = i + 1
    return 0

@[!pub]
fn conc_plan_budget_ok(plan: int) -> int:
    // A budget is a pass only when every entry is proved or measured.
    // UNKNOWN/VIOLATED are visible failures, never silently accepted.
    if _conc_plan_valid(plan) == 0:
        return 0
    n := conc_plan_budget_count(plan)
    i: mut = 0
    loop:
        if i >= n:
            break
        st := conc_plan_budget_status(plan, i)
        if st != CONC_STATUS_PROVED && st != CONC_STATUS_MEASURED:
            return 0
        i = i + 1
    return 1

@[!pub]
fn conc_plan_cert_ok(plan: int) -> int:
    if _conc_plan_valid(plan) == 0:
        return 0
    n := conc_plan_cert_count(plan)
    i: mut = 0
    loop:
        if i >= n:
            break
        st := conc_plan_cert_status(plan, i)
        if st != CONC_STATUS_PROVED && st != CONC_STATUS_MEASURED:
            return 0
        i = i + 1
    return 1

@[!pub]
fn conc_plan_deterministic(plan: int) -> int:
    // SPSC with one producer and one consumer is deterministic. MPMC has no
    // global order, and a second SEND/RECV edge on one channel would make the
    // observable order mapping-dependent, so both are rejected.
    if _conc_plan_valid(plan) == 0:
        return 0
    p := _conc_plan_at(plan)
    nch := decodeField(p, 8, signedLittleEndianField(8))
    chbase := _conc_handle_from_word(decodeField(p, 56, signedLittleEndianField(8)))
    c: mut = 0
    loop:
        if c >= nch:
            break
        pc := decodeField(chbase, c * 32 + 16, signedLittleEndianField(8))
        if pc == CONC_PC_MPMC:
            return 0
        sends: mut = 0
        recvs: mut = 0
        ne := decodeField(p, 16, signedLittleEndianField(8))
        ebase := _conc_handle_from_word(decodeField(p, 64, signedLittleEndianField(8)))
        e: mut = 0
        loop:
            if e >= ne:
                break
            kind := decodeField(ebase, e * 32 + 16, signedLittleEndianField(8))
            ch := decodeField(ebase, e * 32 + 24, signedLittleEndianField(8))
            if ch == c:
                if kind == CONC_EDGE_SEND:
                    sends = sends + 1
                if kind == CONC_EDGE_RECV:
                    recvs = recvs + 1
            e = e + 1
        if sends > 1:
            return 0
        if recvs > 1:
            return 0
        c = c + 1
    return 1

@[!pub]
fn conc_run_range(plan: int, body: int, start: int, end: int, out: string) -> int:
    // Execute one PAR body over [start, end) and write entry(i) into out.
    // This is the host executor used by the v2 range record.
    if _conc_plan_valid(plan) == 0:
        return -1
    if body < 0 || body >= conc_plan_body_count(plan):
        return -1
    b := _conc_body_at(plan, body)
    if decodeField(b, 0, signedLittleEndianField(8)) != CONC_BODY_DATA_PARALLEL:
        return -1
    params := decodeField(b, 16, signedLittleEndianField(8))
    if start < 0 || end < start || end > params:
        return -1
    entry := decodeField(b, 8, signedLittleEndianField(8))
    j: mut = start
    loop:
        if j >= end:
            break
        rc := _conc_call_int(entry, j)
        encodeField(out, (j - start) * 8, rc, littleEndianField(8))
        j = j + 1
    // A scoped COUNT obligation on this body becomes a measured budget.
    nb := conc_plan_budget_count(plan)
    bi: mut = 0
    loop:
        if bi >= nb:
            break
        if conc_plan_budget_body(plan, bi) == body:
            if conc_plan_budget_kind(plan, bi) == CONC_BUDGET_COUNT:
                conc_plan_budget_measure(plan, bi, end - start)
        bi = bi + 1
    return 0

// ── Plan text loader (CP-2) ───────────────────────────────────────────────
//
// v1 format (whitespace separated):
//   v 1
//   entries <entry_table_size>
//   body <id> TASK|PAR <entry_index> <params>
//   channel <id> <elem_size> <cap> SPSC
//   edge <from> <to> SPAWN|SEND|JOIN|RECV <channel_id|-1>
//
// `entries` is a raw table: decodeField(entries, i * 8, signedLittleEndianField(8)) is body i's entry
// address. Unsupported or malformed input returns -1; the caller must not
// execute a partially loaded plan.

// Strict decimal token check: optional leading '-', then at least one digit.
// Returns 1 for a valid integer token and 0 otherwise.
fn _conc_int_token(t: string) -> int:
    n := strlen(t)
    if n <= 0:
        return 0
    i: mut = 0
    c: mut = get_char(t, 0)
    if c == "-":
        if n <= 1:
            return 0
        i = 1
    loop:
        if i >= n:
            return 1
        c = get_char(t, i)
        if strcmp(c, "0") < 0:
            return 0
        if strcmp(c, "9") > 0:
            return 0
        i = i + 1
    return 1

// Whitespace tokenizer over the shared parse cursor. Returns "" at end of
// input; the cursor is left on the terminating whitespace.
fn _conc_plan_next(text: string) -> string:
    n := strlen(text)
    p: mut = g_conc_plan_parse_pos
    loop:
        if p >= n:
            break
        c := get_char(text, p)
        if c == " " || c == "\n" || c == "\t" || c == "\r":
            p = p + 1
        else:
            break
    start := p
    loop:
        if p >= n:
            break
        c := get_char(text, p)
        if c == " " || c == "\n" || c == "\t" || c == "\r":
            break
        p = p + 1
    g_conc_plan_parse_pos = p
    if p <= start:
        return ""
    return substr(text, start, p - start)

fn _conc_plan_read_int(text: string) -> int:
    t := _conc_plan_next(text)
    if _conc_int_token(t) == 0:
        return -1
    return atoi(t)

// Dispatch one v2 keyword. Every record-producing branch consumes its operands
// in a fixed order and requires ids to match the current table length, so a
// plan text cannot skip or reorder records.
fn _conc_plan_v2_token(p: int, text: string, tok: string) -> int:
    if tok == "target":
        name := _conc_plan_next(text)
        slots := _conc_plan_read_int(text)
        memory := _conc_plan_read_int(text)
        if strlen(name) <= 0 || slots < 0 || memory < 0:
            return -1
        if conc_plan_set_target(p, name, slots, memory) != 0:
            return -1
        return 0
    if tok == "slot":
        id := _conc_plan_read_int(text)
        ks := _conc_plan_next(text)
        kind: mut = -1
        if ks == "THREAD":
            kind = CONC_SLOT_THREAD
        else:
            if ks == "FIBER":
                kind = CONC_SLOT_FIBER
        parent := _conc_plan_read_int(text)
        count := _conc_plan_read_int(text)
        if id < 0 || kind < 0 || parent < -1 || count <= 0:
            return -1
        if id != conc_plan_slot_count(p):
            return -1
        if conc_plan_add_slot(p, kind, parent, count) != id:
            return -1
        return 0
    if tok == "range":
        body := _conc_plan_read_int(text)
        start := _conc_plan_read_int(text)
        count := _conc_plan_read_int(text)
        if conc_plan_add_range(p, body, start, count) < 0:
            return -1
        return 0
    if tok == "layout":
        id := _conc_plan_read_int(text)
        size := _conc_plan_read_int(text)
        hash := _conc_plan_read_int(text)
        if conc_plan_add_layout(p, id, size, hash) < 0:
            return -1
        return 0
    if tok == "space":
        id := _conc_plan_read_int(text)
        ks := _conc_plan_next(text)
        kind: mut = -1
        if ks == "HOST":
            kind = CONC_SPACE_HOST
        else:
            if ks == "DEVICE":
                kind = CONC_SPACE_DEVICE
            else:
                if ks == "REMOTE":
                    kind = CONC_SPACE_REMOTE
        cap := _conc_plan_read_int(text)
        if id < 0 || kind < 0 || cap <= 0:
            return -1
        if conc_plan_add_space(p, kind, cap) != id:
            return -1
        return 0
    if tok == "xfer":
        id := _conc_plan_read_int(text)
        ks := _conc_plan_next(text)
        kind: mut = -1
        if ks == "MOVE":
            kind = CONC_TRANSFER_MOVE
        else:
            if ks == "LOAN":
                kind = CONC_TRANSFER_LOAN
            else:
                if ks == "SPLIT":
                    kind = CONC_TRANSFER_SPLIT
                else:
                    if ks == "FILL":
                        kind = CONC_TRANSFER_FILL
                    else:
                        if ks == "COPY":
                            kind = CONC_TRANSFER_COPY
        src := _conc_plan_read_int(text)
        dst := _conc_plan_read_int(text)
        size := _conc_plan_read_int(text)
        ss := _conc_plan_read_int(text)
        ds := _conc_plan_read_int(text)
        if id < 0 || kind < 0:
            return -1
        if conc_plan_add_xfer(p, kind, src, dst, size, ss, ds) != id:
            return -1
        return 0
    if tok == "stage":
        id := _conc_plan_read_int(text)
        body := _conc_plan_read_int(text)
        in_ch := _conc_plan_read_int(text)
        out_ch := _conc_plan_read_int(text)
        ps := _conc_plan_next(text)
        policy: mut = -1
        if ps == "BLOCKING":
            policy = CONC_STAGE_BLOCKING
        else:
            if ps == "BOUNDED":
                policy = CONC_STAGE_BOUNDED
        if id < 0 || policy < 0:
            return -1
        if id != conc_plan_stage_count(p):
            return -1
        if conc_plan_add_stage(p, body, in_ch, out_ch, policy) != id:
            return -1
        return 0
    if tok == "transfer":
        id := _conc_plan_read_int(text)
        ks := _conc_plan_next(text)
        kind: mut = -1
        if ks == "MOVE":
            kind = CONC_TRANSFER_MOVE
        else:
            if ks == "LOAN":
                kind = CONC_TRANSFER_LOAN
            else:
                if ks == "SPLIT":
                    kind = CONC_TRANSFER_SPLIT
                else:
                    if ks == "FILL":
                        kind = CONC_TRANSFER_FILL
                    else:
                        if ks == "COPY":
                            kind = CONC_TRANSFER_COPY
        src := _conc_plan_read_int(text)
        dst := _conc_plan_read_int(text)
        size := _conc_plan_read_int(text)
        if id < 0 || kind < 0:
            return -1
        if id != conc_plan_transfer_count(p):
            return -1
        if conc_plan_add_transfer(p, kind, src, dst, size) != id:
            return -1
        return 0
    if tok == "budget":
        id := _conc_plan_read_int(text)
        ks := _conc_plan_next(text)
        kind: mut = -1
        if ks == "PROGRESSIVE":
            kind = CONC_BUDGET_PROGRESSIVE
        else:
            if ks == "COUNT":
                kind = CONC_BUDGET_COUNT
            else:
                if ks == "WAIT":
                    kind = CONC_BUDGET_WAIT
        bound := _conc_plan_read_int(text)
        ss := _conc_plan_next(text)
        status: mut = -1
        if ss == "PROVED":
            status = CONC_STATUS_PROVED
        else:
            if ss == "UNKNOWN":
                status = CONC_STATUS_UNKNOWN
            else:
                if ss == "VIOLATED":
                    status = CONC_STATUS_VIOLATED
                else:
                    if ss == "MEASURED":
                        status = CONC_STATUS_MEASURED
        if id < 0 || kind < 0 || status < 0:
            return -1
        if id != conc_plan_budget_count(p):
            return -1
        if conc_plan_add_budget(p, kind, bound, status) != id:
            return -1
        return 0
    if tok == "obligation":
        id := _conc_plan_read_int(text)
        ks := _conc_plan_next(text)
        kind: mut = -1
        if ks == "PROGRESSIVE":
            kind = CONC_BUDGET_PROGRESSIVE
        else:
            if ks == "COUNT":
                kind = CONC_BUDGET_COUNT
            else:
                if ks == "WAIT":
                    kind = CONC_BUDGET_WAIT
        bound := _conc_plan_read_int(text)
        ss := _conc_plan_next(text)
        status: mut = -1
        if ss == "PROVED":
            status = CONC_STATUS_PROVED
        else:
            if ss == "UNKNOWN":
                status = CONC_STATUS_UNKNOWN
            else:
                if ss == "VIOLATED":
                    status = CONC_STATUS_VIOLATED
                else:
                    if ss == "MEASURED":
                        status = CONC_STATUS_MEASURED
        body := _conc_plan_read_int(text)
        if id < 0 || kind < 0 || status < 0 || body < 0:
            return -1
        if id != conc_plan_budget_count(p):
            return -1
        if conc_plan_add_budget_body(p, kind, bound, status, body) != id:
            return -1
        return 0
    if tok == "cert":
        id := _conc_plan_read_int(text)
        kind := _conc_plan_read_int(text)
        ss := _conc_plan_next(text)
        status: mut = -1
        if ss == "PROVED":
            status = CONC_STATUS_PROVED
        else:
            if ss == "UNKNOWN":
                status = CONC_STATUS_UNKNOWN
            else:
                if ss == "VIOLATED":
                    status = CONC_STATUS_VIOLATED
                else:
                    if ss == "MEASURED":
                        status = CONC_STATUS_MEASURED
        if id < 0 || kind < 0 || status < 0:
            return -1
        if id != conc_plan_cert_count(p):
            return -1
        if conc_plan_add_cert(p, kind, status) != id:
            return -1
        return 0
    return -1

// Load a v1/v2 plan text. Body entry addresses come from the `entries` table.
// The loader is single-plan-at-a-time because the tokenizer cursor is global.
// Any malformed token returns -1; a partially built plan remains in the plan
// table and must not be executed.
@[!pub]
fn conc_plan_load(text: string, entries: string) -> int:
    g_conc_plan_parse_pos = 0
    if _conc_plan_next(text) != "v":
        return -1
    ver := _conc_plan_read_int(text)
    if ver != 1 && ver != 2:
        return -1
    if _conc_plan_next(text) != "entries":
        return -1
    ec := _conc_plan_read_int(text)
    if ec <= 0:
        return -1
    if ec > CONC_MAX_ENTRIES:
        return -1
    if strlen(entries) + 1 < ec * 8:
        return -1
    p := conc_plan_new()
    if p < 0:
        return -1
    loop:
        tok := _conc_plan_next(text)
        if strlen(tok) == 0:
            break
        if tok == "body":
            id := _conc_plan_read_int(text)
            ks := _conc_plan_next(text)
            kind: mut = -1
            if ks == "TASK":
                kind = CONC_BODY_TASK
            else:
                if ks == "PAR":
                    kind = CONC_BODY_DATA_PARALLEL
                else:
                    if ks == "PIPE":
                        kind = CONC_BODY_PIPELINE
            if kind < 0:
                return -1
            ei := _conc_plan_read_int(text)
            params := _conc_plan_read_int(text)
            if id < 0 || ei < 0 || params < 0:
                return -1
            if id >= CONC_MAX_BODIES:
                return -1
            if params > CONC_MAX_PARAMS:
                return -1
            if ei >= ec:
                return -1
            if id != conc_plan_body_count(p):
                return -1
            entry := decodeField(entries, ei * 8, signedLittleEndianField(8))
            if entry <= 0:
                return -1
            if conc_plan_add_body(p, kind, entry, params) != id:
                return -1
        else:
            if tok == "channel":
                id := _conc_plan_read_int(text)
                elem := _conc_plan_read_int(text)
                cap := _conc_plan_read_int(text)
                pc := _conc_plan_next(text)
                if id < 0 || elem <= 0:
                    return -1
                if id >= CONC_MAX_CHANNELS:
                    return -1
                pcv: mut = -1
                if pc == "SPSC":
                    if cap <= 0:
                        return -1
                    pcv = CONC_PC_SPSC
                else:
                    if pc == "MPMC":
                        if cap < 0:
                            return -1
                        pcv = CONC_PC_MPMC
                    else:
                        return -1
                if ver == 1 && pcv != CONC_PC_SPSC:
                    return -1
                if id != conc_plan_channel_count(p):
                    return -1
                if conc_plan_add_channel(p, elem, cap, pcv) != id:
                    return -1
            else:
                if tok == "bind":
                    body := _conc_plan_read_int(text)
                    param := _conc_plan_read_int(text)
                    channel := _conc_plan_read_int(text)
                    if conc_plan_bind_param(p, body, param, channel) < 0:
                        return -1
                else:
                    if tok == "edge":
                        from_body := _conc_plan_read_int(text)
                        to_body := _conc_plan_read_int(text)
                        ks := _conc_plan_next(text)
                        kind: mut = -1
                        if ks == "SPAWN":
                            kind = CONC_EDGE_SPAWN
                        else:
                            if ks == "SEND":
                                kind = CONC_EDGE_SEND
                            else:
                                if ks == "JOIN":
                                    kind = CONC_EDGE_JOIN
                                else:
                                    if ks == "RECV":
                                        kind = CONC_EDGE_RECV
                        if kind < 0:
                            return -1
                        ct := _conc_plan_next(text)
                        if _conc_int_token(ct) == 0:
                            return -1
                        ch := atoi(ct)
                        if conc_plan_edge_count(p) >= CONC_MAX_EDGES:
                            return -1
                        if conc_plan_add_edge_ch(p, from_body, to_body, kind, ch) < 0:
                            return -1
                    else:
                        if ver != 2:
                            return -1
                        if _conc_plan_v2_token(p, text, tok) != 0:
                            return -1
    if _conc_plan_validate_edges(p) != 0:
        return -1
    encodeField(_conc_plan_at(p), 80, ver, littleEndianField(8))
    return p

// Measure the plan's total declared transfer bytes into one budget row. The
// value is the same structural estimate as conc_plan_xfer_bytes.
@[!pub]
fn conc_plan_measure_xfers(plan: int, i: int) -> int:
    bytes := conc_plan_xfer_bytes(plan)
    if bytes < 0:
        return -1
    if conc_plan_budget_measure(plan, i, bytes) != 0:
        return -1
    return bytes

// M0 strict: conc constants are private; public accessors below keep the
// cross-module API while the values stay single-sourced.

@[!pub]
fn concBodyTask() -> int:
    return CONC_BODY_TASK

@[!pub]
fn concBodyDataParallel() -> int:
    return CONC_BODY_DATA_PARALLEL

@[!pub]
fn concBodyPipeline() -> int:
    return CONC_BODY_PIPELINE

@[!pub]
fn concEdgeSpawn() -> int:
    return CONC_EDGE_SPAWN

@[!pub]
fn concEdgeSend() -> int:
    return CONC_EDGE_SEND

@[!pub]
fn concEdgeJoin() -> int:
    return CONC_EDGE_JOIN

@[!pub]
fn concEdgeRecv() -> int:
    return CONC_EDGE_RECV

@[!pub]
fn concPcSpsc() -> int:
    return CONC_PC_SPSC

@[!pub]
fn concPcMpmc() -> int:
    return CONC_PC_MPMC

@[!pub]
fn concSlotThread() -> int:
    return CONC_SLOT_THREAD

@[!pub]
fn concSlotFiber() -> int:
    return CONC_SLOT_FIBER

@[!pub]
fn concTransferMove() -> int:
    return CONC_TRANSFER_MOVE

@[!pub]
fn concTransferLoan() -> int:
    return CONC_TRANSFER_LOAN

@[!pub]
fn concTransferSplit() -> int:
    return CONC_TRANSFER_SPLIT

@[!pub]
fn concTransferFill() -> int:
    return CONC_TRANSFER_FILL

@[!pub]
fn concTransferCopy() -> int:
    return CONC_TRANSFER_COPY

@[!pub]
fn concStageBlocking() -> int:
    return CONC_STAGE_BLOCKING

@[!pub]
fn concStageBounded() -> int:
    return CONC_STAGE_BOUNDED

@[!pub]
fn concBudgetProgressive() -> int:
    return CONC_BUDGET_PROGRESSIVE

@[!pub]
fn concBudgetCount() -> int:
    return CONC_BUDGET_COUNT

@[!pub]
fn concBudgetWait() -> int:
    return CONC_BUDGET_WAIT

@[!pub]
fn concCertAcyclic() -> int:
    return CONC_CERT_ACYCLIC

@[!pub]
fn concCertDeterministic() -> int:
    return CONC_CERT_DETERMINISTIC

@[!pub]
fn concCertBudget() -> int:
    return CONC_CERT_BUDGET

@[!pub]
fn concCertTransfer() -> int:
    return CONC_CERT_TRANSFER

@[!pub]
fn concCertSharedMapping() -> int:
    return CONC_CERT_SHARED_MAPPING

@[!pub]
fn concCertEquivalence() -> int:
    return CONC_CERT_EQUIVALENCE

@[!pub]
fn concStatusProved() -> int:
    return CONC_STATUS_PROVED

@[!pub]
fn concStatusUnknown() -> int:
    return CONC_STATUS_UNKNOWN

@[!pub]
fn concStatusViolated() -> int:
    return CONC_STATUS_VIOLATED

@[!pub]
fn concStatusMeasured() -> int:
    return CONC_STATUS_MEASURED

@[!pub]
fn concOk() -> int:
    return CONC_OK

@[!pub]
fn concErrInvalid() -> int:
    return CONC_ERR_INVALID

@[!pub]
fn concErrFull() -> int:
    return CONC_ERR_FULL

@[!pub]
fn concErrEmpty() -> int:
    return CONC_ERR_EMPTY

@[!pub]
fn concErrNomem() -> int:
    return CONC_ERR_NOMEM

@[!pub]
fn concSpaceHost() -> int:
    return CONC_SPACE_HOST

@[!pub]
fn concSpaceDevice() -> int:
    return CONC_SPACE_DEVICE

@[!pub]
fn concSpaceRemote() -> int:
    return CONC_SPACE_REMOTE
