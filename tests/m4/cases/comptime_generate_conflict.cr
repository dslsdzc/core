// m4: feature=generate.name-conflict
// m4: expect=reject
// m4: code=CT05
// m4: judge=check
fn add2(x):
    return x

@comptime:
    fn add2(x):
        return x + 2

fn main() -> int:
    return add2(40)
