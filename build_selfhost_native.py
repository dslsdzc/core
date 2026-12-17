#!/usr/bin/env python3
"""
Build native x86-64 binaries of the self-hosted Core compiler.

Produces the active binaries:
  build/corec        — frontend: .cr → .ccr/.cir
  build/corearch     — backend:  .ccr → binary/asm
  build/corearch-test — backend with test hooks

Pipeline (fast path — no interpreter bottleneck, no gcc dependency):
1. Concatenate sources for each binary
2. Run through bootstrap Lexer → Parser → NameResolver → TypeChecker → IRGen
3. Generate x86-64 assembly via X86_64StackAsmGen
4. Assemble + link with rt.s using as + ld

清单分段（x86 实例化设计 §3——三轴组合；波 1 结构波已实施，Task 1-7 收官）：
  段内/段间**相对顺序 = 行为定义面**（平铺编译单元的声明序/全局序），分段只做
  命名与按序组合，顺序与拆分前逐一对应，不可乱序。
  架构轴 `arch_x86_64_files` × 格式轴 `format_elf_files` × OS 轴 `os_linux_files`
  （波 1 落位：Task 1 三轴搬迁 + 组合根 / Task 3/4 frame 入架构轴 /
  Task 2/5/6 entry·callseq·syscall 入 OS 轴——**全轴已就位**）+ 组合根
  `x86_linux_elf_target_files`（target triple 命名：project-mode 入口链，不入
  concat——见段注释）。
"""
import sys, os, subprocess, io, contextlib, time, argparse, hashlib, json

sys.path.insert(0, 'bootstrap')
from compiler_manifest import COREC_FILES

BASE = os.path.dirname(__file__)
# Per-process runtime object: concurrent builds must not overwrite the object
# another invocation is about to link (see emit()).
RUNTIME_OBJ = f'build/runtime.{os.getpid()}.o'


# ── 清单分段（按三轴组织——concat = 按确定顺序组合）────────────────────

# 与轴无关的公共面：runtime + stdlib + 前端共享数据结构。
common_files = [
    'src/stdlib/os/osError.cr',
    'src/stdlib/os/osResult.cr',
    'src/stdlib/os/osStorage.cr',
    'src/stdlib/os/osProcess.cr',
    'src/stdlib/os/osTime.cr',
    'src/stdlib/os/osDevice.cr',
    'src/stdlib/os/osProtection.cr',
    'src/stdlib/os/osCommunication.cr',
    'src/stdlib/os/osExecution.cr',
    'src/os/linux/arch/x86_64/linuxAbi.cr',
    'src/os/linux/stdlib/storage.cr',
    'src/os/linux/stdlib/process.cr',
    'src/os/linux/stdlib/time.cr',
    'src/os/linux/stdlib/device.cr',
    'src/os/linux/stdlib/protection.cr',
    'src/os/linux/stdlib/communication.cr',
    'src/os/linux/stdlib/execution.cr',
    'src/stdlib/os.cr',
    'src/stdlib/execution.cr',
    'src/stdlib/clock.cr',
    'src/stdlib/text.cr',
    'src/stdlib/io.cr',
    'src/arch/word/byteOps.cr',
    'src/stdlib/wordOps.cr',
    'src/kernel/bytes.cr',
    'src/stdlib/fmt.cr',
    'src/stdlib/hashmap.cr',
    'src/stdlib/cli/cliTypes.cr',
    'src/stdlib/cli/cliLookup.cr',
    'src/stdlib/cli/cliHelp.cr',
    'src/stdlib/cli.cr',
    'src/stdlib/panic.cr',
    'src/stdlib/assert.cr',
    'src/stdlib/seq.cr',
    'src/compiler/wire.cr',
    'src/compiler/model.cr',
    'src/compiler/strings.cr',
    'src/compiler/scratch.cr',
    'src/arch/word/encoding/ccr_schema.cr',
    'src/compiler/backendView.cr',
]

# HIT 通用内核段：src/arch/hit/ 只放与平台无关的表模型（表/事件/投影/步、
# 加载和校验）。x86 实例的适配、发射、类型化降低和表数据都在架构轴。
# The HIT table is linked as typed data (coreX86Table.cr); the runtime TOML
# loader kernel is no longer part of the backend.
hit_engine_files = [
    # v13 typed backend program; consumed only by the backend.
    'src/arch/hit/ccr_program.cr',
    'src/arch/hit/corearchState.cr',
    'src/arch/hit/corearchView.cr',
]

# 语义内核段（lattice——范式无关，corec/corearch 双 concat 共享）。
kernel_files = [
    'src/lattice/regalloc_cag.cr',
    'src/lattice/stub_regalloc.cr',
]

# ① 架构轴 x86_64：寄存器分配 CAG + 指令编码 + 字节尺寸单源（sizes.cr）
# + tagged BigInt 立即数/装箱辅助（int_rep.cr）与运行时 blob。
arch_x86_64_files = [
    # 后端显式状态记录（一个发射过程一份）。
    'src/arch/x86_64/backendContext.cr',
    # HIT x86 实例：适配（字段/角色/REX/ModRM/glue/runtime）、发射计划、
    # 类型化事件流与降低/合成。通用内核在 hit_engine_files。
    'src/arch/x86_64/hit_x86.cr',
    # 内嵌的 HIT 表数据（由 core-x86.toml 生成，类型化记录，不是字符串）。
    'src/arch/x86_64/coreX86Table.cr',
    'src/arch/x86_64/hit_emit.cr',
    'src/arch/x86_64/hit_lower.cr',
    # Target layout helpers. corearch reconstructs NOD access widths and array
    # strides from these instead of reading target facts back from .ccr. The
    # mp_* interface is target-owned (x86_mapping.cr) and depends only on
    # common_files; the front-end MappingPlan in compiler/mapping.cr is corec-only.
    'src/arch/x86_64/corearchMapping.cr',
    'src/arch/x86_64/backend_schema.cr',
    'src/arch/x86_64/backend_arrays.cr',
    'src/arch/x86_64/regalloc.cr',
    'src/arch/x86_64/backendDevHooksStub.cr',
    'src/arch/x86_64/sizes.cr',
    'src/arch/x86_64/int_rep.cr',
    'src/os/linux/runtime/bigint_blob.cr',
    'src/os/linux/runtime/alloc_blob.cr',
    'src/os/linux/runtime/conc_blob.cr',
    'src/arch/x86_64/instr.cr',
    'src/arch/x86_64/frame.cr',
]

# ② 格式轴 ELF：重定位 + 容器/段/phdr + 链接机制。
format_elf_files = [
    'src/format/elf/elf.cr',
]

# ③ OS 轴 Linux：syscall/callseq/entry（波 1 Task 2/5/6 已全部落位——波 2 参数化待启）。
# entry.cr（Task 2 落位）= _start 发射序 emit_start/emit_start_size——
# 自 src/format/elf/elf.cr 整函数搬迁；跨轴调用经本 concat 扁平单元解析。
# callseq.cr（Task 5 落位）= SysV AMD64 调用约定序列（参数分派/栈参/栈清理/
# 返回值/直接调用——自 instr.cr emit_instr 内联段落抽出；三处同源合流见文件
# 头注）；跨轴消费 x86_64/instr.cr 编码原语。
# syscall.cr（Task 6 落位）= Linux syscall 约定发射序（syscall3/syscall4 内置
# 体——自 instr.cr 内置体分派链抽出；rax 号 + rdi/rsi/rdx(/r10) 参数序 + 0F 05
# + rax 回存；内置体名索引扫描段留 elf.cr 原位）；跨轴消费 x86_64/instr.cr
# 编码原语（e2_mov/e2_w8/e2_store_ret）。
os_linux_files = [
    'src/os/linux/file_mode.cr',
]

# 融合层：x86 机器指令 × Linux ABI。机器绑定与系统调用约定的结合点只在
# target 目录；架构轴、格式轴和 OS 轴都不得各自内联这份知识。
x86_linux_fusion_files = [
    'src/targets/x86_64/linux/elf/machineImage.cr',
    'src/targets/x86_64/linux/elf/scheduleRebuild.cr',
    'src/targets/x86_64/linux/elf/ld.cr',
    'src/targets/x86_64/linux/elf/entry.cr',
    'src/targets/x86_64/linux/elf/callseq.cr',
    'src/targets/x86_64/linux/elf/syscall.cr',
    'src/targets/x86_64/linux/elf/backendEntry.cr',
]

# 后端收尾段：ccr 载入 + 运行时 stdlib 桥 + corearch 入口。
backend_support_files = [
    'src/compiler/backendEntryView.cr',
    'src/compiler/ccr_opcode.cr',
    'src/arch/word/encoding/ccr_records.cr',
    'src/arch/word/encoding/ccr_read.cr',
    'src/arch/x86_64/backend_flags.cr',
]

# 组合根（x86_64/linux/elf target triple）：project-mode 入口链——`corec build
# src/targets/x86_64/linux/elf` 的入口 = 该目录 main.cr（load_project 直读）+
# _import.cr（load_imports 直读）+ Core.toml（工程名）。**不入 concat**：
# main.cr 的 fn main 与 concat 追加的 wrapper 冲突，且其 .cr 经 project-mode
# 独立纳入（stage0/stage 链即此入口）。仅纳入清单存在性守卫。
x86_linux_elf_target_files = [
    'src/targets/x86_64/linux/elf/main.cr',
    'src/targets/x86_64/linux/elf/_import.cr',
    'src/targets/x86_64/linux/elf/Core.toml',
    'src/targets/x86_64/linux/elf/machineImage.cr',
    'src/targets/x86_64/linux/elf/scheduleRebuild.cr',
    'src/targets/x86_64/linux/elf/ld.cr',
    'src/targets/x86_64/linux/elf/entry.cr',
    'src/targets/x86_64/linux/elf/callseq.cr',
    'src/targets/x86_64/linux/elf/syscall.cr',
    'src/targets/x86_64/linux/elf/backendEntry.cr',
]


def corec_frontend_files():
    # corec is a frontend binary. Target/architecture/format files belong to
    # corearch and must not enter the frontend unit; otherwise corec checks
    # backend code it never links.
    excluded_axes = ('src/targets/', 'src/arch/', 'src/format/')
    return [
        f for f in COREC_FILES
        if (not f.startswith(excluded_axes))
        or f.startswith('src/arch/word/encoding/')
        or f == 'src/arch/word/byteOps.cr'
    ]


def concat(files, wrapper_fn=None, with_ranges=False):
    """Concatenate .cr files, optionally appending a main wrapper.

    with_ranges=True also returns {path: (start_line, end_line)} in the flat
    unit. The line map carries module identity for qualified calls: the flat
    unit has no `import` statements, so the loader tags declarations from a
    known module file (stdlib `fmt`) with their module alias.
    """
    parts = []
    ranges = {}
    cursor = 1
    for f in files:
        path = os.path.join(BASE, f)
        if os.path.exists(path):
            with open(path, encoding='utf-8') as fh:
                content = fh.read().strip()
                if content:
                    # This build creates one flat compilation unit from an explicit
                    # dependency closure, so per-file imports would appear after
                    # declarations and are both invalid and redundant.
                    content = '\n'.join(
                        line for line in content.splitlines()
                        if not line.strip().startswith('import ')
                    )
                    block = f"// === {f} ===\n{content}"
                    parts.append(block)
                    nlines = block.count('\n') + 1
                    ranges[f] = (cursor, cursor + nlines - 1)
                    cursor += nlines + 2  # parts are joined with '\n\n'
    src = '\n\n'.join(parts)
    if wrapper_fn:
        # v4（T3）：wrapper 必须用目标语法形——`: ` + layout region，不用花括号。
        # 这行是承重面：不改它，T1/T2 翻到 v4 后整个自举链在第一步就断。
        src += f'\n\nfn main() -> int:\n    return {wrapper_fn}()\n'
    if with_ranges:
        return src, ranges
    return src


# ── 构建守卫（x86 实例化设计 §3——吸收 ld 单元静默缺陷教训）──────────────

def guard_manifest(files, label):
    """守卫①：清单文件存在性断言——缺失 = 构建早失败（防路径漂/搬迁漏改）。"""
    missing = [f for f in files if not os.path.exists(os.path.join(BASE, f))]
    if missing:
        print(f"[GUARD FAIL] {label}: {len(missing)} manifest entr(y|ies) missing:")
        for f in missing:
            print(f"  - {f}")
        sys.exit(1)
    print(f"[GUARD] {label}: manifest OK ({len(files)} files)")


# 守卫②：**bootstrap-concat 日志**诊断计数非零 = 失败门（TODO #2026-09-10-2 建议③的
# concat 面落地）。背景：project-mode 单元曾以 rc=0 + 产物正常 + 全套互测
# byte-identical 通过而**静默吞掉** 34 行 error[（N06 未定义函数 / N01 未定义名）。
# 计数面 = `error[`（self-hosted corec 诊断前缀）
# + Python bootstrap 面的等价未定义符号消息（bootstrap 诊断不带 `error[`
# 前缀，其 checker 的未定义名消息 = 同一类静默未定义信号）。
# **作用域限制**：本门只见本文件 concat 源经 Python bootstrap 管线的日志
# （compile_and_assemble 的 _LogTee 缓冲）——self-hosted corec 的 project-mode
# 构建（`corec build <dir>`，**TODO #2026-09-10-2 ③ 的真正事发层**）不走此路径，故本门
# 对它零覆盖；该面的同类门 = tests/selfhost/test_backend_bootstrap.py 的
# run_checked（rc=0 时扫 stdout+stderr 的 `error[`）——test_backend_bootstrap
# 的 stage 链（含各核心单元 project-mode 构建）正是该门的被执行面。两门互补，
# 改一处须同步另一处。
BOOTSTRAP_UNDEFINED_MARKERS = ("Undefined name:", "Undefined function")


def guard_build_log(log_text, label):
    """守卫②：本阶段（bootstrap-concat 面）构建日志 error[/未定义符号计数必须为 0。

    project-mode 面（`corec build <dir>` 的 self-hosted 构建日志）不经此函数——
    见 tests/selfhost/test_backend_bootstrap.py run_checked 内的对应门。
    """
    hits = [ln for ln in log_text.splitlines() if "error[" in ln]
    undef = sum(log_text.count(m) for m in BOOTSTRAP_UNDEFINED_MARKERS)
    if hits or undef != 0:
        print(f"[GUARD FAIL] {label}: build log diagnostics — "
              f"error[ lines = {len(hits)}, undefined-symbol marks = {undef}")
        for ln in hits[:40]:
            print(f"  {ln}")
        sys.exit(1)
    print(f"[GUARD] {label}: build log clean (error[ = 0, undefined = 0)")


CHECKER_BASELINE_PATH = os.path.join(BASE, 'tools', 'baseline', 'bootstrap_checker_warnings.json')


def load_checker_baseline():
    if not os.path.exists(CHECKER_BASELINE_PATH):
        return {}
    with open(CHECKER_BASELINE_PATH, 'r', encoding='utf-8') as stream:
        return json.load(stream)


def handle_checker_diagnostics(label, errors):
    # The bootstrap TypeChecker still has a legacy baseline of known
    # non-fatal diagnostics (V6 constructs its old type model cannot express).
    # Keep that history explicit: any new or changed diagnostic fails the
    # build, so a malformed type can no longer be silently compiled into a
    # native compiler. Update the baseline deliberately when the diagnostic
    # set changes.
    diagnostics = sorted(str(item) for item in errors)
    if diagnostics:
        print(f"  Type check completed with {len(diagnostics)} diagnostic(s) (baseline-gated)")
    else:
        print("  Type check passed")
    if os.environ.get('CORE_RECORD_CHECKER_BASELINE') == '1':
        baseline = load_checker_baseline()
        baseline[label] = diagnostics
        os.makedirs(os.path.dirname(CHECKER_BASELINE_PATH), exist_ok=True)
        with open(CHECKER_BASELINE_PATH, 'w', encoding='utf-8') as stream:
            json.dump(baseline, stream, indent=2, ensure_ascii=False, sort_keys=True)
            stream.write('\n')
        print(f"  recorded checker baseline for {label} ({len(diagnostics)} diagnostics)")
        return
    baseline = load_checker_baseline()
    if label not in baseline:
        print(f"[CHECKER FAIL] {label}: no recorded bootstrap checker baseline")
        sys.exit(1)
    expected = sorted(str(item) for item in baseline[label])
    if diagnostics == expected:
        return
    new_items = [item for item in diagnostics if item not in expected]
    gone_items = [item for item in expected if item not in diagnostics]
    print(f"[CHECKER FAIL] {label}: bootstrap type check diagnostics changed "
          f"(new={len(new_items)}, gone={len(gone_items)})")
    for item in new_items[:40]:
        print(f"  new: {item}")
    for item in gone_items[:40]:
        print(f"  gone: {item}")
    print("  update tools/baseline/bootstrap_checker_warnings.json deliberately")
    sys.exit(1)


class _LogTee:
    """stdout 分流：终端（实时可见）+ 内存缓冲（供守卫②扫描本阶段日志）。"""

    def __init__(self, stream, buf):
        self._stream = stream
        self._buf = buf

    def write(self, s):
        self._buf.write(s)
        return self._stream.write(s)

    def flush(self):
        self._stream.flush()


_BOOTSTRAP_KEY = None


def bootstrap_compiler_key() -> str:
    """Content identity of the Python compiler that produces the artifact."""
    global _BOOTSTRAP_KEY
    if _BOOTSTRAP_KEY is not None:
        return _BOOTSTRAP_KEY
    digest = hashlib.sha256()
    for root, _dirs, names in os.walk('bootstrap/corec'):
        for name in sorted(n for n in names if n.endswith('.py')):
            path = os.path.join(root, name)
            digest.update(path.encode())
            with open(path, 'rb') as stream:
                digest.update(stream.read())
    digest.update(os.path.abspath(__file__).encode())
    with open(__file__, 'rb') as stream:
        digest.update(stream.read())
    _BOOTSTRAP_KEY = digest.hexdigest()
    return _BOOTSTRAP_KEY


def artifact_identity(src: str, module_aliases) -> str:
    digest = hashlib.sha256()
    digest.update(src.encode())
    if module_aliases:
        digest.update(repr(sorted(module_aliases.items())).encode())
    with open(RUNTIME_OBJ, 'rb') as stream:
        digest.update(stream.read())
    digest.update(bootstrap_compiler_key().encode())
    return digest.hexdigest()


def emit(asm, out_name):
    """Assemble + link the generated assembly into build/{out_name}.

    Intermediate `.s`/`.o` names carry the PID: two concurrent builds otherwise
    overwrite/delete each other's intermediates between `as` and `ld`, which
    surfaces as a bogus "cannot find build/<name>.o" or a truncated assembly.
    """
    os.makedirs('build', exist_ok=True)
    tag = f'.{os.getpid()}'
    asm_path = f'build/{out_name}{tag}.s'
    obj_path = f'build/{out_name}{tag}.o'
    with open(asm_path, 'w', encoding='utf-8') as f:
        f.write(asm)

    result = subprocess.run(['as', '-o', obj_path, asm_path],
                            capture_output=True, text=True)
    if result.returncode != 0:
        print(f"  Assembly failed: {result.stderr}")
        sys.exit(1)

    result = subprocess.run(['ld', '-o', f'build/{out_name}',
                             obj_path, RUNTIME_OBJ],
                            capture_output=True, text=True)
    if result.returncode != 0:
        print(f"  Link failed: {result.stderr}")
        sys.exit(1)

    print(f"  -> build/{out_name}")
    print()


def compile_and_assemble(src, label, out_name, module_aliases=None):
    """Run full pipeline on src, produce binary at build/{out_name}."""
    if SELECTED_BINARIES is not None and out_name not in SELECTED_BINARIES:
        print(f"--- {label} --- (skipped: not selected)")
        return
    started = time.time()
    identity = ''
    stamp_path = f'build/{out_name}.buildkey'
    if os.environ.get('CORE_BUILD_FORCE') != '1' and os.path.exists(f'build/{out_name}') and os.path.exists(stamp_path):
        identity = artifact_identity(src, module_aliases)
        with open(stamp_path, 'r', encoding='utf-8') as stream:
            if stream.read().strip() == identity:
                print(f"--- {label} ---")
                print(f"  build/{out_name} is up to date")
                return
    from corec.frontend.lexer import Lexer
    from corec.frontend.parser import Parser
    from corec.frontend.name_resolver import NameResolver
    from corec.frontend.desugar import MatchDesugarer
    from corec.frontend.type_checker import TypeChecker
    from corec.frontend.ir_gen import IRGen
    from corec.frontend.v6_lower import lower_compilation_unit
    from corec.backend.x86_64_stack_asm import X86_64StackAsmGen
    from corec.utils.module_loader import resolve_imports
    from corec.syntax.ast import FunctionDecl

    print(f"--- {label} ---")

    build_timing = os.environ.get('CORE_BUILD_TIMING') == '1'
    phase_started = time.perf_counter()
    def build_mark(name):
        nonlocal phase_started
        if build_timing:
            now = time.perf_counter()
            print(f"  [{name}] {now - phase_started:.2f}s", file=sys.stderr)
            phase_started = now

    log = io.StringIO()
    with contextlib.redirect_stdout(_LogTee(sys.__stdout__, log)):
        # Λ0：自举源已是 V6 文本；bootstrap 默认前端切到 V6（S12/E1）。
        # v6_lower 只做 V6 AST -> 既有管线形状的适配（Param/具名关系/this）。
        lex = Lexer(src, v6=True)
        tokens = lex.tokenize()
        print(f"  Tokens: {len(tokens)}")
        build_mark('lex')
        ast = Parser(tokens, v6=True).parse_compilation_unit()
        build_mark('parse')
        from corec.frontend.lambda_lift import lift_and_inline
        ast = lift_and_inline(ast)
        build_mark('lambda-lift')
        ast = lower_compilation_unit(ast)
        build_mark('v6-lower')
        if module_aliases:
            # Flat-unit equivalent of `import <file> : <alias>` tagging in
            # module_loader.resolve_imports: attribute declarations back to the
            # module file they were concatenated from.
            for alias, (start, end) in module_aliases.items():
                for decl in ast.declarations:
                    if (isinstance(decl, FunctionDecl)
                            and start <= decl.line <= end):
                        decl._module_alias = alias
        resolve_imports(ast)
        build_mark('imports')
        resolver = NameResolver()
        resolver.resolve(ast)
        build_mark('name-resolve')
        desugarer = MatchDesugarer(resolver.symtab)
        ast = desugarer.desugar(ast)
        build_mark('desugar')
        checker = TypeChecker(resolver.symtab)
        checker.check(ast)
        build_mark('type-check')
        if resolver.errors:
            print("  Errors:", resolver.errors)
            sys.exit(1)
        handle_checker_diagnostics(label, checker.errors)

        ir_gen = IRGen(resolver.symtab)
        mod = ir_gen.gen_module(ast)
        print(f"  Functions: {len(mod.functions)}")
        build_mark('ir-gen')

    # 守卫②：诊断面（error[/未定义符号）在本阶段日志内必须为零。
    guard_build_log(log.getvalue(), label)

    asm_gen = X86_64StackAsmGen(mod)
    asm = asm_gen.generate()
    build_mark('asm')
    print(f"  Assembly: {len(asm)} bytes")

    emit(asm, out_name)
    if identity == '':
        identity = artifact_identity(src, module_aliases)
    with open(stamp_path, 'w', encoding='utf-8') as stream:
        stream.write(identity)
    build_mark('emit')
    print(f"  ({time.time() - started:.2f}s)")


def build_runtime():
    """Build the shared runtime .o once."""
    print("--- Runtime (rt.s) ---")
    result = subprocess.run(['as', '-o', RUNTIME_OBJ, 'src/os/linux/runtime/rt.s'],
                            capture_output=True, text=True)
    if result.returncode != 0:
        print(f"  Assembly failed: {result.stderr}")
        sys.exit(1)
    print(f"  -> {RUNTIME_OBJ}\n")
    # Stable alias for CI artifact packaging (single build job); linking still
    # uses the per-process object to avoid concurrent-build races.
    import shutil
    shutil.copyfile(RUNTIME_OBJ, 'build/runtime.o')


def main():
    parser = argparse.ArgumentParser(description='Build Core native binaries')
    parser.add_argument(
        '--only',
        default='corec,corearch,corearch-test',
        help='comma-separated binaries to build (default: all)',
    )
    args = parser.parse_args()
    valid = {'corec', 'corearch', 'corearch-test'}
    selected = {name.strip() for name in args.only.split(',') if name.strip()}
    if not selected or selected - valid:
        parser.error('--only must name any of: ' + ', '.join(sorted(valid)))
    global SELECTED_BINARIES
    SELECTED_BINARIES = selected
    if hasattr(sys.stdout, 'reconfigure'):
        sys.stdout.reconfigure(line_buffering=True)
    overall_started = time.time()
    print("=== Building Core native binaries ===\n")
    print("  targets: " + ", ".join(sorted(selected)) + "\n")

    os.makedirs('build', exist_ok=True)

    # The HIT table has one authored source: core-x86.toml. The checked-in
    # generated Core file must match it before anything is compiled.
    freshness = subprocess.run(
        [sys.executable, 'tools/gen_core_x86_table.py', '--check'],
        capture_output=True, text=True)
    if freshness.returncode != 0:
        print(freshness.stdout.strip())
        print(freshness.stderr.strip())
        sys.exit(1)

    build_runtime()

    # corec — frontend: .cr → .ccr/.cir
    corec_files = corec_frontend_files()
    guard_manifest(corec_files, 'corec')
    corec_src, corec_ranges = concat(corec_files, wrapper_fn='compiler_main',
                                     with_ranges=True)
    module_aliases = {'fmt': corec_ranges['src/stdlib/fmt.cr']}
    # Persist the exact input for the Core self-host chain (corec -> corec2 ->
    # corec3). Regenerating it here prevents a stale build/corec_self.cr from
    # silently compiling old sources during bootstrap.
    with open(os.path.join(BASE, 'build', 'corec_self.cr'), 'w', encoding='utf-8') as fh:
        fh.write(corec_src)
    compile_and_assemble(corec_src, label='corec', out_name='corec',
                         module_aliases=module_aliases)

    # corearch — backend: .ccr → binary/asm
    # 段顺序 = 行为定义面：common → hit → kernel → 架构轴 → 格式轴 → OS 轴
    # → 后端收尾（与拆分前清单逐一对应）。组合根 x86_linux_elf_target_files 不入
    # concat（见段注释）——单独纳入存在性守卫。
    corearch_files = (common_files + hit_engine_files + kernel_files +
                      arch_x86_64_files + format_elf_files + x86_linux_fusion_files +
                      os_linux_files + backend_support_files)
    guard_manifest(corearch_files, 'corearch')
    guard_manifest(x86_linux_elf_target_files, 'x86_64/linux/elf target')
    compile_and_assemble(
        concat(corearch_files, wrapper_fn='corearchMain'),
        label='corearch',
        out_name='corearch',
    )

    # corearch-test — the same backend plus the test-only injection hooks. Only
    # this binary links the real hooks; production corearch keeps the stub.
    corearch_test_files = [
        'src/arch/x86_64/backendDevHooks.cr'
        if path.endswith('backendDevHooksStub.cr') else path
        for path in corearch_files
    ]
    guard_manifest(corearch_test_files, 'corearch-test')
    compile_and_assemble(
        concat(corearch_test_files, wrapper_fn='corearchMain'),
        label='corearch-test',
        out_name='corearch-test',
    )

    print("=== BUILD SUCCESS ===")
    if 'corec' in selected:
        print("  build/corec     — frontend:  .cr → .ccr/.cir")
    if 'corearch' in selected:
        print("  build/corearch  — backend:   .ccr → binary")
    if 'corearch-test' in selected:
        print("  build/corearch-test — backend with test hooks")
    print(f"total: {time.time() - overall_started:.2f}s")


if __name__ == '__main__':
    main()
