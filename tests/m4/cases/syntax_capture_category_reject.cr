// m4: feature=syntax.capture-category-unsupported
// m4: expect=reject
// m4: code=SX01
// m4: judge=check
@[!syntax(expression)]
fn bad(x):
    "bad" x: Expr => x

fn main() -> int:
    return 0
