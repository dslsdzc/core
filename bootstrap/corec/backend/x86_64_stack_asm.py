"""
Stack-based x86-64 assembly generator for Core IR.

Produces GAS .intel_syntax noprefix assembly compatible with the self-hosted
compiler's x86_64 backend. Uses stack slots for local variables and .data
section for global variables, matching the self-hosted compiler's data model.

This runs at Python speed (not interpreted Core) so it's fast enough to
compile the full compiler source (~4000 lines).
"""

import struct

from corec.ir.coreir import *
from corec.ir.base import IRVar, VarKind
from corec.syntax.ast import ArrayType, BaseType, OptionalType, PathType, RefType, SliceType


class X86_64StackAsmGen:
    def __init__(self, module: Module, bigint_mode: bool = False, runtime_only: bool = False):
        self.module = module
        self.bigint_mode = bigint_mode
        self.runtime_only = runtime_only
        self.lines = []
        self.str_labels = []      # [(label_id, string_value)]
        self.str_map = {}         # string_value -> label_id
        self.big_labels = []      # [(label_id, int_value)]
        self.big_map = {}         # int_value -> label_id
        self._uid = 0
        # Per-function state
        self.var_offsets = {}     # var_id -> stack offset (negative from rbp)
        self.stack_size = 0

    def _next_uid(self) -> int:
        self._uid += 1
        return self._uid

    def _is_int_var(self, var: IRVar) -> bool:
        return isinstance(var.type, BaseType) and var.type.name == 'int'

    def _big_label(self, value: int) -> str:
        if value in self.big_map:
            return f".LBIG{self.big_map[value]}"
        idx = len(self.big_labels)
        self.big_labels.append((idx, value))
        self.big_map[value] = idx
        return f".LBIG{idx}"


    def _elem_size(self, typ) -> int:
        """Compute the element size (in bytes) for an array element type."""
        if isinstance(typ, BaseType):
            return 8  # all base types are 8 bytes (int, string ptr, etc.)
        if isinstance(typ, PathType):
            name = typ.path[-1]
            return self.module.struct_sizes.get(name, 8)
        return 8  # default (refs, other types)

    def is_global(self, var: IRVar) -> bool:
        return var.kind == VarKind.GLOBAL

    def _is_string_var(self, var: IRVar) -> bool:
        """Check if an IRVar is a string type (requires byte-level indexing)."""
        return isinstance(var.type, BaseType) and var.type.name == 'string'

    # ------------------------------------------------------------------
    # Memory reference helpers
    # ------------------------------------------------------------------

    def _get_stack_off(self, var: IRVar) -> int:
        """Get or allocate a stack offset for a local variable.

        Uses (name, id) tuple as key: id alone reuses freed Python objects,
        causing different variables to share the same stack slot.
        """
        key = (var.name, id(var))
        if key not in self.var_offsets:
            idx = len(self.var_offsets)
            off = -(idx + 1) * 8
            self.var_offsets[key] = off
            self.stack_size = (idx + 1) * 8
        return self.var_offsets[key]

    def _global_label(self, name: str) -> str:
        """Return a GAS-safe label for a global variable (prefix to avoid register name conflicts)."""
        return f"_g_{name}"

    def _ref(self, var: IRVar) -> str:
        """Return an x86-64 memory reference string for a variable."""
        if self.is_global(var):
            return f"[rip+{self._global_label(var.name)}]"
        off = self._get_stack_off(var)
        if off >= 0:
            return f"[rbp+{off}]"
        return f"[rbp{off}]"

    def track_str(self, value: str) -> int:
        if value not in self.str_map:
            idx = len(self.str_labels)
            self.str_labels.append((idx, value))
            self.str_map[value] = idx
            return idx
        return self.str_map[value]

    def emit(self, line: str = ""):
        self.lines.append(line)

    def _clobber_regs(self):
        """Call after any operation that destroys r10/r11 (calls, inline asm)."""
        self._cache_r10_var = None
        self._forward_key = None   # forwarding invalidated by call

    def _clobber_r10(self):
        """Call after r10 is modified by ALU op."""
        self._clobber_cache()

    def _peek_uses_var(self, var: IRVar) -> bool:
        """Check if var is used by the next instruction via load_to_r10/r11.
        Returns False for Call/Store/StoreField which use self._ref() (stack access)."""
        nx = getattr(self, '_next_instr', None)
        if nx is None:
            return False
        # These instruction types access vars via self._ref() (stack), not load_to_r10
        if isinstance(nx, (CallInstr, StoreInstr, StoreFieldInstr, StoreIndexInstr, StoreIndexVarInstr)):
            return False
        vk = id(var)
        for fn in ['dest', 'value', 'addr', 'left', 'right', 'operand', 'cond', 'struct', 'array', 'index_var']:
            val = getattr(nx, fn, None)
            if isinstance(val, IRVar) and id(val) == vk:
                return True
        if hasattr(nx, 'args') and nx.args:
            for a in nx.args:
                if isinstance(a, IRVar) and id(a) == vk:
                    return True
        return False

    def _clobber_cache(self):
        """Call when r10 may have been modified by any operation."""
        self._cache_r10_var = None

    def load_to_r10(self, var: IRVar):
        self.emit(f"    mov r10, {self._ref(var)}")

    def load_to_r11(self, var: IRVar):
        self.emit(f"    mov r11, {self._ref(var)}")

    def store_from_r10(self, var: IRVar):
        key = id(var)
        self.emit(f"    mov {self._ref(var)}, r10")
        self._forward_key = None

    # ------------------------------------------------------------------
    # Instruction codegen
    # ------------------------------------------------------------------

    def gen_constant(self, instr: ConstInstr):
        ref = self._ref(instr.dest)
        if instr.type == 'string':
            instr.dest.type = BaseType('string')
            lid = self.track_str(instr.value)
            self.emit(f"    lea r10, .LC{lid}[rip]")
            self._clobber_cache()
            self.emit(f"    mov {ref}, r10")
        elif instr.type == 'raw_int':
            raw = int(instr.value)
            if raw >= -(2**31) and raw < 2**31:
                self.emit(f"    mov qword ptr {ref}, {raw}")
            else:
                self.emit(f"    mov r10, {raw}")
                self._clobber_cache()
                self.emit(f"    mov {ref}, r10")
        elif self.bigint_mode and (instr.type == 'int' or instr.type is None):
            iv = int(instr.value)
            imm_min = -(2**62)
            imm_max = 2**62 - 1
            if iv >= imm_min and iv <= imm_max:
                raw = iv * 2
                if raw >= -(2**31) and raw < 2**31:
                    self.emit(f"    mov qword ptr {ref}, {raw}")
                else:
                    self.emit(f"    mov r10, {raw}")
                    self._clobber_cache()
                    self.emit(f"    mov {ref}, r10")
            else:
                lbl = self._big_label(iv)
                self.emit(f"    lea r10, {lbl}[rip]")
                self.emit("    add r10, 1")
                self._clobber_cache()
                self.emit(f"    mov {ref}, r10")
        else:
            val = instr.value
            if isinstance(val, float):
                val = struct.unpack('<q', struct.pack('<d', val))[0]
            elif isinstance(val, bool):
                val = int(val)
            if val >= -(2**31) and val < 2**31:
                self.emit(f"    mov qword ptr {ref}, {val}")
            else:
                self.emit(f"    mov r10, {val}")
                self._clobber_cache()
                self.emit(f"    mov {ref}, r10")

    def _alu_clobber(self, asm: str):
        self.emit(asm)
        self._clobber_r10()

    def _gen_int_binary(self, instr: BinaryInstr):
        """Tagged integer fast path with BigInt fallback."""
        op = instr.op
        uid = self._next_uid()
        big = f".Lint_big_{uid}"
        done = f".Lint_done_{uid}"
        self.load_to_r10(instr.left)
        self.load_to_r11(instr.right)
        self.emit("    test r10, 1")
        self.emit(f"    jnz {big}")
        self.emit("    test r11, 1")
        self.emit(f"    jnz {big}")
        self.emit("    sar r10, 1")
        self.emit("    sar r11, 1")
        imm_min = -(2**62)
        imm_max = 2**62 - 1
        if op in ('+', '-', '*'):
            if op == '+':
                self.emit("    add r10, r11")
            elif op == '-':
                self.emit("    sub r10, r11")
            else:
                self.emit("    imul r10, r11")
            self.emit(f"    jo {big}")
            self.emit(f"    mov r11, {imm_min}")
            self.emit("    cmp r10, r11")
            self.emit(f"    jl {big}")
            self.emit(f"    mov r11, {imm_max}")
            self.emit("    cmp r10, r11")
            self.emit(f"    jg {big}")
            self.emit("    add r10, r10")
            self.store_from_r10(instr.dest)
            self.emit(f"    jmp {done}")
        elif op in ('/', '%'):
            self.emit("    test r11, r11")
            self.emit(f"    jz {big}")
            self.emit(f"    mov rax, {imm_min}")
            self.emit("    cmp r10, rax")
            self.emit(f"    jne .Lint_div_ok_{uid}")
            self.emit("    cmp r11, -1")
            self.emit(f"    je {big}")
            self.emit(f".Lint_div_ok_{uid}:")
            self.emit("    mov rax, r10")
            self.emit("    cqo")
            self.emit("    idiv r11")
            if op == '/':
                self.emit("    mov r10, rax")
            else:
                self.emit("    mov r10, rdx")
            self.emit("    add r10, r10")
            self.store_from_r10(instr.dest)
            self.emit(f"    jmp {done}")
        else:
            cmp_op = {
                '==': 'sete', '!=': 'setne', '<': 'setl', '>': 'setg',
                '<=': 'setle', '>=': 'setge',
            }[op]
            self.emit("    cmp r10, r11")
            self.emit(f"    {cmp_op} al")
            self.emit("    movzx r10, al")
            self.store_from_r10(instr.dest)
            self.emit(f"    jmp {done}")
        self.emit(f"{big}:")
        self.emit(f"    mov rdi, {self._ref(instr.left)}")
        self.emit(f"    mov rsi, {self._ref(instr.right)}")
        if op in ('==', '!=', '<', '>', '<=', '>='):
            self.emit("    call bi_cmp")
            self._clobber_regs()
            # `bi_cmp` returns an Ordering enum value: [tag][payload].
            # Decode its tag into the tagged -1/0/1 representation.
            self._bigcmp_seq = getattr(self, '_bigcmp_seq', 0) + 1
            seq = self._bigcmp_seq
            less_label = f".Lbi_less_{seq}"
            equal_label = f".Lbi_equal_{seq}"
            greater_label = f".Lbi_greater_{seq}"
            done_label = f".Lbi_cmp_done_{seq}"
            self.emit("    mov r11, rax")
            self.emit("    mov r10, [r11]")
            for variant, target in (("Less", less_label), ("Equal", equal_label),
                                    ("Greater", greater_label)):
                lid = self.track_str(variant)
                self.emit(f"    lea r11, .LC{lid}[rip]")
                self.emit("    cmp r10, r11")
                self.emit(f"    je {target}")
            self.emit(f"    jmp {equal_label}")
            self.emit(f"{less_label}:")
            self.emit("    mov rax, -2")
            self.emit(f"    jmp {done_label}")
            self.emit(f"{equal_label}:")
            self.emit("    xor rax, rax")
            self.emit(f"    jmp {done_label}")
            self.emit(f"{greater_label}:")
            self.emit("    mov rax, 2")
            self.emit(f"{done_label}:")
            self.emit("    cmp rax, 0")
            cmp_op = {
                '==': 'sete', '!=': 'setne', '<': 'setl', '>': 'setg',
                '<=': 'setle', '>=': 'setge',
            }[op]
            self.emit(f"    {cmp_op} al")
            self.emit("    movzx r10, al")
        else:
            fn = {'+': 'bi_add', '-': 'bi_sub', '*': 'bi_mul', '/': 'bi_div', '%': 'bi_mod'}[op]
            self.emit(f"    call {fn}")
            self._clobber_regs()
            self.emit("    mov r10, rax")
        self.store_from_r10(instr.dest)
        self.emit(f"{done}:")

    def gen_binary(self, instr: BinaryInstr):
        if instr.op in ('raw_eq', 'raw_ne'):
            # Raw 64-bit word comparison. Used for enum variant tags (interned
            # string pointer identity) where a user-level string call must not
            # run — catch dispatch tests tags while the error channel is set.
            self.load_to_r10(instr.left)
            self.load_to_r11(instr.right)
            self.emit("    cmp r10, r11")
            self._alu_clobber("    sete al\n    movzx r10, al"
                              if instr.op == 'raw_eq'
                              else "    setne al\n    movzx r10, al")
            self.store_from_r10(instr.dest)
            return
        if self.bigint_mode and instr.op in ('raw_add', 'raw_sub', 'raw_and', 'tag_word', 'untag_word'):
            self.load_to_r10(instr.left)
            if instr.op in ('raw_add', 'raw_sub', 'raw_and'):
                self.load_to_r11(instr.right)
            if instr.op == 'raw_add':
                self.emit("    add r10, r11")
            elif instr.op == 'raw_sub':
                self.emit("    sub r10, r11")
            elif instr.op == 'raw_and':
                self.emit("    and r10, r11")
            elif instr.op == 'tag_word':
                self.emit("    add r10, r10")
            else:
                self.emit("    sar r10, 1")
            self.store_from_r10(instr.dest)
            return
        if (self.bigint_mode and
                instr.op in ('+', '-', '*', '/', '%', '==', '!=', '<', '>', '<=', '>=') and
                self._is_int_var(instr.left) and self._is_int_var(instr.right)):
            self._gen_int_binary(instr)
            return
        self.load_to_r10(instr.left)
        self.load_to_r11(instr.right)
        op = instr.op
        if op in ('==', '!=', '<', '>', '<=', '>=') and (self._is_string_var(instr.left) or self._is_string_var(instr.right)):
            if op in ('==', '!='):
                self.emit(f"    mov rdi, r10"); self.emit(f"    mov rsi, r11")
                self.emit("    call streq"); self._clobber_regs()
                if self.bigint_mode:
                    self.emit("    sar rax, 1")
                if op == '==': self.emit(f"    mov {self._ref(instr.dest)}, rax")
                else:
                    self.emit("    cmp rax, 1")
                    self._alu_clobber("    setne al\n    movzx r10, al")
                    self.store_from_r10(instr.dest)
            else:
                self.emit(f"    mov rdi, r10"); self.emit(f"    mov rsi, r11")
                self.emit("    call strcmp"); self._clobber_regs()
                if self.bigint_mode:
                    self.emit("    sar rax, 1")
                self.emit("    cmp rax, 0")
                asm = {"<":"    setl al\n    movzx r10, al",">":"    setg al\n    movzx r10, al","<=":"    setle al\n    movzx r10, al",">=":"    setge al\n    movzx r10, al"}
                if op in asm: self._alu_clobber(asm[op])
                self.store_from_r10(instr.dest)
            return
        elif op == '+':
            if self._is_string_var(instr.left) or self._is_string_var(instr.right):
                # 附带修复（自举链字符串拼接）：concat 结果必须标注 string 类型，
                # 否则 3 段以上链（a+b+c+...）的后续 + 被编译成整数 add →
                # 编译器内部多段拼接的 check_error 消息损坏（如 "index out of
                # bounds: ..." 变成 ")"）。常量在 gen_constant 标注，调用结果不标注。
                instr.dest.type = BaseType('string')
                self.emit(f"    mov rdi, r10"); self.emit(f"    mov rsi, r11")
                self.emit("    call concat"); self._clobber_regs()
                self._alu_clobber("    mov r10, rax")
                self.store_from_r10(instr.dest)
            else: self._alu_clobber("    add r10, r11")
        elif op == '-': self._alu_clobber("    sub r10, r11")
        elif op == '*': self._alu_clobber("    imul r10, r11")
        elif op == '/':
            self.emit("    mov rax, r10"); self.emit("    cqo"); self.emit("    idiv r11")
            self._alu_clobber("    mov r10, rax")
        elif op == '%':
            self.emit("    mov rax, r10"); self.emit("    cqo"); self.emit("    idiv r11")
            self._alu_clobber("    mov r10, rdx")
        elif op == '==': self.emit("    cmp r10, r11"); self._alu_clobber("    sete al\n    movzx r10, al")
        elif op == '!=': self.emit("    cmp r10, r11"); self._alu_clobber("    setne al\n    movzx r10, al")
        elif op == '<': self.emit("    cmp r10, r11"); self._alu_clobber("    setl al\n    movzx r10, al")
        elif op == '>': self.emit("    cmp r10, r11"); self._alu_clobber("    setg al\n    movzx r10, al")
        elif op == '<=': self.emit("    cmp r10, r11"); self._alu_clobber("    setle al\n    movzx r10, al")
        elif op == '>=': self.emit("    cmp r10, r11"); self._alu_clobber("    setge al\n    movzx r10, al")
        elif op in ('and', '&&'): self._alu_clobber("    and r10, r11")
        elif op in ('or', '||'): self._alu_clobber("    or r10, r11")
        else: raise NotImplementedError(f"Binary op {op}")
        self.store_from_r10(instr.dest)

    def gen_unary(self, instr: UnaryInstr):
        self.load_to_r10(instr.operand)
        if instr.op == '-':
            if self.bigint_mode and self._is_int_var(instr.operand):
                uid = self._next_uid()
                big = f".Lneg_big_{uid}"
                done = f".Lneg_done_{uid}"
                self.emit("    test r10, 1")
                self.emit(f"    jnz {big}")
                self.emit("    sar r10, 1")
                imm_min = -(2**62)
                imm_max = 2**62 - 1
                self.emit(f"    mov r11, {imm_min}")
                self.emit("    cmp r10, r11")
                self.emit(f"    je {big}")
                self.emit("    neg r10")
                self.emit(f"    mov r11, {imm_max}")
                self.emit("    cmp r10, r11")
                self.emit(f"    jg {big}")
                self.emit("    add r10, r10")
                self.store_from_r10(instr.dest)
                self.emit(f"    jmp {done}")
                self.emit(f"{big}:")
                self.emit(f"    mov rdi, {self._ref(instr.operand)}")
                self.emit("    call bi_neg")
                self._clobber_regs()
                self.emit("    mov r10, rax")
                self.store_from_r10(instr.dest)
                self.emit(f"{done}:")
            else:
                self._alu_clobber("    neg r10")
        elif instr.op == 'not' or instr.op == '!':
            self.emit("    cmp r10, 0")
            self._alu_clobber("    sete al\n    movzx r10, al")
        self.store_from_r10(instr.dest)

    def gen_call(self, instr: CallInstr):
        arg_regs = ['rdi', 'rsi', 'rdx', 'rcx', 'r8', 'r9']
        stack_args = 0
        for i, arg in enumerate(instr.args):
            if i < 6:
                self.emit(f"    mov {arg_regs[i]}, {self._ref(arg)}")
            else:
                stack_args += 1
        # Push 7th+ args on stack in reverse order (rightmost first)
        for i in reversed(range(6, len(instr.args))):
            self.emit(f"    push {self._ref(instr.args[i])}")
        # ── Inline hot helper functions (avoids call overhead for millions of calls) ──
        if instr.func == 'get_arg':
            if self.bigint_mode:
                self.emit("    sar rdi, 1")
            self.emit("    call get_arg")
            self._clobber_regs()
            if stack_args > 0: self.emit(f"    add rsp, {stack_args * 8}")
            if instr.dest: self.emit(f"    mov {self._ref(instr.dest)}, rax")
            return
        if instr.func == 'strlen':
            self.emit("    mov rax, [rdi - 8]")
            self.emit("    sub rax, 1")
            if self.bigint_mode:
                self.emit("    add rax, rax")
            if stack_args > 0: self.emit(f"    add rsp, {stack_args * 8}")
            if instr.dest: self.emit(f"    mov {self._ref(instr.dest)}, rax")
            return
        if instr.func == 'alloc':
            if self.bigint_mode:
                self.emit("    sar rdi, 1")
            self.emit("    call alloc")
            self._clobber_regs()
            if stack_args > 0: self.emit(f"    add rsp, {stack_args * 8}")
            if instr.dest: self.emit(f"    mov {self._ref(instr.dest)}, rax")
            return
        if instr.func == 'load64':
            if self.bigint_mode:
                self.emit("    sar rsi, 1")
            self.emit("    mov rax, [rdi + rsi]")
            if self.bigint_mode:
                self.emit("    add rax, rax")
            if stack_args > 0: self.emit(f"    add rsp, {stack_args * 8}")
            if instr.dest: self.emit(f"    mov {self._ref(instr.dest)}, rax")
            return
        if instr.func == 'load_str_ptr':
            if self.bigint_mode:
                self.emit("    sar rsi, 1")
            self.emit("    mov rax, [rdi + rsi]")
            if stack_args > 0: self.emit(f"    add rsp, {stack_args * 8}")
            if instr.dest: self.emit(f"    mov {self._ref(instr.dest)}, rax")
            return
        if instr.func == 'store_str_ptr':
            if self.bigint_mode:
                self.emit("    sar rsi, 1")
            self.emit("    mov [rdi + rsi], rdx")
            if stack_args > 0: self.emit(f"    add rsp, {stack_args * 8}")
            return
        if instr.func == 'r64':
            # r64(buf, pos) → read 8 bytes
            if self.bigint_mode:
                self.emit("    sar rsi, 1")
            self.emit("    mov rax, [rdi + rsi]")
            if self.bigint_mode:
                self.emit("    add rax, rax")
            if stack_args > 0: self.emit(f"    add rsp, {stack_args * 8}")
            if instr.dest: self.emit(f"    mov {self._ref(instr.dest)}, rax")
        elif instr.func == 'w64':
            # w64(buf, pos, val) → write 8 bytes
            if self.bigint_mode:
                self.emit("    sar rsi, 1")
                self.emit("    sar rdx, 1")
            self.emit("    mov [rdi + rsi], rdx")
            if stack_args > 0: self.emit(f"    add rsp, {stack_args * 8}")
        elif instr.func == 'r32':
            # r32(buf, pos) → read 4 bytes (zero-extended)
            if self.bigint_mode:
                self.emit("    sar rsi, 1")
            self.emit("    mov eax, [rdi + rsi]")
            if self.bigint_mode:
                self.emit("    add rax, rax")
            if stack_args > 0: self.emit(f"    add rsp, {stack_args * 8}")
            if instr.dest: self.emit(f"    mov {self._ref(instr.dest)}, rax")
        elif instr.func == 'w32':
            # w32(buf, pos, val) → write 4 bytes
            if self.bigint_mode:
                self.emit("    sar rsi, 1")
                self.emit("    sar rdx, 1")
            self.emit("    mov [rdi + rsi], edx")
            if stack_args > 0: self.emit(f"    add rsp, {stack_args * 8}")
        elif instr.func == 'bu8':
            # bu8(buf, pos) → read 1 byte (zero-extended)
            if self.bigint_mode:
                self.emit("    sar rsi, 1")
            self.emit("    movzx eax, BYTE PTR [rdi + rsi]")
            if self.bigint_mode:
                self.emit("    add rax, rax")
            if stack_args > 0: self.emit(f"    add rsp, {stack_args * 8}")
            if instr.dest: self.emit(f"    mov {self._ref(instr.dest)}, rax")
        elif instr.func == 'w8':
            # w8(buf, pos, val) → write 1 byte
            if self.bigint_mode:
                self.emit("    sar rsi, 1")
                self.emit("    sar rdx, 1")
            self.emit("    mov BYTE PTR [rdi + rsi], dl")
            if stack_args > 0: self.emit(f"    add rsp, {stack_args * 8}")
        elif instr.func == '_dyncpy':
            # _dyncpy(src, nbytes, dst) → memcpy via rep movsb
            if self.bigint_mode:
                self.emit("    sar rsi, 1")
            self.emit("    mov rcx, rsi")    # rcx = byte count
            self.emit("    mov rsi, rdi")    # rsi = source
            self.emit("    mov rdi, rdx")    # rdi = dest
            self.emit("    cld")
            self.emit("    rep movsb")
            if stack_args > 0: self.emit(f"    add rsp, {stack_args * 8}")
        elif instr.func == 'syscall3':
            # Inline syscall: after arg setup rdi=nr, rsi=arg1, rdx=arg2, rcx=arg3
            # Need: rax=nr, rdi=arg1, rsi=arg2, rdx=arg3
            if self.bigint_mode:
                for reg, arg in zip(['rdi', 'rsi', 'rdx', 'rcx'], instr.args[:4]):
                    if self._is_int_var(arg):
                        self.emit(f"    sar {reg}, 1")
            self.emit("    mov rax, rdi")
            self.emit("    mov rdi, rsi")
            self.emit("    mov rsi, rdx")
            self.emit("    mov rdx, rcx")
            self.emit("    syscall")
            if self.bigint_mode:
                self.emit("    add rax, rax")
            if stack_args > 0: self.emit(f"    add rsp, {stack_args * 8}")
            if instr.dest: self.emit(f"    mov {self._ref(instr.dest)}, rax")
        elif instr.func == 'syscall4':
            # syscall4(num, a, b, c, d): rdi=nr, rsi=a, rdx=b, rcx=c, r8=d
            # Need: rax=nr, rdi=a, rsi=b, rdx=c, r10=d (x86-64: 4th syscall arg in r10)
            if self.bigint_mode:
                for reg, arg in zip(['rdi', 'rsi', 'rdx', 'rcx', 'r8'], instr.args[:5]):
                    if self._is_int_var(arg):
                        self.emit(f"    sar {reg}, 1")
            self.emit("    mov rax, rdi")
            self.emit("    mov rdi, rsi")
            self.emit("    mov rsi, rdx")
            self.emit("    mov rdx, rcx")
            self.emit("    mov r10, r8")
            self.emit("    syscall")
            if self.bigint_mode:
                self.emit("    add rax, rax")
            if stack_args > 0: self.emit(f"    add rsp, {stack_args * 8}")
            if instr.dest: self.emit(f"    mov {self._ref(instr.dest)}, rax")
        elif instr.func == 'syscall6':
            # syscall6(num, a, b, c, d, e, f): the 7th argument is pushed by
            # gen_call and sits at [rsp]. Linux wants rax=nr and
            # rdi/rsi/rdx/r10/r8/r9 for the six arguments.
            if self.bigint_mode:
                for reg, arg in zip(['rdi', 'rsi', 'rdx', 'rcx', 'r8', 'r9'],
                                    instr.args[:6]):
                    if self._is_int_var(arg):
                        self.emit(f"    sar {reg}, 1")
            self.emit("    mov rax, rdi")
            self.emit("    mov rdi, rsi")
            self.emit("    mov rsi, rdx")
            self.emit("    mov rdx, rcx")
            self.emit("    mov r10, r8")
            self.emit("    mov r8, r9")
            self.emit("    mov r9, [rsp]")
            self.emit("    syscall")
            if self.bigint_mode:
                self.emit("    add rax, rax")
            if stack_args > 0: self.emit(f"    add rsp, {stack_args * 8}")
            if instr.dest: self.emit(f"    mov {self._ref(instr.dest)}, rax")
        elif instr.func == 'load8':
            # load8(string_ptr, idx) → byte at ptr+idx (zero-extended)
            if self.bigint_mode:
                self.emit("    sar rsi, 1")
            self.emit("    movzx rax, BYTE PTR [rdi + rsi]")
            if self.bigint_mode:
                self.emit("    add rax, rax")
            if stack_args > 0: self.emit(f"    add rsp, {stack_args * 8}")
            if instr.dest: self.emit(f"    mov qword ptr {self._ref(instr.dest)}, rax")
        elif instr.func == 'store8':
            # store8(string_ptr, idx, val) → store low byte of val at ptr+idx
            if self.bigint_mode:
                self.emit("    sar rsi, 1")
                self.emit("    sar rdx, 1")
            self.emit("    mov BYTE PTR [rdi + rsi], dl")
            if stack_args > 0: self.emit(f"    add rsp, {stack_args * 8}")
            if instr.dest: self.emit(f"    mov qword ptr {self._ref(instr.dest)}, 0")
        elif instr.func:
            self.emit(f"    call {instr.func}")
            self._clobber_regs()
            if stack_args > 0: self.emit(f"    add rsp, {stack_args * 8}")
            if instr.dest: self.emit(f"    mov {self._ref(instr.dest)}, rax")

    def gen_call_ind(self, instr: CallIndInstr):
        arg_regs = ['rdi', 'rsi', 'rdx', 'rcx', 'r8', 'r9']
        stack_args = max(0, len(instr.args) - 6)
        for i in reversed(range(6, len(instr.args))):
            self.emit(f"    push {self._ref(instr.args[i])}")
        for i, arg in enumerate(instr.args[:6]):
            self.emit(f"    mov {arg_regs[i]}, {self._ref(arg)}")
        self.emit(f"    mov r11, {self._ref(instr.callee)}")
        self.emit("    call r11")
        self._clobber_regs()
        if stack_args:
            self.emit(f"    add rsp, {stack_args * 8}")
        if instr.dest:
            self.emit(f"    mov {self._ref(instr.dest)}, rax")

    def gen_return(self, instr: ReturnInstr):
        if instr.value:
            self.emit(f"    mov rax, {self._ref(instr.value)}")

    def gen_alloc(self, instr: AllocInstr):
        if not self.is_global(instr.dest):
            self._get_stack_off(instr.dest)
        # Heap-allocate if it's an array type (local variable like `let x: [int; N]`).
        # Size 0 still allocates: the allocator header (ptr-8) is what
        # sequenceCount reads, so an empty slice must not be a null pointer.
        if isinstance(instr.type, ArrayType):
            size = instr.type.size * 8
            self.emit(f"    mov edi, {size}")
            self.emit("    call alloc")
            self.emit(f"    mov {self._ref(instr.dest)}, rax")

    def gen_alloc_struct(self, instr: AllocStructInstr):
        if not self.is_global(instr.dest):
            self._get_stack_off(instr.dest)
        if instr.field_count > 0:
            self.emit(f"    mov edi, {instr.field_count * 8}")
            self.emit("    call alloc")
            self.emit(f"    mov {self._ref(instr.dest)}, rax")

    def gen_alloc_array(self, instr: AllocArrayInstr):
        if not self.is_global(instr.dest):
            self._get_stack_off(instr.dest)
        # Always allocate, even for an empty sequence: sequenceCount reads the
        # allocation header at ptr-8, so a null sequence would crash.
        self.emit(f"    mov edi, {instr.size * 8}")
        self.emit("    call alloc")
        self.emit(f"    mov {self._ref(instr.dest)}, rax")

    def gen_load(self, instr: LoadInstr):
        self.load_to_r10(instr.addr)
        self.store_from_r10(instr.dest)

    def gen_store(self, instr: StoreInstr):
        self.load_to_r10(instr.value)
        self.store_from_r10(instr.addr)

    def gen_load_field(self, instr: LoadFieldInstr):
        self.load_to_r10(instr.struct)
        fi = instr.field_index if instr.field_index >= 0 else 0
        self.emit(f"    mov r11, [r10 + {fi * 8}]")
        self.emit(f"    mov {self._ref(instr.dest)}, r11")

    def gen_store_field(self, instr: StoreFieldInstr):
        self.load_to_r10(instr.struct)
        self.emit(f"    mov r11, {self._ref(instr.value)}")
        fi = instr.field_index if instr.field_index >= 0 else 0
        self.emit(f"    mov [r10 + {fi * 8}], r11")

    def gen_load_index(self, instr: LoadIndexInstr):
        self.load_to_r10(instr.array)
        if self._is_string_var(instr.array):
            self.emit(f"    movzx r11, byte ptr [r10 + {instr.index}]")
            if self.bigint_mode:
                self.emit("    add r11, r11")
        else:
            self.emit(f"    mov r11, [r10 + {instr.index * 8}]")
        self.emit(f"    mov {self._ref(instr.dest)}, r11")

    def gen_store_index(self, instr: StoreIndexInstr):
        self.load_to_r10(instr.array)
        self.emit(f"    mov r11, {self._ref(instr.value)}")
        if self._is_string_var(instr.array):
            if self.bigint_mode:
                self.emit("    sar r11, 1")
            self.emit(f"    mov [r10 + {instr.index}], r11b")
        else:
            self.emit(f"    mov [r10 + {instr.index * 8}], r11")

    def gen_load_index_var(self, instr: LoadIndexVarInstr):
        self.load_to_r10(instr.array)
        self.emit(f"    mov r11, {self._ref(instr.index_var)}")
        if self.bigint_mode:
            self.emit("    sar r11, 1")
        if self._is_string_var(instr.array):
            self.emit("    movzx r12, byte ptr [r10 + r11]")
            if self.bigint_mode:
                self.emit("    add r12, r12")
        else:
            self.emit("    mov r12, [r10 + r11 * 8]")
        self.emit(f"    mov {self._ref(instr.dest)}, r12")

    def gen_store_index_var(self, instr: StoreIndexVarInstr):
        self.load_to_r10(instr.array)
        self.emit(f"    mov r11, {self._ref(instr.index_var)}")
        if self.bigint_mode:
            self.emit("    sar r11, 1")
        self.emit(f"    mov r12, {self._ref(instr.value)}")
        if self._is_string_var(instr.array):
            if self.bigint_mode:
                self.emit("    sar r12, 1")
            self.emit("    mov [r10 + r11], r12b")
        else:
            self.emit("    mov [r10 + r11 * 8], r12")

    def gen_branch(self, instr: BranchInstr):
        self.load_to_r10(instr.cond)
        self.emit("    cmp r10, 1")
        self.emit(f"    je  {instr.true_label}")
        self.emit(f"    jmp {instr.false_label}")

    def gen_jump(self, instr: JumpInstr):
        self.emit(f"    jmp {instr.label}")

    def gen_label(self, instr: LabelInstr):
        self.emit(f"{instr.label}:")

    def gen_make_enum(self, instr: MakeEnumInstr):
        """Materialize an enum value: [tag][payload0][payload1]...

        Tag is the variant name interned as a normal string constant, so both
        `__variant` equality (streq or pointer identity) and pattern dispatch
        use the same representation as the interpreter's `{'__variant': name}`.
        Payload slot i lives at byte offset 8*(i+1); slot 0 is the tag.
        """
        slot = self._ref(instr.dest)
        size = (len(instr.args) + 1) * 8
        self.emit(f"    mov edi, {size}")
        self.emit("    call alloc")
        self._clobber_regs()
        self.emit(f"    mov {slot}, rax")
        lid = self.track_str(instr.variant)
        self.emit(f"    lea r10, .LC{lid}[rip]")
        self.emit(f"    mov r11, {slot}")
        self.emit("    mov [r11], r10")
        for i, arg in enumerate(instr.args):
            self.emit(f"    mov r10, {self._ref(arg)}")
            self.emit(f"    mov r11, {slot}")
            self.emit(f"    mov [r11 + {(i + 1) * 8}], r10")

    def gen_optional_sentinel(self, instr):
        self.emit(f"    lea rax, [rip + {self._global_label('_g_v6_optional_zero')}]")
        self.emit(f"    mov {self._ref(instr.dest)}, rax")

    def gen_ref(self, instr: RefInstr):
        # Record/array/reference variables already hold the address of the
        # object (the allocator returns a pointer stored in the slot), so the
        # reference is that value. A scalar variable lives inline in its slot;
        # its reference is the slot address.
        t = instr.variable.type
        if isinstance(t, OptionalType) and isinstance(t.inner, (PathType, ArrayType, RefType, SliceType)):
            t = t.inner
        if isinstance(t, (PathType, ArrayType, RefType, SliceType)):
            self.load_to_r10(instr.variable)
            self.store_from_r10(instr.dest)
        else:
            self.emit(f"    lea rax, {self._ref(instr.variable)}")
            self.emit(f"    mov {self._ref(instr.dest)}, rax")

    def gen_func_addr(self, instr: FuncAddrInstr):
        self.emit(f"    lea rax, [rip + {instr.func_name}]")
        self.emit(f"    mov {self._ref(instr.dest)}, rax")

    def gen_phi(self, instr: PhiInstr):
        pass  # NOP for now

    # ------------------------------------------------------------------
    # Per-function codegen
    # ------------------------------------------------------------------

    def _build_dead_store_set(self, func: FunctionDef) -> set:
        """Return set of var IDs whose stored value is never loaded (dead stores)."""
        loaded = set()
        defined = set()
        src_fields = {'args', 'value', 'addr', 'left', 'right', 'operand',
                      'cond', 'struct', 'array', 'index_var'}
        for blk in func.blocks:
            for instr in blk.instrs:
                d = getattr(instr, 'dest', None)
                if isinstance(d, IRVar) and not self.is_global(d):
                    defined.add(id(d))
                for fn in src_fields:
                    val = getattr(instr, fn, None)
                    if isinstance(val, IRVar) and not self.is_global(val):
                        loaded.add(id(val))
                if hasattr(instr, 'args') and instr.args:
                    for a in instr.args:
                        if isinstance(a, IRVar) and not self.is_global(a):
                            loaded.add(id(a))
        return {vid for vid in defined if vid not in loaded}

    def gen_function(self, func: FunctionDef):
        self.var_offsets = {}
        self.stack_size = 0
        self._clobber_regs()

        # Function label
        if func.name == 'main':
            self.emit(".globl main")
            self.emit("main:")
        else:
            self.emit(f".globl {func.name}")
            self.emit(f"{func.name}:")

        # Prologue
        self.emit("    push rbp")
        self.emit("    mov rbp, rsp")

        # Collect ALL vars used in the function (excluding globals).
        # Use id(var) as key since IRVar.id is always 0 (bootstrap IRGen never sets it).
        local_vars: dict[int, IRVar] = {}
        for p in func.params:
            if not self.is_global(p):
                local_vars[id(p)] = p
        for blk in func.blocks:
            for instr in blk.instrs:
                for field_name in ['dest', 'value', 'addr', 'left', 'right', 'operand',
                                    'cond', 'struct', 'array', 'index_var']:
                    val = getattr(instr, field_name, None)
                    if isinstance(val, IRVar) and not self.is_global(val):
                        local_vars[id(val)] = val
                if hasattr(instr, 'args') and instr.args:
                    for a in instr.args:
                        if not self.is_global(a):
                            local_vars[id(a)] = a
                if hasattr(instr, 'choices') and instr.choices:
                    for choice_val, _ in instr.choices:
                        if isinstance(choice_val, IRVar) and not self.is_global(choice_val):
                            local_vars[id(choice_val)] = choice_val

        # Allocate params first, then remaining locals
        for p in func.params:
            if not self.is_global(p):
                self._get_stack_off(p)
        for v in local_vars.values():
            self._get_stack_off(v)

        if self.stack_size > 0:
            self.emit(f"    sub rsp, {self.stack_size}")

        # Save params from registers/stack to local variable slots
        param_regs = ['rdi', 'rsi', 'rdx', 'rcx', 'r8', 'r9']
        for i, p in enumerate(func.params):
            if i < 6:
                src = param_regs[i]
                self.emit(f"    mov {self._ref(p)}, {src}")
            else:
                # System V AMD64: 7th+ args are at [rbp + 16 + (i-6)*8]
                stack_off = 16 + (i - 6) * 8
                self.emit(f"    mov r10, [rbp + {stack_off}]")
                self._clobber_cache()
                self.emit(f"    mov {self._ref(p)}, r10")

        # Generate code for all blocks (entry first, then others)
        blocks = [func.entry] if func.entry else []
        for blk in func.blocks:
            if blk != func.entry:
                blocks.append(blk)

        last_block_had_return = False
        for blk in blocks:
            if blk != func.entry:
                self.emit(f"{blk.name}:")
            # TODO #2026-09-11-11 附带修复：ReturnInstr 是**块终结符**——其后同块指令是死代码，既不得
            # 继续发射（否则其 `mov rax, ...` 会把该函数返回值覆盖成**最后**一个 return 的
            # 值：死代码赢，静默错值——实测 checker.cr 的 unify_types `return true; return
            # false;` 被编成恒返 false），也不得让执行流落入下一个块。修复前仅在「块的最后
            # 一条恰好是 return」时补 epilogue，同块双 return 即命中。
            returned_in_block = False
            for instr in blk.instrs:
                self.gen_instr(instr)
                if isinstance(instr, ReturnInstr):
                    # 块终结：补 epilogue 后停止发射（否则执行流落入下一个块）
                    self._emit_epilogue(func.name)
                    returned_in_block = True
                    break
            last_block_had_return = returned_in_block

        # Only emit final epilogue if the last block didn't already return
        if not last_block_had_return:
            self._emit_epilogue(func.name)

        self.emit()

    def _emit_epilogue(self, func_name: str):
        if func_name == 'main':
            self.emit("    mov edi, eax")
            self.emit("    mov eax, 60")
            self.emit("    syscall")
        else:
            if self.stack_size > 0:
                self.emit(f"    add rsp, {self.stack_size}")
            self.emit("    pop rbp")
            self.emit("    ret")

    def gen_instr(self, instr):
        if isinstance(instr, ConstInstr): self.gen_constant(instr)
        elif isinstance(instr, BinaryInstr): self.gen_binary(instr)
        elif isinstance(instr, UnaryInstr): self.gen_unary(instr)
        elif isinstance(instr, CallInstr): self.gen_call(instr)
        elif isinstance(instr, CallIndInstr): self.gen_call_ind(instr)
        elif isinstance(instr, ReturnInstr): self.gen_return(instr)
        elif isinstance(instr, AllocInstr): self.gen_alloc(instr)
        elif isinstance(instr, AllocStructInstr): self.gen_alloc_struct(instr)
        elif isinstance(instr, AllocArrayInstr): self.gen_alloc_array(instr)
        elif isinstance(instr, LoadInstr): self.gen_load(instr)
        elif isinstance(instr, StoreInstr): self.gen_store(instr)
        elif isinstance(instr, LoadFieldInstr): self.gen_load_field(instr)
        elif isinstance(instr, StoreFieldInstr): self.gen_store_field(instr)
        elif isinstance(instr, LoadIndexInstr): self.gen_load_index(instr)
        elif isinstance(instr, StoreIndexInstr): self.gen_store_index(instr)
        elif isinstance(instr, LoadIndexVarInstr): self.gen_load_index_var(instr)
        elif isinstance(instr, StoreIndexVarInstr): self.gen_store_index_var(instr)
        elif isinstance(instr, BranchInstr): self.gen_branch(instr)
        elif isinstance(instr, JumpInstr): self.gen_jump(instr)
        elif isinstance(instr, LabelInstr): self.gen_label(instr)
        elif isinstance(instr, MakeEnumInstr): self.gen_make_enum(instr)
        elif isinstance(instr, FuncAddrInstr): self.gen_func_addr(instr)
        elif isinstance(instr, OptionalSentinelInstr): self.gen_optional_sentinel(instr)
        elif isinstance(instr, RefInstr): self.gen_ref(instr)
        elif isinstance(instr, PhiInstr): self.gen_phi(instr)
        elif isinstance(instr, ApproxInstr):
            pass  # pure annotation — no codegen
        else:
            raise NotImplementedError(f"Unknown instruction: {type(instr)}")

    # ------------------------------------------------------------------
    # Main entry
    # ------------------------------------------------------------------

    def generate(self) -> str:
        self.lines = []
        self.str_labels = []
        self.str_map = {}
        self.big_labels = []
        self.big_map = {}

        self.emit(".intel_syntax noprefix")
        self.emit(".text")
        self.emit(".globl _start")
        self.emit()

        # Generate all functions
        for func in self.module.functions:
            self.gen_function(func)

        # Global string constants need their literal labels before .rodata is
        # written (the global-data section below references them).
        for g in self.module.globals:
            cv = getattr(g, 'constant_value', None)
            if cv is not None and isinstance(g.type, BaseType) and g.type.name == 'string':
                self.track_str(str(cv))

        # String constants
        # Each string has an 8-byte length header before it.
        # Layout: .quad (len+1), label → .asciz "data"
        # strlen(label) reads label[-8], subtracts 1 for null terminator.
        if self.str_labels:
            self.emit(".section .rodata")
            self.emit(".balign 8")
            for lid, sval in self.str_labels:
                escaped = (sval
                           .replace('\\', '\\\\')
                           .replace('"', '\\"')
                           .replace('\n', '\\n')
                           .replace('\t', '\\t')
                           .replace('\0', '\\0'))
                # 长度头 = 存储字节数 + 1（运行时 strlen 按 label[-8] 读，减 1 去 '\0'）。
                # 存储字节数必须是「原始字符串的 UTF-8 字节数」：GAS 的 .asciz 会把
                # \" \\n 等转义反转义回单字节（转义形式计数偏长 → toml 引号比较恒失败，
                # test_directory_build 回归）；中文按 Python 字符数计会偏短（interp
                # 报错消息尾字丢失）。#48 与第四轮均按 len(sval.encode('utf-8'))+1 定稿。
                stored_bytes = len(sval.encode('utf-8'))
                self.emit(f".quad {stored_bytes + 1}")
                self.emit(f".LC{lid}: .asciz \"{escaped}\"")
                self.emit(".balign 8")

        if self.big_labels:
            self.emit(".section .rodata")
            self.emit(".balign 8")
            base = 2**30
            for lid, value in self.big_labels:
                sign = 0 if value == 0 else (1 if value > 0 else -1)
                mag = abs(value)
                digits = []
                while mag:
                    digits.append(mag % base)
                    mag //= base
                self.emit(f".LBIG{lid}:")
                self.emit(f"    .quad {sign}")
                self.emit(f"    .quad {len(digits)}")
                for d in digits:
                    self.emit(f"    .quad {d}")
                self.emit(".balign 8")

        # Global variables in .data section
        # Collect unique global IRVars from the module
        global_vars: dict[str, IRVar] = {}
        for g in self.module.globals:
            if g.kind == VarKind.GLOBAL:
                global_vars[g.name] = g
        if global_vars:
            self.emit()
            self.emit(".section .data")
            for name, g in global_vars.items():
                lbl = self._global_label(name)
                # Runtime assembly links as a separate object and accesses Core
                # globals through the backend's mangled symbol names.
                self.emit(f".globl {lbl}")
                cv = getattr(g, 'constant_value', None)
                if isinstance(cv, list):
                    # Materialized by _init_globals (allocation + element stores).
                    self.emit(f"{lbl}: .quad 0")
                elif cv is not None:
                    if (self.bigint_mode and isinstance(g.type, BaseType)
                            and g.type.name == 'int'):
                        iv = int(cv)
                        imm_min = -(2**62)
                        imm_max = 2**62 - 1
                        if iv >= imm_min and iv <= imm_max:
                            cv = iv * 2
                    if isinstance(g.type, BaseType) and g.type.name == 'string':
                        self.emit(f"{lbl}: .quad .LC{self.str_map[str(cv)]}")
                    else:
                        self.emit(f"{lbl}: .quad {cv}")
                else:
                    self.emit(f"{lbl}: .quad 0")

        # Global initialization function — allocate heap memory for global arrays
        # (g_tokens, g_ir_vars, etc.) so they're not NULL when code accesses them.
        # Always emitted because rt.s's _start unconditionally calls _init_globals.
        if self.runtime_only:
            return "\n".join(self.lines)
        global_arrays = [g for g in self.module.globals
                         if g.kind == VarKind.GLOBAL
                         and ((isinstance(g.type, ArrayType) and g.type.size)
                              or isinstance(getattr(g, 'constant_value', None), list))]
        self.emit()
        self.emit(".text")
        self.emit(".globl _init_globals")
        self.emit("_init_globals:")
        self.emit("    push rbp")
        self.emit("    mov rbp, rsp")
        for g in global_arrays:
            values = getattr(g, 'constant_value', None)
            if isinstance(values, list):
                size = len(values) * 8
            else:
                elem_size = self._elem_size(g.type.inner)
                size = g.type.size * elem_size
            self.emit(f"    mov edi, {size}")
            self.emit("    call alloc")
            self.emit(f"    mov [rip+{self._global_label(g.name)}], rax")
            if isinstance(values, list):
                for index, value in enumerate(values):
                    self.emit(f"    mov r10, [rip+{self._global_label(g.name)}]")
                    self.emit(f"    mov qword ptr [r10 + {index * 8}], {int(value)}")
        self.emit("    pop rbp")
        self.emit("    ret")
        self.emit()

        return '\n'.join(self.lines)
