// m1: feature=M2.error/error-set-union
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Spec: syntax.md §11.4.  `f1` and `f2` contribute distinct error enums to
// main's error set; each adjacent catch removes its own handled error.  f1
// succeeds (1), f2 fails with E2::B and is caught with return 0.
//
// Target: sequential error sets are merged and locally handled without an
// explicit union declaration.

enum E1:
    | A

enum E2:
    | B

fn f1(ok: bool) -> int:
    if ok:
        return 1
    return Err E1::A

fn f2(ok: bool) -> int:
    if ok:
        return 2
    return Err E2::B

fn main() -> int:
    a := f1(true)
    catch:
        | E1::A => return 3
    b := f2(false)
    catch:
        | E2::B => return 0
    return a + b - 3
