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
            layout.entryOff = none
            layout.dataMemsz = none
            layout.imageEnd = none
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

fn initBackendArrays():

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

// Debug dispatch for allocation data and checks. The flags are the corearch
// versions of the old corec hidden flags; they compute from the loaded .ccr.
// Returns 0 when no flag was requested, 1 when handled successfully, and 2 when a
// check failed.
// The --debug check-regalloc order is fixed: force O2, allocate, read
// meta_reg_assign_total, run the three injection hooks, verify, then print the
// summary and return.
fn regallocDebugDispatch(backend: &mut X86Backend, diagnostics: &BackendDiagnostics) -> int:
    if backendDiagnosticsHas(diagnostics, "existence"):
        dump_existence_summary()
        return 1
    if backendDiagnosticsHas(diagnostics, "entries"):
        compute_live_ranges()
        dump_entries_summary()
        return 1
    if backendDiagnosticsHas(diagnostics, "inject-coexist-oob"):
        if backendDevHooksEnabled() == false:
            println("error: inject-coexist-oob requires build/corearch-test")
            return 2
        compute_live_ranges()
        if backendDevCoexistOob() != 0:
            return 2
        return 1
    if backendDiagnosticsHas(diagnostics, "coexist"):
        compute_live_ranges()
        dump_coexist_summary()
        return 1
    if backendDiagnosticsHas(diagnostics, "regassign"):
        // After allocation, print var-to-register pairs. Allocation runs only at O2; O0/O1 produce none.
        if g_opt_level >= 2:
            allocRegisters(&mut backend)
        for mi in 0..backendOptMetaCount():
            if optMetaKey(mi) == OPT_KEY_REG_ASSIGN:
                cnt := optMetaCount(mi)
                di: mut = 0
                while di < cnt:
                    println("regassign: ${optMetaPairVar(mi, di)} ${optMetaPairReg(mi, di)}")
                    di = di + 1
        return 1
    if backendDiagnosticsHas(diagnostics, "check-regalloc"):
        savedOpt := g_opt_level
        g_opt_level = 2
        allocRegisters(&mut backend)
        // Watchdog line: total REG_ASSIGN pairs. A positive count proves real
        // register allocation. The .ccr no longer carries corec allocation results.
        println("regalloc-assign: ${metaRegAssignTotal()} pairs")
        requestedHome := backendDiagnosticsHas(diagnostics, "inject-home-conflict")
        requestedReg := backendDiagnosticsHas(diagnostics, "inject-reg-conflict")
        requestedGap := backendDiagnosticsHas(diagnostics, "inject-read-gap")
        if requestedHome || requestedReg || requestedGap:
            if backendDevHooksEnabled() == false:
                println("error: injection channels require build/corearch-test")
                return 2
            backendDevRunInjections(&mut backend, requestedHome, requestedReg, requestedGap)
        nv := regalloc_verify_all()
        g_opt_level = savedOpt
        println("regalloc-consistency: funcs ${backendIrFuncCount()} violations ${nv}")
        if nv != 0:
            return 2
        return 1
    return 0

// --dump-objects: print the loaded object image through the kernel accessors in
// ent_kernel.cr. Each node prints its semantic fields, adjacency, and outgoing
// edges. Edge traversal uses nod_inputs. The line format is parsed by
// tests/selfhost/test_ccr_v7.py:parse_object_dump.
// --dump-alloc-strides: expose the element-type-driven IR_ALLOC_ARRAY stride.
// Read-only test channel. It runs after the TYPE segment is rebuilt, before
// linear reconstruction, and returns without emitting.
fn dumpAllocStrides():
    println("alloc-strides: ${g_v7_nod_count}")
    for ni in 0..g_v7_nod_count:
        if nod_op(ni) == IR_ALLOC_ARRAY:
            dv := nod_dest(ni)
            ti: mut = -1
            if dv >= 0:
                ti = irv_type(dv)
            kind: mut = -1
            elem: mut = -1
            if ti >= 0 && ti < g_type_count:
                kind = get_type_kind(ti)
                if kind == TYP_ARRAY:
                    elem = get_type_data(ti)
            println("alloc ${ni} dest ${dv} ti ${ti} kind ${kind} elem ${elem} stride ${corearchNodAllocStride(ni, dv)}")
fn dumpObjectSurface():
    println("objects: ${g_v7_nod_count}")
    for ni in 0..g_v7_nod_count:
        println("nod ${ni} op ${nod_op(ni)} dest ${nod_dest(ni)} s1 ${nod_s1(ni)} s2 ${nod_s2(ni)} s3 ${nod_s3(ni)} tk ${nod_tk(ni)} fe ${nod_edge_first(ni)} ec ${nod_edge_count(ni)}")
        if nod_op(ni) == IR_MATCH:
            // CASE rows are part of the match node's dumped surface. The range
            // comes from the MATCH operands; targets are NOD ids of LABEL nodes.
            mstart := nod_s2(ni)
            mcount := nod_s3(ni)
            mi3: mut = 0
            while mi3 < mcount:
                cbase := (mstart + mi3) * CCR_V12_CASE_DISK
                println("case ${mstart + mi3} value ${decodeField(g_ccr_case, cbase + CCR_CASE_VALUE, signedLittleEndianField(8))} kind ${decodeField(g_ccr_case, cbase + CCR_CASE_KIND, littleEndianField(4))} str ${decodeField(g_ccr_case, cbase + CCR_CASE_STR, signedLittleEndianField(4))} target ${decodeField(g_ccr_case, cbase + CCR_CASE_TARGET, signedLittleEndianField(4))} flags ${decodeField(g_ccr_case, cbase + CCR_CASE_FLAGS, littleEndianField(4))}")
                mi3 = mi3 + 1
        nod_inputs(ni)   // print outgoing edge records through the kernel helper
// --dump-match-plan: per IR_MATCH, report the CASE row count, the strategy
// predicate, and how many MATCH nodes actually entered e2_emit_match_binary.
// `binary_emits` is the verification channel: it is incremented inside the real
// emitter, not in the predicate, so a strategy/path mismatch shows up as
// `strategy binary` with `binary_emits 0`.
//
// The read-only guarantee is about artifacts: this runs the real emitter once
// per MATCH into a throwaway buffer and writes no ELF, no .ccr, and no source.
// A label table of -1 forces every case hit through pending backpatching, so no
// absolute target needs to exist yet.
fn dumpNodTypes():
    withType: mut = 0
    for ni in 0..g_v7_nod_count:
        if nod_type_id(ni) >= 0:
            withType = withType + 1
    print("[nod-types] nodes=")
    print("${g_v7_nod_count}")
    print(" with_type=")
    print("${withType}")
    print(" flags=")
    fl: mut = 0
    for ni2 in 0..g_v7_nod_count:
        if nod_type_flags(ni2) != 0:
            fl = fl + 1
    print("${fl}")
    print(" rows=")
    print("${g_type_count}")
    println("")
    for nj in 0..g_v7_nod_count:
        print("nodtype ")
        print("${nj}")
        print(" op ")
        print("${nod_op(nj)}")
        print(" tid ")
        print("${nod_type_id(nj)}")
        print(" flags ")
        print("${nod_type_flags(nj)}")
        println("")
// Report one backend failure by variant. The lowering failures carry their own
// detailed reporter; the rest name the construct that failed.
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
    state: CompilerState, mut = emptyCompilerState()
    cli_init("corearch", "Core architecture backend")
    backendFlagsRegister()

    if cli_parse() != 0:
        return 1
    diagnostics := backendDiagnosticsFromCli()
    if diagnostics.valid == false:
        return 1
    // Boot: select the instance from the flags, then query its declaration row at
    // each reject, table, and O2 gate.
    g_opt_level = 0
    ol: mut = cli_get("opt-level")
    if strlen(ol) > 0:
        g_opt_level = atoi(ol)
        // Clamp the option level to the x86 declaration window 0..3. The table
        // instance's 0..0 window is enforced by its needs_alloc/needs_verify
        // fields; the CLI value still reaches emission.
        if g_opt_level > instOptMax(INST_X86):
            g_opt_level = instOptMax(INST_X86)
        if g_opt_level < instOptMin(INST_X86):
            g_opt_level = instOptMin(INST_X86)
    // The HIT table is the backend's own data, embedded at build time. There is
    // one emitter: an instruction the table cannot realize is an error.
    encoding: HitEncoding, mut = hitEncodingNew()
    table := coreX86Table()
    println("hit table loaded: ${sequenceCount(table.events)} events")
    if cli_arg_count() < 1:
        println("usage: corearch <file.ccr> [options]")
        println("  --elf           ELF binary (default: dynamic)")
        println("  --static        static linking (embed runtime)")
        println("  --link auto     link ~/.core/lib/*.so (default)")
        println("  --link s1,s2   link specific .so files")
        println("  -o FILE         output path")
        return 1

    srcPath := cli_arg(0)
    fd := syscall3(2, srcPath, 0, 0)
    if fd < 0:
        println("error: cannot open ${srcPath}")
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
    r := load_ccr(&mut state, buf, fsize)
    if r != 0:
        println("error: invalid .ccr file")
        return 1
    bigEnabled := backendBigIntEnabled()
    backend := x86BackendNew()
    linkCtx := linkContextNew()
    initBackendArrays()

    // Hidden channel: dump the TYPE segment after load. It uses the same print path
    // as corec's --dump-types. It returns before linear reconstruction.
    if backendDiagnosticsHas(&diagnostics, "types"):
        ccr_type_surface_dump()
        return 0

    // Hidden channel: dump the IFACE segment after load, using the same print path
    // as corec's --dump-ifaces. It returns before linear reconstruction.
    if backendDiagnosticsHas(&diagnostics, "ifaces"):
        ccr_iface_surface_dump(&state)
        return 0

    // Hidden channel: print NOD semantic type ids and feature flags. It runs after
    // the TYPE segment is rebuilt and before build_linear_schedule, so it does not
    // trigger emission.
    if backendDiagnosticsHas(&diagnostics, "nod-types"):
        dumpNodTypes()
        return 0

    // Hidden channel: element type and reconstructed stride for each
    // IR_ALLOC_ARRAY node. It returns before linear reconstruction.
    if backendDiagnosticsHas(&diagnostics, "alloc-strides"):
        dumpAllocStrides()
        return 0

    // The loader produces semantic objects only. The instance rebuilds the linear
    // g_ir_instrs stream with build_linear_schedule after a successful load and
    // before dispatch or emission. ELF emission and the allocation dumps all read
    // the linear stream.
    buildLinearSchedule()
    catch:
        | problem =>
            match problem:
                | X86Error::RuntimeBoundMissing(<node: node>) =>
                    println("error: .ccr node ${node} has a runtime pointer bound flag with no resolvable allocation")
                    return 1
                | _ =>
                    println("error: invalid .ccr file")
                    return 1

    // Hidden channel: dump the object image after linear reconstruction and before
    // emission. It returns without entering the O2 or emission paths.
    if backendDiagnosticsHas(&diagnostics, "objects"):
        dumpObjectSurface()
        return 0

    // O2 allocation and consistency checks run here, not in corec. The .ccr no
    // longer carries REG_ASSIGN or ENT. A violation is a compile error.
    // The instance declaration controls this: x86 has needs_alloc/needs_verify = 1
    // and runs at level >= 2; the table instance has 0/0 and never runs O2.
    dd := regallocDebugDispatch(&mut backend, &diagnostics)
    if dd == 1:
        return 0
    if dd == 2:
        return 1
    if g_opt_level >= 2 && instNeedsAlloc(INST_X86) != 0:
        allocRegisters(&mut backend)
        if instNeedsVerify(INST_X86) != 0:
            // Success is silent; a violation has already printed diagnostics and is
            // rejected here.
            if regalloc_verify_all() != 0:
                return 1

    // Table mode lowers the IR to a typed event stream and constant pool, which
    // emit_instr_tabled consumes. An instruction the lowering layer does not
    // cover is an error; there is no fallback encoder. allow_table on the active
    // instance is the table pipeline gate.
    hitLowerProgram(&mut encoding, &table, bigEnabled)
    catch:
        | problem =>
            hitLowerErrorReport(problem)
            return 1

    linkVal := cli_get("link")
    outPath: mut = cli_get("output")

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

    isStatic := cli_has("static")

    if strlen(linkVal) > 0:
        ctxInit(&mut linkCtx)
        if streq(linkVal, "auto") != 0:
            // Look for core_rt.so relative to compiler binary
            sp := cli_prog_name()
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
        sz: mut = x86RequiredVar(szOpt)
        elfBuf = image.bytes
        cs: mut = x86RequiredVar(layout.imageEnd) - codeOffset()
        if cs <= 0:
            println("error: empty code")
            return 1
        cd := alloc(cs)
        for ci in 0..cs:
            byteStore(cd, ci, byteLoad(elfBuf, codeOffset()+ci))
        // Clear rip-relative patches in user code (they point to original BSS)
        // NOP the mov [r10],rXX that follows each lea r10,[rip+...]
        for patch in backend.ripPatches:
            ppos := patch.position
            if ppos >= codeOffset() && ppos - codeOffset() + 4 <= cs:
                e2Imm32(cd, ppos - codeOffset(), 0)
                byteStore(cd, ppos + 4 - codeOffset(), 144)
                byteStore(cd, ppos + 5 - codeOffset(), 144)
                byteStore(cd, ppos + 6 - codeOffset(), 144)


        if isStatic != 0:
            if linkCtx.soCount > 0:
                ctxSetUserCode(&mut linkCtx, cd, cs)
                outcome := ctxEmitStatic(&mut linkCtx, elfBuf, outPath, &layout, bigEnabled, backend.extRelocs)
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
                if sequenceCount(backend.extRelocs) > 0:
                    println("error: 无法解析外部符号（静态构建未链接任何运行库）：")
                    for patch in backend.extRelocs:
                        println("  " + istr_get(patch.name))
                    return 1
                // Pure static: write directly; the frontend prepends rt.cr. ELF output
                // is executable (0755); .so output stays 0644.
                fd := syscall3(2, outPath, 577, linuxModeExec())
                if fd < 0:
                    println("error: cannot write ${outPath}")
                    return 1
                syscall3(1, fd, elfBuf, sz)
                syscall3(3, fd, 0, 0)
        else:
            // Dynamic linking: PLT/GOT
            for patch in backend.extRelocs:
                ctxAddPlt(&mut linkCtx, istr_get(patch.name), 0)
            ctxSetUserCode(&mut linkCtx, cd, cs)
            outcome := ctxEmitDyn(&mut linkCtx, elfBuf, outPath, backend.extRelocs)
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
            println("error: cannot write ${outPath}")
            return 1
        syscall3(1, fd, elfBuf, sz)
        syscall3(3, fd, 0, 0)
    println(" -> ${outPath}")
    // Table summary: the encoding counts the events actually emitted through
    // table mappings.
    println("hit table: ${encoding.tabledCount} events emitted")
    // Every lowered event must have been emitted through the table.
    if encoding.tabledCount != encoding.eventCount:
        println("error: HIT events: ${encoding.tabledCount} of ${encoding.eventCount} events emitted via table")
        return 1
    return 0
