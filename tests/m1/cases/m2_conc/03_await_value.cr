// m1: feature=M2.conc/await-value
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// await of a ready value returns that value (the future-like value model).

fn main() -> int:
    x := 9
    y := await x
    return y - 9
