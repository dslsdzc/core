// === corearchView.cr ===
// Read-only view of one v13 program for the backend.
//
// The backend receives a CorearchProgram value and asks these functions for the
// rows it needs. No process-wide table participates in the lookup.

enum CorearchViewError:
    | NoSuchRow(<kind: string, index: int, count: int>)

fn corearchFunctionCount(state: &CorearchProgram) -> int:
    return sequenceCount(state.program.symbols.functions)

fn corearchFunctionAt(state: &CorearchProgram, index: int) -> CcrFunction?:
    if index < 0 || index >= sequenceCount(state.program.symbols.functions):
        return none
    return state.program.symbols.functions[index]

fn corearchGlobalCount(state: &CorearchProgram) -> int:
    return sequenceCount(state.globals)

fn corearchGlobalAt(state: &CorearchProgram, index: int) -> CorearchGlobal?:
    if index < 0 || index >= sequenceCount(state.globals):
        return none
    return state.globals[index]

fn corearchNodeCount(state: &CorearchProgram) -> int:
    return sequenceCount(state.program.nodes)

fn corearchNodeAt(state: &CorearchProgram, index: int) -> DFNode?:
    if index < 0 || index >= sequenceCount(state.program.nodes):
        return none
    return state.program.nodes[index]

fn corearchInstructionCount(state: &CorearchProgram) -> int:
    return sequenceCount(state.instructions)

fn corearchInstructionAt(state: &CorearchProgram, index: int) -> BackendInstruction:
    return state.instructions[index]

fn corearchCaseCount(state: &CorearchProgram) -> int:
    return sequenceCount(state.program.cases)

fn corearchCaseAt(state: &CorearchProgram, index: int) -> DFMatchCase?:
    if index < 0 || index >= sequenceCount(state.program.cases):
        return none
    return state.program.cases[index]

fn corearchStringCount(state: &CorearchProgram) -> int:
    return sequenceCount(state.strings)

fn corearchStringAt(state: &CorearchProgram, index: int) -> string?:
    if index < 0 || index >= sequenceCount(state.strings):
        return none
    return state.strings[index]

fn corearchStringIs(state: &CorearchProgram, index: int, text: string) -> bool:
    if index < 0 || index >= sequenceCount(state.strings):
        return false
    return streq(state.strings[index], text) != 0

fn corearchStructCount(state: &CorearchProgram) -> int:
    return sequenceCount(state.program.symbols.structs)

fn corearchStructAt(state: &CorearchProgram, index: int) -> StructTableEntry?:
    if index < 0 || index >= sequenceCount(state.program.symbols.structs):
        return none
    return state.program.symbols.structs[index]

fn corearchEnumCount(state: &CorearchProgram) -> int:
    return sequenceCount(state.program.symbols.enums)

fn corearchEnumAt(state: &CorearchProgram, index: int) -> EnumTableEntry?:
    if index < 0 || index >= sequenceCount(state.program.symbols.enums):
        return none
    return state.program.symbols.enums[index]

fn corearchInterfaceCount(state: &CorearchProgram) -> int:
    return sequenceCount(state.program.interfaces.interfaces)

fn corearchInterfaceAt(state: &CorearchProgram, index: int) -> InterfaceEntry?:
    if index < 0 || index >= sequenceCount(state.program.interfaces.interfaces):
        return none
    return state.program.interfaces.interfaces[index]

fn corearchFunctionNameAt(state: &CorearchProgram, index: int) -> int:
    function := state.program.symbols.functions[index]
    return function.record.name

fn corearchFunctionInstrStart(state: &CorearchProgram, index: int) -> int:
    function := state.program.symbols.functions[index]
    return function.record.instructionStart

fn corearchFunctionInstrCount(state: &CorearchProgram, index: int) -> int:
    function := state.program.symbols.functions[index]
    return function.record.instructionCount

fn corearchFunctionParamCount(state: &CorearchProgram, index: int) -> int:
    function := state.program.symbols.functions[index]
    return function.record.paramCount

fn corearchFunctionVariableRange(state: &CorearchProgram, index: int) -> int?:
    if index < 0 || index >= sequenceCount(state.program.symbols.functions):
        return none
    function := state.program.symbols.functions[index]
    minimum: int, mut = -1
    maximum: int, mut = -1
    firstEntry := function.record.firstEntry
    lastEntry := function.record.lastEntry
    if firstEntry < 0:
        firstEntry = 0
    if lastEntry > sequenceCount(state.program.entries):
        lastEntry = sequenceCount(state.program.entries)
    entryIndex: mut = firstEntry
    while entryIndex < lastEntry:
        entry := state.program.entries[entryIndex]
        if entry.variable != none:
            found := match entry.variable:
                | none => -1
                | found => found
            if minimum < 0 || found < minimum:
                minimum = found
            if found > maximum:
                maximum = found
        entryIndex += 1
    start := function.record.instructionStart
    count := function.record.instructionCount
    nodeIndex: mut = start
    while nodeIndex < start + count:
        if nodeIndex >= 0 && nodeIndex < sequenceCount(state.program.nodes):
            node := state.program.nodes[nodeIndex]
            if node.destinationVariable != none:
                found := match node.destinationVariable:
                    | none => -1
                    | found => found
                if minimum < 0 || found < minimum:
                    minimum = found
                if found > maximum:
                    maximum = found
        nodeIndex += 1
    if minimum < 0:
        return none
    return minimum

fn corearchFunctionVarStart(state: &CorearchProgram, index: int) -> int:
    match corearchFunctionVariableRange(state, index):
        | none => return 0
        | found => return found

fn corearchFunctionVarCount(state: &CorearchProgram, index: int) -> int:
    function := match corearchFunctionVariableRange(state, index):
        | none => return 0
        | found => found
    // The old backend indexes variables as a contiguous block. The v13 graph
    // allocates each function's variables in its own range, so the span from
    // the first variable to the last is exactly that block.
    minimum := function
    maximum: int, mut = minimum
    current := state.program.symbols.functions[index]
    firstEntry := current.record.firstEntry
    lastEntry := current.record.lastEntry
    if firstEntry < 0:
        firstEntry = 0
    if lastEntry > sequenceCount(state.program.entries):
        lastEntry = sequenceCount(state.program.entries)
    entryIndex: mut = firstEntry
    while entryIndex < lastEntry:
        entry := state.program.entries[entryIndex]
        if entry.variable != none:
            found := match entry.variable:
                | none => -1
                | found => found
            if found > maximum:
                maximum = found
        entryIndex += 1
    start := current.record.instructionStart
    count := current.record.instructionCount
    nodeIndex: mut = start
    while nodeIndex < start + count:
        if nodeIndex >= 0 && nodeIndex < sequenceCount(state.program.nodes):
            node := state.program.nodes[nodeIndex]
            if node.destinationVariable != none:
                found := match node.destinationVariable:
                    | none => -1
                    | found => found
                if found > maximum:
                    maximum = found
        nodeIndex += 1
    return maximum - minimum + 1

fn corearchStringConstantCount(state: &CorearchProgram) -> int:
    return sequenceCount(state.program.symbols.stringConstants)

fn corearchStringConstantAt(state: &CorearchProgram, index: int) -> int:
    return state.program.symbols.stringConstants[index]

fn corearchGlobalNameIndexAt(state: &CorearchProgram, index: int) -> int:
    return state.globals[index].name

fn corearchGlobalVarAt(state: &CorearchProgram, index: int) -> int:
    return state.globals[index].variable

fn corearchGlobalInitAt(state: &CorearchProgram, index: int) -> int:
    return state.globals[index].initialValue

fn corearchCaseKindCode(state: &CorearchProgram, index: int) -> int:
    match state.program.cases[index].kind:
        | MatchCaseKind::Value => return CCR_CASE_KIND_VALUE
        | MatchCaseKind::Enum => return CCR_CASE_KIND_ENUM
        | MatchCaseKind::String => return CCR_CASE_KIND_STRING
        | MatchCaseKind::Default => return CCR_CASE_KIND_DEFAULT
        | MatchCaseKind::Predicate => return CCR_V13_CASE_KIND_PREDICATE

fn corearchCaseValueAt(state: &CorearchProgram, index: int) -> int:
    return state.program.cases[index].value

fn corearchCaseTargetAt(state: &CorearchProgram, index: int) -> int:
    return state.program.cases[index].target

fn corearchCaseFlagsAt(state: &CorearchProgram, index: int) -> int:
    return state.program.cases[index].flags

fn corearchEntryVariableAt(state: &CorearchProgram, index: int) -> int:
    row := match corearchEntryAt(state, index):
        | none => return -1
        | found => found
    return match row.entry.variable:
        | none => -1
        | found => found

fn corearchEntryDefinitionAt(state: &CorearchProgram, index: int) -> int:
    row := match corearchEntryAt(state, index):
        | none => return -1
        | found => found
    return match row.entry.definition:
        | none => -1
        | found => found

fn corearchEntryLiveStartAt(state: &CorearchProgram, index: int) -> int:
    return match corearchEntryAt(state, index):
        | none => -1
        | found => found.entry.liveStart

fn corearchEntryLiveEndAt(state: &CorearchProgram, index: int) -> int:
    return match corearchEntryAt(state, index):
        | none => -1
        | found => found.entry.liveEnd

fn corearchEntryRuntimeHomeAt(state: &CorearchProgram, index: int) -> int:
    return match corearchEntryAt(state, index):
        | none => -1
        | found => found.runtimeHome

fn corearchEntryStart(state: &CorearchProgram, functionIndex: int) -> int:
    if functionIndex < 0 || functionIndex >= sequenceCount(state.program.symbols.functions):
        return 0
    return state.program.symbols.functions[functionIndex].record.firstEntry

fn corearchEntryCount(state: &CorearchProgram, functionIndex: int) -> int:
    if functionIndex < 0 || functionIndex >= sequenceCount(state.program.symbols.functions):
        return 0
    record := state.program.symbols.functions[functionIndex].record
    count := record.lastEntry - record.firstEntry
    if count < 0:
        return 0
    return count

fn corearchLiveFirst(state: &CorearchProgram, functionIndex: int, variable: int) -> int:
    start := corearchEntryStart(state, functionIndex)
    count := corearchEntryCount(state, functionIndex)
    first: mut = -1
    index: mut = 0
    while index < count:
        entry := state.entries[start + index]
        if entry.entry.variable != none:
            found := match entry.entry.variable:
                | none => -1
                | found => found
            if found == variable && entry.entry.liveStart >= 0:
                if first < 0 || entry.entry.liveStart < first:
                    first = entry.entry.liveStart
        index += 1
    return first

fn corearchLiveLast(state: &CorearchProgram, functionIndex: int, variable: int) -> int:
    start := corearchEntryStart(state, functionIndex)
    count := corearchEntryCount(state, functionIndex)
    last: mut = -1
    index: mut = 0
    while index < count:
        entry := state.entries[start + index]
        if entry.entry.variable != none:
            found := match entry.entry.variable:
                | none => -1
                | found => found
            if found == variable && entry.entry.liveEnd > last:
                last = entry.entry.liveEnd
        index += 1
    return last

fn corearchEntriesCoexist(state: &CorearchProgram, firstEntry: int, secondEntry: int) -> int:
    if firstEntry < 0 || secondEntry < 0:
        return 0
    if firstEntry >= sequenceCount(state.entries) || secondEntry >= sequenceCount(state.entries):
        return 0
    if firstEntry == secondEntry:
        return 0
    firstStart := state.entries[firstEntry].entry.liveStart
    firstEnd := state.entries[firstEntry].entry.liveEnd
    secondStart := state.entries[secondEntry].entry.liveStart
    secondEnd := state.entries[secondEntry].entry.liveEnd
    if firstStart < 0 || secondStart < 0:
        return 0
    if firstStart <= secondEnd && secondStart <= firstEnd:
        return 1
    return 0
