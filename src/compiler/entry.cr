// Project-mode entry point.
//
// `main` is the runtime's contract and it speaks in a process code; the compiler's own entry returns an `ExitStatus`. The
// conversion happens here, at the one place that touches the process boundary, so no language-level function has to carry
// a platform convention.
import @os os_result
import @platform process

fn main() -> int:
    return exitCodeOf(compiler_main())
