"""Λ0：V6 解析结果 -> bootstrap v4 管线消费的 AST 形状子集。

定位：`Parser(..., v6=True)` 产出的 AST 是 V6 规范形状（`Param` 对象、具名关系
类型/字面量、`this` 接收者）。bootstrap 的 name_resolver / type_checker /
ir_gen 仍是 v4 形状（参数是 `(name, Type)` 元组、记录字段表按名字索引、接收者名
约定 `self`）。本模块是**一次性迁移适配层**：只在 bootstrap 构建自举源时使用，
不改变 V6 parser 的产出，也不把旧语法写回源码（E1）。

Λ0 闭包（只做自举源实际用到的构造）：
  * `type S = <f: T, ...>` -> 记录声明（字段表），语义上等价于既有 struct 布局；
    结构兼容与 D5 名义身份规则属于 M1，本层不裁决。
  * 具名关系字面量 `<f: v, ...>` -> 记录字面量；记录名由**字段名集合唯一匹配**
    得到。没有匹配或匹配不唯一时 fail-loud（不猜测）。
  * `this` 接收者 / `this.field` -> 管线的 `self` 约定；接收者类型保留为
    `RefType(PathType(impl_type))`，使 checker 能走既有字段/方法判定。
  * 参数 `Param`（Pattern + Type + default）-> `(name, Type)`；仅支持标识符参数，
    default 参数在 Λ0 未实现，fail-loud。

边界：本层**不是** V6 语义实现。M1 的具名关系结构兼容、别名递归、动态映射等
不在本层；遇到不认识的节点原样返回，由下游按既有行为报错。
"""

from dataclasses import fields, is_dataclass

from corec.syntax.ast import (
    Block, BreakStmt, Builtin, ExprStmt, FunctionRef, Ident,
    IdentPattern, If, ImplDecl, InferredType, InterfaceDecl, Loop,
    NamedRelationLit, NamedRelationType, Param, PathType, RefType, StructDecl,
    StructLit, TypeAliasDecl, Spread, UnaryOp, While, Wildcard,
)


class V6LowerError(Exception):
    pass


def _record_name_for(field_names):
    """字段名集合唯一匹配记录声明；无匹配/多匹配返回 None。"""
    key = sorted(field_names)
    hits = [name for name, names in _RECORDS.items() if sorted(names) == key]
    if len(hits) == 1:
        return hits[0]
    return None


_RECORDS = {}


def _collect_records(declarations):
    _RECORDS.clear()
    for decl in declarations:
        if isinstance(decl, StructDecl):
            _RECORDS[decl.name] = [name for name, _ in decl.fields]
        elif isinstance(decl, TypeAliasDecl) and isinstance(decl.type_, NamedRelationType):
            _RECORDS[decl.name] = [name for name, _ in decl.type_.fields]


def _lower_type_alias(decl):
    """`type S = <...>` -> 记录声明；其它别名保持原样（v4 管线不消费）。"""
    if isinstance(decl, TypeAliasDecl) and isinstance(decl.type_, NamedRelationType):
        return StructDecl(False, decl.name, [], list(decl.type_.fields))
    return decl


def _receiver_type(param):
    """`this` / `&this` / `&mut this` 的接收者类型；不是接收者返回 None。"""
    typ = param.type_
    if isinstance(param.pattern, IdentPattern) and param.pattern.name == 'this':
        mutable = False
        if isinstance(typ, RefType):
            mutable = bool(typ.mutable)
        return ('receiver', mutable)
    return None


def _flatten_params(params, owner, impl_type=None):
    """V6 `Param` 列表 -> 管线 `(name, Type)` 元组列表。"""
    out = []
    for param in params:
        if not isinstance(param, Param):
            # 已是 v4 形状（不该出现，保持兼容）。
            out.append(param)
            continue
        if param.default is not None:
            raise V6LowerError(
                f'{owner}: default parameter values are not implemented in the '
                f'Λ0 bootstrap adapter')
        recv = _receiver_type(param)
        if recv is not None:
            if impl_type is None:
                raise V6LowerError(
                    f"{owner}: 'this' receiver outside an impl declaration")
            mutable = recv[1]
            base = PathType([impl_type])
            typ = RefType(mutable, base) if isinstance(param.type_, RefType) else base
            out.append(('self', typ))
            continue
        if isinstance(param.pattern, IdentPattern):
            out.append((param.pattern.name, param.type_))
        elif isinstance(param.pattern, Wildcard):
            raise V6LowerError(f'{owner}: wildcard parameter is not implemented')
        else:
            raise V6LowerError(
                f'{owner}: non-identifier parameter pattern is not implemented')
    return out


def _transform(node):
    """递归改写：`this` -> `self`；具名关系字面量 -> 记录字面量。"""
    if isinstance(node, list):
        return [_transform(x) for x in node]
    if isinstance(node, tuple):
        return tuple(_transform(x) for x in node)
    if isinstance(node, InferredType):
        # v4 管线用 None 表示「由初始化式推断」（`x : auto` / `x : .`）。
        return None
    if not is_dataclass(node):
        return node
    if isinstance(node, Ident) and node.name == 'this':
        return Ident('self')
    if isinstance(node, NamedRelationLit):
        names = []
        for name, value in node.fields:
            if name == '...' or isinstance(value, Spread):
                raise V6LowerError(
                    'named relation literal with spread cannot be resolved in Λ0')
            names.append(name)
        record = _record_name_for(names)
        if record is None:
            raise V6LowerError(
                f'named relation literal {names!r} does not uniquely match a '
                f'record declaration; cannot lower without guessing')
        fields_lowered = [(name, _transform(value)) for name, value in node.fields]
        return StructLit([record], fields_lowered)
    if isinstance(node, FunctionRef):
        # 与 v4 parser 同降级：`fn.name` -> 内部地址内建（运行时 ABI 入口）。
        return Builtin('addr', [Ident(node.name)])
    if isinstance(node, While):
        # v4 管线没有 While 节点：与 v4 parser 同一降级
        # `while cond:` -> `loop: if !cond: break; body`。
        cond = _transform(node.cond)
        body = _transform(node.block)
        guard = ExprStmt(If(UnaryOp('!', cond), Block([BreakStmt()], None), None))
        return Loop(Block([guard] + list(body.stmts), body.expr))
    for f in fields(node):
        setattr(node, f.name, _transform(getattr(node, f.name)))
    return node


def lower_compilation_unit(ast):
    """把 V6 parser 的 CompilationUnit 降到 bootstrap v4 管线可消费的形状。"""
    decls = [_lower_type_alias(d) for d in ast.declarations]
    _collect_records(decls)
    ast.declarations = decls
    transformed = _transform(ast)
    for decl in transformed.declarations:
        if hasattr(decl, 'params'):
            decl.params = _flatten_params(decl.params, decl.name)
        if isinstance(decl, ImplDecl):
            impl_type = decl.for_type[-1] if decl.for_type else None
            for method in decl.methods:
                method.params = _flatten_params(
                    method.params, f'{impl_type}.{method.name}', impl_type)
        elif isinstance(decl, InterfaceDecl):
            new_methods = []
            for method in decl.methods:
                if isinstance(method, tuple) and len(method) == 3:
                    name, params, ret = method
                    new_methods.append(
                        (name, _flatten_params(params, f'interface {name}',
                                               decl.name), ret))
                else:
                    new_methods.append(method)
            decl.methods = new_methods
    return transformed
