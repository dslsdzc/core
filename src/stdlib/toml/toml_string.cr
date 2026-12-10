// === toml/toml_string.cr ===
// TOML strings: basic ("…", with escapes) and literal ('…', without).
//
// A string is built through a `TextBuilder`, not by repeated concatenation: a document may contain long strings, and
// `s = s + piece` copies the whole prefix for every piece. The builder is the construction form the standard library
// already offers, so this file does not invent its own buffer.
//
// Escapes are a closed set: `\b \t \n \f \r \" \\ \uXXXX \UXXXXXXXX`. Anything else is `InvalidEscape`, and that is a
// decision, not a convenience: TOML deliberately has no "pass the character through" rule, because a silently accepted
// unknown escape would make two differently written documents parse the same.
//
// Dispatch is on lexical kinds, never on byte values: an escape is matched as `TomlEscapeCode::Newline`, a quote as
// `TomlCharKind::Quote`. The code points live in the two mapping functions at the bottom of this file and nowhere else.

import byteOps
import fmt
import text
import toml_error
import toml_scan

// What an escape denotes, once its letter is classified.
enum TomlEscapeCode:
    | Backspace
    | Tab
    | Newline
    | FormFeed
    | CarriageReturn
    | Quote
    | Backslash
    | UnicodeShort
    | UnicodeLong

// One decoded escape: the text it denotes and the cursor after it, or the error that stopped it.
enum TomlEscapeResult:
    | Piece(<text: string, next: TomlCursor>)
    | Error(<error: TomlError>)

// One run of hex digits.
enum TomlHexResult:
    | Digits(<value: int, next: TomlCursor>)
    | Error(<error: TomlError>)

// The control characters an escape can denote, named rather than written as numbers at the use site.
TOML_BACKSPACE : int = 8
TOML_TAB : int = 9
TOML_NEWLINE : int = 10
TOML_FORM_FEED : int = 12
TOML_CARRIAGE_RETURN : int = 13
TOML_QUOTE : int = 34
TOML_BACKSLASH : int = 92

// The error at a cursor. The cursor's line and column are already one-based.
@[!pub]
fn tomlError(kind: TomlErrorKind, cursor: &TomlCursor) -> TomlError:
    return <kind, position: <line: cursor.line, column: cursor.column>>

// A basic string. `cursor` points at the opening quote; the result's cursor is after the closing quote.
//
// A control byte other than tab is rejected: TOML allows no raw control character in a string, and letting one through
// would produce a value that no writer can round-trip.
@[!pub]
fn tomlBasicString(cursor: TomlCursor, source: string) -> <value: string, next: TomlCursor>:
    builder: ChunkedTextBuilder, mut = newChunkedTextBuilder()
    next: TomlCursor, mut = tomlAdvance(cursor, source)
    length := strlen(source)
    while next.index < length:
        current := textByteAt(source, next.index)
        kind := tomlCharKind(current)
        match kind:
            | TomlCharKind::Quote =>
                return <value: builder.finish(), next: tomlAdvance(next, source)>
            | TomlCharKind::Backslash =>
                match decodeTomlEscape(tomlAdvance(next, source), source):
                    | TomlEscapeResult::Piece(<text: piece, next: after>) =>
                        builder.appendText(piece)
                        next = after
                    | TomlEscapeResult::Error(<error: problem>) =>
                        return Err problem
            | _ =>
                if tomlIsForbiddenControl(current):
                    return Err tomlError(TomlErrorKind::UnexpectedCharacter, &next)
                builder.appendText(chr(current))
                next = tomlAdvance(next, source)
    return Err tomlError(TomlErrorKind::UnterminatedString, &cursor)

// A literal string: every byte up to the closing quote is content, including backslashes.
@[!pub]
fn tomlLiteralString(cursor: TomlCursor, source: string) -> <value: string, next: TomlCursor>:
    start := cursor.index + 1
    next: TomlCursor, mut = tomlAdvance(cursor, source)
    length := strlen(source)
    while next.index < length:
        current := textByteAt(source, next.index)
        match tomlCharKind(current):
            | TomlCharKind::Apostrophe =>
                return <value: substr(source, start, next.index - start), next: tomlAdvance(next, source)>
            | _ =>
                if tomlIsForbiddenControl(current):
                    return Err tomlError(TomlErrorKind::UnexpectedCharacter, &next)
                next = tomlAdvance(next, source)
    return Err tomlError(TomlErrorKind::UnterminatedString, &cursor)


// The escape letter's semantic kind. This is the only place byte values are
// turned into escape kinds; the decoder below matches on the kind.
fn tomlEscapeCode(value: int) -> TomlEscapeCode?:
    return match value:
        | 98 => TomlEscapeCode::Backspace
        | 116 => TomlEscapeCode::Tab
        | 110 => TomlEscapeCode::Newline
        | 102 => TomlEscapeCode::FormFeed
        | 114 => TomlEscapeCode::CarriageReturn
        | 34 => TomlEscapeCode::Quote
        | 92 => TomlEscapeCode::Backslash
        | 117 => TomlEscapeCode::UnicodeShort
        | 85 => TomlEscapeCode::UnicodeLong
        | _ => none

// One escape, with `cursor` just after the backslash.
fn decodeTomlEscape(cursor: TomlCursor, source: string) -> TomlEscapeResult:
    if cursor.index >= strlen(source):
        return TomlEscapeResult::Error(tomlError(TomlErrorKind::UnterminatedString, &cursor))
    after := tomlAdvance(cursor, source)
    return match tomlEscapeCode(textByteAt(source, cursor.index)):
        | none => TomlEscapeResult::Error(tomlError(TomlErrorKind::InvalidEscape, &cursor))
        | TomlEscapeCode::Backspace => TomlEscapeResult::Piece(<text: chr(TOML_BACKSPACE), next: after>)
        | TomlEscapeCode::Tab => TomlEscapeResult::Piece(<text: chr(TOML_TAB), next: after>)
        | TomlEscapeCode::Newline => TomlEscapeResult::Piece(<text: chr(TOML_NEWLINE), next: after>)
        | TomlEscapeCode::FormFeed => TomlEscapeResult::Piece(<text: chr(TOML_FORM_FEED), next: after>)
        | TomlEscapeCode::CarriageReturn => TomlEscapeResult::Piece(<text: chr(TOML_CARRIAGE_RETURN), next: after>)
        | TomlEscapeCode::Quote => TomlEscapeResult::Piece(<text: chr(TOML_QUOTE), next: after>)
        | TomlEscapeCode::Backslash => TomlEscapeResult::Piece(<text: chr(TOML_BACKSLASH), next: after>)
        | TomlEscapeCode::UnicodeShort => unicodeEscape(after, source, 4)
        | TomlEscapeCode::UnicodeLong => unicodeEscape(after, source, 8)

// `\uXXXX` (four digits) and `\UXXXXXXXX` (eight digits). The code point is encoded as UTF-8; a value that is not a
// scalar value (out of range, or a surrogate) is an invalid escape, because no string can contain it.
fn unicodeEscape(cursor: TomlCursor, source: string, digits: int) -> TomlEscapeResult:
    return match readHexDigits(cursor, source, digits):
        | TomlHexResult::Digits(<value: code, next: after>) =>
            match encodeUtf8(code):
                | none =>
                    return TomlEscapeResult::Error(tomlError(TomlErrorKind::InvalidEscape, &cursor))
                | piece =>
                    return TomlEscapeResult::Piece(<text: piece, next: after>)
        | TomlHexResult::Error(<error: problem>) =>
            return TomlEscapeResult::Error(problem)

fn readHexDigits(cursor: TomlCursor, source: string, digits: int) -> TomlHexResult:
    value: int, mut = 0
    next: TomlCursor, mut = cursor
    step: int, mut = 0
    length := strlen(source)
    while step < digits:
        if next.index >= length:
            return TomlHexResult::Error(tomlError(TomlErrorKind::UnterminatedString, &next))
        digit := tomlHexDigit(textByteAt(source, next.index))
        match digit:
            | none =>
                return TomlHexResult::Error(tomlError(TomlErrorKind::InvalidEscape, &next))
            | found =>
                value = value * 16 + found
                next = tomlAdvance(next, source)
                step += 1
    return TomlHexResult::Digits(<value: value, next: next>)

// One hex digit, or `none`. Ranges are written as range patterns so the accepted set is one expression.
fn tomlHexDigit(value: int) -> int?:
    return match value:
        | 48..=57 => value - 48
        | 65..=70 => value - 55
        | 97..=102 => value - 87
        | _ => none

// A control byte that TOML forbids inside a string. Tab is the one control character the format allows raw.
fn tomlIsForbiddenControl(value: int) -> bool:
    return match value:
        | 0..=8 => true
        | 10..=31 => true
        | 127 => true
        | _ => false

// UTF-8 text for a code point, or `none` when it is not a scalar value: below zero, above U+10FFFF, or in the surrogate
// range. Surrogates are excluded because a UTF-8 string cannot encode them.
//
// The bytes are joined with `+` rather than written into an allocated buffer: a string is built by concatenation, and how a
// concatenation allocates is the implementation's business, not this file's.
fn encodeUtf8(code: int) -> string?:
    if code < 0 || code > 1114111:
        return none
    if code >= 55296 && code <= 57343:
        return none
    if code < 128:
        return chr(code)
    if code < 2048:
        return chr(192 + code / 64) + chr(128 + code % 64)
    if code < 65536:
        return chr(224 + code / 4096) + chr(128 + code / 64 % 64) + chr(128 + code % 64)
    return chr(240 + code / 262144) + chr(128 + code / 4096 % 64) + chr(128 + code / 64 % 64) + chr(128 + code % 64)
// Count the run of `kind` characters at the cursor. Multiline strings start
// with three of them; the count also distinguishes an empty string from the
// opening run without inspecting raw bytes at the call site.
fn tomlQuoteRun(cursor: TomlCursor, source: string, kind: TomlCharKind) -> int:
    count: int, mut = 0
    next: TomlCursor, mut = cursor
    length := strlen(source)
    while next.index < length:
        if tomlCharKind(textByteAt(source, next.index)) != kind:
            break
        count += 1
        next = tomlAdvance(next, source)
    return count

// A multiline basic string. The opening and closing `"""` are delimiters, not
// content; a newline immediately after the opener is trimmed per TOML.
fn tomlMultilineBasicString(cursor: TomlCursor, source: string) -> <value: string, next: TomlCursor>:
    builder: ChunkedTextBuilder, mut = newChunkedTextBuilder()
    next: TomlCursor, mut = tomlAdvanceBy(cursor, source, 3)
    length := strlen(source)
    if next.index < length && tomlCharKind(textByteAt(source, next.index)) == TomlCharKind::Newline:
        next = tomlAdvance(next, source)
    while next.index < length:
        current := textByteAt(source, next.index)
        kind := tomlCharKind(current)
        match kind:
            | TomlCharKind::Quote =>
                if tomlQuoteRun(next, source, TomlCharKind::Quote) >= 3:
                    return <value: builder.finish(), next: tomlAdvanceBy(next, source, 3)>
                builder.appendText(chr(current))
                next = tomlAdvance(next, source)
            | TomlCharKind::Backslash =>
                match decodeTomlEscape(tomlAdvance(next, source), source):
                    | TomlEscapeResult::Piece(<text: piece, next: after>) =>
                        builder.appendText(piece)
                        next = after
                    | TomlEscapeResult::Error(<error: problem>) =>
                        return Err problem
            | TomlCharKind::Newline =>
                builder.appendText("\n")
                next = tomlAdvance(next, source)
            | _ =>
                if tomlIsForbiddenControl(current):
                    return Err tomlError(TomlErrorKind::UnexpectedCharacter, &next)
                builder.appendText(chr(current))
                next = tomlAdvance(next, source)
    return Err tomlError(TomlErrorKind::UnterminatedString, &cursor)

// A multiline literal string: every byte is content, including backslashes.
fn tomlMultilineLiteralString(cursor: TomlCursor, source: string) -> <value: string, next: TomlCursor>:
    builder: ChunkedTextBuilder, mut = newChunkedTextBuilder()
    next: TomlCursor, mut = tomlAdvanceBy(cursor, source, 3)
    length := strlen(source)
    if next.index < length && tomlCharKind(textByteAt(source, next.index)) == TomlCharKind::Newline:
        next = tomlAdvance(next, source)
    while next.index < length:
        current := textByteAt(source, next.index)
        kind := tomlCharKind(current)
        match kind:
            | TomlCharKind::Apostrophe =>
                if tomlQuoteRun(next, source, TomlCharKind::Apostrophe) >= 3:
                    return <value: builder.finish(), next: tomlAdvanceBy(next, source, 3)>
                builder.appendText(chr(current))
                next = tomlAdvance(next, source)
            | TomlCharKind::Newline =>
                builder.appendText("\n")
                next = tomlAdvance(next, source)
            | _ =>
                if tomlIsForbiddenControl(current):
                    return Err tomlError(TomlErrorKind::UnexpectedCharacter, &next)
                builder.appendText(chr(current))
                next = tomlAdvance(next, source)
    return Err tomlError(TomlErrorKind::UnterminatedString, &cursor)
