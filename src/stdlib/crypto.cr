// === crypto.cr ===
// Cryptographic digests, message authentication and key derivation.
//
// These are contract functions: the byte output of a digest is what other implementations produce, so the
// arithmetic below is fixed by the algorithms, not by taste. Rewriting this file may change how a value is
// computed, never what it is. Known-answer values that pin the contract:
//
//   sha256("")                              e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855
//   sha256("abc")                           ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad
//   hmacSha256("key", "The quick brown fox jumps over the lazy dog")
//                                           f7bc83f430538424b13298e6aa6fb143ef4d59a14946175997479dbc2d1a3cd8
//   pbkdf2Sha256("password", "salt", 1, 32) 120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b
//   hkdfSha256(22 × 0x0b, 000102…0c, f0f1…f9, 42)
//                                           3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865
//
// The operations are pure: no globals are written, no state survives between calls.

import fmt
import hex
import wordOps

// Big-endian field access used by the digest contract. These helpers keep the
// byte layout local to the algorithm; no encoding module is involved.
fn cryptoReadBigEndian(buffer: string, offset: int, digits: int) -> int:
    value: int, mut = 0
    for position in 0..digits:
        value = value * 256 + textByte(buffer, offset + position)
    return value

fn cryptoWriteBigEndian(buffer: string, offset: int, value: int, digits: int):
    remaining: int, mut = value
    position: int, mut = digits - 1
    while position >= 0:
        putTextByte(buffer, offset + position, remaining % 256)
        remaining = remaining / 256
        position -= 1

fn cryptoCopy(source: string, from: int, target: string, to: int, count: int):
    for position in 0..count:
        putTextByte(target, to + position, textByte(source, from + position))

// ── SHA-256 ──

// Process one 64-byte block: build the message schedule, run sixty-four rounds, add the working state back.
//
// The round constants are a local, not a global array: a dynamically subscripted global array currently reads zero
// in the backend, and keeping the table here makes that defect unreachable from this function.
fn sha256Compress(state: [int; 8], block: string, offset: int):
    constants: [int; 64], mut = [1116352408, 1899447441, 3049323471, 3921009573, 961987163, 1508970993, 2453635748, 2870763221, 3624381080, 310598401, 607225278, 1426881987, 1925078388, 2162078206, 2614888103, 3248222580, 3835390401, 4022224774, 264347078, 604807628, 770255983, 1249150122, 1555081692, 1996064986, 2554220882, 2821834349, 2952996808, 3210313671, 3336571891, 3584528711, 113926993, 338241895, 666307205, 773529912, 1294757372, 1396182291, 1695183700, 1986661051, 2177026350, 2456956037, 2730485921, 2820302411, 3259730800, 3345764771, 3516065817, 3600352804, 4094571909, 275423344, 430227734, 506948616, 659060556, 883997877, 958139571, 1322822218, 1537002063, 1747873779, 1955562222, 2024104815, 2227730452, 2361852424, 2428436474, 2756734187, 3204031479, 3329325298]
    schedule: [int; 64], mut = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]

    for index in 0..16:
        schedule[index] = cryptoReadBigEndian(block, offset + index * 4, 4)
    for index in 16..64:
        smallZero := wordXor(wordXor(wordRotr(schedule[index - 15], 7, 32), wordRotr(schedule[index - 15], 18, 32), 32), wordShr(schedule[index - 15], 3, 32), 32)
        smallOne := wordXor(wordXor(wordRotr(schedule[index - 2], 17, 32), wordRotr(schedule[index - 2], 19, 32), 32), wordShr(schedule[index - 2], 10, 32), 32)
        schedule[index] = wordAdd(wordAdd(schedule[index - 16], smallZero, 32), wordAdd(schedule[index - 7], smallOne, 32), 32)

    a: int, mut = state[0]
    b: int, mut = state[1]
    c: int, mut = state[2]
    d: int, mut = state[3]
    e: int, mut = state[4]
    f: int, mut = state[5]
    g: int, mut = state[6]
    h: int, mut = state[7]
    for index in 0..64:
        bigOne := wordXor(wordXor(wordRotr(e, 6, 32), wordRotr(e, 11, 32), 32), wordRotr(e, 25, 32), 32)
        choose := wordXor(wordAnd(e, f, 32), wordAnd(wordNot(e, 32), g, 32), 32)
        first := wordAdd(wordAdd(wordAdd(h, bigOne, 32), choose, 32), wordAdd(constants[index], schedule[index], 32), 32)
        bigZero := wordXor(wordXor(wordRotr(a, 2, 32), wordRotr(a, 13, 32), 32), wordRotr(a, 22, 32), 32)
        majority := wordXor(wordXor(wordAnd(a, b, 32), wordAnd(a, c, 32), 32), wordAnd(b, c, 32), 32)
        second := wordAdd(bigZero, majority, 32)
        h = g
        g = f
        f = e
        e = wordAdd(d, first, 32)
        d = c
        c = b
        b = a
        a = wordAdd(first, second, 32)

    state[0] = wordAdd(state[0], a, 32)
    state[1] = wordAdd(state[1], b, 32)
    state[2] = wordAdd(state[2], c, 32)
    state[3] = wordAdd(state[3], d, 32)
    state[4] = wordAdd(state[4], e, 32)
    state[5] = wordAdd(state[5], f, 32)
    state[6] = wordAdd(state[6], g, 32)
    state[7] = wordAdd(state[7], h, 32)

// SHA-256 digest: thirty-two bytes, no terminator inside them. The buffer's length comes from its header, so a
// digest that happens to contain a zero byte is not truncated by any text function.
@[!pub]
fn sha256(data: string) -> string:
    state: [int; 8] = [1779033703, 3144134277, 1013904242, 2773480762, 1359893119, 2600822924, 528734635, 1541459225]
    length := strlen(data)
    blocks := length / 64
    for index in 0..blocks:
        sha256Compress(state, data, index * 64)

    // The tail holds the remainder, a 0x80 marker and the bit length; it needs 64 bytes, or 128 when the marker and
    // the length do not fit in the remainder of a block.
    remainder := length - blocks * 64
    tailLength: int, mut = 64
    if remainder + 9 > 64:
        tailLength = 128
    tail := alloc(tailLength + 1)
    for position in 0..tailLength:
        putTextByte(tail, position, 0)
    cryptoCopy(data, blocks * 64, tail, 0, remainder)
    putTextByte(tail, remainder, 128)
    cryptoWriteBigEndian(tail, tailLength - 8, length * 8, 8)
    sha256Compress(state, tail, 0)
    if tailLength == 128:
        sha256Compress(state, tail, 64)

    digest := alloc(33)
    for part in 0..8:
        cryptoWriteBigEndian(digest, part * 4, state[part], 4)
    putTextByte(digest, 32, 0)
    return digest

@[!pub]
fn sha256Hex(data: string) -> string:
    return hexEncode(sha256(data))

// ── HMAC-SHA-256 ──

// HMAC with SHA-256 and a 64-byte block. A key longer than the block is hashed first; a shorter key is
// zero-padded to the block.
@[!pub]
fn hmacSha256(key: string, message: string) -> string:
    blockSize := 64
    normalized := alloc(blockSize + 1)
    for position in 0..blockSize:
        putTextByte(normalized, position, 0)
    keyLength := strlen(key)
    if keyLength > blockSize:
        hashed := sha256(key)
        cryptoCopy(hashed, 0, normalized, 0, strlen(hashed))
    else:
        cryptoCopy(key, 0, normalized, 0, keyLength)

    innerPad := alloc(blockSize + 1)
    outerPad := alloc(blockSize + 1)
    for position in 0..blockSize:
        byte := textByte(normalized, position)
        putTextByte(innerPad, position, wordXor(byte, 54, 8))
        putTextByte(outerPad, position, wordXor(byte, 92, 8))
    inner := sha256(concat(innerPad, message))
    return sha256(concat(outerPad, inner))

@[!pub]
fn hmacSha256Hex(key: string, message: string) -> string:
    return hexEncode(hmacSha256(key, message))

// ── HKDF-SHA-256 (RFC 5869) ──

// Extract step: HMAC-SHA-256 with the salt as key and the input keying material as message.
@[!pub]
fn hkdfSha256Extract(ikm: string, salt: string) -> string:
    return hmacSha256(salt, ikm)

// Expand step: previous block || info || counter, chained until `length` bytes are produced. The counter is one
// byte, so it wraps after 255 blocks; a caller asking for more than 255 × 32 bytes exceeds what the algorithm
// defines, and the chain would repeat key stream, which is why the length is not silently clamped here.
@[!pub]
fn hkdfSha256Expand(prk: string, info: string, length: int) -> string:
    output := alloc(length + 1)
    previous: string, mut = ""
    position: int, mut = 0
    counter: int, mut = 1
    while position < length:
        previous = hmacSha256(prk, concat(concat(previous, info), chr(counter % 256)))
        available := strlen(previous)
        if available > length - position:
            available = length - position
        cryptoCopy(previous, 0, output, position, available)
        position += available
        counter += 1
    putTextByte(output, length, 0)
    return output

@[!pub]
fn hkdfSha256(ikm: string, salt: string, info: string, length: int) -> string:
    return hkdfSha256Expand(hkdfSha256Extract(ikm, salt), info, length)

@[!pub]
fn hkdfSha256Hex(ikm: string, salt: string, info: string, length: int) -> string:
    return hexEncode(hkdfSha256(ikm, salt, info, length))

// ── PBKDF2-HMAC-SHA-256 (RFC 8018) ──

// Each output block starts from salt || blockIndex and iterates the HMAC; the xor of every iteration forms the
// block. Iterations below one leave the block equal to the first HMAC, which matches the specification's
// requirement of at least one iteration.
@[!pub]
fn pbkdf2Sha256(password: string, salt: string, iterations: int, length: int) -> string:
    output := alloc(length + 1)
    blocks := (length + 31) / 32
    position: int, mut = 0
    for block in 1..blocks + 1:
        first: string, mut = hmacSha256(password, concat(salt, bigEndianFourDigits(block)))
        accumulated := alloc(33)
        cryptoCopy(first, 0, accumulated, 0, 32)
        putTextByte(accumulated, 32, 0)
        for round in 2..iterations + 1:
            first = hmacSha256(password, first)
            for offset in 0..32:
                putTextByte(accumulated, offset, wordXor(textByte(accumulated, offset), textByte(first, offset), 8))
        available := 32
        if available > length - position:
            available = length - position
        cryptoCopy(accumulated, 0, output, position, available)
        position += available
    putTextByte(output, length, 0)
    return output

@[!pub]
fn pbkdf2Sha256Hex(password: string, salt: string, iterations: int, length: int) -> string:
    return hexEncode(pbkdf2Sha256(password, salt, iterations, length))

// ── Shared ──

// The four base-256 digits of a 32-bit value, most significant first, as a buffer for concatenation.
fn bigEndianFourDigits(value: int) -> string:
    digits := alloc(4)
    cryptoWriteBigEndian(digits, 0, value, 4)
    return digits
