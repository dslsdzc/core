// === instr.cr ===
// The x86 encoder: retained byte writers and the emitters that project one HIT
// step sequence onto machine code.
//
// `buf: string` is a writable byte image (the ELF code/rodata buffer), not an
// ordinary text. The language has no mutable byte-string type, so the writers
// use the SYSTEM raw byte ABI (byteStore/encodeField); every write goes through
// that boundary and callers must pass an owned image, never shared text.
fn g2Init():

// ── Optimization metadata: register assignment lookup ──
// Read g_opt_meta and return the register assigned to a variable, or -1.
// corearch fills g_opt_meta at O2 by running alloc_registers after loading.
// O0 and O1 leave it empty, so all vars use stack slots.

// The allocator assigns general-purpose registers only; XMM-class variables are
// never returned here.
// Where an operand lives: a frame slot or an allocated general register.
enum SlotLocation:
    | Frame(<offset: int>)
    | Register(<register: int>)

// The allocator assigns general-purpose registers only; XMM-class variables are
// never returned here. Absence is `none`, not a sentinel.
fn getRegForVar(backend: &X86Backend, varIdx: int) -> int?:
    if backend.varRegReady:
        if varIdx >= 0 && varIdx < backend.varRegCount:
            return decodeField(backend.varReg, varIdx * 8, signedLittleEndianField(8))
        return none
    for recordIndex in 0..backend.optMetaCount:
        if optMetaKey(backend, recordIndex) == OPT_KEY_REG_ASSIGN:
            dataLength: mut = optMetaDataLength(backend, recordIndex)
            if dataLength > OPT_META_DATA_LIMIT:
                dataLength = OPT_META_DATA_LIMIT
            pair: mut = 0
            while 4 + pair * 8 < dataLength:
                if optMetaPairVar(backend, recordIndex, pair) == varIdx:
                    return optMetaPairReg(backend, recordIndex, pair)
                pair = pair + 1
    return none

fn g2Slot(backend: &X86Backend, v: int) -> SlotLocation:
    if backend.optLevel >= 1 && v >= 0:
        allocated := getRegForVar(backend, v)
        if allocated != none:
            return SlotLocation::Register(<register: x86RequiredVar(allocated)>)
    if v >= 0:
        return SlotLocation::Frame(<offset: -(v + 1 - backend.varStart) * 8>)
    return SlotLocation::Frame(<offset: 0>)

// Reset rodata-string interning state before Phase 1. The direct map is
// allocated lazily; the ordered list is kept only for emission order.
fn g2StrReset(backend: &mut X86Backend):
    backend.stringOffsets = []
    backend.stringDataTotal = 0
    backend.stringOffMapCap = 0
    backend.stringOffMap = ""

fn growStrOffMap(backend: &mut X86Backend, needed: int):
    if needed < backend.stringOffMapCap:
        return
    nc: mut = backend.stringOffMapCap * 2
    if nc < 1024:
        nc = 1024
    if nc < needed:
        nc = needed + 1024
    nb := alloc(nc * 8)
    byteCopy(backend.stringOffMap, 0, nb, 0, backend.stringOffMapCap * 8)
    i: mut = backend.stringOffMapCap
    for i in 0..nc:
        encodeField(nb, i * 8, -1, littleEndianField(8))
    backend.stringOffMap = nb
    backend.stringOffMapCap = nc

// Return the rodata data offset for interned string si, interning it on first
// use. Each entry is an 8-byte length header, the bytes, a NUL, and padding to
// 8 bytes. Earlier offsets stay stable because entries are appended. The map
// removes the previous O(n^2) scan over every already-interned string.
fn g2StrOff(backend: &mut X86Backend, si: int) -> int:
    if si < 0:
        return 0
    if si >= backend.stringOffMapCap:
        growStrOffMap(backend, si + 1)
    cached := decodeField(backend.stringOffMap, si * 8, signedLittleEndianField(8))
    if cached >= 0:
        return cached
    o := backend.stringDataTotal
    backend.stringOffsets = [...backend.stringOffsets, si]
    dataOff := o + 8
    total: mut = o + 8 + backendStringLength(backend, si) + 1
    if total % 8 != 0:
        total = total + 8 - (total % 8)
    backend.stringDataTotal = total
    encodeField(backend.stringOffMap, si * 8, dataOff, littleEndianField(8))
    return dataOff

// Total rodata bytes for all interned strings, maintained incrementally.
fn g2RodataSz(backend: &X86Backend) -> int:
    return backend.stringDataTotal

// Tagged mathematical-int helpers live in int_rep.cr. Call sequences live
// in src/targets/x86_64/linux/elf/callseq.cr; syscall stubs live in
// src/targets/x86_64/linux/elf/syscall.cr.
// This file keeps the e2_* primitives, emit_instr dispatch, and builtin bodies.
// ── Byte encoding helpers ──
// ── Encoding primitives (computed, no magic numbers) ──
// REX byte: 0100 WRXB — computed from W/R/X/B flags (0 or 1 each)
// V6 pattern 位置把大写标识符解释为 Enum 构造器；参数名改用小写绑定名。
fn emitRex(buf: string, pos: int, w: int, r: int, x: int, b: int) -> int:
    byteStore(buf, pos, 64 + w*8 + r*4 + x*2 + b)
    return 1

// ModRM byte: mod<6:7> | reg<3:5> | rm<0:2>
fn emitModrm(buf: string, pos: int, m: int, reg: int, rm: int) -> int:
    byteStore(buf, pos, m*64 + reg*8 + rm)
    return 1

// SIB byte: scale<6:7> | index<3:5> | base<0:2>
fn emitSib(buf: string, pos: int, scale: int, index: int, base: int) -> int:
    byteStore(buf, pos, scale*64 + index*8 + base)
    return 1

// Width-aware memory access at a displacement. Used by the packed struct and
// array layout: 1-byte bool, 4-byte char, 8-byte word. The value is
// zero-extended into the destination register for 1/4-byte loads.
// ── Named instruction emitters ──
// Every emitter returns the number of bytes it wrote; callers advance by
// `pos = pos + emitter(...)`.

// mov dst, src (64-bit register to register): REX.W + 89 /r.
fn e2MovRegReg(buf: string, pos: int, destination: int, source: int) -> int:
    written: mut = emitRex(buf, pos, 1, source / 8, 0, destination / 8)
    byteStore(buf, pos + written, 137)
    written += 1
    written += emitModrm(buf, pos + written, 3, source % 8, destination % 8)
    return written

fn e2MovRaxRdi(buf: string, pos: int) -> int: e2MovRegReg(buf, pos, 0, 7)
fn e2MovRbxRdi(buf: string, pos: int) -> int: e2MovRegReg(buf, pos, 3, 7)
fn e2MovRbpRsp(buf: string, pos: int) -> int: e2MovRegReg(buf, pos, 5, 4)
fn e2MovRspRsi(buf: string, pos: int) -> int: e2MovRegReg(buf, pos, 4, 6)
fn e2MovR15Rax(buf: string, pos: int) -> int: e2MovRegReg(buf, pos, 15, 0)
fn e2MovR13Rax(buf: string, pos: int) -> int: e2MovRegReg(buf, pos, 13, 0)
fn e2MovR8R13(buf: string, pos: int) -> int: e2MovRegReg(buf, pos, 8, 13)

// ALU r64, imm8: REX.W + 83 /digit ib.
fn e2AluRegImm8(buf: string, pos: int, register: int, digit: int, value: int) -> int:
    written: mut = emitRex(buf, pos, 1, 0, 0, register / 8)
    byteStore(buf, pos + written, 131)
    written += 1
    written += emitModrm(buf, pos + written, 3, digit, register % 8)
    byteStore(buf, pos + written, value)
    return written + 1

// ALU r64, imm32: REX.W + 81 /digit id.
fn e2AluRegImm32(buf: string, pos: int, register: int, digit: int, value: int) -> int:
    written: mut = emitRex(buf, pos, 1, 0, 0, register / 8)
    byteStore(buf, pos + written, 129)
    written += 1
    written += emitModrm(buf, pos + written, 3, digit, register % 8)
    return written + e2Imm32(buf, pos + written, value)

fn e2SubRaxImm8(buf: string, pos: int, value: int) -> int: e2AluRegImm8(buf, pos, 0, 5, value)
fn e2AddR15Imm32(buf: string, pos: int, value: int) -> int: e2AluRegImm32(buf, pos, 15, 0, value)
fn e2AndR15Imm8(buf: string, pos: int, value: int) -> int: e2AluRegImm8(buf, pos, 15, 4, value)

// Emit a REX byte only when it carries information; a bare 0x40 is legal but
// changes the byte stream for no semantic gain.
fn e2RexOptional(buf: string, pos: int, w: int, r: int, x: int, b: int) -> int:
    if w == 0 && r == 0 && x == 0 && b == 0:
        return 0
    return emitRex(buf, pos, w, r, x, b)

// xor r32, r32: opcode 31 /r (32-bit, no REX.W).
fn e2XorReg32Reg32(buf: string, pos: int, destination: int, source: int) -> int:
    written: mut = e2RexOptional(buf, pos, 0, source / 8, 0, destination / 8)
    byteStore(buf, pos + written, 49)
    written += 1
    written += emitModrm(buf, pos + written, 3, source % 8, destination % 8)
    return written

// inc r64: REX.W + FF /0.
fn e2IncReg64(buf: string, pos: int, register: int) -> int:
    written: mut = emitRex(buf, pos, 1, 0, 0, register / 8)
    byteStore(buf, pos + written, 255)
    written += 1
    written += emitModrm(buf, pos + written, 3, 0, register % 8)
    return written

// cmp rm64, reg64: REX.W + 39 /r.
fn e2CmpReg64Reg64(buf: string, pos: int, left: int, right: int) -> int:
    written: mut = emitRex(buf, pos, 1, right / 8, 0, left / 8)
    byteStore(buf, pos + written, 57)
    written += 1
    written += emitModrm(buf, pos + written, 3, right % 8, left % 8)
    return written

fn e2XorEcxEcx(buf: string, pos: int) -> int: e2XorReg32Reg32(buf, pos, 1, 1)
fn e2XorEdxEdx(buf: string, pos: int) -> int: e2XorReg32Reg32(buf, pos, 2, 2)
fn e2XorEbpEbp(buf: string, pos: int) -> int: e2XorReg32Reg32(buf, pos, 5, 5)
fn e2XorR12dR12d(buf: string, pos: int) -> int: e2XorReg32Reg32(buf, pos, 12, 12)
fn e2XorR10dR10d(buf: string, pos: int) -> int: e2XorReg32Reg32(buf, pos, 10, 10)
fn e2IncR12(buf: string, pos: int) -> int: e2IncReg64(buf, pos, 12)
fn e2CmpR12Rbx(buf: string, pos: int) -> int: e2CmpReg64Reg64(buf, pos, 12, 3)

// Short conditional jump: 7x rel8.
fn e2Jcc8(buf: string, pos: int, opcode: int, displacement: int) -> int:
    byteStore(buf, pos, opcode)
    byteStore(buf, pos + 1, displacement)
    return 2

// Near conditional jump: 0F 8x rel32.
fn e2Jcc32(buf: string, pos: int, opcode: int, displacement: int) -> int:
    byteStore(buf, pos, 15)
    byteStore(buf, pos + 1, opcode)
    return 2 + e2Imm32(buf, pos + 2, displacement)

fn e2Je8(buf: string, pos: int, displacement: int) -> int: e2Jcc8(buf, pos, 116, displacement)
fn e2Jge32(buf: string, pos: int, displacement: int) -> int: e2Jcc32(buf, pos, 141, displacement)

// mov [base], source (64-bit), no displacement. Base must not need SIB/disp8.
fn e2LoadAtReg64(buf: string, pos: int, destination: int, base: int) -> int:
    #check(base != 4)
    #check(base != 5)
    written: mut = emitRex(buf, pos, 1, destination / 8, 0, base / 8)
    byteStore(buf, pos + written, 139)
    written += 1
    written += emitModrm(buf, pos + written, 0, destination % 8, base % 8)
    return written

fn e2StoreAtReg64(buf: string, pos: int, base: int, source: int) -> int:
    #check(base != 4)
    #check(base != 5)
    written: mut = emitRex(buf, pos, 1, source / 8, 0, base / 8)
    byteStore(buf, pos + written, 137)
    written += 1
    written += emitModrm(buf, pos + written, 0, source % 8, base % 8)
    return written

fn e2StoreAtRaxRsi(buf: string, pos: int) -> int: e2StoreAtReg64(buf, pos, 0, 6)
fn e2StoreAtRaxRcx(buf: string, pos: int) -> int: e2StoreAtReg64(buf, pos, 0, 1)
fn e2StoreAtRdiRsp(buf: string, pos: int) -> int: e2StoreAtReg64(buf, pos, 7, 4)

// mov [base], imm32 (sign-extended to 64): REX.W + C7 /0.
fn e2StoreAtRegImm32(buf: string, pos: int, base: int, value: int) -> int:
    written: mut = emitRex(buf, pos, 1, 0, 0, base / 8)
    byteStore(buf, pos + written, 199)
    written += 1
    written += emitModrm(buf, pos + written, 0, 0, base % 8)
    return written + e2Imm32(buf, pos + written, value)

// mov [base+disp8], imm32: REX.W + C7 /0 + disp8 + id.
// mov reg, [base+disp8] (64-bit): REX.W + 8B /r.
fn e2LoadAtRegDisp8(buf: string, pos: int, destination: int, base: int, displacement: int) -> int:
    written: mut = emitRex(buf, pos, 1, destination / 8, 0, base / 8)
    byteStore(buf, pos + written, 139)
    written += 1
    if base % 8 == 4:
        written += emitModrm(buf, pos + written, 1, destination % 8, 4)
        written += emitSib(buf, pos + written, 0, 4, 4)
    else:
        written += emitModrm(buf, pos + written, 1, destination % 8, base % 8)
    byteStore(buf, pos + written, displacement)
    return written + 1

// add/sub r64, r64: REX.W + 01/29 /r.
fn e2AddRegReg64(buf: string, pos: int, destination: int, source: int) -> int:
    written: mut = emitRex(buf, pos, 1, source / 8, 0, destination / 8)
    byteStore(buf, pos + written, 1)
    written += 1
    written += emitModrm(buf, pos + written, 3, source % 8, destination % 8)
    return written

fn e2SubRegReg64(buf: string, pos: int, destination: int, source: int) -> int:
    written: mut = emitRex(buf, pos, 1, source / 8, 0, destination / 8)
    byteStore(buf, pos + written, 41)
    written += 1
    written += emitModrm(buf, pos + written, 3, source % 8, destination % 8)
    return written

// shl r64, imm8: REX.W + C1 /4 ib.
fn e2ShlRegImm8(buf: string, pos: int, register: int, amount: int) -> int:
    written: mut = emitRex(buf, pos, 1, 0, 0, register / 8)
    byteStore(buf, pos + written, 193)
    written += 1
    written += emitModrm(buf, pos + written, 3, 4, register % 8)
    byteStore(buf, pos + written, amount)
    return written + 1

// cld; rep movsb: copy rcx bytes from [rsi] to [rdi].
fn e2CldRepMovsb(buf: string, pos: int) -> int:
    byteStore(buf, pos, 252)
    byteStore(buf, pos + 1, 243)
    byteStore(buf, pos + 2, 164)
    return 3

fn e2StoreAtRegDisp8Imm32(buf: string, pos: int, base: int, displacement: int, value: int) -> int:
    written: mut = emitRex(buf, pos, 1, 0, 0, base / 8)
    byteStore(buf, pos + written, 199)
    written += 1
    written += emitModrm(buf, pos + written, 1, 0, base % 8)
    byteStore(buf, pos + written, displacement)
    written += 1
    return written + e2Imm32(buf, pos + written, value)

// mov [base+disp8], source (64-bit): REX.W + 89 /r.
fn e2StoreAtRegDisp8(buf: string, pos: int, base: int, source: int, displacement: int) -> int:
    written: mut = emitRex(buf, pos, 1, source / 8, 0, base / 8)
    byteStore(buf, pos + written, 137)
    written += 1
    written += emitModrm(buf, pos + written, 1, source % 8, base % 8)
    byteStore(buf, pos + written, displacement)
    return written + 1

fn e2StoreAtRaxImm32(buf: string, pos: int, value: int) -> int: e2StoreAtRegImm32(buf, pos, 0, value)
fn e2StoreAtRaxDispImm32(buf: string, pos: int, displacement: int, value: int) -> int: e2StoreAtRegDisp8Imm32(buf, pos, 0, displacement, value)
fn e2StoreAtRaxDispR12(buf: string, pos: int, displacement: int) -> int: e2StoreAtRegDisp8(buf, pos, 0, 12, displacement)
fn e2StoreAtR15DispR11(buf: string, pos: int, displacement: int) -> int: e2StoreAtRegDisp8(buf, pos, 15, 11, displacement)
fn e2StoreAtR15DispR12(buf: string, pos: int, displacement: int) -> int: e2StoreAtRegDisp8(buf, pos, 15, 12, displacement)

// RIP-relative memory form: REX.W + opcode + mod=00 reg rm=101 + disp32.
fn e2RipMemory64(buf: string, pos: int, opcode: int, register: int, displacement: int) -> int:
    written: mut = emitRex(buf, pos, 1, register / 8, 0, 0)
    byteStore(buf, pos + written, opcode)
    written += 1
    written += emitModrm(buf, pos + written, 0, register % 8, 5)
    return written + e2Imm32(buf, pos + written, displacement)

fn e2LeaR11Rip(buf: string, pos: int, displacement: int) -> int: e2RipMemory64(buf, pos, 141, 11, displacement)
fn e2LeaRdiRip(buf: string, pos: int, displacement: int) -> int: e2RipMemory64(buf, pos, 141, 7, displacement)

// lea reg, [base+disp8]: REX.W + 8D /r + disp8.
fn e2LeaRegBaseDisp8(buf: string, pos: int, register: int, base: int, displacement: int) -> int:
    written: mut = emitRex(buf, pos, 1, register / 8, 0, base / 8)
    byteStore(buf, pos + written, 141)
    written += 1
    written += emitModrm(buf, pos + written, 1, register % 8, base % 8)
    byteStore(buf, pos + written, displacement)
    return written + 1

fn e2LeaRsiR15Disp(buf: string, pos: int, displacement: int) -> int: e2LeaRegBaseDisp8(buf, pos, 6, 15, displacement)

// lea reg, [base+disp32]: REX.W + 8D /r + disp32.
fn e2LeaRegBaseDisp32(buf: string, pos: int, register: int, base: int, displacement: int) -> int:
    written: mut = emitRex(buf, pos, 1, register / 8, 0, base / 8)
    byteStore(buf, pos + written, 141)
    written += 1
    written += emitModrm(buf, pos + written, 2, register % 8, base % 8)
    return written + e2Imm32(buf, pos + written, displacement)



fn e2MovEdiImm32(buf: string, pos: int, value: int) -> int: e2MovRegImm32(buf, pos, 7, value)
fn e2MovEcxImm32(buf: string, pos: int, value: int) -> int: e2MovRegImm32(buf, pos, 1, value)

fn e2CldRepStosb(buf: string, pos: int) -> int:
    byteStore(buf, pos, 252)
    byteStore(buf, pos + 1, 243)
    byteStore(buf, pos + 2, 170)
    return 3

// One REX prefix byte from its four bits.
fn e2RexByte(buf: string, pos: int, w: int, r: int, x: int, b: int) -> int:
    byteStore(buf, pos, 64 + w * 8 + r * 4 + x * 2 + b)
    return 1

// mov reg, imm64 for a general-purpose register. Register 8..15 needs REX.B.
fn e2MovImm64Reg(buf: string, pos: int, register: int, value: int) -> int:
    written: mut = 0
    if register >= 8:
        written += e2RexByte(buf, pos + written, 1, 0, 0, 1)
    else:
        written += e2RexByte(buf, pos + written, 1, 0, 0, 0)
    byteStore(buf, pos + written, 184 + register % 8)
    written += 1
    encodeField(buf, pos + written, value, littleEndianField(8))
    return written + 8

fn e2Imm16(buf: string, pos: int, value: int) -> int:
    #ensure(match result: | Ok(count) => count == 2)
    encodeField(buf, pos, value, littleEndianField(2))
    return 2

fn e2Imm32(buf: string, pos: int, value: int) -> int:
    #ensure(match result: | Ok(count) => count == 4)
    encodeField(buf, pos, value, littleEndianField(4))
    return 4

fn e2Imm64(buf: string, pos: int, value: int) -> int:
    #ensure(match result: | Ok(count) => count == 8)
    encodeField(buf, pos, value, littleEndianField(8))
    return 8

// lea r10, [rip+disp32].
fn e2Lr(buf: string, pos: int, displacement: int) -> int: e2RipMemory64(buf, pos, 141, 10, displacement)

// lea r11, [rip+disp32].
fn e2Lrb(buf: string, pos: int, displacement: int) -> int: e2RipMemory64(buf, pos, 141, 11, displacement)

// lea register, [rip+disp32].
fn e2LrbReg(buf: string, pos: int, register: int) -> int:
    #ensure(match result: | Ok(count) => count == 7)
    writePos: mut = pos
    writePos = writePos + emitRex(buf, writePos, 1, register / 8, 0, 0)
    byteStore(buf, writePos, 141)
    writePos = writePos + 1
    writePos = writePos + emitModrm(buf, writePos, 0, register % 8, 5)
    writePos = writePos + e2Imm32(buf, writePos, 0)
    return writePos - pos

// call/jmp rel32: opcode followed by a 32-bit displacement.
fn e2Rel32(buf: string, pos: int, opcode: int, displacement: int) -> int:
    byteStore(buf, pos, opcode)
    return 1 + e2Imm32(buf, pos + 1, displacement)

fn e2Call(buf: string, pos: int, displacement: int) -> int: e2Rel32(buf, pos, 232, displacement)
fn e2Jmp(buf: string, pos: int, displacement: int) -> int: e2Rel32(buf, pos, 233, displacement)

// mov r32, imm32 (B8+rd id).
fn e2MovRegImm32(buf: string, pos: int, register: int, value: int) -> int:
    writePos: mut = pos
    if register >= 8:
        byteStore(buf, writePos, 65)
        writePos = writePos + 1
    byteStore(buf, writePos, 184 + register % 8)
    writePos = writePos + 1
    writePos = writePos + e2Imm32(buf, writePos, value)
    return writePos - pos

// mov r64, imm32 sign-extended (REX.W C7 /0 id).
fn e2MovRegImm32Wide(buf: string, pos: int, register: int, value: int) -> int:
    #ensure(match result: | Ok(count) => count == 7)
    writePos: mut = pos
    writePos = writePos + emitRex(buf, writePos, 1, 0, 0, register / 8)
    byteStore(buf, writePos, 199)
    writePos = writePos + 1
    writePos = writePos + emitModrm(buf, writePos, 3, 0, register % 8)
    writePos = writePos + e2Imm32(buf, writePos, value)
    return writePos - pos

// mov rax, imm64 (48 B8 id).
fn e2MovImm64Rax(buf: string, pos: int, value: int) -> int: e2MovImm64Reg(buf, pos, 0, value)

// mov r32, cell_load32(89 /r).
fn e2MovRegReg32(buf: string, pos: int, destination: int, source: int) -> int:
    writePos: mut = pos
    if destination >= 8 || source >= 8:
        writePos = writePos + emitRex(buf, writePos, 0, source / 8, 0, destination / 8)
    byteStore(buf, writePos, 137)
    writePos = writePos + 1
    writePos = writePos + emitModrm(buf, writePos, 3, source % 8, destination % 8)
    return writePos - pos

// xor r32, cell_load32(31 /r).
fn e2XorRegReg(buf: string, pos: int, destination: int, source: int) -> int:
    writePos: mut = pos
    if destination >= 8 || source >= 8:
        writePos = writePos + emitRex(buf, writePos, 0, source / 8, 0, destination / 8)
    byteStore(buf, writePos, 49)
    writePos = writePos + 1
    writePos = writePos + emitModrm(buf, writePos, 3, source % 8, destination % 8)
    return writePos - pos

// syscall (0F 05).
// mov eax/esi/edx/r8d/r10d, imm32. The immediate is the low 32 bits; the
// architectural default for a 64-bit register is zero-extension.
fn e2MovEaxImm32(buf: string, pos: int, value: int) -> int: e2MovRegImm32(buf, pos, 0, value)
fn e2MovEsiImm32(buf: string, pos: int, value: int) -> int: e2MovRegImm32(buf, pos, 6, value)
fn e2MovEdxImm32(buf: string, pos: int, value: int) -> int: e2MovRegImm32(buf, pos, 2, value)

fn e2MovR8dImm32(buf: string, pos: int, value: int) -> int: e2MovRegImm32(buf, pos, 8, value)
fn e2MovR10dImm32(buf: string, pos: int, value: int) -> int: e2MovRegImm32(buf, pos, 10, value)

// mov rax/rdi, imm32 (sign-extended into 64 bits).
fn e2MovRaxImm32(buf: string, pos: int, value: int) -> int: e2MovRegImm32Wide(buf, pos, 0, value)
fn e2MovRdiImm32(buf: string, pos: int, value: int) -> int: e2MovRegImm32Wide(buf, pos, 7, value)

// RIP-relative store/load of a full register: mov [rip+disp32], rax/r11 and
// mov rax, [rip+disp32].
fn e2StoreRaxRip(buf: string, pos: int, displacement: int) -> int: e2RipMemory64(buf, pos, 137, 0, displacement)
fn e2StoreR11Rip(buf: string, pos: int, displacement: int) -> int: e2RipMemory64(buf, pos, 137, 11, displacement)
fn e2LoadRaxRip(buf: string, pos: int, displacement: int) -> int: e2RipMemory64(buf, pos, 139, 0, displacement)

// lea r11, [rax+disp32]
fn e2LeaR11RaxDisp(buf: string, pos: int, displacement: int) -> int:
    return e2LeaRegBaseDisp32(buf, pos, 11, 0, displacement)

fn e2MovRdiRdx(buf: string, pos: int) -> int: e2MovRegReg(buf, pos, 7, 2)

fn e2MovRsiRcx(buf: string, pos: int) -> int: e2MovRegReg(buf, pos, 6, 1)

fn e2MovRdxR8(buf: string, pos: int) -> int: e2MovRegReg(buf, pos, 2, 8)

fn e2MovRcxR9(buf: string, pos: int) -> int: e2MovRegReg(buf, pos, 1, 9)

fn e2XorR9dR9d(buf: string, pos: int) -> int: e2XorReg32Reg32(buf, pos, 9, 9)

// mov rax, [rdi + rsi*8]
fn e2LoadRaxRdiRsi8(buf: string, pos: int) -> int: e2SibMem64(buf, pos, 139, 0, 7, 6, 3)

fn e2Js8(buf: string, pos: int, displacement: int) -> int: e2Jcc8(buf, pos, 120, displacement)

// Thread-local access through the FS segment: mov rax, fs:[disp32] and
// mov fs:[disp32], rdi.
// Atomic primitives over [rdi+rsi]: the address is (base, index) with scale 1.
// call r/m64: REX.B? + FF /2.
fn e2CallReg64(buf: string, pos: int, register: int) -> int:
    written: mut = e2RexOptional(buf, pos, 0, 0, 0, register / 8)
    byteStore(buf, pos + written, 255)
    written += 1
    written += emitModrm(buf, pos + written, 3, 2, register % 8)
    return written

// mov/load/xchg/atomic forms over [base + index] (scale 1) and scale 8.
fn e2SibMem64(buf: string, pos: int, opcode: int, register: int, base: int, index: int, scale: int) -> int:
    written: mut = emitRex(buf, pos, 1, register / 8, 0, base / 8)
    byteStore(buf, pos + written, opcode)
    written += 1
    written += emitModrm(buf, pos + written, 0, register % 8, 4)
    written += emitSib(buf, pos + written, scale, index % 8, base % 8)
    return written

fn e2MovRaxAtRdiPlusRsi(buf: string, pos: int) -> int: e2SibMem64(buf, pos, 139, 0, 7, 6, 0)
fn e2MovAtRdiPlusRsiRdx(buf: string, pos: int) -> int: e2SibMem64(buf, pos, 137, 2, 7, 6, 0)

fn e2MovRaxRdx(buf: string, pos: int) -> int: e2MovRegReg(buf, pos, 0, 2)

fn e2LockPrefix(buf: string, pos: int) -> int:
    byteStore(buf, pos, 240)
    return 1

// lock cmpxchg [rdi+rsi], rcx
// lock cmpxchg [rdi+rsi], rcx: F0 REX.W 0F B1 /r.
fn e2LockCmpxchgAtRdiPlusRsiRcx(buf: string, pos: int) -> int:
    written: mut = 0
    byteStore(buf, pos, 240)
    written += 1
    written += emitRex(buf, pos + written, 1, 0, 0, 0)
    byteStore(buf, pos + written, 15)
    byteStore(buf, pos + written + 1, 177)
    written += 2
    written += emitModrm(buf, pos + written, 0, 1, 4)
    written += emitSib(buf, pos + written, 0, 6, 7)
    return written

// xchg [rdi+rsi], rax
fn e2XchgAtRdiPlusRsiRax(buf: string, pos: int) -> int: e2SibMem64(buf, pos, 135, 0, 7, 6, 0)

// lock xadd [rdi+rsi], rax
// lock xadd [rdi+rsi], rax: F0 REX.W 0F C1 /r.
fn e2LockXaddAtRdiPlusRsiRax(buf: string, pos: int) -> int:
    written: mut = 0
    byteStore(buf, pos, 240)
    written += 1
    written += emitRex(buf, pos + written, 1, 0, 0, 0)
    byteStore(buf, pos + written, 15)
    byteStore(buf, pos + written + 1, 193)
    written += 2
    written += emitModrm(buf, pos + written, 0, 0, 4)
    written += emitSib(buf, pos + written, 0, 6, 7)
    return written

// sete al; movzx eax, al
fn e2SeteAl(buf: string, pos: int) -> int:
    byteStore(buf, pos, 15)
    byteStore(buf, pos + 1, 148)
    byteStore(buf, pos + 2, 192)
    return 3

fn e2MovzxEaxAl(buf: string, pos: int) -> int:
    byteStore(buf, pos, 15)
    byteStore(buf, pos + 1, 182)
    byteStore(buf, pos + 2, 192)
    return 3

// FS-relative mov with SIB disp32: 64 REX.W <op> /r, base=SIB index none.
fn e2FsMemory64(buf: string, pos: int, opcode: int, register: int, displacement: int) -> int:
    written: mut = 0
    byteStore(buf, pos, 100)
    written += 1
    written += emitRex(buf, pos + written, 1, register / 8, 0, 0)
    byteStore(buf, pos + written, opcode)
    written += 1
    written += emitModrm(buf, pos + written, 0, register % 8, 4)
    written += emitSib(buf, pos + written, 0, 4, 5)
    return written + e2Imm32(buf, pos + written, displacement)

fn e2FsLoadRax(buf: string, pos: int, displacement: int) -> int: e2FsMemory64(buf, pos, 139, 0, displacement)
fn e2FsStoreRdi(buf: string, pos: int, displacement: int) -> int: e2FsMemory64(buf, pos, 137, 7, displacement)

fn e2MovRaxRsp(buf: string, pos: int) -> int: e2MovRegReg(buf, pos, 0, 4)

fn e2Ret(buf: string, pos: int) -> int:
    byteStore(buf, pos, 195)
    return 1

fn e2Nop(buf: string, pos: int) -> int:
    byteStore(buf, pos, 144)
    return 1

// test rax, rax: sets flags from the full 64-bit accumulator.
fn e2TestReg64Reg64(buf: string, pos: int, left: int, right: int) -> int:
    written: mut = emitRex(buf, pos, 1, right / 8, 0, left / 8)
    byteStore(buf, pos + written, 133)
    written += 1
    written += emitModrm(buf, pos + written, 3, right % 8, left % 8)
    return written

fn e2TestRax(buf: string, pos: int) -> int: e2TestReg64Reg64(buf, pos, 0, 0)

fn e2XorEaxEax(buf: string, pos: int) -> int: e2XorReg32Reg32(buf, pos, 0, 0)

fn e2XorEdiEdi(buf: string, pos: int) -> int: e2XorReg32Reg32(buf, pos, 7, 7)

// jmp r/m64 with mod=3: REX.B? + FF /4.
fn e2JmpReg64(buf: string, pos: int, register: int) -> int:
    written: mut = e2RexOptional(buf, pos, 0, 0, 0, register / 8)
    byteStore(buf, pos + written, 255)
    written += 1
    written += emitModrm(buf, pos + written, 3, 4, register % 8)
    return written

fn e2JmpRax(buf: string, pos: int) -> int: e2JmpReg64(buf, pos, 0)

// push/pop of one integer register. Registers 8..15 carry the REX.B prefix.
fn e2PushReg(buf: string, pos: int, register: int) -> int:
    if register >= 8:
        byteStore(buf, pos, 65)
        byteStore(buf, pos + 1, 80 + register % 8)
        return 2
    byteStore(buf, pos, 80 + register % 8)
    return 1

// add rsp, imm8 / add rsp, imm32
fn e2AddRspImm8(buf: string, pos: int, value: int) -> int: e2AluRegImm8(buf, pos, 4, 0, value)

fn e2AddRspImm32(buf: string, pos: int, value: int) -> int: e2AluRegImm32(buf, pos, 4, 0, value)

fn e2PopReg(buf: string, pos: int, register: int) -> int:
    if register >= 8:
        byteStore(buf, pos, 65)
        byteStore(buf, pos + 1, 88 + register % 8)
        return 2
    byteStore(buf, pos, 88 + register % 8)
    return 1

fn e2Syscall(buf: string, pos: int) -> int:
    byteStore(buf, pos, 15)
    byteStore(buf, pos + 1, 5)
    return 2

// movsd xmm<register>, [rbp+disp] (F2 0F 10 /r).
fn e2SseMem(buf: string, pos: int, xmmn: int, opcode: int, displacement: int) -> int:
    writePos: mut = pos
    if xmmn >= 8:
        writePos = writePos + emitRex(buf, writePos, 0, xmmn / 8, 0, 0)
    byteStore(buf, writePos, 242)
    byteStore(buf, writePos + 1, 15)
    byteStore(buf, writePos + 2, opcode)
    writePos = writePos + 3
    if displacement >= -128 && displacement <= 127:
        writePos = writePos + emitModrm(buf, writePos, 1, xmmn % 8, 5)
        byteStore(buf, writePos, displacement)
        writePos = writePos + 1
    else:
        writePos = writePos + emitModrm(buf, writePos, 2, xmmn % 8, 5)
        writePos = writePos + e2Imm32(buf, writePos, displacement)
    return writePos - pos

fn e2SdLoadX(buf: string, pos: int, displacement: int, register: int) -> int:
    return e2SseMem(buf, pos, register, 16, displacement)

fn e2SdLoad(buf: string, pos: int, displacement: int) -> int: e2SdLoadX(buf, pos, displacement, 0)

fn e2SdLoad1(buf: string, pos: int, displacement: int) -> int: e2SdLoadX(buf, pos, displacement, 1)

// movsd [rbp+disp], xmm<register> (F2 0F 11 /r).
fn e2SdStoreX(buf: string, pos: int, displacement: int, register: int) -> int:
    return e2SseMem(buf, pos, register, 17, displacement)

fn e2SdStore(buf: string, pos: int, displacement: int) -> int: e2SdStoreX(buf, pos, displacement, 0)

// Push xmm0: sub rsp, 8; movsd [rsp], xmm0.
fn e2PushXmm0(buf: string, pos: int) -> int:
    written := e2AluRegImm8(buf, pos, 4, 5, 8)
    byteStore(buf, pos + written, 242)
    byteStore(buf, pos + written + 1, 15)
    byteStore(buf, pos + written + 2, 17)
    byteStore(buf, pos + written + 3, 4)
    byteStore(buf, pos + written + 4, 36)
    return written + 5

// mov [rsp+offset], register / mov register, [rsp+offset] (SIB, rsp base).
fn e2StackMemory(buf: string, pos: int, opcode: int, register: int, offset: int) -> int:
    writePos: mut = pos
    writePos = writePos + emitRex(buf, writePos, 1, register / 8, 0, 0)
    byteStore(buf, writePos, opcode)
    writePos = writePos + 1
    if offset == 0:
        writePos = writePos + emitModrm(buf, writePos, 0, register % 8, 4)
        writePos = writePos + emitSib(buf, writePos, 0, 4, 4)
    else:
        writePos = writePos + emitModrm(buf, writePos, 1, register % 8, 4)
        writePos = writePos + emitSib(buf, writePos, 0, 4, 4)
        byteStore(buf, writePos, offset)
        writePos = writePos + 1
    return writePos - pos

fn e2LoadStack(buf: string, pos: int, register: int, offset: int) -> int: e2StackMemory(buf, pos, 139, register, offset)

fn e2LeaStack(buf: string, pos: int, register: int, offset: int) -> int: e2StackMemory(buf, pos, 141, register, offset)

// mov [r10], register / mov register, [r10].
fn e2StoreR10(buf: string, pos: int, register: int) -> int:
    writePos: mut = pos
    writePos = writePos + emitRex(buf, writePos, 1, register / 8, 0, 10 / 8)
    byteStore(buf, writePos, 137)
    writePos = writePos + 1
    writePos = writePos + emitModrm(buf, writePos, 0, register % 8, 10 % 8)
    return writePos - pos

fn e2LoadR10(buf: string, pos: int, register: int) -> int:
    writePos: mut = pos
    writePos = writePos + emitRex(buf, writePos, 1, register / 8, 0, 10 / 8)
    byteStore(buf, writePos, 139)
    writePos = writePos + 1
    writePos = writePos + emitModrm(buf, writePos, 0, register % 8, 10 % 8)
    return writePos - pos

// mov qword [r10], imm32 (REX.WB C7 /0 id).
fn e2StoreR10Imm32(buf: string, pos: int, value: int) -> int: e2StoreAtRegImm32(buf, pos, 10, value)

// mov fs:[slot], register (64 REX.W 89 /r, SIB disp32).
fn e2MovFsSlot(buf: string, pos: int, register: int, slot: int) -> int:
    #ensure(match result: | Ok(count) => count == 9)
    writePos: mut = pos
    byteStore(buf, writePos, 100)
    writePos = writePos + 1
    writePos = writePos + emitRex(buf, writePos, 1, 0, 0, register / 8)
    byteStore(buf, writePos, 137)
    writePos = writePos + 1
    writePos = writePos + emitModrm(buf, writePos, 0, register % 8, 4)
    writePos = writePos + emitSib(buf, writePos, 0, 4, 5)
    writePos = writePos + e2Imm32(buf, writePos, slot)
    return writePos - pos

fn e2Mov(b: string, p: int, d: int, s: int) -> int:
    // mov r64, r64 — opcode 0x89 MOV r/m, r, mod=3 (register)
    // REX: W=1, R=source>>3, B=dest>>3
    cp: mut = p
    cp = cp + emitRex(b, cp, 1, s/8, 0, d/8)
    byteStore(b, cp, 137)
    cp = cp + 1  // opcode 0x89 MOV r/m, r
    cp = cp + emitModrm(b, cp, 3, s%8, d%8)
    return cp - p

fn e2Ld(b: string, p: int, r: int, location: SlotLocation) -> int:
    // mov r64, [slot] — opcode 0x8B MOV r, r/m
    match location:
        | SlotLocation::Register(<register: source>) =>
            return e2Mov(b, p, r, source)
        | SlotLocation::Frame(<offset: offset>) =>
            cp: mut = p
            cp = cp + emitRex(b, cp, 1, r / 8, 0, 0)
            byteStore(b, cp, 139)
            cp = cp + 1
            if offset >= -128 && offset <= 127:
                cp = cp + emitModrm(b, cp, 1, r % 8, 5)
                byteStore(b, cp, offset)
                return cp + 1 - p
            cp = cp + emitModrm(b, cp, 2, r % 8, 5)
            encodeField(b, cp, offset, littleEndianField(4))
            return cp + 4 - p

fn e2St(b: string, p: int, r: int, location: SlotLocation) -> int:
    // mov [slot], r64 — opcode 0x89 MOV r/m, r
    match location:
        | SlotLocation::Register(<register: destination>) =>
            return e2Mov(b, p, destination, r)
        | SlotLocation::Frame(<offset: offset>) =>
            cp: mut = p
            cp = cp + emitRex(b, cp, 1, r / 8, 0, 0)
            byteStore(b, cp, 137)
            cp = cp + 1
            if offset >= -128 && offset <= 127:
                cp = cp + emitModrm(b, cp, 1, r % 8, 5)
                byteStore(b, cp, offset)
                return cp + 1 - p
            cp = cp + emitModrm(b, cp, 2, r % 8, 5)
            encodeField(b, cp, offset, littleEndianField(4))
            return cp + 4 - p

fn e2LeaGlob(backend: &mut X86Backend, buf: string, pos: int, varIdx: int) -> int:
    backend.ripPatches = x86PatchAdd(backend.ripPatches, pos + 3, varIdx)
    return e2Lrb(buf, pos, 0)

// Load a variable into a register: globals through RIP-relative r11, locals
// through their slot (frame slot or allocated register).
fn e2LoadVar(backend: &mut X86Backend, buf: string, pos: int, register: int, varIdx: int) -> int:
    if e2IsGlob(backend, varIdx):
        writePos: mut = e2LeaGlob(backend, buf, pos, varIdx)
        writePos = writePos + emitRex(buf, pos + writePos, 1, register / 8, 0, 11 / 8)
        byteStore(buf, pos + writePos, 139)
        writePos = writePos + 1
        writePos = writePos + emitModrm(buf, pos + writePos, 0, register % 8, 11 % 8)
        return writePos
    return e2Ld(buf, pos, register, g2Slot(backend, varIdx))

// Store rax into a variable slot.
fn e2StoreRet(backend: &mut X86Backend, buf: string, pos: int, varIdx: int) -> int:
    return e2StVar(backend, buf, pos, 0, varIdx)

fn e2IsGlob(backend: &X86Backend, varIdx: int) -> bool:
    if varIdx < 0:
        return false
    return decodeField(backend.isGlobal, varIdx * 8, signedLittleEndianField(8)) != 0

// 读侧 dex（movsd xmm{n}, [槽]）：全局 -> RIP 相对（lea r11 + movsd [r11]）；
// 局部 -> 现 `e2_sd_load`/`e2_sd_load1`/`e2_sd_load_x` 原字节（按 xmmn 分派，n=0/1 与
// `e2_sd_load_x` 编码逐字节等价）。消费点：IR_BINARY(TI_DEX) 双操作数、cs_args_dispatch、
// cs_stack_args（callseq.cr）。
fn e2SdLdVar(backend: &mut X86Backend, buf: string, pos: int, xmmn: int, varIdx: int) -> int:
    if e2IsGlob(backend, varIdx):
        cp := e2LeaGlob(backend, buf, pos, varIdx)
        // movsd xmm{n}, [r11] —  41 0F 10 /n, ModRM mod=00 reg=n rm=3
        // （41 = REX.B：r11 在 ModRM rm 需 REX.B=1；漏它则 rm=3 变成 [rbx]，因此野指针 139）
        byteStore(buf, pos+cp, 242)
        byteStore(buf, pos+cp+1, 65)
        byteStore(buf, pos+cp+2, 15)
        byteStore(buf, pos+cp+3, 16)
        byteStore(buf, pos+cp+4, xmmn * 8 + 3)
        return cp + 5
    match g2Slot(backend, varIdx):
        | SlotLocation::Register(<register: register>) =>
            return Err X86Error::UnsupportedOperand(<slot: "dex variable", source: "register">)
        | SlotLocation::Frame(<offset: offset>) =>
            if xmmn == 0:
                return e2SdLoad(buf, pos, offset)
            if xmmn == 1:
                return e2SdLoad1(buf, pos, offset)
            return e2SdLoadX(buf, pos, offset, xmmn)

// 读侧 dex（int 源 cvt 形，IR_I2F）：全局 -> RIP 相对 cvtsi2sd；局部 -> 现 `e2_sd_cvt` 原字节。
fn e2StVar(backend: &mut X86Backend, buf: string, pos: int, reg: int, varIdx: int) -> int:
    if e2IsGlob(backend, varIdx):
        cp: mut = e2LeaGlob(backend, buf, pos, varIdx)
        // mov [r11], reg — REX.WRB + 0x89
        cp = cp + emitRex(buf, pos+cp, 1, reg/8, 0, 11/8)
        byteStore(buf, pos+cp, 137)
        cp = cp + 1
        cp = cp + emitModrm(buf, pos+cp, 0, reg%8, 11%8)
        return cp
    return e2St(buf, pos, reg, g2Slot(backend, varIdx))

fn e2MatchSortCases(program: &CorearchProgram, s2: int, s3: int, idx: string) -> int:
    n: mut = 0
    i: mut = 0
    while i < s3:
        kind := backendCaseKindAt(program, s2 + i)
        if kind != BackendCaseKind::Default:
            encodeField(idx, n * 8, i, littleEndianField(8))
            n = n + 1
        i = i + 1
    if n > 1:
        minv: mut = e2MatchCaseValue(program, s2, decodeField(idx, 0, signedLittleEndianField(8)))
        mi: mut = 1
        for mi in 0..n:
            v := e2MatchCaseValue(program, s2, decodeField(idx, mi * 8, signedLittleEndianField(8)))
            if v < minv:
                minv = v
        tmp := alloc(n * 8)
        cnt := alloc(256 * 8)
        radix: mut = 1
        for pass in 0..8:
            b: mut = 0
            while b < 256:
                encodeField(cnt, b * 8, 0, littleEndianField(8))
                b = b + 1
            i = 0
            while i < n:
                v := e2MatchCaseValue(program, s2, decodeField(idx, i * 8, signedLittleEndianField(8))) - minv
                d := (v / radix) % 256
                encodeField(cnt, d * 8, decodeField(cnt, d * 8, signedLittleEndianField(8)) + 1, littleEndianField(8))
                i = i + 1
            sum: mut = 0
            b = 0
            while b < 256:
                c := decodeField(cnt, b * 8, signedLittleEndianField(8))
                encodeField(cnt, b * 8, sum, littleEndianField(8))
                sum = sum + c
                b = b + 1
            i = 0
            while i < n:
                v := e2MatchCaseValue(program, s2, decodeField(idx, i * 8, signedLittleEndianField(8))) - minv
                d := (v / radix) % 256
                pos := decodeField(cnt, d * 8, signedLittleEndianField(8))
                encodeField(tmp, pos * 8, decodeField(idx, i * 8, signedLittleEndianField(8)), littleEndianField(8))
                encodeField(cnt, d * 8, pos + 1, littleEndianField(8))
                i = i + 1
            byteCopy(tmp, 0, idx, 0, n * 8)
            radix = radix * 256
    uniq: mut = 0
    i = 0
    for i in 0..n:
        ci := decodeField(idx, i * 8, signedLittleEndianField(8))
        keep: mut = 1
        if uniq > 0:
            prevI := decodeField(idx, (uniq - 1) * 8, signedLittleEndianField(8))
            if backendCaseValueAt(program, s2 + ci) == backendCaseValueAt(program, s2 + prevI):
                keep = 0
        if keep != 0:
            encodeField(idx, uniq * 8, ci, littleEndianField(8))
            uniq = uniq + 1
    return uniq

fn e2MatchCaseLabel(program: &CorearchProgram, ctarget: int) -> int?:
    if ctarget >= 0 && ctarget < backendInstructionCount(program):
        target := backendInstructionAt(program, ctarget)
        if target.op == BackendOpKind::Label:
            return target.first
    return none

// Resolve a conditional jump to label_no now when the label is known, else
// queue a pending patch at the rel32 field (jmp_pos + 2).
fn e2MatchDefaultLabel(program: &CorearchProgram, s2: int, s3: int) -> int?:
    for ci in 0..s3:
        if backendCaseKindAt(program, s2 + ci) == BackendCaseKind::Default:
            lbl := e2MatchCaseLabel(program, backendCaseTargetAt(program, s2 + ci))
            if lbl != none:
                return lbl
    return none

fn e2MatchCaseValue(program: &CorearchProgram, s2: int, ci: int) -> int:
    return backendCaseValueAt(program, s2 + ci)

// Return the table width (max-min+1) when the dense predicate holds, else 0.
// This is the single predicate shared by the plan channel, the emitter, and the
// rodata table writer. All target labels must resolve: the table stores absolute
// positions, so a missing label would desync code and data.
fn e2MatchTableSpan(program: &CorearchProgram, s2: int, s3: int) -> int:
    if s3 <= 0:
        return 0
    if e2MatchDefaultLabel(program, s2, s3) == none:
        return 0
    denseMinimum := 8
    idx := alloc((s3 + 1) * 8)
    n := e2MatchSortCases(program, s2, s3, idx)
    if n < denseMinimum:
        return 0
    for vi in 0..n:
        vci := decodeField(idx, vi * 8, signedLittleEndianField(8))
        vt := backendCaseTargetAt(program, s2 + vci)
        if e2MatchCaseLabel(program, vt) == none:
            return 0
    first := decodeField(idx, 0, signedLittleEndianField(8))
    last := decodeField(idx, (n - 1) * 8, signedLittleEndianField(8))
    span := e2MatchCaseValue(program, s2, last) - e2MatchCaseValue(program, s2, first) + 1
    if span <= 0:
        return 0
    if span > n * 2:
        return 0
    return span

fn e2LabelAbsPos(backend: &X86Backend, lbl: int?) -> int?:
    if lbl == none:
        return none
    found := x86RequiredVar(lbl)
    if found >= backend.labelAbsCap:
        return none
    position := decodeField(backend.labelAbs, found * 8, signedLittleEndianField(8))
    if position < 0:
        return none
    return position

fn e2MatchWriteTables(backend: &mut X86Backend, buf: string, roTablesStart: int) -> int:
    backend.matchTableRoCursor = 0
    tableBytes: mut = 0
    refCursor: mut = 0
    for fi in 0..backendFunctionCount(&backend.program):
        ist := backendFunctionInstrStart(&backend.program, fi)
        ic := backendFunctionInstrCount(&backend.program, fi)
        ii: mut = 0
        while ii < ic:
            inst := ist + ii
            matched := backendInstructionAt(&backend.program, inst)
            if matched.op == BackendOpKind::Match:
                s2 := matched.second
                s3 := matched.third
                span := e2MatchTableSpan(&backend.program, s2, s3)
                if span > 0:
                    idx := alloc((s3 + 1) * 8)
                    n := e2MatchSortCases(&backend.program, s2, s3, idx)
                    first := decodeField(idx, 0, signedLittleEndianField(8))
                    minv := e2MatchCaseValue(&backend.program, s2, first)
                    defaultLbl := e2MatchDefaultLabel(&backend.program, s2, s3)
                    tableId := backend.matchTableRoCursor
                    tableAbs := roTablesStart + tableBytes
                    defAbs := match e2LabelAbsPos(backend, defaultLbl):
                        | none => tableAbs
                        | found => found
                    vi: mut = 0
                    k: mut = 0
                    while k < span:
                        v := minv + k
                        targetAbs: mut = defAbs
                        if vi < n:
                            vci := decodeField(idx, vi * 8, signedLittleEndianField(8))
                            if e2MatchCaseValue(&backend.program, s2, vci) == v:
                                vt := backendCaseTargetAt(&backend.program, s2 + vci)
                                taOpt := e2LabelAbsPos(backend, e2MatchCaseLabel(&backend.program, vt))
                                if taOpt != none:
                                    targetAbs = x86RequiredVar(taOpt)
                                vi = vi + 1
                        e2Imm32(buf, tableAbs + k * 4, targetAbs - tableAbs)
                        k = k + 1
                    // Refs are appended in table-id order; advance one cursor
                    // instead of rescanning all refs for every table.
                    while refCursor < sequenceCount(backend.matchTableRefs):
                        if backend.matchTableRefs[refCursor].tableId >= tableId:
                            break
                        refCursor = refCursor + 1
                    while refCursor < sequenceCount(backend.matchTableRefs):
                        if backend.matchTableRefs[refCursor].tableId != tableId:
                            break
                        refPos := backend.matchTableRefs[refCursor].position
                        e2Imm32(buf, refPos + 3, tableAbs - (refPos + 7))
                        refCursor = refCursor + 1
                    backend.matchTableRoCursor = tableId + 1
                    tableBytes = tableBytes + span * 4
            ii = ii + 1
    return tableBytes

// Emit one IR instruction at absolute buffer position pos and return the bytes
// written. The emitter is single-pass: forward labels are queued in the pending
// table and resolved by IR_LABEL, and global/RIP-relative and allocator call
// sites are recorded for patching after the code layout is final. Returns 0 for
// opcodes with no machine-code effect.
fn x86RegisterBits(register: int) -> int:
    return register % 8

// Whether a variable can be addressed as [rbp+disp]. A global or a variable
// outside the current frame cannot: the table's slot form only names frame slots.
fn x86SlotAddressable(backend: &X86Backend, variable: int) -> bool:
    if variable < 0 || variable >= backendVarCount(&backend.program):
        return false
    if e2IsGlob(backend, variable):
        return false
    if variable < backend.varStart:
        return false
    match g2Slot(backend, variable):
        | SlotLocation::Register(<register: register>) => return false
        | SlotLocation::Frame(<offset: _>) => next
    return true

// Frame offset of a scratch slot. Scratch slots follow the function's variable
// slots, so the layout stays one formula with the frame size.
fn x86ScratchOffset(encoding: &HitEncoding, slot: int) -> int:
    return -(encoding.scratchBase + slot + 1) * 8

fn x86LoadValue(backend: &mut X86Backend, operand: HitOperand, buf: string, pos: int, register: int, encoding: &HitEncoding) -> int:
    return match operand.source:
        | HitOperandSource::Variable => e2LoadVar(backend, buf, pos, register, operand.value)
        | HitOperandSource::Scratch => e2Ld(buf, pos, register, SlotLocation::Frame(<offset: x86ScratchOffset(encoding, operand.value)>))
        | HitOperandSource::PoolSlot | HitOperandSource::EventOrdinal | HitOperandSource::EventLabel | HitOperandSource::Label | HitOperandSource::Literal => return Err X86Error::UnsupportedOperand(<slot: "load value", source: hitOperandSourceName(operand.source)>)

fn x86StoreValue(backend: &mut X86Backend, operand: HitOperand, buf: string, pos: int, register: int, encoding: &HitEncoding) -> int:
    return match operand.source:
        | HitOperandSource::Variable => e2StVar(backend, buf, pos, register, operand.value)
        | HitOperandSource::Scratch => e2St(buf, pos, register, SlotLocation::Frame(<offset: x86ScratchOffset(encoding, operand.value)>))
        | HitOperandSource::PoolSlot | HitOperandSource::EventOrdinal | HitOperandSource::EventLabel | HitOperandSource::Label | HitOperandSource::Literal => return Err X86Error::UnsupportedOperand(<slot: "store value", source: hitOperandSourceName(operand.source)>)

fn x86StoreReturn(backend: &mut X86Backend, operand: HitOperand, buf: string, pos: int, encoding: &HitEncoding) -> int:
    return match operand.source:
        | HitOperandSource::Variable => e2StoreRet(backend, buf, pos, operand.value)
        | HitOperandSource::Scratch => e2St(buf, pos, 0, SlotLocation::Frame(<offset: x86ScratchOffset(encoding, operand.value)>))
        | HitOperandSource::PoolSlot | HitOperandSource::EventOrdinal | HitOperandSource::EventLabel | HitOperandSource::Label | HitOperandSource::Literal => return Err X86Error::UnsupportedOperand(<slot: "return value", source: hitOperandSourceName(operand.source)>)

fn x86SlotOffset(backend: &X86Backend, operand: HitOperand, encoding: &HitEncoding) -> int:
    return match operand.source:
        | HitOperandSource::Variable =>
            match g2Slot(backend, operand.value):
                | SlotLocation::Frame(<offset: offset>) => offset
                | SlotLocation::Register(<register: register>) => return Err X86Error::UnsupportedOperand(<slot: "variable address", source: "register">)
        | HitOperandSource::Scratch => x86ScratchOffset(encoding, operand.value)
        | HitOperandSource::PoolSlot | HitOperandSource::EventOrdinal | HitOperandSource::EventLabel | HitOperandSource::Label | HitOperandSource::Literal => return Err X86Error::UnsupportedOperand(<slot: "variable address", source: hitOperandSourceName(operand.source)>)

// Whether an operand can be a [rbp+disp] address: a frame variable or a scratch
// slot. Globals and register-allocated variables cannot.
fn x86AddressableSlot(backend: &X86Backend, operand: HitOperand) -> bool:
    if x86SourceId(operand.source) == 1:
        return operand.value >= 0 && operand.value < scratchSlotCount()
    if x86SourceId(operand.source) != 0:
        return false
    return x86SlotAddressable(backend, operand.value)

// Whether a value fits the signed digit width of a step's immediate field.
// imm8/imm32 fields are sign-extended by the ISA, so the bound is signed.
fn x86ImmediateValueFits(step: &X86Step, value: int) -> bool:
    digits := match step.immSize:
        | none => return false
        | width => width
    if digits >= 8:
        return true
    limit: int, mut = 1
    bit: int, mut = 0
    while bit < digits * 8 - 1:
        limit *= 2
        bit += 1
    return value >= -limit && value <= limit - 1

// How many bytes a step's fixed head (prefixes, REX, opcode) occupies.
fn x86StepByteCount(step: &X86Step) -> int:
    count: mut = sequenceCount(step.prefix) + sequenceCount(step.opcode)
    if x86RexByte(step) != 0:
        count += 1
    return count

// A step's fixed bytes: legacy prefixes, the REX byte when the table declares
// extension bits, then the opcode. Returns how many bytes were written.
fn x86EmitStepBytes(step: &X86Step, buf: string, pos: int) -> int:
    written: int, mut = 0
    for byte in step.prefix:
        byteStore(buf, pos + written, byte)
        written += 1
    rex := x86RexByte(step)
    if rex != 0:
        byteStore(buf, pos + written, rex)
        written += 1
    for byte in step.opcode:
        byteStore(buf, pos + written, byte)
        written += 1
    return written

// [rbp+disp] for a frame slot. `dispSize` is the table's digit count; auto picks
// the narrow form when the displacement fits. Returns the bytes written.
fn x86EmitSlotAddress(step: &X86Step, buf: string, pos: int, register: int, displacement: int) -> int:
    digits := if step.dispSize != dispSizeAuto => step.dispSize
              else if displacement >= -128 && displacement <= 127 => dispSizeDisp8
              else => dispSizeDisp32
    if digits == dispSizeDisp8 && (displacement < -128 || displacement > 127):
        return Err X86Error::EncodingRuleViolated(<detail: "disp8 out of range">)
    addressingMode := if digits == dispSizeDisp8 => modDisp8 else => modDisp32
    written := emitModrm(buf, pos, addressingMode, x86RegisterBits(register), basePointerCode)
    encodeField(buf, pos + written, displacement, littleEndianField(digits))
    return written + digits

// The immediate field of a step. The width is the table's digit count.
fn x86EmitStepImmediate(step: &X86Step, buf: string, pos: int, value: int) -> int:
    digits := match step.immSize:
        | none => return Err X86Error::EncodingRuleViolated(<detail: "immediate size missing">)
        | width => width
    encodeField(buf, pos, value, littleEndianField(digits))
    return digits

// A step's relocation field plus the record the ELF layer resolves: an event
// ordinal, a label, a function name, or an external symbol.
fn x86EmitStepRelative(step: &X86Step, buf: string, pos: int, target: int, kind: HitRelocationKind, encoding: &mut HitEncoding) -> int:
    if step.relKind == none:
        return 0
    if step.relSize != relocationSize32:
        return Err X86Error::EncodingRuleViolated(<detail: "relocation size is not rel32">)
    validKind := match step.relKind:
        | none => false
        | found =>
            match found:
                | X86RelocationKind::Event => true
                | X86RelocationKind::Function => true
                | X86RelocationKind::External => true
    if validKind == false:
        return Err X86Error::EncodingRuleViolated(<detail: "relocation kind mismatch">)
    bytes := relocationSize32 / 8
    encodeField(buf, pos, 0, littleEndianField(bytes))
    hitRelocationAdd(encoding, kind, pos, target)
    return bytes

// A constant-pool load: the load step's bytes, mod=00 rm=101 (RIP-relative), and
// a displacement the ELF layer fills once rodata is final.
fn x86EmitPoolMove(step: &X86Step, buf: string, pos: int, register: int, slot: int, encoding: &mut HitEncoding) -> int:
    destination := x86EventRegister(step.modrmRegRole, "arithmetic destination")
    if x86RegisterBits(destination) != x86RegisterBits(register):
        return Err X86Error::EncodingRuleViolated(<detail: "pool move register mismatch">)
    written: mut = x86EmitStepBytes(step, buf, pos)
    written += emitModrm(buf, pos + written, modNoDisp, x86RegisterBits(destination), ripRelativeCode)
    encodeField(buf, pos + written, 0, littleEndianField(ripDisplacementBytes))
    hitPoolPatchAdd(encoding, pos, slot)
    return written + ripDisplacementBytes

// sub/nand: the first operand loads into the accumulator (a slot or the pool),
// the second into the glue's second register; the table's opcode follows with
// mod=3. Reads happen before the destination store, so an instruction whose
// destination is also an input still reads the old value.
fn x86EmitArithmetic(event: HitLoweredEvent, plan: &X86EventPlan, buf: string, pos: int, encoding: &mut HitEncoding, backend: &mut X86Backend) -> int:
    step := x86SingleStep(plan)
    first := hitRequiredOperand(event.first, "first", event.instruction)
    second := hitRequiredOperand(event.second, "second", event.instruction)
    destination := hitRequiredDestination(event.destination, "destination", event.instruction)
    if x86SourceId(second.source) != 0 && x86SourceId(second.source) != 1:
        return Err X86Error::UnsupportedOperand(<slot: "arithmetic second", source: hitOperandSourceName(second.source)>)
    accumulator := x86EventRegister(step.modrmRmRole, "arithmetic accumulator")
    secondRegister := x86EventRegister(step.modrmRegRole, "arithmetic second")
    firstBytes: int, mut = 0
    if x86SourceId(first.source) == 2:
        loadStep := match plan.poolLoadStep:
            | none => return Err X86Error::MissingPoolLoadStep(<instruction: event.instruction>)
            | found => found
        firstBytes = x86EmitPoolMove(&loadStep, buf, pos, accumulator, first.value, encoding)
    else:
        firstBytes = x86LoadValue(backend, first, buf, pos, accumulator, encoding)
    written: mut = firstBytes + x86LoadValue(backend, second, buf, pos + firstBytes, secondRegister, encoding)
    written += x86EmitStepBytes(step, buf, pos + written)
    written += emitModrm(buf, pos + written, modRegister, x86RegisterBits(secondRegister), x86RegisterBits(accumulator))
    written += x86StoreValue(backend, destination, buf, pos + written, accumulator, encoding)
    return written

// A pool load followed by the destination store. The loaded register follows the
// step's destination role, the same register the pool move's opcode names.
fn x86EmitPoolLoad(event: HitLoweredEvent, plan: &X86EventPlan, buf: string, pos: int, encoding: &mut HitEncoding, backend: &mut X86Backend) -> int:
    step := x86SingleStep(plan)
    first := hitRequiredOperand(event.first, "first", event.instruction)
    destination := hitRequiredDestination(event.destination, "destination", event.instruction)
    register := x86EventRegister(step.modrmRegRole, "step register")
    written: mut = x86EmitPoolMove(&step, buf, pos, register, first.value, encoding)
    written += x86StoreValue(backend, destination, buf, pos + written, register, encoding)
    return written

// A frame slot access: [rbp+disp] for a load (register side dst) or a store
// (register side val). A store loads its value first; a load stores its result
// after the access.
fn x86EmitMemory(event: HitLoweredEvent, plan: &X86EventPlan, buf: string, pos: int, encoding: &mut HitEncoding, backend: &mut X86Backend) -> int:
    step := x86SingleStep(plan)
    first := hitRequiredOperand(event.first, "first", event.instruction)
    register := x86EventRegister(step.modrmRegRole, "step register")
    valueLoad := if x86OperandIs(step.modrmRegRole, X86Role::Value) => x86LoadValue(backend, hitRequiredOperand(event.second, "second", event.instruction), buf, pos, register, encoding)
                 else => 0
    written: mut = valueLoad
    written += x86EmitStepBytes(step, buf, pos + written)
    written += x86EmitSlotAddress(step, buf, pos + written, register, x86SlotOffset(backend, first, encoding))
    resultStore := if x86OperandIs(step.modrmRegRole, X86Role::Destination) => x86StoreValue(backend, hitRequiredDestination(event.destination, "destination", event.instruction), buf, pos + written, register, encoding)
                    else => 0
    return written + resultStore

// The cst fixture: /digit + [rbp+disp] + immediate. The operand carries the
// immediate value; a table literal is the fallback.
fn x86EmitImmediate(event: HitLoweredEvent, plan: &X86EventPlan, buf: string, pos: int, encoding: &mut HitEncoding, backend: &mut X86Backend) -> int:
    step := x86SingleStep(plan)
    first := hitRequiredOperand(event.first, "first", event.instruction)
    destination := hitRequiredDestination(event.destination, "destination", event.instruction)
    digit := match step.modrmRegDigit:
        | none => return Err X86Error::EncodingRuleViolated(<detail: "memory emitter digit missing">)
        | value => value
    value := if x86SourceId(first.source) == 6 => first.value
             else => x86StepImmediateValue(step, first.value)
    written: mut = x86EmitStepBytes(step, buf, pos)
    written += x86EmitSlotAddress(step, buf, pos + written, digit, x86SlotOffset(backend, destination, encoding))
    written += x86EmitStepImmediate(step, buf, pos + written, value)
    return written

fn x86StepImmediateValue(step: &X86Step, fallback: int) -> int:
    return match step.immLiteral:
        | none => fallback
        | literal => literal

// The jump: the step's bytes and a rel32 the ELF layer resolves from the target
// event ordinal.
fn x86EmitJump(event: HitLoweredEvent, plan: &X86EventPlan, buf: string, pos: int, encoding: &mut HitEncoding, backend: &mut X86Backend) -> int:
    step := x86SingleStep(plan)
    first := hitRequiredOperand(event.first, "first", event.instruction)
    kind := match first.source:
        | HitOperandSource::Label => HitRelocationKind::Label
        | HitOperandSource::EventOrdinal => HitRelocationKind::Event
        | HitOperandSource::Variable | HitOperandSource::Scratch | HitOperandSource::PoolSlot | HitOperandSource::EventLabel | HitOperandSource::Literal => return Err X86Error::UnsupportedOperand(<slot: "event target", source: hitOperandSourceName(first.source)>)
    written: mut = x86EmitStepBytes(step, buf, pos)
    written += x86EmitStepRelative(step, buf, pos + written, first.value, kind, encoding)
    return written

// branch: load the condition into the accumulator, compare it with the case
// value, and jump to the true target. A false comparison falls through to the
// next event, so a chain of branches is a linear case scan.
fn x86EmitBranch(event: HitLoweredEvent, plan: &X86EventPlan, buf: string, pos: int, encoding: &mut HitEncoding, backend: &mut X86Backend) -> int:
    comparison := x86PlanStep(plan, 0)
    branch := x86PlanStep(plan, 1)
    condition := hitRequiredOperand(event.first, "first", event.instruction)
    value := hitRequiredOperand(event.second, "second", event.instruction)
    target := hitRequiredOperand(event.third, "third", event.instruction)
    if x86SourceId(condition.source) != 0 && x86SourceId(condition.source) != 1:
        return Err X86Error::UnsupportedOperand(<slot: "branch condition", source: hitOperandSourceName(condition.source)>)
    if x86SourceId(value.source) != 6:
        return Err X86Error::UnsupportedOperand(<slot: "branch value", source: hitOperandSourceName(value.source)>)
    register := x86EventRegister(comparison.modrmRmRole, "branch condition")
    digit := match comparison.modrmRegDigit:
        | none => return Err X86Error::EncodingRuleViolated(<detail: "comparison emitter digit missing">)
        | found => found
    kind := match target.source:
        | HitOperandSource::Label => HitRelocationKind::Label
        | HitOperandSource::EventOrdinal => HitRelocationKind::Event
        | HitOperandSource::Variable | HitOperandSource::Scratch | HitOperandSource::PoolSlot | HitOperandSource::EventLabel | HitOperandSource::Literal => return Err X86Error::UnsupportedOperand(<slot: "branch target", source: hitOperandSourceName(target.source)>)
    written: mut = x86LoadValue(backend, condition, buf, pos, register, encoding)
    written += x86EmitStepBytes(&comparison, buf, pos + written)
    written += emitModrm(buf, pos + written, modRegister, digit, x86RegisterBits(register))
    written += x86EmitStepImmediate(&comparison, buf, pos + written, value.value)
    written += x86EmitStepBytes(&branch, buf, pos + written)
    written += x86EmitStepRelative(&branch, buf, pos + written, target.value, kind, encoding)
    return written

// call: the retained call sequence runs around the table's call bytes. Argument
// dispatch, stack arguments, the call template, return-value storage and stack
// cleanup are the sequence; the kernel sees only the event operands.
fn x86EmitCall(event: HitLoweredEvent, plan: &X86EventPlan, buf: string, pos: int, encoding: &mut HitEncoding, backend: &mut X86Backend) -> int:
    step := x86SingleStep(plan)
    callee := hitRequiredOperand(event.first, "first", event.instruction)
    argumentCount := hitRequiredOperand(event.third, "third", event.instruction)
    firstArgument: int, mut = 0
    if event.second != none:
        firstArgument = hitRequiredOperand(event.second, "second", event.instruction).value
    if linuxSyscallHandled(backendStringAt(backend, callee.value)):
        return linuxSyscallEmit(backendStringAt(backend, callee.value), firstArgument, argumentCount.value, event.destination, buf, pos, backend, encoding)
    written: mut = csArgsDispatch(backend, buf, pos, 0, firstArgument, argumentCount.value)
    stackTotal := csStackCount(&backend.program, firstArgument, argumentCount.value)
    written = csStackArgs(backend, buf, pos, written, firstArgument, argumentCount.value)
    written += x86EmitStepBytes(step, buf, pos + written)
    written += x86EmitStepRelative(step, buf, pos + written, callee.value, HitRelocationKind::Function, encoding)
    if event.destination != none:
        written += x86StoreReturn(backend, hitRequiredDestination(event.destination, "destination", event.instruction), buf, pos + written, encoding)
    written = csStackCleanup(buf, pos, written, stackTotal)
    return written

// fnaddr: the address of a user function, encoded as lea r11,[rip+rel32] and
// patched by the Function relocation once code offsets are final.
fn x86EmitFnAddr(event: HitLoweredEvent, plan: &X86EventPlan, buf: string, pos: int, encoding: &mut HitEncoding, backend: &mut X86Backend) -> int:
    destination := hitRequiredDestination(event.destination, "destination", event.instruction)
    first := hitRequiredOperand(event.first, "first", event.instruction)
    written := e2LeaR11Rip(buf, pos, 0)
    hitRelocationAdd(encoding, HitRelocationKind::FunctionAddress, pos + 3, first.value)
    written += x86StoreValue(backend, destination, buf, pos + written, 11, encoding)
    return written

// callind: indirect call through a code pointer variable. Argument dispatch,
// stack arguments, return-value storage and cleanup reuse the call sequence.
fn x86EmitCallInd(event: HitLoweredEvent, plan: &X86EventPlan, buf: string, pos: int, encoding: &mut HitEncoding, backend: &mut X86Backend) -> int:
    callee := hitRequiredOperand(event.first, "first", event.instruction)
    argumentCount := hitRequiredOperand(event.third, "third", event.instruction)
    firstArgument: int, mut = 0
    if event.second != none:
        firstArgument = hitRequiredOperand(event.second, "second", event.instruction).value
    written: mut = csArgsDispatch(backend, buf, pos, 0, firstArgument, argumentCount.value)
    stackTotal := csStackCount(&backend.program, firstArgument, argumentCount.value)
    written = csStackArgs(backend, buf, pos, written, firstArgument, argumentCount.value)
    written += e2Ld(buf, pos + written, 11, SlotLocation::Frame(<offset: x86SlotOffset(backend, callee, encoding)>))
    written += e2CallReg64(buf, pos + written, 11)
    if event.destination != none:
        written += x86StoreReturn(backend, hitRequiredDestination(event.destination, "destination", event.instruction), buf, pos + written, encoding)
    written = csStackCleanup(buf, pos, written, stackTotal)
    return written

// movsd [slot], xmm0 for a variable or scratch destination.
fn x86DexStoreValue(backend: &mut X86Backend, operand: HitOperand, buf: string, pos: int, register: int, encoding: &HitEncoding) -> int:
    return match operand.source:
        | HitOperandSource::Variable =>
            if e2IsGlob(backend, operand.value):
                cp: mut = e2LeaGlob(backend, buf, pos, operand.value)
                // movsd [r11], xmm0: F2 41 0F 11 03
                byteStore(buf, pos + cp, 242)
                byteStore(buf, pos + cp + 1, 65)
                byteStore(buf, pos + cp + 2, 15)
                byteStore(buf, pos + cp + 3, 17)
                byteStore(buf, pos + cp + 4, 3)
                cp + 5
            else:
                match g2Slot(backend, operand.value):
                    | SlotLocation::Register(<register: _>) => return Err X86Error::UnsupportedOperand(<slot: "dex destination", source: "register">)
                    | SlotLocation::Frame(<offset: offset>) => e2SdStoreX(buf, pos, offset, register)
        | HitOperandSource::Scratch => e2SdStoreX(buf, pos, x86ScratchOffset(encoding, operand.value), register)
        | HitOperandSource::PoolSlot | HitOperandSource::EventOrdinal | HitOperandSource::EventLabel | HitOperandSource::Label | HitOperandSource::Literal => return Err X86Error::UnsupportedOperand(<slot: "dex destination", source: hitOperandSourceName(operand.source)>)

// i2f: load the integer into r10, cvtsi2sd xmm0, r10, store the double bits.
fn x86EmitI2F(event: HitLoweredEvent, plan: &X86EventPlan, buf: string, pos: int, encoding: &mut HitEncoding, backend: &mut X86Backend) -> int:
    first := hitRequiredOperand(event.first, "first", event.instruction)
    destination := hitRequiredDestination(event.destination, "destination", event.instruction)
    written := x86LoadValue(backend, first, buf, pos, 10, encoding)
    // cvtsi2sd xmm0, r10: F2 REX.WB 0F 2A /r.
    byteStore(buf, pos + written, 242)
    byteStore(buf, pos + written + 1, 73)
    byteStore(buf, pos + written + 2, 15)
    byteStore(buf, pos + written + 3, 42)
    byteStore(buf, pos + written + 4, 194)
    written += 5
    written += x86DexStoreValue(backend, destination, buf, pos + written, 0, encoding)
    return written

// f2i: load the double bits into xmm0, cvttsd2si r10, xmm0, store the integer.
fn x86EmitF2I(event: HitLoweredEvent, plan: &X86EventPlan, buf: string, pos: int, encoding: &mut HitEncoding, backend: &mut X86Backend) -> int:
    first := hitRequiredOperand(event.first, "first", event.instruction)
    destination := hitRequiredDestination(event.destination, "destination", event.instruction)
    written: mut = 0
    match first.source:
        | HitOperandSource::Variable => written = e2SdLdVar(backend, buf, pos, 0, first.value)
        | HitOperandSource::Scratch => written = e2SdLoadX(buf, pos, x86ScratchOffset(encoding, first.value), 0)
        | HitOperandSource::PoolSlot | HitOperandSource::EventOrdinal | HitOperandSource::EventLabel | HitOperandSource::Label | HitOperandSource::Literal => return Err X86Error::UnsupportedOperand(<slot: "dex source", source: hitOperandSourceName(first.source)>)
    // cvttsd2si r10, xmm0: F2 REX.WR 0F 2C /r.
    byteStore(buf, pos + written, 242)
    byteStore(buf, pos + written + 1, 76)
    byteStore(buf, pos + written + 2, 15)
    byteStore(buf, pos + written + 3, 44)
    byteStore(buf, pos + written + 4, 208)
    written += 5
    written += x86StoreValue(backend, destination, buf, pos + written, 10, encoding)
    return written

// Load a dex operand into xmm<n>.
fn x86DexLoadValue(backend: &mut X86Backend, operand: HitOperand, buf: string, pos: int, xmmn: int, encoding: &HitEncoding) -> int:
    return match operand.source:
        | HitOperandSource::Variable => e2SdLdVar(backend, buf, pos, xmmn, operand.value)
        | HitOperandSource::Scratch => e2SdLoadX(buf, pos, x86ScratchOffset(encoding, operand.value), xmmn)
        | HitOperandSource::PoolSlot | HitOperandSource::EventOrdinal | HitOperandSource::EventLabel | HitOperandSource::Label | HitOperandSource::Literal => return Err X86Error::UnsupportedOperand(<slot: "dex source", source: hitOperandSourceName(operand.source)>)

// addsd/subsd/mulsd/divsd xmm0, xmm1 with the first operand in xmm0.
fn x86EmitDexArithmetic(event: HitLoweredEvent, plan: &X86EventPlan, buf: string, pos: int, encoding: &mut HitEncoding, backend: &mut X86Backend, opcode: int) -> int:
    first := hitRequiredOperand(event.first, "first", event.instruction)
    second := hitRequiredOperand(event.second, "second", event.instruction)
    destination := hitRequiredDestination(event.destination, "destination", event.instruction)
    written := x86DexLoadValue(backend, first, buf, pos, 0, encoding)
    written += x86DexLoadValue(backend, second, buf, pos + written, 1, encoding)
    // F2 0F <op> C1: <op> xmm0, xmm1
    byteStore(buf, pos + written, 242)
    byteStore(buf, pos + written + 1, 15)
    byteStore(buf, pos + written + 2, opcode)
    byteStore(buf, pos + written + 3, 193)
    written += 4
    written += x86DexStoreValue(backend, destination, buf, pos + written, 0, encoding)
    return written

// ucomisd xmm0, xmm1 then a setcc + movzx so the destination sees 0/1.
fn x86EmitDexCompare(event: HitLoweredEvent, plan: &X86EventPlan, buf: string, pos: int, encoding: &mut HitEncoding, backend: &mut X86Backend) -> int:
    first := hitRequiredOperand(event.first, "first", event.instruction)
    second := hitRequiredOperand(event.second, "second", event.instruction)
    destination := hitRequiredDestination(event.destination, "destination", event.instruction)
    operation := hitRequiredOperand(event.third, "third", event.instruction).value
    setcc := match operation:
        | 0 => 148   // sete
        | 1 => 149   // setne
        | 2 => 146   // setb  (first < second)
        | 3 => 150   // setbe
        | 4 => 151   // seta
        | 5 => 147   // setae
        | _ => return Err X86Error::EncodingRuleViolated(<detail: "unknown dex comparison (instruction ${event.instruction})">)
    written := x86DexLoadValue(backend, first, buf, pos, 0, encoding)
    written += x86DexLoadValue(backend, second, buf, pos + written, 1, encoding)
    // ucomisd xmm0, xmm1: 66 0F 2E C1
    byteStore(buf, pos + written, 102)
    byteStore(buf, pos + written + 1, 15)
    byteStore(buf, pos + written + 2, 46)
    byteStore(buf, pos + written + 3, 193)
    written += 4
    // setcc al: 0F <setcc> C0
    byteStore(buf, pos + written, 15)
    byteStore(buf, pos + written + 1, setcc)
    byteStore(buf, pos + written + 2, 192)
    written += 3
    // movzx rax, al: 48 0F B6 C0
    byteStore(buf, pos + written, 72)
    byteStore(buf, pos + written + 1, 15)
    byteStore(buf, pos + written + 2, 182)
    byteStore(buf, pos + written + 3, 192)
    written += 4
    written += x86StoreValue(backend, destination, buf, pos + written, 0, encoding)
    return written

// extern: register argument dispatch, the big-int argument boundary in tagged
// mode, the table's call bytes with an external relocation, and the return value
// (boxed for a tagged int destination). Stack arguments are not pushed: the
// extern path never supported more than six integer arguments.
fn x86EmitExtern(event: HitLoweredEvent, plan: &X86EventPlan, buf: string, pos: int, encoding: &mut HitEncoding, backend: &mut X86Backend) -> int:
    step := x86SingleStep(plan)
    symbol := hitRequiredOperand(event.first, "first", event.instruction)
    argumentCount := hitRequiredOperand(event.third, "third", event.instruction)
    firstArgument: int, mut = 0
    if event.second != none:
        firstArgument = hitRequiredOperand(event.second, "second", event.instruction).value
    written: mut = csArgsDispatch(backend, buf, pos, 0, firstArgument, argumentCount.value)
    if backend.bigEnabled && argumentCount.value > 0:
        written += x86EmitExternBigIntArguments(backend, buf, pos + written, firstArgument, argumentCount.value)
    written += x86EmitStepBytes(step, buf, pos + written)
    written += x86EmitStepRelative(step, buf, pos + written, symbol.value, HitRelocationKind::External, encoding)
    if event.destination != none:
        destination := hitRequiredDestination(event.destination, "destination", event.instruction)
        if backend.bigEnabled && x86SourceId(destination.source) == 0 && backendVarTypeKind(&backend.program, destination.value) == BackendTypeKind::Int:
            written += e2BigBoxRax(backend, buf, pos + written, 0)
        written += x86StoreReturn(backend, destination, buf, pos + written, encoding)
    return written

fn x86EmitExternBigIntArguments(backend: &mut X86Backend, buf: string, pos: int, firstArgument: int, argumentCount: int) -> int:
    written: mut = e2BigSubRsp(buf, pos, 48)
    written += e2BigStoreRsp(buf, pos + written, 0, 7)
    written += e2BigStoreRsp(buf, pos + written, 8, 6)
    written += e2BigStoreRsp(buf, pos + written, 16, 2)
    written += e2BigStoreRsp(buf, pos + written, 24, 1)
    written += e2BigStoreRsp(buf, pos + written, 32, 8)
    written += e2BigStoreRsp(buf, pos + written, 40, 9)
    for index in 0..argumentCount:
        if index < 6 && backendVarTypeKind(&backend.program, firstArgument + index) == BackendTypeKind::Int:
            written += e2BigConvertStack(backend, buf, pos + written, index * 8)
    written += e2BigLoadRsp(backend, buf, pos + written, 0, 7)
    written += e2BigLoadRsp(backend, buf, pos + written, 8, 6)
    written += e2BigLoadRsp(backend, buf, pos + written, 16, 2)
    written += e2BigLoadRsp(backend, buf, pos + written, 24, 1)
    written += e2BigLoadRsp(backend, buf, pos + written, 32, 8)
    written += e2BigLoadRsp(backend, buf, pos + written, 40, 9)
    written += e2BigAddRsp(buf, pos + written, 48)
    return written

// return: the table's ret event names the return; the instance's realization is
// the retained return sequence (store the value, jump to the epilogue). The
// epilogue emits the actual ret, so the template C3 is not emitted here.
fn x86EmitReturn(event: HitLoweredEvent, plan: &X86EventPlan, buf: string, pos: int, encoding: &mut HitEncoding, backend: &mut X86Backend) -> int:
    x86SingleStep(plan)
    value: int, mut = -1
    if event.first != none:
        operand := hitRequiredOperand(event.first, "first", event.instruction)
        if x86SourceId(operand.source) != 0:
            return Err X86Error::UnsupportedOperand(<slot: "return value", source: hitOperandSourceName(operand.source)>)
        value = operand.value
    return csRetValue(backend, buf, pos, 0, value)

// One event, dispatched by the plan's class.
// A string constant: intern the string in rodata, load its absolute address with
// a RIP-relative LEA, and store it in the destination. The LEA displacement is
// patched once rodata is laid out.
fn x86EmitStringConst(event: HitLoweredEvent, plan: &X86EventPlan, buf: string, pos: int, encoding: &mut HitEncoding, backend: &mut X86Backend) -> int:
    x86SingleStep(plan)
    first := hitRequiredOperand(event.first, "first", event.instruction)
    destination := hitRequiredDestination(event.destination, "destination", event.instruction)
    offset := g2StrOff(backend, first.value)
    written: mut = e2Lr(buf, pos, 0)
    // The ELF layer patches the disp32 at patch.position + 3, so the patch
    // record names the instruction start, not the displacement byte.
    backend.rodataRefPatches = x86PatchAdd(backend.rodataRefPatches, pos, offset)
    written += x86StoreValue(backend, destination, buf, pos + written, 10, encoding)
    return written

// Take the address of a variable. Locals get lea reg,[rbp+disp]; globals get
// lea reg,[rip+slot] plus a RIP patch. The address lands in the destination slot.
fn x86EmitRef(event: HitLoweredEvent, plan: &X86EventPlan, buf: string, pos: int, encoding: &mut HitEncoding, backend: &mut X86Backend) -> int:
    step := x86SingleStep(plan)
    first := hitRequiredOperand(event.first, "first", event.instruction)
    destination := hitRequiredDestination(event.destination, "destination", event.instruction)
    written: int, mut = 0
    register: int, mut = 0
    if e2IsGlob(backend, first.value):
        written = e2LeaGlob(backend, buf, pos, first.value)
        register = 11
    else:
        written = emitRex(buf, pos, 1, 1, 0, 0)
        byteStore(buf, pos + written, 141)
        written += 1
        written += x86EmitSlotAddress(step, buf, pos + written, 10, x86SlotOffset(backend, first, encoding))
        register = 10
    written += x86StoreValue(backend, destination, buf, pos + written, register, encoding)
    return written

// Allocate: size in rdi, call the backend-emitted allocator, keep rax. The call
// site is patched by elfGen once the allocator body has a final position.
fn x86EmitAlloc(event: HitLoweredEvent, plan: &X86EventPlan, buf: string, pos: int, encoding: &mut HitEncoding, backend: &mut X86Backend) -> int:
    x86SingleStep(plan)
    sizeOperand := hitRequiredOperand(event.first, "first", event.instruction)
    destination := hitRequiredDestination(event.destination, "destination", event.instruction)
    written: int, mut = 0
    if sizeOperand.value >= 0 && sizeOperand.value <= 2147483647:
        byteStore(buf, pos, 191)            // mov edi, imm32
        written = 1
        written += e2Imm32(buf, pos + 1, sizeOperand.value)
    else:
        written = emitRex(buf, pos, 1, 0, 0, 7)
        byteStore(buf, pos + written, 191)  // mov rdi, imm64
        written += 1
        written += e2Imm64(buf, pos + written, sizeOperand.value)
    callPos := pos + written
    byteStore(buf, callPos, 232)            // call rel32
    e2Imm32(buf, callPos + 1, 0)
    backend.allocPatches = [...backend.allocPatches, callPos]
    written += 5
    written += x86StoreValue(backend, destination, buf, pos + written, 0, encoding)
    return written

// A hard trap: execution does not continue. Bounds violations land here.
fn x86EmitTrap(event: HitLoweredEvent, plan: &X86EventPlan, buf: string, pos: int, encoding: &mut HitEncoding, backend: &mut X86Backend) -> int:
    x86SingleStep(plan)
    byteStore(buf, pos, 15)          // 0F
    byteStore(buf, pos + 1, 11)      // 0B ud2
    return 2

fn x86EmitIndirectLoad(event: HitLoweredEvent, plan: &X86EventPlan, buf: string, pos: int, encoding: &mut HitEncoding, backend: &mut X86Backend) -> int:
    x86SingleStep(plan)
    first := hitRequiredOperand(event.first, "first", event.instruction)
    destination := hitRequiredDestination(event.destination, "destination", event.instruction)
    written := x86LoadValue(backend, first, buf, pos, 11, encoding)
    written += e2LoadAtReg64(buf, pos + written, 0, 11)
    written += x86StoreValue(backend, destination, buf, pos + written, 0, encoding)
    return written

fn x86EmitIndirectStore(event: HitLoweredEvent, plan: &X86EventPlan, buf: string, pos: int, encoding: &mut HitEncoding, backend: &mut X86Backend) -> int:
    x86SingleStep(plan)
    first := hitRequiredOperand(event.first, "first", event.instruction)
    second := hitRequiredOperand(event.second, "second", event.instruction)
    written := x86LoadValue(backend, first, buf, pos, 11, encoding)
    written += x86LoadValue(backend, second, buf, pos + written, 0, encoding)
    written += e2StoreAtReg64(buf, pos + written, 11, 0)
    return written

fn x86EmitEvent(event: HitLoweredEvent, plan: &X86EventPlan, buf: string, pos: int, encoding: &mut HitEncoding, backend: &mut X86Backend) -> int:
    return match plan.class:
        | X86EventClass::Arithmetic => x86EmitArithmetic(event, plan, buf, pos, encoding, backend)
        | X86EventClass::Branch => x86EmitBranch(event, plan, buf, pos, encoding, backend)
        | X86EventClass::Call => x86EmitCall(event, plan, buf, pos, encoding, backend)
        | X86EventClass::Extern => x86EmitExtern(event, plan, buf, pos, encoding, backend)
        | X86EventClass::Return => x86EmitReturn(event, plan, buf, pos, encoding, backend)
        | X86EventClass::PoolLoad => x86EmitPoolLoad(event, plan, buf, pos, encoding, backend)
        | X86EventClass::Memory => x86EmitMemory(event, plan, buf, pos, encoding, backend)
        | X86EventClass::IndirectLoad => x86EmitIndirectLoad(event, plan, buf, pos, encoding, backend)
        | X86EventClass::IndirectStore => x86EmitIndirectStore(event, plan, buf, pos, encoding, backend)
        | X86EventClass::Jump => x86EmitJump(event, plan, buf, pos, encoding, backend)
        | X86EventClass::Immediate => x86EmitImmediate(event, plan, buf, pos, encoding, backend)
        | X86EventClass::StringConst => x86EmitStringConst(event, plan, buf, pos, encoding, backend)
        | X86EventClass::Ref => x86EmitRef(event, plan, buf, pos, encoding, backend)
        | X86EventClass::Alloc => x86EmitAlloc(event, plan, buf, pos, encoding, backend)

        | X86EventClass::Trap => x86EmitTrap(event, plan, buf, pos, encoding, backend)
        | X86EventClass::FnAddr => x86EmitFnAddr(event, plan, buf, pos, encoding, backend)
        | X86EventClass::CallInd => x86EmitCallInd(event, plan, buf, pos, encoding, backend)
        | X86EventClass::I2F => x86EmitI2F(event, plan, buf, pos, encoding, backend)
        | X86EventClass::F2I => x86EmitF2I(event, plan, buf, pos, encoding, backend)
        | X86EventClass::DexAdd => x86EmitDexArithmetic(event, plan, buf, pos, encoding, backend, 88)
        | X86EventClass::DexSub => x86EmitDexArithmetic(event, plan, buf, pos, encoding, backend, 92)
        | X86EventClass::DexMul => x86EmitDexArithmetic(event, plan, buf, pos, encoding, backend, 89)
        | X86EventClass::DexDiv => x86EmitDexArithmetic(event, plan, buf, pos, encoding, backend, 94)
        | X86EventClass::DexCompare => x86EmitDexCompare(event, plan, buf, pos, encoding, backend)

// Emit one instruction through the table. There is one emitter in table mode: an
// instruction the lowering layer did not cover, or an event whose plan the table
// cannot produce, is an error. It never falls back to the old encoder.
fn emitInstrTabled(instrIdx: int, buf: string, pos: int, table: &X86Table, encoding: &mut HitEncoding, backend: &mut X86Backend) -> int:
    available := hitEventsFor(encoding, instrIdx)
    if available == none:
        rule := match hitUncoveredRule(encoding, instrIdx):
            | none => "unknown"
            | found => found
        return Err X86Error::InstructionUncovered(<instruction: instrIdx, rule: rule>)
    range := hitEventRangeOf(available, instrIdx)
    loaded := table
    plans: [X86EventPlan], mut = []
    offset: mut = 0
    while offset < range.count:
        event := hitEventAt(encoding, range.start + offset)
        poolLoad := x86EventPoolFirst(event)
        plan := match x86EventPlanOf(loaded, event.id, poolLoad):
            | none =>
                rule := match hitUncoveredRule(encoding, instrIdx):
                    | none => "unknown"
                    | found => found
                return Err X86Error::InstructionUncovered(<instruction: instrIdx, rule: rule>)
            | found => found
        plans = [...plans, plan]
        offset = offset + 1
    written: int, mut = 0
    for offset in 0..range.count:
        event := hitEventAt(encoding, range.start + offset)
        hitEventPositionSet(encoding, range.start + offset, pos + written)
        plan := plans[offset]
        written += x86EmitEvent(event, &plan, buf, pos + written, encoding, &mut backend)
        encoding.tabledCount += 1
    return written
