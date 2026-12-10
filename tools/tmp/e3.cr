enum Event:
    | Moved(<x: int, y: int>)
    | Removed

fn area(e: Event) -> int:
    return match e:
        | Event::Removed => 0
        | _ => 1
