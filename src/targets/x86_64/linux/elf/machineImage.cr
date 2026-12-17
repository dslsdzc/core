// === machineImage.cr ===
// x86-64 machine sequences that build the loadable image: the bump allocator,
// heap expansion, scheduler trampolines, the runtime word/TLS stubs, the
// goroutine and m-start helpers, and the byte patchers that resolve their
// addresses. This is the x86 × ELF fusion layer; the ELF format file only lays
// out headers, sections and the symbol table.

// Target-container parameters for x86_64 Linux ELF images.
TEXT_BASE : int = 4194304
EM_X86_64 : int = 62

// ── Allocator body encoding primitives ──
// Register numbers follow the x86 encoding (0=rax, 1=rcx, 2=rdx, 3=rbx,
// 4=rsp, 5=rbp, 6=rsi, 7=rdi, 8..15=r8..r15). The allocator body uses only
// caller-saved registers, so no frame setup is needed. Each helper returns the
// number of bytes written.
fn eaMovImm64(buf: string, pos: int, dst: int, imm: int) -> int:
    return e2MovImm64Reg(buf, pos, dst, imm)

fn eaJmp32(buf: string, pos: int, rel: int) -> int:
    return e2Jmp(buf, pos, rel)

fn hasArenaProbeGlobal(backend: &X86Backend) -> bool:
    // These three globals are declared by arena.cr, not by the unconditional
    // runtime registration. Any one of them is enough to treat the program as
    // arena-aware; the selected arena body then fails hard if the rest of the
    // arena globals are missing.
    if findGlobalByName(backend, "g_arena_scalars") != none:
        return true
    if findGlobalByName(backend, "g_arena_slot") != none:
        return true
    if findGlobalByName(backend, "g_arena_slot_cursor") != none:
        return true
    return false

fn hasArenaRuntime(backend: &X86Backend) -> bool:
    // Function names alone are not a signal: user code can define arena_new
    // or arena_init without the runtime. The probe globals are declared by
    // arena.cr and are not part of the unconditional runtime registration.
    return hasArenaProbeGlobal(backend)

fn allocBlobGroup(backend: &X86Backend) -> int:
    if hasArenaRuntime(backend):
        return 1
    return 0

fn mapFillNeg(buf: string, n: int):
    for i in 0..n:
        encodeField(buf, i * 8, -1, littleEndianField(8))
fn funcMapReset(backend: &mut X86Backend):
    cap: mut = backendStringCount(backend)
    if cap < 64:
        cap = 64
    backend.funcCpMap = alloc(cap * 8)
    backend.funcOffMap = alloc(cap * 8)
    mapFillNeg(backend.funcCpMap, cap)
    mapFillNeg(backend.funcOffMap, cap)
    backend.funcMapCap = cap

fn funcMapGrow(backend: &mut X86Backend, needed: int):
    if needed < backend.funcMapCap:
        return
    nc: mut = backend.funcMapCap * 2
    if nc < 64:
        nc = 64
    if nc < needed:
        nc = needed + 64
    ncp := alloc(nc * 8)
    noff := alloc(nc * 8)
    byteCopy(backend.funcCpMap, 0, ncp, 0, backend.funcMapCap * 8)
    byteCopy(backend.funcOffMap, 0, noff, 0, backend.funcMapCap * 8)
    for i in backend.funcMapCap..nc:
        encodeField(ncp, i * 8, -1, littleEndianField(8))
        encodeField(noff, i * 8, -1, littleEndianField(8))
    backend.funcCpMap = ncp
    backend.funcOffMap = noff
    backend.funcMapCap = nc

fn funcCpSet(backend: &mut X86Backend, ni: int, cp: int):
    if ni < 0:
        return
    funcMapGrow(backend, ni + 1)
    if decodeField(backend.funcCpMap, ni * 8, signedLittleEndianField(8)) < 0:
        encodeField(backend.funcCpMap, ni * 8, cp, littleEndianField(8))

fn funcCpGet(backend: &X86Backend, ni: int) -> int?:
    if ni < 0 || ni >= backend.funcMapCap:
        return none
    found := decodeField(backend.funcCpMap, ni * 8, signedLittleEndianField(8))
    if found < 0:
        return none
    return found

fn funcOffSet(backend: &mut X86Backend, ni: int, row: int):
    if ni < 0:
        return
    funcMapGrow(backend, ni + 1)
    if decodeField(backend.funcOffMap, ni * 8, signedLittleEndianField(8)) < 0:
        encodeField(backend.funcOffMap, ni * 8, row, littleEndianField(8))

fn funcOffGet(backend: &X86Backend, ni: int) -> int?:
    if ni < 0 || ni >= backend.funcMapCap:
        return none
    found := decodeField(backend.funcOffMap, ni * 8, signedLittleEndianField(8))
    if found < 0:
        return none
    return found

fn funcCpMapBuild(backend: &mut X86Backend):
    for fi in 0..backendIrFuncCount(&backend.program):
        rawNi := backendFunctionNameAt(&backend.program, fi)
        if rawNi >= 0:
            ni := backendStringIntern(backend, backendStringAt(backend, rawNi))
            funcMapGrow(backend, ni + 1)
            if decodeField(backend.funcCpMap, ni * 8, signedLittleEndianField(8)) < 0:
                encodeField(backend.funcCpMap, ni * 8, decodeField(backend.funcCodePositions, fi * 8, signedLittleEndianField(8)), littleEndianField(8))
// Build the name-index -> IR var id map for globals once per run.
fn globalVarMapReset(backend: &mut X86Backend):
    cap: mut = backendStringCount(backend)
    if cap < 1:
        cap = 1
    backend.globalVarMap = alloc(cap * 8)
    mapFillNeg(backend.globalVarMap, cap)
    backend.globalVarMapCap = cap
    for gi in 0..backendIrGlobalCount(&backend.program):
        ni := backendGlobalNodeAt(&backend.program, gi)
        if ni >= 0 && ni < cap:
            if decodeField(backend.globalVarMap, ni * 8, signedLittleEndianField(8)) < 0:
                encodeField(backend.globalVarMap, ni * 8, backendGlobalVarAt(&backend.program, gi), littleEndianField(8))
fn findGlobalByName(backend: &X86Backend, name: string) -> int?:
    ni := backendStringLookup(backend, name)
    if ni < 0 || ni >= backend.globalVarMapCap:
        return none
    found := decodeField(backend.globalVarMap, ni * 8, signedLittleEndianField(8))
    if found < 0:
        return none
    return found

// Resolve a name used by a call inside the allocator blob to an emitted code
// position. Prefer backend.funcCodePositions; fall back to the function offset table.
// A named function with no emitted code returns -1 rather than a stale
// estimate.
fn findAllocBlobFunc(backend: &mut X86Backend, name: string) -> int?:
    ni := backendStringIntern(backend, name)
    foundCp := funcCpGet(backend, ni)
    if foundCp != none:
        return foundCp
    row := funcOffGet(backend, ni)
    if row != none:
        rowOffset := x86RequiredVar(row)
        return codeOffset() + funcOffPcAt(backend, rowOffset)
    return none

// Patch the rel32 field of one emitted channel API stub so it reaches the
// corresponding entry in the concurrency blob. The tagged bridges around the
// call are part of the stub and must not be overwritten.
fn patchConcEntry(backend: &mut X86Backend, buf: string, name: string, target: int) -> bool:
    found := findAllocBlobFunc(backend, name)
    if found == none:
        return false
    stub := x86RequiredVar(found)
    imm: mut = 0
    next: mut = 0
    if streq(name, "conc_chan_make") != 0:
        if backend.bigEnabled:
            imm = stub + 7
            next = stub + 11
        else:
            imm = stub + 1
            next = stub + 5
    else if streq(name, "conc_sched_send_int") != 0:
        if backend.bigEnabled:
            imm = stub + 4
            next = stub + 8
        else:
            imm = stub + 1
            next = stub + 5
    else if streq(name, "conc_sched_recv_int") != 0:
        imm = stub + 1
        next = stub + 5
    else if streq(name, "conc_sched_close") != 0:
        imm = stub + 1
        next = stub + 5
    else:
        return false
    e2Imm32(buf, imm, target - next)
    return true

// Patch every recorded call site inside the allocator blob. heap_expand is
// bound to the backend-emitted body; other names resolve through the function
// tables. A missing target sets backend.allocBlobError and leaves the call site
// unpatched.
fn patchAllocBlobCalls(backend: &mut X86Backend, buf: string, heapExpandStart: int):
    blobStart := match backend.allocBlobStart:
        | none => return
        | found => found
    group := allocBlobGroup(backend)
    for i in 0..alloc_blob_call_count(group):
        name := alloc_blob_call_name(group, i)
        off := x86RequiredVar(alloc_blob_call_off(group, i))
        target: int? = none
        if streq(name, "heap_expand") != 0:
            // heap_expand is emitted by this backend, not by user code. A
            // user function with the same name must not capture the blob call.
            target = heapExpandStart
        else:
            target = findAllocBlobFunc(backend, name)
        if target == none:
            println("error: alloc blob: unresolved call " + name)
            backend.allocBlobError = true
        else:
            targetPos := x86RequiredVar(target)
            e2Imm32(buf, blobStart + off, targetPos - (blobStart + off + 4))
// Patch the blob's RIP-relative references to globals. Each target is the BSS
// virtual address converted back to a code-buffer offset before the rel32
// delta. A missing global sets backend.allocBlobError.
fn patchAllocBlobGlobals(backend: &mut X86Backend, buf: string, bssVa: int):
    blobStart := match backend.allocBlobStart:
        | none => return
        | found => found
    group := allocBlobGroup(backend)
    for i in 0..alloc_blob_global_count(group):
        name := alloc_blob_global_name(group, i)
        off := x86RequiredVar(alloc_blob_global_off(group, i))
        gv := findGlobalByName(backend, name)
        if gv == none:
            println("error: alloc blob: missing global " + name)
            backend.allocBlobError = true
        else:
            foundGlobal := x86RequiredVar(gv)
            goff0 := decodeField(backend.globalOffsets, foundGlobal * 8, signedLittleEndianField(8))
            // target is a virtual address; the call site is a buffer offset.
            // Convert the target to a buffer offset before taking the delta.
            targetOff := (bssVa + 16 + goff0) - TEXT_BASE
            e2Imm32(buf, blobStart + off, targetOff - (blobStart + off + 4))
// Emit the selected allocator body with its heap-start and heap-end immediates.
// The blob is 16-byte aligned after a short jump; body_off selects the simple
// or arena variant. Returns bytes written and records backend.allocBlobStart.
fn emitAllocBlobBody(backend: &mut X86Backend, buf: string, pos: int, bssVa: int, globalsSize: int, dataMemsz: int, bodyOff: int) -> int:
    cp: mut = 0
    rsiPos := cp
    cp = cp + eaMovImm64(buf, pos + cp, 6, 0)
    rdxPos := cp
    cp = cp + eaMovImm64(buf, pos + cp, 2, 0)
    jmpPos := cp
    cp = cp + eaJmp32(buf, pos + cp, 0)
    blobStart := pos + ((cp + 15) / 16) * 16
    blob := alloc_blob_bytes()
    for bi in 0..ALLOC_BLOB_SIZE:
        byteStore(buf, blobStart + bi, byteLoad(blob, bi))
    bodyStart := blobStart + bodyOff
    e2Imm32(buf, pos + jmpPos + 1, bodyStart - (pos + jmpPos + 5))
    heapStartVa := bssVa + 16 + globalsSize
    // The writable segment maps exactly the BSS and the initial heap reserve.
    heapEndVa := bssVa + dataMemsz
    encodeField(buf, pos + rsiPos + 2, heapStartVa, littleEndianField(8))
    encodeField(buf, pos + rdxPos + 2, heapEndVa, littleEndianField(8))
    backend.allocBlobStart = blobStart
    return (blobStart - pos) + ALLOC_BLOB_SIZE

// Select and emit the allocator body: the simple bump allocator, or the arena
// variant when the program carries the arena probe globals. Returns 0 and sets
// backend.allocBlobError when the selected body is absent.
fn emitAllocBody(backend: &mut X86Backend, buf: string, pos: int, bssVa: int, globalsSize: int, dataMemsz: int) -> int:
    bodyOff: mut = ALLOC_BLOB_SIMPLE_OFF
    if hasArenaRuntime(backend):
        bodyOff = ALLOC_BLOB_ARENA_OFF
    if bodyOff < 0:
        println("error: alloc blob: selected body is missing")
        backend.allocBlobError = true
        return 0
    return emitAllocBlobBody(backend, buf, pos, bssVa, globalsSize, dataMemsz, bodyOff)

// ── heap_expand: mmap(0, 1GB, 3, 0x22, -1, 0) for OOM recovery ──
// Called when global bump heap reaches heap_end. Uses mmap syscall to
// allocate a new 1GiB region, then updates heap_ptr and heap_end.
fn emitHeapExpand(backend: &mut X86Backend, buf: string, pos: int, bssVa: int) -> int:
    cp: mut = 0
    fva := TEXT_BASE + pos
    // Private allocator helper: preserve the live allocation span, original
    // request size, and current arena index across mmap argument setup.
    cp = cp + e2PushReg(buf, pos+cp, 7)
    cp = cp + e2PushReg(buf, pos+cp, 9)
    cp = cp + e2PushReg(buf, pos+cp, 10)
    // xor edi, edi. 31 FF (addr = NULL, let kernel choose)
    cp = cp + e2XorEdiEdi(buf, pos+cp)
    // mov esi, 1610612736. BE xx xx xx xx (length = 1.5 GiB)
    cp = cp + e2MovEsiImm32(buf, pos+cp, 1610612736)
    // mov edx, 3. BA 03 00 00 00 (prot = PROT_READ|PROT_WRITE)
    cp = cp + e2MovEdxImm32(buf, pos+cp, 3)
    // mov r10d, 0x22. 41 BA 22 00 00 00 (flags = MAP_PRIVATE|MAP_ANONYMOUS)
    cp = cp + e2MovR10dImm32(buf, pos+cp, 34)
    // mov r8d, -1. 41 B8 FF FF FF FF (fd = -1)
    cp = cp + e2MovR8dImm32(buf, pos+cp, -1)
    // xor r9d, r9d. 45 31 C9 (offset = 0)
    cp = cp + e2XorR9dR9d(buf, pos+cp)
    // mov eax, 9. B8 09 00 00 00 (sys_mmap)
    cp = cp + e2MovEaxImm32(buf, pos+cp, 9)
    // syscall. 0F 05
    cp = cp + e2Syscall(buf, pos+cp)
    // test rax, rax. 48 85 C0 (check if mmap returned negative error)
    cp = cp + e2TestRax(buf, pos+cp)
    // js .Lhf. 78 XX (skip success path if mmap failed, rax has -errno)
    // Success path: 7+7+7+2+5+1 = 29 bytes
    cp = cp + e2Js8(buf, pos+cp, 29)
    // mov [rip + g_heap_ptr], rax: store via rip_patch
    if backend.heapPtrVar != none:
        heapPtrVar := x86RequiredVar(backend.heapPtrVar)
        ripHpEx := pos + cp + 3
        cp = cp + e2StoreRaxRip(buf, pos+cp, 0)
        backend.ripPatches = x86PatchAdd(backend.ripPatches, ripHpEx, heapPtrVar)
    else:
        relHpS := bssVa - (fva + cp + 7)
        cp = cp + e2StoreRaxRip(buf, pos+cp, relHpS)
    // lea r11, [rax + 1610612736]. 4C 8D 98 xx xx xx xx (heap_end = new base + 1.5GB)
    cp = cp + e2LeaR11RaxDisp(buf, pos+cp, 1610612736)
    // mov [rip + g_heap_end], r11: store via rip_patch
    if backend.heapEndVar != none:
        heapEndVar := x86RequiredVar(backend.heapEndVar)
        ripHeEx := pos + cp + 3
        cp = cp + e2StoreR11Rip(buf, pos+cp, 0)
        backend.ripPatches = x86PatchAdd(backend.ripPatches, ripHeEx, heapEndVar)
    else:
        relHpE := (bssVa + 8) - (fva + cp + 7)
        cp = cp + e2StoreR11Rip(buf, pos+cp, relHpE)
    // xor eax, eax. 31 C0 (return 0 for success)
    cp = cp + e2XorEaxEax(buf, pos+cp)
    // Restore allocator state.
    cp = cp + e2PopReg(buf, pos+cp, 10)
    cp = cp + e2PopReg(buf, pos+cp, 9)
    cp = cp + e2PopReg(buf, pos+cp, 7)
    // ret. C3
    cp = cp + e2Ret(buf, pos+cp)
    // .Lhf: mmap failed, return -1
    // mov rax, -1. 48 C7 C0 FF FF FF FF
    cp = cp + e2MovRaxImm32(buf, pos+cp, -1)
    cp = cp + e2PopReg(buf, pos+cp, 10)
    cp = cp + e2PopReg(buf, pos+cp, 9)
    cp = cp + e2PopReg(buf, pos+cp, 7)
    // ret. C3
    cp = cp + e2Ret(buf, pos+cp)
    return cp

// ── Scheduler call trampolines ──
// Emit sched_call_N(buf, p, n): mov rax,[rdi+rsi*8]; shift N args; jmp rax
// Returns bytes written.
fn emitSchedCall(buf: string, p: int, n: int) -> int:
    writePos: mut = p
    writePos = writePos + e2LoadRaxRdiRsi8(buf, writePos)
    if n >= 1:
        writePos = writePos + e2MovRdiRdx(buf, writePos)
    if n >= 2:
        writePos = writePos + e2MovRsiRcx(buf, writePos)
    if n >= 3:
        writePos = writePos + e2MovRdxR8(buf, writePos)
    if n >= 4:
        writePos = writePos + e2MovRcxR9(buf, writePos)
    writePos = writePos + e2JmpRax(buf, writePos)
    return writePos - p

// Byte size of the sched_call_N trampoline. Must match emit_sched_call for the
// same n because Phase 2 uses this estimate.
fn schedTrampSz(n: int) -> int:
    sz: mut = 6
    if n >= 1:
        sz = sz + 3
    if n >= 2:
        sz = sz + 3
    if n >= 3:
        sz = sz + 3
    if n >= 4:
        sz = sz + 3
    return sz

// ── g_set_curg / g_get_curg bridge stubs ──
// Pure-static ELFs don't link rt.s, so the backend emits equivalent
// implementations that read/write a dedicated BSS slot (current_g).
// In .so-linked builds (rtStubs == false) these stay external
// relocations resolved from rt.s at link time.
// Size: 11 bytes each: must match Phase 2 estimate.
fn emitCurgStubs(buf: string, pos: int, curgVa: int) -> int:
    cp: mut = 0
    // g_set_curg: mov qword ptr fs:[0], rdi; nop; ret  (11 bytes)
    cp = cp + e2FsStoreRdi(buf, pos+cp, 0)
    cp = cp + e2Nop(buf, pos+cp)
    cp = cp + e2Ret(buf, pos+cp)
    // g_get_curg: mov rax, qword ptr fs:[0]; nop; ret  (11 bytes)
    cp = cp + e2FsLoadRax(buf, pos+cp, 0)
    cp = cp + e2Nop(buf, pos+cp)
    cp = cp + e2Ret(buf, pos+cp)
    return cp

// Pad with single-byte nops (0x90) from cp to the next 16-byte boundary and
// return the new offset.
fn rtPad16(buf: string, pos: int, cp: int) -> int:
    while cp % 16 != 0:
        cp = cp + e2Nop(buf, pos+cp)
    return cp

// mov rax, qword ptr fs:[disp]; ret. Reads a TLS slot and returns its value.
fn rtEmitFsLoad(buf: string, pos: int, disp: int) -> int:
    cp: mut = 0
    cp = cp + e2FsLoadRax(buf, pos+cp, disp)
    cp = cp + e2Ret(buf, pos+cp)
    return cp

fn rtEmitFsStoreRdi(buf: string, pos: int, disp: int) -> int:
    cp: mut = 0
    cp = cp + e2FsStoreRdi(buf, pos+cp, disp)
    cp = cp + e2Ret(buf, pos+cp)
    return cp

// mov rax, rsp; ret. Returns the current stack pointer.
fn rtEmitSp(buf: string, pos: int) -> int:
    cp: mut = 0
    cp = cp + e2MovRaxRsp(buf, pos+cp)
    cp = cp + e2Ret(buf, pos+cp)
    return cp

fn rtEmitAtomicLoad(buf: string, pos: int) -> int:
    cp: mut = 0
    cp = cp + e2MovRaxAtRdiPlusRsi(buf, pos+cp)
    cp = cp + e2Ret(buf, pos+cp)
    return cp

fn rtEmitAtomicStore(buf: string, pos: int) -> int:
    cp: mut = 0
    cp = cp + e2MovAtRdiPlusRsiRdx(buf, pos+cp)
    cp = cp + e2Ret(buf, pos+cp)
    return cp

fn rtEmitAtomicXchg(buf: string, pos: int) -> int:
    cp: mut = 0
    cp = cp + e2MovRaxRdx(buf, pos+cp)
    cp = cp + e2XchgAtRdiPlusRsiRax(buf, pos+cp)
    cp = cp + e2Ret(buf, pos+cp)
    return cp

fn rtEmitAtomicCas(buf: string, pos: int) -> int:
    cp: mut = 0
    cp = cp + e2MovRaxRdx(buf, pos+cp)
    cp = cp + e2LockCmpxchgAtRdiPlusRsiRcx(buf, pos+cp)
    cp = cp + e2SeteAl(buf, pos+cp)
    cp = cp + e2MovzxEaxAl(buf, pos+cp)
    cp = cp + e2Ret(buf, pos+cp)
    return cp

fn rtEmitAtomicFetchAdd(buf: string, pos: int) -> int:
    cp: mut = 0
    cp = cp + e2MovRaxRdx(buf, pos+cp)
    cp = cp + e2LockXaddAtRdiPlusRsiRax(buf, pos+cp)
    cp = cp + e2Ret(buf, pos+cp)
    return cp

fn emitRtSigreturnStub(buf: string, pos: int) -> int:
    // Naked rt_sigreturn trampoline: the kernel enters it with RSP pointing at
    // the signal frame, so it must not touch the stack before syscall 15.
    cp: mut = 0
    cp = cp + e2MovEaxImm32(buf, pos+cp, 15)
    cp = cp + e2Syscall(buf, pos+cp)
    cp = rtPad16(buf, pos, cp)
    return cp

// Emit the TLS and atomic runtime stubs in a fixed 16-byte-slot order. The
// slot order must match the sched_reg_one registrations in elfGen.
fn emitRtTlsStubs(buf: string, pos: int) -> int:
    cp: mut = 0
    cp = cp + rtEmitFsLoad(buf, pos+cp, 8)
    cp = rtPad16(buf, pos, cp)
    cp = cp + rtEmitFsLoad(buf, pos+cp, 16)
    cp = rtPad16(buf, pos, cp)
    cp = cp + rtEmitFsStoreRdi(buf, pos+cp, 16)
    cp = rtPad16(buf, pos, cp)
    cp = cp + rtEmitFsLoad(buf, pos+cp, 24)
    cp = rtPad16(buf, pos, cp)
    cp = cp + rtEmitFsStoreRdi(buf, pos+cp, 24)
    cp = rtPad16(buf, pos, cp)
    cp = cp + rtEmitAtomicLoad(buf, pos+cp)
    cp = rtPad16(buf, pos, cp)
    cp = cp + rtEmitAtomicStore(buf, pos+cp)
    cp = rtPad16(buf, pos, cp)
    cp = cp + rtEmitAtomicXchg(buf, pos+cp)
    cp = rtPad16(buf, pos, cp)
    cp = cp + rtEmitAtomicCas(buf, pos+cp)
    cp = rtPad16(buf, pos, cp)
    cp = cp + rtEmitAtomicFetchAdd(buf, pos+cp)
    cp = rtPad16(buf, pos, cp)
    // rt_set_m_idx (fs:8), appended so existing registered offsets stay stable.
    cp = cp + rtEmitFsStoreRdi(buf, pos+cp, 8)
    cp = rtPad16(buf, pos, cp)
    // rt_sp (current stack pointer), appended after rt_set_m_idx.
    cp = cp + rtEmitSp(buf, pos+cp)
    cp = rtPad16(buf, pos, cp)
    return cp

// Emit fiber_init and fiber_switch. fiber_init builds a fake switch frame on a
// new stack; fiber_switch saves the current callee-saved context and switches
// rsp. The layout is size-sensitive: elfGen registers fiber_switch at cp + 20.
fn emitGoroutineStubs(buf: string, pos: int) -> int:
    cp: mut = 0

    // fiber_init(stack_bottom, entry_fn) -> int: fake frame on the new stack.
    // Layout: fiber_switch pops 6 regs (48 bytes) then ret reads
    // [stack_bottom-8]: entry_fn MUST be at [stack_bottom-8]:
    //   mov rax, rdi; sub rax, 8; mov [rax], rsi; sub rax, 48;
    //   xor ecx, ecx; mov [rax], rcx; ret
    cp = cp + e2MovRaxRdi(buf, pos+cp)
    cp = cp + e2SubRaxImm8(buf, pos+cp, 8)
    cp = cp + e2StoreAtRaxRsi(buf, pos+cp)
    cp = cp + e2SubRaxImm8(buf, pos+cp, 48)
    cp = cp + e2XorEcxEcx(buf, pos+cp)
    cp = cp + e2StoreAtRaxRcx(buf, pos+cp)
    cp = cp + e2Ret(buf, pos+cp)
    // 20 bytes

    // fiber_switch(current_sp_addr, next_sp) -> int: save/restore context:
    //   push rbx,r12-r15,rbp; mov [rdi], rsp; mov rsp, rsi; pop rbp,r15-r12,rbx; ret
    cp = cp + e2PushReg(buf, pos+cp, 3)
    cp = cp + e2PushReg(buf, pos+cp, 12)
    cp = cp + e2PushReg(buf, pos+cp, 13)
    cp = cp + e2PushReg(buf, pos+cp, 14)
    cp = cp + e2PushReg(buf, pos+cp, 15)
    cp = cp + e2PushReg(buf, pos+cp, 5)
    cp = cp + e2StoreAtRdiRsp(buf, pos+cp)
    cp = cp + e2MovRspRsi(buf, pos+cp)
    cp = cp + e2PopReg(buf, pos+cp, 5)
    cp = cp + e2PopReg(buf, pos+cp, 15)
    cp = cp + e2PopReg(buf, pos+cp, 14)
    cp = cp + e2PopReg(buf, pos+cp, 13)
    cp = cp + e2PopReg(buf, pos+cp, 12)
    cp = cp + e2PopReg(buf, pos+cp, 3)
    cp = cp + e2Ret(buf, pos+cp)
    // 27 bytes

    return cp

// ── m_start_workers runtime stub (pure-static self-contained runtime) ──
// rt.s equivalent: launches n-1 worker threads via clone; each worker runs
// sched_worker_run(m_idx). worker_entry (15 bytes) precedes the public
// entry so `lea r13, [rip + worker_entry]` has a backward displacement.
// Layout (worker_entry at 0, m_start_workers at 15, 111 bytes):
//   worker_entry: pop rdi; call sched_worker_run; mov eax,60; xor edi,edi; syscall
//   m_start_workers: push rbx,r12,r13,r15; mov rbx,rdi; xor r12d,r12d
//     .Lloop: inc r12; cmp r12,rbx; jge .Ldone; push r12; mov rdi,65536;
//     call alloc; pop r12; test rax,rax; jz .Lnext; mov r15,rax; add r15,65536;
//     lea r13,[rip+worker_entry]; mov [r15-16],r13; mov [r15-8],r12;
//     mov edi,0x10F00; lea rsi,[r15-16]; xor edx,edx; xor r10d,r10d; xor r8d,r8d;
//     mov eax,56; syscall; test rax,rax; jz .Lchild
//     .Lnext: inc r12; jmp .Lloop
//     .Lchild: xor ebp,ebp; ret
//     .Ldone: pop r15,r13,r12,rbx; ret
fn emitMStartWorkers(backend: &mut X86Backend, buf: string, pos: int) -> int:
    cp: mut = 0

    // worker_entry (15 bytes): pop index; call sched_worker_run; exit.
    cp = cp + e2PopReg(buf, pos+cp, 7)
    callPosWe := pos + cp
    backend.callPatches = x86PatchAdd(backend.callPatches, callPosWe, backendStringIntern(backend, "sched_worker_run"))
    cp = cp + e2Call(buf, pos+cp, 0)
    cp = cp + e2MovEaxImm32(buf, pos+cp, 60)
    cp = cp + e2XorEdiEdi(buf, pos+cp)
    cp = cp + e2Syscall(buf, pos+cp)

    // m_start_workers starts at pos+15. Offsets below are relative to m_start.
    cp = cp + e2PushReg(buf, pos+cp, 3)
    cp = cp + e2PushReg(buf, pos+cp, 12)
    cp = cp + e2PushReg(buf, pos+cp, 13)
    cp = cp + e2PushReg(buf, pos+cp, 15)
    cp = cp + e2MovRbxRdi(buf, pos+cp)
    cp = cp + e2XorR12dR12d(buf, pos+cp)
    // .Lloop at m_start+13
    cp = cp + e2IncR12(buf, pos+cp)
    cp = cp + e2CmpR12Rbx(buf, pos+cp)
    cp = cp + e2Jge32(buf, pos+cp, 129)      // jge .Ldone (m_start+154)
    cp = cp + e2PushReg(buf, pos+cp, 12)
    cp = cp + e2MovRdiImm32(buf, pos+cp, 65536)
    callPosAl := pos + cp
    backend.callPatches = x86PatchAdd(backend.callPatches, callPosAl, backendStringIntern(backend, "alloc"))
    cp = cp + e2Call(buf, pos+cp, 0)
    cp = cp + e2PopReg(buf, pos+cp, 12)
    cp = cp + e2TestRax(buf, pos+cp)
    cp = cp + e2Je8(buf, pos+cp, 100)
    cp = cp + e2MovR15Rax(buf, pos+cp)
    cp = cp + e2AddR15Imm32(buf, pos+cp, 65536)
    cp = cp + e2AndR15Imm8(buf, pos+cp, -16)

    // TLS block: alloc(32); block+0=-1, +8=m_idx, +16=-1, +24=0
    cp = cp + e2MovRdiImm32(buf, pos+cp, 32)
    callPosTls := pos + cp
    backend.callPatches = x86PatchAdd(backend.callPatches, callPosTls, backendStringIntern(backend, "alloc"))
    cp = cp + e2Call(buf, pos+cp, 0)
    cp = cp + e2MovR13Rax(buf, pos+cp)
    cp = cp + e2StoreAtRaxImm32(buf, pos+cp, -1)
    cp = cp + e2StoreAtRaxDispR12(buf, pos+cp, 8)
    cp = cp + e2StoreAtRaxDispImm32(buf, pos+cp, 16, -1)
    cp = cp + e2StoreAtRaxDispImm32(buf, pos+cp, 24, 0)

    // lea r11, [rip + worker_entry] (target is m_start-15; next is m_start+109)
    cp = cp + e2LeaR11Rip(buf, pos+cp, -124)
    cp = cp + e2StoreAtR15DispR11(buf, pos+cp, -16)
    cp = cp + e2StoreAtR15DispR12(buf, pos+cp, -8)
    cp = cp + e2MovEdiImm32(buf, pos+cp, 593664)
    cp = cp + e2LeaRsiR15Disp(buf, pos+cp, -16)
    cp = cp + e2XorEdxEdx(buf, pos+cp)
    cp = cp + e2XorR10dR10d(buf, pos+cp)
    cp = cp + e2MovR8R13(buf, pos+cp)
    cp = cp + e2MovEaxImm32(buf, pos+cp, 56)
    cp = cp + e2Syscall(buf, pos+cp)
    cp = cp + e2TestRax(buf, pos+cp)
    cp = cp + e2Je8(buf, pos+cp, 5)
    // .Lnext at m_start+146
    cp = cp + e2Jmp(buf, pos+cp, -138)    // jmp .Lloop (m_start+13)
    // .Lchild at m_start+151
    cp = cp + e2XorEbpEbp(buf, pos+cp)
    cp = cp + e2Ret(buf, pos+cp)
    // .Ldone at m_start+157
    cp = cp + e2PopReg(buf, pos+cp, 15)
    cp = cp + e2PopReg(buf, pos+cp, 13)
    cp = cp + e2PopReg(buf, pos+cp, 12)
    cp = cp + e2PopReg(buf, pos+cp, 3)
    cp = cp + e2Ret(buf, pos+cp)
    return cp

fn schedRegOne(backend: &mut X86Backend, name: string, offset: int, cp: int):
    ni := backendStringIntern(backend, name)
    row := funcOffGet(backend, ni)
    if row != none:
        rowIndex := x86RequiredVar(row)
        funcOffSetPc(backend, rowIndex, cp - codeOffset())
        return
    growFuncOffsets(backend, backend.funcOffCount * 2 + 2)
    funcOffSetNode(backend, backend.funcOffCount, ni)
    funcOffSetPc(backend, backend.funcOffCount, cp - codeOffset())
    funcOffSet(backend, ni, backend.funcOffCount)
    backend.funcOffCount = backend.funcOffCount + 1


fn patchForwardCalls(buf: string, cp: int, backend: &mut X86Backend):
    for patch in backend.callPatches:
        callPos := patch.position
        rawFnNi := patch.name
        fnNi := backendStringIntern(backend, backendStringAt(backend, rawFnNi))
        funcCp := funcCpGet(backend, fnNi)
        if funcCp == none:
            offRow := funcOffGet(backend, fnNi)
            if offRow != none:
                offIndex := x86RequiredVar(offRow)
                targetPos := codeOffset() + funcOffPcAt(backend, offIndex)
                if targetPos > 0 && targetPos < cp:
                    rel := targetPos - (callPos + 5)
                    e2Imm32(buf, callPos + 1, rel)
        else:
            foundCp := x86RequiredVar(funcCp)
            if foundCp > 0:
                rel := foundCp - (callPos + 5)
                e2Imm32(buf, callPos + 1, rel)
    backend.callPatches = []


// Runtime functions declared without a Core body. The static target must carry
// their machine-code boundary itself instead of emitting an empty stub.
fn runtimeStubSize(name: string, bigEnabled: bool) -> int:
    if streq(name, "strlen") != 0:
        if bigEnabled:
            return 11
        return 8
    if streq(name, "core_arr_concat2") != 0:
        return 160
    if streq(name, "runtimeRawInt") != 0:
        return 4
    if streq(name, "runtimeArgumentTable") != 0:
        return 128
    if streq(name, "runtimeStringWord") != 0 || streq(name, "runtimeWordString") != 0:
        if bigEnabled:
            return 7
        return 4
    if streq(name, "conc_chan_make") != 0:
        if bigEnabled:
            return 11
        return 5
    if streq(name, "conc_sched_send_int") != 0:
        if bigEnabled:
            return 12
        return 5
    if streq(name, "conc_sched_recv_int") != 0:
        if bigEnabled:
            return 9
        return 5
    if streq(name, "conc_sched_close") != 0:
        return 5
    return 0

fn emitRuntimeStub(backend: &mut X86Backend, name: string, buf: string, pos: int) -> int:
    if streq(name, "strlen") != 0:
        // mov rax, [rdi - 8]; dec rax; [tagged: add rax, rax]; ret
        byteStore(buf, pos, 72)
        byteStore(buf, pos + 1, 139)
        byteStore(buf, pos + 2, 71)
        byteStore(buf, pos + 3, 248)
        byteStore(buf, pos + 4, 72)
        byteStore(buf, pos + 5, 255)
        byteStore(buf, pos + 6, 200)
        if backend.bigEnabled:
            byteStore(buf, pos + 7, 72)
            byteStore(buf, pos + 8, 1)
            byteStore(buf, pos + 9, 192)
            byteStore(buf, pos + 10, 195)
            return 11
        byteStore(buf, pos + 7, 195)
        return 8
    if streq(name, "core_arr_concat2") != 0:
        return emitCoreArrConcat2(backend, buf, pos)
    if streq(name, "runtimeStringWord") != 0:
        byteStore(buf, pos, 72)
        byteStore(buf, pos + 1, 137)
        byteStore(buf, pos + 2, 248)
        if backend.bigEnabled:
            byteStore(buf, pos + 3, 72)
            byteStore(buf, pos + 4, 1)
            byteStore(buf, pos + 5, 192)
            byteStore(buf, pos + 6, 195)
            return 7
        byteStore(buf, pos + 3, 195)
        return 4
    if streq(name, "runtimeWordString") != 0:
        if backend.bigEnabled:
            byteStore(buf, pos, 72)
            byteStore(buf, pos + 1, 209)
            byteStore(buf, pos + 2, 255)
            byteStore(buf, pos + 3, 72)
            byteStore(buf, pos + 4, 137)
            byteStore(buf, pos + 5, 248)
            byteStore(buf, pos + 6, 195)
            return 7
        byteStore(buf, pos, 72)
        byteStore(buf, pos + 1, 137)
        byteStore(buf, pos + 2, 248)
        byteStore(buf, pos + 3, 195)
        return 4
    if streq(name, "runtimeRawInt") != 0:
        byteStore(buf, pos, 72)
        byteStore(buf, pos + 1, 137)
        byteStore(buf, pos + 2, 248)
        byteStore(buf, pos + 3, 195)
        return 4
    if streq(name, "runtimeArgumentTable") != 0:
        return emitRuntimeArgumentTable(backend, buf, pos)
    if streq(name, "conc_chan_make") != 0:
        if backend.bigEnabled:
            // sar rdi, 1; sar rsi, 1; jmp blob
            byteStore(buf, pos, 72)
            byteStore(buf, pos + 1, 209)
            byteStore(buf, pos + 2, 255)
            byteStore(buf, pos + 3, 72)
            byteStore(buf, pos + 4, 209)
            byteStore(buf, pos + 5, 254)
            byteStore(buf, pos + 6, 233)
            e2Imm32(buf, pos + 7, 0)
            return 11
        byteStore(buf, pos, 233)
        e2Imm32(buf, pos + 1, 0)
        return 5
    if streq(name, "conc_sched_send_int") != 0:
        if backend.bigEnabled:
            // sar rsi, 1; call blob; add rax, rax; ret
            byteStore(buf, pos, 72)
            byteStore(buf, pos + 1, 209)
            byteStore(buf, pos + 2, 254)
            byteStore(buf, pos + 3, 232)
            e2Imm32(buf, pos + 4, 0)
            byteStore(buf, pos + 8, 72)
            byteStore(buf, pos + 9, 1)
            byteStore(buf, pos + 10, 192)
            byteStore(buf, pos + 11, 195)
            return 12
        byteStore(buf, pos, 233)
        e2Imm32(buf, pos + 1, 0)
        return 5
    if streq(name, "conc_sched_recv_int") != 0:
        if backend.bigEnabled:
            // call blob; add rax, rax; ret
            byteStore(buf, pos, 232)
            e2Imm32(buf, pos + 1, 0)
            byteStore(buf, pos + 5, 72)
            byteStore(buf, pos + 6, 1)
            byteStore(buf, pos + 7, 192)
            byteStore(buf, pos + 8, 195)
            return 9
        byteStore(buf, pos, 233)
        e2Imm32(buf, pos + 1, 0)
        return 5
    if streq(name, "conc_sched_close") != 0:
        byteStore(buf, pos, 233)
        e2Imm32(buf, pos + 1, 0)
        return 5
    return 0

// Build the target argument vector from a sequence record <data, length>.
// The sequence's length field is a tagged integer in big-int mode and a raw
// count in raw-int mode; the helper normalises it before sizing the table.
fn emitRuntimeArgumentTable(backend: &mut X86Backend, buf: string, pos: int) -> int:
    cp: mut = 0
    cp = cp + e2PushReg(buf, pos + cp, 3)
    cp = cp + e2PushReg(buf, pos + cp, 12)
    cp = cp + e2PushReg(buf, pos + cp, 13)
    cp = cp + e2LoadAtRegDisp8(buf, pos + cp, 12, 7, 0)
    cp = cp + e2LoadAtRegDisp8(buf, pos + cp, 13, 7, 8)
    if backend.bigEnabled:
        cp = cp + e2AluRegImm8(buf, pos + cp, 13, 7, 1)
    cp = cp + e2MovRegReg(buf, pos + cp, 7, 13)
    cp = cp + e2IncReg64(buf, pos + cp, 7)
    cp = cp + e2ShlRegImm8(buf, pos + cp, 7, 3)
    callPos := cp
    byteStore(buf, pos + cp, 232)
    cp = cp + 1
    cp = cp + e2Imm32(buf, pos + cp, 0)
    backend.allocPatches = [...backend.allocPatches, pos + callPos]
    cp = cp + e2MovRegReg(buf, pos + cp, 3, 0)
    cp = cp + e2XorReg32Reg32(buf, pos + cp, 6, 6)
    loopStart := cp
    cp = cp + e2CmpReg64Reg64(buf, pos + cp, 6, 13)
    jgePos := cp
    cp = cp + e2Jge32(buf, pos + cp, 0)
    cp = cp + e2SibMem64(buf, pos + cp, 139, 2, 12, 6, 3)
    cp = cp + e2SibMem64(buf, pos + cp, 137, 2, 3, 6, 3)
    cp = cp + e2IncReg64(buf, pos + cp, 6)
    jmpPos := cp
    cp = cp + e2Jmp(buf, pos + cp, 0)
    done := cp
    e2Imm32(buf, pos + jgePos + 2, done - (jgePos + 6))
    e2Imm32(buf, pos + jmpPos + 1, loopStart - (jmpPos + 5))
    cp = cp + e2XorReg32Reg32(buf, pos + cp, 6, 6)
    cp = cp + e2MovRegReg(buf, pos + cp, 7, 13)
    cp = cp + e2ShlRegImm8(buf, pos + cp, 7, 3)
    cp = cp + e2AddRegReg64(buf, pos + cp, 7, 3)
    cp = cp + e2StoreAtReg64(buf, pos + cp, 7, 6)
    cp = cp + e2MovRegReg(buf, pos + cp, 0, 3)
    cp = cp + e2PopReg(buf, pos + cp, 13)
    cp = cp + e2PopReg(buf, pos + cp, 12)
    cp = cp + e2PopReg(buf, pos + cp, 3)
    cp = cp + e2Ret(buf, pos + cp)
    while cp < 128:
        byteStore(buf, pos + cp, 144)
        cp = cp + 1
    return cp

// A two-input concatenation helper for sequence data buffers. The third
// argument selects the header convention: 0 for array data (8-byte length
// header, copy header-8 data bytes), 1 for text (length+1 header, copy the
// header bytes including the terminator from the left and header-1 from the
// right).
fn emitCoreArrConcat2(backend: &mut X86Backend, buf: string, pos: int) -> int:
    cp: mut = 0
    cp = cp + e2PushReg(buf, pos + cp, 3)
    cp = cp + e2PushReg(buf, pos + cp, 12)
    cp = cp + e2PushReg(buf, pos + cp, 13)
    cp = cp + e2PushReg(buf, pos + cp, 14)
    cp = cp + e2PushReg(buf, pos + cp, 15)
    cp = cp + e2MovRegReg(buf, pos + cp, 12, 7)
    cp = cp + e2MovRegReg(buf, pos + cp, 13, 6)
    cp = cp + e2LoadAtRegDisp8(buf, pos + cp, 14, 12, -8)
    cp = cp + e2LoadAtRegDisp8(buf, pos + cp, 15, 13, -8)
    // rcx = 8 - 8*mode: the extra header bytes for array data, zero for text.
    cp = cp + e2MovRegReg(buf, pos + cp, 0, 2)
    cp = cp + e2ShlRegImm8(buf, pos + cp, 0, 3)
    cp = cp + e2MovRegImm32Wide(buf, pos + cp, 1, 8)
    cp = cp + e2SubRegReg64(buf, pos + cp, 1, 0)
    cp = cp + e2SubRegReg64(buf, pos + cp, 14, 1)
    // r15 = hR - (8 - 8m + m): hR-8 for arrays, hR-1 for text.
    cp = cp + e2MovRegReg(buf, pos + cp, 0, 1)
    cp = cp + e2AddRegReg64(buf, pos + cp, 0, 2)
    cp = cp + e2SubRegReg64(buf, pos + cp, 15, 0)
    cp = cp + e2MovRegReg(buf, pos + cp, 7, 14)
    cp = cp + e2AddRegReg64(buf, pos + cp, 7, 15)
    cp = cp + e2AddRegReg64(buf, pos + cp, 7, 1)
    byteStore(buf, pos + cp, 232)
    e2Imm32(buf, pos + cp + 1, 0)
    backend.allocPatches = [...backend.allocPatches, pos + cp]
    cp = cp + 5
    cp = cp + e2MovRegReg(buf, pos + cp, 7, 0)
    cp = cp + e2MovRegReg(buf, pos + cp, 6, 12)
    cp = cp + e2MovRegReg(buf, pos + cp, 1, 14)
    cp = cp + e2CldRepMovsb(buf, pos + cp)
    cp = cp + e2MovRegReg(buf, pos + cp, 6, 13)
    cp = cp + e2MovRegReg(buf, pos + cp, 1, 15)
    cp = cp + e2CldRepMovsb(buf, pos + cp)
    cp = cp + e2PopReg(buf, pos + cp, 15)
    cp = cp + e2PopReg(buf, pos + cp, 14)
    cp = cp + e2PopReg(buf, pos + cp, 13)
    cp = cp + e2PopReg(buf, pos + cp, 12)
    cp = cp + e2PopReg(buf, pos + cp, 3)
    byteStore(buf, pos + cp, 195)
    cp = cp + 1
    while cp < 160:
        byteStore(buf, pos + cp, 144)
        cp = cp + 1
    return 160

fn elfGen(image: OutputImage, table: X86Table, encoding: &mut HitEncoding, layout: &mut ElfLayout, backend: &mut X86Backend, rtStubs: bool, bigEnabled: bool) -> int?:
    // Scratch slots are table-mode storage for lowering-synthesized values. A
    // non-table build keeps its frame layout unchanged.
    buf := image.bytes
    capacity := image.capacity
    scratchReserve := scratchSlotCount()
    rodataBase: mut = 0
    backend.bigEnabled = bigEnabled
    layout.bssVa = none
    layout.entryOff = none
    // Mark global variables for RIP-relative addressing
    x86MarkGlobals(&mut backend)
    funcMapReset(&mut backend)
    globalVarMapReset(&mut backend)

    // Reset scratch-emission garbage (res_labels -> emit_instr -> pollutes rip_patch arrays)

    println("  elf: Phase 1 (rodata layout)...")
    // Phase 1: rodata layout: collect string constants
    g2StrReset(&mut backend)
    si: mut = 0
    while si < backendIrStrConstCount(&backend.program):
        g2StrOff(&mut backend, backendStringConstantAt(&backend.program, si))
        si = si + 1
    // Find g_rt_argc/g_rt_argv_ptr via name_idx (no streq loop)
    backend.argcVar = none
    backend.argvVar = none
    backend.currentArenaVar = none
    backend.heapPtrVar = none
    backend.heapEndVar = none
    argcNi := backendStringIntern(backend, "g_rt_argc")
    argvNi := backendStringIntern(backend, "g_rt_argv_ptr")
    curArenaNi := backendStringIntern(backend, "g_current_arena")
    // Global indices used by heap expansion.
    curNi6 := backendStringIntern(backend, "g_heap_ptr")
    curNi7 := backendStringIntern(backend, "g_heap_end")
    for gvsi in 0..backendIrGlobalCount(&backend.program):
        ni := backendGlobalNodeAt(&backend.program, gvsi)
        if ni == argcNi:
            backend.argcVar = backendGlobalVarAt(&backend.program, gvsi)
        if ni == argvNi:
            backend.argvVar = backendGlobalVarAt(&backend.program, gvsi)
        if ni == curArenaNi:
            backend.currentArenaVar = backendGlobalVarAt(&backend.program, gvsi)
        if ni == curNi6:
            backend.heapPtrVar = backendGlobalVarAt(&backend.program, gvsi)
        if ni == curNi7:
            backend.heapEndVar = backendGlobalVarAt(&backend.program, gvsi)
    // Phase 2: compute sizes for all functions
    // Clear backend-derived function tables. backendIrFuncCount(&backend.program) is CCR input and
    // is intentionally not reset.
    backend.funcOffCount = 0
    println("  elf: Phase 2 (size calc)...")
    // Estimate function code sizes (~8B/inst average). Correct BSS position
    // computed after Phase 3 emit (see rip_patch fixup below).
    maxLabels: mut = 0
    for sfi in 0..backendIrFuncCount(&backend.program):
        ist2 := backendFunctionInstrStart(&backend.program, sfi)
        ic2 := backendFunctionInstrCount(&backend.program, sfi)
        // Count label indices for g_label_poses allocation
        curLabels: mut = 0
        for ii2 in 0..ic2:
            op := backendInstructionAt(&backend.program, ist2 + ii2).op
            if op == BackendOpKind::Label:
                lx := backendInstructionAt(&backend.program, ist2 + ii2).first
                if lx >= 0 && lx + 1 > curLabels:
                    curLabels = lx + 1
            if op == BackendOpKind::Jump:
                lz := backendInstructionAt(&backend.program, ist2 + ii2).first
                if lz + 1 > curLabels:
                    curLabels = lz + 1
        if curLabels > maxLabels:
            maxLabels = curLabels
        growFuncCodeSz(&mut backend, sfi + 1)
        encodeField(backend.funcCodeSizes, sfi * 8, ic2 * 5, littleEndianField(8))

    totalCode: mut = emitStartSize(&backend, backend.bigEnabled)
    fi: mut = 0
    g2Init()
    while fi < backendIrFuncCount(&backend.program):
        if fi % 50 == 0:
            println("    func ${fi}/${backendIrFuncCount(&backend.program)}")
        ni := backendFunctionNameAt(&backend.program, fi)
        stubName := backendStringAt(&backend, ni)
        stub := if backendFunctionInstrCount(&backend.program, fi) == 0 => runtimeStubSize(stubName, backend.bigEnabled) else => 0
        if backendFunctionInstrStart(&backend.program, fi) == 4294967295 && stub == 0:
            fi = fi + 1
            next
        growFuncOffsets(backend, backend.funcOffCount * 2 + 2)
        funcOffSetNode(backend, backend.funcOffCount, ni)
        funcOffSetPc(backend, backend.funcOffCount, totalCode)
        funcOffSet(&mut backend, backendStringIntern(backend, backendStringAt(backend, ni)), backend.funcOffCount)
        backend.funcOffCount = backend.funcOffCount + 1

        vc2 := backendFunctionVarCount(&backend.program, fi)
        vs2 := backendFunctionVarStart(&backend.program, fi)
        pc2 := backendFunctionParamCount(&backend.program, fi)

        fsz := decodeField(backend.funcCodeSizes, fi * 8, signedLittleEndianField(8))
        if stub > 0:
            totalCode = totalCode + stub
        else:
            // Frame size comes from frame.cr. SysV requires 16-byte alignment: after
            // a call rsp is 8 mod 16. With opt >= 1 there are 6 pushes (rbx, r12-r15,
            // rbp), so the frame size must be 8 mod 16. With opt < 1 there is 1 push
            // (rbp), so the frame size must be 0 mod 16. This dry-run and the Phase 3
            // sub rsp immediate call the same frameSize. The frame byte count is
            // frameOverhead and must match the actual framePrologue and frameEpilogue
            // emission. This file does not compute frame sizes.
            dryStackSize := frameSize(vc2 + scratchReserve, backend.optLevel)
            totalCode = totalCode + frameOverhead(dryStackSize, backend.optLevel)
            totalCode = totalCode + sysVParameterSaveSize(&backend.program, vs2, pc2)
            totalCode = totalCode + fsz
        fi = fi + 1
    rdSz := g2RodataSz(&backend)
    totalCode = totalCode + 6  // _init_globals

    // alloc: bump allocator for heap allocation in ELF output
    // Find alloc's name index in .ccr string table (not runtime str_intern)
    allocNi: mut = -1
    for asi in 0..backendStringCount(backend):
        if streq(backendStringAt(backend, asi), "alloc") != 0:
            allocNi = asi
            break
    if allocNi < 0:
        allocNi = backendStringIntern(backend, "alloc")
    growFuncOffsets(backend, backend.funcOffCount * 2 + 2)
    funcOffSetNode(backend, backend.funcOffCount, allocNi)
    funcOffSetPc(backend, backend.funcOffCount, totalCode)
    funcOffSet(&mut backend, backendStringIntern(backend, backendStringAt(backend, allocNi)), backend.funcOffCount)
    backend.funcOffCount = backend.funcOffCount + 1
    totalCode = totalCode + 16 + ALLOC_BLOB_SIZE
    // heap_expand
    growFuncOffsets(backend, backend.funcOffCount * 2 + 2)
    funcOffSetNode(backend, backend.funcOffCount, backendStringIntern(backend, "heap_expand"))
    funcOffSetPc(backend, backend.funcOffCount, totalCode)
    funcOffSet(&mut backend, backendStringIntern(backend, "heap_expand"), backend.funcOffCount)
    backend.funcOffCount = backend.funcOffCount + 1
    totalCode = totalCode + 86  // heap_expand with allocator-state save/restore
    // sched_call trampolines (0..4)
    growFuncOffsets(backend, backend.funcOffCount * 2 + 2)
    funcOffSetNode(backend, backend.funcOffCount, backendStringIntern(backend, "sched_call_0"))
    funcOffSetPc(backend, backend.funcOffCount, totalCode)
    funcOffSet(&mut backend, backendStringIntern(backend, "sched_call_0"), backend.funcOffCount)
    backend.funcOffCount = backend.funcOffCount + 1
    totalCode = totalCode + schedTrampSz(0)
    growFuncOffsets(backend, backend.funcOffCount * 2 + 2)
    funcOffSetNode(backend, backend.funcOffCount, backendStringIntern(backend, "sched_call_1"))
    funcOffSetPc(backend, backend.funcOffCount, totalCode)
    funcOffSet(&mut backend, backendStringIntern(backend, "sched_call_1"), backend.funcOffCount)
    backend.funcOffCount = backend.funcOffCount + 1
    totalCode = totalCode + schedTrampSz(1)
    growFuncOffsets(backend, backend.funcOffCount * 2 + 2)
    funcOffSetNode(backend, backend.funcOffCount, backendStringIntern(backend, "sched_call_2"))
    funcOffSetPc(backend, backend.funcOffCount, totalCode)
    funcOffSet(&mut backend, backendStringIntern(backend, "sched_call_2"), backend.funcOffCount)
    backend.funcOffCount = backend.funcOffCount + 1
    totalCode = totalCode + schedTrampSz(2)
    growFuncOffsets(backend, backend.funcOffCount * 2 + 2)
    funcOffSetNode(backend, backend.funcOffCount, backendStringIntern(backend, "sched_call_3"))
    funcOffSetPc(backend, backend.funcOffCount, totalCode)
    funcOffSet(&mut backend, backendStringIntern(backend, "sched_call_3"), backend.funcOffCount)
    backend.funcOffCount = backend.funcOffCount + 1
    totalCode = totalCode + schedTrampSz(3)
    growFuncOffsets(backend, backend.funcOffCount * 2 + 2)
    funcOffSetNode(backend, backend.funcOffCount, backendStringIntern(backend, "sched_call_4"))
    funcOffSetPc(backend, backend.funcOffCount, totalCode)
    funcOffSet(&mut backend, backendStringIntern(backend, "sched_call_4"), backend.funcOffCount)
    backend.funcOffCount = backend.funcOffCount + 1
    totalCode = totalCode + schedTrampSz(4)
    if rtStubs:
        // g_set_curg / g_get_curg bridges (11 bytes each): pure-static self-containment
        growFuncOffsets(backend, backend.funcOffCount * 2 + 2)
        funcOffSetNode(backend, backend.funcOffCount, backendStringIntern(backend, "g_set_curg"))
        funcOffSetPc(backend, backend.funcOffCount, totalCode)
        funcOffSet(&mut backend, backendStringIntern(backend, "g_set_curg"), backend.funcOffCount)
        backend.funcOffCount = backend.funcOffCount + 1
        totalCode = totalCode + 11
        growFuncOffsets(backend, backend.funcOffCount * 2 + 2)
        funcOffSetNode(backend, backend.funcOffCount, backendStringIntern(backend, "g_get_curg"))
        funcOffSetPc(backend, backend.funcOffCount, totalCode)
        funcOffSet(&mut backend, backendStringIntern(backend, "g_get_curg"), backend.funcOffCount)
        backend.funcOffCount = backend.funcOffCount + 1
        totalCode = totalCode + 11
        // per-thread TLS + atomic stubs: 11 * 16 bytes (incl. rt_set_m_idx)
        totalCode = totalCode + 176
        // naked rt_sigreturn trampoline (7 bytes, padded to 16)
        totalCode = totalCode + 16

    hdrTotal: mut = EHDR_SIZE + 12 * PHDR_SIZE
    if hdrTotal + totalCode > capacity:
        return Err X86Error::OutputBufferTooSmall(<needed: hdrTotal + totalCode, capacity: capacity>)
    rodataBase = totalCode
    rodataBase = hdrTotal + rodataBase

    println("  elf: Phase 3 (emit)...")
    // Phase 3: emit to buffer
    cp: mut = hdrTotal  // skip ELF header + program headers

    // NB: X86Backend.isGlobal is marked before Phase 0: no need to redo

    // ── _start (measured size from Phase 2) ──
    cp = cp + emitStart(&mut backend, buf, cp)

    // ── All functions ──
    // Per-run emission counter: reset before the sizing-result Phase 3 pass so
    // it counts real emission only, not the Phase 2 sizing calls.
    // Global label -> absolute position map for the rodata table writer. g_label_poses
    // is overwritten per function; table targets are global label numbers.
    if backend.labelAbsCap < maxLabels:
        growLabelAbs(&mut backend, maxLabels)
    for labAbsI in 0..maxLabels:
        encodeField(backend.labelAbs, labAbsI * 8, -1, littleEndianField(8))
    fi = 0
    for fi in 0..backendIrFuncCount(&backend.program):
        println("    emit func ${fi}/${backendIrFuncCount(&backend.program)}")
        ni := backendFunctionNameAt(&backend.program, fi)
        ist := backendFunctionInstrStart(&backend.program, fi)
        ic := backendFunctionInstrCount(&backend.program, fi)
        stubName := backendStringAt(&backend, ni)
        stub := if ic == 0 => runtimeStubSize(stubName, backend.bigEnabled) else => 0
        if ist == 4294967295 && stub == 0:
            next
        growFuncCp(&mut backend, fi + 1)
        encodeField(backend.funcCodePositions, fi * 8, cp, littleEndianField(8))
        // Override with actual position for backward calls
        normNi := backendStringIntern(backend, backendStringAt(backend, ni))
        funcCpSet(&mut backend, normNi, cp)
        offRow := funcOffGet(&backend, normNi)
        if offRow != none:
            offIndex := x86RequiredVar(offRow)
            funcOffSetPc(backend, offIndex, cp - codeOffset())
        vc := backendFunctionVarCount(&backend.program, fi)
        encoding.scratchBase = vc
        vs := backendFunctionVarStart(&backend.program, fi)
        pc := backendFunctionParamCount(&backend.program, fi)

        g2Init()
        backend.varStart = vs
        if stub > 0:
            cp = cp + emitRuntimeStub(&mut backend, stubName, buf, cp)
            next
        // Frame size uses the shared frameSize; SysV 16-byte alignment is
        // the same rule as the Phase 2 dry-run.
        stackSize := frameSize(vc + scratchReserve, backend.optLevel)

        // Prologue, parameter stores, and register parameter loads
        // (frame.cr framePrologue). With opt >= 1: save the callee-saved registers,
        // push rbp, mov rbp,rsp, reserve the frame with a placeholder immediate,
        // store parameters (XMM, int, stack), clear parameter tags, then load
        // register-allocated parameters. stackSize is the frameSize result.
        cp = framePrologue(&mut backend, stackSize, buf, cp)
        cp = sysVEnterFunction(&mut backend, vs, pc, buf, cp)

        // Function body: emit instructions.
        savedStackSize := stackSize  // save frame size before emission

        for offset in 0..ic:
            instIdx := ist + offset
            // The image buffer is a fixed contract: fail before a write could
            // step past its capacity instead of corrupting adjacent storage.
            if imageRoom(image, cp, 32) == false:
                return Err X86Error::OutputBufferTooSmall(<needed: cp + 32, capacity: image.capacity>)
            hitInstructionPositionSet(encoding, instIdx, cp)
            written := emitInstrTabled(instIdx, buf, cp, &table, encoding, &mut backend)
            catch:
                | problem =>
                    // Emitters and the table lowering both fail with X86Error
                    // variants; forward the concrete variant unchanged.
                    return Err problem
            cp = cp + written

        // Epilogue (frame.cr frameEpilogue). Patch returns, fill the sub rsp
        // immediate with save_ss, emit the epilogue (add rsp, reverse
        // callee-saved pops with opt >= 1, pop rbp, ret).
        cp = frameEpilogue(savedStackSize, buf, cp, &mut backend)
    // Event-stream rel32 backfill. A jump records an event-ordinal relocation
    // during event emission; the ordinal resolves through the recorded event
    // positions. Function and external relocations are not implemented.
    relocationIndex: mut = 0
    while relocationIndex < encoding.relocationCount:
        relocation := encoding.relocations[relocationIndex]
        match relocation.kind:
            | HitRelocationKind::Event =>
                match hitEventPosition(encoding, relocation.target):
                    | none =>
                        println("  MISSING event position for rel target ordinal ${relocation.target}")
                    | found =>
                        relativeBytes := relocationSize32 / 8
                        encodeField(buf, relocation.position, found - (relocation.position + relativeBytes), littleEndianField(relativeBytes))
            | HitRelocationKind::Label =>
                match hitLabelInstruction(encoding, relocation.target):
                    | none =>
                        println("  MISSING instruction for label ${relocation.target}")
                    | instruction =>
                        match hitInstructionPosition(encoding, instruction):
                            | none =>
                                println("  MISSING position for label instruction ${instruction}")
                            | position =>
                                relativeBytes := relocationSize32 / 8
                                encodeField(buf, relocation.position, position - (relocation.position + relativeBytes), littleEndianField(relativeBytes))
            | HitRelocationKind::Function =>
                // A call target names a function by its interned name index. A
                // known function resolves to its code offset; an unknown one
                // becomes the same external relocation the retained call path
                // records, so dynamic linking stays one mechanism.
                nameIndex := relocation.target
                targetOffset: int, mut = -1
                for index in 0..backend.funcOffCount:
                    if funcOffNodeAt(backend, index) == nameIndex:
                        targetOffset = funcOffPcAt(backend, index)
                        break
                relativeBytes := relocationSize32 / 8
                if targetOffset >= 0:
                    targetAddress := codeOffset() + targetOffset
                    encodeField(buf, relocation.position, targetAddress - (relocation.position + relativeBytes), littleEndianField(relativeBytes))
                else:
                    backend.extRelocs = x86PatchAdd(backend.extRelocs, relocation.position, nameIndex)
                    encodeField(buf, relocation.position, 0, littleEndianField(relativeBytes))
            | HitRelocationKind::FunctionAddress =>
                // A function address is the same target question as a call, but
                // it is a RIP-relative address materialization rather than a
                // call displacement. An external target stays a symbol
                // reference for the linker; it is not an internal code offset.
                nameIndex := relocation.target
                targetOffset: int, mut = -1
                for index in 0..backend.funcOffCount:
                    if funcOffNodeAt(backend, index) == nameIndex:
                        targetOffset = funcOffPcAt(backend, index)
                        break
                relativeBytes := relocationSize32 / 8
                if targetOffset >= 0:
                    targetAddress := codeOffset() + targetOffset
                    encodeField(buf, relocation.position, targetAddress - (relocation.position + relativeBytes), littleEndianField(relativeBytes))
                else:
                    backend.extAddrRelocs = x86PatchAdd(backend.extAddrRelocs, relocation.position, nameIndex)
                    encodeField(buf, relocation.position, 0, littleEndianField(relativeBytes))
            | HitRelocationKind::External =>
                // An external symbol is resolved by the linker after emission.
                // Record the displacement field and the interned symbol name; the
                // linker normalizes a field offset back to its call opcode.
                backend.extRelocs = x86PatchAdd(backend.extRelocs, relocation.position, relocation.target)
                relativeBytes := relocationSize32 / 8
                encodeField(buf, relocation.position, 0, littleEndianField(relativeBytes))
        relocationIndex += 1
    encoding.relocations = []
    encoding.relocationCount = 0
    encoding.relocationsCap = 0

    // ── _init_globals ──
    cp = cp + e2PushReg(buf, cp, 5)
    cp = cp + e2MovRbpRsp(buf, cp)
    cp = cp + e2PopReg(buf, cp, 5)
    cp = cp + e2Ret(buf, cp)

    // ── alloc (bump allocator) ──
    // BSS VA will be computed after all code emitted: placeholder for now
    bssVa: mut = ((TEXT_BASE + cp + 4096 + 4095) / 4096) * 4096

    // Count positive global entries, not the max var index: g_ir_globals can
    // contain duplicate var ids, and the offset loop below assigns one slot per
    // entry. Using max_gv + 1 would put heap_start inside the globals area.
    gcount: mut = 0
    for gsi in 0..backendIrGlobalCount(&backend.program):
        gvv := backendGlobalVarAt(&backend.program, gsi)
        if gvv >= 0:
            gcount = gcount + 1
    globalsSize: mut = (gcount + 1) * 8
    if globalsSize < 256:
        globalsSize = 256
    if rtStubs:
        globalsSize = checkedAdd(globalsSize, 8)
    globalsSize = checkedAdd(globalsSize, 32)   // main TLS block at the end of BSS
    // + current_g slot + main TLS block
    dataBytes := checkedAdd(checkedAdd(16, globalsSize), 4095)
    dataMemsz: mut = checkedMul(dataBytes / 4096, 4096)
    layout.bssSize = globalsSize
    allocSz := emitAllocBody(&mut backend, buf, cp, bssVa, globalsSize, dataMemsz)
    allocStart := cp
    gCurgStubStart: mut = -1
    cp = cp + allocSz

    // ── heap_expand ──
    heapExpandStart: mut = cp
    cp = cp + emitHeapExpand(&mut backend, buf, cp, bssVa)
    // Update heap_expand's and alloc's func_offsets rows to real positions.
    heRow := funcOffGet(&backend, backendStringIntern(backend, "heap_expand"))
    if heRow != none:
        heIndex := x86RequiredVar(heRow)
        funcOffSetPc(backend, heIndex, heapExpandStart - codeOffset())
    allocRow := funcOffGet(&backend, backendStringIntern(backend, backendStringAt(backend, allocNi)))
    if allocRow != none:
        allocIndex := x86RequiredVar(allocRow)
        funcOffSetPc(backend, allocIndex, allocStart - codeOffset())

    // Patch all IR_ALLOC_STRUCT/ARRAY/MAKE_ENUM call sites to point to alloc
    // alloc_patch_pos entries are buffer positions of the 5-byte call instruction
    // alloc offset = alloc_start - codeOffset() (relative to code section start)
    allocCodeOff := allocStart - codeOffset()
    for callPos in backend.allocPatches:
        rel := (codeOffset() + allocCodeOff) - (callPos + 5)
        e2Imm32(buf, callPos + 1, rel)
    backend.allocPatches = []

    // ── arena_new/arena_reset stubs (fallback when arena.cr not imported) ──
    // These are only used when the functions aren't compiled from user code.
    // If the user imports arena, the compiled versions in g_ir_func_name_idx take priority.
    growFuncOffsets(backend, backend.funcOffCount * 2 + 2)
    funcOffSetNode(backend, backend.funcOffCount, backendStringIntern(backend, "arena_new"))
    funcOffSetPc(backend, backend.funcOffCount, cp - codeOffset())
    funcOffSet(&mut backend, backendStringIntern(backend, "arena_new"), backend.funcOffCount)
    backend.funcOffCount = backend.funcOffCount + 1
    cp = cp + e2Ret(buf, cp)

    growFuncOffsets(backend, backend.funcOffCount * 2 + 2)
    funcOffSetNode(backend, backend.funcOffCount, backendStringIntern(backend, "arena_reset"))
    funcOffSetPc(backend, backend.funcOffCount, cp - codeOffset())
    funcOffSet(&mut backend, backendStringIntern(backend, "arena_reset"), backend.funcOffCount)
    backend.funcOffCount = backend.funcOffCount + 1
    cp = cp + e2Ret(buf, cp)

    // Early clear fallback. Only emit it when the program actually contains an
    // IR_ARENA_CLEAR, so programs without a plan keep the exact v1 ELF.
    hasClear: mut = 0
    for hi in 0..backendIrInstrCount(&backend.program):
        if backendInstructionAt(&backend.program, hi).op == BackendOpKind::ArenaClear:
            hasClear = 1
            break
    if hasClear != 0:
        growFuncOffsets(backend, backend.funcOffCount * 2 + 2)
        funcOffSetNode(backend, backend.funcOffCount, backendStringIntern(backend, "arena_clear"))
        funcOffSetPc(backend, backend.funcOffCount, cp - codeOffset())
        funcOffSet(&mut backend, backendStringIntern(backend, "arena_clear"), backend.funcOffCount)
        backend.funcOffCount = backend.funcOffCount + 1
        cp = cp + e2Ret(buf, cp)

    // ── scheduler call trampolines ──
    schedRegOne(&mut backend, "sched_call_0", 0, cp)
    cp = cp + emitSchedCall(buf, cp, 0)
    schedRegOne(&mut backend, "sched_call_1", 1, cp)
    cp = cp + emitSchedCall(buf, cp, 1)
    schedRegOne(&mut backend, "sched_call_2", 2, cp)
    cp = cp + emitSchedCall(buf, cp, 2)
    schedRegOne(&mut backend, "sched_call_3", 3, cp)
    cp = cp + emitSchedCall(buf, cp, 3)
    schedRegOne(&mut backend, "sched_call_4", 4, cp)
    cp = cp + emitSchedCall(buf, cp, 4)

    // ── g_set_curg / g_get_curg bridge stubs (pure-static self-contained runtime) ──
    // Provisional BSS VA (0); re-emitted in place after final bss_va is known.
    if rtStubs:
        gCurgStubStart = cp
        cp = cp + emitCurgStubs(buf, cp, 0)
        // Update func_offsets entries to real positions (call_patch fallback uses these)
        gsRow := funcOffGet(&backend, backendStringIntern(backend, "g_set_curg"))
        if gsRow != none:
            gsIndex := x86RequiredVar(gsRow)
            funcOffSetPc(backend, gsIndex, gCurgStubStart - codeOffset())
        ggRow := funcOffGet(&backend, backendStringIntern(backend, "g_get_curg"))
        if ggRow != none:
            ggIndex := x86RequiredVar(ggRow)
            funcOffSetPc(backend, ggIndex, gCurgStubStart - codeOffset() + 11)

        // TLS/atomic stubs: fixed 16-byte slots.
        tlsStart := cp
        cp = cp + emitRtTlsStubs(buf, cp)
        schedRegOne(&mut backend, "rt_m_idx", 0, tlsStart)
        schedRegOne(&mut backend, "rt_current_arena", 0, tlsStart + 16)
        schedRegOne(&mut backend, "rt_set_current_arena", 0, tlsStart + 32)
        schedRegOne(&mut backend, "rt_arena_suspend", 0, tlsStart + 48)
        schedRegOne(&mut backend, "rt_set_arena_suspend", 0, tlsStart + 64)
        schedRegOne(&mut backend, "rt_atomic_load", 0, tlsStart + 80)
        schedRegOne(&mut backend, "rt_atomic_store", 0, tlsStart + 96)
        schedRegOne(&mut backend, "rt_atomic_xchg", 0, tlsStart + 112)
        schedRegOne(&mut backend, "rt_atomic_cas", 0, tlsStart + 128)
        schedRegOne(&mut backend, "rt_atomic_fetch_add", 0, tlsStart + 144)
        schedRegOne(&mut backend, "rt_set_m_idx", 0, tlsStart + 160)
        schedRegOne(&mut backend, "rt_sp", 0, tlsStart + 176)

        // Naked signal restorer: must keep RSP at the signal frame.
        schedRegOne(&mut backend, "rt_sigreturn_stub", 0, cp)
        cp = cp + emitRtSigreturnStub(buf, cp)

    // ── Fiber runtime stubs (fiber_init / fiber_switch) ──
    // The conc activation scheduler uses these directly; the legacy goroutine
    // wrapper was retired in CP-6.
    if rtStubs:
        schedRegOne(&mut backend, "fiber_init", 0, cp)
        schedRegOne(&mut backend, "fiber_switch", 0, cp + 20)
        cp = cp + emitGoroutineStubs(buf, cp)
        // m_start_workers: worker thread launcher (clone). worker_entry
        // (15 bytes) precedes the public entry so its RIP-relative LEA stays
        // backward; register the public symbol at cp + 15.
        schedRegOne(&mut backend, "m_start_workers", 0, cp + 15)
        cp = cp + emitMStartWorkers(&mut backend, buf, cp)

    // ── BigInt runtime blob (--big-int) ──
    // The generated blob is raw-core machine code plus its data.  It is placed
    // in the code segment; --big-int marks that segment writable so the runtime's
    // g_bi_error/g_bi_rem slots work.  All intra-blob relocations were resolved
    // by tools/gen_bigint_blob.py; the only external calls are the four alloc
    // sites, which are patched to the allocator emitted above.
    if backend.bigEnabled:
        blob := bigint_blob_bytes()
        blobStart := cp
        for bi in 0..BIGINT_BLOB_SIZE:
            byteStore(buf, blobStart + bi, byteLoad(blob, bi))
        cp = cp + BIGINT_BLOB_SIZE

        // Register every bi_* entry so IR_CALL placeholders and the arithmetic
        // cold paths resolve through the normal func_offsets fallback.
        for sci in 0..bigint_blob_symbol_count():
            sym_name := bigint_blob_symbol_name(sci)
            symOff := bigint_blob_symbol(sym_name)
            if symOff != none:
                foundSymOff := x86RequiredVar(symOff)
                growFuncOffsets(backend, backend.funcOffCount * 2 + 2)
                funcOffSetNode(backend, backend.funcOffCount, backendStringIntern(backend, sym_name))
                funcOffSetPc(backend, backend.funcOffCount, blobStart + foundSymOff - codeOffset())
                funcOffSet(&mut backend, backendStringIntern(backend, sym_name), backend.funcOffCount)
                backend.funcOffCount = backend.funcOffCount + 1
        for aci in 0..bigint_blob_alloc_count():
            aoff := x86RequiredVar(bigint_blob_alloc_off(aci))
            callPos := blobStart + aoff
            // gen_bigint_blob records the relocation offset, i.e. the first byte
            // of the call's rel32 immediate.  The call opcode is at call_pos-1.
            e2Imm32(buf, callPos, allocStart - (callPos + 4))

    // ── Concurrency runtime blob ──
    // The channel API declarations have no V6 body. A program that uses them
    // carries a raw implementation blob; its four API stubs jump into it.
    concNeeded: mut = false
    if findAllocBlobFunc(&mut backend, "conc_chan_make") != none:
        concNeeded = true
    if findAllocBlobFunc(&mut backend, "conc_sched_send_int") != none:
        concNeeded = true
    if findAllocBlobFunc(&mut backend, "conc_sched_recv_int") != none:
        concNeeded = true
    if findAllocBlobFunc(&mut backend, "conc_sched_close") != none:
        concNeeded = true
    if concNeeded:
        if imageRoom(image, cp, CONC_BLOB_SIZE + 4096) == false:
            return Err X86Error::OutputBufferTooSmall(<needed: cp + CONC_BLOB_SIZE + 4096, capacity: capacity>)
        blob := conc_blob_bytes()
        blobStart := cp
        for bi in 0..CONC_BLOB_SIZE:
            byteStore(buf, blobStart + bi, byteLoad(blob, bi))
        cp = cp + CONC_BLOB_SIZE
        // Runtime state lives in the blob. Keep the code segment writable for
        // this target instance, as the BigInt runtime does.
        backend.codeWritable = true
        for aci in 0..conc_blob_alloc_count():
            aoff := x86RequiredVar(conc_blob_alloc_off(aci))
            callPos := blobStart + aoff
            e2Imm32(buf, callPos, allocStart - (callPos + 4))
        for ppi in 0..conc_blob_pointer_count():
            fieldOff := x86RequiredVar(conc_blob_pointer_field(ppi))
            targetOff := x86RequiredVar(conc_blob_pointer_target(ppi))
            encodeField(buf, blobStart + fieldOff, TEXT_BASE + blobStart + targetOff, littleEndianField(8))
        for eci in 0..conc_blob_external_count():
            ename := conc_blob_external_name(eci)
            eoff := x86RequiredVar(conc_blob_external_off(eci))
            targetOpt := findAllocBlobFunc(&mut backend, ename)
            if targetOpt == none:
                println("error: concurrency blob: unresolved runtime symbol " + ename)
                backend.allocBlobError = true
            else:
                targetPos := x86RequiredVar(targetOpt)
                field := blobStart + eoff
                e2Imm32(buf, field, targetPos - (field + 4))
        for sci in 0..conc_blob_symbol_count():
            symName := conc_blob_symbol_name(sci)
            symOffOpt := conc_blob_symbol(symName)
            if symOffOpt == none:
                println("error: concurrency blob: missing entry " + symName)
                backend.allocBlobError = true
            else:
                targetPos := blobStart + x86RequiredVar(symOffOpt)
                if patchConcEntry(&mut backend, buf, symName, targetPos) == false:
                    println("error: concurrency blob: missing channel stub " + symName)
                    backend.allocBlobError = true

    funcCpMapBuild(&mut backend)
    // ── Patch forward calls using actual cp positions ──
    // Phase 3 stored cp at start of each function in backend.funcCodePositions. The
    // allocator body is re-emitted later; its call placeholders are resolved by
    // a second call after that re-emission.
    patchForwardCalls(buf, cp, &mut backend)

    // ── Patch function addresses (IR_FNADDR movabs placeholders) ──
    // Each placeholder is a movabs r10, imm64 at an absolute buffer position.
    // Resolve the same way as call patches: user functions by name in
    // g_ir_func_name_idx/backend.funcCodePositions, builtins via backend.funcOffsets.
    for patch in backend.fnaddrPatches:
        fpPos := patch.position
        fnNi := patch.name
        fnVa: mut = 0
        dbgFn: mut = 0
        if fnNi >= 0 && strlen(backendStringAt(backend, fnNi)) > 8:
            if streq(substr(backendStringAt(backend, fnNi), 0, 8), "__fnval$") != 0:
                dbgFn = 1
        normFn := backendStringIntern(backend, backendStringAt(backend, fnNi))
        funcCp := funcCpGet(&backend, normFn)
        if funcCp == none:
            offRow := funcOffGet(&backend, normFn)
            if offRow != none:
                offIndex := x86RequiredVar(offRow)
                targetPos := codeOffset() + funcOffPcAt(backend, offIndex)
                if targetPos > 0 && targetPos < cp:
                    fnVa = TEXT_BASE + targetPos
        else:
            foundCp := x86RequiredVar(funcCp)
            if foundCp > 0:
                fnVa = TEXT_BASE + foundCp
        if fnVa > 0:
            encodeField(buf, fpPos + 2, fnVa, littleEndianField(8))
        else:
            // Not a local function: leave the imm64 as a symbol address to be
            // resolved by the linker (static symbol, or a dynamic PLT entry).
            backend.extAddrPatches = x86PatchAdd(backend.extAddrPatches, fpPos + 2, fnNi)
            if dbgFn != 0:
                println("[fnaddr] UNMATCHED name=" + backendStringAt(backend, fnNi) + " funcs=" + intStr(backendIrFuncCount(&backend.program)))
    // The imm64 placeholder starts after the movabs opcode.
    backend.fnaddrPatches = []

    // ── bss_init: zero the BSS globals area before _start ──
    // Emitted as part of .text, right after user code: its bss_va displacement
    // is patched later, once the final BSS base is known.
    bssInitCp := cp
    layout.entryOff = bssInitCp
    bssZeroSize := checkedAdd(16, globalsSize)
    cp = cp + e2LeaRdiRip(buf, cp, 0)
    cp = cp + e2MovEcxImm32(buf, cp, bssZeroSize)
    cp = cp + e2XorEaxEax(buf, cp)
    cp = cp + e2CldRepStosb(buf, cp)
    jmpRel := TEXT_BASE + codeOffset() - (TEXT_BASE + cp + 5)
    cp = cp + e2Jmp(buf, cp, jmpRel)

    // Pad code to page boundary so RW segment doesn't share a page with RX
    // (kernel maps shared page with RW permissions -> code becomes non-executable)
    codePadEnd := (cp + 4095) / 4096 * 4096
    while cp < codePadEnd:
        if imageRoom(image, cp, 1) == false:
            return Err X86Error::OutputBufferTooSmall(<needed: cp + 1, capacity: image.capacity>)
        byteStore(buf, cp, 0)
        cp = cp + 1

    // Set rodata base from actual emission position
    rodataBase = cp

    // Patch LEA rodata references (recorded during instr emission)
    for patch in backend.rodataRefPatches:
        rel := rodataBase + patch.name - (patch.position + 7)
        e2Imm32(buf, patch.position + 3, rel)
    backend.rodataRefPatches = []

    // ── .rodata ──
    for si in 0..sequenceCount(backend.stringOffsets):
        s := backendStringAt(backend, backend.stringOffsets[si])
        sl := strlen(s)
        // Write 8-byte length header (sl + null) so strlen via decodeField(s, -8, signedLittleEndianField(8)) works
        if imageRoom(image, cp, 8 + sl + 8) == false:
            return Err X86Error::OutputBufferTooSmall(<needed: cp + 8 + sl + 8, capacity: image.capacity>)
        encodeField(buf, cp, sl + 1, littleEndianField(8))
        cp = cp + 8
        for ci in 0..sl:
            byteStore(buf, cp, byteLoad(s, ci))
            cp = cp + 1
        byteStore(buf, cp, 0)
        cp = cp + 1
        while cp % 8 != 0:
            byteStore(buf, cp, 0)
            cp = cp + 1
    // Dense MATCH jump tables: after strings, before the HIT pool, 4-aligned.
    // The writer rescans functions in emission order with the same predicate, so
    // each table lands at the in-rodata offset recorded by its LEA reference.
    // Strings end 8-aligned, so no pad is needed here.
    if imageRoom(image, cp, 65536) == false:
        return Err X86Error::OutputBufferTooSmall(<needed: cp + 65536, capacity: image.capacity>)
    cp = cp + e2MatchWriteTables(&mut backend, buf, cp)

    // HIT constant pool: lower the constant pool into rodata.
    // 池引用（mov r64, [rip+disp32] 占位）在函数发射期间记录（instr.cr 编码器）；
    // 字符串区定稿后回填 disp（池区紧随字符串，8B/槽、8 对齐不破）。
    // HIT constant pool: fill every recorded reference, then write the values.
    // A pool load is a RIP-relative mov whose displacement field follows its
    // three opcode/addressing bytes; the pool itself is 8-byte slots.
    patchIndex: mut = 0
    while patchIndex < encoding.poolPatchCount:
        patch := encoding.poolPatches[patchIndex]
        displacement := cp + patch.slot * poolSlotBytes - (patch.position + poolLoadBytes)
        fieldOffset := patch.position + poolLoadBytes - ripDisplacementBytes
        encodeField(buf, fieldOffset, displacement, littleEndianField(ripDisplacementBytes))
        patchIndex += 1
    encoding.poolPatches = []
    encoding.poolPatchCount = 0
    encoding.poolPatchesCap = 0
    slotOffset: int, mut = 0
    poolIndex: mut = 0
    while poolIndex < encoding.poolCount:
        value := decodeField(encoding.pool, poolIndex * 8, signedLittleEndianField(8))
        if imageRoom(image, cp + slotOffset, poolSlotBytes) == false:
            return Err X86Error::OutputBufferTooSmall(<needed: cp + slotOffset + poolSlotBytes, capacity: image.capacity>)
        encodeField(buf, cp + slotOffset, value, littleEndianField(poolSlotBytes))
        slotOffset += poolSlotBytes
        poolIndex += 1
    cp = cp + slotOffset

    // ── Recompute bss_va after all code emitted ──
    // total_code from Phase 2 underestimates; use actual cp for precise calculation.
    // +1 ensures BSS is on a different page from code.
    bssVa = ((TEXT_BASE + cp + 4096 + 4095) / 4096) * 4096
    layout.bssVa = bssVa
    layout.dataMemsz = dataMemsz
    bssRel := bssVa - (TEXT_BASE + bssInitCp + 7)
    e2Imm32(buf, bssInitCp + 3, bssRel)

    // Fill the main TLS block VA now that the final BSS base is known.
    if backend.startTlsPatchPos != none:
        patchPos := x86RequiredVar(backend.startTlsPatchPos)
        tlsVa := bssVa + 16 + globalsSize - 32
        e2Imm32(buf, patchPos, tlsVa - (TEXT_BASE + patchPos + 4))

    // The allocator was emitted earlier with a provisional BSS address.
    // Re-emit it in place now that the final data-segment VA is known.
    emitAllocBody(&mut backend, buf, allocStart, bssVa, globalsSize, dataMemsz)

    // Re-emit heap_expand with correct BSS VA
    emitHeapExpand(&mut backend, buf, heapExpandStart, bssVa)

    // Re-emit g_set_curg/g_get_curg stubs with the final current_g BSS VA.
    // Slot sits at the end of the globals region (globals_size includes +8).
    if rtStubs && gCurgStubStart >= 0:
        curgVa := bssVa + 16 + globalsSize - 8
        emitCurgStubs(buf, gCurgStubStart, curgVa)

    // The re-emitted allocator body wrote fresh call placeholders.
    patchForwardCalls(buf, cp, &mut backend)
    patchAllocBlobCalls(&mut backend, buf, heapExpandStart)

    // ── Allocate BSS for globals ──
    gi2: mut = 0
    goff: mut = 0
    for gi2 in 0..backendIrGlobalCount(&backend.program):
        gv2 := backendGlobalVarAt(&backend.program, gi2)
        if gv2 >= 0:
            growGlobalOff(&mut backend, gv2 + 1)
            encodeField(backend.globalOffsets, gv2 * 8, goff, littleEndianField(8))
            goff = goff + 8
    patchAllocBlobGlobals(&mut backend, buf, bssVa)

    // ── Patch global variable RIP-relative references ──
    for patch in backend.ripPatches:
        if patch.name >= 0:
            leaEndVa := TEXT_BASE + patch.position + 4
            off := decodeField(backend.globalOffsets, patch.name * 8, signedLittleEndianField(8))
            e2Imm32(buf, patch.position, (bssVa + 16 + off) - leaEndVa)
    backend.ripPatches = []

    // ── Patch _start's call to main ──
    // Search backend.funcOffsets by name (indices differ from g_ir_func_name_idx)
    mo: mut = -1
    mainRow := funcOffGet(&backend, backendStringIntern(backend, "main"))
    if mainRow != none:
        mainIndex := x86RequiredVar(mainRow)
        mo = funcOffPcAt(backend, mainIndex)
    // Debug: find ALL entries named "main"
    for bfi4 in 0..backend.funcOffCount:
        if funcOffNodeAt(backend, bfi4) == backendStringIntern(backend, "main"):
            off := funcOffPcAt(backend, bfi4)
            println("  main at [${bfi4}] off=${off} cp=${off + codeOffset()}")
    if mo >= 0 && backend.callMainPos != none:
        callPos := x86RequiredVar(backend.callMainPos)
        rel := mo + codeOffset() - callPos - 5
        e2Imm32(buf, callPos + 1, rel)

    if imageRoom(image, cp, 4096) == false:
        headerNeeded := cp + 4096
        return Err X86Error::OutputBufferTooSmall(<needed: headerNeeded, capacity: capacity>)
    // ── Write ELF header ──
    totalSz := cp
    layout.imageEnd = totalSz
    // Use actual total_sz as code_end so code segment covers all emitted content
    elfWriteHeader(buf, ET_EXEC, EM_X86_64, TEXT_BASE + codeOffset(), EHDR_SIZE, 0, 5, 0, 0, ELFOSABI_SYSV, 0, 0)
    writePhdr(buf, 0, PT_LOAD, PF_RX, 0, TEXT_BASE, TEXT_BASE, totalSz, totalSz, 4096)
    rodataVaSeg := TEXT_BASE + totalSz
    writePhdr(buf, 1, PT_LOAD, PF_RW, totalSz, rodataVaSeg, rodataVaSeg, 0, dataMemsz, 4096)
    writePhdr(buf, 2, PT_NULL, 0, 0, 0, 0, 0, 0, 0)
    writePhdr(buf, 3, PT_NULL, 0, 0, 0, 0, 0, 0, 0)
    writePhdr(buf, 4, PT_GNU_STACK, PF_RW, 0, 0, 0, 0, 0, 8)
    if backend.bigEnabled || backend.codeWritable:
        // Runtime blobs keep writable state in the code segment. Mark that
        // PT_LOAD RWX instead of adding another segment.
        e2Imm32(buf, EHDR_SIZE + 4, 7)
    // Override entry point to bss_init (which zeroes heap then jumps to _start)
    encodeField(buf, E_ENTRY, TEXT_BASE + bssInitCp, littleEndianField(8))
    // Patch data segment VA to match bss_va (page after code+rodata)
    dataPhdrBase := EHDR_SIZE + PHDR_SIZE
    encodeField(buf, dataPhdrBase + P_OFFSET, bssVa - TEXT_BASE, littleEndianField(8))
    encodeField(buf, dataPhdrBase + P_VADDR, bssVa, littleEndianField(8))
    encodeField(buf, dataPhdrBase + P_PADDR, bssVa, littleEndianField(8))
    if backend.allocBlobError:
        return none
    symbols: [ElfFunctionSymbol], mut = []
    symbolIndex: mut = 0
    while symbolIndex < backend.funcOffCount:
        nameIndex := funcOffNodeAt(backend, symbolIndex)
        name := backendStringAt(backend, nameIndex)
        offset := funcOffPcAt(backend, symbolIndex)
        symbols = [...symbols, <name: name, offset: offset>]
        symbolIndex += 1
    mainTlsVa := bssVa + 16 + globalsSize - 32
    layout.tlsVa = mainTlsVa
    heapSize := dataMemsz - 16 - globalsSize
    appended := elfAppendSections(image, totalSz, hdrTotal, rodataBase, bssVa, globalsSize, heapSize, mainTlsVa, TEXT_BASE, symbols)
    return match appended:
        | ElfContainerResult::Completed(<size: size>) => size
        | ElfContainerResult::OutputBufferTooSmall(<needed: needed, capacity: capacity>) => return Err X86Error::OutputBufferTooSmall(<needed: needed, capacity: capacity>)
