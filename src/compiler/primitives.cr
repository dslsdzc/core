// === primitives.cr ===
// Compiler builtin primitives: `@name(...)`.
//
// This is the one home of the primitive set. It is a closed set (§16): the language
// enumerates the primitives it accepts and explicitly excludes backend/link metadata
// (`@inline`, `@unroll`, `@section`, `@fast`) from Core source, so an unknown `@name`
// is a diagnostic rather than an extension point.
//
// The table is separate from the keyword table (§1.3.1) and from the label namespace
// (§1.3.5): `@sizeOf` and `@[pub]` are different constructs with different name spaces,
// and neither makes its names reserved words. Keeping the three in three places means
// adding a primitive edits exactly one function.

enum PrimitiveKind:
    | SizeOf
    | AlignOf
    | Fields
    | Field
    | HasField
    | TypeInfo
    | Decls
    | GraphInfo
    | ExistenceInfo
    | AnnotationsOf
    | ObligationsOf
    | Comptime
    | Addr

// §16.1 metadata and semantic queries, §16.2 compile-time evaluation, §16.3 address.
@[!pub]
fn primitiveKind(name: string) -> PrimitiveKind?:
    return match name:
        | "sizeOf" => PrimitiveKind::SizeOf
        | "alignOf" => PrimitiveKind::AlignOf
        | "fields" => PrimitiveKind::Fields
        | "field" => PrimitiveKind::Field
        | "hasField" => PrimitiveKind::HasField
        | "typeInfo" => PrimitiveKind::TypeInfo
        | "decls" => PrimitiveKind::Decls
        | "graphInfo" => PrimitiveKind::GraphInfo
        | "existenceInfo" => PrimitiveKind::ExistenceInfo
        | "annotationsOf" => PrimitiveKind::AnnotationsOf
        | "obligationsOf" => PrimitiveKind::ObligationsOf
        | "comptime" => PrimitiveKind::Comptime
        | "addr" => PrimitiveKind::Addr
        | _ => none

// The spelling of a primitive, for diagnostics that must name it.
@[!pub]
fn primitiveName(kind: PrimitiveKind) -> string:
    return match kind:
        | PrimitiveKind::SizeOf => "sizeOf"
        | PrimitiveKind::AlignOf => "alignOf"
        | PrimitiveKind::Fields => "fields"
        | PrimitiveKind::Field => "field"
        | PrimitiveKind::HasField => "hasField"
        | PrimitiveKind::TypeInfo => "typeInfo"
        | PrimitiveKind::Decls => "decls"
        | PrimitiveKind::GraphInfo => "graphInfo"
        | PrimitiveKind::ExistenceInfo => "existenceInfo"
        | PrimitiveKind::AnnotationsOf => "annotationsOf"
        | PrimitiveKind::ObligationsOf => "obligationsOf"
        | PrimitiveKind::Comptime => "comptime"
        | PrimitiveKind::Addr => "addr"

// ── Representation intrinsics ──
//
// An intrinsic is an operation over a value's *representation* rather than a
// function a program can point at: its meaning is fixed by the representation
// the graph commits to (a sequence is one reference to `<data, length>`), so the
// backend cannot implement it as an ordinary call. Lowering replaces the call
// with the operation, which is why the table lives here next to the other closed
// name tables and not in the standard library.
enum IntrinsicKind:
    | SequenceCount

// Specification directives are `#name(...)` (§1.3.5, §13). They are a separate namespace from
// primitives (`@name`) and from labels: `#check` is a directive, `@sizeOf` is a primitive, and
// `@[!pub]` is a label, and none of them reserves a word.
@[!pub]
fn directiveKind(name: string) -> DirectiveKind?:
    return match name:
        | "check" => DirectiveKind::Check
        | "ensure" => DirectiveKind::Ensure
        | "invariant" => DirectiveKind::Invariant
        | "variant" => DirectiveKind::Variant
        | "smt" => DirectiveKind::Smt
        | "induct" => DirectiveKind::Induct
        | "simp" => DirectiveKind::Simp
        | _ => none

@[!pub]
fn directiveName(kind: DirectiveKind) -> string:
    return match kind:
        | DirectiveKind::Check => "check"
        | DirectiveKind::Ensure => "ensure"
        | DirectiveKind::Invariant => "invariant"
        | DirectiveKind::Variant => "variant"
        | DirectiveKind::Smt => "smt"
        | DirectiveKind::Induct => "induct"
        | DirectiveKind::Simp => "simp"
