// === source.cr ===
// Source identity, spans and line tables.
//
// The compiler is encoding-agnostic: a reader decodes input once and hands over
// the exact text. Positions are layout coordinates (`Position{file, line,
// column}`), never byte offsets, and tokens and AST nodes carry their span
// directly. File ids are registration order.
//
// Paths are plain strings, not interned names: a path is diagnostics metadata,
// and interning it would leak host paths into the IR string table.

// There is no line table. Line text is derived on demand, because only
// diagnostics and dumps ever ask for it: the compiler's data flow carries
// `Position`, not line strings. Storing lines would copy the whole source again
// and add a second representation that can disagree with `text`.
//
// Register a file. The reader supplies decoded text; the file id is the
// registration order. Nothing is derived up front: line text is computed when a
// caller asks for it.
@[!pub]
fn sourceAddFile(manager: &mut SourceManager, path: string, text: string, library: int) -> int:
    fileId: int, mut = 0
    for _ in manager.files:
        fileId += 1
    record := <path, text, library>
    manager.files = [...manager.files, record]
    return fileId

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
// Line text is derived here rather than stored: one pass over the file text
// counts line breaks until the target line, then collects its characters.
//
// Line contract: `\n` ends a line; `\r\n` is one terminator; a lone `\r` is
// content; a trailing newline keeps the empty last line (`"a\nbb\n"` has three
// lines and the third is ""); line numbers start at 1.
//
// This is O(file length) and is meant for diagnostics and dumps only. An
// unknown file or line is an error; "" is a valid empty line and must not stand
// for "no such line".
//
// The line is assembled with plain concatenation. That is quadratic in one
// line's length, which is acceptable for a diagnostic path and keeps this
// function free of a builder abstraction that is still under design.
@[!pub]
fn sourceLineText(manager: &SourceManager, fileId: int, line: int) -> string:
    file := sourceFileAt(manager, fileId)
    if line < 1:
        return Err SourceError::LineOutOfRange

    lineNumber: int, mut = 1
    current: string, mut = ""
    pendingCarriageReturn: bool, mut = false

    for character in file.text:
        match character:
            | "\n" =>
                if lineNumber == line:
                    return current
                lineNumber += 1
                current = ""
                pendingCarriageReturn = false
            | "\r" if lineNumber == line =>
                if pendingCarriageReturn:
                    current = current + "\r"
                pendingCarriageReturn = true
            | content if lineNumber == line =>
                if pendingCarriageReturn:
                    current = current + "\r"
                    pendingCarriageReturn = false
                current = current + content
            | _ =>
                next

    if pendingCarriageReturn:
        current = current + "\r"
    if lineNumber == line:
        return current
    return Err SourceError::LineOutOfRange

// Position access used to be a pair of accessors that decoded a node index into a line.
// Nodes now carry their own `span: Span`, so a caller reads `node.span.start.line`
// directly and there is nothing to look up.
