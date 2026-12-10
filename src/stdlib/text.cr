// === text.cr ===
// Text assembly.
//
// A text builder is an abstraction, not a buffer. `string` keeps its current
// representation; what changes is the way text is accumulated. Callers see
// append and finish; whether the implementation keeps fragments, a rope or a
// contiguous buffer is a choice that can be replaced without touching them.

// A sink accepts text without requiring a complete string value first. Writing
// to a file or a stream should never materialize the whole text just to copy it
// once more.
interface TextSink:
    fn write(&mut this, text: string) -> unit

// Incremental text builder.
//
// `appendCharacter` receives a one-character string, matching the language's
// character iteration (a `for` over a string yields one-character strings).
//
// `finish` and `writeTo` are separate on purpose: `finish` materializes a
// contiguous value, `writeTo` streams the pieces as they are. A caller that
// only needs output never has to pay for materialization.
interface TextBuilder:
    fn appendText(&mut this, text: string) -> unit
    fn appendCharacter(&mut this, character: string) -> unit
    fn finish(&this) -> string

// Chunked implementation: the pure-language baseline.
//
// Appends are constant-time fragment pushes. `finish` concatenates once; the
// repeated `+` is quadratic in the number of fragments, which is exactly the
// limit this abstraction exists to let a better implementation replace (a rope
// or a contiguous buffer) without changing any call site.
type ChunkedTextBuilder = <
    fragments: [string]
>

@[!pub]
fn newChunkedTextBuilder() -> ChunkedTextBuilder:
    return <fragments: []>

impl TextBuilder for ChunkedTextBuilder:
    fn appendText(&mut this, text: string):
        this.fragments = [...this.fragments, text]

    fn appendCharacter(&mut this, character: string):
        this.fragments = [...this.fragments, character]

    fn finish(&this) -> string:
        result: string, mut = ""
        for fragment in this.fragments:
            result = result + fragment
        return result

