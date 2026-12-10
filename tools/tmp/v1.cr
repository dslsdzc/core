type Rec = <
    a: int
>
fn f(r: Rec) -> int:
    return match r:
        | <a: x> => x
