@comptime:
    pub type PubPoint = <
        x: int
        y: int
    >
    pub fn make(a: int, b: int) -> PubPoint:
        return <x: a, y: b>
    impl PubPoint:
        fn area(self) -> int:
            return self.x + self.y
