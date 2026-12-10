import fmt
import byteOps
// Core standard library: I/O.
// print/println take a string. Other values become text through string
// interpolation (`"${value}"`), which the checker rewrites before codegen.
// Note: depends on fmt.cr (strlen) — see stdlib/_import.cr or import fmt

// ── Streams ──
// The semantic object is a byte sequence: a program is a stream transducer, and
// an output is the world's input. Implementations isolate the system call, so
// the language layer only sees `write`/`read`/`close`.
interface OutputStream:
    fn write(this, buf: string, len: int) -> int
    fn close(this) -> unit

interface InputStream:
    fn read(this, buf: string, len: int) -> int
    fn close(this) -> unit

// A file or terminal: the descriptor is the whole state.
type FdStream = <
    fd: int
>

impl OutputStream for FdStream:
    fn write(this, buf: string, len: int) -> int:
        return syscall3(1, this.fd, buf, len)

    fn close(this):
        syscall3(3, this.fd, 0, 0)
        return

impl InputStream for FdStream:
    fn read(this, buf: string, len: int) -> int:
        return syscall3(0, this.fd, buf, len)

    fn close(this):
        syscall3(3, this.fd, 0, 0)
        return

// A memory buffer as a stream. The position is the cursor; writes and reads
// advance it. Byte access goes through the kernel's cell helpers.
type BufferStream = <
    buffer: string
    position: int
    length: int
>

impl OutputStream for BufferStream:
    fn write(this, buf: string, len: int) -> int:
        copied: int, mut = 0
        while copied < len && this.position + copied < this.length:
            // A `string` is a byte sequence: indexing it reads or writes one
            // byte, so a buffer copy needs no width-named primitive.
            this.buffer[this.position + copied] = buf[copied]
            copied += 1
        this.position = this.position + copied
        return copied

    fn close(this):
        return

impl InputStream for BufferStream:
    fn read(this, buf: string, len: int) -> int:
        copied: int, mut = 0
        while copied < len && this.position + copied < this.length:
            buf[copied] = this.buffer[this.position + copied]
            copied += 1
        this.position = this.position + copied
        return copied

    fn close(this):
        return

// Byte-at-a-time access on a memory stream. This is the write layer's byte
// definition: the mathematical layer asks for a byte, not for a width-named
// primitive.
fn streamGetByte(stream: &mut BufferStream) -> int:
    value := stream.buffer[stream.position]
    stream.position = stream.position + 1
    return value

fn streamPutByte(stream: &mut BufferStream, value: int):
    stream.buffer[stream.position] = value % 256
    stream.position = stream.position + 1
    return

// String-sink entry. The bootstrap backend has no generic method dispatch, so
// this entry names the concrete stream type; the method then resolves to
// FdStream.write at lowering.
fn streamWrite(stream: &mut FdStream, buf: string, len: int) -> int:
    return stream.write(buf, len)

// Private stream sink. Keeping it separate from the generic entry points
// prevents print/println from recursing into themselves.
fn writeStr(s: string):
    stdout := FdStream(<fd: 1>)
    streamWrite(&mut stdout, s, strlen(s))
    return

// Non-generic string sinks. Stdlib internals use these so their diagnostic
// sites do not instantiate the generic print family (which would force every
// importer into monomorphized IR and disable region planning).
@[!pub]
fn printStr(s: string):
    writeStr(s)
    return

@[!pub]
fn printlnStr(s: string):
    writeStr(s)
    r2 := syscall3(1, 1, "\n", 1)  // write(1, "\n", 1)
    return

// Strings carry their own text; other values reach a string through string
// interpolation at the call site, so these sinks take strings only.
@[!pub]
fn print(s: string):
    printStr(s)
    return

@[!pub]
fn println(s: string):
    printlnStr(s)
    return

@[!pub]
fn readFile(path: string) -> string:
    fd := syscall3(2, path, 0, 0)  // open(path, O_RDONLY, 0)
    if fd < 0:
        return ""
    fsize := syscall3(8, fd, 0, 2)  // lseek(fd, 0, SEEK_END)
    if fsize < 0:
        r1 := syscall3(3, fd, 0, 0)  // close(fd)
        return ""
    if fsize == 0:
        // Pseudo-files such as /proc/self/environ report 0 from lseek SEEK_END, so
        // their length is not trustworthy. Read until EOF instead. Without this,
        // getEnv("CORE_SAFE") always read an empty string and CORE_SAFE=0 never
        // disabled checks. Normal files keep the lseek path.
        // Use loop with break instead of while: the self-hosted parser has a known
        // crash on a bare while with a two-identifier condition.
        r1 := syscall3(8, fd, 0, 0)  // lseek(fd, 0, SEEK_SET)
        cap: mut = 4096
        buf: mut = alloc(cap)
        chunk := alloc(4096)
        blen: mut = 0
        loop:
            n := syscall3(0, fd, chunk, 4096)  // read(fd, chunk, 4096)
            if n <= 0:
                break
            if blen + n >= cap:
                cap2: mut = cap
                loop:
                    if cap2 >= blen + n:
                        break
                    cap2 = cap2 * 2
                nb := alloc(cap2)
                byteCopy(buf, 0, nb, 0, blen)
                buf = nb
                cap = cap2
            byteCopy(chunk, 0, buf, blen, n)
            blen = blen + n
        r2 := syscall3(3, fd, 0, 0)  // close(fd)
        if blen <= 0:
            return ""
        return substr(buf, 0, blen)
    r1 := syscall3(8, fd, 0, 0)  // lseek(fd, 0, SEEK_SET)
    buf := alloc(fsize + 1)
    nread := syscall3(0, fd, buf, fsize)  // read(fd, buf, size)
    r2 := syscall3(3, fd, 0, 0)  // close(fd)
    if nread > 0:
        byteStore(buf, nread, 0)
    return buf

@[!pub]
fn writeFile(path: string, content: string) -> int:
    fd := syscall3(2, path, 577, 420)  // open O_WRONLY|O_CREAT|O_TRUNC, 0644
    if fd < 0:
        return -1
    clen := strlen(content)
    nwritten := syscall3(1, fd, content, clen)  // write(fd, content, len)
    r1 := syscall3(3, fd, 0, 0)  // close(fd)
    return nwritten
