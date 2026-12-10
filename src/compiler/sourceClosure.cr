// === sourceClosure.cr ===
// The source closure of one compilation and its identity.
//
// A SourceClosure is the boundary R3 gives the frontend: the roots the build was
// asked to compile, the resolved module entries, every source file that entered
// the closure (including implicitly loaded runtime/stdlib units), and the
// semantic-affecting options. It is an input fact; TargetProfile (target
// capabilities, ABI configuration, authorization) is a separate input and is not
// part of this identity.

type SourceClosureFile = <
    path: string
    text: string
    library: int
>

// One resolved import edge in the closure: the importing file, the import
// spelling, and the file it resolved to. Unresolved imports are diagnostics,
// not closure relations.
type SourceClosureRelation = <
    importer: string
    importName: string
    target: string
>

type SourceClosure = <
    roots: [string]
    // Resolved module entries, one canonical "module/path=file" text per unit.
    modules: [string]
    // Resolved import relationships, independent of filesystem traversal order.
    relations: [SourceClosureRelation]
    files: [SourceClosureFile]
    semanticOptions: [string]
>

type SourceClosureIdentityFile = <
    path: string
    digest: string
    library: int
>

type SourceClosureIdentity = <
    roots: [string]
    modules: [string]
    relations: [SourceClosureRelation]
    files: [SourceClosureIdentityFile]
    semanticOptions: [string]
>

fn sortedTexts(values: [string]) -> [string]:
    remaining: [string], mut = values
    sorted: [string], mut = []
    while sequenceCount(remaining) > 0:
        smallest: int, mut = 0
        index: int, mut = 1
        while index < sequenceCount(remaining):
            if strcmp(remaining[index], remaining[smallest]) < 0:
                smallest = index
            index += 1
        sorted = [...sorted, remaining[smallest]]
        kept: [string], mut = []
        position: int, mut = 0
        for value in remaining:
            if position != smallest:
                kept = [...kept, value]
            position += 1
        remaining = kept
    return sorted

fn sourceClosureRelationEquals(left: SourceClosureRelation, right: SourceClosureRelation) -> bool:
    return strcmp(left.importer, right.importer) == 0 && strcmp(left.importName, right.importName) == 0 && strcmp(left.target, right.target) == 0

fn sourceClosureRelationBefore(left: SourceClosureRelation, right: SourceClosureRelation) -> bool:
    if strcmp(left.importer, right.importer) != 0:
        return strcmp(left.importer, right.importer) < 0
    if strcmp(left.importName, right.importName) != 0:
        return strcmp(left.importName, right.importName) < 0
    if strcmp(left.target, right.target) != 0:
        return strcmp(left.target, right.target) < 0
    return false

fn sortedSourceClosureRelations(values: [SourceClosureRelation]) -> [SourceClosureRelation]:
    remaining: [SourceClosureRelation], mut = values
    sorted: [SourceClosureRelation], mut = []
    while sequenceCount(remaining) > 0:
        smallest: int, mut = 0
        index: int, mut = 1
        while index < sequenceCount(remaining):
            if sourceClosureRelationBefore(remaining[index], remaining[smallest]):
                smallest = index
            index += 1
        sorted = [...sorted, remaining[smallest]]
        kept: [SourceClosureRelation], mut = []
        position: int, mut = 0
        for relation in remaining:
            if position != smallest:
                kept = [...kept, relation]
            position += 1
        remaining = kept
    unique: [SourceClosureRelation], mut = []
    for relation in sorted:
        if sequenceCount(unique) == 0 || sourceClosureRelationEquals(unique[sequenceCount(unique) - 1], relation) == false:
            unique = [...unique, relation]
    return unique

fn sourceClosureOfFile(path: string, text: string, library: int) -> SourceClosureFile:
    return <path: path, text: text, library: library>

// Assemble the closure from the loaded source set. `modules` and
// `semanticOptions` are supplied by the loader in canonical form.
fn sourceClosureOf(source: &SourceManager, roots: [string], modules: [string], semanticOptions: [string], relations: [SourceClosureRelation]) -> SourceClosure:
    files: [SourceClosureFile], mut = []
    for managed in source.files:
        files = [...files, <path: managed.path, text: managed.text, library: managed.library>]
    return <
        roots: sortedTexts(roots)
        modules: sortedTexts(modules)
        relations: sortedSourceClosureRelations(relations)
        files: files
        semanticOptions: sortedTexts(semanticOptions)
    >

// A deterministic content digest. Two independent polynomial passes over the
// bytes plus the byte length make accidental collisions and truncation
// distinguishable; the digest is identity metadata, not a cryptographic
// certificate.
fn contentDigestPass(text: string, base: int, seed: int) -> int:
    modulus := 2305843009213693951
    hash: int, mut = seed % modulus
    index: int, mut = 0
    length := strlen(text)
    while index < length:
        hash = (hash * base + byteLoad(text, index)) % modulus
        index += 1
    return hash

fn contentDigest(text: string) -> string:
    first := contentDigestPass(text, 131, 1469598103)
    second := contentDigestPass(text, 1000003, 1099511628)
    return intStr(first) + "-" + intStr(second) + "-" + intStr(strlen(text))

fn identityFileBefore(left: SourceClosureIdentityFile, right: SourceClosureIdentityFile) -> bool:
    if strcmp(left.path, right.path) != 0:
        return strcmp(left.path, right.path) < 0
    return left.library < right.library

fn sortedIdentityFiles(files: [SourceClosureIdentityFile]) -> [SourceClosureIdentityFile]:
    remaining: [SourceClosureIdentityFile], mut = files
    sorted: [SourceClosureIdentityFile], mut = []
    while sequenceCount(remaining) > 0:
        smallest: int, mut = 0
        index: int, mut = 1
        while index < sequenceCount(remaining):
            if identityFileBefore(remaining[index], remaining[smallest]):
                smallest = index
            index += 1
        sorted = [...sorted, remaining[smallest]]
        kept: [SourceClosureIdentityFile], mut = []
        position: int, mut = 0
        for value in remaining:
            if position != smallest:
                kept = [...kept, value]
            position += 1
        remaining = kept
    return sorted

fn sourceClosureIdentity(closure: SourceClosure) -> SourceClosureIdentity:
    files: [SourceClosureIdentityFile], mut = []
    for file in closure.files:
        files = [...files, <path: file.path, digest: contentDigest(file.text), library: file.library>]
    return <
        roots: sortedTexts(closure.roots)
        modules: sortedTexts(closure.modules)
        relations: sortedSourceClosureRelations(closure.relations)
        files: sortedIdentityFiles(files)
        semanticOptions: sortedTexts(closure.semanticOptions)
    >

// Canonical, length-prefixed text for a SourceClosureIdentity. Lengths make the
// encoding injective (no delimiter can be confused with content), and a digest of
// this text is the compact cache key an incremental driver can persist.
fn appendIdentityText(out: string, value: string) -> string:
    return out + intStr(strlen(value)) + ":" + value

fn identityTextList(out: string, values: [string]) -> string:
    text: string, mut = out
    text = text + intStr(sequenceCount(values)) + ":"
    for value in values:
        text = appendIdentityText(text, value)
    return text

fn sourceClosureIdentityText(identity: SourceClosureIdentity) -> string:
    text: string, mut = "SCI2|"
    text = identityTextList(text, identity.roots)
    text = identityTextList(text, identity.modules)
    text = text + intStr(sequenceCount(identity.relations)) + ":"
    for relation in identity.relations:
        text = appendIdentityText(text, relation.importer)
        text = appendIdentityText(text, relation.importName)
        text = appendIdentityText(text, relation.target)
    text = text + intStr(sequenceCount(identity.files)) + ":"
    for file in identity.files:
        text = appendIdentityText(text, file.path)
        text = appendIdentityText(text, file.digest)
        text = text + intStr(file.library) + ";"
    text = identityTextList(text, identity.semanticOptions)
    return text

fn sourceClosureIdentityKey(identity: SourceClosureIdentity) -> string:
    return contentDigest(sourceClosureIdentityText(identity))

fn textListsEqual(left: [string], right: [string]) -> bool:
    if sequenceCount(left) != sequenceCount(right):
        return false
    index: int, mut = 0
    while index < sequenceCount(left):
        if strcmp(left[index], right[index]) != 0:
            return false
        index += 1
    return true

fn identityFilesEqual(left: [SourceClosureIdentityFile], right: [SourceClosureIdentityFile]) -> bool:
    if sequenceCount(left) != sequenceCount(right):
        return false
    index: int, mut = 0
    while index < sequenceCount(left):
        leftFile := left[index]
        rightFile := right[index]
        if strcmp(leftFile.path, rightFile.path) != 0 || strcmp(leftFile.digest, rightFile.digest) != 0 || leftFile.library != rightFile.library:
            return false
        index += 1
    return true

fn relationListsEqual(left: [SourceClosureRelation], right: [SourceClosureRelation]) -> bool:
    if sequenceCount(left) != sequenceCount(right):
        return false
    index: int, mut = 0
    while index < sequenceCount(left):
        if sourceClosureRelationEquals(left[index], right[index]) == false:
            return false
        index += 1
    return true

fn sourceClosureIdentityEquals(left: SourceClosureIdentity, right: SourceClosureIdentity) -> bool:
    if textListsEqual(left.roots, right.roots) == false:
        return false
    if textListsEqual(left.modules, right.modules) == false:
        return false
    if relationListsEqual(left.relations, right.relations) == false:
        return false
    if textListsEqual(left.semanticOptions, right.semanticOptions) == false:
        return false
    return identityFilesEqual(left.files, right.files)

// ── selftest ──

fn runSourceClosureSelftest() -> ExitStatus:
    failures := sourceClosureSelftestFailures()
    if sequenceCount(failures) == 0:
        writeOut("source closure: ok\n")
        return ExitStatus::Success
    for failure in failures:
        writeErr("source closure: " + failure + "\n")
    return ExitStatus::Failure

fn sourceClosureSelftestFailures() -> [string]:
    failures: [string], mut = []
    one := <path: "b.cr", text: "bbb", library: 0>
    two := <path: "a.cr", text: "aaa", library: 0>
    first: SourceManager = <files: [one, two], main: none, prelude: none>
    second: SourceManager = <files: [two, one], main: none, prelude: none>
    relations: [SourceClosureRelation] = [
        <importer: "z.cr", importName: "n", target: "b.cr">,
        <importer: "z.cr", importName: "m", target: "a.cr">
    ]
    closure := sourceClosureOf(&first, ["z.cr", "a.cr"], ["m=a.cr", "n=b.cr"], [], relations)
    identity := sourceClosureIdentity(closure)
    if sequenceCount(identity.files) != 2:
        failures = [...failures, "file count"]
    if identity.files[0].path != "a.cr":
        failures = [...failures, "files not ordered by path"]
    if identity.roots[0] != "a.cr":
        failures = [...failures, "roots not ordered"]
    if sequenceCount(identity.relations) != 2 || identity.relations[0].importName != "m":
        failures = [...failures, "import relations not ordered"]
    if strlen(identity.files[0].digest) == 0:
        failures = [...failures, "empty content digest"]
    reversedRelations: [SourceClosureRelation] = [
        <importer: "z.cr", importName: "m", target: "a.cr">,
        <importer: "z.cr", importName: "n", target: "b.cr">
    ]
    reversedClosure := sourceClosureOf(&second, ["a.cr", "z.cr"], ["n=b.cr", "m=a.cr"], [], reversedRelations)
    reversedIdentity := sourceClosureIdentity(reversedClosure)
    if reversedIdentity.files[0].digest != identity.files[0].digest:
        failures = [...failures, "identity depends on file registration order"]
    if sourceClosureIdentityText(reversedIdentity) != sourceClosureIdentityText(identity):
        failures = [...failures, "identity text depends on file registration order"]
    if sourceClosureIdentityKey(reversedIdentity) != sourceClosureIdentityKey(identity):
        failures = [...failures, "identity key depends on file registration order"]
    if sourceClosureIdentityEquals(reversedIdentity, identity) == false:
        failures = [...failures, "equal identities not recognized"]
    changedClosure := sourceClosureOf(&first, ["a.cr", "z.cr"], ["m=a.cr", "n=b.cr"], [], relations)
    changedFiles: [SourceClosureFile], mut = []
    for file in changedClosure.files:
        if file.path == "a.cr":
            changedFiles = [...changedFiles, <path: file.path, text: "aab", library: file.library>]
        else:
            changedFiles = [...changedFiles, file]
    changedClosure = changedClosure... { files: changedFiles }
    changedIdentity := sourceClosureIdentity(changedClosure)
    if changedIdentity.files[0].digest == identity.files[0].digest:
        failures = [...failures, "content change did not change the digest"]
    if sourceClosureIdentityText(changedIdentity) == sourceClosureIdentityText(identity):
        failures = [...failures, "content change did not change the identity text"]
    if sourceClosureIdentityKey(changedIdentity) == sourceClosureIdentityKey(identity):
        failures = [...failures, "content change did not change the identity key"]
    if sourceClosureIdentityEquals(changedIdentity, identity):
        failures = [...failures, "different identities compared equal"]
    changedRelations: [SourceClosureRelation] = [
        <importer: "z.cr", importName: "m", target: "b.cr">,
        <importer: "z.cr", importName: "n", target: "b.cr">
    ]
    relationClosure := sourceClosureOf(&first, ["a.cr", "z.cr"], ["m=a.cr", "n=b.cr"], [], changedRelations)
    relationIdentity := sourceClosureIdentity(relationClosure)
    if sourceClosureIdentityKey(relationIdentity) == sourceClosureIdentityKey(identity):
        failures = [...failures, "import relation change did not change the identity"]
    return failures
