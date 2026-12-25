fn main() -> int:
    arr := [1]
    p := &mut arr[0] + 1
    *p = 2
    return 0
