// === wordOps.cr ===
// Library-internal fixed-width word arithmetic.
//
// Width is an *algorithm parameter*, not a type: every helper takes `bits` and
// wraps modulo 2^bits. No new IR opcodes are involved; the operations are
// expressed with /, %, * and conditionals so they run on the existing HIT core.

// Return 2^bits by repeated doubling. A non-positive width returns 1 because
// the loop body never runs.
fn wordTwoPow(bits: int) -> int:
    if bits <= 0:
        return 1
    if bits == 32:
        return 4294967296
    exponent: int, mut = bits
    base: int, mut = 2
    result: int, mut = 1
    while exponent > 0:
        if exponent % 2 == 1:
            result = result * base
        base = base * base
        exponent = exponent / 2
    return result

// Reduce value into [0, 2^bits); a non-positive width returns 0.
fn wordNorm32(value: int) -> int:
    r := value % 4294967296
    if r < 0:
        r = r + 4294967296
    return r

fn wordNorm(value: int, bits: int) -> int:
    if bits <= 0:
        return 0
    if bits == 32:
        return wordNorm32(value)
    modulus := wordTwoPow(bits)
    r: mut = value % modulus
    if r < 0:
        r = r + modulus
    return r

// Return 2^bits - 1; a non-positive width returns 0.
fn wordMask(bits: int) -> int:
    if bits <= 0:
        return 0
    if bits == 32:
        return 4294967295
    return wordTwoPow(bits) - 1

// Return bit `bit` of value, or 0 when the index is outside [0, bits).
fn wordBit(value: int, bit: int, bits: int) -> int:
    if bit < 0 || bit >= bits:
        return 0
    return wordNorm(value / wordTwoPow(bit), bits) % 2

fn wordNot(a: int, bits: int) -> int:
    return wordMask(bits) - wordNorm(a, bits)

// Bitwise operations loop over exactly `bits` low bits; inputs are normalized
// first, so negative values behave as unsigned words.
fn wordTwoBitAnd(index: int) -> int:
    return match index:
        | 0 => 0 | 1 => 0 | 2 => 0 | 3 => 0
        | 4 => 0 | 5 => 1 | 6 => 0 | 7 => 1
        | 8 => 0 | 9 => 0 | 10 => 2 | 11 => 2
        | 12 => 0 | 13 => 1 | 14 => 2 | 15 => 3
        | _ => 0

fn wordTwoBitOr(index: int) -> int:
    return match index:
        | 0 => 0 | 1 => 1 | 2 => 2 | 3 => 3
        | 4 => 1 | 5 => 1 | 6 => 3 | 7 => 3
        | 8 => 2 | 9 => 3 | 10 => 2 | 11 => 3
        | 12 => 3 | 13 => 3 | 14 => 3 | 15 => 3
        | _ => 0

fn wordTwoBitXor(index: int) -> int:
    return match index:
        | 0 => 0 | 1 => 1 | 2 => 2 | 3 => 3
        | 4 => 1 | 5 => 0 | 6 => 3 | 7 => 2
        | 8 => 2 | 9 => 3 | 10 => 0 | 11 => 1
        | 12 => 3 | 13 => 2 | 14 => 1 | 15 => 0
        | _ => 0

fn wordAnd(a: int, b: int, bits: int) -> int:
    if bits == 32:
        x: mut = wordNorm32(a)
        y: mut = wordNorm32(b)
        r: mut = 0
        place: int, mut = 1
        for step in 0..16:
            r = r + wordTwoBitAnd((x % 4) * 4 + y % 4) * place
            x = x / 4
            y = y / 4
            place = place * 4
        return r
    x: mut = wordNorm(a, bits)
    y: mut = wordNorm(b, bits)
    r: mut = 0
    place: int, mut = 1
    for step in 0..bits:
        if x % 2 == 1 && y % 2 == 1:
            r = r + place
        x = x / 2
        y = y / 2
        place = place * 2
    return r

fn wordOr(a: int, b: int, bits: int) -> int:
    if bits == 32:
        x: mut = wordNorm32(a)
        y: mut = wordNorm32(b)
        r: mut = 0
        place: int, mut = 1
        for step in 0..16:
            r = r + wordTwoBitOr((x % 4) * 4 + y % 4) * place
            x = x / 4
            y = y / 4
            place = place * 4
        return r
    x: mut = wordNorm(a, bits)
    y: mut = wordNorm(b, bits)
    r: mut = 0
    place: int, mut = 1
    for step in 0..bits:
        if x % 2 == 1 || y % 2 == 1:
            r = r + place
        x = x / 2
        y = y / 2
        place = place * 2
    return r

fn wordXor(a: int, b: int, bits: int) -> int:
    if bits == 32:
        x: mut = wordNorm32(a)
        y: mut = wordNorm32(b)
        r: mut = 0
        place: int, mut = 1
        for step in 0..16:
            r = r + wordTwoBitXor((x % 4) * 4 + y % 4) * place
            x = x / 4
            y = y / 4
            place = place * 4
        return r
    x: mut = wordNorm(a, bits)
    y: mut = wordNorm(b, bits)
    r: mut = 0
    place: int, mut = 1
    for step in 0..bits:
        if x % 2 != y % 2:
            r = r + place
        x = x / 2
        y = y / 2
        place = place * 2
    return r

// Shift count is reduced modulo bits; a non-positive width returns 0.
fn wordShl(a: int, n: int, bits: int) -> int:
    if bits <= 0:
        return 0
    k := n % bits
    if k == 0:
        return wordNorm(a, bits)
    if bits == 32:
        return wordNorm32(wordNorm32(a) * wordTwoPow(k))
    return wordNorm(wordNorm(a, bits) * wordTwoPow(k), bits)

fn wordShr(a: int, n: int, bits: int) -> int:
    if bits <= 0:
        return 0
    k := n % bits
    if k == 0:
        return wordNorm(a, bits)
    if bits == 32:
        return wordNorm32(a) / wordTwoPow(k)
    return wordNorm(a, bits) / wordTwoPow(k)

// Rotate by combining a shift in each direction; k == 0 returns the normalized
// input unchanged.
fn wordRotl(a: int, n: int, bits: int) -> int:
    if bits <= 0:
        return 0
    k := n % bits
    if k == 0:
        return wordNorm(a, bits)
    if bits == 32:
        value := wordNorm32(a)
        divisor := wordTwoPow(32 - k)
        high := value / divisor
        low := value % divisor
        return wordNorm32(low * wordTwoPow(k) + high)
    value := wordNorm(a, bits)
    divisor := wordTwoPow(bits - k)
    high := value / divisor
    low := value % divisor
    return wordNorm(low * wordTwoPow(k) + high, bits)

fn wordRotr(a: int, n: int, bits: int) -> int:
    if bits <= 0:
        return 0
    k := n % bits
    if k == 0:
        return wordNorm(a, bits)
    if bits == 32:
        value := wordNorm32(a)
        divisor := wordTwoPow(k)
        low := value % divisor
        high := value / divisor
        return wordNorm32(high + low * wordTwoPow(32 - k))
    value := wordNorm(a, bits)
    divisor := wordTwoPow(k)
    low := value % divisor
    high := value / divisor
    return wordNorm(high + low * wordTwoPow(bits - k), bits)

fn wordAdd(a: int, b: int, bits: int) -> int:
    if bits == 32:
        return wordNorm32(wordNorm32(a) + wordNorm32(b))
    return wordNorm(wordNorm(a, bits) + wordNorm(b, bits), bits)

fn wordSub(a: int, b: int, bits: int) -> int:
    if bits == 32:
        return wordNorm32(wordNorm32(a) - wordNorm32(b))
    return wordNorm(wordNorm(a, bits) - wordNorm(b, bits), bits)

fn wordMul(a: int, b: int, bits: int) -> int:
    if bits == 32:
        return wordNorm32(wordNorm32(a) * wordNorm32(b))
    return wordNorm(wordNorm(a, bits) * wordNorm(b, bits), bits)
