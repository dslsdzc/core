// m1: feature=B1.expected-type/argument
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Spec: syntax.md §5.3, §5.10, §8.1.  The callee parameter type is the only
// expected type available for the literal; it must select SBox rather than
// the first record with the same field-name set.
//
// Also exercises M1-B5 (call-argument compatibility): the expected parameter
// type must be applied before/while checking the argument.
//
// Target: argument `<val: "world">` binds to SBox.

type Box = <
    val: int
>

type SBox = <
    val: string
>

fn box_len(b: SBox) -> int:
    return str_len(b.val)

fn main() -> int:
    return box_len(<val: "world">) - 5
