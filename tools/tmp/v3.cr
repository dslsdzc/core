type Rec = <
    a: int
    b: int
>
fn f(r: Rec) -> int:
    return match r:
        | <a: x, b: y> => x + y
        | _ => 0
