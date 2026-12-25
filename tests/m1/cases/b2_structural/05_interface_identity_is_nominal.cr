// m1: feature=B2.structural/interface-nominal
// m1: expect=reject
// m1: judge=check
// m1: code=TG03
// m1: forbid=N11
//
// Spec: syntax.md §12.1 (each Interface is an independent contract) and
// §12.5 (same method name in several Interfaces is legal; the call site must
// provide enough context, otherwise it is ambiguous).
//
// Target: `x.render()` is ambiguous between P and Q (TG03).  A nominal-
// identity implementation must NOT collapse P and Q into one contract, and
// must not emit a duplicate-function N11 for the two same-named impl methods.

interface P:
    fn render(this) -> string

interface Q:
    fn render(this) -> string

impl P for int:
    fn render(this) -> string:
        return "p"

impl Q for int:
    fn render(this) -> string:
        return "q"

fn show(x):
    return x.render()

fn main() -> int:
    return str_len(show(1))
