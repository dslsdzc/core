// m4: feature=comptime.reject-non-int-result
// m4: expect=reject
// m4: code=CT01
// m4: judge=check
fn main() -> int:
    return @comptime(1.5)
