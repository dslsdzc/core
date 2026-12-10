// === toml/toml_scan.cr ===
// The lexical layer of TOML: a cursor, trivia, and bare keys.
//
// The parser walks a document with a cursor instead of an index because a diagnostic needs a line and a column, and
// computing them from an index means rescanning the document for every error. The cursor advances one byte at a time
// and carries the position, so every later stage reports where it stopped without doing arithmetic on newlines.
//
// Trivia is two separate operations on purpose:
//
//   inline trivia   spaces, tabs and a comment — stops before the newline, because a newline ends a key/value pair
//   blank lines     the above plus newlines — used between statements, where a blank line is legal
//
// Merging them would let a value swallow the newline that terminates it, which is exactly the mistake TOML's
// line-oriented grammar punishes.

import byteOps
import fmt

// The lexical classes of the bytes TOML grammar cares about.
//
// Dispatch is on this kind, never on a numeric byte value: `current == 34` says nothing at the call site, while
// `TomlCharKind::Quote` does. The byte values themselves live in `tomlCharKind` and nowhere else, the same way the text
// representation lives only in `byteOps`.
enum TomlCharKind:
    | End
    | Newline
    | CarriageReturn
    | Space
    | Tab
    | Quote
    | Apostrophe
    | Backslash
    | Hash
    | Plus
    | Minus
    | Underscore
    | Dot
    | Comma
    | OpenBracket
    | CloseBracket
    | OpenBrace
    | CloseBrace
    | Equal
    | Colon
    | Other

fn tomlCharKind(value: int) -> TomlCharKind:
    return match value:
        | 10 => TomlCharKind::Newline
        | 13 => TomlCharKind::CarriageReturn
        | 32 => TomlCharKind::Space
        | 9 => TomlCharKind::Tab
        | 34 => TomlCharKind::Quote
        | 39 => TomlCharKind::Apostrophe
        | 92 => TomlCharKind::Backslash
        | 35 => TomlCharKind::Hash
        | 43 => TomlCharKind::Plus
        | 45 => TomlCharKind::Minus
        | 95 => TomlCharKind::Underscore
        | 46 => TomlCharKind::Dot
        | 44 => TomlCharKind::Comma
        | 91 => TomlCharKind::OpenBracket
        | 93 => TomlCharKind::CloseBracket
        | 123 => TomlCharKind::OpenBrace
        | 125 => TomlCharKind::CloseBrace
        | 61 => TomlCharKind::Equal
        | 58 => TomlCharKind::Colon
        | _ => TomlCharKind::Other

// A position in a document: the byte index, plus the one-based line and column that a diagnostic reports.
type TomlCursor = <
    index: int
    line: int
    column: int
>

@[!pub]
fn newTomlCursor() -> TomlCursor:
    return <index: 0, line: 1, column: 1>

@[!pub]
fn tomlAtEnd(cursor: &TomlCursor, text: string) -> bool:
    return cursor.index >= strlen(text)

// The kind of byte at the cursor, `End` when the document is exhausted.
//
// Every lookahead goes through this rather than comparing `cursor.index < strlen(...)` at the use site: a three-byte
// delimiter check would otherwise repeat the bounds arithmetic three times and get it wrong once.
@[!pub]
fn tomlKindAt(cursor: &TomlCursor, text: string) -> TomlCharKind:
    if cursor.index >= strlen(text):
        return TomlCharKind::End
    return tomlCharKind(textByteAt(text, cursor.index))

// The kind of byte `offset` bytes after the cursor; `End` when that position is past the document.
@[!pub]
fn tomlKindAtOffset(cursor: &TomlCursor, text: string, offset: int) -> TomlCharKind:
    if cursor.index + offset >= strlen(text):
        return TomlCharKind::End
    return tomlCharKind(textByteAt(text, cursor.index + offset))

// Advance one byte. A newline starts a new line at column one; every other byte advances the column.
//
// `\r` is not treated as a line break here even though TOML accepts `\r\n`: the `\n` in the pair is the byte that ends
// the line, and counting the break on `\r` would report the next line one column too far to the left.
@[!pub]
fn tomlAdvance(cursor: TomlCursor, text: string) -> TomlCursor:
    if cursor.index >= strlen(text):
        return cursor
    if tomlCharKind(textByteAt(text, cursor.index)) == TomlCharKind::Newline:
        return <index: cursor.index + 1, line: cursor.line + 1, column: 1>
    return <index: cursor.index + 1, line: cursor.line, column: cursor.column + 1>

// Skip spaces, tabs and one comment. Stops before the newline that ends the line.
@[!pub]
fn tomlSkipTrivia(cursor: TomlCursor, text: string) -> TomlCursor:
    next: TomlCursor, mut = cursor
    length := strlen(text)
    while next.index < length:
        kind := tomlCharKind(textByteAt(text, next.index))
        match kind:
            | TomlCharKind::Space =>
                next = tomlAdvance(next, text)
            | TomlCharKind::Tab =>
                next = tomlAdvance(next, text)
            | TomlCharKind::Hash =>
                next = tomlSkipComment(next, text)
            | _ =>
                return next
    return next

// Skip a comment: everything from the `#` to the end of the line, not including the newline.
fn tomlSkipComment(cursor: TomlCursor, text: string) -> TomlCursor:
    next: TomlCursor, mut = cursor
    length := strlen(text)
    while next.index < length:
        if tomlCharKind(textByteAt(text, next.index)) == TomlCharKind::Newline:
            return next
        next = tomlAdvance(next, text)
    return next

// Skip inline trivia and newlines: the form used between statements, where any number of blank lines is legal.
@[!pub]
fn tomlSkipBlank(cursor: TomlCursor, text: string) -> TomlCursor:
    next: TomlCursor, mut = cursor
    length := strlen(text)
    while next.index < length:
        kind := tomlCharKind(textByteAt(text, next.index))
        match kind:
            | TomlCharKind::Space =>
                next = tomlAdvance(next, text)
            | TomlCharKind::Tab =>
                next = tomlAdvance(next, text)
            | TomlCharKind::Newline =>
                next = tomlAdvance(next, text)
            | TomlCharKind::CarriageReturn =>
                next = tomlAdvance(next, text)
            | TomlCharKind::Hash =>
                next = tomlSkipComment(next, text)
            | _ =>
                return next
    return next

// Advance `count` bytes. Used where a run of delimiters is consumed at once, so the caller does not repeat the
// single-byte advance and keep the position arithmetic in one place.
@[!pub]
fn tomlAdvanceBy(cursor: TomlCursor, text: string, count: int) -> TomlCursor:
    next: TomlCursor, mut = cursor
    step: int, mut = 0
    while step < count:
        next = tomlAdvance(next, text)
        step += 1
    return next

// A bare key: `[A-Za-z0-9_-]`. The caller checks that the key is not empty; an empty key is a malformed document, and
// reporting it belongs where the caller knows what it expected.
@[!pub]
fn tomlBareKey(cursor: TomlCursor, text: string) -> <key: string, next: TomlCursor>:
    start := cursor.index
    next: TomlCursor, mut = cursor
    length := strlen(text)
    while next.index < length && tomlIsBareKeyByte(textByteAt(text, next.index)):
        next = tomlAdvance(next, text)
    return <key: substr(text, start, next.index - start), next>

// A bare key byte. The ranges are range patterns, so the accepted set is one self-contained expression rather than a
// chain of comparisons.
fn tomlIsBareKeyByte(value: int) -> bool:
    return match value:
        | 65..=90 => true
        | 97..=122 => true
        | 48..=57 => true
        | 95 => true
        | 45 => true
        | _ => false
