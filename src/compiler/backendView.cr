// === backendView.cr ===
// The contract a backend reads. Operations, variables, function ranges, MATCH
// cases and type kinds are exposed as records and enums; a backend never walks
// the compiler's flat tables itself.

enum BackendOpKind:
    | Nop
    | Const
    | Binary
    | Unary
    | Call
    | CallExtern
    | Return
    | Alloc
    | AllocStruct
    | AllocArray
    | Store
    | Load
    | LoadField
    | StoreField
    | LoadIndex
    | StoreIndex
    | LoadIndexVar
    | StoreIndexVar
    | MakeEnum
    | Ref
    | Jump
    | Label
    | Phi
    | LoadEnumTag
    | Slice
    | Deref
    | StorePtr
    | AddrIndex
    | Yield
    | Await
    | LazyThunk
    | LazyForce
    | FnAddr
    | CallInd
    | ArenaClear
    | Approx
    | PtrOf
    | StrOf
    | I2F
    | F2I
    | BoundsCheck
    | ArenaNew
    | ArenaReset
    | ConstBig
    | Inline
    | NoBoundsCheck
    | Fast
    | Unroll
    | Section
    | HotpatchRoute
    | DynTag
    | Match
    | Unknown

enum BackendTypeKind:
    | Int
    | Bool
    | Char
    | Str
    | Dex
    | DexS
    | Dyn
    | Unit
    | Other

enum BackendBinaryOp:
    | Add
    | Sub
    | Mul
    | Div
    | Mod
    | Eq
    | Ne
    | Lt
    | Le
    | Gt
    | Ge
    | And
    | Or
    | Shl
    | Shr
    | Unknown

enum BackendUnaryOp:
    | Neg
    | Not
    | Ref
    | Deref
    | Unknown

enum BackendCaseKind:
    | Value
    | Enum
    | String
    | Default
    | Other

// Stable numeric identity for case kinds. Enum equality compares raw handles in
// the bootstrap lowering, so decisions compare these ids.
fn backendCaseKindId(kind: BackendCaseKind) -> int:
    return match kind:
        | BackendCaseKind::Value => 0
        | BackendCaseKind::Enum => 1
        | BackendCaseKind::String => 2
        | BackendCaseKind::Default => 3
        | BackendCaseKind::Other => 4

type BackendInstruction = <
    op: BackendOpKind
    destination: int
    first: int
    second: int
    third: int
    typeKind: int
>

fn backendOpKindOf(code: int) -> BackendOpKind:
    return match code:
        | IR_NOP => BackendOpKind::Nop
        | IR_CONST => BackendOpKind::Const
        | IR_BINARY => BackendOpKind::Binary
        | IR_UNARY => BackendOpKind::Unary
        | IR_CALL => BackendOpKind::Call
        | IR_CALL_EXTERN => BackendOpKind::CallExtern
        | IR_RETURN => BackendOpKind::Return
        | IR_ALLOC => BackendOpKind::Alloc
        | IR_ALLOC_STRUCT => BackendOpKind::AllocStruct
        | IR_ALLOC_ARRAY => BackendOpKind::AllocArray
        | IR_STORE => BackendOpKind::Store
        | IR_LOAD => BackendOpKind::Load
        | IR_LOAD_FIELD => BackendOpKind::LoadField
        | IR_STORE_FIELD => BackendOpKind::StoreField
        | IR_LOAD_INDEX => BackendOpKind::LoadIndex
        | IR_STORE_INDEX => BackendOpKind::StoreIndex
        | IR_LOAD_INDEX_VAR => BackendOpKind::LoadIndexVar
        | IR_STORE_INDEX_VAR => BackendOpKind::StoreIndexVar
        | IR_MAKE_ENUM => BackendOpKind::MakeEnum
        | IR_REF => BackendOpKind::Ref
        | IR_JUMP => BackendOpKind::Jump
        | IR_LABEL => BackendOpKind::Label
        | IR_PHI => BackendOpKind::Phi
        | IR_LOAD_ENUM_TAG => BackendOpKind::LoadEnumTag
        | IR_SLICE => BackendOpKind::Slice
        | IR_DEREF => BackendOpKind::Deref
        | IR_STORE_PTR => BackendOpKind::StorePtr
        | IR_ADDR_INDEX => BackendOpKind::AddrIndex
        | IR_YIELD => BackendOpKind::Yield
        | IR_AWAIT => BackendOpKind::Await
        | IR_LAZY_THUNK => BackendOpKind::LazyThunk
        | IR_LAZY_FORCE => BackendOpKind::LazyForce
        | IR_FNADDR => BackendOpKind::FnAddr
        | IR_CALL_IND => BackendOpKind::CallInd
        | IR_ARENA_CLEAR => BackendOpKind::ArenaClear
        | IR_APPROX => BackendOpKind::Approx
        | IR_PTR_OF => BackendOpKind::PtrOf
        | IR_STR_OF => BackendOpKind::StrOf
        | IR_I2F => BackendOpKind::I2F
        | IR_F2I => BackendOpKind::F2I
        | IR_BOUNDS_CHECK => BackendOpKind::BoundsCheck
        | IR_ARENA_NEW => BackendOpKind::ArenaNew
        | IR_ARENA_RESET => BackendOpKind::ArenaReset
        | IR_CONST_BIG => BackendOpKind::ConstBig
        | IR_INLINE => BackendOpKind::Inline
        | IR_NO_BOUNDS_CHECK => BackendOpKind::NoBoundsCheck
        | IR_FAST => BackendOpKind::Fast
        | IR_UNROLL => BackendOpKind::Unroll
        | IR_SECTION => BackendOpKind::Section
        | IR_HOTPATCH_ROUTE => BackendOpKind::HotpatchRoute
        | IR_DYN_TAG => BackendOpKind::DynTag
        | IR_MATCH => BackendOpKind::Match
        | _ => BackendOpKind::Unknown

fn backendInstructionAt(index: int) -> BackendInstruction:
    return <op: backendOpKindOf(iri_op(index)), destination: iri_dest(index), first: iri_s1(index), second: iri_s2(index), third: iri_s3(index), typeKind: iri_tk(index)>

// The single access layer for the lattice kernel's aggregate counts. Backend
// code reads these through this view instead of touching the g_ir_* channels
// directly, so the stage contract lives in one place.
fn backendOptMetaCount() -> int:
    return g_opt_meta_count

fn backendSetOptMetaCount(count: int):
    g_opt_meta_count = count

fn backendIrGlobalCount() -> int:
    return g_ir_global_count

fn backendIrFuncCount() -> int:
    return g_ir_func_count

fn backendIrInstrCount() -> int:
    return g_ir_instr_count

fn backendIrStrConstCount() -> int:
    return g_ir_str_const_count

fn backendSetIrInstrCount(count: int):
    g_ir_instr_count = count

fn backendInstructionCount() -> int:
    return irInstrCount()

fn backendVarCount() -> int:
    return irVarCount()

fn backendGlobalCount() -> int:
    return g_ir_global_count

fn backendGlobalNodeAt(index: int) -> int:
    return decodeField(g_ir_globals, index * GLOBAL_ROW_STRIDE + GLOBAL_ROW_NODE, signedLittleEndianField(8))

fn backendGlobalVarAt(index: int) -> int:
    return decodeField(g_ir_globals, index * GLOBAL_ROW_STRIDE + GLOBAL_ROW_VAR, signedLittleEndianField(8))

fn backendGlobalInitAt(index: int) -> int:
    return decodeField(g_ir_globals, index * GLOBAL_ROW_STRIDE + GLOBAL_ROW_INIT, signedLittleEndianField(8))

fn backendSetGlobalNode(index: int, node: int):
    encodeField(g_ir_globals, index * GLOBAL_ROW_STRIDE + GLOBAL_ROW_NODE, node, littleEndianField(8))

fn backendSetGlobalVar(index: int, variable: int):
    encodeField(g_ir_globals, index * GLOBAL_ROW_STRIDE + GLOBAL_ROW_VAR, variable, littleEndianField(8))

fn backendSetGlobalInit(index: int, value: int):
    encodeField(g_ir_globals, index * GLOBAL_ROW_STRIDE + GLOBAL_ROW_INIT, value, littleEndianField(8))

fn backendFunctionCount() -> int:
    return g_ir_func_count

// Function metadata tables are parallel 8-byte rows indexed by function.
fn backendFunctionNameAt(index: int) -> int:
    return decodeField(g_ir_func_name_idx, index * 8, signedLittleEndianField(8))

fn backendStringConstantAt(index: int) -> int:
    return decodeField(g_ir_str_consts, index * 8, signedLittleEndianField(8))

fn backendFunctionInstrStart(index: int) -> int:
    return decodeField(g_ir_func_instr_start, index * 8, signedLittleEndianField(8))

fn backendFunctionInstrCount(index: int) -> int:
    return decodeField(g_ir_func_instr_count, index * 8, signedLittleEndianField(8))

fn backendFunctionVarStart(index: int) -> int:
    return decodeField(g_ir_func_var_start, index * 8, signedLittleEndianField(8))

fn backendFunctionVarCount(index: int) -> int:
    return decodeField(g_ir_func_var_count, index * 8, signedLittleEndianField(8))

fn backendFunctionParamCount(index: int) -> int:
    return decodeField(g_ir_func_param_count, index * 8, signedLittleEndianField(8))

fn backendTypeKind(code: int) -> BackendTypeKind:
    return match code:
        | TI_INT => BackendTypeKind::Int
        | TI_BOOL => BackendTypeKind::Bool
        | TI_CHAR => BackendTypeKind::Char
        | TI_STR => BackendTypeKind::Str
        | TI_DEX => BackendTypeKind::Dex
        | TI_DEX_S => BackendTypeKind::DexS
        | TI_DYN => BackendTypeKind::Dyn
        | TI_UNIT => BackendTypeKind::Unit
        | _ => BackendTypeKind::Other

// Type-class predicates used by lowering: enum equality compares raw handles,
// so these are total matches instead of `==` chains.
fn backendTypeKindIsDecimal(kind: BackendTypeKind) -> bool:
    return match kind:
        | BackendTypeKind::Dex => true
        | BackendTypeKind::DexS => true
        | BackendTypeKind::Int => false
        | BackendTypeKind::Bool => false
        | BackendTypeKind::Char => false
        | BackendTypeKind::Str => false
        | BackendTypeKind::Dyn => false
        | BackendTypeKind::Unit => false
        | BackendTypeKind::Other => false

fn backendTypeKindIsInt(kind: BackendTypeKind) -> bool:
    return match kind:
        | BackendTypeKind::Int => true
        | BackendTypeKind::Bool => false
        | BackendTypeKind::Char => false
        | BackendTypeKind::Str => false
        | BackendTypeKind::Dex => false
        | BackendTypeKind::DexS => false
        | BackendTypeKind::Dyn => false
        | BackendTypeKind::Unit => false
        | BackendTypeKind::Other => false

fn backendTypeKindIsScalarValue(kind: BackendTypeKind) -> bool:
    return match kind:
        | BackendTypeKind::Int => true
        | BackendTypeKind::Bool => true
        | BackendTypeKind::Char => true
        | BackendTypeKind::Str => false
        | BackendTypeKind::Dex => false
        | BackendTypeKind::DexS => false
        | BackendTypeKind::Dyn => false
        | BackendTypeKind::Unit => false
        | BackendTypeKind::Other => false

fn backendVarType(variable: int) -> int:
    return irv_type(variable)

fn backendVarTypeKind(variable: int) -> BackendTypeKind:
    return backendTypeKind(irv_type(variable))

fn backendIntType() -> int:
    return TI_INT

fn backendBinaryOp(code: int) -> BackendBinaryOp:
    return match code:
        | OP_ADD => BackendBinaryOp::Add
        | OP_SUB => BackendBinaryOp::Sub
        | OP_MUL => BackendBinaryOp::Mul
        | OP_DIV => BackendBinaryOp::Div
        | OP_MOD => BackendBinaryOp::Mod
        | OP_EQ => BackendBinaryOp::Eq
        | OP_NE => BackendBinaryOp::Ne
        | OP_LT => BackendBinaryOp::Lt
        | OP_LE => BackendBinaryOp::Le
        | OP_GT => BackendBinaryOp::Gt
        | OP_GE => BackendBinaryOp::Ge
        | OP_AND => BackendBinaryOp::And
        | OP_OR => BackendBinaryOp::Or
        | OP_SHL => BackendBinaryOp::Shl
        | OP_SHR => BackendBinaryOp::Shr
        | OP_BYTE_ADD => BackendBinaryOp::Add
        | OP_BYTE_SUB => BackendBinaryOp::Sub
        | OP_RAW_ADD => BackendBinaryOp::Add
        | _ => BackendBinaryOp::Unknown

fn backendUnaryOp(code: int) -> BackendUnaryOp:
    return match code:
        | UOP_NEG => BackendUnaryOp::Neg
        | UOP_NOT => BackendUnaryOp::Not
        | UOP_REF => BackendUnaryOp::Ref
        | UOP_DEREF => BackendUnaryOp::Deref
        | _ => BackendUnaryOp::Unknown

fn backendCaseBase(caseIndex: int) -> int:
    return caseIndex * CCR_V12_CASE_DISK

fn backendCaseKindAt(caseIndex: int) -> BackendCaseKind:
    return match irCaseKind(backendCaseBase(caseIndex)):
        | CCR_CASE_KIND_VALUE => BackendCaseKind::Value
        | CCR_CASE_KIND_ENUM => BackendCaseKind::Enum
        | CCR_CASE_KIND_STRING => BackendCaseKind::String
        | CCR_CASE_KIND_DEFAULT => BackendCaseKind::Default
        | _ => BackendCaseKind::Other

fn backendCaseValueAt(caseIndex: int) -> int:
    return irCaseValue(backendCaseBase(caseIndex))

fn backendCaseTargetAt(caseIndex: int) -> int:
    return irCaseTarget(backendCaseBase(caseIndex))

fn backendCaseFlagsAt(caseIndex: int) -> int:
    return irCaseFlags(backendCaseBase(caseIndex))

// ── Semantic graph facts ──

fn backendNodeOp(n: int) -> BackendOpKind:
    return backendOpKindOf(nod_op(n))

fn backendNodeDestination(n: int) -> int:
    return nod_dest(n)

fn backendNodeSecond(n: int) -> int:
    return nod_s2(n)

fn backendHasRuntimePtrBounds(flags: int) -> bool:
    return (flags / CCR_NOD_FLAG_RUNTIME_PTR_BOUNDS) % 2 == 1
