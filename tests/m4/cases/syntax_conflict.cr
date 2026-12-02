// m4: feature=syntax.conflict
// m4: expect=reject
// m4: code=SX02
// m4: judge=check
@[!syntax(expression)]
fn dup1(x):
    "dup" x: Identifier => x + 1

@[!syntax(expression)]
fn dup2(x):
    "dup" x: Identifier => x + 2

fn main() -> int:
    a := 1
    return dup a
