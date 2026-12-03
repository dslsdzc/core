@comptime:
    pub fn exported(x: int) -> int:
        return x + 1

    pub type PubPoint = <
        x: int
        y: int
    >

    pub enum PubColor:
        Red, Green

    pub interface PubShape:
        fn area(self) -> int

    impl PubShape for PubPoint:
        fn area(self) -> int:
            return self.x + self.y
