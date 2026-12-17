// === mapping.cr ===
// The mapping layer over a completed HDFG and a target profile. This first
// implementation uses the target's default execution domain ("cpu"): every
// region is mapped automatically, and a target that does not provide the
// domain produces a non-executable node rather than a fabricated placement.

fn targetHasExecutionDomain(target: TargetProfile, domain: string) -> bool:
    for available in target.executionDomains:
        if strcmp(available, domain) == 0:
            return true
    return false

fn mappingDefaultDomain() -> string:
    return "cpu"

fn mappingRegionOwner(hdfg: &Hdfg, regionStart: int) -> int?:
    // Function ranges are contiguous and ordered by their start node. A binary
    // search keeps every variable/region ownership query logarithmic instead of
    // scanning all ~1200 compiler functions.
    low: int, mut = 0
    high: int, mut = sequenceCount(hdfg.dataflowFunctionStarts) - 1
    while low <= high:
        middle := (low + high) / 2
        start := hdfg.dataflowFunctionStarts[middle]
        size := 0
        if middle < sequenceCount(hdfg.dataflowFunctionCounts):
            size = hdfg.dataflowFunctionCounts[middle]
        if regionStart < start:
            high = middle - 1
        else if regionStart >= start + size:
            low = middle + 1
        else:
            return middle
    return none

// Extract execution-domain constraints from function labels. The label forms
// follow the syntax contract: bare = prefer, '-' = avoid, '!' = require and
// '!-' = forbid.
fn graphFunctionDomainsOf(state: &CompilerState) -> [FunctionDomainConstraint]:
    constraints: [FunctionDomainConstraint], mut = []
    functionIndex: int, mut = 0
    for info in state.types.preGraph.functions:
        for label in info.labels:
            match label:
                | AstNode::Label(<span: span, name: name, forced: forced, negative: negative, arguments: arguments>) =>
                    if streq(internedString(state, name), "executionDomain") == 0:
                        next
                    if sequenceCount(arguments) != 1:
                        next
                    domain := internedString(state, arguments[0])
                    kind := match forced:
                        | true => match negative:
                            | true => DomainConstraintKind::Forbid
                            | false => DomainConstraintKind::Require
                        | false => match negative:
                            | true => DomainConstraintKind::Avoid
                            | false => DomainConstraintKind::Prefer
                    constraints = [...constraints, <functionIndex: functionIndex, domain: domain, kind: kind>]
                | _ => next
        functionIndex += 1
    return constraints

type MappingChoice = <
    domain: string
    status: MappingStatus
    capability: bool
>

fn mappingConstraintOf(graph: &GraphFacts, functionIndex: int, kind: DomainConstraintKind, domain: string) -> bool:
    for constraint in graph.functionDomains:
        if constraint.functionIndex != functionIndex:
            next
        if constraint.kind != kind:
            next
        if strcmp(constraint.domain, domain) == 0:
            return true
    return false

// Positive and negative constraints on the same domain cannot both hold. Two
// distinct mandatory domains also cannot both be honored by one region.
fn mappingConstraintConflict(graph: &GraphFacts, functionIndex: int) -> bool:
    requiredDomain: string, mut = ""
    for constraint in graph.functionDomains:
        if constraint.functionIndex != functionIndex:
            next
        if constraint.kind == DomainConstraintKind::Require:
            if strlen(requiredDomain) == 0:
                requiredDomain = constraint.domain
            else if strcmp(requiredDomain, constraint.domain) != 0:
                return true
        positive := constraint.kind == DomainConstraintKind::Prefer || constraint.kind == DomainConstraintKind::Require
        opposite := DomainConstraintKind::Avoid
        if positive:
            opposite = DomainConstraintKind::Forbid
        else:
            opposite = DomainConstraintKind::Require
        for other in graph.functionDomains:
            if other.functionIndex != functionIndex:
                next
            if strcmp(other.domain, constraint.domain) != 0:
                next
            if other.kind == opposite:
                return true
    return false

fn mappingFirstDomainOf(graph: &GraphFacts, functionIndex: int, kind: DomainConstraintKind) -> string:
    for constraint in graph.functionDomains:
        if constraint.functionIndex == functionIndex && constraint.kind == kind && strlen(constraint.domain) > 0:
            return constraint.domain
    return ""

fn mappingFirstLegalDomain(graph: &GraphFacts, target: TargetProfile, functionIndex: int, avoidDomain: string) -> string:
    for domain in target.executionDomains:
        if strlen(domain) == 0:
            next
        if strcmp(domain, avoidDomain) == 0:
            next
        if mappingConstraintOf(graph, functionIndex, DomainConstraintKind::Forbid, domain) == false:
            return domain
    return ""

fn mappingDefaultChoice(target: TargetProfile) -> MappingChoice:
    defaultDomain := mappingDefaultDomain()
    if targetHasExecutionDomain(target, defaultDomain):
        return <domain: defaultDomain, status: MappingStatus::Automatic, capability: true>
    if sequenceCount(target.executionDomains) > 0:
        return <domain: target.executionDomains[0], status: MappingStatus::Automatic, capability: true>
    return <domain: defaultDomain, status: MappingStatus::NonExecutable, capability: false>

fn mappingChoice(graph: &GraphFacts, target: TargetProfile, functionIndex: int) -> MappingChoice:
    defaultDomain := mappingDefaultDomain()
    if mappingConstraintConflict(graph, functionIndex):
        return <domain: defaultDomain, status: MappingStatus::NonExecutable, capability: false>
    required := mappingFirstDomainOf(graph, functionIndex, DomainConstraintKind::Require)
    if strlen(required) > 0:
        if mappingConstraintOf(graph, functionIndex, DomainConstraintKind::Forbid, required):
            return <domain: required, status: MappingStatus::NonExecutable, capability: false>
        if targetHasExecutionDomain(target, required):
            return <domain: required, status: MappingStatus::Required, capability: true>
        return <domain: required, status: MappingStatus::NonExecutable, capability: false>
    if mappingConstraintOf(graph, functionIndex, DomainConstraintKind::Forbid, defaultDomain):
        alternative := mappingFirstLegalDomain(graph, target, functionIndex, "")
        if strlen(alternative) > 0:
            return <domain: alternative, status: MappingStatus::Automatic, capability: true>
        return <domain: defaultDomain, status: MappingStatus::NonExecutable, capability: false>
    preferred := mappingFirstDomainOf(graph, functionIndex, DomainConstraintKind::Prefer)
    if strlen(preferred) > 0:
        if targetHasExecutionDomain(target, preferred) && mappingConstraintOf(graph, functionIndex, DomainConstraintKind::Forbid, preferred) == false:
            return <domain: preferred, status: MappingStatus::Preferred, capability: true>
    if mappingConstraintOf(graph, functionIndex, DomainConstraintKind::Avoid, defaultDomain):
        alternative := mappingFirstLegalDomain(graph, target, functionIndex, defaultDomain)
        if strlen(alternative) > 0:
            return <domain: alternative, status: MappingStatus::Automatic, capability: true>
    if targetHasExecutionDomain(target, defaultDomain):
        return <domain: defaultDomain, status: MappingStatus::Automatic, capability: true>
    alternative := mappingFirstLegalDomain(graph, target, functionIndex, "")
    if strlen(alternative) > 0:
        return <domain: alternative, status: MappingStatus::Automatic, capability: true>
    return <domain: defaultDomain, status: MappingStatus::NonExecutable, capability: false>

fn buildMappingPlan(hdfg: &Hdfg, graph: &GraphFacts, target: TargetProfile, propertyKey: string, existenceKey: string) -> MappingPlan:
    nodes: [MappingPlanNode], mut = []
    region: int, mut = 0
    for subgraph in hdfg.subgraphs:
        owner := mappingRegionOwner(hdfg, subgraph.enter)
        choice := match owner:
            | none => mappingDefaultChoice(target)
            | some => mappingChoice(graph, target, some)
        migrationRequired := false
        match subgraph.parent:
            | none => none
            | found =>
                if found >= 0 && found < sequenceCount(nodes):
                    parentDomain := nodes[found].domain
                    if strcmp(parentDomain, choice.domain) != 0:
                        migrationRequired = true
        nodes = [...nodes, <
            region: region
            ownerFunction: owner
            regionKind: subgraph.kind
            parent: subgraph.parent
            domain: choice.domain
            status: choice.status
            migrationRequired: migrationRequired
            capability: choice.capability
        >]
        region += 1
    return <targetKey: targetProfileKey(target), propertyKey: propertyKey, existenceKey: existenceKey, nodes: nodes>

fn verifyMappingPlan(plan: MappingPlan, target: TargetProfile, hdfg: &Hdfg, graph: &GraphFacts, propertyKey: string, existenceKey: string) -> MappingReceipt:
    targetKey := targetProfileKey(target)
    problems: [string], mut = []
    if strcmp(plan.targetKey, targetKey) != 0:
        problems = [...problems, "mapping target identity mismatch"]
    if strcmp(plan.propertyKey, propertyKey) != 0:
        problems = [...problems, "mapping property identity mismatch"]
    if strcmp(plan.existenceKey, existenceKey) != 0:
        problems = [...problems, "mapping existence identity mismatch"]
    if sequenceCount(plan.nodes) != sequenceCount(hdfg.subgraphs):
        problems = [...problems, "mapping region count does not cover the HDFG"]
    region: int, mut = 0
    for node in plan.nodes:
        if node.region != region:
            problems = [...problems, "mapping region coverage is not contiguous"]
        if node.capability == false:
            problems = [...problems, "mapping domain is not available in target"]
        if region < sequenceCount(hdfg.subgraphs):
            subgraph := hdfg.subgraphs[region]
            expectedOwner := mappingRegionOwner(hdfg, subgraph.enter)
            expectedChoice := match expectedOwner:
                | none => mappingDefaultChoice(target)
                | some => mappingChoice(graph, target, some)
            if node.ownerFunction != expectedOwner || node.regionKind != subgraph.kind || node.parent != subgraph.parent:
                problems = [...problems, "mapping node does not match its HDFG region"]
            if strcmp(node.domain, expectedChoice.domain) != 0 || node.status != expectedChoice.status || node.capability != expectedChoice.capability:
                problems = [...problems, "mapping placement does not satisfy the derived choice"]
            expectedMigration := false
            match subgraph.parent:
                | none => none
                | found =>
                    if found >= 0 && found < sequenceCount(plan.nodes):
                        if strcmp(plan.nodes[found].domain, expectedChoice.domain) != 0:
                            expectedMigration = true
            if node.migrationRequired != expectedMigration:
                problems = [...problems, "mapping migration requirement does not match region placement"]
        region += 1
    verified := sequenceCount(problems) == 0
    return <planKey: mappingPlanValueKey(plan), targetKey: targetKey, verified: verified, problems: problems>
