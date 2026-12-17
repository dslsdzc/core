import seq
// === fmt.cr ===
// Text search, numbers and formatting.
//
// Text is accessed through this module's semantic text helpers; the underlying
// representation stays behind those helpers.
//
// This module is also the one place a *new* text buffer is asked for: `chr`, `substr`, `concat`, `intStr` and `format`
// each call the allocator because producing a text requires a buffer, and the buffer is the representation's business.
// Keeping that here means no other file has a reason to name the allocator; a caller that needs to build text composes
// these functions or a `TextBuilder`.
//
// `strlen` counts bytes, not characters. That is its contract and the reason it exists: it is what the encoding
// layer and the parser use to know how much source text there is. Counting visible characters is a different
// operation and has no function here.


// ── Representation boundary ──

// This is the only module that indexes a text's bytes directly. `textByte` and
// `putTextByte` are the representation-level primitives; `byteOps.textByteAt` and the
// stream reader in `io.cr` delegate here rather than opening a second byte path.
// The byte at `index` of `text`.
fn textByte(text: string, index: int) -> int:
    return text[index]

fn putTextByte(text: string, index: int, value: int):
    text[index] = value % 256

// ── Construction ──

// One-byte character from a code value, for callers that already work in bytes.
@[!pub]
fn chr(code: int) -> string:
    result := alloc(2)
    putTextByte(result, 0, code)
    putTextByte(result, 1, 0)
    return result

// The character at `index` as a one-byte string, or the empty string when the index is outside the text.
@[!pub]
fn get_char(text: string, index: int) -> string:
    textLength := strlen(text)
    if index < 0 || index >= textLength:
        return ""
    return chr(textByte(text, index))

// At most `length` bytes starting at `start`, clamped to the end of `text`. An out-of-range start or a
// non-positive effective length produces the empty string.
@[!pub]
fn substr(text: string, start: int, length: int) -> string:
    textLength := strlen(text)
    if start < 0 || start >= textLength:
        return ""
    actual: int, mut = length
    if start + actual > textLength:
        actual = textLength - start
    if actual <= 0:
        return ""
    result := alloc(actual + 1)
    for position in 0..actual:
        putTextByte(result, position, textByte(text, start + position))
    putTextByte(result, actual, 0)
    return result

// Two texts joined in order. The result is a new buffer; neither argument is modified.
@[!pub]
fn concat(left: string, right: string) -> string:
    leftLength := strlen(left)
    rightLength := strlen(right)
    result := alloc(leftLength + rightLength + 1)
    for position in 0..leftLength:
        putTextByte(result, position, textByte(left, position))
    for position in 0..rightLength:
        putTextByte(result, leftLength + position, textByte(right, position))
    putTextByte(result, leftLength + rightLength, 0)
    return result

// ── Comparison ──

// 1 when equal, 0 otherwise. Byte-exact: no case folding and no normalization.
@[!pub]
fn streq(left: string, right: string) -> int:
    leftLength := strlen(left)
    if leftLength != strlen(right):
        return 0
    for position in 0..leftLength:
        if textByte(left, position) != textByte(right, position):
            return 0
    return 1

// Lexicographic order over bytes: negative when `left` sorts first, positive when it sorts later, zero when equal.
// The shorter text sorts first when it is a prefix of the other.
@[!pub]
fn strcmp(left: string, right: string) -> int:
    leftLength := strlen(left)
    rightLength := strlen(right)
    shared: int, mut = leftLength
    if rightLength < shared:
        shared = rightLength
    for position in 0..shared:
        leftByte := textByte(left, position)
        rightByte := textByte(right, position)
        if leftByte < rightByte:
            return -1
        if leftByte > rightByte:
            return 1
    if leftLength < rightLength:
        return -1
    if leftLength > rightLength:
        return 1
    return 0

// ── Search ──

fn matchesAt(text: string, pattern: string, offset: int) -> bool:
    patternLength := strlen(pattern)
    for position in 0..patternLength:
        if textByte(text, offset + position) != textByte(pattern, position):
            return false
    return true

// Index of the first occurrence of `pattern` at or after `from`, or -1. The empty pattern matches at `from`, and
// `from` past the end reports -1 because there is no text left to match.
@[!pub]
fn strFindFrom(text: string, pattern: string, from: int) -> int:
    textLength := strlen(text)
    patternLength := strlen(pattern)
    start: int, mut = from
    if start < 0:
        start = 0
    if patternLength == 0:
        if start > textLength:
            return -1
        return start
    probe: int, mut = start
    while probe + patternLength <= textLength:
        if matchesAt(text, pattern, probe):
            return probe
        probe += 1
    return -1

@[!pub]
fn strFind(text: string, pattern: string) -> int:
    return strFindFrom(text, pattern, 0)

// Number of non-overlapping occurrences of `pattern`. The empty pattern reports 0 instead of an unbounded count.
@[!pub]
fn strCount(text: string, pattern: string) -> int:
    if strlen(pattern) == 0:
        return 0
    found: int, mut = 0
    position: int, mut = strFindFrom(text, pattern, 0)
    while position >= 0:
        found += 1
        position = strFindFrom(text, pattern, position + strlen(pattern))
    return found

@[!pub]
fn strContains(text: string, pattern: string) -> bool:
    return strFindFrom(text, pattern, 0) >= 0

// ── Numbers to text ──

// Decimal text for a signed integer, most significant digit first. A negative value spends one position on the
// sign, which is why the buffer is one wider than the digit count.
@[!pub]
fn intStr(value: int) -> string:
    if value == 0:
        return "0"
    magnitude: int, mut = value
    negative: bool, mut = false
    if magnitude < 0:
        negative = true
        magnitude = -magnitude
    digits: int, mut = 1
    rest: int, mut = magnitude / 10
    while rest != 0:
        digits += 1
        rest = rest / 10
    width := digits
    if negative:
        width += 1
    buffer := alloc(width + 1)
    position: int, mut = width - 1
    remaining: int, mut = magnitude
    while remaining != 0:
        putTextByte(buffer, position, remaining % 10 + 48)
        remaining = remaining / 10
        position -= 1
    if negative:
        putTextByte(buffer, 0, 45)
    putTextByte(buffer, width, 0)
    return buffer

// Text to integer: an optional leading '-', then decimal digits. Parsing stops at the first non-digit, so a
// malformed tail is ignored rather than rejected; use the lexer's numeric scanning when a strict answer is needed.
@[!pub]
fn atoi(text: string) -> int:
    textLength := strlen(text)
    start: int, mut = 0
    negative: bool, mut = false
    if textLength > 0 && textByte(text, 0) == 45:
        negative = true
        start = 1
    result: int, mut = 0
    for position in start..textLength:
        digit := textByte(text, position)
        if digit < 48 || digit > 57:
            return match negative:
                | true => -result
                | false => result
        result = result * 10 + (digit - 48)
    return match negative:
        | true => -result
        | false => result

@[!pub]
fn to_str(value: int) -> string:
    return intStr(value)

// `true` / `false` without converting through an integer: a bool is not an int, so it does not go through intStr.
@[!pub]
fn boolStr(value: bool) -> string:
    return match value:
        | true => "true"
        | false => "false"

// ── Formatting ──

// Replace every `{0}` in `template` with `argument`. The buffer starts at the template's length plus the
// argument's length plus a margin, which is enough because each placeholder shrinks (three bytes) unless the
// argument is longer than three bytes.
@[!pub]
fn format(template: string, argument: string) -> string:
    templateLength := strlen(template)
    argumentLength := strlen(argument)
    buffer := alloc(templateLength + argumentLength + 16)
    writePosition: int, mut = 0
    readPosition: int, mut = 0
    while readPosition < templateLength:
        current := textByte(template, readPosition)
        if current == 123 && readPosition + 2 < templateLength && textByte(template, readPosition + 1) == 48 && textByte(template, readPosition + 2) == 125:
            for argumentPosition in 0..argumentLength:
                putTextByte(buffer, writePosition, textByte(argument, argumentPosition))
                writePosition += 1
            readPosition += 3
        else:
            putTextByte(buffer, writePosition, current)
            writePosition += 1
            readPosition += 1
    putTextByte(buffer, writePosition, 0)
    return buffer

// Two-argument form kept for callers that have two substitutions; only `{0}` is substituted, so `second` is
// currently unused. The signature is preserved because call sites pass two arguments.
@[!pub]
fn format2(template: string, first: string, second: string) -> string:
    return format(template, first)

@[!pub]
fn format_int(template: string, value: int) -> string:
    return format(template, intStr(value))

// ── Floating point to text ──

// 2^exponent by repeated doubling. Callers use small exponents (at most 53).
fn fpow2i(exponent: int) -> int:
    value: int, mut = 1
    for step in 0..exponent:
        value = value * 2
    return value

// IEEE 754 double bits as decimal text with at most six fractional digits. The seventh fractional digit is
// computed only to decide the rounding of the sixth.
@[!pub]
fn float_str_bits(bits: int) -> string:
    negative: bool, mut = false
    unsigned: int, mut = bits
    if unsigned < 0:
        negative = true
        // Avoid the positive magnitude of INT64_MIN, which the lexer cannot represent before applying unary minus.
        unsigned = unsigned - (-9223372036854775807) + 1
    exponent := (unsigned / 4503599627370496) % 2048
    mantissa := unsigned % 4503599627370496
    if exponent == 0 && mantissa == 0:
        return match negative:
            | true => "-0"
            | false => "0"
    if exponent == 2047:
        if mantissa != 0:
            return "nan"
        return match negative:
            | true => "-inf"
            | false => "inf"

    // value = m * 2^(e - 52), with m scaled by 2^52; a subnormal is the same form without the implicit leading one.
    scaled: int, mut = mantissa
    power: int, mut = exponent - 1023
    if exponent != 0:
        scaled = mantissa + 4503599627370496
    else:
        power += 1

    integerPart: int, mut = 0
    denominator: int, mut = 1
    remainder: int, mut = 0
    if power >= 52:
        if power - 52 <= 10:
            integerPart = scaled * fpow2i(power - 52)
        else:
            // Values whose exact integer part would overflow the integer range are approximated by scaling down.
            integerPart = scaled * 1024
    else:
        if 52 - power <= 53:
            denominator = fpow2i(52 - power)
            integerPart = scaled / denominator
            remainder = scaled % denominator
        else:
            integerPart = 0
            denominator = fpow2i(53)
            remainder = scaled

    // Long division: each step produces one fractional digit and leaves the remainder for the next.
    fraction: string, mut = ""
    current: int, mut = remainder
    for digit in 0..7:
        current = current * 10
        quotient: int, mut = current / denominator
        if quotient > 9:
            quotient = 9
        current = current - quotient * denominator
        if digit < 6:
            fraction = fraction + intStr(quotient)
        else if quotient >= 5:
            // The seventh digit rounds the sixth up, carrying into the integer part when the fraction is all nines.
            length := strlen(fraction)
            carry: int, mut = 1
            position: int, mut = length - 1
            while position >= 0 && carry != 0:
                existing := textByte(fraction, position) - 48
                if existing < 9:
                    putTextByte(fraction, position, existing + 49)
                    carry = 0
                else:
                    putTextByte(fraction, position, 48)
                    position -= 1
            if carry != 0:
                integerPart += 1

    // Drop trailing fractional zeros, which keeps "1.5" from printing as "1.500000".
    length: int, mut = strlen(fraction)
    while length > 0 && textByte(fraction, length - 1) == 48:
        length -= 1
    if length > 0:
        fraction = substr(fraction, 0, length)

    result: string, mut = ""
    if negative:
        result = result + "-"
    result = result + intStr(integerPart)
    if length > 0:
        result = result + "." + fraction
    return result

// A hash of a text's bytes, for tables that need to look text up without comparing every entry.
//
// It is FNV-1 over the bytes: multiply, then add. A hash is not an equality test — two different texts may collide, so a
// caller must still compare the candidate. What the hash buys is that a table does not have to compare against every entry
// to find the candidate.
@[!pub]
fn textHash(text: string) -> int:
    value: int, mut = 2166136261
    for position in 0..strlen(text):
        value = (value * 16777619) % 4294967296
        value = (value + textByte(text, position)) % 4294967296
    return value
