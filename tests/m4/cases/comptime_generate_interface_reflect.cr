// m4: feature=generate.interface-reflection
// m4: expect=accept
// m4: judge=check
// m4: assert-stdout=query="typeInfo" state=0 reason=0 partial=0 kind=3 name="Shape" name_len=5
// m4: assert-stdout=method_count=1
@comptime:
    interface Shape:
        fn area(self) -> int

@comptime:
    inspect(@typeInfo(Shape))

fn main() -> int:
    return 0
