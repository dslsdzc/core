// === callseq.cr ===
// SysV AMD64 call sequences for the Linux OS axis.
//
// Entry points:
//   1. cs_args_dispatch: register argument dispatch. int args use rdi, rsi, rdx,
//      rcx, r8, r9; binary64 args use xmm0-xmm7. Each class is numbered
//      independently. Used by IR_CALL and IR_CALL_EXTERN.
//   2. cs_arg_on_stack, cs_stack_count, cs_stack_args: stack argument test, count,
//      and push. Int args from the 7th and binary64 from the 9th go on the stack,
//      pushed right to left. The test and count share cs_arg_on_stack.
//   3. cs_stack_cleanup: add rsp after a call. It uses a 4-byte immediate when the
//      byte count is at most 127, otherwise a 7-byte form.
//   4. cs_ret_value: IR_RETURN value sequence, ret_patch registration, and jump
//      placeholder. TI_DEX returns in xmm0; a tagged local goes through tag read
//      path A.
//   5. cs_call_direct: direct call by name through backend.funcOffsets, or external
//      relocation when not found; stores the return value when d >= 0.
//
// IR_CALL uses the stack helpers. IR_CALL_EXTERN only dispatches
// registers and does not push stack arguments or clean the stack. This is
// existing behavior; more than six integer extern arguments remain unsupported.
// IR_HOTPATCH_ROUTE keeps its own external placeholder and does not use
// cs_call_direct.
//
// buf is the byte buffer, pos is the absolute buffer position of this IR
// instruction, and cp is the number of bytes already emitted relative to pos.
// Each function returns the new cp. Calls look like
// cp = cs_xxx(buf, pos, cp, ...).
//
// Depends on instr.cr for encoding primitives and g2_slot, and the shared x86
// patch and global arrays.

// ── SysV AMD64 argument classification ──
// Integer-like and floating-point arguments take registers from two independent
// sequences. The classification folds a register-file state; caller and callee
// share it, so both sides agree where every argument lives.
enum SysVArgumentLocation:
    | Gp(<register: int>)
    | Xmm(<register: int>)
    | Stack(<offset: int>)

type SysVRegisterState = <
    general: int
    floating: int
    stackBytes: int
>

type SysVClassified = <
    location: SysVArgumentLocation
    state: SysVRegisterState
>

fn sysVClassifyFloating(state: SysVRegisterState) -> SysVClassified:
    if state.floating < sequenceCount(frameFloatingArgumentRegisters):
        return <location: SysVArgumentLocation::Xmm(<register: frameFloatingArgumentRegisters[state.floating]>), state: state... { floating: state.floating + 1 }>
    return <location: SysVArgumentLocation::Stack(<offset: state.stackBytes>), state: state... { stackBytes: state.stackBytes + 8 }>

fn sysVClassifyGeneral(state: SysVRegisterState) -> SysVClassified:
    if state.general < sequenceCount(frameIntegerArgumentRegisters):
        register := frameIntegerArgumentRegisters[state.general]
        classified := <location: SysVArgumentLocation::Gp(<register: register>), state: state... { general: state.general + 1 }>
        return classified
    return <location: SysVArgumentLocation::Stack(<offset: state.stackBytes>), state: state... { stackBytes: state.stackBytes + 8 }>

fn sysVClassify(kind: BackendTypeKind, state: SysVRegisterState) -> SysVClassified:
    return match kind:
        | BackendTypeKind::Dex => sysVClassifyFloating(state)
        | BackendTypeKind::DexS => sysVClassifyFloating(state)
        | BackendTypeKind::Int | BackendTypeKind::Bool | BackendTypeKind::Char | BackendTypeKind::Str | BackendTypeKind::Dyn | BackendTypeKind::Unit | BackendTypeKind::Other => sysVClassifyGeneral(state)

fn sysVArgumentSlots(program: &CorearchProgram, firstArgument: int, count: int) -> [SysVArgumentLocation]:
    #check(count >= 0)
    state: mut = <general: 0, floating: 0, stackBytes: 16>
    locations: [SysVArgumentLocation], mut = []
    for offset in 0..count:
        kind := backendVarTypeKind(program, firstArgument + offset)
        classified := sysVClassify(kind, state)
        locations = [...locations, classified.location]
        state = classified.state
    return locations

// Callee side: save incoming parameters into their slots, then load the ones the
// GPR allocator placed in registers. XMM-class values are stored, never loaded.
fn sysVEnterFunction(backend: &mut X86Backend, variableStart: int, parameterCount: int, buf: string, pos: int) -> int:
    writePos: mut = pos
    locations := sysVArgumentSlots(&backend.program, variableStart, parameterCount)
    parameter: mut = 0
    while parameter < parameterCount:
        slot := -(variableStart + parameter + 1 - backend.varStart) * 8
        match locations[parameter]:
            | SysVArgumentLocation::Gp(<register: register>) =>
                writePos = writePos + frameStoreRbp(buf, writePos, register, slot)
            | SysVArgumentLocation::Xmm(<register: register>) =>
                writePos = writePos + e2SdStoreX(buf, writePos, slot, register)
            | SysVArgumentLocation::Stack(<offset: offset>) =>
                stackOffset: mut = offset
                if backend.optLevel >= 1:
                    stackOffset = stackOffset + 40
                kind := backendVarTypeKind(&backend.program, variableStart + parameter)
                if kind == BackendTypeKind::Dex || kind == BackendTypeKind::DexS:
                    writePos = writePos + e2SdLoad(buf, writePos, stackOffset)
                    writePos = writePos + e2SdStore(buf, writePos, slot)
                else:
                    writePos = writePos + frameLoadRbp(buf, writePos, frameR10, stackOffset)
                    writePos = writePos + frameStoreRbp(buf, writePos, frameR10, slot)
        parameter = parameter + 1
    if backend.optLevel >= 1:
        for parameter in 0..parameterCount:
            match locations[parameter]:
                | SysVArgumentLocation::Gp(<register: register>) =>
                    allocated := getRegForVar(backend, variableStart + parameter)
                    if allocated != none:
                        slot := -(variableStart + parameter + 1 - backend.varStart) * 8
                        writePos = writePos + frameLoadRbp(buf, writePos, x86RequiredVar(allocated), slot)
                | SysVArgumentLocation::Xmm(<register: _>) => next
                | SysVArgumentLocation::Stack(<offset: _>) => next
    return writePos

// Estimated parameter-save bytes for the dry-run total.
fn sysVParameterSaveSize(program: &CorearchProgram, firstArgument: int, count: int) -> int:
    locations := sysVArgumentSlots(program, firstArgument, count)
    size: mut = 0
    for location in locations:
        match location:
            | SysVArgumentLocation::Gp(<register: register>) =>
                size = size + szSaveParam()
            | SysVArgumentLocation::Xmm(<register: register>) =>
                size = size + szSaveXmmParam()
            | SysVArgumentLocation::Stack(<offset: offset>) =>
                size = size + szSaveStackParam()
    return size

// Caller side: load register arguments; stack arguments are pushed by csStackArgs.
fn csArgsDispatch(backend: &mut X86Backend, buf: string, pos: int, cp: int, firstArgument: int, argumentCount: int) -> int:
    writePos: mut = cp
    locations := sysVArgumentSlots(&backend.program, firstArgument, argumentCount)
    for index in 0..argumentCount:
        match locations[index]:
            | SysVArgumentLocation::Gp(<register: register>) =>
                writePos = writePos + e2LoadVar(backend, buf, pos + writePos, register, firstArgument + index)
            | SysVArgumentLocation::Xmm(<register: register>) =>
                writePos = writePos + e2SdLdVar(backend, buf, pos + writePos, register, firstArgument + index)
            | SysVArgumentLocation::Stack(<offset: offset>) =>
                next
    return writePos

fn csStackCount(program: &CorearchProgram, firstArgument: int, argumentCount: int) -> int:
    locations := sysVArgumentSlots(program, firstArgument, argumentCount)
    count: mut = 0
    for location in locations:
        match location:
            | SysVArgumentLocation::Stack(<offset: offset>) => count = count + 1
            | SysVArgumentLocation::Gp(<register: _>) => next
            | SysVArgumentLocation::Xmm(<register: _>) => next
    return count

// Push stack arguments right to left, so at the call [rsp] is the first stack
// argument.
fn csStackArgs(backend: &mut X86Backend, buf: string, pos: int, cp: int, firstArgument: int, argumentCount: int) -> int:
    writePos: mut = cp
    locations := sysVArgumentSlots(&backend.program, firstArgument, argumentCount)
    for step in 0..argumentCount:
        index := argumentCount - 1 - step
        match locations[index]:
            | SysVArgumentLocation::Stack(<offset: offset>) =>
                kind := backendVarTypeKind(&backend.program, firstArgument + index)
                match kind:
                    | BackendTypeKind::Dex =>
                        writePos = writePos + e2SdLdVar(backend, buf, pos + writePos, 0, firstArgument + index)
                        writePos = writePos + e2PushXmm0(buf, pos + writePos)
                    | BackendTypeKind::DexS =>
                        writePos = writePos + e2SdLdVar(backend, buf, pos + writePos, 0, firstArgument + index)
                        writePos = writePos + e2PushXmm0(buf, pos + writePos)
                    | BackendTypeKind::Int | BackendTypeKind::Bool | BackendTypeKind::Char | BackendTypeKind::Str | BackendTypeKind::Dyn | BackendTypeKind::Unit | BackendTypeKind::Other =>
                        writePos = writePos + e2LoadVar(backend, buf, pos + writePos, frameR10, firstArgument + index)
                        writePos = writePos + e2PushReg(buf, pos + writePos, 10)
            | SysVArgumentLocation::Gp(<register: _>) => next
            | SysVArgumentLocation::Xmm(<register: _>) => next
    return writePos

// Stack cleanup, shared by IR_CALL.
// Restore rsp after the call with add rsp, stack_count*8. Use the 4-byte form
// (48 83 C4 imm8) when the byte count is at most 127, otherwise the 7-byte form
// (48 81 C4 imm32). Returns the new cp.
fn csStackCleanup(buf: string, pos: int, cp: int, stackCount: int) -> int:
    if stackCount > 0:
        stackBytes := stackCount * 8
        if stackBytes <= 127:
            cp = cp + e2AddRspImm8(buf, pos + cp, stackBytes)
        else:
            cp = cp + e2AddRspImm32(buf, pos + cp, stackBytes)
    return cp

// IR_RETURN value sequence, ret_patch registration, and jump placeholder.
// When s1 < 0 there is no value; only ret_patch is registered, and the epilogue
// patches the jmp. Returns the new cp.
fn csRetValue(backend: &mut X86Backend, buf: string, pos: int, cp: int, s1: int) -> int:
    if s1 >= 0:
        if e2IsGlob(backend, s1):
            // The global branch dispatches by type. Do not move the dex test
            // earlier: a global dex return uses xmm0, not rax. Global dex returns
            // are currently unreachable because return sites are scaled and s1 is
            // always a temporary; this ordering is an invariant guard.
            if backendVarTypeKind(&backend.program, s1) == BackendTypeKind::Dex:
                cp = cp + e2SdLdVar(backend, buf, pos+cp, 0, s1)   // movsd xmm0, [rip 槽]
            else:
                // Global: load via RIP-relative into rax
                backend.ripPatches = x86PatchAdd(backend.ripPatches, pos + cp + 3, s1)
                cp = cp + e2Lr(buf, pos+cp, 0)
                cp = cp + e2LoadR10(buf, pos + cp, 0)
        else if backendVarTypeKind(&backend.program, s1) == BackendTypeKind::Dex:
            // binary64 返回：movsd xmm0, [slot]（SysV 返回值在 XMM0，apx 快路径）
            match g2Slot(backend, s1):
                | SlotLocation::Frame(<offset: offset>) =>
                    cp = cp + e2SdLoad(buf, pos+cp, offset)
                | SlotLocation::Register(<register: register>) =>
                    return Err X86Error::UnsupportedOperand(<slot: "dex return", source: "register">)
        else:
            cp = cp + e2Ld(buf, pos+cp, 0, g2Slot(backend, s1))
    // Record the jump position for the caller to patch to the epilogue.
    backend.retPatches = [...backend.retPatches, pos + cp]
    cp = cp + e2Jmp(buf, pos+cp, 0)
    return cp

// Direct call path for IR_CALL.
// Look up the function name (interned string index) in backend.funcOffsets:
//   hit: e2_call direct relative call (target = codeOffset() + body offset).
//   miss: register an external relocation (backend.extRelocs, resolved by the
//   dynamic linker) and emit a call placeholder.
// Both register a call patch first (backend.callPatches), then the post-emission
// pass fills in the actual cp. When d >= 0, store the return value with
// e2_store_ret (int in rax, dex in xmm0). Returns the new cp.
