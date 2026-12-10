// === toml/toml_error.cr ===
// Why a TOML document did not parse.
//
// The kinds are a closed set on purpose: a caller that wants to react to a malformed configuration needs to know
// whether the document is truncated, has a bad escape, or repeats a key, and "parse error" is not an answer. The
// human-readable detail (which character, which key) is carried by the position plus the kind, not by a formatted
// message, so nothing here decides wording.

// A position in the document, one-based, counting bytes from the start of the line.
type TomlPosition = <
    line: int
    column: int
>

enum TomlErrorKind:
    | UnexpectedCharacter
    | UnterminatedString
    | InvalidEscape
    | InvalidNumber
    | InvalidDateTime
    | DuplicateKey
    | UnclosedTable
    | UnclosedArray
    | ExpectedValue
    | MissingSeparator
    | NestingTooDeep
    | TrailingContent

type TomlError = <
    kind: TomlErrorKind
    position: TomlPosition
>
