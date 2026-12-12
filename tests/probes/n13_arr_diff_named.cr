type NA = <
    x: int
>
type NB = <
    x: int
>
fn main() -> int:
    a : [NA; 2], mut = [<x: 1>, <x: 2>]
    b : [NB; 2] = [<x: 3>, <x: 4>]
    a = b
    return 0
