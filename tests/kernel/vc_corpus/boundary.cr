// Designated M3-B boundary corpus: translatable-looking VC shapes that are
// NOT in the v1 proof subset. They must stay unproven/unsupported, never proved.
fn boundary(x: int, b: int) -> bool:
    #check(x == x)
    #check(x > 0)
    #check(b != 0)
    #check(3 - 1 == 2)
    #check(1 / 0 == 2)
    #check(forall(i: int): i == i)
    return true
