// m4: feature=syntax.pattern-must-start-with-literal
// m4: expect=reject
// m4: code=SX01
// m4: judge=check
@[!syntax(expression)]
fn bad(x):
    x: Identifier => x

fn main() -> int:
    return 0
