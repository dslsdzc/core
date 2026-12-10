// === cli.cr ===
// Command-line argument parsing standard library.
//
// Usage:
//   cli_init("corec", "Core compiler");
//   cli_cmd("build", "Compile .cr to binary");
//   cli_flag("output", "o", "Output binary path");
//   cli_flag_bool("verbose", "v", "Verbose output");
//   if cli_parse() != 0:
//       return 1;
//   cmd := cli_cmd_name();
//   if cli_eq(cmd, "build"):
//       src := cli_arg(0);
//       out := cli_get("output");
//
// The tables are sequences of records, not byte offsets into a blob. A command
// is a `CliCmd` value and a flag is a `CliFlag` value; growth is the sequence
// operation's business, so there is no capacity bookkeeping here and no
// field is addressed by a hand-kept offset.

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
g_cli_cmds : [CliCmd], mut = []
g_cli_flags : [CliFlag], mut = []
g_cli_args : [string], mut = []
g_cli_matched_cmd : string, mut

// --- Init ---

@[!pub]
fn cli_init(prog: string, desc: string):
    g_cli_prog = prog
    g_cli_desc = desc
    g_cli_cmds = []
    g_cli_flags = []
    g_cli_args = []
    g_cli_matched_cmd = ""

// --- Registration ---

@[!pub]
fn cli_cmd(name: string, desc: string):
    g_cli_cmds = [...g_cli_cmds, CliCmd(<name: name, desc: desc>)]

// Registration of a flag that takes a value.
@[!pub]
fn cli_flag(long_name: string, short_name: string, desc: string):
    g_cli_flags = [...g_cli_flags, <
        long_name: long_name
        short_name: short_name
        desc: desc
        value: ""
        has_value: 0
        is_bool: 0
        debug: 0
    >]

// Registration of an on/off flag.
@[!pub]
fn cli_flag_bool(long_name: string, short_name: string, desc: string):
    g_cli_flags = [...g_cli_flags, <
        long_name: long_name
        short_name: short_name
        desc: desc
        value: ""
        has_value: 0
        is_bool: 1
        debug: 0
    >]

// An on/off flag that is only shown by `--help --debug`.
@[!pub]
fn cli_flag_bool_debug(long_name: string, short_name: string, desc: string):
    g_cli_flags = [...g_cli_flags, <
        long_name: long_name
        short_name: short_name
        desc: desc
        value: ""
        has_value: 0
        is_bool: 1
        debug: 1
    >]

// A value flag that is only shown by `--help --debug`.
@[!pub]
fn cli_flag_debug(long_name: string, short_name: string, desc: string):
    g_cli_flags = [...g_cli_flags, <
        long_name: long_name
        short_name: short_name
        desc: desc
        value: ""
        has_value: 0
        is_bool: 0
        debug: 1
    >]

// --- Internal helpers ---

fn _cli_find_flag(name: string) -> int:
    index: int, mut = 0
    for flag in g_cli_flags:
        if strlen(flag.long_name) > 0 && streq(flag.long_name, name) != 0:
            return index
        if strlen(flag.short_name) > 0 && streq(flag.short_name, name) != 0:
            return index
        index += 1
    return -1

fn _cli_is_flag(arg: string) -> int:
    slen := strlen(arg)
    if slen < 2:
        return 0
    c0 := get_char(arg, 0)
    if streq(c0, "-") != 0:
        return 1
    return 0

fn _cli_strip_dashes(arg: string) -> string:
    slen := strlen(arg)
    if slen == 0:
        return ""
    start: mut = 0
    if streq(get_char(arg, 0), "-") != 0:
        start = 1
        if slen > 1 && streq(get_char(arg, 1), "-") != 0:
            start = 2
    return substr(arg, start, slen - start)

// The matched command, if the first non-flag argument names one.
fn _cli_match_command(first: string):
    g_cli_matched_cmd = ""
    if _cli_is_flag(first) != 0:
        return
    for command in g_cli_cmds:
        if streq(command.name, first) != 0:
            g_cli_matched_cmd = first
            return

// --- Parse ---

@[!pub]
fn cli_parse() -> int:
    argc_int: mut = 0
    // Count args by scanning until we get empty string
    loop:
        a := get_arg(argc_int)
        if strlen(a) == 0:
            break
        argc_int = argc_int + 1
    if argc_int < 2:
        return 0
    // no subcommand

    // Determine subcommand from argv[1]
    first: mut = get_arg(1)
    _cli_match_command(first)

    // Parse remaining args (after command name)
    ai: mut = 2  // start after prog + cmd
    if strlen(g_cli_matched_cmd) == 0:
        // No command, start from argv[1]
        // But also handle --help
        if streq(first, "--help") != 0 || streq(first, "-h") != 0:
            cli_help()
            return -1
        ai = 1

    loop:
        if ai >= argc_int:
            break
        arg := get_arg(ai)
        if strlen(arg) == 0:
            break

        // --help or -h anywhere
        if streq(arg, "--help") != 0 || streq(arg, "-h") != 0:
            cli_help()
            return -1

        if _cli_is_flag(arg) != 0:
            name := _cli_strip_dashes(arg)
            fi := _cli_find_flag(name)
            if fi < 0:
                printStr("unknown flag: ")
                printlnStr(arg)
                cli_help()
                return -1
            flag := g_cli_flags[fi]
            if flag.is_bool != 0:
                g_cli_flags = replaceItem(g_cli_flags, fi, flag... {has_value: 1, value: "1"})
            else:
                ai = ai + 1
                if ai >= argc_int:
                    printStr("flag ")
                    printStr(arg)
                    printlnStr(" requires a value")
                    return -1
                g_cli_flags = replaceItem(g_cli_flags, fi, flag... {has_value: 1, value: get_arg(ai)})
        else:
            // Positional argument
            g_cli_args = [...g_cli_args, arg]
        ai = ai + 1

    return 0

// --- Query ---

@[!pub]
fn cli_cmd_name() -> string:
    return g_cli_matched_cmd

@[!pub]
fn cli_eq(cmd: string, expected: string) -> bool:
    return streq(cmd, expected) != 0

@[!pub]
fn cli_get(name: string) -> string:
    fi := _cli_find_flag(name)
    if fi < 0:
        return ""
    flag := g_cli_flags[fi]
    if flag.has_value == 0:
        return ""
    return flag.value

@[!pub]
fn cli_has(name: string) -> int:
    fi := _cli_find_flag(name)
    if fi < 0:
        return 0
    flag := g_cli_flags[fi]
    return flag.has_value

@[!pub]
fn cli_arg(n: int) -> string:
    if n < 0 || n >= sequenceCount(g_cli_args):
        return ""
    return g_cli_args[n]

@[!pub]
fn cli_prog_name() -> string:
    return g_cli_prog

@[!pub]
fn cli_arg_count() -> int:
    return sequenceCount(g_cli_args)

// --- Help ---

fn _cli_print_flag(flag: CliFlag):
    if strlen(flag.desc) == 0:
        return
    printStr("  ")
    if strlen(flag.short_name) > 0:
        printStr("-")
        printStr(flag.short_name)
        printStr(", ")
    else:
        printStr("    ")
    printStr("--")
    printStr(flag.long_name)
    printStr(" ")
    // Pad to 24 columns total (prefix = "  " + short/"    " + "--" + " ")
    total: mut = 9
    total = total + strlen(flag.long_name)
    loop:
        if total >= 24:
            break
        printStr(" ")
        total = total + 1
    printlnStr(flag.desc)

@[!pub]
fn cli_print_flags(debug_only: int):
    for flag in g_cli_flags:
        if flag.debug == debug_only:
            _cli_print_flag(flag)

@[!pub]
fn cli_help():
    printStr("usage: ")
    printStr(g_cli_prog)
    printStr(" [-h]")
    if sequenceCount(g_cli_cmds) > 0:
        printStr(" {")
        first: mut = true
        for command in g_cli_cmds:
            if first:
                first = false
            else:
                printStr(",")
            printStr(command.name)
        printStr("}")
    printStr(" [options]")
    printlnStr("")
    if sequenceCount(g_cli_cmds) > 0:
        printlnStr("commands:")
        for command in g_cli_cmds:
            printStr("  ")
            printStr(command.name)
            if strlen(command.desc) > 0:
                printStr("  ")
                printlnStr(command.desc)
            else:
                printlnStr("")
    printlnStr("options:")
    cli_print_flags(0)
    printStr("  -h, --help              Show this help message")
    printlnStr("")
    if sequenceCount(g_cli_cmds) > 0:
        cli_print_flags(1)
