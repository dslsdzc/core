// === collections.cr ===
// Operations on sequences, as functions of their value.
//
// A sequence is a value (§3.10): construction produces a new sequence and the source is not modified. So this
// module offers no in-place `swap`, `reverse` or `fill` — those would be mutations of a value, and a caller that
// wants a reordered sequence can build one. What remains is what a value supports: queries, folds and one
// transformation that returns a new sequence.
//
// Two absences are deliberate:
//
//   length   `sequenceCount(values)` already exists in seq.cr; a second name for it would be a second truth.
//   find     it is `indexOf` under another name.
//
// Absence is reported as `none`, not as an index of -1 or a minimum of 0: 0 is a valid element and -1 is a valid
// index of nothing, so a sentinel would make the caller's check depend on the element type.

import seq

// Whether a sequence has no elements.
@[!pub]
fn isEmpty(values: [.]) -> bool:
    return sequenceCount(values) == 0

// Whether any element equals `value`.
@[!pub]
fn contains(values: [.], value: .) -> bool:
    for element in values:
        if element == value:
            return true
    return false

// The position of the first element equal to `value`, or `none`.
@[!pub]
fn indexOf(values: [.], value: .) -> int?:
    position: int, mut = 0
    for element in values:
        if element == value:
            return position
        position += 1
    return none

// How many elements equal `value`.
@[!pub]
fn countOf(values: [.], value: .) -> int:
    found: int, mut = 0
    for element in values:
        if element == value:
            found += 1
    return found

// How many elements satisfy `predicate`. The sequence is traversed once in order and the predicate is called once
// per element.
@[!pub]
fn countWhere(values: [.], predicate: fn(.) -> bool) -> int:
    found: int, mut = 0
    for element in values:
        if predicate(element):
            found += 1
    return found

// Whether every element satisfies `predicate`; empty is vacuously true.
@[!pub]
fn every(values: [.], predicate: fn(.) -> bool) -> bool:
    for element in values:
        if predicate(element) == false:
            return false
    return true

// Whether some element satisfies `predicate`; empty is false.
@[!pub]
fn any(values: [.], predicate: fn(.) -> bool) -> bool:
    for element in values:
        if predicate(element):
            return true
    return false

// Element-wise equality, with equal length required.
@[!pub]
fn equals(left: [.], right: [.]) -> bool:
    if sequenceCount(left) != sequenceCount(right):
        return false
    position: int, mut = 0
    while position < sequenceCount(left):
        if left[position] != right[position]:
            return false
        position += 1
    return true

// The elements in reverse order, as a new sequence.
@[!pub]
fn reversed(values: [.]) -> [.]:
    result: [.], mut = []
    position: int, mut = sequenceCount(values) - 1
    while position >= 0:
        result = [...result, values[position]]
        position -= 1
    return result

// The sum of the elements. Integer-only: the language has no type classes yet, and the operator has to be the
// element type's own.
@[!pub]
fn sumOf(values: [int]) -> int:
    total: int, mut = 0
    for element in values:
        total += element
    return total

@[!pub]
fn productOf(values: [int]) -> int:
    total: int, mut = 1
    for element in values:
        total *= element
    return total

// The smallest element, or `none` for an empty sequence. The empty case is an absence, not a zero: a caller that
// received 0 could not tell "the minimum is 0" from "there is no minimum".
@[!pub]
fn minimum(values: [int]) -> int?:
    if sequenceCount(values) == 0:
        return none
    smallest: int, mut = values[0]
    for element in values:
        if element < smallest:
            smallest = element
    return smallest

@[!pub]
fn maximum(values: [int]) -> int?:
    if sequenceCount(values) == 0:
        return none
    largest: int, mut = values[0]
    for element in values:
        if element > largest:
            largest = element
    return largest

// The sum of `values[start..end)`, with both ends clamped to the sequence. A start past the end, or an end before
// the start, contributes nothing rather than failing.
@[!pub]
fn sliceSum(values: [int], start: int, end: int) -> int:
    count := sequenceCount(values)
    first: int, mut = start
    last: int, mut = end
    if first < 0:
        first = 0
    if last > count:
        last = count
    total: int, mut = 0
    position: int, mut = first
    while position < last:
        total += values[position]
        position += 1
    return total

// Whether two sequences hold equal elements in the same order. A generic comparison cannot assume a notion of equality — a
// string's equality is not an int's — so the caller supplies one. Generic in the element and higher-order in the comparison:
// one definition serves every sequence whose elements can be compared.
@[!pub]
fn sequenceEqual(left: [.], right: [.], same: fn(., .) -> bool) -> bool:
    if sequenceCount(left) != sequenceCount(right):
        return false
    position: int, mut = 0
    while position < sequenceCount(left):
        if same(left[position], right[position]) == false:
            return false
        position += 1
    return true

// Whether two optional values are both absent, or both present and equal. The equality of the present values is the caller's:
// a generic function cannot decide what "equal" means for a type it does not know.
@[!pub]
fn optionalSame(left: .?, right: .?, same: fn(., .) -> bool) -> bool:
    return match left:
        | none =>
            match right:
                | none => true
                | found => false
        | found =>
            match right:
                | none => false
                | other => same(found, other)

// ── relation queries (§9.8) ──
//
// `where` and `map` are the standard relation operations §9.8 names, and they are written over the iteration protocol rather than over
// one container shape: a sequence, a string, a dynamic mapping and a user `Iterable` all iterate with the same `for`, so one
// definition serves every source whose iteration is defined. A mapping iterates as `(key, value)` pairs, which is why filtering one
// yields a sequence of pairs rather than a mapping: remapping entries back into a mapping needs a mapping construction the language
// does not expose as a generic operation yet.
//
// Evaluation contract, which §9.8 requires the standard library to state:
//
//   strictness   both are strict. The result is a new sequence; the source is unchanged.
//   calls        `predicate` is called exactly once per element, in iteration order; `transform` likewise.
//   timing       all calls happen while `where`/`map` runs. No call is deferred to a later use of the result.
//   caching      the result is not cached: each call iterates the source again.

// The elements satisfying `predicate`, in iteration order.
@[!pub]
fn where(source: ., predicate: fn(.) -> bool) -> [.]:
    kept: [.] = []
    for element in source:
        if predicate(element):
            kept = [...kept, element]
    return kept

// The result of `transform` for every element, in iteration order.
@[!pub]
fn map(source: ., transform: fn(.) -> .) -> [.]:
    mapped: [.] = []
    for element in source:
        mapped = [...mapped, transform(element)]
    return mapped
