// m4: feature=generate.cross-module
// m4: expect=accept
// m4: judge=run
// m4: exit=42
// m4: fixture=genpublib
import genpublib

fn main() -> int:
    p := PubPoint { x = 40, y = 1 }
    c := exported(41)
    return p.area() + c - 41
