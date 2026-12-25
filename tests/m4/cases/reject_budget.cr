// m4: feature=comptime.budget
// m4: expect=reject
// m4: code=CT02
// m4: judge=check
fn forever(n: int) -> int:
    return forever(n + 1)

fn main() -> int:
    return @comptime(forever(0))
