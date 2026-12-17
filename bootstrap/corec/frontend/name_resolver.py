from corec.syntax.ast import *
from corec.ir.symbol_table import SymbolTable, SymbolKind

class NameResolver:
    def __init__(self):
        self.symtab = SymbolTable()
        self.errors = []

    def _declare_builtins(self):
        """Register all standard library functions for the type checker."""
        from corec.syntax.ast import BaseType
        # rt.s primitives
        rt_funcs = [
            ('alloc', BaseType('word')),
            ('get_arg', BaseType('string')),
            ('core_arr_concat2', BaseType('string')),
            ('strlen', BaseType('int')),
            ('runtimeStringWord', BaseType('int')),
            ('runtimeWordString', BaseType('string')),
            ('runtimeRawInt', BaseType('int')),
            ('sequenceCount', BaseType('int')),
            ('syscall3', BaseType('int')),
            ('syscall4', BaseType('int')),
            ('syscall6', BaseType('int')),
            ('fiber_init', BaseType('int')),
            ('fiber_switch', BaseType('int')),
            ('sched_call_0', BaseType('int')),
            ('sched_call_1', BaseType('int')),
            ('sched_call_2', BaseType('int')),
            ('sched_call_3', BaseType('int')),
            ('sched_call_4', BaseType('int')),
            ('g_set_curg', BaseType('unit')),
            ('g_get_curg', BaseType('int')),
            ('m_start_workers', BaseType('unit')),
            ('rt_m_idx', BaseType('int')),
            ('rt_set_m_idx', BaseType('unit')),
            ('rt_sigreturn_stub', BaseType('int')),
            ('rt_current_arena', BaseType('int')),
            ('rt_set_current_arena', BaseType('unit')),
            ('rt_arena_suspend', BaseType('int')),
            ('rt_set_arena_suspend', BaseType('unit')),
            ('rt_atomic_load', BaseType('int')),
            ('rt_atomic_store', BaseType('unit')),
            ('rt_atomic_xchg', BaseType('int')),
            ('rt_atomic_cas', BaseType('int')),
            ('rt_atomic_fetch_add', BaseType('int')),
            ('rt_sp', BaseType('int')),
        ]
        for name, typ in rt_funcs:
            self.symtab.define(name, SymbolKind.FUNCTION, typ)
        # dyn_arr.cr interned string functions (used before their definitions)
        for name in ['istr_len', 'istr_get', 'istr_eq', 'str_intern', 'str_load8']:
            self.symtab.define(name, SymbolKind.FUNCTION, BaseType('int') if name != 'istr_get' else BaseType('string'))

    def resolve(self, ast: CompilationUnit):
        self._declare_builtins()
        for imp in ast.imports:
            alias = imp.alias or imp.path[-1]
            if self.symtab.lookup(alias, recursive=False) is None:
                self.symtab.define(alias, SymbolKind.MODULE, type_=imp.path[-1])
        # 第一遍：收集顶层声明（函数、类型等）
        for decl in ast.declarations:
            if isinstance(decl, FunctionDecl):
                self._declare_function(decl)
            elif isinstance(decl, StructDecl):
                self._declare_type(decl)
            elif isinstance(decl, EnumDecl):
                self._declare_type(decl)
            elif isinstance(decl, InterfaceDecl):
                self._declare_type(decl)
            elif isinstance(decl, LetDecl):
                self._declare_let(decl)
            # ImplDecl 和 TypeAlias 稍后处理

        # 第二遍：处理函数体、impl 等
        for decl in ast.declarations:
            if isinstance(decl, FunctionDecl):
                self._resolve_function(decl)
            elif isinstance(decl, LetDecl):
                self._resolve_let(decl)
            # 其他声明暂时不深入

        return len(self.errors) == 0

    def _declare_function(self, decl: FunctionDecl):
        if self.symtab.lookup(decl.name):
            return
        self.symtab.define(decl.name, SymbolKind.FUNCTION, decl.return_type, decl)

    def _declare_type(self, decl):
        self.symtab.define(decl.name, SymbolKind.TYPE, decl=decl)
        # Bare enum variants are values (`mode := Server`), so they need a
        # symbol in the resolver as well as the type checker.
        if isinstance(decl, EnumDecl):
            for vname, types in decl.variants:
                if self.symtab.lookup(vname, recursive=False) is None:
                    param_specs = [(None, t) for t in types]
                    variant_decl = FunctionDecl(False, vname, [], param_specs,
                                                PathType([decl.name]), None)
                    variant_decl._enum_variant = True
                    self.symtab.define(
                        vname, SymbolKind.FUNCTION, PathType([decl.name]),
                        variant_decl)

    def _declare_let(self, decl: LetDecl):
        for name in decl.names:
            self.symtab.define(name, SymbolKind.GLOBAL, decl.type_, decl)

    def _resolve_let(self, decl: LetDecl):
        for val in decl.values:
            if val:
                self._resolve_expr(val)

    def _resolve_function(self, decl: FunctionDecl):
        previous = getattr(self, 'current_function', None)
        self.current_function = decl.name
        self.symtab.push_scope()
        # 添加泛型参数到作用域（作为类型符号）
        for g in decl.generics:
            self.symtab.define(g, SymbolKind.TYPE, None)
        # 添加参数到作用域
        for param_name, param_type in decl.params:
            self.symtab.define(param_name, SymbolKind.PARAM, param_type)
        # 解析函数体中的表达式
        if decl.body:
            self._resolve_expr(decl.body)
        self.symtab.pop_scope()
        self.current_function = previous

    def _resolve_expr(self, expr: Expr):
        if isinstance(expr, Ident):
            sym = self.symtab.lookup(expr.name)
            if sym is None:
                self.errors.append(f"Undefined name: {expr.name} (in {getattr(self, 'current_function', None)})")
            # 这里可以将 Ident 绑定到符号，但先保持简单
        elif isinstance(expr, BinaryOp):
            self._resolve_expr(expr.left)
            self._resolve_expr(expr.right)
        elif isinstance(expr, UnaryOp):
            self._resolve_expr(expr.operand)
        elif isinstance(expr, Call):
            self._resolve_expr(expr.func)
            for arg in expr.args:
                self._resolve_expr(arg)
        elif isinstance(expr, Block):
            self.symtab.push_scope()
            for stmt in expr.stmts:
                self._resolve_stmt(stmt)
            if expr.expr:
                self._resolve_expr(expr.expr)
            self.symtab.pop_scope()
        elif isinstance(expr, If):
            if isinstance(expr.cond, ConditionalBinding):
                self._resolve_expr(expr.cond.expr)
                self.symtab.push_scope()
                self._define_pattern_names(expr.cond.pattern)
                self._resolve_expr(expr.then_branch)
                self.symtab.pop_scope()
                if expr.else_branch:
                    self._resolve_expr(expr.else_branch)
            else:
                self._resolve_expr(expr.cond)
                self._resolve_expr(expr.then_branch)
                if expr.else_branch:
                    self._resolve_expr(expr.else_branch)
        elif isinstance(expr, Projection):
            self._resolve_expr(expr.object)
        elif isinstance(expr, SafeIndex):
            self._resolve_expr(expr.object)
            self._resolve_expr(expr.index)
        elif isinstance(expr, SafeFieldAccess):
            self._resolve_expr(expr.object)
        elif isinstance(expr, Loop):
            self._resolve_expr(expr.block)
        elif isinstance(expr, ReturnStmt):
            if expr.value:
                self._resolve_expr(expr.value)
        elif isinstance(expr, ExprStmt):
            self._resolve_expr(expr.expr)
        elif isinstance(expr, LetStmt):
            for val in expr.values:
                if val:
                    self._resolve_expr(val)
            for name in expr.names:
                self.symtab.define(name, SymbolKind.LOCAL, expr.type_)
        elif isinstance(expr, Literal):
            pass
        # 其他表达式暂时忽略

    def _define_pattern_names(self, pattern):
        if isinstance(pattern, IdentPattern):
            self.symtab.define(pattern.name, SymbolKind.LOCAL, None)
        elif isinstance(pattern, EnumPattern):
            for sub in pattern.args or []:
                self._define_pattern_names(sub)
        elif isinstance(pattern, StructPattern):
            for _name, sub in pattern.fields:
                self._define_pattern_names(sub)
        elif isinstance(pattern, TuplePattern):
            for sub in pattern.patterns:
                self._define_pattern_names(sub)

    def _resolve_stmt(self, stmt: Stmt):
        if isinstance(stmt, LetStmt):
            for val in stmt.values:
                if val:
                    self._resolve_expr(val)
            for name in stmt.names:
                self.symtab.define(name, SymbolKind.LOCAL, stmt.type_)
        elif isinstance(stmt, ReturnStmt):
            if stmt.value:
                self._resolve_expr(stmt.value)
        elif isinstance(stmt, ExprStmt):
            self._resolve_expr(stmt.expr)
        elif isinstance(stmt, BreakStmt) or isinstance(stmt, ContinueStmt):
            pass
        elif isinstance(stmt, Expr):
            self._resolve_expr(stmt)
