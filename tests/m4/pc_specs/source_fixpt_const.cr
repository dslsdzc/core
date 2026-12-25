fn main() -> int:
    x : bool, mut = true
    loop:
        y := false
        if y == x:
            break
        x = y
    return 0
