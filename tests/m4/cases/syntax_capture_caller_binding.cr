// m4: feature=syntax.hygiene-caller-binding
// m4: expect=accept
// m4: judge=run
// m4: exit=42
@[!syntax(expression)]
fn inc(x):
    "inc" x: Identifier => x + 1

fn main() -> int:
    x := 41
    y := inc x
    return y
