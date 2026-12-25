// m4: feature=syntax.capture-identifier
// m4: expect=accept
// m4: judge=run
// m4: exit=42
@[!syntax(expression)]
fn inc(x):
    "inc" x: Identifier => x + 1

fn main() -> int:
    y := 41
    return inc y
