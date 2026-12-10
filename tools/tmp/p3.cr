fn sum(items: [int]) -> int:
    total: int, mut = 0
    for item in items:
        total = total + item
    return total

fn main() -> int:
    return sum([1, 2, 3])
