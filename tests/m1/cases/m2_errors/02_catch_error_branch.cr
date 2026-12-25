// m1: feature=M2.error/catch-error-branch
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Spec: syntax.md §11.2.  `load(false)` completes with Err Missing, the catch
// pattern matches, and the handler returns 0.  The fall-through `return 1`
// must not be reached.
//
// Target: a matched error takes its recovery branch.

enum LoadError:
    | Missing

fn load(ok: bool) -> int:
    if ok:
        return 7
    return Err LoadError::Missing

fn main() -> int:
    x := load(false)
    catch:
        | LoadError::Missing => return 0
    return x + 1
