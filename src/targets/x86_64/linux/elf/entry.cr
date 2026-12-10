// === entry.cr ===
// Linux process entry and startup integration on the OS axis.
//
// _start sequence: load argc and argv from the initial stack, store them in
// gv_argc and gv_argv with RIP patches, set g_current_arena = -1, write
// compile-time constant global initializers (imm32 or imm64), call main, and exit
// with sys_exit(60).
//
// Shared globals: gv_argc, gv_argv, and gv_current_arena are declared in
// elf.cr and assigned by elf_gen. The call-main position and the TLS patch slot
// live in X86Backend; the elf.cr patch pass reads them. instr.cr get_arg
// consumes gv_argv.
//
// Depends on instr.cr for encoding primitives and sizes.cr for sz_start_body and
// sz_start_argv_save.

// TLS 初始化：arch_prctl(ARCH_SET_FS, tls_block)，然后写
// fs:[0] current_g=-1、fs:[8] m_idx=0、fs:[16] current_arena=-1、
// fs:[24] arena_suspend=0。tls_block 地址由 X86Backend.startTlsPatchPos 回填。
fn emitTlsInit(backend: &mut X86Backend, buf: string, pos: int) -> int:
    writePos: mut = pos
    backend.startTlsPatchPos = writePos + 3
    writePos = writePos + e2LrbReg(buf, writePos, frameRsi)
    writePos = writePos + e2MovRegImm32(buf, writePos, frameRdi, 4098)  // ARCH_SET_FS
    writePos = writePos + e2MovRegImm32(buf, writePos, 0, 158)         // sys_arch_prctl
    writePos = writePos + e2Syscall(buf, writePos)
    writePos = writePos + e2MovRegImm32Wide(buf, writePos, 0, -1)
    writePos = writePos + e2MovFsSlot(buf, writePos, 0, 0)   // current_g
    writePos = writePos + e2XorRegReg(buf, writePos, 0, 0)
    writePos = writePos + e2MovFsSlot(buf, writePos, 0, 8)   // m_idx
    writePos = writePos + e2MovRegImm32Wide(buf, writePos, 0, -1)
    writePos = writePos + e2MovFsSlot(buf, writePos, 0, 16)  // current_arena
    writePos = writePos + e2XorRegReg(buf, writePos, 0, 0)
    writePos = writePos + e2MovFsSlot(buf, writePos, 0, 24)  // arena_suspend
    return writePos - pos

fn emitStart(backend: &mut X86Backend, buf: string, pos: int) -> int:
    writePos: mut = pos
    writePos = writePos + e2LoadStack(buf, writePos, frameRdi, 0)   // argc
    writePos = writePos + e2LeaStack(buf, writePos, frameRsi, 8)    // argv

    if backend.argcVar != none:
        argcVar := x86RequiredVar(backend.argcVar)
        patchPosition := writePos + 3
        writePos = writePos + e2Lr(buf, writePos, 0)
        backend.ripPatches = x86PatchAdd(backend.ripPatches, patchPosition, argcVar)
        writePos = writePos + e2StoreR10(buf, writePos, frameRdi)

    if backend.argvVar != none:
        argvVar := x86RequiredVar(backend.argvVar)
        patchPosition := writePos + 3
        writePos = writePos + e2Lr(buf, writePos, 0)
        backend.ripPatches = x86PatchAdd(backend.ripPatches, patchPosition, argvVar)
        writePos = writePos + e2StoreR10(buf, writePos, frameRsi)

    // Per-thread TLS must exist before any alloc/main call.
    writePos = writePos + emitTlsInit(backend, buf, writePos)

    if backend.currentArenaVar != none:
        currentArena := x86RequiredVar(backend.currentArenaVar)
        patchPosition := writePos + 3
        writePos = writePos + e2Lr(buf, writePos, 0)
        backend.ripPatches = x86PatchAdd(backend.ripPatches, patchPosition, currentArena)
        writePos = writePos + e2StoreR10Imm32(buf, writePos, -1)

    // Compile-time constant global initializers; BSS is already zero.
    for globalIndex in 0..backendIrGlobalCount():
        initValue := backendGlobalInitAt(globalIndex)
        globalVar := backendGlobalVarAt(globalIndex)
        if initValue != 0 && globalVar >= 0:
            value: mut = initValue
            if backend.bigEnabled && backendVarTypeKind(globalVar) == BackendTypeKind::Int:
                if value >= -4611686018427387904 && value <= 4611686018427387903:
                    value = value * 2
            patchPosition := writePos + 3
            writePos = writePos + e2Lr(buf, writePos, 0)
            backend.ripPatches = x86PatchAdd(backend.ripPatches, patchPosition, globalVar)
            if value >= -2147483648 && value <= 2147483647:
                writePos = writePos + e2StoreR10Imm32(buf, writePos, value)
            else:
                writePos = writePos + e2MovImm64Rax(buf, writePos, value)
                writePos = writePos + e2StoreR10(buf, writePos, 0)

    backend.callMainPos = writePos
    writePos = writePos + e2Call(buf, writePos, 0)

    if backend.bigEnabled:
        writePos = writePos + e2Mov(buf, writePos, frameRdi, 0)  // rdi = rax
        backend.bigExitCallPos = writePos
        writePos = writePos + e2Call(buf, writePos, 0)           // bi_to_word_checked

    writePos = writePos + e2MovRegReg32(buf, writePos, frameRdi, 0)  // mov edi, eax
    writePos = writePos + e2MovRegImm32(buf, writePos, 0, 231)       // sys_exit_group
    writePos = writePos + e2Syscall(buf, writePos)
    return writePos - pos

fn emitStartSize(backend: &X86Backend, bigEnabled: bool) -> int:
    size: mut = szStartBody()
    if backend.argcVar != none:
        size = size + szStartArgvSave()
    if backend.argvVar != none:
        size = size + szStartArgvSave()
    // TLS init: arch_prctl + four fs stores = 73 bytes.
    size = size + 73
    // current arena init: lea (7) + mov [r10], imm32 (7).
    if backend.currentArenaVar != none:
        size = size + 14
    if bigEnabled:
        // mov rdi, rax (3) + call bi_to_word_checked (5).
        size = size + 8
    // Constant global initializers: lea r10 (7) plus a 7-byte or 13-byte store.
    for globalIndex in 0..backendIrGlobalCount():
        initValue := backendGlobalInitAt(globalIndex)
        globalVar := backendGlobalVarAt(globalIndex)
        if initValue != 0 && globalVar >= 0:
            value: mut = initValue
            if bigEnabled && backendVarTypeKind(globalVar) == BackendTypeKind::Int:
                if value >= -4611686018427387904 && value <= 4611686018427387903:
                    value = value * 2
            if value >= -2147483648 && value <= 2147483647:
                size = size + 14
            else:
                size = size + 20
    return size
