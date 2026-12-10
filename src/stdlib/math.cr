// === math.cr ===
// Integer arithmetic helpers.
//
// Every function works on `int`, which is unbounded, so none of them can overflow — but "cannot overflow" is not
// "cannot be undefined": a negative exponent and a negative factorial argument have no integer value, and those
// cases report `none` instead of returning a plausible-looking 1.


@[!pub]
fn abs(value: int) -> int:
    if value < 0:
        return -value
    return value

@[!pub]
fn min(left: int, right: int) -> int:
    if left < right:
        return left
    return right

@[!pub]
fn max(left: int, right: int) -> int:
    if left > right:
        return left
    return right

// Clamp into [low, high]. The caller's invariant is `low <= high`; when it is violated the low bound wins, because
// that is the only choice that still returns a value in one of the two stated bounds.
@[!pub]
fn clamp(value: int, low: int, high: int) -> int:
    if value < low:
        return low
    if value > high:
        return high
    return value

// `base` raised to `exponent`, by repeated multiplication. A negative exponent has no integer value, so it reports
// `none` rather than the 1 that an empty loop would produce.
@[!pub]
fn pow(base: int, exponent: int) -> int?:
    if exponent < 0:
        return none
    result: int, mut = 1
    step: int, mut = 0
    while step < exponent:
        result *= base
        step += 1
    return result

// Euclid's algorithm on magnitudes: gcd is non-negative, and the sign of the inputs does not change it.
@[!pub]
fn gcd(left: int, right: int) -> int:
    x: int, mut = abs(left)
    y: int, mut = abs(right)
    while y != 0:
        remainder := x % y
        x = y
        y = remainder
    return x

// Least common multiple of the magnitudes; zero when either input is zero. The division happens before the
// multiplication so the intermediate value stays as small as the inputs allow.
@[!pub]
fn lcm(left: int, right: int) -> int:
    if left == 0 || right == 0:
        return 0
    return abs((left / gcd(left, right)) * right)

@[!pub]
fn isEven(value: int) -> bool:
    return value % 2 == 0

@[!pub]
fn isOdd(value: int) -> bool:
    return value % 2 != 0

// Factorial of a non-negative integer; `none` for a negative argument, which has no factorial.
@[!pub]
fn factorial(value: int) -> int?:
    if value < 0:
        return none
    result: int, mut = 1
    factor: int, mut = 2
    while factor <= value:
        result *= factor
        factor += 1
    return result
