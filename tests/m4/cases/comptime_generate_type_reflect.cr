// m4: feature=generate.type-reflect
// m4: expect=accept
// m4: judge=check
// m4: assert-stdout=query="typeInfo" state=0 reason=0 partial=0 kind=1 name="Point" name_len=5 field_count=2
// m4: assert-stdout=query="fields" state=0 reason=0 partial=0 count=2
// m4: assert-stdout=query="typeInfo" state=0 reason=0 partial=0 kind=2 name="Color" name_len=5
// m4: assert-stdout=variant_count=2
// m4: assert-stdout=query="typeInfo" state=0 reason=0 partial=0 kind=3 name="Empty"
@comptime:
    type Point = <
        x: int
        y: int
    >
    enum Color:
        Red, Green
    interface Empty:

@comptime:
    inspect(@typeInfo(Point))
    inspect(@fields(Point))
    inspect(@typeInfo(Color))
    inspect(@typeInfo(Empty))

fn main() -> int:
    return 0
