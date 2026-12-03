// m4: feature=comptime.reject-extern
// m4: expect=reject
// m4: code=CT03
// m4: judge=build
fn touch() -> int:
    syscall3(1, 1, 1)
    return 1

fn main() -> int:
    return @comptime(touch())
