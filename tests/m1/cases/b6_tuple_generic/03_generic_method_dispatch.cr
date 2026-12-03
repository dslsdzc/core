// m1: feature=B6.generic/method-dispatch
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Spec: syntax.md §6.3, §6.5.  `show` has no declared parameter type; the
// call `x.render()` forms a Render constraint and int's unique impl supplies
// the instance.  str_len("int") == 3, so main returns 0.
//
// Target: positive control for generic method resolution.

interface Render:
    fn render(this) -> string

impl Render for int:
    fn render(this) -> string:
        return "int"

fn show(x):
    return x.render()

fn main() -> int:
    return str_len(show(42)) - 3
