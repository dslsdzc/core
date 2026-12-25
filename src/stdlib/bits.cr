// === bits.cr ===
// Fixed-width 32-bit operations implemented with Core arithmetic only.
// No new IR opcodes: bitwise work is expressed with %, /, * and conditionals,
// Byte-order helpers live in rawbuf.cr; this file has no target builtins.

// The 32-bit value domain is [0, 2^32); negative inputs wrap around.
BITS32_MASK : int = 4294967295

// V6 has no global `pub` binding marker; expose the mask through the public
// API closure instead of exporting the global.
@[!pub]
fn bits32Mask() -> int:
    return BITS32_MASK
BITS32_SIZE : int = 4294967296
BITS32_BITS : int = 32

// Reduce x modulo 2^32 and move negative remainders into the unsigned range.
@[!pub]
fn bits32Norm(x: int) -> int:
    r : ., mut = x % BITS32_SIZE
    if r < 0:
        r = r + BITS32_SIZE
    return r

// Bitwise operations rebuild the result one bit at a time, from least
// significant to most significant. Inputs are normalized first, so negative
// values behave as unsigned 32-bit words.
@[!pub]
fn bits32And(a: int, b: int) -> int:
    x : ., mut = bits32Norm(a)
    y : ., mut = bits32Norm(b)
    r : ., mut = 0
    p : ., mut = 1
    i : ., mut = 0
    loop:
        if i >= BITS32_BITS:
            break
        if x % 2 == 1 && y % 2 == 1:
            r = r + p
        x = x / 2
        y = y / 2
        p = p * 2
        i = i + 1
    return r

@[!pub]
fn bits32Or(a: int, b: int) -> int:
    x : ., mut = bits32Norm(a)
    y : ., mut = bits32Norm(b)
    r : ., mut = 0
    p : ., mut = 1
    i : ., mut = 0
    loop:
        if i >= BITS32_BITS:
            break
        if x % 2 == 1 || y % 2 == 1:
            r = r + p
        x = x / 2
        y = y / 2
        p = p * 2
        i = i + 1
    return r

@[!pub]
fn bits32Xor(a: int, b: int) -> int:
    x : ., mut = bits32Norm(a)
    y : ., mut = bits32Norm(b)
    r : ., mut = 0
    p : ., mut = 1
    i : ., mut = 0
    loop:
        if i >= BITS32_BITS:
            break
        if x % 2 != y % 2:
            r = r + p
        x = x / 2
        y = y / 2
        p = p * 2
        i = i + 1
    return r

@[!pub]
fn bits32Not(a: int) -> int:
    return BITS32_MASK - bits32Norm(a)

// Reduce the shift count modulo 32, then shift one bit at a time while keeping
// the value normalized.
@[!pub]
fn bits32Shl(a: int, n: int) -> int:
    k := n % BITS32_BITS
    r : ., mut = bits32Norm(a)
    i : ., mut = 0
    loop:
        if i >= k:
            break
        r = bits32Norm(r * 2)
        i = i + 1
    return r

@[!pub]
fn bits32Shr(a: int, n: int) -> int:
    k := n % BITS32_BITS
    r : ., mut = bits32Norm(a)
    i : ., mut = 0
    loop:
        if i >= k:
            break
        r = r / 2
        i = i + 1
    return r

// Rotate by splitting k into a left shift and the complementary right shift;
// k == 0 returns the normalized input unchanged.
@[!pub]
fn bits32Rotl(a: int, n: int) -> int:
    k := n % BITS32_BITS
    if k == 0:
        return bits32Norm(a)
    return bits32Or(bits32Shl(a, k), bits32Shr(a, BITS32_BITS - k))

@[!pub]
fn bits32Rotr(a: int, n: int) -> int:
    k := n % BITS32_BITS
    if k == 0:
        return bits32Norm(a)
    return bits32Or(bits32Shr(a, k), bits32Shl(a, BITS32_BITS - k))

@[!pub]
fn bits32Add(a: int, b: int) -> int:
    return bits32Norm(bits32Norm(a) + bits32Norm(b))

@[!pub]
fn bits32Sub(a: int, b: int) -> int:
    return bits32Norm(bits32Norm(a) - bits32Norm(b))

@[!pub]
fn bits32Mul(a: int, b: int) -> int:
    return bits32Norm(bits32Norm(a) * bits32Norm(b))

// Wrapper whose value invariant is 0 <= value < 2^32.
type Bits32 = <
    value: int
>

@[!pub]
fn bits32(value: int) -> Bits32:
    return <value: bits32Norm(value)>

@[!pub]
fn bits32Zero() -> Bits32:
    return <value: 0>

@[!pub]
fn bits32One() -> Bits32:
    return <value: 1>

@[!pub]
fn bits32Max() -> Bits32:
    return <value: BITS32_MASK>

impl Bits32:
    @[!pub]
    fn toInt(&this) -> int:
        return this.value

    @[!pub]
    fn and(&this, other: Bits32) -> Bits32:
        return <value: bits32And(this.value, other.value)>

    @[!pub]
    fn or(&this, other: Bits32) -> Bits32:
        return <value: bits32Or(this.value, other.value)>

    @[!pub]
    fn xor(&this, other: Bits32) -> Bits32:
        return <value: bits32Xor(this.value, other.value)>

    @[!pub]
    fn not(&this) -> Bits32:
        return <value: bits32Not(this.value)>

    @[!pub]
    fn shl(&this, n: int) -> Bits32:
        return <value: bits32Shl(this.value, n)>

    @[!pub]
    fn shr(&this, n: int) -> Bits32:
        return <value: bits32Shr(this.value, n)>

    @[!pub]
    fn rotl(&this, n: int) -> Bits32:
        return <value: bits32Rotl(this.value, n)>

    @[!pub]
    fn rotr(&this, n: int) -> Bits32:
        return <value: bits32Rotr(this.value, n)>

    @[!pub]
    fn add(&this, other: Bits32) -> Bits32:
        return <value: bits32Add(this.value, other.value)>

    @[!pub]
    fn sub(&this, other: Bits32) -> Bits32:
        return <value: bits32Sub(this.value, other.value)>

    @[!pub]
    fn mul(&this, other: Bits32) -> Bits32:
        return <value: bits32Mul(this.value, other.value)>

    @[!pub]
    fn eq(&this, other: Bits32) -> bool:
        return this.value == other.value

    @[!pub]
    fn lt(&this, other: Bits32) -> bool:
        return this.value < other.value

    @[!pub]
    fn isZero(&this) -> bool:
        return this.value == 0
