// m1: feature=M2.fnval/escape-closure
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Escaping closure: make returns a closure that captured its parameter by value;
// the environment must outlive the creating frame (heap environment).

fn make(factor: int):
    return fn(x: int): x + factor

fn main() -> int:
    f := make(10)
    return f(5) - 15
