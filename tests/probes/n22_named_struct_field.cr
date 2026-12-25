type NA = <
    x: int
>
fn take(v: NA) -> int:
    return v.x
fn main() -> int:
    a : ., mut = <x: 1>
    b : ., mut = <x: 2>
    a = b
    return take(a)
