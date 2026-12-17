// === targets/x86_64/linux/elf/backendEntry.cr ===
// Composition root for the x86_64/linux/elf backend: flags, .ccr load, the
// linear schedule, HIT lowering, the target fusion image builder, linking, and
// the debug channels. It lives in targets/ because it fuses the architecture,
// format and OS axes; none of those axes calls another axis directly.

// Backend: .ccr to ELF or assembly.
// Supports: --elf (static), --link (dynamic linking)

// ------------------------------------------------------------------
// Instance declaration table
// ------------------------------------------------------------------
// The instance declaration is the only coupling between the kernel and an
// instance. The language has no higher-order functions, so capabilities are data
// fields and dispatch queries the active instance row.
// Each row is 10 i32 fields, 40 bytes:
//   id, name index, opt_min, opt_max, allow_table, allow_link,
//   needs_alloc, needs_verify, needs_eviction, needs_call_sites.
// x86 instance:
//   option window 0..3, link allowed, allocation and verification required.
//   Eviction and call-site checks are declared 0 because static placement has no
//   eviction events and callee-saved registers satisfy call-site contracts.
// The table path is the backend itself; instance_select always returns x86 and
// the debug dispatch queries the same row fields.
INST_X86 : int = 0
INST_TABLE : int = 1
INST_DECL_STRIDE : int = 40    // 行 = 10 × i32（LE）
INST_OFF_ID : int = 0
INST_OFF_NAME : int = 4
INST_OFF_OPT_MIN : int = 8
INST_OFF_OPT_MAX : int = 12
INST_OFF_ALLOW_TABLE : int = 16
INST_OFF_ALLOW_LINK : int = 20
INST_OFF_NEEDS_ALLOC : int = 24
INST_OFF_NEEDS_VERIFY : int = 28
INST_OFF_NEEDS_EVICTION : int = 32     // eviction capability declaration; kernel does not implement it
INST_OFF_NEEDS_CALL_SITES : int = 36   // call-site capability declaration; kernel does not implement it


// Upper bound for the ELF output buffer. The old fixed 16 MiB allocation
// silently overflowed for the self-hosted compiler (33 MiB of text), which
// corrupted code and produced "BAD rip" patch positions.
// Upper bound for the emitted image. The constants are per-part slack, not a
// layout: elfAppendSections checks the produced size against this capacity and
// reports OutputBufferTooSmall instead of writing past the buffer.
// The image starts at one fixed initial capacity; growth is driven by the exact
// size the emitter reports before a write could escape the buffer. There is no
// per-instruction/per-function estimate to keep in sync with the emitter.
ELF_IMAGE_INITIAL_CAPACITY : int = 4194304


fn elfBufBytes() -> int:
    return ELF_IMAGE_INITIAL_CAPACITY

// Run elfGen, growing the image and re-running lowering/emission when the
// initial capacity is too small. machineImage reports the exact needed size
// before any write could escape the buffer, so growth converges on the real
// requirement instead of an estimate.
fn elfGenWithRetry(image: &mut OutputImage, table: X86Table, encoding: &mut HitEncoding, layout: &mut ElfLayout, backend: &mut X86Backend, rtStubs: bool, bigEnabled: bool) -> int?:
    current: OutputImage = <bytes: image.bytes, capacity: image.capacity>
    szOpt := elfGen(current, table, encoding, layout, backend, rtStubs, bigEnabled)
    catch:
        | problem =>
            retry := match problem:
                | X86Error::OutputBufferTooSmall(<needed: needed, capacity: capacity>) => 1
                | _ => 0
            if retry == 0:
                return Err problem
            grownCapacity := image.capacity * 2
            image.bytes = alloc(grownCapacity)
            image.capacity = grownCapacity
            hitEncodingReset(encoding)
            hitLowerProgram(encoding, &table, bigEnabled)
            x86BackendReset(backend)
            layout.bssVa = none
            layout.bssSize = none
            layout.entryOff = none
            layout.dataMemsz = none
            layout.imageEnd = none
            layout.tlsVa = none
            return elfGenWithRetry(image, table, encoding, layout, backend, rtStubs, bigEnabled)
    return szOpt

fn instOptMin(i: int) -> int:
    return 0

fn instOptMax(i: int) -> int:
    if i == INST_TABLE:
        return 0
    return 3

fn instNeedsAlloc(i: int) -> int:
    if i == INST_TABLE:
        return 0
    return 1

fn instNeedsVerify(i: int) -> int:
    if i == INST_TABLE:
        return 0
    return 1

fn splitLinks(linkCtx: &mut LinkContext, val: string):
    sl := strlen(val)
    start: mut = 0
    i: mut = 0
    while i <= sl:
        if i == sl || byteLoad(val, i) == 44:
            if i > start:
                p := substr(val, start, i - start)
                ctxAddSo(linkCtx, p)
            start = i + 1
        i = i + 1

fn x86ErrorReport(problem: X86Error):
    match problem:
        | X86Error::NoX86Projection(<event: event>) =>
            println("error: HIT event ${event} has no x86-64 projection")
        | X86Error::StepInvalid =>
            println("error: HIT step is invalid")
        | X86Error::EncodingRuleViolated(<detail: detail>) =>
            println("error: HIT encoding rule violated in " + detail)
        | X86Error::UnknownField(<name: name>) =>
            println("error: HIT step has unknown field '${name}'")
        | X86Error::UnknownGlue(<name: name>) =>
            println("error: HIT step has unknown glue '${name}'")
        | X86Error::RuntimeMalformed =>
            println("error: HIT runtime section is malformed")
        | X86Error::RuntimeUnsupported =>
            println("error: HIT runtime policy is unsupported")
        | X86Error::FileUnreadable =>
            println("error: HIT table file is unreadable")
        | X86Error::UnknownRegister(<name: name>) =>
            println("error: HIT step names unknown register '${name}'")
        | X86Error::UnsupportedOperand(<slot: slot, source: source>) =>
            println("error: " + slot + " cannot be encoded from " + source)
        | X86Error::MissingPoolLoadStep(<instruction: instruction>) =>
            println("error: instruction ${instruction} has a pool operand but no pool load step")
        | X86Error::RequiredVariableMissing =>
            println("error: backend state lost a required variable")
        | X86Error::UnknownSyscall(<name: name>) =>
            println("error: unknown syscall builtin '${name}'")
        | X86Error::UnsupportedSyscallShape(<name: name, count: count, required: required>) =>
            println("error: ${name} takes ${required} arguments, got ${count}")
        | X86Error::RuntimeBoundMissing(<node: node>) =>
            println("error: .ccr node ${node} has no resolvable runtime bound")
        | X86Error::OutputBufferTooSmall(<needed: needed, capacity: capacity>) =>
            println("error: image needs ${needed} bytes, buffer is ${capacity}")
        | X86Error::InstructionUncovered(<instruction: instruction, rule: rule>) =>
            println("error: instruction ${instruction} is not covered by the table (rule " + rule + ")")

fn corearchMain() -> int:
    cliState: CliState, mut = cliInit("corearch", "Core architecture backend")
    backendFlagsRegister(&mut cliState)

    outcome := cliParse(&mut cliState)
    catch:
        | problem =>
            println(cliErrorText(problem))
            cliHelp(&cliState)
            return 1
    helpRequested := match outcome:
        | CliParseOutcome::HelpRequested => true
        | CliParseOutcome::Parsed => false
    if helpRequested:
        cliHelp(&cliState)
        return 1
    diagnostics := backendDiagnosticsFromCli(&cliState)
    if diagnostics.valid == false:
        return 1
    // Boot: select the instance from the flags, then query its declaration row at
    // each reject, table, and O2 gate.
    optLevel: mut = 0
    optLevelText := match cliOptionValue(&cliState, "opt-level"):
        | none => ""
        | found => found
    if strlen(optLevelText) > 0:
        optLevel = atoi(optLevelText)
        if optLevel > instOptMax(INST_X86):
            optLevel = instOptMax(INST_X86)
        if optLevel < instOptMin(INST_X86):
            optLevel = instOptMin(INST_X86)
    // The HIT table is the backend's own data, embedded at build time. There is
    // one emitter: an instruction the table cannot realize is an error.
    table := coreX86Table()
    println("hit table loaded: ${sequenceCount(table.events)} events")
    if cliArgumentCount(&cliState) < 1:
        println("usage: corearch <file.ccr> [options]")
        println("  --elf           ELF binary (default: dynamic)")
        println("  --static        static linking (embed runtime)")
        println("  --link auto     link ~/.core/lib/*.so (default)")
        println("  --link s1,s2   link specific .so files")
        println("  -o FILE         output path")
        return 1

    srcPath := match cliArgument(&cliState, 0):
        | none => return 1
        | found => found
    fd := syscall3(2, srcPath, 0, 0)
    if fd < 0:
        println("error: cannot open " + srcPath)
        return 1
    fsize := syscall3(8, fd, 0, 2)
    syscall3(8, fd, 0, 0)
    if fsize < 36:
        syscall3(3, fd, 0, 0)
        println("error: invalid .ccr file size")
        return 1
    buf := alloc(fsize + 1)
    nread := syscall3(0, fd, buf, fsize)
    syscall3(3, fd, 0, 0)
    if nread != fsize:
        println("error: cannot read")
        return 1
    program := corearchProgramFromBytes(buf)
    catch:
        | _ =>
            println("error: invalid v13 .ccr program")
            return 1
    if backendDiagnosticsHas(&diagnostics, "program"):
        println("program v13 flags=${program.program.flags} strings=${sequenceCount(program.program.strings)} typeRows=${sequenceCount(program.program.types.rows)} typeTerms=${sequenceCount(program.program.types.terms)} functions=${sequenceCount(program.program.symbols.functions)} nodes=${sequenceCount(program.program.nodes)} entries=${sequenceCount(program.program.entries)} cases=${sequenceCount(program.program.cases)}")
        return 0
    bigEnabled := backendBigIntEnabled(&cliState)
    backend := x86BackendNew(program)
    backend.optLevel = optLevel
    linkCtx := linkContextNew()

    // O2 allocation and consistency checks run here, not in corec. The .ccr no
    // longer carries REG_ASSIGN or ENT. A violation is a compile error.
    // The instance declaration controls this: x86 has needs_alloc/needs_verify = 1
    // and runs at level >= 2; the table instance has 0/0 and never runs O2.
    if optLevel >= 2 && instNeedsAlloc(INST_X86) != 0:
        allocRegisters(&mut backend)

    encoding: HitEncoding, mut = hitEncodingNew(backend.program)

    // Table mode lowers the IR to a typed event stream and constant pool, which
    // emit_instr_tabled consumes. An instruction the lowering layer does not
    // cover is an error; there is no fallback encoder. allow_table on the active
    // instance is the table pipeline gate.
    hitLowerProgram(&mut encoding, &table, bigEnabled)
    catch:
        | problem =>
            hitLowerErrorReport(problem)
            return 1

    linkVal := match cliOptionValue(&cliState, "link"):
        | none => ""
        | found => found
    outPath: mut = match cliOptionValue(&cliState, "output"):
        | none => ""
        | found => found

    // Pure-static (no --link): the binary must be self-contained, so the backend
    // emits g_set_curg/g_get_curg bridge stubs (rt.s is not linked). With --link,
    // the stubs stay external and resolve from core_rt.so (rt.s).
    rtStubs := strlen(linkVal) == 0

    // Default: ELF (static or dynamic)
    if strlen(outPath) == 0:
        outPath = "a.out"
    imageCapacity := elfBufBytes()
    image: OutputImage = <bytes: alloc(imageCapacity), capacity: imageCapacity>
    elfBuf := image.bytes

    isStatic := cliHas(&cliState, "static")

    if strlen(linkVal) > 0:
        ctxInit(&mut linkCtx)
        if streq(linkVal, "auto") != 0:
            // Look for core_rt.so relative to compiler binary
            sp := cliProgramName(&cliState)
            sllen := strlen(sp)
            lastSl: mut = -1
            for sli in 0..sllen:
                if byteLoad(sp, sli) == 47:
                    lastSl = sli
            if lastSl >= 0:
                libp := substr(sp, 0, lastSl + 1) + "core_rt.so"
                if strlen(readFile(libp)) > 0:
                    ctxAddSo(&mut linkCtx, libp)
            // Also try ./build/, ./, and ~/.core/lib/
            if strlen(readFile("./build/core_rt.so")) > 0:
                ctxAddSo(&mut linkCtx, "./build/core_rt.so")
            else if strlen(readFile("./core_rt.so")) > 0:
                ctxAddSo(&mut linkCtx, "./core_rt.so")
            if strlen(readFile("~/.core/lib/core_rt.so")) > 0:
                ctxAddSo(&mut linkCtx, "~/.core/lib/core_rt.so")
        else:
            splitLinks(&mut linkCtx, linkVal)
        layout := elfLayoutNew()
        szOpt := elfGenWithRetry(&mut image, table, &mut encoding, &mut layout, &mut backend, rtStubs, bigEnabled)
        catch:
            | problem =>
                x86ErrorReport(problem)
                return 1
        if szOpt == none:
            println("error: allocator blob relocation failed")
            return 1
        linkCtx.strings = backend.strings
        sz: mut = x86RequiredVar(szOpt)
        elfBuf = image.bytes
        cs: mut = x86RequiredVar(layout.imageEnd) - codeOffset()
        if cs <= 0:
            println("error: empty code")
            return 1
        cd := alloc(cs)
        for ci in 0..cs:
            byteStore(cd, ci, byteLoad(elfBuf, codeOffset()+ci))
        if isStatic:
            if linkCtx.soCount > 0:
                ctxSetUserCode(&mut linkCtx, cd, cs)
                outcome := ctxEmitStatic(&mut linkCtx, elfBuf, outPath, &layout, bigEnabled || backend.codeWritable, backend.extRelocs, backend.extAddrPatches, backend.extAddrRelocs)
                match outcome:
                    | LinkResult::Linked(<size: linkedSize>) => sz = linkedSize
                    | LinkResult::Unresolved =>
                        println("error: 静态链接失败——存在无法解析的外部符号（见上方列表）")
                        return 1
                    | LinkResult::Failed =>
                        println("error: linking failed")
                        return 1
            else:
                // A pure static build has no .so to resolve extern symbols. Report
                // them instead of leaving call rel32=0, which would crash at run time.
                if sequenceCount(backend.extRelocs) > 0 || sequenceCount(backend.extAddrPatches) > 0 || sequenceCount(backend.extAddrRelocs) > 0:
                    println("error: 无法解析外部符号（静态构建未链接任何运行库）：")
                    for patch in backend.extRelocs:
                        println("  " + backendStringAt(&backend, patch.name))
                    for patch in backend.extAddrPatches:
                        println("  " + backendStringAt(&backend, patch.name))
                    for patch in backend.extAddrRelocs:
                        println("  " + backendStringAt(&backend, patch.name))
                    return 1
                // Pure static: write directly; the frontend prepends rt.cr. ELF output
                // is executable (0755); .so output stays 0644.
                fd := syscall3(2, outPath, 577, linuxModeExec())
                if fd < 0:
                    println("error: cannot write " + outPath)
                    return 1
                syscall3(1, fd, elfBuf, sz)
                syscall3(3, fd, 0, 0)
        else:
            // Dynamic linking: calls and function addresses share one PLT per
            // external symbol. The call site uses the PLT entry; a function
            // value materializes that same entry address.
            for patch in backend.extRelocs:
                ctxAddPltUnique(&mut linkCtx, backendStringAt(&backend, patch.name), 0)
            for patch in backend.extAddrPatches:
                ctxAddPltUnique(&mut linkCtx, backendStringAt(&backend, patch.name), 0)
            for patch in backend.extAddrRelocs:
                ctxAddPltUnique(&mut linkCtx, backendStringAt(&backend, patch.name), 0)
            ctxSetUserCode(&mut linkCtx, cd, cs)
            outcome := ctxEmitDyn(&mut linkCtx, elfBuf, outPath, backend.extRelocs, backend.extAddrPatches, backend.extAddrRelocs, &layout)
            match outcome:
                | LinkResult::Linked(<size: linkedSize>) => sz = linkedSize
                | LinkResult::Unresolved | LinkResult::Failed =>
                    println("error: linking failed")
                    return 1
    else:
        layout := elfLayoutNew()
        szOpt := elfGenWithRetry(&mut image, table, &mut encoding, &mut layout, &mut backend, rtStubs, bigEnabled)
        catch:
            | problem =>
                x86ErrorReport(problem)
                return 1
        if szOpt == none:
            println("error: allocator blob relocation failed")
            return 1
        sz := x86RequiredVar(szOpt)
        elfBuf = image.bytes
        // 0755: executable output, same as the dynamic path.
        fd := syscall3(2, outPath, 577, linuxModeExec())
        if fd < 0:
            println("error: cannot write " + outPath)
            return 1
        syscall3(1, fd, elfBuf, sz)
        syscall3(3, fd, 0, 0)
    println(" -> " + outPath)
    // Table summary: the encoding counts the events actually emitted through
    // table mappings.
    println("hit table: ${encoding.tabledCount} events emitted")
    // Every lowered event must have been emitted through the table.
    if encoding.tabledCount != encoding.eventCount:
        println("error: HIT events: ${encoding.tabledCount} of ${encoding.eventCount} events emitted via table")
        return 1
    return 0
