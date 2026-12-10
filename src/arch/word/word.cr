// === src/arch/word/word.cr ===
// Finite binary word model.
//
// A word has a fixed width and two's complement signed semantics. This is the
// representation model of machines that hold integers in fixed-size registers:
// x86-64, ARM64, and a Harvard machine all share it.
//
// The name is deliberately not "von Neumann". Von Neumann names stored-program
// execution with shared code/data memory, which says nothing about word width;
// a Harvard machine has finite words too. A gate-model quantum target has no
// fixed-width integer carrier at all, so it does not use this model — it supplies
// its own representation rules. Word width is therefore a property of this
// model, not of computing in general.

// Largest signed value of a supported width as decimal text, or "" when this
// model defines no word of that width. The table is the single place where a
// target's integer range is stated.
@[!pub]
fn maxSignedDecimal(bits: int) -> string:
    return match bits:
        | 8 => "127"
        | 16 => "32767"
        | 32 => "2147483647"
        | 64 => "9223372036854775807"
        | _ => ""

// Smallest signed value of a supported width as decimal text, or "" when the
// width is unsupported.
@[!pub]
fn minSignedDecimal(bits: int) -> string:
    return match bits:
        | 8 => "-128"
        | 16 => "-32768"
        | 32 => "-2147483648"
        | 64 => "-9223372036854775808"
        | _ => ""

// Numeric order of a decimal digit character, or -1 when it is not one.
fn digitOrder(character: string) -> int:
    return match character:
        | "0" => 0
        | "1" => 1
        | "2" => 2
        | "3" => 3
        | "4" => 4
        | "5" => 5
        | "6" => 6
        | "7" => 7
        | "8" => 8
        | "9" => 9
        | _ => -1

fn characterCount(text: string) -> int:
    count: int, mut = 0
    for _ in text:
        count += 1
    return count

fn charactersOf(text: string) -> [string]:
    characters: [string], mut = []
    for character in text:
        characters = [...characters, character]
    return characters

// Canonical decimal digits: leading zeros removed, "0" for zero. Normalizing
// here keeps every comparison below length-based and order-based.
@[!pub]
fn normalizeDigits(digits: string) -> string:
    trimmed: string, mut = ""
    leadingZero: bool, mut = true
    for character in digits:
        if leadingZero && character == "0":
            next
        leadingZero = false
        trimmed = trimmed + character
    if trimmed == "":
        return "0"
    return trimmed

// Numeric comparison of two canonical decimal strings: -1, 0 or 1. Comparison is
// by digit count, then lexicographically — no arithmetic, so it is exact for any
// magnitude and never depends on a word width.
@[!pub]
fn compareDecimalDigits(left: string, right: string) -> int:
    leftCount := characterCount(left)
    rightCount := characterCount(right)
    if leftCount != rightCount:
        return if leftCount < rightCount => -1 else => 1

    leftCharacters := charactersOf(left)
    rightCharacters := charactersOf(right)
    index: int, mut = 0
    while index < leftCount:
        leftOrder := digitOrder(leftCharacters[index])
        rightOrder := digitOrder(rightCharacters[index])
        if leftOrder != rightOrder:
            return if leftOrder < rightOrder => -1 else => 1
        index += 1
    return 0

// Accumulate canonical decimal digits into a word value. The caller must have
// established that the value fits the word: this function performs no range
// check, so the range decision lives in exactly one place.
@[!pub]
fn decimalToWord(digits: string) -> int:
    value: int, mut = 0
    for character in digits:
        value = value * 10 + digitOrder(character)
    return value
