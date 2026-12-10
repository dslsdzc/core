// === ccr_iface.cr ===
// The IFACE segment: six tables, each prefixed by its own count.
//
//   1. native entries   24B  {atom_class i32, type_row i32, name i32, literal_code i32, operations i64}
//   2. shapes            8B  {name i32, term i32}
//   3. user interfaces:  16B {name i32, method_count i32, generic_count i32, pad i32}
//                        followed by method_count × variable records:
//                            {name i32, param_count i32, self_mode i32, return_term i32,
//                             parameter_terms[param_count] i32,
//                             parameter_codes[param_count] i32}
//   4. impl edges        8B  {trait_name i32, type_name i32}
//   5. method table     12B  {type_name i32, method_name i32, mangled_name i32}
//   6. interface offsets: [count][offset...] — segment-relative start of each user interface
//
// A name is a STR index and a term is a TYPE term index; the pad slot is reserved and stays zero.
//
// Method parameter lists are variable-length, written as two runs of `param_count` entries. v12 reserved eight slots per method
// and padded the rest with -1, which made the ninth parameter unwritable and every short method carry filler.

// ── 1. native entries ──

type NativeInterfaceEntry = <
    atomClass: int
    typeRow: int
    name: int
    literalCode: int
    operations: int
>

@[!pub]
fn ccrPutNativeEntry(writer: &mut CcrWriter, entry: &NativeInterfaceEntry):
    ccrPutField(writer, entry.atomClass, ccrWireField())
    ccrPutField(writer, entry.typeRow, ccrWireField())
    ccrPutField(writer, entry.name, ccrWireField())
    ccrPutField(writer, entry.literalCode, ccrWireField())
    ccrPutField(writer, entry.operations, bigEndianField(8))

// ── 2. shapes ──

type ShapeEntry = <
    name: int
    term: int
>

@[!pub]
fn ccrPutShape(writer: &mut CcrWriter, entry: &ShapeEntry):
    ccrPutField(writer, entry.name, ccrWireField())
    ccrPutField(writer, entry.term, ccrWireField())

// ── 3. user interfaces ──

type MethodRecord = <
    name: int
    parameterCount: int
    selfMode: int
    returnTerm: int
    parameterTerms: [int]
    parameterCodes: [int]
>

and InterfaceEntry = <
    name: int
    genericCount: int
    methods: [MethodRecord]
>

// Whether a method's two lists agree with its stated parameter count.
@[!pub]
fn ccrMethodWritable(method: &MethodRecord) -> bool:
    if sequenceCount(method.parameterTerms) != method.parameterCount:
        return false
    return sequenceCount(method.parameterCodes) == method.parameterCount

// One interface: its header, then its methods. Returns false, having written nothing, when any method does not fit.
@[!pub]
fn ccrPutInterface(writer: &mut CcrWriter, entry: &InterfaceEntry) -> bool:
    for method in entry.methods:
        if ccrMethodWritable(&method) == false:
            return false
    ccrPutField(writer, entry.name, ccrWireField())
    ccrPutField(writer, sequenceCount(entry.methods), ccrWireField())
    ccrPutField(writer, entry.genericCount, ccrWireField())
    ccrPutField(writer, 0, ccrWireField())
    for method in entry.methods:
        ccrPutField(writer, method.name, ccrWireField())
        ccrPutField(writer, method.parameterCount, ccrWireField())
        ccrPutField(writer, method.selfMode, ccrWireField())
        ccrPutField(writer, method.returnTerm, ccrWireField())
        for term in method.parameterTerms:
            ccrPutField(writer, term, ccrWireField())
        for code in method.parameterCodes:
            ccrPutField(writer, code, ccrWireField())
    return true

// The interface table needs a start/end pair rather than `ccrWriteCounted` because the offset table is written after the whole
// table, not per record: the offsets are positions inside this segment.
@[!pub]
fn ccrBeginInterfaces(writer: &mut CcrWriter) -> int:
    offset := ccrLength(writer)
    ccrPutField(writer, 0, ccrWireField())
    return offset

@[!pub]
fn ccrEndInterfaces(writer: &mut CcrWriter, countOffset: int, count: int):
    ccrPatchField(writer, countOffset, count, ccrWireField())

// ── 4. impl edges ──

type ImplEdge = <
    traitName: int
    typeName: int
>

@[!pub]
fn ccrPutImplEdge(writer: &mut CcrWriter, edge: &ImplEdge):
    ccrPutField(writer, edge.traitName, ccrWireField())
    ccrPutField(writer, edge.typeName, ccrWireField())

// ── 5. method table ──

type MethodTableEntry = <
    typeName: int
    methodName: int
    mangledName: int
>

@[!pub]
fn ccrPutMethodTableEntry(writer: &mut CcrWriter, entry: &MethodTableEntry):
    ccrPutField(writer, entry.typeName, ccrWireField())
    ccrPutField(writer, entry.methodName, ccrWireField())
    ccrPutField(writer, entry.mangledName, ccrWireField())
