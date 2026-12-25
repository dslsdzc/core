// m1: feature=M2.error/err-payload
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Spec: syntax.md §11.1, §11.3, §7.2.  `Err LoadError::Missing("gone")`
// carries a string payload; the catch arm binds it as `msg` and returns
// str_len("gone") - 4 == 0.  The Denied arm must not be selected.
//
// Target: Err payload construction and payload-pattern binding work.

enum LoadError:
    | Missing(string)
    | Denied(int)

fn load(ok: bool) -> int:
    if ok:
        return 7
    return Err LoadError::Missing("gone")

fn main() -> int:
    x := load(false)
    catch:
        | LoadError::Missing(msg) => return str_len(msg) - 4
        | LoadError::Denied(code) => return 1
    return 2
