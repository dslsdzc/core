from corec.ir.coreir import *
from corec.syntax.ast import ArrayType, PathType, BaseType


# ── dex 定点精确运算（数值迁移 Task 4）──
# dex 值 = 缩放整数（Dex，S = 10^6）。运算规则与自举侧一致：
#   加减：缩放整数直接运算；乘法：(a·b)/S；除法：(a·S)/b（向零截断）
#   比较：缩放整数比较；int 操作数先 ×S 对齐（与自举侧 ir_gen 隐式缩放一致）
def _trunc_div(a, b):
    """向零截断除法（与 C/x86 idiv、自举侧一致——Python // 是向下取整）"""
    q = abs(a) // abs(b)
    if (a < 0) != (b < 0):
        q = -q
    return q


def _dex_str(v):
    """缩放整数 → 十进制字符串（去尾零）：3140000 → "3.14"、6000000 → "6"."""
    neg = v < 0
    n = abs(v)
    ip, fp = n // DEX_SCALE, n % DEX_SCALE
    s = '-' if neg else ''
    s += str(ip)
    if fp:
        s += '.' + str(fp).rjust(6, '0').rstrip('0')
    return s

_OPTIONAL_SENTINEL = object()


class Interpreter:
    def __init__(self, module):
        self.module = module
        self.funcs = {f.name: f for f in module.functions}
        self.vars = {}
        self.func_addrs = {index + 1: name for index, name in enumerate(self.funcs)}
        self.func_addr_of = {name: index for index, name in self.func_addrs.items()}
        # Initialize global constants
        for g in module.globals:
            val = getattr(g, 'constant_value', None)
            if val is not None:
                self.vars[id(g)] = val
            else:
                typ = g.type
                if isinstance(typ, ArrayType):
                    self.vars[id(g)] = [None] * typ.size
                elif isinstance(typ, PathType):
                    self.vars[id(g)] = {}
                else:
                    self.vars[id(g)] = self._default_for_type(typ)

    @staticmethod
    def _default_for_type(typ):
        from corec.syntax.ast import BaseType
        if isinstance(typ, BaseType):
            if typ.name == 'int': return 0
            if typ.name == 'dex': return Dex(0)
            if typ.name == 'bool': return False
            if typ.name == 'string': return ''
            if typ.name == 'char': return '\x00'
        return None

    # Built-in functions that are handled directly in Python
    builtins = {}

    @staticmethod
    def _div_trunc(a, b):
        """整数除法向零截断（对照 ELF idiv / CompCert Z.quot；Python // 是向下取整）"""
        if b == 0:
            raise ZeroDivisionError("integer division by zero")
        q = abs(a) // abs(b)
        return -q if (a < 0) != (b < 0) else q

    @staticmethod
    def _mod_trunc(a, b):
        """整数余数符号随被除数（对照 ELF idiv / CompCert Z.rem；Python % 余数符号随除数）"""
        if b == 0:
            raise ZeroDivisionError("integer modulo by zero")
        return a - Interpreter._div_trunc(a, b) * b

    def run(self, entry_func, args):
        func = self.funcs[entry_func]
        self.vars.clear()
        # Re-initialize globals with type awareness
        for g in self.module.globals:
            val = getattr(g, 'constant_value', None)
            if val is not None:
                self.vars[id(g)] = val
            else:
                typ = g.type
                if isinstance(typ, ArrayType):
                    sz = typ.size if typ.size is not None else 0
                    self.vars[id(g)] = [None] * sz
                elif isinstance(typ, PathType):
                    self.vars[id(g)] = {}
                else:
                    self.vars[id(g)] = self._default_for_type(typ)
        for i, param in enumerate(func.params):
            self.vars[id(param)] = args[i]
        return self.run_func(func)

    def run_func(self, func):
        self.current_func_name = func.name
        block = func.entry
        max_steps = 1000000
        step = 0
        while block is not None and step < max_steps:
            step += 1
            result = self.exec_block(block)
            if isinstance(result, tuple):
                block_name, ret_val = result
                if block_name is None:
                    return ret_val
                block = next((b for b in func.blocks if b.name == block_name), None)
                if block is None:
                    raise RuntimeError(f"Block {block_name} not found")
            else:
                break
        if step >= max_steps:
            raise RuntimeError(f"Max steps exceeded in {func.name} ({step} steps)")
        return None

    def exec_block(self, block):
        for instr in block.instrs:
            result = self._exec_one(instr)
            if result is not None:
                return result
        return None

    def _exec_one(self, instr):
        if isinstance(instr, ConstInstr):
            val = instr.value
            if instr.type == 'int':
                val = int(val) if isinstance(val, str) else val
            elif instr.type == 'dex':
                val = Dex(int(val)) if isinstance(val, str) else Dex(val)
            # string, char, bool: keep original value
            self.vars[id(instr.dest)] = val
        elif isinstance(instr, BinaryInstr):
            left_raw = self.vars.get(id(instr.left))
            right_raw = self.vars.get(id(instr.right))
            if instr.op in ('raw_eq', 'raw_ne'):
                # Enum variant tags are interned names in both representations;
                # compare them as words without user-level string dispatch.
                same = 1 if left_raw == right_raw else 0
                self.vars[id(instr.dest)] = same if instr.op == 'raw_eq' else 1 - same
                return
            if instr.op == '+':
                if isinstance(left_raw, str) or isinstance(right_raw, str):
                    res = str(left_raw) + str(right_raw)
                    self.vars[id(instr.dest)] = res
                    return
            left = self._to_value(left_raw)
            right = self._to_value(right_raw)
            # dex 精确运算：缩放整数算术（int 操作数 ×S 对齐——与自举侧隐式缩放一致）
            if isinstance(left, Dex) or isinstance(right, Dex):
                if not isinstance(left, Dex): left = Dex(left * DEX_SCALE)
                if not isinstance(right, Dex): right = Dex(right * DEX_SCALE)
                if instr.op == '+': res = Dex(left + right)
                elif instr.op == '-': res = Dex(left - right)
                elif instr.op == '*': res = Dex((left * right) // DEX_SCALE)
                elif instr.op == '/': res = Dex(_trunc_div(left * DEX_SCALE, right))
                elif instr.op == '%':
                    # a mod b = a - trunc(a/b)·b（截断除法恒等式；缩放形式）
                    q = _trunc_div(left * DEX_SCALE, right)
                    res = Dex(left - _trunc_div(q, DEX_SCALE) * right)
                elif instr.op == '>': res = 1 if left > right else 0
                elif instr.op == '<': res = 1 if left < right else 0
                elif instr.op == '>=': res = 1 if left >= right else 0
                elif instr.op == '<=': res = 1 if left <= right else 0
                elif instr.op == '==': res = 1 if left == right else 0
                elif instr.op == '!=': res = 1 if left != right else 0
                else: raise NotImplementedError(f"dex op {instr.op}")
                self.vars[id(instr.dest)] = res
                return
            if instr.op == '+': res = left + right
            elif instr.op == '-': res = left - right
            elif instr.op == '*': res = left * right
            elif instr.op == '/':
                if isinstance(left, int) and isinstance(right, int):
                    # 向零截断（对照 ELF idiv / CompCert Z.quot——Python // 向下取整，负操作数方向错）
                    res = self._div_trunc(left, right)
                else:
                    res = left / right
            elif instr.op == '>': res = left > right
            elif instr.op == '<': res = left < right
            elif instr.op == '>=': res = left >= right
            elif instr.op == '<=': res = left <= right
            elif instr.op == '==': res = left == right
            elif instr.op == '!=': res = left != right
            elif instr.op == '&&': res = left and right
            elif instr.op == '||': res = left or right
            elif instr.op == '|': res = left | right
            elif instr.op == '&': res = left & right
            elif instr.op == '%':
                if isinstance(left, int) and isinstance(right, int):
                    # 余数符号随被除数（对照 ELF idiv / CompCert Z.rem——Python % 余数符号随除数）
                    res = self._mod_trunc(left, right)
                else:
                    res = left % right
            else: raise NotImplementedError(f"op {instr.op}")
            self.vars[id(instr.dest)] = res
        elif isinstance(instr, UnaryInstr):
            op_val = self.vars.get(id(instr.operand))
            if instr.op == '-':
                res = Dex(-op_val) if isinstance(op_val, Dex) else -op_val
            elif instr.op == '!': res = not op_val
            else: raise NotImplementedError(f"unary op {instr.op}")
            self.vars[id(instr.dest)] = res
        elif isinstance(instr, CallInstr):
            # Handle built-in functions
            if instr.func == 'strlen':
                s = self.vars.get(id(instr.args[0]), '')
                if instr.dest:
                    self.vars[id(instr.dest)] = len(s)
                return
            if instr.func == 'core_arr_concat2':
                left = self.vars.get(id(instr.args[0])) or []
                right = self.vars.get(id(instr.args[1])) or []
                if instr.dest:
                    self.vars[id(instr.dest)] = list(left) + list(right)
                return
            if instr.func == 'str_get':
                s = self.vars.get(id(instr.args[0]), '')
                idx = self.vars.get(id(instr.args[1]), 0)
                if instr.dest:
                    ch = s[idx] if 0 <= idx < len(s) else '\x00'
                    self.vars[id(instr.dest)] = ch
                return
            if instr.func == 'substr':
                s = self.vars.get(id(instr.args[0]), '')
                start = self.vars.get(id(instr.args[1]), 0)
                length = self.vars.get(id(instr.args[2]), 0)
                if instr.dest:
                    self.vars[id(instr.dest)] = s[start:start+length]
                return
            if instr.func == 'intStr':
                i = self.vars.get(id(instr.args[0]), 0)
                if instr.dest:
                    self.vars[id(instr.dest)] = str(i)
                return
            if instr.func == 'concat':
                s = self.vars.get(id(instr.args[0]), '')
                c = self.vars.get(id(instr.args[1]), '')
                if instr.dest:
                    self.vars[id(instr.dest)] = s + c
                return
            if instr.func == 'intStr':
                i = self.vars.get(id(instr.args[0]), 0)
                if instr.dest:
                    self.vars[id(instr.dest)] = str(i)
                return
            if instr.func == 'atoi':
                s = self.vars.get(id(instr.args[0]), '0')
                if instr.dest:
                    try:
                        self.vars[id(instr.dest)] = int(s)
                    except:
                        self.vars[id(instr.dest)] = 0
                return
            if instr.func == 'streq':
                a = self.vars.get(id(instr.args[0]), '')
                b = self.vars.get(id(instr.args[1]), '')
                if instr.dest:
                    self.vars[id(instr.dest)] = 1 if a == b else 0
                return
            if instr.func == 'strcmp':
                a = self.vars.get(id(instr.args[0]), '')
                b = self.vars.get(id(instr.args[1]), '')
                if instr.dest:
                    if a < b: self.vars[id(instr.dest)] = -1
                    elif a > b: self.vars[id(instr.dest)] = 1
                    else: self.vars[id(instr.dest)] = 0
                return
            if instr.func == 'get_char':
                s = self.vars.get(id(instr.args[0]), '')
                idx = self.vars.get(id(instr.args[1]), 0)
                if instr.dest:
                    if isinstance(s, str) and 0 <= idx < len(s):
                        self.vars[id(instr.dest)] = s[idx]
                    elif isinstance(s, list) and 0 <= idx < len(s):
                        self.vars[id(instr.dest)] = chr(s[idx] & 0xFF)
                    else:
                        self.vars[id(instr.dest)] = ''
                return
            if instr.func in ('print', 'println'):
                is_println = instr.func == 'println'
                for a in instr.args:
                    s = self.vars.get(id(a), '')
                    if isinstance(s, Dex):
                        s = _dex_str(s)          # 定点 → 十进制（去尾零）
                    elif isinstance(s, int):
                        s = str(s)
                    elif not isinstance(s, str):
                        s = str(s)
                    print(s, end='')
                if is_println:
                    print()
                return
            if instr.func == 'format':
                fmt = self.vars.get(id(instr.args[0]), '')
                parts = []
                arg_idx = 1
                i = 0
                while i < len(fmt):
                    if i + 1 < len(fmt) and fmt[i:i+2] == '{}':
                        if arg_idx < len(instr.args):
                            val = self.vars.get(id(instr.args[arg_idx]), '')
                            if isinstance(val, Dex):
                                val = _dex_str(val)   # 定点 → 十进制
                            elif isinstance(val, int):
                                val = str(val)
                            parts.append(str(val))
                            arg_idx += 1
                        else:
                            parts.append('{}')
                        i += 2
                    else:
                        # Handle {name} style (Rust named placeholder) — skip unknown
                        if fmt[i] == '{':
                            close = fmt.find('}', i)
                            if close >= 0:
                                parts.append(fmt[i:close+1])
                                i = close + 1
                                continue
                        parts.append(fmt[i])
                        i += 1
                result = ''.join(parts)
                if instr.dest:
                    self.vars[id(instr.dest)] = result
                return
            if instr.func == 'get_arg':
                import os
                n = self.vars.get(id(instr.args[0]), 0)
                if instr.dest:
                    argv = getattr(self, '_argv', [])
                    self.vars[id(instr.dest)] = argv[n] if 0 <= n < len(argv) else ''
                return
            if instr.func == 'readFile':
                path = self.vars.get(id(instr.args[0]), '')
                if instr.dest:
                    try:
                        with open(path, 'r') as f:
                            self.vars[id(instr.dest)] = f.read()
                    except:
                        self.vars[id(instr.dest)] = ''
                return
            if instr.func == 'writeFile':
                path = self.vars.get(id(instr.args[0]), '')
                content = self.vars.get(id(instr.args[1]), '')
                if instr.dest:
                    try:
                        with open(path, 'w') as f:
                            self.vars[id(instr.dest)] = f.write(content)
                    except:
                        self.vars[id(instr.dest)] = -1
                return
            if instr.func == 'syscall3' or instr.func == 'syscall4':
                nr = self.vars.get(id(instr.args[0]), 0)
                a1 = self.vars.get(id(instr.args[1]), 0)
                a2 = self.vars.get(id(instr.args[2]), 0)
                a3 = self.vars.get(id(instr.args[3])) if len(instr.args) > 3 else 0
                import os
                result = -1
                if nr == 2:  # sys_open(path, flags, mode)
                    # a1=path (string), a2=flags (int), a3=mode (int)
                    try:
                        result = os.open(a1, a2, a3)
                    except OSError:
                        result = -1
                elif nr == 1:  # sys_write(fd, buf, count)
                    # a1=fd (int), a2=buf (list of byte values), a3=count (int)
                    fd = a1
                    if isinstance(a2, list):
                        buf_bytes = bytes(a2[:a3])
                    elif isinstance(a2, str):
                        buf_bytes = a2[:a3].encode()
                    elif isinstance(a2, bytes):
                        buf_bytes = a2[:a3]
                    else:
                        buf_bytes = bytes([a2 & 0xFF])[:a3]
                    try:
                        result = os.write(fd, buf_bytes)
                    except OSError:
                        result = -1
                elif nr == 3:  # sys_close(fd)
                    # a1=fd (int)
                    try:
                        os.close(a1)
                        result = 0
                    except OSError:
                        result = -1
                if instr.dest:
                    self.vars[id(instr.dest)] = result
                return
            if instr.func == 'load8':
                s = self.vars.get(id(instr.args[0]))
                idx = self.vars.get(id(instr.args[1]), 0)
                if instr.dest:
                    val = 0
                    if s is not None and idx >= 0:
                        if isinstance(s, str):
                            if idx < len(s):
                                val = ord(s[idx])
                        elif isinstance(s, list):
                            # Word-level list: extract byte from the correct 64-bit word
                            word_idx = idx // 8
                            byte_off = idx % 8
                            if word_idx < len(s):
                                entry = s[word_idx]
                                if isinstance(entry, int):
                                    val = (entry >> (byte_off * 8)) & 0xFF
                                elif isinstance(entry, str):
                                    val = ord(entry[0]) if len(entry) > 0 else 0
                        elif isinstance(s, bytearray):
                            if idx < len(s):
                                val = s[idx]
                    self.vars[id(instr.dest)] = val
                return
            if instr.func == 'load64':
                s = self.vars.get(id(instr.args[0]))
                idx = self.vars.get(id(instr.args[1]), 0)
                if instr.dest:
                    val = 0
                    if s is not None:
                        if isinstance(s, list):
                            # Allocation header at ptr-8 is the byte size; a
                            # Python list models only the data words.
                            if idx == -8:
                                val = len(s) * 8
                            # Word-level list: the offset is in bytes, load the 64-bit word
                            word_idx = idx // 8
                            if word_idx >= 0 and word_idx < len(s):
                                entry = s[word_idx]
                                if isinstance(entry, int):
                                    val = entry
                        elif isinstance(s, str):
                            # For strings, compute virtual header: len + 1
                            if idx == -8:
                                val = len(s) + 1
                            else:
                                val = 0
                        elif isinstance(s, bytearray):
                            if idx >= 0 and idx <= len(s) - 8:
                                import struct
                                val = struct.unpack('<Q', s[idx:idx+8])[0]
                    self.vars[id(instr.dest)] = val
                return
            if instr.func == 'store8':
                s = self.vars.get(id(instr.args[0]))
                idx = self.vars.get(id(instr.args[1]), 0)
                val = self.vars.get(id(instr.args[2]), 0)
                if s is not None and idx >= 0:
                    if isinstance(s, list):
                        word_idx = idx // 8
                        byte_off = idx % 8
                        while len(s) <= word_idx:
                            s.append(0)
                        entry = s[word_idx]
                        if isinstance(entry, int):
                            mask = 0xFF << (byte_off * 8)
                            s[word_idx] = (entry & ~mask) | ((val & 0xFF) << (byte_off * 8))
                    elif isinstance(s, bytearray):
                        if idx < len(s):
                            s[idx] = val & 0xFF
                if instr.dest:
                    self.vars[id(instr.dest)] = 0
                return
            if instr.func == 'alloc':
                size = self.vars.get(id(instr.args[0]), 0)
                if instr.dest:
                    self.vars[id(instr.dest)] = [0] * ((size + 7) // 8)
                return
            if instr.func == 'load_str_ptr':
                buf = self.vars.get(id(instr.args[0]))
                pos = self.vars.get(id(instr.args[1]), 0)
                if instr.dest:
                    if isinstance(buf, list) and 0 <= pos // 8 < len(buf):
                        self.vars[id(instr.dest)] = buf[pos // 8]
                    else:
                        self.vars[id(instr.dest)] = ''
                return
            if instr.func == 'store_str_ptr':
                buf = self.vars.get(id(instr.args[0]))
                pos = self.vars.get(id(instr.args[1]), 0)
                val = self.vars.get(id(instr.args[2]))
                if isinstance(buf, list) and 0 <= pos // 8 < len(buf):
                    buf[pos // 8] = val
                if instr.dest:
                    self.vars[id(instr.dest)] = 0
                return
            func = self.funcs[instr.func]
            arg_vals = [self.vars.get(id(a)) for a in instr.args]
            old_vars = self.vars
            # New scope inherits globals so functions see module-level variables
            self.vars = {id(g): old_vars.get(id(g)) for g in self.module.globals}
            for i, p in enumerate(func.params):
                self.vars[id(p)] = arg_vals[i]
            result = self.run_func(func)
            # Sync modified globals back to caller scope
            for g in self.module.globals:
                gid = id(g)
                old_vars[gid] = self.vars.get(gid, old_vars.get(gid))
            self.vars = old_vars
            if instr.dest:
                self.vars[id(instr.dest)] = result
        elif isinstance(instr, FuncAddrInstr):
            address = self.func_addr_of.get(instr.func_name)
            if address is None:
                raise RuntimeError(f"Unknown function: {instr.func_name}")
            self.vars[id(instr.dest)] = address
        elif isinstance(instr, CallIndInstr):
            address = self.vars.get(id(instr.callee))
            if address not in self.func_addrs:
                raise RuntimeError(f"Unknown function address: {address}")
            func = self.funcs[self.func_addrs[address]]
            arg_vals = [self.vars.get(id(a)) for a in instr.args]
            old_vars = self.vars
            self.vars = {id(g): old_vars.get(id(g)) for g in self.module.globals}
            for i, p in enumerate(func.params):
                self.vars[id(p)] = arg_vals[i]
            result = self.run_func(func)
            for g in self.module.globals:
                gid = id(g)
                old_vars[gid] = self.vars.get(gid, old_vars.get(gid))
            self.vars = old_vars
            if instr.dest:
                self.vars[id(instr.dest)] = result
        elif isinstance(instr, OptionalSentinelInstr):
            self.vars[id(instr.dest)] = _OPTIONAL_SENTINEL
        elif isinstance(instr, RefInstr):
            # Store the id of the referenced variable slot
            self.vars[id(instr.dest)] = id(instr.variable)
        elif isinstance(instr, AllocInstr):
            typ = instr.type
            if isinstance(typ, ArrayType):
                self.vars[id(instr.dest)] = [None] * typ.size
            elif isinstance(typ, PathType):
                self.vars[id(instr.dest)] = {}
            else:
                self.vars[id(instr.dest)] = None
        elif isinstance(instr, AllocStructInstr):
            self.vars[id(instr.dest)] = {}
        elif isinstance(instr, AllocArrayInstr):
            self.vars[id(instr.dest)] = [None] * instr.size
        elif isinstance(instr, StoreInstr):
            dest = self.vars.get(id(instr.addr))
            if isinstance(dest, int) and dest in self.vars:
                # addr is a reference — store to the pointed-to variable
                val = self.vars.get(id(instr.value))
                if isinstance(val, int) and val in self.vars:
                    val = self.vars.get(val)
                self.vars[dest] = val
            else:
                val = self.vars.get(id(instr.value))
                if isinstance(val, int) and val in self.vars:
                    val = self.vars.get(val)
                self.vars[id(instr.addr)] = val
        elif isinstance(instr, LoadInstr):
            src = self.vars.get(id(instr.addr))
            if isinstance(src, int) and src in self.vars:
                # addr is a reference — load through it
                self.vars[id(instr.dest)] = self.vars.get(src)
            else:
                self.vars[id(instr.dest)] = src
        elif isinstance(instr, LoadFieldInstr):
            obj = self.vars.get(id(instr.struct))
            if isinstance(obj, int) and obj in self.vars:
                obj = self.vars.get(obj)  # follow reference
            if isinstance(obj, dict):
                self.vars[id(instr.dest)] = obj.get(instr.field)
            else:
                raise RuntimeError(f"LoadField on non-struct: {obj}")
        elif isinstance(instr, StoreFieldInstr):
            obj = self.vars.get(id(instr.struct))
            if isinstance(obj, int) and obj in self.vars:
                obj = self.vars.get(obj)  # follow reference
            val = self.vars.get(id(instr.value))
            if isinstance(obj, dict):
                obj[instr.field] = val
            else:
                raise RuntimeError("StoreField on non-struct")
        elif isinstance(instr, StoreIndexInstr):
            arr = self.vars.get(id(instr.array))
            if isinstance(arr, int) and arr in self.vars:
                arr = self.vars.get(arr)
            arr[instr.index] = self.vars.get(id(instr.value))
        elif isinstance(instr, LoadIndexInstr):
            arr = self.vars.get(id(instr.array))
            if isinstance(arr, int) and arr in self.vars:
                arr = self.vars.get(arr)
            self.vars[id(instr.dest)] = arr[instr.index]
        elif isinstance(instr, LoadIndexVarInstr):
            arr = self.vars.get(id(instr.array))
            if isinstance(arr, int) and arr in self.vars:
                arr = self.vars.get(arr)
            idx = self.vars.get(id(instr.index_var))
            self.vars[id(instr.dest)] = arr[idx]
        elif isinstance(instr, StoreIndexVarInstr):
            arr = self.vars.get(id(instr.array))
            if isinstance(arr, int) and arr in self.vars:
                arr = self.vars.get(arr)
            idx = self.vars.get(id(instr.index_var))
            arr[idx] = self.vars.get(id(instr.value))
        elif isinstance(instr, LoadEnumTagInstr):
            obj = self.vars.get(id(instr.enum_var))
            if isinstance(obj, int) and obj in self.vars:
                obj = self.vars.get(obj)
            if isinstance(obj, dict):
                tag = obj.get('__variant', 0)
                self.vars[id(instr.dest)] = tag
            else:
                self.vars[id(instr.dest)] = 0
        elif isinstance(instr, MakeEnumInstr):
            args = [self.vars.get(id(a)) for a in instr.args]
            obj = {'__variant': instr.variant}
            for i, arg in enumerate(args):
                if isinstance(arg, int) and arg in self.vars:
                    arg = self.vars.get(arg)  # follow reference
                obj[f'_field_{i}'] = arg
            self.vars[id(instr.dest)] = obj
        elif isinstance(instr, BranchInstr):
            cond = self.vars[id(instr.cond)]
            if cond:
                return (instr.true_label, None)
            else:
                return (instr.false_label, None)
        elif isinstance(instr, JumpInstr):
            return (instr.label, None)
        elif isinstance(instr, ReturnInstr):
            if instr.value:
                val = self.vars.get(id(instr.value))
                return (None, val)
            return (None, None)
        elif isinstance(instr, LabelInstr):
            pass
        elif isinstance(instr, ApproxInstr):
            pass  # pure annotation — no runtime semantics
        else:
            raise NotImplementedError(f"instr {type(instr)}")
        return None

    def _to_value(self, v):
        return v
