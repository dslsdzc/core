// === source.cr ===
// Source identity, spans and line tables.

import @std fmt
//
// The compiler is encoding-agnostic: a reader decodes input once and hands over
// the exact text. Positions are layout coordinates (`Position{file, line,
// column}`), never byte offsets, and tokens and AST nodes carry their span
// directly. File ids are registration order.
//
// Paths are plain strings, not interned names: a path is diagnostics metadata,
// and interning it would leak host paths into the IR string table.

// There is no line text table. Diagnostics and dumps ask for line text on
// demand: the compiler's data flow carries `Position`, not line strings. The
// manager does keep the derived start offset of each line, which is an index
// into `text` rather than a second representation that could disagree with it.
//
// Register a file. The reader supplies decoded text; the file id is the
// registration order. Nothing is derived up front: line text is computed when a
// caller asks for it.
@[!pub]
fn sourceAddFile(manager: &mut SourceManager, path: string, text: string, library: int) -> int:
    fileId: int, mut = 0
    for _ in manager.files:
        fileId += 1
    record := <path, text, library, lineStarts: sourceLineStartsOf(text)>
    manager.files = [...manager.files, record]
    return fileId

// Byte offsets of each line start. `\n` ends a line; a `\r` before it is part of
// the terminator, and a lone `\r` stays content. A trailing newline creates the
// empty final line.
fn sourceLineStartsOf(text: string) -> [int]:
    starts: [int], mut = [0]
    offset: int, mut = 0
    for character in text:
        offset += strlen(character)
        if character == "\n":
            starts = [...starts, offset]
    return starts

// Register an in-memory source such as `<stdin>` or inline `run` code. A
// virtual file has no on-disk path: the name is a diagnostic label only, so it
// goes through the same registration path and keeps the same dense id space.
@[!pub]
fn sourceAddVirtual(manager: &mut SourceManager, name: string, text: string, library: int) -> int:
    return sourceAddFile(manager, name, text, library)

// Locate a file by id.
//
// Files are few and ids are dense, so a linear walk is both cheaper to maintain
// than a parallel count and free of `.len`, which the language defines nowhere.
// The id is also the registration order, so the walk index is the id.
fn sourceFileAt(manager: &SourceManager, fileId: int) -> ManagedSourceFile:
    if fileId < 0:
        return Err SourceError::FileIdOutOfRange
    index: int, mut = 0
    for file in manager.files:
        if index == fileId:
            return file
        index += 1
    return Err SourceError::FileIdOutOfRange

// Full decoded text of a file. The text is the reader's decoded form; it is
// stored once and shared by reference.
//
// An unknown id is an error, not an empty string: "" is a valid source text, so
// a sentinel would make a missing file indistinguishable from an empty one.
@[!pub]
fn sourceFileText(manager: &SourceManager, fileId: int) -> string:
    return sourceFileAt(manager, fileId).text

// Text of the session's main source.
//
// The manager records the main file explicitly instead of assuming "file 0":
// registration order is an implementation detail of the import scan, and a
// wrong assumption would silently read a dependency instead of the entry file.
// A manager with no main file is an error rather than a default text, and an
// id that no longer exists propagates the lookup error unchanged.
@[!pub]
fn sourceMainText(manager: &SourceManager) -> string:
    return match manager.main:
        | none => return Err SourceError::NoMainFile
        | mainFileId => sourceFileText(manager, mainFileId)

// Owning library of a file. Library ids are assigned by the caller at
// registration; the source layer never resolves a path to a library itself.
// An unknown id is an error: -1 is a real library value (no owner) elsewhere.
@[!pub]
fn sourceFileLibrary(manager: &SourceManager, fileId: int) -> int:
    return sourceFileAt(manager, fileId).library

// Path as it was registered. Virtual sources keep their label ("<stdin>"),
// so callers must not assume the result exists on disk. An unknown id is an
// error rather than an empty path.
@[!pub]
fn sourceFilePath(manager: &SourceManager, fileId: int) -> string:
    return sourceFileAt(manager, fileId).path

// Source text of a 1-based line, without its terminator.
//
// Line text is a slice of the stored text using the derived line-start offsets.
// Line contract: `\n` ends a line; `\r\n` is one terminator; a lone `\r` is
// content; a trailing newline keeps the empty last line (`"a\nbb\n"` has three
// lines and the third is ""); line numbers start at 1.
//
// An unknown file or line is an error; "" is a valid empty line and must not
// stand for "no such line".
type SourceLineLookup = <
    found: bool
    text: string
>

fn sourceLineTextOfFile(file: ManagedSourceFile, line: int) -> SourceLineLookup:
    starts := file.lineStarts
    if line < 1 || line > sequenceCount(starts):
        return <found: false, text: "">
    textLength := strlen(file.text)
    start := starts[line - 1]
    if start < 0 || start > textLength:
        return <found: false, text: "">
    end := textLength
    if line < sequenceCount(starts):
        nextStart := starts[line]
        end = nextStart - 1
        if end > start && substr(file.text, end - 1, 1) == "\r":
            end -= 1
    if end < start:
        end = start
    return <found: true, text: substr(file.text, start, end - start)>

// The line lookup for the diagnostic renderer, where an absent line is just
// empty text.
@[!pub]
fn sourceLineTextOrEmpty(manager: &SourceManager, fileId: int, line: int) -> string:
    if fileId < 0 || fileId >= sequenceCount(manager.files) || line < 1:
        return ""
    return sourceLineTextOfFile(manager.files[fileId], line).text

@[!pub]
fn sourceLineText(manager: &SourceManager, fileId: int, line: int) -> string:
    file := sourceFileAt(manager, fileId)
    if line < 1:
        return Err SourceError::LineOutOfRange
    lookup := sourceLineTextOfFile(file, line)
    if lookup.found == false:
        return Err SourceError::LineOutOfRange
    return lookup.text


// Position access used to be a pair of accessors that decoded a node index into a line.
// Nodes now carry their own `span: Span`, so a caller reads `node.span.start.line`
// directly and there is nothing to look up.
