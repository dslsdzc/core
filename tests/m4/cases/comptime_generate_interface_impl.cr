// m4: feature=generate.interface-impl-runtime
// m4: expect=accept
// m4: judge=run
// m4: exit=40
@comptime:
    interface Shape:
        fn area(self) -> int
    type Box = <
        w: int
    >
    impl Shape for Box:
        fn area(self) -> int:
            return self.w
    fn mk() -> Box:
        return <w: 40>

fn main() -> int:
    b := mk()
    return b.area()
