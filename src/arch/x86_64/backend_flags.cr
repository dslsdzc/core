// === backend_flags.cr ===
// Backend CLI surface.
//
// Product options stay small: output, link, opt level, static, raw-int.
// Developer diagnostics are one unstable option, `--debug <channels>`, whose
// value is a comma-separated channel list. The backend pipeline never reads the
// parser; the composition root passes a BackendDiagnostics record down.

fn backendFlagsRegister():
    cli_flag_bool("static", "", "Static linking (embed runtime)")
    cli_flag("link", "l", "Comma-sep .so files, or 'auto' for ~/.core/lib/")
    cli_flag("output", "o", "Output path")
    cli_flag("opt-level", "O", "Optimization level (0-3, default=0)")
    cli_flag_bool("raw-int", "", "Force raw machine-int semantics (compiler/self-host builds)")
    cli_flag_debug("debug", "", "Unstable backend diagnostics: comma-separated channel names")
// The debug channels the backend understands. Names are external spellings;
// they are not identifiers.
fn backendDebugChannels() -> [string]:
    return [
        "entries",
        "existence",
        "coexist",
        "regassign",
        "check-regalloc",
        "inject-home-conflict",
        "inject-reg-conflict",
        "inject-read-gap",
        "inject-coexist-oob",
        "objects",
        "nod-types",
        "alloc-strides",
        "types",
        "ifaces",
    ]

fn backendDebugChannelKnown(name: string) -> bool:
    for known in backendDebugChannels():
        if streq(known, name) != 0:
            return true
    return false

type BackendDiagnostics = <
    channels: [string]
    valid: bool
>

// Read the diagnostics configuration at the driver boundary. Unknown channels are
// rejected before loading; `valid == false` means the caller exits with a usage
// error.
fn backendDiagnosticsFromCli() -> BackendDiagnostics:
    channels: [string], mut = []
    text := cli_get("debug")
    length := strlen(text)
    start: mut = 0
    position: mut = 0
    while position <= length:
        atEnd := position == length
        atComma := atEnd == false && streq(get_char(text, position), ",") != 0
        if atEnd || atComma:
            name := substr(text, start, position - start)
            if strlen(name) > 0:
                if backendDebugChannelKnown(name) == false:
                    printStr("unknown debug channel: ")
                    printlnStr(name)
                    return <channels: [], valid: false>
                channels = [...channels, name]
            start = position + 1
        position = position + 1
    return <channels: channels, valid: true>

fn backendDiagnosticsHas(diagnostics: &BackendDiagnostics, channel: string) -> bool:
    for name in diagnostics.channels:
        if streq(name, channel) != 0:
            return true
    return false

// Select the int representation. The .ccr header carries no raw-int bit (only
// program flags); the frontend passes --raw-int explicitly for compiler and
// self-host artifacts. Ordinary user programs use tagged mathematical ints.
fn backendBigIntEnabled() -> bool:
    return cli_has("raw-int") == 0
