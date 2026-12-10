// === hex.cr ===
// Hexadecimal encoding of a byte string.
//
// Hex is a textual representation of bytes, so it lives at the encoding boundary: it takes a buffer and returns a
// text, two lowercase digits per byte. Decoding is not provided yet because nothing decodes hex; adding it without
// a caller would be surface without a reason.

import byteOps
import fmt

// Two lowercase hex digits per byte. The caller's buffer may contain zero bytes; its length comes from the buffer
// header, not from a terminator, so embedded zeros are encoded like any other byte.
@[!pub]
fn hexEncode(bytes: string) -> string:
    length := strlen(bytes)
    text := alloc(length * 2 + 1)
    position: int, mut = 0
    while position < length:
        value := byteLoad(bytes, position)
        putTextByte(text, position * 2, hexDigit(value / 16))
        putTextByte(text, position * 2 + 1, hexDigit(value % 16))
        position += 1
    putTextByte(text, length * 2, 0)
    return text

// '0'..'9' then 'a'..'f'. A digit receives only 0..15, so there is no high-digit case to handle.
fn hexDigit(value: int) -> int:
    if value < 10:
        return 48 + value
    return 87 + value
