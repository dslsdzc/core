// === rawbuf.cr ===
// Public raw byte buffer wrappers. The load8/store8 ABI lives in
// internal/bytes.cr; this file only keeps the historical public names.
import byte_ops

@[!pub]
fn rawRead8(buf: string, off: int) -> int:
    return byteLoad(buf, off)

@[!pub]
fn rawWrite8(buf: string, off: int, value: int):
    byteStore(buf, off, value)

@[!pub]
fn rawReadU32BE(buf: string, off: int) -> int:
    return byteLoadU32BE(buf, off)

@[!pub]
fn rawReadU32LE(buf: string, off: int) -> int:
    return byteLoadU32LE(buf, off)

@[!pub]
fn rawWriteU32BE(buf: string, off: int, value: int):
    byteStoreU32BE(buf, off, value)

@[!pub]
fn rawWriteU32LE(buf: string, off: int, value: int):
    byteStoreU32LE(buf, off, value)
