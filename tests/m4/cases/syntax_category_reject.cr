// m4: feature=syntax.category-unsupported
// m4: expect=reject
// m4: code=SX01
// m4: judge=check
@[!syntax(statement)]
fn repeat(item):
    "repeat" item: Identifier => item

fn main() -> int:
    return 0
