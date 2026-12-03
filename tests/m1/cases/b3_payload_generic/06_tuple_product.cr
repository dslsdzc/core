// m1: feature=B3.tuple/product
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Spec: syntax.md §3.1, §5.10: tuple member identity is positional; the
// tuple type is written `(int, string)` and indexed by position.
//
// Target: p[0] == 7 and str_len(p[1]) == 4.

type Pair = (int, string)

fn main() -> int:
    p : Pair = (7, "core")
    if p[0] != 7:
        return 1
    return str_len(p[1]) - 4
