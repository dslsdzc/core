// m1: feature=B6.generic/argument-mismatch
// m1: expect=reject
// m1: judge=check
// m1: code=TF07
//
// Spec: syntax.md §6.1, §6.5, §8.1.  `identity` is instantiated as string at
// this call site; the result flows into `take_int(x: int)`.  The second call
// no longer matches the int parameter.
//
// Target: TF07 (argument 1 of take_int: expected int, got string).

fn identity(x):
    return x

fn take_int(x: int) -> int:
    return x

fn main() -> int:
    return take_int(identity("text"))
