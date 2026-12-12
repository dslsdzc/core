// m4: feature=generate.impl-method
// m4: expect=accept
// m4: judge=run
// m4: exit=42
@comptime:
    type Point = <
        x: int
        y: int
    >
    impl Point:
        fn sum(this) -> int:
            return this.x + this.y

@comptime:
    fn mk() -> Point:
        return <x: 40, y: 2>

fn main() -> int:
    p := mk()
    return p.sum()
