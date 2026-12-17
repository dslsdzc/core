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
    result := ccrRoundTripInner(unit)
    catch:
        | _ =>
            return false
    return result

@[!pub]
fn ccrRoundTripBytes(unit: &CcrUnit, bytes: string) -> bool:
    result := ccrRoundTripBytesInner(unit, bytes)
    catch:
        | _ =>
            return false
    return result

fn ccrRoundTripBytesInner(unit: &CcrUnit, bytes: string) -> bool:
    header := ccrReadHeader(bytes)
    // The header flag word is data too: a unit that says one thing and a file that reports another are not the same file, even
    // if every table below matches.
    if header.flags != unit.flags:
        return false
    if ccrComparable(unit, bytes, &header) == false:
        return false
    return true

fn ccrRoundTripInner(unit: &CcrUnit) -> bool:
    writer: CcrWriter, mut = newCcrWriter()
    ccrWriteFile(&mut writer, unit)
    bytes := ccrFinish(&writer)
    header := ccrReadHeader(bytes)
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
    stringsSegment := match ccrSegmentOf(header, CCR_V13_SEG_STR):
        | none => return false
        | found => found
    strings := ccrReadStrings(bytes, stringsSegment)
    if ccrStringsEqual(unit.strings, strings) == false:
        return false

    typeSegment := match ccrSegmentOf(header, CCR_V13_SEG_TYPE):
        | none => return false
        | found => found
    types := ccrReadTypes(bytes, typeSegment)
    if ccrTypesEqual(unit, &types) == false:
        return false

    nodeSegment := match ccrSegmentOf(header, CCR_V13_SEG_NOD):
        | none => return false
        | found => found
    nodeRecords := ccrReadNodes(bytes, nodeSegment)
    edgeSegment := match ccrSegmentOf(header, CCR_V13_SEG_EDG):
        | none => return false
        | found => found
    edgeRecords := ccrReadEdgeRecords(bytes, edgeSegment)
    nodes := ccrAttachEdges(nodeRecords, edgeRecords)
    if ccrNodesEqual(unit.nodes, nodes) == false:
        return false

    entrySegment := match ccrSegmentOf(header, CCR_V13_SEG_ENT):
        | none => return false
        | found => found
    entries := ccrReadEntries(bytes, entrySegment)
    if ccrEntriesEqual(unit.entries, entries) == false:
        return false

    caseSegment := match ccrSegmentOf(header, CCR_V13_SEG_CASE):
        | none => return false
        | found => found
    cases := ccrReadCases(bytes, caseSegment)
    if ccrCasesEqual(unit.cases, cases) == false:
        return false

    ifaceSegment := match ccrSegmentOf(header, CCR_V13_SEG_IFACE):
        | none => return false
        | found => found
    interfaces := ccrReadInterfaces(bytes, ifaceSegment)
    if ccrInterfacesEqual(unit, &interfaces) == false:
        return false

    symSegment := match ccrSegmentOf(header, CCR_V13_SEG_SYM):
        | none => return false
        | found => found
    symbols := ccrReadSymbols(bytes, symSegment)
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
    for position in 0..sequenceCount(left):
        if ccrNodeEqual(left[position], right[position]) == false:
            return false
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
    for edgeIndex in 0..sequenceCount(left.edges):
        if left.edges[edgeIndex].toNode != right.edges[edgeIndex].toNode:
            return false
        if ccrEdgeKindCode(left.edges[edgeIndex].kind) != ccrEdgeKindCode(right.edges[edgeIndex].kind):
            return false
    return true

fn ccrEntriesEqual(left: [Entry], right: [Entry]) -> bool:
    if sequenceCount(left) != sequenceCount(right):
        return false
    for position in 0..sequenceCount(left):
        if ccrEntryEqual(left[position], right[position]) == false:
            return false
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
    for position in 0..sequenceCount(left):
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
    return true

fn ccrTypesEqual(unit: &CcrUnit, types: &CcrTypes) -> bool:
    if sequenceCount(unit.typeRows) != sequenceCount(types.rows):
        return false
    if sequenceCount(unit.typeTerms) != sequenceCount(types.terms):
        return false
    for position in 0..sequenceCount(unit.typeRows):
        if unit.typeRows[position].kind != types.rows[position].kind:
            return false
        if unit.typeRows[position].data != types.rows[position].data:
            return false
        if unit.typeRows[position].extra != types.rows[position].extra:
            return false
    for position in 0..sequenceCount(unit.typeTerms):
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
    for nativeIndex in 0..sequenceCount(unit.nativeEntries):
        left := unit.nativeEntries[nativeIndex]
        right := interfaces.nativeEntries[nativeIndex]
        if left.atomClass != right.atomClass || left.typeRow != right.typeRow:
            return false
        if left.name != right.name || left.literalCode != right.literalCode:
            return false
        if left.operations != right.operations:
            return false
    for shapeIndex in 0..sequenceCount(unit.shapes):
        if unit.shapes[shapeIndex].name != interfaces.shapes[shapeIndex].name:
            return false
        if unit.shapes[shapeIndex].term != interfaces.shapes[shapeIndex].term:
            return false
    for interfaceIndex in 0..sequenceCount(unit.interfaces):
        if ccrInterfaceEqual(unit.interfaces[interfaceIndex], interfaces.interfaces[interfaceIndex]) == false:
            return false
    for implIndex in 0..sequenceCount(unit.implEdges):
        if unit.implEdges[implIndex].traitName != interfaces.implEdges[implIndex].traitName:
            return false
        if unit.implEdges[implIndex].typeName != interfaces.implEdges[implIndex].typeName:
            return false
    for methodIndex in 0..sequenceCount(unit.methods):
        if unit.methods[methodIndex].typeName != interfaces.methods[methodIndex].typeName:
            return false
        if unit.methods[methodIndex].methodName != interfaces.methods[methodIndex].methodName:
            return false
        if unit.methods[methodIndex].mangledName != interfaces.methods[methodIndex].mangledName:
            return false
    return true

fn ccrInterfaceEqual(left: InterfaceEntry, right: InterfaceEntry) -> bool:
    if left.name != right.name || left.genericCount != right.genericCount:
        return false
    if sequenceCount(left.methods) != sequenceCount(right.methods):
        return false
    for position in 0..sequenceCount(left.methods):
        if ccrMethodEqual(left.methods[position], right.methods[position]) == false:
            return false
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
    for position in 0..sequenceCount(left.parameterTerms):
        if left.parameterTerms[position] != right.parameterTerms[position]:
            return false
    for position in 0..sequenceCount(left.parameterCodes):
        if left.parameterCodes[position] != right.parameterCodes[position]:
            return false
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
    for position in 0..sequenceCount(unit.globals):
        if unit.globals[position].name != symbols.globals[position].name:
            return false
        if unit.globals[position].typeId != symbols.globals[position].typeId:
            return false
        if unit.globals[position].initialValue != symbols.globals[position].initialValue:
            return false
    for position in 0..sequenceCount(unit.functions):
        if ccrFunctionEqual(unit.functions[position], symbols.functions[position]) == false:
            return false
    for position in 0..sequenceCount(unit.stringConstants):
        if unit.stringConstants[position] != symbols.stringConstants[position]:
            return false
    for position in 0..sequenceCount(unit.metadata):
        if unit.metadata[position].key != symbols.metadata[position].key:
            return false
        if streq(unit.metadata[position].data, symbols.metadata[position].data) == 0:
            return false
    if ccrStructsEqual(unit.structs, symbols.structs) == false:
        return false
    if ccrEnumsEqual(unit.enums, symbols.enums) == false:
        return false
    // The name index is derived from the function table, so its expectation is computed here from the same unit: one entry per
    // function, in order, hashing the name's text. A file whose index disagrees with its symbols would answer lookups with the
    // wrong slot, and nothing else in the file would show it.
    if sequenceCount(symbols.names) != sequenceCount(unit.functions):
        return false
    for position in 0..sequenceCount(unit.functions):
        entry := symbols.names[position]
        if entry.name != unit.functions[position].record.name:
            return false
        if entry.target != position:
            return false
        if entry.hash != textHash(unit.strings[entry.name]):
            return false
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
    for position in 0..sequenceCount(left.variables):
        if left.variables[position].name != right.variables[position].name:
            return false
        if left.variables[position].typeId != right.variables[position].typeId:
            return false
    return true

fn ccrIntsEqual(left: [int], right: [int]) -> bool:
    return sequenceEqual(left, right, fn(one: int, other: int): one == other)

fn ccrStructsEqual(left: [StructTableEntry], right: [StructTableEntry]) -> bool:
    if sequenceCount(left) != sequenceCount(right):
        return false
    for position in 0..sequenceCount(left):
        if left[position].name != right[position].name:
            return false
        if sequenceCount(left[position].fields) != sequenceCount(right[position].fields):
            return false
        for fieldIndex in 0..sequenceCount(left[position].fields):
            if left[position].fields[fieldIndex].name != right[position].fields[fieldIndex].name:
                return false
            if left[position].fields[fieldIndex].typeId != right[position].fields[fieldIndex].typeId:
                return false
    return true

fn ccrEnumsEqual(left: [EnumTableEntry], right: [EnumTableEntry]) -> bool:
    if sequenceCount(left) != sequenceCount(right):
        return false
    for position in 0..sequenceCount(left):
        if left[position].name != right[position].name:
            return false
        if sequenceCount(left[position].variants) != sequenceCount(right[position].variants):
            return false
        for variantIndex in 0..sequenceCount(left[position].variants):
            if ccrVariantEqual(left[position].variants[variantIndex], right[position].variants[variantIndex]) == false:
                return false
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
    for position in 0..sequenceCount(expected):
        if expected[position] != read[position]:
            return false
    return true
