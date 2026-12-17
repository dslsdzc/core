// === effect_map.cr ===
// The effects side file: one function per record, its purity and its effect row.
//
// Effects do not go into `.ccr`: a distribution file carries the program, and an effect row is a property of a compilation that may
// be recomputed, checked or compared independently. Keeping it in its own file means a reader can refresh effects without rewriting
// the program file, and a program file stays valid when effects are disabled.
//
// Format: TOML, because every other side channel the project reads is TOML and a small subset writes the whole thing:
//
//   format  = "core-effects"
//   version = 1
//
//   [[function]]
//   name    = "main"
//   pure    = false
//   effect  = "…"            # the canonical row text, or "unknown"
//
// The row text is the compiler's canonical serialization of the effect row (constructors, payload domains and the row tail). It is
// a stable spelling within one build, not an ABI: a reader that needs the row's meaning parses it with the same vocabulary.

import @std io
import @std toml

// One entry of the effects file: the function record it describes, the spelling it was declared with, whether the graph proves it
// pure, and the canonical row text. The record index is what makes entries unique when several functions share a spelling
// (`<lambda>`, or two impls with one method name).
type EffectEntry = <
    record: int
    name: string
    pure: bool
    effect: string
    labels: [string]
>

// One call edge, spelled for a reader: who calls, the target record when it is static, the target's name, and the method name for a
// dynamic dispatch. A dynamic call always has a method name; a static one never does.
type EffectCall = <
    caller: int
    target: int
    targetName: string
    method: string
    dynamic: bool
>

@[!pub]
fn effectMapEntries(state: &CompilerState, property: &PropertyFacts) -> [EffectEntry]:
    entries: [EffectEntry], mut = []
    recordIndex: int, mut = 0
    for record in state.types.preGraph.functions:
        entries = [...entries, <
            record: recordIndex
            name: internedString(state, record.name)
            pure: functionPurityOf(property, recordIndex)
            effect: graphEffectText(state, property, recordIndex)
            labels: labelTextsOf(state, record.labels)
        >]
        recordIndex += 1
    return entries

// The effect column is the graph's own error set: the row the graph analysis derived for this function record. `Top` is rendered as
// "unknown" because it means "may raise something the graph could not name", not "raises everything".
fn graphEffectText(state: &CompilerState, property: &PropertyFacts, recordIndex: int) -> string:
    if recordIndex < 0 || recordIndex >= sequenceCount(property.graphFunctionEffects):
        return "unknown"
    row := property.graphFunctionEffects[recordIndex]
    unknown := match row.tail:
        | RowTail::Top => true
        | _ => false
    if unknown:
        return "unknown"
    return effectFingerprint(row)

@[!pub]
fn effectMapText(state: &CompilerState, graph: &GraphFacts, property: &PropertyFacts) -> string:
    pieces: [string], mut = ["format = \"core-effects\"\n", "version = 1\n"]
    for entry in effectMapEntries(state, property):
        pieces = [...pieces, "\n[[function]]\nrecord = " + intStr(entry.record) + "\nname = \"" + escapeTomlString(entry.name) + "\"\npure = " + boolText(entry.pure) + "\neffect = \"" + escapeTomlString(entry.effect) + "\"\nlabels = [" + labelsArrayText(entry.labels) + "]\n"]
    for call in effectMapCalls(state, graph):
        pieces = [...pieces, "\n[[call]]\ncaller = " + intStr(call.caller) + "\ntarget = " + intStr(call.target) + "\ntargetName = \"" + escapeTomlString(call.targetName) + "\"\nmethod = \"" + escapeTomlString(call.method) + "\"\ndynamic = " + boolText(call.dynamic) + "\n"]
    return joinPieces(pieces)

fn labelsArrayText(labels: [string]) -> string:
    text: string, mut = ""
    for label in labels:
        if strlen(text) > 0:
            text = text + ", "
        text = text + "\"" + escapeTomlString(label) + "\""
    return text

// The call edges as the report spells them: a static edge names its function record and spelling; a dynamic one names the method.
fn effectMapCalls(state: &CompilerState, graph: &GraphFacts) -> [EffectCall]:
    calls: [EffectCall], mut = []
    for edge in graph.graphCallEdges:
        target := match edge.callee:
            | none => -1
            | found => found
        targetName := match edge.callee:
            | none => ""
            | found =>
                if found >= 0 && found < sequenceCount(state.types.preGraph.functions):
                    internedString(state, state.types.preGraph.functions[found].name)
                else:
                    ""
        method := match edge.methodName:
            | none => ""
            | found => internedString(state, found)
        calls = [...calls, <caller: edge.caller, target: target, targetName: targetName, method: method, dynamic: edge.dynamic>]
    return calls

// A label in its source spelling: `!` for a forced form, `-` for a negative one, then the name.
fn labelTextsOf(state: &CompilerState, labels: [AstNode]) -> [string]:
    texts: [string], mut = []
    for label in labels:
        match label:
            | AstNode::Label(<span: span, name: name, forced: forced, negative: negative, arguments: arguments>) =>
                prefix := ""
                if forced:
                    prefix = prefix + "!"
                if negative:
                    prefix = prefix + "-"
                texts = [...texts, prefix + internedString(state, name)]
            | _ =>
                next
    return texts

fn boolText(value: bool) -> string:
    return match value:
        | true => "true"
        | false => "false"

// TOML basic-string escaping: quote, backslash and the control characters that would end the line. Everything else is left as is;
// a name that contains a tab still parses, because a raw tab is legal inside a basic string.
fn escapeTomlString(text: string) -> string:
    escaped: string, mut = ""
    for character in text:
        match character:
            | "\"" => escaped = escaped + "\\\""
            | "\\" => escaped = escaped + "\\\\"
            | "\n" => escaped = escaped + "\\n"
            | "\r" => escaped = escaped + "\\r"
            | _ => escaped = escaped + character
    return escaped

// Read an effects file back. `none` means the document is not an effects file of this version or an entry is malformed; a TOML
// syntax error propagates as the parser's own failure and is caught here as `none` as well.
// A parsed effects document: the functions and the call edges it describes.
type EffectDocument = <
    functions: [EffectEntry]
    calls: [EffectCall]
>

@[!pub]
fn effectMapFromText(text: string) -> EffectDocument?:
    parsedEntries := parseTomlEntries(text)
    catch:
        | problem => return none
    format := effectTextOf(parsedEntries, "format")
    formatMatches := match format:
        | none => false
        | found =>
            match streq(found, "core-effects"):
                | 0 => false
                | _ => true
    if formatMatches == false:
        return none
    version := effectIntOf(parsedEntries, "version")
    versionMatches := match version:
        | none => false
        | found =>
            match found == 1:
                | true => true
                | false => false
    if versionMatches == false:
        return none
    // No `[[function]]` is a unit with no functions, which is legal: the file still declares its format and version.
    functionEntry := match tomlFindValue(parsedEntries, "function"):
        | none => return []
        | found => found
    tables := tomlArrayTablesOf(functionEntry)
    if sequenceCount(tables) == 0:
        return []
    parsed: [EffectEntry], mut = []
    seenRecords: [int], mut = []
    for table in tables:
        recordValue := match effectIntOf(table, "record"):
            | none => return none
            | found => found
        if containsRecord(seenRecords, recordValue):
            return none
        seenRecords = [...seenRecords, recordValue]
        nameValue := match effectTextOf(table, "name"):
            | none => return none
            | found => found
        pureValue := match effectBoolOf(table, "pure"):
            | none => return none
            | found => found
        effectValue := match effectTextOf(table, "effect"):
            | none => return none
            | found => found
        labelsValue := effectLabelsOf(table)
        parsed = [...parsed, <record: recordValue, name: nameValue, pure: pureValue, effect: effectValue, labels: labelsValue>]
    callTables := match tomlFindValue(parsedEntries, "call"):
        | none => []
        | found => tomlArrayTablesOf(found)
    calls: [EffectCall], mut = []
    for table in callTables:
        callerValue := match effectIntOf(table, "caller"):
            | none => return none
            | found => found
        targetValue := match effectIntOf(table, "target"):
            | none => return none
            | found => found
        targetNameValue := match effectTextOf(table, "targetName"):
            | none => return none
            | found => found
        methodValue := match effectTextOf(table, "method"):
            | none => return none
            | found => found
        dynamicValue := match effectBoolOf(table, "dynamic"):
            | none => return none
            | found => found
        calls = [...calls, <caller: callerValue, target: targetValue, targetName: targetNameValue, method: methodValue, dynamic: dynamicValue>]
    return <functions: parsed, calls: calls>

// The `labels` array of one function table. A file without the key has no labels, which keeps the writer's older output readable.
fn effectLabelsOf(entries: [TomlEntry]) -> [string]:
    value := match tomlFindValue(entries, "labels"):
        | none => return []
        | found => found
    items := match value:
        | TomlValue::Array(<items: arrayItems>) => arrayItems
        | _ => return []
    labels: [string], mut = []
    for item in items:
        match item:
            | TomlValue::Text(<text: text>) =>
                labels = [...labels, text]
            | _ =>
                next
    return labels

fn tomlArrayTablesOf(value: TomlValue) -> [[TomlEntry]]:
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

fn effectTextOf(entries: [TomlEntry], key: string) -> string?:
    return match tomlFindValue(entries, key):
        | none => none
        | found =>
            match found:
                | TomlValue::Text(<text: text>) => text
                | _ => none

fn effectIntOf(entries: [TomlEntry], key: string) -> int?:
    return match tomlFindValue(entries, key):
        | none => none
        | found =>
            match found:
                | TomlValue::Integer(<value: value>) => value
                | _ => none

fn effectBoolOf(entries: [TomlEntry], key: string) -> bool?:
    return match tomlFindValue(entries, key):
        | none => none
        | found =>
            match found:
                | TomlValue::Boolean(<value: value>) => value
                | _ => none

// Write the effects file. The text is verified in memory before anything is created: a document that would not read back is a writer
// bug, and refusing before touching the filesystem is the only way to leave no half-published artifact.
@[!pub]
fn writeEffectMap(path: string, state: &CompilerState, graph: &GraphFacts, property: &PropertyFacts):
    text := effectMapText(state, graph, property)
    if effectMapMatches(state, graph, property, text) == false:
        return Err ArtifactWriteError::DoesNotReadBack
    output: FileOutput, mut = newFileOutput(path)
    output.writeBytes(text)
    output.finish()

// Whether a text is exactly the document this state would write: same entries, same order, same records, same spelling, same purity
// and same row text.
@[!pub]
fn effectMapMatches(state: &CompilerState, graph: &GraphFacts, property: &PropertyFacts, text: string) -> bool:
    document := match effectMapFromText(text):
        | none => return false
        | found => found
    expected := effectMapEntries(state, property)
    if sequenceCount(expected) != sequenceCount(document.functions):
        return false
    position: int, mut = 0
    for entry in expected:
        other := document.functions[position]
        if entry.record != other.record:
            return false
        if streq(entry.name, other.name) == 0:
            return false
        if entry.pure != other.pure:
            return false
        if streq(entry.effect, other.effect) == 0:
            return false
        if labelsEqual(entry.labels, other.labels) == false:
            return false
        position += 1
    return callsEqual(effectMapCalls(state, graph), document.calls)

fn labelsEqual(left: [string], right: [string]) -> bool:
    if sequenceCount(left) != sequenceCount(right):
        return false
    index: int, mut = 0
    for label in left:
        if streq(label, right[index]) == 0:
            return false
        index += 1
    return true

fn callsEqual(left: [EffectCall], right: [EffectCall]) -> bool:
    if sequenceCount(left) != sequenceCount(right):
        return false
    index: int, mut = 0
    for call in left:
        other := right[index]
        if call.caller != other.caller:
            return false
        if call.target != other.target:
            return false
        if streq(call.targetName, other.targetName) == 0:
            return false
        if streq(call.method, other.method) == 0:
            return false
        if call.dynamic != other.dynamic:
            return false
        index += 1
    return true

fn containsRecord(records: [int], record: int) -> bool:
    for item in records:
        if item == record:
            return true
    return false
