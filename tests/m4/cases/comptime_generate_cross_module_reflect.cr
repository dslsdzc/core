// m4: feature=generate.cross-module-reflection
// m4: expect=accept
// m4: judge=check
// m4: fixture=genpublib
// m4: assert-stdout=query="typeInfo" state=0 reason=0 partial=0 kind=1 name="PubPoint"
// m4: assert-stdout=query="fields" state=0 reason=0 partial=0 count=2
// m4: assert-stdout=query="typeInfo" state=0 reason=0 partial=0 kind=2 name="PubColor"
import genpublib

@comptime:
    inspect(@typeInfo(PubPoint))
    inspect(@fields(PubPoint))
    inspect(@typeInfo(PubColor))

fn main() -> int:
    return 0
