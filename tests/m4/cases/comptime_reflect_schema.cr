// m4: feature=reflect.schema
// m4: expect=accept
// m4: judge=check
// m4: assert-stdout=schema=1 query="typeInfo" state=0 reason=0 partial=0 kind=1 name="Point" name_len=5 field_count=2
// m4: assert-stdout=query="fields" state=0 reason=0 partial=0 count=2
// m4: assert-stdout=query="field" state=0 reason=0 partial=0 name="x"
// m4: assert-stdout=query="hasField" state=0 reason=0 partial=0 value=1
// m4: assert-stdout=query="decls" state=0 reason=0 partial=0 count=1
// m4: assert-stdout=query="graphInfo" state=1 reason=4 partial=1
// m4: assert-stdout=query="existenceInfo" state=1 reason=5 partial=1
// m4: assert-stdout=query="annotationsOf" state=1 reason=6 partial=1
// m4: assert-stdout=query="obligationsOf" state=1 reason=7 partial=1
type Point = <
    x: int
    y: int
>

@comptime:
    inspect(@typeInfo(Point))
    inspect(@fields(Point))
    inspect(@field(Point, "x"))
    inspect(@hasField(Point, "y"))
    inspect(@decls(Point))
    inspect(@graphInfo(Point))
    inspect(@existenceInfo(Point))
    inspect(@annotationsOf(Point))
    inspect(@obligationsOf(Point))

fn main() -> int:
    return 0
