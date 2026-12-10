// === toml/toml_number.cr ===
// TOML integers: decimal, hexadecimal (0x), octal (0o) and binary (0b).
//
// Three rules make a number invalid, and each of them is a real mistake rather than a stylistic one:
//
//   separators   `_` may only sit between two digits, so `1_000` is valid and `_1`, `1_`, `1__0` are not
//   leading zero a decimal integer has no leading zero: `0` is a number, `007` is a mistake, and accepting it would
//                silently change a value someone meant to be text
//   sign         `+` and `-` belong to decimal numbers only: `-0x1` has no defined value in the format
//
// A number must also end at a position where a value may end — whitespace, a newline, a comma, a closing bracket or
// brace, a comment, or the end of the document. `123abc` is not the number 123 followed by a key.

import byteOps
import fmt
import toml_error
import toml_scan

// The base a number is written in.
enum TomlRadix:
    | Binary
    | Octal
    | Decimal
    | Hexadecimal

// The byte that starts a radix prefix. Named because the literal `48` in a comparison reads as no digit at all.
TOML_ZERO_DIGIT : int = 48

// What one byte of a number is.
enum TomlNumberByte:
    | Digit(<value: int>)
    | Separator
    | Other

// The result of looking for a radix prefix.
enum TomlPrefixScan:
    | Prefixed(<radix: TomlRadix, next: TomlCursor>)
    | Plain(<next: TomlCursor>)

fn tomlRadixBase(radix: TomlRadix) -> int:
    return match radix:
        | TomlRadix::Binary => 2
        | TomlRadix::Octal => 8
        | TomlRadix::Decimal => 10
        | TomlRadix::Hexadecimal => 16

// A `0x`/`0o`/`0b` prefix at the cursor. The prefix is two bytes: a zero and the base letter.
fn tomlScanPrefix(cursor: TomlCursor, source: string) -> TomlPrefixScan:
    if tomlKindAt(&cursor, source) != TomlCharKind::Other:
        return TomlPrefixScan::Plain(<next: cursor>)
    if textByteAt(source, cursor.index) != TOML_ZERO_DIGIT:
        return TomlPrefixScan::Plain(<next: cursor>)
    if tomlKindAtOffset(&cursor, source, 1) != TomlCharKind::Other:
        return TomlPrefixScan::Plain(<next: cursor>)
    return match tomlPrefixLetter(textByteAt(source, cursor.index + 1)):
        | none => TomlPrefixScan::Plain(<next: cursor>)
        | radix => TomlPrefixScan::Prefixed(<radix: radix, next: tomlAdvanceBy(cursor, source, 2)>)

// The base a prefix letter names: `b`, `o`, `x`. This is the only place that knows those letters.
fn tomlPrefixLetter(value: int) -> TomlRadix?:
    return match value:
        | 98 => TomlRadix::Binary
        | 111 => TomlRadix::Octal
        | 120 => TomlRadix::Hexadecimal
        | _ => none

// One byte of a number: a separator, a digit of the radix, or something that ends it.
//
// The lexical kind decides the separator, so the underscore is never written as its byte value here.
fn tomlNumberByte(kind: TomlCharKind, value: int, radix: TomlRadix) -> TomlNumberByte:
    if kind == TomlCharKind::Underscore:
        return TomlNumberByte::Separator
    return match tomlDigitInRadix(value, radix):
        | none => TomlNumberByte::Other
        | found => TomlNumberByte::Digit(<value: found>)

// The value of a digit in a radix, or `none`. Ranges are range patterns, so the accepted set is one expression per
// class rather than a chain of comparisons.
fn tomlDigitInRadix(value: int, radix: TomlRadix) -> int?:
    return match tomlDecimalDigit(value):
        | none =>
            match radix:
                | TomlRadix::Hexadecimal =>
                    match tomlHexLetterDigit(value):
                        | none => none
                        | found => found
                | _ => none
        | found =>
            if found < tomlRadixBase(radix) => found else => none

fn tomlDecimalDigit(value: int) -> int?:
    return match value:
        | 48..=57 => value - 48
        | _ => none

fn tomlHexLetterDigit(value: int) -> int?:
    return match value:
        | 65..=70 => value - 55
        | 97..=102 => value - 87
        | _ => none

// Parse an integer. The cursor is at the first byte of the number.
@[!pub]
fn tomlInteger(cursor: TomlCursor, source: string) -> <value: int, next: TomlCursor>:
    next: TomlCursor, mut = cursor
    signed: bool, mut = false
    negative: bool, mut = false
    match tomlKindAt(&next, source):
        | TomlCharKind::Plus =>
            signed = true
            next = tomlAdvance(next, source)
        | TomlCharKind::Minus =>
            signed = true
            negative = true
            next = tomlAdvance(next, source)
        | _ =>
            next = next

    radix: TomlRadix, mut = TomlRadix::Decimal
    match tomlScanPrefix(next, source):
        | TomlPrefixScan::Prefixed(<radix: prefixed, next: afterPrefix>) =>
            if signed:
                return Err tomlError(TomlErrorKind::InvalidNumber, &cursor)
            radix = prefixed
            next = afterPrefix
        | TomlPrefixScan::Plain(<next: unchanged>) =>
            next = unchanged

    value: int, mut = 0
    digits: int, mut = 0
    previousWasDigit: bool, mut = false
    base := tomlRadixBase(radix)
    length := strlen(source)
    while next.index < length:
        current := textByteAt(source, next.index)
        match tomlNumberByte(tomlCharKind(current), current, radix):
            | TomlNumberByte::Other =>
                return finishTomlInteger(source, cursor, next, negative, value, digits, previousWasDigit, radix)
            | TomlNumberByte::Separator =>
                if previousWasDigit == false:
                    return Err tomlError(TomlErrorKind::InvalidNumber, &next)
                previousWasDigit = false
                next = tomlAdvance(next, source)
            | TomlNumberByte::Digit(<value: digit>) =>
                if digits == 1 && value == 0 && radix == TomlRadix::Decimal:
                    return Err tomlError(TomlErrorKind::InvalidNumber, &next)
                value = value * base + digit
                digits += 1
                previousWasDigit = true
                next = tomlAdvance(next, source)
    return finishTomlInteger(source, cursor, next, negative, value, digits, previousWasDigit, radix)

// Validate what scanning left behind and build the result.
//
// `digits == 0` means no digit was read at all (`+`, `0x`, a bare sign). The last byte being a separator and the byte
// after the number not being a value terminator are the other two ways a number can be malformed.
fn finishTomlInteger(source: string, start: TomlCursor, cursor: TomlCursor, negative: bool, value: int, digits: int, previousWasDigit: bool, radix: TomlRadix) -> <value: int, next: TomlCursor>:
    if digits == 0:
        return Err tomlError(TomlErrorKind::InvalidNumber, &start)
    if previousWasDigit == false:
        return Err tomlError(TomlErrorKind::InvalidNumber, &cursor)
    if tomlEndsValue(&cursor, source) == false:
        return Err tomlError(TomlErrorKind::InvalidNumber, &cursor)
    return match negative:
        | true => <value: 0 - value, next: cursor>
        | false => <value: value, next: cursor>

// Whether a value may end at the cursor: whitespace, a newline, a separator inside an array or inline table, a
// comment, or the end of the document. Anything else means the number ran into a byte that belongs to another token.
fn tomlEndsValue(cursor: &TomlCursor, source: string) -> bool:
    return match tomlKindAt(cursor, source):
        | TomlCharKind::End => true
        | TomlCharKind::Space => true
        | TomlCharKind::Tab => true
        | TomlCharKind::Newline => true
        | TomlCharKind::CarriageReturn => true
        | TomlCharKind::Comma => true
        | TomlCharKind::CloseBracket => true
        | TomlCharKind::CloseBrace => true
        | TomlCharKind::Hash => true
        | _ => false

// ── Floats and booleans ──

// A run of decimal digits with separators: how many digits, and where it ended.
enum TomlDecimalRun:
    | Run(<count: int, next: TomlCursor>)

// The result of looking for an exponent.
enum TomlExponentScan:
    | Found(<next: TomlCursor>)
    | Absent(<next: TomlCursor>)

// A special float: `inf` or `nan`, with the cursor after it.
enum TomlSpecialFloat:
    | Special(<next: TomlCursor>)
    | NotSpecial(<next: TomlCursor>)

// A run of decimal digits with `_` allowed between digits. Stops at the first byte that is neither a digit nor a
// separator; the caller decides what may follow.
//
// `none` means the run was malformed: empty, ending in a separator, or with two separators in a row. The last case is
// why this returns an option instead of a count — `1__0` would otherwise scan as "two digits" and lose the mistake.
fn tomlDecimalRun(cursor: TomlCursor, source: string) -> TomlDecimalRun?:
    next: TomlCursor, mut = cursor
    count: int, mut = 0
    previousWasDigit: bool, mut = false
    length := strlen(source)
    while next.index < length:
        current := textByteAt(source, next.index)
        match tomlCharKind(current):
            | TomlCharKind::Underscore =>
                if previousWasDigit == false:
                    return none
                previousWasDigit = false
                next = tomlAdvance(next, source)
            | _ =>
                match tomlDecimalDigit(current):
                    | none =>
                        return finishTomlDecimalRun(count, previousWasDigit, next)
                    | found =>
                        count += 1
                        previousWasDigit = true
                        next = tomlAdvance(next, source)
    return finishTomlDecimalRun(count, previousWasDigit, next)

fn finishTomlDecimalRun(count: int, previousWasDigit: bool, cursor: TomlCursor) -> TomlDecimalRun?:
    if count == 0:
        return none
    if previousWasDigit == false:
        return none
    return TomlDecimalRun::Run(<count: count, next: cursor>)

// A float. Its value is kept as the literal text: TOML floats are IEEE binary64 with `inf` and `nan`, and the language's
// exact numeric type cannot represent those. A consumer that wants a number decides how to read the text.
//
// Accepted shapes: a decimal integer part, then either a fraction or an exponent (or both); `inf` and `nan` with an
// optional sign. Rejected: a leading dot, a trailing dot, an empty exponent, a leading zero in the integer part, and a
// float that runs into another token.
@[!pub]
fn tomlFloat(cursor: TomlCursor, source: string) -> <value: string, next: TomlCursor>:
    next: TomlCursor, mut = cursor
    match tomlKindAt(&next, source):
        | TomlCharKind::Plus =>
            next = tomlAdvance(next, source)
        | TomlCharKind::Minus =>
            next = tomlAdvance(next, source)
        | _ =>
            next = next

    match tomlSpecialFloat(next, source):
        | TomlSpecialFloat::Special(<next: afterSpecial>) =>
            return <value: substr(source, cursor.index, afterSpecial.index - cursor.index), next: afterSpecial>
        | TomlSpecialFloat::NotSpecial(<next: unchanged>) =>
            next = unchanged

    match tomlDecimalRun(next, source):
        | none =>
            return Err tomlError(TomlErrorKind::InvalidNumber, &next)
        | TomlDecimalRun::Run(<count: intDigits, next: afterInteger>) =>
            if intDigits > 1 && textByteAt(source, next.index) == TOML_ZERO_DIGIT:
                return Err tomlError(TomlErrorKind::InvalidNumber, &next)
            next = afterInteger

    hasFraction: bool, mut = false
    hasExponent: bool, mut = false
    if tomlKindAt(&next, source) == TomlCharKind::Dot:
        match tomlDecimalRun(tomlAdvance(next, source), source):
            | none =>
                return Err tomlError(TomlErrorKind::InvalidNumber, &next)
            | TomlDecimalRun::Run(<count: _, next: afterFraction>) =>
                hasFraction = true
                next = afterFraction
    match tomlExponent(next, source):
        | TomlExponentScan::Absent(<next: unchanged>) =>
            next = unchanged
        | TomlExponentScan::Found(<next: afterExponent>) =>
            hasExponent = true
            next = afterExponent

    if hasFraction == false && hasExponent == false:
        return Err tomlError(TomlErrorKind::InvalidNumber, &cursor)
    if tomlEndsValue(&next, source) == false:
        return Err tomlError(TomlErrorKind::InvalidNumber, &next)
    return <value: substr(source, cursor.index, next.index - cursor.index), next>

// The exponent part: `e` or `E`, an optional sign, then digits with separators. `none` when the cursor is not at an
// exponent letter, or when what follows cannot be an exponent.
fn tomlExponent(cursor: TomlCursor, source: string) -> TomlExponentScan:
    if tomlIsExponentLetter(tomlKindAt(&cursor, source), tomlByteAt(source, cursor)) == false:
        return TomlExponentScan::Absent(<next: cursor>)
    next := tomlAdvance(cursor, source)
    match tomlKindAt(&next, source):
        | TomlCharKind::Plus =>
            next = tomlAdvance(next, source)
        | TomlCharKind::Minus =>
            next = tomlAdvance(next, source)
        | _ =>
            next = next
    return match tomlDecimalRun(next, source):
        | none => TomlExponentScan::Absent(<next: cursor>)
        | TomlDecimalRun::Run(<count: _, next: after>) => TomlExponentScan::Found(<next: after>)

// `e` or `E`. Written as a classifier so the letter is not compared by byte value at the call site.
fn tomlIsExponentLetter(kind: TomlCharKind, value: int) -> bool:
    if kind != TomlCharKind::Other:
        return false
    return value == 101 || value == 69

// The byte at a cursor, or a value that no comparison accepts when the cursor is past the end. Used only where the
// caller already knows the position is valid; `tomlKindAt` remains the total form.
fn tomlByteAt(source: string, cursor: TomlCursor) -> int:
    if cursor.index >= strlen(source):
        return 0
    return textByteAt(source, cursor.index)

// `inf` or `nan`, after an optional sign. The letters are matched whole, so `in` or `na` are not prefixes of a number.
fn tomlSpecialFloat(cursor: TomlCursor, source: string) -> TomlSpecialFloat:
    if tomlMatchesText(cursor, source, "inf"):
        return TomlSpecialFloat::Special(<next: tomlAdvanceBy(cursor, source, 3)>)
    if tomlMatchesText(cursor, source, "nan"):
        return TomlSpecialFloat::Special(<next: tomlAdvanceBy(cursor, source, 3)>)
    return TomlSpecialFloat::NotSpecial(<next: cursor>)

fn tomlMatchesText(cursor: TomlCursor, source: string, expected: string) -> bool:
    length := strlen(expected)
    if cursor.index + length > strlen(source):
        return false
    return streq(substr(source, cursor.index, length), expected) != 0

// `true` or `false`. The token must be followed by a value terminator, so `truex` is not the boolean `true`.
@[!pub]
fn tomlBoolean(cursor: TomlCursor, source: string) -> <value: bool, next: TomlCursor>:
    if tomlMatchesText(cursor, source, "true"):
        after := tomlAdvanceBy(cursor, source, 4)
        if tomlEndsValue(&after, source) == false:
            return Err tomlError(TomlErrorKind::UnexpectedCharacter, &after)
        return <value: true, next: after>
    if tomlMatchesText(cursor, source, "false"):
        after := tomlAdvanceBy(cursor, source, 5)
        if tomlEndsValue(&after, source) == false:
            return Err tomlError(TomlErrorKind::UnexpectedCharacter, &after)
        return <value: false, next: after>
    return Err tomlError(TomlErrorKind::ExpectedValue, &cursor)
