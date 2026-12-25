// m1: feature=M2.fnval/mutable-capture
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Mutable capture: the closure writes through a shared cell, so both calls see
// each other's updates (1 then 2).

fn main() -> int:
    count : ., mut = 0
    bump := fn() -> int:
        count = count + 1
        return count
    a := bump()
    b := bump()
    return a + b - 3
