// === ccr_selfcheck.cr ===
// Writing a unit and reading it back, to check that the two halves of the format agree.
//
// The check is deliberately end-to-end: it goes through the real writer and the real reader, so a disagreement about a field
// width, an offset, a range or a code table shows up as a difference in a decoded table. Comparing the writer's input to the
// reader's output catches both directions at once — a field written in the wrong place and a field read from the wrong place
// look the same from here.
//
// `false` means "this unit cannot be certified": either the writer refused it, the file did not parse, or a table came back
// different. It does not say which — the caller that wants the reason runs the writer and the reader separately, which is
// exactly what this function does internally.

import ccr_emit
import ccr_read
import ccr_write

@[!pub]
fn ccrRoundTrip(unit: &CcrUnit) -> bool:
    writer: CcrWriter, mut = newCcrWriter()
    if ccrWriteFile(&mut writer, unit) == false:
        return false
    bytes := ccrFinish(&writer)
    header := match ccrReadHeader(bytes):
        | none => return false
        | found => found
    // The header flag word is data too: a unit that says one thing and a file that reports another are not the same file, even
    // if every table below matches.
    if header.flags != unit.flags:
        return false
    if ccrComparable(unit, bytes, &header) == false:
        return false
    return true

// Every segment, decoded and compared in turn. A missing segment, a segment that does not decode, and a table that differs are
// all the same answer here: not certifiable.
fn ccrComparable(unit: &CcrUnit, bytes: string, header: &CcrHeader) -> bool:
    stringsSegment := match ccrSegmentOf(header, CCR_V12_SEG_STR):
        | none => return false
        | found => found
    strings := match ccrReadStrings(bytes, stringsSegment):
        | none => return false
        | found => found
    if ccrStringsEqual(unit.strings, strings) == false:
        return false

    typeSegment := match ccrSegmentOf(header, CCR_V12_SEG_TYPE):
        | none => return false
        | found => found
    types := match ccrReadTypes(bytes, typeSegment):
        | none => return false
        | found => found
    if ccrTypesEqual(unit, &types) == false:
        return false

    nodeSegment := match ccrSegmentOf(header, CCR_V12_SEG_NOD):
        | none => return false
        | found => found
    nodeRecords := match ccrReadNodes(bytes, nodeSegment):
        | none => return false
        | found => found
    edgeSegment := match ccrSegmentOf(header, CCR_V12_SEG_EDG):
        | none => return false
        | found => found
    edgeRecords := match ccrReadEdgeRecords(bytes, edgeSegment):
        | none => return false
        | found => found
    nodes := match ccrAttachEdges(nodeRecords, edgeRecords):
        | none => return false
        | found => found
    if ccrNodesEqual(unit.nodes, nodes) == false:
        return false

    entrySegment := match ccrSegmentOf(header, CCR_V12_SEG_ENT):
        | none => return false
        | found => found
    entries := match ccrReadEntries(bytes, entrySegment):
        | none => return false
        | found => found
    if ccrEntriesEqual(unit.entries, entries) == false:
        return false

    caseSegment := match ccrSegmentOf(header, CCR_V12_SEG_CASE):
        | none => return false
        | found => found
    cases := match ccrReadCases(bytes, caseSegment):
        | none => return false
        | found => found
    if ccrCasesEqual(unit.cases, cases) == false:
        return false

    ifaceSegment := match ccrSegmentOf(header, CCR_V12_SEG_IFACE):
        | none => return false
        | found => found
    interfaces := match ccrReadInterfaces(bytes, ifaceSegment):
        | none => return false
        | found => found
    if ccrInterfacesEqual(unit, &interfaces) == false:
        return false

    symSegment := match ccrSegmentOf(header, CCR_V12_SEG_SYM):
        | none => return false
        | found => found
    symbols := match ccrReadSymbols(bytes, symSegment):
        | none =>
            return false
        | found => found
    if ccrSymbolsEqual(unit, &symbols) == false:
        return false
    return true

// ── comparisons ──

// A string comparison, in the shape `sequenceEqual` asks for.
fn ccrStringsEqual(left: [string], right: [string]) -> bool:
    return sequenceEqual(left, right, fn(one: string, other: string): streq(one, other) != 0)

fn ccrOptionalEqual(left: int?, right: int?) -> bool:
    return optionalSame(left, right, fn(one: int, other: int): one == other)

fn nodeFormatEqual(left: FormatSpec?, right: FormatSpec?) -> bool:
    return match left:
        | none => match right:
            | none => true
            | _ => false
        | one => match right:
            | none => false
            | other => match one:
                | FormatSpec::Decimal => match other:
                    | FormatSpec::Decimal => true
                    | _ => false
                | FormatSpec::Hex => match other:
                    | FormatSpec::Hex => true
                    | _ => false
                | FormatSpec::Binary => match other:
                    | FormatSpec::Binary => true
                    | _ => false
                | FormatSpec::Fixed(<digits: a>) => match other:
                    | FormatSpec::Fixed(<digits: b>) => a == b
                    | _ => false
                | FormatSpec::Left(<width: a>) => match other:
                    | FormatSpec::Left(<width: b>) => a == b
                    | _ => false
                | FormatSpec::Right(<width: a>) => match other:
                    | FormatSpec::Right(<width: b>) => a == b
                    | _ => false
                | FormatSpec::Center(<width: a>) => match other:
                    | FormatSpec::Center(<width: b>) => a == b
                    | _ => false

fn nodeOperatorEqual(left: NodeOperator?, right: NodeOperator?) -> bool:
    return match left:
        | none => match right:
            | none => true
            | _ => false
        | one => match right:
            | none => false
            | other => match one:
                | NodeOperator::BinaryOperator(<operator: a>) => match other:
                    | NodeOperator::BinaryOperator(<operator: b>) => a == b
                    | _ => false
                | NodeOperator::UnaryOperator(<operator: a>) => match other:
                    | NodeOperator::UnaryOperator(<operator: b>) => a == b
                    | _ => false

fn ccrNodesEqual(left: [DFNode], right: [DFNode]) -> bool:
    if sequenceCount(left) != sequenceCount(right):
        return false
    position: int, mut = 0
    while position < sequenceCount(left):
        if ccrNodeEqual(left[position], right[position]) == false:
            return false
        position += 1
    return true

fn ccrNodeEqual(left: DFNode, right: DFNode) -> bool:
    if ccrOpcodeOf(left.operation) != ccrOpcodeOf(right.operation):
        return false
    if ccrOptionalEqual(left.destinationVariable, right.destinationVariable) == false:
        leftDestination := match left.destinationVariable:
            | none => "none"
            | some => intStr(some)
        rightDestination := match right.destinationVariable:
            | none => "none"
            | some => intStr(some)
        return false
    if ccrOptionalEqual(left.operand1, right.operand1) == false:
        leftOperand := match left.operand1:
            | none => "none"
            | some => intStr(some)
        rightOperand := match right.operand1:
            | none => "none"
            | some => intStr(some)
        return false
    if ccrOptionalEqual(left.operand2, right.operand2) == false:
        leftOperand := match left.operand2:
            | none => "none"
            | some => intStr(some)
        rightOperand := match right.operand2:
            | none => "none"
            | some => intStr(some)
        return false
    if ccrOptionalEqual(left.operand3, right.operand3) == false:
        leftOperand := match left.operand3:
            | none => "none"
            | some => intStr(some)
        rightOperand := match right.operand3:
            | none => "none"
            | some => intStr(some)
        leftSemantic := match left.semanticOperator:
            | none => "sem none"
            | some => "sem some"
        return false
    if nodeOperatorEqual(left.semanticOperator, right.semanticOperator) == false:
        return false
    if nodeFormatEqual(left.format, right.format) == false:
        return false
    if ccrOptionalEqual(left.typeTerm, right.typeTerm) == false:
        return false
    if ccrOptionalEqual(left.auxiliary, right.auxiliary) == false:
        return false
    if sequenceCount(left.edges) != sequenceCount(right.edges):
        return false
    edgeIndex: int, mut = 0
    while edgeIndex < sequenceCount(left.edges):
        if left.edges[edgeIndex].toNode != right.edges[edgeIndex].toNode:
            return false
        if ccrEdgeKindCode(left.edges[edgeIndex].kind) != ccrEdgeKindCode(right.edges[edgeIndex].kind):
            return false
        edgeIndex += 1
    return true

fn ccrEntriesEqual(left: [Entry], right: [Entry]) -> bool:
    if sequenceCount(left) != sequenceCount(right):
        return false
    position: int, mut = 0
    while position < sequenceCount(left):
        if ccrEntryEqual(left[position], right[position]) == false:
            return false
        position += 1
    return true

fn ccrEntryEqual(left: Entry, right: Entry) -> bool:
    if ccrOptionalEqual(left.variable, right.variable) == false:
        return false
    if left.version != right.version:
        return false
    if ccrOptionalEqual(left.definition, right.definition) == false:
        return false
    if left.liveStart != right.liveStart || left.liveEnd != right.liveEnd:
        return false
    if left.flags != right.flags:
        return false
    if ccrEntryIdentityCode(left.identity) != ccrEntryIdentityCode(right.identity):
        return false
    if ccrEntryIdentityId(left.identity) != ccrEntryIdentityId(right.identity):
        return false
    if ccrEntryRecipeCode(left.recipe) != ccrEntryRecipeCode(right.recipe):
        return false
    if ccrEntryAuthorityCode(left.authority) != ccrEntryAuthorityCode(right.authority):
        return false
    if ccrEntryLocationCode(left.location) != ccrEntryLocationCode(right.location):
        return false
    if ccrOptionalEqual(left.locationRef, right.locationRef) == false:
        return false
    if ccrEntryPersistenceCode(left.persistence) != ccrEntryPersistenceCode(right.persistence):
        return false
    return ccrEntryReplicabilityCode(left.replicability) == ccrEntryReplicabilityCode(right.replicability)

fn ccrCasesEqual(left: [DFMatchCase], right: [DFMatchCase]) -> bool:
    if sequenceCount(left) != sequenceCount(right):
        return false
    position: int, mut = 0
    while position < sequenceCount(left):
        if left[position].value != right[position].value:
            return false
        if ccrCaseKindCode(left[position].kind) != ccrCaseKindCode(right[position].kind):
            return false
        if ccrOptionalEqual(left[position].stringIndex, right[position].stringIndex) == false:
            return false
        if left[position].target != right[position].target:
            return false
        if left[position].flags != right[position].flags:
            return false
        position += 1
    return true

fn ccrTypesEqual(unit: &CcrUnit, types: &CcrTypes) -> bool:
    if sequenceCount(unit.typeRows) != sequenceCount(types.rows):
        return false
    if sequenceCount(unit.typeTerms) != sequenceCount(types.terms):
        return false
    position: int, mut = 0
    while position < sequenceCount(unit.typeRows):
        if unit.typeRows[position].kind != types.rows[position].kind:
            return false
        if unit.typeRows[position].data != types.rows[position].data:
            return false
        if unit.typeRows[position].extra != types.rows[position].extra:
            return false
        position += 1
    position = 0
    while position < sequenceCount(unit.typeTerms):
        if unit.typeTerms[position].tag != types.terms[position].tag:
            return false
        if unit.typeTerms[position].a != types.terms[position].a:
            return false
        if unit.typeTerms[position].b != types.terms[position].b:
            return false
        if unit.typeTerms[position].c != types.terms[position].c:
            return false
        if unit.typeTerms[position].d != types.terms[position].d:
            return false
        position += 1
    return true

fn ccrInterfacesEqual(unit: &CcrUnit, interfaces: &CcrInterfaces) -> bool:
    if sequenceCount(unit.nativeEntries) != sequenceCount(interfaces.nativeEntries):
        return false
    if sequenceCount(unit.shapes) != sequenceCount(interfaces.shapes):
        return false
    if sequenceCount(unit.interfaces) != sequenceCount(interfaces.interfaces):
        return false
    if sequenceCount(unit.implEdges) != sequenceCount(interfaces.implEdges):
        return false
    if sequenceCount(unit.methods) != sequenceCount(interfaces.methods):
        return false
    nativeIndex: int, mut = 0
    while nativeIndex < sequenceCount(unit.nativeEntries):
        left := unit.nativeEntries[nativeIndex]
        right := interfaces.nativeEntries[nativeIndex]
        if left.atomClass != right.atomClass || left.typeRow != right.typeRow:
            return false
        if left.name != right.name || left.literalCode != right.literalCode:
            return false
        if left.operations != right.operations:
            return false
        nativeIndex += 1
    shapeIndex: int, mut = 0
    while shapeIndex < sequenceCount(unit.shapes):
        if unit.shapes[shapeIndex].name != interfaces.shapes[shapeIndex].name:
            return false
        if unit.shapes[shapeIndex].term != interfaces.shapes[shapeIndex].term:
            return false
        shapeIndex += 1
    interfaceIndex: int, mut = 0
    while interfaceIndex < sequenceCount(unit.interfaces):
        if ccrInterfaceEqual(unit.interfaces[interfaceIndex], interfaces.interfaces[interfaceIndex]) == false:
            return false
        interfaceIndex += 1
    implIndex: int, mut = 0
    while implIndex < sequenceCount(unit.implEdges):
        if unit.implEdges[implIndex].traitName != interfaces.implEdges[implIndex].traitName:
            return false
        if unit.implEdges[implIndex].typeName != interfaces.implEdges[implIndex].typeName:
            return false
        implIndex += 1
    methodIndex: int, mut = 0
    while methodIndex < sequenceCount(unit.methods):
        if unit.methods[methodIndex].typeName != interfaces.methods[methodIndex].typeName:
            return false
        if unit.methods[methodIndex].methodName != interfaces.methods[methodIndex].methodName:
            return false
        if unit.methods[methodIndex].mangledName != interfaces.methods[methodIndex].mangledName:
            return false
        methodIndex += 1
    return true

fn ccrInterfaceEqual(left: InterfaceEntry, right: InterfaceEntry) -> bool:
    if left.name != right.name || left.genericCount != right.genericCount:
        return false
    if sequenceCount(left.methods) != sequenceCount(right.methods):
        return false
    position: int, mut = 0
    while position < sequenceCount(left.methods):
        if ccrMethodEqual(left.methods[position], right.methods[position]) == false:
            return false
        position += 1
    return true

fn ccrMethodEqual(left: MethodRecord, right: MethodRecord) -> bool:
    if left.name != right.name || left.parameterCount != right.parameterCount:
        return false
    if left.selfMode != right.selfMode || left.returnTerm != right.returnTerm:
        return false
    if sequenceCount(left.parameterTerms) != sequenceCount(right.parameterTerms):
        return false
    if sequenceCount(left.parameterCodes) != sequenceCount(right.parameterCodes):
        return false
    position: int, mut = 0
    while position < sequenceCount(left.parameterTerms):
        if left.parameterTerms[position] != right.parameterTerms[position]:
            return false
        position += 1
    position = 0
    while position < sequenceCount(left.parameterCodes):
        if left.parameterCodes[position] != right.parameterCodes[position]:
            return false
        position += 1
    return true

fn ccrSymbolsEqual(unit: &CcrUnit, symbols: &CcrSymbols) -> bool:
    if sequenceCount(unit.globals) != sequenceCount(symbols.globals):
        return false
    if sequenceCount(unit.functions) != sequenceCount(symbols.functions):
        return false
    // The writer drops repeated constants, so the expectation is the distinct list, not the input list.
    if ccrConstantsEqual(unit.stringConstants, symbols.stringConstants) == false:
        return false
    if sequenceCount(unit.structs) != sequenceCount(symbols.structs):
        return false
    if sequenceCount(unit.enums) != sequenceCount(symbols.enums):
        return false
    if sequenceCount(unit.metadata) != sequenceCount(symbols.metadata):
        return false
    position: int, mut = 0
    while position < sequenceCount(unit.globals):
        if unit.globals[position].name != symbols.globals[position].name:
            return false
        if unit.globals[position].typeId != symbols.globals[position].typeId:
            return false
        if unit.globals[position].initialValue != symbols.globals[position].initialValue:
            return false
        position += 1
    position = 0
    while position < sequenceCount(unit.functions):
        if ccrFunctionEqual(unit.functions[position], symbols.functions[position]) == false:
            return false
        position += 1
    position = 0
    while position < sequenceCount(unit.stringConstants):
        if unit.stringConstants[position] != symbols.stringConstants[position]:
            return false
        position += 1
    position = 0
    while position < sequenceCount(unit.metadata):
        if unit.metadata[position].key != symbols.metadata[position].key:
            return false
        if streq(unit.metadata[position].data, symbols.metadata[position].data) == 0:
            return false
        position += 1
    if ccrStructsEqual(unit.structs, symbols.structs) == false:
        return false
    if ccrEnumsEqual(unit.enums, symbols.enums) == false:
        return false
    // The name index is derived from the function table, so its expectation is computed here from the same unit: one entry per
    // function, in order, hashing the name's text. A file whose index disagrees with its symbols would answer lookups with the
    // wrong slot, and nothing else in the file would show it.
    if sequenceCount(symbols.names) != sequenceCount(unit.functions):
        return false
    position = 0
    while position < sequenceCount(unit.functions):
        entry := symbols.names[position]
        if entry.name != unit.functions[position].record.name:
            return false
        if entry.target != position:
            return false
        if entry.hash != textHash(unit.strings[entry.name]):
            return false
        position += 1
    return true

fn ccrFunctionEqual(left: CcrFunction, right: CcrFunction) -> bool:
    if left.record.name != right.record.name:
        return false
    if left.record.paramCount != right.record.paramCount:
        return false
    if left.record.returnType != right.record.returnType:
        return false
    if left.record.instructionStart != right.record.instructionStart:
        return false
    if left.record.instructionCount != right.record.instructionCount:
        return false
    if left.record.firstEntry != right.record.firstEntry:
        return false
    if left.record.lastEntry != right.record.lastEntry:
        return false
    if ccrIntsEqual(left.parameterEntries, right.parameterEntries) == false:
        return false
    if ccrIntsEqual(left.parameterTypes, right.parameterTypes) == false:
        return false
    if sequenceCount(left.variables) != sequenceCount(right.variables):
        return false
    position: int, mut = 0
    while position < sequenceCount(left.variables):
        if left.variables[position].name != right.variables[position].name:
            return false
        if left.variables[position].typeId != right.variables[position].typeId:
            return false
        position += 1
    return true

fn ccrIntsEqual(left: [int], right: [int]) -> bool:
    return sequenceEqual(left, right, fn(one: int, other: int): one == other)

fn ccrStructsEqual(left: [StructTableEntry], right: [StructTableEntry]) -> bool:
    if sequenceCount(left) != sequenceCount(right):
        return false
    position: int, mut = 0
    while position < sequenceCount(left):
        if left[position].name != right[position].name:
            return false
        if sequenceCount(left[position].fields) != sequenceCount(right[position].fields):
            return false
        fieldIndex: int, mut = 0
        while fieldIndex < sequenceCount(left[position].fields):
            if left[position].fields[fieldIndex].name != right[position].fields[fieldIndex].name:
                return false
            if left[position].fields[fieldIndex].typeId != right[position].fields[fieldIndex].typeId:
                return false
            fieldIndex += 1
        position += 1
    return true

fn ccrEnumsEqual(left: [EnumTableEntry], right: [EnumTableEntry]) -> bool:
    if sequenceCount(left) != sequenceCount(right):
        return false
    position: int, mut = 0
    while position < sequenceCount(left):
        if left[position].name != right[position].name:
            return false
        if sequenceCount(left[position].variants) != sequenceCount(right[position].variants):
            return false
        variantIndex: int, mut = 0
        while variantIndex < sequenceCount(left[position].variants):
            if ccrVariantEqual(left[position].variants[variantIndex], right[position].variants[variantIndex]) == false:
                return false
            variantIndex += 1
        position += 1
    return true

fn ccrVariantEqual(left: EnumVariant, right: EnumVariant) -> bool:
    if left.name != right.name:
        return false
    if ccrEnumPayloadKindCode(left.payloadKind) != ccrEnumPayloadKindCode(right.payloadKind):
        return false
    return ccrIntsEqual(left.payloadTypes, right.payloadTypes)

// Compare the constants the writer actually produces with what the reader returned.
fn ccrConstantsEqual(indices: [int], read: [int]) -> bool:
    expected := ccrDistinctConstants(indices)
    if sequenceCount(expected) != sequenceCount(read):
        return false
    position: int, mut = 0
    while position < sequenceCount(expected):
        if expected[position] != read[position]:
            return false
        position += 1
    return true
