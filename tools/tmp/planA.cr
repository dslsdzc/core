fn firstOf(items: [int]) -> int:
    return items[0]

fn total(items: [int]) -> int:
    sum: int, mut = 0
    for item in items:
        sum = sum + item
    return sum

fn main() -> int:
    xs := [1, 2, 3]
    ys := [...xs, 4, 5]
    n := sequenceCount(ys)
    t := "abc"
    b := t[0]
    return firstOf(ys) + total(ys) + n + b
