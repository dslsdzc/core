enum Event:
    | Moved(<x: int, y: int>)
    | Removed

fn area(e: Event) -> int:
    if e == Event::Removed:
        return 0
    return 1
