// M3 #cases(bool) kernel corpus: both branches fold to true and therefore each
// generated ensure VC has a closed-bool kernel certificate.
@[spec]
fn prove_cases_bool(b: bool) -> bool:
    #cases(b)
    #ensure(b || !b)
    return true
