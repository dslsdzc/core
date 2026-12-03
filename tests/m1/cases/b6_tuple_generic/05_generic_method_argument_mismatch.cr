// m1: feature=B6.generic/method-argument-mismatch
// m1: expect=reject
// m1: judge=check
// m1: code=TF10
//
// Spec: syntax.md §6.3, §12.5.  The interface method `scale(this, n: int)`
// requires an int argument; `x.scale("two")` supplies a string.  The generic
// receiver x is inferred as int at the call site.
//
// Target: TF10 (argument 2 of method scale: expected int, got string).  The
// current call path accepts this file and is expected to be red.

interface Scale:
    fn scale(this, n: int) -> int

impl Scale for int:
    fn scale(this, n: int) -> int:
        return this * n

fn call(x):
    return x.scale("two")

fn main() -> int:
    return call(3)
