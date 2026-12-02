// m4: feature=depth.exhausted-derived
// m4: expect=reject
// m4: code=CT02
// m4: judge=check
// m4: assert-stdout=call depth exceeded
fn down(n: int) -> int:
    if n <= 0:
        return 0
    return down(n - 1)

fn main() -> int:
    return @comptime(down(1500))
