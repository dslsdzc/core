// === output.cr ===
// The format-side destination abstraction.
//
// The writer needs three operations and one fact: append bytes, overwrite bytes at an offset, write a single byte, and say
// how many bytes have been produced. This module only owns the memory destination; a file destination belongs to the
// system IO layer and must not be imported back into the encoding layer.
//
// The contract treats the offset as the caller's: `position` is the length produced, and a patch never changes it.

import byteOps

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

// Overwrite bytes at an offset inside an image. The image's length is unchanged: a patch is not an append, and letting it
// extend the file would let a wrong offset silently grow the artifact.
fn patchImage(image: &mut ByteImage, offset: int, bytes: string):
    count := strlen(bytes)
    if offset < 0 || offset + count > byteImageLength(image):
        return
    byteCopy(bytes, 0, image.buffer, offset, count)
