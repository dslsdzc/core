// m4: feature=generate.alias-reflection
// m4: expect=accept
// m4: judge=check
// m4: assert-stdout=query="typeInfo" state=0 reason=0 partial=0 kind=0 name="int"
@comptime:
    type MyInt = int

@comptime:
    inspect(@typeInfo(MyInt))

fn main() -> int:
    return 0
