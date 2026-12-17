// === cli/cliTypes.cr ===
// CLI argument model and parse-state shapes.
//
// The public entry point is src/stdlib/cli.cr. Registration fills a CliState,
// parsing fills its invocation fields, and the public queries expose optional
// values instead of sentinels.

type CliCommand = <
    cliCommandName: string
    cliCommandDescription: string
>

type CliOption = <
    cliOptionLongName: string
    cliOptionShortName: string
    cliOptionDescription: string
    cliOptionRequiresValue: bool
    cliOptionDebugOnly: bool
    cliOptionValuePresent: bool
    cliOptionValueText: string
>

type CliState = <
    cliProgramName: string
    cliProgramDescription: string
    cliCommands: [CliCommand]
    cliOptions: [CliOption]
    cliArguments: [string]
    cliMatchedCommand: string
>
