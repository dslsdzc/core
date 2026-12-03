// m4: feature=reflect.graphinfo-check-unknown
// m4: expect=accept
// m4: judge=check
// m4: assert-stdout=query="graphInfo" state=1 reason=4 partial=1
fn work(x: int) -> int:
    return x + 1

@comptime:
    inspect(@graphInfo(work))

fn main() -> int:
    return work(0)
