// === analysis_dataflow.cr ===
// Monotone node-state worklist. The state payload is deliberately untyped
// through the `any` placeholder so that this driver can be shared by analyses
// with different lattices; the analysis supplies transfer, successor and merge
// callbacks.

type AnalysisMergeCallbacks = <
    merge: fn(., .) -> .
    equal: fn(., .) -> bool
>

type AnalysisPathFrame = <
    path: AnalysisPathPredicate
    value: .
>

type AnalysisNodeState = <
    paths: [AnalysisPathFrame]
>

type AnalysisNodeUpdate = <
    paths: [AnalysisPathFrame]
    changed: bool
>

type AnalysisWorklist = <
    pending: [int]
    count: int
    queued: MutableIntMap
>

type AnalysisSolverCallbacks = <
    transfer: fn(int, ., .) -> .
    successors: fn(int, .) -> [AnalysisEdge]
    widenPath: fn(int, .) -> bool
    merge: fn(., .) -> .
    equal: fn(., .) -> bool
>

fn analysisWorklistNew() -> AnalysisWorklist:
    worklist: AnalysisWorklist = <pending: [], count: 0, queued: mutableIntMap()>
    return worklist

fn analysisWorklistPush(worklist: &mut AnalysisWorklist, node: int):
    if mutableIntMapHas(&worklist.queued, node):
        return
    mutableIntMapPut(&mut worklist.queued, node, 1)
    if worklist.count < sequenceCount(worklist.pending):
        worklist.pending[worklist.count] = node
    else:
        worklist.pending = [...worklist.pending, node]
    worklist.count += 1

fn analysisWorklistPop(worklist: &mut AnalysisWorklist) -> int?:
    if worklist.count <= 0:
        return none
    worklist.count -= 1
    node := worklist.pending[worklist.count]
    mutableIntMapRemove(&mut worklist.queued, node)
    return node

fn analysisWorklistEmpty(worklist: &AnalysisWorklist) -> bool:
    return worklist.count <= 0

fn analysisEmptyNodeStates(count: int) -> [AnalysisNodeState]:
    states: [AnalysisNodeState], mut = []
    for index in 0..count:
        states = [...states, <paths: []>]
    return states

fn analysisFramesAllEqual(frames: [AnalysisPathFrame], callbacks: AnalysisMergeCallbacks) -> bool:
    if sequenceCount(frames) <= 1:
        return true
    first := frames[0]
    for index in 1..sequenceCount(frames):
        if callbacks.equal(first.value, frames[index].value) == false:
            return false
    return true

fn analysisAddPathFrame(states: [AnalysisNodeState], nodeBase: int, node: int, path: AnalysisPathPredicate, value: ., callbacks: AnalysisMergeCallbacks) -> AnalysisNodeUpdate:
    localNode := node - nodeBase
    if localNode < 0 || localNode >= sequenceCount(states):
        return <paths: [], changed: false>
    nodeState := states[localNode]
    frameCount := sequenceCount(nodeState.paths)
    // An unknown path is the top of the path lattice: it represents every
    // condition, so retaining specific paths beside it can only duplicate work.
    hasUnknown := path.unknown
    for frame in nodeState.paths:
        if frame.path.unknown:
            hasUnknown = true
    if hasUnknown:
        merged: ., mut = value
        for frame in nodeState.paths:
            merged = callbacks.merge(merged, frame.value)
        if frameCount == 1 && nodeState.paths[0].path.unknown && callbacks.equal(merged, nodeState.paths[0].value):
            return <paths: nodeState.paths, changed: false>
        return <paths: [<path: analysisPathUnknown(), value: merged>], changed: true>
    for index in 0..frameCount:
        frame := nodeState.paths[index]
        if analysisPathEquals(frame.path, path):
            newFrame: AnalysisPathFrame = <path: path, value: callbacks.merge(frame.value, value)>
            same := callbacks.equal(newFrame.value, frame.value)
            if same:
                return <paths: [], changed: false>
            newPaths := replaceItem(nodeState.paths, index, newFrame)
            if analysisFramesAllEqual(newPaths, callbacks):
                return <paths: [<path: analysisPathUnknown(), value: newFrame.value>], changed: true>
            return <paths: newPaths, changed: true>
    newFrame: AnalysisPathFrame = <path: path, value: value>
    newPaths := [...nodeState.paths, newFrame]
    if sequenceCount(newPaths) > 1 && analysisFramesAllEqual(newPaths, callbacks):
        return <paths: [<path: analysisPathUnknown(), value: newFrame.value>], changed: true>
    return <paths: newPaths, changed: true>

fn analysisSolveNodeStates(states: [AnalysisNodeState], starts: [int], nodeBase: int, initialValue: ., callbacks: AnalysisSolverCallbacks, context: .) -> [AnalysisNodeState]:
    result: [AnalysisNodeState], mut = states
    worklist: AnalysisWorklist, mut = analysisWorklistNew()
    mergeCallbacks: AnalysisMergeCallbacks = <merge: callbacks.merge, equal: callbacks.equal>
    initialPath := analysisPathEmpty()
    for start in starts:
        update := analysisAddPathFrame(result, nodeBase, start, initialPath, initialValue, mergeCallbacks)
        if update.changed:
            result[start - nodeBase] = <paths: update.paths>
            analysisWorklistPush(&mut worklist, start)
    while true:
        node := analysisWorklistPop(&mut worklist)
        match node:
            | none => return result
            | found =>
                localFound := found - nodeBase
                if localFound < 0 || localFound >= sequenceCount(result):
                    next
                pathFrames := result[localFound].paths
                for frame in pathFrames:
                    edges: [AnalysisEdge] = callbacks.successors(found, context)
                    for edge in edges:
                        nextPath := analysisPathExtend(frame.path, edge.condition)
                        if callbacks.widenPath(edge.target, context):
                            nextPath = analysisPathUnknown()
                        update := analysisAddPathFrame(result, nodeBase, edge.target, nextPath, callbacks.transfer(found, frame.value, context), mergeCallbacks)
                        if update.changed:
                            result[edge.target - nodeBase] = <paths: update.paths>
                            analysisWorklistPush(&mut worklist, edge.target)
    return result
