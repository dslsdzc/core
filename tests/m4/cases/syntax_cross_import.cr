// m4: feature=syntax.cross-import
// m4: expect=accept
// m4: judge=run
// m4: exit=42
// m4: fixture=syntaxlib
import syntaxlib

fn main() -> int:
    y := 41
    return inc y
