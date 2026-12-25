type Node = <
    val: int
    next_slot: *Node
>
fn main() -> int:
    a : ., mut = <val: 1, next_slot: 0>
    b : ., mut = <val: 2, next_slot: 0>
    a = b
    return a.val
