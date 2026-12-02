// m1: feature=B6.generic/method-signature-mismatch
// m1: expect=reject
// m1: judge=check
// m1: code=TF01
//
// Spec: syntax.md §6.4, §12.4: `impl Render for int` must implement the
// Interface method contract.  The Interface declares `render -> string`, the
// impl declares `render -> int`; that is not the same method.
//
// Target: TF01 (return type mismatch for method render in interface Render).

interface Render:
    fn render(this) -> string

impl Render for int:
    fn render(this) -> int:
        return 1

fn show(x):
    return x.render()

fn main() -> int:
    return 0
