fn main() -> int:
    x : bool, mut = false
    loop:
        loop:
            y := x
            if y == x:
                break
            x = y
        break
    return 0
