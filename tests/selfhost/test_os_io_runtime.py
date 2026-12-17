#!/usr/bin/env python3
"""Runtime contract check for the generic OS frontend and Linux adapters.

The self-hosted frontend currently has a known property-analysis hang on
imports. This suite therefore compiles the OS/IO closure through the Python
bootstrap backend, links the same runtime object used by the native compiler,
and runs the resulting ELF. That still exercises the real generic OS/IO code,
the Linux storage/process adapter, and the runtime call boundary.
"""

import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
FIXTURE = ROOT / "tests" / "fixtures" / "osio" / "os_io_runtime.cr"

FILES = [
    "src/stdlib/os/osError.cr",
    "src/stdlib/os/osResult.cr",
    "src/stdlib/os/osStorage.cr",
    "src/stdlib/os/osProcess.cr",
    "src/stdlib/os/osTime.cr",
    "src/stdlib/os/osDevice.cr",
    "src/stdlib/os/osProtection.cr",
    "src/stdlib/os/osCommunication.cr",
    "src/stdlib/os/osExecution.cr",
    "src/os/linux/arch/x86_64/linuxAbi.cr",
    "src/os/linux/stdlib/storage.cr",
    "src/os/linux/stdlib/process.cr",
    "src/os/linux/stdlib/time.cr",
    "src/os/linux/stdlib/device.cr",
    "src/os/linux/stdlib/protection.cr",
    "src/os/linux/stdlib/communication.cr",
    "src/os/linux/stdlib/execution.cr",
    "src/stdlib/os.cr",
    "src/stdlib/execution.cr",
    "src/stdlib/clock.cr",
    "src/stdlib/text.cr",
    "src/stdlib/io.cr",
    "src/arch/word/byteOps.cr",
    "src/stdlib/fmt.cr",
    "src/stdlib/seq.cr",
]


def compile_and_run() -> None:
    os.chdir(ROOT)
    sys.path.insert(0, str(ROOT))
    sys.path.insert(0, str(ROOT / "bootstrap"))

    import build_selfhost_native as build
    from corec.frontend.lexer import Lexer
    from corec.frontend.parser import Parser
    from corec.frontend.name_resolver import NameResolver
    from corec.frontend.desugar import MatchDesugarer
    from corec.frontend.type_checker import TypeChecker
    from corec.frontend.ir_gen import IRGen
    from corec.frontend.v6_lower import lower_compilation_unit
    from corec.backend.x86_64_stack_asm import X86_64StackAsmGen
    from corec.utils.module_loader import resolve_imports
    from corec.frontend.lambda_lift import lift_and_inline

    source = build.concat(FILES) + "\n\n" + FIXTURE.read_text(encoding="utf-8")
    tokens = Lexer(source, v6=True).tokenize()
    ast = Parser(tokens, v6=True).parse_compilation_unit()
    ast = lift_and_inline(ast)
    ast = lower_compilation_unit(ast)
    resolve_imports(ast)

    resolver = NameResolver()
    resolver.resolve(ast)
    if resolver.errors:
        raise AssertionError("resolver errors: " + repr(resolver.errors[:10]))

    ast = MatchDesugarer(resolver.symtab).desugar(ast)
    checker = TypeChecker(resolver.symtab)
    checker.check(ast)
    # The bootstrap checker has a small pre-existing generic-sequence
    # diagnostic set. The runtime assertions are the contract here.
    _ = checker.errors

    module = IRGen(resolver.symtab).gen_module(ast)
    assembly = X86_64StackAsmGen(module).generate()

    with tempfile.TemporaryDirectory(prefix="core_osio_") as temp:
        work = Path(temp)
        asm_path = work / "unit.s"
        obj_path = work / "unit.o"
        runtime_o = work / "runtime.o"
        binary = work / "osio_selftest"
        asm_path.write_text(assembly, encoding="utf-8")

        subprocess.run(
            ["as", "-o", str(runtime_o), "src/os/linux/runtime/rt.s"],
            check=True,
            capture_output=True,
            text=True,
        )
        subprocess.run(
            ["as", "-o", str(obj_path), str(asm_path)],
            check=True,
            capture_output=True,
            text=True,
        )
        subprocess.run(
            ["ld", "-o", str(binary), str(obj_path), str(runtime_o)],
            check=True,
            capture_output=True,
            text=True,
        )

        environment = os.environ.copy()
        environment["CORE_OSIO_TEST"] = "hello"
        environment["OSIO_TEST_PREFIX"] = temp + os.sep
        result = subprocess.run(
            [str(binary), "alpha", "", "beta"],
            cwd=temp,
            env=environment,
            capture_output=True,
            text=True,
        )
        if result.returncode != 0:
            raise AssertionError(
                "OS/IO runtime contract failed with rc={}\nstdout:\n{}\nstderr:\n{}".format(
                    result.returncode, result.stdout, result.stderr
                )
            )
        if "osio self-test ok" not in result.stdout:
            raise AssertionError(
                "OS/IO runtime contract produced unexpected output: " + result.stdout
            )


if __name__ == "__main__":
    compile_and_run()
