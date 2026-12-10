enum Event:
    | Moved(<x: int, y: int>)
    | Removed

fn f() -> Event:
    return Event::Moved(<x: 1, y: 2>)
