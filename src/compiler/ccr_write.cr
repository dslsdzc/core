// === ccr_write.cr ===
// Writing a `.ccr` file, one field at a time.
//
// A `.ccr` file is a sequence of sections, each a header followed by records. The layout is a contract: field order, field
// widths and record sizes are read by other programs, so this module writes them by name rather than by offset arithmetic
// repeated at every call site.
//
// The destination is an `Output`, not a buffer: the writer says append, overwrite at an offset, and how many bytes exist. A
// small unit is written to memory; a very large one is written to a file in blocks, and nothing here has to know the
// difference.
//
// Field encoding is arithmetic supplied by the boundary layer: `fieldDigit` returns one base-256 digit in the order the field
// specification asks for.

import @std byteOps
import ccr_schema

// A `.ccr` file under construction.
type CcrWriter = <
    memory: MemoryOutput
    file: FileOutput
    toFile: int
>

// Bytes produced so far. Section offsets are computed from this, which is why it is asked of the writer rather than of the
// destination directly: the writer is the thing that knows a file is being laid out.
@[!pub]
fn ccrLength(writer: &CcrWriter) -> int:
    if writer.toFile != 0:
        return writer.file.position()
    return writer.memory.position()

// A writer whose file is held in memory. The default for a unit small enough to hold.
@[!pub]
fn newCcrWriter() -> CcrWriter:
    return <memory: newMemoryOutput(), file: <handle: <identifier: -1>, pending: newByteImage(), length: 0>, toFile: 0>

// A writer whose file goes to disk in blocks. The destination buffers appends and flushes them, so a unit larger than memory
// is still writable.
@[!pub]
fn newFileCcrWriter(path: string) -> CcrWriter:
    return <memory: newMemoryOutput(), file: newFileOutput(path), toFile: 1>

// Append bytes exactly as given.
@[!pub]
fn ccrPutBytes(writer: &mut CcrWriter, bytes: string):
    if writer.toFile != 0:
        writer.file.writeBytes(bytes)
    else:
        writer.memory.writeBytes(bytes)

// Append one field: its `digits` digits, in the order the specification gives.
@[!pub]
fn ccrPutField(writer: &mut CcrWriter, value: int, spec: FieldSpec):
    for step in 0..spec.digits:
        index := match spec.leastSignificantFirst:
            | true => step
            | false => spec.digits - 1 - step
        if writer.toFile != 0:
            writer.file.writeByte(fieldDigit(value, spec, index))
        else:
            writer.memory.writeByte(fieldDigit(value, spec, index))

// Patch a field at an offset already written: how a section length is filled in after the section is complete.
@[!pub]
fn ccrPatchField(writer: &mut CcrWriter, offset: int, value: int, spec: FieldSpec):
    if writer.toFile != 0:
        writer.file.patchBytes(offset, ccrFieldBytes(value, spec))
    else:
        writer.memory.patchBytes(offset, ccrFieldBytes(value, spec))

// A field as bytes, for destinations that patch by writing whole bytes rather than digits.
fn ccrFieldBytes(value: int, spec: FieldSpec) -> string:
    buffer := byteBuffer(spec.digits)
    encodeField(buffer, 0, value, spec)
    return substr(buffer, 0, spec.digits)

// The finished bytes. A memory destination returns them; a file destination has already written them and returns an empty
// text, because asking a file for "its contents" would mean reading it back into memory.
@[!pub]
fn ccrFinish(writer: &CcrWriter) -> string:
    if writer.toFile != 0:
        return writer.file.finish()
    return writer.memory.finish()

// ── File framing ──

// The offset of a segment's table entry. Tags are written in canonical order, so the table position follows from the tag
// alone and a segment can be patched as soon as its body is complete.
@[!pub]
fn ccrSegmentEntryOffset(tag: int) -> int:
    return CCR_V13_HEADER_BYTES + (tag - 1) * CCR_V13_SEGMENT_ENTRY_BYTES

// Write the header and an all-zero segment table.
//
// The table is written before any body exists, which is the reason the file image patches: each entry's offset and size are
// filled in by `ccrEndSegment`. Tags are written now, in canonical order, so a reader can validate the table without
// depending on the order bodies happened to be produced in.
@[!pub]
fn ccrBeginFile(writer: &mut CcrWriter, flags: int):
    // The magic is four bytes, written as those bytes: turning "CCR1" into a number and back would only invite the question
    // of which order the number was in.
    ccrPutBytes(writer, CCR_V13_MAGIC_TEXT)
    ccrPutField(writer, CCR_V13_VERSION, ccrWireField())
    ccrPutField(writer, CCR_V13_SEG_COUNT, ccrWireField())
    ccrPutField(writer, flags, ccrWireField())
    for tag in 1..CCR_V13_SEG_COUNT + 1:
        ccrPutField(writer, tag, ccrWireField())
        ccrPutField(writer, 0, ccrWireField())
        ccrPutField(writer, 0, ccrWireField())

// Start a segment body: the returned offset is both where the body begins and the value its table entry needs.
@[!pub]
fn ccrBeginSegment(writer: &CcrWriter) -> int:
    return ccrLength(writer)

// Finish a segment body: patch its offset and size into the table entry for `tag`.
@[!pub]
fn ccrEndSegment(writer: &mut CcrWriter, tag: int, start: int):
    entry := ccrSegmentEntryOffset(tag)
    ccrPatchField(writer, entry + 4, start, ccrWireField())
    ccrPatchField(writer, entry + 8, ccrLength(writer) - start, ccrWireField())

// ── STR: the string table ──

// The string table is `[count][× {len, data}]`, with no terminators: a length is carried, so a string in this table may
// contain any byte, including a zero.

@[!pub]
fn ccrBeginStringTable(writer: &mut CcrWriter) -> int:
    offset := ccrLength(writer)
    ccrPutField(writer, 0, ccrWireField())
    return offset

// One string: its length in bytes, then the bytes.
@[!pub]
fn ccrPutString(writer: &mut CcrWriter, text: string):
    ccrPutField(writer, strlen(text), ccrWireField())
    ccrPutBytes(writer, text)

@[!pub]
fn ccrEndStringTable(writer: &mut CcrWriter, countOffset: int, count: int):
    ccrPatchField(writer, countOffset, count, ccrWireField())

// ── EDG: the edge table ──

// Where a node's outgoing edges live in the flat edge table, as the file records it: the index of the first one and how many
// follow it, ascending and contiguous.
type EdgeRange = <
    firstEdge: int
    edgeCount: int
>

// The wire code of an edge kind.
@[!pub]
fn ccrEdgeKindCode(kind: DFEdgeKind) -> int:
    return match kind:
        | DFEdgeKind::Data => CCR_EDGE_DATA
        | DFEdgeKind::State => CCR_EDGE_STATE

// The edge range of every node, in node order.
//
// A node owns its edges, so the run is simply the count of them; the order is the order the node holds. `none` reports a graph
// the format cannot represent: an edge whose target is not after its source. The file's edges are a forward range, and writing
// one backwards would produce a file whose edges contradict its node order.
@[!pub]
fn ccrEdgeRangesOf(nodes: [DFNode]) -> [EdgeRange]?:
    ranges: [EdgeRange], mut = []
    total: int, mut = 0
    for nodeIndex in 0..sequenceCount(nodes):
        for edge in nodes[nodeIndex].edges:
            if edge.toNode <= nodeIndex:
                return none
        count := sequenceCount(nodes[nodeIndex].edges)
        ranges = [...ranges, <firstEdge: total, edgeCount: count>]
        total += count
    return ranges

@[!pub]
fn ccrBeginEdges(writer: &mut CcrWriter) -> int:
    offset := ccrLength(writer)
    ccrPutField(writer, 0, ccrWireField())
    return offset

// One edge record: target node, kind.
@[!pub]
fn ccrPutEdge(writer: &mut CcrWriter, toNode: int, kind: DFEdgeKind):
    ccrPutField(writer, toNode, ccrWireField())
    ccrPutField(writer, ccrEdgeKindCode(kind), ccrWireField())

@[!pub]
fn ccrEndEdges(writer: &mut CcrWriter, countOffset: int, count: int):
    ccrPatchField(writer, countOffset, count, ccrWireField())

// ── NOD: the node table ──

// The node record is `{op, dest, src1, src2, src3, type_id, flags, first_edge, edge_count}`: eight four-byte fields and one
// eight-byte field (`src1`), forty bytes in total.
//
// An operand that a node does not have is `-1` on the wire; the model says "no operand", the format says "-1", and this is
// where one becomes the other.

@[!pub]
fn ccrBeginNodes(writer: &mut CcrWriter) -> int:
    offset := ccrLength(writer)
    ccrPutField(writer, 0, ccrWireField())
    return offset

// One node. The edge range is passed in rather than read from the node: the file records one ascending contiguous run per
// node, and that run is a layout fact computed from the node's edges.
// The wire code for a node's third operand. Operator nodes keep their
// semantic enum; only this boundary turns it into the stable integer code.
fn semanticThird(node: DFNode) -> int?:
    match node.semanticOperator:
        | none => return node.operand3
        | found =>
            match found:
                | NodeOperator::BinaryOperator(<operator: operator>) => return binOpWire(operator)
                | NodeOperator::UnaryOperator(<operator: operator>) => return unOpWire(operator)
                | _ => return node.operand3

// The wire slots a format node writes. Non-format nodes keep their raw fields.
fn formatSecond(node: DFNode) -> int?:
    return match node.operation:
        | IROp::Format => formatAmount(node.format)
        | _ => node.operand2

fn formatAuxiliary(node: DFNode) -> int?:
    return match node.operation:
        | IROp::Format => formatWire(node.format)
        | _ => node.auxiliary

@[!pub]
fn ccrPutNode(writer: &mut CcrWriter, node: DFNode, range: EdgeRange):
    ccrPutField(writer, ccrOpcodeOf(node.operation), ccrWireField())
    ccrPutOperand(writer, node.destinationVariable)
    ccrPutWideOperand(writer, node.operand1)
    ccrPutOperand(writer, node.operand2)
    ccrPutOperand(writer, semanticThird(node))
    ccrPutOperand(writer, node.typeTerm)
    ccrPutOperand(writer, node.auxiliary)
    ccrPutField(writer, range.firstEdge, ccrWireField())
    ccrPutField(writer, range.edgeCount, ccrWireField())

@[!pub]
fn ccrEndNodes(writer: &mut CcrWriter, countOffset: int, count: int):
    ccrPatchField(writer, countOffset, count, ccrWireField())

// One four-byte operand, with absence written as -1.
@[!pub]
fn ccrPutOperand(writer: &mut CcrWriter, value: int?):
    ccrPutField(writer, ccrOperandValue(value), ccrWireField())

// The eight-byte operand form: `src1` is the one wide slot in a node record.
@[!pub]
fn ccrPutWideOperand(writer: &mut CcrWriter, value: int?):
    ccrPutField(writer, ccrOperandValue(value), bigEndianField(8))

// The value of an optional operand on the wire.
@[!pub]
fn ccrOperandValue(value: int?) -> int:
    return value ?? CCR_OPERAND_ABSENT

// ── ENT: the existence table ──

// The entry record is fourteen four-byte slots: {var_id, version, def_nod, live_start, live_end, flags, identity_kind,
// identity_id, recipe, authority, location_kind, location_ref, persistence, replicability}.

@[!pub]
fn ccrBeginEntries(writer: &mut CcrWriter) -> int:
    offset := ccrLength(writer)
    ccrPutField(writer, 0, ccrWireField())
    return offset

// One entry. Callers must check `ccrEntryWritable` first: v12 retired bit0 of `flags`.
@[!pub]
fn ccrPutEntry(writer: &mut CcrWriter, entry: &Entry):
    ccrPutOperand(writer, entry.variable)
    ccrPutField(writer, entry.version, ccrWireField())
    ccrPutOperand(writer, entry.definition)
    ccrPutField(writer, entry.liveStart, ccrWireField())
    ccrPutField(writer, entry.liveEnd, ccrWireField())
    ccrPutField(writer, entry.flags, ccrWireField())
    ccrPutField(writer, ccrEntryIdentityCode(entry.identity), ccrWireField())
    ccrPutField(writer, ccrEntryIdentityId(entry.identity), ccrWireField())
    ccrPutField(writer, ccrEntryRecipeCode(entry.recipe), ccrWireField())
    ccrPutField(writer, ccrEntryAuthorityCode(entry.authority), ccrWireField())
    ccrPutField(writer, ccrEntryLocationCode(entry.location), ccrWireField())
    ccrPutOperand(writer, entry.locationRef)
    ccrPutField(writer, ccrEntryPersistenceCode(entry.persistence), ccrWireField())
    ccrPutField(writer, ccrEntryReplicabilityCode(entry.replicability), ccrWireField())

@[!pub]
fn ccrEndEntries(writer: &mut CcrWriter, countOffset: int, count: int):
    ccrPatchField(writer, countOffset, count, ccrWireField())

// Whether an entry may be written: bit0 of `flags` is retired, so a set bit0 is a model defect rather than a formatting
// choice.
@[!pub]
fn ccrEntryWritable(entry: &Entry) -> bool:
    return entry.flags % 2 == 0

// ── Existence codes ──

@[!pub]
fn ccrEntryIdentityCode(identity: ExistenceIdentity) -> int:
    return match identity:
        | ExistenceIdentity::Variable(<variable: variable>) => EXIST_IDENTITY_VAR
        | ExistenceIdentity::ConstantNode(<node: node>) => EXIST_IDENTITY_NODE
        | ExistenceIdentity::ExpressionNode(<node: node>) => EXIST_IDENTITY_EXPR

@[!pub]
fn ccrEntryIdentityId(identity: ExistenceIdentity) -> int:
    return match identity:
        | ExistenceIdentity::Variable(<variable: variable>) => variable
        | ExistenceIdentity::ConstantNode(<node: node>) => node
        | ExistenceIdentity::ExpressionNode(<node: node>) => node

@[!pub]
fn ccrEntryRecipeCode(recipe: ExistenceRecipe) -> int:
    return match recipe:
        | ExistenceRecipe::Recomputable => EXIST_RECIPE_RECOMPUTABLE
        | ExistenceRecipe::Unrecomputable => EXIST_RECIPE_UNRECOMPUTABLE

@[!pub]
fn ccrEntryAuthorityCode(authority: ExistenceAuthority) -> int:
    return match authority:
        | ExistenceAuthority::Single => EXIST_AUTHORITY_SINGLE
        | ExistenceAuthority::SharedReadonly => EXIST_AUTHORITY_SHARED_READONLY
        | ExistenceAuthority::Unresolved => EXIST_AUTHORITY_UNRESOLVED

@[!pub]
fn ccrEntryLocationCode(location: ExistenceLocation) -> int:
    return match location:
        | ExistenceLocation::Unassigned => EXIST_LOCATION_UNASSIGNED
        | ExistenceLocation::Frame => EXIST_LOCATION_FRAME
        | ExistenceLocation::RegisterClass => EXIST_LOCATION_REGISTER_CLASS
        | ExistenceLocation::SharedCell => EXIST_LOCATION_SHARED_CELL
        | ExistenceLocation::DeviceEndpoint => EXIST_LOCATION_DEVICE_ENDPOINT
        | ExistenceLocation::ExternalEndpoint => EXIST_LOCATION_EXTERNAL_ENDPOINT

@[!pub]
fn ccrEntryPersistenceCode(persistence: ExistencePersistence) -> int:
    return match persistence:
        | ExistencePersistence::Free => EXIST_PERSISTENCE_FREE
        | ExistencePersistence::TransferRequired => EXIST_PERSISTENCE_TRANSFER_REQUIRED
        | ExistencePersistence::ExternallyOwned => EXIST_PERSISTENCE_EXTERNALLY_OWNED

@[!pub]
fn ccrEntryReplicabilityCode(replicability: ExistenceReplicability) -> int:
    return match replicability:
        | ExistenceReplicability::Free => EXIST_REPLICABILITY_FREE
        | ExistenceReplicability::ReadonlyShare => EXIST_REPLICABILITY_READONLY_SHARE
        | ExistenceReplicability::Forbidden => EXIST_REPLICABILITY_FORBIDDEN

// ── CASE: the dispatch table ──

// The case record is `{value i64, kind, str_index, target_nod, flags}`: twenty-four bytes. `flags` is reserved and kept zero so
// a future version can carry a bit without changing the record size.

// One case.
@[!pub]
fn ccrPutCase(writer: &mut CcrWriter, arm: &DFMatchCase):
    ccrPutField(writer, arm.value, bigEndianField(8))
    ccrPutField(writer, ccrCaseKindCode(arm.kind), ccrWireField())
    ccrPutOperand(writer, arm.stringIndex)
    ccrPutOperand(writer, arm.target)
    ccrPutField(writer, arm.flags, ccrWireField())

// The wire code of a case kind.
@[!pub]
fn ccrCaseKindCode(kind: MatchCaseKind) -> int:
    return match kind:
        | MatchCaseKind::Value => CCR_CASE_KIND_VALUE
        | MatchCaseKind::Enum => CCR_CASE_KIND_ENUM
        | MatchCaseKind::String => CCR_CASE_KIND_STRING
        | MatchCaseKind::Default => CCR_CASE_KIND_DEFAULT
        | MatchCaseKind::Predicate => CCR_V13_CASE_KIND_PREDICATE

// ── Offset tables ──

// The start of the record about to be written: the value an offset table stores for it.
@[!pub]
fn ccrRecordStart(writer: &CcrWriter) -> int:
    return ccrLength(writer)

// A list of record offsets, written after the records it indexes.
@[!pub]
fn ccrPutOffsetTable(writer: &mut CcrWriter, offsets: [int]):
    ccrPutField(writer, sequenceCount(offsets), ccrWireField())
    for offset in offsets:
        ccrPutField(writer, offset, ccrWireField())

// ── Counted tables ──

// Write a counted table: a zero count, every record, then the count patched in.
//
// Every table in the format is this shape. Stating it once means a table writer is its record and nothing else, and the
// record writer is a value, so the sequence is written once and parameterised by what a record is.
@[!pub]
fn ccrWriteCounted(writer: &mut CcrWriter, items: [.], put: fn(&mut CcrWriter, .) -> unit):
    offset := ccrLength(writer)
    ccrPutField(writer, 0, ccrWireField())
    for item in items:
        put(writer, item)
    ccrPatchField(writer, offset, sequenceCount(items), ccrWireField())

// ── String interning ──

// A table that gives every distinct text one index and writes it once.
//
// The probing and growth live in `indexTable`; this table owns only what the generic structure cannot know — that a hash
// collision is resolved by comparing the texts themselves.
STRING_TABLE_INITIAL_SLOTS : int = 64

type StringTable = <
    index: IndexTable
    texts: [string]
>

and InternResult = <
    index: int
    inserted: bool
>

@[!pub]
fn newStringTable() -> StringTable:
    return <index: indexTableNew(STRING_TABLE_INITIAL_SLOTS), texts: []>

// The index of a text, adding it when it is new.
@[!pub]
fn stringTableIntern(table: &mut StringTable, text: string) -> InternResult:
    hash := textHash(text)
    for entry in indexTableEntriesWithHash(&table.index, hash):
        if streq(table.texts[entry], text) != 0:
            return <index: entry, inserted: false>
    table.texts = [...table.texts, text]
    entry := indexTableAdd(&mut table.index, hash)
    return <index: entry, inserted: true>

// Write a text into the string table once, returning its index.
@[!pub]
fn ccrPutStringDeduped(writer: &mut CcrWriter, table: &mut StringTable, text: string) -> int:
    result := stringTableIntern(table, text)
    if result.inserted:
        ccrPutString(writer, text)
    return result.index
