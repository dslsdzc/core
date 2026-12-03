// === cli.cr ===
// Command-line argument parsing standard library.
//
// Usage:
//   cli_init("corec", "Core compiler");
//   cli_cmd("build", "Compile .cr to binary");
//   cli_cmd("cir",    "Output dataflow graph");
//   cli_flag("output", "o", "Output binary path");
//   cli_flag_bool("verbose", "v", "Verbose output");
//   if cli_parse() != 0 { return 1; }
//   cmd := cli_cmd_name();
//   if cli_eq(cmd, "build") {
//       src := cli_arg(0);
//       out := cli_get("output");
//   }
//
// Limits (flat-array compatible):
//   MAX_CLI_CMDS  = 16
//   MAX_CLI_FLAGS = 32
//   MAX_CLI_ARGS  = 32

// --- Limits ---
CLI_LONG_NAME_SIZE : int = 32

// --- Internal structs ---
type CliCmd = <
    name: string
    desc: string
>

type CliFlag = <
    long_name: string
    short_name: string
    desc: string
    value: string
    has_value: int
    is_bool: int
    debug: int
>

// --- Global state ---
g_cli_prog : string, mut
g_cli_desc : string, mut
g_cli_cmds : string, mut
g_cli_cmd_count : int, mut
g_cli_cmd_cap : int, mut
g_cli_flags : string, mut
g_cli_flag_count : int, mut
g_cli_flag_cap : int, mut
g_cli_args : string, mut
g_cli_arg_count : int, mut
g_cli_arg_cap : int, mut

fn grow_cli_cmds(needed: int):
    cur_cap : ., mut = g_cli_cmd_cap
    if needed < cur_cap:
        return
    nc : ., mut = cur_cap * 2
    if nc < 8:
        nc = 8
    if nc < needed:
        nc = needed + 8
    nb := alloc(nc * 16)
    _dyncpy(g_cli_cmds, cur_cap * 16, nb)
    g_cli_cmds = nb
    g_cli_cmd_cap = nc
fn grow_cli_flags(needed: int):
    cur_cap : ., mut = g_cli_flag_cap
    if needed < cur_cap:
        return
    nc : ., mut = cur_cap * 2
    if nc < 8:
        nc = 8
    if nc < needed:
        nc = needed + 8
    nb := alloc(nc * 56)
    _dyncpy(g_cli_flags, cur_cap * 56, nb)
    g_cli_flags = nb
    g_cli_flag_cap = nc
fn grow_cli_args(needed: int):
    cur_cap : ., mut = g_cli_arg_cap
    if needed < cur_cap:
        return
    nc : ., mut = cur_cap * 2
    if nc < 8:
        nc = 8
    if nc < needed:
        nc = needed + 8
    nb := alloc(nc * 8)
    _dyncpy(g_cli_args, cur_cap * 8, nb)
    g_cli_args = nb
    g_cli_arg_cap = nc
g_cli_matched_cmd : string, mut

// --- Init ---

@[!pub]
fn cli_init(prog: string, desc: string):
    g_cli_prog = prog
    g_cli_desc = desc
    // Fixed-capacity tables: CLI limits are small, and the self-host compiler
    // must not depend on a dynamic realloc path during startup.
    g_cli_cmds = alloc(16 * 16)
    g_cli_cmd_count = 0
    g_cli_cmd_cap = 16
    g_cli_flags = alloc(32 * 56)
    g_cli_flag_count = 0
    g_cli_flag_cap = 32
    g_cli_args = alloc(64 * 8)
    g_cli_arg_count = 0
    g_cli_arg_cap = 64
    g_cli_matched_cmd = ""

// --- Registration ---

@[!pub]
fn cli_cmd(name: string, desc: string):
    if g_cli_cmd_count >= g_cli_cmd_cap:
        grow_cli_cmds(g_cli_cmd_count + 1)
    off : ., mut = g_cli_cmd_count * 16
    // Flat table with 16-byte records: name and description. String values are
    // stored as 64-bit words, so access them through @ptr_of inside unsafe.
    unsafe:
        cell_store(g_cli_cmds, off, @ptr_of(name))
        cell_store(g_cli_cmds, off + 8, @ptr_of(desc))
    g_cli_cmd_count = g_cli_cmd_count + 1

@[!pub]
fn cli_flag(long_name: string, short_name: string, desc: string):
    if g_cli_flag_count >= g_cli_flag_cap:
        return
    off : ., mut = g_cli_flag_count * 56
    unsafe:
        cell_store(g_cli_flags, off, @ptr_of(long_name))
        cell_store(g_cli_flags, off + 8, @ptr_of(short_name))
        cell_store(g_cli_flags, off + 16, @ptr_of(desc))
        cell_store(g_cli_flags, off + 24, @ptr_of(""))   // value
    cell_store(g_cli_flags, off + 32, 0)         // has_value
    cell_store(g_cli_flags, off + 40, 0)         // is_bool
    cell_store(g_cli_flags, off + 48, 0)         // debug
    g_cli_flag_count = g_cli_flag_count + 1

@[!pub]
fn cli_flag_bool(long_name: string, short_name: string, desc: string):
    grow_cli_flags(g_cli_flag_count + 1)
    off : ., mut = g_cli_flag_count * 56
    unsafe:
        cell_store(g_cli_flags, off, @ptr_of(long_name))
        cell_store(g_cli_flags, off + 8, @ptr_of(short_name))
        cell_store(g_cli_flags, off + 16, @ptr_of(desc))
        cell_store(g_cli_flags, off + 24, @ptr_of(""))   // value
    cell_store(g_cli_flags, off + 32, 0)         // has_value
    cell_store(g_cli_flags, off + 40, 1)         // is_bool
    cell_store(g_cli_flags, off + 48, 0)         // debug
    g_cli_flag_count = g_cli_flag_count + 1

@[!pub]
fn cli_flag_bool_debug(long_name: string, short_name: string, desc: string):
    grow_cli_flags(g_cli_flag_count + 1)
    off : ., mut = g_cli_flag_count * 56
    unsafe:
        cell_store(g_cli_flags, off, @ptr_of(long_name))
        cell_store(g_cli_flags, off + 8, @ptr_of(short_name))
        cell_store(g_cli_flags, off + 16, @ptr_of(desc))
        cell_store(g_cli_flags, off + 24, @ptr_of(""))   // value
    cell_store(g_cli_flags, off + 32, 0)         // has_value
    cell_store(g_cli_flags, off + 40, 1)         // is_bool
    cell_store(g_cli_flags, off + 48, 1)         // debug
    g_cli_flag_count = g_cli_flag_count + 1

@[!pub]
fn cli_flag_debug(long_name: string, short_name: string, desc: string):
    grow_cli_flags(g_cli_flag_count + 1)
    off : ., mut = g_cli_flag_count * 56
    unsafe:
        cell_store(g_cli_flags, off, @ptr_of(long_name))
        cell_store(g_cli_flags, off + 8, @ptr_of(short_name))
        cell_store(g_cli_flags, off + 16, @ptr_of(desc))
        cell_store(g_cli_flags, off + 24, @ptr_of(""))   // value
    cell_store(g_cli_flags, off + 32, 0)         // has_value
    cell_store(g_cli_flags, off + 40, 0)         // is_bool
    cell_store(g_cli_flags, off + 48, 1)         // debug
    g_cli_flag_count = g_cli_flag_count + 1

// --- Internal helpers ---

fn _cli_find_flag(name: string) -> int:
    i : ., mut = 0
    loop:
        if i >= g_cli_flag_count:
            break
        // Read a string from a 64-bit word through @str_of inside unsafe.
        unsafe:
            ln := @str_of(cell_load(g_cli_flags, i * 56))
            sn := @str_of(cell_load(g_cli_flags, i * 56 + 8))
            if str_len(ln) > 0 && str_eq(ln, name) != 0:
                return i
            if str_len(sn) > 0 && str_eq(sn, name) != 0:
                return i
        i = i + 1
    return -1

fn _cli_is_flag(arg: string) -> int:
    slen := str_len(arg)
    if slen < 2:
        return 0
    c0 := get_char(arg, 0)
    if str_eq(c0, "-") != 0:
        return 1
    return 0

fn _cli_strip_dashes(arg: string) -> string:
    slen := str_len(arg)
    if slen == 0:
        return ""
    start : ., mut = 0
    if str_eq(get_char(arg, 0), "-") != 0:
        start = 1
        if slen > 1 && str_eq(get_char(arg, 1), "-") != 0:
            start = 2
    return str_sub(arg, start, slen - start)

// --- Parse ---

@[!pub]
fn cli_parse() -> int:
    argc := get_arg(0)
    argc_int : ., mut = 0
    // Count args by scanning until we get empty string
    loop:
        a := get_arg(argc_int)
        if str_len(a) == 0:
            break
        argc_int = argc_int + 1
    if argc_int < 2:
        return 0
    // no subcommand

    // Determine subcommand from argv[1]
    first : ., mut = get_arg(1)
    if _cli_is_flag(first) == 0 && g_cli_cmd_count > 0:
        // First non-flag arg — check if it's a valid subcommand
        ci : ., mut = 0
        found_cmd : ., mut = 0
        loop:
            if ci >= g_cli_cmd_count:
                break
            if unsafe:
                str_eq(@str_of(cell_load(g_cli_cmds, ci * 16)), first)
            != 0:
                found_cmd = 1
                break
            ci = ci + 1
        if found_cmd != 0:
            g_cli_matched_cmd = first
        else:
            // Not a command, treat as positional arg
            g_cli_matched_cmd = ""
    else:
        g_cli_matched_cmd = ""

    // Parse remaining args (after command name)
    ai : ., mut = 2  // start after prog + cmd
    if str_len(g_cli_matched_cmd) == 0:
        // No command, start from argv[1]
        // But also handle --help
        if str_eq(first, "--help") != 0 || str_eq(first, "-h") != 0:
            cli_help()
            return -1
        ai = 1

    loop:
        if ai >= argc_int:
            break
        arg := get_arg(ai)
        if str_len(arg) == 0:
            break

        // --help or -h anywhere
        if str_eq(arg, "--help") != 0 || str_eq(arg, "-h") != 0:
            cli_help()
            return -1

        if _cli_is_flag(arg) != 0:
            name := _cli_strip_dashes(arg)
            fi := _cli_find_flag(name)
            if fi < 0:
                print_str("unknown flag: ")
                println_str(arg)
                cli_help()
                return -1
            if cell_load(g_cli_flags, fi * 56 + 40) != 0:
                // is_bool
                cell_store(g_cli_flags, fi * 56 + 32, 1)       // has_value
                unsafe:
                    cell_store(g_cli_flags, fi * 56 + 24, @ptr_of("1"))
                // value（串字入裸字槽）
            else:
                ai = ai + 1
                if ai >= argc_int:
                    print_str("flag ")
                    print_str(arg)
                    println_str(" requires a value")
                    return -1
                val := get_arg(ai)
                unsafe:
                    cell_store(g_cli_flags, fi * 56 + 24, @ptr_of(val))
                // value
                cell_store(g_cli_flags, fi * 56 + 32, 1)         // has_value
        else:
            // Positional argument
            grow_cli_args(g_cli_arg_count + 1)
            unsafe:
                cell_store(g_cli_args, g_cli_arg_count * 8, @ptr_of(arg))
            g_cli_arg_count = g_cli_arg_count + 1
        ai = ai + 1

    return 0

// --- Query ---

@[!pub]
fn cli_cmd_name() -> string:
    return g_cli_matched_cmd

@[!pub]
fn cli_eq(cmd: string, expected: string) -> bool:
    return str_eq(cmd, expected) != 0

@[!pub]
fn cli_get(name: string) -> string:
    fi := _cli_find_flag(name)
    if fi >= 0 && cell_load(g_cli_flags, fi * 56 + 32) != 0:
        // has_value
        // The return value is a string stored in a raw word; read it through
        // @str_of inside unsafe.
        unsafe:
            return @str_of(cell_load(g_cli_flags, fi * 56 + 24))
        // value
    return ""

@[!pub]
fn cli_has(name: string) -> int:
    fi : ., mut = _cli_find_flag(name)
    if fi >= 0:
        return cell_load(g_cli_flags, fi * 56 + 32)  // has_value
    return 0

@[!pub]
fn cli_arg(n: int) -> string:
    if n >= 0 && n < g_cli_arg_count:
        unsafe:
            return @str_of(cell_load(g_cli_args, n * 8))
        // The return value is a string stored in a raw word.
    return ""

@[!pub]
fn cli_arg_count() -> int:
    return g_cli_arg_count

// --- Help ---

@[!pub]
fn cli_print_flags(debug_only: int):
    fi : ., mut = 0
    loop:
        if fi >= g_cli_flag_count:
            break
        unsafe:
            f_debug := cell_load(g_cli_flags, fi * 56 + 48)
            if f_debug == debug_only:
                f_short := @str_of(cell_load(g_cli_flags, fi * 56 + 8))
                f_long := @str_of(cell_load(g_cli_flags, fi * 56))
                f_desc := @str_of(cell_load(g_cli_flags, fi * 56 + 16))
                if str_len(f_desc) > 0:
                    print_str("  ")
                    if str_len(f_short) > 0:
                        print_str("-")
                        print_str(f_short)
                        print_str(", ")
                    else:
                        print_str("    ")
                    print_str("--")
                    print_str(f_long)
                    print_str(" ")
                    // Pad to 24 chars total (prefix = "  " + short/"    " + "--" + " ")
                    total : ., mut = 9
                    if str_len(f_short) > 0:
                        total = 9  // "  " + "-X, " + "--" + one space = 9
                    total = total + str_len(f_long)
                    loop:
                        if total >= 24:
                            break
                        print_str(" ")
                        total = total + 1
                    println_str(f_desc)
        fi = fi + 1

@[!pub]
fn cli_help():
    // usage: prog [-h] {cmd1,cmd2,...} [options]
    print_str("usage: ")
    print_str(g_cli_prog)
    print_str(" [-h]")
    if g_cli_cmd_count > 0:
        print_str(" {")
        ci : ., mut = 0
        first : ., mut = 1
        loop:
            if ci >= g_cli_cmd_count:
                break
            if first == 0:
                print_str(",")
            cmd_name_str := unsafe:
                @str_of(cell_load(g_cli_cmds, ci * 16))
            print_str(cmd_name_str)
            first = 0
            ci = ci + 1
        print_str("}")
    println_str(" [options]")
    println_str("")

    if str_len(g_cli_desc) > 0:
        println_str(g_cli_desc)
        println_str("")

    // Positional arguments (commands)
    if g_cli_cmd_count > 0:
        println_str("positional arguments:")
        print_str("  {")
        ci : ., mut = 0
        first : ., mut = 1
        loop:
            if ci >= g_cli_cmd_count:
                break
            if first == 0:
                print_str(",")
            cmd_name_str := unsafe:
                @str_of(cell_load(g_cli_cmds, ci * 16))
            print_str(cmd_name_str)
            first = 0
            ci = ci + 1
        println_str("}")
        ci = 0
        loop:
            if ci >= g_cli_cmd_count:
                break
            unsafe:
                cmd_name := @str_of(cell_load(g_cli_cmds, ci * 16))
                cmd_desc := @str_of(cell_load(g_cli_cmds, ci * 16 + 8))
                print_str("    ")
                print_str(cmd_name)
                pad : ., mut = str_len(cmd_name)
                loop:
                    if pad >= 12:
                        break
                    print_str(" ")
                    pad = pad + 1
                println_str(cmd_desc)
            ci = ci + 1
        println_str("")

    // Flags / options
    println_str("options:")
    // Built-in -h, --help
    println_str("  -h, --help            show this help message and exit")
    cli_print_flags(0)
    println_str("")
    println_str("debug options:")
    cli_print_flags(1)

// Declarative command/flag tables. One source string is the single registry;
// the parser below is the batch mechanism, not a wrapper around per-entry calls
// in user code. Lines are `name|description` for commands and
// `kind|long|short|description` for flags (kind = str|bool|debug).
fn _cli_line_field(s: string, start: int, end: int) -> string:
    if end <= start:
        return ""
    return str_sub(s, start, end - start)

@[!pub]
fn cli_commands_declare(spec: string):
    n := str_len(spec)
    line_start : ., mut = 0
    sep : ., mut = -1
    i : ., mut = 0
    while i <= n:
        c : ., mut = "\n"
        if i < n:
            c = str_sub(spec, i, 1)
        if str_eq(c, "\n") != 0:
            if i > line_start && str_eq(str_sub(spec, line_start, 1), "#") == 0:
                if sep >= line_start && sep < i:
                    name := _cli_line_field(spec, line_start, sep)
                    desc := _cli_line_field(spec, sep + 1, i)
                    if str_len(name) > 0:
                        cli_cmd(name, desc)
            line_start = i + 1
            sep = -1
        else if str_eq(c, "|") != 0 && sep < line_start:
            sep = i
        i = i + 1

@[!pub]
fn cli_flags_declare(spec: string):
    n := str_len(spec)
    line_start : ., mut = 0
    f1 : ., mut = -1
    f2 : ., mut = -1
    f3 : ., mut = -1
    i : ., mut = 0
    while i <= n:
        c : ., mut = "\n"
        if i < n:
            c = str_sub(spec, i, 1)
        if str_eq(c, "\n") != 0:
            if i > line_start && str_eq(str_sub(spec, line_start, 1), "#") == 0:
                if f1 > line_start && f2 > f1 && f3 > f2:
                    kind := _cli_line_field(spec, line_start, f1)
                    long_name := _cli_line_field(spec, f1 + 1, f2)
                    short_name := _cli_line_field(spec, f2 + 1, f3)
                    desc := _cli_line_field(spec, f3 + 1, i)
                    if str_eq(kind, "bool") != 0:
                        cli_flag_bool(long_name, short_name, desc)
                    else if str_eq(kind, "debug") != 0:
                        cli_flag_bool_debug(long_name, short_name, desc)
                    else:
                        cli_flag(long_name, short_name, desc)
            line_start = i + 1
            f1 = -1
            f2 = -1
            f3 = -1
        else if str_eq(c, "|") != 0:
            if f1 < line_start:
                f1 = i
            else if f2 < f1:
                f2 = i
            else if f3 < f2:
                f3 = i
        i = i + 1
