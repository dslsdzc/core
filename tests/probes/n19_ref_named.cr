type NA = <
    x: int
>
type NB = <
    x: int
>
fn g(a: &NA, b: &NB) -> int:
    return 0
fn main() -> int:
    x : ., mut = <x: 1>
    y : ., mut = <x: 2>
    p := &x
    q := &y
    g(p, q)
    return 0
