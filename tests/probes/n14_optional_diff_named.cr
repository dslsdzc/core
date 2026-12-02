type NA = <
    x: int
>
type NB = <
    x: int
>
fn main() -> int:
    a : NA?, mut = <x: 1>
    b : NB? = <x: 2>
    a = b
    return 0
