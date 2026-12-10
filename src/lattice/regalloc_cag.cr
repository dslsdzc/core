// === regalloc_cag.cr ===
// Context-aware greedy register assignment (CAG), shared by the compiler
// register allocator and runtime-stub register assignment.
//
// The definition is docs/maintainer/design/regalloc-cache-mapping.md section 5.
// The algorithm is First Fit over live intervals with a cost-aware eviction
// rule:
//
//   spill_cost(e) = region_depth(e) * use_count(e) * (store_cost + load_cost)
//   remat_cost(e) = cost of regenerating e
//   evict_cost(e) = min(spill_cost(e), remat_cost(e))
//
// A new entry with no free register evicts the cheapest coexisting entry when
// eviction is enabled. The new entry itself is the eviction target when it is
// not cheaper than the others, which is the interval-order First Fit case.
//
// Calls are cache invalidation boundaries. At a call, every live entry in a
// caller-saved register is evicted; callee-saved entries stay. A pinned entry
// in a caller-saved register across a call is a constraint violation.
//
// The allocator owns its state. It has no register names and no encoding
// knowledge. A target supplies physical register numbers and a class per
// register.

CAG_REG_CALLEE : int = 0
CAG_REG_CALLER : int = 1

CAG_OK : int = 0
CAG_ERR_PIN_DISAGREE : int = -1
CAG_ERR_PIN_NOT_IN_FILE : int = -2
CAG_ERR_PIN_CONFLICT : int = -3
CAG_ERR_CALL_CLOBBER : int = -4

type CagAllocator = <
    count: int
    reg_count: int
    cap: int
    live_ids: string
    live_count: string
    pin_ids: string
    pin_count: string
    start: string
    end: string
    pin: string
    uses: string
    depth: string
    remat: string
    store: string
    load: string
    regs: string
    reg_class: string
    calls: string
    call_count: int
    assign: string
    spill: string
    remat_flag: string
    call_evicted: string
    order: string
    spill_count: int
    allow_evict: int
    error: int
    pin_bad: int
    retry_mode: int
>

fn cag_new(count: int, reg_count: int) -> CagAllocator:
    cap: mut = count
    if cap < 1:
        cap = 1
    rcap: mut = reg_count
    if rcap < 1:
        rcap = 1
    lcap: mut = cap * 2
    a := <
        count: count
        reg_count: reg_count
        cap: cap
        live_ids: alloc(rcap * lcap * 8)
        live_count: alloc(rcap * 8)
        pin_ids: alloc(rcap * cap * 8)
        pin_count: alloc(rcap * 8)
        start: alloc(cap * 8)
        end: alloc(cap * 8)
        pin: alloc(cap * 8)
        uses: alloc(cap * 8)
        depth: alloc(cap * 8)
        remat: alloc(cap * 8)
        store: alloc(cap * 8)
        load: alloc(cap * 8)
        regs: alloc(rcap * 8)
        reg_class: alloc(rcap * 8)
        calls: alloc(cap * 8)
        call_count: 0
        assign: alloc(cap * 8)
        spill: alloc(cap * 8)
        remat_flag: alloc(cap * 8)
        call_evicted: alloc(cap * 8)
        order: alloc(cap * 8)
        spill_count: 0
        allow_evict: 0
        error: CAG_OK
        pin_bad: 0
        retry_mode: 0
    >
    i: mut = 0
    loop:
        if i >= cap:
            break
        encodeField(a.start, i * 8, -1, littleEndianField(8))
        encodeField(a.end, i * 8, -1, littleEndianField(8))
        encodeField(a.pin, i * 8, -1, littleEndianField(8))
        // Default context: one use, depth 0, no rematerialisation, unit
        // store/load costs. Depth 0 makes the spill cost 0, so an entry is
        // evicted only when the caller supplies a positive depth.
        encodeField(a.uses, i * 8, 1, littleEndianField(8))
        encodeField(a.depth, i * 8, 0, littleEndianField(8))
        encodeField(a.remat, i * 8, -1, littleEndianField(8))
        encodeField(a.store, i * 8, 1, littleEndianField(8))
        encodeField(a.load, i * 8, 1, littleEndianField(8))
        encodeField(a.assign, i * 8, -1, littleEndianField(8))
        encodeField(a.spill, i * 8, -1, littleEndianField(8))
        encodeField(a.remat_flag, i * 8, 0, littleEndianField(8))
        encodeField(a.call_evicted, i * 8, 0, littleEndianField(8))
        encodeField(a.order, i * 8, i, littleEndianField(8))
        encodeField(a.calls, i * 8, -1, littleEndianField(8))
        i = i + 1
    k: mut = 0
    loop:
        if k >= rcap:
            break
        encodeField(a.regs, k * 8, -1, littleEndianField(8))
        encodeField(a.reg_class, k * 8, CAG_REG_CALLEE, littleEndianField(8))
        encodeField(a.live_count, k * 8, 0, littleEndianField(8))
        encodeField(a.pin_count, k * 8, 0, littleEndianField(8))
        k = k + 1
    return a

impl CagAllocator:
    fn cand(&mut this, id: int, start: int, end: int):
        if id < 0 || id >= this.count:
            return
        encodeField(this.start, id * 8, start, littleEndianField(8))
        encodeField(this.end, id * 8, end, littleEndianField(8))

    fn reg(&mut this, k: int, phys: int, cls: int):
        if k < 0 || k >= this.reg_count:
            return
        encodeField(this.regs, k * 8, phys, littleEndianField(8))
        encodeField(this.reg_class, k * 8, cls, littleEndianField(8))

    fn context(&mut this, id: int, uses: int, depth: int, remat_cost: int, store_cost: int, load_cost: int):
        if id < 0 || id >= this.count:
            return
        encodeField(this.uses, id * 8, uses, littleEndianField(8))
        encodeField(this.depth, id * 8, depth, littleEndianField(8))
        encodeField(this.remat, id * 8, remat_cost, littleEndianField(8))
        encodeField(this.store, id * 8, store_cost, littleEndianField(8))
        encodeField(this.load, id * 8, load_cost, littleEndianField(8))

    fn pin_entry(&mut this, id: int, phys: int):
        if id < 0 || id >= this.count:
            return
        old := decodeField(this.pin, id * 8, signedLittleEndianField(8))
        if old >= 0 && old != phys:
            this.pin_bad = 1
        encodeField(this.pin, id * 8, phys, littleEndianField(8))

    fn call_at(&mut this, at: int):
        if this.call_count >= this.count:
            return
        encodeField(this.calls, this.call_count * 8, at, littleEndianField(8))
        this.call_count = this.call_count + 1

    fn allow_eviction(&mut this, on: int):
        this.allow_evict = on

    fn assigned(&this, id: int) -> int:
        if id < 0 || id >= this.count:
            return -1
        return decodeField(this.assign, id * 8, signedLittleEndianField(8))

    fn spilled(&this, id: int) -> int:
        if id < 0 || id >= this.count:
            return -1
        return decodeField(this.spill, id * 8, signedLittleEndianField(8))

    fn rematted(&this, id: int) -> int:
        if id < 0 || id >= this.count:
            return 0
        return decodeField(this.remat_flag, id * 8, signedLittleEndianField(8))

    fn spills(&this) -> int:
        return this.spill_count

    fn error_code(&this) -> int:
        return this.error

    fn reg_index(&this, ph: int) -> int:
        k: mut = 0
        loop:
            if k >= this.reg_count:
                break
            if decodeField(this.regs, k * 8, signedLittleEndianField(8)) == ph:
                return k
            k = k + 1
        return -1

    fn list_reset(&mut this):
        k: mut = 0
        loop:
            if k >= this.reg_count:
                break
            encodeField(this.live_count, k * 8, 0, littleEndianField(8))
            encodeField(this.pin_count, k * 8, 0, littleEndianField(8))
            k = k + 1

    fn live_add(&mut this, k: int, id: int):
        if k < 0 || k >= this.reg_count || id < 0:
            return
        n := decodeField(this.live_count, k * 8, signedLittleEndianField(8))
        if n >= this.cap * 2:
            return
        encodeField(this.live_ids, (k * this.cap * 2 + n) * 8, id, littleEndianField(8))
        encodeField(this.live_count, k * 8, n + 1, littleEndianField(8))

    fn pin_rebuild(&mut this):
        k: mut = 0
        loop:
            if k >= this.reg_count:
                break
            encodeField(this.pin_count, k * 8, 0, littleEndianField(8))
            k = k + 1
        i: mut = 0
        loop:
            if i >= this.count:
                break
            ph := decodeField(this.pin, i * 8, signedLittleEndianField(8))
            if ph >= 0:
                k = this.reg_index(ph)
                if k >= 0:
                    n := decodeField(this.pin_count, k * 8, signedLittleEndianField(8))
                    if n < this.cap:
                        encodeField(this.pin_ids, (k * this.cap + n) * 8, i, littleEndianField(8))
                        encodeField(this.pin_count, k * 8, n + 1, littleEndianField(8))
            i = i + 1

    // Inclusive interval overlap. An entry with no start (start < 0) never
    // overlaps; callers treat those as not yet live.
    fn overlap(&this, a: int, b: int) -> int:
        sa := decodeField(this.start, a * 8, signedLittleEndianField(8))
        ea := decodeField(this.end, a * 8, signedLittleEndianField(8))
        sb := decodeField(this.start, b * 8, signedLittleEndianField(8))
        eb := decodeField(this.end, b * 8, signedLittleEndianField(8))
        if sa < 0 || sb < 0:
            return 0
        if sa <= eb && sb <= ea:
            return 1
        return 0

    fn location_taken_full(&this, id: int, ph: int) -> int:
        w: mut = 0
        loop:
            if w >= this.count:
                break
            if w != id && this.overlap(id, w) != 0:
                if decodeField(this.pin, w * 8, signedLittleEndianField(8)) == ph:
                    return 1
                if decodeField(this.assign, w * 8, signedLittleEndianField(8)) == ph:
                    return 1
            w = w + 1
        return 0

    // True when physical register ph is held by a coexisting entry. Pins count
    // before their entry is assigned.
    fn location_taken(&mut this, id: int, ph: int) -> int:
        if this.retry_mode != 0:
            return this.location_taken_full(id, ph)
        if id < 0 || id >= this.count:
            return 0
        k := this.reg_index(ph)
        if k < 0:
            return 0
        s := decodeField(this.start, id * 8, signedLittleEndianField(8))
        if s < 0:
            return 0

        // Pinned entries are candidates before their own start. Keep them in a
        // per-register list; entries whose interval already ended can never
        // collide with this or a later id, so compaction drops them.
        n: mut = decodeField(this.pin_count, k * 8, signedLittleEndianField(8))
        j: mut = 0
        p: mut = 0
        loop:
            if p >= n:
                break
            w := decodeField(this.pin_ids, (k * this.cap + p) * 8, signedLittleEndianField(8))
            if decodeField(this.pin, w * 8, signedLittleEndianField(8)) == ph:
                if w != id && this.overlap(id, w) != 0:
                    return 1
                if decodeField(this.end, w * 8, signedLittleEndianField(8)) >= s:
                    encodeField(this.pin_ids, (k * this.cap + j) * 8, w, littleEndianField(8))
                    j = j + 1
            p = p + 1
        encodeField(this.pin_count, k * 8, j, littleEndianField(8))

        n = decodeField(this.live_count, k * 8, signedLittleEndianField(8))
        j = 0
        p = 0
        loop:
            if p >= n:
                break
            w := decodeField(this.live_ids, (k * this.cap * 2 + p) * 8, signedLittleEndianField(8))
            if decodeField(this.assign, w * 8, signedLittleEndianField(8)) == ph:
                if w != id && this.overlap(id, w) != 0:
                    return 1
                if decodeField(this.end, w * 8, signedLittleEndianField(8)) >= s:
                    encodeField(this.live_ids, (k * this.cap * 2 + j) * 8, w, littleEndianField(8))
                    j = j + 1
            p = p + 1
        encodeField(this.live_count, k * 8, j, littleEndianField(8))
        return 0

    // First-fit register choice: return the first physical register whose live and
    // pinned entries do not overlap id, or -1 when none is free.
    fn pick(&mut this, id: int) -> int:
        k: mut = 0
        loop:
            if k >= this.reg_count:
                break
            ph := decodeField(this.regs, k * 8, signedLittleEndianField(8))
            if this.location_taken(id, ph) == 0:
                return ph
            k = k + 1
        return -1

    fn spill_cost(&this, id: int) -> int:
        uses := decodeField(this.uses, id * 8, signedLittleEndianField(8))
        d := decodeField(this.depth, id * 8, signedLittleEndianField(8))
        s := decodeField(this.store, id * 8, signedLittleEndianField(8))
        l := decodeField(this.load, id * 8, signedLittleEndianField(8))
        return d * uses * (s + l)

    // Eviction cost. A negative remat cost means the entry has no generation
    // method, so only the spill cost is available.
    fn cost(&this, id: int) -> int:
        sp := this.spill_cost(id)
        rc := decodeField(this.remat, id * 8, signedLittleEndianField(8))
        if rc >= 0 && rc < sp:
            return rc
        return sp

    // Remove id from its register. A generation method cheaper than the spill is
    // recorded as remat; otherwise the entry gets a home slot.
    fn evict(&mut this, id: int):
        encodeField(this.assign, id * 8, -1, littleEndianField(8))
        sp := this.spill_cost(id)
        rc := decodeField(this.remat, id * 8, signedLittleEndianField(8))
        if rc >= 0 && rc < sp:
            encodeField(this.remat_flag, id * 8, 1, littleEndianField(8))
            return
        encodeField(this.spill, id * 8, this.spill_count, littleEndianField(8))
        this.spill_count = this.spill_count + 1

    // Invalidate every live entry in a caller-saved register at a call. A pinned
    // entry cannot be evicted, so the constraint set is unsatisfiable.
    fn expire_calls(&mut this, at: int) -> int:
        w: mut = 0
        loop:
            if w >= this.count:
                break
            ph := decodeField(this.assign, w * 8, signedLittleEndianField(8))
            if ph >= 0:
                s := decodeField(this.start, w * 8, signedLittleEndianField(8))
                e := decodeField(this.end, w * 8, signedLittleEndianField(8))
                if s <= at && at <= e:
                    k := this.reg_index(ph)
                    if k >= 0 && decodeField(this.reg_class, k * 8, signedLittleEndianField(8)) == CAG_REG_CALLER:
                        if decodeField(this.pin, w * 8, signedLittleEndianField(8)) >= 0:
                            this.error = CAG_ERR_CALL_CLOBBER
                            return this.error
                        encodeField(this.call_evicted, w * 8, 1, littleEndianField(8))
                        this.evict(w)
            w = w + 1
        return CAG_OK

    // Scan order: by start position, then by id. An entry without a start sorts
    // after entries that have one.
    fn order_before(&this, a: int, b: int) -> int:
        sa := decodeField(this.start, a * 8, signedLittleEndianField(8))
        sb := decodeField(this.start, b * 8, signedLittleEndianField(8))
        if sa < 0:
            return 0
        if sb < 0:
            return 1
        if sa < sb:
            return 1
        if sa > sb:
            return 0
        if a < b:
            return 1
        return 0

    fn sort_order(&mut this):
        i: mut = 1
        loop:
            if i >= this.count:
                break
            key := decodeField(this.order, i * 8, signedLittleEndianField(8))
            j: mut = i - 1
            loop:
                if j < 0:
                    break
                cur := decodeField(this.order, j * 8, signedLittleEndianField(8))
                if this.order_before(key, cur) == 0:
                    break
                encodeField(this.order, (j + 1) * 8, cur, littleEndianField(8))
                j = j - 1
            encodeField(this.order, (j + 1) * 8, key, littleEndianField(8))
            i = i + 1

    fn sort_calls(&mut this):
        i: mut = 1
        loop:
            if i >= this.call_count:
                break
            key := decodeField(this.calls, i * 8, signedLittleEndianField(8))
            j: mut = i - 1
            loop:
                if j < 0:
                    break
                cur := decodeField(this.calls, j * 8, signedLittleEndianField(8))
                if cur <= key:
                    break
                encodeField(this.calls, (j + 1) * 8, cur, littleEndianField(8))
                j = j - 1
            encodeField(this.calls, (j + 1) * 8, key, littleEndianField(8))
            i = i + 1

    // Run the allocation. Resets prior results, validates pins, sorts intervals and
    // calls, then performs first-fit/eviction per interval with call invalidation.
    // A second pass retries spilled entries once. Returns CAG_OK or a CAG_ERR_*
    // code; results are read through assigned, spilled, and rematted.
    fn run(&mut this) -> int:
        this.spill_count = 0
        this.error = CAG_OK

        if this.pin_bad != 0:
            this.error = CAG_ERR_PIN_DISAGREE
            return this.error

        vi: mut = 0
        loop:
            if vi >= this.count:
                break
            encodeField(this.assign, vi * 8, -1, littleEndianField(8))
            encodeField(this.spill, vi * 8, -1, littleEndianField(8))
            encodeField(this.remat_flag, vi * 8, 0, littleEndianField(8))
            encodeField(this.call_evicted, vi * 8, 0, littleEndianField(8))
            encodeField(this.order, vi * 8, vi, littleEndianField(8))
            vi = vi + 1

        vi = 0
        loop:
            if vi >= this.count:
                break
            ph := decodeField(this.pin, vi * 8, signedLittleEndianField(8))
            if ph >= 0 && this.reg_index(ph) < 0:
                this.error = CAG_ERR_PIN_NOT_IN_FILE
                return this.error
            vi = vi + 1

        this.list_reset()
        this.pin_rebuild()
        this.sort_order()
        this.sort_calls()

        call_i: mut = 0
        oi: mut = 0
        loop:
            if oi >= this.count:
                break
            id := decodeField(this.order, oi * 8, signedLittleEndianField(8))
            s := decodeField(this.start, id * 8, signedLittleEndianField(8))
            if s >= 0:
                // Calls at or before this start invalidate caller-saved entries
                // that were live at the call.
                loop:
                    if call_i >= this.call_count:
                        break
                    at := decodeField(this.calls, call_i * 8, signedLittleEndianField(8))
                    if at > s:
                        break
                    if this.expire_calls(at) != CAG_OK:
                        return this.error
                    call_i = call_i + 1

                pin := decodeField(this.pin, id * 8, signedLittleEndianField(8))
                if pin >= 0:
                    if this.location_taken(id, pin) != 0:
                        this.error = CAG_ERR_PIN_CONFLICT
                        return this.error
                    encodeField(this.assign, id * 8, pin, littleEndianField(8))
                else:
                    got: mut = this.pick(id)
                    if got >= 0:
                        encodeField(this.assign, id * 8, got, littleEndianField(8))
                        this.live_add(this.reg_index(got), id)
                    else:
                        target: mut = id
                        if this.allow_evict != 0:
                            best: mut = this.cost(id)
                            w: mut = 0
                            loop:
                                if w >= this.count:
                                    break
                                if w != id && decodeField(this.assign, w * 8, signedLittleEndianField(8)) >= 0 && this.overlap(id, w) != 0:
                                    c := this.cost(w)
                                    if c < best:
                                        best = c
                                        target = w
                                w = w + 1
                        if target == id:
                            this.evict(id)
                        else:
                            this.evict(target)
                            got = this.pick(id)
                            if got >= 0:
                                encodeField(this.assign, id * 8, got, littleEndianField(8))
                                this.live_add(this.reg_index(got), id)
                            else:
                                this.evict(id)
            oi = oi + 1

        // Calls after the last start still invalidate entries that span them.
        loop:
            if call_i >= this.call_count:
                break
            at := decodeField(this.calls, call_i * 8, signedLittleEndianField(8))
            if this.expire_calls(at) != CAG_OK:
                return this.error
            call_i = call_i + 1

        // Second chance: retry spilled entries once after the scan. A later
        // eviction may have released a register. An evicted entry is spilled
        // for its whole interval, so the retry is valid whenever the new
        // holder's interval does not intersect it. Retry ids are visited in id
        // order, not start order, so this phase uses the full scan.
        this.retry_mode = 1
        w: mut = 0
        loop:
            if w >= this.count:
                break
            if decodeField(this.assign, w * 8, signedLittleEndianField(8)) < 0 && decodeField(this.spill, w * 8, signedLittleEndianField(8)) >= 0 && decodeField(this.call_evicted, w * 8, signedLittleEndianField(8)) == 0:
                got := this.pick(w)
                if got >= 0:
                    encodeField(this.assign, w * 8, got, littleEndianField(8))
                    encodeField(this.spill, w * 8, -1, littleEndianField(8))
                    this.live_add(this.reg_index(got), w)
            w = w + 1
        this.retry_mode = 0

        return this.error
