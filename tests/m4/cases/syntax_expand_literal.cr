// m4: feature=syntax.expression-literal
// m4: expect=accept
// m4: judge=run
// m4: exit=7
@[!syntax(expression)]
fn seven():
    "seven" => 7

fn main() -> int:
    return seven
