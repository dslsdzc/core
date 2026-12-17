// === cli/cliLookup.cr ===
// Option spelling and lookup helpers for the CLI parser.

import cliTypes
import fmt

@[!pub]
fn cliFindOption(options: [CliOption], name: string) -> int:
    index: int, mut = 0
    for option in options:
        if strlen(option.cliOptionLongName) > 0 && strcmp(option.cliOptionLongName, name) == 0:
            return index
        if strlen(option.cliOptionShortName) > 0 && strcmp(option.cliOptionShortName, name) == 0:
            return index
        index += 1
    return -1

@[!pub]
fn cliIsOptionText(text: string) -> bool:
    length := strlen(text)
    if length < 2:
        return false
    return strcmp(substr(text, 0, 1), "-") == 0

@[!pub]
fn cliOptionNameOf(optionText: string) -> string:
    length := strlen(optionText)
    if length == 0:
        return ""
    start: int, mut = 0
    if strcmp(substr(optionText, 0, 1), "-") == 0:
        start = 1
        if length > 1 && strcmp(substr(optionText, 1, 1), "-") == 0:
            start = 2
    return substr(optionText, start, length - start)
