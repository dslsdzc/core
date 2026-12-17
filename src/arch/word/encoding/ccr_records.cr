// === ccr_records.cr ===
// Typed records carried by the v13 SYM and IFACE segments. The writer and the
// reader share these shapes; backend code consumes the same records without
// converting them back into byte tables.

enum CcrWriteError:
    | BackwardEdge(<node: int>)
    | FunctionParameterMismatch
    | EnumPayloadMismatch
    | MethodParameterMismatch
    | EntryNotWritable

type FunctionRecord = <
    name: int
    paramCount: int
    returnType: int
    instructionStart: int
    instructionCount: int
    firstEntry: int
    lastEntry: int
>

type VariableDecl = <
    name: int
    typeId: int
>

type CcrFunction = <
    record: FunctionRecord
    parameterEntries: [int]
    parameterTypes: [int]
    variables: [VariableDecl]
>

type StructField = <
    name: int
    typeId: int
>

type StructTableEntry = <
    name: int
    fields: [StructField]
>

enum EnumPayloadKind:
    | None
    | Value
    | Record

type EnumVariant = <
    name: int
    payloadKind: EnumPayloadKind
    payloadTypes: [int]
>

type EnumTableEntry = <
    name: int
    variants: [EnumVariant]
>

type GlobalDecl = <
    name: int
    typeId: int
    initialValue: int
>

type OptionalMetadata = <
    key: int
    data: string
>

type NativeInterfaceEntry = <
    atomClass: int
    typeRow: int
    name: int
    literalCode: int
    operations: int
>

type ShapeEntry = <
    name: int
    term: int
>

type MethodRecord = <
    name: int
    parameterCount: int
    selfMode: int
    returnTerm: int
    parameterTerms: [int]
    parameterCodes: [int]
>

type InterfaceEntry = <
    name: int
    genericCount: int
    methods: [MethodRecord]
>

type ImplEdge = <
    traitName: int
    typeName: int
>

type MethodTableEntry = <
    typeName: int
    methodName: int
    mangledName: int
>
