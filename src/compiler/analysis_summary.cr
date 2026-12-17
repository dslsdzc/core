// === analysis_summary.cr ===
// Call-graph and parameter plumbing shared by summary-based analyses.

fn analysisParameterPosition(state: &CompilerState, functionIndex: int, variable: int) -> int?:
    if functionIndex < 0 || functionIndex >= sequenceCount(state.hdfg.functionParameters):
        return none
    position: int, mut = 0
    for binding in state.hdfg.functionParameters[functionIndex]:
        if binding.variable == variable:
            return position
        position += 1
    return none

// A summary fixed point asks for the callers of a function after every summary
// change. Scanning every HDFG call site for each such query is quadratic; build
// the reverse call relation once and walk only the callers of that function.
type AnalysisCallerIndex = <
    headByCallee: MutableIntMap
    callers: [int]
    nextCaller: [int]
    callFunctions: [int]
>

fn analysisCallerIndexBuild(cache: &mut PointerAnalysisCache, state: &CompilerState) -> AnalysisCallerIndex:
    head: MutableIntMap, mut = mutableIntMap()
    callers: [int], mut = []
    nextCaller: [int], mut = []
    callFunctions: [int], mut = []
    functionCount := sequenceCount(state.hdfg.dataflowFunctionStarts)
    for callerFunction in 0..functionCount:
        start := analysisFunctionStart(state, callerFunction)
        count := analysisFunctionCount(state, callerFunction)
        seen: MutableIntMap, mut = mutableIntMap()
        uniqueCallees: [int], mut = []
        for position in start..start + count:
            if position < 0 || position >= sequenceCount(state.hdfg.nodes):
                break
            if state.hdfg.nodes[position].operation != IROp::Call:
                next
            for callee in propertyCallCalleeFunctionsOf(cache, state, position):
                if callee < 0 || callee >= functionCount || mutableIntMapHas(&seen, callee):
                    next
                mutableIntMapPut(&mut seen, callee, 1)
                uniqueCallees = [...uniqueCallees, callee]
        if sequenceCount(uniqueCallees) > 0:
            callFunctions = [...callFunctions, callerFunction]
        for callee in uniqueCallees:
            previousHead := match mutableIntMapGet(&head, callee):
                | none => -1
                | found => found
            entry := sequenceCount(callers)
            callers = [...callers, callerFunction]
            nextCaller = [...nextCaller, previousHead]
            mutableIntMapPut(&mut head, callee, entry)
    return <headByCallee: head, callers: callers, nextCaller: nextCaller, callFunctions: callFunctions>

fn analysisCallerIndexCallersOf(index: &AnalysisCallerIndex, targetFunction: int) -> [int]:
    callers: [int], mut = []
    entry := match mutableIntMapGet(&index.headByCallee, targetFunction):
        | none => -1
        | found => found
    while entry >= 0:
        callers = [...callers, index.callers[entry]]
        entry = index.nextCaller[entry]
    return callers
