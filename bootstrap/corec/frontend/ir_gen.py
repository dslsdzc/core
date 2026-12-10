from corec.syntax.ast import *
from corec.ir.coreir import *
from corec.ir.base import VarKind
from corec.ir.symbol_table import SymbolTable, SymbolKind


def _ast_uses_error_channel(node) -> bool:
    """Prescan: does the AST contain V6 error completion (`Err` / `catch`)?

    The channel is two ordinary IR globals; enabling it only when the source
    uses these forms keeps every unrelated program byte-identical.
    """
    from dataclasses import fields, is_dataclass
    stack = [node]
    while stack:
        n = stack.pop()
        if isinstance(n, CatchExpr):
            return True
        if isinstance(n, EnumConstructor) and n.path and n.path[-1] == 'Err':
            return True
        if isinstance(n, (list, tuple)):
            stack.extend(n)
        elif is_dataclass(n) and not isinstance(n, type):
            for f in fields(n):
                stack.append(getattr(n, f.name))
    return False

class IRGen:
    def __init__(self, symtab=None, bigint_mode: bool = False):
        self.temp_counter = 0
        self.bigint_mode = bigint_mode
        self.mod = Module("main")
        self.current_func = None
        self.current_block = None
        self.symtab = symtab if symtab else SymbolTable()
        self.loop_stack = []
        self.local_vars = {}
        self.struct_fields = {}
        self.enum_variants = {}
        self.optional_sentinel = None
        self.module_functions = {}
        self.block_counter = 0
        self.current_impl_type = None
        self.impl_method_names = set()
        self.continue_stack = []
        # V6 error completion channel (Err / catch / propagation).
        self.err_on = False
        self.err_flag = None
        self.err_value = None
        self.err_suppress = 0
        self.err_check_temps = None

    def new_temp(self, name="t"):
        self.temp_counter += 1
        return IRVar(f"{name}{self.temp_counter}", VarKind.TEMP)

    def new_temp_var(self, kind, typ):
        var = self.new_temp()
        var.kind = kind
        var.type = typ
        return var

    def new_block(self, name="block"):
        self.block_counter += 1
        return BasicBlock(f"{name}_{self.block_counter}")

    def add_instr(self, instr): self.current_block.instrs.append(instr)

    # ── V6 错误补全通道（Err / catch）────────────────────────────────────
    def _err_channel(self):
        """Two ordinary globals: flag + raw payload (8 bytes, any handle)."""
        if self.err_flag is None:
            self.err_flag = IRVar('_g_v6_err_flag', VarKind.GLOBAL, BaseType('int'))
            self.err_value = IRVar('_g_v6_err_value', VarKind.GLOBAL, BaseType('int'))
            self.mod.globals.append(self.err_flag)
            self.mod.globals.append(self.err_value)
        return self.err_flag, self.err_value

    def _emit_err_propagation(self):
        """If the error channel is set, leave the current function immediately.

        `Err`/`catch` are V6 error completion: an unhandled error propagates at
        the next call/statement edge. The normal return value is a dummy zero
        (main exits non-zero) and the channel stays set for the caller.
        """
        if not self.err_on or self.err_suppress != 0:
            return
        if self.current_block.terminated():
            return
        flag, _ = self._err_channel()
        if self.err_check_temps is None:
            # One slot set per function: a fresh set per call/statement bloated
            # large-function stack frames past the process stack limit.
            fv = self.new_temp()
            zero = self.new_temp()
            ne = self.new_temp()
            rv = self.new_temp()
            fv.type = BaseType('int')
            zero.type = BaseType('int')
            ne.type = BaseType('bool')
            rv.type = BaseType('int')
            self.err_check_temps = (fv, zero, ne, rv)
        fv, zero, ne, rv = self.err_check_temps
        self.add_instr(LoadInstr(flag, fv))
        self.add_instr(ConstInstr(0, 'int', zero))
        self.add_instr(BinaryInstr('!=', fv, zero, ne))
        ret_blk = self.new_block("err_ret")
        cont_blk = self.new_block("err_cont")
        self.add_instr(BranchInstr(ne, ret_blk.name, cont_blk.name))
        self.current_func.blocks.append(ret_blk)
        self.current_block = ret_blk
        self.add_instr(ConstInstr(1 if self.current_func.name == 'main' else 0,
                                  'int', rv))
        self.add_instr(ReturnInstr(rv))
        self.current_func.blocks.append(cont_blk)
        self.current_block = cont_blk

    def _pattern_cond_ir(self, pattern, value_var):
        """Materialize a pattern test against an IR value; returns a bool var."""
        def const_bool(b):
            v = self.new_temp()
            v.type = BaseType('bool')
            self.add_instr(ConstInstr(1 if b else 0, 'bool', v))
            return v

        if pattern is None or isinstance(pattern, (Wildcard, IdentPattern)):
            return const_bool(True)
        if isinstance(pattern, NonePattern):
            zero = self.new_temp()
            self.add_instr(ConstInstr(0, 'int', zero))
            cond = self.new_temp()
            cond.type = BaseType('bool')
            self.add_instr(BinaryInstr('==', value_var, zero, cond))
            return cond
        if isinstance(pattern, LiteralPattern):
            lit = pattern.lit
            if lit.kind in ('int', 'bool', 'char'):
                want = self.new_temp()
                self.add_instr(ConstInstr(lit.value, 'int', want))
                cond = self.new_temp()
                cond.type = BaseType('bool')
                self.add_instr(BinaryInstr('==', value_var, want, cond))
                return cond
            if lit.kind == 'string':
                want = self.new_temp()
                want.type = BaseType('string')
                self.add_instr(ConstInstr(lit.value, 'string', want))
                cond = self.new_temp()
                cond.type = BaseType('bool')
                self.add_instr(BinaryInstr('==', value_var, want, cond))
                return cond
            return const_bool(False)
        if isinstance(pattern, StructPattern):
            cond = const_bool(True)
            for idx, (field_name, sub) in enumerate(pattern.fields):
                payload = self.new_temp()
                self.add_instr(LoadFieldInstr(value_var, field_name, payload,
                                              field_index=idx + 1))
                sub_cond = self._pattern_cond_ir(sub, payload)
                both = self.new_temp()
                both.type = BaseType('bool')
                self.add_instr(BinaryInstr('&&', cond, sub_cond, both))
                cond = both
            return cond
        if isinstance(pattern, TuplePattern):
            cond = const_bool(True)
            for idx, sub in enumerate(pattern.patterns):
                payload = self.new_temp()
                self.add_instr(LoadFieldInstr(value_var, f'_field_{idx}', payload,
                                              field_index=idx + 1))
                sub_cond = self._pattern_cond_ir(sub, payload)
                both = self.new_temp()
                both.type = BaseType('bool')
                self.add_instr(BinaryInstr('&&', cond, sub_cond, both))
                cond = both
            return cond
        if isinstance(pattern, EnumPattern):
            variant = pattern.path[-1]
            tag = self.new_temp()
            tag.type = BaseType('string')
            self.add_instr(LoadFieldInstr(value_var, '__variant', tag, field_index=0))
            want = self.new_temp()
            want.type = BaseType('string')
            self.add_instr(ConstInstr(variant, 'string', want))
            cond = self.new_temp()
            cond.type = BaseType('bool')
            # Raw pointer identity: variant tags and literals come from the same
            # per-module string intern table, so equal variant names share a
            # label. A user-level `streq` call here would run with the error
            # channel still set (catch dispatch happens before the match) and
            # the callee's propagation edge would abort it.
            self.add_instr(BinaryInstr('raw_eq', tag, want, cond))
            for idx, sub in enumerate(pattern.args or []):
                if isinstance(sub, (Wildcard, IdentPattern)):
                    continue
                payload = self.new_temp()
                self.add_instr(LoadFieldInstr(value_var, f'_field_{idx}', payload,
                                              field_index=idx + 1))
                sub_cond = self._pattern_cond_ir(sub, payload)
                both = self.new_temp()
                both.type = BaseType('bool')
                self.add_instr(BinaryInstr('&&', cond, sub_cond, both))
                cond = both
            return cond
        return const_bool(False)

    def _bind_pattern_ir(self, pattern, value_var):
        if isinstance(pattern, IdentPattern):
            self.local_vars[pattern.name] = value_var
            return
        if isinstance(pattern, EnumPattern):
            for idx, sub in enumerate(pattern.args or []):
                payload = self.new_temp()
                self.add_instr(LoadFieldInstr(value_var, f'_field_{idx}', payload,
                                              field_index=idx + 1))
                self._bind_pattern_ir(sub, payload)
        if isinstance(pattern, StructPattern):
            for idx, (field_name, sub) in enumerate(pattern.fields):
                payload = self.new_temp()
                self.add_instr(LoadFieldInstr(value_var, field_name, payload,
                                              field_index=idx + 1))
                self._bind_pattern_ir(sub, payload)
        if isinstance(pattern, TuplePattern):
            for idx, sub in enumerate(pattern.patterns):
                payload = self.new_temp()
                self.add_instr(LoadFieldInstr(value_var, f'_field_{idx}', payload,
                                              field_index=idx + 1))
                self._bind_pattern_ir(sub, payload)

    def _gen_err_set(self, payload_var, enum_owner=None):
        flag, value = self._err_channel()
        one = self.new_temp()
        self.add_instr(ConstInstr(1, 'int', one))
        self.add_instr(StoreInstr(flag, one))
        # Payload carries its originating enum name alongside the value; this
        # keeps error completion from inventing another Core global.
        wrapper = self.new_temp()
        self.add_instr(AllocStructInstr('v6ErrPayload', wrapper, field_count=2))
        owner = self.new_temp()
        owner.type = BaseType('string')
        self.add_instr(ConstInstr(enum_owner or '', 'string', owner))
        self.add_instr(StoreFieldInstr(wrapper, '__enum', owner, field_index=0))
        payload = payload_var if payload_var is not None else self._zero_value()
        self.add_instr(StoreFieldInstr(wrapper, '__value', payload, field_index=1))
        self.add_instr(StoreInstr(value, wrapper))

    def _gen_err_clear(self):
        flag, _ = self._err_channel()
        zero = self.new_temp()
        self.add_instr(ConstInstr(0, 'int', zero))
        self.add_instr(StoreInstr(flag, zero))

    def _zero_value(self):
        v = self.new_temp()
        v.type = BaseType('int')
        self.add_instr(ConstInstr(0, 'int', v))
        return v

    def gen_module(self, ast: CompilationUnit) -> Module:
        self.err_on = _ast_uses_error_channel(ast)
        self.module_functions = {
            (getattr(decl, '_module_alias', None), decl.name): decl
            for decl in ast.declarations
            if isinstance(decl, FunctionDecl) and getattr(decl, '_module_alias', None)
        }
        self.method_decls = {}
        for decl in ast.declarations:
            if isinstance(decl, ImplDecl):
                impl_type = decl.for_type[-1] if decl.for_type else ''
                for method in decl.methods:
                    self.method_decls[f'{impl_type}.{method.name}'] = method
        for decl in ast.declarations:
            if isinstance(decl, StructDecl): self.struct_fields[decl.name] = decl.fields
            elif isinstance(decl, EnumDecl): self.enum_variants[decl.name] = decl.variants
        # Pre-compute struct sizes (each field = 8 bytes) for backend use
        self.mod.struct_sizes = {}
        for name, fields in self.struct_fields.items():
            self.mod.struct_sizes[name] = len(fields) * 8
        # First pass: register global let declarations so ir_var is set
        # before function bodies reference them (declaration order may place
        # LetDecls after the functions that use them in concatenated source).
        for decl in ast.declarations:
            if isinstance(decl, LetDecl):
                self.gen_let_decl(decl)
        # Second pass: generate IR for functions
        for decl in ast.declarations:
            if isinstance(decl, FunctionDecl):
                if not self.symtab.lookup(decl.name):
                    self.symtab.define(decl.name, SymbolKind.FUNCTION, decl.return_type, decl)
                self.gen_function(decl)
            elif isinstance(decl, ImplDecl):
                struct_name = decl.for_type[-1]
                self.current_impl_type = decl.for_type
                for method in decl.methods:
                    full_name = f"{struct_name}.{method.name}"
                    if full_name in self.impl_method_names:
                        # Two interfaces may declare the same method name for one
                        # type (OutputStream.close / InputStream.close). The v4
                        # pipeline has no interface dispatch, so qualify the
                        # later declaration by its trait to keep symbols distinct.
                        trait_name = decl.trait[-1] if decl.trait else "impl"
                        full_name = f"{struct_name}.{trait_name}.{method.name}"
                    self.impl_method_names.add(full_name)
                    method.name = full_name
                    if not self.symtab.lookup(full_name):
                        self.symtab.define(full_name, SymbolKind.FUNCTION, method.return_type, method)
                    self.gen_function(method)
                self.current_impl_type = None
        return self.mod

    def gen_let_decl(self, decl: LetDecl):
        typ = decl.type_ if decl.type_ else BaseType('int')
        for i, name in enumerate(decl.names):
            var_ir = IRVar(name, VarKind.GLOBAL, typ)
            # Store constant value directly on the IRVar for interpreter initialization
            if i < len(decl.values):
                val = decl.values[i]
                if isinstance(val, Literal):
                    v = val.value
                    if val.kind == 'dex':
                        v = Dex(int(v))  # 全局 dex 常量：定点缩放整数
                    var_ir.constant_value = v
                elif (isinstance(val, UnaryOp) and val.op == '-'
                      and isinstance(val.operand, Literal)):
                    # `-1` 解析为 UnaryOp(Literal)；全局初值也必须保留符号，
                    # 不能因为不是裸 Literal 就降级为 0。
                    lit = val.operand
                    v = -lit.value
                    if lit.kind == 'dex':
                        v = Dex(int(v))
                    var_ir.constant_value = v
                elif isinstance(val, ArrayLit):
                    # A global array such as `[frameRdi, frameRsi, ...]` is a
                    # runtime allocation. Fold the element values when every
                    # element is a literal or a constant global, so
                    # `_init_globals` can materialize it; otherwise leave the
                    # global empty and let code assign it.
                    folded = []
                    fold_ok = True
                    for element in val.elements:
                        value = self._global_scalar_value(element)
                        if value is None:
                            fold_ok = False
                            break
                        folded.append(value)
                    if fold_ok:
                        var_ir.constant_value = folded
            sym = self.symtab.lookup(name)
            if sym:
                sym.ir_var = var_ir
            self.mod.globals.append(var_ir)
        return None

    def _global_scalar_value(self, expr):
        """Fold a scalar global-initializer element to an int, or None."""
        if isinstance(expr, Literal) and expr.kind in ('int', 'bool', 'char'):
            return int(expr.value)
        if (isinstance(expr, UnaryOp) and expr.op == '-'
                and isinstance(expr.operand, Literal)
                and expr.operand.kind in ('int', 'bool', 'char')):
            return -int(expr.operand.value)
        if isinstance(expr, Ident):
            symbol = self.symtab.lookup(expr.name)
            var = getattr(symbol, 'ir_var', None) if symbol is not None else None
            if var is not None:
                value = getattr(var, 'constant_value', None)
                if isinstance(value, int) and not isinstance(value, bool):
                    return value
                if isinstance(value, bool):
                    return int(value)
        return None

    def gen_function(self, decl: FunctionDecl):
        params = [IRVar(name, VarKind.PARAM, typ) for name, typ in decl.params]
        func = FunctionDef(decl.name, params, decl.return_type)
        self.mod.functions.append(func)
        entry = self.new_block("entry")
        func.entry = entry
        func.blocks.append(entry)
        self.current_func = func
        self.current_block = entry
        self.local_vars = {n: p for (n,_), p in zip(decl.params, params)}
        self.err_check_temps = None
        self.symtab.push_scope()
        if decl.body:
            ret_var = self.gen_expr(decl.body)
            self._emit_err_propagation()
            if not self.current_block.terminated():
                if ret_var is not None:
                    self.add_instr(ReturnInstr(ret_var))
                else:
                    self.add_instr(ReturnInstr(None))
        else:
            self.add_instr(ReturnInstr(None))
        self.symtab.pop_scope()

    def gen_expr(self, expr):
        if isinstance(expr, Literal): return self.gen_literal(expr)
        if isinstance(expr, Index): return self.gen_index(expr)
        if isinstance(expr, ArrayLit): return self.gen_array_lit(expr)
        if isinstance(expr, TupleLit):
            value = self.gen_array_lit(ArrayLit(expr.elements))
            value.type = TupleType([self._resolve_expr_type(e) or BaseType('int') for e in expr.elements])
            return value
        if isinstance(expr, Ident): return self.gen_ident(expr)
        if isinstance(expr, BinaryOp): return self.gen_binary(expr)
        if isinstance(expr, UnaryOp): return self.gen_unary(expr)
        if isinstance(expr, Call): return self.gen_call(expr)
        if isinstance(expr, EnumConstructor): return self.gen_enum_constructor(expr)
        if isinstance(expr, FieldAccess): return self.gen_field_access(expr)
        if isinstance(expr, StructLit): return self.gen_struct_lit(expr)
        if isinstance(expr, RelationUpdate): return self.gen_relation_update(expr)
        if isinstance(expr, Projection): return self.gen_projection(expr)
        if isinstance(expr, SafeIndex): return self.gen_safe_index(expr)
        if isinstance(expr, SafeFieldAccess): return self.gen_safe_field_access(expr)
        if isinstance(expr, Spread):
            # A spread in value position contributes its value; array construction already concatenates.
            return self.gen_expr(expr.value if hasattr(expr, 'value') else expr.expr)
        if isinstance(expr, Block): return self.gen_block(expr)
        if isinstance(expr, If): return self.gen_if(expr)
        if isinstance(expr, Loop): return self.gen_loop(expr)
        if isinstance(expr, For): return self.gen_for(expr)
        if isinstance(expr, RangeExpr):
            self.gen_expr(expr.start)
            return self.gen_expr(expr.end)
        if isinstance(expr, Match): return self.gen_match(expr)
        if isinstance(expr, OptionalUnwrap): return self._unbox_optional(self.gen_expr(expr.inner))
        if isinstance(expr, SeqLength): return self._emit_sequence_size(self.gen_expr(expr.value))
        if isinstance(expr, SliceFrom): return self.gen_slice_from(expr)
        if isinstance(expr, CatchExpr): return self.gen_catch(expr)
        if isinstance(expr, ReturnStmt): return self.gen_return(expr)
        if isinstance(expr, ExprStmt): return self.gen_expr(expr.expr)
        if isinstance(expr, LetStmt): return self.gen_let(expr)
        if isinstance(expr, BreakStmt): return self.gen_break()
        if isinstance(expr, ContinueStmt): return self.gen_continue()
        if isinstance(expr, Go):
            # Fire-and-forget: generate body
            self.gen_expr(expr.expr)
            v = self.new_temp()
            self.add_instr(ConstInstr(0, 'int', v))
            return v
        if isinstance(expr, Flow):
            # Producer: generate block body, return unit
            self.gen_block(expr.block)
            v = self.new_temp()
            self.add_instr(ConstInstr(0, 'int', v))
            return v
        if isinstance(expr, Yield):
            val_var = self.gen_expr(expr.expr) if expr.expr else self.new_temp()
            # Emit yield instruction — sequential fallback: continue
            return val_var
        if isinstance(expr, Await):
            return self.gen_expr(expr.expr)
        if isinstance(expr, Unsafe):
            # 2(a)：bootstrap 侧 `unsafe` 支持（此前自源零使用 ⇒ 从未实现）。语义 = 块作用域；
            # 视图内建的「允许区」判定依据在 type_checker 侧（本面与自托管面同款）。
            return self.gen_block(expr.block)
        if isinstance(expr, Builtin):
            # 2(a) 视图内建 = **直通**（零代码生成）：`@ptr_of(s)` / `@str_of(p)` 不改变那个 64 位字，
            # 只改变它在本语言里的看法 ⇒ 直接返回内层表达式的值本身（不发射指令、不建临时变量）。
            # 未知名到此不该出现（type_checker 已 fail-closed；此面兜底为 0 以免静默崩溃）。
            if expr.name == 'addr':
                arg = expr.args[0]
                dest = self.new_temp()
                dest.type = BaseType('int')
                if isinstance(arg, Ident):
                    target = self.local_vars.get(arg.name)
                    if target is None:
                        symbol = self.symtab.lookup(arg.name)
                        target = getattr(symbol, 'ir_var', None) if symbol is not None else None
                    if target is not None:
                        self.add_instr(RefInstr(target, dest))
                    else:
                        symbol = self.symtab.lookup(arg.name)
                        if symbol is not None and symbol.kind == SymbolKind.FUNCTION:
                            self.add_instr(FuncAddrInstr(arg.name, dest))
                        else:
                            zero = self.new_temp()
                            self.add_instr(ConstInstr(0, 'int', zero))
                            self.add_instr(StoreInstr(dest, zero))
                else:
                    value = self.gen_expr(arg)
                    slot_type = value.type if isinstance(getattr(value, 'type', None), BaseType) else BaseType('int')
                    slot = self.new_temp_var(VarKind.LOCAL, slot_type)
                    self.add_instr(AllocInstr(slot_type, slot))
                    self.add_instr(StoreInstr(slot, value))
                    self.add_instr(RefInstr(slot, dest))
                return dest
            if expr.name == 'raw_int' and expr.args:
                value = self.gen_expr(expr.args[0])
                dest = self.new_temp()
                dest.type = BaseType('int')
                self.add_instr(StoreInstr(dest, value))
                return dest
            if expr.name in ('raw_add', 'raw_sub', 'raw_and'):
                args = []
                for arg in expr.args:
                    if isinstance(arg, Literal) and arg.kind == 'int':
                        v = self.new_temp()
                        self.add_instr(ConstInstr(int(arg.value), 'raw_int', v))
                        args.append(v)
                    else:
                        args.append(self.gen_expr(arg))
                dest = self.new_temp()
                self.add_instr(BinaryInstr(expr.name, args[0], args[1], dest))
                return dest
            if expr.name in ('ptr_of', 'str_of') and expr.args:
                v = self.gen_expr(expr.args[0])
                if self.bigint_mode:
                    dest = self.new_temp()
                    dest.type = BaseType('int') if expr.name == 'ptr_of' else BaseType('string')
                    op = 'tag_word' if expr.name == 'ptr_of' else 'untag_word'
                    self.add_instr(BinaryInstr(op, v, v, dest))
                    return dest
                # Same word, different view; keep the view type explicit so
                # arithmetic/concatenation picks the right operation.
                dest = self.new_temp()
                dest.type = BaseType('int') if expr.name == 'ptr_of' else BaseType('string')
                self.add_instr(StoreInstr(dest, v))
                return dest
            v = self.new_temp()
            self.add_instr(ConstInstr(0, 'int', v))
            return v
        raise NotImplementedError(type(expr))

    def gen_stmt(self, stmt): return self.gen_expr(stmt)

    def gen_array_lit(self, arr: ArrayLit):
        # Elements are evaluated in source order. A literal without a spread is
        # written into one allocation sized to the literal. A spread builds by
        # concatenation and a single element by append: the sequence's own
        # construction may reuse spare capacity instead of copying the prefix
        # again (§3.10: construction does not promise a particular complexity).
        array_type = getattr(arr, '_type', None)
        expected_element = array_type.inner if isinstance(array_type, (ArrayType, SliceType)) else None
        entries = []
        element_type = None
        for element in arr.elements:
            if isinstance(element, Spread):
                segment = self.gen_expr(element.expr)
                if element_type is None and isinstance(segment.type, (SliceType, ArrayType)):
                    element_type = segment.type.inner
                entries.append(('spread', segment))
            else:
                value = self.gen_expr(element)
                value = self._coerce_optional_value(value, expected_element, element)
                if expected_element is not None:
                    element_type = expected_element
                if element_type is None and value is not None and value.type is not None:
                    element_type = value.type
                entries.append(('one', value))
        has_spread = False
        for kind, _ in entries:
            if kind == 'spread':
                has_spread = True
        if has_spread == False:
            result = self.new_temp_var(VarKind.TEMP, SliceType(element_type))
            self.add_instr(SeqNewInstr(len(entries), len(entries), result))
            position = 0
            for _, value in entries:
                self.add_instr(StoreIndexInstr(result, position, value))
                position += 1
            return result
        accumulated = None
        for kind, value in entries:
            if accumulated is None:
                if kind == 'spread':
                    accumulated = value
                    continue
                built = self.new_temp_var(VarKind.TEMP, SliceType(element_type))
                self.add_instr(SeqNewInstr(1, 1, built))
                self.add_instr(StoreIndexInstr(built, 0, value))
                accumulated = built
                continue
            if kind == 'spread':
                joined = self.new_temp_var(VarKind.TEMP, SliceType(element_type))
                self.add_instr(SeqConcatInstr(accumulated, value, joined))
                accumulated = joined
            else:
                extended = self.new_temp_var(VarKind.TEMP, SliceType(element_type))
                self.add_instr(SeqAppendInstr(accumulated, value, extended))
                accumulated = extended
        if accumulated is None:
            result = self.new_temp_var(VarKind.TEMP, SliceType(element_type))
            self.add_instr(SeqNewInstr(0, 0, result))
            return result
        return accumulated

    def gen_slice_from(self, expr: SliceFrom):
        source = self.gen_expr(expr.value)
        start = self.gen_expr(expr.start)
        total = self._emit_sequence_size(source)
        count = self.new_temp_var(VarKind.TEMP, BaseType('int'))
        self.add_instr(BinaryInstr('-', total, start, count))
        element_type = None
        if isinstance(source.type, (ArrayType, SliceType)):
            element_type = source.type.inner
        result = self.new_temp_var(VarKind.TEMP, SliceType(element_type))
        self.add_instr(SeqNewInstr(0, 0, result))

        def new_counter():
            var = self.new_temp_var(VarKind.LOCAL, BaseType('int'))
            self.add_instr(AllocInstr(BaseType('int'), var))
            zero = self.new_temp_var(VarKind.TEMP, BaseType('int'))
            self.add_instr(ConstInstr(0, 'int', zero))
            self.add_instr(StoreInstr(var, zero))
            return var

        def load_counter(var):
            value = self.new_temp_var(VarKind.TEMP, BaseType('int'))
            self.add_instr(LoadInstr(var, value))
            return value

        def bump_counter(var):
            current = load_counter(var)
            one = self.new_temp_var(VarKind.TEMP, BaseType('int'))
            self.add_instr(ConstInstr(1, 'int', one))
            bumped = self.new_temp_var(VarKind.TEMP, BaseType('int'))
            self.add_instr(BinaryInstr('+', current, one, bumped))
            self.add_instr(StoreInstr(var, bumped))

        index = new_counter()
        header = self.new_block("sliceHeader")
        body = self.new_block("sliceBody")
        exit_block = self.new_block("sliceExit")
        self.add_instr(JumpInstr(header.name))
        self.current_func.blocks.append(header)
        self.current_block = header
        index_now = load_counter(index)
        done = self.new_temp_var(VarKind.TEMP, BaseType('bool'))
        self.add_instr(BinaryInstr('>=', index_now, count, done))
        self.add_instr(BranchInstr(done, exit_block.name, body.name))
        self.current_func.blocks.append(body)
        self.current_block = body
        source_index = self.new_temp_var(VarKind.TEMP, BaseType('int'))
        self.add_instr(BinaryInstr('+', index_now, start, source_index))
        value = self.new_temp_var(VarKind.TEMP, element_type if element_type is not None else BaseType('int'))
        self.add_instr(LoadIndexVarInstr(source, source_index, value))
        self.add_instr(SeqAppendInstr(result, value, result))
        bump_counter(index)
        self.add_instr(JumpInstr(header.name))
        self.current_func.blocks.append(exit_block)
        self.current_block = exit_block
        return result

    def gen_index(self, idx: Index):
        arr = self.gen_expr(idx.object)
        if isinstance(arr.type, TupleType) and isinstance(idx.index, Literal) and idx.index.kind == 'int':
            position = int(idx.index.value)
            dest = self.new_temp()
            if 0 <= position < len(arr.type.types):
                dest.type = arr.type.types[position]
            self.add_instr(LoadIndexInstr(arr, position, dest))
            return dest
        element_type = None
        if isinstance(arr.type, (ArrayType, SliceType)):
            element_type = arr.type.inner
        if element_type is None:
            source = arr.type
            if isinstance(source, (ArrayType, SliceType)):
                element_type = source.inner
        if isinstance(idx.index, Literal) and idx.index.kind == 'int':
            index_val = int(idx.index.value)
            dest = self.new_temp()
            if element_type is not None:
                dest.type = element_type
            self.add_instr(LoadIndexInstr(arr, index_val, dest))
            return dest
        # Variable index
        idx_var = self.gen_expr(idx.index)
        dest = self.new_temp()
        if element_type is not None:
            dest.type = element_type
        self.add_instr(LoadIndexVarInstr(arr, idx_var, dest))
        return dest

    def gen_literal(self, lit):
        if lit.kind == 'none':
            # `none` is the sentinel object, not zero: zero is a payload value
            # (`Some(0)`), and a literal that disagrees with the sentinel a boxed
            # optional writes makes every absent optional read as present.
            return self._optional_sentinel()
        val = lit.value
        if lit.kind == 'int': val = int(val)
        elif lit.kind == 'dex': val = Dex(int(val))  # 定点缩放整数（精确语义，Task 4）
        v = self.new_temp()
        v.type = BaseType(lit.kind)
        self.add_instr(ConstInstr(val, lit.kind, v))
        return v

    def gen_ident(self, ident):
        if ident.name in self.local_vars: return self.local_vars[ident.name]
        sym = self.symtab.lookup(ident.name)
        if sym and sym.ir_var: return sym.ir_var
        if (sym is not None and sym.kind == SymbolKind.FUNCTION
                and not getattr(getattr(sym, 'decl_node', None), '_enum_variant', False)):
            dest = self.new_temp()
            declaration = sym.decl_node
            dest.type = FunctionType([typ for _name, typ in declaration.params],
                                     declaration.return_type)
            self.add_instr(FuncAddrInstr(ident.name, dest))
            return dest
        for p in self.current_func.params:
            if p.name == ident.name: return p
        # Bare nullary enum variant (`mode := Server`): synthesize the same
        # MAKE_ENUM instruction as `Server()`.
        for _ename, variants in self.enum_variants.items():
            for vname, types in variants:
                if vname == ident.name and not types:
                    v = self.new_temp()
                    self.add_instr(MakeEnumInstr(vname, [], v))
                    return v
        raise RuntimeError(f"Undefined: {ident.name} (in {getattr(self.current_func, 'name', None)})")

    def gen_binary(self, binop):
        if binop.op in ('&&', '||'):
            # Short-circuit control flow: the right operand is not evaluated
            # when the left one decides the result. Emitting both operands as a
            # plain BinaryInstr reads past sequence ends in bounds conditions.
            left = self.gen_expr(binop.left)
            result = self.new_temp()
            result.type = BaseType('bool')
            self.add_instr(StoreInstr(result, left))
            rhs_block = self.new_block("logicRhs")
            end_block = self.new_block("logicEnd")
            if binop.op == '&&':
                self.add_instr(BranchInstr(left, rhs_block.name, end_block.name))
            else:
                self.add_instr(BranchInstr(left, end_block.name, rhs_block.name))
            self.current_func.blocks.append(rhs_block)
            self.current_block = rhs_block
            right = self.gen_expr(binop.right)
            self.add_instr(StoreInstr(result, right))
            self.add_instr(JumpInstr(end_block.name))
            self.current_func.blocks.append(end_block)
            self.current_block = end_block
            return result
        if binop.op == '??':
            left = self.gen_expr(binop.left)
            result = self.new_temp()
            if isinstance(left.type, OptionalType) and left.type.inner is not None:
                result.type = left.type.inner
            else:
                result.type = getattr(binop.right, '_type', None) or left.type
            zero = self.new_temp()
            self.add_instr(ConstInstr(0, 'int', zero))
            self.add_instr(StoreInstr(result, zero))
            present = self.new_temp()
            present.type = BaseType('bool')
            # Presence is `!= none`, and `none` is the sentinel object: comparing
            # against integer zero would call `Some(0)` absent and `none` present.
            sentinel = self._optional_sentinel()
            self.add_instr(BinaryInstr('!=', left, sentinel, present))
            left_block = self.new_block("coalesceLeft")
            rhs_block = self.new_block("coalesceRhs")
            end_block = self.new_block("coalesceEnd")
            self.add_instr(BranchInstr(present, left_block.name, rhs_block.name))
            self.current_func.blocks.append(left_block)
            self.current_block = left_block
            unboxed = self._unbox_optional(left)
            self.add_instr(StoreInstr(result, unboxed))
            self.add_instr(JumpInstr(end_block.name))
            self.current_func.blocks.append(rhs_block)
            self.current_block = rhs_block
            right = self.gen_expr(binop.right)
            self.add_instr(StoreInstr(result, right))
            self.add_instr(JumpInstr(end_block.name))
            self.current_func.blocks.append(end_block)
            self.current_block = end_block
            return result
        if binop.op in ("==", "!="):
            # Enum values are pointers to a record whose slot 0 is the variant
            # tag. Pointer equality would compare allocations, not variants;
            # compare the tag field instead. MakeEnum interns one string
            # constant per variant, so tag equality is variant equality.
            left = self.gen_expr(binop.left)
            right = self.gen_expr(binop.right)
            left_t = left.type.inner if isinstance(left.type, RefType) else left.type
            right_t = right.type.inner if isinstance(right.type, RefType) else right.type
            left_name = left_t.path[-1] if isinstance(left_t, PathType) else None
            right_name = right_t.path[-1] if isinstance(right_t, PathType) else None
            left_is_enum = left_name is not None and (left_name in self.enum_variants or left_name not in self.struct_fields)
            right_is_enum = right_name is not None and (right_name in self.enum_variants or right_name not in self.struct_fields)
            if left_is_enum or right_is_enum:
                left_tag = self.new_temp()
                right_tag = self.new_temp()
                left_tag.type = BaseType("string")
                right_tag.type = BaseType("string")
                self.add_instr(LoadFieldInstr(left, "__variant", left_tag, field_index=0))
                self.add_instr(LoadFieldInstr(right, "__variant", right_tag, field_index=0))
                dest = self.new_temp()
                dest.type = BaseType("bool")
                self.add_instr(BinaryInstr(binop.op, left_tag, right_tag, dest))
                return dest
            # Equality is not an enum-tag comparison here. Finish it now:
            # falling through to the generic path would regenerate both
            # operands and run their side effects twice.
            none_check = bool(getattr(binop, 'none_check', False))
            if isinstance(left.type, OptionalType):
                if isinstance(binop.right, Literal) and (
                        binop.right.kind == 'none'
                        or (binop.right.kind == 'int' and int(binop.right.value) == 0)):
                    none_check = True
            if isinstance(right.type, OptionalType):
                if isinstance(binop.left, Literal) and (
                        binop.left.kind == 'none'
                        or (binop.left.kind == 'int' and int(binop.left.value) == 0)):
                    none_check = True
            if not none_check:
                left = self._unbox_optional(left)
                right = self._unbox_optional(right)
            dest = self.new_temp()
            dest.type = BaseType("bool")
            self.add_instr(BinaryInstr(binop.op, left, right, dest))
            return dest
        if binop.op == "=":
            # Desugaring turns a match arm whose body is `return`/`next`/`break`
            # into `__match_tmp = <control statement>`. The statement terminates
            # the block and produces no value, so the temporary must not be
            # stored; doing so would put a None value into the IR.
            if isinstance(binop.right, (ReturnStmt, ContinueStmt, BreakStmt)):
                self.gen_expr(binop.right)
                return None
            val = self.gen_expr(binop.right)
            if val is None:
                # An expression whose value is supplied by control flow (an if
                # with a returning branch, a catch, ...) still has to define the
                # assignment slot. Store the unit/zero value rather than leaking
                # None into the IR.
                val = self._zero_value()
            expected_type = getattr(binop.left, '_type', None)
            val = self._coerce_optional_value(val, expected_type, binop.right)
            if isinstance(binop.left, Ident):
                var = self.gen_ident(binop.left)
                # A match/if result variable is created with an int zero
                # placeholder; the first typed arm assignment refines its type.
                # The slot is still one machine word, so only metadata changes.
                if (val is not None and isinstance(var.type, BaseType) and var.type.name == 'int'
                        and val.type is not None
                        and not (isinstance(val.type, BaseType) and val.type.name in ('int', 'unit'))):
                    var.type = val.type
                self.add_instr(StoreInstr(var, val))
                return val
            elif isinstance(binop.left, FieldAccess):
                obj = self.gen_expr(binop.left.object)
                # Resolve field index via expression chain (supports chained access)
                struct_name = self._resolve_struct_name(binop.left.object)
                field_idx = 0
                if struct_name and struct_name in self.struct_fields:
                    fields = self.struct_fields[struct_name]
                    for i, (fn, ft) in enumerate(fields):
                        if fn == binop.left.field:
                            field_idx = i
                            break
                self.add_instr(StoreFieldInstr(obj, binop.left.field, val, field_index=field_idx))
                return val
            elif isinstance(binop.left, Index):
                arr = self.gen_expr(binop.left.object)
                if isinstance(binop.left.index, Literal) and binop.left.index.kind == 'int':
                    idx = int(binop.left.index.value)
                    self.add_instr(StoreIndexInstr(arr, idx, val))
                else:
                    idx_var = self.gen_expr(binop.left.index)
                    self.add_instr(StoreIndexVarInstr(arr, idx_var, val))
                return val
            elif isinstance(binop.left, UnaryOp) and binop.left.op == '*':
                ref = self.gen_expr(binop.left.operand)
                self.add_instr(StoreInstr(ref, val))
                return val
        # Fallback for =: emit debug and use StoreInstr
        if binop.op == '??':
            left = self.gen_expr(binop.left)
            result = self.new_temp()
            if isinstance(left.type, OptionalType) and left.type.inner is not None:
                result.type = left.type.inner
            else:
                result.type = getattr(binop.right, '_type', None) or left.type
            zero = self.new_temp()
            self.add_instr(ConstInstr(0, 'int', zero))
            self.add_instr(StoreInstr(result, zero))
            present = self.new_temp()
            present.type = BaseType('bool')
            # Presence is `!= none`, and `none` is the sentinel object: comparing
            # against integer zero would call `Some(0)` absent and `none` present.
            sentinel = self._optional_sentinel()
            self.add_instr(BinaryInstr('!=', left, sentinel, present))
            left_block = self.new_block("coalesceLeft")
            rhs_block = self.new_block("coalesceRhs")
            end_block = self.new_block("coalesceEnd")
            self.add_instr(BranchInstr(present, left_block.name, rhs_block.name))
            self.current_func.blocks.append(left_block)
            self.current_block = left_block
            unboxed = self._unbox_optional(left)
            self.add_instr(StoreInstr(result, unboxed))
            self.add_instr(JumpInstr(end_block.name))
            self.current_func.blocks.append(rhs_block)
            self.current_block = rhs_block
            right = self.gen_expr(binop.right)
            self.add_instr(StoreInstr(result, right))
            self.add_instr(JumpInstr(end_block.name))
            self.current_func.blocks.append(end_block)
            self.current_block = end_block
            return result
        if binop.op == "=":
            # Try treating left as a general expression and using StoreInstr
            left_var = self.gen_expr(binop.left)
            self.add_instr(StoreInstr(left_var, val))
            return val
        left = self.gen_expr(binop.left)
        right = self.gen_expr(binop.right)
        none_check = bool(getattr(binop, 'none_check', False))
        if isinstance(left.type, OptionalType):
            if isinstance(binop.right, Literal) and (
                    binop.right.kind == 'none'
                    or (binop.right.kind == 'int' and int(binop.right.value) == 0)):
                none_check = True
        if isinstance(right.type, OptionalType):
            if isinstance(binop.left, Literal) and (
                    binop.left.kind == 'none'
                    or (binop.left.kind == 'int' and int(binop.left.value) == 0)):
                none_check = True
        if not none_check:
            left = self._unbox_optional(left)
            right = self._unbox_optional(right)
        dest = self.new_temp()
        if binop.op == '+':
            left_is_str = isinstance(left.type, BaseType) and left.type.name == 'string'
            right_is_str = isinstance(right.type, BaseType) and right.type.name == 'string'
            if left_is_str or right_is_str:
                dest.type = BaseType('string')
        if dest.type is None:
            if (isinstance(left.type, BaseType) and left.type.name == 'int' and
                    isinstance(right.type, BaseType) and right.type.name == 'int'):
                dest.type = BaseType('int')
        self.add_instr(BinaryInstr(binop.op, left, right, dest))
        return dest

    def gen_unary(self, unop):
        if unop.op in ('&', '&mut'):
            # Borrow: emit RefInstr pointing to the operand's IRVar
            if isinstance(unop.operand, Ident):
                var = self.gen_ident(unop.operand)
                dest = self.new_temp()
                self.add_instr(RefInstr(var, dest))
                return dest
            if isinstance(unop.operand, FieldAccess):
                fa = unop.operand
                obj = self.gen_expr(fa.object)
                base = obj.type.inner if isinstance(obj.type, RefType) else obj.type
                base_name = base.path[-1] if isinstance(base, (PathType, GenericApplyType)) else None
                field_index = 0
                field_type = None
                if base_name in self.struct_fields:
                    for index, (name, typ) in enumerate(self.struct_fields[base_name]):
                        if name == fa.field:
                            field_index = index
                            field_type = typ
                            break
                dest = self.new_temp()
                dest.type = RefType(unop.op == '&mut', field_type if field_type is not None else BaseType('int'))
                self.add_instr(RefFieldInstr(obj, fa.field, dest, field_index=field_index))
                return dest
            else:
                # Borrow of a computed place (a field or element): materialize it in a fresh slot and
                # take the reference to that slot. The bootstrap IR has no place-address node, and this
                # path exists so the compiler can be built; the self-hosted frontend records the place
                # itself in the graph.
                value = self.gen_expr(unop.operand)
                slot_type = value.type if isinstance(getattr(value, 'type', None), BaseType) else BaseType('int')
                slot = self.new_temp_var(VarKind.LOCAL, slot_type)
                self.add_instr(AllocInstr(slot_type, slot))
                self.add_instr(StoreInstr(slot, value))
                dest = self.new_temp()
                self.add_instr(RefInstr(slot, dest))
                return dest
        if unop.op == '*':
            # Dereference: load value through reference
            ref = self.gen_expr(unop.operand)
            dest = self.new_temp()
            self.add_instr(LoadInstr(ref, dest))
            return dest
        op = self.gen_expr(unop.operand)
        op = self._unbox_optional(op)
        dest = self.new_temp()
        if isinstance(op.type, BaseType):
            dest.type = op.type
        self.add_instr(UnaryInstr(unop.op, op, dest))
        return dest

    def _call_result_type(self, name):
        sym = self.symtab.lookup(name)
        if sym and sym.type:
            return sym.type
        return None

    def gen_call(self, call):
        if isinstance(call.func, Ident) and call.func.name == "sequenceCount" and len(call.args) == 1:
            arr = self.gen_expr(call.args[0])
            return self._emit_sequence_size(arr)
        if not isinstance(call.func, (Ident, PathType, FieldAccess)):
            callee = self.gen_expr(call.func)
            args = [self.gen_expr(a) for a in call.args]
            dest = self.new_temp()
            if isinstance(callee.type, FunctionType):
                dest.type = callee.type.ret
            self.add_instr(CallIndInstr(callee, args, dest))
            self._emit_err_propagation()
            return dest
        if isinstance(call.func, FieldAccess):
            module_fn = None
            if isinstance(call.func.object, Ident):
                module_fn = self.module_functions.get((call.func.object.name, call.func.field))
            if module_fn is not None:
                module_args = list(call.args)
                module_defaults = getattr(module_fn, 'param_defaults', None) or []
                while len(module_args) < len(module_defaults):
                    default = module_defaults[len(module_args)]
                    if default is None:
                        break
                    module_args.append(default)
                args = [self.gen_expr(a) for a in module_args]
                args = self._coerce_call_args(args, module_args, module_fn.params)
                dest = self.new_temp()
                dest.type = module_fn.return_type
                self.add_instr(CallInstr(module_fn.name, args, dest))
                self._emit_err_propagation()
                return dest
            obj_expr = call.func.object
            struct_name = None
            if isinstance(obj_expr, Ident):
                sym = self.symtab.lookup(obj_expr.name)
                if sym and sym.type:
                    typ = sym.type
                    if isinstance(typ, RefType): typ = typ.inner
                    if isinstance(typ, (PathType, GenericApplyType)):
                        struct_name = typ.path[-1]
                else:
                    var_ir = self.local_vars.get(obj_expr.name)
                    if var_ir and var_ir.type:
                        typ = var_ir.type
                        if isinstance(typ, RefType): typ = typ.inner
                        if isinstance(typ, (PathType, GenericApplyType)):
                            struct_name = typ.path[-1]
            if struct_name is None:
                struct_name = self._resolve_struct_name(obj_expr)
            if struct_name in self.struct_fields:
                for field_name, field_type in self.struct_fields[struct_name]:
                    if field_name == call.func.field and isinstance(field_type, FunctionType):
                        callee = self.gen_field_access(call.func)
                        args = [self.gen_expr(a) for a in call.args]
                        args = self._coerce_call_args(
                            args, call.args,
                            [(f'arg{i}', typ) for i, typ in enumerate(field_type.params)])
                        dest = self.new_temp()
                        dest.type = field_type.ret
                        self.add_instr(CallIndInstr(callee, args, dest))
                        self._emit_err_propagation()
                        return dest
            method_name = call.func.field
            if struct_name is None:
                full = method_name
            else:
                full = f"{struct_name}.{method_name}"
            obj = self.gen_expr(obj_expr)
            method_decl = self.method_decls.get(full)
            method_args = list(call.args)
            method_defaults = getattr(method_decl, 'param_defaults', None) if method_decl is not None else None
            if method_defaults:
                while len(method_args) + 1 < len(method_defaults):
                    default = method_defaults[len(method_args) + 1]
                    if default is None:
                        break
                    method_args.append(default)
            method_values = [self.gen_expr(a) for a in method_args]
            if method_decl is not None and len(method_decl.params) > 1:
                method_values = self._coerce_call_args(
                    method_values, method_args, method_decl.params[1:])
            args = [obj] + method_values
            dest = self.new_temp()
            dest.type = self._call_result_type(full)
            self.add_instr(CallInstr(full, args, dest))
            self._emit_err_propagation()
            return dest
        else:
            func_name = self._get_func_name(call.func)
            symbol = self.symtab.lookup(func_name)
            local_callee = self.local_vars.get(func_name)
            callee_type = None
            if (symbol is not None and symbol.kind != SymbolKind.FUNCTION
                    and isinstance(symbol.type, FunctionType)):
                callee_type = symbol.type
            elif isinstance(getattr(local_callee, 'type', None), FunctionType):
                callee_type = local_callee.type
            if callee_type is not None:
                callee = self.gen_expr(call.func)
                args = [self.gen_expr(a) for a in call.args]
                args = self._coerce_call_args(
                    args, call.args,
                    [(f'arg{i}', typ) for i, typ in enumerate(callee_type.params)])
                dest = self.new_temp()
                dest.type = callee_type.ret
                self.add_instr(CallIndInstr(callee, args, dest))
                self._emit_err_propagation()
                return dest
            call_args = list(call.args)
            declaration = symbol.decl_node if symbol is not None else None
            defaults = getattr(declaration, 'param_defaults', None) if declaration is not None else None
            if defaults:
                while len(call_args) < len(defaults):
                    default = defaults[len(call_args)]
                    if default is None:
                        break
                    call_args.append(default)
            args = [self.gen_expr(a) for a in call_args]
            if declaration is not None and declaration.params:
                args = self._coerce_call_args(args, call_args, declaration.params)
            dest = self.new_temp()
            dest.type = self._call_result_type(func_name)
            self.add_instr(CallInstr(func_name, args, dest))
            self._emit_err_propagation()
            return dest

    def _enum_owner_of_expr(self, expr):
        if isinstance(expr, EnumConstructor):
            if len(expr.path) >= 2 and expr.path[-2] in self.enum_variants:
                return expr.path[-2]
            variant = expr.path[-1] if expr.path else ''
            owners = [enum_name for enum_name, variants in self.enum_variants.items()
                      if any(variant_name == variant for variant_name, _ in variants)]
            return owners[0] if len(owners) == 1 else None
        if isinstance(expr, Ident):
            symbol = self.symtab.lookup(expr.name)
            typ = symbol.type if symbol is not None else None
            if isinstance(typ, OptionalType):
                typ = typ.inner
            if isinstance(typ, PathType) and typ.path and typ.path[-1] in self.enum_variants:
                return typ.path[-1]
        return None

    def gen_enum_constructor(self, expr):
        variant = expr.path[-1]
        args = [self.gen_expr(a) for a in expr.args]
        if variant == 'Err' and len(expr.path) == 1 and len(args) == 1:
            # `Err payload` 是错误补全（不是普通枚举值）：置通道，表达式值为 0。
            self._gen_err_set(args[0], self._enum_owner_of_expr(expr.args[0]))
            return self._zero_value()
        dest = self.new_temp()
        self.add_instr(MakeEnumInstr(variant, args, dest))
        return dest

    def _resolve_struct_name(self, expr, depth=0):
        """Walk an expression chain to determine the struct name of its result type."""
        if depth > 10:
            return None
        if isinstance(expr, Ident):
            if expr.name == "self" and self.current_impl_type is not None:
                return self.current_impl_type[-1]
            sym = self.symtab.lookup(expr.name)
            if sym and sym.type:
                typ = sym.type
                if isinstance(typ, RefType):
                    typ = typ.inner
                if isinstance(typ, (PathType, GenericApplyType)):
                    return typ.path[-1]
            var = self.local_vars.get(expr.name)
            if var and var.type:
                typ = var.type
                while isinstance(typ, (RefType, OptionalType)):
                    typ = typ.inner
                if isinstance(typ, PathType):
                    return typ.path[-1]
            return None
        if isinstance(expr, Index):
            arr_type = self._resolve_expr_type(expr.object)
            if isinstance(arr_type, (ArrayType, SliceType)) and isinstance(arr_type.inner, PathType):
                return arr_type.inner.path[-1]
            # If the indexed place is a field, its own declared element type is
            # authoritative. Falling back to the first array field of the
            # container picks an unrelated sequence (for `state.tokens[i]` it
            # used to pick another field and read every Token field as slot 0).
            if isinstance(expr.object, FieldAccess):
                obj_sn = self._resolve_struct_name(expr.object.object, depth + 1)
                if obj_sn and obj_sn in self.struct_fields:
                    for fn, ft in self.struct_fields[obj_sn]:
                        if fn == expr.object.field and isinstance(ft, (ArrayType, SliceType)):
                            if isinstance(ft.inner, PathType):
                                return ft.inner.path[-1]
            return None
        if isinstance(expr, FieldAccess):
            # Enum payload projection: `x._field_0` is a record whose type is
            # the variant's declared payload type. Resolve it from the enum
            # table instead of the (often unknown) scrutinee type.
            if expr.variant and expr.field.startswith('_field_'):
                payload_idx = expr.field_index - 1
                for variant_name, payload_types in self.enum_variants.get(expr.enum_name, []):
                    if variant_name == expr.variant and 0 <= payload_idx < len(payload_types):
                        payload_type = payload_types[payload_idx]
                        while isinstance(payload_type, RefType):
                            payload_type = payload_type.inner
                        if isinstance(payload_type, PathType):
                            return payload_type.path[-1]
                        return None
            obj_sn = self._resolve_struct_name(expr.object, depth + 1)
            if obj_sn and obj_sn in self.struct_fields:
                for fn, ft in self.struct_fields[obj_sn]:
                    if fn == expr.field:
                        if isinstance(ft, PathType):
                            return ft.path[-1]
                        if isinstance(ft, ArrayType) and isinstance(ft.inner, PathType):
                            return ft.inner.path[-1]
                        return None
            return None
        if isinstance(expr, Call):
            # Resolve the function's return type to track struct returns in method chains
            func_name = None
            if isinstance(expr.func, Ident):
                func_name = expr.func.name
            elif isinstance(expr.func, FieldAccess):
                func_name = expr.func.field
                # Try resolve struct-qualified name
                obj_sn = self._resolve_struct_name(expr.func.object, depth + 1)
                if obj_sn:
                    func_name = f"{obj_sn}.{func_name}"
            if func_name:
                sym = self.symtab.lookup(func_name)
                if sym and sym.type and isinstance(sym.type, PathType):
                    return sym.type.path[-1]
                if sym and sym.return_type and isinstance(sym.return_type, PathType):
                    return sym.return_type.path[-1]
            return None
        return None

    def _resolve_expr_type(self, expr):
        """Resolve the full Type object for an expression, for known cases."""
        if isinstance(expr, Ident):
            sym = self.symtab.lookup(expr.name)
            if sym and sym.type:
                typ = sym.type
                if isinstance(typ, RefType):
                    typ = typ.inner
                return typ
            var = self.local_vars.get(expr.name)
            if var:
                return var.type
            return None
        if isinstance(expr, Index):
            arr_type = self._resolve_expr_type(expr.object)
            if isinstance(arr_type, (ArrayType, SliceType)):
                return arr_type.inner
            return None
        if isinstance(expr, TupleLit):
            return TupleType([self._resolve_expr_type(e) or BaseType('int') for e in expr.elements])
        if isinstance(expr, FieldAccess):
            obj_sn = self._resolve_struct_name(expr.object)
            if obj_sn and obj_sn in self.struct_fields:
                for fn, ft in self.struct_fields[obj_sn]:
                    if fn == expr.field:
                        return ft
            return None
        return None

    def gen_field_access(self, fa):
        obj = self.gen_expr(fa.object)
        dest = self.new_temp()
        if isinstance(obj.type, ProjectionType):
            base_name = obj.type.base.path[-1] if isinstance(obj.type.base, PathType) else None
            field_index = 0
            field_type = None
            if base_name in self.struct_fields:
                for index, (name, typ) in enumerate(self.struct_fields[base_name]):
                    if name == fa.field:
                        field_index = index
                        field_type = typ
                        break
            if field_type is not None:
                dest.type = field_type
            self.add_instr(LoadFieldInstr(obj, fa.field, dest, field_index=field_index))
            return dest
        if isinstance(obj.type, TupleType) and fa.field.startswith('_field_'):
            try:
                position = int(fa.field[len('_field_'):])
            except ValueError:
                position = -1
            if 0 <= position < len(obj.type.types):
                dest.type = obj.type.types[position]
                self.add_instr(LoadIndexInstr(obj, position, dest))
                return dest
        # Enum payload projection carries its physical slot explicitly: slot 0
        # is the variant tag, payload i lives at slot i+1. Record types exist
        # only for payloads whose declared type is a base type.
        field_idx = fa.field_index if fa.field_index >= 0 else 0
        if fa.variant:
            if fa.field == '__variant':
                dest.type = BaseType('string')
            else:
                payload_idx = fa.field_index - 1
                variants = self.enum_variants.get(fa.enum_name, [])
                for vname, types in variants:
                    if vname == fa.variant and 0 <= payload_idx < len(types):
                        dest.type = types[payload_idx]
                        break
        else:
            # For rvalue field access: try to resolve field index from expression chain
            struct_name = self._resolve_struct_name(fa.object)
            if struct_name and struct_name in self.struct_fields:
                fields = self.struct_fields[struct_name]
                for i, (fn, ft) in enumerate(fields):
                    if fn == fa.field:
                        field_idx = i
                        dest.type = ft
                        break
        self.add_instr(LoadFieldInstr(obj, fa.field, dest, field_index=field_idx))
        return dest
    def _optional_source(self, value):
        """Branch to `end` when an optional source is none; returns check block or None."""
        end = self.new_block("safeEnd")
        if isinstance(value.type, OptionalType):
            check = self.new_block("safeCheck")
            present = self.new_temp()
            present.type = BaseType('bool')
            zero = self.new_temp()
            self.add_instr(ConstInstr(0, 'int', zero))
            self.add_instr(BinaryInstr('!=', value, zero, present))
            self.add_instr(BranchInstr(present, check.name, end.name))
            self.current_func.blocks.append(check)
            self.current_block = check
            return end
        return end

    def gen_safe_index(self, expr: 'SafeIndex'):
        value = self.gen_expr(expr.object)
        core_value = self._unbox_optional(value)
        core_type = value.type.inner if isinstance(value.type, OptionalType) else value.type
        element_type = core_type.inner if isinstance(core_type, (ArrayType, SliceType)) else BaseType('int')
        result = self.new_temp_var(VarKind.TEMP, OptionalType(element_type))
        zero = self.new_temp()
        self.add_instr(ConstInstr(0, 'int', zero))
        self.add_instr(StoreInstr(result, zero))
        end = self._optional_source(value)
        core_value = self._unbox_optional(value)
        index = self.gen_expr(expr.index)
        zero_index = self.new_temp()
        self.add_instr(ConstInstr(0, 'int', zero_index))
        negative = self.new_temp()
        negative.type = BaseType('bool')
        self.add_instr(BinaryInstr('<', index, zero_index, negative))
        bounds_block = self.new_block("safeBounds")
        self.add_instr(BranchInstr(negative, end.name, bounds_block.name))
        self.current_func.blocks.append(bounds_block)
        self.current_block = bounds_block
        size = self._emit_sequence_size(core_value)
        out = self.new_temp()
        out.type = BaseType('bool')
        self.add_instr(BinaryInstr('>=', index, size, out))
        load_block = self.new_block("safeLoad")
        self.add_instr(BranchInstr(out, end.name, load_block.name))
        self.current_func.blocks.append(load_block)
        self.current_block = load_block
        loaded = self.new_temp()
        loaded.type = element_type
        if isinstance(expr.index, Literal) and expr.index.kind == 'int':
            self.add_instr(LoadIndexInstr(core_value, int(expr.index.value), loaded))
        else:
            self.add_instr(LoadIndexVarInstr(core_value, index, loaded))
        boxed = self._box_optional(loaded, result.type)
        self.add_instr(StoreInstr(result, boxed))
        self.add_instr(JumpInstr(end.name))
        self.current_func.blocks.append(end)
        self.current_block = end
        return result

    def gen_safe_field_access(self, expr: 'SafeFieldAccess'):
        value = self.gen_expr(expr.object)
        core_value = self._unbox_optional(value)
        core_type = value.type.inner if isinstance(value.type, OptionalType) else value.type
        if isinstance(core_type, RefType):
            core_type = core_type.inner
        struct_name = core_type.path[-1] if isinstance(core_type, (PathType, GenericApplyType)) else None
        field_index = 0
        field_type = BaseType('int')
        if struct_name in self.struct_fields:
            for index, (name, typ) in enumerate(self.struct_fields[struct_name]):
                if name == expr.field:
                    field_index = index
                    field_type = typ
                    break
        result = self.new_temp_var(VarKind.TEMP, OptionalType(field_type))
        zero = self.new_temp()
        self.add_instr(ConstInstr(0, 'int', zero))
        self.add_instr(StoreInstr(result, zero))
        end = self._optional_source(value)
        loaded = self.new_temp()
        loaded.type = field_type
        self.add_instr(LoadFieldInstr(core_value, expr.field, loaded, field_index=field_index))
        boxed = self._box_optional(loaded, result.type)
        self.add_instr(StoreInstr(result, boxed))
        self.add_instr(JumpInstr(end.name))
        self.current_func.blocks.append(end)
        self.current_block = end
        return result

    def gen_projection(self, expr: 'Projection'):
        """`base.{a, b}`: one field is the field value, several fields stay a
        view over the same layout (the projection type constrains access)."""
        value = self.gen_expr(expr.object)
        if len(expr.fields) == 1:
            struct_name = self._resolve_struct_name(expr.object)
            if struct_name is None and isinstance(expr.object, Ident):
                symbol = self.symtab.lookup(expr.object.name)
                if symbol is not None and isinstance(symbol.type, PathType):
                    struct_name = symbol.type.path[-1]
            field_name = expr.fields[0]
            field_index = 0
            field_type = None
            if struct_name in self.struct_fields:
                for index, (name, typ) in enumerate(self.struct_fields[struct_name]):
                    if name == field_name:
                        field_index = index
                        field_type = typ
                        break
            dest = self.new_temp()
            if field_type is not None:
                dest.type = field_type
            self.add_instr(LoadFieldInstr(value, field_name, dest, field_index=field_index))
            return dest
        value.type = ProjectionType(value.type, list(expr.fields))
        return value

    def gen_relation_update(self, update):
        """`base... { f: v }` as a fresh record: copy every declared field, then overwrite the entries.

        A value-semantics update cannot mutate the base; the bootstrap IR builds the replacement from the
        base's fields, which is the same value the self-hosted graph records with RecordUpdate.
        """
        base = self.gen_expr(update.base)
        struct_name = self._resolve_struct_name(update.base)
        if struct_name is None and isinstance(update.base, Ident):
            sym = self.symtab.lookup(update.base.name)
            if sym and isinstance(sym.type, PathType) and sym.type.path:
                struct_name = sym.type.path[-1]
        fields = self.struct_fields.get(struct_name, []) if struct_name else []
        if struct_name is None or not fields:
            # Unknown layout: fall back to writing the entries through the base value.
            for entry in update.entries:
                key, value = self._update_entry(entry)
                if isinstance(key, str):
                    self.add_instr(StoreFieldInstr(base, key, self.gen_expr(value)))
            return base
        alloc = self.new_temp()
        self.add_instr(AllocStructInstr(struct_name, alloc, field_count=len(fields)))
        for index, (field_name, field_type) in enumerate(fields):
            slot = self.new_temp()
            self.add_instr(LoadFieldInstr(base, field_name, slot, field_index=index))
            self.add_instr(StoreFieldInstr(alloc, field_name, slot, field_index=index))
        for entry in update.entries:
            field_name, value = self._update_entry(entry)
            if not isinstance(field_name, str):
                continue
            field_index = 0
            entry_type = None
            for index, (name, typ) in enumerate(fields):
                if name == field_name:
                    field_index = index
                    entry_type = typ
                    break
            entry_value = self.gen_expr(value)
            entry_value = self._coerce_optional_value(entry_value, entry_type, value)
            self.add_instr(StoreFieldInstr(alloc, field_name, entry_value, field_index=field_index))
        return alloc

    @staticmethod
    def _update_entry(entry):
        """The parser's record-update member, as (field name, value). Static and shorthand keys are
        already strings; computed and dynamic keys have no static field name and are skipped."""
        if len(entry) == 2:
            return entry[0], entry[1]
        if len(entry) == 3:
            kind, key, value = entry
            if kind == 'named' or kind == 'static':
                return key, value
            return None, value
        return None, None

    def gen_struct_lit(self, sl):
        struct_name = sl.path[-1]
        field_count = len(self.struct_fields.get(struct_name, []))
        alloc = self.new_temp()
        self.add_instr(AllocStructInstr(struct_name, alloc, field_count=field_count))
        for fname, val in sl.fields:
            v = self.gen_expr(val)
            field_idx = 0
            field_type = None
            fields = self.struct_fields.get(struct_name, [])
            for i, (fn, ft) in enumerate(fields):
                if fn == fname:
                    field_idx = i
                    field_type = ft
                    break
            v = self._coerce_optional_value(v, field_type, val)
            self.add_instr(StoreFieldInstr(alloc, fname, v, field_index=field_idx))
        return alloc

    def gen_block(self, block):
        self.symtab.push_scope()
        last_val = None
        for stmt in block.stmts:
            last_val = self.gen_stmt(stmt)
            self._emit_err_propagation()
        if block.expr: last_val = self.gen_expr(block.expr)
        self.symtab.pop_scope()
        return last_val

    def _pattern_enum_owner(self, pattern):
        if isinstance(pattern, GuardPattern):
            return self._pattern_enum_owner(pattern.pattern)
        if isinstance(pattern, EnumPattern):
            if len(pattern.path) >= 2:
                return pattern.path[-2]
            variant = pattern.path[-1]
            owners = [enum_name for enum_name, variants in self.enum_variants.items()
                      if any(variant_name == variant for variant_name, _ in variants)]
            return owners[0] if len(owners) == 1 else None
        return None

    def gen_catch(self, expr: 'CatchExpr'):
        """`expr catch: | pat => body | ...` -> error-channel dispatch.

        The inner expression is evaluated with propagation suppressed so the
        channel can be inspected. On error, arms run in source order against
        the payload; a matching arm clears the channel and yields the arm body
        (expression or `return`). No arm matching leaves the channel set, so
        the enclosing propagation edge forwards the original error.
        """
        flag, value = self._err_channel()
        self.err_suppress += 1
        try:
            inner = self.gen_expr(expr.inner)
        finally:
            self.err_suppress -= 1
        res = self.new_temp()
        if inner is not None:
            if isinstance(getattr(inner, 'type', None), BaseType):
                res.type = inner.type
            self.add_instr(StoreInstr(res, inner))
        else:
            self.add_instr(StoreInstr(res, self._zero_value()))
        end_blk = self.new_block("catchEnd")
        arms_blk = self.new_block("catchArms")
        fv = self.new_temp()
        self.add_instr(LoadInstr(flag, fv))
        zero = self.new_temp()
        self.add_instr(ConstInstr(0, 'int', zero))
        ne = self.new_temp()
        ne.type = BaseType('bool')
        self.add_instr(BinaryInstr('!=', fv, zero, ne))
        self.add_instr(BranchInstr(ne, arms_blk.name, end_blk.name))
        self.current_func.blocks.append(arms_blk)
        self.current_block = arms_blk
        raw_payload = self.new_temp()
        self.add_instr(LoadInstr(value, raw_payload))
        payload = self.new_temp()
        self.add_instr(LoadFieldInstr(raw_payload, '__value', payload, field_index=1))
        catch_owner = self.new_temp()
        catch_owner.type = BaseType('string')
        self.add_instr(LoadFieldInstr(raw_payload, '__enum', catch_owner, field_index=0))
        for arm in expr.arms:
            matched = self.new_block("catchMatch")
            next_blk = self.new_block("catchNext")
            guard = arm.pattern if isinstance(arm.pattern, GuardPattern) else None
            base_pattern = guard.pattern if guard is not None else arm.pattern
            bind_blk = self.new_block("catchBind") if guard is not None else matched
            cond = self._pattern_cond_ir(base_pattern, payload)
            pattern_owner = self._pattern_enum_owner(base_pattern)
            if pattern_owner:
                owner_const = self.new_temp()
                owner_const.type = BaseType('string')
                self.add_instr(ConstInstr(pattern_owner, 'string', owner_const))
                owner_match = self.new_temp()
                owner_match.type = BaseType('bool')
                self.add_instr(BinaryInstr('raw_eq', catch_owner, owner_const, owner_match))
                both = self.new_temp()
                both.type = BaseType('bool')
                self.add_instr(BinaryInstr('&&', cond, owner_match, both))
                cond = both
            self.add_instr(BranchInstr(cond, bind_blk.name, next_blk.name))
            self.current_func.blocks.append(bind_blk)
            self.current_block = bind_blk
            self._bind_pattern_ir(base_pattern, payload)
            if guard is not None:
                guard_value = self.gen_expr(guard.cond)
                self.add_instr(BranchInstr(guard_value, matched.name, next_blk.name))
                self.current_func.blocks.append(matched)
                self.current_block = matched
            self._gen_err_clear()
            body_val = self.gen_expr(arm.body)
            if body_val is not None:
                self.add_instr(StoreInstr(res, body_val))
            if not self.current_block.terminated():
                self.add_instr(JumpInstr(end_blk.name))
            self.current_func.blocks.append(next_blk)
            self.current_block = next_blk
        # No arm matched: keep the channel set and continue (the next propagation
        # edge forwards it).
        self.add_instr(JumpInstr(end_blk.name))
        self.current_func.blocks.append(end_blk)
        self.current_block = end_blk
        return res

    def gen_if(self, ifexpr):
        cond = self.gen_expr(ifexpr.cond)
        then_block = self.new_block("then")
        else_block = self.new_block("else") if ifexpr.else_branch else None
        merge = self.new_block("ifMerge")
        if else_block: self.add_instr(BranchInstr(cond, then_block.name, else_block.name))
        else: self.add_instr(BranchInstr(cond, then_block.name, merge.name))
        self.current_func.blocks.append(then_block)
        self.current_block = then_block
        then_val = self.gen_expr(ifexpr.then_branch)
        result = None
        if then_val is not None and ifexpr.else_branch is not None:
            # 表达式位置：把两支的值写进同一个临时变量，merge 块返回它。
            result = self.new_temp("if_val")
            if isinstance(then_val.type, BaseType):
                result.type = then_val.type
            self.add_instr(StoreInstr(result, then_val))
        if not self.current_block.terminated(): self.add_instr(JumpInstr(merge.name))
        if else_block:
            self.current_func.blocks.append(else_block)
            self.current_block = else_block
            else_val = self.gen_expr(ifexpr.else_branch)
            if result is not None and else_val is not None:
                self.add_instr(StoreInstr(result, else_val))
            if not self.current_block.terminated(): self.add_instr(JumpInstr(merge.name))
        self.current_func.blocks.append(merge)
        self.current_block = merge
        return result

    def gen_loop(self, loop):
        header = self.new_block("loopHeader")
        body = self.new_block("loopBody")
        exit_block = self.new_block("loopExit")
        self.add_instr(JumpInstr(header.name))
        self.current_func.blocks.append(header)
        self.current_block = header
        self.add_instr(JumpInstr(body.name))
        self.current_func.blocks.append(body)
        self.current_block = body
        self.loop_stack.append((header, exit_block))
        self.continue_stack.append(header.name)
        self.gen_expr(loop.block)
        self.continue_stack.pop()
        self.loop_stack.pop()
        self.add_instr(JumpInstr(header.name))
        self.current_func.blocks.append(exit_block)
        self.current_block = exit_block
        return None

    def _emit_sequence_size(self, arr_var):
        # A fixed sequence [T; N] has its length in the type: no runtime memory
        # read is part of its semantics. Only a dynamic slice needs SeqLen.
        if isinstance(arr_var.type, BaseType) and arr_var.type.name == 'string':
            size = self.new_temp_var(VarKind.TEMP, BaseType('int'))
            self.add_instr(CallInstr('strlen', [arr_var], size))
            return size
        if isinstance(arr_var.type, ArrayType):
            size = self.new_temp_var(VarKind.TEMP, BaseType('int'))
            self.add_instr(ConstInstr(arr_var.type.size, 'int', size))
            return size
        size = self.new_temp_var(VarKind.TEMP, BaseType('int'))
        self.add_instr(SeqLenInstr(arr_var, size))
        return size

    def _iter_element_type(self, iter_expr):
        """Element type of a dynamic sequence expression, when statically known."""
        if isinstance(iter_expr, FieldAccess):
            struct_name = self._resolve_struct_name(iter_expr.object)
            if struct_name in self.struct_fields:
                for field_name, field_type in self.struct_fields[struct_name]:
                    if field_name == iter_expr.field and isinstance(field_type, (SliceType, ArrayType)):
                        return field_type.inner
        if isinstance(iter_expr, Ident):
            lv = self.local_vars.get(iter_expr.name)
            source_type = lv.type if lv and lv.type else None
            if source_type is None:
                sym = self.symtab.lookup(iter_expr.name)
                if sym:
                    source_type = sym.type
            if isinstance(source_type, (SliceType, ArrayType)):
                return source_type.inner
        return None

    def gen_for(self, for_expr):
        if isinstance(for_expr.iter, Literal) and for_expr.iter.kind == 'string':
            # Normalize a string literal to a local so the shared string-iteration
            # path (length + character extraction) applies unchanged.
            value = self.gen_expr(for_expr.iter)
            name = f'__for_str_{self.temp_counter}'
            var = IRVar(name, VarKind.LOCAL, BaseType('string'))
            self.local_vars[name] = var
            self.add_instr(AllocInstr(BaseType('string'), var))
            self.add_instr(StoreInstr(var, value))
            for_expr.iter = Ident(name)
        if isinstance(for_expr.iter, RangeExpr):
            start = self.gen_expr(for_expr.iter.start)
            end = self.gen_expr(for_expr.iter.end)
            i_var = IRVar(for_expr.var, VarKind.LOCAL, BaseType('int'))
            self.local_vars[for_expr.var] = i_var
            self.add_instr(AllocInstr(BaseType('int'), i_var))
            self.add_instr(StoreInstr(i_var, start))
            header = self.new_block("forHeader")
            body = self.new_block("forBody")
            step_block = self.new_block("forStep")
            exit_block = self.new_block("forExit")
            self.add_instr(JumpInstr(header.name))
            self.current_func.blocks.append(header)
            self.current_block = header
            i_val = self.new_temp()
            self.add_instr(LoadInstr(i_var, i_val))
            cmp = self.new_temp()
            bound_op = '>' if getattr(for_expr.iter, 'inclusive', False) else '>='
            self.add_instr(BinaryInstr(bound_op, i_val, end, cmp))
            self.add_instr(BranchInstr(cmp, exit_block.name, body.name))
            self.current_func.blocks.append(body)
            self.current_block = body
            # `next` must re-run the increment; it lives in its own block.
            self.loop_stack.append((step_block, exit_block))
            self.gen_expr(for_expr.block)
            self.loop_stack.pop()
            if not self.current_block.terminated():
                self.add_instr(JumpInstr(step_block.name))
            self.current_func.blocks.append(step_block)
            self.current_block = step_block
            i_val2 = self.new_temp()
            self.add_instr(LoadInstr(i_var, i_val2))
            one = self.new_temp()
            self.add_instr(ConstInstr(1, 'int', one))
            inc = self.new_temp()
            self.add_instr(BinaryInstr('+', i_val2, one, inc))
            self.add_instr(StoreInstr(i_var, inc))
            self.add_instr(JumpInstr(header.name))
            self.current_func.blocks.append(exit_block)
            self.current_block = exit_block
            return None
        elif isinstance(for_expr.iter, (FieldAccess, Index, Call, ArrayLit)):
            arr_var = self.gen_expr(for_expr.iter)
            size_val = self._emit_sequence_size(arr_var)
            idx_var = IRVar(f'__{for_expr.var}_idx', VarKind.LOCAL, BaseType('int'))
            self.local_vars[f'__{for_expr.var}_idx'] = idx_var
            self.add_instr(AllocInstr(BaseType('int'), idx_var))
            zero = self.new_temp(); self.add_instr(ConstInstr(0, 'int', zero)); self.add_instr(StoreInstr(idx_var, zero))
            element_type = None
            if isinstance(arr_var.type, (SliceType, ArrayType)):
                element_type = arr_var.type.inner
            if element_type is None:
                element_type = self._iter_element_type(for_expr.iter)
            if element_type is None:
                element_type = BaseType('int')
            val_var = IRVar(for_expr.var, VarKind.LOCAL, element_type)
            self.local_vars[for_expr.var] = val_var
            self.add_instr(AllocInstr(BaseType('int'), val_var))
            header = self.new_block("forHeader"); body = self.new_block("forBody"); exit_block = self.new_block("forExit")
            self.add_instr(JumpInstr(header.name)); self.current_func.blocks.append(header); self.current_block = header
            idx_val = self.new_temp(); self.add_instr(LoadInstr(idx_var, idx_val))
            cmp = self.new_temp(); self.add_instr(BinaryInstr('>=', idx_val, size_val, cmp))
            self.add_instr(BranchInstr(cmp, exit_block.name, body.name))
            self.current_func.blocks.append(body); self.current_block = body
            step_block = self.new_block("forStep")
            self.current_func.blocks.append(step_block)
            self.loop_stack.append((header, exit_block))
            self.continue_stack.append(step_block.name)
            idx2 = self.new_temp(); self.add_instr(LoadInstr(idx_var, idx2))
            elem = self.new_temp(); self.add_instr(LoadIndexVarInstr(arr_var, idx2, elem))
            self.add_instr(StoreInstr(val_var, elem))
            self.gen_expr(for_expr.block)
            self.continue_stack.pop()
            self.loop_stack.pop()
            if not self.current_block.terminated():
                self.add_instr(JumpInstr(step_block.name))
            self.current_block = step_block
            idx3 = self.new_temp(); self.add_instr(LoadInstr(idx_var, idx3))
            one = self.new_temp(); self.add_instr(ConstInstr(1, 'int', one))
            inc = self.new_temp(); self.add_instr(BinaryInstr('+', idx3, one, inc))
            self.add_instr(StoreInstr(idx_var, inc))
            self.add_instr(JumpInstr(header.name))
            self.current_func.blocks.append(exit_block); self.current_block = exit_block
            return None
        elif isinstance(for_expr.iter, Ident):
            arr_var = self.gen_ident(for_expr.iter)
            arr_type = None
            lv = self.local_vars.get(for_expr.iter.name)
            if lv and lv.type and isinstance(lv.type, ArrayType):
                arr_type = lv.type
            if arr_type is None:
                sym = self.symtab.lookup(for_expr.iter.name)
                if sym and sym.type and isinstance(sym.type, ArrayType):
                    arr_type = sym.type
            source_type = None
            if lv and lv.type:
                source_type = lv.type
            if source_type is None:
                sym = self.symtab.lookup(for_expr.iter.name)
                if sym:
                    source_type = sym.type
            if arr_type is None and isinstance(source_type, BaseType) and source_type.name == 'string':
                # Strings iterate by character (a one-character string per step): length via strlen,
                # byte via textByteAt, character value via chr.
                size_val = self.new_temp_var(VarKind.TEMP, BaseType('int'))
                self.add_instr(CallInstr('strlen', [arr_var], size_val))
                idx_var = IRVar(f'__{for_expr.var}_idx', VarKind.LOCAL, BaseType('int'))
                self.local_vars[f'__{for_expr.var}_idx'] = idx_var
                self.add_instr(AllocInstr(BaseType('int'), idx_var))
                zero = self.new_temp(); self.add_instr(ConstInstr(0, 'int', zero)); self.add_instr(StoreInstr(idx_var, zero))
                val_var = IRVar(for_expr.var, VarKind.LOCAL, BaseType('string'))
                self.local_vars[for_expr.var] = val_var
                self.add_instr(AllocInstr(BaseType('string'), val_var))
                header = self.new_block("forHeader"); body = self.new_block("forBody"); exit_block = self.new_block("forExit")
                self.add_instr(JumpInstr(header.name)); self.current_func.blocks.append(header); self.current_block = header
                idx_val = self.new_temp(); self.add_instr(LoadInstr(idx_var, idx_val))
                cmp = self.new_temp(); self.add_instr(BinaryInstr('>=', idx_val, size_val, cmp))
                self.add_instr(BranchInstr(cmp, exit_block.name, body.name))
                self.current_func.blocks.append(body); self.current_block = body
                step_block = self.new_block("forStep")
                self.current_func.blocks.append(step_block)
                self.loop_stack.append((header, exit_block))
                self.continue_stack.append(step_block.name)
                idx2 = self.new_temp(); self.add_instr(LoadInstr(idx_var, idx2))
                byte = self.new_temp_var(VarKind.TEMP, BaseType('int')); self.add_instr(CallInstr('textByteAt', [arr_var, idx2], byte))
                char = self.new_temp_var(VarKind.TEMP, BaseType('string')); self.add_instr(CallInstr('chr', [byte], char))
                self.add_instr(StoreInstr(val_var, char))
                self.gen_expr(for_expr.block)
                self.continue_stack.pop()
                self.loop_stack.pop()
                if not self.current_block.terminated():
                    self.add_instr(JumpInstr(step_block.name))
                self.current_block = step_block
                idx3 = self.new_temp(); self.add_instr(LoadInstr(idx_var, idx3))
                one = self.new_temp(); self.add_instr(ConstInstr(1, 'int', one))
                inc = self.new_temp(); self.add_instr(BinaryInstr('+', idx3, one, inc))
                self.add_instr(StoreInstr(idx_var, inc))
                self.add_instr(JumpInstr(header.name))
                self.current_func.blocks.append(exit_block); self.current_block = exit_block
                return None
            if arr_type is None:
                # A dynamic sequence (a `[T]` value) has no compile-time length:
                # ask the runtime. Its element type is carried when the source
                # type is known so record-field access resolves by name.
                size_val = self.new_temp_var(VarKind.TEMP, BaseType('int'))
                size_val = self._emit_sequence_size(arr_var)
                idx_var = IRVar(f'__{for_expr.var}_idx', VarKind.LOCAL, BaseType('int'))
                self.local_vars[f'__{for_expr.var}_idx'] = idx_var
                self.add_instr(AllocInstr(BaseType('int'), idx_var))
                zero = self.new_temp(); self.add_instr(ConstInstr(0, 'int', zero)); self.add_instr(StoreInstr(idx_var, zero))
                element_type = self._iter_element_type(for_expr.iter)
                if element_type is None:
                    element_type = BaseType('int')
                val_var = IRVar(for_expr.var, VarKind.LOCAL, element_type)
                self.local_vars[for_expr.var] = val_var
                self.add_instr(AllocInstr(BaseType('int'), val_var))
                header = self.new_block("forHeader"); body = self.new_block("forBody"); exit_block = self.new_block("forExit")
                self.add_instr(JumpInstr(header.name)); self.current_func.blocks.append(header); self.current_block = header
                idx_val = self.new_temp(); self.add_instr(LoadInstr(idx_var, idx_val))
                cmp = self.new_temp(); self.add_instr(BinaryInstr('>=', idx_val, size_val, cmp))
                self.add_instr(BranchInstr(cmp, exit_block.name, body.name))
                self.current_func.blocks.append(body); self.current_block = body
                step_block = self.new_block("forStep")
                self.current_func.blocks.append(step_block)
                self.loop_stack.append((header, exit_block))
                self.continue_stack.append(step_block.name)
                idx2 = self.new_temp(); self.add_instr(LoadInstr(idx_var, idx2))
                elem = self.new_temp(); self.add_instr(LoadIndexVarInstr(arr_var, idx2, elem))
                self.add_instr(StoreInstr(val_var, elem))
                self.gen_expr(for_expr.block)
                self.continue_stack.pop()
                self.loop_stack.pop()
                if not self.current_block.terminated():
                    self.add_instr(JumpInstr(step_block.name))
                self.current_block = step_block
                idx3 = self.new_temp(); self.add_instr(LoadInstr(idx_var, idx3))
                one = self.new_temp(); self.add_instr(ConstInstr(1, 'int', one))
                inc = self.new_temp(); self.add_instr(BinaryInstr('+', idx3, one, inc))
                self.add_instr(StoreInstr(idx_var, inc))
                self.add_instr(JumpInstr(header.name))
                self.current_func.blocks.append(exit_block); self.current_block = exit_block
                return None
            size = arr_type.size
            elem_type = arr_type.inner
            idx_var = IRVar(f'__{for_expr.var}_idx', VarKind.LOCAL, BaseType('int'))
            self.local_vars[f'__{for_expr.var}_idx'] = idx_var
            self.add_instr(AllocInstr(BaseType('int'), idx_var))
            zero = self.new_temp()
            self.add_instr(ConstInstr(0, 'int', zero))
            self.add_instr(StoreInstr(idx_var, zero))
            val_var = IRVar(for_expr.var, VarKind.LOCAL, elem_type)
            self.local_vars[for_expr.var] = val_var
            self.add_instr(AllocInstr(elem_type, val_var))
            header = self.new_block("forHeader")
            body = self.new_block("forBody")
            exit_block = self.new_block("forExit")
            self.add_instr(JumpInstr(header.name))
            self.current_func.blocks.append(header)
            self.current_block = header
            idx_val = self.new_temp()
            self.add_instr(LoadInstr(idx_var, idx_val))
            size_const = self.new_temp()
            self.add_instr(ConstInstr(size, 'int', size_const))
            cmp = self.new_temp()
            self.add_instr(BinaryInstr('>=', idx_val, size_const, cmp))
            self.add_instr(BranchInstr(cmp, exit_block.name, body.name))
            self.current_func.blocks.append(body)
            self.current_block = body
            step_block = self.new_block("forStep")
            self.current_func.blocks.append(step_block)
            self.loop_stack.append((header, exit_block))
            self.continue_stack.append(step_block.name)
            idx2 = self.new_temp()
            self.add_instr(LoadInstr(idx_var, idx2))
            elem = self.new_temp()
            self.add_instr(LoadIndexVarInstr(arr_var, idx2, elem))
            self.add_instr(StoreInstr(val_var, elem))
            self.gen_expr(for_expr.block)
            self.continue_stack.pop()
            self.loop_stack.pop()
            if not self.current_block.terminated():
                self.add_instr(JumpInstr(step_block.name))
            self.current_block = step_block
            idx3 = self.new_temp()
            self.add_instr(LoadInstr(idx_var, idx3))
            one = self.new_temp()
            self.add_instr(ConstInstr(1, 'int', one))
            inc = self.new_temp()
            self.add_instr(BinaryInstr('+', idx3, one, inc))
            self.add_instr(StoreInstr(idx_var, inc))
            if not self.current_block.terminated():
                self.add_instr(JumpInstr(header.name))
            self.current_func.blocks.append(exit_block)
            self.current_block = exit_block
            return None
        else:
            raise NotImplementedError(f"for over {type(for_expr.iter)}")

    def gen_match(self, match):
        val = self.gen_expr(match.expr)
        merge = self.new_block("matchMerge")
        result_var = self.new_temp()

        for i, arm in enumerate(match.arms):
            next_block = merge if i == len(match.arms)-1 else self.new_block("matchNext")
            then_block = self.new_block("matchThen")

            if isinstance(arm.pattern, Wildcard):
                self.add_instr(JumpInstr(then_block.name))
            elif isinstance(arm.pattern, EnumPattern):
                variant_name = arm.pattern.path[-1]
                variant_field = self.new_temp()
                self.add_instr(LoadFieldInstr(val, '__variant', variant_field))
                variant_const = self.new_temp()
                self.add_instr(ConstInstr(variant_name, 'string', variant_const))
                cmp = self.new_temp()
                self.add_instr(BinaryInstr('==', variant_field, variant_const, cmp))
                self.add_instr(BranchInstr(cmp, then_block.name, next_block.name))
            else:
                raise NotImplementedError(f"pattern {type(arm.pattern)}")

            self.current_func.blocks.append(then_block)
            self.current_block = then_block

            if isinstance(arm.pattern, EnumPattern) and arm.pattern.args:
                for idx, subpat in enumerate(arm.pattern.args):
                    if isinstance(subpat, IdentPattern):
                        field_dest = self.new_temp()
                        self.add_instr(LoadFieldInstr(val, f'_field_{idx}', field_dest, field_index=idx + 1))
                        self.local_vars[subpat.name] = field_dest
                    elif isinstance(subpat, Wildcard): pass

            body_val = self.gen_expr(arm.body)
            if body_val:
                self.add_instr(StoreInstr(result_var, body_val))
            if not self.current_block.terminated():
                self.add_instr(JumpInstr(merge.name))

            if i < len(match.arms) - 1:
                self.current_func.blocks.append(next_block)
                self.current_block = next_block

        self.current_func.blocks.append(merge)
        self.current_block = merge
        return result_var

    def gen_return(self, ret):
        if ret.value:
            val = self.gen_expr(ret.value)
            expected = getattr(self.current_func, 'return_type', None)
            val = self._coerce_optional_value(val, expected, ret.value)
            self.add_instr(ReturnInstr(val))
        else:
            self.add_instr(ReturnInstr(None))
        return None

    def _optional_needs_box(self, optional_type):
        if not isinstance(optional_type, OptionalType):
            return False
        inner = optional_type.inner
        return (isinstance(inner, BaseType)
                and inner.name in ('int', 'bool', 'dex', 'char'))

    def _optional_sentinel(self):
        if self.optional_sentinel is None:
            self.optional_sentinel = IRVar('_g_v6_optional_zero', VarKind.GLOBAL, BaseType('int'))
            self.mod.globals.append(self.optional_sentinel)
        sentinel = self.new_temp()
        sentinel.type = BaseType('int')
        self.add_instr(OptionalSentinelInstr(sentinel))
        return sentinel

    def _box_optional(self, value, optional_type=None):
        # An optional is one word: the sentinel object for `none`, otherwise the
        # payload itself. So boxing needs no conversion — the value already is the
        # representation. The old branch compared against integer zero and rewrote
        # zero to the sentinel, which made `Some(0)` indistinguishable from `none`
        # and broke every `int?` that legitimately carries index 0.
        return value

    def _unbox_optional(self, value):
        if not (value is not None and isinstance(value.type, OptionalType)
                and self._optional_needs_box(value.type)):
            return value
        inner = value.type.inner if value.type.inner is not None else BaseType('int')
        result = self.new_temp()
        result.type = inner
        zero = self.new_temp()
        self.add_instr(ConstInstr(0, 'int', zero))
        self.add_instr(StoreInstr(result, zero))
        sentinel = self._optional_sentinel()
        is_sentinel = self.new_temp()
        is_sentinel.type = BaseType('bool')
        self.add_instr(BinaryInstr('==', value, sentinel, is_sentinel))
        load_block = self.new_block("optionalValue")
        end_block = self.new_block("optionalUnboxEnd")
        self.add_instr(BranchInstr(is_sentinel, end_block.name, load_block.name))
        self.current_func.blocks.append(load_block)
        self.current_block = load_block
        self.add_instr(StoreInstr(result, value))
        self.add_instr(JumpInstr(end_block.name))
        self.current_func.blocks.append(end_block)
        self.current_block = end_block
        return result

    def _coerce_optional_value(self, value, expected_type, source_expr=None):
        if value is None:
            return value
        if not isinstance(expected_type, OptionalType):
            if (isinstance(expected_type, BaseType)
                    and expected_type.name in ('int', 'bool', 'dex', 'char')
                    and isinstance(value.type, OptionalType)
                    and self._optional_needs_box(value.type)):
                return self._unbox_optional(value)
            return value
        if isinstance(value.type, OptionalType):
            return value
        if source_expr is not None:
            source_type = getattr(source_expr, '_type', None)
            if isinstance(source_type, OptionalType):
                return value
            if isinstance(source_expr, Literal) and source_expr.kind == 'none':
                return value
            # Legacy sources use bool returns where an `int?` is declared;
            # false meant none and true meant Some(1) under the old raw
            # representation. Preserve that shape instead of boxing false.
            if (isinstance(source_type, BaseType) and source_type.name == 'bool'
                    and isinstance(expected_type.inner, BaseType)
                    and expected_type.inner.name == 'int'):
                result = self.new_temp()
                result.type = expected_type
                zero = self.new_temp()
                self.add_instr(ConstInstr(0, 'int', zero))
                self.add_instr(StoreInstr(result, zero))
                present = self.new_temp()
                present.type = BaseType('bool')
                self.add_instr(BinaryInstr('!=', value, zero, present))
                box_block = self.new_block("optionalBoolSome")
                end_block = self.new_block("optionalBoolEnd")
                self.add_instr(BranchInstr(present, box_block.name, end_block.name))
                self.current_func.blocks.append(box_block)
                self.current_block = box_block
                boxed = self._box_optional(value, expected_type)
                self.add_instr(StoreInstr(result, boxed))
                self.add_instr(JumpInstr(end_block.name))
                self.current_func.blocks.append(end_block)
                self.current_block = end_block
                return result
        return self._box_optional(value, expected_type)

    def _coerce_call_args(self, values, exprs, param_types):
        coerced = []
        for value, expr, (name, typ) in zip(values, exprs, param_types):
            coerced.append(self._coerce_optional_value(value, typ, expr))
        return coerced

    def gen_let(self, let):
        # If batch declaration with multiple names, generate each
        if len(let.names) > 1:
            results = []
            for i, name in enumerate(let.names):
                val = let.values[i] if i < len(let.values) else None
                sub_let = LetStmt(names=[name], tags=let.tags, type_=let.type_, values=[val] if val else [])
                results.append(self.gen_let(sub_let))
            return results[-1] if results else None

        name = let.names[0]
        val_expr = let.values[0] if let.values else None
        val_ir = self.gen_expr(val_expr) if val_expr else None
        typ = let.type_ or (getattr(val_expr, '_type', None) if val_expr is not None else None)
        if typ is None and val_expr is not None:
            if isinstance(val_expr, StructLit): typ = PathType(val_expr.path)
            elif isinstance(val_expr, TupleLit):
                typ = TupleType([self._resolve_expr_type(e) or BaseType('int') for e in val_expr.elements])
            elif isinstance(val_expr, ArrayLit):
                if val_ir is not None and isinstance(val_ir.type, (ArrayType, SliceType)):
                    typ = val_ir.type
                elif val_expr.elements:
                    first = val_expr.elements[0]
                    if isinstance(first, Literal):
                        kind_map = {'int':'int','dex':'dex','bool':'bool','string':'string','char':'char','unit':'unit'}
                        elem_t = BaseType(kind_map.get(first.kind, 'unit'))
                    else:
                        elem_t = BaseType('unit')
                    typ = ArrayType(elem_t, len(val_expr.elements))
                else:
                    typ = SliceType(None)
            elif isinstance(val_expr, Literal):
                kind_map = {'int':'int','dex':'dex','bool':'bool','string':'string','char':'char','unit':'unit'}
                typ = BaseType(kind_map.get(val_expr.kind,'unit'))
            elif isinstance(val_expr, Index):
                # Infer type from array element type (e.g., g_ast[node] -> ASTNode)
                arr_obj = val_expr.object
                if isinstance(arr_obj, Ident):
                    arr_sym = self.symtab.lookup(arr_obj.name)
                    if arr_sym and isinstance(arr_sym.type, (ArrayType, SliceType)):
                        typ = arr_sym.type.inner
                    elif arr_sym and arr_sym.ir_var and isinstance(arr_sym.ir_var.type, (ArrayType, SliceType)):
                        typ = arr_sym.ir_var.type.inner
                    else:
                        lv = self.local_vars.get(arr_obj.name)
                        if lv and isinstance(lv.type, (ArrayType, SliceType)):
                            typ = lv.type.inner
                if typ is None or isinstance(typ, BaseType) and typ.name == 'unit':
                    arr_type = self._resolve_expr_type(arr_obj)
                    if isinstance(arr_type, (ArrayType, SliceType)):
                        typ = arr_type.inner
                if typ is None:
                    typ = BaseType('unit')
            elif isinstance(val_expr, Call):
                # Infer return type from function symbol
                if isinstance(val_expr.func, Ident):
                    func_sym = self.symtab.lookup(val_expr.func.name)
                    if func_sym and func_sym.type:
                        typ = func_sym.type
                if typ is None:
                    typ = BaseType('int')
            else:
                if val_ir is not None and val_ir.type is not None:
                    typ = val_ir.type
                else:
                    typ = BaseType('unit')
        if typ is None and val_ir is not None and val_ir.type is not None:
            typ = val_ir.type
        if typ is None:
            typ = BaseType('unit')
        val_ir = self._coerce_optional_value(val_ir, typ, val_expr)
        var_ir = IRVar(name, VarKind.LOCAL, typ)
        self.add_instr(AllocInstr(typ, var_ir))
        if val_ir:
            self.add_instr(StoreInstr(var_ir, val_ir))
        if 'apx' in (let.tags or []):
            # apx 标签：纯注解——发射 ApproxInstr（无操作数），后端可忽略
            self.add_instr(ApproxInstr())
        self.local_vars[name] = var_ir
        return var_ir

    def gen_break(self):
        if not self.loop_stack:
            return None
        _, exit_block = self.loop_stack[-1]
        self.add_instr(JumpInstr(exit_block.name))
    def gen_continue(self):
        if not self.loop_stack:
            # A `next` outside a loop has no target; in the bootstrap adaptation it is a no-op so flow
            # continues after the construct that contained it. The self-hosted frontend diagnoses it.
            return None
        header, _ = self.loop_stack[-1]
        target = self.continue_stack[-1] if self.continue_stack else header.name
        self.add_instr(JumpInstr(target))

    def _get_func_name(self, expr):
        if isinstance(expr, Ident): return expr.name
        if isinstance(expr, PathType): return '::'.join(expr.path)
        return 'unknown'
