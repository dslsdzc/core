"""Lambda lifting + call-site inlining for the bootstrap pipeline.

The bootstrap IR has no first-class function value and no indirect call, but V6 source uses lambdas as
arguments (`sequenceEqual(xs, ys, fn(a, b): ...)`). This pass keeps the source as written and makes the
shape consumable by the legacy backend:

  1. every lambda is lifted to a top-level function; the free names of its body become trailing
     parameters (the capture parameters), so the lifted function is a plain direct-call target;
  2. a call to a known function that receives a lifted lambda is inlined at the call site; uses of the
     lambda parameter inside the inlined body become direct calls to the lifted function with the
     capture names passed first.

The transformation is local and conservative: it only inlines calls whose body it can substitute, and
only when the lambda argument is a lifted name. Anything else is left untouched and the backend reports
it, rather than a guess being made here.
"""

from dataclasses import fields, is_dataclass

from corec.syntax.ast import (
    AliasPattern, Block, Call, Compose, ExprStmt, FunctionDecl, GuardPattern, Ident,
    IdentPattern, ImplDecl, Lambda, LetStmt, ListPattern, Literal, MappingPattern, Match,
    NamedRelationPattern, OrPattern, Param, RestPattern, ReturnStmt, Stmt, StructPattern,
    TuplePattern, TypePattern, Wildcard,
)


class LambdaLiftError(Exception):
    pass


def _walk(node, fn):
    if isinstance(node, list):
        return [_walk(x, fn) for x in node]
    if isinstance(node, tuple):
        return tuple(_walk(x, fn) for x in node)
    if is_dataclass(node):
        for f in fields(node):
            setattr(node, f.name, _walk(getattr(node, f.name), fn))
    return fn(node)


def _names_in(node, found):
    if isinstance(node, Ident):
        found.add(node.name)
    if is_dataclass(node):
        for f in fields(node):
            _names_in(getattr(node, f.name), found)
    elif isinstance(node, list):
        for x in node:
            _names_in(x, found)
    elif isinstance(node, tuple):
        for x in node:
            _names_in(x, found)
    return found


def _pattern_names(pattern, bound):
    if isinstance(pattern, IdentPattern):
        bound.add(pattern.name)
    elif isinstance(pattern, AliasPattern):
        bound.add(pattern.name)
        _pattern_names(pattern.pattern, bound)
    elif isinstance(pattern, RestPattern):
        if pattern.name:
            bound.add(pattern.name)
    elif isinstance(pattern, TuplePattern):
        for item in pattern.patterns:
            _pattern_names(item, bound)
    elif isinstance(pattern, ListPattern):
        for item in pattern.patterns:
            _pattern_names(item, bound)
        if pattern.rest:
            bound.add(pattern.rest)
    elif isinstance(pattern, OrPattern):
        for item in pattern.patterns:
            _pattern_names(item, bound)
    elif isinstance(pattern, StructPattern):
        for _, item in pattern.fields:
            _pattern_names(item, bound)
    elif isinstance(pattern, NamedRelationPattern):
        for _, item in pattern.fields:
            _pattern_names(item, bound)
        if pattern.rest:
            bound.add(pattern.rest)
    elif isinstance(pattern, MappingPattern):
        for _, item in pattern.entries:
            _pattern_names(item, bound)
        if pattern.rest:
            bound.add(pattern.rest)
    elif isinstance(pattern, TypePattern):
        _pattern_names(pattern.pattern, bound)
    elif isinstance(pattern, GuardPattern):
        _pattern_names(pattern.pattern, bound)
    return bound


def _lets_in(node, bound):
    if isinstance(node, LetStmt):
        bound.update(node.names)
    if isinstance(node, Match):
        for arm in node.arms:
            _pattern_names(arm.pattern, bound)
    if is_dataclass(node):
        for f in fields(node):
            _lets_in(getattr(node, f.name), bound)
    elif isinstance(node, list):
        for x in node:
            _lets_in(x, bound)
    elif isinstance(node, tuple):
        for x in node:
            _lets_in(x, bound)
    return bound


def _clone(node):
    """Deep copy an AST subtree. Inlining must not mutate the callee's own declaration."""
    if isinstance(node, list):
        return [_clone(x) for x in node]
    if isinstance(node, tuple):
        return tuple(_clone(x) for x in node)
    if is_dataclass(node):
        copy = object.__new__(type(node))
        for f in fields(node):
            setattr(copy, f.name, _clone(getattr(node, f.name)))
        return copy
    return node


def _param_name(param):
    if isinstance(param, tuple):
        return param[0]
    pattern = getattr(param, 'pattern', None)
    if isinstance(pattern, IdentPattern):
        return pattern.name
    return getattr(param, 'name', None)


def _substitute(node, env):
    """Replace identifiers via `env`; rebuild nodes bottom-up."""
    if isinstance(node, Ident):
        return env.get(node.name, node)
    if isinstance(node, list):
        return [_substitute(x, env) for x in node]
    if isinstance(node, tuple):
        return tuple(_substitute(x, env) for x in node)
    if isinstance(node, Block):
        return Block([_substitute(x, env) for x in node.stmts], _substitute(node.expr, env) if node.expr else None)
    if isinstance(node, ExprStmt):
        return ExprStmt(_substitute(node.expr, env))
    if isinstance(node, ReturnStmt):
        return ReturnStmt(_substitute(node.value, env) if node.value else None)
    if isinstance(node, LetStmt):
        return LetStmt(node.names, node.tags, node.type_, [_substitute(v, env) if v else None for v in node.values])
    if isinstance(node, Call):
        return Call(_substitute(node.func, env), [_substitute(a, env) for a in node.args])
    if is_dataclass(node):
        for f in fields(node):
            setattr(node, f.name, _substitute(getattr(node, f.name), env))
    return node


class LambdaLifter:
    def __init__(self):
        self.counter = 0
        self.hoisted = []
        self.functions = {}
        self.lambda_bindings = {}
        self.bound = set()

    def lift(self, ast):
        for decl in ast.declarations:
            if isinstance(decl, FunctionDecl):
                self.functions[decl.name] = decl
        for decl in ast.declarations:
            if isinstance(decl, FunctionDecl):
                self.bound = {_param_name(p) for p in decl.params if _param_name(p)}
                decl.body = self._lift_expr(decl.body)
            elif isinstance(decl, ImplDecl):
                for method in decl.methods:
                    self.bound = {_param_name(p) for p in method.params if _param_name(p)}
                    method.body = self._lift_expr(method.body)
        for decl in self.hoisted:
            ast.declarations.append(decl)
            self.functions[decl.name] = decl
        # Inline calls that receive a lifted lambda.
        for decl in ast.declarations:
            if isinstance(decl, FunctionDecl):
                self.bound = {_param_name(p) for p in decl.params if _param_name(p)}
                decl.body = self._inline(decl.body, 0, {})
            elif isinstance(decl, ImplDecl):
                for method in decl.methods:
                    self.bound = {_param_name(p) for p in method.params if _param_name(p)}
                    method.body = self._inline(method.body, 0, {})
        return ast

    def _collect_lambda_bindings(self, node):
        if isinstance(node, LetStmt):
            for name, value in zip(node.names, node.values):
                if isinstance(value, Ident) and value.name.startswith('__lambda_'):
                    self.lambda_bindings[name] = value.name
        if is_dataclass(node):
            for f in fields(node):
                self._collect_lambda_bindings(getattr(node, f.name))
        elif isinstance(node, list):
            for x in node:
                self._collect_lambda_bindings(x)

    def _free_names(self, lam):
        used = _names_in(lam.body, set())
        bound = _lets_in(lam.body, set())
        params = set(self.functions.keys())
        params.update(h.name for h in self.hoisted)
        params.update({'none', 'true', 'false', 'Ok', 'Err'})
        for param in lam.params:
            pattern = getattr(param, 'pattern', None)
            if isinstance(pattern, IdentPattern):
                params.add(pattern.name)
        names = used - params - bound
        return [n for n in sorted(names) if n]

    def _operand_return_type(self, operand):
        if isinstance(operand, Ident):
            declaration = self.functions.get(operand.name)
            if declaration is not None:
                return declaration.return_type
            for hoisted in self.hoisted:
                if hoisted.name == operand.name:
                    return hoisted.return_type
            return None
        if isinstance(operand, Lambda):
            return operand.ret
        return None

    def _lift_expr(self, expr):
        if isinstance(expr, Compose):
            # Keep the composition node; call sites expand it after lambda
            # bindings are known (`h := f >| g; h(x)`).
            return Compose(self._lift_expr(expr.left), self._lift_expr(expr.right))
        if isinstance(expr, Lambda):
            body = self._lift_expr(expr.body)
            captures = self._free_names(Lambda(expr.params, expr.ret, body))
            name = f"__lambda_{self.counter}"
            self.counter += 1
            params = list(expr.params) + [Param(IdentPattern(c), None) for c in captures]
            hoisted = FunctionDecl(False, name, [], params, expr.ret, body)
            hoisted._lambda_captures = captures
            self.hoisted.append(hoisted)
            return Ident(name)
        if is_dataclass(expr):
            for f in fields(expr):
                setattr(expr, f.name, self._lift_expr(getattr(expr, f.name)))
            return expr
        if isinstance(expr, list):
            return [self._lift_expr(x) for x in expr]
        return expr

    def _resolve_compose_operand(self, operand, bindings):
        if isinstance(operand, Ident) and operand.name in bindings:
            target = bindings[operand.name]
            if isinstance(target, str):
                return Ident(target)
        return operand

    def _expand_compose(self, compose, args, bindings, depth):
        left = self._resolve_compose_operand(compose.left, bindings)
        right = self._resolve_compose_operand(compose.right, bindings)
        expanded = Call(right, [Call(left, list(args))])
        return self._inline(expanded, depth + 1, bindings)

    def _inline(self, expr, depth, bindings=None):
        """Substitute known higher-order calls whose lambda argument is a lifted name."""
        if depth > 4:
            return expr
        if bindings is None:
            bindings = {}
        if isinstance(expr, Param):
            return expr
        if isinstance(expr, Call):
            # First recursively inline arguments and the callee expression.
            expr.func = self._inline(expr.func, depth, bindings)
            expr.args = [self._inline(a, depth, bindings) for a in expr.args]
            if isinstance(expr.func, Compose):
                return self._expand_compose(expr.func, expr.args, bindings, depth)
            if isinstance(expr.func, Ident) and expr.func.name in bindings:
                bound = bindings[expr.func.name]
                if isinstance(bound, Compose):
                    return self._expand_compose(bound, expr.args, bindings, depth)
                target = bindings[expr.func.name]
                lifted = self.functions.get(target)
                captures = getattr(lifted, '_lambda_captures', []) if lifted is not None else []
                return Call(Ident(target), expr.args + [Ident(c) for c in captures])
            if isinstance(expr.func, Ident) and expr.func.name in self.functions:
                callee = self.functions[expr.func.name]
                if len(callee.params) == len(expr.args):
                    env = {}
                    lambda_env = {}
                    for param, arg in zip(callee.params, expr.args):
                        name = _param_name(param)
                        if name is None:
                            continue
                        env[name] = arg
                        if isinstance(arg, Ident):
                            if arg.name.startswith('__lambda_') or (
                                    arg.name in self.functions and arg.name not in self.bound):
                                lambda_env[name] = arg.name
                            elif arg.name in bindings:
                                lambda_env[name] = bindings[arg.name]
                    if lambda_env:
                        body = _substitute(_clone(callee.body), env)
                        body = self._rewrite_lambda_calls(body, lambda_env)
                        return self._inline(body, depth + 1, bindings)
            return expr
        if isinstance(expr, LetStmt):
            for index, value in enumerate(expr.values):
                if value is not None:
                    expr.values[index] = self._inline(value, depth, bindings)
                    if isinstance(expr.values[index], Compose):
                        bindings[expr.names[index]] = expr.values[index]
                        expr.values[index] = Literal(0, 'int')
                    elif isinstance(expr.values[index], Ident) and (
                            expr.values[index].name.startswith('__lambda_')
                            or (expr.values[index].name in self.functions
                                and expr.values[index].name not in self.bound)):
                        bindings[expr.names[index]] = expr.values[index].name
                        expr.values[index] = Literal(0, 'int')
            for name in expr.names:
                self.bound.add(name)
            return expr
        if isinstance(expr, (Block, ExprStmt, ReturnStmt)):
            if is_dataclass(expr):
                for f in fields(expr):
                    setattr(expr, f.name, self._inline(getattr(expr, f.name), depth, bindings))
            return expr
        if is_dataclass(expr):
            for f in fields(expr):
                setattr(expr, f.name, self._inline(getattr(expr, f.name), depth, bindings))
            return expr
        if isinstance(expr, list):
            return [self._inline(x, depth, bindings) for x in expr]
        return expr

    def _rewrite_lambda_calls(self, expr, lambda_env):
        """A call to a parameter that holds a lifted lambda becomes a direct lifted call."""
        if isinstance(expr, Call):
            expr.func = self._rewrite_lambda_calls(expr.func, lambda_env)
            expr.args = [self._rewrite_lambda_calls(a, lambda_env) for a in expr.args]
            if isinstance(expr.func, Ident) and expr.func.name in lambda_env:
                target = self.functions.get(lambda_env[expr.func.name])
                captures = getattr(target, '_lambda_captures', []) if target is not None else []
                return Call(Ident(lambda_env[expr.func.name]), expr.args + [Ident(c) for c in captures])
            return expr
        if is_dataclass(expr):
            for f in fields(expr):
                setattr(expr, f.name, self._rewrite_lambda_calls(getattr(expr, f.name), lambda_env))
        elif isinstance(expr, list):
            return [self._rewrite_lambda_calls(x, lambda_env) for x in expr]
        return expr


def lift_and_inline(ast):
    return LambdaLifter().lift(ast)
