// m1: feature=B1.expected-type/sequence-element
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Spec: syntax.md §5.3, §5.8, §3.10.  The annotated sequence type `[SBox]`
// supplies the expected type for every element literal.
//
// Target: both elements have type SBox; the program returns 0.

type Box = <
    val: int
>

type SBox = <
    val: string
>

fn total_len(xs: [SBox]) -> int:
    n : int, mut = 0
    for x in xs:
        n = n + str_len(x.val)
    return n

fn main() -> int:
    xs : [SBox] = [<val: "a">, <val: "bb">]
    return total_len(xs) - 3
