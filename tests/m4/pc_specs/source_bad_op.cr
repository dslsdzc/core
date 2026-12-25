fn main() -> int:
    x : bool, mut = false
    loop:
        y := x == false
        if y == x:
            break
        x = y
    return 0
