// m4: feature=generate.enum
// m4: expect=accept
// m4: judge=run
// m4: exit=8
@comptime:
    enum Color:
        Red, Green
    fn pick() -> Color:
        return Green()

fn main() -> int:
    c := pick()
    return match c:
        Red => 7, Green => 8
