// === os_resource.cr ===
// Logical resources: where a name such as `a/b.toml` belongs and where it may be found.
//
// Scope. This module does not implement a file system: no directory traversal, no mounting, no file descriptors, no
// asynchronous I/O. Those belong to the operating system and to the platform's stdlib. What it does is the layer in
// front of them:
//
//   logical path parsing      a name is split into segments and checked, never opened
//   ownership                 whether the name denotes a project, a user or a system resource
//   platform directory        which base directorys each owner maps to (platform implementation)
//   physical mapping          base directory + logical path → the path the file system is asked for
//   write policy              which owners a running program may write to
//
// Keeping the three apart matters: a program says `a/b.toml`, the language decides it is a *user* resource, and the
// platform decides that user resources live under `~/.config`. None of those three decisions is the other's.
//
// A logical path is not a physical path. `/etc/a/b.toml` is a location; `a/b.toml` is a name that some owner's base
// directory turns into a location. A logical path therefore never starts with a separator and never contains `..`:
// those are ways of naming a location, and this layer is what turns names into locations.

import @std byteOps
import @std fmt
import @std toml

// Which layer a resource belongs to. The first three are the search order: a project-local resource shadows the
// user's, and the user's shadows the system's.
//
// `External` is the fourth kind and is not searched: it names a place the program spelled out (an absolute location).
// It exists so that there is only one representation — every reference a program holds is a `ResourceReference`, and
// an external location is expressed as the `External` owner plus a logical path, never as a raw physical path.
enum ResourceOwner:
    | Project
    | User
    | System
    | External

// Why a text is not a valid logical path. Each case is a distinct mistake, so the diagnostic can say which one it is.
enum ResourcePathProblem:
    | Empty
    | Absolute
    | EscapesRoot
    | EmptySegment

// The search order for finding a resource by name: project first, then user, then system.
//
// The order is a decision, not a property of the platform: it says a project may override a user's file, and a user's
// file may override a system one. A platform that stores the three owners in unrelated places still searches in this
// order, because the order is about precedence, not about location.
@[!pub]
fn resourceOwnerSearchOrder() -> [ResourceOwner]:
    return [ResourceOwner::Project, ResourceOwner::User, ResourceOwner::System]

// Whether a program may write a resource of this owner.
//
// System resources are read-only to a running program: they exist so that the machine has one shared answer, and a
// program that rewrote one would change another program's behaviour. Project, user and external resources are
// writable: naming an external location explicitly is a deliberate act, and the operating system still decides
// whether the write is permitted. This is a policy, not a permission check.
@[!pub]
fn resourceOwnerWritable(owner: ResourceOwner) -> bool:
    return match owner:
        | ResourceOwner::Project => true
        | ResourceOwner::User => true
        | ResourceOwner::System => false
        | ResourceOwner::External => true

// A reference in the one form the rest of the program sees: an owner and a logical path.
//
// Everything that names a resource — a configuration file, an imported data file, an external location — becomes one
// of these. `path` is a logical path with no leading separator; `owner` says which base directory it is relative to,
// and is `none` while the owner is still to be decided by search. A physical path is therefore never carried past
// this layer, which is what "unify into the internal logical space" means in practice.
type ResourceReference = <
    owner: ResourceOwner?
    path: string
>

// The outcome of reading a text as a reference.
//
// Failure is a `ResourcePathProblem`, not a bare `none`: "this is not a valid resource name" and "this is a name whose
// owner is still open" are different answers, and collapsing them into an option would make the caller guess which one
// it received.
enum ResourceReferenceResult:
    | Reference(<reference: ResourceReference>)
    | Problem(<problem: ResourcePathProblem>)

// The reference a text names.
//
// A text that starts with `/` is an external location: it becomes `External` plus the rest of the text, so an absolute
// location still enters the logical space instead of bypassing it. Any other text stays logical with no owner: its
// owner is decided by the search order, and assigning one here would hard-code a search result that has not happened.
@[!pub]
fn resourceReferenceOf(text: string) -> ResourceReferenceResult:
    length := strlen(text)
    if length == 0:
        return ResourceReferenceResult::Problem(<problem: ResourcePathProblem::Empty>)
    if textByteAt(text, 0) == 47:
        return externalReference(substr(text, 1, length - 1))
    return logicalReference(text)

// An external location: the text after the leading separator, validated as a logical path.
fn externalReference(remainder: string) -> ResourceReferenceResult:
    return match resourcePathProblem(remainder):
        | none => ResourceReferenceResult::Reference(<reference: <owner: ResourceOwner::External, path: remainder>>)
        | found => ResourceReferenceResult::Problem(<problem: found>)

// A logical path whose owner is still open. The same validation decides what a resource name may look like, wherever
// the text came from.
fn logicalReference(text: string) -> ResourceReferenceResult:
    return match resourcePathProblem(text):
        | none => ResourceReferenceResult::Reference(<reference: <owner: none, path: text>>)
        | found => ResourceReferenceResult::Problem(<problem: found>)

// ── The unified declaration ──

// The base directory each owner maps to, as declared in one TOML file.
//
// The mapping is data, not code: which directory a user resource lives in is a configuration decision of the machine,
// not a property of the language, and hard-coding `/etc` in a source file would make every deployment a compiler
// change. One file declares it:
//
//   resource.project = "."
//   resource.user    = "~/.config"
//   resource.system  = "/etc"
//
// The values are text. `~` and environment expansion belong to the platform layer, which is the layer that knows what a
// home directory is; this type only carries what the file said.
type ResourceMap = <
    project: string?
    user: string?
    system: string?
>

// Read the declaration from the file's text. Dotted keys (`resource.user = "~/.config"`) become nested tables, so the
// lookup walks `resource` and then the owner's name.
//
// Owners the file does not mention are `none`, and the caller decides whether that is a configuration error. A value
// that is present but not text is also `none`: a base directory is text, and accepting another kind would defer the
// mistake to whoever joins paths later. A document that does not parse propagates its `TomlError`, because a malformed
// declaration is not the same thing as a declaration that omits an owner.
@[!pub]
fn resourceMapFromToml(content: string) -> ResourceMap:
    table := parseTomlEntries(content)
    return <
        project: resourceTomlPathText(table, ["resource", "project"])
        user: resourceTomlPathText(table, ["resource", "user"])
        system: resourceTomlPathText(table, ["resource", "system"])
    >

fn resourceTomlPathText(table: [TomlEntry], path: [string]) -> string?:
    return match tomlFindPath(table, path):
        | none => none
        | found =>
            match found:
                | TomlValue::Text(<text: text>) => text
                | _ => none

// The base directory declared for an owner, or `none` when the declaration does not cover it.
//
// `External` never comes from the file: its base is the file-system root, because an external reference is already
// spelled from the root. Everything else must be declared, so an undeclared owner reports `none` and the caller can
// say which owner is unconfigured instead of silently reading from a wrong place.
@[!pub]
fn resourceBaseDirectory(map: &ResourceMap, owner: ResourceOwner) -> string?:
    return match owner:
        | ResourceOwner::Project => map.project
        | ResourceOwner::User => map.user
        | ResourceOwner::System => map.system
        | ResourceOwner::External => "/"

// The physical path a reference names: the owner's base directory joined with the logical path.
//
// A reference whose owner is still open has no physical path yet: search has to decide the owner first. Reporting none
// here keeps mapping from inventing an owner that the search has not chosen.
@[!pub]
fn physicalResourcePath(map: &ResourceMap, reference: &ResourceReference) -> string?:
    return match reference.owner:
        | none => none
        | owner =>
            match resourceBaseDirectory(map, owner):
                | none => none
                | base => joinResourcePath(base, reference.path)

// Join a base directory and a logical path with exactly one separator, whichever side already has one.
fn joinResourcePath(base: string, path: string) -> string:
    baseLength := strlen(base)
    if baseLength == 0:
        return path
    if textByteAt(base, baseLength - 1) == 47:
        return base + path
    return base + "/" + path

// The problem with a text used as a logical path, or `none` when it is valid.
//
// Validation is total and local: it never looks at the file system. `Absolute` and `EscapesRoot` are rejected because a
// logical path names a resource *inside* some owner's base directory; a path that starts at the root or climbs out of it
// names a location instead. The caller may ask for that directly, with an explicit physical path, but not through this
// layer.
@[!pub]
fn resourcePathProblem(text: string) -> ResourcePathProblem?:
    length := strlen(text)
    if length == 0:
        return ResourcePathProblem::Empty
    if textByteAt(text, 0) == 47:
        return ResourcePathProblem::Absolute
    start: int, mut = 0
    position: int, mut = 0
    while position <= length:
        atEnd := position == length
        if atEnd || textByteAt(text, position) == 47:
            segment := substr(text, start, position - start)
            problem := resourceSegmentProblem(segment)
            match problem:
                | none =>
                    start = position + 1
                | found =>
                    return found
        position += 1
    return none

// One segment's problem, or `none`. A segment is a name: empty is a malformed path, while `..` and `.` escape the base
// directory — a logical path has no components to be relative about.
fn resourceSegmentProblem(segment: string) -> ResourcePathProblem?:
    return match segment:
        | "" => ResourcePathProblem::EmptySegment
        | ".." => ResourcePathProblem::EscapesRoot
        | "." => ResourcePathProblem::EscapesRoot
        | _ => none
