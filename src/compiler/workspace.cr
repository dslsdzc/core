// State-isolated workspace I/O layer.
//
// This file is the compiler's only door to files, and it goes through the generic OS facade: `openExisting`,
// `readSome`, `close`. It names no syscall, no file descriptor and no errno. A syscall number is machine- and
// platform-bound, so it lives in the platform layer (`src/os/linux/stdlib/` for the implementation, `src/os/linux/` for the
// target axis that emits calls), never in the compiler.
//
// What stays here is what a workspace knows: a path is a path, a source file has a size limit, and a storage failure becomes
// an `IoError` carrying the path. Optional discovery uses `none`; every real failure uses V6 error completion.

import @os osError
import @os osStorage
import @std os
import @std text
import @std toml
import imports

MAX_SOURCE_BYTES : int = 1073741824      // 1 GiB source file
MAX_MANIFEST_BYTES : int = 1048576       // 1 MiB Core.toml
MAX_ARENA_POOL_LIMIT : int = 1073741824  // 1 GiB configured pool

// How much is asked from storage per read. It is a request size, not a limit on the file: the loop keeps reading until the
// stream ends or the file limit is exceeded.
READ_CHUNK_BYTES : int = 65536

enum IoError:
    | NotFound(string)
    | PermissionDenied(string)
    | IsDirectory(string)
    | ReadFailed(string)
    | CloseFailed(string)
    | TooLarge(string)

enum ProjectError:
    | InvalidArenaPoolLimit(string)
    | MissingMain(string)

// A storage failure as the workspace reports it. The contract's error vocabulary is wider than this layer's needs, so the
// cases a workspace acts on are named and everything else is a read failure with the same path.
fn ioErrorOf(path: string, problem: OsError) -> IoError:
    return match problem:
        | OsError::NotFound => IoError::NotFound(path)
        | OsError::AccessDenied => IoError::PermissionDenied(path)
        | OsError::OperationNotPermitted => IoError::PermissionDenied(path)
        | OsError::WrongObjectType => IoError::IsDirectory(path)
        | OsError::ResourceExhausted(<kind: _>) => IoError::TooLarge(path)
        | OsError::LimitExceeded(<kind: _>) => IoError::TooLarge(path)
        | OsError::QuotaExceeded => IoError::TooLarge(path)
        | _ => IoError::ReadFailed(path)

fn read_file_result_limited(path: string, max_bytes: int) -> string:
    handle := openExisting(path, FileAccess::ReadOnly, defaultFileOpenOptions())
    catch:
        | problem => return Err ioErrorOf(path, problem)
    builder: ChunkedTextBuilder, mut = newChunkedTextBuilder()
    total: int, mut = 0
    reading: bool, mut = true
    while reading:
        match readSome(&handle, READ_CHUNK_BYTES):
            | BlockingReadSomeResult::Data(<bytes: data>) =>
                if total + strlen(data) > max_bytes:
                    close(&handle)
                    return Err IoError::TooLarge(path)
                builder.appendText(data)
                total += strlen(data)
            | BlockingReadSomeResult::EndOfStream =>
                reading = false
    closed := close(&handle)
    catch:
        | problem => return Err IoError::CloseFailed(path)
    return builder.finish()

fn read_file_result(path: string) -> string:
    return read_file_result_limited(path, MAX_SOURCE_BYTES)

type SourceFile = <
    path: string
    text: string
>

type ProjectConfig = <
    name: string
    arenaPoolLimit: int
    target: string
>

type ProjectManifest = <
    dir: string
    path: string
    config: ProjectConfig
>

type ProjectWorkspace = <
    manifest: ProjectManifest
    source: SourceFile
    imports: SourceFile?
    target: string
>

enum WorkspaceError:
    | NotAProject(string)

enum WorkspaceInput:
    | Auto(string)
    | SourceFile(string)
    | ProjectDirectory(string)

enum WorkspaceLoadResult:
    | SourceFile(SourceFile)
    | Project(ProjectWorkspace)

fn load_source_file(path: string) -> SourceFile:
    text := read_file_result(path)
    return <path, text>

fn is_source_path(path: string) -> bool:
    path_len := strlen(path)
    return path_len >= 4 && substr(path, path_len - 3, 3) == ".cr"

// One string from the manifest, or the empty string when the key is absent or is not text. A project name is a label, not a
// parsed value: an absent name is answered by the directory, not by an error.
fn configText(entries: [TomlEntry], key: string) -> string:
    return match tomlFindValue(entries, key):
        | none => ""
        | value =>
            match value:
                | TomlValue::Text(<text: text>) => text
                | _ => ""

// One integer from the manifest, or `none` when the key is absent or is not an integer.
fn configInt(entries: [TomlEntry], key: string) -> int?:
    return match tomlFindValue(entries, key):
        | none => none
        | value =>
            match value:
                | TomlValue::Integer(<value: number>) => number
                | _ => none

fn config_name(dir: string, entries: [TomlEntry]) -> string:
    name := configText(entries, "name")
    if strlen(name) > 0:
        return name
    fallback_name: mut = lastPathComponent(dir)
    if fallback_name == ".":
        cwd := workingDirectory()
        if strlen(cwd) > 0:
            fallback_name = lastPathComponent(cwd)
    if strlen(fallback_name) == 0 || fallback_name == "." || fallback_name == ".." || fallback_name == "/":
        return "a.out"
    return fallback_name

fn load_project_config(dir: string, text: string) -> ProjectConfig:
    entries := parseTomlEntries(text)
    arenaLimit := configInt(entries, "arena_pool_limit") ?? 0
    if arenaLimit < 0 || arenaLimit > MAX_ARENA_POOL_LIMIT:
        return Err ProjectError::InvalidArenaPoolLimit(intStr(arenaLimit))
    return <
        name: config_name(dir, entries)
        arenaPoolLimit: arenaLimit
        target: configText(entries, "target")
    >

fn discover_project(dir: string) -> ProjectManifest?:
    manifest_path := dir + "/Core.toml"
    manifest_text := read_file_result_limited(manifest_path, MAX_MANIFEST_BYTES)
    catch:
        | IoError::NotFound(_) => return none
    config := load_project_config(dir, manifest_text)
    return <dir, path: manifest_path, config>

fn find_project_root(path: string) -> string?:
    current_dir: mut = path
    while strlen(current_dir) > 0:
        manifest := discover_project(current_dir)
        match manifest:
            | none =>
                parent := directoryOf(current_dir)
                if strlen(parent) == 0 || parent == current_dir:
                    return none
                current_dir = parent
            | found =>
                return found.dir
    return none

fn load_imports_file(dir: string) -> SourceFile?:
    imports_path := dir + "_import.cr"
    imports_text := read_file_result(imports_path)
    catch:
        | IoError::NotFound(_) => return none
        | _ => return none
    return <path: imports_path, text: imports_text>

fn load_project(manifest: ProjectManifest) -> ProjectWorkspace:
    project_dir: mut = manifest.dir
    if strlen(project_dir) == 0 || substr(project_dir, strlen(project_dir) - 1, 1) != "/":
        project_dir = project_dir + "/"
    main_path := project_dir + "main.cr"
    main_text := read_file_result(main_path)
    catch:
        | IoError::NotFound(_) => return Err ProjectError::MissingMain(main_path)
    main_source : SourceFile = <path: main_path, text: main_text>
    return <
        manifest: manifest
        source: main_source
        imports: load_imports_file(project_dir)
        target: manifest.config.target
    >

fn ws_load_project(path: string) -> WorkspaceLoadResult:
    manifest := discover_project(path)
    match manifest:
        | none =>
            return Err WorkspaceError::NotAProject(path)
        | found =>
            return WorkspaceLoadResult::Project(load_project(found))

fn ws_load_auto(path: string) -> WorkspaceLoadResult:
    if is_source_path(path):
        return WorkspaceLoadResult::SourceFile(load_source_file(path))
    return match discover_project(path):
        | none => WorkspaceLoadResult::SourceFile(load_source_file(path))
        | found => WorkspaceLoadResult::Project(load_project(found))

// A source file checked on its own still sees the `_import.cr` manifest of
// its own directory, matching the project loader's shared-import contract.
fn load_sibling_imports(path: string) -> SourceFile?:
    directory := directoryOf(path)
    if strlen(directory) == 0:
        return none
    candidate := directory + "_import.cr"
    text := read_file_result(candidate)
    catch:
        | IoError::NotFound(_) => return none
        | _ => return none
    return <path: candidate, text: text>

fn ws_load(input: WorkspaceInput) -> WorkspaceLoadResult:
    return match input:
        | WorkspaceInput::Auto(path) => ws_load_auto(path)
        | WorkspaceInput::SourceFile(path) => WorkspaceLoadResult::SourceFile(load_source_file(path))
        | WorkspaceInput::ProjectDirectory(path) => ws_load_project(path)
