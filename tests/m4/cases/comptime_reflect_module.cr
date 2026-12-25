// m4: feature=reflect.decls-current-module
// m4: expect=accept
// m4: judge=run
// m4: exit=3
fileid "m4_reflect_module"

type Point = <
    x: int
    y: int
>

fn helper() -> int:
    return 1

fn main() -> int:
    return @comptime(@decls(m4_reflect_module).count)
