// m4: feature=comptime.reject-runtime-state
// m4: expect=reject
// m4: code=CT03
// m4: judge=build
g_count : int = 5

fn main() -> int:
    return @comptime(g_count)
