// m4: feature=comptime.reject-runtime-binding
// m4: expect=reject
// m4: code=CT03
// m4: judge=check
fn f(n: int) -> int:
    return @comptime(n + 1)

fn main() -> int:
    return f(1)
