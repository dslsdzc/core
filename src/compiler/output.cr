// === output.cr ===
// Where a serialized file goes.
//
// The writer needs three operations and one fact: append bytes, overwrite bytes at an offset, write a single byte, and say
// how many bytes have been produced. Nothing else about the destination is its business — which is the point, because the
// destination for a small unit is memory and the destination for a very large one is a file.
//
// A file destination cannot hold the whole file in memory, and it also cannot append and patch at the same time without
// saying where the cursor is. The contract therefore treats the offset as the caller's: `position` is the length produced,
// and a patch never changes it. An implementation is free to buffer appends and flush them in blocks; that is how the file
// destination keeps its syscall count down without keeping the file in memory.

import @os os_storage
import @platform storage
import @std byteOps

interface Output:
    fn writeBytes(&mut this, bytes: string) -> unit
    fn writeByte(&mut this, value: int) -> unit
    fn patchBytes(&mut this, offset: int, bytes: string) -> unit
    fn position(&this) -> int
    fn finish(&mut this) -> string

// ── memory ──

// The whole file in one image. Used for units small enough to hold, and for tests that inspect the bytes directly.
type MemoryOutput = <
    image: ByteImage
>

@[!pub]
fn newMemoryOutput() -> MemoryOutput:
    return <image: newByteImage()>

impl Output for MemoryOutput:
    fn writeBytes(&mut this, bytes: string):
        byteImageAppend(&mut this.image, bytes)

    fn writeByte(&mut this, value: int):
        byteImageAppendByte(&mut this.image, value)

    fn patchBytes(&mut this, offset: int, bytes: string):
        patchImage(&mut this.image, offset, bytes)

    fn position(&this) -> int:
        return byteImageLength(&this.image)

    fn finish(&mut this) -> string:
        return byteImageBytes(&this.image)

// ── file ──

// The file destination: appends are buffered and flushed in blocks, patches flush first and then seek.
//
// `length` counts bytes actually produced, not bytes in the buffer: `position` must be the file's logical length even while
// part of it is still in memory, because section sizes are computed from it.
FLUSH_THRESHOLD : int = 1048576

type FileOutput = <
    handle: FileHandle
    pending: ByteImage
    length: int
>

@[!pub]
fn newFileOutput(path: string) -> FileOutput:
    created := createAlways(path, FileAccess::WriteOnly)
    handle := match created:
        | CreateAlwaysResult::Created(<handle: handle>) => handle
        | CreateAlwaysResult::Truncated(<handle: handle>) => handle
    return <handle, pending: newByteImage(), length: 0>

impl Output for FileOutput:
    fn writeBytes(&mut this, bytes: string):
        byteImageAppend(&mut this.pending, bytes)
        if byteImageLength(&this.pending) >= FLUSH_THRESHOLD:
            flushPending(&mut this)

    fn writeByte(&mut this, value: int):
        byteImageAppendByte(&mut this.pending, value)
        if byteImageLength(&this.pending) >= FLUSH_THRESHOLD:
            flushPending(&mut this)

    fn patchBytes(&mut this, offset: int, bytes: string):
        flushPending(&mut this)
        seekTo(&this.handle, offset)
        writeAll(&this.handle, bytes)
        seekTo(&this.handle, this.length)

    fn position(&this) -> int:
        return this.length + byteImageLength(&this.pending)

    fn finish(&mut this) -> string:
        flushPending(&mut this)
        closeHandle(&this.handle)
        return ""

// Write everything now buffered, and count it as produced.
fn flushPending(output: &mut FileOutput):
    count := byteImageLength(&output.pending)
    if count == 0:
        return
    writeAll(&output.handle, byteImageBytes(&output.pending))
    output.length += count
    output.pending = newByteImage()

// Write every byte or leave with an error. A file write may write less than everything — a short write is a completion, not a
// failure — so the loop is the contract, not a retry.
fn writeAll(handle: &FileHandle, bytes: string):
    total := strlen(bytes)
    written: int, mut = 0
    while written < total:
        match writeSome(handle, substr(bytes, written, total - written)):
            | WriteSomeResult::Written(<count: count>) =>
                if count <= 0:
                    return Err OsError::UnclassifiedFailure
                written += count
            | WriteSomeResult::WouldBlock => next
            | WriteSomeResult::Pending(<token: token>) => next

// Overwrite bytes at an offset inside an image. The image's length is unchanged: a patch is not an append, and letting it
// extend the file would let a wrong offset silently grow the artifact.
fn patchImage(image: &mut ByteImage, offset: int, bytes: string):
    count := strlen(bytes)
    if offset < 0 || offset + count > byteImageLength(image):
        return
    byteCopy(bytes, 0, image.buffer, offset, count)
