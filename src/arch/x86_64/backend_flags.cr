// === backend_flags.cr ===
// Backend CLI surface.
//
// Product options stay small: output, link, opt level, static, raw-int.
// Developer diagnostics are one unstable option, `--debug <channels>`, whose
// value is a comma-separated channel list. The backend pipeline never reads the
// parser; the composition root passes a BackendDiagnostics record down.

fn backendFlagsRegister(state: &mut CliState):
    cliFlagBool(state, "elf", "", "emit an ELF executable (default)")
    cliFlagBool(state, "static", "", "Static linking (embed runtime)")
    cliFlag(state, "link", "l", "Comma-sep .so files, or 'auto' for ~/.core/lib/")
    cliFlag(state, "output", "o", "Output path")
    cliFlag(state, "opt-level", "O", "Optimization level (0-3, default=0)")
    cliFlagBool(state, "raw-int", "", "Force raw machine-int semantics (compiler/self-host builds)")
    cliFlagDebug(state, "debug", "", "Unstable backend diagnostics: comma-separated channel names")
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
        "program",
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
fn backendDiagnosticsFromCli(state: &CliState) -> BackendDiagnostics:
    channels := match cliOptionValue(state, "debug"):
        | none => []
        | found => backendDebugChannelsFromText(found)
    for name in channels:
        if backendDebugChannelKnown(name) == false:
            printStr("unknown debug channel: ")
            printlnStr(name)
            return <channels: [], valid: false>
    return <channels: channels, valid: true>

fn backendDiagnosticsHas(diagnostics: &BackendDiagnostics, channel: string) -> bool:
    for name in diagnostics.channels:
        if streq(name, channel) != 0:
            return true
    return false

// Select the int representation. The .ccr header carries no raw-int bit (only
// program flags); the frontend passes --raw-int explicitly for compiler and
// self-host artifacts. Ordinary user programs use tagged mathematical ints.
fn backendBigIntEnabled(state: &CliState) -> bool:
    return cliHas(state, "raw-int") == false

fn backendDebugChannelsFromText(text: string) -> [string]:
    channels: [string], mut = []
    current: string, mut = ""
    for character in text:
        if character == ",":
            if strlen(current) > 0:
                channels = [...channels, current]
            current = ""
        else:
            current = current + character
    if strlen(current) > 0:
        channels = [...channels, current]
    return channels
