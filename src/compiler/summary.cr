// === summary.cr ===
// Error-set derivation (§11.4): the effect a body can propagate.
//
// The rules are short and they compose in one direction: a body's effect is the union of the effects of
// the calls it makes and the errors it returns, minus what its `catch` clauses handle, plus the errors
// those handlers can raise. Subtracting is the only non-monotone step, and it happens locally at the
// `catch` that performs it — never inside the call-graph iteration, which stays a plain union.
//
// ── Worked example ──
//
// The three rules compose as follows on a small program. `E(f)` is `f`'s summary.
//
//   fn read() -> string:
//       return Err "missing"
//
//   fn load() -> string:
//       read()
//
//   fn safe() -> string:
//       load()
//       catch: | "missing" => "default"
//
// `read` returns one base error value, so
//
//   E(read) = { value(Finite["missing"]) | Closed }
//
// `load` calls `read` and has no catch, so the call's effect is the whole summary:
//
//   E(load) = { value(Finite["missing"]) | Closed }
//
// `safe` calls `load`, then handles `"missing"`:
//
//   covered("missing")          = Finite["missing"]
//   E(load) ∖ covered           = { }              -- the base member is covered exactly
//   handler                     = { }              -- returning a literal contributes nothing
//   E(safe)                     = { }              -- nothing escapes
//
// The subtraction is exact because the error value is a string literal: `Finite["missing"]` covers
// `Finite["missing"]`. Had the callee returned an error of unknown value (`return Err something`), the member
// would be `value(Top)`, no pattern except a wildcard covers `Top`, and `E(safe)` would keep it.
//
// Mutual recursion stays inside one component:
//
//   fn a(): b(); return Err ErrorA
//   fn b(): a(); return Err ErrorB
//
//   components (callee first): [{a, b}]        -- one component, because each reaches the other
//   round 1: E(a) = E(b) ∪ {ErrorA} = {ErrorA}  -- E(b) starts empty (bottom)
//            E(b) = E(a) ∪ {ErrorB} = {ErrorA, ErrorB}
//   round 2: E(a) = {ErrorA, ErrorB}; E(b) unchanged
//   round 3: no change -> fixed point
//
// The rows only ever grow, which is why the component loop terminates; and the starting value must be empty, not
// `Top`, or the first union would absorb everything and no iteration could refine it.

// The value domains here are approximations of the *error values*, and every approximation errs toward a
// larger domain: a string literal is exactly that one value, a qualified variant is that variant with an
// unknown payload, and anything the resolver cannot pin down is `Top`. A larger domain means less can be
// subtracted, which keeps the derivation sound.

// A variant domain identified by its owning declaration, so two enums that share a variant name stay distinct.
fn enumVariantDomainOf(declaration: int, name: int) -> ValueDomain:
    return ValueDomain::Enum(<variants: [<declaration: declaration, name: name, payload: [ValueDomain::Top]>]>)

// The domain a `catch` pattern covers. Only forms that identify a value exactly take part: a wildcard or a
// binding covers everything, a string literal covers that value, and a qualified variant covers that variant of
// that enum. An unqualified variant is left as `Top` (covers nothing): its enum comes from the scrutinee's type,
// which this stage does not have, and guessing by name could subtract an error the arm never handled.
@[!pub]
fn patternCoveredDomain(state: &CompilerState, context: ResolutionContext, pattern: PatternNode) -> ValueDomain:
    return match pattern:
        | PatternNode::Wildcard(<span: span>) => ValueDomain::All
        | PatternNode::Bind(<span: span, name: name>) => ValueDomain::All
        | PatternNode::String(<span: span, text: text>) => ValueDomain::Finite(<values: [text]>)
        | PatternNode::Variant(<span: span, qualifier: qualifier, name: name, payload: payload>) =>
            // An unqualified variant names its enum through the scrutinee's type, not through the scope, so it
            // cannot be resolved here; covering nothing is the sound choice.
            match qualifier:
                | -1 => ValueDomain::Top
                | found =>
                    match findSymbolInChain(state, found, context.scopes):
                        | none => ValueDomain::Top
                        | declaration => enumVariantDomainOf(declaration, name)
        | PatternNode::Or(<span: span, alternatives: alternatives>) => unionPatternDomains(state, context, alternatives)
        | _ => ValueDomain::Top

fn unionPatternDomains(state: &CompilerState, context: ResolutionContext, alternatives: [PatternNode]) -> ValueDomain:
    combined: ValueDomain, mut = ValueDomain::Finite(<values: []>)
    for alternative in alternatives:
        combined = unionDomains(combined, patternCoveredDomain(state, context, alternative))
    return combined

// The constructor a qualified path names: `Enum::Variant` where `Enum` resolves to an enum declaration. Anything
// else (a base value, an unknown name, an unqualified path) has no constructor identity.
fn constructorRefOf(state: &CompilerState, context: ResolutionContext, segments: [int]) -> ConstructorRef?:
    if sequenceCount(segments) < 2:
        return none
    return match findSymbolInChain(state, segments[0], context.scopes):
        | none => none
        | declaration =>
            match state.bindings.symbols[declaration].kind:
                | SymKind::Enum => <declaration: declaration, variant: lastItemOr(segments, segments[0])>
                | _ => none

// ── Body effects ──

// The effect a node can propagate out of the enclosing function.
//
// Composition is union plus the local subtraction at `catch`. `go` contributes nothing: a task's errors reach
// the parent through `await`, not by starting it. `await` contributes the awaited expression's effect, because
// waiting is where the task's unhandled errors join the current function.
@[!pub]
fn bodyEffect(state: &CompilerState, context: ResolutionContext, node: AstNode) -> EffectRow:
    return match node:
        | AstNode::Call(<span: span, callee: callee, arguments: arguments>) =>
            unionEffects(calleeEffect(state, context, callee), bodyEffects(state, context, arguments)).row
        | AstNode::Return(<span: span, value: value, errored: errored>) =>
            match errored:
                | true => returnedErrorEffect(state, context, value)
                | false => bodyEffectOptional(state, context, value)
        | AstNode::Catch(<span: span, body: body, arms: arms>) =>
            catchEffect(state, context, body, arms)
        | AstNode::Block(<span: span, statements: statements>) =>
            bodyEffects(state, context, statements)
        | AstNode::Await(<span: span, value: value>) =>
            bodyEffect(state, context, value)
        | AstNode::Go(<span: span, body: body>) =>
            emptyEffect()
        | AstNode::Binary(<span: span, left: left, right: right, operator: operator>) =>
            unionEffects(bodyEffect(state, context, left), bodyEffect(state, context, right)).row
        | AstNode::Assign(<span: span, target: target, value: value>) =>
            unionEffects(bodyEffect(state, context, target), bodyEffect(state, context, value)).row
        | AstNode::Unary(<span: span, operator: operator, operand: operand, mutable: mutable>) =>
            bodyEffect(state, context, operand)
        | AstNode::If(<span: span, condition: condition, binding: binding, thenBranch: thenBranch, elseBranch: elseBranch>) =>
            unionEffects( unionEffects(bodyEffect(state, context, condition), bodyEffect(state, context, thenBranch)).row, bodyEffectOptional(state, context, elseBranch), ).row
        | AstNode::Match(<span: span, scrutinee: scrutinee, arms: arms, exhaustive: exhaustive>) =>
            matchArmEffects(state, context, scrutinee, arms)
        | AstNode::Loop(<span: span, body: body>) =>
            bodyEffect(state, context, body)
        | AstNode::While(<span: span, condition: condition, body: body>) =>
            unionEffects(bodyEffect(state, context, condition), bodyEffect(state, context, body)).row
        | AstNode::For(<span: span, pattern: pattern, source: source, body: body>) =>
            unionEffects(bodyEffect(state, context, source), bodyEffect(state, context, body)).row
        | AstNode::Unsafe(<span: span, body: body>) =>
            bodyEffect(state, context, body)
        | AstNode::Lambda(<span: span, parameters: parameters, result: result, body: body>) =>
            // A lambda's body runs when it is called, not where it is written.
            emptyEffect()
        | AstNode::Primitive(<span: span, kind: kind, arguments: arguments>) =>
            bodyEffects(state, context, arguments)
        | AstNode::Directive(<span: span, kind: kind, argument: argument>) =>
            emptyEffect()
        | AstNode::Quantified(<span: span, universal: universal, name: name, nameSpan: nameSpan, type: type, body: body>) =>
            // A spec expression is evaluated by the verifier, not by the program.
            emptyEffect()
        | AstNode::Tuple(<span: span, elements: elements>) =>
            bodyEffects(state, context, elements)
        | AstNode::Sequence(<span: span, elements: elements>) =>
            bodyEffects(state, context, elements)
        | AstNode::Spread(<span: span, value: value>) =>
            bodyEffect(state, context, value)
        | AstNode::Index(<span: span, object: object, index: index, optional: optional>) =>
            unionEffects(bodyEffect(state, context, object), bodyEffect(state, context, index)).row
        | AstNode::Field(<span: span, object: object, name: name, optional: optional>) =>
            bodyEffect(state, context, object)
        | AstNode::Coalesce(<span: span, left: left, right: right>) =>
            unionEffects(bodyEffect(state, context, left), bodyEffect(state, context, right)).row
        | AstNode::Pipeline(<span: span, left: left, right: right>) =>
            unionEffects(bodyEffect(state, context, left), bodyEffect(state, context, right)).row
        | AstNode::Compose(<span: span, left: left, right: right>) =>
            unionEffects(bodyEffect(state, context, left), bodyEffect(state, context, right)).row
        | AstNode::Imply(<span: span, left: left, right: right>) =>
            emptyEffect()
        | AstNode::Range(<span: span, start: start, end: end, inclusive: inclusive>) =>
            unionEffects(bodyEffect(state, context, start), bodyEffect(state, context, end)).row
        | AstNode::Yield(<span: span, value: value>) =>
            bodyEffectOptional(state, context, value)
        | AstNode::Let(<span: span, binding: binding, declaredType: declaredType, mutable: mutable, tags: tags, value: value>) =>
            bodyEffect(state, context, value)
        | AstNode::Projection(<span: span, base: base, members: members>) =>
            bodyEffect(state, context, base)
        | AstNode::Update(<span: span, base: base, entries: entries>) =>
            updateEntryEffects(state, context, base, entries)
        | AstNode::Mapping(<span: span, entries: entries>) =>
            updateEntriesOnly(state, context, entries)
        | AstNode::RelationValue(<span: span, entries: entries>) =>
            updateEntriesOnly(state, context, entries)
        | _ => emptyEffect()

fn bodyEffectOptional(state: &CompilerState, context: ResolutionContext, node: AstNode?) -> EffectRow:
    return match node:
        | none => emptyEffect()
        | found => bodyEffect(state, context, found)

fn bodyEffects(state: &CompilerState, context: ResolutionContext, nodes: [AstNode]) -> EffectRow:
    combined: EffectRow, mut = emptyEffect()
    for node in nodes:
        combined = unionEffects(combined, bodyEffect(state, context, node)).row
    return combined

// `return Err value`: the error value's domain enters the row as one member.
fn returnedErrorEffect(state: &CompilerState, context: ResolutionContext, value: AstNode?) -> EffectRow:
    return match value:
        | none => topEffect()
        | found =>
            match found:
                | AstNode::String(<span: span, text: text>) =>
                    <members: [effectValue(ValueDomain::Finite(<values: [text]>))], tail: RowTail::Closed>
                | AstNode::Path(<span: span, segments: segments>) =>
                    // A qualified variant contributes that constructor with an unknown payload; a base value or an
                    // unresolvable path contributes `Top`, because its type is not known at this stage.
                    match constructorRefOf(state, context, segments):
                        | none => topEffect()
                        | constructor => <members: [effectMember(constructor, ValueDomain::Top)], tail: RowTail::Closed>
                | _ => topEffect()

// A call's effect: the callee's summary when its target is a known function, `Top` otherwise. A target known
// only by name has no summary yet, and pretending it has none would drop its errors.
fn calleeEffect(state: &CompilerState, context: ResolutionContext, callee: AstNode) -> EffectRow:
    return match callTargetSymbol(state, context, callee):
        | none => topEffect()
        | symbol =>
            // A symbol with a recorded body scope is a function whose summary the iteration owns: its current row
            // is read even while it is still empty, because empty is the correct starting point of the fixpoint.
            // Any other target (an imported name, a module, a type) has no summary this stage can produce, so its
            // effect is unknown rather than empty.
            match functionScopeOf(state, symbol):
                | none => topEffect()
                | entry =>
                    if symbol < sequenceCount(state.property.functionEffects):
                        return state.property.functionEffects[symbol].row
                    return topEffect()

// The symbol a callee names, or `none` when the target is not a declaration this stage can see. The rules
// match the call-edge recording: a bare name or a qualified name resolves; a construction does not.
fn callTargetSymbol(state: &CompilerState, context: ResolutionContext, callee: AstNode) -> int?:
    return match callee:
        | AstNode::Ident(<span: span, name: name>) => findSymbolInChain(state, name, context.scopes)
        | AstNode::Path(<span: span, segments: segments>) =>
            match sequenceCount(segments):
                | 0 => none
                | _ => findSymbolInChain(state, segments[0], context.scopes)
        | AstNode::FunctionRef(<span: span, name: name>) => findSymbolInChain(state, name, context.scopes)
        | _ => none

// `expr catch: | pattern => handler`:
//
//   (effect of expr minus what the patterns cover) union (effects of the handlers)
//
// The subtraction runs once per arm in source order, so an arm that handles a subset narrows for the next arm.
// Handler effects are added back, because a recovery branch can itself fail.
fn catchEffect(state: &CompilerState, context: ResolutionContext, body: AstNode, arms: [CatchArm]) -> EffectRow:
    remaining: EffectRow, mut = bodyEffect(state, context, body)
    handlers: EffectRow, mut = emptyEffect()
    for arm in arms:
        covered := patternCoveredDomain(state, context, arm.pattern)
        remaining = subtractEffect(remaining, covered).row
        handlers = unionEffects(handlers, bodyEffect(state, context, arm.body)).row
    return unionEffects(remaining, handlers).row

fn matchArmEffects(state: &CompilerState, context: ResolutionContext, scrutinee: AstNode, arms: [MatchArm]) -> EffectRow:
    combined: EffectRow, mut = bodyEffect(state, context, scrutinee)
    for arm in arms:
        combined = unionEffects(combined, bodyEffectOptional(state, context, arm.guard)).row
        combined = unionEffects(combined, bodyEffect(state, context, arm.body)).row
    return combined

fn updateEntryEffects(state: &CompilerState, context: ResolutionContext, base: AstNode, entries: [UpdateEntry]) -> EffectRow:
    combined: EffectRow, mut = bodyEffect(state, context, base)
    for entry in entries:
        combined = unionEffects(combined, updateKeyEffect(state, context, entry.key)).row
        combined = unionEffects(combined, bodyEffect(state, context, entry.value)).row
    return combined

fn updateEntriesOnly(state: &CompilerState, context: ResolutionContext, entries: [UpdateEntry]) -> EffectRow:
    combined: EffectRow, mut = emptyEffect()
    for entry in entries:
        combined = unionEffects(combined, updateKeyEffect(state, context, entry.key)).row
        combined = unionEffects(combined, bodyEffect(state, context, entry.value)).row
    return combined

fn updateKeyEffect(state: &CompilerState, context: ResolutionContext, key: UpdateKey) -> EffectRow:
    return match key:
        | UpdateKey::DynamicKey(<expr: expression>) => bodyEffect(state, context, expression)
        | _ => emptyEffect()

// ── Function summaries ──

// Compute and store the summary of every function whose body scope resolution recorded.
//
// A function's summary is its body's effect. The pass is a single sweep in symbol order, so a summary can be
// read by a later function in the same sweep; recursion and mutual recursion are handled by `iterateSummaries`
// afterwards, which is the only place that repeats.
@[!pub]
fn summarizeAllFunctions(state: &mut CompilerState) -> [Diagnostic]:
    diagnostics: [Diagnostic], mut = []
    for entry in state.bindings.functionScopes:
        diagnostics = [...diagnostics, ...summarizeFunction(state, entry)]
    return diagnostics

fn summarizeFunction(state: &mut CompilerState, entry: FunctionScope) -> [Diagnostic]:
    declaration := match state.bindings.symbols[entry.symbol].declaration:
        | none => return []
        | found => found
    return match declaration:
        | AstNode::Function(<span: span, labels: labels, name: name, receiver: receiver, parameters: parameters, result: result, body: body>) =>
            context: ResolutionContext = <caller: entry.symbol, scopes: [entry.moduleScope, entry.scope], inSpec: false>
            // The row is computed before the table is written: `bodyEffect` reads the summaries of callees, so
            // computing it while holding the table mutably would alias the same state.
            row := bodyEffectOptional(state, context, body)
            storeFunctionEffect(state, entry.symbol, <row: row, constraints: []>)
            []
        | _ => []

fn storeFunctionEffect(state: &mut CompilerState, symbol: int, scheme: EffectScheme):
    // A function's slot starts at the bottom (the empty row), not `Top`: `Top` absorbs every union, so a not-yet-summarized
    // callee in a recursive component would freeze its callers at `Top` and no iteration could refine them.
    while sequenceCount(state.property.functionEffects) <= symbol:
        state.property.functionEffects = [...state.property.functionEffects, <row: emptyEffect(), constraints: []>]
    state.property.functionEffects = replaceItem(state.property.functionEffects, symbol, scheme)

// Recompute summaries until they stop changing. Returns whether the pass reached a fixed point.
//
// This is a plain union iteration: the only non-monotone step in the derivation is `catch` subtraction, and it
// already happened inside each body, so iterating the summaries cannot oscillate. A function whose summary
// still changes pulls its callers forward; when nothing changes the pass has reached the least fixed point.
//
// Not converging is a compiler-internal condition, so it is reported as a boolean rather than as a source
// diagnostic: there is no source position that could be blamed for it.
@[!pub]
fn iterateSummaries(state: &mut CompilerState, rounds: int) -> bool:
    round: int, mut = 0
    while round < rounds:
        before := summaryFingerprint(state)
        summarizeAllFunctions(state)
        after := summaryFingerprint(state)
        if before == after:
            return true
        round += 1
    return false


// ── Call graph order ──

// Adjacency of the call graph: caller symbol -> the callees it names. An edge whose target is only a name
// has no entry, because there is no function to order; a self edge is kept, since recursion is the case that
// needs the component iteration.
@[!pub]
fn callAdjacency(state: &CompilerState) -> [[int]]:
    adjacency: [[int]], mut = []
    symbolIndex: int, mut = 0
    while symbolIndex < sequenceCount(state.bindings.symbols):
        adjacency = [...adjacency, []]
        symbolIndex += 1
    for edge in state.bindings.callEdges:
        if edge.caller < 0 || edge.caller >= sequenceCount(adjacency):
            next
        match edge.callee:
            | none =>
                next
            | callee =>
                adjacency = replaceItem(adjacency, edge.caller, addNeighbour(adjacency[edge.caller], callee))
    return adjacency

fn addNeighbour(neighbours: [int], callee: int) -> [int]:
    if containsInt(neighbours, callee):
        return neighbours
    return [...neighbours, callee]

// Tarjan's algorithm, iteratively over an explicit component record.
//
// The order Tarjan emits components in is exactly what summarization needs: a component is emitted after every
// component reachable from it, and edges point from caller to callee, so callees are summarized before their
// callers without any extra topological sort.
type TarjanState = <
    index: [int]
    low: [int]
    onStack: [bool]
    stack: [int]
    counter: int
    components: [[int]]
>

@[!pub]
fn stronglyConnectedComponents(state: &CompilerState) -> [[int]]:
    adjacency := callAdjacency(state)
    nodes := sequenceCount(adjacency)
    traversal: TarjanState, mut = emptyTarjan(nodes)
    node: int, mut = 0
    while node < nodes:
        if traversal.index[node] == -1:
            traversal = visitComponent(traversal, adjacency, node)
        node += 1
    return traversal.components

fn emptyTarjan(nodes: int) -> TarjanState:
    indices: [int], mut = []
    lows: [int], mut = []
    flags: [bool], mut = []
    position: int, mut = 0
    while position < nodes:
        indices = [...indices, -1]
        lows = [...lows, 0]
        flags = [...flags, false]
        position += 1
    return <
        index: indices
        low: lows
        onStack: flags
        stack: []
        counter: 0
        components: []
    >

fn visitComponent(traversal: TarjanState, adjacency: [[int]], node: int) -> TarjanState:
    started := traversal... {
        index: setIndex(traversal.index, node, traversal.counter)
        low: setIndex(traversal.low, node, traversal.counter)
        counter: traversal.counter + 1
        stack: [...traversal.stack, node]
        onStack: setFlag(traversal.onStack, node, true)
    }
    afterChildren: TarjanState, mut = started
    for neighbour in adjacency[node]:
        if afterChildren.index[neighbour] == -1:
            afterChildren = visitComponent(afterChildren, adjacency, neighbour)
            afterChildren = afterChildren... { low: setIndex(afterChildren.low, node, minInt(afterChildren.low[node], afterChildren.low[neighbour])) }
        else:
            if afterChildren.onStack[neighbour]:
                afterChildren = afterChildren... { low: setIndex(afterChildren.low, node, minInt(afterChildren.low[node], afterChildren.index[neighbour])) }
    if afterChildren.low[node] != afterChildren.index[node]:
        return afterChildren
    return closeComponent(afterChildren, node)

// Pop the component whose root is `root`. Nodes above it on the stack belong to the same component, and they
// are removed here so they cannot be claimed twice.
fn closeComponent(traversal: TarjanState, root: int) -> TarjanState:
    popped: [int], mut = []
    remaining: [int], mut = traversal.stack
    onStack: [bool], mut = traversal.onStack
    closed: bool, mut = false
    while closed == false && sequenceCount(remaining) > 0:
        last := sequenceCount(remaining) - 1
        member := remaining[last]
        remaining = dropLastItem(remaining)
        onStack = setFlag(onStack, member, false)
        popped = [...popped, member]
        if member == root:
            closed = true
    return traversal... {
        stack: remaining
        onStack: onStack
        components: [...traversal.components, popped]
    }

fn setIndex(values: [int], position: int, value: int) -> [int]:
    return replaceItem(values, position, value)

fn setFlag(values: [bool], position: int, value: bool) -> [bool]:
    return replaceItem(values, position, value)

fn minInt(left: int, right: int) -> int:
    if left < right:
        return left
    return right

// ── Ordered summarization ──

// Summarize every function in component order.
//
// Components arrive callee-first (Tarjan emits a component after every component reachable from it, and edges
// point caller -> callee), so a function is summarized only after everything it calls has its summary. Within a
// component the functions are mutually recursive, so its members are iterated until their rows stop changing;
// the iteration is a union, which is monotone and therefore terminates.
//
// This replaces "repeat the whole program until stable" with "repeat one component until stable", so work is
// proportional to the recursion that actually exists instead of to the program twice over.
@[!pub]
fn summarizeInComponentOrder(state: &mut CompilerState, rounds: int) -> bool:
    components := stronglyConnectedComponents(state)
    for component in components:
        if summarizeComponent(state, component, rounds) == false:
            return false
    return true

fn summarizeComponent(state: &mut CompilerState, component: [int], rounds: int) -> bool:
    round: int, mut = 0
    while round < rounds:
        before := componentFingerprint(state, component)
        summarizeComponentOnce(state, component)
        after := componentFingerprint(state, component)
        if before == after:
            return true
        round += 1
    return false

fn summarizeComponentOnce(state: &mut CompilerState, component: [int]):
    for symbol in component:
        summarizeSymbol(state, symbol)

// Summarize one symbol if it is a function this stage knows how to summarize. A symbol without a recorded body
// scope is not a function body (a type, a module), so it keeps the `Top` slot written when the table was grown.
fn summarizeSymbol(state: &mut CompilerState, symbol: int):
    entry := match functionScopeOf(state, symbol):
        | none => return
        | found => found
    summarizeFunction(state, entry)

fn functionScopeOf(state: &CompilerState, symbol: int) -> FunctionScope?:
    for entry in state.bindings.functionScopes:
        if entry.symbol == symbol:
            return entry
    return none

fn componentFingerprint(state: &CompilerState, component: [int]) -> string:
    pieces: [string], mut = []
    for symbol in component:
        if symbol < sequenceCount(state.property.functionEffects):
            pieces = [...pieces, effectFingerprint(state.property.functionEffects[symbol].row)]
        else:
            pieces = [...pieces, "|none"]
    return joinPieces(pieces)

// ── Fingerprints ──
//
// A comparable value for "did anything change". Rows are compared by their printed form, which is stable for the
// same graph and changes whenever a member, a payload or a tail changes.

fn summaryFingerprint(state: &CompilerState) -> string:
    pieces: [string], mut = []
    for scheme in state.property.functionEffects:
        pieces = [...pieces, effectFingerprint(scheme.row)]
    return joinPieces(pieces)

fn effectFingerprint(row: EffectRow) -> string:
    pieces: [string], mut = []
    for member in row.members:
        pieces = [...pieces, memberFingerprint(member)]
    pieces = [...pieces, tailFingerprint(row.tail)]
    return joinPieces(pieces)

fn memberFingerprint(member: EffectMember) -> string:
    constructor := match member.constructor:
        | none => "value"
        | found => "c" + intStr(found.declaration) + "." + intStr(found.variant)
    return constructor + ":" + domainFingerprint(member.payload) + ";"

fn tailFingerprint(tail: RowTail) -> string:
    return match tail:
        | RowTail::Closed => "|"
        | RowTail::Top => "|top"
        | RowTail::Variable(<variable: identifier>) => "|v" + intStr(identifier)

fn domainFingerprint(domain: ValueDomain) -> string:
    return match domain:
        | ValueDomain::Top => "top"
        | ValueDomain::All => "all"
        | ValueDomain::Base(<typeName: name>) => "base" + intStr(name)
        | ValueDomain::Finite(<values: values>) => "fin" + intStr(sequenceCount(values))
        | ValueDomain::Enum(<variants: variants>) => "enum" + variantFingerprint(variants)

fn variantFingerprint(variants: [VariantDomain]) -> string:
    pieces: [string], mut = []
    for variant in variants:
        pieces = [...pieces, intStr(variant.declaration) + "." + intStr(variant.name) + "/" + intStr(sequenceCount(variant.payload))]
    return joinPieces(pieces)

// ── purity ──

// Annotate each function record with purity derived from its effect summary: closed row with no members. A record whose symbol
// cannot be located by span keeps the conservative `false`.
@[!pub]
fn annotateFunctionPurity(state: &mut CompilerState):
    purity: [bool], mut = []
    index: int, mut = 0
    for record in state.types.preGraph.functions:
        pure := match record.span:
            | none => false
            | found => symbolPurityAt(state, found)
        purity = [...purity, pure]
        index += 1
    state.property.functionPurity = purity

fn symbolPurityAt(state: &CompilerState, span: Span) -> bool:
    symbolIndex: int, mut = 0
    for entry in state.bindings.symbols:
        matched := match entry.span:
            | none => false
            | found =>
                match found.start.file == span.start.file:
                    | false => false
                    | true =>
                        match found.start.line == span.start.line:
                            | false => false
                            | true => found.start.column == span.start.column
        if matched:
            return effectIsPure(state, symbolIndex)
        symbolIndex += 1
    return false

fn effectIsPure(state: &CompilerState, symbol: int) -> bool:
    if symbol >= sequenceCount(state.property.functionEffects):
        return false
    scheme := state.property.functionEffects[symbol]
    closed := match scheme.row.tail:
        | RowTail::Closed => true
        | _ => false
    return closed && sequenceCount(scheme.row.members) == 0
