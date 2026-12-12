// m4: feature=generate.impl-duplicate-method
// m4: expect=reject
// m4: code=CT05
// m4: judge=check
@comptime:
    type Box = <
        w: int
    >
    impl Box:
        fn twice(self) -> int:
            return self.w
        fn twice(self) -> int:
            return self.w

fn main() -> int:
    return 0
