enum Event:
    | Moved(<x: int, y: int>)
    | Removed

fn area(e: Event) -> int:
    return match e:
        | Event::Moved(<x: a, y: b>) => a + b
        | Event::Removed => 0
