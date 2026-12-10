// === ccr_opcode.cr ===
// The wire code of every operation.
//
// The numbers are the file's vocabulary, not the enum's order: they were assigned once, other programs read them, and they
// stay where they are even where the enum has since been reordered. The table is grouped by family because the numbers are
// grouped by family — a jump such as `AddrIndex → 31` is not noise, it is the pointer family having reserved that code.
//
// Keeping this table apart from the record layouts is deliberate: the schema says what a record looks like, this file says
// which operation numbers exist. A reader can check one without reading the other.

import ccr_schema

@[!pub]
fn ccrOpcodeOf(op: IROp) -> int:
    return match op:
        // Core data flow: the numbers the first table assigned, in order.
        | IROp::Nop => 0
        | IROp::Const => 1
        | IROp::Binary => 2
        | IROp::Unary => 3
        | IROp::Call => 4
        | IROp::Return => 5
        | IROp::Alloc => 6
        | IROp::AllocStruct => 7
        | IROp::AllocArray => 8
        | IROp::Store => 9
        | IROp::Load => 10
        | IROp::LoadField => 11
        | IROp::StoreField => 12
        | IROp::LoadIndex => 13
        | IROp::StoreIndex => 14
        | IROp::LoadIndexVar => 15
        | IROp::StoreIndexVar => 16
        | IROp::MakeEnum => 17
        | IROp::Ref => 18

        // Control flow. 19 is unused; the family starts at 20.
        | IROp::Jump => 20
        | IROp::Label => 21
        | IROp::Phi => 22
        | IROp::LoadEnumTag => 23

        // Pointer and memory forms.
        | IROp::Slice => 24
        | IROp::Deref => 25
        | IROp::StorePtr => 26
        | IROp::AddrIndex => 31

        // Tasks.
        | IROp::Yield => 28
        | IROp::Await => 29
        | IROp::BoundsCheck => 30

        // Arena allocation.
        | IROp::ArenaNew => 32
        | IROp::ArenaReset => 33
        | IROp::ConstBig => 40

        // Hints. They carry no effect of their own; the backend may ignore them.
        | IROp::Inline => 34
        | IROp::NoBoundsCheck => 35
        | IROp::Fast => 36
        | IROp::Unroll => 37
        | IROp::Section => 38
        | IROp::HotpatchRoute => 39

        // Dynamic values and dispatch.
        | IROp::DynTag => 41
        | IROp::DynVal => 42
        | IROp::DynPack => 43
        | IROp::DynDispatch => 44

        // Cross-boundary and lazy evaluation.
        | IROp::CallExtern => 45
        | IROp::LazyThunk => 46
        | IROp::LazyForce => 47
        | IROp::Fnaddr => 48

        // Approximate (binary64) fast path.
        | IROp::I2f => 49
        | IROp::F2i => 50
        | IROp::Approx => 51

        // Address views.
        | IROp::PtrOf => 52
        | IROp::StrOf => 53

        // Multi-way dispatch.
        | IROp::Match => 54

        // Allocation at a fixed address and arena maintenance.
        | IROp::AllocAt => 55
        | IROp::ArenaClear => 56
        | IROp::CallInd => 57

        // A map entry read: the subject is the map, the operand is the key.
        | IROp::LoadKey => 59

        // A point the graph proves impossible to reach: the fallthrough of a plain match whose arms are exhaustive.
        | IROp::Unreachable => 60

        // A relation or map with one field/key removed: the view a `..rest` binding names.
        | IROp::WithoutField => 61
        | IROp::WithoutKey => 62

        // Iteration protocol: `IterStart` turns any iterable source into an iterator, `IterNext` says whether another element
        // exists, and `IterValue` reads that element. One protocol covers ranges, sequences, strings, mappings, and user
        // `Iterable` implementations.
        | IROp::IterStart => 63
        | IROp::IterNext => 64
        | IROp::IterValue => 65
        // Sequence spread and record update: `[...xs, x]` concatenates, `base... { ... }` starts from a copy.
        | IROp::Concat => 66
        | IROp::RecordUpdate => 67
        // `f >| g`: a function value whose call order is g after f. The call target stays a dynamic function relation.
        | IROp::Compose => 68
        // The default text representation or a §9.9 format of one value.
        | IROp::Format => 69
        // A string literal: the interned text index is the value. Separate from `Const` so an integer literal and a string
        // literal are never confused.
        | IROp::ConstString => 70
        // A specification directive (`#check`, `#ensure`, ...): operand 1 is the directive's expression, the auxiliary slot its kind.
        | IROp::Directive => 71
        // `go call(...)` starts the call on another task; `@sizeOf(...)`-style primitives are type queries.
        | IROp::Spawn => 72
        | IROp::TypeQuery => 73
        // A function outcome: tag 0 = Ok, tag 1 = Err, operand 2 = the payload.
        | IROp::MakeOutcome => 74
        // Copy one variable into another: the argument packer's tool for making a call's argument run contiguous.
        | IROp::Move => 75

        // v12 gave `Resolved` the same number as `Const`, which made the two indistinguishable in a file: writing a resolved
        // node and reading it back produced a constant. v13 assigns it a number of its own, so a round trip is lossless.
        | IROp::Resolved => 58

// The operation for a wire code, or `none` when the code is not in this version's vocabulary.
//
// One code per operation. `Const` and `Resolved` shared a number until v13, which made the file unable to say which of the two a
// node was; v13 assigns `Resolved` its own number so that this direction is a true inverse of the other.
@[!pub]
fn ccrOpOfCode(code: int) -> IROp?:
    return match code:
        | 0 => IROp::Nop
        | 1 => IROp::Const
        | 2 => IROp::Binary
        | 3 => IROp::Unary
        | 4 => IROp::Call
        | 5 => IROp::Return
        | 6 => IROp::Alloc
        | 7 => IROp::AllocStruct
        | 8 => IROp::AllocArray
        | 9 => IROp::Store
        | 10 => IROp::Load
        | 11 => IROp::LoadField
        | 12 => IROp::StoreField
        | 13 => IROp::LoadIndex
        | 14 => IROp::StoreIndex
        | 15 => IROp::LoadIndexVar
        | 16 => IROp::StoreIndexVar
        | 17 => IROp::MakeEnum
        | 18 => IROp::Ref
        | 20 => IROp::Jump
        | 21 => IROp::Label
        | 22 => IROp::Phi
        | 23 => IROp::LoadEnumTag
        | 24 => IROp::Slice
        | 25 => IROp::Deref
        | 26 => IROp::StorePtr
        | 28 => IROp::Yield
        | 29 => IROp::Await
        | 30 => IROp::BoundsCheck
        | 31 => IROp::AddrIndex
        | 32 => IROp::ArenaNew
        | 33 => IROp::ArenaReset
        | 34 => IROp::Inline
        | 35 => IROp::NoBoundsCheck
        | 36 => IROp::Fast
        | 37 => IROp::Unroll
        | 38 => IROp::Section
        | 39 => IROp::HotpatchRoute
        | 40 => IROp::ConstBig
        | 41 => IROp::DynTag
        | 42 => IROp::DynVal
        | 43 => IROp::DynPack
        | 44 => IROp::DynDispatch
        | 45 => IROp::CallExtern
        | 46 => IROp::LazyThunk
        | 47 => IROp::LazyForce
        | 48 => IROp::Fnaddr
        | 49 => IROp::I2f
        | 50 => IROp::F2i
        | 51 => IROp::Approx
        | 52 => IROp::PtrOf
        | 53 => IROp::StrOf
        | 54 => IROp::Match
        | 55 => IROp::AllocAt
        | 56 => IROp::ArenaClear
        | 57 => IROp::CallInd
        | 58 => IROp::Resolved
        | 59 => IROp::LoadKey
        | 60 => IROp::Unreachable
        | 61 => IROp::WithoutField
        | 62 => IROp::WithoutKey
        | 63 => IROp::IterStart
        | 64 => IROp::IterNext
        | 65 => IROp::IterValue
        | 66 => IROp::Concat
        | 67 => IROp::RecordUpdate
        | 68 => IROp::Compose
        | 69 => IROp::Format
        | 70 => IROp::ConstString
        | 71 => IROp::Directive
        | 72 => IROp::Spawn
        | 73 => IROp::TypeQuery
        | 74 => IROp::MakeOutcome
        | 75 => IROp::Move
        | _ => none
