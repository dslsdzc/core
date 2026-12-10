// === internal/word.cr ===
// Library-internal fixed-width word arithmetic.
//
// Width is an *algorithm parameter*, not a type: every helper takes `bits` and
// wraps modulo 2^bits. No new IR opcodes are involved; the operations are
// expressed with /, %, * and conditionals so they run on the existing HIT core.

// Return 2^bits by repeated doubling. A non-positive width returns 1 because
// the loop body never runs.
fn wordTwoPow(bits: int) -> int:
    result: int, mut = 1
    step: int, mut = 0
    while step < bits:
        result = result * 2
        step += 1
    return result

// Reduce value into [0, 2^bits); a non-positive width returns 0.
fn wordNorm(value: int, bits: int) -> int:
    if bits <= 0:
        return 0
    modulus := wordTwoPow(bits)
    r: mut = value % modulus
    if r < 0:
        r = r + modulus
    return r

// Return 2^bits - 1; a non-positive width returns 0.
fn wordMask(bits: int) -> int:
    if bits <= 0:
        return 0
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
fn wordAnd(a: int, b: int, bits: int) -> int:
    x: mut = wordNorm(a, bits)
    y: mut = wordNorm(b, bits)
    r: mut = 0
    place: int, mut = 1
    step: int, mut = 0
    while step < bits:
        if x % 2 == 1 && y % 2 == 1:
            r = r + place
        x = x / 2
        y = y / 2
        place = place * 2
        step += 1
    return r

fn wordOr(a: int, b: int, bits: int) -> int:
    x: mut = wordNorm(a, bits)
    y: mut = wordNorm(b, bits)
    r: mut = 0
    place: int, mut = 1
    step: int, mut = 0
    while step < bits:
        if x % 2 == 1 || y % 2 == 1:
            r = r + place
        x = x / 2
        y = y / 2
        place = place * 2
        step += 1
    return r

fn wordXor(a: int, b: int, bits: int) -> int:
    x: mut = wordNorm(a, bits)
    y: mut = wordNorm(b, bits)
    r: mut = 0
    place: int, mut = 1
    step: int, mut = 0
    while step < bits:
        if x % 2 != y % 2:
            r = r + place
        x = x / 2
        y = y / 2
        place = place * 2
        step += 1
    return r

// Shift count is reduced modulo bits; a non-positive width returns 0.
fn wordShl(a: int, n: int, bits: int) -> int:
    if bits <= 0:
        return 0
    k := n % bits
    result: int, mut = wordNorm(a, bits)
    step: int, mut = 0
    while step < k:
        result = wordNorm(result * 2, bits)
        step += 1
    return result

fn wordShr(a: int, n: int, bits: int) -> int:
    if bits <= 0:
        return 0
    k := n % bits
    result: int, mut = wordNorm(a, bits)
    step: int, mut = 0
    while step < k:
        result = result / 2
        step += 1
    return result

// Rotate by combining a shift in each direction; k == 0 returns the normalized
// input unchanged.
fn wordRotl(a: int, n: int, bits: int) -> int:
    if bits <= 0:
        return 0
    k := n % bits
    if k == 0:
        return wordNorm(a, bits)
    return wordOr(wordShl(a, k, bits), wordShr(a, bits - k, bits), bits)

fn wordRotr(a: int, n: int, bits: int) -> int:
    if bits <= 0:
        return 0
    k := n % bits
    if k == 0:
        return wordNorm(a, bits)
    return wordOr(wordShr(a, k, bits), wordShl(a, bits - k, bits), bits)

fn wordAdd(a: int, b: int, bits: int) -> int:
    return wordNorm(wordNorm(a, bits) + wordNorm(b, bits), bits)

fn wordSub(a: int, b: int, bits: int) -> int:
    return wordNorm(wordNorm(a, bits) - wordNorm(b, bits), bits)

fn wordMul(a: int, b: int, bits: int) -> int:
    return wordNorm(wordNorm(a, bits) * wordNorm(b, bits), bits)
