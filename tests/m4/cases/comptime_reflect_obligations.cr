// m4: feature=reflect.obligations-known
// m4: expect=accept
// m4: judge=check
// m4: assert-stdout=query="obligationsOf" state=0 reason=0 partial=0 count=1
// m4: assert-stdout=kind=0
// m4: assert-stdout=status=1
// m4: assert-stdout=query="obligationsOf" state=1 reason=7 partial=1
fn checked(x: int) -> int #check(1 > 0):
    return x

@comptime:
    inspect(@obligationsOf(checked))
    inspect(@obligationsOf(missing_fn))

fn main() -> int:
    return checked(0)
