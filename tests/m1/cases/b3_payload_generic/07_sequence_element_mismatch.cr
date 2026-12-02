// m1: feature=B3.sequence/element-type
// m1: expect=reject
// m1: judge=check
// m1: code=TK02
//
// Spec: syntax.md §5.8, §3.10: a List must form a common element relation;
// heterogeneous members must be a tuple.  There is no expected type here.
//
// Target: TK02 (first element int, later element string).

fn main() -> int:
    xs := [1, "two"]
    return 0
