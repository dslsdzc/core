import imports

// === resolution.cr ===
// Top-level declaration collection and name binding.
//
// This is the first stage after parsing, and it produces exactly one fact: which names exist and what
// they declare. It does not type-check, does not evaluate and does not rewrite the tree — the tree is
// values, so a use of a name is resolved by looking in these tables with the scope that is current at
// the point of use, instead of by annotating the node.
//
// Scopes are numbered: `TOP_LEVEL_SCOPE` is the single-unit form (one file, no module path), a module scope holds the
// declarations a module path owns, and each
// function body gets its own scope when its locals are collected. A name in a scope shadows the same
// name in an enclosing scope, which is why lookup takes a scope rather than searching globally.

TOP_LEVEL_SCOPE : int = 0

// Resolution context: the scope chain plus the function whose body is being walked. Carrying the caller here
// rather than storing it in the state keeps two bodies resolvable at the same time — a state field would make
// concurrent resolution mix up the call graph.
type ResolutionContext = <
    caller: int
    scopes: [int]
    inSpec: bool
>

@[!pub]
fn topLevelContext() -> ResolutionContext:
    return <caller: -1, scopes: [TOP_LEVEL_SCOPE], inSpec: false>

// Declare a name in a scope. A duplicate in the same scope is rejected, not overwritten: two
// declarations of one name are a source error, and silently keeping the later one would make the
// resolved program depend on declaration order.
@[!pub]
fn declareSymbol(state: &mut CompilerState, name: int, kind: SymKind, scope: int, declaration: AstNode?, span: Span?, isPublic: bool, isMutable: bool) -> int?:
    match findSymbol(state, name, scope):
        | none =>
            index := sequenceCount(state.bindings.symbols)
            previous: int, mut = -1
            match mutableIntMapGet(&state.scopeSymbolHeads, scope):
                | none => next
                | found => previous = found
            state.bindings.symbols = [...state.bindings.symbols, <
                name: name
                kind: kind
                typeValue: 0
                declaration: declaration
                owner: scope
                isPublic: isPublic
                isMutable: isMutable
                span: span
            >]
            // The typed symbol table keeps one type slot per symbol, in symbol order. Collection knows the name and kind; the type
            // is filled by declaration resolution (signatures for functions, named rows for types and enums).
            state.types.preGraph.symbolType = [...state.types.preGraph.symbolType, none]
            state.scopeSymbolNext = [...state.scopeSymbolNext, previous]
            mutableIntMapPut(&mut state.scopeSymbolHeads, scope, index)
            if kind == SymKind::Fn && mutableIntMapHas(&state.functionSymbolsByName, name) == false:
                mutableIntMapPut(&mut state.functionSymbolsByName, name, index)
            if kind == SymKind::Module:
                mutableIntMapPut(&mut state.moduleSymbolsByName, name, 1)
            return index
        | existing =>
            return none

// The symbol a name denotes in a scope, looking only at that scope. Callers that want shadowing walk
// outward themselves, because how far a name is visible is the caller's rule (a function body sees its
// own scope and the top level; a nested block sees its parent block as well).
// The symbol a name denotes in one scope, scanning only that scope's members.
//
// A scope's members are kept in `scopeSymbols`, so lookup cost is the size of the scope rather than the size of
// the program. Before the index existed, every name check scanned every symbol declared anywhere, which is
// quadratic on a file with many declarations.
@[!pub]
fn findSymbol(state: &CompilerState, name: int, scope: int) -> int?:
    if scope < 0:
        return none
    head: int, mut = -1
    match mutableIntMapGet(&state.scopeSymbolHeads, scope):
        | none => next
        | found => head = found
    current: int, mut = head
    while current >= 0:
        if current >= sequenceCount(state.bindings.symbols) || current >= sequenceCount(state.scopeSymbolNext):
            return none
        if state.bindings.symbols[current].name == name:
            return current
        current = state.scopeSymbolNext[current]
    return none

// Turn the construction-time scope chains into the declaration-ordered
// membership table that BindingFacts exposes. One pass over the symbols and
// reaches; no per-symbol copy of the whole scope table.
fn materializeScopeSymbols(state: &mut CompilerState):
    maxScope: int, mut = -1
    for symbol in state.bindings.symbols:
        if symbol.owner > maxScope:
            maxScope = symbol.owner
    tables: [[int]], mut = []
    for scope in 0..maxScope + 1:
        head: int, mut = -1
        match mutableIntMapGet(&state.scopeSymbolHeads, scope):
            | none => next
            | found => head = found
        reversedMembers: [int], mut = []
        current: int, mut = head
        while current >= 0:
            reversedMembers = [...reversedMembers, current]
            current = state.scopeSymbolNext[current]
        ordered: [int], mut = []
        position: int, mut = sequenceCount(reversedMembers) - 1
        while position >= 0:
            ordered = [...ordered, reversedMembers[position]]
            position -= 1
        tables = [...tables, ordered]
    state.bindings.scopeSymbols = tables

// A name from an outer scope, searched through the scope chain.
//
// The chain is a sequence of scope ids, so it is what this function takes. Every
// caller looks the name up through `context.scopes`; declaring a whole
// `ResolutionContext` and then passing the sequence in its place made the
// callee read a sequence as a record.
@[!pub]
fn findSymbolInChain(state: &CompilerState, name: int, scopes: [int]) -> int?:
    answer: int?, mut = none
    for scope in scopes:
        match findSymbol(state, name, scope):
            | none => next
            | found => answer = found
    return answer

// Whether a declaration carries `@[pub]` or `@[!pub]`. The label namespace decides visibility; the
// suggested and forced forms differ in how strongly the compiler must honour them, not in whether the
// declaration is public at all, so either form counts here.
@[!pub]
fn labelsMakePublic(state: &CompilerState, labels: [AstNode]) -> bool:
    for label in labels:
        if labelNamesPublic(state, label):
            return true
    return false

fn labelNamesPublic(state: &CompilerState, label: AstNode) -> bool:
    return match label:
        | AstNode::Label(<span: span, name: nameIndex, forced: forced, negative: negative, arguments: arguments>) =>
            negative == false && internedString(state, nameIndex) == "pub"
        | _ => false

// ── Declaration collection ──


// Collect the top-level declarations of one program into the symbol table.
//
// Every declaration kind that introduces a name is registered here; `impl` introduces none (it adds
// methods to a type's contract, not a new top-level name), and an import introduces the module name it
// binds, not the names inside the module. A duplicate is reported and the earlier declaration stays, so
// a program with two `fn parse` is diagnosed instead of silently resolved to one of them.
// Declarations of a single-unit program: everything lands in the top-level scope. Kept for callers that have no module
// path to give; `collectModuleDeclarations` is the form that distinguishes modules.
@[!pub]
fn collectDeclarations(state: &mut CompilerState, declarations: [AstNode]) -> [Diagnostic]:
    diagnostics: [Diagnostic], mut = []
    for declaration in declarations:
        diagnostics = [...diagnostics, ...collectBindingDeclaration(state, TOP_LEVEL_SCOPE, declaration)]
        collectTypeDeclaration(state, declaration)
    return diagnostics

// Binding facts of one module: names, imports and globals. Type declarations are
// collected by the type-analysis stage.
fn collectModuleBindingDeclarations(state: &mut CompilerState, project: int, modulePath: [int], declarations: [AstNode]) -> [Diagnostic]:
    scope := moduleScopeOf(state, project, modulePath)
    diagnostics: [Diagnostic], mut = []
    for declaration in declarations:
        diagnostics = [...diagnostics, ...collectBindingDeclaration(state, scope, declaration)]
    return diagnostics

// The scope a module path owns, allocating one on first use. A scope is the module's identity, so the second file that
// declares the same path lands in the same scope without any extra bookkeeping.
@[!pub]
fn moduleScopeOf(state: &mut CompilerState, project: int, modulePath: [int]) -> int:
    // A program with no module path is the single-unit form; its declarations go in the top-level scope, which is what
    // `collectDeclarations` uses and what the function-body walk expects to find them in.
    if project == 0 && sequenceCount(modulePath) == 0:
        return TOP_LEVEL_SCOPE
    for entry in state.bindings.moduleScopes:
        if entry.project == project && sameModulePath(entry.modulePath, modulePath):
            return entry.scope
    scope := openScope(state)
    state.bindings.moduleScopes = [...state.bindings.moduleScopes, <
        project: project
        modulePath: modulePath
        scope: scope
    >]
    return scope

fn resolveDeclarationItem(state: &mut CompilerState, context: ResolutionContext, declaration: AstNode) -> [Diagnostic]:
    return resolveBody(state, context, declaration)

// Type declarations of the module: aliases, enums, interfaces and impls. These
// populate TypeFacts and do not register names (binding does that).
// Pre-intern every type row that encoders will need from declarations which are
// not themselves function signatures. Encoding consumes these rows; it must not
// create new type facts after the Type fact has been committed.
@[!pub]
fn preInternEncodingTypes(state: &mut CompilerState):
    dynamicTypeRow(state)
    for info in state.types.preGraph.enums:
        namedTypeRow(state, info.name, state.lowering.currentProject)
        for variant in info.variants:
            for payload in variant.payload:
                typeIdOfTypeNode(state, payload, state.lowering.currentProject)
    for globalInfo in state.bindings.globalInfos:
        typeIdOfTypeNode(state, globalInfo.declaredType, state.lowering.currentProject)

fn collectTypeDeclarations(state: &mut CompilerState, declarations: [AstNode]):
    for declaration in declarations:
        collectTypeDeclaration(state, declaration)

fn collectBindingDeclaration(state: &mut CompilerState, scope: int, declaration: AstNode) -> [Diagnostic]:
    return match declaration:
        | AstNode::Function(<span: span, labels: labels, name: name, receiver: receiver, parameters: parameters, result: result, body: body>) =>
            registerNamed(state, scope, name, SymKind::Fn, declaration, span, labelsMakePublic(state, labels))
        | AstNode::TypeAlias(<span: span, name: name, value: value>) =>
            registerNamed(state, scope, name, SymKind::Type, declaration, span, false)
        | AstNode::EnumDecl(<span: span, name: name, variants: variants>) =>
            registerNamed(state, scope, name, SymKind::Enum, declaration, span, false)
        | AstNode::InterfaceDecl(<span: span, name: name, methods: methods>) =>
            registerNamed(state, scope, name, SymKind::Interface, declaration, span, false)
        | AstNode::ImplDecl(<span: span, target: target, contract: contract, methods: methods>) =>
            []
        | AstNode::Import(<span: span, project: project, path: path, alias: alias>) =>
            registerImport(state, scope, path, alias, span)
        | AstNode::ModuleDecl(<span: span, path: path>) =>
            []
        | AstNode::FileId(<span: span, identifier: identifier>) =>
            []
        | AstNode::Let(<span: span, binding: binding, declaredType: declaredType, mutable: mutable, tags: tags, value: value>) =>
            recordGlobal(state, binding, declaredType, mutable, span)
            registerTopLevelBinding(state, scope, binding, mutable)
        | _ =>
            []

fn collectTypeDeclaration(state: &mut CompilerState, declaration: AstNode):
    match declaration:
        | AstNode::TypeAlias(<span: span, name: name, value: value>) =>
            head := match mutableIntMapGet(&state.typeAliasesByName, name):
                | none => -1
                | found => found
            aliasIndex := sequenceCount(state.types.preGraph.typeAliases)
            state.types.preGraph.typeAliases = [...state.types.preGraph.typeAliases, <
                name: name
                project: state.lowering.currentProject
                value: value
                span: span
                typeRow: typeIdOfTypeNode(state, value, state.lowering.currentProject)
            >]
            state.typeAliasNext = [...state.typeAliasNext, head]
            mutableIntMapPut(&mut state.typeAliasesByName, name, aliasIndex)
        | AstNode::EnumDecl(<span: span, name: name, variants: variants>) =>
            enumIndex := sequenceCount(state.types.preGraph.enums)
            state.types.preGraph.enums = [...state.types.preGraph.enums, <name: name, variants: variants, genericNames: [], span: span>]
            mutableIntMapPut(&mut state.enumIndicesByName, name, enumIndex)
            ordinal: int, mut = 0
            for variant in variants:
                if mutableIntMapHas(&state.variantFirstEnumByName, variant.name) == false:
                    mutableIntMapPut(&mut state.variantFirstEnumByName, variant.name, enumIndex)
                    mutableIntMapPut(&mut state.variantFirstOrdinalByName, variant.name, ordinal)
                    mutableIntMapPut(&mut state.variantFirstArityByName, variant.name, sequenceCount(variant.payload))
                variantName := state.strings[variant.name]
                if streq(variantName, "none") == 0 || streq(variantName, "None") == 0:
                    state.noneVariantFacts = [...state.noneVariantFacts, <declaration: name, ordinal: ordinal, payloadArity: sequenceCount(variant.payload)>]
                ordinal += 1
            state.noneVariantFactsIndexed = true
        | AstNode::InterfaceDecl(<span: span, name: name, methods: methods>) =>
            state.types.preGraph.interfaces = [...state.types.preGraph.interfaces, <name: name, methods: interfaceMethodsOf(state, methods), genericNames: [], span: span>]
        | AstNode::ImplDecl(<span: span, target: target, contract: contract, methods: methods>) =>
            state.types.preGraph.implInfos = [...state.types.preGraph.implInfos, <
                traitName: typeNameOf(contract)
                typeName: typeNameOf(target)
                methodNames: methodNamesOf(methods)
                methods: methods
                project: state.lowering.currentProject
                span: span
            >]
        | _ =>
            next

fn registerNamed(state: &mut CompilerState, scope: int, name: int, kind: SymKind, declaration: AstNode, span: Span, isPublic: bool) -> [Diagnostic]:
    match declareSymbol(state, name, kind, scope, declaration, span, isPublic, false):
        | none =>
            return [diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TaAssign, "duplicate declaration of '" + internedString(state, name) + "'", span)]
        | declared => return []

// An import binds the module name, or the alias when one is written. The path itself is resolved by the
// module loader, not by this stage, so only the bound name is recorded here.
fn registerImport(state: &mut CompilerState, scope: int, path: [int], alias: int?, span: Span) -> [Diagnostic]:
    bound := match alias:
        | none => path[sequenceCount(path) - 1]
        | found => found
    match declareSymbol(state, bound, SymKind::Module, scope, none, span, true, false):
        | none =>
            return [diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TaAssign, "duplicate import of '" + internedString(state, bound) + "'", span)]
        | declared => return []

// A top-level binding declares a global. Its binding is a pattern, and only a plain name introduces a
// symbol; a destructuring binding introduces none here, because its members are resolved by the
// destructuring rules rather than by name collection.
fn registerTopLevelBinding(state: &mut CompilerState, scope: int, binding: PatternNode, mutable: bool) -> [Diagnostic]:
    return match binding:
        | PatternNode::Bind(<span: span, name: name>) =>
            match declareSymbol(state, name, SymKind::Global, scope, none, span, false, mutable):
                | none =>
                    [diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TaAssign, "duplicate declaration of '" + internedString(state, name) + "'", span)]
                | declared => []
        | _ => []

// ── Function scopes ──

// Allocate a fresh scope. Scope ids are dense and never reused, so a symbol's `owner` identifies exactly
// one lexical region for the life of the compilation; reusing ids would let a stale symbol answer a
// lookup for a region it does not belong to.
@[!pub]
fn openScope(state: &mut CompilerState) -> int:
    state.lowering.scopeCounter += 1
    return state.lowering.scopeCounter

// Declare a function's parameters and receiver in a new scope.
//
// Everything is declared before the body is walked: parameters are visible to the body and to each
// other's type expressions, so a signature that named a later parameter would otherwise resolve
// depending on walk order. The receiver is not a parameter — the enclosing `impl` binds its type — but it
// does introduce the name `this`, so it is declared in the same scope.
@[!pub]
fn declareFunctionScope(state: &mut CompilerState, functionNode: AstNode) -> <scope: int, diagnostics: [Diagnostic]>:
    return match functionNode:
        | AstNode::Function(<span: span, labels: labels, name: name, receiver: receiver, parameters: parameters, result: result, body: body>) =>
            scope := openScope(state)
            diagnostics: [Diagnostic], mut = []
            diagnostics = appendIfPresent(diagnostics, declareReceiver(state, scope, receiver))
            diagnostics = [...diagnostics, ...declareParameters(state, scope, parameters)]
            <scope: scope, diagnostics: diagnostics>
        | _ => <scope: TOP_LEVEL_SCOPE, diagnostics: []>

fn appendIfPresent(diagnostics: [Diagnostic], problem: Diagnostic?) -> [Diagnostic]:
    return match problem:
        | none => diagnostics
        | found => [...diagnostics, found]

fn declareReceiver(state: &mut CompilerState, scope: int, receiver: Receiver?) -> Diagnostic?:
    return match receiver:
        | none => none
        | found => declareSymbolProblem(state, internString(state, "this"), SymKind::Param, scope, found.span, false, "receiver")

fn declareParameters(state: &mut CompilerState, scope: int, parameters: [Parameter]) -> [Diagnostic]:
    diagnostics: [Diagnostic], mut = []
    for parameter in parameters:
        diagnostics = appendIfPresent(diagnostics, declareSymbolProblem(state, parameter.name, SymKind::Param, scope, parameter.span, false, "parameter"))
    return diagnostics

// Declare one name and turn a collision into a diagnostic. The word after "duplicate" tells the reader
// which namespace the collision is in, because a parameter and a local of the same name in one scope is
// the same failure but a different fix.
fn declareSymbolProblem(state: &mut CompilerState, name: int, kind: SymKind, scope: int, span: Span, isPublic: bool, what: string) -> Diagnostic?:
    return match declareSymbol(state, name, kind, scope, none, span, isPublic, false):
        | none => diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TaAssign, "duplicate " + what + " '" + internedString(state, name) + "'", span)
        | declared => none

// Declare the bindings a block introduces. Only plain name bindings are declared here: a destructuring
// binding introduces its members through the destructuring rules, which are their own check.
//
// A nested block gets its own scope when its body is walked; this function deliberately does not descend,
// because the bindings of an inner block must not be visible to the rest of the outer one.
@[!pub]
fn declareBlockLocals(state: &mut CompilerState, scope: int, statements: [AstNode]) -> [Diagnostic]:
    diagnostics: [Diagnostic], mut = []
    for statement in statements:
        diagnostics = appendIfPresent(diagnostics, declareLocal(state, scope, statement))
    return diagnostics

fn declareLocal(state: &mut CompilerState, scope: int, statement: AstNode) -> Diagnostic?:
    return match statement:
        | AstNode::Let(<span: span, binding: binding, declaredType: declaredType, mutable: mutable, tags: tags, value: value>) =>
            match binding:
                | PatternNode::Bind(<span: bindSpan, name: name>) =>
                    match declareSymbol(state, name, SymKind::Local, scope, none, bindSpan, false, mutable):
                        | none => diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TaAssign, "duplicate local '" + internedString(state, name) + "'", bindSpan)
                        | declared => none
                | _ => none
        | _ => none

// ── Body resolution ──

// Walk a function body and check that every name it reads is bound.
//
// The walk carries the scope chain rather than a single scope: a nested block sees its own scope, its
// enclosing block and the top level, so the chain is the visibility rule made explicit. A construct that
// introduces a scope pushes one; everything else keeps the chain as it is.
//
// Uses are checked, not annotated: the tree is values, so the answer to "what does this name mean" is
// produced where it is needed rather than stored in the node.
@[!pub]
fn resolveBody(state: &mut CompilerState, context: ResolutionContext, node: AstNode) -> [Diagnostic]:
    return match node:
        | AstNode::Ident(<span: span, name: name>) =>
            checkNameDefined(state, context, name, span)
        | AstNode::Path(<span: span, segments: segments>) =>
            checkPathDefined(state, context, segments, span)
        | AstNode::FunctionRef(<span: span, name: name>) =>
            checkNameDefined(state, context, name, span)
        | AstNode::RelativeVariant(<span: span, name: name>) =>
            // A relative variant names its enum through context, not through a scope, so there is no
            // binding to look up here; its resolution is the enclosing match's job.
            []
        | AstNode::Field(<span: span, object: object, name: name, optional: optional>) =>
            resolveBody(state, context, object)
        | AstNode::Index(<span: span, object: object, index: index, optional: optional>) =>
            [...resolveBody(state, context, object), ...resolveBody(state, context, index)]
        | AstNode::Call(<span: span, callee: callee, arguments: arguments>) =>
            diagnostics: [Diagnostic], mut = resolveCallTarget(state, context, callee, span)
            diagnostics = [...diagnostics, ...resolveAll(state, context, arguments)]
            diagnostics
        | AstNode::Tuple(<span: span, elements: elements>) =>
            resolveAll(state, context, elements)
        | AstNode::Sequence(<span: span, elements: elements>) =>
            resolveAll(state, context, elements)
        | AstNode::Spread(<span: span, value: value>) =>
            resolveBody(state, context, value)
        | AstNode::Unary(<span: span, operator: operator, operand: operand, mutable: mutable>) =>
            resolveBody(state, context, operand)
        | AstNode::Binary(<span: span, left: left, right: right, operator: operator>) =>
            resolvePair(state, context, left, right)
        | AstNode::Assign(<span: span, target: target, value: value>) =>
            resolvePair(state, context, target, value)
        | AstNode::Compose(<span: span, left: left, right: right>) =>
            resolvePair(state, context, left, right)
        | AstNode::Coalesce(<span: span, left: left, right: right>) =>
            resolvePair(state, context, left, right)
        | AstNode::Pipeline(<span: span, left: left, right: right>) =>
            resolvePair(state, context, left, right)
        | AstNode::Imply(<span: span, left: left, right: right>) =>
            resolvePair(state, context, left, right)
        | AstNode::Range(<span: span, start: start, end: end, inclusive: inclusive>) =>
            resolvePair(state, context, start, end)
        | AstNode::Update(<span: span, base: base, entries: entries>) =>
            [...resolveBody(state, context, base), ...resolveUpdateEntries(state, context, entries)]
        | AstNode::Mapping(<span: span, entries: entries>) =>
            resolveUpdateEntries(state, context, entries)
        | AstNode::RelationValue(<span: span, entries: entries>) =>
            resolveUpdateEntries(state, context, entries)
        | AstNode::Projection(<span: span, base: base, members: members>) =>
            // Members are field names of the base, not names in scope.
            resolveBody(state, context, base)
        | AstNode::Return(<span: span, value: value, errored: errored>) =>
            resolveOptional(state, context, value)
        | AstNode::Break(<span: span>) => []
        | AstNode::Next(<span: span>) => []
        | AstNode::Block(<span: span, statements: statements>) =>
            resolveBlock(state, context, statements)
        | AstNode::If(<span: span, condition: condition, binding: binding, thenBranch: thenBranch, elseBranch: elseBranch>) =>
            resolveIf(state, context, condition, binding, thenBranch, elseBranch)
        | AstNode::Match(<span: span, scrutinee: scrutinee, arms: arms, exhaustive: exhaustive>) =>
            resolveMatch(state, context, scrutinee, arms)
        | AstNode::Loop(<span: span, body: body>) =>
            resolveBody(state, context, body)
        | AstNode::While(<span: span, condition: condition, body: body>) =>
            resolvePair(state, context, condition, body)
        | AstNode::For(<span: span, pattern: pattern, source: source, body: body>) =>
            resolveFor(state, context, pattern, source, body)
        | AstNode::Unsafe(<span: span, body: body>) =>
            resolveBody(state, context, body)
        | AstNode::Go(<span: span, body: body>) =>
            resolveBody(state, context, body)
        | AstNode::Await(<span: span, value: value>) =>
            resolveBody(state, context, value)
        | AstNode::Yield(<span: span, value: value>) =>
            resolveOptional(state, context, value)
        | AstNode::Lambda(<span: span, parameters: parameters, result: result, body: body>) =>
            resolveLambda(state, context, parameters, body)
        | AstNode::Primitive(<span: span, kind: kind, arguments: arguments>) =>
            resolveAll(state, context, arguments)
        | AstNode::GuardGroup(<span: span, arms: arms>) =>
            resolveGuardArms(state, context, arms)
        | AstNode::Catch(<span: span, body: body, arms: arms>) =>
            resolveCatch(state, context, body, arms)
        | AstNode::ComptimeBlock(<span: span, body: body>) =>
            resolveBody(state, context, body)
        | AstNode::ComptimeDecl(<span: span, body: body>) =>
            resolveBody(state, context, body)
        | AstNode::DeclarationItem(<span: span, declaration: declaration>) =>
            resolveDeclarationItem(state, context, declaration)
        | AstNode::Let(<span: span, binding: binding, declaredType: declaredType, mutable: mutable, tags: tags, value: value>) =>
            // The value is resolved before the binding exists, so `x := x` reads the outer `x`.
            resolveBody(state, context, value)
        | AstNode::Directive(<span: span, kind: kind, argument: argument>) =>
            resolveBody(state, context, argument)
        | AstNode::Quantified(<span: span, universal: universal, name: name, nameSpan: nameSpan, type: type, body: body>) =>
            resolveQuantified(state, context, name, nameSpan, body)
        | AstNode::Interp(<span: span, parts: parts>) => resolveInterpParts(state, context, parts)
        | AstNode::Bool(<span: span, value: value>) => []
        | AstNode::None(<span: span>) => []
        | AstNode::Int(<span: span, digits: digits>) => []
        | AstNode::Dex(<span: span, text: text>) => []
        | AstNode::String(<span: span, text: text>) => []
        | AstNode::Label(<span: span, name: name, forced: forced, negative: negative, arguments: arguments>) => []
        | AstNode::Function(<span: span, labels: labels, name: name, receiver: receiver, parameters: parameters, result: result, body: body>) =>
            // A nested function declaration is a declaration, not a use; its body is resolved when the
            // enclosing declaration walk reaches it.
            []
        | _ => []

// ── Body helpers ──

fn resolveAll(state: &mut CompilerState, context: ResolutionContext, nodes: [AstNode]) -> [Diagnostic]:
    diagnostics: [Diagnostic], mut = []
    for node in nodes:
        diagnostics = [...diagnostics, ...resolveBody(state, context, node)]
    return diagnostics

fn resolvePair(state: &mut CompilerState, context: ResolutionContext, left: AstNode, right: AstNode) -> [Diagnostic]:
    return [...resolveBody(state, context, left), ...resolveBody(state, context, right)]

fn resolveOptional(state: &mut CompilerState, context: ResolutionContext, node: AstNode?) -> [Diagnostic]:
    return match node:
        | none => []
        | found => resolveBody(state, context, found)

fn resolveUpdateEntries(state: &mut CompilerState, context: ResolutionContext, entries: [UpdateEntry]) -> [Diagnostic]:
    diagnostics: [Diagnostic], mut = []
    for entry in entries:
        diagnostics = [...diagnostics, ...resolveUpdateKey(state, context, entry.key)]
        diagnostics = [...diagnostics, ...resolveBody(state, context, entry.value)]
    return diagnostics

fn resolveUpdateKey(state: &mut CompilerState, context: ResolutionContext, key: UpdateKey) -> [Diagnostic]:
    return match key:
        | UpdateKey::DynamicKey(<expr: expression>) => resolveBody(state, context, expression)
        | _ => []

// A block introduces a scope, and its bindings become visible in source order: the value of a binding is
// resolved before the name exists, so `x := x` reads the outer `x` instead of itself.
fn resolveBlock(state: &mut CompilerState, context: ResolutionContext, statements: [AstNode]) -> [Diagnostic]:
    scope := openScope(state)
    inner := context... { scopes: [...context.scopes, scope] }
    diagnostics: [Diagnostic], mut = []
    for statement in statements:
        diagnostics = [...diagnostics, ...resolveStatement(state, inner, scope, statement)]
    return diagnostics

fn resolveStatement(state: &mut CompilerState, context: ResolutionContext, scope: int, statement: AstNode) -> [Diagnostic]:
    return match statement:
        | AstNode::Let(<span: span, binding: binding, declaredType: declaredType, mutable: mutable, tags: tags, value: value>) =>
            diagnostics: [Diagnostic], mut = []
            diagnostics = [...diagnostics, ...resolveBody(state, context, value)]
            diagnostics = [...diagnostics, ...declarePatternBindings(state, scope, binding)]
            diagnostics
        | _ => resolveBody(state, context, statement)

// Declare the names a pattern binds in a scope. Every structural form is walked; only the leaves that
// bind introduce names, so a literal pattern contributes nothing.
fn declarePatternBindings(state: &mut CompilerState, scope: int, pattern: PatternNode) -> [Diagnostic]:
    return match pattern:
        | PatternNode::Bind(<span: span, name: name>) =>
            appendIfPresent([], declareSymbolProblem(state, name, SymKind::Local, scope, span, false, "binding"))
        | PatternNode::Rest(<span: span, name: name>) =>
            if name < 0 => [] else => appendIfPresent([], declareSymbolProblem(state, name, SymKind::Local, scope, span, false, "rest binding"))
        | PatternNode::Alias(<span: span, pattern: inner, name: name>) =>
            diagnostics: [Diagnostic], mut = declarePatternBindings(state, scope, inner)
            diagnostics = appendIfPresent(diagnostics, declareSymbolProblem(state, name, SymKind::Local, scope, span, false, "alias binding"))
            diagnostics
        | PatternNode::Tuple(<span: span, elements: elements>) =>
            declarePatternList(state, scope, elements)
        | PatternNode::Variant(<span: span, qualifier: qualifier, name: name, payload: payload>) =>
            declarePatternList(state, scope, payload)
        | PatternNode::Sequence(<span: span, elements: elements, rest: rest>) =>
            diagnostics: [Diagnostic], mut = []
            diagnostics = [...diagnostics, ...declarePatternList(state, scope, elements)]
            diagnostics = [...diagnostics, ...declareRestBinding(state, scope, rest)]
            diagnostics
        | PatternNode::Relation(<span: span, fieldNames: fieldNames, fieldPatterns: fieldPatterns, rest: rest>) =>
            diagnostics: [Diagnostic], mut = []
            for subPattern in fieldPatterns:
                diagnostics = [...diagnostics, ...declarePatternBindings(state, scope, subPattern)]
            diagnostics = [...diagnostics, ...declareRestBinding(state, scope, rest)]
            diagnostics
        | PatternNode::Mapping(<span: span, entries: entries, rest: rest>) =>
            diagnostics: [Diagnostic], mut = []
            for entry in entries:
                diagnostics = [...diagnostics, ...declarePatternBindings(state, scope, entry.pattern)]
            diagnostics = [...diagnostics, ...declareRestBinding(state, scope, rest)]
            diagnostics
        | PatternNode::Typed(<span: span, pattern: inner, type: type>) =>
            declarePatternBindings(state, scope, inner)
        | PatternNode::Or(<span: span, alternatives: alternatives>) =>
            // Every alternative must bind the same names; that equality is checked by the pattern
            // exhaustiveness rules, while this walk only records the first alternative's names.
            match sequenceCount(alternatives):
                | 0 => []
                | _ => declarePatternBindings(state, scope, alternatives[0])
        | _ => []

fn declarePatternList(state: &mut CompilerState, scope: int, patterns: [PatternNode]) -> [Diagnostic]:
    diagnostics: [Diagnostic], mut = []
    for pattern in patterns:
        diagnostics = [...diagnostics, ...declarePatternBindings(state, scope, pattern)]
    return diagnostics

fn declareRestBinding(state: &mut CompilerState, scope: int, rest: RestBinding?) -> [Diagnostic]:
    return match rest:
        | none => []
        | found =>
            if found.name < 0 => [] else => appendIfPresent([], declareSymbolProblem(state, found.name, SymKind::Local, scope, found.span, false, "rest binding"))

// ── Name checks ──

// A name is defined when the enclosing scopes chain contains it. The chain is passed in rather than looked
// up from a "current scope" field: the same state can be resolving two bodies at once once compilation is
// parallel, and a current-scope field would make them interfere.
fn checkNameDefined(state: &CompilerState, context: ResolutionContext, name: int, span: Span) -> [Diagnostic]:
    return match findSymbolInChain(state, name, context.scopes):
        | none => unboundNameDiagnostic(state, context, name, span)
        | found => []

// An unbound name is either the entry-state/specification pair used outside a specification, or simply
// undefined. `old` and `result` are not keywords: outside a specification they name nothing, which the reader
// needs to be told differently from a typo.
fn unboundNameDiagnostic(state: &CompilerState, context: ResolutionContext, name: int, span: Span) -> [Diagnostic]:
    text := internedString(state, name)
    if text == "old" || text == "result":
        if context.inSpec:
            return []
        return [diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TaAssign, "'" + text + "' is only meaningful inside a function specification", span)]
    return [diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TaAssign, "undefined name '" + text + "'", span)]

// A path is defined when its first segment is: `Enum::Variant` needs `Enum`, `module.name` needs
// `module`. The segments after the first are members of that declaration, not names in scope.
fn checkPathDefined(state: &CompilerState, context: ResolutionContext, segments: [int], span: Span) -> [Diagnostic]:
    return match sequenceCount(segments):
        | 0 => []
        | _ => checkNameDefined(state, context, segments[0], span)

// `if condition:` with an optional conditional binding. The binding's names are visible only in the then
// branch: on the else path nothing was bound, so making them visible there would let the else branch use a
// name that does not exist on its path.
fn resolveIf(state: &mut CompilerState, context: ResolutionContext, condition: AstNode, binding: PatternNode?, thenBranch: AstNode, elseBranch: AstNode?) -> [Diagnostic]:
    diagnostics: [Diagnostic], mut = resolveBody(state, context, condition)
    match binding:
        | none =>
            diagnostics = [...diagnostics, ...resolveBody(state, context, thenBranch)]
        | found =>
            scope := openScope(state)
            inner := context... { scopes: [...context.scopes, scope] }
            diagnostics = [...diagnostics, ...declarePatternBindings(state, scope, found)]
            diagnostics = [...diagnostics, ...resolveBody(state, inner, thenBranch)]
    diagnostics = [...diagnostics, ...resolveOptional(state, context, elseBranch)]
    return diagnostics

// A match arm is a scope: the pattern's bindings are visible to the guard and the body, and nowhere else.
fn resolveMatch(state: &mut CompilerState, context: ResolutionContext, scrutinee: AstNode, arms: [MatchArm]) -> [Diagnostic]:
    diagnostics: [Diagnostic], mut = resolveBody(state, context, scrutinee)
    for arm in arms:
        scope := openScope(state)
        inner := context... { scopes: [...context.scopes, scope] }
        diagnostics = [...diagnostics, ...declarePatternBindings(state, scope, arm.pattern)]
        diagnostics = [...diagnostics, ...resolveOptional(state, inner, arm.guard)]
        diagnostics = [...diagnostics, ...resolveBody(state, inner, arm.body)]
    return diagnostics

// `for pattern in source:` binds the pattern for the body only; the source is resolved outside that scope,
// because the binding does not exist until an element is taken.
fn resolveFor(state: &mut CompilerState, context: ResolutionContext, pattern: PatternNode, source: AstNode, body: AstNode) -> [Diagnostic]:
    diagnostics: [Diagnostic], mut = resolveBody(state, context, source)
    scope := openScope(state)
    inner := context... { scopes: [...context.scopes, scope] }
    diagnostics = [...diagnostics, ...declarePatternBindings(state, scope, pattern)]
    diagnostics = [...diagnostics, ...resolveBody(state, inner, body)]
    return diagnostics

// The lambda's parameters are its own scope; it is not a nested named function, so no declaration is added
// to the enclosing scope.
fn resolveLambda(state: &mut CompilerState, context: ResolutionContext, parameters: [Parameter], body: AstNode) -> [Diagnostic]:
    scope := openScope(state)
    inner := context... { scopes: [...context.scopes, scope] }
    diagnostics: [Diagnostic], mut = declareParameters(state, scope, parameters)
    diagnostics = [...diagnostics, ...resolveBody(state, inner, body)]
    return diagnostics

// Guard arms share the bindings of the pattern that opened the group, so they add no scope.
fn resolveGuardArms(state: &mut CompilerState, context: ResolutionContext, arms: [GuardArm]) -> [Diagnostic]:
    diagnostics: [Diagnostic], mut = []
    for arm in arms:
        diagnostics = [...diagnostics, ...resolveBody(state, context, arm.condition)]
        diagnostics = [...diagnostics, ...resolveBody(state, context, arm.body)]
    return diagnostics

// `catch` binds the error value for each arm; the caught body is resolved in the enclosing scope.
fn resolveInterpParts(state: &mut CompilerState, context: ResolutionContext, parts: [InterpPart]) -> [Diagnostic]:
    diagnostics: [Diagnostic], mut = []
    for part in parts:
        diagnostics = [...diagnostics, ...resolveBody(state, context, part.expression)]
    return diagnostics

fn resolveCatch(state: &mut CompilerState, context: ResolutionContext, body: AstNode, arms: [CatchArm]) -> [Diagnostic]:
    diagnostics: [Diagnostic], mut = resolveBody(state, context, body)
    for arm in arms:
        scope := openScope(state)
        inner := context... { scopes: [...context.scopes, scope] }
        diagnostics = [...diagnostics, ...declarePatternBindings(state, scope, arm.pattern)]
        diagnostics = [...diagnostics, ...resolveBody(state, inner, arm.body)]
    return diagnostics

// A quantified variable exists only inside its body.
fn resolveQuantified(state: &mut CompilerState, context: ResolutionContext, name: int, nameSpan: Span, body: AstNode) -> [Diagnostic]:
    scope := openScope(state)
    inner := context... { scopes: [...context.scopes, scope], inSpec: true }
    diagnostics: [Diagnostic], mut = []
    diagnostics = appendIfPresent(diagnostics, declareSymbolProblem(state, name, SymKind::Local, scope, nameSpan, false, "quantified variable"))
    diagnostics = [...diagnostics, ...resolveBody(state, inner, body)]
    return diagnostics

// ── Call edges ──

// Resolve a call's target and record the call site.
//
// The edge is recorded even when the target is not a local declaration: `callee: none` says "known only by
// name", which is what the error-set derivation must treat conservatively. A construction (`Enum::Variant`)
// is not a call, so an enum symbol produces no edge; a function-valued callee (`fn.name`, a parameter) has
// no static target, so it is recorded with the name it was written as and no callee.
@[!pub]
fn resolveCallTarget(state: &mut CompilerState, context: ResolutionContext, callee: AstNode, span: Span) -> [Diagnostic]:
    return match callee:
        | AstNode::Ident(<span: nameSpan, name: name>) =>
            // A name the program never declares can still be a representation
            // intrinsic: its meaning is fixed by the graph's representation, not
            // by a declaration, so resolution accepts it and lowering replaces
            // the call with the operation it denotes.
            match findSymbolInChain(state, name, context.scopes):
                | none =>
                    [diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TaAssign, "undefined name '" + internedString(state, name) + "'", nameSpan)]
                | found => recordCallEdge(state, context.caller, found, name, span, symbolIsFunction(state, found))
        | AstNode::Path(<span: pathSpan, segments: segments>) =>
            resolvePathCall(state, context, segments, span)
        | AstNode::FunctionRef(<span: nameSpan, name: name>) =>
            match findSymbolInChain(state, name, context.scopes):
                | none =>
                    [diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TaAssign, "undefined function '" + internedString(state, name) + "'", nameSpan)]
                | found => recordCallEdge(state, context.caller, found, name, span, symbolIsFunction(state, found))
        | _ =>
            // A callee that is itself an expression (a call returning a function, an index, a field) has no
            // static target; the expression is resolved normally and no edge is recorded.
            resolveBody(state, context, callee)

// Whether a name denotes a representation intrinsic. The table is the one
// lowering uses, so resolution and lowering cannot disagree about the set.
fn symbolIsFunction(state: &CompilerState, symbolIndex: int) -> bool:
    return match state.bindings.symbols[symbolIndex].kind:
        | SymKind::Fn => true
        | _ => false

// `Enum::Variant` is a construction and contributes no call edge; `module.fn`/`module::fn` names a function
// the resolver cannot see, so it is recorded by name only.
fn resolvePathCall(state: &mut CompilerState, context: ResolutionContext, segments: [int], span: Span) -> [Diagnostic]:
    if sequenceCount(segments) == 0:
        return []
    match findSymbolInChain(state, segments[0], context.scopes):
        | none =>
            [diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TaAssign, "undefined name '" + internedString(state, segments[0]) + "'", span)]
        | found =>
            match state.bindings.symbols[found].kind:
                | SymKind::Enum =>
                    // A variant construction reads the enum's name; it is not a call edge.
                    []
                | SymKind::Module =>
                    tail: int = lastItemOr(segments, segments[0])
                    result := recordNamedCall(state, context.caller, tail, span)
                    return result
                | _ =>
                    return recordNamedCall(state, context.caller, lastItemOr(segments, segments[0]), span)

fn recordCallEdge(state: &mut CompilerState, caller: int, callee: int, name: int, span: Span, isFunction: bool) -> [Diagnostic]:
    if isFunction == false:
        return []
    state.bindings.callEdges = [...state.bindings.callEdges, <
        caller: caller
        callee: callee
        name: name
        span: span
    >]
    return []

fn recordNamedCall(state: &mut CompilerState, caller: int, name: int, span: Span) -> [Diagnostic]:
    state.bindings.callEdges = [...state.bindings.callEdges, <
        caller: caller
        callee: none
        name: name
        span: span
    >]
    return []

// Resolve every function body. The caller index is the function's symbol index, so a call edge points at a
// declaration rather than at a position in the declaration list.
@[!pub]
fn resolveFunctionBodies(state: &mut CompilerState, declarations: [AstNode]) -> [Diagnostic]:
    diagnostics := resolveModuleFunctionBodies(state, 0, [], declarations)
    materializeScopeSymbols(state)
    return diagnostics

// Resolve the bodies of one module. The module scope is the base of every body's scope chain, so a body sees the module's
// own declarations and the module names its imports bound — which is what makes `import math` usable as `math::add`.
// The scope a module path already owns, or `none`. Unlike `moduleScopeOf` this
// never allocates: resolution runs per body, and allocating there would add a scope
// for every lookup.
fn findModuleScope(state: &CompilerState, project: int, modulePath: [int]) -> int?:
    if project == 0 && sequenceCount(modulePath) == 0:
        return TOP_LEVEL_SCOPE
    position: int, mut = 0
    for entry in state.bindings.moduleScopes:
        if entry.project == project && sameModulePath(entry.modulePath, modulePath):
            return entry.scope
        position += 1
    return none

// The scopes an import makes visible in a unit: the module scopes it imports. They
// join the scope chain after the unit's own scopes, so a local or module-level name
// wins over an imported one, and an import is visible without a qualifier — the
// form the standard library is written in.
fn visibleScopesOf(state: &CompilerState, project: int) -> [int]:
    // §2.6: a top-level declaration is visible across its library. The scopes of one
    // project's modules are that library's namespace; an `import` names a module for
    // qualified access (`seq::sequenceCount`), it is not what makes a sibling module's
    // own declarations visible.
    scopes: [int], mut = []
    for entry in state.bindings.moduleScopes:
        if entry.project == project && containsInt(scopes, entry.scope) == false:
            scopes = [...scopes, entry.scope]
    return scopes

@[!pub]
fn resolveModuleFunctionBodies(state: &mut CompilerState, project: int, modulePath: [int], declarations: [AstNode]) -> [Diagnostic]:
    moduleScope := moduleScopeOf(state, project, modulePath)
    imported := visibleScopesOf(state, project)
    diagnostics: [Diagnostic], mut = []
    for declaration in declarations:
        diagnostics = [...diagnostics, ...resolveOneFunctionBody(state, moduleScope, imported, declaration)]
    return diagnostics

fn resolveOneFunctionBody(state: &mut CompilerState, moduleScope: int, imported: [int], declaration: AstNode) -> [Diagnostic]:
    return match declaration:
        | AstNode::Function(<span: span, labels: labels, name: name, receiver: receiver, parameters: parameters, result: result, body: body>) =>
            scope := declareFunctionScope(state, declaration)
            diagnostics: [Diagnostic], mut = scope.diagnostics
            caller := match findSymbol(state, name, moduleScope):
                | none => -1
                | found => found
            if caller >= 0:
                state.bindings.functionScopes = [...state.bindings.functionScopes, <symbol: caller, moduleScope: moduleScope, scope: scope.scope>]
            context := <caller, scopes: [moduleScope, scope.scope, ...imported], inSpec: false>
            diagnostics = [...diagnostics, ...resolveOptional(state, context, body)]
            diagnostics
        | _ => []

// The interface's method records: parameter terms come from the declared types, and `selfMode` keeps the receiver kind. A missing
// return type is the `dyn` term, not a guessed one.
fn interfaceMethodsOf(state: &mut CompilerState, methods: [AstNode]) -> [IfaceMethod]:
    records: [IfaceMethod], mut = []
    for method in methods:
        match method:
            | AstNode::Function(<span: span, name: name, receiver: receiver, parameters: parameters, result: result>) =>
                terms: [int], mut = []
                for parameter in parameters:
                    row := typeIdOfTypeNode(state, parameter.type, state.lowering.currentProject)
                    terms = [...terms, typeTermOfRow(state, row)]
                returnTerm := match result:
                    | none => none
                    | found => typeTermOfRow(state, typeIdOfTypeNode(state, found, state.lowering.currentProject))
                records = [...records, <
                    name: name
                    parameterTypes: []
                    parameterNodes: []
                    returnType: TypeKind::Dyn
                    returnNode: none
                    selfMode: selfModeOf(receiver)
                    parameterTerms: terms
                    returnTerm: returnTerm
                >]
            | _ =>
                next
    return records

fn selfModeOf(receiver: Receiver?) -> int:
    return match receiver:
        | none => 0
        | found =>
            match found.kind:
                | ReceiverKind::Value => 1
                | ReceiverKind::Shared => 2
                | ReceiverKind::Mutable => 3

// The name a type node denotes when it is a plain name; `none` otherwise.
fn typeNameOf(node: TypeNode?) -> int?:
    return match node:
        | none => none
        | TypeNode::Named(<span: span, name: name>) => name
        | _ => none

// A top-level binding declares a global. Only a plain name binding is a global name; a destructuring top-level binding has no
// single name to record, so it contributes no global entry.
fn recordGlobal(state: &mut CompilerState, binding: PatternNode, declaredType: TypeNode?, mutable: bool, span: Span):
    match binding:
        | PatternNode::Bind(<span: bindingSpan, name: name>) =>
            state.bindings.globalInfos = [...state.bindings.globalInfos, <
                name: name
                declaredType: declaredType
                mutable: mutable
                span: span
            >]
        | _ =>
            next

fn methodNamesOf(methods: [AstNode]) -> [int]:
    names: [int], mut = []
    for method in methods:
        match method:
            | AstNode::Function(<span: span, name: name>) =>
                names = [...names, name]
            | _ =>
                next
    return names

// ── interface satisfaction ──

// Check every `impl Trait for Type` against the interface it names: all interface methods must exist and match the declared
// parameter terms, return term and receiver kind. The check runs after lowering, because the type terms it compares come from the
// typed declaration pass.
@[!pub]
fn checkImplSatisfaction(state: &mut CompilerState) -> [Diagnostic]:
    diagnostics: [Diagnostic], mut = []
    for info in state.types.preGraph.implInfos:
        checked := match info.traitName:
            | none => []
            | found => checkOneImpl(state, info, found)
        diagnostics = [...diagnostics, ...checked]
    return diagnostics

fn checkOneImpl(state: &mut CompilerState, info: ImplInfo, traitName: int) -> [Diagnostic]:
    typeName := match info.typeName:
        | none => return []
        | found => found
    diagnostics: [Diagnostic], mut = []
    match interfaceNamed(state, traitName):
        | none =>
            diagnostics = [...diagnostics, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TaAssign, "no interface named '" + internedString(state, traitName) + "'", info.span)]
            return diagnostics
        | found =>
            if isFirstImplOf(state, info) == false:
                diagnostics = [...diagnostics, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TaAssign, "duplicate impl of '" + internedString(state, traitName) + "' for '" + internedString(state, typeName) + "'", info.span)]
            for method in found.methods:
                match implMethodOf(state, info, method.name):
                    | none =>
                        diagnostics = [...diagnostics, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TaAssign, "impl of '" + internedString(state, traitName) + "' for '" + internedString(state, typeName) + "' misses method '" + internedString(state, method.name) + "'", info.span)]
                    | present =>
                        diagnostics = [...diagnostics, ...compareMethodToInterface(state, info, method, present)]
    return diagnostics

// Whether this is the first impl of its (trait, type) pair, in source order. Later ones are reported as duplicates.
fn isFirstImplOf(state: &CompilerState, info: ImplInfo) -> bool:
    for earlier in state.types.preGraph.implInfos:
        if sameImplKind(earlier, info) == false:
            next
        sameSpan := match earlier.span.start.line == info.span.start.line:
            | true =>
                match earlier.span.start.column == info.span.start.column:
                    | true => earlier.span.start.file == info.span.start.file
                    | false => false
            | false => false
        return sameSpan
    return true

fn sameImplKind(left: ImplInfo, right: ImplInfo) -> bool:
    return match left.traitName:
        | none => false
        | leftTrait =>
            match right.traitName:
                | none => false
                | rightTrait =>
                    match leftTrait == rightTrait:
                        | false => false
                        | true =>
                            match left.typeName:
                                | none => false
                                | leftType =>
                                    match right.typeName:
                                        | none => false
                                        | rightType => leftType == rightType

fn interfaceNamed(state: &CompilerState, name: int) -> InterfaceInfo?:
    for info in state.types.preGraph.interfaces:
        if info.name == name:
            return info
    return none

fn implMethodOf(state: &CompilerState, info: ImplInfo, name: int) -> AstNode?:
    for method in info.methods:
        match method:
            | AstNode::Function(<span: span, name: methodName>) =>
                if methodName == name:
                    return method
            | _ =>
                next
    return none

// Compare one impl method with the interface's declaration of it on type terms: the same identity the dispatch table uses.
fn compareMethodToInterface(state: &mut CompilerState, info: ImplInfo, expected: IfaceMethod, declaration: AstNode) -> [Diagnostic]:
    // The type terms are built in the impl's own project, so a name keeps the identity it was declared under.
    outerProject := state.lowering.currentProject
    state.lowering.currentProject = info.project
    result := compareMethodTerms(state, expected, declaration)
    state.lowering.currentProject = outerProject
    return result

fn compareMethodTerms(state: &mut CompilerState, expected: IfaceMethod, declaration: AstNode) -> [Diagnostic]:
    return match declaration:
        | AstNode::Function(<span: span, name: name, receiver: receiver, parameters: parameters, result: result>) =>
            if methodSignatureMatches(state, expected, parameters, result, receiver) == false:
                return [diagnosticOf(DiagnosticSeverity::Error, ErrorCode::TaAssign, "method '" + internedString(state, name) + "' does not satisfy the interface signature", span)]
            return []
        | _ => []

fn methodSignatureMatches(state: &mut CompilerState, expected: IfaceMethod, parameters: [Parameter], result: TypeNode?, receiver: Receiver?) -> bool:
    if sequenceCount(parameters) != sequenceCount(expected.parameterTerms):
        return false
    position: int, mut = 0
    for parameter in parameters:
        row := typeIdOfTypeNode(state, parameter.type, state.lowering.currentProject)
        term := typeTermOfRow(state, row)
        if termTermsMatch(state, term, expected.parameterTerms[position]) == false:
            return false
        position += 1
    if selfModeOf(receiver) != expected.selfMode:
        return false
    return match expected.returnTerm:
        | none => true
        | found =>
            match result:
                | none =>
                    // A function with no `-> T` returns `unit` (§3). An interface
                    // that writes `-> unit` therefore matches it; refusing here
                    // rejected every `fn close(this):` against `fn close(this) -> unit`.
                    // The unit row comes from the type engine itself; there is no
                    // annotation to resolve and no node to manufacture.
                    unitRow := baseTypeRow(state, BaseTypeKind::Unit)
                    unitTerm := typeTermOfRow(state, unitRow)
                    termTermsMatch(state, unitTerm, found)
                | present =>
                    presentTerm := typeTermOfRow(state, typeIdOfTypeNode(state, present, state.lowering.currentProject))
                    termTermsMatch(state, presentTerm, found)

// Two type terms match, or they name the same plain type from different projects. Cross-project named types cannot be unified by
// name alone until type-name resolution binds a reference to its defining project, so two different project slots are treated as
// compatible when the spelling is identical; the diagnostic surface stays honest about what is checked.
fn termTermsMatch(state: &CompilerState, left: int, right: int) -> bool:
    if left == right:
        return true
    leftName := namedNameOfTerm(state, left)
    rightName := namedNameOfTerm(state, right)
    return match leftName:
        | none => false
        | found =>
            match rightName:
                | none => false
                | other => found == other

fn namedNameOfTerm(state: &CompilerState, term: int) -> int?:
    if term < 0 || term >= sequenceCount(state.types.preGraph.typeTerms):
        return none
    entry := state.types.preGraph.typeTerms[term]
    if entry.tag != TYPE_TERM_ATOM:
        return none
    row := entry.a
    if row < 0 || row >= sequenceCount(state.types.preGraph.typeRows):
        return none
    typeRow := state.types.preGraph.typeRows[row]
    if typeRow.kind != TYPE_ROW_NAMED:
        return none
    return typeRow.data


