// === toml/toml_parse_value.cr ===
// Values: dispatch, arrays, keys and inline tables.
//
// The dispatcher looks at one byte and follows the kind. That is enough because TOML values start with distinct
// characters: a quote, an apostrophe, `[`, `{`, a sign or a digit, or the letter of `true`/`false`/`inf`/`nan`.
//
// Arrays and inline tables differ in what they allow between elements, and the difference is the reason both exist:
//
//   array          elements may be separated by newlines and comments, and a trailing comma is allowed
//   inline table   one line, no comments inside, no trailing comma
//
// Both are enforced here by which trivia function is used: `tomlSkipBlank` for arrays, `tomlSkipTrivia` for inline
// tables. A newline inside an inline table therefore surfaces as a missing separator rather than being silently eaten.

import fmt
import toml_datetime
import toml_error
import toml_number
import toml_scan
import toml_string
import toml_value

// One value, with the cursor after it.
@[!pub]
fn tomlValue(cursor: TomlCursor, source: string) -> <value: TomlValue, next: TomlCursor>:
    return match tomlKindAt(&cursor, source):
        | TomlCharKind::Quote => tomlTextValue(cursor, source)
        | TomlCharKind::Apostrophe => tomlLiteralTextValue(cursor, source)
        | TomlCharKind::OpenBracket => tomlArrayValue(cursor, source)
        | TomlCharKind::OpenBrace => tomlInlineTableValue(cursor, source)
        | TomlCharKind::Plus => tomlNumberValue(cursor, source)
        | TomlCharKind::Minus => tomlNumberValue(cursor, source)
        | _ => tomlBareValue(cursor, source)

// A string value: three quotes mean the multiline form.
fn tomlTextValue(cursor: TomlCursor, source: string) -> <value: TomlValue, next: TomlCursor>:
    if tomlQuoteRun(cursor, source, TomlCharKind::Quote) >= 3:
        parsed := tomlMultilineBasicString(cursor, source)
        return <value: TomlValue::Text(<text: parsed.value>), next: parsed.next>
    parsed := tomlBasicString(cursor, source)
    return <value: TomlValue::Text(<text: parsed.value>), next: parsed.next>

fn tomlLiteralTextValue(cursor: TomlCursor, source: string) -> <value: TomlValue, next: TomlCursor>:
    if tomlQuoteRun(cursor, source, TomlCharKind::Apostrophe) >= 3:
        parsed := tomlMultilineLiteralString(cursor, source)
        return <value: TomlValue::Text(<text: parsed.value>), next: parsed.next>
    parsed := tomlLiteralString(cursor, source)
    return <value: TomlValue::Text(<text: parsed.value>), next: parsed.next>

// A number: float when the lookahead finds a fraction or an exponent, integer otherwise. The lookahead exists so the
// choice is made before either parser commits; trying one and recovering from its error would make an invalid number
// report whichever parser failed second.
fn tomlNumberValue(cursor: TomlCursor, source: string) -> <value: TomlValue, next: TomlCursor>:
    if tomlFloatAhead(cursor, source):
        parsed := tomlFloat(cursor, source)
        return <value: TomlValue::Float(<text: parsed.value>), next: parsed.next>
    parsed := tomlInteger(cursor, source)
    return <value: TomlValue::Integer(<value: parsed.value>), next: parsed.next>

// Whether the number at the cursor is a float: it is `inf`/`nan`, or its digits are interrupted by a fraction point or an
// exponent letter before the number ends.
//
// This is lookahead only; it never validates. Validation belongs to the parser that is then chosen, so an invalid float
// reports the float parser's error instead of whichever parser happened to fail first.
fn tomlFloatAhead(cursor: TomlCursor, source: string) -> bool:
    next: TomlCursor, mut = cursor
    match tomlKindAt(&next, source):
        | TomlCharKind::Plus =>
            next = tomlAdvance(next, source)
        | TomlCharKind::Minus =>
            next = tomlAdvance(next, source)
        | _ =>
            next = next
    match tomlSpecialFloat(next, source):
        | TomlSpecialFloat::Special(<next: _>) =>
            return true
        | TomlSpecialFloat::NotSpecial(<next: unchanged>) =>
            next = unchanged
    length := strlen(source)
    while next.index < length:
        current := textByteAt(source, next.index)
        match tomlCharKind(current):
            | TomlCharKind::Dot =>
                return true
            | TomlCharKind::Underscore =>
                next = tomlAdvance(next, source)
            | TomlCharKind::Other =>
                match tomlDecimalDigit(current):
                    | none =>
                        return tomlIsExponentLetter(TomlCharKind::Other, current)
                    | found =>
                        next = tomlAdvance(next, source)
            | _ =>
                return false
    return false

// Values that start with a digit or a letter. A date/time is checked first: it starts with digits, and reading
// `1979-05-27` as the integer 1979 followed by stray text would be a worse answer than a date-time error.
fn tomlBareValue(cursor: TomlCursor, source: string) -> <value: TomlValue, next: TomlCursor>:
    if tomlLooksLikeDateTime(cursor, source):
        parsed := tomlDateTime(cursor, source)
        return <value: parsed.value, next: parsed.next>
    if tomlMatchesText(cursor, source, "true") || tomlMatchesText(cursor, source, "false"):
        parsed := tomlBoolean(cursor, source)
        return <value: TomlValue::Boolean(<value: parsed.value>), next: parsed.next>
    match tomlSpecialFloat(cursor, source):
        | TomlSpecialFloat::Special(<next: afterSpecial>) =>
            return <value: TomlValue::Float(<text: substr(source, cursor.index, afterSpecial.index - cursor.index)>), next: afterSpecial>
        | TomlSpecialFloat::NotSpecial(<next: _>) =>
            return tomlNumberValue(cursor, source)

// An array. Closing `]` may follow the opening one directly, a trailing comma is allowed, and elements may be separated
// by newlines and comments.
fn tomlArrayValue(cursor: TomlCursor, source: string) -> <value: TomlValue, next: TomlCursor>:
    items: [TomlValue], mut = []
    next: TomlCursor, mut = tomlSkipBlank(tomlAdvance(cursor, source), source)
    closed: bool, mut = false
    while closed == false:
        match tomlKindAt(&next, source):
            | TomlCharKind::End =>
                return Err tomlError(TomlErrorKind::UnclosedArray, &cursor)
            | TomlCharKind::CloseBracket =>
                closed = true
            | _ =>
                parsed := tomlValue(next, source)
                items = [...items, parsed.value]
                next = tomlSkipBlank(parsed.next, source)
                match tomlKindAt(&next, source):
                    | TomlCharKind::Comma =>
                        next = tomlSkipBlank(tomlAdvance(next, source), source)
                    | TomlCharKind::CloseBracket =>
                        closed = true
                    | TomlCharKind::End =>
                        return Err tomlError(TomlErrorKind::UnclosedArray, &cursor)
                    | _ =>
                        return Err tomlError(TomlErrorKind::MissingSeparator, &next)
    return <value: TomlValue::Array(<items>), next: tomlAdvance(next, source)>

// A key: bare, or one of the two single-line quoted forms. A multiline string cannot be a key.
@[!pub]
fn tomlKey(cursor: TomlCursor, source: string) -> <key: string, next: TomlCursor>:
    match tomlKindAt(&cursor, source):
        | TomlCharKind::Quote =>
            parsed := tomlBasicString(cursor, source)
            return <key: parsed.value, next: parsed.next>
        | TomlCharKind::Apostrophe =>
            parsed := tomlLiteralString(cursor, source)
            return <key: parsed.value, next: parsed.next>
        | _ =>
            parsed := tomlBareKey(cursor, source)
            if strlen(parsed.key) == 0:
                return Err tomlError(TomlErrorKind::ExpectedValue, &cursor)
            return <key: parsed.key, next: parsed.next>

// An inline table: one line, entries separated by commas, no trailing comma, no duplicate key.
fn tomlInlineTableValue(cursor: TomlCursor, source: string) -> <value: TomlValue, next: TomlCursor>:
    entries: [TomlEntry], mut = []
    next: TomlCursor, mut = tomlSkipTrivia(tomlAdvance(cursor, source), source)
    if tomlKindAt(&next, source) == TomlCharKind::CloseBrace:
        return <value: TomlValue::Table(<entries>), next: tomlAdvance(next, source)>
    closed: bool, mut = false
    while closed == false:
        key := tomlKey(next, source)
        afterKey := tomlSkipTrivia(key.next, source)
        if tomlKindAt(&afterKey, source) != TomlCharKind::Equal:
            return Err tomlError(TomlErrorKind::MissingSeparator, &afterKey)
        afterEqual := tomlSkipTrivia(tomlAdvance(afterKey, source), source)
        parsed := tomlValue(afterEqual, source)
        if tomlFindEntry(entries, key.key) != none:
            return Err tomlError(TomlErrorKind::DuplicateKey, &next)
        entries = [...entries, <key: key.key, value: parsed.value>]
        next = tomlSkipTrivia(parsed.next, source)
        match tomlKindAt(&next, source):
            | TomlCharKind::CloseBrace =>
                closed = true
            | TomlCharKind::Comma =>
                next = tomlSkipTrivia(tomlAdvance(next, source), source)
                if tomlKindAt(&next, source) == TomlCharKind::CloseBrace:
                    return Err tomlError(TomlErrorKind::MissingSeparator, &next)
            | TomlCharKind::End =>
                return Err tomlError(TomlErrorKind::UnclosedTable, &cursor)
            | _ =>
                return Err tomlError(TomlErrorKind::MissingSeparator, &next)
    return <value: TomlValue::Table(<entries>), next: tomlAdvance(next, source)>
