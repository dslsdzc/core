from corec.syntax.ast import *
from corec.ir.symbol_table import SymbolTable, SymbolKind

class TypeChecker:
    def __init__(self, symtab: SymbolTable):
        self.current_function = None
        self.symtab = symtab
        self.errors = []
        self.struct_fields = {}
        self.methods = {}
        self.enum_variants = {}
        self.generic_decls = {}  # name -> [param_names]
        self.generic_scopes = []  # stack of sets of generic param names in scope
        self.borrow_state = {}       # borrowed_var -> {ref_count, mut_ref}
        self.borrow_holders = {}     # borrower_var -> [(borrowed_var, is_mut)]
        self.borrow_scope_stack = []  # stack of sets of borrower vars in each scope
        self.module_functions = {}
        self.unsafe_depth = 0        # 2(a)：`unsafe` 块深度（视图内建的允许区判定依据）
        self.current_return_type = None
        self.temp_borrows = []
        self.borrow_binding = False

    # --------------------------------------------------------------
    # Borrow checking helpers
    # --------------------------------------------------------------
    def _borrow_var_name(self, expr) -> str:
        """Borrow target: a variable or a field path (`p.x`), so borrowing one
        field does not mark the whole record as borrowed."""
        if isinstance(expr, Ident):
            return expr.name
        if isinstance(expr, FieldAccess):
            base = self._borrow_var_name(expr.object)
            return f'{base}.{expr.field}' if base else None
        return None

    def _check_borrow_expr(self, expr, is_mut: bool, temporary: bool = False):
        """Check whether a borrow expression (&x or &p.x) is legal."""
        var_name = self._borrow_var_name(expr)
        if var_name is None:
            return True  # non-variable, skip
        result = self._check_borrow(var_name, is_mut)
        if result and temporary:
            self.temp_borrows.append((var_name, is_mut))
        return result

    def _release_temp_borrows(self):
        for var_name, is_mut in self.temp_borrows:
            state = self.borrow_state.get(var_name)
            if state:
                if is_mut:
                    state['mut_ref'] = False
                else:
                    state['ref_count'] = max(0, state['ref_count'] - 1)
        self.temp_borrows = []

    def _check_borrow(self, var_name: str, is_mut: bool):
        """Check whether var_name can be borrowed."""
        state = self.borrow_state.get(var_name)
        if state is None:
            state = {'ref_count': 0, 'mut_ref': False}
            self.borrow_state[var_name] = state
        if is_mut:
            if state['ref_count'] > 0 or state['mut_ref']:
                self.errors.append(f"Cannot borrow '{var_name}' as mutable, already borrowed")
                return False
            state['mut_ref'] = True
        else:
            if state['mut_ref']:
                self.errors.append(f"Cannot borrow '{var_name}' as immutable, already mutably borrowed")
                return False
            state['ref_count'] += 1
        return True

    def _check_use(self, var_name: str):
        """Check whether var_name can be read/written directly (not through a reference)."""
        state = self.borrow_state.get(var_name)
        if state and (state['ref_count'] > 0 or state['mut_ref']):
            self.errors.append(f"Cannot use '{var_name}' while it is borrowed")
            return False
        return True

    def _record_borrow_holder(self, borrower: str, borrowed: str, is_mut: bool):
        """Record that 'borrower' holds a borrow on 'borrowed'."""
        self.borrow_holders.setdefault(borrower, []).append((borrowed, is_mut))
        if self.borrow_scope_stack:
            self.borrow_scope_stack[-1].add(borrower)

    def _release_holder_borrows(self, borrower: str):
        """Release all borrows held by 'borrower'."""
        for borrowed, is_mut in self.borrow_holders.get(borrower, []):
            state = self.borrow_state.get(borrowed)
            if state:
                if is_mut:
                    state['mut_ref'] = False
                else:
                    state['ref_count'] -= 1
                    if state['ref_count'] < 0:
                        state['ref_count'] = 0
        self.borrow_holders.pop(borrower, None)

    def _push_borrow_scope(self):
        self.borrow_scope_stack.append(set())

    def _pop_borrow_scope(self):
        for borrower in self.borrow_scope_stack.pop():
            self._release_holder_borrows(borrower)

    def _type_name(self, typ):
        """Return a scalar type name without assuming every Type is BaseType."""
        return typ.name if isinstance(typ, BaseType) else None

    def _is_generic_type(self, typ):
        """Whether typ is a generic parameter in the active function scope."""
        return (isinstance(typ, PathType) and len(typ.path) == 1 and
                any(typ.path[0] in scope for scope in self.generic_scopes))

    # --------------------------------------------------------------
    # Built-in types
    # --------------------------------------------------------------
    def _infer_builtin(self, expr) -> Type:
        """`@name` / `@name(args)` 内建（2(a) 视图内建阶段）。

        视图内建语义 = **同一个 64 位字的两种看法**（零转换、零拷贝、无运行期动作）：
            `@ptr_of(s: string) -> int`   ·   `@str_of(p: int) -> string`
        两条硬规则（与自托管面 `checker.cr` 同款，两面一致）：
          · **安全面（裁 (ii)）**：必须出现在 `unsafe` 块内，块外 ⇒ 报错；
          · **未知名 fail-closed**：不得静默当 0（本次硬要求③）。
        """
        if expr.name == 'addr':
            if len(expr.args) != 1:
                self.errors.append("@addr expects exactly 1 argument")
                return BaseType('never')
            self._infer_expr(expr.args[0])
            return BaseType('int')
        if expr.name in ('ptr_of', 'str_of'):
            if self.unsafe_depth == 0:
                self.errors.append(f"@{expr.name} must appear inside an `unsafe` block")
                return BaseType('never')
            if len(expr.args) != 1:
                self.errors.append(f"@{expr.name} expects exactly 1 argument")
                return BaseType('never')
            want = 'string' if expr.name == 'ptr_of' else 'int'
            result = BaseType('int') if expr.name == 'ptr_of' else BaseType('string')
            at = self._infer_expr(expr.args[0])
            if isinstance(at, BaseType) and at.name == 'word':
                return result
            if self._type_name(at) != want:
                self.errors.append(f"@{expr.name} expects a {want} expression, got {at}")
                return BaseType('never')
            return result
        if expr.name == 'raw_int':
            if len(expr.args) != 1:
                self.errors.append("@raw_int expects exactly 1 argument")
                return BaseType('never')
            self._infer_expr(expr.args[0])
            return BaseType('int')
        if expr.name in ('raw_add', 'raw_sub', 'raw_and'):
            if self.unsafe_depth == 0:
                self.errors.append(f"@{expr.name} must appear inside an `unsafe` block")
                return BaseType('never')
            if len(expr.args) != 2:
                self.errors.append(f"@{expr.name} expects exactly 2 arguments")
                return BaseType('never')
            for arg in expr.args:
                at = self._infer_expr(arg)
                if self._type_name(at) != 'int':
                    self.errors.append(f"@{expr.name} expects int arguments, got {at}")
                    return BaseType('never')
            return BaseType('int')
        self.errors.append(f"unknown @ builtin: {expr.name}")
        return BaseType('never')

    def _declare_builtins(self):
        """Register built-in generic types Option[T] and Result[T, E]."""
        if not self.symtab.lookup_type('Option'):
            opt = EnumDecl(True, 'Option', ['T'],
                           [('Some', [PathType(['T'])]), ('None', [])])
            self._declare_enum(opt)
            # v4 拼写面（`none`）**已接通**（2026-10-11，T5 收尾）：本注册原先**不可达**
            # —— 裸 `none` 在表达式位被 `parser.parse_primary` 归到一个 `Ident('none')`，
            # 而 `NameResolver` 内建表里没有该名 ⇒ 以 `Undefined name` 拦下（旧注释的实况）。
            # 现改为在 parse_primary 的 `T_NONE` 格**归一到 canonical 变体**
            # `EnumConstructor(['None'], [])` —— 与自源 `src/compiler/parser.cr` 的
            # `T_NONE → EXPR_ENUM_CONSTRUCTOR(str_intern("None"))` **同语义**；
            # 该节点由**本函数的 Option 注册**解（`symtab.lookup('None')` 命中），
            # 且 `__variant` 标签 = `None` ⇒ desugar 的臂比较与 ir_gen 的 MakeEnum 都成立。
            # ⇒ **不需要**另在内建表补一个 `none` 值名：`Ident('none')` 没有 `__variant`
            #   字段，走那条路反而会打断 match 的 desugar 面。
            # 语料影响 = 0：`src/**` 无代码面裸 `none`/`None`（全在注释/字符串里）。
        if not self.symtab.lookup_type('Result'):
            res = EnumDecl(True, 'Result', ['T', 'E'],
                           [('Ok', [PathType(['T'])]), ('Err', [PathType(['E'])])])
            self._declare_enum(res)

    def check(self, ast: CompilationUnit):
        self._declare_builtins()
        self.module_functions = {}
        for decl in ast.declarations:
            alias = getattr(decl, '_module_alias', None)
            if alias and isinstance(decl, FunctionDecl):
                self.module_functions[(alias, decl.name)] = decl
        for decl in ast.declarations:
            if isinstance(decl, StructDecl):
                self._declare_struct(decl)
            elif isinstance(decl, EnumDecl):
                self._declare_enum(decl)
            elif isinstance(decl, ImplDecl):
                self._declare_impl(decl)
        for decl in ast.declarations:
            if isinstance(decl, FunctionDecl):
                self._check_function(decl)
            elif isinstance(decl, LetDecl):
                self._check_let_decl(decl)
        return len(self.errors) == 0

    def _declare_struct(self, decl: StructDecl):
        if not self.symtab.lookup_type(decl.name, recursive=False):
            self.symtab.define(decl.name, SymbolKind.TYPE, decl=decl)
        self.struct_fields[decl.name] = decl.fields
        if decl.generics:
            self.generic_decls[decl.name] = decl.generics

    def _declare_enum(self, decl: EnumDecl):
        if not self.symtab.lookup_type(decl.name, recursive=False):
            self.symtab.define(decl.name, SymbolKind.TYPE, decl=decl)
        self.enum_variants[decl.name] = decl.variants
        if decl.generics:
            self.generic_decls[decl.name] = decl.generics
        for vname, types in decl.variants:
            if not self.symtab.lookup(vname, recursive=False):
                param_specs = [(None, t) for t in types]
                self.symtab.define(vname, SymbolKind.FUNCTION,
                                   PathType([decl.name]),
                                   FunctionDecl(False, vname, [], param_specs,
                                                PathType([decl.name]), None))

    def _declare_impl(self, impl: ImplDecl):
        struct_name = impl.for_type[-1]
        for method in impl.methods:
            self.methods[(struct_name, method.name)] = method
            full_name = f"{struct_name}.{method.name}"
            if not self.symtab.lookup(full_name):
                self.symtab.define(full_name, SymbolKind.FUNCTION,
                                   method.return_type, method)

    def _check_let_decl(self, decl: LetDecl):
        # Infer types from all initializer values
        inferred_types = []
        for val in decl.values:
            if val:
                inferred_types.append(self._infer_expr(val))
            else:
                inferred_types.append(None)
        typ = decl.type_
        for i, name in enumerate(decl.names):
            inferred = inferred_types[i] if i < len(inferred_types) else None
            var_type = typ
            if var_type is None:
                if inferred is None:
                    self.errors.append(f"Cannot infer type of global {name}")
                    continue
                var_type = inferred
            else:
                if inferred and not self._compatible(var_type, inferred):
                    self.errors.append(f"Global {name}: declared type {var_type} but initialized with {inferred}")
            # Update the symbol's type
            sym = self.symtab.lookup(name, recursive=False)
            if sym:
                sym.type = var_type
            if i < len(decl.values) and decl.values[i] and isinstance(decl.values[i], UnaryOp) and decl.values[i].op in ('&', '&mut'):
                borrowed_name = self._borrow_var_name(decl.values[i].operand)
                if borrowed_name:
                    self._record_borrow_holder(name, borrowed_name, decl.values[i].op == '&mut')

    def _check_function(self, decl: FunctionDecl):
        previous_function = self.current_function
        self.current_function = decl.name
        self._cur_fn = decl.name
        self.symtab.push_scope()
        self.generic_scopes.append(set(decl.generics))
        self.borrow_state.clear()
        self.borrow_holders.clear()
        self.borrow_scope_stack = [set()]
        for name, typ in decl.params:
            self.symtab.define(name, SymbolKind.PARAM, typ)
        if decl.body:
            previous_return = self.current_return_type
            self.current_return_type = decl.return_type
            inferred = self._infer_expr(decl.body)
            self.current_return_type = previous_return
            if not self._compatible(decl.return_type, inferred):
                # Relaxed check: try to unify unresolved generic params
                if not self._unify_return_type(inferred, decl.return_type):
                    self.errors.append(f"Function {decl.name}: expected return type {decl.return_type}, got {inferred}")
        self.generic_scopes.pop()
        self.symtab.pop_scope()

    # --------------------------------------------------------------
    # _infer_expr (完整版)
    # --------------------------------------------------------------
    def _infer_expr(self, expr: Expr) -> Type:
        result = self._infer_expr_impl(expr)
        try:
            expr._type = result
        except Exception:
            pass
        return result

    def _infer_expr_impl(self, expr: Expr) -> Type:
        if isinstance(expr, Literal):
            if expr.kind == 'none':
                return OptionalType(None)
            kind_map = {'int':BaseType('int'),'dex':BaseType('dex'),'bool':BaseType('bool'),
                       'string':BaseType('string'),'char':BaseType('char'),'unit':BaseType('unit'),
                       'some':BaseType('unit')}
            return kind_map.get(expr.kind, BaseType('unit'))
        elif isinstance(expr, Ident):
            self._check_use(expr.name)
            sym = self.symtab.lookup(expr.name)
            if sym is None:
                self.errors.append(f"Undefined name: {expr.name}")
                return BaseType('never')
            if (sym.kind == SymbolKind.FUNCTION and sym.decl_node is not None
                    and not getattr(sym.decl_node, '_enum_variant', False)):
                declaration = sym.decl_node
                return FunctionType([typ for _name, typ in declaration.params],
                                    declaration.return_type)
            return sym.type if sym.type else BaseType('never')
        elif isinstance(expr, BinaryOp):
            if expr.op == '=':
                left_t = self._infer_expr(expr.left)
                right_t = self._infer_expr(expr.right)
                if (not self._compatible(left_t, right_t)
                        and isinstance(expr.left, Ident)
                        and expr.left.name.startswith('__match_tmp_')
                        and isinstance(left_t, BaseType) and left_t.name == 'int'
                        and not (isinstance(right_t, BaseType) and right_t.name in ('int', 'unit'))):
                    symbol = self.symtab.lookup(expr.left.name)
                    if symbol is not None:
                        symbol.type = right_t
                    return right_t
                if not self._compatible(left_t, right_t):
                    # A desugared match result starts from the first arm's type.
                    # An arm yielding `none` widens that result to optional; the
                    # arms are checked independently, so the temporary is the one
                    # place where the optional domain becomes known.
                    if (isinstance(expr.left, Ident)
                            and expr.left.name.startswith('__match_tmp_')
                            and isinstance(right_t, OptionalType)
                            and not isinstance(left_t, OptionalType)):
                        symbol = self.symtab.lookup(expr.left.name)
                        if symbol is not None:
                            symbol.type = OptionalType(left_t)
                        return OptionalType(left_t)
                    self.errors.append(f"Assignment type mismatch: {left_t} = {right_t} (in {getattr(self, '_cur_fn', '?')})")
                return left_t
            left_t = self._infer_expr(expr.left)
            right_t = self._infer_expr(expr.right)
            left_name = self._type_name(left_t)
            right_name = self._type_name(right_t)
            if expr.op == '??':
                left_type = self._infer_expr(expr.left)
                right_type = self._infer_expr(expr.right)
                if isinstance(left_type, OptionalType):
                    target = left_type.inner
                    if target is None:
                        return right_type
                    if self._compatible(target, right_type):
                        return target
                    return right_type
                return left_type
            if expr.op in ('+','-','*','/','%'):
                # Optional scalars share the value word; arithmetic on a checked
                # optional uses the inner scalar type.
                arithmetic_left = left_t.inner if isinstance(left_t, OptionalType) and left_t.inner is not None else left_t
                arithmetic_right = right_t.inner if isinstance(right_t, OptionalType) and right_t.inner is not None else right_t
                if isinstance(arithmetic_left, BaseType) and arithmetic_left.name == 'word':
                    arithmetic_left = BaseType('int')
                    arithmetic_left_name = 'int'
                else:
                    arithmetic_left_name = self._type_name(arithmetic_left)
                if isinstance(arithmetic_right, BaseType) and arithmetic_right.name == 'word':
                    arithmetic_right = BaseType('int')
                    arithmetic_right_name = 'int'
                else:
                    arithmetic_right_name = self._type_name(arithmetic_right)
                if arithmetic_left_name in ('int','dex') and arithmetic_right_name in ('int','dex'):
                    if arithmetic_left_name == 'dex' or arithmetic_right_name == 'dex':
                        return BaseType('dex')
                    return BaseType('int')
                elif expr.op == '+' and left_name == 'string' and right_name == 'string':
                    return BaseType('string')
                elif self._is_generic_type(left_t) or self._is_generic_type(right_t):
                    # Generic parameters are dynamically represented by the
                    # bootstrap interpreter. Preserve the parameter type here
                    # instead of dereferencing .name on PathType.
                    return left_t if self._is_generic_type(left_t) else right_t
                else:
                    self.errors.append(f"Arithmetic type error between {left_t} and {right_t} (in {getattr(self, '_cur_fn', '?')})")
                    return BaseType('never')
            elif expr.op in ('==','!=','<','>','<=','>='):
                if self._is_never(left_t) or self._is_never(right_t):
                    return BaseType('bool')
                if expr.op in ('==', '!='):
                    if isinstance(left_t, OptionalType) or isinstance(right_t, OptionalType):
                        return BaseType('bool')
                    if (self._type_equal(left_t, right_t)
                            or (isinstance(left_t, BaseType) and left_t.name == 'word')
                            or (isinstance(right_t, BaseType) and right_t.name == 'word')):
                        return BaseType('bool')
                    if self._is_generic_type(left_t) or self._is_generic_type(right_t):
                        return BaseType('bool')
                    self.errors.append(f"Comparison not allowed: {left_t} {expr.op} {right_t} (in {getattr(self, '_cur_fn', '?')})")
                    return BaseType('bool')
                if ((left_name not in ('int','dex','string','char') and not self._is_generic_type(left_t)) or
                    (right_name not in ('int','dex','string','char') and not self._is_generic_type(right_t))):
                    self.errors.append(f"Comparison not allowed: {left_t} {expr.op} {right_t} (in {getattr(self, '_cur_fn', '?')})")
                    return BaseType('bool')
                if left_name == 'dex' or right_name == 'dex':
                    return BaseType('bool')
                return BaseType('bool')
                if ((left_name not in ('int','dex','string') and not self._is_generic_type(left_t)) or
                    (right_name not in ('int','dex','string') and not self._is_generic_type(right_t))):
                    self.errors.append(f"Comparison not allowed: {left_t} {expr.op} {right_t} (in {getattr(self, '_cur_fn', '?')})")
                return BaseType('bool')
            elif expr.op in ('|', '&'):
                if ((left_name == 'int' and right_name == 'int') or
                    (self._is_generic_type(left_t) and self._is_generic_type(right_t))):
                    return BaseType('int')
                self.errors.append(f"Bitwise ops require int")
                return BaseType('never')
            elif expr.op in ('&&','||'):
                if left_name == 'bool' and right_name == 'bool':
                    return BaseType('bool')
                self.errors.append("Logical ops require bool")
                return BaseType('never')
            else:
                self.errors.append(f"Unknown binary operator {expr.op}")
                return BaseType('never')
        elif isinstance(expr, UnaryOp):
            if expr.op in ('&', '&mut'):
                # &/&mut: borrow the variable — don't trigger _check_use on the operand
                self._check_borrow_expr(expr.operand, expr.op == '&mut',
                                        temporary=not self.borrow_binding)
                if isinstance(expr.operand, Ident):
                    var_name = expr.operand.name
                    sym = self.symtab.lookup(var_name)
                    op_type = sym.type if sym else BaseType('never')
                else:
                    op_type = self._infer_expr(expr.operand)
                # Borrowing an existing reference is a reborrow of its target,
                # not a reference-to-reference (`&backend` where backend: &mut T).
                if isinstance(op_type, RefType):
                    op_type = op_type.inner
                return RefType(expr.op == '&mut', op_type)
            operand_type = self._infer_expr(expr.operand)
            if expr.op == '-':
                return operand_type
            if expr.op == '*':
                # Dereference: extract inner type from RefType
                if isinstance(operand_type, RefType):
                    return operand_type.inner
                self.errors.append("Cannot dereference non-reference type")
                return BaseType('never')
            if expr.op == '!':
                if self._type_name(operand_type) != 'bool':
                    self.errors.append("Unary ! requires bool")
                    return BaseType('never')
                return BaseType('bool')
            self.errors.append(f"Unary operator {expr.op} not supported")
            return BaseType('never')
        elif isinstance(expr, Call):
            result = self._infer_call(expr)
            # A temporary `&value` argument ends at the call boundary, not at
            # the end of the enclosing statement; release it before the caller
            # continues to use the original binding.
            self._release_temp_borrows()
            return result
        elif isinstance(expr, EnumConstructor):
            var_name = expr.path[-1]
            qualifier = expr.path[-2] if len(expr.path) >= 2 else None
            if qualifier and qualifier in self.enum_variants:
                payload_types = None
                for variant_name, types in self.enum_variants[qualifier]:
                    if variant_name == var_name:
                        payload_types = list(types)
                        break
                if payload_types is None:
                    self.errors.append(f"Undefined enum constructor {qualifier}::{var_name}")
                    return BaseType('never')
                if len(expr.args) != len(payload_types):
                    self.errors.append(f"Enum constructor {var_name} argument count mismatch")
                    return PathType([qualifier])
                for arg, expected in zip(expr.args, payload_types):
                    arg_type = self._infer_expr(arg)
                    if not self._compatible(expected, arg_type):
                        self.errors.append(f"Enum constructor {qualifier}::{var_name} argument: expected {expected}, got {arg_type} (in {self.current_function})")
                return PathType([qualifier])
            sym = self.symtab.lookup(var_name)
            if sym is None or sym.kind != SymbolKind.FUNCTION:
                self.errors.append(f"Undefined enum constructor {var_name}")
                return BaseType('never')
            func_decl = sym.decl_node
            if len(expr.args) != len(func_decl.params):
                self.errors.append(f"Enum constructor {var_name} argument count mismatch")
                return BaseType('never')
            # Infer generic args if the parent enum has generics
            enum_name = func_decl.return_type.path[-1] if isinstance(func_decl.return_type, PathType) else None
            enum_generics = self.generic_decls.get(enum_name, []) if enum_name else []
            inferred = {}
            for arg, (_, ptype) in zip(expr.args, func_decl.params):
                arg_t = self._infer_expr(arg)
                if enum_generics:
                    sub = self._unify_types(ptype, arg_t, set(enum_generics))
                    if sub is not None:
                        inferred.update(sub)
                        continue
                if not self._compatible(ptype, arg_t):
                    self.errors.append("Enum constructor argument type mismatch")
            if var_name == 'Err' and len(expr.path) == 1:
                # V6 error completion: the error channel carries the payload;
                # the enclosing expression's success type is unrelated.
                return BaseType('error')
            if inferred and enum_name:
                concrete_args = [self._substitute_type(PathType([g]), inferred) for g in enum_generics]
                return GenericApplyType([enum_name], concrete_args)
            return func_decl.return_type
        elif isinstance(expr, FieldAccess):
            if isinstance(expr.object, Ident) and (expr.object.name, expr.field) in self.module_functions:
                return self.module_functions[(expr.object.name, expr.field)].return_type
            if expr.variant and expr.field_index >= 0 and expr.enum_name in self.enum_variants:
                if expr.field == '__variant':
                    return BaseType('string')
                payload_idx = expr.field_index - 1
                for vname, types in self.enum_variants[expr.enum_name]:
                    if vname == expr.variant and 0 <= payload_idx < len(types):
                        return types[payload_idx]
            obj_t = self._infer_expr(expr.object)
            if isinstance(obj_t, ProjectionType):
                if expr.field not in obj_t.fields:
                    self.errors.append(f"Projection field {expr.field} is not selected")
                    return BaseType('never')
                base_name = obj_t.base.path[-1] if isinstance(obj_t.base, (PathType, GenericApplyType)) else None
                if base_name in self.struct_fields:
                    for field_name, field_type in self.struct_fields[base_name]:
                        if field_name == expr.field:
                            return field_type
                return BaseType('never')
            if isinstance(obj_t, TupleType) and expr.field.startswith('_field_'):
                try:
                    idx = int(expr.field[len('_field_'):])
                except ValueError:
                    idx = -1
                if 0 <= idx < len(obj_t.types):
                    return obj_t.types[idx]
            # Unwrap RefType for field access through references
            if isinstance(obj_t, RefType):
                obj_t = obj_t.inner
            name = obj_t.path[-1] if isinstance(obj_t, (PathType, GenericApplyType)) else None
            if name and name in self.struct_fields:
                for fname, ftype in self.struct_fields[name]:
                    if fname == expr.field:
                        # If the object type has concrete generic args, substitute
                        if isinstance(obj_t, GenericApplyType) and name in self.generic_decls:
                            mapping = dict(zip(self.generic_decls[name], obj_t.args))
                            return self._substitute_type(ftype, mapping)
                        return ftype
            if name and name in self.enum_variants:
                if expr.field == '__variant':
                    return BaseType('string')
                if expr.field.startswith('_field_'):
                    return BaseType('int')
            return BaseType('unit')  # 宽松处理
        elif isinstance(expr, Projection):
            object_type = self._infer_expr(expr.object)
            if isinstance(object_type, RefType):
                object_type = object_type.inner
            base_name = object_type.path[-1] if isinstance(object_type, (PathType, GenericApplyType)) else None
            if base_name is None or base_name not in self.struct_fields:
                self.errors.append(f"Projection on non-record type {object_type}")
                return BaseType('never')
            field_types = dict(self.struct_fields[base_name])
            selected = []
            for field_name in expr.fields:
                if field_name not in field_types:
                    self.errors.append(f"Projection field {field_name} not found in {base_name}")
                    return BaseType('never')
                selected.append(field_types[field_name])
            if len(expr.fields) == 1:
                return selected[0]
            return ProjectionType(object_type, list(expr.fields))
        elif isinstance(expr, RelationUpdate):
            base_type = self._infer_expr(expr.base)
            for entry in expr.entries:
                if not (isinstance(entry, tuple) and len(entry) >= 3):
                    continue
                _kind, key, value = entry[0], entry[1], entry[2]
                if not isinstance(key, str) and key is not None:
                    self._infer_expr(key)
                if value is not None:
                    self._infer_expr(value)
            return base_type
        elif isinstance(expr, StructLit):
            struct_name = expr.path[-1]
            if struct_name not in self.struct_fields:
                self.errors.append(f"Undefined struct {struct_name}")
                return BaseType('never')
            generics_list = self.generic_decls.get(struct_name, [])
            generic_names = set(generics_list)
            inferred = {}
            for fname, val in expr.fields:
                matched = [ft for fn, ft in self.struct_fields[struct_name] if fn == fname]
                if not matched:
                    self.errors.append(f"Unknown field {fname}")
                else:
                    val_t = self._infer_expr(val)
                    field_t = matched[0]
                    if generic_names:
                        sub = self._unify_types(field_t, val_t, generic_names)
                        if sub is not None:
                            inferred.update(sub)
                            substituted = self._substitute_type(field_t, {**inferred})
                            if not self._compatible(substituted, val_t):
                                self.errors.append(f"Field type mismatch in {struct_name}.{fname}: expected {field_t}, got {val_t} (in {self.current_function})")
                        else:
                            self.errors.append(f"Field type mismatch in {struct_name}.{fname}: expected {field_t}, got {val_t} (in {self.current_function})")
                    elif not self._compatible(field_t, val_t):
                        self.errors.append(f"Field type mismatch in {struct_name}.{fname}: expected {field_t}, got {val_t} (in {self.current_function})")
            if generics_list and inferred:
                concrete_args = [self._substitute_type(PathType([g]), inferred) for g in generics_list]
                return GenericApplyType(expr.path, concrete_args)
            return PathType(expr.path)
        elif isinstance(expr, TupleLit):
            return TupleType([self._infer_expr(e) for e in expr.elements])
        elif isinstance(expr, ArrayLit):
            if not expr.elements:
                # An empty literal is a sequence with an unknown element type;
                # spreading it must stay valid (`[...empty, x]`).
                return SliceType(None)
            has_spread = False
            first_type = None
            for elem in expr.elements:
                if isinstance(elem, Spread):
                    has_spread = True
                    spread_type = self._infer_expr(elem.expr)
                    if isinstance(spread_type, (ArrayType, SliceType)):
                        elem_type = spread_type.inner
                    else:
                        self.errors.append("Spread operand must be a sequence")
                        elem_type = BaseType('never')
                else:
                    elem_type = self._infer_expr(elem)
                if first_type is None:
                    first_type = elem_type
                elif not self._compatible(first_type, elem_type):
                    if self._compatible(elem_type, first_type):
                        first_type = elem_type
                    else:
                        self.errors.append(f"Array elements must have same type (in {getattr(self, '_cur_fn', None)})")
                        return BaseType('never')
            # The IR allocates a runtime sequence for a literal; the bootstrap
            # pipeline has one dynamic representation. A fixed-array annotation
            # still accepts this value through Array/Slice compatibility.
            return SliceType(first_type)
        elif isinstance(expr, Index):
            arr_t = self._infer_expr(expr.object)
            if isinstance(arr_t, TupleType) and isinstance(expr.index, Literal) and expr.index.kind == 'int':
                position = int(expr.index.value)
                if 0 <= position < len(arr_t.types):
                    return arr_t.types[position]
                self.errors.append("Tuple index out of range")
                return BaseType('never')
            if isinstance(arr_t, ArrayType):
                return arr_t.inner  # return actual element type
            if isinstance(arr_t, SliceType):
                return arr_t.inner
            if hasattr(arr_t, 'name') and arr_t.name == 'array':
                return BaseType('int')
            # A string is a byte buffer. Indexing it reads one byte as an int;
            # the target backend already lowers that to a byte load, so the
            # checker owes the same answer.
            if isinstance(arr_t, BaseType) and arr_t.name == 'string':
                return BaseType('int')
            self.errors.append("Indexing non-array type")
            return BaseType('never')
        elif isinstance(expr, Builtin):
            return self._infer_builtin(expr)
        elif isinstance(expr, Unsafe):
            # 2(a)：bootstrap 侧 `unsafe` 支持。此前自源**零使用**（实测 corec 清单去注释去字符串后
            # `unsafe` 行数 = 0）⇒ 本面从未实现（旧行为：`Unsupported expression` + ir_gen NotImplementedError）。
            # 语义 = 块作用域 + 「危险操作许可区」；本次只把它作为**视图内建的允许区**登记 ⇒ 直通。
            self.unsafe_depth = self.unsafe_depth + 1
            ret = self._infer_expr(expr.block)
            self.unsafe_depth = self.unsafe_depth - 1
            return ret
        elif isinstance(expr, Block):
            self.symtab.push_scope()
            self._push_borrow_scope()
            last_type = BaseType('unit')
            for stmt in expr.stmts:
                last_type = self._infer_stmt(stmt)
            if expr.expr:
                last_type = self._infer_expr(expr.expr)
            self._pop_borrow_scope()
            self.symtab.pop_scope()
            return last_type
        elif isinstance(expr, If):
            if isinstance(expr.cond, ConditionalBinding):
                value_type = self._infer_expr(expr.cond.expr)
                self.symtab.push_scope()
                self._push_borrow_scope()
                self._bind_conditional_pattern(expr.cond.pattern, value_type)
                then_t = self._infer_expr(expr.then_branch)
                self._pop_borrow_scope()
                self.symtab.pop_scope()
                if expr.else_branch:
                    self.symtab.push_scope()
                    self._push_borrow_scope()
                    else_t = self._infer_expr(expr.else_branch)
                    self._pop_borrow_scope()
                    self.symtab.pop_scope()
                    if self._compatible(then_t, else_t):
                        return then_t
                    if self._compatible(else_t, then_t):
                        return else_t
                    self.errors.append(f"If branches have different types: {then_t} vs {else_t}")
                    return BaseType('never')
                return BaseType('unit')
            cond_t = self._infer_expr(expr.cond)
            if self._type_name(cond_t) != 'bool':
                self.errors.append("If condition must be bool")
            self.symtab.push_scope()
            self._push_borrow_scope()
            then_t = self._infer_expr(expr.then_branch)
            self._pop_borrow_scope()
            self.symtab.pop_scope()
            if expr.else_branch:
                self.symtab.push_scope()
                self._push_borrow_scope()
                else_t = self._infer_expr(expr.else_branch)
                self._pop_borrow_scope()
                self.symtab.pop_scope()
                if self._compatible(then_t, else_t):
                    return then_t
                if self._compatible(else_t, then_t):
                    return else_t
                self.errors.append(f"If branches have different types: {then_t} vs {else_t}")
                return BaseType('never')
            return BaseType('unit')
        elif isinstance(expr, RangeExpr):
            start_t = self._infer_expr(expr.start)
            end_t = self._infer_expr(expr.end)
            if not self._compatible(BaseType('int'), start_t):
                self.errors.append("Range start must be int")
            if not self._compatible(BaseType('int'), end_t):
                self.errors.append("Range end must be int")
            return BaseType('range')
        elif isinstance(expr, Loop):
            self._infer_expr(expr.block)
            return BaseType('unit')
        elif isinstance(expr, For):
            iter_t = self._infer_expr(expr.iter)
            self._push_borrow_scope()
            if self.symtab.lookup(expr.var, recursive=False) is None:
                if isinstance(iter_t, (ArrayType, SliceType)):
                    self.symtab.define(expr.var, SymbolKind.LOCAL, iter_t.inner)
                elif isinstance(iter_t, BaseType) and iter_t.name == 'string':
                    self.symtab.define(expr.var, SymbolKind.LOCAL, BaseType('string'))
                else:
                    self.symtab.define(expr.var, SymbolKind.LOCAL, BaseType('int'))
            body_t = self._infer_expr(expr.block)
            self._pop_borrow_scope()
            return body_t if body_t else BaseType('unit')
        elif isinstance(expr, Match):
            match_t = self._infer_expr(expr.expr)
            if not isinstance(match_t, PathType):
                self.errors.append("Match expression must be enum type")
                return BaseType('never')
            enum_name = match_t.path[-1]
            variants = self.enum_variants.get(enum_name, [])
            arm_types = []
            for arm in expr.arms:
                self.symtab.push_scope()
                self._bind_match_pattern(arm.pattern, variants)
                arm_t = self._infer_expr(arm.body)
                arm_types.append(arm_t)
                self.symtab.pop_scope()
            if arm_types:
                first = arm_types[0]
                for t in arm_types[1:]:
                    if not self._compat(first, t):
                        self.errors.append("Match arms have different types")
                        return BaseType('never')
                return first
            return BaseType('unit')
        elif isinstance(expr, SafeIndex):
            object_type = self._infer_expr(expr.object)
            optional = isinstance(object_type, OptionalType)
            core = object_type.inner if optional else object_type
            index_type = self._infer_expr(expr.index)
            if not self._compatible(BaseType('int'), index_type):
                self.errors.append("Safe index requires an int index")
            if isinstance(core, (ArrayType, SliceType)):
                return OptionalType(core.inner if core.inner is not None else BaseType('unit'))
            self.errors.append(f"Safe indexing non-array type {object_type}")
            return OptionalType(BaseType('never'))
        elif isinstance(expr, SafeFieldAccess):
            object_type = self._infer_expr(expr.object)
            optional = isinstance(object_type, OptionalType)
            core = object_type.inner if optional else object_type
            if isinstance(core, RefType):
                core = core.inner
            base_name = core.path[-1] if isinstance(core, (PathType, GenericApplyType)) else None
            if base_name in self.struct_fields:
                for field_name, field_type in self.struct_fields[base_name]:
                    if field_name == expr.field:
                        return OptionalType(field_type)
            self.errors.append(f"Safe field {expr.field} not found on {core}")
            return OptionalType(BaseType('never'))
        elif isinstance(expr, SliceFrom):
            source = self._infer_expr(expr.value)
            self._infer_expr(expr.start)
            if isinstance(source, (ArrayType, SliceType)):
                return SliceType(source.inner)
            return SliceType(None)
        elif isinstance(expr, SeqLength):
            self._infer_expr(expr.value)
            return BaseType('int')
        elif isinstance(expr, OptionalUnwrap):
            inner_type = self._infer_expr(expr.inner)
            if isinstance(inner_type, OptionalType):
                return inner_type.inner if inner_type.inner is not None else BaseType('unit')
            return inner_type
        elif isinstance(expr, CatchExpr):
            inner_type = self._infer_expr(expr.inner)
            for arm in expr.arms:
                self.symtab.push_scope()
                self._bind_catch_pattern(arm.pattern)
                self._infer_expr(arm.body)
                self.symtab.pop_scope()
            return inner_type
        elif isinstance(expr, ReturnStmt):
            # v4 裁定：发散出口 ⇒ never（值仍须推断，否则返回值内的诊断整段消失）
            if expr.value:
                value_type = self._infer_expr(expr.value)
                if (self.current_return_type is not None
                        and not self._compatible(self.current_return_type, value_type)):
                    self.errors.append(f"Return type mismatch: expected {self.current_return_type}, got {value_type}")
            return BaseType('never')
        elif isinstance(expr, ExprStmt):
            inner_type = self._infer_expr(expr.expr)
            # A discarded expression only shapes the block when it diverges
            # (e.g. a desugared conditional-binding If whose arms return).
            if self._is_never(inner_type):
                return inner_type
            return BaseType('unit')
        elif isinstance(expr, LetStmt):
            inferred_types = []
            previous_binding = self.borrow_binding
            for index, val in enumerate(expr.values):
                if val:
                    self.borrow_binding = (isinstance(val, UnaryOp)
                                           and val.op in ('&', '&mut'))
                    inferred_types.append(self._infer_expr(val))
                else:
                    inferred_types.append(None)
            self.borrow_binding = previous_binding
            typ = expr.type_
            for i, name in enumerate(expr.names):
                inferred = inferred_types[i] if i < len(inferred_types) else None
                var_type = typ
                if var_type is None:
                    if inferred is None:
                        self.errors.append(f"Cannot infer type of variable {name} (in {self.current_function})")
                        continue
                    var_type = inferred
                else:
                    empty_declared = (i < len(expr.values) and expr.values[i] is not None
                                      and isinstance(expr.values[i], ArrayLit)
                                      and not expr.values[i].elements
                                      and isinstance(var_type, (SliceType, ArrayType)))
                    if inferred and not self._compatible(var_type, inferred) and not empty_declared:
                        self.errors.append(f"Variable {name}: declared type {var_type} but initialized with {inferred}")
                if self.symtab.lookup(name, recursive=False) is None:
                    self.symtab.define(name, SymbolKind.LOCAL, var_type)
                # If the value is a borrow (&x or &mut x), record the holder
                if i < len(expr.values) and expr.values[i] and isinstance(expr.values[i], UnaryOp) and expr.values[i].op in ('&', '&mut'):
                    borrowed_name = self._borrow_var_name(expr.values[i].operand)
                    if borrowed_name:
                        self._record_borrow_holder(name, borrowed_name, expr.values[i].op == '&mut')
            return BaseType('unit')
        elif isinstance(expr, BreakStmt) or isinstance(expr, ContinueStmt):
            return BaseType('never')   # v4 裁定：发散出口 ⇒ never（原 unit）
        elif isinstance(expr, Go):
            self._infer_expr(expr.expr)
            return BaseType('unit')
        elif isinstance(expr, Flow):
            self._infer_expr(expr.block)
            return BaseType('unit')
        elif isinstance(expr, Yield):
            self._infer_expr(expr.expr)
            return BaseType('unit')
        elif isinstance(expr, Await):
            return self._infer_expr(expr.expr)
        else:
            self.errors.append(f"Unsupported expression: {type(expr)}")
            return BaseType('never')

    # --------------------------------------------------------------
    # _infer_call (方法体必须存在)
    # --------------------------------------------------------------
    def _normalize_named_args(self, call: Call):
        if not any(isinstance(arg, NamedArg) for arg in call.args):
            return
        param_names = None
        declaration = None
        if isinstance(call.func, Ident):
            symbol = self.symtab.lookup(call.func.name)
            if symbol is not None and symbol.kind == SymbolKind.FUNCTION and symbol.decl_node is not None:
                declaration = symbol.decl_node
                param_names = [name for name, _typ in declaration.params]
        elif isinstance(call.func, FieldAccess):
            if isinstance(call.func.object, Ident):
                module_fn = self.module_functions.get((call.func.object.name, call.func.field))
                if module_fn is not None:
                    declaration = module_fn
                    param_names = [name for name, _typ in module_fn.params]
            if param_names is None:
                obj_t = self._infer_expr(call.func.object)
                if isinstance(obj_t, RefType):
                    obj_t = obj_t.inner
                struct_name = obj_t.path[-1] if isinstance(obj_t, (PathType, GenericApplyType)) else None
                method = self.methods.get((struct_name, call.func.field)) if struct_name else None
                if method is not None:
                    declaration = method
                    param_names = [name for name, _typ in method.params[1:]]
        if not param_names:
            self.errors.append("Named arguments require a known function declaration")
            return
        ordered = [None] * len(param_names)
        position = 0
        for arg in call.args:
            if isinstance(arg, NamedArg):
                if arg.label not in param_names:
                    self.errors.append(f"Unknown named argument {arg.label}")
                    continue
                ordered[param_names.index(arg.label)] = arg.value
            else:
                while position < len(ordered) and ordered[position] is not None:
                    position += 1
                if position < len(ordered):
                    ordered[position] = arg
                    position += 1
        defaults = getattr(declaration, 'param_defaults', None) if declaration is not None else None
        for index, item in enumerate(ordered):
            if item is None and defaults and index < len(defaults) and defaults[index] is not None:
                ordered[index] = defaults[index]
        if any(item is None for item in ordered):
            self.errors.append("Missing argument in named call")
        call.args = [item for item in ordered if item is not None]

    def _infer_call(self, call: Call) -> Type:
        self._normalize_named_args(call)
        if not isinstance(call.func, (Ident, PathType, FieldAccess)):
            callee_type = self._infer_expr(call.func)
            if isinstance(callee_type, FunctionType):
                if len(call.args) != len(callee_type.params):
                    self.errors.append("Function value argument count mismatch")
                else:
                    for arg, expected in zip(call.args, callee_type.params):
                        if not self._compatible(expected, self._infer_expr(arg)):
                            self.errors.append("Function value argument type mismatch")
                return callee_type.ret
            self.errors.append("Call target is not a function")
            return BaseType('never')
        # Handle runtime functions (defined in rt.s, no decl node)
        rt_funcs = {'alloc', 'get_arg', 'syscall3', 'syscall4', 'syscall6', 'fiber_init', 'fiber_switch', 'sched_call_0', 'sched_call_1', 'sched_call_2', 'sched_call_3', 'sched_call_4',
                    'strlen', 'core_arr_concat2', 'sequenceCount',
                    'g_set_curg', 'g_get_curg', 'm_start_workers',
                    'rt_m_idx', 'rt_set_m_idx', 'rt_sigreturn_stub', 'rt_current_arena', 'rt_set_current_arena',
                    'rt_arena_suspend', 'rt_set_arena_suspend',
                    'rt_atomic_load', 'rt_atomic_store', 'rt_atomic_xchg',
                    'rt_atomic_cas', 'rt_atomic_fetch_add', 'rt_sp'}
        if isinstance(call.func, Ident) and call.func.name in rt_funcs:
            sym = self.symtab.lookup(call.func.name)
            if sym and sym.type:
                return sym.type
            return BaseType('int')
        if isinstance(call.func, Ident):
            callee_symbol = self.symtab.lookup(call.func.name)
            if (callee_symbol is not None and callee_symbol.kind != SymbolKind.FUNCTION
                    and isinstance(callee_symbol.type, FunctionType)):
                signature = callee_symbol.type
                if len(call.args) != len(signature.params):
                    self.errors.append(f"Function value {call.func.name} argument count mismatch")
                else:
                    for arg, expected in zip(call.args, signature.params):
                        if not self._compatible(expected, self._infer_expr(arg)):
                            self.errors.append(f"Function value {call.func.name} argument type mismatch")
                return signature.ret
        # Track which function we're checking (set by _check_function)
        self._current_checking_func = getattr(self, '_current_checking_func', '?')
        if isinstance(call.func, FieldAccess):
            if isinstance(call.func.object, Ident):
                module_fn = self.module_functions.get((call.func.object.name, call.func.field))
                if module_fn is not None:
                    if len(call.args) != len(module_fn.params):
                        self.errors.append(f"Module function {call.func.field} argument count mismatch")
                    else:
                        for arg, (_, pt) in zip(call.args, module_fn.params):
                            if not self._compatible(pt, self._infer_expr(arg)):
                                self.errors.append("Module function argument type mismatch")
                    return module_fn.return_type
            obj_t = self._infer_expr(call.func.object)
            if isinstance(obj_t, RefType):
                obj_t = obj_t.inner
            struct_name = obj_t.path[-1] if isinstance(obj_t, (PathType, GenericApplyType)) else None
            if struct_name in self.struct_fields:
                for field_name, field_type in self.struct_fields[struct_name]:
                    if field_name == call.func.field and isinstance(field_type, FunctionType):
                        if len(call.args) != len(field_type.params):
                            self.errors.append("Function value argument count mismatch")
                        else:
                            for arg, expected in zip(call.args, field_type.params):
                                if not self._compatible(expected, self._infer_expr(arg)):
                                    self.errors.append("Function value argument type mismatch")
                        return field_type.ret
            if struct_name:
                method = self.methods.get((struct_name, call.func.field))
                if method is None:
                    self.errors.append(f"Method {call.func.field} not found for type {struct_name}")
                    return BaseType('never')
                params = method.params[1:]  # skip self
                method_defaults = getattr(method, 'param_defaults', None) or []
                required = len(params)
                while (required > 0 and len(method_defaults) >= required + 1
                       and method_defaults[required] is not None):
                    required -= 1
                if len(call.args) < required or len(call.args) > len(params):
                    self.errors.append(f"Method {call.func.field} argument count mismatch")
                else:
                    for arg, (_, pt) in zip(call.args, params):
                        arg_t = self._infer_expr(arg)
                        if not self._compatible(pt, arg_t):
                            self.errors.append("Method argument type mismatch")
                return method.return_type
            else:
                self.errors.append("Method call on non-struct type")
                return BaseType('never')
        else:
            func_name = None
            if isinstance(call.func, Ident):
                func_name = call.func.name
            elif isinstance(call.func, PathType):
                func_name = '::'.join(call.func.path)
            if func_name is None:
                self.errors.append("Invalid function call")
                return BaseType('never')
            func_sym = self.symtab.lookup(func_name)
            if func_sym is None or func_sym.kind != SymbolKind.FUNCTION:
                self.errors.append(f"Undefined function {func_name}")
                return BaseType('never')
            func_decl = func_sym.decl_node
            # Pre-declared without full definition — return known type
            if func_decl is None:
                return func_sym.type if func_sym.type else BaseType('int')
            # Generic function: infer type args from arguments
            if func_decl.generics:
                generic_names = set(func_decl.generics)
                inferred = {}
                if len(call.args) == len(func_decl.params):
                    for arg, (_, pt) in zip(call.args, func_decl.params):
                        arg_t = self._infer_expr(arg)
                        sub = self._unify_types(pt, arg_t, generic_names)
                        if sub is not None:
                            inferred.update(sub)
                        elif not self._compatible(pt, arg_t):
                            self.errors.append("Function argument type mismatch")
                if inferred:
                    return self._substitute_type(func_decl.return_type, inferred)
                # Fall through if inference failed
            defaults = getattr(func_decl, 'param_defaults', None) or []
            required = len(func_decl.params)
            while required > 0 and len(defaults) >= required and defaults[required - 1] is not None:
                required -= 1
            if len(call.args) < required or len(call.args) > len(func_decl.params):
                self.errors.append(f"Function {func_name} argument count mismatch")
            else:
                for i, (arg, (_, pt)) in enumerate(zip(call.args, func_decl.params)):
                    arg_t = self._infer_expr(arg)
                    if not self._compatible(pt, arg_t):
                        cur_fn = getattr(self, '_cur_fn', '?')
                        self.errors.append(f"Function {func_name} arg{i+1}: expected {pt}, got {arg_t} (in {cur_fn})")
                        break
            return func_decl.return_type

    def _bind_match_pattern(self, pattern, variants):
        if isinstance(pattern, Wildcard):
            pass
        elif isinstance(pattern, IdentPattern):
            self.symtab.define(pattern.name, SymbolKind.LOCAL, None)
        elif isinstance(pattern, EnumPattern):
            vname = pattern.path[-1]
            vtypes = None
            for vn, vts in variants:
                if vn == vname:
                    vtypes = vts
                    break
            if vtypes is None:
                self.errors.append(f"Unknown variant {vname} in match pattern")
                return
            if pattern.args:
                for subpat, vt in zip(pattern.args, vtypes):
                    if isinstance(subpat, IdentPattern):
                        self.symtab.define(subpat.name, SymbolKind.LOCAL, vt)
                    elif isinstance(subpat, Wildcard):
                        pass
        elif isinstance(pattern, LiteralPattern):
            pass
        elif isinstance(pattern, TuplePattern):
            for sub in pattern.patterns:
                self._bind_match_pattern(sub, [])

    def _infer_stmt(self, stmt: Stmt) -> Type:
        result = self._infer_expr(stmt)
        self._release_temp_borrows()
        return result

    def _unify_return_type(self, inferred: Type, declared: Type) -> bool:
        """Relaxed check: allow inferred types with unresolved generic params to match declared."""
        if isinstance(inferred, GenericApplyType) and isinstance(declared, GenericApplyType):
            if inferred.path != declared.path or len(inferred.args) != len(declared.args):
                return False
            for a, b in zip(inferred.args, declared.args):
                if isinstance(a, PathType) and len(a.path) == 1 and a.path[0][0].isupper():
                    continue  # unresolved generic param — accept
                if not self._type_equal(a, b):
                    return False
            return True
        return False

    def _unify_types(self, pattern: Type, concrete: Type, generic_names: set) -> dict:
        """Match a pattern (possibly containing generic params) against a concrete type.
        Returns dict {param_name: concrete_type} or {} if no generic params, or None on mismatch."""
        if isinstance(pattern, PathType) and pattern.path[-1] in generic_names:
            return {pattern.path[-1]: concrete}
        if isinstance(pattern, (ArrayType, SliceType)) and isinstance(concrete, (ArrayType, SliceType)):
            return self._unify_types(pattern.inner, concrete.inner, generic_names)
        if isinstance(pattern, GenericApplyType) and isinstance(concrete, GenericApplyType):
            if pattern.path != concrete.path or len(pattern.args) != len(concrete.args):
                return None
            result = {}
            for p, c in zip(pattern.args, concrete.args):
                sub = self._unify_types(p, c, generic_names)
                if sub is None:
                    return None
                result.update(sub)
            return result
        if type(pattern) != type(concrete):
            return None
        if self._type_equal(pattern, concrete):
            return {}
        return None

    def _substitute_type(self, typ: Type, mapping: dict) -> Type:
        """Replace generic type params with concrete types using mapping dict."""
        if isinstance(typ, PathType):
            name = typ.path[-1]
            if name in mapping:
                return mapping[name]
            return typ
        if isinstance(typ, GenericApplyType):
            args = [self._substitute_type(a, mapping) for a in typ.args]
            return GenericApplyType(typ.path, args)
        if isinstance(typ, TupleType):
            return TupleType([self._substitute_type(t, mapping) for t in typ.types])
        if isinstance(typ, (ArrayType, SliceType)):
            return type(typ)(self._substitute_type(typ.inner, mapping)) if isinstance(typ, SliceType) else ArrayType(self._substitute_type(typ.inner, mapping), typ.size)
        if isinstance(typ, OptionalType):
            return OptionalType(self._substitute_type(typ.inner, mapping) if typ.inner is not None else None)
        if isinstance(typ, RefType):
            return RefType(typ.mutable, self._substitute_type(typ.inner, mapping))
        return typ

    def _is_never(self, t) -> bool:
        return isinstance(t, BaseType) and t.name == 'never'

    def _compat(self, t1, t2) -> bool:
        """分支合一/返回位相容判定（v4 裁定 2026-10-11）：
        两侧类型相同 **或** 任一侧为 `never` ⇒ 相容（`never` 作子类型）。
        依据 = docs/developer/syntax.md §3.1：`never`（发散类型）是基本类型，
        且以发散语句（return/break/continue）收尾的路径其类型即 `never`。
        """
        if self._is_never(t1) or self._is_never(t2):
            return True
        return self._type_equal(t1, t2)

    def _compatible(self, expected, actual) -> bool:
        """Assignment compatibility: expected may be optional/sequence-shaped
        while actual is the inner value or a concrete sequence."""
        if self._is_never(expected) or self._is_never(actual):
            return True
        if isinstance(expected, BaseType) and expected.name == 'dyn':
            return True
        # `alloc` yields a raw machine word; the bootstrap IR has no typed
        # allocation, so a word may flow into any word-shaped slot.
        if ((isinstance(expected, BaseType) and expected.name == 'word')
                or (isinstance(actual, BaseType) and actual.name == 'word')):
            return True
        if isinstance(expected, RefType) and isinstance(actual, RefType):
            # `&mut T` coerces to `&T`; both point at the same inner value.
            return self._compatible(expected.inner, actual.inner)
        if isinstance(expected, OptionalType):
            if isinstance(actual, OptionalType):
                if expected.inner is None or actual.inner is None:
                    return True
                return self._compatible(expected.inner, actual.inner)
            return self._compatible(expected.inner, actual)
        if isinstance(expected, (ArrayType, SliceType)) and isinstance(actual, (ArrayType, SliceType)):
            if expected.inner is None or actual.inner is None:
                return True
            return self._compatible(expected.inner, actual.inner)
        # Named record aliases are structural: `type A = <x: int>` and
        # `type B = <x: int>` name the same relation shape, unlike Enum names.
        # An anonymous relation literal lowered to a synthetic record name may
        # therefore arrive as a different PathType with the same field shape.
        if isinstance(expected, PathType) and isinstance(actual, PathType):
            if expected.path != actual.path and self._record_shape_compatible(expected, actual, set()):
                return True
        return self._type_equal(expected, actual)

    def _record_shape_compatible(self, left: PathType, right: PathType, seen: set) -> bool:
        lname = left.path[-1] if left.path else None
        rname = right.path[-1] if right.path else None
        if not lname or not rname:
            return False
        if lname not in self.struct_fields or rname not in self.struct_fields:
            return False
        key = (lname, rname)
        if key in seen:
            return True
        seen.add(key)
        lfields = self.struct_fields[lname]
        rfields = self.struct_fields[rname]
        if len(lfields) != len(rfields):
            return False
        for (lf, lt), (rf, rt) in zip(lfields, rfields):
            if lf != rf:
                return False
            if not self._compatible(lt, rt):
                return False
        return True

    def _bind_conditional_pattern(self, pattern, value_type):
        if isinstance(pattern, IdentPattern):
            target = value_type
            if isinstance(target, OptionalType) and target.inner is not None:
                target = target.inner
            self.symtab.define(pattern.name, SymbolKind.LOCAL, target)
            return
        if isinstance(pattern, Wildcard):
            return
        if isinstance(pattern, EnumPattern):
            for sub in pattern.args or []:
                self._bind_conditional_pattern(sub, BaseType('error'))
            return
        if isinstance(pattern, StructPattern):
            for _name, sub in pattern.fields:
                self._bind_conditional_pattern(sub, BaseType('error'))
            return
        if isinstance(pattern, TuplePattern):
            for sub in pattern.patterns:
                self._bind_conditional_pattern(sub, BaseType('error'))

    def _bind_catch_pattern(self, pattern):
        """Bind names introduced by a catch arm; the error payload is dynamically
        typed (`error`), while its nested fields are bound recursively."""
        if pattern is None:
            return
        if isinstance(pattern, IdentPattern):
            self.symtab.define(pattern.name, SymbolKind.LOCAL, BaseType('error'))
            return
        if isinstance(pattern, EnumPattern):
            for sub in pattern.args or []:
                self._bind_catch_pattern(sub)
            return
        if isinstance(pattern, StructPattern):
            for _name, sub in pattern.fields:
                self._bind_catch_pattern(sub)
            return
        if isinstance(pattern, TuplePattern):
            for sub in pattern.patterns:
                self._bind_catch_pattern(sub)

    def _type_equal(self, t1, t2) -> bool:
        if t1 is None or t2 is None:
            return True
        # One runtime sequence representation: [T] and [T; N] differ only in
        # static length; an empty literal carries an unknown element type.
        if isinstance(t1, (ArrayType, SliceType)) and isinstance(t2, (ArrayType, SliceType)):
            if t1.inner is None or t2.inner is None:
                return True
            return self._type_equal(t1.inner, t2.inner)
        if isinstance(t2, BaseType) and t2.name == 'error':
            return True
        if isinstance(t1, OptionalType) and isinstance(t2, OptionalType):
            if t1.inner is None or t2.inner is None:
                return True
            return self._type_equal(t1.inner, t2.inner)
        if type(t1) != type(t2):
            return False
        if isinstance(t1, FunctionType):
            if len(t1.params) != len(t2.params):
                return False
            return (all(self._type_equal(a, b) for a, b in zip(t1.params, t2.params))
                    and self._type_equal(t1.ret, t2.ret))
        if isinstance(t1, BaseType):
            return t1.name == t2.name
        if isinstance(t1, PathType):
            return t1.path == t2.path
        if isinstance(t1, GenericApplyType):
            if t1.path != t2.path:
                return False
            if len(t1.args) != len(t2.args):
                return False
            return all(self._type_equal(a1, a2) for a1, a2 in zip(t1.args, t2.args))
        return str(t1) == str(t2)
