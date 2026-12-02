// m4: feature=generate.referenced-only
// m4: expect=accept
// m4: judge=ir
// m4: assert-no-func=unused_gen
@comptime:
    fn unused_gen() -> int:
        return 9

fn main() -> int:
    return 0
