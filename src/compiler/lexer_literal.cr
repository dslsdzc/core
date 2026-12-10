// === lexer_literal.cr ===
// Numeric literal lexemes.
//
// A literal is text, so this module works in characters and performs no
// arithmetic. Three boundaries are deliberately absent here:
//
//   * No radix. §1.4: integer and decimal literals are decimal only; `0x`, `0b`
//     and `0o` are not part of the language, so the lexer has no base table.
//   * No carrier limit. The language's `int` is an unbounded mathematical
//     integer (§5.13), so a literal has no width and no overflow. Whether a
//     target can hold the value in one word is diagnosed at materialization.
//   * No scaling or rounding for decimals. `dex` is an exact decimal, not a
//     fixed-point format; scaling it is likewise an encoding decision.
//
// A lexeme therefore yields the exact value shape, and the encoding layer maps
// that value onto whatever carrier the target provides.

// Whether a character is a decimal digit.
fn isDecimalDigit(character: string) -> bool:
    return match character:
        | "0" | "1" | "2" | "3" | "4" => true
        | "5" | "6" | "7" | "8" | "9" => true
        | _ => false

// Exact value of an integer literal: its decimal digits, separators removed.
//
// The value is exact and unbounded. An encoding step decides whether it fits a
// target carrier, and a big-integer path handles the rest; neither decision can
// be made here without hard-coding one target's word size.
type IntegerLiteral = <
    digits: string
>

// Which part of a decimal literal is being read.
enum DecimalPhase:
    | IntegerPart
    | FractionPart
    | ExponentPart

// Exact value of a decimal literal, split at the decimal point.
//
// The exponent is kept as digits plus a sign rather than an int: converting it
// would impose a magnitude bound that belongs to the encoding layer, and a
// literal must stay exact until a target is known.
type DexLiteral = <
    integerDigits: string
    fractionDigits: string
    exponentDigits: string
    exponentNegative: bool
>

// Parse a decimal lexeme: `3.14`, `.5`, `1e-3`, `1.25e3`, with `_` separators.
//
// §1.4 allows a decimal point, a decimal exponent, and separators between
// digits. Separators are rejected at the head or tail of a digit group, when
// doubled, and when adjacent to `.` or `e`, because those placements are
// ambiguous rather than merely unusual.
@[!pub]
fn parseDecimalLiteral(text: string) -> DexLiteral:
    integerDigits: string, mut = ""
    fractionDigits: string, mut = ""
    exponentDigits: string, mut = ""
    exponentNegative: bool, mut = false
    phase: DecimalPhase, mut = DecimalPhase::IntegerPart
    groupDigits: int, mut = 0
    totalDigits: int, mut = 0
    pendingSeparator: bool, mut = false
    exponentSignAllowed: bool, mut = false

    for character in text:
        match character:
            | "_" =>
                if pendingSeparator || groupDigits == 0:
                    return Err LexError::InvalidDecimalLiteral
                pendingSeparator = true
            | "." =>
                if phase != DecimalPhase::IntegerPart || pendingSeparator:
                    return Err LexError::InvalidDecimalLiteral
                phase = DecimalPhase::FractionPart
                groupDigits = 0
            | "e" | "E" =>
                if phase == DecimalPhase::ExponentPart || groupDigits == 0 || pendingSeparator:
                    return Err LexError::InvalidDecimalLiteral
                phase = DecimalPhase::ExponentPart
                groupDigits = 0
                exponentSignAllowed = true
            | "+" | "-" =>
                if phase != DecimalPhase::ExponentPart || exponentSignAllowed == false || groupDigits != 0:
                    return Err LexError::InvalidDecimalLiteral
                exponentNegative = character == "-"
                exponentSignAllowed = false
            | content =>
                if isDecimalDigit(content) == false:
                    return Err LexError::InvalidDecimalLiteral
                pendingSeparator = false
                exponentSignAllowed = false
                groupDigits += 1
                totalDigits += 1
                match phase:
                    | IntegerPart => integerDigits = integerDigits + content
                    | FractionPart => fractionDigits = fractionDigits + content
                    | ExponentPart => exponentDigits = exponentDigits + content

    if pendingSeparator || totalDigits == 0:
        return Err LexError::InvalidDecimalLiteral
    if phase == DecimalPhase::FractionPart && fractionDigits == "":
        return Err LexError::InvalidDecimalLiteral
    if phase == DecimalPhase::ExponentPart && exponentDigits == "":
        return Err LexError::InvalidDecimalLiteral
    return <
        integerDigits: integerDigits
        fractionDigits: fractionDigits
        exponentDigits: exponentDigits
        exponentNegative: exponentNegative
    >

// Parse an integer lexeme. §1.4 allows `_` digit separators, but not at the head
// or tail of the digit body and not doubled, so those placements are errors
// rather than silently ignored.
@[!pub]
fn parseIntegerLiteral(text: string) -> IntegerLiteral:
    digits: string, mut = ""
    pendingSeparator: bool, mut = false
    for character in text:
        match character:
            | "_" =>
                if digits == "" || pendingSeparator:
                    return Err LexError::InvalidIntegerLiteral
                pendingSeparator = true
            | content =>
                if isDecimalDigit(content) == false:
                    return Err LexError::InvalidIntegerLiteral
                pendingSeparator = false
                digits = digits + content

    if pendingSeparator:
        return Err LexError::InvalidIntegerLiteral
    if digits == "":
        return Err LexError::IntegerLiteralRequiresDigits
    return <digits>
