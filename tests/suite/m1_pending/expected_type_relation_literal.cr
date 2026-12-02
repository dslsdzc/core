// M1 pending: expected type propagation into named relation literals.
//
// M0 syntax face accepts `<val: "world">` as a named relation literal, but the
// Λ0 build path resolves the record by the (unique) field-name set. When two
// declared records share the same field names, an explicit binding annotation
// (`b : SBox = <val: ...>`) does not participate in the resolution yet, so the
// literal binds to the first matching record (Box). This is a type/semantic
// item (M1), not an M0 syntax item; the case is kept here, outside the suite
// glob `tests/suite/*.cr`, so it does not silently regress the M0 exit claim.
//
// Expected once M1 expected-type propagation lands:
//   `b : SBox = <val: "world">` → b has type SBox, no ambiguity diagnostic.

import io

type Box = <
    val: int
>

type SBox = <
    val: string
>

fn box_int(b: Box) -> int:
    return b.val

fn box_len(b: SBox) -> int:
    return str_len(b.val)

fn main() -> int:
    b1 : Box = <val: 100>
    if box_int(b1) != 100:
        return 3
    b2 : SBox = <val: "world">
    if box_len(b2) != 5:
        return 4
    return 0
