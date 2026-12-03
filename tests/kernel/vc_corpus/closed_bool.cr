// Designated M3-B corpus (task-22): closed bool propositions encoded as Nat
// 0/1 terms and checked by build/kernel convert + a refl certificate.
fn closed_bool() -> bool:
    #check(true)
    #check(1 < 2)
    #check(2 <= 2)
    #check(3 > 1)
    #check(3 >= 3)
    #check(1 == 1)
    #check(1 != 2)
    #check(true && true)
    #check(false || true)
    #check(!false)
    #check((1 < 2) && (2 <= 2))
    return true
