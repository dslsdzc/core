from dataclasses import dataclass, field
from typing import Optional, List

@dataclass
class Type: pass
@dataclass
class BaseType(Type): name: str
@dataclass
class PathType(Type): path: List[str]
@dataclass
class RefType(Type): mutable: bool; inner: Type
@dataclass
class NamedRelationType(Type): fields: List[tuple]
@dataclass
class OptionalType(Type): inner: Type
@dataclass
class TupleType(Type): types: List[Type]
@dataclass
class ProjectionType(Type):
    """A relation projection value: shares the base layout, exposes selected fields."""
    base: Type
    fields: List[str]
@dataclass
class ArrayType(Type): inner: Type; size: int
@dataclass
class SliceType(Type): inner: Type
@dataclass
class GenericApplyType(Type): path: List[str]; args: List[Type]
# ── V6 M0 新增类型节点（仅语法面；v4 路径不产生）──────────────────────────
# 出处 = docs/developer/syntax.md §5.1 / §5.4 / §5.9。
@dataclass
class PtrType(Type): mutable: bool; inner: Type
@dataclass
class FunctionType(Type): params: List[Type]; ret: Type
@dataclass
class InferredType(Type): pass

@dataclass
class Expr: pass
@dataclass
class Literal(Expr): value: object; kind: str
@dataclass
class Ident(Expr): name: str
@dataclass
class BinaryOp(Expr): left: Expr; op: str; right: Expr
@dataclass
class UnaryOp(Expr): op: str; operand: Expr
@dataclass
class Call(Expr): func: Expr; args: List[Expr]
@dataclass
class Builtin(Expr):
    """`@name` / `@name(args)` 内建形态（2(a) 视图内建阶段新增；与 `@project file::symbol` 区分）。

    自托管面同形（`EXPR_AT`：a=name、b=args）。**未知名必须 fail-closed**（见 type_checker._infer_builtin），
    不得静默当 0——两面一致是本次硬要求③。
    """
    name: str
    args: List[Expr]
@dataclass
class FieldAccess(Expr):
    object: Expr
    field: str
    # V6 enum payload projection: `_field_<i>` / `__variant` on an enum value.
    # The desugarer supplies the owning enum, variant and physical slot so the
    # backend loads slot i+1 (slot 0 is the variant tag).
    enum_name: str = ''
    variant: str = ''
    field_index: int = -1
@dataclass
class Index(Expr): object: Expr; index: Expr
@dataclass
class Try(Expr): expr: Expr
@dataclass
class ArrayLit(Expr):
    elements: List[Expr]
    element_type: Optional[Type] = None

@dataclass
class NamedRelationLit(Expr): fields: List[tuple]
@dataclass
class StructLit(Expr): path: List[str]; fields: List[tuple]
@dataclass
class EnumConstructor(Expr): path: List[str]; args: List[Expr]
@dataclass
class Block(Expr): stmts: List['Stmt']; expr: Optional[Expr] = None
@dataclass
class If(Expr): cond: Expr; then_branch: Block; else_branch: Optional[Expr] = None
@dataclass
class Match(Expr):
    expr: Expr
    arms: List['MatchArm']
    # V6：`match?` 部分匹配；`form` = 'result'（全部 `=>`）/ 'process'（全部 `:`）。
    partial: bool = False
    form: str = "result"
@dataclass
class MatchArm:
    pattern: 'Pattern'
    body: Optional[Expr] = None
    form: str = "result"
@dataclass
class RangeExpr(Expr): start: Expr; end: Expr; inclusive: bool = False
@dataclass
class Loop(Expr): block: Block
@dataclass
class While(Expr): cond: Expr; block: Block
@dataclass
class For(Expr):
    var: str
    iter: Expr
    block: Block
    # V6：`for (x, y) in ...` / `for <a, b> in ...` 的绑定 Pattern。
    pattern: Optional['Pattern'] = None
@dataclass
class Go(Expr): expr: Expr
@dataclass
class Await(Expr): expr: Expr
@dataclass
class Unsafe(Expr): block: Block
@dataclass
class Flow(Expr): block: Block
@dataclass
class Yield(Expr): expr: Expr
@dataclass
class Recv(Expr): expr: Expr

# ── V6 M0 新增表达式节点（仅语法面）───────────────────────────────────────
@dataclass
class TupleLit(Expr): elements: List[Expr]
@dataclass
class DynamicRelationLit(Expr):
    """`{...}` 动态键值关系 / 关系更新区域。`entries` = [(kind, key, value)]。

    kind: 'named'（`name: value`）/ 'static'（字面量键）/ 'computed'（`[expr]: value`）。
    """
    entries: List[tuple]
@dataclass
class RelationUpdate(Expr): base: Expr; entries: List[tuple]
@dataclass
class Projection(Expr): object: Expr; fields: List[str]
@dataclass
class SafeFieldAccess(Expr): object: Expr; field: str
@dataclass
class SafeIndex(Expr): object: Expr; index: Expr
@dataclass
class NamedArg(Expr): label: str; value: Expr
@dataclass
class Spread(Expr): expr: Expr
@dataclass
class RelativeEnumConstructor(Expr): name: str; args: List[Expr]
@dataclass
class StringHole:
    expr: Expr
    format_spec: Optional[str] = None
@dataclass
class InterpolatedString(Expr): parts: List[object]
@dataclass
class FunctionRef(Expr): name: str
@dataclass
class PathExpr(Expr): path: List[str]
@dataclass
class Lambda(Expr):
    params: List['Param']
    ret: Optional[Type]
    body: Expr
@dataclass
class IfExpr(Expr):
    """V6 结果式 `if`（`=>` 分支）；过程式 `if` 仍用 `If` + Block。"""
    cond: Expr
    then_expr: Expr
    else_expr: Optional[Expr] = None
@dataclass
class ConditionalBinding(Expr):
    """V6 条件绑定：`if Pattern := expr:` 中的绑定部分。"""
    pattern: 'Pattern'
    expr: Expr
@dataclass
class Compose(Expr): left: Expr; right: Expr
@dataclass
class CatchExpr(Expr): inner: Expr; arms: List['MatchArm']
# Optional match capture: read the payload word of a T? as T. It is transparent
# for non-optional values and zero-cost in IR (same word, same address).
@dataclass
class OptionalUnwrap(Expr): inner: Expr
# Sequence shape test used by list patterns: the allocation header length.
@dataclass
class SeqLength(Expr): value: Expr
# Tail slice used by list rest patterns: elements [start..] of a sequence.
@dataclass
class SliceFrom(Expr): value: Expr; start: Expr
# V6：结果位置允许显式退出（§11.2 的 `| e => return Err e`）。
@dataclass
class ReturnExpr(Expr): value: Optional[Expr] = None
# V6：`@comptime:` 编译期执行 Region（§17.1；M0 只建语法节点）。
@dataclass
class ComptimeBlock(Expr): block: Block

@dataclass
class Pattern: pass
@dataclass
class Wildcard(Pattern): pass
@dataclass
class LiteralPattern(Pattern): lit: Literal
@dataclass
class IdentPattern(Pattern): name: str
@dataclass
class TuplePattern(Pattern): patterns: List[Pattern]
@dataclass
class StructPattern(Pattern): path: List[str]; fields: List[tuple]
@dataclass
class EnumPattern(Pattern): path: List[str]; args: Optional[List[Pattern]] = None

# ── V6 M0 新增 Pattern 节点（出处 = syntax.md §10.8–§10.12）──────────────
@dataclass
class NonePattern(Pattern): pass
@dataclass
class RangePattern(Pattern):
    start: Literal
    end: Literal
    inclusive: bool = False
@dataclass
class ListPattern(Pattern):
    patterns: List[Pattern]
    rest: Optional[str] = None
@dataclass
class NamedRelationPattern(Pattern):
    fields: List[tuple]
    rest: Optional[str] = None
@dataclass
class MappingPattern(Pattern):
    entries: List[tuple]
    rest: Optional[str] = None
@dataclass
class TypePattern(Pattern): pattern: Pattern; type_: Type
@dataclass
class AliasPattern(Pattern): pattern: Pattern; name: str
@dataclass
class OrPattern(Pattern): patterns: List[Pattern]
@dataclass
class RestPattern(Pattern): name: Optional[str] = None
@dataclass
class GuardPattern(Pattern): pattern: Pattern; cond: Expr
@dataclass
class GuardArm:
    cond: Expr
    body: Optional[Expr] = None
    form: str = "result"
@dataclass
class GuardGroupPattern(Pattern):
    pattern: Pattern
    arms: List[GuardArm]
    form: str = "result"

@dataclass
class Stmt: pass
@dataclass
class LetStmt(Stmt):
    names: List[str]
    tags: List[str] = field(default_factory=list)
    type_: Optional[Type] = None
    values: List[Expr] = field(default_factory=list)
    # V6：解构绑定 `(x, y) := v` / `<a, b> := v` / `{"k": k} := v`。
    pattern: Optional[Pattern] = None
@dataclass
class ExprStmt(Stmt): expr: Expr
@dataclass
class ReturnStmt(Stmt): value: Optional[Expr] = None
@dataclass
class BreakStmt(Stmt): pass
@dataclass
class ContinueStmt(Stmt): pass
# V6：`catch` 后置子句挂到非表达式语句时的包装；表达式/绑定形直接用 CatchExpr。
@dataclass
class CatchStmt(Stmt): stmt: Stmt; arms: List[MatchArm]
# V6：`#check(...)` 等规约指令/证明战术（M0 只接受语法并保留名字/原始参数）。
@dataclass
class DirectiveStmt(Stmt): name: str; args: List[str] = field(default_factory=list)
# V6：块内嵌套函数声明。
@dataclass
class LocalFnDecl(Stmt): decl: 'FunctionDecl'
# V6：语句前导 `@executionDomain(...)` 等注解（§16.7）。
@dataclass
class AnnotatedStmt(Stmt): annotations: List[tuple]; stmt: Optional[Stmt] = None

@dataclass
class Decl: pass

@dataclass
class Param:
    """V6 参数：Pattern + 可选类型 + 可选默认值。"""
    pattern: Pattern
    type_: Optional[Type] = None
    default: Optional[Expr] = None

@dataclass
class FunctionDecl(Decl):
    public: bool
    name: str
    generics: List[str]
    params: List[tuple]
    return_type: Type
    body: Optional[Expr] = None
    specs: Optional[List] = None
    # V6：`@[...]` 标签组，每项 = (name, force, negative, raw_args)。
    labels: List[tuple] = field(default_factory=list)
    # V6：`@[!extern]` 无体声明。
    extern: bool = False
    # 源行（1-based；0 = 未知/合成）。扁平自举单元用它把声明归属回源文件，
    # 从而给 `fmt::` 等限定调用建立模块别名。
    line: int = 0
@dataclass
class StructDecl(Decl): public: bool; name: str; generics: List[str]; fields: List[tuple]
@dataclass
class EnumDecl(Decl): public: bool; name: str; generics: List[str]; variants: List[tuple]
@dataclass
class InterfaceDecl(Decl): public: bool; name: str; generics: List[str]; methods: List[tuple]
@dataclass
class ImplDecl(Decl): generics: List[str]; trait: Optional[List[str]]; for_type: List[str]; methods: List[FunctionDecl]
@dataclass
class TypeAliasDecl(Decl): name: str; type_: Type
@dataclass
class ModuleDecl(Decl): path: List[str]
@dataclass
class LetDecl(Decl):
    names: List[str]
    tags: List[str] = field(default_factory=list)
    type_: Optional[Type] = None
    values: List[Expr] = field(default_factory=list)
    pattern: Optional[Pattern] = None
@dataclass
class ImportDecl(Decl): path: List[str]; alias: Optional[str] = None; project: Optional[str] = None
@dataclass
class FileIdDecl(Decl): name: str
# V6：顶层 `@comptime:` Region（§17.1；M0 只接受语法）。
@dataclass
class ComptimeDecl(Decl): block: Block
@dataclass
class CompilationUnit: modules: List[ModuleDecl]; imports: List[ImportDecl]; declarations: List[Decl]; fileid: Optional[str] = None
