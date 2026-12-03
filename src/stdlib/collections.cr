// === collections.cr ===
// Core standard library — basic collection operations.
//
// V4 form: element, length and element type are inferred from the call site.
// No `[T; N]` type positions; length comes from `.len`.

@[!pub]
fn swap(arr, i, j):
    tmp := arr[i]
    arr[i] = arr[j]
    arr[j] = tmp

@[!pub]
fn reverse(arr):
    i : ., mut = 0
    j : ., mut = arr.len - 1
    loop:
        if i >= j:
            break
        t := arr[i]
        arr[i] = arr[j]
        arr[j] = t
        i = i + 1
        j = j - 1

@[!pub]
fn contains(arr, val) -> bool:
    for x in arr:
        if x == val:
            return true
    return false

@[!pub]
fn index_of(arr, val) -> int:
    for i in 0..arr.len:
        if arr[i] == val:
            return i
    return -1

// min_element and max_element return 0 for an empty array; callers must check
// arr.len when 0 is a valid element.
@[!pub]
fn min_element(arr) -> int:
    if arr.len == 0:
        return 0
    m : ., mut = arr[0]
    for x in arr:
        if x < m:
            m = x
    return m

@[!pub]
fn max_element(arr) -> int:
    if arr.len == 0:
        return 0
    m : ., mut = arr[0]
    for x in arr:
        if x > m:
            m = x
    return m

@[!pub]
fn fill(arr, val):
    for i in 0..arr.len:
        arr[i] = val

@[!pub]
fn sum(arr) -> int:
    s : ., mut = 0
    for x in arr:
        s = s + x
    return s

@[!pub]
fn product(arr) -> int:
    p : ., mut = 1
    for x in arr:
        p = p * x
    return p

@[!pub]
fn count(arr, val) -> int:
    c : ., mut = 0
    for x in arr:
        if x == val:
            c = c + 1
    return c

// Alias of index_of: return the first matching index, or -1 when absent.
@[!pub]
fn find(arr, val) -> int:
    for i in 0..arr.len:
        if arr[i] == val:
            return i
    return -1

// Copy src.len elements into dst; dst must have at least src.len slots.
@[!pub]
fn copy(src, dst):
    i : ., mut = 0
    loop:
        if i >= src.len:
            break
        dst[i] = src[i]
        i = i + 1

@[!pub]
fn equals(a, b) -> bool:
    if a.len != b.len:
        return false
    for i in 0..a.len:
        if a[i] != b[i]:
            return false
    return true

// Sum arr[start..end), stopping when i reaches arr.len.
@[!pub]
fn slice_sum(arr, start, end) -> int:
    s : ., mut = 0
    for i in start..end:
        if i >= arr.len:
            break
        s = s + arr[i]
    return s
