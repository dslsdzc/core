// M3 #simp kernel corpus: a closed bool postcondition may use the normal
// closed-bool kernel certificate; #simp does not rewrite arbitrary goals.
@[spec]
fn prove_simp_closed() -> bool:
    #simp
    #ensure(1 == 1)
    return true
