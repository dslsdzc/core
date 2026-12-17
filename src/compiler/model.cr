// === model.cr ===
// V6 semantic model of the compiler's own data.
//
// This file is the target form of every table the compiler currently keeps as a
// byte buffer. It is declarative only: no offsets, no element sizes, no
// capacities, no grow helpers, and no raw byte access. The Encoding axis owns
// bytes (`.ccr`, `.cir`, ELF); nothing in this model names a width, a cell or an
// address.
//
// Translation rules used here, so the migration is mechanical:
//   * every kind constant becomes a closed Enum (variant identity replaces the
//     integer code, and Match becomes exhaustive);
//   * every table row becomes a named relation with the row's fields;
//   * fields that carried a `-1` sentinel become optional (`T?`);
//   * fixed-capacity arrays and the `_count` fields that shadow their length
//     become dynamic sequences (`[T]`) whose length is `..len`;
//   * every table becomes a member of one per-compilation `CompilerState`
//     instead of a mutable global.
//
// Status: the active corec unit uses this model directly.

// ── 1. Kinds ──

enum TokenKind:
    | Eof
    | Ident
    | Int
    | Dex
    | String
    | Fn
    | Mut
    | If
    | Else
    | Loop
    | For
    | In
    | Return
    | Break
    | Continue
    | Struct
    | Enum
    | Impl
    | Pub
    | True
    | False
    | Self
    | LParen
    | RParen
    | LBrace
    | RBrace
    | Comma
    | Semi
    | Colon
    | Dot
    | Arrow
    | Eq
    | EqEq
    | Bang
    | BangEq
    | Lt
    | Gt
    | LtEq
    | GtEq
    | Plus
    | Minus
    | Star
    | Slash
    | AndAnd
    | PipePipe
    | Ampersand
    | Underscore
    | Unit
    | PathSep
    | LBracket
    | RBracket
    | Match
    | FatArrow
    | Percent
    | Char
    | While
    | DotDot
    | DotDotDot
    | Type
    | Mod
    | Import
    | Cast
    | Go
    | Await
    | Flow
    | Yield
    | Unsafe
    | Interface
    | ColonEq
    | Auto
    | At
    | Fileid
    | Question
    | PlusEq
    | MinusEq
    | StarEq
    | SlashEq
    | None
    | Some
    | Let
    | IntType
    | BoolType
    | UnitType
    | StrType
    | AutoType
    | Ref
    | Dyn
    | Extern
    | Hash
    | Interp
    | Bigint
    | Newline
    | Indent
    | Dedent
    | ColonBlock
    | ColonDecl
    | Never
    | Catch
    | Fail
    | Spec
    | Pipe
    | Compose
    | Next
    | Block(<statements: [int]>)
    | Label(<name: int, forced: bool, negative: bool, arguments: [int]>)
    | Primitive(<kind: PrimitiveKind, arguments: [int]>)
    | PipeGt
    | Implies
    | QuestionDot
    | QuestionQuestion
    | DotDotEq

enum IROp:
    | Nop
    | Const
    | Binary
    | Unary
    | Call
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
    | DynVal
    | DynPack
    | DynDispatch
    | CallExtern
    | LazyThunk
    | LazyForce
    | Fnaddr
    | I2f
    | F2i
    | Approx
    | PtrOf
    | StrOf
    | Match
    | AllocAt
    | ArenaClear
    | CallInd
    | LoadKey
    | Unreachable
    | WithoutField
    | WithoutKey
    | IterStart
    | IterNext
    | IterValue
    | Concat
    | RecordUpdate
    | Compose
    | Format
    | ConstString
    | Directive
    | Spawn
    | TypeQuery
    | MakeOutcome
    | Move
    | Resolved

enum BinOp:
    | Implies
    | NullCoalesce
    | Add
    | Sub
    | Mul
    | Div
    | Mod
    | Eq
    | Ne
    | Lt
    | Gt
    | Le
    | Ge
    | And
    | Or
    | Assign
    | Shl
    | Shr
    | PtrAdd
    | PtrSub
    | PtrDiff
    | ByteAdd
    | ByteSub
    | RawAdd

enum UnOp:
    | Neg
    | Not
    | Ref
    | Deref

// Semantic operator to stable wire code, and back. These are the only two
// places a BinOp/UnOp becomes or stops being a serialized integer.
fn binOpWire(operator: BinOp) -> int:
    return match operator:
        | BinOp::Implies => OP_IMPLIES
        | BinOp::Add => OP_ADD
        | BinOp::Sub => OP_SUB
        | BinOp::Mul => OP_MUL
        | BinOp::Div => OP_DIV
        | BinOp::Mod => OP_MOD
        | BinOp::Eq => OP_EQ
        | BinOp::Ne => OP_NE
        | BinOp::Lt => OP_LT
        | BinOp::Gt => OP_GT
        | BinOp::Le => OP_LE
        | BinOp::Ge => OP_GE
        | BinOp::And => OP_AND
        | BinOp::Or => OP_OR
        | _ => OP_ADD

fn unOpWire(operator: UnOp) -> int:
    return match operator:
        | UnOp::Neg => UOP_NEG
        | UnOp::Not => UOP_NOT
        | UnOp::Ref => UOP_REF
        | UnOp::Deref => UOP_DEREF

fn binOpFromWire(code: int) -> BinOp:
    return match code:
        | OP_IMPLIES => BinOp::Implies
        | OP_ADD => BinOp::Add
        | OP_SUB => BinOp::Sub
        | OP_MUL => BinOp::Mul
        | OP_DIV => BinOp::Div
        | OP_MOD => BinOp::Mod
        | OP_EQ => BinOp::Eq
        | OP_NE => BinOp::Ne
        | OP_LT => BinOp::Lt
        | OP_GT => BinOp::Gt
        | OP_LE => BinOp::Le
        | OP_GE => BinOp::Ge
        | OP_AND => BinOp::And
        | OP_OR => BinOp::Or
        | _ => BinOp::Add

fn unOpFromWire(code: int) -> UnOp:
    return match code:
        | UOP_NEG => UnOp::Neg
        | UOP_NOT => UnOp::Not
        | UOP_REF => UnOp::Ref
        | UOP_DEREF => UnOp::Deref
        | _ => UnOp::Neg

enum TypeKind:
    | Base
    | Named
    | Array
    | Ref
    | Ptr
    | GenericParam
    | GenericApply
    | Slice
    | Tuple
    | Dyn
    | Optional
    | Null

enum BaseTypeKind:
    | Int
    | Dex
    | Bool
    | String
    | Unit
    | Char
    | Never

enum SymKind:
    | Fn
    | Type
    | Enum
    | Interface
    | Local
    | Param
    | Global
    | Module
    | SoFn
    | FnAlias

enum SpecKind:
    | KindCheck
    | KindEnsure
    | KindInvariantInit
    | KindInvariantPreserve
    | KindInvariantExit
    | KindVariantWellfounded
    | KindVariantDecrease
    | StYellow
    | StGreen
    | StRed

enum V6NodeKind:
    | Unit
    | Import
    | List
    | RelationLit
    | Pair
    | RelSpread
    | DynRelation
    | DynNamed
    | DynStatic
    | DynComputed
    | DynSpread
    | RelationUpdate
    | Projection
    | SafeField
    | SafeIndex
    | Spread
    | RelativeCtor
    | InterpString
    | Hole
    | Path
    | IfExpr
    | CondBinding
    | CatchExpr
    | ReturnExpr
    | ComptimeBlock
    | ComptimeDecl
    | Match
    | Arm
    | GuardArm
    | GuardGroup
    | Let
    | Name
    | Directive
    | Raw
    | Annotated
    | Annot
    | CatchStmt
    | Param
    | Labels
    | Label
    | FnDecl
    | TypeAlias
    | EnumDecl
    | Variant
    | InterfaceDecl
    | Method
    | ImplDecl
    | PathType
    | BaseType
    | SliceType
    | ArrayType
    | TupleType
    | RefType
    | PtrType
    | FnType
    | OptionalType
    | InferredType
    | GenericType
    | NamedRelationType
    | NonePattern
    | RangePattern
    | ListPattern
    | RelationPattern
    | MappingPattern
    | TypePattern
    | AliasPattern
    | OrPattern
    | RestPattern
    | GuardPattern
    | TuplePattern
    | EnumPattern
    | IdentPattern
    | TupleLit
    | ListLit
    | NoneLit
    | UnitLit
    | Lambda
    | Ctor
    | ModDecl
    | TagMut
    | TagApx
    | TagPub
    | LabelPub
    | LabelExtern
    | LabelForcedExtern
    | LabelFlow

enum ErrorCode:
    | PExpected
    | PToplevel
    | PExpr
    | PArrSize
    | PPattern
    | PBracket
    | PSemi
    | PStructEmpty
    | PEnumEmpty
    | PFnEmpty
    | PParamType
    | PGenericList
    | PFieldSyntax
    | PMatchEmpty
    | PPatBind
    | PImportPath
    | PFileid
    | PVarDecl
    | PLitOverflow
    | PTooManyParams
    | PNestedFn
    | PEnumLimit
    | PStructLimit
    | PExternOptional
    | PToplevelToken
    | PApxTag
    | PInterpUnclosed
    | PInterpType
    | PInterpHoleLeak
    | PStructLitSep
    | NUndefined
    | NStruct
    | NField
    | NEnumCon
    | NEnumVar
    | NFunc
    | NType
    | NMethod
    | NGenericType
    | NGenericParam
    | NDuplicate
    | NDupField
    | NDupVariant
    | NDupFunc
    | NFileidConflict
    | NModule
    | NProject
    | NCycle
    | NImportFile
    | NImportRead
    | NReexport
    | IInfer
    | IInferGlobal
    | IInferRet
    | IInferGeneric
    | IAmbiguous
    | IInfinite
    | TaAssign
    | TaDecl
    | TaBatch
    | TaImmutable
    | TaNotMut
    | TaGlobalMut
    | TaTupleArity
    | TaUnknownTag
    | TaCast
    | TfReturn
    | TfMissingRet
    | TfExtraRet
    | TfBranchRet
    | TfArgCount
    | TfArgTooMany
    | TfArgType
    | TfMethodNotFound
    | TfMethodArgCnt
    | TfMethodArgTyp
    | TfNonStruct
    | TfNoMain
    | TfMainSig
    | TfSelfParam
    | TfSelfRequired
    | TfCallNotFound
    | TfAmbiguous
    | TbAdd
    | TbSub
    | TbMul
    | TbDiv
    | TbMod
    | TbCmp
    | TbOrder
    | TbAndOr
    | TbStrConcat
    | TuNeg
    | TuNot
    | TuDeref
    | TcIfCond
    | TcIfBranch
    | TcIfNoElse
    | TcWhileCond
    | TcBreakVal
    | TcBreakOut
    | TcContOut
    | TmEnum
    | TmArmType
    | TmExhaust
    | TmRedundant
    | TmWildcardOrder
    | TmArgCnt
    | TmArgType
    | TmBindDup
    | TmNested
    | TkIndex
    | TkElemType
    | TkSizeType
    | TkSizeNeg
    | TkSliceBounds
    | TkSliceLen
    | TkForIter
    | TkForType
    | TsMissingField
    | TsUnknownField
    | TsFieldType
    | TsFieldDup
    | TgArgCount
    | TgBound
    | TgAmbig
    | TgNonterm
    | BBorrowMut
    | BBorrowImmut
    | BBorrowMut2
    | BUseWhileBorrowed
    | BEscape
    | BLifetime
    | BPermission
    | RDivZero
    | ROob
    | ROverflow
    | RLossyConvert
    | EReadFile
    | EWriteFile
    | ECcrCorrupt
    | ECcrOpen
    | IceUnexpected
    | IceOverflow
    | IceUnsupported
    | IceTyIndet
    | VCheckFalse
    | VBadTag
    | VAnnSyntax
    | VResultShadow
    | VNotBool
    | VCallBanned
    | VVariantInt
    | VOldContext
    | VResultCtx
    | VSpecCall
    | VTacticCtx
    | VTacticUnsup
    | CtNotEvaluable
    | CtBudget
    | CtForbidden
    | CtReflect
    | CtGenerated
    | SxRule
    | SxConflict
    | SxBudget
    | SxExpansion
    | EdUnknown
    | EdConflict
    | EdUnsatisfiable
    | EdUnknownAlias
    | EdConfig
    | EdBackend
    | LLexical
    | LLayout

// Source dialect a lexer/parser run targets. Passed explicitly so one process
// can lex V4 and V6 without a mode global deciding for it.
enum Dialect:
    | V4
    | V6

// A diagnostic as data. One record: severity, stable code, message, labels and
// notes. There is no second wrapper and no parallel category taxonomy.
enum LabelRole:
    | Primary
    | Secondary

type DiagnosticLabel = <
    span: Span
    role: LabelRole
    message: string
>

type Diagnostic = <
    severity: DiagnosticSeverity
    code: ErrorCode
    message: string
    labels: [DiagnosticLabel]
    notes: [string]
>

enum DiagnosticSeverity:
    | Error
    | Warning
    | Note

fn primaryLabel(span: Span) -> DiagnosticLabel:
    return <span: span, role: LabelRole::Primary, message: "">

fn emptySpan() -> Span:
    return <start: <file: 0, line: 0, column: 0>, end: <file: 0, line: 0, column: 0>>

fn diagnosticOf(severity: DiagnosticSeverity, code: ErrorCode, message: string, span: Span) -> Diagnostic:
    return <severity: severity, code: code, message: message, labels: [primaryLabel(span)], notes: []>

// ── 2. Rows ──

type Token = <
    kind: TokenKind
    lexeme: string
    intValue: int
    span: Span
>

// A type expression. Its own family, not a variant of AstNode: §3 keeps types, values
// and patterns apart, and one sum for them would let an index from one family be read as
// another.
//
// Recursive through its own payloads, which §5.11 allows: an Enum variant is a structural
// boundary, so `Reference(<inner: TypeNode>)` is a legal self-recursion.
enum TypeNode:
    | Named(<span: Span, name: int>)
    | Optional(<span: Span, inner: TypeNode>)
    | Sequence(<span: Span, element: TypeNode>)
    | Reference(<span: Span, inner: TypeNode, mutable: bool>)
    | RawPointer(<span: Span, target: TypeNode, mutable: bool>)
    | Tuple(<span: Span, elements: [TypeNode]>)
    | Relation(<span: Span, fields: [TypeField]>)
    | Inferred(<span: Span>)
    | FunctionType(<span: Span, parameters: [TypeNode], result: TypeNode, external: bool>)
    | FixedSequence(<span: Span, element: TypeNode, length: AstNode>)
// A field of a named-relation type: `name: Type`. §3.11 defines the alias over a relation
// shape, so the field pair is the unit the checker resolves.
type TypeField = <
    span: Span
    name: int
    type: TypeNode
>

// The syntax tree is a single recursive Enum: every variant carries its own span, and
// children are node values, not indices.
//
// One enum rather than `type AstNode = <span, term: AstTerm>`: §5.11 guarantees forward
// references only inside one declaration group, and a record referring to an Enum declared
// later is a cross-category reference the spec does not promise. A recursive Enum needs no
// such promise and no wrapper.
//
// Children are values, so there is no arena, no node identity, and no parallel span table.
// Storage is an implementation question (recursive payloads must have a finite
// representation); it must not leak into the AST's identity. Sequence payloads are the one
// place where a naive rebuild is quadratic, so their construction is an implementation
// concern (`[...xs, x]` may reuse a buffer but does not promise to).
// A pattern is its own family (§10): the shapes it matches are not values and not types, so
// giving patterns their own sum keeps `match` arms from being read as expressions.
enum PatternNode:
    | Wildcard(<span: Span>)
    | Bind(<span: Span, name: int>)
    | Bool(<span: Span, value: bool>)
    | None(<span: Span>)
    | Int(<span: Span, digits: int>)
    | Dex(<span: Span, text: int>)
    | String(<span: Span, text: int>)
    | Variant(<span: Span, qualifier: int, name: int, payload: [PatternNode]>)
    | Tuple(<span: Span, elements: [PatternNode]>)
    | Sequence(<span: Span, elements: [PatternNode], rest: RestBinding?>)
    // A named-relation pattern. The member names and their sub-patterns are two
    // parallel sequences: a sub-pattern is itself a pattern, and a record that
    // carried one would put an enum inside a record inside a sequence.
    | Relation(<span: Span, fieldNames: [int], fieldPatterns: [PatternNode], rest: RestBinding?>)
    | Mapping(<span: Span, entries: [PatternEntry], rest: RestBinding?>)
    | Range(<span: Span, start: PatternNode, end: PatternNode, inclusive: bool>)
    | Or(<span: Span, alternatives: [PatternNode]>)
    | Typed(<span: Span, pattern: PatternNode, type: TypeNode>)
    | Rest(<span: Span, name: int>)
    | Alias(<span: Span, pattern: PatternNode, name: int>)

// A member of a mapping pattern: a static string key or a computed `[expr]` key, plus the
// pattern for its value (`{"key": pattern}`).
// A `..rest` binding keeps its own span: it has no member name to fall back on, so without a span the
// only position it could report would be the whole pattern's.
type RestBinding = <
    span: Span
    name: int
>

type PatternEntry = <
    span: Span
    key: UpdateKey
    pattern: PatternNode
>

// The receiver is not an ordinary parameter (§12.3): it is written `this`, `&this` or
// `&mut this`, carries no type annotation, and takes its type from the enclosing `impl`. It
// is therefore a separate field rather than parameter zero, so nothing can pass it where a
// typed parameter is expected.
type Receiver = <
    span: Span
    kind: ReceiverKind
>

enum ReceiverKind:
    | Value
    | Shared
    | Mutable

// One `match` arm: pattern, optional guard, body.
type MatchArm = <
    span: Span
    pattern: PatternNode
    guard: AstNode?
    body: AstNode
>

// ── Error effects ──
//
// §11: a function's completion is `Ok(T) | Err(E)`, where `E` is a summary of the error values
// that can reach the caller. The summary is inferred, never written by the user, and it takes
// part in the inference scheme exactly like type variables do — otherwise a higher-order
// function could not keep the effect of the function it receives.
//
// The model here is three separate things, and keeping them apart is what makes precision
// possible:
//
//   ValueDomain  an approximation of *which values* can occur
//   EffectRow    which constructors can reach a point, each with its payload domain, plus an
//                open tail that an unsolved row variable stands for
//   RowTail      what the tail is: closed, an unknown row variable, or `Top`
//
// `Top` is not the same as an open tail: an open tail means "some rows, to be solved"; `Top`
// means "any error at all". Collapsing an unsolved tail to `Top` too early loses precision that
// call sites could still refine.

// An approximation of the values an expression can produce.
enum ValueDomain:
    | Finite(<values: [int]>)
    | Enum(<variants: [VariantDomain]>)
    | Base(<typeName: int>)
    // `Top` is "the value domain is unknown": nothing is provably covered by it. `All` is "every value": only a wildcard or a
    // binding pattern names it. Conflating the two let an unanalysable pattern subtract an error the program still raises.
    | Top
    | All

// One constructor of an enum domain, with the domains of its payload members.
//
// `declaration` is the symbol index of the enum that owns the variant. A variant *name* is only unique inside
// its enum: the OS error domains deliberately share names (`Unsupported`, `InvalidState`, `InvalidReference`),
// so a name alone is not an identity and must not be used as one.
type VariantDomain = <
    declaration: int
    name: int
    payload: [ValueDomain]
>

// The identity of a constructor used by an effect row: the declaration that owns it and its name. Everything
// that compares, merges or subtracts constructors goes through this pair.
type ConstructorRef = <
    declaration: int
    variant: int
>

// One member of an effect row. An error value is either a constructor application (an enum variant with its
// payload) or a bare value with no constructor (a string, a number). `none` says the latter, so a base value
// is not forced to invent a constructor id.
//
// A constructor is identified by `ConstructorRef`, not by its name: `ExecutionError::Unsupported` and
// `OsError::Unsupported` are different errors and must remain different members.
type EffectMember = <
    constructor: ConstructorRef?
    payload: ValueDomain
>

enum RowTail:
    | Closed
    | Variable(<variable: int>)
    | Top

type EffectRow = <
    members: [EffectMember]
    tail: RowTail
>

// A constraint on an open row. `Lacks` records that a constructor must not occur in the
// variable's row; it is what makes subtraction from an open row sound without pretending the
// constructor is gone.
enum RowConstraint:
    | Lacks(<variable: int, constructor: ConstructorRef>)
    | LacksValue(<variable: int, domain: ValueDomain>)

// A function's effect contract as written into an interface: the row plus its unsolved
// constraints. An importer may still solve the constraints during instantiation.
type EffectScheme = <
    row: EffectRow
    constraints: [RowConstraint]
>

// A guard-group arm: a boolean condition and the value it yields when it holds (§10.7). The
// group shares the bindings of the outer pattern; it is selected in source order.
type GuardArm = <
    span: Span
    condition: AstNode
    body: AstNode
>

// A `catch` arm: the pattern it matches and the value the handler produces.
type CatchArm = <
    span: Span
    pattern: PatternNode
    body: AstNode
>

// Specification directives (§13): `#check`, `#ensure`, `#invariant`, `#variant`, and the
// proof tactics. They are a closed set like compiler primitives, and they are *statements*: they
// sit in a region at the position they apply to, not in expression position.
enum DirectiveKind:
    | Check
    | Ensure
    | Invariant
    | Variant
    | Smt
    | Induct
    | Simp

// One part of an interpolated string: the source text of the string, or an expression with its format specifier (§9.9).
type InterpPart = <
    span: Span
    expression: AstNode
    format: FormatSpec?
>

// The format specifier grammar of §9.9: `d`, `x`, `b`, `.Nf`, or a padding width with an alignment.
enum FormatSpec:
    | Decimal
    | Hex
    | Binary
    | Fixed(<digits: int>)
    | Left(<width: int>)
    | Right(<width: int>)
    | Center(<width: int>)

// Format semantics to the stable wire code and amount slot, and back. A format
// node carries `FormatSpec`; only the ccr writer/reader sees FORMAT_* codes.
fn formatWire(format: FormatSpec?) -> int:
    // §5.6 / §10.13: an optional matches `none` or a binding. A variant pattern on
    // an optional would read the variant tag through the optional, which is not
    // there on `none`; the binding narrows first.
    return match format:
        | none => FORMAT_DEFAULT
        | found =>
            match found:
                | FormatSpec::Decimal => FORMAT_DECIMAL
                | FormatSpec::Hex => FORMAT_HEX
                | FormatSpec::Binary => FORMAT_BINARY
                | FormatSpec::Fixed(<digits: digits>) => FORMAT_FIXED
                | FormatSpec::Left(<width: width>) => FORMAT_LEFT
                | FormatSpec::Right(<width: width>) => FORMAT_RIGHT
                | FormatSpec::Center(<width: width>) => FORMAT_CENTER

fn formatAmount(format: FormatSpec?) -> int?:
    return match format:
        | none => none
        | found =>
            match found:
                | FormatSpec::Decimal => none
                | FormatSpec::Hex => none
                | FormatSpec::Binary => none
                | FormatSpec::Fixed(<digits: digits>) => digits
                | FormatSpec::Left(<width: width>) => width
                | FormatSpec::Right(<width: width>) => width
                | FormatSpec::Center(<width: width>) => width

fn formatFromWire(code: int, amount: int?) -> FormatSpec?:
    return match code:
        | FORMAT_DECIMAL => FormatSpec::Decimal
        | FORMAT_HEX => FormatSpec::Hex
        | FORMAT_BINARY => FormatSpec::Binary
        | FORMAT_FIXED => match amount:
            | none => none
            | digits => FormatSpec::Fixed(<digits: digits>)
        | FORMAT_LEFT => match amount:
            | none => none
            | width => FormatSpec::Left(<width: width>)
        | FORMAT_RIGHT => match amount:
            | none => none
            | width => FormatSpec::Right(<width: width>)
        | FORMAT_CENTER => match amount:
            | none => none
            | width => FormatSpec::Center(<width: width>)
        | _ => none

enum AstNode:
    | Bool(<span: Span, value: bool>)
    | None(<span: Span>)
    | Int(<span: Span, digits: int>)
    | Dex(<span: Span, text: int>)
    | String(<span: Span, text: int>)
    | Interp(<span: Span, parts: [InterpPart]>)
    | Ident(<span: Span, name: int>)
    | Path(<span: Span, segments: [int]>)
    | RelativeVariant(<span: Span, name: int>)
    | FunctionRef(<span: Span, name: int>)
    | Field(<span: Span, object: AstNode, name: int, optional: bool>)
    | Index(<span: Span, object: AstNode, index: AstNode, optional: bool>)
    | Call(<span: Span, callee: AstNode, arguments: [AstNode]>)
    | Tuple(<span: Span, elements: [AstNode]>)
    | Sequence(<span: Span, elements: [AstNode]>)
    | Spread(<span: Span, value: AstNode>)
    | Unary(<span: Span, operator: UnOp, operand: AstNode, mutable: bool>)
    | Binary(<span: Span, left: AstNode, right: AstNode, operator: BinOp>)
    | Assign(<span: Span, target: AstNode, value: AstNode>)
    | Compose(<span: Span, left: AstNode, right: AstNode>)
    | Return(<span: Span, value: AstNode?, errored: bool>)
    | Break(<span: Span>)
    | Next(<span: Span>)
    | Block(<span: Span, statements: [AstNode]>)
    | Label(<span: Span, name: int, forced: bool, negative: bool, arguments: [int]>)
    | Primitive(<span: Span, kind: PrimitiveKind, arguments: [AstNode]>)
    | Function(<span: Span, labels: [AstNode], name: int, receiver: Receiver?, parameters: [Parameter], result: TypeNode?, body: AstNode?>)
    | ImplDecl(<span: Span, target: TypeNode, contract: TypeNode?, methods: [AstNode]>)
    | TypeAlias(<span: Span, name: int, value: TypeNode>)
    | EnumDecl(<span: Span, name: int, variants: [VariantDecl]>)
    | Match(<span: Span, scrutinee: AstNode, arms: [MatchArm], exhaustive: bool>)
    | If(<span: Span, condition: AstNode, binding: PatternNode?, thenBranch: AstNode, elseBranch: AstNode?>)
    | Loop(<span: Span, body: AstNode>)
    | While(<span: Span, condition: AstNode, body: AstNode>)
    | For(<span: Span, pattern: PatternNode, source: AstNode, body: AstNode>)
    | Unsafe(<span: Span, body: AstNode>)
    | Range(<span: Span, start: AstNode, end: AstNode, inclusive: bool>)
    | Update(<span: Span, base: AstNode, entries: [UpdateEntry]>)
    | Coalesce(<span: Span, left: AstNode, right: AstNode>)
    | Go(<span: Span, body: AstNode>)
    | Await(<span: Span, value: AstNode>)
    | Yield(<span: Span, value: AstNode?>)
    | Pipeline(<span: Span, left: AstNode, right: AstNode>)
    | Lambda(<span: Span, parameters: [Parameter], result: TypeNode?, body: AstNode>)
    | GuardGroup(<span: Span, arms: [GuardArm]>)
    | Mapping(<span: Span, entries: [UpdateEntry]>)
    | Projection(<span: Span, base: AstNode, members: [int]>)
    | Catch(<span: Span, body: AstNode, arms: [CatchArm]>)
    | ComptimeBlock(<span: Span, body: AstNode>)
    | ComptimeDecl(<span: Span, body: AstNode>)
    | DeclarationItem(<span: Span, declaration: AstNode>)
    | Let(<span: Span, binding: PatternNode, declaredType: TypeNode?, mutable: bool, tags: [int], value: AstNode>)
    | Import(<span: Span, project: int?, path: [int], alias: int?>)
    | ModuleDecl(<span: Span, path: [int]>)
    | FileId(<span: Span, identifier: int>)
    | Directive(<span: Span, kind: DirectiveKind, argument: AstNode>)
    | Quantified(<span: Span, universal: bool, name: int, nameSpan: Span, type: TypeNode, body: AstNode>)
    | Imply(<span: Span, left: AstNode, right: AstNode>)
    | RelationValue(<span: Span, entries: [UpdateEntry]>)
    | InterfaceDecl(<span: Span, name: int, methods: [AstNode]>)

// One member of a `{}` region: a relation update or a dynamic mapping literal.
//
// The key form decides how the base's category interprets the member (§3.9): a named relation
// takes field names, a dynamic mapping takes a static string key or a computed `[expr]` key.
// Keeping the three forms distinct means the checker never has to re-read source text to know
// which one it got.
type UpdateEntry = <
    span: Span
    key: UpdateKey
    value: AstNode
>

enum UpdateKey:
    | Field(<name: int>)
    | StaticKey(<text: int>)
    | DynamicKey(<expr: AstNode>)

type VariantDecl = <
    span: Span
    name: int
    payload: [TypeNode]
>

// A parameter is part of a function's signature: a name and a type, nothing else. It is a
// record rather than an AstNode variant because a parameter is never a value expression;
// keeping the families apart stops one from being passed where the other is expected.
type Parameter = <
    span: Span
    name: int
    type: TypeNode?
>

// A resolved name. `declaration` is the syntax node itself, not an index into a node table: the tree
// is values, and a symbol that pointed at an index would need a table that no longer exists.
type ResolvedSymbol = <
    name: int
    kind: SymKind
    typeValue: int
    declaration: AstNode?
    owner: int
    isPublic: bool
    isMutable: bool
    span: Span?
>

// A structural finding about the graph itself, not about the source: the graph has no span for
// "this edge points nowhere", so a finding carries a code and a human detail instead of a position.
enum GraphFindingKind:
    | EdgeOutOfRange
    | EdgeCountMismatch
    | RegionRangeInvalid
    | RegionParentInvalid
    | FunctionRangeInvalid
    | ChainOutOfOrder
    | EntryRelationViolated
    | EntryIdentityMismatch
    | EntryFlagRetired

type GraphFinding = <
    kind: GraphFindingKind
    detail: string
>

enum SubgraphKind:
    | Func
    | Loop
    | For
    | Flow
    | Unsafe
    | If

// A region owns a contiguous node range: `enter` is the node index where the region was opened and
// `exit` where it was closed (`none` while it is still open). The start and count the schema names
// separately are this pair — storing them twice would allow the two copies to disagree.
type Subgraph = <
    kind: SubgraphKind
    enter: int
    exit: int?
    parent: int?
>

type IfaceMethod = <
    name: int
    parameterTypes: [TypeKind]
    parameterNodes: [AstNode]
    returnType: TypeKind
    returnNode: AstNode?
    selfMode: int
    parameterTerms: [int]
    returnTerm: int?
>

type InterfaceInfo = <
    name: int
    methods: [IfaceMethod]
    genericNames: [int]
    span: Span?
>

// ── 2b. Sources ──
// The compiler is encoding-agnostic: the reader decodes input once and hands
// over text, and the compiler derives the line structure from it. Nothing here
// names an encoding, a byte or a code unit, so a non-UTF-8 input is a reader
// decision, not a compiler assumption.
//
// Lines are stored without their terminators, and `text` keeps the exact
// decoded form, so neither a CRLF nor a trailing newline is lost.

type ManagedSourceFile = <
    path: string
    text: string
    library: int
    // Derived line-start byte offsets. Not a line table: it stores offsets into
    // `text`, not a second copy of it. A lookup then slices only the requested
    // line instead of scanning the whole file for every diagnostic.
    lineStarts: [int]
>

// Surface coordinates defined by the language's layout rules (§1.6).
type Position = <
    file: int
    line: int
    column: int
>

type Span = <
    start: Position
    end: Position
>

type SourceManager = <
    files: [ManagedSourceFile]
    main: int?
    prelude: int?
>

// Errors the source layer can produce. Lookups fail loudly instead of returning
// sentinels: a caller that ignores the failure has to swallow an explicit Err,
// which is visible in the function's derived error set.
enum SourceError:
    | FileIdOutOfRange
    | LineOutOfRange
    | NoMainFile

// Errors the lexer can produce. Malformed input is an error; a literal that is
// well formed but has no carrier is a distinct outcome, not an error.
enum LexError:
    | InvalidIntegerLiteral
    | IntegerLiteralRequiresDigits
    | InvalidDecimalLiteral
    | UnterminatedString
    // Temporary during the scanner rewrite: operator and string scanning are not
    // ported yet, so those characters are reported instead of being guessed.
    | UnsupportedCharacter

// ── 3. Compilation state ──
// Every former global table is a member of one state value. There is no
// ambient mutable storage: a compilation owns exactly one state, so two
// compilations cannot pollute each other's arrays and can run concurrently.
// A table's length is its sequence length; capacities and grow helpers are gone.

// ── restored graph and symbol tables ──
// These describe the graph and the tables the compilation state owns. They sit together because each is a home for facts that more
// than one pass reads.

// One call site seen by resolution: who calls, what it names, and where. `callee` is `none` when only a name is known.
type CallEdge = <
    caller: int
    callee: int?
    name: int
    span: Span
>

// One call edge in graph terms: the calling function record, and either the target function record or a method name when the
// target is resolved at run time. `node` is the dispatch node a dynamic edge came from.
type GraphCallEdge = <
    caller: int
    callee: int?
    methodName: int?
    dynamic: bool
    node: int?
>

// A function's body scope, recorded so the effect pass can find a function by its symbol.
type FunctionScope = <
    symbol: int
    moduleScope: int
    scope: int
>

// One scope a module path owns.
type ModuleScope = <
    project: int
    modulePath: [int]
    scope: int
>

// The variants one enum declares, in declaration order. The order is the numbering: a variant pattern compares a tag against the
// position of its variant in this list.
type EnumVariantTable = <
    declaration: int
    variants: [int]
    payloadArities: [int]
>

// One function as the graph knows it: its spelling, its signature kinds, its labels and the declaration it came from.
type FuncInfo = <
    name: int
    parameterTypes: [TypeKind]
    returnType: TypeKind
    declaration: AstNode?
    genericNames: [int]
    labels: [AstNode]
    // Whether the declaration carries the `builtin` label. The lowering reads this
    // marker rather than the label list: a label is an AST node, and reading one
    // back out of a record in a sequence is not something this backend does
    // reliably.
    builtin: bool
    // Whether the declaration has no body: `@[!extern]` (the runtime's) and
    // `@[!builtin]` (the lowering's) declare a function that has none. A call to one
    // is a boundary: its raw value is the call's value, with no Outcome wrapper.
    bodiless: bool
    span: Span?
>

// v6 has no nominal struct: this table stays empty on purpose. The type exists because the state names it.
type StructInfo = <
    name: int
    fieldNames: [int]
    fieldTypes: [TypeKind]
    genericNames: [int]
    span: Span?
>

// One enum declaration: name, variants as written, and its generic names.
type EnumInfo = <
    name: int
    variants: [VariantDecl]
    genericNames: [int]
    span: Span?
>

// A type alias: it does not create a nominal identity, so the value is the type the name stands for.
type TypeAlias = <
    name: int
    project: int
    value: TypeNode
    span: Span
    // The alias' value as a type row. A relation row stores (name, type) pairs in
    // the type item list, so the field names and field types are read from the type
    // space rather than kept in a second table beside it.
    typeRow: int
>

// A top-level binding: name, declared type when written, mutability.
type GlobalInfo = <
    name: int
    declaredType: TypeNode?
    mutable: bool
    span: Span
>

// One `impl Trait for Type`: the names as written and the methods it declares.
type ImplInfo = <
    traitName: int?
    typeName: int?
    methodNames: [int]
    methods: [AstNode]
    project: int
    span: Span
>

// One type row of the TYPE table.
type TypeRow = <
    kind: int
    data: int
    extra: int
>

// One node of the type-term DAG; which of `a`..`d` means what is decided by `tag`.
and TypeTerm = <
    tag: int
    a: int
    b: int
    c: int
    d: int
>

// How a case row decides: a literal value, an enum tag, a string index, the default arm, or a boolean variable.
enum MatchCaseKind:
    | Value
    | Enum
    | String
    | Default
    | Predicate

type DFMatchCase = <
    value: int
    kind: MatchCaseKind
    stringIndex: int?
    target: int
    flags: int
>

// One edge of the dataflow graph. Its source is the node that owns it.
type DFEdge = <
    toNode: int
    kind: DFEdgeKind
>

enum DFEdgeKind:
    | Data
    | State

type PendingDataflowEdge = <
    fromNode: int
    toNode: int
    kind: DFEdgeKind
>
type PendingHdfgNode = <
    node: DFNode
    region: int?
    source: Span?
    arguments: [int]
>


// One node of the dataflow graph.
enum NodeOperator:
    | BinaryOperator(<operator: BinOp>)
    | UnaryOperator(<operator: UnOp>)

type DFNode = <
    operation: IROp
    destinationVariable: int?
    operand1: int?
    operand2: int?
    operand3: int?
    semanticOperator: NodeOperator?
    format: FormatSpec?
    typeTerm: int?
    auxiliary: int?
    edges: [DFEdge]
>

// How a value is allowed to exist: who owns it, whether it can be recomputed, where it lives and how it may be copied.
enum ExistenceIdentity:
    | Variable(<variable: int>)
    | ConstantNode(<node: int>)
    | ExpressionNode(<node: int>)

enum ExistenceRecipe:
    | Recomputable
    | Unrecomputable

enum ExistenceAuthority:
    | Single
    | SharedReadonly
    | Unresolved

enum ExistenceLocation:
    | Unassigned
    | Frame
    | RegisterClass
    | SharedCell
    | DeviceEndpoint
    | ExternalEndpoint

enum ExistencePersistence:
    | Free
    | TransferRequired
    | ExternallyOwned

enum ExistenceReplicability:
    | Free
    | ReadonlyShare
    | Forbidden

// One entry of the existence table.
type Entry = <
    variable: int?
    version: int
    definition: int?
    liveStart: int
    liveEnd: int
    flags: int
    identity: ExistenceIdentity
    recipe: ExistenceRecipe
    authority: ExistenceAuthority
    location: ExistenceLocation
    locationRef: int?
    persistence: ExistencePersistence
    replicability: ExistenceReplicability
>

type MethodStore = <
    methodBytes: string
    methodCount: int
    methodCapacity: int
>

type FileStore = <
    fileBytes: string
    fileCount: int
    fileCapacity: int
    // The path is a text, so it lives in a typed column rather than in a cell of
    // the byte table: a text is not a machine word and must not be addressed as
    // one. The row stride keeps the cell reserved so the table's offsets stay
    // the format's offsets.
    filePaths: [string]
>

type ModuleStore = <
    moduleBytes: string
    moduleCount: int
    moduleCapacity: int
    modulePaths: [string]
>

type PluginTagStore = <
    pluginTagBytes: string
    pluginTagCount: int
    pluginTagCapacity: int
>

type PluginRtypeStore = <
    pluginRtypeBytes: string
    pluginRtypeCount: int
    pluginRtypeCapacity: int
>

type OpenDocStore = <
    openDocBytes: string
    openDocCount: int
    openDocCapacity: int
    openDocPaths: [string]
    openDocSources: [string]
>

type PurityInstanceStore = <
    purityInstBytes: string
    purityInstCount: int
    purityInstCapacity: int
>

type RegionLabelStore = <
    regionLabelBytes: string
    regionLabelCount: int
    regionLabelCapacity: int
>

// Syntax facts: the flat declaration table and the module-path segments, named by
// ranges from ParsedUnit. A unit names a range instead of carrying a list: a record
// with a sequence inside a sequence does not read back reliably.
type SyntaxFacts = <
    declarations: [AstNode]
    moduleSegments: [int]
>

// Binding facts: the names and scopes the frontend resolves. The flat tables stay
// word-only; declarations and type facts live in their own typed results.
type BindingFacts = <
    symbols: [ResolvedSymbol]
    scopeSymbols: [[int]]
    moduleScopes: [ModuleScope]
    globalInfos: [GlobalInfo]
    // Symbol-level call references and function body scopes recorded by resolution.
    // They are binding facts; the graph call structure is derived later from the HDFG.
    callEdges: [CallEdge]
    functionScopes: [FunctionScope]
>

// Type facts: type declarations (structs, enums, aliases, interfaces, impls),
// the type environment (rows/terms/items), function signatures and variable type
// slots. The PreGraph/PostGraph split is applied when HDFGBuilder takes the
// pre-graph slice and GraphDerivation may add post-graph facts.
type PreGraphTypeFacts = <
    structs: [StructInfo]
    enums: [EnumInfo]
    typeAliases: [TypeAlias]
    interfaces: [InterfaceInfo]
    implInfos: [ImplInfo]
    typeRows: [TypeRow]
    typeTerms: [TypeTerm]
    typeItems: [int]
    signatureOfFunction: [Signature]
    symbolType: [int?]
    // Function declaration records (parameter/return type kinds, declaration
    // nodes, labels, generic names) belong to the type-analysis result; their
    // canonical signatures are signatureOfFunction.
    functions: [FuncInfo]
>

// Type facts that may depend on the HDFG. Node result types are derived after
// lowering; they are not an input to HDFGBuilder. The post-graph type tables are
// private to this fact: GraphDerivation may extend the canonical type space for
// node result types without rewriting TypeFacts[PreGraph].
fn copyPreGraphTypeFacts(pre: PreGraphTypeFacts) -> PreGraphTypeFacts:
    return <
        structs: pre.structs
        enums: pre.enums
        typeAliases: pre.typeAliases
        interfaces: pre.interfaces
        implInfos: pre.implInfos
        typeRows: pre.typeRows
        typeTerms: pre.typeTerms
        typeItems: pre.typeItems
        signatureOfFunction: pre.signatureOfFunction
        symbolType: pre.symbolType
        functions: pre.functions
    >

fn preGraphTypeFactsWithTables(pre: PreGraphTypeFacts, typeRows: [TypeRow], typeTerms: [TypeTerm], typeItems: [int]) -> PreGraphTypeFacts:
    return <
        structs: pre.structs
        enums: pre.enums
        typeAliases: pre.typeAliases
        interfaces: pre.interfaces
        implInfos: pre.implInfos
        typeRows: typeRows
        typeTerms: typeTerms
        typeItems: typeItems
        signatureOfFunction: pre.signatureOfFunction
        symbolType: pre.symbolType
        functions: pre.functions
    >

type PostGraphTypeFacts = <
    nodeTypes: [int?]
    typeRows: [TypeRow]
    typeTerms: [TypeTerm]
    typeItems: [int]
>

type TypeFacts = <
    preGraph: PreGraphTypeFacts
>

// Derived indices and provenance beside the HDFG authority. Producer lookup,
// binding multiplicity and source spans can be rebuilt from the graph and frontend
// facts; they are not part of the semantic graph value itself.
type HdfgDerived = <
    nodeSources: [Span?]
    varProducers: IntTable
    variableBindingCount: [int]
>

// The HDFG authority: the program's semantic graph. Nodes carry their edges; the
// parallel columns (regions, semantic argument order) and the region and case
// tables belong to the same graph value.
type Hdfg = <
    nodes: [DFNode]
    nodeRegions: [int?]
    nodeArguments: [[int]]
    subgraphs: [Subgraph]
    graphCallEdges: [GraphCallEdge]
    cases: [DFMatchCase]
    // The graph's values: variable count/types/mutability and per-function node ranges.
    // Stable indices are internal to the graph value, not cross-stage handles.
    variableCount: int
    variableTypes: [int?]
    variableMutable: [int]
    // Parameter bindings are graph semantics (the HDFG owns parameter order), not
    // pre-graph type-analysis facts.
    functionParameters: [[ParameterBinding]]
    globalVariables: IntTable
    dataflowFunctionStarts: [int]
    dataflowFunctionCounts: [int]
    // Construction-only buffers. HDFGBuilder materializes these into the
    // authoritative graph before HDFGComplete; the completed graph has them empty.
>

// The four property groups are separate enums, not one combined status. The
// SolutionSpace category carries one record per HDFG region. Unknown is a real
// value: absence of a solver conclusion must never be reported as unsatisfiable.

enum PropertyDomainState:
    | Unknown
    | Partial
    | Typed

enum PropertySatisfaction:
    | Unknown
    | Satisfied
    | Unsatisfied

enum PropertyCardinality:
    | Unknown
    | Empty
    | Unique
    | Finite
    | Infinite

enum PropertyOrderTopology:
    | Unknown
    | None
    | Partial
    | Lattice

enum PropertyComputability:
    | Unknown
    | Computable
    | Uncomputable
    | Undecidable

enum PropertyMaterializability:
    | Unknown
    | Materializable
    | NotMaterializable

type SolutionSpaceFact = <
    region: int
    ownerFunction: int?
    regionKind: SubgraphKind
    nodeStart: int
    nodeEnd: int
    parent: int?
    sourceFingerprint: string
    unknownValueCount: int
    typeDomain: PropertyDomainState
    constraints: int
    satisfaction: PropertySatisfaction
    cardinality: PropertyCardinality
    orderTopology: PropertyOrderTopology
    computability: PropertyComputability
    materializability: PropertyMaterializability
>

enum PropertyDeterminism:
    | Unknown
    | Deterministic
    | Nondeterministic

enum PropertyResourceBound:
    | Unknown
    | Bounded
    | Unbounded

enum PropertyPointerKind:
    | Unknown
    | Reference
    | Pointer
    | Slice

enum PropertyAliasState:
    | Unknown
    | Disjoint
    | MayAlias
    | MustAlias

type DeterminismFact = <
    functionIndex: int
    status: PropertyDeterminism
>

type ResourceFact = <
    functionIndex: int
    nodeCount: int
    parameterCount: int
    definitionCount: int
    regionCount: int
    bound: PropertyResourceBound
>

type PointerFact = <
    variable: int
    functionIndex: int?
    kind: PropertyPointerKind
    pointeeTypeRow: int?
    pointsTo: [int]
    aliasState: PropertyAliasState
>

// ByteAccess is the permission evidence for one access mode. Unknown and
// Denied are intentionally distinct: an unfinished analysis must not turn
// into a read-write permission, and a proven denial is not an unknown.
enum ByteAccess:
    | Unknown
    | Possible
    | Proven
    | Denied

type BytePermission = <
    read: ByteAccess
    write: ByteAccess
>

// A half-open byte interval. `high < 0` means the interval is unbounded.
type AnalysisInterval = <
    low: int
    high: int
>

type AnalysisPathAtom = <
    matchNode: int
    row: int
    taken: bool
>

type AnalysisPathPredicate = <
    atoms: [AnalysisPathAtom]
    unknown: bool
>

type AnalysisObligation = <
    node: int
    subject: int
    interval: AnalysisInterval
    reason: string
>

type BytePermissionFact = <
    variable: int
    functionIndex: int?
    interval: AnalysisInterval
    permission: BytePermission
>

type BytePermissionSummaryEffect = <
    parameter: int?
    interval: AnalysisInterval
    read: ByteAccess
    write: ByteAccess
    path: AnalysisPathPredicate
>

type BytePermissionSummary = <
    functionIndex: int
    effects: [BytePermissionSummaryEffect]
>

type BytePermissionObligation = <
    detail: AnalysisObligation
    access: ByteAccess
>

type PointerAliasFact = <
    left: int
    right: int
    state: PropertyAliasState
>

// Property facts: the effect/purity results derived from the graph and its call
// structure (produced by the summmary/effect pass and graph effect analysis).
// solutionSpaces is the SolutionSpace category; its properties stay Unknown
// until a constraint model or solver supplies a justified conclusion.
type PropertyFacts = <
    functionEffects: [EffectScheme]
    graphFunctionEffects: [EffectRow]
    // Purity is a property of functions, not a type declaration field: it is
    // produced from the effect summary / graph analysis.
    functionPurity: [bool]
    solutionSpaces: [SolutionSpaceFact]
    determinism: [DeterminismFact]
    resources: [ResourceFact]
    pointers: [PointerFact]
    pointerAliases: [PointerAliasFact]
    bytePermissions: [BytePermissionFact]
    bytePermissionSummaries: [BytePermissionSummary]
    bytePermissionObligations: [BytePermissionObligation]
>

// Completeness facts: stage/scope barriers. They are produced where the named
// scope is complete and gate the next stage. They are distinct from a fact's own
// completeness value.
type CsrObligation = <
    text: string
    reason: string
    kind: int
    origin: int
    scope: int
    nodeIndex: int
    generator: string
    sourcePath: string
    sourceDigest: string
    sourceStart: int
    sourceEnd: int
    startLine: int
    startColumn: int
    endLine: int
    endColumn: int
>

type VerificationObligations = <
    obligations: [CsrObligation]
>

type ConstraintFact = <
    nodeIndex: int
    kind: int
    conditionVariable: int?
    functionIndex: int?
    sourceSpan: Span?
>

type ConstraintFacts = <
    constraints: [ConstraintFact]
>

type CompletenessFacts = <
    hdfgComplete: bool
    graphDerivationComplete: bool
    propertyAnalysisComplete: bool
    constraintComplete: bool
    obligationsComplete: bool
    existenceSettled: bool
    mappingComplete: bool
    encodingComplete: bool
    attestationComplete: bool
    verificationComplete: bool
>

// The canonical value of a named completeness fact. Completeness facts carry a
// single boolean, so their value equality is exact and can drive scheduler
// versioning without a producer-supplied change flag.
fn completenessFactValueKey(completeness: CompletenessFacts, subject: int) -> string:
    value := match subject:
        | 1 => completeness.hdfgComplete
        | 2 => completeness.graphDerivationComplete
        | 3 => completeness.propertyAnalysisComplete
        | 4 => completeness.existenceSettled
        | 5 => completeness.mappingComplete
        | 6 => completeness.encodingComplete
        | 7 => completeness.attestationComplete
        | 8 => completeness.verificationComplete
        | 9 => completeness.constraintComplete
        | 10 => completeness.obligationsComplete
        | _ => false
    return match value:
        | true => "complete:true"
        | false => "complete:false"


// The existence lattice: the authoritative entry table of the existence layer.
// It is written by the settlement stage; lower stages only produce the facts it
// consumes.
type ExistenceLattice = <
    entries: [Entry]
>

// One execution-domain constraint carried by a function label. It is deployment
// metadata derived from the syntax tree, not part of the HDFG's semantic value.
enum DomainConstraintKind:
    | Prefer
    | Avoid
    | Require
    | Forbid

type FunctionDomainConstraint = <
    functionIndex: int
    domain: string
    kind: DomainConstraintKind
>

// Graph facts: derived facts about the graph's call structure, task origins and
// function scopes (produced by resolution/lowering; not the graph's nodes/edges).
enum DependencyStructure:
    | Dag
    | Cyclic
    | Unknown

enum LoopSemantics:
    | Iter
    | Fixpt
    | Unknown
    | NotApplicable

enum RelationForm:
    | Mutual
    | Nonmutual
    | Unknown
    | NotApplicable

enum ProfileKnowledge:
    | Full
    | Partial
    | Unknown

enum DependencyReason:
    | Acyclic
    | Cycle
    | Invalid

enum LoopReason:
    | NoCycle
    | Progress
    | NoProgress
    | NotOwned
    | Invalid
    | FixptProof

enum RelationReason:
    | NoDependency
    | OneWay
    | StateFeedback
    | MutualCandidate
    | Invalid
    | MutualProof

// V6 M1 four-dimensional classification of one HDFG region. The dimensions are
// independent; FIXPT and MUTUAL are not emitted without a proof receipt.
type GraphRegionProfile = <
    region: int
    ownerFunction: int?
    regionKind: SubgraphKind
    nodeStart: int
    nodeEnd: int
    parent: int?
    dependency: DependencyStructure
    loopSemantics: LoopSemantics
    relationForm: RelationForm
    knowledge: ProfileKnowledge
    dependencyReason: DependencyReason
    loopReason: LoopReason
    relationReason: RelationReason
    dataEdges: int
    stateEdges: int
    controlEdges: int
    stores: int
    feedbackVariables: int
    mutualCandidates: int
    controlBackEdges: int
>

type GraphFacts = <
    // Resolved call structure: dynamic edges become static when the receiver's
    // type decides an impl target. This is derived from the HDFG and belongs to
    // GraphFacts, not to the immutable graph value.
    graphCallEdges: [GraphCallEdge]
    taskValues: [TaskOrigin]
    // Execution-domain constraints extracted from function labels. Mapping uses
    // these as region requirements; the HDFG itself never mentions a domain.
    functionDomains: [FunctionDomainConstraint]
    // V6 M1 graph classification profiles, one per HDFG region.
    regionProfiles: [GraphRegionProfile]
>

// A versioned target description supplied by the driver/workspace. It is an
// input to Mapping/MappingVerification, never part of the HDFG or of the
// SourceClosure identity.
type TargetProfile = <
    version: int
    name: string
    pointerBits: int
    capabilities: [string]
    abi: [string]
    authorization: [string]
    // Logical execution domains the deployment provides. "cpu" is always present.
    executionDomains: [string]
>

fn defaultTargetProfile() -> TargetProfile:
    return <
        version: 1
        name: "x86_64-linux"
        pointerBits: 64
        capabilities: ["x86_64", "linux"]
        abi: ["sysv-amd64"]
        authorization: []
        executionDomains: ["cpu"]
    >

// The map stage's authority: one node per HDFG region, with the selected
// execution domain and the status of that placement. The plan is an overlay on
// the HDFG; it is not a second semantic graph.
enum MappingStatus:
    | Automatic
    | Preferred
    | Required
    | NonExecutable
    | Unknown

type MappingPlanNode = <
    region: int
    ownerFunction: int?
    regionKind: SubgraphKind
    parent: int?
    domain: string
    status: MappingStatus
    migrationRequired: bool
    capability: bool
>

type MappingPlan = <
    targetKey: string
    // The property and existence fact identities the placement was computed
    // against. A changed derivation invalidates the plan even when the chosen
    // domains happen to stay the same.
    propertyKey: string
    existenceKey: string
    nodes: [MappingPlanNode]
>

type MappingReceipt = <
    planKey: string
    targetKey: string
    verified: bool
    problems: [string]
>

// One entry in the independent artifact manifest. Components that this compiler
// does not yet emit are recorded as Missing rather than omitted.
enum AttestationComponentState:
    | Present
    | Missing

type AttestationComponent = <
    name: string
    identity: string
    state: AttestationComponentState
>

type VerificationFacts = <
    mappingReceiptVerified: bool
    encodingRoundTrip: bool
    problems: [string]
>

enum AttestationStatus:
    | Incomplete
    | ComponentsVerified
    | TranslationValidated
    | FullyVerified

// External evidence the compiler cannot manufacture itself: the target artifact,
// the translation-validation result, and the verification-kernel identity. The
// empty value is the honest default while those producers are absent.
type AttestationEvidence = <
    targetArtifact: string
    translationValidation: string
    verificationKernel: string
>

type ArtifactAttestation = <
    compilerIdentity: string
    sourceClosureKey: string
    targetKey: string
    mappingPlanKey: string
    mappingReceiptKey: string
    encodingKey: string
    ccrDigest: string
    components: [AttestationComponent]
    // Status separates component validation from full issuance:
    // Incomplete -> a present component failed validation;
    // ComponentsVerified -> every present component validated, but the manifest
    //   is not complete (target artifact / translation validation / kernel missing);
    // TranslationValidated -> target and translation-validation evidence is present;
    // FullyVerified -> every design component is present and validated.
    status: AttestationStatus
    // Complete means every artifact named by the design is present. The
    // availability/components fields let a consumer distinguish an incomplete
    // manifest from a failed validation of the components that do exist.
    complete: bool
    verified: bool
    problems: [string]
>

fn emptyArtifactAttestation() -> ArtifactAttestation:
    return <
        compilerIdentity: ""
        sourceClosureKey: ""
        targetKey: ""
        mappingPlanKey: ""
        mappingReceiptKey: ""
        encodingKey: ""
        ccrDigest: ""
        components: []
        status: AttestationStatus::Incomplete
        complete: false
        verified: false
        problems: []
    >

type Signature = <
    parameterTypes: [int]
    resultType: int
    genericTypes: [int]
>

// A declared parameter as the graph knows it: the name it was written with and the variable it denotes.
enum ComptimeValue:
    | IntValue(<value: int>)
    | BoolValue(<value: bool>)
    | StringValue(<value: string>)
    | UnitValue
    | NoneValue

type ComptimeDeclaration = <
    node: AstNode
    origin: Span
>

type ComptimeResult = <
    value: int?
    declarations: [ComptimeDeclaration]
>

type ParameterBinding = <
    name: int
    variable: int
>

type TaskOrigin = <
    taskVariable: int
    spawnNode: int
>

// One active error sink.
type ErrorSink = <
    jumps: [int]
    payloads: [int]
    local: int
>

// One active loop while lowering its body: `break` and `next` both need a target the loop knows only after its body exists, so the
// jumps are collected here and patched when the loop's labels are placed.
type LoopFrame = <
    breakJumps: [int]
    nextJumps: [int]
>

// Per-compilation lowering workspace. It is scratch state local to the lowering
// stages, grouped here so the shared CompilerState does not accumulate unrelated
// current-span/current-function fields.
type LoweringWorkspace = <
    currentSpan: Span?
    currentFunction: int
    currentProject: int
    subgraphStack: [int]
    scopeCounter: int
    loopStack: [LoopFrame]
    errorSinks: [ErrorSink]
>

type CompilerState = <
    strings: [string]
    // Hash index over `strings`: text hash -> most recent string id. Collisions
    // chain through `stringNext`; both are part of the state so interning is
    // O(1) expected and does not copy the whole string table per new name.
    stringIndex: IntMap
    stringNext: [int]
    tokens: [Token]
    // Frontend binding facts (names, scopes, enum variant names, globals).
    bindings: BindingFacts
    // Construction-time scope membership: one head per scope and a next-link
    // per symbol. Declaring a symbol updates only its scope head instead of
    // copying the whole scope table; Binding materializes `scopeSymbols` once.
    scopeSymbolHeads: MutableIntMap
    scopeSymbolNext: [int]
    // Frontend type facts (declarations, type environment, signatures).
    types: TypeFacts
    // Frontend-owned cache for typeItem run reuse. It is the mutable map
    // variant because this cache is scratch state, while IntMap keeps the value
    // semantics frontend branch environments need.
    typeItemCache: MutableIntMap
    // Construction-phase patch maps for HDFG lowering. Kept at this level rather
    // than inside the nested Hdfg record so mutable-map writes are visible to
    // lowering reads before the graph is materialized.
    pendingNodePatchMap: MutableIntMap
    pendingNodeArgumentMap: MutableIntMap
    pendingVariableTypeMap: MutableIntMap
    pendingVariableMutableMap: MutableIntMap
    pendingVariableBindingCountMap: MutableIntMap
    pendingHdfgNodes: [PendingHdfgNode]
    pendingHdfgEdges: [PendingDataflowEdge]
    pendingHdfgNodePatches: [DFNode]
    pendingHdfgNodeArgumentPatches: [[int]]
    pendingHdfgVariableTypes: [int?]
    pendingHdfgVariableMutable: [int]
    pendingHdfgVariableBindingCounts: [int]
    pendingVarProducers: MutableIntMap
    pendingStoredVariables: MutableIntMap
    // Function symbol type rows collected during registration and applied to
    // `types.preGraph.symbolType` in one pass, instead of replacing that table
    // once per function.
    pendingSymbolTypes: MutableIntMap
    // Function graph ranges, function parameter lists, and region exits are
    // collected while lowering and materialized into the HDFG once. Updating
    // those tables by replaceItem per function or region copies the whole table
    // each time and is quadratic in the number of functions.
    pendingDataflowFunctionStarts: MutableIntMap
    pendingDataflowFunctionCounts: MutableIntMap
    pendingDataflowFunctionLimit: int
    pendingFunctionParameterLists: [[ParameterBinding]]
    pendingFunctionParameterSlots: MutableIntMap
    pendingFunctionParameterLimit: int
    pendingSubgraphExits: MutableIntMap
    // Match-case rows are appended as the table grows; patching a row records
    // an update in this overlay instead of copying the whole case table.
    pendingCaseUpdates: [DFMatchCase]
    pendingCaseUpdateSlots: MutableIntMap
    // Lookup indexes for the two symbol-like tables built during a compile:
    // function records by name for lowering, and function symbols by name for
    // type registration. First declaration wins, matching the old linear scan.
    functionIndicesByName: MutableIntMap
    functionSymbolsByName: MutableIntMap
    parameterFunctionsByVariable: MutableIntMap
    parameterPositionsByVariable: MutableIntMap
    typeAliasesByName: MutableIntMap
    typeAliasNext: [int]
    typeAliasTypeRowCache: MutableIntMap
    typeAliasTypeRowsReady: bool
    moduleSymbolsByName: MutableIntMap
    enumIndicesByName: MutableIntMap
    variantFirstEnumByName: MutableIntMap
    variantFirstOrdinalByName: MutableIntMap
    variantFirstArityByName: MutableIntMap
    noneVariantFacts: [EnumVariantFacts]
    noneVariantFactsIndexed: bool
    // Type rows are interned by a hash chain instead of scanning every row for
    // each constant/type construction. The chain is rebuilt when rows arrive
    // from a loaded unit rather than through addTypeRow.
    typeRowIndexByHash: MutableIntMap
    typeRowNext: [int]
    typeProjectsByName: MutableIntMap
    typeProjectsIndexed: bool
    // Type-fill indexes over a completed graph: StoreFields by subject and
    // predecessor variables by Phi. Built once, before the type fill passes.
    typedGraphIndexesReady: bool
    storeFieldHeadBySubject: MutableIntMap
    storeFieldNextByNode: MutableIntMap
    phiInputHeadByPhi: MutableIntMap
    phiInputVariables: [int?]
    phiInputNext: [int]
    // The program's semantic graph (HDFG authority).
    hdfg: Hdfg
    // Rebuildable indices and provenance kept beside the graph authority.
    hdfgDerived: HdfgDerived
    // The legacy instruction list the graph converter can also consume.
    irInstructions: [IRInstr]
    // Lowering scratch workspace (current project/function/span, regions and sinks).
    lowering: LoweringWorkspace
    irFunctionStarts: [int]
    irFunctionCounts: [int]
    diagnostics: [Diagnostic]
    methods: MethodStore
    files: FileStore
    mods: ModuleStore
    pluginTags: PluginTagStore
    pluginRtypes: PluginRtypeStore
    openDocs: OpenDocStore
    purityInstances: PurityInstanceStore
    regionLabels: RegionLabelStore
    comptimeDepth: int
    comptimeResults: [ComptimeResult]
    pendingComptimeDeclarations: [ComptimeDeclaration]
    sequenceDataName: int
    sequenceLengthName: int
    // Reference rows with an unresolved target, materialized once before lowering.
    // Lowering reuses these rows so the pre-graph type space stays immutable.
    pointerReferenceRow: int
    pointerMutableReferenceRow: int
    // Driver-level timing diagnostics. It is explicit state, not a process global.
    timingDiagnostics: bool
>

// A fresh top-level CompilerState record over an isolated pre-graph type fact.
// Nested records may alias their inputs unless they are rebuilt; only `types` is
// rebuilt here because the type workspace is the part that analysis mutates.
fn typeWorkspaceState(state: &CompilerState, pre: PreGraphTypeFacts) -> CompilerState:
    lowering := state.lowering
    return <
        strings: state.strings
        stringIndex: state.stringIndex
        stringNext: state.stringNext
        tokens: state.tokens
        bindings: state.bindings
        scopeSymbolHeads: state.scopeSymbolHeads
        scopeSymbolNext: state.scopeSymbolNext
        types: <preGraph: pre>
        typeItemCache: state.typeItemCache
        pendingNodePatchMap: state.pendingNodePatchMap
        pendingNodeArgumentMap: state.pendingNodeArgumentMap
        pendingVariableTypeMap: state.pendingVariableTypeMap
        pendingVariableMutableMap: state.pendingVariableMutableMap
        pendingVariableBindingCountMap: state.pendingVariableBindingCountMap
        pendingHdfgNodes: state.pendingHdfgNodes
        pendingHdfgEdges: state.pendingHdfgEdges
        pendingHdfgNodePatches: state.pendingHdfgNodePatches
        pendingHdfgNodeArgumentPatches: state.pendingHdfgNodeArgumentPatches
        pendingHdfgVariableTypes: state.pendingHdfgVariableTypes
        pendingHdfgVariableMutable: state.pendingHdfgVariableMutable
        pendingHdfgVariableBindingCounts: state.pendingHdfgVariableBindingCounts
        pendingVarProducers: state.pendingVarProducers
        pendingStoredVariables: state.pendingStoredVariables
        pendingSymbolTypes: state.pendingSymbolTypes
        pendingDataflowFunctionStarts: state.pendingDataflowFunctionStarts
        pendingDataflowFunctionCounts: state.pendingDataflowFunctionCounts
        pendingDataflowFunctionLimit: state.pendingDataflowFunctionLimit
        pendingFunctionParameterLists: state.pendingFunctionParameterLists
        pendingFunctionParameterSlots: state.pendingFunctionParameterSlots
        pendingFunctionParameterLimit: state.pendingFunctionParameterLimit
        pendingSubgraphExits: state.pendingSubgraphExits
        pendingCaseUpdates: state.pendingCaseUpdates
        pendingCaseUpdateSlots: state.pendingCaseUpdateSlots
        functionIndicesByName: state.functionIndicesByName
        functionSymbolsByName: state.functionSymbolsByName
        parameterFunctionsByVariable: state.parameterFunctionsByVariable
        parameterPositionsByVariable: state.parameterPositionsByVariable
        typeAliasesByName: state.typeAliasesByName
        typeAliasNext: state.typeAliasNext
        typeAliasTypeRowCache: state.typeAliasTypeRowCache
        typeAliasTypeRowsReady: state.typeAliasTypeRowsReady
        moduleSymbolsByName: state.moduleSymbolsByName
        enumIndicesByName: state.enumIndicesByName
        variantFirstEnumByName: state.variantFirstEnumByName
        variantFirstOrdinalByName: state.variantFirstOrdinalByName
        variantFirstArityByName: state.variantFirstArityByName
        noneVariantFacts: state.noneVariantFacts
        noneVariantFactsIndexed: state.noneVariantFactsIndexed
        typeRowIndexByHash: mutableIntMap()
        typeRowNext: []
        typeProjectsByName: state.typeProjectsByName
        typeProjectsIndexed: state.typeProjectsIndexed
        typedGraphIndexesReady: state.typedGraphIndexesReady
        storeFieldHeadBySubject: state.storeFieldHeadBySubject
        storeFieldNextByNode: state.storeFieldNextByNode
        phiInputHeadByPhi: state.phiInputHeadByPhi
        phiInputVariables: state.phiInputVariables
        phiInputNext: state.phiInputNext
        hdfg: state.hdfg
        hdfgDerived: state.hdfgDerived
        irInstructions: state.irInstructions
        lowering: <
            currentSpan: lowering.currentSpan
            currentFunction: lowering.currentFunction
            currentProject: lowering.currentProject
            subgraphStack: lowering.subgraphStack
            scopeCounter: lowering.scopeCounter
            loopStack: lowering.loopStack
            errorSinks: lowering.errorSinks
        >
        irFunctionStarts: state.irFunctionStarts
        irFunctionCounts: state.irFunctionCounts
        diagnostics: state.diagnostics
        methods: state.methods
        files: state.files
        mods: state.mods
        pluginTags: state.pluginTags
        pluginRtypes: state.pluginRtypes
        openDocs: state.openDocs
        purityInstances: state.purityInstances
        regionLabels: state.regionLabels
        comptimeDepth: state.comptimeDepth
        comptimeResults: state.comptimeResults
        pendingComptimeDeclarations: state.pendingComptimeDeclarations
        sequenceDataName: state.sequenceDataName
        sequenceLengthName: state.sequenceLengthName
        pointerReferenceRow: state.pointerReferenceRow
        pointerMutableReferenceRow: state.pointerMutableReferenceRow
        timingDiagnostics: state.timingDiagnostics
    >

// A fresh state for one compilation. Nothing is inherited from an earlier run.
@[!pub]
fn emptyCompilerState() -> CompilerState:
    // The literal lists the fields in the record's declaration order. A record is
    // a layout, and its construction states the same order the type does.
    return <
        strings: []
        stringIndex: intMap()
        stringNext: []
        tokens: []
        bindings: <symbols: [], scopeSymbols: [], moduleScopes: [], globalInfos: [], callEdges: [], functionScopes: []>
        scopeSymbolHeads: mutableIntMap()
        scopeSymbolNext: []
        types: <preGraph: <structs: [], enums: [], typeAliases: [], interfaces: [], implInfos: [], typeRows: [], typeTerms: [], typeItems: [], signatureOfFunction: [], symbolType: [], functions: []>>
        typeItemCache: mutableIntMap()
        pendingNodePatchMap: mutableIntMap()
        pendingNodeArgumentMap: mutableIntMap()
        pendingVariableTypeMap: mutableIntMap()
        pendingVariableMutableMap: mutableIntMap()
        pendingVariableBindingCountMap: mutableIntMap()
        pendingHdfgNodes: []
        pendingHdfgEdges: []
        pendingHdfgNodePatches: []
        pendingHdfgNodeArgumentPatches: []
        pendingHdfgVariableTypes: []
        pendingHdfgVariableMutable: []
        pendingHdfgVariableBindingCounts: []
        pendingVarProducers: mutableIntMap()
        pendingStoredVariables: mutableIntMap()
        pendingSymbolTypes: mutableIntMap()
        pendingDataflowFunctionStarts: mutableIntMap()
        pendingDataflowFunctionCounts: mutableIntMap()
        pendingDataflowFunctionLimit: 0
        pendingFunctionParameterLists: []
        pendingFunctionParameterSlots: mutableIntMap()
        pendingFunctionParameterLimit: 0
        pendingSubgraphExits: mutableIntMap()
        pendingCaseUpdates: []
        pendingCaseUpdateSlots: mutableIntMap()
        functionIndicesByName: mutableIntMap()
        functionSymbolsByName: mutableIntMap()
        parameterFunctionsByVariable: mutableIntMap()
        parameterPositionsByVariable: mutableIntMap()
        typeAliasesByName: mutableIntMap()
        typeAliasNext: []
        typeAliasTypeRowCache: mutableIntMap()
        typeAliasTypeRowsReady: false
        moduleSymbolsByName: mutableIntMap()
        enumIndicesByName: mutableIntMap()
        variantFirstEnumByName: mutableIntMap()
        variantFirstOrdinalByName: mutableIntMap()
        variantFirstArityByName: mutableIntMap()
        noneVariantFacts: []
        noneVariantFactsIndexed: false
        typeRowIndexByHash: mutableIntMap()
        typeRowNext: []
        typeProjectsByName: mutableIntMap()
        typeProjectsIndexed: false
        typedGraphIndexesReady: false
        storeFieldHeadBySubject: mutableIntMap()
        storeFieldNextByNode: mutableIntMap()
        phiInputHeadByPhi: mutableIntMap()
        phiInputVariables: []
        phiInputNext: []
        hdfg: <
            nodes: []
            nodeRegions: []
            nodeArguments: []
            subgraphs: []
            graphCallEdges: []
            cases: []
            variableCount: 0
            variableTypes: []
            variableMutable: []
            functionParameters: []
            globalVariables: newIntTable()
            dataflowFunctionStarts: []
            dataflowFunctionCounts: []
        >
        hdfgDerived: <nodeSources: [], varProducers: newIntTable(), variableBindingCount: []>
        irInstructions: []
        lowering: <currentSpan: none, currentFunction: 0, currentProject: 0, subgraphStack: [], scopeCounter: 0, loopStack: [], errorSinks: []>
        irFunctionStarts: []
        irFunctionCounts: []
        diagnostics: []
        methods: <methodBytes: "", methodCount: 0, methodCapacity: 0>
        files: <fileBytes: "", fileCount: 0, fileCapacity: 0, filePaths: []>
        mods: <moduleBytes: "", moduleCount: 0, moduleCapacity: 0, modulePaths: []>
        pluginTags: <pluginTagBytes: "", pluginTagCount: 0, pluginTagCapacity: 0>
        pluginRtypes: <pluginRtypeBytes: "", pluginRtypeCount: 0, pluginRtypeCapacity: 0>
        openDocs: <openDocBytes: "", openDocCount: 0, openDocCapacity: 0, openDocPaths: [], openDocSources: []>
        purityInstances: <purityInstBytes: "", purityInstCount: 0, purityInstCapacity: 0>
        regionLabels: <regionLabelBytes: "", regionLabelCount: 0, regionLabelCapacity: 0>
        comptimeDepth: 0
        comptimeResults: []
        pendingComptimeDeclarations: []
        sequenceDataName: -1
        sequenceLengthName: -1
        pointerReferenceRow: -1
        pointerMutableReferenceRow: -1
        timingDiagnostics: false
    >

// Passes receive `state: &mut CompilerState` and reach every table through it.
// Appending is `state.irInstructions = [...state.irInstructions, instruction]`;
// there is no global to fall back on and no shared buffer to clean up between
// runs. States still kept as globals today (source map, diagnostics, target
// configuration, caches) fold into this record during migration, grouped by the
// pass that owns them.

// ── type space ──

// Type-row kinds, matching the TYPE segment vocabulary. `TYP_RELATION` and `TYP_FUNCTION` are the two shapes the v6 relational and
// function types need; their element lists are runs in `typeItems`.
TYPE_ROW_BASE : int = 0
TYPE_ROW_NAMED : int = 1
TYPE_ROW_ARRAY : int = 2
TYPE_ROW_REF : int = 3
TYPE_ROW_PTR : int = 4
TYPE_ROW_GENERIC_PARAM : int = 7
TYPE_ROW_GENERIC_APPLY : int = 8
TYPE_ROW_SLICE : int = 9
TYPE_ROW_TUPLE : int = 10
TYPE_ROW_DYN : int = 11
TYPE_ROW_OPTIONAL : int = 12
TYPE_ROW_NULL : int = 13
TYPE_ROW_RELATION : int = 14
TYPE_ROW_FUNCTION : int = 15
TYPE_ROW_EXTERN_FUNCTION : int = 17
// No type is known for this value yet. It is a real row, not a null row: a
// sequence of unknown elements has a known shape and an unknown element type.
TYPE_ROW_UNKNOWN : int = 16

// Type-term tags, matching the TYPE segment's term vocabulary (`TT_*` in type_terms.cr): a term is a DAG of set operations over
// atoms, where an atom names a type row.
TYPE_TERM_BOTTOM : int = 0
TYPE_TERM_TOP : int = 1
TYPE_TERM_TOP_K : int = 2
TYPE_TERM_UNION : int = 3
TYPE_TERM_INTERSECT : int = 4
TYPE_TERM_NOT : int = 5
TYPE_TERM_MU : int = 6
TYPE_TERM_ATOM : int = 7
TYPE_TERM_VAR : int = 8
TYPE_TERM_NIL : int = 9
TYPE_TERM_CONS : int = 10

// Add a type row structurally: equal rows share an index. A linear scan is enough because a unit's type space is small; identity
// by index is what the rest of the compiler relies on, so sharing is not an optimisation but the representation.
@[!pub]
fn typeRowHash(kind: int, data: int, extra: int) -> int:
    hash := (kind * 131 + data + 7) % 1000000007
    return (hash * 131 + extra + 11) % 1000000007

fn ensureTypeRowIndex(state: &mut CompilerState):
    rows := state.types.preGraph.typeRows
    if sequenceCount(state.typeRowNext) == sequenceCount(rows):
        return
    state.typeRowIndexByHash = mutableIntMap()
    nexts: [int], mut = []
    index: int, mut = 0
    for row in rows:
        hash := typeRowHash(row.kind, row.data, row.extra)
        head := match mutableIntMapGet(&state.typeRowIndexByHash, hash):
            | none => -1
            | found => found
        nexts = [...nexts, head]
        mutableIntMapPut(&mut state.typeRowIndexByHash, hash, index)
        index += 1
    state.typeRowNext = nexts

fn addTypeRow(state: &mut CompilerState, kind: int, data: int, extra: int) -> int:
    ensureTypeRowIndex(state)
    hash := typeRowHash(kind, data, extra)
    head := match mutableIntMapGet(&state.typeRowIndexByHash, hash):
        | none => -1
        | found => found
    index: int, mut = head
    while index >= 0:
        row := state.types.preGraph.typeRows[index]
        if row.kind == kind && row.data == data && row.extra == extra:
            return index
        index = state.typeRowNext[index]
    rowIndex := sequenceCount(state.types.preGraph.typeRows)
    state.types.preGraph.typeRows = [...state.types.preGraph.typeRows, <kind: kind, data: data, extra: extra>]
    state.typeRowNext = [...state.typeRowNext, head]
    mutableIntMapPut(&mut state.typeRowIndexByHash, hash, rowIndex)
    return rowIndex

// Add a type term structurally, the same way.
@[!pub]
fn addTypeTerm(state: &mut CompilerState, tag: int, a: int, b: int, c: int, d: int) -> int:
    index: int, mut = 0
    for term in state.types.preGraph.typeTerms:
        if term.tag == tag && term.a == a && term.b == b && term.c == c && term.d == d:
            return index
        index += 1
    state.types.preGraph.typeTerms = [...state.types.preGraph.typeTerms, <tag: tag, a: a, b: b, c: c, d: d>]
    return index

// Append a run of element ids and return its start. `TypeRow.data` is the count and `TypeRow.extra` the start, so a tuple, relation,
// generic application and function type all describe their members with one convention.
@[!pub]
fn typeItemsRunKey(items: [int]) -> int:
    hash: int, mut = 1469598103 % 1000000007
    for item in items:
        hash = (hash * 131 + item + 7) % 1000000007
    return (hash * 131 + sequenceCount(items)) % 1000000007

fn addTypeItems(state: &mut CompilerState, items: [int]) -> int:
    count := sequenceCount(items)
    total := sequenceCount(state.types.preGraph.typeItems)
    if count == 0:
        return total
    runKey := typeItemsRunKey(items)
    cached := match mutableIntMapGet(&state.typeItemCache, runKey):
        | none => -1
        | found => found
    if cached >= 0 && cached + count <= total:
            cachedMatch: bool, mut = true
            for cachedOffset in 0..count:
                if state.types.preGraph.typeItems[cached + cachedOffset] != items[cachedOffset]:
                    cachedMatch = false
            if cachedMatch:
                return cached
    // Every item run is owned by a row; search row starts on a cache miss.
    for row in state.types.preGraph.typeRows:
        rowCount: int, mut = -1
        match row.kind:
            | TYPE_ROW_TUPLE => rowCount = row.data
            | TYPE_ROW_RELATION => rowCount = row.data * 2
            | TYPE_ROW_FUNCTION => rowCount = row.data + 1
            | TYPE_ROW_EXTERN_FUNCTION => rowCount = row.data + 1
            | TYPE_ROW_GENERIC_APPLY => rowCount = row.data
            | _ => next
        if rowCount != count || row.extra < 0 || row.extra + count > total:
            next
        matched: bool, mut = true
        for offset in 0..count:
            if state.types.preGraph.typeItems[row.extra + offset] != items[offset]:
                matched = false
        if matched:
            mutableIntMapPut(&mut state.typeItemCache, runKey, row.extra)
            return row.extra
    start := total
    for item in items:
        state.types.preGraph.typeItems = [...state.types.preGraph.typeItems, item]
    mutableIntMapPut(&mut state.typeItemCache, runKey, start)
    return start

@[!pub]
fn baseTypeWire(kind: BaseTypeKind) -> int:
    return match kind:
        | BaseTypeKind::Int => TY_INT
        | BaseTypeKind::Dex => TY_DEX
        | BaseTypeKind::Bool => TY_BOOL
        | BaseTypeKind::String => TY_STRING
        | BaseTypeKind::Unit => TY_UNIT
        | BaseTypeKind::Char => TY_CHAR
        | BaseTypeKind::Never => TY_NEVER

fn baseTypeFromWire(code: int) -> BaseTypeKind:
    return match code:
        | TY_INT => BaseTypeKind::Int
        | TY_DEX => BaseTypeKind::Dex
        | TY_BOOL => BaseTypeKind::Bool
        | TY_STRING => BaseTypeKind::String
        | TY_UNIT => BaseTypeKind::Unit
        | TY_CHAR => BaseTypeKind::Char
        | _ => BaseTypeKind::Never

fn baseTypeRow(state: &mut CompilerState, baseKind: BaseTypeKind) -> int:
    return addTypeRow(state, TYPE_ROW_BASE, baseTypeWire(baseKind), 0)

@[!pub]
fn namedTypeRow(state: &mut CompilerState, name: int, project: int) -> int:
    return addTypeRow(state, TYPE_ROW_NAMED, name, project)

@[!pub]
fn dynamicTypeRow(state: &mut CompilerState) -> int:
    return addTypeRow(state, TYPE_ROW_DYN, 0, 0)

@[!pub]
fn nullTypeRow(state: &mut CompilerState) -> int:
    return addTypeRow(state, TYPE_ROW_NULL, 0, 0)

@[!pub]
fn optionalTypeRow(state: &mut CompilerState, inner: int) -> int:
    return addTypeRow(state, TYPE_ROW_OPTIONAL, inner, 0)

@[!pub]
fn sliceTypeRow(state: &mut CompilerState, element: int) -> int:
    return addTypeRow(state, TYPE_ROW_SLICE, element, 0)

@[!pub]
fn arrayTypeRow(state: &mut CompilerState, element: int, length: int) -> int:
    return addTypeRow(state, TYPE_ROW_ARRAY, element, length)

@[!pub]
fn referenceTypeRow(state: &mut CompilerState, inner: int, mutable: bool) -> int:
    mutableFlag := match mutable:
        | true => 1
        | false => 0
    return addTypeRow(state, TYPE_ROW_REF, inner, mutableFlag)

@[!pub]
fn pointerTypeRow(state: &mut CompilerState, target: int, mutable: bool) -> int:
    mutableFlag := match mutable:
        | true => 1
        | false => 0
    return addTypeRow(state, TYPE_ROW_PTR, target, mutableFlag)

@[!pub]
fn tupleTypeRow(state: &mut CompilerState, elements: [int]) -> int:
    start := addTypeItems(state, elements)
    return addTypeRow(state, TYPE_ROW_TUPLE, sequenceCount(elements), start)

// A relation type: field name and field type in pairs, so the order and names both survive.
@[!pub]
fn relationTypeRow(state: &mut CompilerState, fieldNames: [int], fieldTypes: [int]) -> int:
    items: [int], mut = []
    position: int, mut = 0
    for fieldName in fieldNames:
        items = [...items, fieldName, fieldTypes[position]]
        position += 1
    start := addTypeItems(state, items)
    return addTypeRow(state, TYPE_ROW_RELATION, sequenceCount(fieldNames), start)

@[!pub]
fn functionTypeRow(state: &mut CompilerState, parameterTypes: [int], resultType: int) -> int:
    items: [int], mut = []
    for parameterType in parameterTypes:
        items = [...items, parameterType]
    items = [...items, resultType]
    start := addTypeItems(state, items)
    return addTypeRow(state, TYPE_ROW_FUNCTION, sequenceCount(parameterTypes), start)

fn externFunctionTypeRow(state: &mut CompilerState, parameterTypes: [int], resultType: int) -> int:
    items: [int], mut = []
    for parameterType in parameterTypes:
        items = [...items, parameterType]
    items = [...items, resultType]
    start := addTypeItems(state, items)
    return addTypeRow(state, TYPE_ROW_EXTERN_FUNCTION, sequenceCount(parameterTypes), start)

@[!pub]
fn genericParamTypeRow(state: &mut CompilerState, name: int) -> int:
    return addTypeRow(state, TYPE_ROW_GENERIC_PARAM, name, 0)

@[!pub]
fn genericApplyTypeRow(state: &mut CompilerState, base: int, arguments: [int]) -> int:
    start := addTypeItems(state, arguments)
    return addTypeRow(state, TYPE_ROW_GENERIC_APPLY, base, start)

// An atom term names one row; `params` is a term run when the atom carries parameters, and -1 when it does not.
@[!pub]
fn atomTypeTerm(state: &mut CompilerState, rowIndex: int, params: int) -> int:
    return addTypeTerm(state, TYPE_TERM_ATOM, rowIndex, params, 0, 0)

// The term that means "the set containing exactly this row".
@[!pub]
fn typeTermOfRow(state: &mut CompilerState, rowIndex: int) -> int:
    return atomTypeTerm(state, rowIndex, -1)

// TypeNode → a type id. An absent or inferred annotation is `dyn`: the checker narrows it later, and guessing a concrete type here
// would put a false type into the graph.
@[!pub]
fn typeIdOfTypeNode(state: &mut CompilerState, node: TypeNode?, project: int) -> int:
    return typeIdOfTypeNodeGuarded(state, node, project, 0)

fn typeIdOfTypeNodeGuarded(state: &mut CompilerState, node: TypeNode?, project: int, depth: int) -> int:
    // A recursive alias would otherwise expand forever; past the depth bound the type is `dyn`, which is honest about not knowing.
    if depth > 32:
        return dynamicTypeRow(state)
    return match node:
        | none => dynamicTypeRow(state)
        | TypeNode::Inferred(<span: span>) => dynamicTypeRow(state)
        | TypeNode::Named(<span: span, name: name>) =>
            base := baseTypeKindOf(state, name)
            // The defining project, when a declared type of that name is in scope, is what a named type's identity uses; a name with
            // no declaration falls back to the project of the unit being compiled.
            identityProject := projectOfTypeName(state, name, project)
            match base:
                | none =>
                    aliasIndex := typeAliasIndexNamed(state, name, identityProject)
                    match aliasIndex:
                        | none => namedTypeRow(state, name, identityProject)
                        | found =>
                            if state.typeAliasTypeRowsReady:
                                key := found * 64 + depth
                                cached := match mutableIntMapGet(&state.typeAliasTypeRowCache, key):
                                    | none => -1
                                    | cachedRow => cachedRow
                                if cached >= 0:
                                    return cached
                            aliasValue := state.types.preGraph.typeAliases[found].value
                            computed := typeIdOfTypeNodeGuarded(state, aliasValue, identityProject, depth + 1)
                            if state.typeAliasTypeRowsReady:
                                mutableIntMapPut(&mut state.typeAliasTypeRowCache, found * 64 + depth, computed)
                            computed
                | found => baseTypeRow(state, found)
        | TypeNode::Optional(<span: span, inner: inner>) => optionalTypeRow(state, typeIdOfTypeNodeGuarded(state, inner, project, depth + 1))
        | TypeNode::Sequence(<span: span, element: element>) => sliceTypeRow(state, typeIdOfTypeNodeGuarded(state, element, project, depth + 1))
        | TypeNode::FixedSequence(<span: span, element: element, length: length>) =>
            arrayTypeRow(state, typeIdOfTypeNodeGuarded(state, element, project, depth + 1), fixedLengthOf(length))
        | TypeNode::Reference(<span: span, inner: inner, mutable: mutable>) => referenceTypeRow(state, typeIdOfTypeNodeGuarded(state, inner, project, depth + 1), mutable)
        | TypeNode::RawPointer(<span: span, target: target, mutable: mutable>) => pointerTypeRow(state, typeIdOfTypeNodeGuarded(state, target, project, depth + 1), mutable)
        | TypeNode::Tuple(<span: span, elements: elements>) =>
            memberTypes: [int], mut = []
            for element in elements:
                memberTypes = [...memberTypes, typeIdOfTypeNodeGuarded(state, element, project, depth + 1)]
            tupleTypeRow(state, memberTypes)
        | TypeNode::Relation(<span: span, fields: fields>) =>
            fieldNames: [int], mut = []
            fieldTypes: [int], mut = []
            for field in fields:
                fieldNames = [...fieldNames, field.name]
                fieldTypes = [...fieldTypes, typeIdOfTypeNodeGuarded(state, field.type, project, depth + 1)]
            relationTypeRow(state, fieldNames, fieldTypes)
        | TypeNode::FunctionType(<span: span, parameters: parameters, result: result, external: external>) =>
            parameterTypes: [int], mut = []
            for parameter in parameters:
                parameterTypes = [...parameterTypes, typeIdOfTypeNodeGuarded(state, parameter, project, depth + 1)]
            resultType := typeIdOfTypeNodeGuarded(state, result, project, depth + 1)
            if external => externFunctionTypeRow(state, parameterTypes, resultType) else => functionTypeRow(state, parameterTypes, resultType)
        | _ => dynamicTypeRow(state)

fn fixedLengthOf(length: AstNode) -> int:
    return match length:
        | AstNode::Int(<span: span, digits: digits>) => digits
        | _ => 0

// The base kinds are named by spelling; `int`, `dex`, `bool`, `string`, `unit`, `char`, `never` are the closed base set (§5).
fn baseTypeKindOf(state: &mut CompilerState, name: int) -> BaseTypeKind?:
    spelling := state.strings[name]
    return match spelling:
        | "int" => BaseTypeKind::Int
        | "dex" => BaseTypeKind::Dex
        | "bool" => BaseTypeKind::Bool
        | "string" => BaseTypeKind::String
        | "unit" => BaseTypeKind::Unit
        | "char" => BaseTypeKind::Char
        | "never" => BaseTypeKind::Never
        | _ => none

// The value of a type alias by name. An alias does not create a nominal identity (§5.11), so a name that names an alias is
// replaced by the alias's own type before any row is created.
@[!pub]
fn typeAliasIndexNamed(state: &CompilerState, name: int, project: int) -> int?:
    head := match mutableIntMapGet(&state.typeAliasesByName, name):
        | none => -1
        | found => found
    index: int, mut = head
    foundIndex: int?, mut = none
    while index >= 0:
        alias := state.types.preGraph.typeAliases[index]
        if alias.name == name && alias.project == project:
            foundIndex = index
        index = state.typeAliasNext[index]
    return foundIndex

fn typeAliasOf(state: &mut CompilerState, name: int, project: int) -> TypeNode?:
    index := match typeAliasIndexNamed(state, name, project):
        | none => return none
        | found => found
    return state.types.preGraph.typeAliases[index].value

// The project that declares a type name, when a declaration is in scope; otherwise the caller's project. A type and an enum both
// declare a name; a name declared nowhere (a builtin spelling) keeps the fallback.
fn projectOfTypeName(state: &mut CompilerState, name: int, fallback: int) -> int:
    if state.typeProjectsIndexed:
        return match mutableIntMapGet(&state.typeProjectsByName, name):
            | none => fallback
            | found => found
    for entry in state.bindings.symbols:
        if entry.name != name:
            next
        declarationKind := match entry.kind:
            | SymKind::Type => true
            | SymKind::Enum => true
            | SymKind::Interface => true
            | _ => false
        if declarationKind == false:
            next
        match projectOfScope(state, entry.owner):
            | none => next
            | found => return found
    return fallback

fn indexTypeNameProjects(state: &mut CompilerState):
    state.typeProjectsByName = mutableIntMap()
    state.typeProjectsIndexed = true
    for entry in state.bindings.symbols:
        declarationKind := match entry.kind:
            | SymKind::Type => true
            | SymKind::Enum => true
            | SymKind::Interface => true
            | _ => false
        if declarationKind == false:
            next
        if mutableIntMapHas(&state.typeProjectsByName, entry.name):
            next
        match projectOfScope(state, entry.owner):
            | none => next
            | found => mutableIntMapPut(&mut state.typeProjectsByName, entry.name, found)

fn projectOfScope(state: &mut CompilerState, scope: int) -> int?:
    for entry in state.bindings.moduleScopes:
        if entry.scope == scope:
            return entry.project
    return none

// How a value is represented in the graph.
//
// This is a representation fact, not a type. A text is a byte buffer and a
// sequence is one reference to a `<data, length>` record, so an index
// expression has two different graphs depending on which one it reads. Lowering
// cannot emit either without knowing that, and the knowledge is exactly what
// the declared types and the literals already state — no inference over bodies
// is needed, and none is done here.
enum ValueShape:
    | Unknown
    | Text
    | SequenceOf(<element: ElementShape>)

// An element's representation. The shape records one level, which is what an
// index or an iteration needs to know; a deeper nesting is `Unknown`, and an
// operation that needs it then reports rather than reading the wrong storage.
// One level rather than a recursive shape keeps the value flat: a shape is
// stored in a parallel table entry, and a value whose size depends on itself
// has no finite layout there.
enum ElementShape:
    | Unknown
    | Text
    | Sequence
