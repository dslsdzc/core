type NA = <
    x: int
>
type NB = <
    x: int
>
fn main() -> int:
    a : ., mut = <x: 1>
    b : ., mut = <x: 2>
    a = b
    return a.x
