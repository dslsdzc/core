import seq
import io
import fmt
// === byteOps.cr ===
// The encoding boundary: bytes, byte order and text representation.
//
// Everything above this module works with texts, fields and values; this is the only library layer that names
// the stream layer (`write`/`read` and the buffer stream). Two families are exported:
//
//   text access   what a text is made of (a length in bytes, a byte at a position)
//   field access  a value stored in a stated number of bytes in a stated order
//
// Neither family puts a width in a *name*: a field's width is data that comes from the format defining the
// field, because a width in a name would promote one format's field sizes into the library's vocabulary.
//
// Byte image contract: the language's `string` is a read-only byte sequence; byteStore/byteCopy write
// through the SYSTEM raw byte ABI. A buffer passed here must be a writable byte image owned by the caller
// (the ELF encoder's code/rodata buffers). This module is that raw boundary; ordinary text must not be
// passed as a destination.

fn byteLoad(buf: string, off: int) -> int:
    #check(off >= 0)
    stream: BufferStream, mut = <buffer: buf, position: off, length: off + 1>
    return streamGetByte(&mut stream)

// Store the low byte of value; higher bits and the sign are discarded. The
// offset is a contract: a negative position is never a valid byte image.
fn byteStore(buf: string, off: int, value: int):
    #check(off >= 0)
    stream: BufferStream, mut = <buffer: buf, position: off, length: off + 1>
    streamPutByte(&mut stream, value)

// Copy `count` bytes forward; overlapping ranges are not handled.
fn byteCopy(src: string, fromSrc: int, dst: string, fromDst: int, count: int):
    #check(fromSrc >= 0)
    #check(fromDst >= 0)
    #check(count >= 0)
    source: BufferStream, mut = <buffer: src, position: fromSrc, length: fromSrc + count>
    target: BufferStream, mut = <buffer: dst, position: fromDst, length: fromDst + count>
    position: int, mut = 0
    while position < count:
        streamPutByte(&mut target, streamGetByte(&mut source))
        position += 1

// ── Text representation ──
//
// A caller of these asks for a length or a byte of a text; it does not ask for a machine word. The representation
// (a length header in front of the payload, one byte per byte of text) stays inside this module, which is the
// place that names the stream layer. Width-named primitives are gone; a byte is
// read or written through the buffer stream.

// Length of a text in bytes, excluding the terminator.
fn textByteLength(buf: string) -> int:
    header := decodeField(buf, -8, littleEndianField(8))
    if header <= 0:
        return 0
    return header - 1

// The byte at `pos` of a text.
fn textByteAt(buf: string, pos: int) -> int:
    stream: BufferStream, mut = <buffer: buf, position: pos, length: pos + 1>
    return streamGetByte(&mut stream)

// Write one byte of a text. Higher bits and the sign are discarded.
fn textPutByte(buf: string, pos: int, value: int):
    stream: BufferStream, mut = <buffer: buf, position: pos, length: pos + 1>
    streamPutByte(&mut stream, value)

// Copy `count` bytes from `src` starting at `fromSrc` into `dst` starting at `fromDst`.
fn textCopyBytes(src: string, fromSrc: int, dst: string, fromDst: int, count: int):
    position: int, mut = 0
    while position < count:
        textPutByte(dst, fromDst + position, textByteAt(src, fromSrc + position))
        position += 1

// ── Positional representation ──
//
// A value stored in several bytes is a number written in base 256:
//
//   v = Σ dᵢ · 256^i        dᵢ ∈ [0, 256)
//
// So there is no "width" in this library: a field is a number of base-256 digits, and byte order is the direction
// those digits are written in. Both are data — a `FieldSpec` value — never part of a function name, because a name
// such as `readU32BE` would turn one format's digit count into the library's vocabulary.
//
// The two primitive operations are the two directions of that representation. Everything else in the encoding
// layer composes them over a buffer.

// How a field is represented: its digit count and the direction of the digits.
//
// The direction is not a property of positional notation — a numeral has one canonical expansion, powers ascending.
// It is a convention the *format* inherits from the machine's address order (big endian on the network, little endian
// on x86), so it belongs here as data and nowhere else: not in a type, not in the language, not in `word_ops`.
type FieldSpec = <
    digits: int
    leastSignificantFirst: bool
    // Whether the field's value is signed. Signedness is a property of the field's
    // format, not of the byte operation: there is one decode and one encode, and the
    // field's type decides how the same digits are interpreted.
    signed: bool
>

// The value of a digit sequence. Both directions share one Horner fold; only the index moves, which is the whole
// mathematical content of "byte order".
fn valueFromDigits(digits: [int], leastSignificantFirst: bool) -> int:
    value: int, mut = 0
    position: int, mut = 0
    count := sequenceCount(digits)
    while position < count:
        index := match leastSignificantFirst:
            | true => count - 1 - position
            | false => position
        value = value * 256 + digits[index]
        position += 1
    return value

// The base-256 digits of a value, exactly `count` of them. A value that does not fit is reduced modulo 256^count,
// so a negative field wraps like an unsigned one of that digit count.
fn digitsOfValue(value: int, count: int, leastSignificantFirst: bool) -> [int]:
    // Peel one byte at a time in two's-complement order. A modulus-based
    // reduction overflows for count == 8 (256^8 is 0 in a machine word), so the
    // byte is taken first and subtracted before the next division.
    remaining: int, mut = value
    digits: [int], mut = []
    position: int, mut = 0
    while position < count:
        byte := wrapUnsigned(remaining, 256)
        digits = [...digits, byte]
        remaining = (remaining - byte) / 256
        position += 1
    return match leastSignificantFirst:
        | true => digits
        | false => reverseDigits(digits)

fn reverseDigits(digits: [int]) -> [int]:
    reversed: [int], mut = []
    position: int, mut = sequenceCount(digits) - 1
    while position >= 0:
        reversed = [...reversed, digits[position]]
        position -= 1
    return reversed

// Read a field from a buffer: `spec.digits` bytes starting at `offset`.
fn decodeField(buffer: string, offset: int, spec: FieldSpec) -> int:
    digits: [int], mut = []
    position: int, mut = 0
    while position < spec.digits:
        digits = [...digits, byteLoad(buffer, offset + position)]
        position += 1
    if spec.signed:
        return signedValueOfDigits(digits, spec.leastSignificantFirst)
    return valueFromDigits(digits, spec.leastSignificantFirst)

// A digit sequence read as a signed value. The high digit's top bit is the sign.
//
// The extension is computed by halving: `value(digits) = low + signed(high) * 256^low`.
// A direct `value - 256^count` overflows once the count reaches a machine word, and a
// field's digit count is data, so the arithmetic has to hold for every count.
fn signedValueOfDigits(digits: [int], leastSignificantFirst: bool) -> int:
    count := sequenceCount(digits)
    if count == 0:
        return 0
    if count <= 4:
        unsigned := valueFromDigits(digits, leastSignificantFirst)
        limit := powerOf256(count - 1) * 128
        if unsigned >= limit:
            return unsigned - powerOf256(count)
        return unsigned
    lowCount := count / 2
    highCount := count - lowCount
    lowPart: [int], mut = []
    highPart: [int], mut = []
    position: int, mut = 0
    for digit in digits:
        // The split follows the field's byte order: for big-endian the high
        // bytes come first, for little-endian the low bytes come first.
        if leastSignificantFirst:
            if position < lowCount:
                lowPart = [...lowPart, digit]
            else:
                highPart = [...highPart, digit]
        else:
            if position < highCount:
                highPart = [...highPart, digit]
            else:
                lowPart = [...lowPart, digit]
        position += 1
    lowValue := valueFromDigits(lowPart, leastSignificantFirst)
    highValue := signedValueOfDigits(highPart, leastSignificantFirst)
    return lowValue + highValue * powerOf256(lowCount)

// Write a field into a buffer.
fn encodeField(buffer: string, offset: int, value: int, spec: FieldSpec):
    digits := digitsOfValue(value, spec.digits, spec.leastSignificantFirst)
    position: int, mut = 0
    for digit in digits:
        byteStore(buffer, offset + position, digit)
        position += 1

// 256^exponent, the modulus of a field of `exponent` digits.
fn powerOf256(exponent: int) -> int:
    result: int, mut = 1
    step: int, mut = 0
    while step < exponent:
        result = result * 256
        step += 1
    return result

// Reduce a signed value into [0, modulus) so a negative field wraps like an unsigned one.
fn wrapUnsigned(value: int, modulus: int) -> int:
    wrapped: int, mut = value % modulus
    if wrapped < 0:
        wrapped = wrapped + modulus
    return wrapped

// Compare two byte ranges: negative, zero or positive like `strcmp`, over exactly `count` bytes.
fn byteCompare(left: string, leftOffset: int, right: string, rightOffset: int, count: int) -> int:
    position: int, mut = 0
    while position < count:
        leftByte := byteLoad(left, leftOffset + position)
        rightByte := byteLoad(right, rightOffset + position)
        if leftByte < rightByte:
            return -1
        if leftByte > rightByte:
            return 1
        position += 1
    return 0

// Fill `count` bytes with one value.
fn byteFill(buf: string, offset: int, count: int, value: int):
    position: int, mut = 0
    while position < count:
        byteStore(buf, offset + position, value)
        position += 1

// One base-256 digit of a field: `index` counts from the least significant digit. The value is reduced into the field's
// digit count first, so a value that does not fit wraps like an unsigned field of that width.
//
// A digit is a number, not a byte of text: callers that need a buffer write `chr(digit)`. Returning the digit keeps this
// module free of string construction, which is what lets it sit below `fmt` without a cycle.
@[!pub]
fn fieldDigit(value: int, spec: FieldSpec, index: int) -> int:
    // The digit is peeled one byte at a time, exactly like `digitsOfValue`.
    // Reducing by `powerOf256(spec.digits)` first overflows for an eight-digit
    // field: 256^8 is zero in a machine word, and the modulus becomes a division
    // by zero. A field's digit count is data, so the arithmetic must hold for
    // every value it can take.
    remaining: int, mut = value
    step: int, mut = 0
    while step < index:
        byte := wrapUnsigned(remaining, 256)
        remaining = (remaining - byte) / 256
        step += 1
    return wrapUnsigned(remaining, 256)

// A byte area with room for `capacity` bytes, plus the terminator a text needs.
//
// Allocation lives here so a reading adapter can ask for bytes without naming the allocator: how a buffer is obtained is
// the boundary layer's business, the same way how a text is represented is. The extra byte is not padding — a text's
// length is read from its buffer, so a buffer whose last byte is part of the data still needs a terminator position.
@[!pub]
fn byteBuffer(capacity: int) -> string:
    return alloc(capacity + 1)

// ── Byte images ──

// A growable byte image: append at the end, patch at an offset, ask for the bytes at the boundary.
//
// A text builder cannot do this. Its contract is "append, then finish", which is the right contract for producing a text;
// a file image needs the second operation a builder cannot offer — writing a field that was left as a placeholder, after
// the bytes that follow it are already in place. Section lengths are exactly that: written before they are known.
//
// Storage stays here, below the compiler: growth, capacity and offsets are this module's business, and a file writer above
// only says which field to patch.
IMAGE_INITIAL_CAPACITY : int = 4096

type ByteImage = <
    buffer: string
    length: int
    capacity: int
>

@[!pub]
fn newByteImage() -> ByteImage:
    return <buffer: byteBuffer(IMAGE_INITIAL_CAPACITY), length: 0, capacity: IMAGE_INITIAL_CAPACITY>

@[!pub]
fn byteImageLength(image: &ByteImage) -> int:
    return image.length

fn byteImageReserve(image: &mut ByteImage, needed: int):
    if needed <= image.capacity:
        return
    capacity: int, mut = image.capacity
    while capacity < needed:
        capacity *= 2
    grown := byteBuffer(capacity)
    byteCopy(image.buffer, 0, grown, 0, image.length)
    image.buffer = grown
    image.capacity = capacity

// Append bytes at the current end.
@[!pub]
fn byteImageAppend(image: &mut ByteImage, bytes: string):
    count := strlen(bytes)
    byteImageReserve(image, image.length + count)
    byteCopy(bytes, 0, image.buffer, image.length, count)
    image.length += count

// Append one byte. The byte goes straight into the image: wrapping it in a one-byte string first would allocate once per
// byte, and this module already owns the buffer it writes to.
@[!pub]
fn byteImageAppendByte(image: &mut ByteImage, value: int):
    byteImageReserve(image, image.length + 1)
    byteStore(image.buffer, image.length, value)
    image.length += 1

// Overwrite a field at an offset that is already inside the image.
//
// Patching is checked: an offset outside the written region would silently modify nothing, and a caller that believed it
// had patched a section length would produce a file whose header disagrees with its body.
@[!pub]
fn byteImagePatchField(image: &mut ByteImage, offset: int, value: int, spec: FieldSpec):
    if offset < 0 || offset + spec.digits > image.length:
        return
    encodeField(image.buffer, offset, value, spec)

// The bytes written so far.
@[!pub]
fn byteImageBytes(image: &ByteImage) -> string:
    return substr(image.buffer, 0, image.length)

// ── Field specifications by meaning ──

// A field holding a whole number of bytes, most significant byte first. A format says "a four-byte field"; which end
// comes first is the format's decision, and the encoding layer is where that decision becomes a `FieldSpec`.
@[!pub]
fn bigEndianField(bytes: int) -> FieldSpec:
    return <digits: bytes, leastSignificantFirst: false, signed: false>

// The same, least significant byte first.
@[!pub]
fn littleEndianField(bytes: int) -> FieldSpec:
    return <digits: bytes, leastSignificantFirst: true, signed: false>

// The same field, read as a signed value: the high digit's top bit is the sign. The
// format says this; the accessors do not, because there is only one accessor.
fn signedLittleEndianField(bytes: int) -> FieldSpec:
    return <digits: bytes, leastSignificantFirst: true, signed: true>

fn signedBigEndianField(bytes: int) -> FieldSpec:
    return <digits: bytes, leastSignificantFirst: false, signed: true>

// A version number written as major in the high half and minor in the low half, each of two bytes.
//
// The value is arithmetic, not a bit pattern to be transcribed: `versionWord(13, 0)` reads as "version 13.0", while
// `0x000D0000` reads as a hexadecimal number that happens to be thirteen in the upper half.
@[!pub]
fn versionWord(major: int, minor: int) -> int:
    return major * 65536 + minor
