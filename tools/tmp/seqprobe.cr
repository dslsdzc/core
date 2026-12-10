fn sum(items: [int]) -> int:
    total: int, mut = 0
    for item in items:
        total = total + item
    return total

fn main() -> int:
    xs := [1, 2, 3]
    n := sequenceCount(xs)
    first := xs[0]
    ys := [...xs, 4, 5]
    return sum(ys) + n + first
