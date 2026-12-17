// === source_map.cr ===
// The source-map side file: for each graph node whose source position the lowering frame recorded, the line and column it came from.
//
// Source positions are not part of `.ccr`: a distribution file carries the program, and provenance is a property of one compilation.
// Keeping it beside the program means the program file stays valid without it and a reader can load positions only when it has the
// sources they refer to.
//
// Format: TOML.
//
//   format  = "core-sources"
//   version = 1
//
//   [[node]]
//   index  = 12
//   line   = 34
//   column = 9
//
// Only nodes with a known position appear; a node without one is absent rather than given a made-up position. Line and column are
// one-based, matching the language's source coordinates.

import @std io
import @std toml

type SourceRecord = <
    index: int
    line: int
    column: int
>

type SourceDocument = <
    records: [SourceRecord]
>

@[!pub]
fn sourceMapText(state: &CompilerState) -> string:
    pieces: [string], mut = ["format = \"core-sources\"\n", "version = 1\n"]
    for record in sourceMapRecords(state):
        pieces = [...pieces, "\n[[node]]\nindex = " + intStr(record.index) + "\nline = " + intStr(record.line) + "\ncolumn = " + intStr(record.column) + "\n"]
    return joinPieces(pieces)

@[!pub]
fn sourceMapRecords(state: &CompilerState) -> [SourceRecord]:
    records: [SourceRecord], mut = []
    index: int, mut = 0
    for span in state.hdfgDerived.nodeSources:
        // The index must advance for every node, present or absent: a gap in the map would shift every later position.
        match span:
            | none => none
            | found =>
                records = [...records, <index: index, line: found.start.line, column: found.start.column>]
        index += 1
    return records

@[!pub]
fn sourceMapFromText(text: string) -> SourceDocument?:
    parsedEntries := parseTomlEntries(text)
    catch:
        | problem => return none
    format := match tomlFindValue(parsedEntries, "format"):
        | none => return none
        | found =>
            match found:
                | TomlValue::Text(<text: formatText>) => formatText
                | _ => return none
    if streq(format, "core-sources") == 0:
        return none
    version := match tomlFindValue(parsedEntries, "version"):
        | none => return none
        | found =>
            match found:
                | TomlValue::Integer(<value: value>) => value
                | _ => return none
    if version != 1:
        return none
    tables := match tomlFindValue(parsedEntries, "node"):
        | none => []
        | found => tomlTablesOf(found)
    records: [SourceRecord], mut = []
    for table in tables:
        index := match sourceIntOf(table, "index"):
            | none => return none
            | found => found
        line := match sourceIntOf(table, "line"):
            | none => return none
            | found => found
        column := match sourceIntOf(table, "column"):
            | none => return none
            | found => found
        records = [...records, <index: index, line: line, column: column>]
    return <records: records>

fn tomlTablesOf(value: TomlValue) -> [[TomlEntry]]:
    tables: [[TomlEntry]], mut = []
    match value:
        | TomlValue::Array(<items: items>) =>
            for item in items:
                match item:
                    | TomlValue::Table(<entries: tableEntries>) =>
                        tables = [...tables, tableEntries]
                    | _ =>
                        next
        | _ =>
            next
    return tables

fn sourceIntOf(entries: [TomlEntry], key: string) -> int?:
    return match tomlFindValue(entries, key):
        | none => none
        | found =>
            match found:
                | TomlValue::Integer(<value: value>) => value
                | _ => none

// Write the map. The text is verified in memory first, so a document that would not read back never reaches the filesystem.
@[!pub]
fn writeSourceMap(path: string, state: &CompilerState):
    text := sourceMapText(state)
    if sourceMapMatches(state, text) == false:
        return Err ArtifactWriteError::DoesNotReadBack
    output: FileOutput, mut = newFileOutput(path)
    output.writeBytes(text)
    output.finish()

@[!pub]
fn sourceMapMatches(state: &CompilerState, text: string) -> bool:
    document := match sourceMapFromText(text):
        | none => return false
        | found => found
    expected := sourceMapRecords(state)
    if sequenceCount(expected) != sequenceCount(document.records):
        return false
    position: int, mut = 0
    for record in expected:
        other := document.records[position]
        if record.index != other.index:
            return false
        if record.line != other.line:
            return false
        if record.column != other.column:
            return false
        position += 1
    return true
