// m1: feature=B1.expected-type/return
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Spec: syntax.md §5.3, §5.10, §8.3.  The declared return type is the
// expected type of the result expression.
//
// Target: the returned literal has type SBox, not Box.

type Box = <
    val: int
>

type SBox = <
    val: string
>

fn make_sbox() -> SBox:
    return <val: "world">

fn main() -> int:
    b := make_sbox()
    return str_len(b.val) - 5
