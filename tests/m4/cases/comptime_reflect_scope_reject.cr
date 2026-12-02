// m4: feature=reflect.decls-scope-reject
// m4: expect=reject
// m4: code=CT04
// m4: judge=check
fn main() -> int:
    return @comptime(@decls(1 + 2).count)
