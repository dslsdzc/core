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
    | MakeOutcome
    | Move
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
    | Unreachable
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

fn backendInstructionAt(state: &CorearchProgram, index: int) -> BackendInstruction:
    return corearchInstructionAt(state, index)

// The single access layer for the lattice kernel's aggregate counts. Backend
// code reads these through this view instead of touching the g_ir_* channels
// directly, so the stage contract lives in one place.
fn backendIrGlobalCount(state: &CorearchProgram) -> int:
    return corearchGlobalCount(state)

fn backendIrFuncCount(state: &CorearchProgram) -> int:
    return corearchFunctionCount(state)

fn backendIrInstrCount(state: &CorearchProgram) -> int:
    return corearchInstructionCount(state)

fn backendIrStrConstCount(state: &CorearchProgram) -> int:
    return corearchStringConstantCount(state)

fn backendInstructionCount(state: &CorearchProgram) -> int:
    return corearchInstructionCount(state)

fn backendVarCount(state: &CorearchProgram) -> int:
    return corearchVariableCount(state)

fn backendGlobalCount(state: &CorearchProgram) -> int:
    return corearchGlobalCount(state)

fn backendGlobalNodeAt(state: &CorearchProgram, index: int) -> int:
    return corearchGlobalNameIndexAt(state, index)

fn backendGlobalVarAt(state: &CorearchProgram, index: int) -> int:
    return corearchGlobalVarAt(state, index)

fn backendGlobalInitAt(state: &CorearchProgram, index: int) -> int:
    return corearchGlobalInitAt(state, index)

fn backendFunctionCount(state: &CorearchProgram) -> int:
    return corearchFunctionCount(state)

// Function metadata tables are parallel rows indexed by function.
fn backendFunctionNameAt(state: &CorearchProgram, index: int) -> int:
    return corearchFunctionNameAt(state, index)

fn backendStringConstantAt(state: &CorearchProgram, index: int) -> int:
    return corearchStringConstantAt(state, index)

fn backendFunctionInstrStart(state: &CorearchProgram, index: int) -> int:
    return corearchFunctionInstrStart(state, index)

fn backendFunctionInstrCount(state: &CorearchProgram, index: int) -> int:
    return corearchFunctionInstrCount(state, index)

fn backendFunctionVarStart(state: &CorearchProgram, index: int) -> int:
    return corearchFunctionVarStart(state, index)

fn backendFunctionVarCount(state: &CorearchProgram, index: int) -> int:
    return corearchFunctionVarCount(state, index)

fn backendFunctionParamCount(state: &CorearchProgram, index: int) -> int:
    return corearchFunctionParamCount(state, index)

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

fn backendVarType(state: &CorearchProgram, variable: int) -> int:
    row := match corearchVariableTypeRow(state, variable):
        | none => return -1
        | found => found
    return corearchLegacyTypeCode(state, row)

fn backendVarTypeKind(state: &CorearchProgram, variable: int) -> BackendTypeKind:
    return backendTypeKind(backendVarType(state, variable))

fn backendIntType() -> int:
    return TI_INT

fn backendTypeKindCode(kind: BackendTypeKind) -> int:
    return match kind:
        | BackendTypeKind::Int => TI_INT
        | BackendTypeKind::Bool => TI_BOOL
        | BackendTypeKind::Char => TI_CHAR
        | BackendTypeKind::Str => TI_STR
        | BackendTypeKind::Dex => TI_DEX
        | BackendTypeKind::DexS => TI_DEX_S
        | BackendTypeKind::Dyn => TI_DYN
        | BackendTypeKind::Unit => TI_UNIT
        | BackendTypeKind::Other => -1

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

fn backendCaseKindAt(state: &CorearchProgram, caseIndex: int) -> BackendCaseKind:
    return match corearchCaseKindCode(state, caseIndex):
        | CCR_CASE_KIND_VALUE => BackendCaseKind::Value
        | CCR_CASE_KIND_ENUM => BackendCaseKind::Enum
        | CCR_CASE_KIND_STRING => BackendCaseKind::String
        | CCR_CASE_KIND_DEFAULT => BackendCaseKind::Default
        | _ => BackendCaseKind::Other

fn backendCaseValueAt(state: &CorearchProgram, caseIndex: int) -> int:
    return corearchCaseValueAt(state, caseIndex)

fn backendCaseTargetAt(state: &CorearchProgram, caseIndex: int) -> int:
    return corearchCaseTargetAt(state, caseIndex)

fn backendCaseFlagsAt(state: &CorearchProgram, caseIndex: int) -> int:
    return corearchCaseFlagsAt(state, caseIndex)

// ── Semantic graph facts ──

fn backendNodeOp(state: &CorearchProgram, n: int) -> BackendOpKind:
    return corearchInstructionAt(state, n).op

fn backendNodeDestination(state: &CorearchProgram, n: int) -> int:
    return corearchInstructionAt(state, n).destination

fn backendNodeSecond(state: &CorearchProgram, n: int) -> int:
    return corearchInstructionAt(state, n).second

fn backendHasRuntimePtrBounds(flags: int) -> bool:
    return (flags / CCR_NOD_FLAG_RUNTIME_PTR_BOUNDS) % 2 == 1
