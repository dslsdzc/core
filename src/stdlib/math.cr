// === math.cr ===
// Core standard library — basic math functions.
//
// Usage:
//   import math
//   result := math.abs(-42);
//
// All functions work with the int type.

@[!pub]
fn abs(x: int) -> int:
    if x < 0:
        return -x
    return x

@[!pub]
fn min(a: int, b: int) -> int:
    if a < b:
        return a
    return b

@[!pub]
fn max(a: int, b: int) -> int:
    if a > b:
        return a
    return b

// Clamp val into [lo, hi]. When lo > hi, the low check returns lo first.
@[!pub]
fn clamp(val: int, lo: int, hi: int) -> int:
    if val < lo:
        return lo
    if val > hi:
        return hi
    return val

// Repeated multiplication. A negative exp returns 1 because the loop body never
// runs.
@[!pub]
fn pow(base: int, exp: int) -> int:
    r : ., mut = 1
    i : ., mut = 0
    loop:
        if i >= exp:
            break
        r = r * base
        i = i + 1
    return r

// Euclid's algorithm: replace (x, y) with (y, x % y) until y is 0.
@[!pub]
fn gcd(a: int, b: int) -> int:
    x : ., mut = a
    y : ., mut = b
    loop:
        if y == 0:
            break
        t := y
        y = x % y
        x = t
    return x

// Return 0 when either input is 0. Divide before multiplying to reduce the
// chance of overflow.
@[!pub]
fn lcm(a: int, b: int) -> int:
    if a == 0 || b == 0:
        return 0
    return (a / gcd(a, b)) * b

@[!pub]
fn is_even(n: int) -> bool:
    return n % 2 == 0

@[!pub]
fn is_odd(n: int) -> bool:
    return n % 2 != 0

@[!pub]
fn factorial(n: int) -> int:
    if n <= 1:
        return 1
    r : ., mut = 1
    i : ., mut = 2
    loop:
        if i > n:
            break
        r = r * i
        i = i + 1
    return r
