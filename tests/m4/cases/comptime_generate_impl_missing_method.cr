// m4: feature=generate.impl-missing-interface-method
// m4: expect=reject
// m4: code=TF08
// m4: judge=check
@comptime:
    interface Shape:
        fn area(self) -> int
    type Box = <
        w: int
    >
    impl Shape for Box:
        fn other(self) -> int:
            return self.w

fn main() -> int:
    return 0
