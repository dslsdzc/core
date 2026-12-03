// m4: feature=syntax.unimported-invisible
// m4: expect=reject
// m4: code=N01
// m4: judge=check
// m4: fixture=syntaxlib
import otherlib

fn main() -> int:
    y := 41
    return inc y
