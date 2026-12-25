type NA = <
    x: int
>
type NB = <
    x: int
>
fn main() -> int:
    a : ., mut = (<x: 1>, 2)
    b : ., mut = (<x: 3>, 4)
    a = b
    return 0
