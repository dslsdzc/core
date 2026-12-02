// Designated M3-B corpus: closed Nat equalities that the v1 encoder translates
// to Leibniz EqNat and `build/kernel` can independently check.
fn closed_nat_eq(a: int, b: int) -> bool:
    #check(0 == 0)
    #check(2 + 2 == 4)
    #check(3 * 2 == 6)
    #check(10 + 5 == 15)
    #check((2 + 3) * 4 == 20)
    #ensure(7 == 7)
    #ensure(6 * 7 == 42)
    return true
