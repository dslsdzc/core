// m4: feature=generate.enum-name-conflict
// m4: expect=reject
// m4: code=CT05
// m4: judge=check
enum Color:
    Red, Green

@comptime:
    enum Color:
        Blue, Black

fn main() -> int:
    return 0
