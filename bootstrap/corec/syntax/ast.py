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
class ArrayType(Type): inner: Type; size: int
@dataclass
class SliceType(Type): inner: Type
@dataclass
class GenericApplyType(Type): path: List[str]; args: List[Type]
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
class FieldAccess(Expr): object: Expr; field: str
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
class Match(Expr): expr: Expr; arms: List['MatchArm']
@dataclass
class MatchArm: pattern: 'Pattern'; body: Expr
@dataclass
class RangeExpr(Expr): start: Expr; end: Expr
@dataclass
class Loop(Expr): block: Block
@dataclass
class For(Expr): var: str; iter: Expr; block: Block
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
@dataclass
class Stmt: pass
@dataclass
class LetStmt(Stmt):
    names: List[str]
    tags: List[str] = field(default_factory=list)
    type_: Optional[Type] = None
    values: List[Expr] = field(default_factory=list)
@dataclass
class ExprStmt(Stmt): expr: Expr
@dataclass
class ReturnStmt(Stmt): value: Optional[Expr] = None
@dataclass
class BreakStmt(Stmt): pass
@dataclass
class ContinueStmt(Stmt): pass
@dataclass
class Decl: pass
@dataclass
class FunctionDecl(Decl): public: bool; name: str; generics: List[str]; params: List[tuple]; return_type: Type; body: Optional[Expr] = None; specs: Optional[List] = None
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
@dataclass
class ImportDecl(Decl): path: List[str]; alias: Optional[str] = None; project: Optional[str] = None
@dataclass
class FileIdDecl(Decl): name: str
@dataclass
@dataclass
class CompilationUnit: modules: List[ModuleDecl]; imports: List[ImportDecl]; declarations: List[Decl]; fileid: Optional[str] = None
