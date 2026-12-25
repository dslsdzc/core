// m4: feature=syntax.cross-import-conflict
// m4: expect=reject
// m4: code=SX02
// m4: judge=check
// m4: fixture=syntaxmulti
import syntaxa
import syntaxb

fn main() -> int:
    a := 1
    return dup a
