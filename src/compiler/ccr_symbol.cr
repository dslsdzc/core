// === ccr_symbol.cr ===
// The SYM segment: globals, functions, string constants, structs, enums, optional metadata, function offsets and the name index.
//
// A function record is:
//
//   header 28B:  {name, param_count, ret_type, instr_start, instr_count, first_ent, last_ent}
//   param_ents[param_count]
//   param_types[param_count]        ← v13
//   var_count u32 + var_decls[var_count] {name, type}
//
// v12 stopped after `param_ents`, which left a parameter's type to be inferred from the entry table or from the instructions.
// v13 writes the types down: a function's signature is complete without reading its body.
//
// Ids in this segment are indices into other segments — a name is a STR index, a type is a TYPE index. This file never decides
// what those tables contain; the caller supplies ids because the tables are numbered before the symbol segment is written.

import @std hashmap
import ccr_schema

// ── functions ──

// A function's fixed part. The variable-length parts are passed separately, because their lengths are the counts the header
// states and a mismatch would make the record unreadable.
type FunctionRecord = <
    name: int
    paramCount: int
    returnType: int
    instructionStart: int
    instructionCount: int
    firstEntry: int
    lastEntry: int
>

// One local or global declaration: its name index and its type index.
and VariableDecl = <
    name: int
    typeId: int
>

@[!pub]
fn ccrBeginFunctions(writer: &mut CcrWriter) -> int:
    offset := ccrLength(writer)
    ccrPutField(writer, 0, ccrWireField())
    return offset

// Whether the two per-parameter lists agree with the header's count. Writing a record whose lists disagree produces a file that
// cannot be parsed; the check belongs here, next to the bytes it protects.
@[!pub]
fn ccrFunctionWritable(record: &FunctionRecord, parameterEntries: [int], parameterTypes: [int]) -> bool:
    if sequenceCount(parameterEntries) != record.paramCount:
        return false
    return sequenceCount(parameterTypes) == record.paramCount

// One function record. Returns false, having written nothing, when the lists disagree with the header.
@[!pub]
fn ccrPutFunction(writer: &mut CcrWriter, record: &FunctionRecord, parameterEntries: [int], parameterTypes: [int], variableDecls: [VariableDecl]) -> bool:
    if ccrFunctionWritable(record, parameterEntries, parameterTypes) == false:
        return false
    ccrPutField(writer, record.name, ccrWireField())
    ccrPutField(writer, record.paramCount, ccrWireField())
    ccrPutField(writer, record.returnType, ccrWireField())
    ccrPutField(writer, record.instructionStart, ccrWireField())
    ccrPutField(writer, record.instructionCount, ccrWireField())
    ccrPutField(writer, record.firstEntry, ccrWireField())
    ccrPutField(writer, record.lastEntry, ccrWireField())
    for entry in parameterEntries:
        ccrPutField(writer, entry, ccrWireField())
    for typeId in parameterTypes:
        ccrPutField(writer, typeId, ccrWireField())
    ccrPutField(writer, sequenceCount(variableDecls), ccrWireField())
    for declaration in variableDecls:
        ccrPutField(writer, declaration.name, ccrWireField())
        ccrPutField(writer, declaration.typeId, ccrWireField())
    return true

@[!pub]
fn ccrEndFunctions(writer: &mut CcrWriter, countOffset: int, count: int):
    ccrPatchField(writer, countOffset, count, ccrWireField())

// ── string constants ──

@[!pub]
fn ccrBeginStringConstants(writer: &mut CcrWriter) -> int:
    offset := ccrLength(writer)
    ccrPutField(writer, 0, ccrWireField())
    return offset

@[!pub]
fn ccrPutStringConstant(writer: &mut CcrWriter, stringIndex: int):
    ccrPutField(writer, stringIndex, ccrWireField())

// Write the constant list without repeats, keeping first-seen order, and return how many were written.
//
// The order is kept because a slot number may be referenced elsewhere; only the repeats go. A repeated constant is not a
// meaning — the same string used twice is one constant — so writing it twice would only spend slots.
@[!pub]
fn ccrPutDistinctStringConstants(writer: &mut CcrWriter, indices: [int]) -> int:
    seen: IntMap, mut = intMap()
    written: int, mut = 0
    for index in indices:
        if intMapHas(&seen, index):
            next
        seen = intMapPut(seen, index, written)
        ccrPutField(writer, index, ccrWireField())
        written += 1
    return written

@[!pub]
fn ccrEndStringConstants(writer: &mut CcrWriter, countOffset: int, count: int):
    ccrPatchField(writer, countOffset, count, ccrWireField())

// ── structs ──

type StructField = <
    name: int
    typeId: int
>

and StructTableEntry = <
    name: int
    fields: [StructField]
>

// One struct: its name, its field count, then each field's name and type.
@[!pub]
fn ccrPutStruct(writer: &mut CcrWriter, entry: &StructTableEntry):
    ccrPutField(writer, entry.name, ccrWireField())
    ccrPutField(writer, sequenceCount(entry.fields), ccrWireField())
    for field in entry.fields:
        ccrPutField(writer, field.name, ccrWireField())
        ccrPutField(writer, field.typeId, ccrWireField())

// ── enums ──

// A variant says what shape its payload has before listing any types. The list alone cannot: `V()` (no payload), `V(int)`
// (one value) and `V(<x: int>)` (a record with one field) would all be a list of zero or one type ids.
enum EnumPayloadKind:
    | None
    | Value
    | Record

type EnumVariant = <
    name: int
    payloadKind: EnumPayloadKind
    payloadTypes: [int]
>

and EnumTableEntry = <
    name: int
    variants: [EnumVariant]
>

@[!pub]
fn ccrBeginEnums(writer: &mut CcrWriter) -> int:
    offset := ccrLength(writer)
    ccrPutField(writer, 0, ccrWireField())
    return offset

// One enum. Returns false, having written nothing, when a variant's payload kind and its type list disagree.
@[!pub]
fn ccrPutEnum(writer: &mut CcrWriter, entry: &EnumTableEntry) -> bool:
    for variant in entry.variants:
        if ccrEnumVariantWritable(&variant) == false:
            return false
    ccrPutField(writer, entry.name, ccrWireField())
    ccrPutField(writer, sequenceCount(entry.variants), ccrWireField())
    for variant in entry.variants:
        ccrPutField(writer, variant.name, ccrWireField())
        ccrPutField(writer, ccrEnumPayloadKindCode(variant.payloadKind), ccrWireField())
        ccrPutField(writer, sequenceCount(variant.payloadTypes), ccrWireField())
        for typeId in variant.payloadTypes:
            ccrPutField(writer, typeId, ccrWireField())
    return true

// Whether a variant's payload kind allows the number of type ids it carries.
@[!pub]
fn ccrEnumVariantWritable(variant: &EnumVariant) -> bool:
    count := sequenceCount(variant.payloadTypes)
    return match variant.payloadKind:
        | EnumPayloadKind::None => count == 0
        | EnumPayloadKind::Value => count == 1
        | EnumPayloadKind::Record => count >= 0

// The wire code of a payload kind.
@[!pub]
fn ccrEnumPayloadKindCode(kind: EnumPayloadKind) -> int:
    return match kind:
        | EnumPayloadKind::None => CCR_V13_ENUM_PAYLOAD_NONE
        | EnumPayloadKind::Value => CCR_V13_ENUM_PAYLOAD_VALUE
        | EnumPayloadKind::Record => CCR_V13_ENUM_PAYLOAD_RECORD

@[!pub]
fn ccrEndEnums(writer: &mut CcrWriter, countOffset: int, count: int):
    ccrPatchField(writer, countOffset, count, ccrWireField())

// ── globals ──

// A global is `{name, type, initial_value i64}`: sixteen bytes. The initial value is the only eight-byte field, because it
// holds a value rather than an index.
type GlobalDecl = <
    name: int
    typeId: int
    initialValue: int
>

@[!pub]
fn ccrPutGlobal(writer: &mut CcrWriter, declaration: &GlobalDecl):
    ccrPutField(writer, declaration.name, ccrWireField())
    ccrPutField(writer, declaration.typeId, ccrWireField())
    ccrPutField(writer, declaration.initialValue, bigEndianField(8))

// ── optional metadata ──

// `{key, length, data}`: a keyed byte string. The length precedes the bytes so a reader can skip an entry without
// understanding its key — which is the point of it being optional.
type OptionalMetadata = <
    key: int
    data: string
>

@[!pub]
fn ccrPutOptionalMetadata(writer: &mut CcrWriter, entry: &OptionalMetadata):
    ccrPutField(writer, entry.key, ccrWireField())
    ccrPutField(writer, strlen(entry.data), ccrWireField())
    ccrPutBytes(writer, entry.data)

// ── name index ──

// A hash index from a name to the slot that declares it, written at the end of SYM.
//
// The slots and growth live in `indexTable`; this index owns the names and targets, and the writer emits both so a reader gets
// the slots it probes and the entries it compares.
NAME_INDEX_INITIAL_SLOTS : int = 64

type NameIndex = <
    index: IndexTable
    names: [int]
    targets: [int]
>

@[!pub]
fn newNameIndex() -> NameIndex:
    return <index: indexTableNew(NAME_INDEX_INITIAL_SLOTS), names: [], targets: []>

// Add a name. `hash` is `textHash` of the name's text; the caller computes it once because the same text is usually added
// alongside the string table.
@[!pub]
fn nameIndexAdd(index: &mut NameIndex, name: int, hash: int, target: int):
    indexTableAdd(&mut index.index, hash)
    index.names = [...index.names, name]
    index.targets = [...index.targets, target]

@[!pub]
fn ccrPutNameIndexTable(writer: &mut CcrWriter, index: &NameIndex):
    ccrPutField(writer, sequenceCount(index.index.slots), ccrWireField())
    for slot in index.index.slots:
        ccrPutField(writer, slot, ccrWireField())
    ccrPutField(writer, sequenceCount(index.names), ccrWireField())
    position: int, mut = 0
    while position < sequenceCount(index.names):
        ccrPutField(writer, index.index.entries[position], ccrWireField())
        ccrPutField(writer, index.names[position], ccrWireField())
        ccrPutField(writer, index.targets[position], ccrWireField())
        position += 1
