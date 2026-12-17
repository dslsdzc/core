// Raw runtime support for the concurrency blob.
//
// This file is not a V6 library module. It is prepended to the low-level
// concurrency implementation when tools/gen_conc_blob.py compiles that
// implementation for the backend. The helpers keep the blob self-contained:
// its sequence representation is the Python-bootstrap runtime layout, and its
// text/byte operations must not depend on user-program imports.

type FieldSpec = <signed: int>

fn byteLoad(buffer: string, offset: int) -> int:
    return buffer[offset] % 256

fn byteStore(buffer: string, offset: int, value: int):
    buffer[offset] = value % 256

fn littleEndianField(bytes: int) -> FieldSpec:
    return <signed: 0>

fn signedLittleEndianField(bytes: int) -> FieldSpec:
    return <signed: 1>

fn decodeField(buffer: string, offset: int, spec: FieldSpec) -> int:
    value: int, mut = 0
    position: int, mut = 7
    while position >= 0:
        value = value * 256 + byteLoad(buffer, offset + position)
        position -= 1
    return value

fn encodeField(buffer: string, offset: int, value: int, spec: FieldSpec):
    remaining: int, mut = value
    position: int, mut = 0
    while position < 8:
        byte := remaining % 256
        if byte < 0:
            byte = byte + 256
        byteStore(buffer, offset + position, byte)
        remaining = (remaining - byte) / 256
        position += 1

fn byteCopy(src: string, fromSrc: int, dst: string, fromDst: int, count: int):
    for i in 0..count:
        byteStore(dst, fromDst + i, byteLoad(src, fromSrc + i))

fn textByte(text: string, index: int) -> int:
    return text[index] % 256

fn putTextByte(text: string, index: int, value: int):
    text[index] = value % 256

fn textLength(text: string) -> int:
    n: int, mut = 0
    while textByte(text, n) != 0:
        n += 1
    return n

fn streq(left: string, right: string) -> int:
    if textLength(left) != textLength(right):
        return 0
    i: int, mut = 0
    while true:
        a := textByte(left, i)
        b := textByte(right, i)
        if a != b:
            return 0
        if a == 0:
            return 1
        i += 1
    return 0

fn concat(left: string, right: string) -> string:
    leftLength := textLength(left)
    rightLength := textLength(right)
    result := alloc(leftLength + rightLength + 1)
    for position in 0..leftLength:
        putTextByte(result, position, textByte(left, position))
    for position in 0..rightLength:
        putTextByte(result, leftLength + position, textByte(right, position))
    putTextByte(result, leftLength + rightLength, 0)
    return result

fn __seq_new(length: int, capacity: int) -> string:
    cap: int, mut = capacity
    if cap < length:
        cap = length
    dataBytes := alloc(cap * 8 + 16)
    encodeField(dataBytes, 0, length, littleEndianField(8))
    encodeField(dataBytes, 8, cap, littleEndianField(8))
    data := runtimeWordString(runtimeStringWord(dataBytes) + 16)
    record := alloc(16)
    encodeField(record, 0, runtimeStringWord(data), littleEndianField(8))
    encodeField(record, 8, length, littleEndianField(8))
    return record

fn __seq_append(record: string, value: int) -> string:
    oldData := runtimeWordString(decodeField(record, 0, signedLittleEndianField(8)))
    oldLength := decodeField(record, 8, signedLittleEndianField(8))
    newLength := oldLength + 1
    dataBytes := alloc(newLength * 8 + 16)
    encodeField(dataBytes, 0, newLength, littleEndianField(8))
    encodeField(dataBytes, 8, newLength, littleEndianField(8))
    data := runtimeWordString(runtimeStringWord(dataBytes) + 16)
    byteCopy(oldData, 0, data, 0, oldLength * 8)
    encodeField(data, oldLength * 8, value, littleEndianField(8))
    result := alloc(16)
    encodeField(result, 0, runtimeStringWord(data), littleEndianField(8))
    encodeField(result, 8, newLength, littleEndianField(8))
    return result

fn __seq_concat(left: string, right: string) -> string:
    leftData := runtimeWordString(decodeField(left, 0, signedLittleEndianField(8)))
    leftLength := decodeField(left, 8, signedLittleEndianField(8))
    rightData := runtimeWordString(decodeField(right, 0, signedLittleEndianField(8)))
    rightLength := decodeField(right, 8, signedLittleEndianField(8))
    total := leftLength + rightLength
    dataBytes := alloc(total * 8 + 16)
    encodeField(dataBytes, 0, total, littleEndianField(8))
    encodeField(dataBytes, 8, total, littleEndianField(8))
    data := runtimeWordString(runtimeStringWord(dataBytes) + 16)
    byteCopy(leftData, 0, data, 0, leftLength * 8)
    byteCopy(rightData, 0, data, leftLength * 8, rightLength * 8)
    result := alloc(16)
    encodeField(result, 0, runtimeStringWord(data), littleEndianField(8))
    encodeField(result, 8, total, littleEndianField(8))
    return result

fn substr(text: string, start: int, length: int) -> string:
    n := textLength(text)
    actual: int, mut = length
    if start < 0 || start >= n:
        return ""
    if start + actual > n:
        actual = n - start
    if actual <= 0:
        return ""
    result := alloc(actual + 1)
    for i in 0..actual:
        putTextByte(result, i, textByte(text, start + i))
    putTextByte(result, actual, 0)
    return result

fn get_char(text: string, index: int) -> string:
    n := textLength(text)
    if index < 0 || index >= n:
        return ""
    result := alloc(2)
    putTextByte(result, 0, textByte(text, index))
    putTextByte(result, 1, 0)
    return result

fn strcmp(left: string, right: string) -> int:
    i: int, mut = 0
    while true:
        a := textByte(left, i)
        b := textByte(right, i)
        if a < b:
            return -1
        if a > b:
            return 1
        if a == 0:
            return 0
        i += 1
    return 0

fn atoi(text: string) -> int:
    n := textLength(text)
    start: int, mut = 0
    negative: bool, mut = false
    if n > 0 && textByte(text, 0) == 45:
        negative = true
        start = 1
    result: int, mut = 0
    for position in start..n:
        digit := textByte(text, position)
        if digit < 48 || digit > 57:
            break
        result = result * 10 + (digit - 48)
    if negative:
        return 0 - result
    return result

fn printlnStr(text: string):
    syscall3(1, 1, text, textLength(text))
    syscall3(1, 1, "\n", 1)

@[!pub]
fn replaceItem(items: [.], index: int, value: .) -> [.]:
    replaced: [.], mut = [...[], ...items]
    if index >= 0 && index < sequenceCount(items):
        replaced[index] = value
    return replaced
