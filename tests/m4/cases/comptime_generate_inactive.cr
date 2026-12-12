// m4: feature=generate.inactive-hidden
// m4: expect=reject
// m4: code=N06
// m4: judge=check
@comptime:
    if false:
        fn hidden_one():
            return 1

fn main() -> int:
    return hidden_one()
