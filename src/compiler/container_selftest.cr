// A record that carries a sequence, itself stored in a sequence. This shape is used
// throughout the compiler (units carry their declarations, tables carry their rows),
// so its behaviour is pinned here rather than discovered by a crash later: each case
// that reads back wrongly has its own exit code.
type ContainerRow = <
    name: string
    values: [int]
>

fn runContainerSelftest() -> ExitStatus:
    failures := containerSelftestFailures()
    if sequenceCount(failures) == 0:
        writeOut("containers: ok\n")
        return ExitStatus::Success
    for failure in failures:
        writeErr("containers: " + failure + "\n")
    return ExitStatus::Failure

fn containerSelftestFailures() -> [string]:
    failures: [string], mut = []
    // 1. Append two rows, read them back by index.
    rows: [ContainerRow], mut = []
    rows = [...rows, <name: "a", values: [1, 2]>]
    rows = [...rows, <name: "b", values: [3]>]
    if sequenceCount(rows) != 2:
        failures = [...failures, "append: count"]
    first := rows[0]
    if sequenceCount(first.values) != 2:
        failures = [...failures, "index: nested count"]
    second := rows[1]
    if sequenceCount(second.values) != 1:
        failures = [...failures, "index: second nested count"]
    // 2. Iterate the rows and read each row's sequence.
    total: int, mut = 0
    for row in rows:
        total = total + sequenceCount(row.values)
    if total != 3:
        failures = [...failures, "iterate: nested total"]
    // 3. The same shape one level deeper: a sequence of sequences.
    matrix: [[int]], mut = []
    matrix = [...matrix, [1, 2]]
    matrix = [...matrix, [3]]
    if sequenceCount(matrix) != 2:
        failures = [...failures, "matrix: count"]
    if sequenceCount(matrix[0]) != 2:
        failures = [...failures, "matrix: inner count"]
    // 4. An optional field that is `none`, stored in a record in a sequence. The
    //    parser's import declarations carry `project: int?` and `alias: int?`, and a
    //    `none` that reads back as a value would corrupt every absent field.
    opts: [OptionalRow], mut = []
    opts = [...opts, <label: "absent", alias: none>]
    opts = [...opts, <label: "present", alias: 7>]
    if sequenceCount(opts) != 2:
        failures = [...failures, "optional row: count"]
    absent := opts[0]
    match absent.alias:
        | none => next
        | found => failures = [...failures, "optional row: none read as a value"]
    present := opts[1]
    match present.alias:
        | none => failures = [...failures, "optional row: 7 read as none"]
        | found =>
            if found != 7:
                failures = [...failures, "optional row: value changed"]
    // 4b. The same, but the value comes from a mutable optional local, which is how
    //     the parser builds an import's absent `project`/`alias`.
    aliasValue: int?, mut = none
    viaLocal: [OptionalRow], mut = []
    viaLocal = [...viaLocal, <label: "local", alias: aliasValue>]
    localRow := viaLocal[0]
    match localRow.alias:
        | none => next
        | found => failures = [...failures, "optional local: none read as a value"]
    // 4c. The parser's actual shape: an enum variant whose payload carries absent
    //     optionals, stored in a sequence of that enum.
    nodes: [TestNode], mut = []
    nodes = [...nodes, TestNode::Item(<span: 0, project: none, path: [1, 2], alias: none>)]
    node := nodes[0]
    match node:
        | TestNode::Item(<span: span, project: project, path: path, alias: alias>) =>
            if sequenceCount(path) != 2:
                failures = [...failures, "enum payload: path count"]
            match project:
                | none => next
                | found => failures = [...failures, "enum payload: project none read as a value"]
            match alias:
                | none => next
                | found => failures = [...failures, "enum payload: alias none read as a value"]
    // 4d. An optional passed as a function argument. Reading the field directly and
    //     reading it through a parameter are different paths, and every pass that
    //     hands an optional to a helper uses the second one.
    viaArgument: [OptionalRow], mut = []
    viaArgument = [...viaArgument, <label: "arg", alias: none>]
    if optionalHoldsNone(viaArgument[0].alias) == false:
        failures = [...failures, "optional argument: none lost at the call"]
    if optionalHoldsValue(viaArgument[0].alias, 0) != false:
        failures = [...failures, "optional argument: none read as a value"]
    // 4e. The parser's exact construction: a variant payload whose optional fields
    //     come from mutable optional locals.
    projectLocal: int?, mut = none
    aliasLocal: int?, mut = none
    fromLocals: [TestNode], mut = []
    fromLocals = [...fromLocals, AstNodeLike::Item(< span: 0, project: projectLocal, path: [1], alias: aliasLocal >)]
    localNode := fromLocals[0]
    match localNode:
        | AstNodeLike::Item(<span: span, project: project, path: path, alias: alias>) =>
            match optionalHoldsNone(project):
                | true => next
                | false => failures = [...failures, "locals into variant: project none read as a value"]
            match optionalHoldsNone(alias):
                | true => next
                | false => failures = [...failures, "locals into variant: alias none read as a value"]
    // 5. A record nested inside a record, inside a sequence.
    nested: [ContainerOuter], mut = []
    nested = [...nested, <inner: <name: "c", values: [1, 2, 3]>, weight: 1>]
    if sequenceCount(nested) != 1:
        failures = [...failures, "nested record: count"]
    outer := nested[0]
    if sequenceCount(outer.inner.values) != 3:
        failures = [...failures, "nested record: inner count"]
    return failures

enum AstNodeLike:
    | Item(< span: int, project: int?, path: [int], alias: int? >)

enum TestNode:
    | Item(<span: int, project: int?, path: [int], alias: int?>)

fn optionalHoldsNone(value: int?) -> bool:
    return match value:
        | none => true
        | found => false

fn optionalHoldsValue(value: int?, expected: int) -> bool:
    return match value:
        | none => false
        | found => found == expected

type OptionalRow = <
    label: string
    alias: int?
>

type ContainerOuter = <
    inner: ContainerRow
    weight: int
>
