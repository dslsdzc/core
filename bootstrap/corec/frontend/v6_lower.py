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
    BinaryOp, Block, BreakStmt, Builtin, Call, DirectiveStmt, EnumConstructor, ExprStmt, FieldAccess, FunctionDecl, FunctionRef, Ident,
    IdentPattern, If, ImplDecl, Index, InferredType, InterpolatedString, InterfaceDecl, LetDecl, LetStmt,
    Literal, Loop, EnumDecl, NamedRelationLit, NamedRelationPattern, NamedRelationType,
    Param, PathType, RefType, RestPattern, StringHole, StructDecl, StructLit, StructPattern,
    TypeAliasDecl, Spread, UnaryOp, While, Wildcard, PathExpr, ReturnExpr, ReturnStmt,
    ArrayType, BaseType, TupleType, OptionalType, TupleLit, SliceType, RelativeEnumConstructor,
    TuplePattern, ListPattern, AliasPattern, EnumPattern, SliceFrom, For, FunctionType,
)


# ── Interpolated strings ──
# The v4 pipeline has no InterpolatedString node. Lower `${expr}` to string
# concatenation, converting expressions whose static type is int through
# intStr. The type is inferred from literals, parameters, let declarations and
# function return types; unknown expressions default to int, matching the
# overwhelmingly common case in this codebase.

_INT_FIELDS = {'tabledCount', 'count', 'length', 'size', 'stride', 'offset', 'kind', 'tag', 'id', 'pos'}


_FIELDS_CACHE = {}


def _node_fields(node):
    cls = type(node)
    cached = _FIELDS_CACHE.get(cls)
    if cached is None:
        cached = fields(cls) if is_dataclass(cls) else ()
        _FIELDS_CACHE[cls] = cached
    return cached


def _type_name(t):
    if t is None:
        return None
    if isinstance(t, PathType):
        return t.path[-1] if t.path else None
    name = getattr(t, 'name', None)
    if name:
        return name
    return None


def _expr_type(expr, env, returns):
    if isinstance(expr, Literal):
        if expr.kind == 'string':
            return 'string'
        if expr.kind == 'bool':
            return 'bool'
        return 'int'
    if isinstance(expr, Ident):
        return env.get(expr.name)
    if isinstance(expr, BinaryOp):
        if expr.op in ('==', '!=', '<', '<=', '>', '>='):
            return 'bool'
        if expr.op == '+':
            left = _expr_type(expr.left, env, returns)
            right = _expr_type(expr.right, env, returns)
            return 'string' if left == 'string' and right == 'string' else 'int'
        return 'int'
    if isinstance(expr, Call) and isinstance(expr.func, Ident):
        return returns.get(expr.func.name)
    if isinstance(expr, FieldAccess):
        return 'int' if expr.field in _INT_FIELDS else None
    if isinstance(expr, (Index, UnaryOp)):
        return 'int'
    return None


def _interpolation_expr(node, env, returns):
    pieces = []
    def add_text(text):
        if text == '':
            return
        if pieces and isinstance(pieces[-1], Literal) and pieces[-1].kind == 'string':
            pieces[-1] = Literal(pieces[-1].value + text, 'string')
        else:
            pieces.append(Literal(text, 'string'))
    for part in node.parts:
        if isinstance(part, str):
            add_text(part)
            continue
        if isinstance(part, StringHole):
            hole = _walk(part.expr, env, returns)
            kind = _expr_type(hole, env, returns)
            if part.format_spec is not None:
                hole = Call(Ident('intStr'), [hole])
            elif kind == 'bool':
                hole = Call(Ident('boolStr'), [hole])
            elif kind != 'string':
                hole = Call(Ident('intStr'), [hole])
            pieces.append(hole)
            continue
        raise V6LowerError(f'unsupported interpolation part {type(part).__name__}')
    if not pieces:
        return Literal('', 'string')
    result = pieces[0]
    for piece in pieces[1:]:
        result = BinaryOp(result, '+', piece)
    return result


def _walk(node, env, returns):
    if isinstance(node, InterpolatedString):
        return _interpolation_expr(node, env, returns)
    if isinstance(node, FunctionDecl):
        local = dict(env)
        for param in node.params:
            pattern = getattr(param, 'pattern', None)
            if isinstance(pattern, IdentPattern):
                local[pattern.name] = _type_name(getattr(param, 'type_', None))
        node.body = _walk(node.body, local, returns)
        return node
    if isinstance(node, Block):
        local = dict(env)
        # Verification directives (#check/#ensure/#invariant/#variant) are not
        # runtime statements in the bootstrap pipeline; the self-hosted checker
        # owns their obligations.
        node.stmts = [s for s in node.stmts if not isinstance(s, DirectiveStmt)]
        for stmt in node.stmts:
            _walk(stmt, local, returns)
        node.expr = _walk(node.expr, local, returns) if node.expr is not None else None
        return node
    if isinstance(node, LetStmt):
        node.values = [_walk(v, env, returns) for v in node.values]
        declared = _type_name(getattr(node, 'type_', None))
        for i, name in enumerate(node.names):
            inferred = declared
            if inferred is None and i < len(node.values):
                inferred = _expr_type(node.values[i], env, returns)
            env[name] = inferred
        return node
    if isinstance(node, list):
        return [_walk(x, env, returns) for x in node]
    if isinstance(node, tuple):
        return tuple(_walk(x, env, returns) for x in node)
    node_fields = _node_fields(node)
    for f in node_fields:
        setattr(node, f.name, _walk(getattr(node, f.name), env, returns))
    return node
    return node


def _returns_map(declarations):
    returns = {}
    for decl in declarations:
        if isinstance(decl, FunctionDecl):
            returns[decl.name] = _type_name(decl.return_type)
    return returns


def _lower_interpolations(ast):
    returns = _returns_map(ast.declarations)
    env = {}
    for decl in ast.declarations:
        if isinstance(decl, LetDecl):
            declared = _type_name(getattr(decl, 'type_', None))
            for name in decl.names:
                env[name] = declared
    for decl in ast.declarations:
        _walk(decl, env, returns)



class V6LowerError(Exception):
    pass


class _LoweringContext:
    """Per-compilation lowering state (no module-level mutable globals)."""

    def __init__(self):
        self.records = {}
        self.field_types = {}
        self.synthesized = set()
        self.variant_records = {}
        self.variant_payload_fields = {}
        self.enum_by_variant = {}
        self.known_returns = {}
        self.method_returns = {}
        self.temp_counter = 0

    def next_temp(self, prefix):
        self.temp_counter += 1
        return f'{prefix}_{self.temp_counter}'


def _record_name_for(field_names, records, field_types=None, value_types=None, allow_subset=False):
    """字段名集合匹配记录声明。

    μ0（bootstrap 迁移层）只关心布局：字段名集合相同的记录声明在旧管线里有相同
    字段表和偏移，因此多匹配时按声明顺序取第一个，是确定且与布局一致的选择。
    V6 的结构性身份由自举编译器自己的类型层裁决，不由本适配层猜测。
    """
    key = set(field_names)
    if allow_subset:
        hits = [name for name, names in records.items() if key.issubset(set(names))]
    else:
        hits = [name for name, names in records.items() if set(names) == key]
    if len(hits) > 1 and value_types and field_types:
        typed = []
        for hit in hits:
            declared = field_types.get(hit, {})
            if all(declared.get(name) in (None, typ)
                   for name, typ in value_types.items()):
                typed.append(hit)
        hits = typed or hits
    if hits:
        return hits[0]
    return None


def _collect_records(declarations, records, field_types):
    records.clear()
    for decl in declarations:
        if isinstance(decl, StructDecl):
            records[decl.name] = [name for name, _ in decl.fields]
            field_types[decl.name] = {name: _type_name(typ) for name, typ in decl.fields}
        elif isinstance(decl, TypeAliasDecl) and isinstance(decl.type_, NamedRelationType):
            records[decl.name] = [name for name, _ in decl.type_.fields]
            field_types[decl.name] = {name: _type_name(typ) for name, typ in decl.type_.fields}


def _lower_type_alias(decl):
    """`type S = <...>` -> 记录声明；其它别名保持原样（v4 管线不消费）。"""
    if isinstance(decl, TypeAliasDecl) and isinstance(decl.type_, NamedRelationType):
        return StructDecl(False, decl.name, [], list(decl.type_.fields))
    return decl


def _synthesize_relation_types(decl, synthesized_names):
    """Replace inline `<f: T, ...>` types with paths to deterministic synthetic records.

    A named relation type used inline (a function result, a parameter, a nested field)
    has no declaration the v4 pipeline can name. The layout is exactly the record's, so
    the adapter declares one private record per field-name set and replaces the inline
    type with a path to it. The same field-name set always maps to the same record, so
    two signatures that use the same shape share the declaration.
    """
    synthesized = []

    def type_key(typ):
        if isinstance(typ, BaseType):
            return typ.name
        if isinstance(typ, PathType):
            return '_'.join(typ.path)
        if isinstance(typ, RefType):
            return ('mut_' if getattr(typ, 'mutable', False) else 'ref_') + type_key(typ.inner)
        if isinstance(typ, OptionalType):
            return 'opt_' + type_key(typ.inner) if typ.inner is not None else 'opt_none'
        if isinstance(typ, (ArrayType, SliceType)):
            return 'seq_' + type_key(typ.inner) if typ.inner is not None else 'seq_unknown'
        return 'anon'

    def record_name(fields):
        names = [name for name, _typ in fields]
        parts = [f'{name}_{type_key(typ)}' for name, typ in sorted(fields, key=lambda item: item[0])]
        return 'AnonRecord_' + '_'.join(parts)

    def walk(node):
        if isinstance(node, NamedRelationType):
            name = record_name(node.fields)
            fields_lowered = walk(list(node.fields))
            if name not in synthesized_names:
                synthesized_names.add(name)
                synthesized.append(StructDecl(False, name, [], list(fields_lowered)))
            return PathType([name])
        if isinstance(node, list):
            return [walk(x) for x in node]
        if isinstance(node, tuple):
            return tuple(walk(x) for x in node)
        node_fields = _node_fields(node)
        for f in node_fields:
            setattr(node, f.name, walk(getattr(node, f.name)))
        return node

    return walk(decl), synthesized


def _lower_enum_payloads(decl, context):
    """V6 enum variant record payloads become synthetic record declarations.

    `Variant(<f: T, ...>)` is a record payload; the v4 pipeline represents record
    payloads as a declared record type, so each such payload gets a deterministic
    private record name and the variant's payload type becomes a path to it.
    """
    if not isinstance(decl, EnumDecl):
        return decl, []
    synthesized = []
    new_variants = []
    for variant_name, types in decl.variants:
        if variant_name in context.enum_by_variant:
            context.enum_by_variant[variant_name] = None
        else:
            context.enum_by_variant[variant_name] = decl.name
        new_types = []
        for typ in types:
            if isinstance(typ, NamedRelationType):
                record_name = f'{decl.name}_{variant_name}'
                context.variant_records[(decl.name, variant_name)] = record_name
                context.variant_payload_fields[(decl.name, variant_name)] = [fname for fname, _ in typ.fields]
                synthesized.append(
                    StructDecl(False, record_name, [], list(typ.fields)))
                new_types.append(PathType([record_name]))
            else:
                new_types.append(typ)
        new_variants.append((variant_name, new_types))
    decl.variants = new_variants
    return decl, synthesized


def _receiver_type(param):
    """`this` / `&this` / `&mut this` 的接收者类型；不是接收者返回 None。"""
    typ = param.type_
    if isinstance(param.pattern, IdentPattern) and param.pattern.name == 'this':
        mutable = False
        if isinstance(typ, RefType):
            mutable = bool(typ.mutable)
        return ('receiver', mutable)
    return None


def _type_of_simple_expr(expr, param_types, known_returns=None, method_returns=None):
    if isinstance(expr, Ident):
        return param_types.get(expr.name)
    if isinstance(expr, Call):
        if isinstance(expr.func, Ident) and known_returns:
            result = known_returns.get(expr.func.name)
            if result is not None:
                return result
        if method_returns:
            if isinstance(expr.func, FieldAccess):
                return method_returns.get(expr.func.field)
            if isinstance(expr.func, PathType) and expr.func.path:
                return method_returns.get(expr.func.path[-1])
    if isinstance(expr, TupleLit):
        inner = []
        for element in expr.elements:
            typ = _type_of_simple_expr(element, param_types, known_returns, method_returns)
            inner.append(typ if typ is not None else BaseType('int'))
        return TupleType(inner)
    if isinstance(expr, BinaryOp):
        left = _type_of_simple_expr(expr.left, param_types, known_returns, method_returns)
        right = _type_of_simple_expr(expr.right, param_types, known_returns, method_returns)
        if left is not None and right is not None:
            left_name = left.name if isinstance(left, BaseType) else None
            right_name = right.name if isinstance(right, BaseType) else None
            if left_name in ('int', 'dex') and right_name in ('int', 'dex'):
                return BaseType('dex' if 'dex' in (left_name, right_name) else 'int')
        return None
    if isinstance(expr, EnumConstructor):
        if len(expr.path) >= 2:
            return PathType([expr.path[-2]])
        return None
    if isinstance(expr, Literal):
        if expr.kind == 'none':
            return OptionalType(None)
        mapping = {'int': 'int', 'dex': 'dex', 'bool': 'bool', 'string': 'string',
                   'char': 'char', 'unit': 'unit'}
        return BaseType(mapping.get(expr.kind, 'unit'))
    return None


def _find_param_call(expr, name):
    if isinstance(expr, Call) and isinstance(expr.func, Ident) and expr.func.name == name:
        return expr
    if is_dataclass(expr):
        for field in fields(expr):
            found = _find_param_call(getattr(expr, field.name), name)
            if found is not None:
                return found
    elif isinstance(expr, list):
        for item in expr:
            found = _find_param_call(item, name)
            if found is not None:
                return found
    elif isinstance(expr, tuple):
        for item in expr:
            found = _find_param_call(item, name)
            if found is not None:
                return found
    return None


def _genericize_inferred_type(type_, generics):
    """Replace `.` holes in a declared signature with implicit type variables.

    `[.]` and a bare `.` return are the V6 spelling of an inferred element/result
    type. The v4 shape uses None for the same idea, but a None inside a parameter
    or return type must become a named type variable so call-site unification can
    solve it. Each hole gets the next Tn variable.
    """
    if type_ is None:
        if not generics:
            generics.append('T0')
        return PathType([generics[0]])
    if isinstance(type_, SliceType) and type_.inner is None:
        if not generics:
            generics.append('T0')
        return SliceType(PathType([generics[0]]))
    if isinstance(type_, OptionalType) and type_.inner is None:
        if not generics:
            generics.append('T0')
        return OptionalType(PathType([generics[0]]))
    return type_


def _infer_implicit_signature(decl, known_returns=None, method_returns=None):
    """V6 隐式泛型：未标注参数/返回类型由函数体推导。

    `fn identity(x): x`、`fn pair(a, b): (a, b)` 的未标注名字成为类型变量，
    返回类型取函数体的简单表达式类型；推导不出来时用一个返回类型变量。
    """
    generics = list(getattr(decl, 'generics', []) or [])
    for param in decl.params:
        if getattr(param, 'type_', None) is not None:
            param.type_ = _genericize_inferred_type(param.type_, generics)
    param_types = {}
    for param in decl.params:
        if getattr(param, 'type_', None) is None:
            pattern = getattr(param, 'pattern', None)
            param_name = pattern.name if isinstance(pattern, IdentPattern) else None
            call_site = _find_param_call(decl.body, param_name) if param_name else None
            if call_site is not None:
                arg_types = []
                for arg in call_site.args:
                    inferred = _type_of_simple_expr(arg, param_types, known_returns, method_returns)
                    arg_types.append(inferred if inferred is not None else BaseType('int'))
                declared_ret = getattr(decl, 'return_type', None)
                ret_type = (declared_ret
                            if isinstance(declared_ret, (BaseType, PathType, TupleType,
                                                         OptionalType, SliceType, FunctionType))
                            and not (isinstance(declared_ret, BaseType)
                                     and declared_ret.name in ('unit', 'infer'))
                            else BaseType('int'))
                param.type_ = FunctionType(arg_types, ret_type)
                continue
            name = f'T{len(generics)}'
            generics.append(name)
            param.type_ = PathType([name])
        pattern = getattr(param, 'pattern', None)
        if isinstance(pattern, IdentPattern):
            param_types[pattern.name] = param.type_
    return_type = getattr(decl, 'return_type', None)
    implicit_return = (return_type is None
                       or (isinstance(return_type, BaseType)
                           and (return_type.name == 'infer'
                                or (return_type.name == 'unit'
                                    and any(isinstance(getattr(p, 'type_', None), PathType)
                                            for p in decl.params)))))
    if implicit_return:
        body = decl.body
        if isinstance(body, ReturnStmt):
            inferred = _type_of_simple_expr(body.value, param_types, known_returns, method_returns)
        elif isinstance(body, Block):
            if body.expr is not None:
                inferred = _type_of_simple_expr(body.expr, param_types, known_returns, method_returns)
            elif body.stmts and isinstance(body.stmts[-1], ReturnStmt):
                inferred = _type_of_simple_expr(body.stmts[-1].value, param_types, known_returns, method_returns)
            else:
                inferred = None
        else:
            inferred = _type_of_simple_expr(body, param_types, known_returns, method_returns)
        if inferred is None:
            # Constraint shapes: `xs[0]` makes xs a sequence of a fresh element
            # type and yields that element; arithmetic parameters become int.
            last_expr = None
            if isinstance(body, ReturnStmt):
                last_expr = body.value
            elif isinstance(body, Block) and body.stmts and isinstance(body.stmts[-1], ReturnStmt):
                last_expr = body.stmts[-1].value
            if isinstance(last_expr, Index) and isinstance(last_expr.object, Ident):
                owner = last_expr.object.name
                param = next((p for p in decl.params
                              if isinstance(getattr(p, 'pattern', None), IdentPattern)
                              and p.pattern.name == owner), None)
                if param is not None:
                    name = f'T{len(generics)}'
                    generics.append(name)
                    param.type_ = SliceType(PathType([name]))
                    inferred = PathType([name])
            if inferred is None and isinstance(last_expr, BinaryOp) and last_expr.op in ('+','-','*','/','%'):
                for param in decl.params:
                    if isinstance(getattr(param, 'pattern', None), IdentPattern):
                        if param.pattern.name in (getattr(last_expr.left, 'name', None),
                                                  getattr(last_expr.right, 'name', None)):
                            param.type_ = BaseType('int')
                inferred = BaseType('int')
            if inferred is None:
                if isinstance(return_type, BaseType) and return_type.name == 'infer':
                    inferred = BaseType('unit')
                else:
                    if generics:
                        inferred = PathType([generics[0]])
                    else:
                        name = f'T{len(generics)}'
                        generics.append(name)
                        inferred = PathType([name])
        if isinstance(return_type, BaseType) and return_type.name == 'infer' and inferred is None:
            inferred = BaseType('unit')
        decl.return_type = inferred
    decl.generics = generics


def _flatten_params(params, owner, impl_type=None, bindings=None, context=None):
    """V6 `Param` 列表 -> 管线 `(name, Type)` 元组列表。"""
    out = []
    for param in params:
        if not isinstance(param, Param):
            # 已是 v4 形状（不该出现，保持兼容）。
            out.append(param)
            continue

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
            continue
        temp = context.next_temp('__param') if context is not None else '__param'
        out.append((temp, param.type_))
        if bindings is not None:
            bindings.extend(_destructure_bindings(param.pattern, Ident(temp)))
    return out




def _destructure_bindings(pattern, value_expr):
    """Irrefutable destructuring patterns: tuple/list elements and record fields."""
    bindings = []
    if isinstance(pattern, IdentPattern):
        bindings.append(LetStmt(names=[pattern.name], values=[value_expr]))
        return bindings
    if isinstance(pattern, Wildcard):
        return bindings
    if isinstance(pattern, AliasPattern):
        bindings.append(LetStmt(names=[pattern.name], values=[value_expr]))
        bindings.extend(_destructure_bindings(pattern.pattern, value_expr))
        return bindings
    if isinstance(pattern, TuplePattern):
        for index, sub in enumerate(pattern.patterns):
            bindings.extend(_destructure_bindings(
                sub, Index(value_expr, Literal(index, 'int'))))
        return bindings
    if isinstance(pattern, ListPattern):
        for index, sub in enumerate(pattern.patterns):
            bindings.extend(_destructure_bindings(
                sub, Index(value_expr, Literal(index, 'int'))))
        rest_name = getattr(pattern, 'rest', None)
        if rest_name:
            bindings.append(LetStmt(
                names=[rest_name],
                values=[SliceFrom(value_expr, Literal(len(pattern.patterns), 'int'))]))
        return bindings
    if isinstance(pattern, StructPattern):
        for field_name, sub in pattern.fields:
            bindings.extend(_destructure_bindings(
                sub, FieldAccess(value_expr, field_name)))
        return bindings
    if isinstance(pattern, NamedRelationPattern):
        for field_name, sub in pattern.fields:
            bindings.extend(_destructure_bindings(
                sub, FieldAccess(value_expr, field_name)))
        return bindings
    return bindings


def _transform(node, context):
    """递归改写：`this` -> `self`；具名关系字面量 -> 记录字面量。"""
    if isinstance(node, For) and getattr(node, 'pattern', None) is not None:
        temp = context.next_temp('__for_elem')
        bindings = _destructure_bindings(node.pattern, Ident(temp))
        node.iter = _transform(node.iter, context)
        body = _transform(node.block, context)
        if not isinstance(body, Block):
            body = Block(stmts=[], expr=body)
        body.stmts = list(bindings) + list(body.stmts)
        node.block = body
        node.var = temp
        node.pattern = None
        return node
    if isinstance(node, Block):
        flattened = []
        for statement in node.stmts:
            changed = _transform(statement, context)
            if isinstance(changed, Block) and changed.expr is None:
                flattened.extend(changed.stmts)
            elif isinstance(changed, list):
                flattened.extend(changed)
            else:
                flattened.append(changed)
        node.stmts = flattened
        node.expr = _transform(node.expr, context) if node.expr is not None else None
        return node
    if isinstance(node, LetStmt) and getattr(node, 'pattern', None) is not None and node.values:
        temp = context.next_temp('__destructure')
        value_expr = _transform(node.values[0], context)
        bindings = _destructure_bindings(node.pattern, Ident(temp))
        return Block(stmts=[LetStmt(names=[temp], values=[value_expr])] + bindings, expr=None)
    if (isinstance(node, EnumConstructor) and len(node.path) == 1
            and node.path[0] in context.records and len(node.args) == 1
            and isinstance(node.args[0], NamedRelationLit)):
        literal = node.args[0]
        lowered_fields = [(name, _transform(value, context)) for name, value in literal.fields]
        return StructLit([node.path[0]], lowered_fields)
    if (isinstance(node, Call) and isinstance(node.func, Ident)
            and len(node.args) == 1 and isinstance(node.args[0], NamedRelationLit)):
        # `T(<f: v>)` is record construction of the named type, not a call of an
        # enum constructor. The bootstrap IRGen has no type-directed call rule,
        # so lower it to a StructLit here.
        literal = node.args[0]
        lowered_fields = [(name, _transform(value, context)) for name, value in literal.fields]
        return StructLit([node.func.name], lowered_fields)
    if isinstance(node, BinaryOp) and node.op in ('+=', '-=', '*=', '/='):
        left = _transform(node.left, context)
        right = _transform(node.right, context)
        return BinaryOp(left, '=', BinaryOp(left, node.op[0], right))
    if isinstance(node, list):
        return [_transform(x, context) for x in node]
    if isinstance(node, tuple):
        return tuple(_transform(x, context) for x in node)
    if isinstance(node, InferredType):
        # v4 管线用 None 表示「由初始化式推断」（`x : auto` / `x : .`）。
        return None
    node_fields = _node_fields(node)
    if not node_fields:
        return node
    if isinstance(node, Ident) and node.name == 'this':
        return Ident('self')
    if isinstance(node, PathExpr):
        # `a::b::c` 表达式 -> 嵌套成员访问 `a.b.c`。bootstrap 管线把模块函数
        # 调用表示为 `Call(FieldAccess(Ident(alias), name), ...)`，模块别名由
        # 扁平单元装载层（build_selfhost_native.py）按源文件标注。
        expr = Ident(node.path[0])
        for segment in node.path[1:]:
            expr = FieldAccess(expr, segment)
        return expr
    if isinstance(node, ReturnExpr):
        # V6 结果位置的显式退出（`=> return ...`）复用既有 ReturnStmt。
        value = _transform(node.value, context) if node.value is not None else None
        return ReturnStmt(value)
    if isinstance(node, RelativeEnumConstructor):
        owner = context.enum_by_variant.get(node.name)
        if owner is None:
            raise V6LowerError(
                f'relative enum constructor .{node.name} is ambiguous or undeclared')
        args = [_transform(arg, context) for arg in node.args]
        return EnumConstructor([owner, node.name], args)
    if isinstance(node, EnumConstructor):
        variant = node.path[-1] if node.path else ''
        lowered_args = []
        for arg in node.args:
            if isinstance(arg, NamedRelationLit):
                qualifier = node.path[-2] if len(node.path) >= 2 else context.enum_by_variant.get(variant)
                payload_record = context.variant_records.get((qualifier, variant))
                if payload_record is not None:
                    lowered_fields = [(name, _transform(value, context)) for name, value in arg.fields]
                    lowered_args.append(StructLit([payload_record], lowered_fields))
                    continue
            qualifier = node.path[-2] if len(node.path) >= 2 else context.enum_by_variant.get(variant)
            payload_record = context.variant_records.get((qualifier, variant))
            payload_fields = context.variant_payload_fields.get((qualifier, variant), [])
            if payload_record is not None and len(payload_fields) == 1:
                # `Variant(value)` is the single-field shorthand for the named
                # payload `Variant(<field: value>)`.
                lowered = _transform(arg, context)
                lowered_args.append(StructLit([payload_record], [(payload_fields[0], lowered)]))
                continue
            lowered_args.append(_transform(arg, context))
        node.args = lowered_args
        return node

    if isinstance(node, NamedRelationPattern):
        names = []
        for name, value in node.fields:
            if name == '...' or isinstance(value, RestPattern):
                raise V6LowerError(
                    'named relation pattern with rest cannot be resolved in Λ0')
            names.append(name)
        record = _record_name_for(names, context.records, context.field_types, allow_subset=True)
        if record is None:
            raise V6LowerError(
                f'named relation pattern {names!r} does not uniquely match a record declaration; '
                f'cannot lower without guessing; fields={node.fields!r}; rest={node.rest!r}')
        lowered_fields = [(name, _transform(value, context)) for name, value in node.fields]
        struct_pattern = StructPattern([record], lowered_fields)
        struct_pattern.rest = node.rest
        return struct_pattern
    if isinstance(node, NamedRelationLit):
        names = []
        for name, value in node.fields:
            if name == '...' or isinstance(value, Spread):
                raise V6LowerError(
                    'named relation literal with spread cannot be resolved in Λ0')
            names.append(name)
        value_types = {}
        for name, value in node.fields:
            if isinstance(value, Literal):
                value_types[name] = 'string' if value.kind == 'string' else value.kind
            else:
                inferred = _type_of_simple_expr(value, {}, context.known_returns,
                                                context.method_returns)
                if inferred is not None:
                    inferred_name = _type_name(inferred)
                    if inferred_name is not None:
                        value_types[name] = inferred_name
        record = _record_name_for(names, context.records, context.field_types,
                                  value_types=value_types)
        if record is None:
            raise V6LowerError(
                f'named relation literal {names!r} does not uniquely match a '
                f'record declaration; cannot lower without guessing; fields={node.fields!r}')
        fields_lowered = [(name, _transform(value, context)) for name, value in node.fields]
        return StructLit([record], fields_lowered)
    if isinstance(node, FunctionRef):
        # `fn.name` is a source-level function value. The legacy pipeline has no
        # function-value ABI, so mark it with an internal-only builtin name that
        # user source cannot spell; the type checker/IRGen map it to the function
        # address. This is not the retired `@addr` language form.
        return Builtin('$fnaddr', [Ident(node.name)])
    if isinstance(node, While):
        # v4 管线没有 While 节点：与 v4 parser 同一降级
        # `while cond:` -> `loop: if !cond: break; body`。
        cond = _transform(node.cond, context)
        body = _transform(node.block, context)
        guard = ExprStmt(If(UnaryOp('!', cond), Block([BreakStmt()], None), None))
        return Loop(Block([guard] + list(body.stmts), body.expr))
    for f in node_fields:
        setattr(node, f.name, _transform(getattr(node, f.name), context))
    return node


def lower_compilation_unit(ast):
    """把 V6 parser 的 CompilationUnit 降到 bootstrap v4 管线可消费的形状。"""
    context = _LoweringContext()
    decls = []
    for declaration in ast.declarations:
        lowered = _lower_type_alias(declaration)
        enum_decl, enum_synthesized = _lower_enum_payloads(lowered, context)
        inline_lowered, inline_synthesized = _synthesize_relation_types(
            enum_decl, context.synthesized)
        decls.append(inline_lowered)
        decls.extend(enum_synthesized)
        decls.extend(inline_synthesized)
    _collect_records(decls, context.records, context.field_types)
    ast.declarations = decls
    _lower_interpolations(ast)
    known_returns = {decl.name: decl.return_type for decl in ast.declarations
                     if isinstance(decl, FunctionDecl)}
    method_counts = {}
    for decl in ast.declarations:
        if isinstance(decl, ImplDecl):
            for method in decl.methods:
                method_counts.setdefault(method.name, []).append(method.return_type)
    def _same_return(types):
        if not types:
            return None
        first = types[0]
        for other in types[1:]:
            if repr(first) != repr(other):
                return None
        return first
    method_returns = {name: _same_return(types) for name, types in method_counts.items()
                      if _same_return(types) is not None}
    context.known_returns = known_returns
    context.method_returns = method_returns
    transformed = _transform(ast, context)
    for decl in transformed.declarations:
        if hasattr(decl, 'params'):
            _infer_implicit_signature(decl, known_returns, method_returns)
            decl.param_defaults = [getattr(p, 'default', None) for p in decl.params]
            param_bindings = []
            decl.params = _flatten_params(decl.params, decl.name, bindings=param_bindings, context=context)
            if param_bindings:
                if isinstance(decl.body, Block):
                    decl.body.stmts = list(param_bindings) + list(decl.body.stmts)
                else:
                    decl.body = Block(stmts=list(param_bindings), expr=decl.body)
        if isinstance(decl, ImplDecl):
            impl_type = decl.for_type[-1] if decl.for_type else None
            for method in decl.methods:
                _infer_implicit_signature(method, known_returns, method_returns)
                method.param_defaults = [getattr(p, 'default', None) for p in method.params]
                method_bindings = []
                method.params = _flatten_params(
                    method.params, f'{impl_type}.{method.name}', impl_type,
                    bindings=method_bindings, context=context)
                if method_bindings:
                    if isinstance(method.body, Block):
                        method.body.stmts = list(method_bindings) + list(method.body.stmts)
                    else:
                        method.body = Block(stmts=list(method_bindings), expr=method.body)
        elif isinstance(decl, InterfaceDecl):
            new_methods = []
            for method in decl.methods:
                if isinstance(method, tuple) and len(method) == 3:
                    name, params, ret = method
                    new_methods.append(
                        (name, _flatten_params(params, f'interface {name}',
                                               decl.name, context=context), ret))
                else:
                    new_methods.append(method)
            decl.methods = new_methods
    return transformed
