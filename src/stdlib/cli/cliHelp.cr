// === cli/cliHelp.cr ===
// Help and option-list rendering for the CLI module.

import cliTypes
import fmt
import seq
import @std text

fn cliAppendOptionText(builder: &mut ChunkedTextBuilder, option: CliOption):
    if strlen(option.cliOptionDescription) == 0:
        return
    builder.appendText("  ")
    if strlen(option.cliOptionShortName) > 0:
        builder.appendText("-")
        builder.appendText(option.cliOptionShortName)
        builder.appendText(", ")
    else:
        builder.appendText("    ")
    builder.appendText("--")
    builder.appendText(option.cliOptionLongName)
    builder.appendText(" ")
    total := 9 + strlen(option.cliOptionLongName)
    for pad in 0..24 - total:
        builder.appendText(" ")
    builder.appendText(option.cliOptionDescription)
    builder.appendText("\n")

fn cliAppendOptions(builder: &mut ChunkedTextBuilder, state: &CliState, debugOnly: bool):
    for option in state.cliOptions:
        if option.cliOptionDebugOnly == debugOnly:
            cliAppendOptionText(builder, option)

@[!pub]
fn cliOptionsText(state: &CliState, debugOnly: bool) -> string:
    builder: ChunkedTextBuilder, mut = newChunkedTextBuilder()
    cliAppendOptions(&mut builder, state, debugOnly)
    return builder.finish()

@[!pub]
fn cliHelpText(state: &CliState) -> string:
    builder: ChunkedTextBuilder, mut = newChunkedTextBuilder()
    builder.appendText("usage: ")
    builder.appendText(state.cliProgramName)
    builder.appendText(" [-h]")
    if sequenceCount(state.cliCommands) > 0:
        builder.appendText(" {")
        first: bool, mut = true
        for command in state.cliCommands:
            if first:
                first = false
            else:
                builder.appendText(",")
            builder.appendText(command.cliCommandName)
        builder.appendText("}")
    builder.appendText(" [options]\n")
    if strlen(state.cliProgramDescription) > 0:
        builder.appendText(state.cliProgramDescription)
        builder.appendText("\n")
    if sequenceCount(state.cliCommands) > 0:
        builder.appendText("commands:\n")
        for command in state.cliCommands:
            builder.appendText("  ")
            builder.appendText(command.cliCommandName)
            if strlen(command.cliCommandDescription) > 0:
                builder.appendText("  ")
                builder.appendText(command.cliCommandDescription)
            builder.appendText("\n")
    builder.appendText("options:\n")
    cliAppendOptions(&mut builder, state, false)
    builder.appendText("  -h, --help              Show this help message\n")
    if sequenceCount(state.cliCommands) > 0:
        cliAppendOptions(&mut builder, state, true)
    return builder.finish()
