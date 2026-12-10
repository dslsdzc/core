// === frame.cr ===
// x86-64 function frames: exact byte size, prologue and epilogue.
//
// Frame size has one source: frameSize(variableCount, optLevel). The Phase 2
// dry run and the Phase 3 sub rsp immediate both call it. frameOverhead is the
// exact prologue+epilogue byte count; Phase 3 recomputes positions from the
// emitted bytes.
//
// Every instruction is emitted through a named helper. The prologue and
// epilogue express intent (save callee registers, reserve the frame, restore)
// without naming opcodes or displacements.

// Registers the frame addresses.
frameRsp : int = 4
frameRbp : int = 5
frameRbx : int = 3
frameRdi : int = 7
frameRsi : int = 6
frameRdx : int = 2
frameRcx : int = 1
frameR8 : int = 8
frameR9 : int = 9
frameR10 : int = 10
frameR11 : int = 11
frameR12 : int = 12
frameR13 : int = 13
frameR14 : int = 14
frameR15 : int = 15

// The ABI register sequences. The two classes are independent: integer-like
// arguments take the next general register, floating-point arguments the next
// XMM register.
frameIntegerArgumentRegisters : [int] = [frameRdi, frameRsi, frameRdx, frameRcx, frameR8, frameR9]
frameFloatingArgumentRegisters : [int] = [0, 1, 2, 3, 4, 5, 6, 7]

// Saved before the frame pointer is set up, restored after it is dropped.
frameCalleeSavedRegisters : [int] = [frameRbx, frameR12, frameR13, frameR14, frameR15]
frameCalleeSavedRestore : [int] = [frameRbp, frameR15, frameR14, frameR13, frameR12, frameRbx]

// ── Instruction emitters ──

fn framePush(buf: string, pos: int, register: int) -> int:
    #ensure(match result: | Ok(value) => value == 1)
    #check(register >= 0)
    #check(register <= 15)
    written := emitRex(buf, pos, 0, 0, 0, register / 8)
    byteStore(buf, pos + written, 80 + register % 8)
    return written + 1

fn framePop(buf: string, pos: int, register: int) -> int:
    #check(register >= 0)
    #check(register <= 15)
    written := emitRex(buf, pos, 0, 0, 0, register / 8)
    byteStore(buf, pos + written, 88 + register % 8)
    return written + 1

// A whole register sequence in one call: the prologue and epilogue name the
// sequence, not each push/pop.
fn framePushAll(buf: string, pos: int, registers: [int]) -> int:
    writePos: mut = pos
    for register in registers:
        writePos = writePos + framePush(buf, writePos, register)
    return writePos

fn framePopAll(buf: string, pos: int, registers: [int]) -> int:
    writePos: mut = pos
    for register in registers:
        writePos = writePos + framePop(buf, writePos, register)
    return writePos

fn frameMovRegReg(buf: string, pos: int, destination: int, source: int) -> int:
    written: mut = emitRex(buf, pos, 1, source / 8, 0, destination / 8)
    byteStore(buf, pos + written, 137)  // 89 /r
    written += 1
    written += emitModrm(buf, pos + written, 3, source % 8, destination % 8)
    return written

// Adjust rsp by size: 83 /digit ib when the immediate fits, else 81 /digit id.
fn frameAdjustRsp(buf: string, pos: int, digit: int, size: int) -> int:
    written: mut = emitRex(buf, pos, 1, 0, 0, 0)
    if size > 0 && size <= 127:
        byteStore(buf, pos + written, 131)  // 83
        written += 1
        written += emitModrm(buf, pos + written, 3, digit, frameRsp)
        byteStore(buf, pos + written, size)
        return written + 1
    byteStore(buf, pos + written, 129)      // 81
    written += 1
    written += emitModrm(buf, pos + written, 3, digit, frameRsp)
    encodeField(buf, pos + written, size, littleEndianField(4))
    return written + 4

fn frameSubRsp(buf: string, pos: int, size: int) -> int: frameAdjustRsp(buf, pos, 5, size)

fn frameAddRsp(buf: string, pos: int, size: int) -> int: frameAdjustRsp(buf, pos, 0, size)

// mov [rbp+disp], register (0x89) or mov register, [rbp+disp] (0x8B).
fn frameRbpMemory(buf: string, pos: int, opcode: int, register: int, displacement: int) -> int:
    #check(register >= 0)
    #check(register <= 15)
    written: mut = emitRex(buf, pos, 1, register / 8, 0, 0)
    byteStore(buf, pos + written, opcode)
    written += 1
    if displacement >= -128 && displacement <= 127:
        written += emitModrm(buf, pos + written, 1, register % 8, frameRbp)
        byteStore(buf, pos + written, displacement)
        return written + 1
    written += emitModrm(buf, pos + written, 2, register % 8, frameRbp)
    encodeField(buf, pos + written, displacement, littleEndianField(4))
    return written + 4

fn frameStoreRbp(buf: string, pos: int, register: int, displacement: int) -> int:
    return frameRbpMemory(buf, pos, 137, register, displacement)

fn frameLoadRbp(buf: string, pos: int, register: int, displacement: int) -> int:
    return frameRbpMemory(buf, pos, 139, register, displacement)

fn frameRet(buf: string, pos: int) -> int:
    #ensure(match result: | Ok(value) => value == 1)
    byteStore(buf, pos, 195)
    return 1

// ── Frame size ──

fn frameSize(variableCount: int, optLevel: int) -> int:
    #check(variableCount >= 0)
    #ensure(match result: | Ok(value) => value % 16 == 0 || value % 16 == 8)
    size: mut = variableCount * 8
    remainder := size % 16
    if optLevel >= 1:
        if remainder != 8:
            padding: mut = 8 - remainder
            if padding < 0:
                padding = padding + 16
            size = size + padding
    else:
        if remainder != 0:
            size = size + (16 - remainder)
    return size

fn frameOverhead(stackSize: int, optLevel: int) -> int:
    size: mut = szPushRbp() + szMovRbpRsp()
    if optLevel >= 1:
        size = size + szCalleeSavedPush() + szCalleeSavedPop()
    size = size + szSubRsp(stackSize)
    size = size + szAddRsp(stackSize) + szPopRbp() + szRet()
    return size

// ── Prologue ──

fn framePrologue(backend: &mut X86Backend, stackSize: int, buf: string, pos: int) -> int:
    savedRegisters := if backend.optLevel >= 1 => frameCalleeSavedRegisters else => []
    writePos: mut = framePushAll(buf, pos, savedRegisters)
    writePos = writePos + framePush(buf, writePos, frameRbp)
    writePos = writePos + frameMovRegReg(buf, writePos, frameRbp, frameRsp)
    backend.subRspPos = writePos
    if stackSize > 0:
        writePos = writePos + frameSubRsp(buf, writePos, stackSize)
    return writePos

// ── Epilogue ──

fn frameEpilogue(stackSize: int, buf: string, pos: int, backend: &mut X86Backend) -> int:
    writePos: mut = pos
    epiloguePosition := writePos
    for patchPosition in backend.retPatches:
        encodeField(buf, patchPosition + 1, epiloguePosition - (patchPosition + 5), littleEndianField(4))
    backend.retPatches = []

    if stackSize > 0:
        if backend.subRspPos != none:
            patchPosition := x86RequiredVar(backend.subRspPos)
            if stackSize > 127:
                encodeField(buf, patchPosition + 3, stackSize, littleEndianField(4))
            else:
                byteStore(buf, patchPosition + 3, stackSize)
        writePos = writePos + frameAddRsp(buf, writePos, stackSize)

    restoredRegisters := if backend.optLevel >= 1 => frameCalleeSavedRestore else => [frameRbp]
    // framePopAll returns the absolute write position, not a byte count.
    writePos = framePopAll(buf, writePos, restoredRegisters)
    writePos = writePos + frameRet(buf, writePos)
    return writePos
