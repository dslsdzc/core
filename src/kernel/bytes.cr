// src/kernel/bytes.cr: the compiler's byte tables.
//
// There is no byte-access surface here. Byte and field access belongs to the
// backend encoding layer `src/arch/word/byteOps.cr`. A compiler-owned table
// should be a record or a sequence, not a blob addressed by hand-computed
// offsets.
//
// The raw-width surface (`w8`, `bu8`, `w32`, `r32`, `load8`, `store8`, `load64`,
// `load_str_ptr`, `store_str_ptr`, `_dyncpy`) is gone, and so is the `cell_*`
// family that replaced it: two names for one semantic entity is one name too many.
