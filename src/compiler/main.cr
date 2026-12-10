// === main.cr ===
// The compiler's command-line entry point.
//
// The previous entry point orchestrated the old pipeline: a token scan for imports, project discovery, the legacy IR, and
// a dozen commands that all shared that machinery. This one starts from the new frontend and does one thing first —
// `check` — so the pipeline has a caller and the remaining commands can return one at a time, each wired to the stage it
// actually needs.
//
// File access goes through the platform stdlib (`storage`), not through a private read path: the compiler is an ordinary
// program, and its file operations should be subject to the same contracts as anyone else's.

import @std cli
import @std fmt
import @std text
import @os os_result
import @os os_storage
import @platform storage
import ccr_emit
import ccr_selfcheck
import hdfg
import lower
import ccr_unit
import ccr_write
import effect_map
import source_map
import pipeline
import project_graph

fn compiler_main() -> int:
    cli_init("corec", "the Core compiler")
    cli_cmd("check", "parse and resolve a file, report diagnostics")
    cli_cmd("ccr", "serialize the file's unit, verify it reads back, and write it next to the source")
    cli_cmd("cir", "lower the file to its dataflow graph and dump it as text")
    cli_cmd("effects", "write the file's effect rows beside it as an effects side file")
    cli_cmd("sources", "write the file's node source positions beside it as a source-map side file")
    cli_cmd("selftest-diagnostics", "verify the diagnostic code registry")
    cli_cmd("selftest-containers", "verify records and sequences that contain sequences")
    cli_cmd("selftest-facts", "verify the fact dependency scheduler")
    cli_cmd("selftest-closure", "verify the source closure identity")
    cli_cmd("selftest-completeness", "verify stage completeness barriers")
    cli_flag_bool("fatal-warnings", "", "treat warnings as errors")
    cli_flag("output", "o", "output path for the .cir artifact")
    cli_flag_bool("dump-classification", "", "dump V6 M1 graph classification after the cir text")
    if cli_parse() != 0:
        return ExitStatus::Failure
    status := match cli_cmd_name():
        | "check" => runCheck()
        | "ccr" => runCcr()
        | "cir" => runCir()
        | "effects" => runEffects()
        | "sources" => runSources()
        | "selftest-diagnostics" => runDiagnosticSelftest()
        | "selftest-containers" => runContainerSelftest()
        | "selftest-facts" => runFactSchedulerSelftest()
        | "selftest-closure" => runSourceClosureSelftest()
        | "selftest-completeness" => runCompletenessSelftest()
        | _ => usage()
    return exitCode(status)

fn exitCode(status: ExitStatus) -> int:
    return match status:
        | ExitStatus::Success => 0
        | ExitStatus::Failure => 1

fn runCompletenessSelftest() -> ExitStatus:
    state: CompilerState, mut = emptyCompilerState()
    name := internString(&mut state, "main")
    text := "mod selftest::closure\n\nfn add(a: int, b: int) -> int:\n    return a + b\n\nfn main() -> int:\n    x := 1\n    return add(x, 2)\n"
    build: ProjectBuild, mut = buildProject(state, name, [<path: "selftest_completeness.cr", text: text>], [])
    failures: [string], mut = []
    if build.unitConverged == false:
        failures = [...failures, "coupled TypeGraphUnit did not converge"]
    if build.unitIterations != 1:
        failures = [...failures, "coupled TypeGraphUnit did not complete its acyclic pass"]
    unitEvidenceFound := false
    for task in build.scheduler.tasks:
        if task.spec.name == "TypeGraphUnit":
            unitEvidenceFound = true
            if task.converged == false || task.iterations != 1:
                failures = [...failures, "scheduler did not retain coupled-unit convergence evidence"]
    if unitEvidenceFound == false:
        failures = [...failures, "TypeGraphUnit task missing from scheduler"]
    if build.completeness.hdfgComplete == false:
        failures = [...failures, "HDFGComplete not produced"]
    if build.completeness.graphDerivationComplete == false:
        failures = [...failures, "GraphDerivationComplete not produced"]
    if build.completeness.propertyAnalysisComplete == false:
        failures = [...failures, "PropertyAnalysisComplete not produced"]
    if build.completeness.existenceSettled == false:
        failures = [...failures, "ExistenceSettled not produced"]
    if build.completeness.mappingComplete == false:
        failures = [...failures, "MappingComplete not produced"]
    if build.mappingReceipt.verified == false:
        failures = [...failures, "MappingVerification not verified"]
    if sequenceCount(build.mapping.nodes) != sequenceCount(build.state.hdfg.subgraphs):
        failures = [...failures, "MappingPlan region coverage mismatch"]
    if schedulerFact(build.scheduler, fsKey(FactFamily::Mapping, ScopeKind::Closure, 0)) == none:
        failures = [...failures, "MappingPlan fact missing"]
    if schedulerFact(build.scheduler, fsKey(FactFamily::Receipt, ScopeKind::Closure, 0)) == none:
        failures = [...failures, "MappingReceipt fact missing"]
    mappingEntry := schedulerFact(build.scheduler, fsKey(FactFamily::Mapping, ScopeKind::Closure, 0))
    match mappingEntry:
        | none => failures = [...failures, "MappingPlan fact missing"]
        | entry =>
            if entry.valueKey != mappingPlanValueKey(build.mapping):
                failures = [...failures, "MappingPlan value key mismatch"]
            match entry.value:
                | FactValue::MappingValue(<plan: typedPlan>) =>
                    if mappingPlanValueKey(typedPlan) != mappingPlanValueKey(build.mapping):
                        failures = [...failures, "MappingPlan typed value mismatch"]
                | _ => failures = [...failures, "MappingPlan fact did not carry its typed value"]
    namedIndex: int, mut = 1
    while namedIndex <= 5:
        found := schedulerFact(build.scheduler, fsKey(FactFamily::Complete, ScopeKind::Named, namedIndex))
        match found:
            | none => failures = [...failures, "completeness fact missing"]
            | entry =>
                if entry.valueKey != "complete:true":
                    failures = [...failures, "completeness fact value key mismatch"]
        namedIndex += 1
    if sequenceCount(build.closureIdentity.files) == 0:
        failures = [...failures, "no source closure identity"]
    if build.targetProfile.name != "x86_64-linux":
        failures = [...failures, "default target profile missing"]
    targetEntry := schedulerFact(build.scheduler, fsKey(FactFamily::Target, ScopeKind::Closure, 0))
    match targetEntry:
        | none => failures = [...failures, "TargetProfile fact missing"]
        | entry =>
            if entry.valueKey != targetProfileKey(build.targetProfile):
                failures = [...failures, "TargetProfile value key mismatch"]
    syntaxEntry := schedulerFact(build.scheduler, fsKey(FactFamily::Syntax, ScopeKind::Closure, 0))
    match syntaxEntry:
        | none => failures = [...failures, "SyntaxFacts fact missing"]
        | entry =>
            if entry.valueKey != syntaxFactsValueKey(build.syntax):
                failures = [...failures, "SyntaxFacts value key mismatch"]
    typePreEntry := schedulerFact(build.scheduler, fsKey(FactFamily::Type, ScopeKind::Closure, 0))
    match typePreEntry:
        | none => failures = [...failures, "PreGraph TypeFacts fact missing"]
        | entry =>
            if entry.valueKey != preGraphTypeFactsValueKey(build.state.types.preGraph):
                failures = [...failures, "PreGraph TypeFacts value key mismatch"]
    bindingEntry := schedulerFact(build.scheduler, fsKey(FactFamily::Binding, ScopeKind::Closure, 0))
    match bindingEntry:
        | none => failures = [...failures, "BindingFacts fact missing"]
        | entry =>
            if entry.valueKey != bindingFactsValueKey(&build.state.bindings):
                failures = [...failures, "BindingFacts value key mismatch"]
    receiptEntry := schedulerFact(build.scheduler, fsKey(FactFamily::Receipt, ScopeKind::Closure, 0))
    match receiptEntry:
        | none => failures = [...failures, "MappingReceipt fact missing"]
        | entry =>
            if entry.valueKey != mappingReceiptValueKey(build.mappingReceipt):
                failures = [...failures, "MappingReceipt value key mismatch"]
    graphEntry := schedulerFact(build.scheduler, fsKey(FactFamily::Graph, ScopeKind::Closure, 0))
    match graphEntry:
        | none => failures = [...failures, "GraphFacts fact missing"]
        | entry =>
            if entry.valueKey != graphFactsValueKey(build.graph):
                failures = [...failures, "GraphFacts value key mismatch"]
    existenceEntry := schedulerFact(build.scheduler, fsKey(FactFamily::Existence, ScopeKind::Closure, 0))
    match existenceEntry:
        | none => failures = [...failures, "ExistenceLattice fact missing"]
        | entry =>
            if entry.valueKey != existenceLatticeValueKey(build.existence):
                failures = [...failures, "ExistenceLattice value key mismatch"]
    propertyEntry := schedulerFact(build.scheduler, fsKey(FactFamily::Property, ScopeKind::Closure, 0))
    match propertyEntry:
        | none => failures = [...failures, "PropertyFacts fact missing"]
        | entry =>
            if entry.valueKey != propertyFactsValueKey(build.property):
                failures = [...failures, "PropertyFacts value key mismatch"]
    if sequenceCount(build.property.solutionSpaces) != sequenceCount(build.state.hdfg.subgraphs):
        failures = [...failures, "SolutionSpace category did not cover every HDFG region"]
    if sequenceCount(build.property.solutionSpaces) == 0:
        failures = [...failures, "PropertyFacts produced no SolutionSpace records"]
    else:
        firstSpace := build.property.solutionSpaces[0]
        if strcmp(firstSpace.sourceFingerprint, hdfgValueKey(build.state.hdfg)) != 0:
            failures = [...failures, "SolutionSpace source fingerprint mismatch"]
        if firstSpace.satisfaction != PropertySatisfaction::Unknown:
            failures = [...failures, "SolutionSpace claimed satisfaction without a solver"]
        for space in build.property.solutionSpaces:
            if space.unknownValueCount < 0:
                failures = [...failures, "SolutionSpace has a negative value count"]
            if space.constraints < 0:
                failures = [...failures, "SolutionSpace has a negative constraint count"]
            profileFound := false
            for profile in build.graph.regionProfiles:
                if profile.region == space.region:
                    profileFound = true
                    if space.constraints != profile.dataEdges + profile.stateEdges + profile.controlEdges:
                        failures = [...failures, "SolutionSpace constraint count does not match its region profile"]
            if profileFound == false:
                failures = [...failures, "SolutionSpace has no matching region profile"]
        if firstSpace.unknownValueCount == 0:
            failures = [...failures, "SolutionSpace did not count values in its region"]
    if sequenceCount(build.graph.regionProfiles) != sequenceCount(build.state.hdfg.subgraphs):
        failures = [...failures, "graph classification did not cover every HDFG region"]
    if sequenceCount(build.graph.regionProfiles) == 0:
        failures = [...failures, "graph classification produced no region profiles"]
    simpleProfilesOk := true
    for profile in build.graph.regionProfiles:
        if profile.nodeStart < 0 || profile.nodeEnd < profile.nodeStart || profile.nodeEnd > sequenceCount(build.state.hdfg.nodes):
            simpleProfilesOk = false
        if profile.dependency != DependencyStructure::Dag:
            simpleProfilesOk = false
        if profile.loopSemantics != LoopSemantics::NotApplicable:
            simpleProfilesOk = false
        if profile.knowledge != ProfileKnowledge::Full:
            simpleProfilesOk = false
    if simpleProfilesOk == false:
        failures = [...failures, "simple DAG graph classification is not a complete DAG profile"]
    functionCount := sequenceCount(build.state.types.preGraph.functions)
    if sequenceCount(build.property.determinism) != functionCount:
        failures = [...failures, "determinism facts did not cover every function"]
    deterministicFunctions := 0
    for fact in build.property.determinism:
        if fact.status == PropertyDeterminism::Deterministic:
            deterministicFunctions += 1
        if fact.status == PropertyDeterminism::Nondeterministic:
            failures = [...failures, "simple deterministic source was marked nondeterministic"]
    if deterministicFunctions == 0:
        failures = [...failures, "determinism rule did not prove a leaf function deterministic"]
    if sequenceCount(build.property.resources) != functionCount:
        failures = [...failures, "resource facts did not cover every function"]
    boundedResourceFunctions := 0
    for resource in build.property.resources:
        if resource.nodeCount < 0 || resource.nodeCount > sequenceCount(build.state.hdfg.nodes):
            failures = [...failures, "resource fact has an invalid node count"]
        if resource.regionCount < 0:
            failures = [...failures, "resource fact has an invalid region count"]
        if resource.bound == PropertyResourceBound::Bounded:
            boundedResourceFunctions += 1
        if resource.bound == PropertyResourceBound::Unbounded:
            failures = [...failures, "resource rule claimed unbounded without a proof"]
    if boundedResourceFunctions == 0:
        failures = [...failures, "resource rule did not prove a finite acyclic leaf"]
    pointerState: CompilerState, mut = emptyCompilerState()
    pointerName := internString(&mut pointerState, "main")
    pointerText := "fn choose(c: bool, x: int, y: int) -> int:\n    p := if c:\n        &x\n    else:\n        &y\n    q := &x\n    r := &y\n    return 0\nfn refs(x: int, y: int) -> int:\n    p := &x\n    q := &x\n    r := &y\n    a: mut = 1\n    b: mut = 2\n    lp := &a\n    lq := &a\n    lr := &b\n    return 0\nfn f(p: &int) -> int:\n    return 0\nfn main() -> int:\n    x: mut = 1\n    return f(&x)\n"
    pointerBuild := buildProject(pointerState, pointerName, [<path: "selftest_pointer_property.cr", text: pointerText>], [])
    pointerFactFound := false
    pointsToFacts := 0
    for pointer in pointerBuild.property.pointers:
        if pointer.kind != PropertyPointerKind::Unknown:
            pointerFactFound = true
        if sequenceCount(pointer.pointsTo) > 0:
            pointsToFacts += 1
    if pointerFactFound == false:
        failures = [...failures, "pointer property category did not record a reference-typed variable"]
    if pointsToFacts < 4:
        failures = [...failures, "pointer facts did not derive named binding targets"]
    mustAliasCount := 0
    mayAliasCount := 0
    disjointAliasCount := 0
    for alias in pointerBuild.property.pointerAliases:
        if alias.state == PropertyAliasState::MustAlias:
            mustAliasCount += 1
        else if alias.state == PropertyAliasState::MayAlias:
            mayAliasCount += 1
        else if alias.state == PropertyAliasState::Disjoint:
            disjointAliasCount += 1
        else:
            failures = [...failures, "pointer alias fact has no proven relation"]
    if mustAliasCount < 2:
        failures = [...failures, "pointer alias analysis did not prove same-variable refs must alias for parameters and locals"]
    if mayAliasCount < 2:
        failures = [...failures, "pointer alias analysis did not prove Phi-merged references may alias"]
    if disjointAliasCount < 2:
        failures = [...failures, "pointer alias analysis did not prove refs to different named bindings disjoint"]
    sharedState: CompilerState, mut = emptyCompilerState()
    sharedProject := internString(&mut sharedState, "main")
    sharedText := "fn shared(x: int) -> int:\n    a := x\n    p := &a\n    q := &x\n    return 0\n"
    sharedBuild := buildProject(sharedState, sharedProject, [<path: "selftest_shared_binding.cr", text: sharedText>], [])
    sharedPointsTo := 0
    for pointer in sharedBuild.property.pointers:
        if sequenceCount(pointer.pointsTo) > 0:
            sharedPointsTo += 1
    if sharedPointsTo != 0:
        failures = [...failures, "a variable shared by two binding names was treated as stable storage"]
    returnState: CompilerState, mut = emptyCompilerState()
    returnProject := internString(&mut returnState, "main")
    returnText := "fn pass_ref(p: &int) -> &int:\n    return p\nfn main() -> int:\n    x: mut = 1\n    q := pass_ref(&x)\n    return 0\n"
    returnBuild := buildProject(returnState, returnProject, [<path: "selftest_return_points_to.cr", text: returnText>], [])
    returnPointsTo := 0
    for pointer in returnBuild.property.pointers:
        if sequenceCount(pointer.pointsTo) > 0:
            returnPointsTo += 1
    if returnPointsTo < 3:
        failures = [...failures, "pointer return values were not propagated through call results"]
    publicUseState: CompilerState, mut = emptyCompilerState()
    publicUseProject := internString(&mut publicUseState, "main")
    publicUseText := "@[pub]\nfn use(v: &int) -> int:\n    return 0\nfn main() -> int:\n    x: mut = 1\n    use(&x)\n    return 0\n"
    publicUseBuild := buildProject(publicUseState, publicUseProject, [<path: "selftest_public_parameter_points_to.cr", text: publicUseText>], [])
    if sequenceCount(publicUseBuild.diagnostics) != 0:
        failures = [...failures, "public parameter points-to selftest source produced diagnostics"]
    publicUseIndex: int, mut = -1
    publicFunction: int, mut = 0
    while publicFunction < sequenceCount(publicUseBuild.state.types.preGraph.functions):
        if strcmp(internedString(&publicUseBuild.state, publicUseBuild.state.types.preGraph.functions[publicFunction].name), "use") == 0:
            publicUseIndex = publicFunction
        publicFunction += 1
    if publicUseIndex < 0:
        failures = [...failures, "public parameter points-to selftest did not record use"]
    else if publicUseIndex < sequenceCount(publicUseBuild.state.types.preGraph.functionParameters):
        publicParameters := publicUseBuild.state.types.preGraph.functionParameters[publicUseIndex]
        if sequenceCount(publicParameters) == 1:
            for pointer in publicUseBuild.property.pointers:
                if pointer.variable == publicParameters[0].variable && sequenceCount(pointer.pointsTo) > 0:
                    failures = [...failures, "public function parameters were inferred from incomplete internal call sites"]
    multiReturnState: CompilerState, mut = emptyCompilerState()
    multiReturnProject := internString(&mut multiReturnState, "main")
    multiReturnText := "fn choose_ref(c: bool, p: &int, q: &int) -> &int:\n    if c:\n        return p\n    return q\nfn main() -> int:\n    x: mut = 1\n    y: mut = 2\n    r := choose_ref(true, &x, &y)\n    return 0\n"
    multiReturnBuild := buildProject(multiReturnState, multiReturnProject, [<path: "selftest_multi_return_points_to.cr", text: multiReturnText>], [])
    multiReturnPointsTo := 0
    for pointer in multiReturnBuild.property.pointers:
        if sequenceCount(pointer.pointsTo) > 0:
            multiReturnPointsTo += 1
    if multiReturnPointsTo < 5:
        failures = [...failures, "multiple pointer return paths were not unioned into the call result"]
    reassignState: CompilerState, mut = emptyCompilerState()
    reassignProject := internString(&mut reassignState, "main")
    reassignText := "fn reassign() -> int:\n    x: mut = 1\n    y: mut = 2\n    p: mut = &x\n    p = &y\n    return 0\nfn main() -> int:\n    return reassign()\n"
    reassignBuild := buildProject(reassignState, reassignProject, [<path: "selftest_reassigned_pointer.cr", text: reassignText>], [])
    reassignMultiTarget := false
    for pointer in reassignBuild.property.pointers:
        if sequenceCount(pointer.pointsTo) >= 2:
            reassignMultiTarget = true
    if reassignMultiTarget == false:
        failures = [...failures, "mutable pointer reassignment did not union stored target sets"]
    derefState: CompilerState, mut = emptyCompilerState()
    derefProject := internString(&mut derefState, "main")
    derefText := "fn deref_chain() -> int:\n    x: mut = 1\n    y: mut = 2\n    p: mut = &x\n    r: mut = &y\n    pp: mut = &p\n    pp = &r\n    q := *pp\n    return 0\nfn main() -> int:\n    return deref_chain()\n"
    derefBuild := buildProject(derefState, derefProject, [<path: "selftest_deref_pointer.cr", text: derefText>], [])
    derefMultiTargets: int, mut = 0
    for pointer in derefBuild.property.pointers:
        if sequenceCount(pointer.pointsTo) >= 2:
            derefMultiTargets += 1
    if derefMultiTargets < 2:
        failures = [...failures, "pointer dereference did not propagate the union of pointee target sets"]
    missingReturnState: CompilerState, mut = emptyCompilerState()
    missingReturnProject := internString(&mut missingReturnState, "main")
    missingReturnText := "fn maybe(c: bool, p: &int) -> &int:\n    if c:\n        return p\nfn main() -> int:\n    x: mut = 1\n    q := maybe(false, &x)\n    return 0\n"
    missingReturnBuild := buildProject(missingReturnState, missingReturnProject, [<path: "selftest_missing_return_points_to.cr", text: missingReturnText>], [])
    missingReturnPointsTo := 0
    for pointer in missingReturnBuild.property.pointers:
        if sequenceCount(pointer.pointsTo) > 0:
            missingReturnPointsTo += 1
    if missingReturnPointsTo >= 3:
        failures = [...failures, "reachable missing return still produced a pointer return conclusion"]
    multiCallState: CompilerState, mut = emptyCompilerState()
    multiCallProject := internString(&mut multiCallState, "main")
    multiCallText := "fn use(v: &int) -> int:\n    return 0\nfn main() -> int:\n    x: mut = 1\n    y: mut = 2\n    use(&x)\n    use(&y)\n    return 0\n"
    multiCallBuild := buildProject(multiCallState, multiCallProject, [<path: "selftest_multi_call_points_to.cr", text: multiCallText>], [])
    multiCallUse: int, mut = -1
    multiCallFunction: int, mut = 0
    while multiCallFunction < sequenceCount(multiCallBuild.state.types.preGraph.functions):
        if strcmp(internedString(&multiCallBuild.state, multiCallBuild.state.types.preGraph.functions[multiCallFunction].name), "use") == 0:
            multiCallUse = multiCallFunction
        multiCallFunction += 1
    if multiCallUse < 0:
        failures = [...failures, "multi-call points-to selftest did not record use"]
    else if multiCallUse < sequenceCount(multiCallBuild.state.types.preGraph.functionParameters):
        multiCallParameters := multiCallBuild.state.types.preGraph.functionParameters[multiCallUse]
        if sequenceCount(multiCallParameters) != 1:
            failures = [...failures, "multi-call points-to selftest expected one use parameter"]
        else:
            parameterFound := false
            for pointer in multiCallBuild.property.pointers:
                if pointer.variable == multiCallParameters[0].variable:
                    parameterFound = true
                    if sequenceCount(pointer.pointsTo) != 2:
                        failures = [...failures, "multiple call sites were not unioned into one parameter points-to set"]
            if parameterFound == false:
                failures = [...failures, "multi-call points-to selftest did not record the use parameter"]
    parameterState: CompilerState, mut = emptyCompilerState()
    parameterProject := internString(&mut parameterState, "main")
    parameterText := "fn use(p: &int, q: &int) -> int:\n    return 0\nfn main() -> int:\n    x: mut = 1\n    y: mut = 2\n    return use(&x, &y)\n"
    parameterBuild := buildProject(parameterState, parameterProject, [<path: "selftest_parameter_points_to.cr", text: parameterText>], [])
    useIndex: int, mut = -1
    useFunction: int, mut = 0
    while useFunction < sequenceCount(parameterBuild.state.types.preGraph.functions):
        if strcmp(internedString(&parameterBuild.state, parameterBuild.state.types.preGraph.functions[useFunction].name), "use") == 0:
            useIndex = useFunction
        useFunction += 1
    if useIndex < 0:
        failures = [...failures, "parameter points-to selftest did not record use"]
    else if useIndex < sequenceCount(parameterBuild.state.types.preGraph.functionParameters):
        inferredParameters := 0
        for binding in parameterBuild.state.types.preGraph.functionParameters[useIndex]:
            for pointer in parameterBuild.property.pointers:
                if pointer.variable == binding.variable && sequenceCount(pointer.pointsTo) > 0:
                    inferredParameters += 1
        if inferredParameters < 2:
            failures = [...failures, "call-site references were not propagated to pointer parameters"]
        dynamicGraph := parameterBuild.graph... { graphCallEdges: [...parameterBuild.graph.graphCallEdges, <caller: 0, callee: none, methodName: none, dynamic: true, node: none>] }
        dynamicPointers := propertyPointerFactsOf(&parameterBuild.state, &dynamicGraph)
        dynamicInferred := 0
        for binding in parameterBuild.state.types.preGraph.functionParameters[useIndex]:
            for pointer in dynamicPointers:
                if pointer.variable == binding.variable && sequenceCount(pointer.pointsTo) > 0:
                    dynamicInferred += 1
        if dynamicInferred != 0:
            failures = [...failures, "dynamic call edge did not suppress parameter points-to"]
    hdfgEntry := schedulerFact(build.scheduler, fsKey(FactFamily::Hdfg, ScopeKind::Closure, 0))
    match hdfgEntry:
        | none => failures = [...failures, "HDFG fact missing"]
        | entry =>
            if entry.valueKey != hdfgValueKey(build.state.hdfg):
                failures = [...failures, "HDFG value key mismatch"]
            match entry.value:
                | FactValue::HdfgValue(<graph: typedHdfg>) =>
                    if hdfgValueKey(typedHdfg) != hdfgValueKey(build.state.hdfg):
                        failures = [...failures, "HDFG typed value mismatch"]
                | _ => failures = [...failures, "HDFG fact did not carry its typed value"]
    postGraphTypeEntry := schedulerFact(build.scheduler, fsKey(FactFamily::Type, ScopeKind::Named, 1))
    match postGraphTypeEntry:
        | none => failures = [...failures, "PostGraph TypeFacts fact missing"]
        | entry =>
            if entry.valueKey != postGraphTypeFactsValueKey(build.state.types.postGraph):
                failures = [...failures, "PostGraph TypeFacts value key mismatch"]
    if strlen(targetProfileKey(build.targetProfile)) == 0:
        failures = [...failures, "empty target profile key"]
    otherTarget := build.targetProfile... { pointerBits: 32 }
    if targetProfileKey(otherTarget) == targetProfileKey(build.targetProfile):
        failures = [...failures, "target profile key ignores a field"]
    if mappingCacheKey(build.closureIdentity, otherTarget) == mappingCacheKey(build.closureIdentity, build.targetProfile):
        failures = [...failures, "mapping cache key ignores the target"]
    semanticMoves := 0
    for node in build.state.hdfg.nodes:
        if node.operation == IROp::Move:
            semanticMoves += 1
    if semanticMoves != 0:
        failures = [...failures, "semantic HDFG still contains lowering argument Move nodes"]
    input := encodingInputOf(&mut build.state, &build.source, build.closureIdentity, build.mapping, build.mappingReceipt, build.existence)
    encodedMoves := 0
    encodedCallFound := false
    for node in input.unit.nodes:
        if node.operation == IROp::Move:
            encodedMoves += 1
        if node.operation == IROp::Call:
            match node.operand3:
                | count =>
                    if count == 2:
                        encodedCallFound = true
                | none => next
    if encodedMoves < 2:
        failures = [...failures, "encoding pass did not materialize argument Move nodes"]
    if encodedCallFound == false:
        failures = [...failures, "encoding pass did not materialize contiguous call operands"]
    if input.mappingReceipt.verified == false:
        failures = [...failures, "encoding input carries an unverified mapping receipt"]
    if strcmp(input.mapping.targetKey, targetProfileKey(build.targetProfile)) != 0:
        failures = [...failures, "encoding input mapping target mismatch"]
    if mappingPlanValueKey(input.mapping) != mappingPlanValueKey(build.mapping):
        failures = [...failures, "encoding input mapping plan mismatch"]
    encodedState: CompilerState, mut = emptyCompilerState()
    encodedName := internString(&mut encodedState, "main")
    encodedBuild := buildProjectForEncoding(encodedState, encodedName, [<path: "selftest_encoding.cr", text: text>], [], "selftest-compiler")
    if encodedBuild.encodingInput.mappingReceipt.verified == false:
        failures = [...failures, "Encoding stage carried an unverified mapping receipt"]
    encodingEntry := schedulerFact(encodedBuild.scheduler, fsKey(FactFamily::Encoding, ScopeKind::Closure, 0))
    match encodingEntry:
        | none => failures = [...failures, "Encoding fact missing"]
        | entry =>
            if entry.valueKey != encodedBuild.encodingInput.encodingKey:
                failures = [...failures, "Encoding value key mismatch"]
    encodedTypeEntry := schedulerFact(encodedBuild.scheduler, fsKey(FactFamily::Type, ScopeKind::Closure, 0))
    match encodedTypeEntry:
        | none => failures = [...failures, "Encoding build lost PreGraph TypeFacts"]
        | entry =>
            if entry.valueKey != preGraphTypeFactsValueKey(encodedBuild.state.types.preGraph):
                failures = [...failures, "Encoding mutated PreGraph TypeFacts"]
    if encodedBuild.attestation.compilerIdentity != "selftest-compiler":
        failures = [...failures, "Attestation lost the compiler identity"]
    if encodedBuild.completeness.encodingComplete == false:
        failures = [...failures, "Encoding stage did not produce its completeness barrier"]
    encodingCompleteEntry := schedulerFact(encodedBuild.scheduler, fsKey(FactFamily::Complete, ScopeKind::Named, 6))
    match encodingCompleteEntry:
        | none => failures = [...failures, "EncodingComplete fact missing"]
        | entry =>
            if entry.valueKey != completenessFactValueKey(encodedBuild.completeness, 6):
                failures = [...failures, "EncodingComplete value key mismatch"]
    if encodedBuild.completeness.attestationComplete == false:
        failures = [...failures, "Attestation stage did not produce its completeness barrier"]
    attestationCompleteEntry := schedulerFact(encodedBuild.scheduler, fsKey(FactFamily::Complete, ScopeKind::Named, 7))
    match attestationCompleteEntry:
        | none => failures = [...failures, "AttestationComplete fact missing"]
        | entry =>
            if entry.valueKey != completenessFactValueKey(encodedBuild.completeness, 7):
                failures = [...failures, "AttestationComplete value key mismatch"]
    if encodedBuild.completeness.obligationsComplete == false:
        failures = [...failures, "ObligationGeneration stage did not produce its completeness barrier"]
    obligationsEntry := schedulerFact(encodedBuild.scheduler, fsKey(FactFamily::Obligation, ScopeKind::Closure, 0))
    match obligationsEntry:
        | none => failures = [...failures, "Obligation fact missing"]
        | entry =>
            if entry.valueKey != verificationObligationsValueKey(encodedBuild.obligations):
                failures = [...failures, "Obligation value key mismatch"]
    obligationsCompleteEntry := schedulerFact(encodedBuild.scheduler, fsKey(FactFamily::Complete, ScopeKind::Named, 10))
    match obligationsCompleteEntry:
        | none => failures = [...failures, "ObligationsComplete fact missing"]
        | entry =>
            if entry.valueKey != completenessFactValueKey(encodedBuild.completeness, 10):
                failures = [...failures, "ObligationsComplete value key mismatch"]
    if sequenceCount(encodedBuild.obligations.obligations) == 0:
        failures = [...failures, "ObligationGeneration produced no verification obligations"]
    if encodedBuild.completeness.verificationComplete == false:
        failures = [...failures, "EncodingVerification stage did not produce its completeness barrier"]
    verificationEntry := schedulerFact(encodedBuild.scheduler, fsKey(FactFamily::Verification, ScopeKind::Closure, 0))
    match verificationEntry:
        | none => failures = [...failures, "Verification fact missing"]
        | entry =>
            if entry.valueKey != verificationFactsValueKey(encodedBuild.verification):
                failures = [...failures, "Verification value key mismatch"]
    if encodedBuild.verification.mappingReceiptVerified == false:
        failures = [...failures, "Verification fact lost mapping receipt status"]
    if encodedBuild.verification.encodingRoundTrip == false:
        failures = [...failures, "Verification fact did not prove the encoded unit round-trip"]
    if sequenceCount(encodedBuild.verification.problems) != 0:
        failures = [...failures, "Verification fact recorded a problem for a valid encoded unit"]
    if encodedBuild.attestation.verified == false:
        failures = [...failures, "Attestation did not verify its available components"]
    csrComponent := attestationComponentNamed(&encodedBuild.attestation, ".csr")
    match csrComponent:
        | none => failures = [...failures, "Attestation has no .csr component"]
        | found =>
            if found.state != AttestationComponentState::Present:
                failures = [...failures, "Attestation did not mark the emitted .csr as present"]
            expectedCsrBytes := csrArtifactBytesFor(encodedBuild.closureIdentity, hdfgValueKey(encodedBuild.state.hdfg), "selftest-compiler", encodedBuild.obligations.obligations)
            expectedCsr := sha256Hex(expectedCsrBytes)
            if strcmp(found.identity, expectedCsr) != 0:
                failures = [...failures, "Attestation .csr identity does not match the zero-obligation CSR"]
            if csrArtifactEnvelopeValid(expectedCsrBytes) == false:
                failures = [...failures, "generated .csr failed the internal CSR1 envelope check"]
    directiveState: CompilerState, mut = emptyCompilerState()
    directiveName := internString(&mut directiveState, "main")
    directiveText := "fn main() -> int:\n    #check(true)\n    return 0\n"
    directiveBuild := buildProjectForEncoding(directiveState, directiveName, [<path: "selftest_directive.cr", text: directiveText>], [], "selftest-compiler")
    if sequenceCount(directiveBuild.constraints.constraints) != 1:
        failures = [...failures, "ConstraintExtraction did not record one directive constraint"]
    else:
        constraintFact := directiveBuild.constraints.constraints[0]
        if constraintFact.kind != 0:
            failures = [...failures, "ConstraintExtraction recorded the wrong directive kind"]
        match constraintFact.conditionVariable:
            | none => failures = [...failures, "ConstraintExtraction lost the directive condition"]
            | found => next
        match constraintFact.functionIndex:
            | none => failures = [...failures, "ConstraintExtraction lost the directive's owning function"]
            | found => next
        match constraintFact.sourceSpan:
            | none => failures = [...failures, "ConstraintExtraction lost the directive source span"]
            | found =>
                if found.start.line <= 0 || found.start.column <= 0:
                    failures = [...failures, "ConstraintExtraction recorded an empty directive source span"]
    constraintEntry := schedulerFact(directiveBuild.scheduler, fsKey(FactFamily::Constraint, ScopeKind::Closure, 0))
    match constraintEntry:
        | none => failures = [...failures, "Constraint fact missing"]
        | entry =>
            if entry.valueKey != constraintFactsValueKey(directiveBuild.constraints):
                failures = [...failures, "Constraint value key mismatch"]
    if directiveBuild.completeness.constraintComplete == false:
        failures = [...failures, "ConstraintExtraction did not produce its completeness barrier"]
    constraintCompleteEntry := schedulerFact(directiveBuild.scheduler, fsKey(FactFamily::Complete, ScopeKind::Named, 9))
    match constraintCompleteEntry:
        | none => failures = [...failures, "ConstraintComplete fact missing"]
        | entry =>
            if entry.valueKey != completenessFactValueKey(directiveBuild.completeness, 9):
                failures = [...failures, "ConstraintComplete value key mismatch"]
    directiveSourceObligationFound := false
    for obligation in directiveBuild.obligations.obligations:
        if obligation.kind == 16:
            if strlen(obligation.sourcePath) > 0 && strlen(obligation.sourceDigest) == 32 && obligation.sourceEnd > obligation.sourceStart:
                directiveSourceObligationFound = true
    if directiveSourceObligationFound == false:
        failures = [...failures, "directive obligation lost its source path or digest"]
    directiveCsrComponent := attestationComponentNamed(&directiveBuild.attestation, ".csr")
    match directiveCsrComponent:
        | none => failures = [...failures, "directive build has no .csr component"]
        | found =>
            if found.state != AttestationComponentState::Present:
                failures = [...failures, "directive build did not mark .csr present"]
    if encodedBuild.attestation.complete:
        failures = [...failures, "Attestation claimed artifacts not produced by this compiler"]
    if sequenceCount(encodedBuild.attestation.components) == 0:
        failures = [...failures, "Attestation has no component list"]
    if strcmp(cacheLineAt(artifactAttestationText(encodedBuild.attestation), 0), "CORE_ARTIFACT_ATTEST_V1") != 0:
        failures = [...failures, "Attestation manifest header mismatch"]
    attestationEntry := schedulerFact(encodedBuild.scheduler, fsKey(FactFamily::Attestation, ScopeKind::Closure, 0))
    match attestationEntry:
        | none => failures = [...failures, "Attestation fact missing"]
        | entry =>
            if entry.valueKey != artifactAttestationValueKey(encodedBuild.attestation):
                failures = [...failures, "Attestation value key mismatch"]
    unresolvedGraph := build.graph... { graphCallEdges: [] }
    unresolvedMain: int, mut = -1
    unresolvedFunction: int, mut = 0
    while unresolvedFunction < sequenceCount(build.state.types.preGraph.functions):
        if strcmp(internedString(&build.state, build.state.types.preGraph.functions[unresolvedFunction].name), "main") == 0:
            unresolvedMain = unresolvedFunction
        unresolvedFunction += 1
    if unresolvedMain >= 0:
        unresolvedDeterminism := propertyDeterminismFactsOf(&build.state, &unresolvedGraph)
        if unresolvedMain < sequenceCount(unresolvedDeterminism) && unresolvedDeterminism[unresolvedMain].status != PropertyDeterminism::Unknown:
            failures = [...failures, "determinism ignored a Call node with no resolved call edge"]
        unresolvedResources := propertyResourceFactsOf(&build.state, &unresolvedGraph)
        if unresolvedMain < sequenceCount(unresolvedResources) && unresolvedResources[unresolvedMain].bound == PropertyResourceBound::Bounded:
            failures = [...failures, "resource analysis ignored a Call node with no resolved call edge"]
        unresolvedPurity := graphPurityOf(&build.state, &unresolvedGraph)
        if unresolvedMain < sequenceCount(unresolvedPurity) && unresolvedPurity[unresolvedMain]:
            failures = [...failures, "purity analysis ignored a Call node with no resolved call edge"]
    if sequenceCount(build.graph.graphCallEdges) == 0:
        failures = [...failures, "simple build produced no resolved call edges for the unresolved-call selftest"]
    foundModule := false
    for entry in build.closure.modules:
        if entry == "selftest::closure=selftest_completeness.cr":
            foundModule = true
    if foundModule == false:
        failures = [...failures, "source loader did not scan the module declaration"]
    probe := "// import ignored\nimport @acme math\nimport seq\nimport a::b : c\nfn main() -> int:\n    return 0\n"
    stems := scanSourceText("probe.cr", probe).imports
    if sequenceCount(stems) != 2:
        failures = [...failures, "source loader import scan count"]
    else if stems[0] != "seq" || stems[1] != "a/b":
        failures = [...failures, "source loader import scan path"]
    if sequenceCount(build.existence.entries) == 0:
        failures = [...failures, "existence lattice has no entries"]
    if sequenceCount(schedulerValidate(pipelineStageSpecs())) != 0:
        failures = [...failures, "stage plan failed static validation"]
    probeProjects: [ProjectInput], mut = [<name: 0, files: [<path: "selftest_completeness.cr", text: text>], references: []>]
    if sourceClosureUnchanged(build.closureIdentity, probeProjects) == false:
        failures = [...failures, "unchanged source closure was not recognized"]
    changedText := "fn main() -> int:\n    y := 2\n    return y\n"
    changedProjects: [ProjectInput], mut = [<name: 0, files: [<path: "selftest_completeness.cr", text: changedText>], references: []>]
    if sourceClosureUnchanged(build.closureIdentity, changedProjects):
        failures = [...failures, "changed source closure was treated as unchanged"]
    // Mapping requirements: function labels become region requirements without
    // touching the HDFG; hard requirements fail when the target lacks the domain,
    // while a preferred available domain is recorded as Preferred.
    requiredState: CompilerState, mut = emptyCompilerState()
    requiredName := internString(&mut requiredState, "main")
    requiredText := "@[!executionDomain(cpu)]\nfn main() -> int:\n    return 0\n"
    requiredBuild := buildProject(requiredState, requiredName, [<path: "selftest_mapping_required.cr", text: requiredText>], [])
    requiredFound := false
    for node in requiredBuild.mapping.nodes:
        if node.domain == "cpu" && node.status == MappingStatus::Required && node.capability:
            requiredFound = true
    if requiredFound == false:
        failures = [...failures, "required execution domain was not mapped"]
    if requiredBuild.mappingReceipt.verified == false:
        failures = [...failures, "required available execution domain did not verify"]
    if sequenceCount(requiredBuild.graph.functionDomains) == 0:
        failures = [...failures, "execution domain label did not reach GraphFacts"]
    preferredState: CompilerState, mut = emptyCompilerState()
    preferredName := internString(&mut preferredState, "main")
    preferredText := "@[executionDomain(cpu)]\nfn main() -> int:\n    return 0\n"
    preferredBuild := buildProject(preferredState, preferredName, [<path: "selftest_mapping_preferred.cr", text: preferredText>], [])
    preferredFound := false
    for node in preferredBuild.mapping.nodes:
        if node.domain == "cpu" && node.status == MappingStatus::Preferred && node.capability:
            preferredFound = true
    if preferredFound == false:
        failures = [...failures, "preferred execution domain was not mapped"]
    unavailableState: CompilerState, mut = emptyCompilerState()
    unavailableName := internString(&mut unavailableState, "main")
    unavailableText := "@[!executionDomain(gpu)]\nfn main() -> int:\n    return 0\n"
    unavailableBuild := buildProject(unavailableState, unavailableName, [<path: "selftest_mapping_unavailable.cr", text: unavailableText>], [])
    unavailableFound := false
    for node in unavailableBuild.mapping.nodes:
        if node.domain == "gpu" && node.status == MappingStatus::NonExecutable && node.capability == false:
            unavailableFound = true
    if unavailableFound == false:
        failures = [...failures, "unavailable execution domain was not marked non-executable"]
    if unavailableBuild.mappingReceipt.verified:
        failures = [...failures, "unavailable execution domain verification succeeded"]
    conflictState: CompilerState, mut = emptyCompilerState()
    conflictName := internString(&mut conflictState, "main")
    conflictText := "@[!executionDomain(cpu), !executionDomain(gpu)]\nfn main() -> int:\n    return 0\n"
    conflictBuild := buildProject(conflictState, conflictName, [<path: "selftest_mapping_conflict.cr", text: conflictText>], [])
    conflictFound := false
    for node in conflictBuild.mapping.nodes:
        if node.status == MappingStatus::NonExecutable && node.capability == false:
            conflictFound = true
    if conflictFound == false:
        failures = [...failures, "conflicting execution domains did not fail mapping"]
    if conflictBuild.mappingReceipt.verified:
        failures = [...failures, "conflicting execution domain verification succeeded"]
    for factEntry in build.scheduler.facts:
        computedKey := factValueKey(factEntry.value)
        if computedKey == "":
            failures = [...failures, "fact record lost its typed value"]
        else if computedKey != factEntry.valueKey:
            failures = [...failures, "fact typed value and value key diverged"]
    staleReceipt := build.mappingReceipt... { planKey: "stale-plan" }
    staleInput := encodingInputOf(&mut build.state, &build.source, build.closureIdentity, build.mapping, staleReceipt, build.existence)
    if staleInput.mappingReceipt.verified:
        failures = [...failures, "encoding accepted a stale mapping receipt"]
    // A coupled unit containing enum construction and sequence lowering exercises
    // the snapshot fields that lowering mutates outside TypeAnalysis: enum variant
    // discovery, sequence field names, the string table, and node source spans.
    complexState: CompilerState, mut = emptyCompilerState()
    complexName := internString(&mut complexState, "main")
    complexText := "enum Color:\n    | Red\n    | Green(int)\n\nfn main() -> int:\n    c := Color::Green(3)\n    values := [1, 2]\n    match c:\n        | Color::Green(v) => return v\n        | Color::Red => return 0\n"
    complexBuild := buildProject(complexState, complexName, [<path: "selftest_mapping_complex.cr", text: complexText>], [])
    if complexBuild.unitConverged == false || complexBuild.unitIterations != 1:
        failures = [...failures, "complex coupled unit did not run to a fixpoint"]
    if complexBuild.completeness.hdfgComplete == false:
        failures = [...failures, "complex coupled unit did not complete the HDFG"]
    seenSource := false
    invalidSource := false
    for source in complexBuild.state.hdfg.nodeSources:
        match source:
            | none => next
            | found =>
                seenSource = true
                if found.start.line < 1 || found.start.line > 12 || found.start.column < 1 || found.start.column > 120:
                    invalidSource = true
    if seenSource == false:
        failures = [...failures, "complex coupled unit lost node source positions"]
    if invalidSource:
        failures = [...failures, "complex coupled unit produced an invalid node source position"]
    // The encoding pass remaps nodes, edges, labels, cases, regions and function
    // ranges. Exercise it on the control-flow/enum source above and check both
    // the semantic/encoded Move split and the remapped graph invariants.
    complexEncoded := encodeArgumentGraph(&mut complexBuild.state)
    semanticComplexMoves := 0
    for node in complexBuild.state.hdfg.nodes:
        if node.operation == IROp::Move:
            semanticComplexMoves += 1
    encodedComplexMoves := 0
    for node in complexEncoded.graph.nodes:
        if node.operation == IROp::Move:
            encodedComplexMoves += 1
    if semanticComplexMoves != 0:
        failures = [...failures, "complex semantic HDFG contains argument Move nodes"]
    if encodedComplexMoves == 0:
        failures = [...failures, "complex encoding did not materialize argument Move nodes"]
    complexShapeProblems := verifyEncodedGraphShape(&complexEncoded.graph)
    if sequenceCount(complexShapeProblems) != 0:
        failures = [...failures, "complex encoded graph failed its structural check"]
    complexInput := encodingInputOf(&mut complexBuild.state, &complexBuild.source, complexBuild.closureIdentity, complexBuild.mapping, complexBuild.mappingReceipt, complexBuild.existence)
    if ccrRoundTrip(&complexInput.unit) == false:
        failures = [...failures, "complex encoded unit did not round-trip"]
    loopState: CompilerState, mut = emptyCompilerState()
    loopName := internString(&mut loopState, "main")
    loopText := "fn main() -> int:\n    i: mut = 0\n    while i < 3:\n        i = i + 1\n    return i\n"
    loopBuild := buildProject(loopState, loopName, [<path: "selftest_loop_profile.cr", text: loopText>], [])
    loopProfileFound := false
    parentProfileFound := false
    for profile in loopBuild.graph.regionProfiles:
        if profile.loopSemantics == LoopSemantics::Fixpt || profile.relationForm == RelationForm::Mutual:
            failures = [...failures, "classification emitted an unproved FIXPT/MUTUAL profile"]
        if profile.regionKind == SubgraphKind::Loop:
            loopProfileFound = true
            if profile.dependency != DependencyStructure::Cyclic:
                failures = [...failures, "loop region was not classified cyclic"]
            if profile.loopSemantics != LoopSemantics::Iter:
                failures = [...failures, "loop region with state progression was not ITER"]
            if profile.feedbackVariables < 1:
                failures = [...failures, "loop region lost its feedback variable"]
            if profile.knowledge != ProfileKnowledge::Partial:
                failures = [...failures, "loop region knowledge did not record the unresolved relation"]
        if profile.regionKind == SubgraphKind::Func:
            parentProfileFound = true
            if profile.dependency != DependencyStructure::Cyclic:
                failures = [...failures, "parent function region did not observe the loop cycle"]
            if profile.loopSemantics == LoopSemantics::Iter:
                failures = [...failures, "parent function region copied its child's ITER classification"]
    if loopProfileFound == false:
        failures = [...failures, "classification did not produce a Loop region profile"]
    if parentProfileFound == false:
        failures = [...failures, "classification did not produce a parent Func region profile"]
    // V6 range syntax without surrounding spaces must not be consumed by the
    // decimal-literal scanner: `0..3` is an integer, `..`, and an integer.
    rangeState: CompilerState, mut = emptyCompilerState()
    rangeName := internString(&mut rangeState, "main")
    rangeText := "fn main() -> int:\n    s: mut = 0\n    for i in 0..3:\n        s = s + i\n    return s\n"
    rangeBuild := buildProject(rangeState, rangeName, [<path: "selftest_range_lex.cr", text: rangeText>], [])
    if sequenceCount(rangeBuild.diagnostics) != 0:
        failures = [...failures, "contiguous range syntax 0..3 produced diagnostics"]
    rangeLoopFound := false
    for profile in rangeBuild.graph.regionProfiles:
        if profile.regionKind == SubgraphKind::For:
            rangeLoopFound = true
            if profile.dependency != DependencyStructure::Cyclic:
                failures = [...failures, "for-range region was not classified cyclic"]
            if profile.loopSemantics != LoopSemantics::Iter:
                failures = [...failures, "for-range region with state progression was not ITER"]
    if rangeLoopFound == false:
        failures = [...failures, "contiguous for-range did not produce a For region profile"]
    for profile in loopBuild.graph.regionProfiles:
        if profile.regionKind == SubgraphKind::Loop:
            match profile.ownerFunction:
                | none => failures = [...failures, "cyclic loop profile has no owner function"]
                | owner =>
                    for resource in loopBuild.property.resources:
                        if resource.functionIndex == owner && resource.bound == PropertyResourceBound::Bounded:
                            failures = [...failures, "cyclic loop function was claimed resource-bounded"]
    for profile in rangeBuild.graph.regionProfiles:
        if profile.regionKind == SubgraphKind::For:
            match profile.ownerFunction:
                | none => failures = [...failures, "cyclic for-range profile has no owner function"]
                | owner =>
                    for resource in rangeBuild.property.resources:
                        if resource.functionIndex == owner && resource.bound == PropertyResourceBound::Bounded:
                            failures = [...failures, "cyclic for-range function was claimed resource-bounded"]
    phiState: CompilerState, mut = emptyCompilerState()
    phiProject := internString(&mut phiState, "main")
    phiText := "fn main() -> int:\n    x := if 1 < 2:\n        10\n    else:\n        20\n    return x\n"
    phiBuild := buildProject(phiState, phiProject, [<path: "selftest_phi_read.cr", text: phiText>], [])
    phiNode: int, mut = -1
    phiPosition: int, mut = 0
    while phiPosition < sequenceCount(phiBuild.state.hdfg.nodes):
        if phiBuild.state.hdfg.nodes[phiPosition].operation == IROp::Phi:
            phiNode = phiPosition
        phiPosition += 1
    if phiNode < 0:
        failures = [...failures, "classification Phi selftest produced no Phi node"]
    else:
        phiReads := classificationReadVariables(&phiBuild.state.hdfg, phiNode)
        if sequenceCount(phiReads) == 0:
            failures = [...failures, "classification did not read a Phi node's incoming values"]
    purityState: CompilerState, mut = emptyCompilerState()
    purityProject := internString(&mut purityState, "main")
    purityText := "fn mutate() -> int:\n    x: mut = 0\n    x = x + 1\n    return x\nfn pure_leaf(a: int) -> int:\n    return a + 1\nfn main() -> int:\n    return pure_leaf(1)\n"
    purityBuild := buildProject(purityState, purityProject, [<path: "selftest_purity_facts.cr", text: purityText>], [])
    if sequenceCount(purityBuild.diagnostics) != 0:
        failures = [...failures, "purity selftest source produced diagnostics"]
    mutateFound := false
    pureLeafFound := false
    mainPurityFound := false
    purityIndex: int, mut = 0
    while purityIndex < sequenceCount(purityBuild.state.types.preGraph.functions) && purityIndex < sequenceCount(purityBuild.property.functionPurity):
        functionName := internedString(&purityBuild.state, purityBuild.state.types.preGraph.functions[purityIndex].name)
        if strcmp(functionName, "mutate") == 0:
            mutateFound = true
            if purityBuild.property.functionPurity[purityIndex]:
                failures = [...failures, "function with a store was marked pure"]
        else if strcmp(functionName, "pure_leaf") == 0:
            pureLeafFound = true
            if purityBuild.property.functionPurity[purityIndex] == false:
                failures = [...failures, "effect-free leaf was not marked pure"]
        else if strcmp(functionName, "main") == 0:
            mainPurityFound = true
            if purityBuild.property.functionPurity[purityIndex] == false:
                failures = [...failures, "caller of a pure function was not marked pure"]
        purityIndex += 1
    if mutateFound == false:
        failures = [...failures, "purity selftest did not record the mutating function"]
    if pureLeafFound == false:
        failures = [...failures, "purity selftest did not record the pure leaf"]
    if mainPurityFound == false:
        failures = [...failures, "purity selftest did not record main"]
    recursionState: CompilerState, mut = emptyCompilerState()
    recursionProject := internString(&mut recursionState, "main")
    recursionText := "fn ping(n: int) -> int:\n    if n <= 0:\n        return 0\n    return ping(n - 1)\nfn main() -> int:\n    return ping(2)\n"
    recursionBuild := buildProject(recursionState, recursionProject, [<path: "selftest_recursive_determinism.cr", text: recursionText>], [])
    if sequenceCount(recursionBuild.diagnostics) != 0:
        failures = [...failures, "recursive determinism selftest source produced diagnostics"]
    pingIndex: int, mut = -1
    recursionFunction: int, mut = 0
    while recursionFunction < sequenceCount(recursionBuild.state.types.preGraph.functions):
        if strcmp(internedString(&recursionBuild.state, recursionBuild.state.types.preGraph.functions[recursionFunction].name), "ping") == 0:
            pingIndex = recursionFunction
        recursionFunction += 1
    if pingIndex < 0:
        failures = [...failures, "recursive determinism selftest did not record ping"]
    else:
        if pingIndex >= sequenceCount(recursionBuild.property.determinism) || recursionBuild.property.determinism[pingIndex].status != PropertyDeterminism::Deterministic:
            failures = [...failures, "direct recursion was not proven deterministic"]
        if pingIndex < sequenceCount(recursionBuild.property.resources) && recursionBuild.property.resources[pingIndex].bound == PropertyResourceBound::Bounded:
            failures = [...failures, "recursive function was claimed resource-bounded"]
        if pingIndex >= sequenceCount(recursionBuild.property.functionPurity) || recursionBuild.property.functionPurity[pingIndex] == false:
            failures = [...failures, "effect-free recursive function was not marked pure"]
    if sequenceCount(failures) == 0:
        writeOut("completeness: ok\n")
        return ExitStatus::Success
    for failure in failures:
        writeErr("completeness: " + failure + "\n")
    return ExitStatus::Failure

fn runDiagnosticSelftest() -> ExitStatus:
    problems := validateDiagnosticCodes()
    for problem in problems:
        writeErr("diagnostic registry: " + problem + "\n")
    state: CompilerState, mut = emptyCompilerState()
    file := 0
    span: Span = <start: <file: file, line: 2, column: 1>, end: <file: file, line: 2, column: 7>>
    sample := diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpected, "expected an expression", span)
    rendered := renderDiagnostic(&<files: [], main: none, prelude: none>, sample)
    writeOut(rendered)
    if sequenceCount(problems) == 0:
        return ExitStatus::Success
    return ExitStatus::Failure

fn usage() -> ExitStatus:
    writeErr("usage: corec check|ccr|cir|effects|sources <file.cr>\n")
    return ExitStatus::Failure

// `effects`: build the project, then write `.effects.toml` beside the source. Effects are a side artifact on purpose: they can be
// regenerated without rewriting the program file, and the program file stays valid without them.
fn runEffects() -> ExitStatus:
    path := cli_arg(0)
    if strlen(path) == 0:
        return usage()
    content := readSourceFile(path)
    catch:
        | problem => return reportReadFailure(path)
    state: CompilerState, mut = emptyCompilerState()
    projectName := internString(&mut state, "main")
    build := buildProject(state, projectName, [<path: path, text: content>], [])
    reportDiagnostics(&build)
    if diagnosticsAreFatal(build.diagnostics, cli_has("fatal-warnings") != 0):
        return ExitStatus::Failure
    effectsPath := path + ".effects.toml"
    written := writeEffectMap(effectsPath, &build.state, &build.graph, &build.property)
    catch:
        | problem =>
            writeErr("could not write '" + effectsPath + "'\n")
            return ExitStatus::Failure
    if written == false:
        writeErr("effects file does not read back; nothing written\n")
        return ExitStatus::Failure
    return ExitStatus::Success

// `check`: build the project a single file forms, then report what the build found.
//
// The answer is the status, not a number: the language says whether the command succeeded, and the platform boundary
// turns that into whatever the process convention reports.
fn runCheck() -> ExitStatus:
    path := cli_arg(0)
    if strlen(path) == 0:
        return usage()
    content := readSourceFile(path)
    catch:
        | problem => return reportReadFailure(path)
    probeState: CompilerState, mut = emptyCompilerState()
    probeName := internString(&mut probeState, "main")
    probeProjects: [ProjectInput] = [<name: probeName, files: [<path: path, text: content>], references: []>]
    sourceKey := sourceClosureIdentityKey(sourceClosureProbeIdentity(probeState, probeProjects))
    compilerId := compilerContentIdentity()
    fatalWarnings := cli_has("fatal-warnings") != 0
    fatalFlag := match fatalWarnings:
        | true => "1"
        | false => "0"
    environmentKey := checkCacheEnvironmentKey()
    cachePath := path + ".check.cache"
    cacheText := checkCacheText(cachePath, compilerId, sourceKey, fatalFlag, environmentKey)
    if strlen(cacheText) != 0:
        writeErr(cacheTailAfterLines(cacheText, 7))
        return match strcmp(cacheLineAt(cacheText, 5), "0") == 0:
            | true => ExitStatus::Success
            | false => ExitStatus::Failure
    state: CompilerState, mut = emptyCompilerState()
    projectName := internString(&mut state, "main")
    build := buildProject(state, projectName, [<path: path, text: content>], [])
    diagnosticsText := renderedDiagnostics(&build.source, build.diagnostics)
    writeErr(diagnosticsText)
    fatal := diagnosticsAreFatal(build.diagnostics, fatalWarnings)
    status := match fatal:
        | true => ExitStatus::Failure
        | false => ExitStatus::Success
    statusLine := match fatal:
        | true => "1"
        | false => "0"
    if strlen(compilerId) != 0 && strlen(sourceKey) != 0:
        writeCheckCache(cachePath, compilerId, sourceKey, fatalFlag, environmentKey, statusLine, diagnosticsText)
    return status

// `ccr`: build the project a single file forms, turn it into tables, prove the tables read back, then write the file.
//
// The round trip comes before the write on purpose: writing bytes that cannot be read back would produce an artifact whose only
// future is rejection, and it is cheaper to refuse than to publish.
fn runCcr() -> ExitStatus:
    path := cli_arg(0)
    if strlen(path) == 0:
        return usage()
    content := readSourceFile(path)
    catch:
        | problem => return reportReadFailure(path)
    probeState: CompilerState, mut = emptyCompilerState()
    probeName := internString(&mut probeState, "main")
    probeProjects: [ProjectInput] = [<name: probeName, files: [<path: path, text: content>], references: []>]
    sourceKey := sourceClosureIdentityKey(sourceClosureProbeIdentity(probeState, probeProjects))
    targetKey := targetProfileKey(defaultTargetProfile())
    compilerId := compilerContentIdentity()
    cachePath := path + ".ccr.cache"
    ccrPath := path + ".ccr"
    attestationPath := path + ".ccr.attest"
    cirPath := path + ".cir"
    csrPath := path + ".csr"
    if ccrCacheHit(cachePath, ccrPath, attestationPath, cirPath, csrPath, compilerId, sourceKey, targetKey):
        return ExitStatus::Success
    state: CompilerState, mut = emptyCompilerState()
    projectName := internString(&mut state, "main")
    build: ProjectBuild, mut = buildProjectForEncoding(state, projectName, [<path: path, text: content>], [], compilerId)
    reportDiagnostics(&build)
    if diagnosticsAreFatal(build.diagnostics, cli_has("fatal-warnings") != 0):
        return ExitStatus::Failure
    input := build.encodingInput
    if input.mappingReceipt.verified == false || strcmp(input.mapping.targetKey, targetProfileKey(build.targetProfile)) != 0:
        writeErr("mapping verification failed; no file written\n")
        return ExitStatus::Failure
    if ccrRoundTrip(&input.unit) == false:
        writeErr("serialization does not round-trip; no file written\n")
        return ExitStatus::Failure
    ccrDigest := ccrUnitContentDigest(&input.unit)
    if build.attestation.verified == false || strcmp(build.attestation.ccrDigest, ccrDigest) != 0:
        writeErr("artifact attestation did not verify the encoded unit; no file written\n")
        return ExitStatus::Failure
    cirText := hdfgText(&build.state, &build.graph, &build.property)
    cirDigest := contentDigest(cirText)
    cirComponent := match attestationComponentNamed(&build.attestation, ".cir"):
        | none =>
            writeErr("artifact attestation has no .cir component; no file written\n")
            return ExitStatus::Failure
        | found => found
    if cirComponent.state != AttestationComponentState::Present || strcmp(cirComponent.identity, cirDigest) != 0:
        writeErr("artifact attestation did not verify the .cir artifact; no file written\n")
        return ExitStatus::Failure
    csrComponent := attestationComponentNamed(&build.attestation, ".csr")
    csrText := ""
    csrPresent := false
    match csrComponent:
        | none => csrPresent = false
        | found =>
            if found.state == AttestationComponentState::Present:
                csrPresent = true
                csrText = csrArtifactBytesFor(build.closureIdentity, hdfgValueKey(build.state.hdfg), compilerId, build.obligations.obligations)
                if strcmp(sha256Hex(csrText), found.identity) != 0:
                    writeErr("artifact attestation did not verify the .csr artifact; no file written\n")
                    return ExitStatus::Failure
                if csrArtifactEnvelopeValid(csrText) == false:
                    writeErr("generated .csr does not satisfy the CSR1 envelope invariant; no file written\n")
                    return ExitStatus::Failure
    if writeAttestationFile(cirPath, cirText) == false:
        writeErr("could not write '" + cirPath + "'\n")
        return ExitStatus::Failure
    if writeUnitFile(ccrPath, &input.unit) == false:
        writeErr("could not write '" + ccrPath + "'\n")
        return ExitStatus::Failure
    if csrPresent && writeAttestationFile(csrPath, csrText) == false:
        writeErr("could not write '" + csrPath + "'\n")
        return ExitStatus::Failure
    attestationText := artifactAttestationText(build.attestation)
    if writeAttestationFile(attestationPath, attestationText) == false:
        writeErr("could not write '" + attestationPath + "'\n")
        return ExitStatus::Failure
    attestationDigest := contentDigest(attestationText)
    if strlen(compilerId) != 0 && strlen(ccrDigest) != 0:
        writeCcrCache(cachePath, compilerId, sourceKey, targetKey, ccrDigest, attestationDigest)
    return ExitStatus::Success

// `cir`: build the project a single file forms, lower it to the graph, and print the graph.
fn runCir() -> ExitStatus:
    path := cli_arg(0)
    if strlen(path) == 0:
        return usage()
    content := readSourceFile(path)
    catch:
        | problem => return reportReadFailure(path)
    state: CompilerState, mut = emptyCompilerState()
    projectName := internString(&mut state, "main")
    build := buildProject(state, projectName, [<path: path, text: content>], [])
    reportDiagnostics(&build)
    if diagnosticsAreFatal(build.diagnostics, cli_has("fatal-warnings") != 0):
        return ExitStatus::Failure
    text := hdfgText(&build.state, &build.graph, &build.property)
    writeOut(text)
    if cli_has("dump-classification") != 0:
        writeOut(classificationDumpText(&build.state, &build.graph))
    outputPath := cli_get("output")
    if strlen(outputPath) == 0:
        outputPath = path + ".cir"
    if writeAttestationFile(outputPath, text) == false:
        writeErr("could not write '" + outputPath + "'\n")
        return ExitStatus::Failure
    return ExitStatus::Success

// Write one unit to a file. False when a record in the unit cannot be represented, in which case the file must not be used.
fn writeUnitFile(path: string, unit: &CcrUnit) -> bool:
    writer := newFileCcrWriter(path)
    if ccrWriteFile(&mut writer, unit) == false:
        return false
    ccrFinish(&writer)
    return true

fn writeAttestationFile(path: string, text: string) -> bool:
    output: FileOutput, mut = newFileOutput(path)
    output.writeBytes(text)
    output.finish()
    return true

// Read a whole file through the storage contract.
@[!pub]
fn readSourceFile(path: string) -> string:
    handle := openExisting(path, FileAccess::ReadOnly)
    content := readAll(&handle)
    closeHandle(&handle)
    return content

// Read until the stream ends. A read returns either bytes or `EndOfStream`; there is no "failed" result to confuse the
// loop, because a failure is an `Err` and leaves the function.
fn readAll(handle: &FileHandle) -> string:
    builder: ChunkedTextBuilder, mut = newChunkedTextBuilder()
    reading: bool, mut = true
    while reading:
        match readSome(handle, 65536):
            | BlockingReadSomeResult::Data(<bytes: data>) =>
                builder.appendText(data)
            | BlockingReadSomeResult::EndOfStream =>
                reading = false
    return builder.finish()

fn renderedDiagnostics(source: &SourceManager, diagnostics: [Diagnostic]) -> string:
    text: string, mut = ""
    for diagnostic in diagnostics:
        text = text + renderDiagnostic(source, diagnostic)
    return text

fn reportDiagnostics(build: &ProjectBuild):
    for diagnostic in build.diagnostics:
        writeErr(renderDiagnostic(&build.source, diagnostic))

fn diagnosticsAreFatal(diagnostics: [Diagnostic], fatalWarnings: bool) -> bool:
    for diagnostic in diagnostics:
        match diagnostic.severity:
            | DiagnosticSeverity::Error => return true
            | DiagnosticSeverity::Warning => if fatalWarnings:
                return true
            | DiagnosticSeverity::Note => next
    return false

fn reportReadFailure(path: string) -> ExitStatus:
    writeErr("cannot read '" + path + "'\n")
    return ExitStatus::Failure

fn writeOut(text: string):
    handle := standardOutput()
    writeSome(&handle, text)

fn writeErr(text: string):
    handle := standardError()
    writeSome(&handle, text)

// `sources`: build the project, then write `.sources.toml` beside the source. Like effects, provenance is a side artifact: the program
// file does not depend on it, and a reader loads positions only when it has the sources they name.
fn runSources() -> ExitStatus:
    path := cli_arg(0)
    if strlen(path) == 0:
        return usage()
    content := readSourceFile(path)
    catch:
        | problem => return reportReadFailure(path)
    state: CompilerState, mut = emptyCompilerState()
    projectName := internString(&mut state, "main")
    build := buildProject(state, projectName, [<path: path, text: content>], [])
    reportDiagnostics(&build)
    if diagnosticsAreFatal(build.diagnostics, cli_has("fatal-warnings") != 0):
        return ExitStatus::Failure
    sourcesPath := path + ".sources.toml"
    written := writeSourceMap(sourcesPath, &build.state)
    catch:
        | problem =>
            writeErr("could not write '" + sourcesPath + "'\n")
            return ExitStatus::Failure
    if written == false:
        writeErr("source map does not read back; nothing written\n")
        return ExitStatus::Failure
    return ExitStatus::Success

// ── ccr incremental cache ──
//
// A cache entry is a cache, never an authority: it is reusable only when the
// compiler identity, the source closure identity and the target identity all
// still match, and the written .ccr bytes still match the recorded digest.

fn readOptionalText(path: string) -> string:
    handle := openExisting(path, FileAccess::ReadOnly)
    catch:
        | problem => return ""
    content := readAll(&handle)
    closeHandle(&handle)
    return content

fn cacheLineAt(text: string, lineIndex: int) -> string:
    current: int, mut = 0
    start: int, mut = 0
    index: int, mut = 0
    length := strlen(text)
    while index < length:
        if byteLoad(text, index) == 10:
            if current == lineIndex:
                return substr(text, start, index - start)
            current += 1
            start = index + 1
        index += 1
    if current == lineIndex:
        return substr(text, start, length - start)
    return ""

fn cacheTailAfterLines(text: string, lineCount: int) -> string:
    current: int, mut = 0
    index: int, mut = 0
    length := strlen(text)
    while index < length:
        if byteLoad(text, index) == 10:
            current += 1
            if current == lineCount:
                return substr(text, index + 1, length - index - 1)
        index += 1
    return ""

fn checkCacheEnvironmentKey() -> string:
    // The active corec build has no getEnv; the process environment itself is
    // the complete input. Hashing it keeps CORE_* switches, HOME and any other
    // diagnostic-affecting variable in the key without maintaining a list.
    return contentDigest(readOptionalText("/proc/self/environ"))

fn checkCacheText(cachePath: string, compilerId: string, sourceKey: string, fatalFlag: string, environmentKey: string) -> string:
    if strlen(compilerId) == 0 || strlen(sourceKey) == 0:
        return ""
    text := readOptionalText(cachePath)
    if strlen(text) == 0:
        return ""
    if strcmp(cacheLineAt(text, 0), "CHECK_CACHE_V1") != 0:
        return ""
    if strcmp(cacheLineAt(text, 1), compilerId) != 0:
        return ""
    if strcmp(cacheLineAt(text, 2), sourceKey) != 0:
        return ""
    if strcmp(cacheLineAt(text, 3), fatalFlag) != 0:
        return ""
    if strcmp(cacheLineAt(text, 4), environmentKey) != 0:
        return ""
    statusLine := cacheLineAt(text, 5)
    if strcmp(statusLine, "0") != 0 && strcmp(statusLine, "1") != 0:
        return ""
    output := cacheTailAfterLines(text, 7)
    if strcmp(contentDigest(output), cacheLineAt(text, 6)) != 0:
        return ""
    return text

fn writeCheckCache(cachePath: string, compilerId: string, sourceKey: string, fatalFlag: string, environmentKey: string, statusLine: string, output: string):
    text := "CHECK_CACHE_V1\n" + compilerId + "\n" + sourceKey + "\n" + fatalFlag + "\n" + environmentKey + "\n" + statusLine + "\n" + contentDigest(output) + "\n" + output
    file: FileOutput, mut = newFileOutput(cachePath)
    file.writeBytes(text)
    file.finish()

fn compilerContentIdentity() -> string:
    fd := syscall3(2, "/proc/self/exe", 0, 0)
    if fd < 0:
        return ""
    buf := alloc(65536)
    h: mut = -3750763034362895579
    total: mut = 0
    loop:
        n := syscall3(0, fd, buf, 65536)
        if n <= 0:
            break
        i: mut = 0
        loop:
            if i + 8 > n:
                break
            h = h * 1099511628211 + decodeField(buf, i, signedLittleEndianField(8))
            i = i + 8
        loop:
            if i >= n:
                break
            h = h * 1099511628211 + byteLoad(buf, i)
            i = i + 1
        total = total + n
    syscall3(3, fd, 0, 0)
    if total == 0:
        return ""
    h = h * 1099511628211 + total
    return intStr(h)

fn textStartsWith(text: string, prefix: string) -> bool:
    if strlen(text) < strlen(prefix):
        return false
    return strcmp(substr(text, 0, strlen(prefix)), prefix) == 0

fn cacheComponentLine(text: string, name: string) -> string:
    prefix := "component " + name + " "
    started: bool, mut = false
    index: int, mut = 0
    while index < 128:
        line := cacheLineAt(text, index)
        if strlen(line) == 0:
            return ""
        if textStartsWith(line, "component "):
            started = true
            if textStartsWith(line, prefix):
                return line
        else if started:
            return ""
        index += 1
    return ""

fn ccrCacheHit(cachePath: string, ccrPath: string, attestationPath: string, cirPath: string, csrPath: string, compilerId: string, sourceKey: string, targetKey: string) -> bool:
    if strlen(compilerId) == 0:
        return false
    cacheText := readOptionalText(cachePath)
    if strlen(cacheText) == 0:
        return false
    version := cacheLineAt(cacheText, 0)
    if strcmp(version, "CCR_CACHE_V2") != 0:
        return false
    cachedCompiler := cacheLineAt(cacheText, 1)
    if strcmp(cachedCompiler, compilerId) != 0:
        return false
    cachedSource := cacheLineAt(cacheText, 2)
    if strcmp(cachedSource, sourceKey) != 0:
        return false
    cachedTarget := cacheLineAt(cacheText, 3)
    if strcmp(cachedTarget, targetKey) != 0:
        return false
    cachedDigest := cacheLineAt(cacheText, 4)
    ccrBytes := readOptionalText(ccrPath)
    if strlen(ccrBytes) == 0:
        return false
    if strcmp(contentDigest(ccrBytes), cachedDigest) != 0:
        return false
    cachedAttestationDigest := cacheLineAt(cacheText, 5)
    attestationBytes := readOptionalText(attestationPath)
    if strlen(attestationBytes) == 0:
        return false
    if strcmp(contentDigest(attestationBytes), cachedAttestationDigest) != 0:
        return false
    if strcmp(cacheLineAt(attestationBytes, 0), "CORE_ARTIFACT_ATTEST_V1") != 0:
        return false
    if strcmp(cacheLineAt(attestationBytes, 1), "compiler " + compilerId) != 0:
        return false
    if strcmp(cacheLineAt(attestationBytes, 2), "source-closure " + sourceKey) != 0:
        return false
    if strcmp(cacheLineAt(attestationBytes, 3), "target-profile " + targetKey) != 0:
        return false
    if strcmp(cacheLineAt(attestationBytes, 7), "ccr " + cachedDigest) != 0:
        return false
    if strcmp(cacheLineAt(attestationBytes, 9), "verified true") != 0:
        return false
    cirLine := cacheComponentLine(attestationBytes, ".cir")
    cirPrefix := "component .cir present "
    if textStartsWith(cirLine, cirPrefix) == false:
        return false
    expectedCirDigest := substr(cirLine, strlen(cirPrefix), strlen(cirLine) - strlen(cirPrefix))
    if strlen(expectedCirDigest) == 0:
        return false
    cirBytes := readOptionalText(cirPath)
    if strlen(cirBytes) == 0:
        return false
    if strcmp(contentDigest(cirBytes), expectedCirDigest) != 0:
        return false
    csrLine := cacheComponentLine(attestationBytes, ".csr")
    csrPrefix := "component .csr present "
    if textStartsWith(csrLine, csrPrefix):
        expectedCsrDigest := substr(csrLine, strlen(csrPrefix), strlen(csrLine) - strlen(csrPrefix))
        if strlen(expectedCsrDigest) == 0:
            return false
        csrBytes := readOptionalText(csrPath)
        if strlen(csrBytes) == 0:
            return false
        if strcmp(sha256Hex(csrBytes), expectedCsrDigest) != 0:
            return false
    return true

fn writeCcrCache(cachePath: string, compilerId: string, sourceKey: string, targetKey: string, ccrDigest: string, attestationDigest: string):
    text := "CCR_CACHE_V2\n" + compilerId + "\n" + sourceKey + "\n" + targetKey + "\n" + ccrDigest + "\n" + attestationDigest + "\n"
    output: FileOutput, mut = newFileOutput(cachePath)
    output.writeBytes(text)
    output.finish()

