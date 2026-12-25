// m4: feature=reflect.annotations-known
// m4: expect=accept
// m4: judge=check
// m4: assert-stdout=query="annotationsOf" state=0 reason=0 partial=0 count=3
// m4: assert-stdout=name="executionDomain" strength=0 scope=0 domain="cpu"
// m4: assert-stdout=name="executionDomain" strength=1 scope=0 domain="gpu"
// m4: assert-stdout=name="pub" strength=0 scope=0
// m4: assert-stdout=query="annotationsOf" state=1 reason=6 partial=1
type Point = <
    x: int
    y: int
>

@[executionDomain(cpu), -executionDomain(gpu), pub]
fn target(x: int) -> int:
    return x

@comptime:
    inspect(@annotationsOf(target))
    inspect(@annotationsOf(missing_fn))
    inspect(@annotationsOf(Point))

fn main() -> int:
    return target(0)
