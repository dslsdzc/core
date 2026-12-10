// === ccr_type.cr ===
// The TYPE segment's records: type rows and type-term nodes.
//
//   rows:  {kind i64, data i64, extra i64}        twenty-four bytes each, counted by `ccrWriteCounted`
//   terms: {tag i64, a i64, b i64, c i64, d i64}   forty bytes each
//
// Every field is eight bytes and signed, so one specification serves all of them. Ids are signed because `-1` is how the format
// says "no type"; the writer does not invent a positive sentinel for it.

// One type row.
@[!pub]
fn ccrPutTypeRow(writer: &mut CcrWriter, row: &TypeRow):
    ccrPutField(writer, row.kind, bigEndianField(8))
    ccrPutField(writer, row.data, bigEndianField(8))
    ccrPutField(writer, row.extra, bigEndianField(8))

// One type term. The five fields are positional rather than named by role: which of `a`..`d` holds what depends on `tag`, and
// naming them here would mean five names per tag.
@[!pub]
fn ccrPutTypeTerm(writer: &mut CcrWriter, term: &TypeTerm):
    ccrPutField(writer, term.tag, bigEndianField(8))
    ccrPutField(writer, term.a, bigEndianField(8))
    ccrPutField(writer, term.b, bigEndianField(8))
    ccrPutField(writer, term.c, bigEndianField(8))
    ccrPutField(writer, term.d, bigEndianField(8))
