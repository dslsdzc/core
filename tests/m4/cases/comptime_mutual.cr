// m4: feature=comptime.mutual-recursion
// m4: expect=accept
// m4: judge=run
// m4: exit=1
fn even(n: int) -> int:
    if n == 0:
        return 1
    return odd(n - 1)

fn odd(n: int) -> int:
    if n == 0:
        return 0
    return even(n - 1)

fn main() -> int:
    return @comptime(even(6))
