// m1: feature=M2.error/catch-unmatched-propagates
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Spec: syntax.md §11.2, §11.4.  The inner catch only handles Missing, so
// Denied propagates out of `inner` and is handled by main's catch.  main
// returns 0 from that outer handler.
//
// Target: unmatched errors are not swallowed; they propagate to the next
// enclosing catch.

enum LoadError:
    | Missing
    | Denied

fn load(ok: bool) -> int:
    if ok:
        return 7
    return Err LoadError::Denied

fn inner() -> int:
    x := load(false)
    catch:
        | LoadError::Missing => return 1
    return x

fn main() -> int:
    y := inner()
    catch:
        | LoadError::Denied => return 0
    return y + 2
