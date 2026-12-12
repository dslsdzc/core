// === fmt.cr ===
// fmt — String formatting and conversion utilities.
// All functions are pure (no side effects).

// Length in bytes excluding the null terminator. The allocator stores the total
// allocation size (including the terminator) in the 8-byte header at s - 8.
@[!pub]
fn str_len(s: string) -> int:
    hdr := load64(s, -8)  // total bytes allocated (includes null)
    if hdr <= 0:
        return 0
    return hdr - 1        // exclude null terminator

@[!pub]
fn chr(c: int) -> string:
    res := alloc(2)
    store8(res, 0, c)
    store8(res, 1, 0)
    return res

@[!pub]
fn get_char(s: string, idx: int) -> string:
    sl := str_len(s)
    if idx < 0 || idx >= sl:
        return ""
    c := load8(s, idx)
    res := alloc(2)
    store8(res, 0, c)
    store8(res, 1, 0)
    return res

// Substring of at most len bytes starting at start. The length is clamped to the
// end of s; an out-of-range start or non-positive effective length returns "".
@[!pub]
fn str_sub(s: string, start: int, len: int) -> string:
    slen := str_len(s)
    if start < 0 || start >= slen:
        return ""
    actual_len : ., mut = len
    if start + actual_len > slen:
        actual_len = slen - start
    if actual_len <= 0:
        return ""
    res := alloc(actual_len + 1)
    i : ., mut = 0
    loop:
        if i >= actual_len:
            break
        c := load8(s, start + i)
        store8(res, i, c)
        i = i + 1
    store8(res, actual_len, 0)
    return res

@[!pub]
fn str_eq(a: string, b: string) -> int:
    la := str_len(a)
    lb := str_len(b)
    if la != lb:
        return 0
    i : ., mut = 0
    loop:
        if i >= la:
            return 1
        if load8(a, i) != load8(b, i):
            return 0
        i = i + 1
    return 0

// Lexicographic comparison of null-terminated bytes: -1, 0, or 1. Bytes are
// compared unsigned, and a shorter string that is a prefix sorts first.
@[!pub]
fn str_cmp(a: string, b: string) -> int:
    i : ., mut = 0
    loop:
        ca := load8(a, i)
        cb := load8(b, i)
        if ca == 0 && cb == 0:
            return 0
        if ca == 0:
            return -1
        if cb == 0:
            return 1
        if ca < cb:
            return -1
        if ca > cb:
            return 1
        i = i + 1
    return 0

@[!pub]
fn concat(a: string, b: string) -> string:
    aa := a
    bb := b
    lena := str_len(aa)
    lenb := str_len(bb)
    res : ., mut = alloc(lena + lenb + 1)
    i : ., mut = 0
    loop:
        if i >= lena:
            break
        c := load8(aa, i)
        store8(res, i, c)
        i = i + 1
    j : ., mut = 0
    loop:
        if j >= lenb:
            break
        c := load8(bb, j)
        store8(res, lena + j, c)
        j = j + 1
    store8(res, lena + lenb, 0)
    return res

// Decimal text for a signed int. Digits are produced least-significant first and
// written back to front; a negative sign shifts the digit buffer right by one.
@[!pub]
fn int_str(n: int) -> string:
    if n == 0:
        return "0"
    val : ., mut = n
    neg : ., mut = 0
    if val < 0:
        neg = 1
        val = -val
    tmp : ., mut = val
    ndigits : ., mut = 0
    loop:
        ndigits = ndigits + 1
        tmp = tmp / 10
        if tmp == 0:
            break
    extra : ., mut = neg
    buf := alloc(ndigits + extra + 1)
    end : ., mut = ndigits
    pos : ., mut = ndigits - 1
    loop:
        rem := val % 10
        store8(buf, pos, rem + 48)
        val = val / 10
        if pos == 0:
            break
        pos = pos - 1
    if neg == 1:
        k : ., mut = ndigits
        loop:
            if k == 0:
                break
            ci := load8(buf, k - 1)
            store8(buf, k, ci)
            k = k - 1
        store8(buf, 0, 45)
        end = end + 1
    store8(buf, end, 0)
    return buf

// Parse an optional leading '-' followed by decimal digits. Parsing stops at the
// first non-digit; an empty or sign-only string yields 0.
@[!pub]
fn str_int(s: string) -> int:
    slen := str_len(s)
    if slen == 0:
        return 0
    i : ., mut = 0
    neg : ., mut = 0
    c0 := load8(s, 0)
    if c0 == 45:
        neg = 1
        i = 1
    res : ., mut = 0
    loop:
        if i >= slen:
            break
        c := load8(s, i)
        if c < 48 || c > 57:
            break
        res = res * 10 + (c - 48)
        i = i + 1
    if neg == 1:
        return -res
    return res

@[!pub]
fn to_str(n: int) -> string:
    return int_str(n)
// Convert a bool to text for interpolation. It returns "true" or "false" without
// converting through int, following the rule that bool is not implicitly an int.
// A helper function is required because an inline if expression inside a string
// concatenation crashes the bootstrap compiler. All programs importing fmt carry
// this function.
@[!pub]
fn bool_str(b: bool) -> string:
    if b:
        return "true"
    return "false"


// Replace {0} in a format string with a0. The one-argument form supports one
// placeholder.
@[!pub]
fn format(fmt_str: string, a0: string) -> string:
    fl := str_len(fmt_str)
    a0l := str_len(a0)
    // Fast path: no interpolation needed
    out_buf := alloc(fl + a0l + 16)
    ri : ., mut = 0  // write position
    fi : ., mut = 0  // read position
    loop:
        if fi >= fl:
            break
        c := load8(fmt_str, fi)
        if c == 123 && fi + 2 < fl && load8(fmt_str, fi+1) == 48 && load8(fmt_str, fi+2) == 125:
            // Replace {0} with a0.
            ai : ., mut = 0
            loop:
                if ai >= a0l:
                    break
                store8(out_buf, ri, load8(a0, ai))
                ri = ri + 1
                ai = ai + 1
            fi = fi + 3
        else:
            store8(out_buf, ri, c)
            ri = ri + 1
            fi = fi + 1
    store8(out_buf, ri, 0)
    return out_buf

// Two-argument form: a1 is unused because the implementation delegates to
// format, which substitutes only {0}.
@[!pub]
fn format2(fmt_str: string, a0: string, a1: string) -> string:
    return format(fmt_str, a0)  // the one-argument form handles only {0}

// Format an integer through int_str.
@[!pub]
fn format_int(fmt_str: string, val: int) -> string:
    return format(fmt_str, int_str(val))

// Float printing: IEEE 754 double to decimal text with at most six fractional
// digits. This is a pure integer implementation: extract sign, exponent, and
// mantissa, normalize, then split the integer part and long-divide the fraction.

// 2^k by repeated doubling. Callers use small k (at most 53 in float_str_bits).
fn fpow2i(k: int) -> int:
    v : int, mut = 1
    i : ., mut = 0
    loop:
        if i >= k:
            break
        v = v * 2
        i = i + 1
    return v

// Format IEEE 754 double bits as decimal text with at most six fractional
// digits. The seventh fractional digit is computed only to round the sixth.
@[!pub]
fn float_str_bits(bits: int) -> string:
    // Sign bit.
    neg : int, mut = 0
    u : int, mut = bits
    if u < 0:
        neg = 1
        // Avoid writing INT64_MIN: the lexer cannot represent its positive
        // magnitude before applying unary minus.
        u = u - (-9223372036854775807) + 1
    // Extract fields by division instead of shifting.
    exp := (u / 4503599627370496) % 2048
    mant := u % 4503599627370496
    // IEEE 754 special values.
    if exp == 0 && mant == 0:
        if neg != 0:
            return "-0"
        return "0"
    if exp == 2047:
        if mant == 0:
            if neg != 0:
                return "-inf"
            return "inf"
        return "nan"
    // Normalize: m = 1.mant for a normal value or 0.mant for a subnormal, with e = exp - 1023.
    m : int, mut = mant
    e : int, mut = exp - 1023
    if exp != 0:
        m = mant + 4503599627370496
    else:
        e = e + 1
    // value = m * 2^(e-52), where m is scaled by 2^52.
    ip : int, mut = 0
    den : int, mut = 1   // fractional denominator; the fraction is r/den
    r : int, mut = 0
    if e >= 52:
        if e - 52 <= 10:
            ip = m * fpow2i(e - 52)
        else:
            ip = m * 1024
        // Approximate large values that exceed the int range.
    else:
        if 52 - e <= 53:
            den = fpow2i(52 - e)
            ip = m / den
            r = m % den
        else:
            ip = 0
            den = fpow2i(53)
            r = m  // very small value
    // Long division: r*10/den. Extract seven digits; the seventh is used for rounding.
    frac_str : ., mut = ""
    r2 : ., mut = r
    di : ., mut = 0
    loop:
        if di >= 7:
            break
        r2 = r2 * 10
        dg2 : ., mut = r2 / den
        if dg2 > 9:
            dg2 = 9
        r2 = r2 - dg2 * den
        if di < 6:
            frac_str = frac_str + int_str(dg2)
        else if dg2 >= 5:
            // The seventh digit is at least 5: propagate a carry from the sixth digit.
            fl2 := str_len(frac_str)
            carry : ., mut = 1
            ri : ., mut = fl2 - 1
            loop:
                if ri < 0 || carry == 0:
                    break
                digit := load8(frac_str, ri) - 48
                if digit < 9:
                    store8(frac_str, ri, digit + 49)
                    carry = 0
                else:
                    store8(frac_str, ri, 48)
                    ri = ri - 1
            if carry != 0:
                ip = ip + 1
        di = di + 1
    // Remove trailing zeros.
    fl : ., mut = str_len(frac_str)
    loop:
        if fl <= 0:
            break
        if load8(frac_str, fl - 1) != 48:
            break
        fl = fl - 1
    if fl > 0:
        frac_str = str_sub(frac_str, 0, fl)
    // Assemble the result.
    out : ., mut = ""
    if neg != 0:
        out = out + "-"
    out = out + int_str(ip)
    if fl > 0:
        out = out + "." + frac_str
    return out
