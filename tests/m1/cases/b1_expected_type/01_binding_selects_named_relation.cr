// m1: feature=B1.expected-type/binding
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Spec: syntax.md §5.3 (explicit annotations resolve candidates), §5.10
// (structural relation identity).  Box and SBox share the field name `val`;
// only the annotation `b : SBox` selects the string-valued shape.
//
// Target: `b` has type SBox; no TA02/TS03 ambiguity diagnostic.

type Box = <
    val: int
>

type SBox = <
    val: string
>

fn box_len(b: SBox) -> int:
    return str_len(b.val)

fn main() -> int:
    b : SBox = <val: "world">
    if box_len(b) != 5:
        return 1
    return 0
