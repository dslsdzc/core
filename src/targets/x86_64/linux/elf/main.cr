// === targets/x86_64/linux/elf/main.cr ===
// Backend project entry: .ccr to ELF, assembly, or shared object.
// Self-hosted counterpart of src/arch/x86_64/corearch.cr.
//
// This file is the live project-mode entry for the x86_64/linux/elf target.
// `corec build src/targets/x86_64/linux/elf` starts at main, calls corearch_main,
// loads the .ccr, and rebuilds the linear schedule. The backend bootstrap stages
// all pass through this entry.
// There are two live entries: the corearch concat entry in
// src/arch/x86_64/corearch.cr and this project-mode entry. Both register backend
// flags and both call build_linear_schedule after loading. This entry emits ELF
// only and rejects table and debug channels with a message pointing to the concat
// entry.

// Reset per-run backend counters and the stack map before loading a .ccr.
fn init_backend_arrays():
    g_x86_var_count = 0
    g_x86_stack_size = 0
    g_x86_func_idx = 0
    g_x86_is_enum_count = 0
    g_x86_var_cap = 0
    g_x86_is_enum_cap = 0
    g_stack_map = ""

// Split a comma-separated .so list and register each non-empty path with the
// linker context.
fn split_links(val: string):
    sl := str_len(val)
    start : ., mut = 0
    i : ., mut = 0
    loop:
        if i > sl:
            break
        if i == sl || load8(val, i) == 44:
            if i > start:
                p := str_sub(val, start, i - start)
                ctx_add_so(p)
            start = i + 1
        i = i + 1

// Whether the command line requests a table or debug channel. This entry emits
// ELF only and rejects these flags up front.
fn backend_has_extended_flags() -> int:
    if str_len(cli_get("table")) > 0:
        return 1
    if str_len(cli_get("hit-events-file")) > 0:
        return 1
    if cli_has("dump-events") != 0:
        return 1
    if cli_has("dump-table") != 0:
        return 1
    if cli_has("dump-entries") != 0:
        return 1
    if cli_has("dump-existence") != 0:
        return 1
    if cli_has("dump-coexist") != 0:
        return 1
    if cli_has("dump-regassign") != 0:
        return 1
    if cli_has("check-regalloc") != 0:
        return 1
    if cli_has("inject-home-conflict") != 0:
        return 1
    if cli_has("inject-reg-conflict") != 0:
        return 1
    if cli_has("inject-read-gap") != 0:
        return 1
    if cli_has("inject-coexist-oob") != 0:
        return 1
    if cli_has("dump-objects") != 0:
        return 1
    if cli_has("dump-match-plan") != 0:
        return 1
    if cli_has("dump-nod-types") != 0:
        return 1
    if cli_has("dump-alloc-strides") != 0:
        return 1
    if cli_has("dump-types") != 0:
        return 1
    if cli_has("dump-ifaces") != 0:
        return 1
    return 0

// Project-mode backend entry: parse flags, load the .ccr, rebuild the linear
// schedule, and emit an ELF, a static link, or a shared object. Returns 0 on
// success and 1 on a usage, input, or emission error.
fn corearch_main() -> int:
    cli_init("corearch", "Core architecture backend")
    register_backend_flags()

    if cli_parse() != 0:
        return 1
    // This entry emits ELF only. Table and debug channels exist only in the
    // concat entry, so reject them explicitly instead of reporting an unknown
    // flag or ignoring a known flag.
    if backend_has_extended_flags() != 0:
        println("error: this entry supports ELF emission only; use the corearch concat entry for table and debug channels")
        return 1
    g_opt_level = 0
    ol : ., mut = cli_get("opt-level")
    if str_len(ol) > 0:
        g_opt_level = str_int(ol)
        if g_opt_level > 3:
            g_opt_level = 3
        if g_opt_level < 0:
            g_opt_level = 0
    if cli_arg_count() < 1:
        println("usage: corearch <file.ccr> [options]")
        println("  --elf           ELF binary (default: dynamic)")
        println("  --static        static linking (embed runtime)")
        println("  --shared        shared library (.so)")
        println("  --link auto     link ~/.core/lib/*.so (default)")
        println("  --link s1,s2   link specific .so files")
        println("  -o FILE         output path")
        return 1

    src_path := cli_arg(0)
    fd := syscall3(2, src_path, 0, 0)
    if fd < 0:
        print("error: cannot open ")
        println(src_path)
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
    r := load_ccr(buf, fsize)
    if r != 0:
        println("error: invalid .ccr file")
        return 1
    backend_select_int_mode()
    init_backend_arrays()

    // The loader produces semantic objects only. Rebuild the linear instruction
    // stream before elf_gen; this entry is one of the consumers of
    // build_linear_schedule.
    if build_linear_schedule() != 0:
        println("error: invalid .ccr file")
        return 1

    emit_so := cli_has("shared")
    link_val := cli_get("link")
    out_path : ., mut = cli_get("output")

    // Pure-static output does not link rt.s, so emit the current-g bridge stubs
    // directly. Keep this in sync with the concat entry so self-hosted backend
    // stages generate identical binaries.
    g_x86_emit_rt_stubs = 0
    if str_len(link_val) == 0 && emit_so == 0:
        g_x86_emit_rt_stubs = 1

    if emit_so != 0:
        if str_len(out_path) == 0:
            out_path = "core_lib.so"
        g_elf_buf = alloc(16777216)
        sz := elf_gen(g_elf_buf)
        if sz <= 0:
            println("error: allocator blob relocation failed")
            return 1
        w16(g_elf_buf, 16, 3)
        fd := syscall3(2, out_path, 577, linux_mode_rw())
        if fd < 0:
            print("error: cannot write ")
            println(out_path)
            return 1
        syscall3(1, fd, g_elf_buf, sz)
        syscall3(3, fd, 0, 0)
        print(" -> ")
        println(out_path)
        return 0

    if str_len(out_path) == 0:
        out_path = "a.out"
    g_elf_buf = alloc(16777216)

    is_static := cli_has("static")

    if str_len(link_val) > 0:
        ctx_init()
        if str_eq(link_val, "auto") != 0:
            sp := get_arg(0)
            sllen := str_len(sp)
            last_sl : ., mut = -1
            sli : ., mut = 0
            loop:
                if sli >= sllen:
                    break
                if load8(sp, sli) == 47:
                    last_sl = sli
                sli = sli + 1
            if last_sl >= 0:
                libp := str_sub(sp, 0, last_sl + 1) + "core_rt.so"
                if str_len(read_file(libp)) > 0:
                    ctx_add_so(libp)
            if str_len(read_file("./build/core_rt.so")) > 0:
                ctx_add_so("./build/core_rt.so")
            else if str_len(read_file("./core_rt.so")) > 0:
                ctx_add_so("./core_rt.so")
            if str_len(read_file("~/.core/lib/core_rt.so")) > 0:
                ctx_add_so("~/.core/lib/core_rt.so")
        else:
            split_links(link_val)
        sz : ., mut = elf_gen(g_elf_buf)
        if sz <= 0:
            println("error: allocator blob relocation failed")
            return 1
        cs : ., mut = sz - 176
        if cs <= 0:
            println("error: empty code")
            return 1
        cd := alloc(cs)
        ci : ., mut = 0
        loop:
            if ci >= cs:
                break
            store8(cd, ci, load8(g_elf_buf, 176+ci))
            ci = ci + 1
        rpi : ., mut = 0
        loop:
            if rpi >= g_x86_rip_patch_count:
                break
            ppos := cell_load(g_x86_rip_patch_pos, rpi * 8)
            if ppos >= 176 && ppos - 176 + 4 <= cs:
                w32(cd, ppos - 176, 0)
                w8(cd, ppos + 4 - 176, 144)
                w8(cd, ppos + 5 - 176, 144)
                w8(cd, ppos + 6 - 176, 144)
            rpi = rpi + 1

        if is_static != 0:
            if g_so_count > 0:
                ctx_set_user_code(cd, cs)
                sz = ctx_emit_static(g_elf_buf, out_path)
            else:
                fd := syscall3(2, out_path, 577, linux_mode_exec())  // 0755: executable ELF output
                if fd < 0:
                    print("error: cannot write ")
                    println(out_path)
                    return 1
                syscall3(1, fd, g_elf_buf, sz)
                syscall3(3, fd, 0, 0)
        else:
            ri : ., mut = 0
            loop:
                if ri >= g_x86_ext_rel_count:
                    break
                fn_name := istr_get(cell_load(g_x86_ext_rel_name, ri * 8))
                ctx_add_plt(fn_name, 0)
                ri = ri + 1
            ctx_set_user_code(cd, cs)
            sz = ctx_emit_dyn(g_elf_buf, out_path)
        if sz <= 0:
            println("error: linking failed")
            return 1
    else:
        sz := elf_gen(g_elf_buf)
        if sz <= 0:
            println("error: allocator blob relocation failed")
            return 1
        fd := syscall3(2, out_path, 577, linux_mode_exec())  // 0755: executable ELF output
        if fd < 0:
            print("error: cannot write ")
            println(out_path)
            return 1
        syscall3(1, fd, g_elf_buf, sz)
        syscall3(3, fd, 0, 0)
    print(" -> ")
    println(out_path)
    return 0

fn main() -> int:
    return corearch_main()
