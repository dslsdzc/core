// === src/arch/word/dex.cr ===
// Exact decimal (`dex`) materialization onto a word target.
//
// §5.13: `dex` is an exact decimal, not a fixed-point type. So this module never
// rounds: it either finds an exact representation at the target's scale or keeps
// the exact decimal digits. "Does not fit the scale" is not an error, it selects
// the exact-decimal representation — the only error is a decimal exponent so
// large that materializing it is meaningless for any target.
//
// The value is non-negative: §1.4 makes a leading minus a unary operation, so a
// literal never carries a sign.

// Decimal exponent bound. Beyond this the digit expansion is not a value any
// current target can carry, and building it would be a memory decision rather
// than a numeric one.
DECIMAL_EXPONENT_LIMIT : int = 1024

enum EncodingError:
    | ExponentOutOfRange

// How an exact decimal is represented for a word target.
//
// `ScaledWord` is exact by construction: the mantissa already had trailing zeros
// removed and the scale is within the target's range, so decoding reproduces the
// literal exactly. `ExactDecimal` keeps the significant digits and the scale when
// no word form is exact.
enum DexRepresentation:
    | ScaledWord(<mantissa: int, scale: int>)
    | ExactDecimal(<digits: string, scale: int>)

// Number of zeros in the final run of `digits`, without scanning backwards.
fn trailingZeroCount(digits: string) -> int:
    run: int, mut = 0
    for character in digits:
        if character == "0":
            run += 1
        else:
            run = 0
    return run

fn dropTrailing(digits: string, count: int) -> string:
    keep := characterCount(digits) - count
    result: string, mut = ""
    index: int, mut = 0
    for character in digits:
        if index >= keep:
            next
        result = result + character
        index += 1
    return result

fn zeros(count: int) -> string:
    result: string, mut = ""
    index: int, mut = 0
    while index < count:
        result = result + "0"
        index += 1
    return result

// Materialize an exact decimal onto a word target.
//
// `integerDigits` and `fractionDigits` are the literal's digit groups,
// `exponent` is its decimal exponent, `bits` is the target word width and
// `maxScale` the largest decimal scale the target can carry.
@[!pub]
fn materializeDecimal(integerDigits: string, fractionDigits: string, exponent: int, bits: int, maxScale: int) -> DexRepresentation:
    if exponent < -DECIMAL_EXPONENT_LIMIT || exponent > DECIMAL_EXPONENT_LIMIT:
        return Err EncodingError::ExponentOutOfRange

    digits := normalizeDigits(integerDigits + fractionDigits)
    if digits == "0":
        return DexRepresentation::ScaledWord(<mantissa: 0, scale: 0>)

    scale: mut = characterCount(fractionDigits) - exponent
    trailingZeros := trailingZeroCount(digits)
    if trailingZeros > 0:
        digits = dropTrailing(digits, trailingZeros)
        scale -= trailingZeros
    if scale < 0:
        digits = digits + zeros(-scale)
        scale = 0

    maximum := maxSignedDecimal(bits)
    if maximum == "":
        return DexRepresentation::ExactDecimal(<digits: digits, scale: scale>)
    if scale > maxScale:
        return DexRepresentation::ExactDecimal(<digits: digits, scale: scale>)
    if compareDecimalDigits(digits, maximum) > 0:
        return DexRepresentation::ExactDecimal(<digits: digits, scale: scale>)
    return DexRepresentation::ScaledWord(<mantissa: decimalToWord(digits), scale: scale>)

// Exponent magnitude from its digits and sign, or none when it exceeds the
// bound.
//
// The bound lives here, not in the lexer: a literal's exponent is exact text,
// and "too large to materialize" is a property of materialization, not of the
// token. A non-digit character means the lexer contract was violated.
fn decimalExponent(exponentDigits: string, negative: bool) -> int?:
    value: int, mut = 0
    for character in exponentDigits:
        order := digitOrder(character)
        if order < 0:
            return none
        value = value * 10 + order
        if value > DECIMAL_EXPONENT_LIMIT:
            return none
    if negative:
        return -value
    return value

// Materialize a decimal literal whose exponent is still in text form.
//
// The lexer produces `DexLiteral` without converting the exponent, so this entry
// point is the one place where an exponent magnitude becomes a number and is
// bounded.
@[!pub]
fn materializeDecimalText(integerDigits: string, fractionDigits: string, exponentDigits: string, exponentNegative: bool, bits: int, maxScale: int) -> DexRepresentation:
    exponent := decimalExponent(exponentDigits, exponentNegative)
    return match exponent:
        | none => return Err EncodingError::ExponentOutOfRange
        | value => materializeDecimal(integerDigits, fractionDigits, value, bits, maxScale)
