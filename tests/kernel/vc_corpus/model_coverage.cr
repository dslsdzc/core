// Designated M3-A model-coverage corpus: check/ensure plus loop invariant and
// variant annotations (single-obligation skeleton), mixed with an open VC.
fn model_coverage(x: int, b: int) -> int:
    #check(1 == 1)
    #check(x == x)
    #ensure(b == b)
    i : ., mut = 0
    loop:
        #invariant(i >= 0)
        #variant(10 - i)
        if i >= 1:
            break
        i += 1
    return i
