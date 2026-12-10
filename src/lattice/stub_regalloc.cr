// === stub_regalloc.cr ===
// Register assignment for runtime stubs, expressed with the shared CAG
// allocator (src/lattice/regalloc_cag.cr).
//
// A stub is a straight-line instruction list. It is written with virtual
// registers and target positions, never with physical register names. The
// adapter builds one live interval per virtual register from the instruction
// list, then delegates the assignment to CagAllocator.
//
// Call sequence:
//
//   a := sr_new(instr_count, vreg_count, reg_count)
//   a.reg(k, phys) / a.op(i, op) / a.read(i, v) / a.write(i, v)
//   a.pin(i, v, phys)
//   rc := a.run()
//   a.assigned(v) / a.spilled(v) / a.spills()
//
// Pins are hard constraints. A pinned register is never given to a coexisting
// entry, and an unsatisfiable pin is an error rather than a silent spill.

SR_INSTR_MAX_READS : int = 4
SR_INSTR_MAX_WRITES : int = 2
SR_INSTR_MAX_PINS : int = 2

// The error values are literals, not aliases of CAG_ERR_*: the bootstrap build
// does not fold a constant initialised from another constant, so an alias would
// read as 0. The values must stay equal to CAG_ERR_*.
SR_OK : int = 0
SR_ERR_PIN_DISAGREE : int = -1
SR_ERR_PIN_NOT_IN_FILE : int = -2
SR_ERR_PIN_CONFLICT : int = -3

type StubAllocator = <
    cag: CagAllocator
    instr_count: int
    vreg_count: int
    reg_count: int
    ops: string
    reads: string
    read_n: string
    writes: string
    write_n: string
    pin_v: string
    pin_p: string
    pin_n: string
    regs: string
    v_start: string
    v_end: string
    v_pin: string
    assign: string
    spill: string
    spill_count: int
    error: int
>

fn sr_new(instr_count: int, vreg_count: int, reg_count: int) -> StubAllocator:
    icap: mut = instr_count
    if icap < 1:
        icap = 1
    vcap: mut = vreg_count
    if vcap < 1:
        vcap = 1
    rcap: mut = reg_count
    if rcap < 1:
        rcap = 1

    a := <
        cag: cag_new(vreg_count, reg_count)
        instr_count: instr_count
        vreg_count: vreg_count
        reg_count: reg_count
        ops: alloc(icap * 8)
        reads: alloc(icap * SR_INSTR_MAX_READS * 8)
        read_n: alloc(icap * 8)
        writes: alloc(icap * SR_INSTR_MAX_WRITES * 8)
        write_n: alloc(icap * 8)
        pin_v: alloc(icap * SR_INSTR_MAX_PINS * 8)
        pin_p: alloc(icap * SR_INSTR_MAX_PINS * 8)
        pin_n: alloc(icap * 8)
        regs: alloc(rcap * 8)
        v_start: alloc(vcap * 8)
        v_end: alloc(vcap * 8)
        v_pin: alloc(vcap * 8)
        assign: alloc(vcap * 8)
        spill: alloc(vcap * 8)
        spill_count: 0
        error: SR_OK
    >
    i: mut = 0
    loop:
        if i >= icap:
            break
        encodeField(a.ops, i * 8, 0, littleEndianField(8))
        encodeField(a.read_n, i * 8, 0, littleEndianField(8))
        encodeField(a.write_n, i * 8, 0, littleEndianField(8))
        encodeField(a.pin_n, i * 8, 0, littleEndianField(8))
        i = i + 1
    vi: mut = 0
    loop:
        if vi >= vcap:
            break
        encodeField(a.v_start, vi * 8, -1, littleEndianField(8))
        encodeField(a.v_end, vi * 8, -1, littleEndianField(8))
        encodeField(a.v_pin, vi * 8, -1, littleEndianField(8))
        encodeField(a.assign, vi * 8, -1, littleEndianField(8))
        encodeField(a.spill, vi * 8, -1, littleEndianField(8))
        vi = vi + 1
    k: mut = 0
    loop:
        if k >= rcap:
            break
        encodeField(a.regs, k * 8, -1, littleEndianField(8))
        k = k + 1
    return a

impl StubAllocator:
    fn reg(&mut this, k: int, phys: int):
        if k >= 0 && k < this.reg_count:
            encodeField(this.regs, k * 8, phys, littleEndianField(8))

    fn op(&mut this, i: int, op: int):
        if i >= 0 && i < this.instr_count:
            encodeField(this.ops, i * 8, op, littleEndianField(8))

    fn read(&mut this, i: int, v: int):
        if i < 0 || i >= this.instr_count:
            return
        n := decodeField(this.read_n, i * 8, signedLittleEndianField(8))
        if n >= SR_INSTR_MAX_READS:
            return
        encodeField(this.reads, (i * SR_INSTR_MAX_READS + n) * 8, v, littleEndianField(8))
        encodeField(this.read_n, i * 8, n + 1, littleEndianField(8))

    fn write(&mut this, i: int, v: int):
        if i < 0 || i >= this.instr_count:
            return
        n := decodeField(this.write_n, i * 8, signedLittleEndianField(8))
        if n >= SR_INSTR_MAX_WRITES:
            return
        encodeField(this.writes, (i * SR_INSTR_MAX_WRITES + n) * 8, v, littleEndianField(8))
        encodeField(this.write_n, i * 8, n + 1, littleEndianField(8))

    fn pin(&mut this, i: int, v: int, phys: int):
        if i < 0 || i >= this.instr_count:
            return
        n := decodeField(this.pin_n, i * 8, signedLittleEndianField(8))
        if n >= SR_INSTR_MAX_PINS:
            return
        encodeField(this.pin_v, (i * SR_INSTR_MAX_PINS + n) * 8, v, littleEndianField(8))
        encodeField(this.pin_p, (i * SR_INSTR_MAX_PINS + n) * 8, phys, littleEndianField(8))
        encodeField(this.pin_n, i * 8, n + 1, littleEndianField(8))

    fn assigned(&this, v: int) -> int:
        if v < 0 || v >= this.vreg_count:
            return -1
        return decodeField(this.assign, v * 8, signedLittleEndianField(8))

    fn spilled(&this, v: int) -> int:
        if v < 0 || v >= this.vreg_count:
            return -1
        return decodeField(this.spill, v * 8, signedLittleEndianField(8))

    fn spills(&this) -> int:
        return this.spill_count

    fn error_code(&this) -> int:
        return this.error

    // Extend the interval of v to instruction i. A read-only entry starts at its
    // first use; the encoder must define it before that instruction.
    fn touch(&mut this, v: int, i: int):
        if v < 0 || v >= this.vreg_count:
            return
        if decodeField(this.v_start, v * 8, signedLittleEndianField(8)) < 0:
            encodeField(this.v_start, v * 8, i, littleEndianField(8))
        encodeField(this.v_end, v * 8, i, littleEndianField(8))

    // Build live intervals from the instruction list, merge pins, and delegate to
    // CagAllocator. Reads and writes both extend an interval; a conflicting pin
    // returns SR_ERR_PIN_DISAGREE before allocation. On success, assign and spill
    // hold the per-vreg result and spill_count is the allocator total. Returns
    // SR_OK or an SR_ERR_*/CAG_ERR_* code.
    fn run(&mut this) -> int:
        this.spill_count = 0
        this.error = SR_OK
        this.cag = cag_new(this.vreg_count, this.reg_count)

        k: mut = 0
        loop:
            if k >= this.reg_count:
                break
            this.cag.reg(k, decodeField(this.regs, k * 8, signedLittleEndianField(8)), CAG_REG_CALLEE)
            k = k + 1

        vi: mut = 0
        loop:
            if vi >= this.vreg_count:
                break
            encodeField(this.v_start, vi * 8, -1, littleEndianField(8))
            encodeField(this.v_end, vi * 8, -1, littleEndianField(8))
            encodeField(this.v_pin, vi * 8, -1, littleEndianField(8))
            encodeField(this.assign, vi * 8, -1, littleEndianField(8))
            encodeField(this.spill, vi * 8, -1, littleEndianField(8))
            vi = vi + 1

        ii: mut = 0
        loop:
            if ii >= this.instr_count:
                break
            ri: mut = 0
            loop:
                if ri >= decodeField(this.read_n, ii * 8, signedLittleEndianField(8)):
                    break
                v := decodeField(this.reads, (ii * SR_INSTR_MAX_READS + ri) * 8, signedLittleEndianField(8))
                this.touch(v, ii)
                ri = ri + 1
            wi: mut = 0
            loop:
                if wi >= decodeField(this.write_n, ii * 8, signedLittleEndianField(8)):
                    break
                v := decodeField(this.writes, (ii * SR_INSTR_MAX_WRITES + wi) * 8, signedLittleEndianField(8))
                this.touch(v, ii)
                wi = wi + 1
            pi: mut = 0
            loop:
                if pi >= decodeField(this.pin_n, ii * 8, signedLittleEndianField(8)):
                    break
                v := decodeField(this.pin_v, (ii * SR_INSTR_MAX_PINS + pi) * 8, signedLittleEndianField(8))
                ph := decodeField(this.pin_p, (ii * SR_INSTR_MAX_PINS + pi) * 8, signedLittleEndianField(8))
                this.touch(v, ii)
                old := decodeField(this.v_pin, v * 8, signedLittleEndianField(8))
                if old >= 0 && old != ph:
                    this.error = SR_ERR_PIN_DISAGREE
                    return this.error
                encodeField(this.v_pin, v * 8, ph, littleEndianField(8))
                pi = pi + 1
            ii = ii + 1

        vi = 0
        loop:
            if vi >= this.vreg_count:
                break
            s := decodeField(this.v_start, vi * 8, signedLittleEndianField(8))
            if s >= 0:
                this.cag.cand(vi, s, decodeField(this.v_end, vi * 8, signedLittleEndianField(8)))
            ph := decodeField(this.v_pin, vi * 8, signedLittleEndianField(8))
            if ph >= 0:
                this.cag.pin_entry(vi, ph)
            vi = vi + 1

        rc := this.cag.run()
        this.error = rc
        if rc != CAG_OK:
            return rc

        vi = 0
        loop:
            if vi >= this.vreg_count:
                break
            encodeField(this.assign, vi * 8, this.cag.assigned(vi), littleEndianField(8))
            encodeField(this.spill, vi * 8, this.cag.spilled(vi), littleEndianField(8))
            vi = vi + 1
        this.spill_count = this.cag.spills()
        return this.error
