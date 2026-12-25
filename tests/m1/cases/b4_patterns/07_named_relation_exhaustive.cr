// m1: feature=B4.pattern/named-relation-exhaustive
// m1: expect=accept
// m1: judge=run
// m1: exit=0
//
// Spec: syntax.md §10.9, §10.13: unlisted named members do not affect the
// match; `<kind: "ok">` plus `_` covers every Status value.
//
// Target: s takes the first arm and returns 0.

type Status = <
    kind: string
    code: int
>

fn main() -> int:
    s : Status = <kind: "ok", code: 200>
    return match s:
        | <kind: "ok"> => 0
        | _ => 1
