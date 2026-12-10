// === toml/toml_report.cr ===
// Turning a parse failure into text.
//
// The error itself carries a kind and a position, not a sentence: what happened and where. Wording belongs to whoever
// reports it, which is why this is a separate file and why the kind is a closed enum — a caller can branch on the kind,
// and a human gets a line and a column instead of "parse error".

import fmt
import toml_error

// A stable name for a kind. The names are part of the diagnostic vocabulary: changing one changes what tooling sees.
@[!pub]
fn tomlErrorKindName(kind: TomlErrorKind) -> string:
    return match kind:
        | TomlErrorKind::UnexpectedCharacter => "unexpected character"
        | TomlErrorKind::UnterminatedString => "unterminated string"
        | TomlErrorKind::InvalidEscape => "invalid escape"
        | TomlErrorKind::InvalidNumber => "invalid number"
        | TomlErrorKind::InvalidDateTime => "invalid date or time"
        | TomlErrorKind::DuplicateKey => "duplicate key"
        | TomlErrorKind::UnclosedTable => "unclosed table header"
        | TomlErrorKind::UnclosedArray => "unclosed array"
        | TomlErrorKind::ExpectedValue => "expected a value"
        | TomlErrorKind::MissingSeparator => "missing separator"
        | TomlErrorKind::NestingTooDeep => "nesting too deep"
        | TomlErrorKind::TrailingContent => "trailing content"

// One line of text: what failed and where, one-based like every editor.
@[!pub]
fn tomlErrorText(error: &TomlError) -> string:
    return tomlErrorKindName(error.kind) + " at line " + intStr(error.position.line) + ", column " + intStr(error.position.column)
