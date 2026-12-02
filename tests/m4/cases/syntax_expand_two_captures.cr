// m4: feature=syntax.two-captures
// m4: expect=accept
// m4: judge=run
// m4: exit=42
@[!syntax(expression)]
fn addpair(a):
    "add" a: Identifier "and" b: Identifier => a + b

fn main() -> int:
    x := 40
    y := 2
    return add x and y
