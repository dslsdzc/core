// === main.cr ===
// Compiler entry point: CLI, pipeline orchestration, and test API.

// Global flags for project/directory mode
g_is_project_mode : int, mut
g_ccr_out_path : string, mut
g_cir_out_path : string, mut
g_binary_out_path : string, mut

fn is_cr_file(path: string) -> int:
    slen := str_len(path)
    if slen < 3:
        return 0
    ext := str_sub(path, slen - 3, 3)
    if str_eq(ext, ".cr") != 0:
        return 1
    return 0

fn read_source_file(path: string) -> string:
    g_source_dir = dirname(path)
    source := read_file(path)
    // File-based mode has no empty-region branch; directory mode is handled by
    // load_project. Keep the source-directory assignment before the read.
    if str_len(source) > 0:
    return source

fn read_project_dir(dir: string) -> string:
    source := load_project(dir)
    g_source_dir = g_project_source_dir
    if str_len(source) > 0:
        return source
    println("error: no main.cr found in directory")
    return ""

fn is_decl_stmt(s: string) -> int:
    slen := str_len(s)
    i : ., mut = 0
    // Skip leading whitespace and V6 function label groups `@[...]` (repeated).
    loop:
        if i >= slen:
            return 0
        cb := cell_load_byte(s, i)
        if cb == 32 || cb == 9 || cb == 10 || cb == 13:
            i = i + 1
        else if cb == 64 && i + 1 < slen && cell_load_byte(s, i + 1) == 91:
            j2 : ., mut = i + 2
            depth : ., mut = 1
            loop:
                if j2 >= slen:
                    return 0
                ch2 := cell_load_byte(s, j2)
                if ch2 == 91:
                    depth = depth + 1
                else if ch2 == 93:
                    depth = depth - 1
                    if depth == 0:
                        j2 = j2 + 1
                        break
                j2 = j2 + 1
            i = j2
        else:
            break
    if i < slen:
        cb := cell_load_byte(s, i)
        if (cb >= 97 && cb <= 122) || (cb >= 65 && cb <= 90) || cb == 95:
            j : ., mut = i + 1
            loop:
                if j >= slen:
                    return 0
                c2b := cell_load_byte(s, j)
                if c2b == 32 || c2b == 9 || c2b == 10 || c2b == 13:
                    j = j + 1
                else if (c2b >= 97 && c2b <= 122) || (c2b >= 65 && c2b <= 90) || (c2b >= 48 && c2b <= 57) || c2b == 95:
                    j = j + 1
                else:
                    break
            word : ., mut = str_sub(s, i, j - i)
            // Trim trailing whitespace from the word slice.
            wl : ., mut = str_len(word)
            loop:
                if wl <= 0:
                    break
                wc := cell_load_byte(word, wl - 1)
                if wc == 32 || wc == 9 || wc == 10 || wc == 13:
                    wl = wl - 1
                else:
                    break
            word = str_sub(word, 0, wl)
            if str_eq(word, "fn") == 0 || str_eq(word, "type") == 0 || str_eq(word, "enum") == 0:
                return 1
            if str_eq(word, "interface") == 0 || str_eq(word, "impl") == 0 || str_eq(word, "fileid") == 0:
                return 1
            if str_eq(word, "mod") == 0 || str_eq(word, "import") == 0 || str_eq(word, "const") == 0:
                return 1
            // Existing variable declaration form: `name : Type ...`.
            k : ., mut = j
            loop:
                if k >= slen:
                    return 0
                kc := cell_load_byte(s, k)
                if kc == 32 || kc == 9 || kc == 10 || kc == 13:
                    k = k + 1
                else if kc == 58:
                    return 1
                else:
                    return 0
    return 0

// Detect imports (uses res_imports which is already called before this point)
fn detect_imports(src: string) -> int:
    sl := str_len(src)
    i : ., mut = 0
    cnt : ., mut = 0
    loop:
        if i + 6 >= sl:
            break
        if cell_load_byte(src,i) == 105 && cell_load_byte(src,i+1) == 109 && cell_load_byte(src,i+2) == 112 && cell_load_byte(src,i+3) == 111 && cell_load_byte(src,i+4) == 114 && cell_load_byte(src,i+5) == 116:
            cnt = cnt + 1
            i = i + 6
            next
        i = i + 1
    return cnt

// Read source from a file path or project directory; returns 0 on success
fn read_source_or_project(src_path: string) -> int:
    sl := str_len(src_path)
    g_is_project_mode = 0
    if sl >= 4:
        ext := str_sub(src_path, sl - 3, 3)
        if str_eq(ext, ".cr") == 0:
            g_is_project_mode = 1
    else:
        g_is_project_mode = 1

    if g_is_project_mode != 0:
        g_source = read_project_dir(src_path)
        if str_len(g_source) > 0:
            platform_regions_load(g_source_dir)
            return 0
        g_is_project_mode = 0
        g_source = read_file(src_path)
        if str_len(g_source) == 0:
            print("error: cannot read ")
            println(src_path)
            return 1
        g_source_dir = dirname(src_path)
        platform_regions_load(g_source_dir)
        return 0

    g_source = read_file(src_path)
    if str_len(g_source) == 0:
        print("error: cannot read ")
        println(src_path)
        return 1
    g_source_dir = dirname(src_path)
    platform_regions_load(g_source_dir)
    return 0

fn read_static_runtime_source() -> string:
    rel := target_static_runtime_source()
    source : ., mut = read_file(rel)
    if str_len(source) > 0:
        return source

    exe_path := get_exe_path()
    exe_dir := dirname(exe_path)
    if str_len(exe_dir) > 0:
        source = read_file(exe_dir + "../" + rel)
    return source

// Run the shared frontend pipeline: tokenize, resolve, parse, and check.
// Returns 0 on success, 1 on error.
fn run_frontend(source_name: string) -> int:
    d := parse_diag_new()  // 会话起点：显式词法/语法诊断句柄
    g_diag_hard_count = 0
    // V6 M3: the per-VC HDFG table starts empty for every frontend run; only the
    // build path allocates and fills it. The check path must still read a valid
    // empty string, so clear both here instead of relying on BSS zero inits.
    g_vc_df_start = ""
    g_vc_df_count = ""
    g_source_name = source_name
    sm_reset()
    g_source_path = source_name
    attributed_name : ., mut = source_name
    if str_len(attributed_name) == 0:
        attributed_name = "<source>"
    source_file := sm_add_file(attributed_name, g_source)
    // Static builds keep rt.cr as its own file. Consume the pending prelude
    // text here so a later compile in the same process cannot reuse it.
    if g_prelude_pending != 0:
        g_prelude_sm = sm_add_file(g_prelude_path, g_prelude_src)
        g_prelude_src = ""
        g_prelude_path = ""
        g_prelude_pending = 0
    if cli_has("timing") != 0:
        g_timing_last_ms = timing_now_ms()
    println("[1/5] tokenize...")
    tokenize(d, source_file, 0)
    timing_mark("tokenize")
    println("[2/5] resolve imports...")
    res_imports(d)
    timing_mark("imports")
    println("[3/5] parse...")
    parse_all_files(d)
    timing_mark("parse")
    if g_diag_count > 0:
        print_diagnostics()
        return 1
    if parse_diag_count(d) > 0:
        print_parse_errors(d)
        return 1
    println("[4/5] type check...")
    check_all()
    timing_mark("type_check")
    // Dump the VC list before the fail-closed gate, so red entries are still
    // listed. The dump only prints; it does not change rc or output.
    if cli_has("dump-vcs") != 0:
        print(vcs_dump())
    // V6 M3 sidecar channel: write CSR1 binary on the check path. The HDFG is
    // not built on this path, so PROV carries hdfg=pending; the build path with
    // -s writes the HDFG-annotated file after IR generation.
    csr_out0 := cli_get("csr-out")
    if str_len(csr_out0) > 0:
        if csr1_write(csr_out0) != 0:
            println("error: could not write .csr")
            return 1
    // Type-check diagnostics are fail-closed: by default they block the build.
    // Only diagnostics in the exemption table in diag.cr are allowed through.
    // The check subcommand uses its own count > 0 rule and does not consult this
    // table, so its exit codes are unchanged.
    if g_diag_count > 0:
        hard : ., mut = 0
        di : ., mut = 0
        n_block : ., mut = 0   // --diag-gate-report 用（默认关时恒 0，零行为影响）
        rep : ., mut = ""
        loop:
            if di >= g_diag_count:
                break
            ec := cell_load(g_diags, di * DIAG_REC_SIZE)
            sev := cell_load(g_diags, di * DIAG_REC_SIZE + 64)
            // Warnings never block; a hard diagnostic outside an exemption blocks.
            if sev == 0:
                if diag_gate_exempt(ec, GATE_SCOPE_BUILD) == 0:
                    hard = 1
                    n_block = n_block + 1
                    if str_len(rep) > 0:
                        rep = rep + ","
                    rep = rep + error_cat_prefix(ec / 1000) + pad_diag_num(ec % 1000)
            di = di + 1
        // --diag-gate-report is a read-only hidden channel: list the blocked
        // codes and their count. It does not change rc or output.
        if cli_has("diag-gate-report") != 0:
            print("[diag-gate] face=build blocked=")
            print(int_str(n_block))
            print(" total=")
            print(int_str(g_diag_count))
            print(" codes=")
            println(rep)
        print_diagnostics()
        if hard != 0:
            // Print the progress line after diagnostics and before returning.
            // The blocked path also prints it, so logs do not lose the line.
            println("[5/5] frontend done")
            return 1
    // AST-level constant folding and optimization (O1+)
    /*
if g_opt_level >= 1 && g_func_count > 0 {
        fi : ., mut = 0;
        loop { if fi >= g_func_count { break; }
            fn_node := fi_ast_node(fi);
            body := ast_data(fn_node);
            ast_optimize_body(body);
        fi = fi + 1; }
    }

*/
    println("[5/5] frontend done")
    timing_mark("frontend_done")
    // Hidden check: the named-type side table must agree with res_type_node.
    // It runs after check_all. A mismatch returns non-zero. Off by default.
    if cli_has("verify-named-dedup") != 0:
        if named_dedup_verify() != 0:
            return 1
    // Hidden check: every enum payload slot has a type node. A missing node
    // returns non-zero; the collapses count is informational. See sh_evp_verify.
    if cli_has("verify-evp-nodes") != 0:
        if sh_evp_verify() != 0:
            return 1
    return 0

// Determine default output path from source path (strip .cr, add extension)
fn conc_plan_output_path(src_path: string) -> string:
    out : ., mut = cli_get("output")
    if str_len(out) == 0:
        if g_is_project_mode != 0:
            out = g_project_name + ".plan"
        else:
            sl := str_len(src_path)
            if sl > 3 && str_eq(str_sub(src_path, sl - 3, 3), ".cr") != 0:
                out = str_sub(src_path, 0, sl - 3) + ".plan"
            else:
                out = src_path + ".plan"
    return out

fn default_out_path(src_path: string, ext: string) -> string:
    out : ., mut = ""
    if g_is_project_mode != 0:
        out = g_project_name + ext
    else:
        out = src_path
        sl := str_len(src_path)
        if sl > 3:
            e := str_sub(src_path, sl - 3, 3)
            if str_eq(e, ".cr") != 0:
                out = str_sub(src_path, 0, sl - 3) + ext
    return out

// The old shadow-comparison finish hook and its CLI channels were removed.

g_timing_last_ms : int, mut = 0

fn timing_now_ms() -> int:
    ts := alloc(16)
    cell_store(ts, 0, 0)
    cell_store(ts, 8, 0)
    r := syscall3(228, 1, ts, 0)
    if r < 0:
        return 0
    return cell_load(ts, 0) * 1000 + cell_load(ts, 8) / 1000000

// Λ0: `corec run` wraps inline fragments into a function. The wrapper must be
// V6 Layout (no braces), so every fragment line is indented four spaces.
fn v6_indent4(code: string) -> string:
    out : ., mut = "    "
    i : ., mut = 0
    n := str_len(code)
    loop:
        if i >= n:
            break
        c := cell_load_byte(code, i)
        if c == 10:
            out = out + "\n    "
        else:
            out = out + get_char(code, i)
        i = i + 1
    return out

fn v6_wrap_stmts(imports: string, code: string) -> string:
    return imports + "fn main() -> int:\n" + v6_indent4(v6_split_semis(code)) + "\n    return 0\n"

// `corec run` fragments may separate statements with `;` (v4 spelling). V6
// statements end at line boundaries, so split top-level semicolons into
// newlines while leaving string/char literals alone.
fn v6_split_semis(code: string) -> string:
    out : ., mut = ""
    i : ., mut = 0
    n := str_len(code)
    in_str : ., mut = 0
    in_chr : ., mut = 0
    loop:
        if i >= n:
            break
        c := cell_load_byte(code, i)
        if in_str != 0:
            out = out + get_char(code, i)
            if c == 92:
                i = i + 1
                if i < n:
                    out = out + get_char(code, i)
            else if c == 34:
                in_str = 0
        else if in_chr != 0:
            out = out + get_char(code, i)
            if c == 92:
                i = i + 1
                if i < n:
                    out = out + get_char(code, i)
            else if c == 39:
                in_chr = 0
        else if c == 34:
            in_str = 1
            out = out + get_char(code, i)
        else if c == 39:
            in_chr = 1
            out = out + get_char(code, i)
        else if c == 59:
            out = out + "\n    "
        else:
            out = out + get_char(code, i)
        i = i + 1
    return out

fn v6_wrap_expr(imports: string, code: string) -> string:
    return imports + "fn main() -> int:\n    return " + code + "\n"

// A fragment that is itself a declaration must stay at top level: wrapping it
// in `fn main` turns it into a nested function and hides its own diagnostics
// (e.g. an unknown function tag). Append an empty main instead.
fn v6_wrap_decls(imports: string, code: string) -> string:
    return imports + code + "\n\nfn main() -> int:\n    return 0\n"

fn timing_mark(name: string):
    if cli_has("timing") != 0:
        now := timing_now_ms()
        if g_timing_last_ms == 0:
            g_timing_last_ms = now
        print("[timing] ")
        print(name)
        print(" ")
        print(int_str(now - g_timing_last_ms))
        println("ms")
        g_timing_last_ms = now

fn corec_main() -> int:
    cli_init("corec", "Core compiler frontend")
    cli_cmd("build", "Compile .cr or directory to ELF binary")
    cli_cmd("check", "Type-check only, no output")
    cli_cmd("vc-stats", "Report spec VC SMT theory classification (read-only)")
    cli_cmd("vc-smt", "Export spec VCs to SMT-LIB 2.7 (-o OUT.smt2; no solver)")
    cli_flag("single", "", "vc-smt: aggregate all VCs into one SMT-LIB file")
    cli_cmd("cir",   "Output dataflow graph (.cir)")
    cli_cmd("ccr",   "Output linear CFG (.ccr)")
    cli_cmd("conc-plan", "Emit target-neutral concurrency plan (.plan)")
    cli_cmd("run",   "Execute code directly (interpreter mode)")
    cli_cmd("clean-cache", "Delete incremental compilation cache")
    cli_cmd("selftest-types", "Run type-engine self tests (R2 P0)")
    cli_cmd("selftest-purity", "Run effect-purity self tests (Task 1)")
    cli_cmd("pc-selftest", "Build finite-lattice PC obligations and CSR1 CERT (-o FILE.csr)")
    cli_cmd("pc-verify", "Verify an internal .pc constraint spec and emit CSR1 (-o FILE.csr)")
    cli_cmd("pc-verify-source", "Recognise a finite bool fixed-point loop in source and emit CSR1 (-o FILE.csr)")
    cli_cmd("selftest-stub-regalloc", "Run runtime-stub register allocation self tests")
    cli_cmd("selftest-source", "Run SourceManager self tests")
    cli_cmd("selftest-lib", "Run LibManager self tests")
    // V6 M0 syntax face: accept V6 source and dump the flat AST. This is a
    // syntax-only channel; it does not run name resolution, type checking, IR
    // generation, or the backend (those are M1+ work).
    cli_cmd("parse-v6", "Parse V6 (M0) syntax and dump the flat AST")
    cli_flag("output", "o", "Output path")
    cli_flag_bool("static", "", "Static linking (embed runtime)")
    cli_flag_bool("require-kernel", "", "Require external csr_check --require-kernel (pc-verify)")
    cli_flag("receipt", "", "Write/read a .pcr proof receipt for pc-verify-source/check")
    cli_flag("pc-receipt", "", "Validate a .pcr proof receipt in check")
    // V6 M3: write the verification-obligation sidecar next to the output path.
    // No .csr is written unless this flag is present, so existing artifacts stay
    // byte-identical.
    cli_flag_bool("emit-csr", "s", "Write V6 verification sidecar (.csr)")
    // With `check`, `--v6` selects the V6 lexer/parser and stops after parsing.
    cli_flag_bool("v6", "", "Parse V6 (M0) syntax; with 'check' this is syntax-only")
    cli_flag_bool("arena-zero-on-reset", "", "Zero each arena slot's used prefix on reset (V2.4; default off)")
    cli_flag("region-plan-max-nodes", "", "Skip V2 region planning above this IR node count (0 = unlimited; default 200000)")
    cli_flag("opt-level", "O", "Optimization level (0,1,2,3; default=1). O1 CSE runs in corec; O2 register allocation runs in corearch")
    // M4 compile-time resource policy. Defaults are derived deterministically
    // from the expression/function sizes; these flags are explicit overrides and
    // participate in the incremental-cache identity.
    cli_flag("comptime-fuel", "", "Compile-time @comptime step budget: N or 'unbounded' (default: derived)")
    cli_flag("comptime-max-depth", "", "Compile-time @comptime call-depth limit (default: derived from fuel)")
    // Debug channels are printed in their own help group.
    cli_flag_bool_debug("inject-var-shift", "", "Debug hook: shift func0 var decl block left by 1")
    cli_flag_bool_debug("inject-cir-skip-journal", "", "Debug hook: skip .cir journal replay at load")
    cli_flag_bool_debug("dump-types", "", "Debug: dump TYPE segment")
    cli_flag_bool_debug("dump-ifaces", "", "Debug: dump IFACE segment")
    cli_flag_bool_debug("dump-tk-terms", "", "Debug: dump per-DFNode type terms")
    cli_flag_bool_debug("dump-classification", "", "Debug: dump HDFG four-dimensional classification (with cir)")
    cli_flag_bool_debug("dump-case-model", "", "Debug: report semantic CASE model vs derived wire counts")
    cli_flag_bool_debug("dump-region-plan", "", "Debug: report V2 split plan SG indices")
    cli_flag_bool_debug("dump-ir-text", "", "Debug: print IR text after the safety passes")
    // The old type-shadow CLI channels were removed; the judgment path has no
    // switch and always goes through the engine.
    cli_flag_bool_debug("verify-named-dedup", "", "Debug: verify type side-table consistency")
    cli_flag_bool_debug("verify-evp-nodes", "", "Debug: verify enum payload type nodes")
    cli_flag_bool_debug("v6-trace", "", "Debug: trace V6 parser list collection")
    cli_flag_bool_debug("diag-gate-report", "", "Debug: report fail-closed gate verdicts")
    cli_flag_bool_debug("dump-vcs", "", "Debug: dump spec VC list")
    cli_flag("csr-out", "", "Write V6 verification sidecar (CSR1 .csr) to path")
    cli_flag_bool_debug("dump-params", "", "Debug: dump parameter slot types")
    cli_flag_bool_debug("timing", "", "Debug: print pass timing markers")

    if cli_parse() != 0:
        return 1
    ctf := cli_get("comptime-fuel")
    if str_len(ctf) > 0:
        if str_eq(ctf, "unbounded") != 0:
            g_ct_fuel_override = -1
        else:
            fv := str_int(ctf)
            if fv <= 0:
                println("error: --comptime-fuel must be a positive integer or 'unbounded'")
                return 1
            g_ct_fuel_override = fv
    ctd := cli_get("comptime-max-depth")
    if str_len(ctd) > 0:
        dv := str_int(ctd)
        if dv <= 0:
            println("error: --comptime-max-depth must be a positive integer")
            return 1
        g_ct_depth_override = dv
    if cli_has("dump-params") != 0:
        g_dump_params_on = 1
    if cli_has("v6-trace") != 0:
        g_v6_trace = 1
    g_cfg_arena_zero_on_reset = 0
    if cli_has("arena-zero-on-reset") != 0:
        g_cfg_arena_zero_on_reset = 1
    mn := cli_get("region-plan-max-nodes")
    if str_len(mn) > 0:
        g_cfg_region_plan_max_nodes = str_int(mn)
        if g_cfg_region_plan_max_nodes < 0:
            g_cfg_region_plan_max_nodes = 0
    // Parse -O flag (default O1)
    g_opt_level = 1
    ol : ., mut = cli_get("opt-level")
    if str_len(ol) > 0:
        g_opt_level = str_int(ol)
        if g_opt_level > 3:
            g_opt_level = 3
        if g_opt_level < 0:
            g_opt_level = 0
    cmd := cli_cmd_name()

    if str_len(cmd) == 0:
        cli_help()
        println("")
        println("examples:")
        println("  corec build file.cr          compile to ELF binary")
        println("  corec check file.cr          type-check only")
        println("  corec cir file.cr            dump dataflow graph")
        println("  corec ccr file.cr            dump linear CFG")
        println("  corec run 'code'             execute directly")
        return 1

    // === run subcommand: inline code, no file ===
    if cli_eq(cmd, "run"):
        if cli_arg_count() < 1:
            println("error: run requires code to execute")
            println("usage: corec run '<code>'")
            return 1
        g_source = cli_arg(0)
        g_source_dir = dirname(cli_arg(0))

        // Check if source already has 'fn main'
        has_main : ., mut = 0
        si2 : ., mut = 0
        sl2 := str_len(g_source)
        loop:
            if si2 >= sl2:
                break
            c0 := cell_load_byte(g_source, si2)
            if c0 == 102:
                if si2 + 6 < sl2:
                    if cell_load_byte(g_source, si2)     == 102 && cell_load_byte(g_source, si2 + 1) == 110 && cell_load_byte(g_source, si2 + 2) == 32  && cell_load_byte(g_source, si2 + 3) == 109 && cell_load_byte(g_source, si2 + 4) == 97  && cell_load_byte(g_source, si2 + 5) == 105 && cell_load_byte(g_source, si2 + 6) == 110:
                        has_main = 1
                        break
            si2 = si2 + 1

        if has_main == 0:
            imports : ., mut = ""
            src2 : ., mut = ""
            ii : ., mut = 0
            ilen := str_len(g_source)
            loop:
                if ii >= ilen:
                    break
                if ii + 6 < ilen:
                    c := cell_load_byte(g_source, ii)
                    c_prev : ., mut = 59
                    if ii > 0:
                        c_prev = cell_load_byte(g_source, ii - 1)
                    if (ii == 0 || c_prev == 59 || c_prev == 10) && cell_load_byte(g_source, ii)     == 105 && cell_load_byte(g_source, ii + 1) == 109 && cell_load_byte(g_source, ii + 2) == 112 && cell_load_byte(g_source, ii + 3) == 111 && cell_load_byte(g_source, ii + 4) == 114 && cell_load_byte(g_source, ii + 5) == 116:
                        ij : ., mut = ii
                        loop:
                            if ij >= ilen:
                                break
                            if cell_load_byte(g_source, ij) == 59:
                                ij = ij + 1
                                break
                            ij = ij + 1
                        imports = imports + str_sub(g_source, ii, ij - ii)
                        ii = ij
                        next
                src2 = src2 + get_char(g_source, ii)
                ii = ii + 1
            g_source = src2

            has_semi : ., mut = 0
            si2 : ., mut = 0
            loop:
                if si2 >= str_len(g_source):
                    break
                if get_char(g_source, si2) == ";":
                    has_semi = 1
                    break
                si2 = si2 + 1
            if has_semi != 0:
                last_semi : ., mut = -1
                ls : ., mut = 0
                loop:
                    if ls >= str_len(g_source):
                        break
                    if get_char(g_source, ls) == ";":
                        last_semi = ls
                    ls = ls + 1
                if last_semi >= 0:
                    last_expr := str_sub(g_source, last_semi + 1, str_len(g_source) - last_semi - 1)
                    body := str_sub(g_source, 0, last_semi + 1)
                    if is_decl_stmt(last_expr) != 0:
                        g_source = v6_wrap_stmts(imports, body + "\n" + last_expr)
                    else:
                        has_lcall : ., mut = 0
                        lci : ., mut = 0
                        lclen := str_len(last_expr)
                        loop:
                            if lci >= lclen:
                                break
                            if cell_load_byte(last_expr, lci) == 40:
                                has_lcall = 1
                                break
                            lci = lci + 1
                        if has_lcall != 0:
                            g_source = v6_wrap_stmts(imports, body + last_expr)
                        else:
                            g_source = imports + "fn main() -> int:\n" + v6_indent4(v6_split_semis(body)) + "\n    return " + last_expr + "\n"
                else:
                    g_source = v6_wrap_stmts(imports, g_source)
            else:
                if is_decl_stmt(g_source) != 0:
                    g_source = v6_wrap_decls(imports, g_source)
                else:
                    has_call : ., mut = 0
                    ci3 : ., mut = 0
                    clen := str_len(g_source)
                    loop:
                        if ci3 >= clen:
                            break
                        if cell_load_byte(g_source, ci3) == 40:
                            has_call = 1
                            break
                        ci3 = ci3 + 1
                    if has_call != 0:
                        g_source = v6_wrap_stmts(imports, g_source)
                    else:
                        g_source = v6_wrap_expr(imports, g_source)

        // Λ0: inline user code is V6 text; imported libraries are V6 too.
        g_v6_mode = 1
        run_rc := run_frontend("<inline>")
        if run_rc != 0:
            return 1
        ir_diag_base_run := g_diag_count
        g_interp_mode = 1
        ir_gen_all()
        if g_diag_count > ir_diag_base_run:
            print_diagnostics()
            return 1
        // The interpreter consumes the wire CASE table. Derive it from the
        // semantic model exactly as the .ccr path does before executing.
        lower_to_ccr()
        rc_interp := ir_interpret()
        g_interp_mode = 0
        return rc_interp

    // === clean-cache: delete incremental compilation cache ===
    if cli_eq(cmd, "clean-cache"):
        system("rm -rf .core/cache/cir/")
        print("cleaned ")
        println(".core/cache/cir/")
        return 0

    // === selftest-types: type-engine self tests; no source file, no artifact ===
    if cli_eq(cmd, "selftest-types"):
        return type_selftest_run()

    // === selftest-purity: effect-purity self tests with inline source and full frontend/IR ===
    if cli_eq(cmd, "selftest-purity"):
        return purity_selftest_run()

    // === pc-selftest: finite-lattice Proof-Carrying obligations + CSR1 CERT ===
    if cli_eq(cmd, "pc-selftest"):
        return pc_selftest_run(cli_get("output"))

    // === pc-verify: internal .pc constraint input -> CSR1 + CertifiedClassification ===
    if cli_eq(cmd, "pc-verify"):
        rk : ., mut = 0
        if cli_has("require-kernel") != 0:
            rk = 1
        return pc_verify_run(cli_arg(0), cli_get("output"), rk)

    // === selftest-stub-regalloc: runtime-stub register assignment cases; no artifact ===
    if cli_eq(cmd, "selftest-stub-regalloc"):
        return stub_regalloc_selftest_run()

    // === selftest-source: SourceManager self tests; no source file, no artifact ===
    if cli_eq(cmd, "selftest-source"):
        return sm_selftest()

    // === selftest-lib: LibManager self tests; no source file, no artifact ===
    if cli_eq(cmd, "selftest-lib"):
        return lib_selftest()

    // === File-based subcommands: build | check | cir | ccr ===
    if cli_arg_count() < 1:
        print("error: ")
        print(cmd)
        println(" requires a source file or directory")
        return 1
    src_path := cli_arg(0)
    if cli_eq(cmd, "conc-plan"):
        explicit_out := cli_get("output")
        if str_len(explicit_out) > 0:
            _conc_emit_remove(explicit_out)

    if read_source_or_project(src_path) != 0:
        return 1

    // --static: prepend rt.cr so * functions inline
    if cli_has("static") != 0:
        rt_src := read_static_runtime_source()
        if str_len(rt_src) == 0:
            println("error: cannot locate src/runtime/rt.cr")
            return 1
        g_prelude_src = rt_src
        g_prelude_path = target_static_runtime_source()
        g_prelude_pending = 1

    if cli_eq(cmd, "conc-plan"):
        _conc_emit_remove(conc_plan_output_path(src_path))

    // V6 M0 syntax face. `parse-v6` dumps the flat AST; `check --v6` accepts or
    // rejects the syntax and nothing else. Both set g_v6_mode before tokenizing
    // and restore it afterwards, so the v4 path is untouched.
    if cli_eq(cmd, "parse-v6") || (cli_eq(cmd, "check") && cli_has("v6") != 0):
        g_v6_mode = 1
        v6_dump : ., mut = 0
        if cli_eq(cmd, "parse-v6"):
            v6_dump = 1
        rc := run_v6_frontend(src_path, v6_dump)
        g_v6_mode = 0
        return rc

    // Λ0：自举源是 V6 文本，构建/检查/解释路径统一按 V6 读取（lexer 布局 +
    // 构建前端）。`parse-v6` / `check --v6` 仍走完整 V6 语法面。
    g_v6_mode = 1
    fe_rc := run_frontend(src_path)
    if fe_rc != 0:
        return 1

    // === pc-verify-source: ordinary source -> PC producer (check stays UNKNOWN) ===
    if cli_eq(cmd, "pc-verify-source"):
        rk : ., mut = 0
        if cli_has("require-kernel") != 0:
            rk = 1
        return pc_verify_source_run(src_path, cli_get("output"), rk, cli_get("receipt"))

    // === check --pc-receipt: validate a proof receipt before the normal check ===
    if cli_eq(cmd, "check") && str_len(cli_get("pc-receipt")) > 0:
        if pc_receipt_check(cli_get("pc-receipt"), src_path) != 0:
            return 1

    // === check: type-check only ===
    if cli_eq(cmd, "vc-stats"):
        return vc_stats_run()
    if cli_eq(cmd, "vc-smt"):
        single := cli_get("single")
        if str_len(single) > 0:
            return vc_smt_run(single)
        return vc_smt_dir_run(cli_get("output"))

    if cli_eq(cmd, "check"):
        // Warnings do not fail check; only hard diagnostics do.
        if g_diag_hard_count > 0:
            return 1
        println("ok")
        return 0

    // === build | cir | ccr all need IR gen ===
    // Initialize IR state
    g_ir_var_count = 0
    g_ir_instr_count = 0
    g_ir_func_count = 0
    g_ir_local_count = 0
    g_ir_local_depth = 0
    g_ir_global_count = 0
    g_next_label = 1
    g_ir_loop_depth = 0
    g_ir_str_const_count = 0
    g_ir_source_hash = 0
    g_ir_source_hash_ready = 0
    g_lat_case = ""
    g_lat_case_count = 0
    g_lat_case_cap = 0
    // Wire CASE is derived by ccr_lower; clear both to avoid stale rows.
    g_ccr_case = ""
    g_ccr_case_count = 0
    g_ccr_case_cap = 0
    g_cir_has_match = 0
    init_df()
    region_plan_reset()
    // This path does not use ir_gen_all, so initialize optional representation
    // state here, before ir_gen_globals, because the hidden channels depend on
    // variable ordering.
    optrep_begin()
    ir_gen_globals()
    // Incremental cache: ensure cache directory exists
    make_cir_cache_dir()

    // A cached caller does not replay monomorphization, so its specialized
    // callee FuncInfo entries would be missing on the next compile.
    cache_enabled : int, mut = 1
    // Optional representation uses process-local side tables that the snapshot
    // does not carry. A cache hit would unpack through the boxed path and diverge
    // from a cold build, so optional programs disable the cache.
    if g_optrep_on != 0:
        cache_enabled = 0
    // The self-host concat is one huge user source. Its cache key is
    // source_path::name, so every function is a miss on a clean tree and a
    // full-table load on a warm tree; both are slower than regenerating the
    // IR. The bootstrap chain does not need incremental caching.
    if g_self_host_mode != 0:
        cache_enabled = 0
    // Hidden mutation hook: skip intern-journal replay on load to reproduce the
    // original defect. Real builds never set it.
    if cli_has("inject-cir-skip-journal") != 0:
        g_cir_skip_journal = 1

    // V6 M3: allocate the per-VC HDFG identity table before IR generation. Rows
    // are filled by vc_record_hdfg after each function's graph is built, so the
    // .csr written with -s carries a node interval instead of "pending".
    if g_spec_count > 0:
        g_vc_df_start = alloc((g_spec_count + 1) * 8)
        g_vc_df_count = alloc((g_spec_count + 1) * 8)
        vci : ., mut = 0
        loop:
            if vci > g_spec_count:
                break
            cell_store(g_vc_df_start, vci * 8, -1)
            cell_store(g_vc_df_count, vci * 8, 0)
            vci = vci + 1

    // Generate IR for each function, checking cache first
    ir_diag_base := g_diag_count
    fi : ., mut = 0
    loop:
        if fi >= g_func_count:
            break

        // Skip generic functions; they are monomorphized at call sites.
        if fi_generic_count(fi) > 0:
            fi = fi + 1
            next

        // M4 batch 4: inactive generated declarations are hidden; active ones
        // are materialized only when referenced or exported (§17.4).
        if fi_hidden(fi) != 0:
            fi = fi + 1
            next
        if gen_is_generated(fi) != 0:
            // Methods of an activated generated impl are materialized as a
            // group; other generated declarations need a reference or export.
            if gen_keep(fi) == 0 && gen_impl_materialized(fi) == 0:
                fi = fi + 1
                next

        if cli_has("timing") != 0 && fi % 250 == 0:
            print("[irprog] func ")
            print(int_str(fi))
            print(" instr ")
            print(int_str(g_ir_instr_count))
            print(" vars ")
            print(int_str(g_ir_var_count))
            print(" t ")
            print(int_str(timing_now_ms()))
            println("")
        // DFG metadata uses the compact IR function index. Source FuncInfo
        // indices diverge as soon as a generic function is skipped.
        ir_func_idx := g_ir_func_count
        df_begin_func(ir_func_idx)

        // Content-addressed cache key: name + body fingerprint + signature.
        // The old key included the top-level source path, so every test in a
        // fresh temp directory recompiled the whole imported stdlib. The
        // loader still verifies fingerprint/signature, so a collision is a
        // cache miss, not a wrong hit.
        fn_node := fi_ast_node(fi)
        name_ni := ast_a(fn_node)
        name := istr_get(name_ni)
        owner := func_owner(fi)
        func_id : ., mut = ""
        if owner >= 0 && lib_kind(owner) == LIB_KIND_USER:
            // User code keeps the source-path identity used by the cache
            // witness tests; imported stdlib functions below use content
            // identity so fresh temp-directory tests can share entries.
            func_id = src_path + "::" + name
            // The platform configuration is a compile-time input (S13). Mixing
            // its content hash into the user cache key makes a mapping change
            // invalidate cached IR instead of reusing the old base/capacity.
            if g_plat_config_hash != 0:
                func_id = func_id + "_cfg" + int_str(g_plat_config_hash)
        else:
            fp := func_fingerprint(fn_node)
            sfp := sig_fingerprint(fn_node)
            func_id = name + "_" + int_str(fp) + "_" + int_str(sfp)

        // M4 compile-time budget overrides are compile inputs: a changed
        // --comptime-fuel / --comptime-max-depth must not reuse cached bodies.
        ctsfx := ct_budget_cache_suffix()
        if str_len(ctsfx) > 0:
            func_id = func_id + ctsfx

        // Sanitize func_id for filesystem: replace / with _
        cache_path : ., mut = ".core/cache/cir/"
        ci : ., mut = 0
        loop:
            if ci >= str_len(func_id):
                break
            c := cell_load_byte(func_id, ci)
            if c == 47:
                cache_path = cache_path + "_"
            else:
                cache_path = cache_path + chr(c)
            ci = ci + 1
        cache_path = cache_path + ".cir"

        // Capture current state before cache load
        instr_start := g_ir_instr_count
        var_start := g_ir_var_count

        // Try loading from cache (pass func_idx for signature verification)
        cached : int, mut = -1
        if cache_enabled != 0:
            cached = load_cir_cache(cache_path, fi)
        if cached == 0:
            // Cache hit: setup function metadata for restored data
            func_idx := g_ir_func_count
            grow_ir_func_meta(func_idx + 1)
            cell_store(g_ir_func_name_idx, func_idx * 8, func_link(fi))
            cell_store(g_ir_func_ret_type, func_idx * 8, fi_return_type(fi))
            cell_store(g_ir_func_instr_start, func_idx * 8, instr_start)
            cell_store(g_ir_func_var_start, func_idx * 8, var_start)
            cell_store(g_ir_func_param_count, func_idx * 8, ast_c(fn_node))
            cell_store(g_ir_func_instr_count, func_idx * 8, g_ir_instr_count - instr_start)
            cell_store(g_ir_func_var_count, func_idx * 8, g_ir_var_count - var_start)
            g_ir_func_count = func_idx + 1

            df_end_func(ir_func_idx)
        else:
            // Cache miss: do full frontend IR gen
            // Cache miss: generate the function. A cache hit skips generation-time
            // side effects. If such an effect changes shared state that the snapshot
            // does not carry, a hit would leave that state different from a cold
            // build, and later readers could see stale data.
            // Rule: do not save an entry when generation changed shared state that
            // the snapshot does not carry. A miss is a harmless rebuild.
            // Current witness: g_type_count. String interning is handled by the
            // intern journal, which stores new string contents and replays them
            // before any id is used. Optional-representation programs disable the
            // cache entirely.
            tc0 := g_type_count
            gen0 := g_gen_instance_count
            // Intern journal window: record each new string created during this
            // function's generation. The entry stores the contents; the loader
            // replays them in order.
            if cache_enabled != 0:
                cir_rec_begin()
            ir_gen_func(fi)
            if cache_enabled != 0:
                cir_rec_end()
            df_end_func(ir_func_idx)

            // Save only when generation did not change snapshot-uncarried shared state.
            // MATCH CASE model rows are part of the snapshot (v25), so a MATCH
            // function is saved like any other. g_cir_has_match remains
            // diagnostic only.
            if cache_enabled != 0:
                if g_type_count == tc0 && g_gen_instance_count == gen0:
                    save_cir_cache(cache_path, fi, ir_func_idx)

        // V6 M3: after df_end_func, the function's HDFG node interval is final
        // (cold path emitted it, warm path restored the same node sequence).
        if g_spec_count > 0:
            vc_record_hdfg(fi, ir_func_idx)

        fi = fi + 1

    // IR generation may add diagnostics (for example, monomorph instance
    // revalidation). Previously they were only printed by the later
    // pointer-analysis gate, which takes its base afterwards and therefore could
    // not see them. Fail closed on any new IR-generation diagnostic.
    if g_diag_count > ir_diag_base:
        print_diagnostics()
        return 1

    timing_mark("ir_gen")

    // Finalize purity and the state chain after IR generation and before any chain
    // consumer. True purity needs the whole program, and chain construction depends
    // on it.
    df_state_finalize()
    compute_usage_counts()
    ir_dce_reachable()
    // M4 batch 5: build-face reflection over the now-existing HDFG. The same
    // blocks ran on the check face with explicit Unknown facts; here @graphInfo
    // observes the node/edge/region counts. Fail closed on new diagnostics.
    graph_diag_base := g_diag_count
    ct_run_graph_decls()
    if g_diag_count > graph_diag_base:
        print_diagnostics()
        return 1
    timing_mark("state_finalize")

    // Hidden contract channel: report the semantic CASE model and the derived
    // wire count before lowering. Normal builds print nothing.
    if cli_has("dump-case-model") != 0:
        print("case_model_before ")
        print(int_str(g_lat_case_count))
        print(" ")
        println(int_str(g_ccr_case_count))

    // === cir: output dataflow graph ===
    if cli_eq(cmd, "cir"):
        // Register allocation checks and entry dumps live in corearch now.
        // corearch computes and checks them after loading the .ccr.
        dot := df_graph_to_dot()
        out : ., mut = cli_get("output")
        if str_len(out) == 0:
            out = default_out_path(src_path, ".cir")
        written := write_file(out, dot)
        if written < 0:
            print("error: could not write ")
            println(out)
            return 1
        // Text dump with region annotations (g_sgs fully populated by the
        // df_begin_func/df_end_func + sg_push/sg_pop calls in the IR gen loop above)
        print(cir_text_dump())
        print(" -> ")
        println(out)
        // Hidden channel: dump per-node type slots after the full graph is built,
        // including cache-hit restores. It only reads and produces no artifact.
        if cli_has("dump-tk-terms") != 0:
            print(df_tk_term_dump())
        // V6 M1 classification channel: four-dimensional profile per Region.
        // Read-only and artifact-free; requires the IR/DF tables and raw label
        // slots, so it lives on the `cir` path before lower_to_ccr.
        if cli_has("dump-classification") != 0:
            print(classification_dump())
        return 0

    // === Pointer analysis + safety passes (always run, even at opt_level 0) ===
    base_diags : ., mut = g_diag_count
    if g_self_host_mode == 0:
        ptr_analysis_all()
        timing_mark("ptr_analysis")
        region_check_all()
        timing_mark("region_check")
    // Phase A may reject the v1 program. Do not plan on top of a failed graph.
    if g_diag_count > base_diags:
        print_diagnostics()
        return 1

    // The cross-function share proof reads g_bp_param_write. Compute the
    // Phase A summary before planning; the plan-regeneration path recomputes
    // it after Phase B as before.
    if g_self_host_mode == 0:
        byte_permission_all()
        timing_mark("byte_permission_plan")
        if g_diag_count > base_diags:
            print_diagnostics()
            return 1
        region_plan_analyze()
    if cli_has("dump-region-plan") != 0:
        pi : ., mut = 0
        loop:
            if pi >= g_sg_count:
                break
            if region_plan_is_split(pi) != 0:
                print("split ")
                println(int_str(pi))
            if region_plan_is_merge(pi) != 0:
                print("merge ")
                println(int_str(pi))
            if region_plan_is_share(pi) != 0:
                print("share ")
                print(int_str(pi))
                print(" ")
                println(int_str(region_plan_share_exit(pi)))
            pi = pi + 1
        ci : ., mut = 0
        loop:
            if ci >= g_plan_clear_count:
                break
            print("clear ")
            print(int_str(cell_load(g_plan_clear_label, ci * 8)))
            print(" ")
            println(int_str(cell_load(g_plan_clear_sg, ci * 8)))
            ci = ci + 1

    // V2.0 Phase B: regenerate the whole IR with split IFs, then re-validate.
    // The plan is empty for the common case, so v1 artifacts stay byte-identical.
    if region_plan_has_plan() != 0:
        g_plan_active = 1
        ir_gen_all()
        g_plan_active = 0
        g_pts_force_rebuild = 1
        base_diags = g_diag_count
        ptr_analysis_all()
        timing_mark("ptr_analysis_plan")
        region_check_all()
        timing_mark("region_check_plan")
        // The plan regenerated IR, so re-run the byte-permission proof on the
        // new graph. With no plan the first pass already proved this exact IR.
        if g_self_host_mode == 0:
            byte_permission_all()
            timing_mark("byte_permission")
        else:
            timing_mark("byte_permission")
    else:
        timing_mark("byte_permission")
    if g_self_host_mode == 0:
        provenance_verify_all()
    timing_mark("provenance_verify")
    // Compile-time out-of-bounds findings are hard errors and stop the build.
    if g_diag_count > base_diags:
        print_diagnostics()
        return 1

    if cli_has("dump-ir-text") != 0:
        print(cir_text_dump())

    // build and ccr need lower_to_ccr. O2 allocation and consistency checks run
    // in corearch after loading the .ccr; corec keeps only semantic CSE.
    if g_opt_level >= 1:
        pass_cse()
    timing_mark("cse")
    println("lower to ccr...")
    lower_to_ccr()
    timing_mark("lower_ccr")
    if cli_has("dump-case-model") != 0:
        print("case_model_after ")
        print(int_str(g_lat_case_count))
        print(" ")
        println(int_str(g_ccr_case_count))
    print("lower done: ")
    print(int_str(g_ir_func_count))
    print(" funcs, ")
    print(int_str(g_ir_instr_count))
    println(" instrs")

    // === conc-plan: target-neutral plan artifact (CP-2) ===
    if cli_eq(cmd, "conc-plan"):
        return conc_plan_emit_write(conc_plan_output_path(src_path))

    // === ccr: output linear CFG ===
    if cli_eq(cmd, "ccr"):
        out : ., mut = cli_get("output")
        if str_len(out) == 0:
            out = default_out_path(src_path, ".ccr")
        // Hidden mutation hook: shift func0's var declaration block left by 1.
        // Count-level guards cannot see it; save_ccr's position guard must reject
        // it. Real builds never inject.
        if cli_has("inject-var-shift") != 0:
            if inject_var_shift() != 0:
                print("error: inject-var-shift: precondition failed (func0 block start < 1)")
                println("")
                return 1
        // Build TYPE and IFACE segment content deterministically, then let save_ccr
        // copy the buffers. If filling fails because a row or signature cannot be
        // translated, refuse to write the file.
        if ccr_seg_prepare_save() != 0:
            println("error: could not build TYPE/IFACE segments")
            return 1
        // Hidden channel: dump segment contents before loading, using the same
        // print path as corearch --dump-types and --dump-ifaces.
        if cli_has("dump-types") != 0:
            ccr_type_selftest_dump()
        if cli_has("dump-ifaces") != 0:
            ccr_iface_selftest_dump()
        prepare_existence_fields()
        r := save_ccr(out)
        if r != 0:
            print("error: could not write ")
            println(out)
            return 1
        timing_mark("save_ccr")
        print(" -> ")
        print(out)
        print(" (")
        print(int_str(g_ir_func_count))
        print(" funcs, ")
        print(int_str(g_ir_instr_count))
        println(" instrs)")
        return 0

    // === build: compile + link to ELF ===
    out_path : ., mut = cli_get("output")
    if str_len(out_path) == 0:
        out_path = default_out_path(src_path, "")
    // Save .ccr alongside output (real IR artifact)
    println("save .ccr...")
    ccr_path : ., mut = out_path + ".ccr"
    // Build the TYPE and IFACE segments as in the ccr branch. After this point only
    // the corearch command line and subprocess remain.
    if ccr_seg_prepare_save() != 0:
        println("error: could not build TYPE/IFACE segments")
        return 1
    prepare_existence_fields()
    r := save_ccr(ccr_path)
    if r != 0:
        println("error: could not write .ccr")
        return 1
    // V6 M3: write the verification-obligation sidecar before the backend runs.
    // A failed .csr write fails closed before any ELF exists; if the backend
    // then fails, the sidecar is removed with the .ccr.
    csr_path : ., mut = ""
    if cli_has("emit-csr") != 0:
        csr_path = out_path + ".csr"
        if csr1_write(csr_path) != 0:
            println("error: could not write .csr")
            system("rm -f \"" + ccr_path + "\"")
            return 1
    timing_mark("save_ccr")
    println("generate ELF...")
    // The target owns the backend name, ELF flag, link mode, and output flag.
    cmd2 : ., mut = target_backend_command(ccr_path, out_path, cli_has("static"), g_opt_level)
    // Raw-int is a build-chain decision, not a wire flag: pass it explicitly so
    // compiler/self-host artifacts keep raw machine ints.
    if g_ccr_emit_raw_int != 0:
        cmd2 = cmd2 + " --raw-int"
    self_path := get_arg(0)
    sl2 := str_len(self_path)
    if sl2 > 0:
        last_slash : ., mut = -1
        si : ., mut = 0
        loop:
            if si >= sl2:
                break
            if cell_load_byte(self_path, si) == 47:
                last_slash = si
            si = si + 1
        if last_slash >= 0:
            dir2 := str_sub(self_path, 0, last_slash + 1)
            cmd2 = dir2 + cmd2
    exit_code := system(cmd2)
    if exit_code != 0:
        // Fail closed with no artifact: if corearch fails, delete the .ccr written
        // by this run. Do not delete an existing output ELF.
        system("rm -f \"" + ccr_path + "\"")
        if str_len(csr_path) > 0:
            system("rm -f \"" + csr_path + "\"")
    return exit_code

// Full compilation: source -> assembly (used by tests and programmatic API)
fn compile_source(source: string) -> string:
    // No platform configuration is attached to a programmatic source string;
    // `allocat` must fail closed instead of reusing a previous project's table.
    platform_regions_reset()
    g_source = source
    sm_reset()
    g_source_path = "<compile_source>"
    source_file := sm_add_virtual("<compile_source>", source)
    d := parse_diag_new()
    tokenize(d, source_file, 0)
    res_imports(d)
    parse_all_files(d)
    check_all()
    if g_diag_count > 0:
        err_msg : ., mut = "check errors:"
        ei : ., mut = 0
        loop:
            if ei >= g_diag_count:
                break
            diag_code := cell_load(g_diags, ei * DIAG_REC_SIZE)
            diag_msg := cell_load_str(g_diags, ei * DIAG_REC_SIZE + 8)
            err_msg = err_msg + " [" + int_str(diag_code) + "] " + diag_msg
            ei = ei + 1
        return err_msg
    ir_gen_all()
    lower_to_ccr()
    return "ok"

// Entry point
fn compiler_main() -> int:
    g_legacy_mode = 0
    if str_eq(get_env("CORE_LEGACY"), "1") != 0:
        g_legacy_mode = 1
    return corec_main()
