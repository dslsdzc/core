// === completeness_selftest.cr ===
// The completeness selftest command: build representative programs and check stage barriers.

import @std cli

fn runCompletenessSelftest(cliState: &CliState) -> ExitStatus:
    state: CompilerState, mut = emptyCompilerState()
    name := internString(&mut state, "main")
    text := "mod selftest::closure\n\nfn add(a: int, b: int) -> int:\n    return a + b\n\nfn main() -> int:\n    x := 1\n    return add(x, 2)\n"
    build: ProjectBuild, mut = buildProject(state, name, [<path: "selftest_completeness.cr", text: text>], [])
    failures: [string], mut = []
    if sequenceCount(build.diagnostics) != 0:
        failures = [...failures, "valid build produced diagnostics"]
    typeAnalysisTaskFound := false
    hdfgBuilderTaskFound := false
    graphDerivationTaskFound := false
    for task in build.scheduler.tasks:
        if task.spec.name == "TypeAnalysis":
            typeAnalysisTaskFound = true
            if task.converged == false || task.iterations != 1:
                failures = [...failures, "TypeAnalysis task did not complete its acyclic pass"]
        if task.spec.name == "HDFGBuilder":
            hdfgBuilderTaskFound = true
            if task.converged == false || task.iterations != 1:
                failures = [...failures, "HDFGBuilder task did not complete its acyclic pass"]
        if task.spec.name == "GraphDerivation":
            graphDerivationTaskFound = true
            if task.converged == false || task.iterations != 1:
                failures = [...failures, "GraphDerivation task did not complete its acyclic pass"]
        if task.spec.name == "TypeGraphUnit":
            failures = [...failures, "TypeGraphUnit must not exist after the stage split"]
    if typeAnalysisTaskFound == false:
        failures = [...failures, "TypeAnalysis task missing from scheduler"]
    if hdfgBuilderTaskFound == false:
        failures = [...failures, "HDFGBuilder task missing from scheduler"]
    if graphDerivationTaskFound == false:
        failures = [...failures, "GraphDerivation task missing from scheduler"]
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
    for namedIndex in 1..6:
        found := schedulerFact(build.scheduler, fsKey(FactFamily::Complete, ScopeKind::Named, namedIndex))
        match found:
            | none => failures = [...failures, "completeness fact missing"]
            | entry =>
                if entry.valueKey != "complete:true":
                    failures = [...failures, "completeness fact value key mismatch"]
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
    if sequenceCount(build.property.functionEffects) != sequenceCount(build.state.bindings.symbols):
        failures = [...failures, "Property analysis did not align symbol-indexed function effect facts"]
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
    for publicFunction in 0..sequenceCount(publicUseBuild.state.types.preGraph.functions):
        if strcmp(internedString(&publicUseBuild.state, publicUseBuild.state.types.preGraph.functions[publicFunction].name), "use") == 0:
            publicUseIndex = publicFunction
    if publicUseIndex < 0:
        failures = [...failures, "public parameter points-to selftest did not record use"]
    else if publicUseIndex < sequenceCount(publicUseBuild.state.hdfg.functionParameters):
        publicParameters := publicUseBuild.state.hdfg.functionParameters[publicUseIndex]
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
    recursivePtrState: CompilerState, mut = emptyCompilerState()
    recursivePtrProject := internString(&mut recursivePtrState, "main")
    recursivePtrText := "fn choose(flag: bool) -> &int:\n    x: mut = 1\n    if flag:\n        return &x\n    return choose(false)\nfn main() -> int:\n    p := choose(true)\n    return 0\n"
    recursivePtrBuild := buildProject(recursivePtrState, recursivePtrProject, [<path: "selftest_recursive_pointer.cr", text: recursivePtrText>], [])
    recursiveNonEmptyPointers: int, mut = 0
    for pointer in recursivePtrBuild.property.pointers:
        if sequenceCount(pointer.pointsTo) > 0:
            recursiveNonEmptyPointers += 1
    if recursiveNonEmptyPointers < 2:
        failures = [...failures, "direct recursive pointer return did not preserve the base return target"]
    mutualPtrState: CompilerState, mut = emptyCompilerState()
    mutualPtrProject := internString(&mut mutualPtrState, "main")
    mutualPtrText := "fn even(flag: bool) -> &int:\n    x: mut = 1\n    if flag:\n        return &x\n    return odd(flag)\nfn odd(flag: bool) -> &int:\n    y: mut = 2\n    if flag:\n        return &y\n    return even(flag)\nfn main() -> int:\n    p := even(true)\n    return 0\n"
    mutualPtrBuild := buildProject(mutualPtrState, mutualPtrProject, [<path: "selftest_mutual_recursive_pointer.cr", text: mutualPtrText>], [])
    mutualMultiTarget := false
    for pointer in mutualPtrBuild.property.pointers:
        if sequenceCount(pointer.pointsTo) >= 2:
            mutualMultiTarget = true
    if mutualMultiTarget == false:
        failures = [...failures, "mutually recursive pointer returns did not union both base return targets"]
    functionValueState: CompilerState, mut = emptyCompilerState()
    functionValueProject := internString(&mut functionValueState, "main")
    functionValueText := "fn a() -> &int:\n    x: mut = 1\n    return &x\nfn b() -> &int:\n    y: mut = 2\n    return &y\nfn main() -> int:\n    f: ., mut = a\n    f = b\n    p := f()\n    return 0\n"
    functionValueBuild := buildProject(functionValueState, functionValueProject, [<path: "selftest_function_value_pointer.cr", text: functionValueText>], [])
    functionValueMultiTarget := false
    for pointer in functionValueBuild.property.pointers:
        if sequenceCount(pointer.pointsTo) >= 2:
            functionValueMultiTarget = true
    if functionValueMultiTarget == false:
        failures = [...failures, "function-value reassignment did not union both callee return targets"]
    functionValueInspect: CompilerState, mut = functionValueBuild.state
    mainName := internString(&mut functionValueInspect, "main")
    functionValueMain: int, mut = -1
    functionValueIndex: int, mut = 0
    for record in functionValueBuild.state.types.preGraph.functions:
        if record.name == mainName:
            functionValueMain = functionValueIndex
        functionValueIndex += 1
    functionValueMainDeterministic := false
    functionValueMainBounded := false
    functionValueMainFunction := -1
    for fact in functionValueBuild.property.determinism:
        if fact.functionIndex == functionValueMain && fact.status == PropertyDeterminism::Deterministic:
            functionValueMainDeterministic = true
    for fact in functionValueBuild.property.resources:
        if fact.functionIndex == functionValueMain && fact.bound == PropertyResourceBound::Bounded:
            functionValueMainBounded = true
    if functionValueMainDeterministic == false:
        failures = [...failures, "known function-value call did not preserve determinism"]
    if functionValueMainBounded == false:
        failures = [...failures, "known function-value call did not preserve resource boundedness"]
    functionParamState: CompilerState, mut = emptyCompilerState()
    functionParamProject := internString(&mut functionParamState, "main")
    functionParamText := "fn consume(p: &int) -> int:\n    return 0\nfn main() -> int:\n    x: mut = 1\n    f: ., mut = consume\n    f = consume\n    f(&x)\n    return 0\n"
    functionParamBuild := buildProject(functionParamState, functionParamProject, [<path: "selftest_function_value_parameter.cr", text: functionParamText>], [])
    consumeName := internString(&mut functionParamState, "consume")
    consumeIndex: int, mut = -1
    consumeCursor: int, mut = 0
    for record in functionParamBuild.state.types.preGraph.functions:
        if record.name == consumeName:
            consumeIndex = consumeCursor
        consumeCursor += 1
    functionParamInferred := 0
    if consumeIndex >= 0 && consumeIndex < sequenceCount(functionParamBuild.state.hdfg.functionParameters):
        for binding in functionParamBuild.state.hdfg.functionParameters[consumeIndex]:
            for pointer in functionParamBuild.property.pointers:
                if pointer.variable == binding.variable && sequenceCount(pointer.pointsTo) > 0:
                    functionParamInferred += 1
    if functionParamInferred == 0:
        failures = [...failures, "known function-value call did not propagate its argument reference to the parameter"]
    phiFunctionState: CompilerState, mut = emptyCompilerState()
    phiFunctionProject := internString(&mut phiFunctionState, "main")
    phiFunctionText := "fn a() -> int:\n    return 1\nfn b() -> int:\n    return 2\nfn main(flag: bool) -> int:\n    f := match flag:\n        | true => a\n        | false => b\n    return f()\n"
    phiFunctionBuild := buildProject(phiFunctionState, phiFunctionProject, [<path: "selftest_phi_function_value.cr", text: phiFunctionText>], [])
    phiMainName := internString(&mut phiFunctionState, "main")
    phiMainIndex: int, mut = -1
    phiFunctionIndex: int, mut = 0
    for record in phiFunctionBuild.state.types.preGraph.functions:
        if record.name == phiMainName:
            phiMainIndex = phiFunctionIndex
        phiFunctionIndex += 1
    phiMainDeterministic := false
    phiMainBounded := false
    phiMainPure := false
    for fact in phiFunctionBuild.property.determinism:
        if fact.functionIndex == phiMainIndex && fact.status == PropertyDeterminism::Deterministic:
            phiMainDeterministic = true
    for fact in phiFunctionBuild.property.resources:
        if fact.functionIndex == phiMainIndex && fact.bound == PropertyResourceBound::Bounded:
            phiMainBounded = true
    if phiMainIndex >= 0 && phiMainIndex < sequenceCount(phiFunctionBuild.property.functionPurity):
        if phiFunctionBuild.property.functionPurity[phiMainIndex]:
            phiMainPure = true
    if phiMainDeterministic == false:
        failures = [...failures, "Phi function-value call did not preserve determinism"]
    if phiMainBounded == false:
        failures = [...failures, "Phi function-value call did not preserve resource boundedness"]
    if phiMainPure == false:
        failures = [...failures, "Phi function-value call did not preserve purity"]
    fieldArrayState: CompilerState, mut = emptyCompilerState()
    fieldArrayProject := internString(&mut fieldArrayState, "main")
    fieldArrayText := "fn pick() -> &int:\n    x: mut = 1\n    h := <p: &x>\n    q := h.p\n    return q\nfn arr() -> &int:\n    y: mut = 2\n    a := [&y]\n    r := a[0]\n    return r\nfn main() -> int:\n    return 0\n"
    fieldArrayBuild := buildProject(fieldArrayState, fieldArrayProject, [<path: "selftest_field_array_pointer.cr", text: fieldArrayText>], [])
    fieldPointerKnown := false
    arrayPointerKnown := false
    for node in fieldArrayBuild.state.hdfg.nodes:
        if node.operation != IROp::LoadField && node.operation != IROp::LoadIndex:
            next
        destination := match node.destinationVariable:
            | none => -1
            | found => found
        if destination < 0:
            next
        for pointer in fieldArrayBuild.property.pointers:
            if pointer.variable == destination && pointer.kind == PropertyPointerKind::Reference && sequenceCount(pointer.pointsTo) > 0:
                if node.operation == IROp::LoadField:
                    fieldPointerKnown = true
                else:
                    arrayPointerKnown = true
    if fieldPointerKnown == false:
        failures = [...failures, "pointer-valued record field load did not resolve its target"]
    if arrayPointerKnown == false:
        failures = [...failures, "pointer-valued array element load did not resolve its target"]
    nestedFieldState: CompilerState, mut = emptyCompilerState()
    nestedFieldProject := internString(&mut nestedFieldState, "main")
    nestedFieldText := "fn pick() -> &int:\n    x: mut = 1\n    h := <inner: <p: &x>>\n    q := h.inner.p\n    return q\nfn main() -> int:\n    return 0\n"
    nestedFieldBuild := buildProject(nestedFieldState, nestedFieldProject, [<path: "selftest_nested_field_pointer.cr", text: nestedFieldText>], [])
    nestedFieldPointers: int, mut = 0
    for pointer in nestedFieldBuild.property.pointers:
        if sequenceCount(pointer.pointsTo) > 0:
            nestedFieldPointers += 1
    if nestedFieldPointers < 2:
        failures = [...failures, "nested record field load did not resolve its pointer target"]
    nestedArrayState: CompilerState, mut = emptyCompilerState()
    nestedArrayProject := internString(&mut nestedArrayState, "main")
    nestedArrayText := "fn pick() -> &int:\n    x: mut = 1\n    h := <inner: [&x]>\n    q := h.inner[0]\n    return q\nfn main() -> int:\n    return 0\n"
    nestedArrayBuild := buildProject(nestedArrayState, nestedArrayProject, [<path: "selftest_nested_array_pointer.cr", text: nestedArrayText>], [])
    nestedArrayPointers: int, mut = 0
    for pointer in nestedArrayBuild.property.pointers:
        if sequenceCount(pointer.pointsTo) > 0:
            nestedArrayPointers += 1
    if nestedArrayPointers < 2:
        failures = [...failures, "nested array element load did not resolve its pointer target"]
    nestedFunctionState: CompilerState, mut = emptyCompilerState()
    nestedFunctionProject := internString(&mut nestedFunctionState, "main")
    nestedFunctionText := "fn a() -> int:\n    return 1\nfn main() -> int:\n    h := <inner: <f: a>>\n    g := h.inner.f\n    return g()\n"
    nestedFunctionBuild := buildProject(nestedFunctionState, nestedFunctionProject, [<path: "selftest_nested_function_field.cr", text: nestedFunctionText>], [])
    nestedMainName := internString(&mut nestedFunctionState, "main")
    nestedMainIndex: int, mut = -1
    nestedFunctionCursor: int, mut = 0
    for record in nestedFunctionBuild.state.types.preGraph.functions:
        if record.name == nestedMainName:
            nestedMainIndex = nestedFunctionCursor
        nestedFunctionCursor += 1
    nestedFunctionDeterministic := false
    for fact in nestedFunctionBuild.property.determinism:
        if fact.functionIndex == nestedMainIndex && fact.status == PropertyDeterminism::Deterministic:
            nestedFunctionDeterministic = true
    if nestedFunctionDeterministic == false:
        failures = [...failures, "nested function-valued record field did not resolve its callee"]
    refFunctionState: CompilerState, mut = emptyCompilerState()
    refFunctionProject := internString(&mut refFunctionState, "main")
    refFunctionText := "fn a() -> int:\n    return 1\nfn call(r: &<f: fn() -> int>) -> int:\n    h := *r\n    g := h.f\n    return g()\nfn main() -> int:\n    h := <f: a>\n    return call(&h)\n"
    refFunctionBuild := buildProject(refFunctionState, refFunctionProject, [<path: "selftest_ref_function_field.cr", text: refFunctionText>], [])
    if cliHas(cliState, "dump-property"):
        writeOut("--- ref function field ---\n")
        writeOut(hdfgText(&refFunctionBuild.state, &refFunctionBuild.graph, &refFunctionBuild.property))
        dumpPointerFacts(&refFunctionBuild.state, &refFunctionBuild.property)
    if sequenceCount(refFunctionBuild.diagnostics) != 0:
        failures = [...failures, "reference-parameter function-field selftest source produced diagnostics"]
    refCallName := internString(&mut refFunctionState, "call")
    refFunctionCallIndex: int, mut = -1
    refFunctionCursor: int, mut = 0
    for record in refFunctionBuild.state.types.preGraph.functions:
        if record.name == refCallName:
            refFunctionCallIndex = refFunctionCursor
        refFunctionCursor += 1
    refFunctionDeterministic := false
    for fact in refFunctionBuild.property.determinism:
        if fact.functionIndex == refFunctionCallIndex && fact.status == PropertyDeterminism::Deterministic:
            refFunctionDeterministic = true
    if refFunctionDeterministic == false:
        failures = [...failures, "reference-parameter function-valued field did not resolve its callee"]
    recordArrayFieldState: CompilerState, mut = emptyCompilerState()
    recordArrayFieldProject := internString(&mut recordArrayFieldState, "main")
    recordArrayFieldText := "fn pick() -> &int:\n    x: mut = 1\n    a := [<p: &x>]\n    q := a[0].p\n    return q\nfn main() -> int:\n    return 0\n"
    recordArrayFieldBuild := buildProject(recordArrayFieldState, recordArrayFieldProject, [<path: "selftest_record_array_field_pointer.cr", text: recordArrayFieldText>], [])
    recordArrayFieldPointers: int, mut = 0
    for pointer in recordArrayFieldBuild.property.pointers:
        if sequenceCount(pointer.pointsTo) > 0:
            recordArrayFieldPointers += 1
    if recordArrayFieldPointers < 2:
        failures = [...failures, "array element record field load did not resolve its pointer target"]
    returnedFunctionState: CompilerState, mut = emptyCompilerState()
    returnedFunctionProject := internString(&mut returnedFunctionState, "main")
    returnedFunctionText := "fn a() -> int:\n    return 1\nfn get() -> fn() -> int:\n    return a\nfn main() -> int:\n    g := get()\n    return g()\n"
    returnedFunctionBuild := buildProject(returnedFunctionState, returnedFunctionProject, [<path: "selftest_returned_function_value.cr", text: returnedFunctionText>], [])
    returnedMainName := internString(&mut returnedFunctionState, "main")
    returnedMainIndex: int, mut = -1
    returnedFunctionCursor: int, mut = 0
    for record in returnedFunctionBuild.state.types.preGraph.functions:
        if record.name == returnedMainName:
            returnedMainIndex = returnedFunctionCursor
        returnedFunctionCursor += 1
    returnedFunctionDeterministic := false
    for fact in returnedFunctionBuild.property.determinism:
        if fact.functionIndex == returnedMainIndex && fact.status == PropertyDeterminism::Deterministic:
            returnedFunctionDeterministic = true
    if returnedFunctionDeterministic == false:
        failures = [...failures, "returned function value did not resolve its callee"]
    returnedFieldFunctionState: CompilerState, mut = emptyCompilerState()
    returnedFieldFunctionProject := internString(&mut returnedFieldFunctionState, "main")
    returnedFieldFunctionText := "fn a() -> int:\n    return 1\nfn get(h: <f: fn() -> int>) -> fn() -> int:\n    return h.f\nfn main() -> int:\n    h := <f: a>\n    g := get(h)\n    return g()\n"
    returnedFieldFunctionBuild := buildProject(returnedFieldFunctionState, returnedFieldFunctionProject, [<path: "selftest_returned_field_function.cr", text: returnedFieldFunctionText>], [])
    returnedFieldMainName := internString(&mut returnedFieldFunctionState, "main")
    returnedFieldMainIndex: int, mut = -1
    returnedFieldCursor: int, mut = 0
    for record in returnedFieldFunctionBuild.state.types.preGraph.functions:
        if record.name == returnedFieldMainName:
            returnedFieldMainIndex = returnedFieldCursor
        returnedFieldCursor += 1
    returnedFieldDeterministic := false
    for fact in returnedFieldFunctionBuild.property.determinism:
        if fact.functionIndex == returnedFieldMainIndex && fact.status == PropertyDeterminism::Deterministic:
            returnedFieldDeterministic = true
    if returnedFieldDeterministic == false:
        failures = [...failures, "returned record-field function value did not resolve its callee"]
    derefRecordState: CompilerState, mut = emptyCompilerState()
    derefRecordProject := internString(&mut derefRecordState, "main")
    derefRecordText := "fn pick() -> &int:\n    x: mut = 1\n    h := <p: &x>\n    r := &h\n    q := (*r).p\n    return q\nfn main() -> int:\n    return 0\n"
    derefRecordBuild := buildProject(derefRecordState, derefRecordProject, [<path: "selftest_deref_record_pointer.cr", text: derefRecordText>], [])
    derefRecordPointers: int, mut = 0
    for pointer in derefRecordBuild.property.pointers:
        if sequenceCount(pointer.pointsTo) > 0:
            derefRecordPointers += 1
    if derefRecordPointers < 2:
        failures = [...failures, "pointer-dereferenced record field load did not resolve its pointer target"]
    refParamState: CompilerState, mut = emptyCompilerState()
    refParamProject := internString(&mut refParamState, "main")
    refParamText := "fn pick(r: &<p: &int>) -> &int:\n    return (*r).p\nfn main() -> int:\n    x: mut = 1\n    h := <p: &x>\n    q := pick(&h)\n    return 0\n"
    refParamBuild := buildProject(refParamState, refParamProject, [<path: "selftest_ref_parameter_record.cr", text: refParamText>], [])
    refParamPointers: int, mut = 0
    for pointer in refParamBuild.property.pointers:
        if sequenceCount(pointer.pointsTo) > 0:
            refParamPointers += 1
    if refParamPointers < 2:
        failures = [...failures, "reference-parameter record dereference did not resolve its pointer target"]
    arrayRecordParamState: CompilerState, mut = emptyCompilerState()
    arrayRecordParamProject := internString(&mut arrayRecordParamState, "main")
    arrayRecordParamText := "fn first(a: [<p: &int>]) -> &int:\n    return a[0].p\nfn main() -> int:\n    x: mut = 1\n    a := [<p: &x>]\n    q := first(a)\n    return 0\n"
    arrayRecordParamBuild := buildProject(arrayRecordParamState, arrayRecordParamProject, [<path: "selftest_array_record_parameter.cr", text: arrayRecordParamText>], [])
    arrayRecordParamPointers: int, mut = 0
    for pointer in arrayRecordParamBuild.property.pointers:
        if sequenceCount(pointer.pointsTo) > 0:
            arrayRecordParamPointers += 1
    if arrayRecordParamPointers < 2:
        failures = [...failures, "array-parameter record field did not resolve its pointer target"]
    nestedRecordParamState: CompilerState, mut = emptyCompilerState()
    nestedRecordParamProject := internString(&mut nestedRecordParamState, "main")
    nestedRecordParamText := "fn pick(h: <inner: <p: &int>>) -> &int:\n    return h.inner.p\nfn main() -> int:\n    x: mut = 1\n    h := <inner: <p: &x>>\n    q := pick(h)\n    return 0\n"
    nestedRecordParamBuild := buildProject(nestedRecordParamState, nestedRecordParamProject, [<path: "selftest_nested_record_parameter.cr", text: nestedRecordParamText>], [])
    nestedRecordParamPointers: int, mut = 0
    for pointer in nestedRecordParamBuild.property.pointers:
        if sequenceCount(pointer.pointsTo) > 0:
            nestedRecordParamPointers += 1
    if nestedRecordParamPointers < 2:
        failures = [...failures, "nested record parameter field did not resolve its pointer target"]
    functionFieldState: CompilerState, mut = emptyCompilerState()
    functionFieldProject := internString(&mut functionFieldState, "main")
    functionFieldText := "fn a() -> &int:\n    x: mut = 1\n    return &x\nfn main() -> int:\n    h := <f: a>\n    g := h.f\n    p := g()\n    return 0\n"
    functionFieldBuild := buildProject(functionFieldState, functionFieldProject, [<path: "selftest_function_field_call.cr", text: functionFieldText>], [])
    functionFieldPointers: int, mut = 0
    for pointer in functionFieldBuild.property.pointers:
        if sequenceCount(pointer.pointsTo) > 0:
            functionFieldPointers += 1
    if functionFieldPointers < 2:
        failures = [...failures, "function value loaded from a record field did not resolve its callee"]
    functionArrayState: CompilerState, mut = emptyCompilerState()
    functionArrayProject := internString(&mut functionArrayState, "main")
    functionArrayText := "fn a() -> &int:\n    x: mut = 1\n    return &x\nfn main() -> int:\n    fs := [a]\n    g := fs[0]\n    p := g()\n    return 0\n"
    functionArrayBuild := buildProject(functionArrayState, functionArrayProject, [<path: "selftest_function_array_call.cr", text: functionArrayText>], [])
    functionArrayPointers: int, mut = 0
    for pointer in functionArrayBuild.property.pointers:
        if sequenceCount(pointer.pointsTo) > 0:
            functionArrayPointers += 1
    if functionArrayPointers < 2:
        failures = [...failures, "function value loaded from an array element did not resolve its callee"]
    fieldParamState: CompilerState, mut = emptyCompilerState()
    fieldParamProject := internString(&mut fieldParamState, "main")
    fieldParamText := "fn pick(h: <p: &int>) -> &int:\n    return h.p\nfn main() -> int:\n    x: mut = 1\n    h := <p: &x>\n    q := pick(h)\n    return 0\n"
    fieldParamBuild := buildProject(fieldParamState, fieldParamProject, [<path: "selftest_field_parameter.cr", text: fieldParamText>], [])
    fieldParamPointers: int, mut = 0
    for pointer in fieldParamBuild.property.pointers:
        if sequenceCount(pointer.pointsTo) > 0:
            fieldParamPointers += 1
    if fieldParamPointers < 2:
        failures = [...failures, "record-parameter field load did not resolve through its call site"]
    arrayParamState: CompilerState, mut = emptyCompilerState()
    arrayParamProject := internString(&mut arrayParamState, "main")
    arrayParamText := "fn first(a: [&int]) -> &int:\n    return a[0]\nfn main() -> int:\n    y: mut = 2\n    a := [&y]\n    q := first(a)\n    return 0\n"
    arrayParamBuild := buildProject(arrayParamState, arrayParamProject, [<path: "selftest_array_parameter.cr", text: arrayParamText>], [])
    arrayParamPointers: int, mut = 0
    for pointer in arrayParamBuild.property.pointers:
        if sequenceCount(pointer.pointsTo) > 0:
            arrayParamPointers += 1
    if arrayParamPointers < 2:
        failures = [...failures, "array-parameter element load did not resolve through its call site"]
    functionFieldParamState: CompilerState, mut = emptyCompilerState()
    functionFieldParamProject := internString(&mut functionFieldParamState, "main")
    functionFieldParamText := "fn a() -> int:\n    return 1\nfn call(h: <f: fn() -> int>) -> int:\n    g := h.f\n    return g()\nfn main() -> int:\n    h := <f: a>\n    return call(h)\n"
    functionFieldParamBuild := buildProject(functionFieldParamState, functionFieldParamProject, [<path: "selftest_function_field_parameter.cr", text: functionFieldParamText>], [])
    callName := internString(&mut functionFieldParamState, "call")
    functionFieldParamCallIndex: int, mut = -1
    functionFieldParamCursor: int, mut = 0
    for record in functionFieldParamBuild.state.types.preGraph.functions:
        if record.name == callName:
            functionFieldParamCallIndex = functionFieldParamCursor
        functionFieldParamCursor += 1
    functionFieldParamDeterministic := false
    for fact in functionFieldParamBuild.property.determinism:
        if fact.functionIndex == functionFieldParamCallIndex && fact.status == PropertyDeterminism::Deterministic:
            functionFieldParamDeterministic = true
    if functionFieldParamDeterministic == false:
        failures = [...failures, "function-valued record parameter field did not resolve through its call site"]
    functionArrayParamState: CompilerState, mut = emptyCompilerState()
    functionArrayParamProject := internString(&mut functionArrayParamState, "main")
    functionArrayParamText := "fn a() -> int:\n    return 1\nfn call(fs: [fn() -> int]) -> int:\n    g := fs[0]\n    return g()\nfn main() -> int:\n    h := [a]\n    return call(h)\n"
    functionArrayParamBuild := buildProject(functionArrayParamState, functionArrayParamProject, [<path: "selftest_function_array_parameter.cr", text: functionArrayParamText>], [])
    arrayCallName := internString(&mut functionArrayParamState, "call")
    functionArrayParamCallIndex: int, mut = -1
    functionArrayParamCursor: int, mut = 0
    for record in functionArrayParamBuild.state.types.preGraph.functions:
        if record.name == arrayCallName:
            functionArrayParamCallIndex = functionArrayParamCursor
        functionArrayParamCursor += 1
    functionArrayParamDeterministic := false
    for fact in functionArrayParamBuild.property.determinism:
        if fact.functionIndex == functionArrayParamCallIndex && fact.status == PropertyDeterminism::Deterministic:
            functionArrayParamDeterministic = true
    if functionArrayParamDeterministic == false:
        failures = [...failures, "function-valued array parameter did not resolve through its call site"]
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
    badExistenceEntries: int, mut = 0
    existenceNodeCount := sequenceCount(reassignBuild.state.hdfg.nodes)
    for entry in reassignBuild.existence.entries:
        if entryRelationsHold(entry) == false:
            badExistenceEntries += 1
        if identityAgrees(entry) == false:
            badExistenceEntries += 1
        if entry.liveStart < 0 || entry.liveEnd < entry.liveStart || entry.liveEnd > existenceNodeCount + 1:
            badExistenceEntries += 1
    if badExistenceEntries > 0:
        failures = [...failures, "Settlement produced existence entries that violate recipe/persistence or replicability/authority relations"]
    globalExistState: CompilerState, mut = emptyCompilerState()
    globalExistProject := internString(&mut globalExistState, "main")
    globalExistText := "g: mut = 1\nfn main() -> int:\n    return 0\n"
    globalExistBuild := buildProject(globalExistState, globalExistProject, [<path: "selftest_global_existence.cr", text: globalExistText>], [])
    globalExistVariable: int, mut = -1
    for value in globalExistBuild.state.hdfg.globalVariables.values:
        match value:
            | none => next
            | found => globalExistVariable = found
    globalExistFound := false
    if globalExistVariable >= 0:
        for entry in globalExistBuild.existence.entries:
            match entry.variable:
                | none => next
                | found =>
                    if found == globalExistVariable:
                        globalExistFound = true
                        if entry.recipe != ExistenceRecipe::Unrecomputable:
                            failures = [...failures, "global existence entry was not unrecomputable"]
                        if entry.persistence != ExistencePersistence::ExternallyOwned:
                            failures = [...failures, "global existence entry was not externally owned"]
                        if entry.location != ExistenceLocation::SharedCell:
                            failures = [...failures, "global existence entry was not in shared-cell storage"]
                        if entry.flags != 4:
                            failures = [...failures, "global existence entry lost its global flag"]
                        match entry.definition:
                            | none => next
                            | found => failures = [...failures, "global existence entry has a definition node"]
                        if entry.authority != ExistenceAuthority::Single:
                            failures = [...failures, "mutable global existence entry was not single-authority"]
                        match entry.locationRef:
                            | none => failures = [...failures, "global existence entry lost its logical location reference"]
                            | found => next
    if globalExistFound == false:
        failures = [...failures, "Settlement did not record the top-level global variable"]
    globalPrefixState: CompilerState, mut = emptyCompilerState()
    globalPrefixProject := internString(&mut globalPrefixState, "main")
    globalPrefixText := "a: mut = 1\nb: mut = 2\nfn main() -> int:\n    return 0\n"
    globalPrefixBuild := buildProject(globalPrefixState, globalPrefixProject, [<path: "selftest_global_existence_prefix.cr", text: globalPrefixText>], [])
    globalPrefixOrdered := false
    if sequenceCount(globalPrefixBuild.existence.entries) >= 2:
        firstEntry := globalPrefixBuild.existence.entries[0]
        secondEntry := globalPrefixBuild.existence.entries[1]
        firstVariable := match firstEntry.variable:
            | none => -1
            | found => found
        secondVariable := match secondEntry.variable:
            | none => -1
            | found => found
        if firstVariable >= 0 && secondVariable > firstVariable:
            globalPrefixOrdered = true
        if firstEntry.flags != 4 || secondEntry.flags != 4 || firstEntry.definition != none || secondEntry.definition != none:
            failures = [...failures, "global existence prefix lost ordering or global flags"]
    if globalPrefixOrdered == false:
        failures = [...failures, "global existence prefix is not ordered by variable id"]
    globalRefState: CompilerState, mut = emptyCompilerState()
    globalRefProject := internString(&mut globalRefState, "main")
    globalRefText := "g: mut = 1\nfn main() -> int:\n    p := &g\n    return 0\n"
    globalRefBuild := buildProject(globalRefState, globalRefProject, [<path: "selftest_global_reference.cr", text: globalRefText>], [])
    globalRefTarget: int, mut = -1
    for value in globalRefBuild.state.hdfg.globalVariables.values:
        match value:
            | none => next
            | found => globalRefTarget = found
    globalRefPointers: int, mut = 0
    if globalRefTarget >= 0:
        for pointer in globalRefBuild.property.pointers:
            if containsInt(pointer.pointsTo, globalRefTarget):
                globalRefPointers += 1
    if globalRefPointers == 0:
        failures = [...failures, "top-level global reference was not resolved to its HDFG variable"]
    constantExpectState: CompilerState, mut = emptyCompilerState()
    constantExpectProject := internString(&mut constantExpectState, "main")
    constantExpectText := "fn main() -> int:\n    s := \"hi\"\n    n := 1\n    m := n + 1\n    return m\n"
    constantExpectBuild := buildProject(constantExpectState, constantExpectProject, [<path: "selftest_constant_existence.cr", text: constantExpectText>], [])
    stringAnonymousSeen := false
    intAnonymousSeen := false
    for entry in constantExpectBuild.existence.entries:
        match entry.variable:
            | none =>
                match entry.identity:
                    | ExistenceIdentity::ConstantNode(<node: identityNode>) =>
                        match entry.definition:
                            | none => next
                            | definition =>
                                if definition == identityNode && definition >= 0 && definition < sequenceCount(constantExpectBuild.state.hdfg.nodes):
                                    operation := constantExpectBuild.state.hdfg.nodes[definition].operation
                                    if operation == IROp::ConstString:
                                        stringAnonymousSeen = true
                                        if entry.location != ExistenceLocation::SharedCell:
                                            failures = [...failures, "anonymous string constant was not in shared-cell storage"]
                                        if entry.authority != ExistenceAuthority::SharedReadonly:
                                            failures = [...failures, "anonymous string constant was not shared-readonly"]
                                        if entry.replicability != ExistenceReplicability::ReadonlyShare:
                                            failures = [...failures, "anonymous string constant was not readonly-share"]
                                        if entry.recipe != ExistenceRecipe::Recomputable || entry.persistence != ExistencePersistence::Free:
                                            failures = [...failures, "anonymous string constant lost recomputable/free"]
                                        if entry.liveEnd <= entry.liveStart:
                                            failures = [...failures, "anonymous string constant has an empty live range"]
                                    else if operation == IROp::Const:
                                        intAnonymousSeen = true
                                        if entry.location != ExistenceLocation::RegisterClass:
                                            failures = [...failures, "anonymous int constant was not register-class"]
                                        if entry.authority != ExistenceAuthority::Single:
                                            failures = [...failures, "anonymous int constant was not single-authority"]
                                        if entry.replicability != ExistenceReplicability::Free:
                                            failures = [...failures, "anonymous int constant was not free-replicable"]
                    | _ => next
            | found => next
    if stringAnonymousSeen == false:
        failures = [...failures, "no anonymous string constant existence entry was materialized"]
    if intAnonymousSeen == false:
        failures = [...failures, "no anonymous int constant existence entry was materialized"]
    expressionAnonymousSeen := false
    for entry in constantExpectBuild.existence.entries:
        match entry.identity:
            | ExistenceIdentity::ExpressionNode(<node: identityNode>) =>
                expressionAnonymousSeen = true
                match entry.variable:
                    | none => next
                    | found => failures = [...failures, "anonymous expression entry carried a variable"]
                match entry.definition:
                    | none => failures = [...failures, "anonymous expression entry lost its definition node"]
                    | definition =>
                        if definition != identityNode:
                            failures = [...failures, "anonymous expression identity did not match its definition"]
                if entry.location != ExistenceLocation::RegisterClass:
                    failures = [...failures, "anonymous expression entry was not register-class"]
                if entry.authority != ExistenceAuthority::Single:
                    failures = [...failures, "anonymous expression entry was not single-authority"]
                if entry.recipe != ExistenceRecipe::Recomputable || entry.persistence != ExistencePersistence::Free:
                    failures = [...failures, "anonymous expression entry lost recomputable/free"]
            | _ => next
    if expressionAnonymousSeen == false:
        failures = [...failures, "no anonymous expression-result existence entry was materialized"]
    variableStringConstantSeen := false
    variableIntConstantSeen := false
    for entry in constantExpectBuild.existence.entries:
        match entry.variable:
            | none => next
            | found =>
                match entry.definition:
                    | none => next
                    | definition =>
                        if definition >= 0 && definition < sequenceCount(constantExpectBuild.state.hdfg.nodes):
                            operation := constantExpectBuild.state.hdfg.nodes[definition].operation
                            if operation == IROp::ConstString:
                                variableStringConstantSeen = true
                                if entry.location != ExistenceLocation::SharedCell || entry.authority != ExistenceAuthority::SharedReadonly || entry.replicability != ExistenceReplicability::ReadonlyShare:
                                    failures = [...failures, "string constant variable entry lost shared-readonly semantics"]
                                match entry.locationRef:
                                    | none => failures = [...failures, "string constant variable entry lost its producing-node reference"]
                                    | ref =>
                                        if ref != definition:
                                            failures = [...failures, "string constant variable entry locationRef is not its producing node"]
                            else if operation == IROp::Const:
                                variableIntConstantSeen = true
                                if entry.location != ExistenceLocation::Frame:
                                    failures = [...failures, "int constant variable entry was not frame-local"]
    if variableStringConstantSeen == false:
        failures = [...failures, "no string constant variable existence entry was materialized"]
    if variableIntConstantSeen == false:
        failures = [...failures, "no int constant variable existence entry was materialized"]
    externalExistState: CompilerState, mut = emptyCompilerState()
    externalExistProject := internString(&mut externalExistState, "main")
    externalExistText := "@[!extern]\nfn ext() -> int\nfn main() -> int:\n    return ext()\n"
    externalExistBuild := buildProject(externalExistState, externalExistProject, [<path: "selftest_external_existence.cr", text: externalExistText>], [])
    externalBoundarySeen := false
    for entry in externalExistBuild.existence.entries:
        match entry.variable:
            | none => next
            | found =>
                match entry.definition:
                    | none => next
                    | definition =>
                        if definition >= 0 && definition < sequenceCount(externalExistBuild.state.hdfg.nodes) && externalExistBuild.state.hdfg.nodes[definition].operation == IROp::Call:
                            externalBoundarySeen = true
                            if entry.recipe != ExistenceRecipe::Unrecomputable:
                                failures = [...failures, "external call result was not unrecomputable"]
                            if entry.persistence != ExistencePersistence::ExternallyOwned:
                                failures = [...failures, "external call result was not externally owned"]
                            if entry.location != ExistenceLocation::ExternalEndpoint:
                                failures = [...failures, "external call result was not at an external endpoint"]
    if externalBoundarySeen == false:
        failures = [...failures, "no external call boundary existence entry was materialized"]
    derefExistState: CompilerState, mut = emptyCompilerState()
    derefExistProject := internString(&mut derefExistState, "main")
    derefExistText := "fn read(p: &int) -> int:\n    return *p\nfn main() -> int:\n    x: mut = 1\n    p := &x\n    q := *p\n    return q\n"
    derefExistBuild := buildProject(derefExistState, derefExistProject, [<path: "selftest_deref_existence.cr", text: derefExistText>], [])
    knownDerefSeen := false
    freeDerefSeen := false
    for entry in derefExistBuild.existence.entries:
        match entry.variable:
            | none => next
            | found =>
                match entry.definition:
                    | none => next
                    | definition =>
                        if definition >= 0 && definition < sequenceCount(derefExistBuild.state.hdfg.nodes) && existenceDerefNode(derefExistBuild.state.hdfg.nodes[definition]):
                            if entry.location == ExistenceLocation::ExternalEndpoint:
                                freeDerefSeen = true
                                if entry.recipe != ExistenceRecipe::Unrecomputable || entry.persistence != ExistencePersistence::ExternallyOwned:
                                    failures = [...failures, "free-pointer dereference was not unrecomputable/externally-owned"]
                            else:
                                knownDerefSeen = true
                                if entry.recipe != ExistenceRecipe::Recomputable || entry.persistence != ExistencePersistence::Free || entry.location != ExistenceLocation::Frame:
                                    failures = [...failures, "known-target dereference was not recomputable/free/frame"]
    if knownDerefSeen == false:
        failures = [...failures, "no known-target dereference existence entry was materialized"]
    if freeDerefSeen == false:
        failures = [...failures, "no free-pointer dereference existence entry was materialized"]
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
    for multiCallFunction in 0..sequenceCount(multiCallBuild.state.types.preGraph.functions):
        if strcmp(internedString(&multiCallBuild.state, multiCallBuild.state.types.preGraph.functions[multiCallFunction].name), "use") == 0:
            multiCallUse = multiCallFunction
    if multiCallUse < 0:
        failures = [...failures, "multi-call points-to selftest did not record use"]
    else if multiCallUse < sequenceCount(multiCallBuild.state.hdfg.functionParameters):
        multiCallParameters := multiCallBuild.state.hdfg.functionParameters[multiCallUse]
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
    for useFunction in 0..sequenceCount(parameterBuild.state.types.preGraph.functions):
        if strcmp(internedString(&parameterBuild.state, parameterBuild.state.types.preGraph.functions[useFunction].name), "use") == 0:
            useIndex = useFunction
    if useIndex < 0:
        failures = [...failures, "parameter points-to selftest did not record use"]
    else if useIndex < sequenceCount(parameterBuild.state.hdfg.functionParameters):
        inferredParameters := 0
        for binding in parameterBuild.state.hdfg.functionParameters[useIndex]:
            for pointer in parameterBuild.property.pointers:
                if pointer.variable == binding.variable && sequenceCount(pointer.pointsTo) > 0:
                    inferredParameters += 1
        if inferredParameters < 2:
            failures = [...failures, "call-site references were not propagated to pointer parameters"]
        dynamicGraph := parameterBuild.graph... { graphCallEdges: [...parameterBuild.graph.graphCallEdges, <caller: 0, callee: none, methodName: none, dynamic: true, node: none>] }
        dynamicCache: PointerAnalysisCache, mut = newPreparedPointerAnalysisCache(&parameterBuild.state)
        dynamicPointers := propertyPointerFactsOf(&mut dynamicCache, &parameterBuild.state, &dynamicGraph)
        dynamicInferred := 0
        for binding in parameterBuild.state.hdfg.functionParameters[useIndex]:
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
                | FactValue::DigestValue(<valueKey: key>) =>
                    if strcmp(key, hdfgValueKey(build.state.hdfg)) != 0:
                        failures = [...failures, "HDFG fact value key mismatch"]
                | _ => failures = [...failures, "HDFG fact did not carry its value key"]
    derivedBefore := build.state.hdfgDerived
    semanticHdfgKey := hdfgValueKey(build.state.hdfg)
    build.state.hdfgDerived = <nodeSources: [], varProducers: newIntTable(), variableBindingCount: []>
    if hdfgValueKey(build.state.hdfg) != semanticHdfgKey:
        failures = [...failures, "HDFG identity changed when provenance or derived indices changed"]
    build.state.hdfgDerived = derivedBefore
    postGraphTypeEntry := schedulerFact(build.scheduler, fsKey(FactFamily::Type, ScopeKind::Named, 1))
    match postGraphTypeEntry:
        | none => failures = [...failures, "PostGraph TypeFacts fact missing"]
        | entry =>
            if entry.valueKey != postGraphTypeFactsValueKey(build.typePost):
                failures = [...failures, "PostGraph TypeFacts value key mismatch"]
    if strlen(targetProfileKey(build.targetProfile)) == 0:
        failures = [...failures, "empty target profile key"]
    otherTarget := build.targetProfile... { pointerBits: 32 }
    if targetProfileKey(otherTarget) == targetProfileKey(build.targetProfile):
        failures = [...failures, "target profile key ignores a field"]
    if mappingCacheKey(build.closureIdentity, otherTarget) == mappingCacheKey(build.closureIdentity, build.targetProfile):
        failures = [...failures, "mapping cache key ignores the target"]
    customTargetState: CompilerState, mut = emptyCompilerState()
    customTargetName := internString(&mut customTargetState, "main")
    customTarget := build.targetProfile... { name: "gpu-only", executionDomains: ["gpu"] }
    customTargetBuild := buildProjectWithTarget(customTargetState, customTargetName, [<path: "selftest_custom_target.cr", text: text>], [], customTarget)
    if strcmp(customTargetBuild.targetProfile.name, "gpu-only") != 0:
        failures = [...failures, "driver-provided TargetProfile was overwritten"]
    for mappingNode in customTargetBuild.mapping.nodes:
        if strcmp(mappingNode.domain, "gpu") != 0:
            failures = [...failures, "mapping did not use the driver-provided execution domain"]
    semanticMoves := 0
    for node in build.state.hdfg.nodes:
        if node.operation == IROp::Move:
            semanticMoves += 1
    if semanticMoves != 0:
        failures = [...failures, "semantic HDFG still contains lowering argument Move nodes"]
    input := encodingInputOf(&mut build.state, &build.source, build.closureIdentity, build.mapping, build.mappingReceipt, build.existence, build.typePost)
    encodedMoves := 0
    encodedCallFound := false
    for node in input.unit.nodes:
        if node.operation == IROp::Move:
            encodedMoves += 1
        if node.operation == IROp::Call:
            match node.operand3:
                | none => next
                | count =>
                    if count == 2:
                        encodedCallFound = true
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
    if strcmp(build.mapping.propertyKey, propertyFactsValueKey(build.property)) != 0:
        failures = [...failures, "MappingPlan is not bound to its PropertyFacts identity"]
    if strcmp(build.mapping.existenceKey, existenceLatticeValueKey(build.existence)) != 0:
        failures = [...failures, "MappingPlan is not bound to its ExistenceLattice identity"]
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
    if encodedBuild.attestation.status != AttestationStatus::ComponentsVerified:
        failures = [...failures, "Attestation did not distinguish components-verified from full verification"]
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
    hdfgComponent := attestationComponentNamed(&encodedBuild.attestation, "hdfg")
    match hdfgComponent:
        | none => failures = [...failures, "Attestation has no HDFG semantic component"]
        | found =>
            if found.state != AttestationComponentState::Present || strcmp(found.identity, hdfgValueKey(encodedBuild.state.hdfg)) != 0:
                failures = [...failures, "Attestation HDFG component does not match the semantic HDFG key"]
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
    fullEvidence := <targetArtifact: "target-artifact", translationValidation: "translation-validation", verificationKernel: "verification-kernel">
    fullAttestation := artifactAttestationOfWithEvidence("selftest-compiler", encodedBuild.closureIdentity, encodedBuild.targetProfile, encodedBuild.mapping, encodedBuild.mappingReceipt, encodedBuild.encodingInput, encodedBuild.verification, encodedBuild.obligations.obligations, hdfgValueKey(encodedBuild.state.hdfg), "selftest-cir", fullEvidence)
    if fullAttestation.complete == false || fullAttestation.verified == false || fullAttestation.status != AttestationStatus::FullyVerified:
        failures = [...failures, "full evidence did not produce a fully verified attestation"]
    partialEvidence := <targetArtifact: "target-artifact", translationValidation: "translation-validation", verificationKernel: "">
    partialAttestation := artifactAttestationOfWithEvidence("selftest-compiler", encodedBuild.closureIdentity, encodedBuild.targetProfile, encodedBuild.mapping, encodedBuild.mappingReceipt, encodedBuild.encodingInput, encodedBuild.verification, encodedBuild.obligations.obligations, hdfgValueKey(encodedBuild.state.hdfg), "selftest-cir", partialEvidence)
    if partialAttestation.complete == true || partialAttestation.status != AttestationStatus::TranslationValidated:
        failures = [...failures, "missing verification-kernel did not produce translation-validated status"]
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
    for unresolvedFunction in 0..sequenceCount(build.state.types.preGraph.functions):
        if strcmp(internedString(&build.state, build.state.types.preGraph.functions[unresolvedFunction].name), "main") == 0:
            unresolvedMain = unresolvedFunction
    if unresolvedMain >= 0:
        unresolvedCache: PointerAnalysisCache, mut = newPreparedPointerAnalysisCache(&build.state)
        unresolvedDeterminism := propertyDeterminismFactsOf(&mut unresolvedCache, &build.state, &unresolvedGraph)
        if unresolvedMain < sequenceCount(unresolvedDeterminism) && unresolvedDeterminism[unresolvedMain].status != PropertyDeterminism::Unknown:
            failures = [...failures, "determinism ignored a Call node with no resolved call edge"]
        unresolvedResources := propertyResourceFactsOf(&mut unresolvedCache, &build.state, &unresolvedGraph)
        if unresolvedMain < sequenceCount(unresolvedResources) && unresolvedResources[unresolvedMain].bound == PropertyResourceBound::Bounded:
            failures = [...failures, "resource analysis ignored a Call node with no resolved call edge"]
        unresolvedPurity := graphPurityOf(&mut unresolvedCache, &build.state, &unresolvedGraph)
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
    staleInput := encodingInputOf(&mut build.state, &build.source, build.closureIdentity, build.mapping, staleReceipt, build.existence, build.typePost)
    if staleInput.mappingReceipt.verified:
        failures = [...failures, "encoding accepted a stale mapping receipt"]
    // Enum construction and sequence lowering exercise the lowering path with
    // pre-registered lambdas, type rows, node source spans and source ordering.
    complexState: CompilerState, mut = emptyCompilerState()
    complexName := internString(&mut complexState, "main")
    complexText := "enum Color:\n    | Red\n    | Green(int)\n\nfn main() -> int:\n    c := Color::Green(3)\n    values := [1, 2]\n    match c:\n        | Color::Green(v) => return v\n        | Color::Red => return 0\n"
    complexBuild := buildProject(complexState, complexName, [<path: "selftest_mapping_complex.cr", text: complexText>], [])
    if complexBuild.completeness.hdfgComplete == false:
        failures = [...failures, "complex lowering did not complete the HDFG"]
    seenSource := false
    invalidSource := false
    for source in complexBuild.state.hdfgDerived.nodeSources:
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
    complexEncoded := encodeArgumentGraph(&mut complexBuild.state, complexBuild.typePost)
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
    complexInput := encodingInputOf(&mut complexBuild.state, &complexBuild.source, complexBuild.closureIdentity, complexBuild.mapping, complexBuild.mappingReceipt, complexBuild.existence, complexBuild.typePost)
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
    for phiPosition in 0..sequenceCount(phiBuild.state.hdfg.nodes):
        if phiBuild.state.hdfg.nodes[phiPosition].operation == IROp::Phi:
            phiNode = phiPosition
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
    for purityIndex in 0..sequenceCount(purityBuild.state.types.preGraph.functions):
        if purityIndex >= sequenceCount(purityBuild.property.functionPurity):
            break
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
    for recursionFunction in 0..sequenceCount(recursionBuild.state.types.preGraph.functions):
        if strcmp(internedString(&recursionBuild.state, recursionBuild.state.types.preGraph.functions[recursionFunction].name), "ping") == 0:
            pingIndex = recursionFunction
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
