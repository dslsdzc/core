// === ccr_read.cr ===
// Reading a `.ccr` file back: the frame, then the segment a caller asks for.
//
// Reading is the other half of the format contract. The writer's job is to produce bytes a reader agrees with; this file is
// where that agreement is checked at the coarsest level — magic, version, table shape, and the extent of every segment — before
// a single record is decoded. A file that fails any of these checks is rejected whole; there is no partial load and no
// "repair", because a half-loaded graph is a different program that happens to start.
//
// Refused without interpretation: any version other than v13. The version decides the byte order and the record
// layouts, so a reader that guessed would produce plausible nonsense.

import byteOps
import @std fmt
import ccr_opcode
import ccr_records
import ccr_schema

enum CcrReadError:
    | Header
    | Segment(<tag: int>)
    | Malformed

// A position over a segment's bytes.
//
// Records are read in the order they were written, so a reader and its writer line up field for field: no reader names an
// offset, and the two functions can be read side by side to see that they agree. What a caller must check before reading is the
// segment's extent — `4 + count * recordSize == size` — and then every read here is inside the segment.
type CcrCursor = <
    bytes: string
    position: int
    end: int
>

@[!pub]
fn ccrCursorAt(bytes: string, position: int, end: int) -> CcrCursor:
    return <bytes, position, end>

// A run of four-byte values. A run whose length runs past the segment is refused before any of it is read.
@[!pub]
fn ccrTakeList(cursor: &mut CcrCursor, count: int) -> [int]:
    if count < 0 || cursor.position + count * 4 > cursor.end:
        return Err CcrReadError::Malformed
    values: [int], mut = []
    for _ in 0..count:
        values = [...values, ccrTake(cursor, ccrWireField())]
    return values

// A run of bytes whose length was read separately.
@[!pub]
fn ccrTakeBytes(cursor: &mut CcrCursor, length: int) -> string:
    if length < 0 || cursor.position + length > cursor.end:
        return Err CcrReadError::Malformed
    text := substr(cursor.bytes, cursor.position, length)
    cursor.position += length
    return text

// The next field.
@[!pub]
fn ccrTake(cursor: &mut CcrCursor, spec: FieldSpec) -> int:
    value := decodeField(cursor.bytes, cursor.position, spec)
    cursor.position += spec.digits
    return value

// The next eight-byte field, which the format uses for values and for `src1`.
@[!pub]
fn ccrTakeWide(cursor: &mut CcrCursor) -> int:
    return ccrTake(cursor, bigEndianField(8))

@[!pub]
fn ccrTakeOptional(cursor: &mut CcrCursor) -> int?:
    return ccrOperandFrom(ccrTake(cursor, signedBigEndianField(4)))


// One segment's extent in the file.
type CcrSegment = <
    tag: int
    offset: int
    size: int
>

// The file's frame: the version, the header flags, and the eight segment extents.
and CcrHeader = <
    version: int
    flags: int
    segments: [CcrSegment]
>

// Read and validate the frame.
//
// `none` is the answer for every malformed shape: wrong magic, an unknown version, a table that does not hold eight entries in
// canonical order, a segment outside the file, segments that overlap or that leave bytes unaccounted for. One result for all of
// them is deliberate — a caller's only sane reaction is to reject the file, and a finer answer would tempt it to continue.
@[!pub]
fn ccrReadHeader(bytes: string) -> CcrHeader:
    total := strlen(bytes)
    if total < CCR_V13_HEADER_BYTES:
        return Err CcrReadError::Header
    if streq(substr(bytes, 0, 4), CCR_V13_MAGIC_TEXT) == 0:
        return Err CcrReadError::Header
    version := decodeField(bytes, 4, ccrWireField())
    if version != CCR_V13_VERSION:
        return Err CcrReadError::Header
    segmentCount := decodeField(bytes, 8, ccrWireField())
    if segmentCount != CCR_V13_SEG_COUNT:
        return Err CcrReadError::Header
    flags := decodeField(bytes, 12, ccrWireField())
    bodyStart := CCR_V13_HEADER_BYTES + CCR_V13_SEG_COUNT * CCR_V13_SEGMENT_ENTRY_BYTES
    segments: [CcrSegment], mut = []
    previousEnd: int, mut = bodyStart
    for tag in 1..=CCR_V13_SEG_COUNT:
        entry := CCR_V13_HEADER_BYTES + (tag - 1) * CCR_V13_SEGMENT_ENTRY_BYTES
        if decodeField(bytes, entry, ccrWireField()) != tag:
            return Err CcrReadError::Header
        offset := decodeField(bytes, entry + 4, ccrWireField())
        size := decodeField(bytes, entry + 8, ccrWireField())
        if offset < previousEnd:
            return Err CcrReadError::Header
        if size < 0 || offset + size > total:
            return Err CcrReadError::Header
        segments = [...segments, <tag: tag, offset: offset, size: size>]
        previousEnd = offset + size
    // Every byte after the table must belong to a segment. Trailing bytes would mean the frame and the bodies disagree about
    // how long the file is, and a reader that ignored them could load a truncated body without noticing.
    if previousEnd != total:
        return Err CcrReadError::Header
    return <version, flags, segments>

// The extent of one segment, or `none` when the header has no such tag.
//
// The extent is returned instead of a copy: a segment of a large unit is not something to duplicate before it is decoded.
@[!pub]
fn ccrSegmentOf(header: &CcrHeader, tag: int) -> CcrSegment?:
    for segment in header.segments:
        if segment.tag == tag:
            return segment
    return none


// Read every record of a counted table.
//
// The eight segments share one shape: a count, then records, then the segment ends. The shape is stated once here and the
// record itself is a parameter — a function that takes the cursor and returns the decoded record, or `none` when the bytes do
// not describe one. `recordSize` is zero for records whose length is part of the record; otherwise it is the fixed size the
// segment extent must match exactly.
//
// This is where generics and higher-order values do real work: the skeleton is generic in the record type and takes the
// record reader as a value, so a segment reader is its record and nothing else.
@[!pub]
fn ccrReadTable(bytes: string, segment: CcrSegment, recordSize: int, decode: fn(&mut CcrCursor) -> .?) -> [.]:
    end := segment.offset + segment.size
    if segment.offset + 4 > end:
        return Err CcrReadError::Malformed
    cursor: CcrCursor, mut = ccrCursorAt(bytes, segment.offset, end)
    count := ccrTake(&mut cursor, ccrWireField())
    if count < 0:
        return Err CcrReadError::Malformed
    if recordSize > 0 && segment.offset + 4 + count * recordSize != end:
        return Err CcrReadError::Malformed
    items: [.], mut = []
    for taken in 0..count:
        item := match decode(&mut cursor):
            | none =>
                return Err CcrReadError::Malformed
            | found => found
        items = [...items, item]
    if ccrPositionOf(&cursor) != end:
        return Err CcrReadError::Malformed
    return items

// ── segment bodies ──

// A decoded edge record: the target and the kind. The source and the chain position are not stored — they are recovered from
// the node table, which is what `ccrEdgesFromNodes` does.
type CcrEdgeRecord = <
    toNode: int
    kind: DFEdgeKind
>

// STR: `[count][{len, data}]`. The bytes are taken as they are; a string here is a byte buffer with a length, not necessarily
// valid UTF-8, and the format does not require it to be.
@[!pub]
fn ccrReadStrings(bytes: string, segment: CcrSegment) -> [string]:
    decodestring := fn(cursor: &mut CcrCursor) -> string?:
        length := ccrTake(cursor, ccrWireField())
        return ccrTakeBytes(cursor, length)
    return ccrReadTable(bytes, segment, 0, decodestring)


// One node as read from the file, before its edges are attached: the node itself and how many edges follow it.
type CcrNodeRecord = <
    node: DFNode
    edgeCount: int
>

@[!pub]
fn ccrReadNodes(bytes: string, segment: CcrSegment) -> [CcrNodeRecord]:
    end := segment.offset + segment.size
    if segment.offset + 4 > end:
        return Err CcrReadError::Malformed
    count := decodeField(bytes, segment.offset, ccrWireField())
    if count < 0:
        return Err CcrReadError::Malformed
    if segment.offset + 4 + count * 40 != end:
        return Err CcrReadError::Malformed
    cursor: CcrCursor, mut = ccrCursorAt(bytes, segment.offset + 4, end)
    records: [CcrNodeRecord], mut = []
    expectedFirst: int, mut = 0
    for taken in 0..count:
        operation := match ccrOpOfCode(ccrTake(&mut cursor, ccrWireField())):
            | none => return Err CcrReadError::Malformed
            | known => known
        destination := ccrTakeOptional(&mut cursor)
        first := ccrTake(&mut cursor, signedBigEndianField(8))
        second := ccrTakeOptional(&mut cursor)
        third := ccrTakeOptional(&mut cursor)
        typeTerm := ccrTakeOptional(&mut cursor)
        auxiliary := ccrTakeOptional(&mut cursor)
        firstEdge := ccrTake(&mut cursor, ccrWireField())
        edgeCount := ccrTake(&mut cursor, ccrWireField())
        // The runs must be in node order and packed end to end. A gap or an overlap means the writer's range and the reader's
        // count disagree, and one of the two would attach the wrong edges to the wrong node.
        if firstEdge != expectedFirst:
            return Err CcrReadError::Malformed
        if edgeCount < 0:
            return Err CcrReadError::Malformed
        semanticThird := match operation:
            | IROp::Binary => NodeOperator::BinaryOperator(<operator: binOpFromWire(third)>)
            | IROp::Unary => NodeOperator::UnaryOperator(<operator: unOpFromWire(third)>)
            | _ => none
        operandThird := match operation:
            | IROp::Binary | IROp::Unary => none
            | _ => third
        semanticFormat := match operation:
            | IROp::Format => formatFromWire(auxiliary, second)
            | _ => none
        operandSecond := match operation:
            | IROp::Format => none
            | _ => second
        operandAux := match operation:
            | IROp::Format => none
            | _ => auxiliary
        records = [...records, <
            node: <
                operation: operation
                destinationVariable: destination
                operand1: ccrOperandFrom(first)
                operand2: operandSecond
                operand3: operandThird
                semanticOperator: semanticThird
                format: semanticFormat
                typeTerm: typeTerm
                auxiliary: operandAux
                edges: []
            >
            edgeCount: edgeCount
        >]
        expectedFirst += edgeCount
    return records

// Attach the edge runs to the nodes that own them, rebuilding the node sequence the model uses.
//
// Every edge must point forward: the format's layout only makes sense as a forward graph, and an edge pointing backwards would
// have been written outside its node's run. Recovering it silently would give a graph the writer never produced.
@[!pub]
fn ccrAttachEdges(records: [CcrNodeRecord], edges: [CcrEdgeRecord]) -> [DFNode]:
    nodes: [DFNode], mut = []
    position: int, mut = 0
    nodeIndex: int, mut = 0
    for record in records:
        attached: [DFEdge], mut = []
        for taken in 0..record.edgeCount:
            if position >= sequenceCount(edges):
                return Err CcrReadError::Malformed
            edge := edges[position]
            if edge.toNode <= nodeIndex:
                return Err CcrReadError::Malformed
            attached = [...attached, <toNode: edge.toNode, kind: edge.kind>]
            position += 1
        updated := record.node... { edges: attached }
        nodes = [...nodes, updated]
        nodeIndex += 1
    if position != sequenceCount(edges):
        return Err CcrReadError::Malformed
    return nodes

// A wire operand back to the model's optional: `-1` is absence, everything else is a value.
@[!pub]
fn ccrOperandFrom(value: int) -> int?:
    if value == CCR_OPERAND_ABSENT:
        return none
    return value

// EDG: `[count][8B {to_nod, kind}]`, in node order.
@[!pub]
fn ccrReadEdgeRecords(bytes: string, segment: CcrSegment) -> [CcrEdgeRecord]:
    decodeEdgeRecord := fn(cursor: &mut CcrCursor) -> CcrEdgeRecord?:
        target := ccrTake(cursor, ccrWireField())
        kind := match ccrTake(cursor, ccrWireField()):
            | CCR_EDGE_DATA => DFEdgeKind::Data
            | CCR_EDGE_STATE => DFEdgeKind::State
            | _ => return Err CcrReadError::Malformed
        return <toNode: target, kind: kind>
    return ccrReadTable(bytes, segment, 8, decodeEdgeRecord)


@[!pub]
fn ccrReadEntries(bytes: string, segment: CcrSegment) -> [Entry]:
    end := segment.offset + segment.size
    if segment.offset + 4 > end:
        return Err CcrReadError::Malformed
    count := decodeField(bytes, segment.offset, ccrWireField())
    if count < 0:
        return Err CcrReadError::Malformed
    if segment.offset + 4 + count * 56 != end:
        return Err CcrReadError::Malformed
    cursor: CcrCursor, mut = ccrCursorAt(bytes, segment.offset + 4, end)
    entries: [Entry], mut = []
    for taken in 0..count:
        // Fields are taken in the order the writer put them, so the two functions line up.
        variable := ccrTakeOptional(&mut cursor)
        version := ccrTake(&mut cursor, ccrWireField())
        definition := ccrTakeOptional(&mut cursor)
        liveStart := ccrTake(&mut cursor, ccrWireField())
        liveEnd := ccrTake(&mut cursor, ccrWireField())
        flags := ccrTake(&mut cursor, ccrWireField())
        identityKind := ccrTake(&mut cursor, ccrWireField())
        identityId := ccrTake(&mut cursor, ccrWireField())
        identity := match ccrIdentityFrom(identityKind, identityId):
            | none => return Err CcrReadError::Malformed
            | known => known
        recipe := match ccrRecipeFrom(ccrTake(&mut cursor, ccrWireField())):
            | none => return Err CcrReadError::Malformed
            | known => known
        authority := match ccrAuthorityFrom(ccrTake(&mut cursor, ccrWireField())):
            | none => return Err CcrReadError::Malformed
            | known => known
        location := match ccrLocationFrom(ccrTake(&mut cursor, ccrWireField())):
            | none => return Err CcrReadError::Malformed
            | known => known
        locationRef := ccrTakeOptional(&mut cursor)
        persistence := match ccrPersistenceFrom(ccrTake(&mut cursor, ccrWireField())):
            | none => return Err CcrReadError::Malformed
            | known => known
        replicability := match ccrReplicabilityFrom(ccrTake(&mut cursor, ccrWireField())):
            | none => return Err CcrReadError::Malformed
            | known => known
        entries = [...entries, <
            variable: variable
            version: version
            definition: definition
            liveStart: liveStart
            liveEnd: liveEnd
            flags: flags
            identity: identity
            recipe: recipe
            authority: authority
            location: location
            locationRef: locationRef
            persistence: persistence
            replicability: replicability
        >]
    if ccrPositionOf(&cursor) != end:
        return Err CcrReadError::Malformed
    return entries

fn ccrIdentityFrom(kind: int, id: int) -> ExistenceIdentity?:
    return match kind:
        | EXIST_IDENTITY_VAR => ExistenceIdentity::Variable(<variable: id>)
        | EXIST_IDENTITY_NODE => ExistenceIdentity::ConstantNode(<node: id>)
        | EXIST_IDENTITY_EXPR => ExistenceIdentity::ExpressionNode(<node: id>)
        | _ => none

fn ccrRecipeFrom(code: int) -> ExistenceRecipe?:
    return match code:
        | EXIST_RECIPE_RECOMPUTABLE => ExistenceRecipe::Recomputable
        | EXIST_RECIPE_UNRECOMPUTABLE => ExistenceRecipe::Unrecomputable
        | _ => none

fn ccrAuthorityFrom(code: int) -> ExistenceAuthority?:
    return match code:
        | EXIST_AUTHORITY_SINGLE => ExistenceAuthority::Single
        | EXIST_AUTHORITY_SHARED_READONLY => ExistenceAuthority::SharedReadonly
        | EXIST_AUTHORITY_UNRESOLVED => ExistenceAuthority::Unresolved
        | _ => none

fn ccrLocationFrom(code: int) -> ExistenceLocation?:
    return match code:
        | EXIST_LOCATION_UNASSIGNED => ExistenceLocation::Unassigned
        | EXIST_LOCATION_FRAME => ExistenceLocation::Frame
        | EXIST_LOCATION_REGISTER_CLASS => ExistenceLocation::RegisterClass
        | EXIST_LOCATION_SHARED_CELL => ExistenceLocation::SharedCell
        | EXIST_LOCATION_DEVICE_ENDPOINT => ExistenceLocation::DeviceEndpoint
        | EXIST_LOCATION_EXTERNAL_ENDPOINT => ExistenceLocation::ExternalEndpoint
        | _ => none

fn ccrPersistenceFrom(code: int) -> ExistencePersistence?:
    return match code:
        | EXIST_PERSISTENCE_FREE => ExistencePersistence::Free
        | EXIST_PERSISTENCE_TRANSFER_REQUIRED => ExistencePersistence::TransferRequired
        | EXIST_PERSISTENCE_EXTERNALLY_OWNED => ExistencePersistence::ExternallyOwned
        | _ => none

fn ccrReplicabilityFrom(code: int) -> ExistenceReplicability?:
    return match code:
        | EXIST_REPLICABILITY_FREE => ExistenceReplicability::Free
        | EXIST_REPLICABILITY_READONLY_SHARE => ExistenceReplicability::ReadonlyShare
        | EXIST_REPLICABILITY_FORBIDDEN => ExistenceReplicability::Forbidden
        | _ => none

// CASE: `[count][24B {value i64, kind, str_index, target, flags}]`.
@[!pub]
fn ccrReadCases(bytes: string, segment: CcrSegment) -> [DFMatchCase]:
    decodeDFMatchCase := fn(cursor: &mut CcrCursor) -> DFMatchCase?:
        value := ccrTakeWide(cursor)
        kind := match ccrCaseKindFrom(ccrTake(cursor, ccrWireField())):
            | none => return Err CcrReadError::Malformed
            | known => known
        return <
            value: value
            kind: kind
            stringIndex: ccrTakeOptional(cursor)
            target: ccrTake(cursor, ccrWireField())
            flags: ccrTake(cursor, ccrWireField())
        >
    return ccrReadTable(bytes, segment, 24, decodeDFMatchCase)


fn ccrCaseKindFrom(code: int) -> MatchCaseKind?:
    return match code:
        | CCR_CASE_KIND_VALUE => MatchCaseKind::Value
        | CCR_CASE_KIND_ENUM => MatchCaseKind::Enum
        | CCR_CASE_KIND_STRING => MatchCaseKind::String
        | CCR_CASE_KIND_DEFAULT => MatchCaseKind::Default
        | CCR_V13_CASE_KIND_PREDICATE => MatchCaseKind::Predicate
        | _ => none

// The two TYPE tables.
type CcrTypes = <
    rows: [TypeRow]
    terms: [TypeTerm]
>

// TYPE: `[row_count][24B rows][term_count][40B terms]`.
@[!pub]
fn ccrReadTypes(bytes: string, segment: CcrSegment) -> CcrTypes:
    end := segment.offset + segment.size
    if segment.offset + 4 > end:
        return Err CcrReadError::Malformed
    rowCount := decodeField(bytes, segment.offset, ccrWireField())
    if rowCount < 0:
        return Err CcrReadError::Malformed
    position: int, mut = segment.offset + 4
    rows: [TypeRow], mut = []
    for taken in 0..rowCount:
        if position + 24 > end:
            return Err CcrReadError::Malformed
        rows = [...rows, <
            kind: decodeField(bytes, position, bigEndianField(8))
            data: decodeField(bytes, position + 8, bigEndianField(8))
            extra: decodeField(bytes, position + 16, bigEndianField(8))
        >]
        position += 24
    if position + 4 > end:
        return Err CcrReadError::Malformed
    termCount := decodeField(bytes, position, ccrWireField())
    if termCount < 0:
        return Err CcrReadError::Malformed
    position += 4
    terms: [TypeTerm], mut = []
    for taken in 0..termCount:
        if position + 40 > end:
            return Err CcrReadError::Malformed
        terms = [...terms, <
            tag: decodeField(bytes, position, bigEndianField(8))
            a: decodeField(bytes, position + 8, bigEndianField(8))
            b: decodeField(bytes, position + 16, bigEndianField(8))
            c: decodeField(bytes, position + 24, bigEndianField(8))
            d: decodeField(bytes, position + 32, bigEndianField(8))
        >]
        position += 40
    if position != end:
        return Err CcrReadError::Malformed
    return <rows, terms>

// ── IFACE ──

// The IFACE segment: five tables and the interface offset table.
type CcrInterfaces = <
    nativeEntries: [NativeInterfaceEntry]
    shapes: [ShapeEntry]
    interfaces: [InterfaceEntry]
    implEdges: [ImplEdge]
    methods: [MethodTableEntry]
    interfaceOffsets: [int]
>

@[!pub]
fn ccrReadInterfaces(bytes: string, segment: CcrSegment) -> CcrInterfaces:
    end := segment.offset + segment.size
    cursor: CcrCursor, mut = ccrCursorAt(bytes, segment.offset, end)

    nativeCount := ccrTake(&mut cursor, ccrWireField())
    if nativeCount < 0:
        return Err CcrReadError::Malformed
    nativeEntries: [NativeInterfaceEntry], mut = []
    for taken in 0..nativeCount:
        nativeEntries = [...nativeEntries, <
            atomClass: ccrTake(&mut cursor, ccrWireField())
            typeRow: ccrTake(&mut cursor, ccrWireField())
            name: ccrTake(&mut cursor, ccrWireField())
            literalCode: ccrTake(&mut cursor, ccrWireField())
            operations: ccrTakeWide(&mut cursor)
        >]

    shapeCount := ccrTake(&mut cursor, ccrWireField())
    if shapeCount < 0:
        return Err CcrReadError::Malformed
    shapes: [ShapeEntry], mut = []
    for taken in 0..shapeCount:
        shapes = [...shapes, <
            name: ccrTake(&mut cursor, ccrWireField())
            term: ccrTake(&mut cursor, ccrWireField())
        >]

    interfaceCount := ccrTake(&mut cursor, ccrWireField())
    if interfaceCount < 0:
        return Err CcrReadError::Malformed
    interfaceStart := ccrPositionOf(&cursor)
    interfaces: [InterfaceEntry], mut = []
    for taken in 0..interfaceCount:
        name := ccrTake(&mut cursor, ccrWireField())
        methodCount := ccrTake(&mut cursor, ccrWireField())
        genericCount := ccrTake(&mut cursor, ccrWireField())
        // The fourth header slot is reserved; a file that sets it claims a field this version does not define.
        if ccrTake(&mut cursor, ccrWireField()) != 0:
            return Err CcrReadError::Malformed
        if methodCount < 0:
            return Err CcrReadError::Malformed
        methods: [MethodRecord], mut = []
        for methodTaken in 0..methodCount:
            method := ccrReadMethod(&mut cursor)
            methods = [...methods, method]
        interfaces = [...interfaces, <name: name, genericCount: genericCount, methods: methods>]

    implCount := ccrTake(&mut cursor, ccrWireField())
    if implCount < 0:
        return Err CcrReadError::Malformed
    implEdges: [ImplEdge], mut = []
    for taken in 0..implCount:
        implEdges = [...implEdges, <
            traitName: ccrTake(&mut cursor, ccrWireField())
            typeName: ccrTake(&mut cursor, ccrWireField())
        >]

    methodTableCount := ccrTake(&mut cursor, ccrWireField())
    if methodTableCount < 0:
        return Err CcrReadError::Malformed
    methodTable: [MethodTableEntry], mut = []
    for taken in 0..methodTableCount:
        methodTable = [...methodTable, <
            typeName: ccrTake(&mut cursor, ccrWireField())
            methodName: ccrTake(&mut cursor, ccrWireField())
            mangledName: ccrTake(&mut cursor, ccrWireField())
        >]

    offsetCount := ccrTake(&mut cursor, ccrWireField())
    interfaceOffsets := ccrTakeList(&mut cursor, offsetCount)
    if ccrPositionOf(&cursor) != end:
        return Err CcrReadError::Malformed
    if offsetCount != interfaceCount:
        return Err CcrReadError::Malformed
    if ccrOffsetsAscend(interfaceOffsets, interfaceStart) == false:
        return Err CcrReadError::Malformed
    return <
        nativeEntries
        shapes
        interfaces
        implEdges
        methods: methodTable
        interfaceOffsets
    >

// One method record: fixed header, then the parameter terms and the parameter codes.
fn ccrReadMethod(cursor: &mut CcrCursor) -> MethodRecord:
    name := ccrTake(cursor, ccrWireField())
    parameterCount := ccrTake(cursor, ccrWireField())
    selfMode := ccrTake(cursor, ccrWireField())
    returnTerm := ccrTake(cursor, ccrWireField())
    parameterTerms := ccrTakeList(cursor, parameterCount)
    parameterCodes := ccrTakeList(cursor, parameterCount)
    return <
        name
        parameterCount
        selfMode
        returnTerm
        parameterTerms
        parameterCodes
    >


fn ccrOffsetsAscend(offsets: [int], start: int) -> bool:
    if sequenceCount(offsets) == 0:
        return true
    if offsets[0] != start:
        return false
    for position in 1..sequenceCount(offsets):
        if offsets[position] <= offsets[position - 1]:
            return false
    return true

// ── SYM ──

// One entry of the name index, as stored: the hash of the name's text, the name's string index, and the slot it names.
type CcrNameEntry = <
    hash: int
    name: int
    target: int
>

// The SYM segment: seven tables and the name index.
type CcrSymbols = <
    globals: [GlobalDecl]
    functions: [CcrFunction]
    stringConstants: [int]
    structs: [StructTableEntry]
    enums: [EnumTableEntry]
    metadata: [OptionalMetadata]
    functionOffsets: [int]
    names: [CcrNameEntry]
>

@[!pub]
fn ccrReadSymbols(bytes: string, segment: CcrSegment) -> CcrSymbols:
    end := segment.offset + segment.size
    cursor: CcrCursor, mut = ccrCursorAt(bytes, segment.offset, end)

    globalCount := ccrTake(&mut cursor, ccrWireField())
    if globalCount < 0:
        return Err CcrReadError::Malformed
    globals: [GlobalDecl], mut = []
    for taken in 0..globalCount:
        globals = [...globals, <
            name: ccrTake(&mut cursor, ccrWireField())
            typeId: ccrTake(&mut cursor, ccrWireField())
            initialValue: ccrTakeWide(&mut cursor)
        >]

    functionCount := ccrTake(&mut cursor, ccrWireField())
    if functionCount < 0:
        return Err CcrReadError::Malformed
    functionStart := ccrPositionOf(&cursor)
    functions: [CcrFunction], mut = []
    for taken in 0..functionCount:
        function := ccrReadFunction(&mut cursor)
        functions = [...functions, function]

    constantCount := ccrTake(&mut cursor, ccrWireField())
    stringConstants := ccrTakeList(&mut cursor, constantCount)

    structCount := ccrTake(&mut cursor, ccrWireField())
    if structCount < 0:
        return Err CcrReadError::Malformed
    structs: [StructTableEntry], mut = []
    for taken in 0..structCount:
        structName := ccrTake(&mut cursor, ccrWireField())
        fieldCount := ccrTake(&mut cursor, ccrWireField())
        if fieldCount < 0:
            return Err CcrReadError::Malformed
        fields: [StructField], mut = []
        for fieldTaken in 0..fieldCount:
            fields = [...fields, <
                name: ccrTake(&mut cursor, ccrWireField())
                typeId: ccrTake(&mut cursor, ccrWireField())
            >]
        structs = [...structs, <name: structName, fields: fields>]

    enumCount := ccrTake(&mut cursor, ccrWireField())
    if enumCount < 0:
        return Err CcrReadError::Malformed
    enums: [EnumTableEntry], mut = []
    for taken in 0..enumCount:
        enums = [...enums, ccrReadEnum(&mut cursor)]

    metadataCount := ccrTake(&mut cursor, ccrWireField())
    if metadataCount < 0:
        return Err CcrReadError::Malformed
    metadata: [OptionalMetadata], mut = []
    for taken in 0..metadataCount:
        key := ccrTake(&mut cursor, ccrWireField())
        length := ccrTake(&mut cursor, ccrWireField())
        data := ccrTakeBytes(&mut cursor, length)
        metadata = [...metadata, <key: key, data: data>]

    offsetCount := ccrTake(&mut cursor, ccrWireField())
    functionOffsets := ccrTakeList(&mut cursor, offsetCount)
    if offsetCount != functionCount:
        return Err CcrReadError::Malformed
    if ccrOffsetsAscend(functionOffsets, functionStart) == false:
        return Err CcrReadError::Malformed

    slotCount := ccrTake(&mut cursor, ccrWireField())
    slots := ccrTakeList(&mut cursor, slotCount)
    nameCount := ccrTake(&mut cursor, ccrWireField())
    if nameCount < 0:
        return Err CcrReadError::Malformed
    names: [CcrNameEntry], mut = []
    for taken in 0..nameCount:
        names = [...names, <
            hash: ccrTake(&mut cursor, ccrWireField())
            name: ccrTake(&mut cursor, ccrWireField())
            target: ccrTake(&mut cursor, ccrWireField())
        >]
    if ccrPositionOf(&cursor) != end:
        return Err CcrReadError::Malformed
    // Every non-empty slot must point into the entry table; a slot past its end would send a lookup to a name that is not there.
    for slot in slots:
        if slot != 0 && (slot - 1) >= nameCount:
            return Err CcrReadError::Malformed
    return <
        globals
        functions
        stringConstants
        structs
        enums
        metadata
        functionOffsets
        names
    >

// One function record: its fixed header, then the parameter lists and the variables.
fn ccrReadFunction(cursor: &mut CcrCursor) -> CcrFunction:
    name := ccrTake(cursor, ccrWireField())
    paramCount := ccrTake(cursor, ccrWireField())
    returnType := ccrTake(cursor, ccrWireField())
    instructionStart := ccrTake(cursor, ccrWireField())
    instructionCount := ccrTake(cursor, ccrWireField())
    firstEntry := ccrTake(cursor, ccrWireField())
    lastEntry := ccrTake(cursor, ccrWireField())
    if paramCount < 0:
        return Err CcrReadError::Malformed
    parameterEntries := ccrTakeList(cursor, paramCount)
    parameterTypes := ccrTakeList(cursor, paramCount)
    variableCount := ccrTake(cursor, ccrWireField())
    if variableCount < 0:
        return Err CcrReadError::Malformed
    variables: [VariableDecl], mut = []
    for variableTaken in 0..variableCount:
        variables = [...variables, <
            name: ccrTake(cursor, ccrWireField())
            typeId: ccrTake(cursor, ccrWireField())
        >]
    return <
        record: <
            name: name
            paramCount: paramCount
            returnType: returnType
            instructionStart: instructionStart
            instructionCount: instructionCount
            firstEntry: firstEntry
            lastEntry: lastEntry
        >
        parameterEntries: parameterEntries
        parameterTypes: parameterTypes
        variables: variables
    >

// One enum: its name, then its variants. A variant whose payload kind and type list disagree is refused here, because the two
// facts are written together and a file where they differ describes a shape nobody decided.
fn ccrReadEnum(cursor: &mut CcrCursor) -> EnumTableEntry:
    enumName := ccrTake(cursor, ccrWireField())
    variantCount := ccrTake(cursor, ccrWireField())
    if variantCount < 0:
        return Err CcrReadError::Malformed
    variants: [EnumVariant], mut = []
    for variantTaken in 0..variantCount:
        variantName := ccrTake(cursor, ccrWireField())
        payloadKind := match ccrPayloadKindFrom(ccrTake(cursor, ccrWireField())):
            | none => return Err CcrReadError::Malformed
            | known => known
        typeCount := ccrTake(cursor, ccrWireField())
        payloadTypes := ccrTakeList(cursor, typeCount)
        if ccrPayloadKindMatches(payloadKind, typeCount) == false:
            return Err CcrReadError::Malformed
        variants = [...variants, <name: variantName, payloadKind: payloadKind, payloadTypes: payloadTypes>]
    return <name: enumName, variants>


fn ccrPayloadKindFrom(code: int) -> EnumPayloadKind?:
    return match code:
        | CCR_V13_ENUM_PAYLOAD_NONE => EnumPayloadKind::None
        | CCR_V13_ENUM_PAYLOAD_VALUE => EnumPayloadKind::Value
        | CCR_V13_ENUM_PAYLOAD_RECORD => EnumPayloadKind::Record
        | _ => none

fn ccrPayloadKindMatches(kind: EnumPayloadKind, count: int) -> bool:
    return match kind:
        | EnumPayloadKind::None => count == 0
        | EnumPayloadKind::Value => count == 1
        | EnumPayloadKind::Record => count >= 0

// A run of four-byte values, with its extent checked before anything is read.
fn ccrReadIntList(bytes: string, start: int, count: int, end: int) -> [int]:
    if count < 0 || start + count * 4 > end:
        return Err CcrReadError::Malformed
    values: [int], mut = []
    for step in 0..count:
        values = [...values, decodeField(bytes, start + step * 4, ccrWireField())]
    return values

@[!pub]
fn ccrPositionOf(cursor: &CcrCursor) -> int:
    return cursor.position
