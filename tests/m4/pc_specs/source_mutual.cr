fn main() -> int:
    a : bool, mut = false
    b : bool, mut = false
    loop:
        na := a
        nb := b
        if na == a && nb == b:
            break
        a = na
        b = nb
    return 0
