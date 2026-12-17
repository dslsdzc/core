// === dex.cr ===
// Decimal text for `dex`, whose value is a scaled integer.
//
// Representation: a dex value is stored as `x * 10^6`, so 3.14 is stored as 3140000. That makes decimal arithmetic
// exact in the represented range: 0.1 + 0.2 = 0.3, and 3.14 + 2.86 = 6.0. The scale is a property of the
// representation, not of the type: `dex` is an exact decimal, and any implementation of it must agree on values,
// while this file only decides how a value is written as text.
//
// Two consequences belong to the representation rather than to this file, and are recorded here because they are
// what a reader of `dex_str` needs to know:
//
//   - division and modulo truncate toward zero;
//   - a literal with more than six fractional digits rounds at the seventh;
//   - a variable marked `apx` uses a binary64 fast path and is rounded to six decimal places when it crosses a
//     function boundary, so `dex_str` only ever sees the exact scaled form.
//
// `runtimeRawInt(v)` exposes the scaled integer. It is the only way to see the representation, and it is a primitive,
// not a field: a caller must go through it on purpose.

import fmt

DEX_SCALE : int = 1000000
DEX_FRACTION_DIGITS : int = 6

// Decimal text with trailing fractional zeros removed, so 3.1 prints as "3.1" and 3.0 as "3".
//
// The fraction is trimmed by magnitude before it is written, then written digit by digit into one buffer with the
// needed number of leading zeros. Building the fraction as text and then cutting zeros off it would copy the
// string once per removed digit.
@[!pub]
fn dex_str(value: dex) -> string:
    scaled: int, mut = runtimeRawInt(value)
    negative: bool, mut = false
    if scaled < 0:
        negative = true
        scaled = -scaled

    integerPart := scaled / DEX_SCALE
    fraction: int, mut = scaled % DEX_SCALE
    digits: int, mut = DEX_FRACTION_DIGITS
    while digits > 0 && fraction % 10 == 0:
        fraction = fraction / 10
        digits -= 1

    result: string, mut = ""
    if negative:
        result = "-"
    result = result + intStr(integerPart)
    if digits > 0:
        result = result + "." + fractionText(fraction, digits)
    return result

// `digits` decimal digits of `fraction`, zero-padded on the left.
fn fractionText(fraction: int, digits: int) -> string:
    buffer := alloc(digits + 1)
    remaining: int, mut = fraction
    place: int, mut = tenToPower(digits - 1)
    position: int, mut = 0
    while position < digits:
        digit := remaining / place
        putTextByte(buffer, position, digit + 48)
        remaining = remaining - digit * place
        place = place / 10
        position += 1
    putTextByte(buffer, digits, 0)
    return buffer

// 10^exponent for the small exponents a fraction needs (at most five).
fn tenToPower(exponent: int) -> int:
    result: int, mut = 1
    step: int, mut = 0
    while step < exponent:
        result *= 10
        step += 1
    return result
