fn main() -> int:
    left : bool, mut = false
    right : bool, mut = false
    while true:
        ul := left
        ur := right
        if ul == left && ur == right:
            break
        left = ul
        right = ur
    return 0
