// m1: feature=B4.control/conditional-binding-catch
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Spec: syntax.md §10.2 and §11.2.  `if v := maybe:` evaluates the optional
// once and binds the value branch; the following `catch` only handles the
// adjacent call.  maybe is some(7), load(true) succeeds, so main returns 0.
//
// Target: accepted; both success paths return 0, failure paths are distinct.

enum LoadError:
    | Missing

fn load(ok: bool) -> int:
    if ok:
        return 7
    return Err LoadError::Missing

fn main() -> int:
    maybe : int? = 7
    if v := maybe:
        if v != 7:
            return 1
    else:
        return 2

    x := load(true)
    catch:
        | LoadError::Missing => return 3
    return x - 7
