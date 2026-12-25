// m1: feature=B3.generic/identity
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Spec: syntax.md §6.1, §6.2, §6.5: one generic function is instantiated
// independently at int and string call sites.
//
// Target: identity(42) == 42 and identity("core") has length 4.

fn identity(x):
    return x

fn main() -> int:
    a := identity(42)
    b := identity("core")
    if a != 42:
        return 1
    if str_len(b) != 4:
        return 2
    return 0
