// === ccr_emit.cr ===
// Serializing one unit: the eight segments in their canonical order.
//
// The order is the format's, not the writer's convenience: STR first because every later segment refers to its indices,
// TYPE before SYM because symbols refer to type rows, and CASE last so every target and string it references is already
// present when it is read. A segment is written as start → body → end, where `end` patches its offset and size into the
// table written by `ccrBeginFile`.
//
// The unit is the input: a finished set of tables. Nothing here decides what a record means or computes an id — that is the
// front end's work; this file only decides where the tables go, and in which order, so that a mismatch between the format
// and the pipeline appears here rather than in a reader.

import @std fmt
import ccr_iface
import ccr_schema
import ccr_symbol
import ccr_type
import ccr_write

// One function's symbol record plus the variable-length parts that follow it.
type CcrFunction = <
    record: FunctionRecord
    parameterEntries: [int]
    parameterTypes: [int]
    variables: [VariableDecl]
>

// Everything one unit contributes to its file.
type CcrUnit = <
    flags: int
    strings: [string]
    typeRows: [TypeRow]
    typeTerms: [TypeTerm]
    nativeEntries: [NativeInterfaceEntry]
    shapes: [ShapeEntry]
    interfaces: [InterfaceEntry]
    implEdges: [ImplEdge]
    methods: [MethodTableEntry]
    globals: [GlobalDecl]
    functions: [CcrFunction]
    stringConstants: [int]
    structs: [StructTableEntry]
    enums: [EnumTableEntry]
    metadata: [OptionalMetadata]
    nodes: [DFNode]
    entries: [Entry]
    cases: [DFMatchCase]
>

// The encoding layer's typed output: the encoded unit and the source closure it
// was derived from. The source identity is kept beside the tables for later
// attestation; it is not itself an encoding table.
type EncodingInput = <
    unit: CcrUnit
    sourceIdentity: SourceClosureIdentity
    mapping: MappingPlan
    mappingReceipt: MappingReceipt
    // Canonical identity of the encoded input, computed once when the input is
    // constructed.
    encodingKey: string
>

// Write one unit. False means a record in the unit could not be represented, and the file must not be used.
@[!pub]
fn ccrWriteFile(writer: &mut CcrWriter, unit: &CcrUnit) -> bool:
    ccrBeginFile(writer, unit.flags)
    ccrWriteStrings(writer, unit)
    ccrWriteTypes(writer, unit)
    if ccrWriteInterfaces(writer, unit) == false:
        return false
    if ccrWriteSymbols(writer, unit) == false:
        return false
    if ccrWriteNodes(writer, unit) == false:
        return false
    if ccrWriteEntries(writer, unit) == false:
        return false
    ccrWriteEdges(writer, unit)
    ccrWriteCases(writer, unit)
    return true

// STR: `[count][{len, data}]`.
fn ccrWriteStrings(writer: &mut CcrWriter, unit: &CcrUnit):
    start := ccrBeginSegment(writer)
    countOffset := ccrBeginStringTable(writer)
    for text in unit.strings:
        ccrPutString(writer, text)
    ccrEndStringTable(writer, countOffset, sequenceCount(unit.strings))
    ccrEndSegment(writer, CCR_V12_SEG_STR, start)

// TYPE: rows, then terms. Both tables come with their own counts because the segment holds two tables rather than one.
fn ccrWriteTypes(writer: &mut CcrWriter, unit: &CcrUnit):
    start := ccrBeginSegment(writer)
    rowWriter := fn(w: &mut CcrWriter, row: TypeRow):
        ccrPutTypeRow(w, &row)
    ccrWriteCounted(writer, unit.typeRows, rowWriter)
    termWriter := fn(w: &mut CcrWriter, term: TypeTerm):
        ccrPutTypeTerm(w, &term)
    ccrWriteCounted(writer, unit.typeTerms, termWriter)
    ccrEndSegment(writer, CCR_V12_SEG_TYPE, start)

// IFACE: the five tables, then the interface offset table.
fn ccrWriteInterfaces(writer: &mut CcrWriter, unit: &CcrUnit) -> bool:
    start := ccrBeginSegment(writer)
    nativeWriter := fn(w: &mut CcrWriter, entry: NativeInterfaceEntry):
        ccrPutNativeEntry(w, &entry)
    ccrWriteCounted(writer, unit.nativeEntries, nativeWriter)
    shapeWriter := fn(w: &mut CcrWriter, entry: ShapeEntry):
        ccrPutShape(w, &entry)
    ccrWriteCounted(writer, unit.shapes, shapeWriter)

    interfacesOffset := ccrBeginInterfaces(writer)
    interfaceOffsets: [int], mut = []
    for entry in unit.interfaces:
        interfaceOffsets = [...interfaceOffsets, ccrLength(writer)]
        if ccrPutInterface(writer, &entry) == false:
            return false
    ccrEndInterfaces(writer, interfacesOffset, sequenceCount(unit.interfaces))

    implEdgeWriter := fn(w: &mut CcrWriter, edge: ImplEdge):
        ccrPutImplEdge(w, &edge)
    ccrWriteCounted(writer, unit.implEdges, implEdgeWriter)
    methodWriter := fn(w: &mut CcrWriter, entry: MethodTableEntry):
        ccrPutMethodTableEntry(w, &entry)
    ccrWriteCounted(writer, unit.methods, methodWriter)

    ccrPutOffsetTable(writer, interfaceOffsets)
    ccrEndSegment(writer, CCR_V12_SEG_IFACE, start)
    return true

// SYM: globals, functions, string constants, structs, enums, optional metadata, function offsets, name index.
fn ccrWriteSymbols(writer: &mut CcrWriter, unit: &CcrUnit) -> bool:
    start := ccrBeginSegment(writer)
    globalWriter := fn(w: &mut CcrWriter, declaration: GlobalDecl):
        ccrPutGlobal(w, &declaration)
    ccrWriteCounted(writer, unit.globals, globalWriter)
    functionsOffset := ccrBeginFunctions(writer)
    functionOffsets: [int], mut = []
    names: NameIndex, mut = newNameIndex()
    written: int, mut = 0
    for function in unit.functions:
        functionOffsets = [...functionOffsets, ccrLength(writer)]
        if ccrPutFunction(writer, &function.record, function.parameterEntries, function.parameterTypes, function.variables) == false:
            return false
        names = addFunctionName(names, unit, function.record.name, written)
        written += 1
    ccrEndFunctions(writer, functionsOffset, written)
    constantsOffset := ccrBeginStringConstants(writer)
    constantCount := ccrPutDistinctStringConstants(writer, unit.stringConstants)
    ccrEndStringConstants(writer, constantsOffset, constantCount)
    structWriter := fn(w: &mut CcrWriter, entry: StructTableEntry):
        ccrPutStruct(w, &entry)
    ccrWriteCounted(writer, unit.structs, structWriter)
    enumsOffset := ccrBeginEnums(writer)
    for entry in unit.enums:
        if ccrPutEnum(writer, &entry) == false:
            return false
    ccrEndEnums(writer, enumsOffset, sequenceCount(unit.enums))
    metadataWriter := fn(w: &mut CcrWriter, entry: OptionalMetadata):
        ccrPutOptionalMetadata(w, &entry)
    ccrWriteCounted(writer, unit.metadata, metadataWriter)
    ccrPutOffsetTable(writer, functionOffsets)
    ccrPutNameIndexTable(writer, &names)
    ccrEndSegment(writer, CCR_V12_SEG_SYM, start)
    return true

// A function's name added to the index. The hash is of the text, because that is what a reader has when it asks "where is
// `foo`" — it does not have a string index until it has found the name.
fn addFunctionName(index: NameIndex, unit: &CcrUnit, nameIndex: int, target: int) -> NameIndex:
    names: NameIndex, mut = index
    text := unit.strings[nameIndex]
    nameIndexAdd(&mut names, nameIndex, textHash(text), target)
    return names

// NOD: every node, with the edge range computed by `ccrEdgeRangesOf`.
//
// A graph whose edges cannot be laid out contiguously is refused rather than written with an empty table: an empty node
// table would be a file that loads and means something else, which is the one outcome a serializer must not produce.
fn ccrWriteNodes(writer: &mut CcrWriter, unit: &CcrUnit) -> bool:
    ranges := ccrEdgeRangesOf(unit.nodes)
    match ranges:
        | none => return false
        | computed =>
            start := ccrBeginSegment(writer)
            offset := ccrBeginNodes(writer)
            nodeIndex: int, mut = 0
            while nodeIndex < sequenceCount(unit.nodes):
                ccrPutNode(writer, unit.nodes[nodeIndex], computed[nodeIndex])
                nodeIndex += 1
            ccrEndNodes(writer, offset, sequenceCount(unit.nodes))
            ccrEndSegment(writer, CCR_V12_SEG_NOD, start)
            return true

// ENT: every entry, in the order the front end produced them (function blocks, then the anonymous tail).
fn ccrWriteEntries(writer: &mut CcrWriter, unit: &CcrUnit) -> bool:
    for entry in unit.entries:
        if ccrEntryWritable(&entry) == false:
            return false
    start := ccrBeginSegment(writer)
    offset := ccrBeginEntries(writer)
    for entry in unit.entries:
        ccrPutEntry(writer, &entry)
    ccrEndEntries(writer, offset, sequenceCount(unit.entries))
    ccrEndSegment(writer, CCR_V12_SEG_ENT, start)
    return true

// EDG: grouped by node, in the same order `ccrEdgeRangesOf` counted — which is now the order the node holds them, because the
// node owns its edges.
fn ccrWriteEdges(writer: &mut CcrWriter, unit: &CcrUnit):
    start := ccrBeginSegment(writer)
    offset := ccrBeginEdges(writer)
    total: int, mut = 0
    for node in unit.nodes:
        for edge in node.edges:
            ccrPutEdge(writer, edge.toNode, edge.kind)
            total += 1
    ccrEndEdges(writer, offset, total)
    ccrEndSegment(writer, CCR_V12_SEG_EDG, start)

// CASE: last, because every target and string it references is already present.
fn ccrWriteCases(writer: &mut CcrWriter, unit: &CcrUnit):
    start := ccrBeginSegment(writer)
    caseWriter := fn(w: &mut CcrWriter, arm: DFMatchCase):
        ccrPutCase(w, &arm)
    ccrWriteCounted(writer, unit.cases, caseWriter)
    ccrEndSegment(writer, CCR_V12_SEG_CASE, start)
