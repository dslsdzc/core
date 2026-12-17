// === cli.cr ===
// Command-line argument parsing standard library.
//
// Usage:
//   state: CliState, mut = cliInit("corec", "Core compiler")
//   cliCommand(&mut state, "build", "Compile .cr to binary")
//   cliFlag(&mut state, "output", "o", "Output binary path")
//   cliFlagBool(&mut state, "verbose", "v", "Verbose output")
//   outcome := cliParse(&mut state)
//   catch:
//       | problem =>
//           printErr(cliErrorText(problem) + "\n")
//           return 1
//   helpRequested := match outcome:
//       | CliParseOutcome::HelpRequested => true
//       | CliParseOutcome::Parsed => false
//   if helpRequested:
//       cliHelp(&state)
//       return 0
//   command := cliCommandName(&state)
//   source := cliArgument(&state, 0)
//   output := cliOptionValue(&state, "output")
//
// Arguments come from the process environment through the generic OS facade;
// help and diagnostics go through the generic IO facade. This file contains no
// runtime argument lookup, system call, errno, or platform path.
//
// This file is the public facade. The data and rendering helpers live in
// src/stdlib/cli/: cliTypes, cliLookup, and cliHelp.
//
// The parser is a process-wide command line: cliInit resets the registered
// commands/options and the parsed invocation, cliParse fills the invocation,
// and the query functions return typed optional values instead of sentinels.

import @std os
import @std io
import cliTypes
import cliLookup
import cliHelp
import fmt
import seq

enum CliError:
    | UnknownOption(<cliErrorOptionText: string>)
    | MissingOptionValue(<cliErrorOptionText: string>)

enum CliParseOutcome:
    | Parsed
    | HelpRequested

// ── registration ──

@[!pub]
fn cliInit(program: string, description: string) -> CliState:
    return <
        cliProgramName: program
        cliProgramDescription: description
        cliCommands: []
        cliOptions: []
        cliArguments: []
        cliMatchedCommand: ""
    >

@[!pub]
fn cliCommand(state: &mut CliState, name: string, description: string):
    state.cliCommands = [...state.cliCommands, <cliCommandName: name, cliCommandDescription: description>]

fn cliAddOption(state: &mut CliState, longName: string, shortName: string, description: string, requiresValue: bool, debugOnly: bool):
    state.cliOptions = [...state.cliOptions, <
        cliOptionLongName: longName
        cliOptionShortName: shortName
        cliOptionDescription: description
        cliOptionRequiresValue: requiresValue
        cliOptionDebugOnly: debugOnly
        cliOptionValuePresent: false
        cliOptionValueText: ""
    >]

@[!pub]
fn cliFlag(state: &mut CliState, longName: string, shortName: string, description: string):
    cliAddOption(state, longName, shortName, description, true, false)

@[!pub]
fn cliFlagBool(state: &mut CliState, longName: string, shortName: string, description: string):
    cliAddOption(state, longName, shortName, description, false, false)

@[!pub]
fn cliFlagDebug(state: &mut CliState, longName: string, shortName: string, description: string):
    cliAddOption(state, longName, shortName, description, true, true)

@[!pub]
fn cliFlagBoolDebug(state: &mut CliState, longName: string, shortName: string, description: string):
    cliAddOption(state, longName, shortName, description, false, true)

// ── parsing helpers ──

fn cliMatchCommand(state: &mut CliState, first: string):
    state.cliMatchedCommand = ""
    if cliIsOptionText(first):
        return
    for command in state.cliCommands:
        if strcmp(command.cliCommandName, first) == 0:
            state.cliMatchedCommand = first
            return

// ── parse ──

@[!pub]
fn cliParse(state: &mut CliState) -> CliParseOutcome:
    resetOptions: [CliOption], mut = []
    for option in state.cliOptions:
        resetOptions = [...resetOptions, option... {
            cliOptionValuePresent: false
            cliOptionValueText: ""
        }]
    state.cliOptions = resetOptions
    state.cliArguments = []
    state.cliMatchedCommand = ""
    arguments := processArguments()
    count := sequenceCount(arguments)
    if count == 0:
        return CliParseOutcome::Parsed
    first := arguments[0]
    cliMatchCommand(state, first)
    start: int, mut = 0
    if strlen(state.cliMatchedCommand) > 0:
        start = 1
    else if strcmp(first, "--help") == 0 || strcmp(first, "-h") == 0:
        return CliParseOutcome::HelpRequested
    index: int, mut = start
    while index < count:
        argument := arguments[index]
        if strcmp(argument, "--help") == 0 || strcmp(argument, "-h") == 0:
            return CliParseOutcome::HelpRequested
        if cliIsOptionText(argument) == false:
            state.cliArguments = [...state.cliArguments, argument]
            index += 1
            next
        name := cliOptionNameOf(argument)
        optionIndex := cliFindOption(state.cliOptions, name)
        if optionIndex < 0:
            return Err CliError::UnknownOption(<cliErrorOptionText: argument>)
        option := state.cliOptions[optionIndex]
        if option.cliOptionRequiresValue:
            index += 1
            if index >= count:
                return Err CliError::MissingOptionValue(<cliErrorOptionText: argument>)
            updated := option... {
                cliOptionValuePresent: true
                cliOptionValueText: arguments[index]
            }
            state.cliOptions = replaceItem(state.cliOptions, optionIndex, updated)
        else:
            updated := option... {
                cliOptionValuePresent: true
                cliOptionValueText: "1"
            }
            state.cliOptions = replaceItem(state.cliOptions, optionIndex, updated)
        index += 1
    return CliParseOutcome::Parsed

@[!pub]
fn cliErrorText(problem: CliError) -> string:
    return match problem:
        | CliError::UnknownOption(<cliErrorOptionText: optionText>) => "unknown flag: " + optionText
        | CliError::MissingOptionValue(<cliErrorOptionText: optionText>) => "flag " + optionText + " requires a value"

// ── queries ──

@[!pub]
fn cliCommandName(state: &CliState) -> string?:
    if strlen(state.cliMatchedCommand) == 0:
        return none
    return state.cliMatchedCommand

@[!pub]
fn cliHas(state: &CliState, name: string) -> bool:
    index := cliFindOption(state.cliOptions, name)
    if index < 0:
        return false
    return state.cliOptions[index].cliOptionValuePresent

@[!pub]
fn cliOptionValue(state: &CliState, name: string) -> string?:
    index := cliFindOption(state.cliOptions, name)
    if index < 0:
        return none
    option := state.cliOptions[index]
    if option.cliOptionValuePresent == false:
        return none
    return option.cliOptionValueText

@[!pub]
fn cliArgument(state: &CliState, index: int) -> string?:
    if index < 0 || index >= sequenceCount(state.cliArguments):
        return none
    return state.cliArguments[index]

@[!pub]
fn cliArgumentCount(state: &CliState) -> int:
    return sequenceCount(state.cliArguments)

@[!pub]
fn cliProgramName(state: &CliState) -> string:
    return state.cliProgramName

// ── help ──

@[!pub]
fn cliPrintOptions(state: &CliState, debugOnly: bool):
    print(cliOptionsText(state, debugOnly))

@[!pub]
fn cliHelp(state: &CliState):
    print(cliHelpText(state))
