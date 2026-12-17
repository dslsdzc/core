// === io.cr ===
// Core standard library: I/O.
//
// This file is the frontend half of the I/O abstraction. The platform
// implementation (for Linux, src/os/linux/stdlib/storage.cr and process.cr)
// supplies the actual handles and operations; this file only composes them.
// No syscall number, errno value, or Linux flag belongs here.

import @os osError
import @os osResult
import @os osStorage
import @std os
import @std text
import fmt
import byteOps

// ── Streams ──
// A program is a stream transducer. The interfaces name the contract; concrete
// file and memory streams implement it, and the standard streams are exposed by
// the platform through the OS facade.

interface OutputStream:
    fn writeSome(&mut this, bytes: string) -> WriteSomeResult
    fn writeAll(&mut this, bytes: string) -> WriteAllResult
    fn flush(&mut this) -> FlushResult
    fn close(&mut this) -> CloseResult

interface InputStream:
    fn readSome(&mut this, capacity: int) -> BlockingReadSomeResult
    fn readExact(&mut this, length: int) -> BlockingReadExactResult
    fn close(&mut this) -> CloseResult

// A storage handle exposed as a stream. The handle supplies object identity;
// the stream supplies the operation contract.
type FileOutputStream = <
    handle: FileHandle
>

impl OutputStream for FileOutputStream:
    fn writeSome(&mut this, bytes: string) -> WriteSomeResult:
        return writeSome(&this.handle, bytes)

    fn writeAll(&mut this, bytes: string) -> WriteAllResult:
        return writeAll(&this.handle, bytes)

    fn flush(&mut this) -> FlushResult:
        return flush(&this.handle)

    fn close(&mut this) -> CloseResult:
        return close(&this.handle)

type FileInputStream = <
    handle: FileHandle
>

impl InputStream for FileInputStream:
    fn readSome(&mut this, capacity: int) -> BlockingReadSomeResult:
        return readSome(&this.handle, capacity)

    fn readExact(&mut this, length: int) -> BlockingReadExactResult:
        return readExact(&this.handle, length)

    fn close(&mut this) -> CloseResult:
        return close(&this.handle)

// A memory buffer as a stream. Its capacity is fixed by the buffer's logical
// length; a write that would pass the end reports what fit.
type BufferStream = <
    buffer: string
    position: int
    length: int
>

impl OutputStream for BufferStream:
    fn writeSome(&mut this, bytes: string) -> WriteSomeResult:
        total := strlen(bytes)
        available := this.length - this.position
        if available < 0:
            available = 0
        count := total
        if count > available:
            count = available
        copied: int, mut = 0
        while copied < count:
            putTextByte(this.buffer, this.position + copied, textByte(bytes, copied))
            copied += 1
        this.position = this.position + count
        return WriteSomeResult::Written(<count: count>)

    fn writeAll(&mut this, bytes: string) -> WriteAllResult:
        total := strlen(bytes)
        available := this.length - this.position
        if available < 0:
            available = 0
        count := total
        if count > available:
            count = available
        copied: int, mut = 0
        while copied < count:
            putTextByte(this.buffer, this.position + copied, textByte(bytes, copied))
            copied += 1
        this.position = this.position + count
        if count == total:
            return WriteAllResult::Complete
        return WriteAllResult::Partial(<count: count>)

    fn flush(&mut this) -> FlushResult:
        return FlushResult::Flushed

    fn close(&mut this) -> CloseResult:
        return CloseResult::Closed

impl InputStream for BufferStream:
    fn readSome(&mut this, capacity: int) -> BlockingReadSomeResult:
        if capacity <= 0:
            return Err OsError::OutOfRange
        remaining := this.length - this.position
        if remaining <= 0:
            return BlockingReadSomeResult::EndOfStream
        count := capacity
        if count > remaining:
            count = remaining
        data := substr(this.buffer, this.position, count)
        this.position = this.position + count
        return BlockingReadSomeResult::Data(<bytes: data>)

    fn readExact(&mut this, length: int) -> BlockingReadExactResult:
        if length < 0:
            return Err OsError::OutOfRange
        if length == 0:
            return BlockingReadExactResult::Complete(<bytes: "">)
        available := this.length - this.position
        if available < 0:
            available = 0
        count := length
        if count > available:
            count = available
        data := substr(this.buffer, this.position, count)
        this.position = this.position + count
        if count < length:
            return BlockingReadExactResult::EndOfStream(<bytes: data>)
        return BlockingReadExactResult::Complete(<bytes: data>)

    fn close(&mut this) -> CloseResult:
        return CloseResult::Closed

// Byte-at-a-time access on a memory stream.
fn streamGetByte(stream: &mut BufferStream) -> int:
    value := textByte(stream.buffer, stream.position)
    stream.position = stream.position + 1
    return value

fn streamPutByte(stream: &mut BufferStream, value: int):
    putTextByte(stream.buffer, stream.position, value % 256)
    stream.position = stream.position + 1
    return

// ── Standard streams ──

@[!pub]
fn standardInputStream() -> FileInputStream:
    return <handle: standardInput()>

@[!pub]
fn standardOutputStream() -> FileOutputStream:
    return <handle: standardOutput()>

@[!pub]
fn standardErrorStream() -> FileOutputStream:
    return <handle: standardError()>

fn tryWriteAll(stream: &mut FileOutputStream, text: string) -> bool:
    result := stream.writeAll(text)
    catch:
        | _ => return false
    match result:
        | WriteAllResult::Complete => return true
        | WriteAllResult::Partial(<count: _>) => return false

// A print-family write either completes or aborts the process. The unsupported
// `runtime.abort` spelling from the error-model proposal is represented here by
// the OS process abort operation, behind the generic OS facade.
fn writeStandardText(stream: FileOutputStream, text: string):
    mutableStream: FileOutputStream, mut = stream
    completed := tryWriteAll(&mut mutableStream, text)
    if completed:
        return
    abortProcess("standard stream write failed\n")

@[!pub]
fn printStr(s: string):
    stream := FileOutputStream(<handle: standardOutput()>)
    writeStandardText(stream, s)
    return

@[!pub]
fn printlnStr(s: string):
    stream := FileOutputStream(<handle: standardOutput()>)
    writeStandardText(stream, s)
    writeStandardText(stream, "\n")
    return

@[!pub]
fn print(s: string):
    printStr(s)
    return

@[!pub]
fn println(s: string):
    printlnStr(s)
    return

@[!pub]
fn printErrStr(s: string):
    stream := FileOutputStream(<handle: standardError()>)
    writeStandardText(stream, s)
    return

@[!pub]
fn printErr(s: string):
    printErrStr(s)
    return

// ── File helpers ──

fn readFileResult(path: string) -> string:
    handle := openExisting(path, FileAccess::ReadOnly, defaultFileOpenOptions())
    stream: FileInputStream, mut = <handle: handle>
    builder: ChunkedTextBuilder, mut = newChunkedTextBuilder()
    reading: bool, mut = true
    while reading:
        match stream.readSome(65536):
            | BlockingReadSomeResult::Data(<bytes: part>) =>
                builder.appendText(part)
            | BlockingReadSomeResult::EndOfStream =>
                reading = false
    closed := stream.close()
    return builder.finish()

@[!pub]
fn readFile(path: string) -> string:
    result := readFileResult(path)
    catch:
        | _ => return ""
    return result

fn writeFileResult(path: string, content: string) -> int:
    created := createAlways(path, FileAccess::WriteOnly, defaultFileOpenOptions())
    handle := match created:
        | CreateAlwaysResult::Created(<handle: found>) => found
        | CreateAlwaysResult::Truncated(<handle: found>) => found
    stream: FileOutputStream, mut = <handle: handle>
    contentLength := strlen(content)
    result := stream.writeAll(content)
    complete := match result:
        | WriteAllResult::Complete => true
        | WriteAllResult::Partial(<count: _>) => false
    closed := stream.close()
    if complete:
        return contentLength
    return -1

@[!pub]
fn writeFile(path: string, content: string) -> int:
    result := writeFileResult(path, content)
    catch:
        | _ => return -1
    return result


// ── Buffered file output ──
//
// A large serialized file is written through this buffered destination. It is a
// system/IO type: the encoding layer supplies the bytes as memory, and this
// layer owns the file handle and the flush policy.

FLUSH_THRESHOLD : int = 1048576

type FileOutput = <
    handle: FileHandle
    pending: ByteImage
    length: int
>

@[!pub]
fn newFileOutput(path: string) -> FileOutput:
    created := createAlways(path, FileAccess::WriteOnly, defaultFileOpenOptions())
    handle := match created:
        | CreateAlwaysResult::Created(<handle: found>) => found
        | CreateAlwaysResult::Truncated(<handle: found>) => found
    return <handle: handle, pending: newByteImage(), length: 0>

impl FileOutput:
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
        seek(&this.handle, offset)
        writeAll(&this.handle, bytes)
        seek(&this.handle, this.length)

    fn position(&this) -> int:
        return this.length + byteImageLength(&this.pending)

    fn finish(&mut this) -> string:
        flushPending(&mut this)
        close(&this.handle)
        return ""

fn flushPending(output: &mut FileOutput):
    count := byteImageLength(&output.pending)
    if count == 0:
        return
    writeAll(&output.handle, byteImageBytes(&output.pending))
    output.length += count
    output.pending = newByteImage()
