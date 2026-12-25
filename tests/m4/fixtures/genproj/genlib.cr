@comptime:
    pub fn exported(x: int) -> int:
        return x + 1
    pub type PubPoint = <
        x: int
        y: int
    >
    impl PubPoint:
        fn area(self) -> int:
            return self.x + self.y
