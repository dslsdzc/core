// scheduler.cr — cooperative fiber scheduler for `go` spawns
//
// Each `go node` is a Fiber with its own Arena. The scheduler round-robins
// through runnable fibers. Fibers yield cooperatively — no preemption.

import byteOps
import arena

// ── Legacy: dispatch table for .so extensions ──

// Legacy dispatch table entry point: allocate n 8-byte cells.
@[!pub]
fn sched_create(n: int) -> string:
    return alloc(n * 8)

// Store val in entry idx as eight bytes, least significant first.
@[!pub]
fn sched_set(entries: string, idx: int, val: int):
    p := idx * 8
    v: mut = val
    i: mut = 0
    loop:
        if i >= 8:
            break
        byteStore(entries, p + i, v % 256)
        v = v / 256
        i = i + 1

// Read entry idx as an unsigned little-endian 8-byte cell.
@[!pub]
fn sched_get(entries: string, idx: int) -> int:
    p := idx * 8
    r: mut = 0
    i: mut = 7
    loop:
        if i < 0:
            break
        b: mut = byteLoad(entries, p + i)
        if b < 0:
            b = b + 256
        r = r * 256 + b
        i = i - 1
    return r

// ── Fiber states ──
FIBER_FREE : int = 0
FIBER_RUNNABLE : int = 1
FIBER_WAITING : int = 2
FIBER_DONE : int = 3

// ── Fiber table (32 bytes each: fn_idx:8, arena:8, state:8, data:8) ──
g_fibers : string, mut
g_fiber_count : int, mut
g_fiber_cap : int, mut

// ── Run queue (ring buffer of fiber indices) ──
g_runq : string, mut
g_runq_head : int, mut
g_runq_tail : int, mut
g_runq_count : int, mut
g_runq_cap : int, mut

// ── Current executing fiber ──
g_cur_fiber : int, mut

// Allocate the fiber table and run queue, and clear the current fiber.
@[!pub]
fn fiber_init():
    g_fiber_cap = 64
    g_fibers = alloc(g_fiber_cap * 32)
    g_fiber_count = 0
    g_runq_cap = 64
    g_runq = alloc(g_runq_cap * 8)
    g_runq_head = 0
    g_runq_tail = 0
    g_runq_count = 0
    g_cur_fiber = -1

// Append fi to the run queue. When full, double the ring and linearize the
// existing entries in order.
@[!pub]
fn runq_push(fi: int):
    if g_runq_count >= g_runq_cap:
        nc := g_runq_cap * 2
        nb := alloc(nc * 8)
        ci: mut = 0
        pos: mut = g_runq_head
        loop:
            if ci >= g_runq_count:
                break
            encodeField(nb, ci * 8, decodeField(g_runq, pos * 8, signedLittleEndianField(8)), littleEndianField(8))
            pos = (pos + 1) % g_runq_cap
            ci = ci + 1
        g_runq = nb
        g_runq_head = 0
        g_runq_tail = g_runq_count
        g_runq_cap = nc
    encodeField(g_runq, g_runq_tail * 8, fi, littleEndianField(8))
    g_runq_tail = (g_runq_tail + 1) % g_runq_cap
    g_runq_count = g_runq_count + 1

// Remove and return the oldest queued fiber index; -1 when the queue is empty.
@[!pub]
fn runq_pop() -> int:
    if g_runq_count <= 0:
        return -1
    fi := decodeField(g_runq, g_runq_head * 8, signedLittleEndianField(8))
    g_runq_head = (g_runq_head + 1) % g_runq_cap
    g_runq_count = g_runq_count - 1
    return fi

// Reuse a free slot or append a new one, give the fiber a fresh arena, and
// enqueue it as runnable. Returns the fiber index.
@[!pub]
fn fiber_spawn(fn_idx: int) -> int:
    i: mut = 0
    loop:
        if i >= g_fiber_count:
            break
        if decodeField(g_fibers, i * 32 + 16, signedLittleEndianField(8)) == FIBER_FREE:
            encodeField(g_fibers, i * 32, fn_idx, littleEndianField(8))
            saved := arena_current_unchecked()
            aid := arena.arena_new()
            arena_set_current_unchecked(saved)
            encodeField(g_fibers, i * 32 + 8, aid, littleEndianField(8))
            encodeField(g_fibers, i * 32 + 16, FIBER_RUNNABLE, littleEndianField(8))
            runq_push(i)
            return i
        i = i + 1
    if g_fiber_count >= g_fiber_cap:
        nc := g_fiber_cap * 2
        nb := alloc(nc * 32)
        byteCopy(g_fibers, 0, nb, 0, g_fiber_cap * 32)
        g_fiber_cap = nc
        g_fibers = nb
    fi := g_fiber_count
    g_fiber_count = g_fiber_count + 1
    off := fi * 32
    encodeField(g_fibers, off, fn_idx, littleEndianField(8))
    saved := arena_current_unchecked()
    aid := arena.arena_new()
    arena_set_current_unchecked(saved)
    encodeField(g_fibers, off + 8, aid, littleEndianField(8))
    encodeField(g_fibers, off + 16, FIBER_RUNNABLE, littleEndianField(8))
    encodeField(g_fibers, off + 24, 0, littleEndianField(8))
    runq_push(fi)
    return fi

// Re-enqueue the current fiber only while it is still runnable.
@[!pub]
fn fiber_yield():
    if g_cur_fiber < 0:
        return
    off := g_cur_fiber * 32
    if decodeField(g_fibers, off + 16, signedLittleEndianField(8)) == FIBER_RUNNABLE:
        runq_push(g_cur_fiber)

// Mark the current fiber waiting and record its target id; it leaves the run
// queue until fiber_wake.
@[!pub]
fn fiber_wait(target: int):
    if g_cur_fiber < 0:
        return
    off := g_cur_fiber * 32
    encodeField(g_fibers, off + 16, FIBER_WAITING, littleEndianField(8))
    encodeField(g_fibers, off + 24, target, littleEndianField(8))

// Move a waiting fiber back to runnable and enqueue it.
@[!pub]
fn fiber_wake(fi: int):
    if fi < 0:
        return
    off := fi * 32
    if decodeField(g_fibers, off + 16, signedLittleEndianField(8)) == FIBER_WAITING:
        encodeField(g_fibers, off + 16, FIBER_RUNNABLE, littleEndianField(8))
        encodeField(g_fibers, off + 24, 0, littleEndianField(8))
        runq_push(fi)

// Reset the fiber's arena and mark the slot done. The slot is not returned to
// FIBER_FREE.
@[!pub]
fn fiber_done(fi: int):
    if fi < 0 || fi >= g_fiber_count:
        return
    off := fi * 32
    ai := decodeField(g_fibers, off + 8, signedLittleEndianField(8))
    if ai >= 0:
        arena.arena_reset(ai)
    encodeField(g_fibers, off + 16, FIBER_DONE, littleEndianField(8))

// Drain the run queue until empty, skipping entries that are no longer
// runnable.
@[!pub]
fn sched_run():
    loop:
        fi := runq_pop()
        if fi < 0:
            break
        g_cur_fiber = fi
        off := fi * 32
        if decodeField(g_fibers, off + 16, signedLittleEndianField(8)) != FIBER_RUNNABLE:
            next
        // Placeholder: fibers complete immediately in interpreter mode.
        // Native backend (corearch) will call the actual function pointer
        // stored at g_fibers[fi].fn_idx via the dispatch table.
        fiber_done(fi)
    g_cur_fiber = -1
