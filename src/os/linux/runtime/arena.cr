import byteOps
import io

// Arena memory model — per-subgraph bump allocator.
// Each subgraph (function/loop/for/unsafe) gets its own Arena.
// alloc() checks g_current_arena and uses the arena chunk when set.

// Arena metadata — dynamic arrays (no fixed limit, grows like g_df_nodes)
g_arena_cursors : string, mut     // int[] — bump cursor offset per arena
g_arena_sizes   : string, mut     // int[] — chunk capacity per arena
g_arena_parents : string, mut     // int[] — parent arena ID (for nesting restore)

g_arena_max_size : int, mut       // default chunk size per arena
g_arena_count : int, mut = 0      // total capacity (validation)
g_arena_cap : int, mut = 0        // metadata array capacity

// 0A per-M partition. Gs never migrate, so every arena operation for a G
// happens on its home M. Metadata arrays are preallocated; per-M free lists and
// high-water counters are owner-private.
//
// SLOTS_PER_M/SEGMENTS_PER_M must match the slot math compiled into the
// allocator blob (src/os/linux/runtime/alloc_body.cr: slot = m * 256 + count, 64 slots
// per 1MiB segment). A mismatch aliases two Ms onto the same slot: with
// SLOTS_PER_M = 1024 here, M1's slot 256 landed in M0's segment 4.
ARENA_PER_M : int = 1024
SLOTS_PER_M : int = 256
SEGMENTS_PER_M : int = 4

g_arena_m_count : int, mut = 1
// Dedicated arena for runtime/shared metadata (scheduler arrays, channel
// regions). It lives in the last M partition, which sched_init_n reserves by
// initializing n+1 partitions. Only shared_alloc touches it, and callers
// serialize on the conc lock, so no worker ever races another M's slot pools.
g_arena_shared_arena : int, mut = -1
g_arena_count_m : string, mut
g_arena_free_list_m : string, mut
g_slot_count_m : string, mut
g_slot_free_m : string, mut
g_segment_count_m : string, mut
// ── Internal: grow metadata arrays ──
// Shared arena state used by the runtime allocator and arena stdlib.
// These globals live with the arena library, not in the compiler implementation
// tree: user code cannot see them, while every arena function shares them.
g_current_arena : int, mut = -1
g_arena_pool_data : string, mut
g_arena_free_list : int, mut = -1

// Size-class sub-regions (spec: docs/superpowers/specs/2026-10-28-arena-size-classes.md).
// Each arena owns ARENA_CLASS_COUNT entries: 25 size classes plus the large-object
// path. base/cursor/limit are offsets inside the class chunk; -1 means "no chunk".
ARENA_CLASS_COUNT : int = 26

g_arena_slot_cursor : string, mut   // int[] — bytes carved from the current slot per arena
g_arena_slot : string, mut          // int[] — current slot id per arena
g_arena_static : string, mut        // int[] — 1 when the arena uses a static peak
g_arena_live : string, mut          // int[] — 1 while the arena id is allocated
g_arena_scalars : string, mut       // raw scalar cells shared with the stub
g_arena_scalars_ready : int, mut = 0 // 1 after the scalar buffer exists
g_arena_suspend : int, mut = 0     // 1 while arena metadata is being rebuilt
// V2.4 deployment switch: zero each slot's used prefix before returning it to
// the pool. Default off; set by arena_set_zero_on_reset or --arena-zero-on-reset.
g_arena_zero_on_reset : int, mut = 0
// One list of extents per arena. A row carries the block and its total size, so
// the block itself stores no metadata and there is no intrusive chain to walk.
type ArenaExtent = <
    block: string
    total: int
>
g_arena_extents : [[ArenaExtent]], mut = []
g_arena_slot_next : string, mut     // int[] — next slot in an arena chain
g_arena_slot_free : int, mut = -1
g_arena_slot_count : int, mut = 0
g_arena_pool_slots : int, mut = 0
// One element per pool segment, so the segment index is the element index. A
// segment base is a string (an mmap'd block), which is what the element type says.
g_segment_base : [string], mut = []
g_segment_count : int, mut = 0
g_arena_pool_limit : int, mut = 1073741824

@[!pub]
fn arena_pool_limit() -> int:
    return g_arena_pool_limit
g_segment_cap : int, mut = 0
g_slot_next_cap : int, mut = 0
g_class_base : string, mut          // int[] — class chunk absolute address, [arena * K + class]
g_class_cursor : string, mut        // int[] — class chunk used bytes
g_class_limit : string, mut         // int[] — class chunk capacity
g_class_sizes : string, mut         // int[] — 25 class sizes, 1.25x steps
g_class_lookup : string, mut        // int[] — aligned/16 -> class, 256 entries

// Allocation-failure witness. Written before the runtime trap; a core dump or a
// debugger can read these four values.
g_alloc_fail_request : int, mut = 0
g_alloc_fail_class : int, mut = -1
g_alloc_fail_cursor : int, mut = 0
g_alloc_fail_limit : int, mut = 0

// Home slot for the spilled class-index value in the runtime allocator stub.
g_alloc_home_idx : int, mut = 0

// Shared scalar cells. Both the allocator stub and the library see raw machine
// words; the getter uses load64 and the setter uses cell_store.
// Read a raw scalar cell. Only offsets 0 through 40 are valid; any other offset
// reads 0.
fn arena_scalar_get(off: int) -> int:
    // load64 keeps the access raw: cell_load converts the offset through the
    // big-int runtime, which can allocate and re-enter the arena.
    if off == 0:
        return decodeField(g_arena_scalars, 0, signedLittleEndianField(8))
    if off == 8:
        return decodeField(g_arena_scalars, 8, signedLittleEndianField(8))
    if off == 16:
        return decodeField(g_arena_scalars, 16, signedLittleEndianField(8))
    if off == 24:
        return decodeField(g_arena_scalars, 24, signedLittleEndianField(8))
    if off == 32:
        return decodeField(g_arena_scalars, 32, signedLittleEndianField(8))
    if off == 40:
        return decodeField(g_arena_scalars, 40, signedLittleEndianField(8))
    return 0

// Write a raw scalar cell. Unknown offsets are ignored.
fn arena_scalar_set(off: int, val: int):
    if off == 0:
        encodeField(g_arena_scalars, 0, val, littleEndianField(8))
        return
    if off == 8:
        encodeField(g_arena_scalars, 8, val, littleEndianField(8))
        return
    if off == 16:
        encodeField(g_arena_scalars, 16, val, littleEndianField(8))
        return
    if off == 24:
        encodeField(g_arena_scalars, 24, val, littleEndianField(8))
        return
    if off == 32:
        encodeField(g_arena_scalars, 32, val, littleEndianField(8))
        return
    if off == 40:
        encodeField(g_arena_scalars, 40, val, littleEndianField(8))
        return

// Keep the legacy current-arena global in sync for programs that read it
// directly (the test suite redeclares it to check activation).
fn arena_set_current(val: int):
    rt_set_current_arena(val)
    g_current_arena = val
    // The interpreter and the allocator blob read the current arena from the
    // raw scalar slot; keep it in lockstep with TLS and the legacy global.
    if g_arena_scalars_ready != 0:
        arena_scalar_set(0, val)

@[!pub]
fn arena_set_zero_on_reset(v: int):
    g_arena_zero_on_reset = v

// Zero the used prefix of each slot in ai's chain when zero-on-reset is
// enabled. The current slot uses the live cursor; older slots are treated as
// fully used 1 MiB segments.
fn _arena_zero_reset_slots(ai: int):
    if g_arena_zero_on_reset == 0:
        return
    slot: mut = decodeField(g_arena_slot, ai * 8, signedLittleEndianField(8))
    first: mut = 1
    loop:
        if slot < 0:
            return
        base := _arena_slot_base(slot)
        if _arena_word(base) != 0:
            used: mut = 1048576
            if first != 0:
                if decodeField(g_arena_static, ai * 8, signedLittleEndianField(8)) != 0:
                    used = decodeField(g_arena_cursors, ai * 8, signedLittleEndianField(8))
                else:
                    used = decodeField(g_arena_slot_cursor, ai * 8, signedLittleEndianField(8))
                if used < 0:
                    used = 0
                if used > 1048576:
                    used = 1048576
                first = 0
            if used > 0:
                _memzero(base, used)
        slot = decodeField(g_arena_slot_next, slot * 8, signedLittleEndianField(8))

// Compiler builtins: intercepted at the call site and lowered to raw cell
// load/store + g_current_arena. Calling these indirectly is not supported; the
// fallback bodies exist so the type checker resolves the names.
@[!pub]
fn arena_current_unchecked() -> int:
    return arena_scalar_get(0)

@[!pub]
fn arena_set_current_unchecked(v: int):
    arena_set_current(v)

// Grow every per-arena metadata array to at least needed entries, preserving
// existing contents and zeroing new cells. The current arena is saved and
// restored around the metadata allocation.
fn _grow_arena_meta(needed: int):
    if needed < g_arena_cap:
        return
    nc: mut = g_arena_cap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    saved_arena := arena_scalar_get(0)
    arena_set_current(-1)
    // cursors
    nb := alloc(nc * 8)
    zi: mut = 0
    loop:
        if zi >= nc * 8:
            break
        byteStore(nb, zi, 0)
        zi = zi + 1
    if g_arena_cap > 0:
        byteCopy(g_arena_cursors, 0, nb, 0, g_arena_cap * 8)
    g_arena_cursors = nb
    // sizes
    nb2 := alloc(nc * 8)
    zi = 0
    loop:
        if zi >= nc * 8:
            break
        byteStore(nb2, zi, 0)
        zi = zi + 1
    if g_arena_cap > 0:
        byteCopy(g_arena_sizes, 0, nb2, 0, g_arena_cap * 8)
    g_arena_sizes = nb2
    // parents
    nb3 := alloc(nc * 8)
    zi = 0
    loop:
        if zi >= nc * 8:
            break
        byteStore(nb3, zi, 0)
        zi = zi + 1
    if g_arena_cap > 0:
        byteCopy(g_arena_parents, 0, nb3, 0, g_arena_cap * 8)
    g_arena_parents = nb3
    // slot cursor
    nb4 := alloc(nc * 8)
    zi = 0
    loop:
        if zi >= nc * 8:
            break
        byteStore(nb4, zi, 0)
        zi = zi + 1
    if g_arena_cap > 0:
        byteCopy(g_arena_slot_cursor, 0, nb4, 0, g_arena_cap * 8)
    g_arena_slot_cursor = nb4
    // current slot id
    nb4b := alloc(nc * 8)
    zi = 0
    loop:
        if zi >= nc * 8:
            break
        byteStore(nb4b, zi, 0)
        zi = zi + 1
    if g_arena_cap > 0:
        byteCopy(g_arena_slot, 0, nb4b, 0, g_arena_cap * 8)
    g_arena_slot = nb4b
    // static peak flag
    nb4c := alloc(nc * 8)
    zi = 0
    loop:
        if zi >= nc * 8:
            break
        byteStore(nb4c, zi, 0)
        zi = zi + 1
    if g_arena_cap > 0:
        byteCopy(g_arena_static, 0, nb4c, 0, g_arena_cap * 8)
    g_arena_static = nb4c
    nb4c2 := alloc(nc * 8)
    zi = 0
    loop:
        if zi >= nc * 8:
            break
        byteStore(nb4c2, zi, 0)
        zi = zi + 1
    if g_arena_cap > 0:
        byteCopy(g_arena_live, 0, nb4c2, 0, g_arena_cap * 8)
    g_arena_live = nb4c2
    while sequenceCount(g_arena_extents) < nc:
        g_arena_extents = [...g_arena_extents, []]
    // class base / cursor / limit
    cn := nc * ARENA_CLASS_COUNT * 8
    nb5 := alloc(cn)
    zi = 0
    loop:
        if zi >= cn:
            break
        byteStore(nb5, zi, 0)
        zi = zi + 1
    if g_arena_cap > 0:
        byteCopy(g_class_base, 0, nb5, 0, g_arena_cap * ARENA_CLASS_COUNT * 8)
    g_class_base = nb5
    nb6 := alloc(cn)
    zi = 0
    loop:
        if zi >= cn:
            break
        byteStore(nb6, zi, 0)
        zi = zi + 1
    if g_arena_cap > 0:
        byteCopy(g_class_cursor, 0, nb6, 0, g_arena_cap * ARENA_CLASS_COUNT * 8)
    g_class_cursor = nb6
    nb7 := alloc(cn)
    zi = 0
    loop:
        if zi >= cn:
            break
        byteStore(nb7, zi, 0)
        zi = zi + 1
    if g_arena_cap > 0:
        byteCopy(g_class_limit, 0, nb7, 0, g_arena_cap * ARENA_CLASS_COUNT * 8)
    g_class_limit = nb7
    g_arena_cap = nc
    arena_set_current(saved_arena)

// ── Public API ──

// 0A: preallocate one metadata partition per M. Gs are pinned to their home
// M, so no two threads write the same arena/slot/free-list cell.
// Initialize the per-M metadata partitions and the size-class tables. m_count
// is clamped to at least 1; pool_size is a minimum for the whole pool;
// arena_size is accepted but slots are fixed at 1 MiB.
@[!pub]
fn arena_init_m(pool_size: int, arena_size: int, m_count: int):
    if m_count < 1:
        m_count = 1
    g_arena_suspend = 1
    if arena_size < 131072:
        arena_size = 131072
    prev: mut = -1
    if g_arena_scalars_ready != 0:
        prev = arena_scalar_get(0)
    arena_set_current(-1)
    g_arena_scalars_ready = 0
    g_arena_shared_arena = -1
    g_arena_scalars = alloc(64)
    g_arena_m_count = m_count
    total := m_count * ARENA_PER_M
    g_arena_cursors = alloc(total * 8)
    g_arena_sizes = alloc(total * 8)
    g_arena_parents = alloc(total * 8)
    g_arena_slot = alloc(total * 8)
    g_arena_slot_cursor = alloc(total * 8)
    g_arena_static = alloc(total * 8)
    g_arena_live = alloc(total * 8)
    g_class_base = alloc(total * ARENA_CLASS_COUNT * 8)
    g_class_cursor = alloc(total * ARENA_CLASS_COUNT * 8)
    g_class_limit = alloc(total * ARENA_CLASS_COUNT * 8)
    g_arena_slot_next = alloc(m_count * SLOTS_PER_M * 8)
    g_segment_base = emptyStrings(m_count * SEGMENTS_PER_M)
    g_arena_count_m = alloc(m_count * 8)
    g_arena_free_list_m = alloc(m_count * 8)
    g_slot_count_m = alloc(m_count * 8)
    g_slot_free_m = alloc(m_count * 8)
    g_segment_count_m = alloc(m_count * 8)

    i: mut = 0
    loop:
        if i >= total:
            break
        encodeField(g_arena_slot, i * 8, -1, littleEndianField(8))
        i = i + 1
    i = 0
    loop:
        if i >= m_count * SLOTS_PER_M:
            break
        encodeField(g_arena_slot_next, i * 8, -1, littleEndianField(8))
        i = i + 1
    i = 0
    loop:
        if i >= total * ARENA_CLASS_COUNT:
            break
        encodeField(g_class_base, i * 8, -1, littleEndianField(8))
        i = i + 1
    mi: mut = 0
    loop:
        if mi >= m_count:
            break
        encodeField(g_arena_count_m, mi * 8, 0, littleEndianField(8))
        encodeField(g_arena_free_list_m, mi * 8, -1, littleEndianField(8))
        encodeField(g_slot_count_m, mi * 8, 0, littleEndianField(8))
        encodeField(g_slot_free_m, mi * 8, -1, littleEndianField(8))
        seg := mi * SEGMENTS_PER_M
        encodeField(g_segment_count_m, mi * 8, seg, littleEndianField(8))
        p := syscall6(9, 0, 67108864, 3, 34, -1, 0)
        ps: mut = _arena_ptr(0)
        if p > 0:
            unsafe:
                ps = runtimeWordString(p)
        else:
            // syscall6 maps to 0 in the interpreter. Use the host heap there.
            ps = alloc(67108864)
        if _arena_word(ps) != 0:
            g_segment_base = replaceItem(g_segment_base, seg, ps)
            encodeField(g_segment_count_m, mi * 8, seg + 1, littleEndianField(8))
        mi = mi + 1

    g_arena_pool_limit = pool_size
    if g_arena_pool_limit > 0 && g_arena_pool_limit < 67108864:
        g_arena_pool_limit = 67108864
    arena_size = 1048576
    arena_scalar_set(8, arena_size)

    g_class_sizes = alloc(25 * 8)
    encodeField(g_class_sizes, 0, 16, littleEndianField(8))
    encodeField(g_class_sizes, 8, 20, littleEndianField(8))
    encodeField(g_class_sizes, 16, 25, littleEndianField(8))
    encodeField(g_class_sizes, 24, 31, littleEndianField(8))
    encodeField(g_class_sizes, 32, 39, littleEndianField(8))
    encodeField(g_class_sizes, 40, 49, littleEndianField(8))
    encodeField(g_class_sizes, 48, 61, littleEndianField(8))
    encodeField(g_class_sizes, 56, 76, littleEndianField(8))
    encodeField(g_class_sizes, 64, 95, littleEndianField(8))
    encodeField(g_class_sizes, 72, 119, littleEndianField(8))
    encodeField(g_class_sizes, 80, 149, littleEndianField(8))
    encodeField(g_class_sizes, 88, 186, littleEndianField(8))
    encodeField(g_class_sizes, 96, 232, littleEndianField(8))
    encodeField(g_class_sizes, 104, 290, littleEndianField(8))
    encodeField(g_class_sizes, 112, 362, littleEndianField(8))
    encodeField(g_class_sizes, 120, 452, littleEndianField(8))
    encodeField(g_class_sizes, 128, 565, littleEndianField(8))
    encodeField(g_class_sizes, 136, 706, littleEndianField(8))
    encodeField(g_class_sizes, 144, 882, littleEndianField(8))
    encodeField(g_class_sizes, 152, 1102, littleEndianField(8))
    encodeField(g_class_sizes, 160, 1377, littleEndianField(8))
    encodeField(g_class_sizes, 168, 1721, littleEndianField(8))
    encodeField(g_class_sizes, 176, 2151, littleEndianField(8))
    encodeField(g_class_sizes, 184, 2689, littleEndianField(8))
    encodeField(g_class_sizes, 192, 3361, littleEndianField(8))

    g_class_lookup = alloc(256 * 8)
    lb: mut = 0
    loop:
        if lb >= 256:
            break
        aligned_b := lb * 16
        lc: mut = -1
        lci: mut = 0
        loop:
            if lci >= 25:
                break
            if aligned_b <= decodeField(g_class_sizes, lci * 8, signedLittleEndianField(8)):
                lc = lci
                break
            lci = lci + 1
        if lc < 0:
            lc = 25
        encodeField(g_class_lookup, lb * 8, lc, littleEndianField(8))
        lb = lb + 1

    g_arena_cap = total
    g_arena_count = total
    g_arena_scalars_ready = 1
    g_arena_suspend = 0
    arena_set_current(prev)

@[!pub]
fn arena_init(pool_size: int, arena_size: int):
    arena_init_m(pool_size, arena_size, 1)

@[!pub]
fn arena_ensure_init():
    if g_arena_scalars_ready == 0:
        arena_init(0, 1048576)

// Shared metadata arena. arena_init_m(n+1) reserves the last partition for it;
// with a single partition it falls back to partition 0 (single-threaded use).
fn arena_shared_m() -> int:
    m: mut = g_arena_m_count - 1
    if m < 0:
        m = 0
    return m

// Create the shared metadata arena in the reserved partition if it does not
// exist yet, then restore the caller's partition and current arena.
@[!pub]
fn arena_shared_init():
    if g_arena_shared_arena >= 0:
        return
    saved_m := rt_m_idx()
    saved := rt_current_arena()
    rt_set_m_idx(arena_shared_m())
    rt_set_current_arena(-1)
    aid := arena_new()
    rt_set_current_arena(saved)
    rt_set_m_idx(saved_m)
    if aid >= 0:
        g_arena_shared_arena = aid

// Caller must serialize concurrent calls (the conc lock does). The temporary
// m_idx switch makes the allocator use the reserved partition's slot pools
// instead of the calling worker's.
@[!pub]
fn arena_shared_alloc(size: int) -> string:
    saved_m := rt_m_idx()
    saved := rt_current_arena()
    if g_arena_shared_arena < 0:
        rt_set_current_arena(-1)
        p0 := alloc(size)
        rt_set_current_arena(saved)
        return p0
    rt_set_m_idx(arena_shared_m())
    rt_set_current_arena(g_arena_shared_arena)
    p := alloc(size)
    rt_set_current_arena(saved)
    rt_set_m_idx(saved_m)
    return p

// Copy nbytes of cell data in 8-byte units; nbytes is expected to be a multiple
// of 8.
fn _arena_copy_cells(src: string, nbytes: int, dst: string):
    i: mut = 0
    loop:
        if i >= nbytes:
            break
        encodeField(dst, i, decodeField(src, i, signedLittleEndianField(8)), littleEndianField(8))
        i = i + 8

// Append one 64 MiB segment to partition m's pool, respecting the pool limit.
// Returns early when the partition already owns all of its segments or the
// mapping fails.
@[!pub]
fn arena_grow_pool_m(m: int):
    if m < 0:
        m = 0
    seg := decodeField(g_segment_count_m, m * 8, signedLittleEndianField(8))
    if seg >= (m + 1) * SEGMENTS_PER_M:
        return
    local_seg := seg - m * SEGMENTS_PER_M
    if g_arena_pool_limit > 0 && (local_seg + 1) * 67108864 > g_arena_pool_limit:
        printlnStr("arena: pool limit exceeded")
        return
    saved := arena_scalar_get(0)
    arena_set_current(-1)
    p := syscall6(9, 0, 67108864, 3, 34, -1, 0)
    ps: mut = _arena_ptr(0)
    if p > 0:
        unsafe:
            ps = runtimeWordString(p)
    else:
        // syscall6 maps to 0 in the interpreter. Use the host heap there.
        ps = alloc(67108864)
    if _arena_word(ps) == 0:
        arena_set_current(saved)
        return
    g_segment_base = replaceItem(g_segment_base, seg, ps)
    encodeField(g_segment_count_m, m * 8, seg + 1, littleEndianField(8))
    arena_set_current(saved)

@[!pub]
fn arena_grow_pool():
    arena_grow_pool_m(rt_m_idx())

// Allocate an arena id from partition m's free list or bump its local count.
// peak > 0 selects a static peak; otherwise the default chunk size applies.
// The new arena becomes current. Returns -1 when the partition or slot pool is
// exhausted.
@[!pub]
fn arena_new_sized(peak: int) -> int:
    if peak > arena_scalar_get(8):
        peak = 0
    m: mut = rt_m_idx()
    if m < 0:
        m = 0
    ai: mut = -1
    free := decodeField(g_arena_free_list_m, m * 8, signedLittleEndianField(8))
    if free >= 0:
        ai = free
        encodeField(g_arena_free_list_m, m * 8, decodeField(g_arena_parents, ai * 8, signedLittleEndianField(8)), littleEndianField(8))
    else:
        local := decodeField(g_arena_count_m, m * 8, signedLittleEndianField(8))
        if local >= ARENA_PER_M:
            return -1
        ai = m * ARENA_PER_M + local
        encodeField(g_arena_count_m, m * 8, local + 1, littleEndianField(8))

    encodeField(g_arena_cursors, ai * 8, 0, littleEndianField(8))
    if peak > 0:
        encodeField(g_arena_sizes, ai * 8, peak, littleEndianField(8))
        encodeField(g_arena_static, ai * 8, 1, littleEndianField(8))
    else:
        encodeField(g_arena_sizes, ai * 8, arena_scalar_get(8), littleEndianField(8))
        encodeField(g_arena_static, ai * 8, 0, littleEndianField(8))
    encodeField(g_arena_parents, ai * 8, -1, littleEndianField(8))
    encodeField(g_arena_live, ai * 8, 1, littleEndianField(8))

    sl := _arena_get_slot(ai, 0)
    if sl < 0:
        encodeField(g_arena_live, ai * 8, 0, littleEndianField(8))
        encodeField(g_arena_parents, ai * 8, decodeField(g_arena_free_list_m, m * 8, signedLittleEndianField(8)), littleEndianField(8))
        encodeField(g_arena_free_list_m, m * 8, ai, littleEndianField(8))
        return -1

    while sequenceCount(g_arena_extents) <= ai:
        g_arena_extents = [...g_arena_extents, []]
    g_arena_extents = replaceItem(g_arena_extents, ai, [])
    ci: mut = 0
    loop:
        if ci >= ARENA_CLASS_COUNT:
            break
        encodeField(g_class_base, (ai * ARENA_CLASS_COUNT + ci) * 8, -1, littleEndianField(8))
        encodeField(g_class_cursor, (ai * ARENA_CLASS_COUNT + ci) * 8, 0, littleEndianField(8))
        encodeField(g_class_limit, (ai * ARENA_CLASS_COUNT + ci) * 8, 0, littleEndianField(8))
        ci = ci + 1

    cur := arena_scalar_get(0)
    if cur >= 0:
        encodeField(g_arena_parents, ai * 8, cur, littleEndianField(8))
    arena_set_current(ai)
    return ai

@[!pub]
fn arena_new() -> int:
    return arena_new_sized(0)

// Return ai to its home partition's free lists: unmap large extents, release
// its slot chain, clear size-class metadata, and restore the parent arena as
// current. When zero-on-reset is enabled, used slot ranges are zeroed first.
@[!pub]
fn arena_reset(ai: int):
    if ai < 0 || ai >= g_arena_cap:
        return
    if decodeField(g_arena_live, ai * 8, signedLittleEndianField(8)) == 0:
        return
    m := ai / ARENA_PER_M
    encodeField(g_arena_live, ai * 8, 0, littleEndianField(8))
    g_arena_suspend = 1

    parent := decodeField(g_arena_parents, ai * 8, signedLittleEndianField(8))

    for extent in g_arena_extents[ai]:
        r1 := syscall3(11, extent.block, extent.total, 0)
    g_arena_extents = replaceItem(g_arena_extents, ai, [])

    _arena_zero_reset_slots(ai)

    sl: mut = decodeField(g_arena_slot, ai * 8, signedLittleEndianField(8))
    loop:
        if sl < 0:
            break
        nxt := decodeField(g_arena_slot_next, sl * 8, signedLittleEndianField(8))
        encodeField(g_arena_slot_next, sl * 8, decodeField(g_slot_free_m, m * 8, signedLittleEndianField(8)), littleEndianField(8))
        encodeField(g_slot_free_m, m * 8, sl, littleEndianField(8))
        sl = nxt
    // The chain walk is newest -> oldest and prepends each slot, so the
    // per-M head ends up at the oldest slot. Mirror that head in the legacy
    // global used by the interpreter/tests.
    g_arena_free_list = decodeField(g_slot_free_m, m * 8, signedLittleEndianField(8))
    encodeField(g_arena_slot, ai * 8, -1, littleEndianField(8))
    encodeField(g_arena_slot_cursor, ai * 8, 0, littleEndianField(8))
    ci: mut = 0
    loop:
        if ci >= ARENA_CLASS_COUNT:
            break
        encodeField(g_class_base, (ai * ARENA_CLASS_COUNT + ci) * 8, -1, littleEndianField(8))
        encodeField(g_class_cursor, (ai * ARENA_CLASS_COUNT + ci) * 8, 0, littleEndianField(8))
        encodeField(g_class_limit, (ai * ARENA_CLASS_COUNT + ci) * 8, 0, littleEndianField(8))
        ci = ci + 1

    encodeField(g_arena_parents, ai * 8, decodeField(g_arena_free_list_m, m * 8, signedLittleEndianField(8)), littleEndianField(8))
    encodeField(g_arena_free_list_m, m * 8, ai, littleEndianField(8))

    if parent >= 0:
        arena_set_current(parent)
    else:
        arena_set_current(-1)
    g_arena_suspend = 0

// Early clear (V2.1): reset the current slot's cursor, size-class metadata and
// dedicated large extents, but keep the arena id live and current. Older slots
// in the chain stay attached until the final arena_reset; the current slot is
// the hot path and is reused immediately.
@[!pub]
fn arena_clear(ai: int):
    if ai < 0 || ai >= g_arena_cap:
        return
    if decodeField(g_arena_live, ai * 8, signedLittleEndianField(8)) == 0:
        return
    g_arena_suspend = 1

    for extent in g_arena_extents[ai]:
        r1 := syscall3(11, extent.block, extent.total, 0)
    g_arena_extents = replaceItem(g_arena_extents, ai, [])

    encodeField(g_arena_cursors, ai * 8, 0, littleEndianField(8))
    encodeField(g_arena_slot_cursor, ai * 8, 0, littleEndianField(8))
    ci: mut = 0
    loop:
        if ci >= ARENA_CLASS_COUNT:
            break
        encodeField(g_class_base, (ai * ARENA_CLASS_COUNT + ci) * 8, -1, littleEndianField(8))
        encodeField(g_class_cursor, (ai * ARENA_CLASS_COUNT + ci) * 8, 0, littleEndianField(8))
        encodeField(g_class_limit, (ai * ARENA_CLASS_COUNT + ci) * 8, 0, littleEndianField(8))
        ci = ci + 1
    g_arena_suspend = 0

// ── Interpreter allocation path ──
// The ELF backend uses the precompiled raw blob. `corec run` interprets this
// Core function instead, so both paths share the arena metadata and the same
// class/slot rules. The interpreter's `alloc` builtin calls this function only
// while an arena is active; metadata and >1MiB extents go to the host heap.

// Convert a raw address to a string pointer without allocating.
fn _arena_ptr(v: int) -> string:
    p: mut = ""
    unsafe:
        p = runtimeWordString(v)
    return p

// Read the raw address of a string pointer.
fn _arena_word(s: string) -> int:
    v: mut = 0
    unsafe:
        v = runtimeStringWord(s)
    return v

// Compute the host address of a slot: segment base plus the slot's offset
// within the 64-slot segment. Returns the null pointer when the segment is
// missing.
// A list of `count` empty strings. A table that is filled by index needs its
// elements to exist; the sequence supplies them, so no byte capacity is tracked.
fn emptyStrings(count: int) -> [string]:
    built: [string], mut = []
    index: int, mut = 0
    while index < count:
        built = [...built, ""]
        index += 1
    return built

fn _arena_slot_base(slot: int) -> string:
    seg := g_segment_base[slot / 64]
    if _arena_word(seg) == 0:
        return _arena_ptr(0)
    return _arena_ptr(_arena_word(seg) + (slot % 64) * 1048576)

// _memzero fills nbytes at buf with zero. The interpreter executes this loop
// in compiled code (the per-node path is too slow for 1MiB slots); native
// code compiles the loop here.
fn _memzero(buf: string, nbytes: int):
    i: mut = 0
    loop:
        if i >= nbytes:
            break
        byteStore(buf, i, 0)
        i = i + 1

fn _arena_zero(p: string, n: int):
    _memzero(p, n)

// Take a slot from partition m's free list or append a new one to its slot
// count. The slot is pushed onto ai's chain and the slot cursor is reset.
// Returns -1 when the partition or segment limit is exhausted.
fn _arena_get_slot(ai: int, size: int) -> int:
    m: mut = rt_m_idx()
    if m < 0:
        m = 0
    sf := decodeField(g_slot_free_m, m * 8, signedLittleEndianField(8))
    slot: mut = -1
    if sf >= 0:
        slot = sf
        encodeField(g_slot_free_m, m * 8, decodeField(g_arena_slot_next, sf * 8, signedLittleEndianField(8)), littleEndianField(8))
    else:
        count := decodeField(g_slot_count_m, m * 8, signedLittleEndianField(8))
        if count >= SLOTS_PER_M:
            return -1
        slot = m * SLOTS_PER_M + count
        encodeField(g_slot_count_m, m * 8, count + 1, littleEndianField(8))
        seg := slot / 64
        if seg >= decodeField(g_segment_count_m, m * 8, signedLittleEndianField(8)):
            arena_grow_pool_m(m)
        if seg >= decodeField(g_segment_count_m, m * 8, signedLittleEndianField(8)):
            return -1
    old := decodeField(g_arena_slot, ai * 8, signedLittleEndianField(8))
    if old >= 0:
        encodeField(g_arena_slot_next, slot * 8, old, littleEndianField(8))
    else:
        encodeField(g_arena_slot_next, slot * 8, -1, littleEndianField(8))
    encodeField(g_arena_slot, ai * 8, slot, littleEndianField(8))
    encodeField(g_arena_slot_cursor, ai * 8, 0, littleEndianField(8))
    return slot

// Allocate a dedicated large extent with a 24-byte header: next extent, total
// bytes, and requested bytes. Returns a pointer past the header.
fn _arena_alloc_extent(size: int, aligned: int, ai: int) -> string:
    base := alloc(aligned + 16)
    if _arena_word(base) == 0:
        return _arena_ptr(0)
    total := aligned + 16
    g_arena_extents = replaceItem(g_arena_extents, ai, [...g_arena_extents[ai], <block: base, total: total>])
    return _arena_ptr(_arena_word(base) + 24)

// Interpreter allocation entry. Returns a pointer with an 8-byte size header,
// or the null pointer when no arena is active, metadata is suspended, or space
// is exhausted. Static arenas bump one cursor; dynamic arenas use size classes
// and fall back to dedicated extents above 1 MiB.
fn arena_alloc(size: int) -> string:
    if size < 0:
        return _arena_ptr(0)
    if size > 1099511627776:
        return _arena_ptr(0)
    if g_arena_suspend != 0 || g_arena_scalars_ready == 0:
        return _arena_ptr(0)
    if _arena_word(g_arena_scalars) == 0:
        return _arena_ptr(0)
    ai := arena_scalar_get(0)
    if ai < 0:
        return _arena_ptr(0)
    aligned := (size + 15) / 8 * 8
    slot: mut = decodeField(g_arena_slot, ai * 8, signedLittleEndianField(8))
    if slot < 0:
        return _arena_ptr(0)
    slot_base: mut = _arena_slot_base(slot)
    if _arena_word(slot_base) == 0:
        return _arena_ptr(0)
    if decodeField(g_arena_static, ai * 8, signedLittleEndianField(8)) != 0:
        cur := decodeField(g_arena_cursors, ai * 8, signedLittleEndianField(8))
        limit := decodeField(g_arena_sizes, ai * 8, signedLittleEndianField(8))
        if cur + aligned > limit:
            return _arena_ptr(0)
        encodeField(g_arena_cursors, ai * 8, cur + aligned, littleEndianField(8))
        p := _arena_ptr(_arena_word(slot_base) + cur)
        _arena_zero(p, aligned)
        encodeField(p, 0, size, littleEndianField(8))
        return _arena_ptr(_arena_word(p) + 8)

    if aligned > 1048576:
        return _arena_alloc_extent(size, aligned, ai)

    max_size := arena_scalar_get(8)
    // Select a size class for aligned bytes and carve from its chunk. When the
    // chunk is full, drop the base and retry; a new slot is taken when the
    // active slot lacks room.
    loop:
        lookup := aligned / 16
        cls: mut = 25
        if lookup <= 255:
            cls = decodeField(g_class_lookup, lookup * 8, signedLittleEndianField(8))
        idx := ai * 26 + cls
        base: mut = decodeField(g_class_base, idx * 8, signedLittleEndianField(8))
        if base < 0:
            if cls == 25:
                slot_cur := decodeField(g_arena_slot_cursor, ai * 8, signedLittleEndianField(8))
                if aligned > max_size - slot_cur:
                    slot = _arena_get_slot(ai, size)
                    if slot < 0:
                        return _arena_ptr(0)
                    slot_base = _arena_slot_base(slot)
                else:
                    base = _arena_word(slot_base) + slot_cur
                    encodeField(g_class_base, idx * 8, base, littleEndianField(8))
                    encodeField(g_class_limit, idx * 8, _arena_word(slot_base) + max_size, littleEndianField(8))
                    encodeField(g_class_cursor, idx * 8, 0, littleEndianField(8))
                    encodeField(g_arena_slot_cursor, ai * 8, max_size, littleEndianField(8))
            else:
                slot_cur := decodeField(g_arena_slot_cursor, ai * 8, signedLittleEndianField(8))
                newcur := slot_cur + 4096
                if newcur > max_size:
                    slot = _arena_get_slot(ai, size)
                    if slot < 0:
                        return _arena_ptr(0)
                    slot_base = _arena_slot_base(slot)
                else:
                    base = _arena_word(slot_base) + slot_cur
                    encodeField(g_arena_slot_cursor, ai * 8, newcur, littleEndianField(8))
                    encodeField(g_class_base, idx * 8, base, littleEndianField(8))
                    encodeField(g_class_limit, idx * 8, _arena_word(slot_base) + newcur, littleEndianField(8))
                    encodeField(g_class_cursor, idx * 8, 0, littleEndianField(8))
        base = decodeField(g_class_base, idx * 8, signedLittleEndianField(8))
        cur := decodeField(g_class_cursor, idx * 8, signedLittleEndianField(8))
        limit := decodeField(g_class_limit, idx * 8, signedLittleEndianField(8))
        if base >= 0 && cur + aligned <= limit - base:
            encodeField(g_class_cursor, idx * 8, cur + aligned, littleEndianField(8))
            p := _arena_ptr(base + cur)
            _arena_zero(p, aligned)
            encodeField(p, 0, size, littleEndianField(8))
            return _arena_ptr(_arena_word(p) + 8)
        if base >= 0:
            encodeField(g_class_base, idx * 8, -1, littleEndianField(8))

    return _arena_ptr(0)

// Return default_chunk_size minus the slot cursor for ai; an invalid arena id
// yields 0. This is slot-level headroom, not a guarantee that an allocation of
// that size succeeds.
@[!pub]
fn arena_avail(ai: int) -> int:
    if ai < 0 || ai >= g_arena_cap:
        return 0
    used := decodeField(g_arena_slot_cursor, ai * 8, signedLittleEndianField(8))
    return arena_scalar_get(8) - used
