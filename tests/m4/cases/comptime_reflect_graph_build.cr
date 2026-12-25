// m4: feature=reflect.graphinfo-build-known
// m4: expect=accept
// m4: judge=ir
// m4: assert-stdout=query="graphInfo" state=0 reason=0 partial=1
// m4: assert-stdout=regions=
fn work(x: int) -> int:
    return x + 1

@comptime:
    inspect(@graphInfo(work))

fn main() -> int:
    return work(0)
