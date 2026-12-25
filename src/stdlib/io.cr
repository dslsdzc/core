// Core standard library: I/O.
// Python-style print/println (multi-arg, auto-conversion via int_str).
// Rust-style string interpolation via format() in fmt.cr.
// Note: depends on fmt.cr (str_len, int_str) — see stdlib/_import.cr or import fmt

// Printable is the printf-family constraint. Implementations are selected
// during monomorphization, so print/println stay static and tag-free.
interface Printable:
    fn render(this) -> string

impl Printable for int:
    fn render(this) -> string:
        return int_str(this)

impl Printable for string:
    fn render(this) -> string:
        return this

impl Printable for bool:
    fn render(this) -> string:
        return bool_str(this)

// Private syscall sink. Keeping it separate from the generic entry points
// prevents print/println from recursing into themselves.
fn write_str(s: string):
    slen := str_len(s)
    r1 := syscall3(1, 1, s, slen)  // write(1, s, len)
    return

// Non-generic string sinks. Stdlib internals use these so their diagnostic
// sites do not instantiate the generic print family (which would force every
// importer into monomorphized IR and disable region planning).
@[!pub]
fn print_str(s: string):
    write_str(s)
    return

@[!pub]
fn println_str(s: string):
    write_str(s)
    r2 := syscall3(1, 1, "\n", 1)  // write(1, "\n", 1)
    return

@[!pub]
fn print(v: .):
    print_str(v.render())
    return

@[!pub]
fn println(v: .):
    println_str(v.render())
    return

// Bootstrap stage0 compatibility. The Python frontend lowers a generic
// `v.render()` method call to a plain call named `render`; the self-hosted
// compiler resolves it through the Printable impl table instead. Corec itself
// only prints strings, so this identity fallback is sufficient for bootstrap.
fn render(v: string) -> string:
    return v

@[!pub]
fn print_i(n: int):
    print_str(int_str(n))

@[!pub]
fn println_i(n: int):
    println_str(int_str(n))

@[!pub]
fn read_file(path: string) -> string:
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
        // get_env("CORE_SAFE") always read an empty string and CORE_SAFE=0 never
        // disabled checks. Normal files keep the lseek path.
        // Use loop with break instead of while: the self-hosted parser has a known
        // crash on a bare while with a two-identifier condition.
        r1 := syscall3(8, fd, 0, 0)  // lseek(fd, 0, SEEK_SET)
        cap : ., mut = 4096
        buf : ., mut = alloc(cap)
        chunk := alloc(4096)
        blen : ., mut = 0
        loop:
            n := syscall3(0, fd, chunk, 4096)  // read(fd, chunk, 4096)
            if n <= 0:
                break
            if blen + n >= cap:
                cap2 : ., mut = cap
                loop:
                    if cap2 >= blen + n:
                        break
                    cap2 = cap2 * 2
                nb := alloc(cap2)
                _dyncpy(buf, blen, nb)
                buf = nb
                cap = cap2
            ci : ., mut = 0
            loop:
                if ci >= n:
                    break
                store8(buf, blen + ci, load8(chunk, ci))
                ci = ci + 1
            blen = blen + n
        r2 := syscall3(3, fd, 0, 0)  // close(fd)
        if blen <= 0:
            return ""
        return str_sub(buf, 0, blen)
    r1 := syscall3(8, fd, 0, 0)  // lseek(fd, 0, SEEK_SET)
    buf := alloc(fsize + 1)
    nread := syscall3(0, fd, buf, fsize)  // read(fd, buf, size)
    r2 := syscall3(3, fd, 0, 0)  // close(fd)
    if nread > 0:
        store8(buf, nread, 0)
    return buf

@[!pub]
fn write_file(path: string, content: string) -> int:
    fd := syscall3(2, path, 577, 420)  // open O_WRONLY|O_CREAT|O_TRUNC, 0644
    if fd < 0:
        return -1
    clen := str_len(content)
    nwritten := syscall3(1, fd, content, clen)  // write(fd, content, len)
    r1 := syscall3(3, fd, 0, 0)  // close(fd)
    return nwritten
