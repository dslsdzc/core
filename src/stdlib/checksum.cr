// === checksum.cr ===
// CRC-32/ISO-HDLC.
//
// A checksum detects accidental corruption; it is not a cryptographic digest and provides no authentication. The
// polynomial, the initial value and the final exclusive-or are parameters of the *algorithm*, and this file names
// the ISO-HDLC defaults once. The byte output is an external contract: the known-answer value of "123456789" is
// 0xCBF43926, and any change to the arithmetic must keep that value.

import fmt
import hex
import wordOps

// Reflected polynomial and the standard initial and final values.
CRC32_POLYNOMIAL_ISO_HDLC : int = 3988292384
CRC32_INITIAL_ISO_HDLC : int = 4294967295
CRC32_FINAL_ISO_HDLC : int = 4294967295

// One byte, reflected: xor into the low eight bits, then shift right eight times, xoring the polynomial whenever
// the bit shifted out is set.
@[!pub]
fn crc32Step(state: int, value: int, polynomial: int) -> int:
    current: int, mut = wordXor(state, value, 32)
    bit: int, mut = 0
    while bit < 8:
        if wordAnd(current, 1, 32) != 0:
            current = wordXor(wordShr(current, 1, 32), polynomial, 32)
        else:
            current = wordShr(current, 1, 32)
        bit += 1
    return current

// Fold every byte of `data` through `crc32Step`.
@[!pub]
fn crc32Update(state: int, data: string, polynomial: int) -> int:
    current: int, mut = state
    position: int, mut = 0
    while position < strlen(data):
        current = crc32Step(current, textByte(data, position), polynomial)
        position += 1
    return current

// CRC-32/ISO-HDLC of a byte string.
@[!pub]
fn crc32(data: string) -> int:
    return crc32With(data, CRC32_INITIAL_ISO_HDLC, CRC32_POLYNOMIAL_ISO_HDLC)

// The same computation with an explicit initial value and polynomial, for the other CRC-32 variants.
@[!pub]
fn crc32With(data: string, initial: int, polynomial: int) -> int:
    folded := crc32Update(initial, data, polynomial)
    return wordXor(folded, CRC32_FINAL_ISO_HDLC, 32)

// The checksum as eight lowercase hex digits, four big-endian digits of the 32-bit value.
@[!pub]
fn crc32Hex(data: string) -> string:
    digits := alloc(4)
    value := crc32(data)
    putTextByte(digits, 0, (value / 16777216) % 256)
    putTextByte(digits, 1, (value / 65536) % 256)
    putTextByte(digits, 2, (value / 256) % 256)
    putTextByte(digits, 3, value % 256)
    return hexEncode(digits)
