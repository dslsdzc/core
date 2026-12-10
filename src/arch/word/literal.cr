// === src/arch/word/literal.cr ===
// Integer literal materialization onto finite words.
//
// The lexer hands over an exact decimal value with no width attached, because
// `int` is an unbounded mathematical integer (§5.13). This file is where that
// exact value meets a target's carrier. Nothing here changes what the language
// means; it decides what one representation can hold.
//
// Failure to fit is not an overflow of the value: it selects another
// representation. Only a target that supports neither a word nor an
// arbitrary-precision form has a reason to diagnose, and that decision belongs
// to the caller.

// How an exact integer is represented for a word target.
enum IntegerRepresentation:
    | Word(<value: int>)
    | ArbitraryPrecision(<digits: string>)

// Materialize an exact non-negative integer onto a word of `bits`.
//
// A value within the signed range becomes a word value. A larger value keeps its
// exact decimal text for the arbitrary-precision path, so no precision is lost
// and no rounding happens. A width this model does not define has no word, so the
// exact text is preserved as well.
//
// The sign is not part of an integer literal (§1.4: a leading minus is a unary
// operation), which is why only the signed upper bound is consulted here.
@[!pub]
fn materializeInteger(digits: string, bits: int) -> IntegerRepresentation:
    normalized := normalizeDigits(digits)
    maximum := maxSignedDecimal(bits)
    if maximum == "":
        return IntegerRepresentation::ArbitraryPrecision(<digits: normalized>)
    if compareDecimalDigits(normalized, maximum) <= 0:
        return IntegerRepresentation::Word(<value: decimalToWord(normalized)>)
    return IntegerRepresentation::ArbitraryPrecision(<digits: normalized>)
