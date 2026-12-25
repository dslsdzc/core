import genlib

fn main() -> int:
    p := PubPoint { x = 40, y = 1 }
    return p.area() + exported(41) - 41
