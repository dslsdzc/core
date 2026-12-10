// === toml/toml_document.cr ===
// The document layer: key/value pairs, `[table]` headers and `[[array-of-tables]]` headers.
//
// Three rules drive everything here, and each one is a place where a careless implementation loses data:
//
//   paths        a header and a dotted key have the same shape: keys separated by dots, quoted or bare
//   duplicates   a key, and a single-table header, may be defined once; a second definition is an error, not a merge
//   tables       a header opens a table inside whatever table is open; `[[x]]` appends a table to the array `x`
//
// Tables are nested `[TomlEntry]` values. Inserting therefore rebuilds the path it touches; that cost is accepted
// because a configuration file is read once, and it keeps the document a plain value.
//
// Only single-table headers are recorded for duplicate detection. An array-of-tables may legitimately appear any number
// of times, which is exactly what it is for.

import fmt
import seq
import toml_error
import toml_parse_value
import toml_scan
import toml_value

// One parse in progress: the root table, the header path currently open, the single-table headers already opened, and
// the cursor after the last statement.
type TomlDocumentState = <
    entries: [TomlEntry]
    current: [string]
    opened: [string]
    next: TomlCursor
>

// Parse a whole document.
@[!pub]
fn tomlDocument(cursor: TomlCursor, source: string) -> <entries: [TomlEntry], next: TomlCursor>:
    state: TomlDocumentState = <entries: [], current: [], opened: [], next: tomlSkipBlank(cursor, source)>
    state = tomlDocumentLoop(state, source)
    return <entries: state.entries, next: state.next>

fn tomlDocumentLoop(state: TomlDocumentState, source: string) -> TomlDocumentState:
    result: TomlDocumentState, mut = state
    while tomlKindAt(&result.next, source) != TomlCharKind::End:
        result = tomlDocumentStep(result, source)
        result = result... { next: tomlSkipBlank(result.next, source) }
    return result

// One statement. The first byte decides which of the two forms it is, because that is the distinction TOML makes.
fn tomlDocumentStep(state: TomlDocumentState, source: string) -> TomlDocumentState:
    match tomlKindAt(&state.next, source):
        | TomlCharKind::OpenBracket =>
            return tomlHeaderStep(state, source)
        | _ =>
            return tomlPairStep(state, source)

// `[a.b]` or `[[a.b]]`.
fn tomlHeaderStep(state: TomlDocumentState, source: string) -> TomlDocumentState:
    afterOpen := tomlAdvance(state.next, source)
    arrayTable := tomlKindAt(&afterOpen, source) == TomlCharKind::OpenBracket
    start := afterOpen
    if arrayTable:
        start = tomlAdvance(afterOpen, source)
    path := tomlDottedKeyPath(start, source)
    afterPath := tomlSkipTrivia(path.next, source)
    closing := tomlExpectClosers(afterPath, source, arrayTable)
    tablePath := tomlPathText(path.path)
    opened: [string], mut = state.opened
    if arrayTable == false:
        if tomlPathOpened(opened, tablePath):
            return Err tomlError(TomlErrorKind::DuplicateKey, &afterPath)
        opened = [...opened, tablePath]
    entries := tomlOpenTable(state.entries, path.path, arrayTable, &afterPath)
    return <entries, current: path.path, opened, next: closing>

// `key = value` inside the currently open table.
fn tomlPairStep(state: TomlDocumentState, source: string) -> TomlDocumentState:
    keyPath := tomlDottedKeyPath(state.next, source)
    afterKey := tomlSkipTrivia(keyPath.next, source)
    if tomlKindAt(&afterKey, source) != TomlCharKind::Equal:
        return Err tomlError(TomlErrorKind::MissingSeparator, &afterKey)
    afterEqual := tomlSkipTrivia(tomlAdvance(afterKey, source), source)
    parsed := tomlValue(afterEqual, source)
    fullPath := tomlPathWithin(state.current, keyPath.path)
    entries := tomlInsertPath(state.entries, fullPath, parsed.value, &afterKey)
    return <entries, current: state.current, opened: state.opened, next: parsed.next>

// The text form of a path, used as the identity of an opened table. `/` cannot appear inside a key, so joining with it
// cannot collide with a key that contains the separator.
fn tomlPathText(path: [string]) -> string:
    text: string, mut = ""
    position: int, mut = 0
    for segment in path:
        if position > 0:
            text = text + "/"
        text = text + segment
        position += 1
    return text

fn tomlPathOpened(opened: [string], path: string) -> bool:
    for entry in opened:
        if streq(entry, path) != 0:
            return true
    return false

// The closing brackets of a header: one for `[x]`, two for `[[x]]`.
fn tomlExpectClosers(cursor: TomlCursor, source: string, doubleBracket: bool) -> TomlCursor:
    if tomlKindAt(&cursor, source) != TomlCharKind::CloseBracket:
        return Err tomlError(TomlErrorKind::UnclosedTable, &cursor)
    afterFirst := tomlAdvance(cursor, source)
    if doubleBracket == false:
        return afterFirst
    if tomlKindAt(&afterFirst, source) != TomlCharKind::CloseBracket:
        return Err tomlError(TomlErrorKind::UnclosedTable, &afterFirst)
    return tomlAdvance(afterFirst, source)

// A dotted key path: `key`, `key.sub`, `key."quoted sub"`.
fn tomlDottedKeyPath(cursor: TomlCursor, source: string) -> <path: [string], next: TomlCursor>:
    first := tomlKey(cursor, source)
    path: [string], mut = [first.key]
    next: TomlCursor, mut = tomlSkipTrivia(first.next, source)
    while tomlKindAt(&next, source) == TomlCharKind::Dot:
        afterDot := tomlSkipTrivia(tomlAdvance(next, source), source)
        following := tomlKey(afterDot, source)
        path = [...path, following.key]
        next = tomlSkipTrivia(following.next, source)
    return <path, next>

// `current` followed by `path`.
fn tomlPathWithin(current: [string], path: [string]) -> [string]:
    combined: [string], mut = current
    for segment in path:
        combined = [...combined, segment]
    return combined

// Where a key sits in a table, or -1. A separate function because both insertion paths need the same scan.
fn tomlEntryIndex(entries: [TomlEntry], key: string) -> int:
    position: int, mut = 0
    for entry in entries:
        if streq(entry.key, key) != 0:
            return position
        position += 1
    return -1

// Insert a value at a full path, creating tables on the way. A path that ends on an existing key is a duplicate.
fn tomlInsertPath(entries: [TomlEntry], path: [string], value: TomlValue, at: &TomlCursor) -> [TomlEntry]:
    key := firstItemOr(path, "")
    rest := dropFirstItem(path)
    index := tomlEntryIndex(entries, key)
    if sequenceCount(rest) == 0:
        if index >= 0:
            return Err tomlError(TomlErrorKind::DuplicateKey, at)
        return [...entries, <key: key, value: value>]
    if index < 0:
        inner := tomlInsertPath([], rest, value, at)
        return [...entries, <key: key, value: TomlValue::Table(<entries: inner>)>]
    existing := entries[index]
    return match existing.value:
        | TomlValue::Table(<entries: inner>) =>
            replaceItem(entries, index, < key: existing.key, value: TomlValue::Table(<entries: tomlInsertPath(inner, rest, value, at)>) >)
        | TomlValue::Array(<items: items>) =>
            replaceItem(entries, index, < key: existing.key, value: TomlValue::Array(<items: tomlInsertIntoLastTable(items, rest, value, at)>) >)
        | _ =>
            return Err tomlError(TomlErrorKind::DuplicateKey, at)

// Insert into the last table of an array-of-tables, which is the element the current header context refers to.
fn tomlInsertIntoLastTable(items: [TomlValue], path: [string], value: TomlValue, at: &TomlCursor) -> [TomlValue]:
    count := sequenceCount(items)
    if count == 0:
        return Err tomlError(TomlErrorKind::DuplicateKey, at)
    lastIndex := count - 1
    return match items[lastIndex]:
        | TomlValue::Table(<entries: inner>) =>
            replaceItem(items, lastIndex, TomlValue::Table(<entries: tomlInsertPath(inner, path, value, at)>))
        | _ =>
            return Err tomlError(TomlErrorKind::DuplicateKey, at)

// Open the table a header names. `arrayTable` selects between "the table already exists" (error) and "append a new table
// to the array".
fn tomlOpenTable(entries: [TomlEntry], path: [string], arrayTable: bool, at: &TomlCursor) -> [TomlEntry]:
    key := firstItemOr(path, "")
    rest := dropFirstItem(path)
    index := tomlEntryIndex(entries, key)
    if sequenceCount(rest) == 0:
        if arrayTable:
            return tomlAppendTable(entries, key, index, at)
        return tomlOpenSingleTable(entries, key, index, at)
    if index < 0:
        inner := tomlOpenTable([], rest, arrayTable, at)
        return [...entries, <key: key, value: TomlValue::Table(<entries: inner>)>]
    existing := entries[index]
    return match existing.value:
        | TomlValue::Table(<entries: inner>) =>
            replaceItem(entries, index, < key: existing.key, value: TomlValue::Table(<entries: tomlOpenTable(inner, rest, arrayTable, at)>) >)
        | TomlValue::Array(<items: items>) =>
            replaceItem(entries, index, < key: existing.key, value: TomlValue::Array(<items: tomlOpenTableInLast(items, rest, arrayTable, at)>) >)
        | _ =>
            return Err tomlError(TomlErrorKind::DuplicateKey, at)

fn tomlOpenTableInLast(items: [TomlValue], path: [string], arrayTable: bool, at: &TomlCursor) -> [TomlValue]:
    count := sequenceCount(items)
    if count == 0:
        return Err tomlError(TomlErrorKind::DuplicateKey, at)
    lastIndex := count - 1
    return match items[lastIndex]:
        | TomlValue::Table(<entries: inner>) =>
            replaceItem(items, lastIndex, TomlValue::Table(<entries: tomlOpenTable(inner, path, arrayTable, at)>))
        | _ =>
            return Err tomlError(TomlErrorKind::DuplicateKey, at)

// `[x]`: the table must not already be an array or a value. An existing table is accepted, because a header may name a
// table that an earlier header or dotted key created implicitly; re-opening it explicitly is what `opened` rules out.
fn tomlOpenSingleTable(entries: [TomlEntry], key: string, index: int, at: &TomlCursor) -> [TomlEntry]:
    if index < 0:
        return [...entries, <key: key, value: TomlValue::Table(<entries: []>)>]
    existing := entries[index]
    return match existing.value:
        | TomlValue::Table(<entries: _>) => entries
        | _ => return Err tomlError(TomlErrorKind::DuplicateKey, at)

// `[[x]]`: append a new table, creating the array on first use.
fn tomlAppendTable(entries: [TomlEntry], key: string, index: int, at: &TomlCursor) -> [TomlEntry]:
    if index < 0:
        return [...entries, <key: key, value: TomlValue::Array(<items: [TomlValue::Table(<entries: []>)]>)>]
    existing := entries[index]
    return match existing.value:
        | TomlValue::Array(<items: items>) =>
            replaceItem(entries, index, < key: existing.key, value: TomlValue::Array(<items: [...items, TomlValue::Table(<entries: []>)]>) >)
        | _ =>
            return Err tomlError(TomlErrorKind::DuplicateKey, at)
