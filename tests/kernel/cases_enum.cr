// M3 #cases(enum) kernel corpus: both payload-free variants produce a closed
// bool obligation whose kernel certificate is a closed Nat equality.
enum E:
    A
    B

@[spec]
fn prove_cases_enum(e: E) -> bool:
    #cases(e)
    #ensure(e == A || e == B)
    return true
