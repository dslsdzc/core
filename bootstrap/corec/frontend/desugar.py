from typing import List
from dataclasses import is_dataclass, fields
import copy

from corec.syntax.ast import *
from corec.ir.symbol_table import SymbolKind, SymbolTable

class MatchDesugarer:
    def __init__(self, symtab: SymbolTable):
        self.symtab = symtab
        self.temp_counter = 0

    def new_temp(self):
        self.temp_counter += 1
        return f"__match_tmp_{self.temp_counter}"

    def _enum_variants(self, ast):
        variants = {}
        for declaration in ast.declarations:
            if isinstance(declaration, EnumDecl):
                variants[declaration.name] = {name for name, _types in declaration.variants}
        return variants

    def _pattern_enum(self, pattern, variants):
        if isinstance(pattern, OrPattern):
            found = [self._pattern_enum(sub, variants) for sub in pattern.patterns]
            found = [item for item in found if item is not None]
            return found[0] if len({owner for owner, _ in found}) == 1 else None
        if isinstance(pattern, EnumPattern):
            if len(pattern.path) >= 2 and pattern.path[-2] in variants:
                return pattern.path[-2], pattern.path[-1]
            symbol = self.symtab.lookup(pattern.path[-1], recursive=False)
            if symbol is not None and isinstance(symbol.type, PathType):
                owner = symbol.type.path[-1]
                if owner in variants:
                    return owner, pattern.path[-1]
        return None

    def _expression_enum_owner(self, expr, variants):
        if isinstance(expr, Ident):
            # Resolve the expression's own symbol first. The constructor-based
            # fallback is only for locals whose declared type is not in the
            # symbol table; it must never override an explicitly typed symbol
            # that merely shares a name with an enum constructor in another
            # declaration.
            symbol = self.symtab.lookup(expr.name)
            if symbol is not None and isinstance(symbol.type, PathType):
                owner = symbol.type.path[-1]
                if owner in variants:
                    return owner
            local_owner = getattr(self, '_local_enum_owners', {}).get(expr.name)
            if local_owner:
                return local_owner
        return None

    def _expression_scalar_type(self, expr):
        if isinstance(expr, Ident):
            symbol = self.symtab.lookup(expr.name)
            if symbol is not None and isinstance(symbol.type, BaseType):
                return symbol.type.name
        return None

    def _validate_match(self, match, variants):
        if getattr(match, 'partial', False):
            return
        scrutinee_owner = self._expression_enum_owner(match.expr, variants)
        bool_literals = set()
        saw_none = False
        saw_binding = False
        saw_some = False
        covered = {}
        saw_non_enum = False
        for arm in match.arms:
            pattern = arm.pattern
            if isinstance(pattern, (Wildcard, GuardPattern, GuardGroupPattern)):
                return
            if isinstance(pattern, OrPattern):
                alternatives = pattern.patterns
            else:
                alternatives = [pattern]
            for alternative in alternatives:
                if isinstance(alternative, Wildcard):
                    return
                found = self._pattern_enum(alternative, variants)
                if found is None:
                    if isinstance(alternative, NonePattern):
                        saw_none = True
                    elif (isinstance(alternative, EnumPattern)
                          and alternative.path
                          and alternative.path[-1].lower() == 'none'):
                        saw_none = True
                    elif (isinstance(alternative, EnumPattern)
                          and alternative.path
                          and alternative.path[-1] == 'Some'):
                        saw_some = True
                    elif isinstance(alternative, IdentPattern):
                        saw_binding = True
                    if isinstance(alternative, LiteralPattern):
                        literal = alternative.lit
                        if literal.kind == 'bool':
                            bool_literals.add(literal.value)
                    saw_non_enum = True
                    continue
                owner, variant = found
                covered.setdefault(owner, set()).add(variant)
        if len(covered) != 1:
            if len(covered) > 1:
                if scrutinee_owner is None:
                    return
                raise SyntaxError(
                    f'match patterns span multiple enums: {sorted(covered)}')
            if saw_non_enum:
                if bool_literals == {True, False}:
                    return
                if saw_binding:
                    return
                if saw_none and saw_binding:
                    return
                if saw_none and saw_some:
                    return
                raise SyntaxError(f'non-exhaustive match on {match.expr!r}: {[a.pattern for a in match.arms]!r}')
            return
        owner, seen = next(iter(covered.items()))
        if saw_none and 'none' in variants.get(owner, set()):
            seen.add('none')
        if scrutinee_owner is not None and owner != scrutinee_owner:
            raise SyntaxError(
                f'match on {scrutinee_owner} cannot test patterns of {owner}')
        missing = variants.get(owner, set()) - seen
        if missing:
            raise SyntaxError(
                f'non-exhaustive match on {owner} ({match.expr!r}): missing {sorted(missing)}; arms={[a.pattern for a in match.arms]!r}')

    def _collect_local_enum_owners(self, node, owners):
        if isinstance(node, LetStmt):
            for index, name in enumerate(node.names):
                if index < len(node.values) and isinstance(node.values[index], EnumConstructor):
                    value = node.values[index]
                    if len(value.path) >= 2:
                        owner = value.path[-2]
                        if name in owners and owners[name] != owner:
                            owners[name] = None
                        elif name not in owners:
                            owners[name] = owner
        if is_dataclass(node):
            for field in fields(node):
                self._collect_local_enum_owners(getattr(node, field.name), owners)
        elif isinstance(node, list):
            for item in node:
                self._collect_local_enum_owners(item, owners)
        elif isinstance(node, tuple):
            for item in node:
                self._collect_local_enum_owners(item, owners)

    def _validate_matches(self, node, variants):
        if isinstance(node, Match):
            self._validate_match(node, variants)
        if is_dataclass(node):
            for field in fields(node):
                self._validate_matches(getattr(node, field.name), variants)
        elif isinstance(node, list):
            for item in node:
                self._validate_matches(item, variants)
        elif isinstance(node, tuple):
            for item in node:
                self._validate_matches(item, variants)

    def desugar(self, ast: CompilationUnit):
        variants = self._enum_variants(ast)
        for decl in ast.declarations:
            # Constructor-name hints are local to one declaration. Keeping one
            # map for the whole compilation unit let an enum constructor in one
            # function change how an unrelated, explicitly typed local in
            # another function was interpreted.
            self._local_enum_owners = {}
            self._collect_local_enum_owners(decl, self._local_enum_owners)
            self._validate_matches(decl, variants)
            if isinstance(decl, FunctionDecl):
                decl.body = self._desugar_expr(decl.body)
            elif isinstance(decl, ImplDecl):
                for method in decl.methods:
                    method.body = self._desugar_expr(method.body)
            elif isinstance(decl, LetDecl):
                decl.values = [self._desugar_expr(v) if v else None for v in decl.values]
        return ast

    def _desugar_expr(self, expr):
        if expr is None:
            return None
        if isinstance(expr, Match):
            return self._desugar_match(expr)
        if isinstance(expr, Block):
            new_stmts = []
            for s in expr.stmts:
                lowered = self._desugar_stmt(s)
                if isinstance(lowered, list):
                    new_stmts.extend(lowered)
                else:
                    new_stmts.append(lowered)
            new_expr = self._desugar_expr(expr.expr) if expr.expr else None
            return Block(new_stmts, new_expr)
        if isinstance(expr, If):
            if isinstance(expr.cond, ConditionalBinding):
                binding = expr.cond
                temp = self.new_temp()
                temp_let = LetStmt(names=[temp], values=[self._desugar_expr(binding.expr)])
                bindings = []
                condition = self._pattern_cond(binding.pattern, Ident(temp), bindings)
                if isinstance(binding.pattern, IdentPattern):
                    # Optional success test: the test is `!= none`, and `none` is the
                    # sentinel object. Comparing against an integer zero would test a
                    # different value: zero is a payload (`Some(0)`).
                    condition = BinaryOp(Ident(temp), '!=', Literal(None, 'none'))
                    condition.none_check = True
                then_branch = self._desugar_expr(expr.then_branch)
                if not isinstance(then_branch, Block):
                    then_branch = Block(stmts=[], expr=then_branch)
                then_block = Block(stmts=list(bindings) + list(then_branch.stmts),
                                   expr=then_branch.expr)
                new_else = self._desugar_expr(expr.else_branch) if expr.else_branch else None
                return Block(stmts=[temp_let], expr=If(condition, then_block, new_else))
            new_cond = self._desugar_expr(expr.cond)
            new_then = self._desugar_expr(expr.then_branch)
            new_else = self._desugar_expr(expr.else_branch) if expr.else_branch else None
            return If(new_cond, new_then, new_else)
        if isinstance(expr, Loop):
            return Loop(self._desugar_expr(expr.block))
        if isinstance(expr, For):
            return For(expr.var, self._desugar_expr(expr.iter), self._desugar_expr(expr.block))
        if isinstance(expr, ExprStmt):
            return ExprStmt(self._desugar_expr(expr.expr))
        if isinstance(expr, ReturnStmt):
            if expr.value:
                return ReturnStmt(self._desugar_expr(expr.value))
            return expr
        if isinstance(expr, LetStmt):
            new_vals = [self._desugar_expr(v) if v else None for v in expr.values]
            return LetStmt(names=expr.names, tags=expr.tags, type_=expr.type_, values=new_vals)
        if isinstance(expr, IfExpr):
            return If(self._desugar_expr(expr.cond),
                      Block([], self._desugar_expr(expr.then_expr)),
                      self._desugar_expr(expr.else_expr) if expr.else_expr is not None else None)
        if isinstance(expr, CatchExpr):
            expr.inner = self._desugar_expr(expr.inner)
            for arm in expr.arms:
                if arm.body is not None:
                    arm.body = self._desugar_expr(arm.body)
            return expr
        if isinstance(expr, Lambda):
            return Lambda(expr.params, expr.ret, self._desugar_expr(expr.body))
        if isinstance(expr, BinaryOp):
            return BinaryOp(self._desugar_expr(expr.left), expr.op, self._desugar_expr(expr.right))
        if isinstance(expr, Projection):
            return Projection(self._desugar_expr(expr.object), list(expr.fields))
        if isinstance(expr, SafeIndex):
            return SafeIndex(self._desugar_expr(expr.object), self._desugar_expr(expr.index))
        if isinstance(expr, SafeFieldAccess):
            return SafeFieldAccess(self._desugar_expr(expr.object), expr.field)
        if isinstance(expr, Call):
            new_func = self._desugar_expr(expr.func)
            new_args = [self._desugar_expr(a) for a in expr.args]
            return Call(new_func, new_args)
        if isinstance(expr, FieldAccess):
            return FieldAccess(self._desugar_expr(expr.object), expr.field)
        if isinstance(expr, StructLit):
            return StructLit(expr.path, [(f, self._desugar_expr(v)) for f, v in expr.fields])
        if isinstance(expr, ArrayLit):
            if any(isinstance(element, Spread) for element in expr.elements):
                return self._spread_array(expr.elements)
            return ArrayLit([self._desugar_expr(e) for e in expr.elements])
        if isinstance(expr, EnumConstructor):
            return EnumConstructor(expr.path, [self._desugar_expr(a) for a in expr.args])
        return expr

    def _spread_array(self, elements):
        """Keep spread elements in the literal; IRGen builds the array with an
        explicit copy loop, so no runtime concatenation helper is required."""
        return ArrayLit([self._desugar_expr(e) for e in elements])

    def _desugar_stmt(self, stmt):
        if isinstance(stmt, ExprStmt):
            # 语句位置的 Match 是过程式控制流：展开成 if 链，不构造结果变量，
            # 也不能在末尾追加 `return result`（那会提前退出外层函数）。
            if isinstance(stmt.expr, Match):
                return self._desugar_match_stmt(stmt.expr)
            return ExprStmt(self._desugar_expr(stmt.expr))
        if isinstance(stmt, LetStmt):
            new_vals = [self._desugar_expr(v) if v else None for v in stmt.values]
            return LetStmt(names=stmt.names, tags=stmt.tags, type_=stmt.type_, values=new_vals)
        if isinstance(stmt, ReturnStmt):
            if stmt.value:
                return ReturnStmt(self._desugar_expr(stmt.value))
            return stmt
        if isinstance(stmt, BreakStmt) or isinstance(stmt, ContinueStmt):
            return stmt
        return stmt

    def _substitute_bindings(self, expr, mapping):
        if isinstance(expr, Ident) and expr.name in mapping:
            return mapping[expr.name]
        if is_dataclass(expr):
            for field in fields(expr):
                setattr(expr, field.name, self._substitute_bindings(getattr(expr, field.name), mapping))
        elif isinstance(expr, list):
            return [self._substitute_bindings(item, mapping) for item in expr]
        elif isinstance(expr, tuple):
            return tuple(self._substitute_bindings(item, mapping) for item in expr)
        return expr

    def _desugar_match(self, match: Match) -> Expr:
        expanded = []
        for arm in match.arms:
            if isinstance(arm.pattern, GuardGroupPattern):
                for guard_arm in arm.pattern.arms:
                    expanded.append(MatchArm(GuardPattern(arm.pattern.pattern, guard_arm.cond),
                                              guard_arm.body, guard_arm.form))
            else:
                expanded.append(arm)
        or_expanded = []
        for arm in expanded:
            if isinstance(arm.pattern, OrPattern):
                for alternative in arm.pattern.patterns:
                    or_expanded.append(MatchArm(alternative, copy.deepcopy(arm.body), arm.form))
            else:
                or_expanded.append(arm)
        match.arms = or_expanded
        # Arm bodies are desugared before the arms are lowered: a nested `match` in an arm is an
        # ordinary expression, and leaving it untouched would hand it to IRGen, which has no match.
        expanded = []
        for arm in match.arms:
            if isinstance(arm.pattern, GuardGroupPattern):
                for guard_arm in arm.pattern.arms:
                    expanded.append(MatchArm(GuardPattern(arm.pattern.pattern, guard_arm.cond),
                                              guard_arm.body, guard_arm.form))
            else:
                expanded.append(arm)
        match.arms = expanded
        for arm in match.arms:
            if arm.body is not None:
                arm.body = self._desugar_expr(arm.body)
        match_val_name = self.new_temp()
        result_name = self.new_temp()

        let_match = LetStmt(names=[match_val_name], values=[match.expr])

        # 从后往前构建 if-else 链。没有显式 `_` 的 match 也必须逐个测试：
        # 最后一条普通 arm 不是无条件分支（`match?` 允许全部不中）。
        else_expr = Block(stmts=[], expr=None)
        for arm in reversed(match.arms):
            if isinstance(arm.pattern, Wildcard):
                else_expr = self._arm_to_block(arm, result_name)
                continue
            bindings = []
            cond = self._pattern_cond(arm.pattern, Ident(match_val_name), bindings)
            if isinstance(arm.pattern, GuardPattern):
                mapping = {}
                for binding in bindings:
                    if isinstance(binding, LetStmt) and binding.values:
                        value = binding.values[0]
                        if isinstance(value, OptionalUnwrap):
                            value = value.inner
                        mapping[binding.names[0]] = value
                guard_cond = self._substitute_bindings(arm.pattern.cond, mapping)
                cond = BinaryOp(cond, '&&', guard_cond)
            then_block = self._arm_to_block(arm, result_name, bindings)
            else_expr = If(cond, then_block, else_expr)

        # 结果变量的零值按第一个表达式 arm 的类型选取。旧实现固定 int 0，
        # 使返回 string 的 match 在 check 期类型不匹配。`match?` 未命中时
        # 的结果是 none，因此初始化为 none。
        init = Literal(None, 'none') if getattr(match, 'partial', False) else Literal(0, 'int')
        for arm in match.arms:
            if isinstance(arm.body, Literal):
                if arm.body.kind == 'string':
                    init = Literal("", 'string')
                elif arm.body.kind == 'bool':
                    init = Literal(False, 'bool')
                elif arm.body.kind == 'dex':
                    init = Literal(0, 'dex')
                break

        let_result = LetStmt(names=[result_name], values=[init])
        # The match is an expression: its value is the result variable. Emitting
        # `return result` here would return from the enclosing function, so a
        # `x := match ...` in the middle of a body would truncate that body.
        return Block(
            stmts=[
                let_match,
                let_result,
                ExprStmt(else_expr)
            ],
            expr=Ident(result_name)
        )

    def _pattern_cond(self, pattern: Pattern, value_expr: Expr, bindings: List[Stmt],
                      unwrap_ident: bool = True) -> Expr:
        """把模式翻译成条件表达式，并收集变量绑定。
        Stage 0 只需要 if-else 形状，不做稠密/稀疏优化。
        """
        if isinstance(pattern, Wildcard):
            return Literal(True, 'bool')
        if isinstance(pattern, NonePattern):
            # `none` is the sentinel object, not zero: zero is a payload value, so
            # `value == 0` would answer "absent" for `Some(0)`.
            cond = BinaryOp(value_expr, '==', Literal(None, 'none'))
            cond.none_check = True
            return cond
        if isinstance(pattern, IdentPattern):
            # A binding that stands for an optional success unwraps its value. A
            # binding of a named payload field does not: the field's value is what
            # the pattern names, and unwrapping it would turn an absent optional
            # into a fabricated zero.
            bound = OptionalUnwrap(value_expr) if unwrap_ident else value_expr
            bindings.append(LetStmt(names=[pattern.name], values=[bound]))
            return Literal(True, 'bool')
        if isinstance(pattern, LiteralPattern):
            lit = pattern.lit
            return BinaryOp(value_expr, '==', Literal(lit.value, lit.kind))
        if isinstance(pattern, EnumPattern):
            variant = pattern.path[-1]
            # A bare uppercase name can be a global constant (`IR_NOP`) rather
            # than an enum variant. The parser cannot know which; the resolver
            # records globals as GLOBAL symbols, enum variants as FUNCTIONs.
            if len(pattern.path) == 1 and not pattern.args:
                symbol = self.symtab.lookup(variant)
                if symbol is not None and symbol.kind == SymbolKind.GLOBAL:
                    return BinaryOp(value_expr, '==', Ident(variant))
            enum_name = pattern.path[-2] if len(pattern.path) > 1 else ''
            if not enum_name:
                variant_sym = self.symtab.lookup(variant)
                if variant_sym is not None and isinstance(variant_sym.type, PathType):
                    enum_name = variant_sym.type.path[-1]
            cond = BinaryOp(
                FieldAccess(value_expr, '__variant', enum_name, variant, 0),
                '==',
                Literal(variant, 'string'),
            )
            if pattern.args:
                for idx, subpat in enumerate(pattern.args):
                    sub_cond = self._pattern_cond(
                        subpat,
                        FieldAccess(value_expr, f'_field_{idx}', enum_name, variant,
                                    idx + 1),
                        bindings,
                        unwrap_ident=False,
                    )
                    cond = BinaryOp(cond, '&&', sub_cond)
            return cond
        if isinstance(pattern, TuplePattern):
            cond = Literal(True, 'bool')
            for idx, subpat in enumerate(pattern.patterns):
                sub_cond = self._pattern_cond(
                    subpat, FieldAccess(value_expr, f'_field_{idx}'), bindings,
                    unwrap_ident=False,
                )
                cond = BinaryOp(cond, '&&', sub_cond)
            return cond
        if isinstance(pattern, StructPattern):
            cond = Literal(True, 'bool')
            for fname, subpat in pattern.fields:
                sub_cond = self._pattern_cond(
                    subpat, FieldAccess(value_expr, fname), bindings,
                    unwrap_ident=False,
                )
                cond = BinaryOp(cond, '&&', sub_cond)
            rest = getattr(pattern, 'rest', None)
            if isinstance(rest, str) and rest:
                bindings.append(LetStmt(names=[rest], values=[value_expr]))
            return cond
        if isinstance(pattern, RangePattern):
            # A range test is two comparisons; the inclusive flag decides the upper one.
            lower = BinaryOp(value_expr, '>=', Literal(pattern.start.value, pattern.start.kind))
            operator = '<=' if pattern.inclusive else '<'
            upper = BinaryOp(value_expr, operator, Literal(pattern.end.value, pattern.end.kind))
            return BinaryOp(lower, '&&', upper)
        if isinstance(pattern, OrPattern):
            # Alternatives share the same scrutinee. Bindings in alternatives are not merged; the
            # alternatives in Core patterns are required to bind the same names.
            cond = Literal(False, 'bool')
            for alternative in pattern.patterns:
                alternative_cond = self._pattern_cond(alternative, value_expr, bindings)
                cond = BinaryOp(cond, '||', alternative_cond)
            return cond
        if isinstance(pattern, AliasPattern):
            cond = self._pattern_cond(pattern.pattern, value_expr, bindings)
            bindings.append(LetStmt(names=[pattern.name], values=[value_expr]))
            return cond
        if isinstance(pattern, TypePattern):
            return self._pattern_cond(pattern.pattern, value_expr, bindings)
        if isinstance(pattern, GuardPattern):
            # The base pattern decides the shape; the guard is a boolean constraint on the same value.
            # Guard bindings are visible in the arm body, and the guard is evaluated after them in the
            # generated arm, so the condition alone is the base pattern here.
            return self._pattern_cond(pattern.pattern, value_expr, bindings)
        if isinstance(pattern, GuardGroupPattern):
            return self._pattern_cond(pattern.pattern, value_expr, bindings)
        if isinstance(pattern, ListPattern):
            rest_name = getattr(pattern, 'rest', None)
            fixed_count = len(pattern.patterns)
            if rest_name:
                cond = BinaryOp(SeqLength(value_expr), '>=', Literal(fixed_count, 'int'))
            else:
                cond = BinaryOp(SeqLength(value_expr), '==', Literal(fixed_count, 'int'))
            for index, subpat in enumerate(pattern.patterns):
                element = Index(value_expr, Literal(index, 'int'))
                sub_cond = self._pattern_cond(subpat, element, bindings)
                cond = BinaryOp(cond, '&&', sub_cond)
            if rest_name:
                bindings.append(LetStmt(names=[rest_name],
                                        values=[SliceFrom(value_expr, Literal(fixed_count, 'int'))]))
            return cond
        if isinstance(pattern, MappingPattern):
            raise NotImplementedError(
                'MappingPattern cannot be lowered without a dynamic-map runtime')

        raise NotImplementedError(f"Unsupported pattern {type(pattern)}")

    def _arm_to_block(self, arm: MatchArm, result_name: str, bindings=None) -> Block:
        body_expr = arm.body
        prefix = list(bindings or [])
        if isinstance(body_expr, Block):
            # `=>` + Layout 的结果臂：语句照常执行，尾表达式写入结果变量。
            stmts = prefix + list(body_expr.stmts)
            if body_expr.expr is not None:
                stmts.append(ExprStmt(BinaryOp(Ident(result_name), '=', body_expr.expr)))
            return Block(stmts=stmts, expr=None)
        assign_stmt = ExprStmt(BinaryOp(Ident(result_name), '=', body_expr))
        return Block(stmts=prefix + [assign_stmt], expr=None)

    def _arm_to_stmt_block(self, arm: MatchArm, bindings=None) -> Block:
        """过程式臂体：绑定 + 臂语句；表达式臂值作为丢弃值的语句执行。"""
        body = arm.body
        stmts = list(bindings or [])
        if isinstance(body, Block):
            stmts.extend(body.stmts)
            if body.expr is not None:
                stmts.append(ExprStmt(body.expr))
        elif body is not None:
            stmts.append(ExprStmt(body))
        return Block(stmts=stmts, expr=None)

    def _desugar_match_stmt(self, match: Match):
        """语句位置的 Match -> `let v = expr; if ...` 语句序列。"""
        expanded = []
        for arm in match.arms:
            if isinstance(arm.pattern, GuardGroupPattern):
                for guard_arm in arm.pattern.arms:
                    expanded.append(MatchArm(GuardPattern(arm.pattern.pattern, guard_arm.cond),
                                              guard_arm.body, guard_arm.form))
            else:
                expanded.append(arm)
        match.arms = expanded
        for arm in match.arms:
            if arm.body is not None:
                arm.body = self._desugar_expr(arm.body)
        or_expanded = []
        for arm in match.arms:
            if isinstance(arm.pattern, OrPattern):
                for alternative in arm.pattern.patterns:
                    or_expanded.append(MatchArm(alternative, copy.deepcopy(arm.body), arm.form))
            else:
                or_expanded.append(arm)
        match.arms = or_expanded
        match_val_name = self.new_temp()
        let_match = LetStmt(names=[match_val_name], values=[match.expr])

        else_expr = Block(stmts=[], expr=None)
        for arm in reversed(match.arms):
            if isinstance(arm.pattern, Wildcard):
                # A wildcard arm is irrefutable. `none` is NOT: it must test
                # the optional value, otherwise a statement-position match
                # always takes the `none` arm.
                then_block = self._arm_to_stmt_block(arm)
                if else_expr is None:
                    else_expr = then_block
                else:
                    else_expr = If(Literal(True, 'bool'), then_block, else_expr)
                continue
            bindings = []
            cond = self._pattern_cond(arm.pattern, Ident(match_val_name), bindings)
            if isinstance(arm.pattern, GuardPattern):
                mapping = {}
                for binding in bindings:
                    if isinstance(binding, LetStmt) and binding.values:
                        value = binding.values[0]
                        if isinstance(value, OptionalUnwrap):
                            value = value.inner
                        mapping[binding.names[0]] = value
                guard_cond = self._substitute_bindings(arm.pattern.cond, mapping)
                cond = BinaryOp(cond, '&&', guard_cond)
            then_block = self._arm_to_stmt_block(arm, bindings)
            else_expr = If(cond, then_block, else_expr)
        return [let_match, ExprStmt(else_expr)]
