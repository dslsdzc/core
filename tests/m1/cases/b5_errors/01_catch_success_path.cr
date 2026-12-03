// m1: feature=B5.error/catch-success
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Spec: syntax.md §11.2.  A successful adjacent expression passes its value
// through unchanged; the catch handler is not evaluated.  `load(true)` is 7,
// so main returns 7 - 7 == 0.
//
// Target: success path does not enter the error handler.

enum LoadError:
    | Missing

fn load(ok: bool) -> int:
    if ok:
        return 7
    return Err LoadError::Missing

fn main() -> int:
    x := load(true)
    catch:
        | LoadError::Missing => return 1
    return x - 7
