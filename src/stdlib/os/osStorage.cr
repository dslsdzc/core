// === osStorage.cr ===
// Storage shapes and the results of storage operations.
//
// Storage is "the ability to keep information", not a disk. This module fixes the shape of the objects a storage
// operation hands out or reports, so the contract has a name for each: a reference to an open object, an entry seen
// while enumerating a directory, a directory item's kind, and the fixed metadata record.
//
// Everything here is a value. A handle is opaque by convention, not by construction: the type has an identifier
// field so the implementation can find the object, and the contract forbids callers from building one. A stale
// handle is reported as `StaleReference`; a foreign one as `InvalidReference`.
//
// The metadata record is a fixed shape on purpose. Encoding metadata into bytes would let a wire format into the
// public API through the back door, and it would force every caller to know the encoding. Fixed shape also removes
// `BufferTooSmall` from file metadata: a platform API that needs two calls to learn the size does that inside the
// adapter, not in this result type.

// The access an open operation requests. A closed sum, not booleans: "read and write" is a third mode, and
// `(readable, writable)` would let a caller pass `(false, false)`.
enum FileAccess:
    | ReadOnly
    | WriteOnly
    | ReadWrite

// Additional open semantics that are independent of the operation's create policy and access mode.
// Platform open flags stay in the adapter; these flags name semantic choices only.
type FileOpenOptions = <
    followSymlinks: bool
    directory: bool
    synchronous: bool
>

fn defaultFileOpenOptions() -> FileOpenOptions:
    return <followSymlinks: true, directory: false, synchronous: false>

// A reference to an open storage object. Its identity is separate from the object's location: renaming an object
// does not change the handle, and removing the object makes the handle stale rather than pointing somewhere else.
type FileHandle = <
    identifier: int
>

// Backend-owned state for one directory enumeration. The fields are contract-private: callers obtain an iterator
// from the adapter and pass it back to enumerate/close; they never construct or inspect it.
type DirectoryIterator = <
    handle: FileHandle
    buffer: string
    offset: int
    length: int
    finished: bool
>

// What a directory entry is. A symbolic link is listed as `Symlink` because the link and its target are two
// objects; enumeration reports the link itself.
enum EntryKind:
    | File
    | Directory
    | Symlink
    | Other

// One item of a directory. `name` is the name inside *that* directory, not a full path.
type DirectoryEntry = <
    name: string
    kind: EntryKind
>

// Fixed metadata of a storage object. Fields beyond these belong to optional capabilities, not to the base record.
type StorageMetadata = <
    kind: EntryKind
    size: int
>

// Opening an object that may or may not have existed. Which of the two happened is part of the result: a caller
// that must know whether it created the object cannot learn it from a bare handle.
enum OpenOrCreateResult:
    | Opened(<handle: FileHandle>)
    | Created(<handle: FileHandle>)

// Opening an object with truncation when it exists. `Truncated` is reported separately because the discarding of
// previous content is an irreversible side effect the caller should be able to see.
enum CreateAlwaysResult:
    | Created(<handle: FileHandle>)
    | Truncated(<handle: FileHandle>)

// One step of a directory enumeration. The last entry is still an `Item`; the *next* call reports
// `EndOfIteration`, which is a normal completion and never an error.
enum DirEntryResult:
    | Item(<entry: DirectoryEntry>)
    | EndOfIteration

enum SizeResult:
    | Size(<size: int>)

enum StorageMetadataResult:
    | Metadata(<metadata: StorageMetadata>)

// Closing an object. Nothing about the object's content is reported here; a failure to flush is reported by the
// flush operation, not hidden in close.
enum CloseResult:
    | Closed

enum RenameResult:
    | Completed

enum RemoveResult:
    | Completed

enum FlushResult:
    | Flushed

// The result of a seek: the new offset from the start of the object. A seek is not a read, so nothing about content is
// reported here.
//
// The contract has one operation — move to an absolute offset — because that is what overwriting a placeholder needs. A
// relative form would be a second way to say the same thing, and the writer already knows the offset it wants.
enum SeekResult:
    | Position(<offset: int>)
