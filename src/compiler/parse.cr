// === parse.cr ===
// Parser entry points.
//
// The parser owns a cursor value and returns nodes by value. There is no shared node
// table: a parse run produces its own tree, so a main file and an interpolation hole
// cannot see each other's nodes, and nothing needs a node identity.
//
// Diagnostics are data. A construct that is not recognised yields a syntax Diagnostic with
// the span of the token the parser was looking at; the run keeps going, so one bad
// declaration does not hide the rest of the file.

// Result of one parse run: the state (which holds the collected diagnostics) and where the
// cursor stopped. Top-level declarations arrive with their own parser.
type ParseResult = <
    cursor: ParserCursor
    declarations: [AstNode]
>

fn concatDeclarationChunks(chunks: [[AstNode]], start: int, end: int) -> [AstNode]:
    if start >= end:
        return []
    if end - start == 1:
        return chunks[start]
    middle := (start + end) / 2
    return [...concatDeclarationChunks(chunks, start, middle), ...concatDeclarationChunks(chunks, middle, end)]

@[!pub]
fn parseAll(state: &mut CompilerState, cursor: ParserCursor) -> ParseResult:
    current: ParserCursor, mut = skipNewlines(state, cursor)
    chunks: [[AstNode]], mut = []

    // The loop condition is the rule: keep parsing while there is a token left.
    while current.position < sequenceCount(state.tokens) && isEofKind(tokKind(state, current.position)) == false:
        started: ParserCursor, mut = current
        outcome := parseTopLevelDecl(state, started)
        catch:
            | failure => recoverDeclaration(state, failure, started)
        chunks = [...chunks, outcome.declarations]
        current = skipNewlines(state, outcome.cursor)
        // Progress guarantee: a form that consumed nothing cannot stall the loop.
        if current.position <= started.position:
            current = advanceToken(started)

    return <cursor: current, declarations: concatDeclarationChunks(chunks, 0, sequenceCount(chunks))>

// A declaration that could not be parsed is recorded and skipped by one token. This is the
// recovery arm of the `catch:` above.
fn recoverDeclaration(state: &mut CompilerState, failure: Diagnostic, started: ParserCursor) -> DeclResult:
    state.diagnostics = [...state.diagnostics, failure]
    return <cursor: advanceToken(started), declarations: []>

// Dispatch one top-level declaration.
//
// Labels are parsed first because they are a prefix mechanism, not part of the declaration
// syntax (§13), and they modify functions only: `@[]` applied to a type or enum declaration
// is reported instead of silently ignored.
//
// A declaration group (`and`) yields several nodes, so the dispatch returns a list. `and`
// connects declarations of the same category only (§5.11), which the per-category group
// loops below enforce by construction.
fn startsComptimeDecl(state: &CompilerState, cursor: ParserCursor) -> bool:
    if checkKind(state, cursor, TokenKind::At) == false:
        return false
    if tokKind(state, cursor.position + 1) != TokenKind::Ident:
        return false
    if streq(tokLexeme(state, cursor.position + 1), "comptime") == 0:
        return false
    kind := tokKind(state, cursor.position + 2)
    return kind == TokenKind::ColonBlock || kind == TokenKind::ColonDecl

fn parseTopLevelDecl(state: &mut CompilerState, cursor: ParserCursor) -> DeclResult:
    if startsComptimeDecl(state, cursor):
        parsed := parseAtExpression(state, cursor)
        return match parsed.node:
            | AstNode::ComptimeBlock(<span: span, body: body>) =>
                <cursor: parsed.cursor, declarations: [AstNode::ComptimeDecl(<span: span, body: body>)]>
            | _ =>
                return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "invalid @comptime declaration", tokenSpan(state, cursor))
    labels := parseLabels(state, cursor)
    hasLabels := sequenceCount(labels.labels) > 0

    if checkKind(state, labels.cursor, TokenKind::Fn):
        parsed := parseFunctionDeclaration(state, labels)
        return singleDeclaration(parsed)

    if hasLabels:
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "function labels apply only to function declarations", tokenSpan(state, labels.cursor))

    if checkKind(state, labels.cursor, TokenKind::Type):
        return parseTypeDeclarationGroup(state, labels.cursor)
    if checkKind(state, labels.cursor, TokenKind::Enum):
        return parseEnumDeclarationGroup(state, labels.cursor)
    if checkKind(state, labels.cursor, TokenKind::Interface):
        return parseInterfaceDeclarationGroup(state, labels.cursor)
    if checkKind(state, labels.cursor, TokenKind::Impl):
        parsed := parseImplDeclaration(state, labels.cursor)
        return singleDeclaration(parsed)
    if checkKind(state, labels.cursor, TokenKind::Import):
        parsed := parseImportDeclaration(state, labels.cursor)
        return singleDeclaration(parsed)
    if checkKind(state, labels.cursor, TokenKind::Mod):
        parsed := parseModuleDeclaration(state, labels.cursor)
        return singleDeclaration(parsed)
    if isNameToken(state, labels.cursor, "fileid"):
        parsed := parseFileIdDeclaration(state, labels.cursor)
        return singleDeclaration(parsed)

    // A top-level binding (`x := 42`) is a declaration as well. It is recognised by the node
    // the shared declaration/expression parser produces: only a `Let` counts here, because a
    // bare expression at module level is not a declaration.
    parsed := parseDeclarationOrExpression(state, labels.cursor)
    return match parsed.node:
        | AstNode::Let(<span: span, binding: binding, declaredType: declaredType, mutable: mutable, tags: tags, value: value>) =>
            singleDeclaration(parsed)
        | _ =>
            return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "top-level form not migrated yet: '" + tokLexeme(state, labels.cursor.position) + "'", tokenSpan(state, labels.cursor))

type DeclResult = <
    cursor: ParserCursor
    declarations: [AstNode]
>

fn singleDeclaration(parsed: ExprResult) -> DeclResult:
    return <cursor: parsed.cursor, declarations: [parsed.node]>

// `and` continues a declaration group. It is a contextual name (§1.3.2), so it arrives as an
// identifier.
fn isAndContinuation(state: &CompilerState, cursor: ParserCursor) -> bool:
    if checkKind(state, cursor, TokenKind::Ident) == false:
        return false
    return tokLexeme(state, cursor.position) == "and"

// `type X = T and Y = U ...`: the `type` keyword appears once, and each continuation is just
// `Name = Type`.
fn parseTypeDeclarationGroup(state: &mut CompilerState, cursor: ParserCursor) -> DeclResult:
    first := parseTypeAliasPart(state, advanceToken(cursor))
    declarations: [AstNode], mut = [first.node]
    current: ParserCursor, mut = first.cursor
    while isAndContinuation(state, current):
        following := parseTypeAliasPart(state, advanceToken(current))
        declarations = [...declarations, following.node]
        current = following.cursor
    return <cursor: current, declarations>

// `enum A: ... and B: ...`: the `enum` keyword appears once too.
fn parseEnumDeclarationGroup(state: &mut CompilerState, cursor: ParserCursor) -> DeclResult:
    first := parseEnumPart(state, advanceToken(cursor))
    declarations: [AstNode], mut = [first.node]
    current: ParserCursor, mut = first.cursor
    while isAndContinuation(state, current):
        following := parseEnumPart(state, advanceToken(current))
        declarations = [...declarations, following.node]
        current = following.cursor
    return <cursor: current, declarations>

// `fn name(params) [-> result] [':' body]`, with the labels parsed by the caller.
//
// A declaration without a body is an external function and must be forced: §8.1 requires
// `@[!extern]`. The check is here because this is the only place that can see both facts at
// once — the body's absence and the label set.
fn parseFunctionDeclaration(state: &mut CompilerState, labels: LabelSet) -> ExprResult:
    keyword := labels.cursor
    nameCursor := advanceToken(keyword)
    nameKind := tokKind(state, nameCursor.position)
    if nameKind != TokenKind::Ident:
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected a function name, found '" + tokLexeme(state, nameCursor.position) + "'", tokenSpan(state, nameCursor))
    nameIndex := internString(state, tokLexeme(state, nameCursor.position))

    opened := advanceToken(nameCursor)
    parameters := parseParameterList(state, opened)
    current := parameters.cursor

    result: TypeNode?, mut = none
    if checkKind(state, current, TokenKind::Arrow):
        parsedResult := parseType(state, advanceToken(current))
        result = parsedResult.node
        current = parsedResult.cursor

    body: AstNode?, mut = none
    if checkKind(state, current, TokenKind::ColonBlock) || checkKind(state, current, TokenKind::ColonDecl):
        parsedBody := parseBody(state, current)
        body = parsedBody.node
        current = parsedBody.cursor
    else:
        // A declaration without a body names something the compiler or the runtime
        // supplies: `@[!extern]` is the runtime's and `@[!builtin]` is the lowering's.
        // Neither has a body to write, and writing one would be a lie the compiler
        // then has to remember not to execute.
        if labelForcesExtern(state, labels.labels) == false && labelForcesBuiltin(state, labels.labels) == false:
            return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "a function declaration without a body requires the forced label '@[!extern]' or '@[!builtin]'", tokenSpan(state, current))
        current = endLine(state, current)

    span := <start: tokenSpan(state, keyword).start, end: tokenSpan(state, nameCursor).end>
    return <
        cursor: current
        node: AstNode::Function(< span: span, labels: labels.labels, name: nameIndex, receiver: none, parameters: parameters.parameters, result: result, body: body >)
    >

type ParameterList = <
    cursor: ParserCursor
    parameters: [Parameter]
>

fn parseParameterList(state: &mut CompilerState, cursor: ParserCursor) -> ParameterList:
    opened := expectKind(state, cursor, TokenKind::LParen)
    parameters: [Parameter], mut = []
    current: ParserCursor, mut = opened
    if checkKind(state, current, TokenKind::RParen) == false:
        first := parseParameter(state, current)
        parameters = [...parameters, first.parameter]
        current = first.cursor
        while checkKind(state, current, TokenKind::Comma):
            following := parseParameter(state, advanceToken(current))
            parameters = [...parameters, following.parameter]
            current = following.cursor
    closed := expectKind(state, current, TokenKind::RParen)
    return <cursor: closed, parameters>

type ParameterResult = <
    cursor: ParserCursor
    parameter: Parameter
>

// `name: Type`. The type is required: a parameter without one cannot be checked, and
// inferring it from the body would make the signature depend on the implementation.
fn parseParameter(state: &mut CompilerState, cursor: ParserCursor) -> ParameterResult:
    nameCursor := cursor
    if isNameTokenKind(tokKind(state, nameCursor.position)) == false:
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected a parameter name, found '" + tokLexeme(state, nameCursor.position) + "'", tokenSpan(state, nameCursor))
    nameIndex := internString(state, tokLexeme(state, nameCursor.position))
    afterName := advanceToken(nameCursor)
    // `name: Type` states the type; a bare `name` leaves it to derivation (§8.12, §7). The two spellings differ only in whether
    // the signature fixes the type, so an omitted one is `none`, not a placeholder type.
    if checkKind(state, afterName, TokenKind::ColonDecl) == false:
        return <
            cursor: afterName
            parameter: <span: tokenSpan(state, nameCursor), name: nameIndex, type: none>
        >
    parsedType := parseType(state, advanceToken(afterName))
    span := <start: tokenSpan(state, nameCursor).start, end: typeSpanOf(parsedType.node).end>
    return <
        cursor: parsedType.cursor
        parameter: <span: span, name: nameIndex, type: parsedType.node>
    >

// Whether the label set forces `extern`. Labels are matched by name and form; the polarity
// table has already rejected forms that are not allowed, so only the forced positive form
// matters here.
fn labelForcesBuiltin(state: &CompilerState, labels: [AstNode]) -> bool:
    for label in labels:
        if isForcedBuiltinLabel(state, label):
            return true
    return false

fn isForcedBuiltinLabel(state: &CompilerState, label: AstNode) -> bool:
    return match label:
        | AstNode::Label(<span: span, name: nameIndex, forced: forced, negative: negative, arguments: arguments>) =>
            forced && negative == false && internedString(state, nameIndex) == "builtin"
        | _ => false

fn labelForcesExtern(state: &CompilerState, labels: [AstNode]) -> bool:
    for label in labels:
        if isForcedExternLabel(state, label):
            return true
    return false

fn isForcedExternLabel(state: &CompilerState, label: AstNode) -> bool:
    return match label:
        | AstNode::Label(<span: span, name: nameIndex, forced: forced, negative: negative, arguments: arguments>) =>
            forced && negative == false && internedString(state, nameIndex) == "extern"
        | _ => false

// ── Shapes ──

type ExprResult = <
    cursor: ParserCursor
    node: AstNode
>

type TypeResult = <
    cursor: ParserCursor
    node: TypeNode
>

// ── Spans ──

// The span of any node. Every variant carries one and there is no common field access, so
// this is stated once here instead of at each construction site.
fn astSpanOf(node: AstNode) -> Span:
    return match node:
        | AstNode::Bool(<span: span, value: value>) => span
        | AstNode::None(<span: span>) => span
        | AstNode::Int(<span: span, digits: digits>) => span
        | AstNode::Dex(<span: span, text: text>) => span
        | AstNode::String(<span: span, text: text>) => span
        | AstNode::Interp(<span: span, parts: parts>) => span
        | AstNode::Ident(<span: span, name: name>) => span
        | AstNode::Path(<span: span, segments: segments>) => span
        | AstNode::RelativeVariant(<span: span, name: name>) => span
        | AstNode::FunctionRef(<span: span, name: name>) => span
        | AstNode::Match(<span: span, scrutinee: scrutinee, arms: arms, exhaustive: exhaustive>) => span
        | AstNode::If(<span: span, condition: condition, binding: binding, thenBranch: thenBranch, elseBranch: elseBranch>) => span
        | AstNode::Loop(<span: span, body: body>) => span
        | AstNode::While(<span: span, condition: condition, body: body>) => span
        | AstNode::For(<span: span, pattern: pattern, source: source, body: body>) => span
        | AstNode::Unsafe(<span: span, body: body>) => span
        | AstNode::Range(<span: span, start: start, end: end, inclusive: inclusive>) => span
        | AstNode::Update(<span: span, base: base, entries: entries>) => span
        | AstNode::Coalesce(<span: span, left: left, right: right>) => span
        | AstNode::Go(<span: span, body: body>) => span
        | AstNode::Await(<span: span, value: value>) => span
        | AstNode::Yield(<span: span, value: value>) => span
        | AstNode::Pipeline(<span: span, left: left, right: right>) => span
        | AstNode::Lambda(<span: span, parameters: parameters, result: result, body: body>) => span
        | AstNode::GuardGroup(<span: span, arms: arms>) => span
        | AstNode::Mapping(<span: span, entries: entries>) => span
        | AstNode::Projection(<span: span, base: base, members: members>) => span
        | AstNode::Catch(<span: span, body: body, arms: arms>) => span
        | AstNode::ComptimeBlock(<span: span, body: body>) => span
        | AstNode::ComptimeDecl(<span: span, body: body>) => span
        | AstNode::DeclarationItem(<span: span, declaration: declaration>) => span
        | AstNode::Let(<span: span, binding: binding, declaredType: declaredType, mutable: mutable, tags: tags, value: value>) => span
        | AstNode::Import(<span: span, project: project, path: path, alias: alias>) => span
        | AstNode::ModuleDecl(<span: span, path: path>) => span
        | AstNode::FileId(<span: span, identifier: identifier>) => span
        | AstNode::Directive(<span: span, kind: kind, argument: argument>) => span
        | AstNode::Quantified(<span: span, universal: universal, name: name, nameSpan: nameSpan, type: type, body: body>) => span
        | AstNode::Imply(<span: span, left: left, right: right>) => span
        | AstNode::RelationValue(<span: span, entries: entries>) => span
        | AstNode::InterfaceDecl(<span: span, name: name, methods: methods>) => span
        | AstNode::ImplDecl(<span: span, target: target, contract: contract, methods: methods>) => span
        | AstNode::Field(<span: span, object: object, name: name, optional: optional>) => span
        | AstNode::Index(<span: span, object: object, index: index, optional: optional>) => span
        | AstNode::Call(<span: span, callee: callee, arguments: arguments>) => span
        | AstNode::Tuple(<span: span, elements: elements>) => span
        | AstNode::Sequence(<span: span, elements: elements>) => span
        | AstNode::Spread(<span: span, value: value>) => span
        | AstNode::Unary(<span: span, operator: operator, operand: operand, mutable: mutable>) => span
        | AstNode::Binary(<span: span, left: left, right: right, operator: operator>) => span
        | AstNode::Assign(<span: span, target: target, value: value>) => span
        | AstNode::Compose(<span: span, left: left, right: right>) => span
        | AstNode::Return(<span: span, value: value, errored: errored>) => span
        | AstNode::Break(<span: span>) => span
        | AstNode::Next(<span: span>) => span
        | AstNode::Block(<span: span, statements: statements>) => span
        | AstNode::Label(<span: span, name: name, forced: forced, negative: negative, arguments: arguments>) => span
        | AstNode::Primitive(<span: span, kind: kind, arguments: arguments>) => span
        | AstNode::Function(<span: span, labels: labels, name: name, receiver: receiver, parameters: parameters, result: result, body: body>) => span
        | AstNode::TypeAlias(<span: span, name: name, value: value>) => span
        | AstNode::EnumDecl(<span: span, name: name, variants: variants>) => span

fn typeSpanOf(node: TypeNode) -> Span:
    return match node:
        | TypeNode::Named(<span: span, name: name>) => span
        | TypeNode::Optional(<span: span, inner: inner>) => span
        | TypeNode::Sequence(<span: span, element: element>) => span
        | TypeNode::Reference(<span: span, inner: inner, mutable: mutable>) => span
        | TypeNode::Tuple(<span: span, elements: elements>) => span
        | TypeNode::Relation(<span: span, fields: fields>) => span
        | TypeNode::Inferred(<span: span>) => span
        | TypeNode::FunctionType(<span: span, parameters: parameters, result: result, external: external>) => span
        | TypeNode::FixedSequence(<span: span, element: element, length: length>) => span
        | TypeNode::RawPointer(<span: span, target: target, mutable: mutable>) => span

// Span from the start of one token through the end of another.
fn tokenRange(state: &CompilerState, start: ParserCursor, end: ParserCursor) -> Span:
    return <
        start: tokenSpan(state, start).start
        end: tokenSpan(state, end).end
    >

fn spanThrough(state: &CompilerState, startNode: AstNode, endToken: ParserCursor) -> Span:
    return <
        start: astSpanOf(startNode).start
        end: tokenSpan(state, endToken).end
    >

fn prefixSpan(state: &CompilerState, operatorToken: ParserCursor, operand: AstNode) -> Span:
    return <
        start: tokenSpan(state, operatorToken).start
        end: astSpanOf(operand).end
    >

fn crossingSpan(state: &CompilerState, left: AstNode, right: AstNode) -> Span:
    return <
        start: astSpanOf(left).start
        end: astSpanOf(right).end
    >

// ── Expressions ──

// Primary expressions: dispatch on the token, then parse that form. A sub-parser is only
// called for a form it owns, so anything malformed inside it is a real error and the node
// it returns always exists.
@[!pub]
fn parsePrimary(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    return match tokKind(state, cursor.position):
        | TokenKind::True => parseBooleanLiteral(state, cursor, true)
        | TokenKind::False => parseBooleanLiteral(state, cursor, false)
        | TokenKind::None => parseNoneLiteral(state, cursor)
        | TokenKind::Int => parseIntegerExpr(state, cursor)
        | TokenKind::Dex => parseDexExpr(state, cursor)
        | TokenKind::Ident => parseIdentifierExpr(state, cursor)
        | TokenKind::String | TokenKind::Interp => parseStringLiteral(state, cursor)
        | TokenKind::LParen => parseParenthesized(state, cursor)
        | TokenKind::LBracket => parseSequenceLiteral(state, cursor)
        | TokenKind::At => parseAtExpression(state, cursor)
        | TokenKind::Match => parseMatchExpression(state, cursor)
        | TokenKind::If => parseIfExpression(state, cursor)
        | TokenKind::Loop => parseLoopExpression(state, cursor)
        | TokenKind::While => parseWhileExpression(state, cursor)
        | TokenKind::For => parseForExpression(state, cursor)
        | TokenKind::Unsafe => parseUnsafeExpression(state, cursor)
        | TokenKind::LBrace => parseMappingLiteral(state, cursor)
        | TokenKind::Lt => parseRelationValue(state, cursor)
        | TokenKind::Dot => parseRelativeVariant(state, cursor)
        | TokenKind::Fn => parseFnExpression(state, cursor)
        | _ =>
            if isNameTokenKind(tokKind(state, cursor.position)):
                return parseIdentifierExpr(state, cursor)
            return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "unexpected token in expression: '" + tokLexeme(state, cursor.position) + "'", tokenSpan(state, cursor))

fn parseBooleanLiteral(state: &mut CompilerState, cursor: ParserCursor, value: bool) -> ExprResult:
    return <
        cursor: advanceToken(cursor)
        node: AstNode::Bool(<span: tokenSpan(state, cursor), value: value>)
    >

// `none` is a singleton literal, not an enum variant (§1.4, §5.6).
fn parseNoneLiteral(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    return <
        cursor: advanceToken(cursor)
        node: AstNode::None(<span: tokenSpan(state, cursor)>)
    >

// Digits of an integer literal with separators removed. The lexer validated the lexeme with
// the same parser, so a failure here is unreachable; the raw text is kept if it happens.
fn normalizedIntegerDigits(text: string) -> string:
    literal := parseIntegerLiteral(text)
    catch:
        | _ => return text
    return literal.digits

// An integer literal is an exact value, not a word: `int` is an unbounded mathematical
// integer (§5.13), so the node keeps the exact decimal digits and the encoding layer
// chooses a carrier once the target is known.
fn parseIntegerExpr(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    digitsIndex := internString(state, normalizedIntegerDigits(tokLexeme(state, cursor.position)))
    return <
        cursor: advanceToken(cursor)
        node: AstNode::Int(<span: tokenSpan(state, cursor), digits: digitsIndex>)
    >

// A decimal literal is an exact decimal (§5.13): its own text is kept.
fn parseDexExpr(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    textIndex := internString(state, tokLexeme(state, cursor.position))
    return <
        cursor: advanceToken(cursor)
        node: AstNode::Dex(<span: tokenSpan(state, cursor), text: textIndex>)
    >

// Identifier-shaped primaries.
//
//   name              variable reference
//   Enum::Variant     qualified name (enum value, module member, spec root)
//   Variant           only valid in a pattern: an expression must say which enum it means
//                     (§7.3), so a bare upper-case name reports that instead of becoming a
//                     variable the checker would fail to find.
fn parseIdentifierExpr(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    text := tokLexeme(state, cursor.position)
    afterFirst := advanceToken(cursor)

    if checkKind(state, afterFirst, TokenKind::PathSep):
        segments: [int], mut = [internString(state, text)]
        current: ParserCursor, mut = afterFirst
        while checkKind(state, current, TokenKind::PathSep):
            nameCursor := advanceToken(current)
            if isNameTokenKind(tokKind(state, nameCursor.position)) == false:
                return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected a name after '::', found '" + tokLexeme(state, nameCursor.position) + "'", tokenSpan(state, nameCursor))
            segments = [...segments, internString(state, tokLexeme(state, nameCursor.position))]
            current = advanceToken(nameCursor)
        return <
            cursor: current
            node: AstNode::Path(<span: tokenRange(state, cursor, current), segments: segments>)
        >

    // A bare name is an ordinary value. A variant construction names its enum:
    // `Enum::Variant` in expressions (§7.3) or `.Variant` relative to the expected
    // type (§7.4). Deciding by the spelling's first letter would make a name's
    // meaning depend on how it is capitalized, which the language does not do.
    nameIndex := internString(state, text)
    return <
        cursor: afterFirst
        node: AstNode::Ident(<span: tokenSpan(state, cursor), name: nameIndex>)
    >

// ── Strings ──

// A string literal is a run of parts: STRING text and INTERP holes alternate. A literal
// without holes is a run of one part.
//
// Hole expressions are not parsed here: their source text is kept in the node and re-lexed
// after the main token stream is finished, which lets each hole be parsed independently
// with its own layout context.
@[!pub]
fn parseStringLiteral(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    kind := tokKind(state, cursor.position)
    if kind != TokenKind::String && kind != TokenKind::Interp:
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected a string literal", tokenSpan(state, cursor))

    parts: [InterpPart], mut = []
    current: ParserCursor, mut = cursor
    while isStringPart(state, current.position):
        parts = [...parts, stringPart(state, current)]
        current = advanceToken(current)
    span := <start: parts[0].span.start, end: parts[sequenceCount(parts) - 1].span.end>
    if sequenceCount(parts) == 1:
        onlyPart := parts[0]
        plainPart := match onlyPart.format:
            | none => true
            | present => false
        if plainPart:
            return match onlyPart.expression:
                | AstNode::String(<span: partSpan, text: text>) => <cursor: current, node: AstNode::String(<span: partSpan, text: text>)>
                | _ => <cursor: current, node: AstNode::Interp(<span: span, parts: parts>)>
    return <cursor: current, node: AstNode::Interp(<span: span, parts: parts>)>

fn isStringPart(state: &CompilerState, position: int) -> bool:
    kind := tokKind(state, position)
    return kind == TokenKind::String || kind == TokenKind::Interp

// One part: literal text, or a hole whose text is re-lexed and parsed as an expression with an optional format specifier.
fn stringPart(state: &mut CompilerState, cursor: ParserCursor) -> InterpPart:
    span := tokenSpan(state, cursor)
    textIndex := internString(state, tokLexeme(state, cursor.position))
    return match tokKind(state, cursor.position):
        | TokenKind::String => <span: span, expression: AstNode::String(<span: span, text: textIndex>), format: none>
        | _ => holePart(state, span, textIndex)

// A hole's text is `<expression>[:<format>]`. The colon that starts a format is the last top-level colon whose suffix is exactly a
// §9.9 format specifier; anything else is part of the expression.
fn holePart(state: &mut CompilerState, span: Span, textIndex: int) -> InterpPart:
    holeText := internedString(state, textIndex)
    return match formatColonOf(holeText):
        | none =>
            <span: span, expression: parseHoleText(state, span, holeText), format: none>
        | found =>
            expressionText := substr(holeText, 0, found)
            specText := substr(holeText, found + 1, strlen(holeText) - found - 1)
            <span: span, expression: parseHoleText(state, span, expressionText), format: formatSpecOf(specText)>

// The top-level colon of a hole, guessed only when the text after it is a format specifier. Nesting groups, string literals, and
// comments are skipped so a colon inside them never splits the hole.
//
// `<` and `>` are ambiguous: they group a named relation, and they compare. A `<` groups only where an expression may start
// (after the hole start or a separator), which keeps `a < b` a comparison instead of an unclosed group; a `>` closes a group
// only while one is open, so `a > b` cannot close something that was not opened.
fn formatColonOf(holeText: string) -> int?:
    length := strlen(holeText)
    position: int, mut = 0
    depth: int, mut = 0
    angleDepth: int, mut = 0
    inString: int, mut = 0
    previous: string, mut = ""
    candidate: int?, mut = none
    skipNext: bool, mut = false
    pendingSlash: bool, mut = false
    inLineComment: bool, mut = false
    blockDepth: int, mut = 0
    commentPrevious: string, mut = ""
    for character in holeText:
        characterStart := position
        position += strlen(character)
        if skipNext:
            skipNext = false
            next
        if inLineComment:
            if character == "\n":
                inLineComment = false
            next
        if blockDepth > 0:
            if commentPrevious == "/" && character == "*":
                blockDepth += 1
                commentPrevious = ""
            else if commentPrevious == "*" && character == "/":
                blockDepth -= 1
                commentPrevious = ""
            else:
                commentPrevious = character
            next
        if pendingSlash:
            pendingSlash = false
            if character == "/":
                inLineComment = true
                previous = "/"
                next
            if character == "*":
                blockDepth = 1
                commentPrevious = ""
                previous = "/"
                next
            previous = "/"
        match character:
            | "\"" =>
                inString = 1 - inString
                previous = "\""
            | "\\" =>
                if inString == 1:
                    skipNext = true
                previous = "\\"
            | "/" => pendingSlash = true
            | "(" | "[" | "{" =>
                depth += 1
                previous = character
            | ")" | "]" | "}" =>
                depth -= 1
                previous = character
            | "<" =>
                if opensAngleGroup(previous):
                    angleDepth += 1
                previous = "<"
            | ">" =>
                if angleDepth > 0:
                    angleDepth -= 1
                previous = ">"
            | ":" =>
                if depth == 0 && angleDepth == 0 && inString == 0:
                    candidate = characterStart
                previous = ":"
            | _ =>
                if character != " " && character != "\t" && character != "\n" && character != "\r":
                    previous = character
    return match candidate:
        | none => none
        | found =>
            suffix := substr(holeText, found + 1, length - found - 1)
            match formatSpecOf(suffix):
                | none => none
                | present => found

// Whether a `<` at this point can open a grouping: it needs the position where an expression may begin, not the position after a
// value.
fn opensAngleGroup(previous: string) -> bool:
    return match previous:
        | "" => true
        | "(" | "," | "[" | "{" | ":" | "=" | "+" | "-" | "*" | "/" | "%" | "&" | "|" | "!" | "<" | ">" => true
        | _ => false

// The §9.9 format specifier grammar. A spelling outside it is not a format, which makes the colon part of the expression.
fn formatSpecOf(specText: string) -> FormatSpec?:
    length := strlen(specText)
    if length == 0:
        return none
    first := substr(specText, 0, 1)
    return match first:
        | "d" => singleCharacterSpec(specText, FormatSpec::Decimal)
        | "x" => singleCharacterSpec(specText, FormatSpec::Hex)
        | "b" => singleCharacterSpec(specText, FormatSpec::Binary)
        | "." =>
            match fixedDigitsOf(specText):
                | none => none
                | digits => FormatSpec::Fixed(<digits: digits>)
        | "<" =>
            match widthOf(specText):
                | none => none
                | width => FormatSpec::Left(<width: width>)
        | ">" =>
            match widthOf(specText):
                | none => none
                | width => FormatSpec::Right(<width: width>)
        | "^" =>
            match widthOf(specText):
                | none => none
                | width => FormatSpec::Center(<width: width>)
        | _ => none

fn singleCharacterSpec(specText: string, spec: FormatSpec) -> FormatSpec?:
    match strlen(specText):
        | 1 => return spec
        | _ => return none

// `.Nf`: the digits count, then `f`.
fn fixedDigitsOf(specText: string) -> int?:
    length := strlen(specText)
    if length < 3:
        return none
    if substr(specText, length - 1, 1) != "f":
        return none
    return positiveDigitsOf(specText, 1, length - 1)

// `<N`, `>N`, `^N`: the alignment byte, then the width digits.
fn widthOf(specText: string) -> int?:
    return positiveDigitsOf(specText, 1, strlen(specText))

fn positiveDigitsOf(specText: string, start: int, end: int) -> int?:
    if end <= start:
        return none
    value: int, mut = 0
    for character in substr(specText, start, end - start):
        digit := match character:
            | "0" => 0
            | "1" => 1
            | "2" => 2
            | "3" => 3
            | "4" => 4
            | "5" => 5
            | "6" => 6
            | "7" => 7
            | "8" => 8
            | "9" => 9
            | _ => return none
        value = value * 10 + digit
    return value

// Parse a hole's expression text with its own lexer pass and parser position. The fragment's tokens are appended after the main
// stream and removed again, so the main parser's positions never move.
fn parseHoleText(state: &mut CompilerState, span: Span, holeText: string) -> AstNode:
    savedCount := sequenceCount(state.tokens)
    fragment := lexFragment(holeText, span.start.file, <index: 0, line: span.start.line, column: span.start.column>, Dialect::V6)
    state.tokens = [...state.tokens, ...fragment.tokens]
    state.diagnostics = [...state.diagnostics, ...fragment.errors]
    parsed := parseExpression(state, <position: savedCount>)
    truncated: [Token], mut = []
    for tokenIndex in 0..savedCount:
        truncated = [...truncated, state.tokens[tokenIndex]]
    state.tokens = truncated
    return parsed.node

fn binaryPrecedence(kind: TokenKind) -> int:
    return match kind:
        | TokenKind::Eq | TokenKind::PlusEq | TokenKind::MinusEq => 1
        | TokenKind::StarEq | TokenKind::SlashEq | TokenKind::Compose => 1
        // Null coalescing (§9.4) binds looser than the logical operators: its right side is a
        // fallback for a whole optional result.
        // `|>` composes pipeline stages in data-flow order (§14.5); it binds looser than any
        // arithmetic and than `??`, and left-associatively so a chain reads top to bottom.
        | TokenKind::PipeGt => 2
        | TokenKind::QuestionQuestion => 3
        // A range binds looser than every arithmetic operator but tighter than assignment, so
        // `x = 1..3` and `1+2..3+4` both mean what they look like.
        | TokenKind::DotDot | TokenKind::DotDotEq => 4
        | TokenKind::PipePipe => 5
        | TokenKind::AndAnd => 6
        | TokenKind::EqEq | TokenKind::BangEq => 7
        | TokenKind::Lt | TokenKind::Gt | TokenKind::LtEq | TokenKind::GtEq => 8
        | TokenKind::Plus | TokenKind::Minus => 9
        | TokenKind::Star | TokenKind::Slash | TokenKind::Percent => 10
        | _ => -1

// Operator code for the tokens that become a Binary node.
fn binaryOperator(kind: TokenKind) -> BinOp:
    return match kind:
        | TokenKind::Plus => BinOp::Add
        | TokenKind::Minus => BinOp::Sub
        | TokenKind::Star => BinOp::Mul
        | TokenKind::Slash => BinOp::Div
        | TokenKind::Percent => BinOp::Mod
        | TokenKind::EqEq => BinOp::Eq
        | TokenKind::BangEq => BinOp::Ne
        | TokenKind::Lt => BinOp::Lt
        | TokenKind::Gt => BinOp::Gt
        | TokenKind::LtEq => BinOp::Le
        | TokenKind::GtEq => BinOp::Ge
        | TokenKind::AndAnd => BinOp::And
        | TokenKind::PipePipe => BinOp::Or
        | _ => BinOp::Add

// An operand in spec mode may be a quantifier: `a && forall(i: int): p` has the quantifier where an ordinary
// operand would be. The `forall`/`exists` shape is only recognised when the spec mode allows implication,
// because a call may legitimately use a parameter label (`f(x: 5)`) and must not be read as a quantifier.
fn parseOperand(state: &mut CompilerState, cursor: ParserCursor, allowImplies: bool, stopAtGt: bool) -> ExprResult:
    if allowImplies && isQuantifierStart(state, cursor):
        return parseQuantified(state, cursor)
    return parseUnary(state, cursor)

// Expression entry: lowest-precedence climb.
@[!pub]
fn parseExpression(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    return parseBinary(state, cursor, 1, false, false)

// Spec expressions (§13) add implication and quantifiers. Ordinary source must keep rejecting
// `==>` (§13.4), so the capability is a parameter rather than a token that is always accepted.
@[!pub]
fn parseSpecExpression(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    if isQuantifierStart(state, cursor):
        return parseQuantified(state, cursor)
    return parseBinary(state, cursor, 1, false, true)

// Precedence climbing. Left associativity comes from parsing the right side at
// `precedence + 1`; no operator in ordinary source needs right associativity.
fn parseBinary(state: &mut CompilerState, cursor: ParserCursor, minimum: int, stopAtGt: bool, allowImplies: bool) -> ExprResult:
    leftOutcome := parseOperand(state, cursor, allowImplies, stopAtGt)
    // A block-like expression ends a statement's value: `if …:` or `match …:` followed by
    // `*` or `-` starts a new statement, not an operand. Without this, `if c: a` and `-b` on
    // the next line would parse as a subtraction.
    if isBlockLike(leftOutcome.node):
        return leftOutcome
    leftNode: AstNode, mut = leftOutcome.node
    current: ParserCursor, mut = leftOutcome.cursor
    while true:
        kind := tokKind(state, current.position)
        // Inside `<name: value>` a bare `>` closes the literal instead of comparing (§3.2,
        // §1.4): the closing marker is decided by position, never by whitespace.
        if stopAtGt && kind == TokenKind::Gt:
            break
        // `==>` binds loosest of all and is right-associative (§13.4); outside a spec expression
        // it is not an operator at all, so ordinary source still rejects it.
        implies := false
        precedence := binaryPrecedence(kind)
        if kind == TokenKind::Implies:
            if allowImplies == false:
                break
            implies = true
            precedence = 0
        if precedence < minimum:
            break
        operatorToken: ParserCursor, mut = current
        current = advanceToken(current)
        rightMinimum := if implies => 0 else => precedence + 1
        rightOutcome := parseBinary(state, current, rightMinimum, stopAtGt, allowImplies)
        current = rightOutcome.cursor
        leftNode = if implies => implyNode(state, leftNode, rightOutcome.node)
        else => binaryNode(state, leftNode, rightOutcome.node, operatorToken)
    return <cursor: current, node: leftNode>

// `=` and `>|` have their own variants; compound assignment expands to
// `target = target op value`, so later passes see one form only.
fn binaryNode(state: &mut CompilerState, left: AstNode, right: AstNode, operatorToken: ParserCursor) -> AstNode:
    span := crossingSpan(state, left, right)
    kind := tokKind(state, operatorToken.position)
    return match kind:
        | TokenKind::Eq => AstNode::Assign(<span: span, target: left, value: right>)
        | TokenKind::Compose => AstNode::Compose(<span: span, left: left, right: right>)
        | TokenKind::QuestionQuestion => AstNode::Coalesce(<span: span, left: left, right: right>)
        | TokenKind::PipeGt => AstNode::Pipeline(<span: span, left: left, right: right>)
        | TokenKind::DotDot => AstNode::Range(<span: span, start: left, end: right, inclusive: false>)
        | TokenKind::DotDotEq => AstNode::Range(<span: span, start: left, end: right, inclusive: true>)
        | TokenKind::PlusEq => compoundAssignNode(left, right, BinOp::Add, span)
        | TokenKind::MinusEq => compoundAssignNode(left, right, BinOp::Sub, span)
        | TokenKind::StarEq => compoundAssignNode(left, right, BinOp::Mul, span)
        | TokenKind::SlashEq => compoundAssignNode(left, right, BinOp::Div, span)
        | _ => AstNode::Binary(<span: span, left: left, right: right, operator: binaryOperator(kind)>)

fn compoundAssignNode(target: AstNode, value: AstNode, operator: BinOp, span: Span) -> AstNode:
    inner := AstNode::Binary(<span: span, left: target, right: value, operator: operator>)
    return AstNode::Assign(<span: span, target: target, value: inner>)

// ── Unary ──

// Prefix operators bind tighter than every binary operator, so `-a * b` is `(-a) * b`.
@[!pub]
fn parseUnary(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    return match tokKind(state, cursor.position):
        | TokenKind::Minus => unaryNode(state, cursor, UnOp::Neg, false)
        | TokenKind::Bang => unaryNode(state, cursor, UnOp::Not, false)
        | TokenKind::Star => unaryNode(state, cursor, UnOp::Deref, false)
        | TokenKind::Ampersand => referenceNode(state, cursor)
        | _ => parsePostfix(state, cursor)

fn unaryNode(state: &mut CompilerState, cursor: ParserCursor, operator: UnOp, mutable: bool) -> ExprResult:
    operatorToken := cursor
    operand := parseUnary(state, advanceToken(cursor))
    span := prefixSpan(state, operatorToken, operand.node)
    return <
        cursor: operand.cursor
        node: AstNode::Unary(<span: span, operator: operator, operand: operand.node, mutable: mutable>)
    >

// `&e` and `&mut e`. The `mut` flag is part of the variant.
fn referenceNode(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    afterAmpersand := advanceToken(cursor)
    mutable := checkKind(state, afterAmpersand, TokenKind::Mut)
    operandStart := if mutable => advanceToken(afterAmpersand) else => afterAmpersand
    operand := parseUnary(state, operandStart)
    span := prefixSpan(state, cursor, operand.node)
    return <
        cursor: operand.cursor
        node: AstNode::Unary(<span: span, operator: UnOp::Ref, operand: operand.node, mutable: mutable>)
    >

// ── Postfix ──

// Call, member access and index form a chain: `a.b(1)[2]` grows left to right.
@[!pub]
fn parsePostfix(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    base := parsePrimary(state, cursor)
    node: AstNode, mut = base.node
    current: ParserCursor, mut = base.cursor
    while isPostfixStart(state, current.position) || isUpdateStart(state, current.position):
        match tokKind(state, current.position):
            | TokenKind::LParen =>
                opened := advanceToken(current)
                arguments: [AstNode], mut = []
                after: ParserCursor, mut = opened
                if checkKind(state, after, TokenKind::RParen) == false:
                    parsed := parseExpression(state, after)
                    arguments = [...arguments, parsed.node]
                    after = parsed.cursor
                    while checkKind(state, after, TokenKind::Comma):
                        nextStart := advanceToken(after)
                        if checkKind(state, nextStart, TokenKind::RParen):
                            after = nextStart
                            break
                        following := parseExpression(state, nextStart)
                        arguments = [...arguments, following.node]
                        after = following.cursor
                span := spanThrough(state, node, after)
                node = AstNode::Call(<span: span, callee: node, arguments: arguments>)
                current = expectKind(state, after, TokenKind::RParen)
            | TokenKind::Dot =>
                if checkKindAt(state, current.position + 1, TokenKind::LBrace):
                    projected := parseProjection(state, node, current)
                    node = projected.node
                    current = projected.cursor
                else:
                    member := parseMemberAccess(state, node, current, false)
                    node = member.node
                    current = member.cursor
            | TokenKind::QuestionDot =>
                member := parseMemberAccess(state, node, current, true)
                node = member.node
                current = member.cursor
            | TokenKind::DotDotDot =>
                current = advanceToken(current)
                updated := parseUpdate(state, node, current)
                node = updated.node
                current = updated.cursor
            | TokenKind::LBracket =>
                indexed := parseIndexAccess(state, node, current, false)
                node = indexed.node
                current = indexed.cursor
            | _ =>
                indexed := parseIndexAccess(state, node, current, true)
                node = indexed.node
                current = indexed.cursor
    return <cursor: current, node>

fn isPostfixStart(state: &CompilerState, position: int) -> bool:
    kind := tokKind(state, position)
    if kind == TokenKind::LParen || kind == TokenKind::Dot || kind == TokenKind::LBracket:
        return true
    if kind == TokenKind::QuestionDot:
        return true
    // `?[` is safe indexing (§9.4); a bare `?` is not a postfix operator.
    return kind == TokenKind::Question && tokKind(state, position + 1) == TokenKind::LBracket

// `...` is a postfix update marker only when a `{` follows it; anywhere else it opens a
// spread (§3.9, §3.10). The two readings are decided by that lookahead, which is why the
// scanner keeps `...` as one token and the parser branches on the next kind.
fn isUpdateStart(state: &CompilerState, position: int) -> bool:
    if tokKind(state, position) != TokenKind::DotDotDot:
        return false
    return tokKind(state, position + 1) == TokenKind::LBrace

// ── Delimited forms ──

// `(...)`: `()` empty tuple, `(e)` grouping, `(e1, e2)` tuple literal.
@[!pub]
fn parseParenthesized(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    opened := advanceToken(cursor)
    if checkKind(state, opened, TokenKind::RParen):
        closed := advanceToken(opened)
        return <
            cursor: closed
            node: AstNode::Tuple(<span: tokenSpan(state, cursor), elements: []>)
        >

    first := parseExpression(state, opened)
    if checkKind(state, first.cursor, TokenKind::Comma) == false:
        closed := expectKind(state, first.cursor, TokenKind::RParen)
        return <cursor: closed, node: first.node>

    if checkKind(state, advanceToken(first.cursor), TokenKind::RParen):
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "trailing comma is not supported in a tuple literal", tokenSpan(state, first.cursor))

    elements: [AstNode], mut = [first.node]
    parsed := parseExpression(state, advanceToken(first.cursor))
    elements = [...elements, parsed.node]
    current: ParserCursor, mut = parsed.cursor
    while checkKind(state, current, TokenKind::Comma):
        following := parseExpression(state, advanceToken(current))
        elements = [...elements, following.node]
        current = following.cursor

    span := spanThrough(state, first.node, current)
    closed := expectKind(state, current, TokenKind::RParen)
    return <cursor: closed, node: AstNode::Tuple(<span, elements>)>

// `[...]` is a sequence literal; an element may be a spread `...expr` (§3.10).
@[!pub]
fn parseSequenceLiteral(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    opened := advanceToken(cursor)
    elements: [AstNode], mut = []
    current: ParserCursor, mut = skipDelimitedLayout(state, opened)

    if checkKind(state, current, TokenKind::RBracket) == false:
        first := parseSequenceElement(state, current)
        elements = [...elements, first.node]
        current = skipDelimitedLayout(state, first.cursor)
        while checkKind(state, current, TokenKind::Comma):
            followingStart := skipDelimitedLayout(state, advanceToken(current))
            if checkKind(state, followingStart, TokenKind::RBracket):
                current = followingStart
                break
            following := parseSequenceElement(state, followingStart)
            elements = [...elements, following.node]
            current = skipDelimitedLayout(state, following.cursor)

    span := tokenRange(state, cursor, current)
    closed := expectKind(state, current, TokenKind::RBracket)
    return <cursor: closed, node: AstNode::Sequence(<span, elements>)>

fn parseSequenceElement(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    if checkKind(state, cursor, TokenKind::DotDotDot) == false:
        return parseExpression(state, cursor)
    value := parseExpression(state, advanceToken(cursor))
    span := prefixSpan(state, cursor, value.node)
    return <cursor: value.cursor, node: AstNode::Spread(<span: span, value: value.node>)>

// ── Statements ──

// A statement is an expression plus the control-flow forms that are not expressions.
// Statement boundaries are the caller's business: a block decides where one statement ends,
// because that is where the layout tokens live.
@[!pub]
fn parseStatement(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    return match tokKind(state, cursor.position):
        | TokenKind::Return => parseReturnStatement(state, cursor)
        | TokenKind::Break => payloadlessStatement(state, cursor, true)
        | TokenKind::Next => payloadlessStatement(state, cursor, false)
        | TokenKind::Hash => parseDirective(state, cursor)
        | TokenKind::Go => parseGoExpression(state, cursor)
        | TokenKind::Await => parseAwaitExpression(state, cursor)
        | TokenKind::Yield => parseYieldStatement(state, cursor)
        | _ => parseDeclarationOrExpression(state, cursor)

// `return` forms (§11.1):
//
//   return              empty normal completion
//   return value        normal completion carrying a value
//   return Err error    error completion; the error value is an ordinary value
//   return Ok(value)    normal completion with the marker written out
//
// `Ok` and `Err` are ordinary state constructors, not keywords (§1.3.4), so they are
// recognised by name and only in return position. Elsewhere `Ok(x)` is an ordinary call.
fn parseReturnStatement(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    keyword := cursor
    following := advanceToken(cursor)

    if atLineEnd(state, following):
        return <
            cursor: following
            node: AstNode::Return(<span: tokenSpan(state, keyword), value: none, errored: false>)
        >

    if isNameToken(state, following, "Err"):
        afterMarker := advanceToken(following)
        if atLineEnd(state, afterMarker):
            return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "'return Err' needs the error value", tokenSpan(state, following))
        value := parseExpression(state, afterMarker)
        return <
            cursor: value.cursor
            node: AstNode::Return(<span: prefixSpan(state, keyword, value.node), value: value.node, errored: true>)
        >

    if isNameToken(state, following, "Ok"):
        afterMarker := advanceToken(following)
        if checkKind(state, afterMarker, TokenKind::LParen):
            opened := advanceToken(afterMarker)
            value := parseExpression(state, opened)
            closed := expectKind(state, value.cursor, TokenKind::RParen)
            return <
                cursor: closed
                node: AstNode::Return(<span: prefixSpan(state, keyword, value.node), value: value.node, errored: false>)
            >

    value := parseExpression(state, following)
    return <
        cursor: value.cursor
        node: AstNode::Return(<span: prefixSpan(state, keyword, value.node), value: value.node, errored: false>)
    >

// `break` and `next` carry nothing; their loop is resolved from context.
fn payloadlessStatement(state: &mut CompilerState, cursor: ParserCursor, isBreak: bool) -> ExprResult:
    span := tokenSpan(state, cursor)
    node := if isBreak => AstNode::Break(<span: span>) else => AstNode::Next(<span: span>)
    return <cursor: advanceToken(cursor), node>

// ── Blocks ──

// A block is an indented region: `: NEWLINE INDENT statement ... DEDENT`. The layout tokens
// are consumed, never derived. An empty region is a legal empty block.
@[!pub]
fn parseBlock(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    head := expectRegionHead(state, cursor)
    return match head:
        | RegionBody::Empty(<cursor: afterHead>) =>
            emptyBlock(state, cursor, afterHead)
        | RegionBody::Opened(<cursor: afterIndent>) =>
            openedBlock(state, cursor, afterIndent)

fn emptyBlock(state: &mut CompilerState, colonCursor: ParserCursor, afterHead: ParserCursor) -> ExprResult:
    return <
        cursor: afterHead
        node: AstNode::Block(<span: tokenSpan(state, colonCursor), statements: []>)
    >

fn openedBlock(state: &mut CompilerState, colonCursor: ParserCursor, afterIndent: ParserCursor) -> ExprResult:
    body := parseBlockBody(state, afterIndent)
    span := match body.statements:
        | [] => tokenSpan(state, colonCursor)
        | statements => prefixSpan(state, colonCursor, lastItemOr(statements, statements[0]))
    return <
        cursor: body.cursor
        node: AstNode::Block(<span: span, statements: body.statements>)
    >

type BlockBody = <
    cursor: ParserCursor
    statements: [AstNode]
>

// Statements are separated by line boundaries and the region ends at DEDENT. A missing
// DEDENT at EOF is reported here, because this is the only place that knows a region is open.
fn startsGeneratedDeclaration(state: &CompilerState, cursor: ParserCursor) -> bool:
    return match tokKind(state, cursor.position):
        | TokenKind::Fn | TokenKind::Type | TokenKind::Enum | TokenKind::Interface | TokenKind::Impl => true
        | _ => false

fn parseBlockBody(state: &mut CompilerState, cursor: ParserCursor) -> BlockBody:
    statements: [AstNode], mut = []
    current: ParserCursor, mut = skipNewlines(state, cursor)
    while current.position < sequenceCount(state.tokens) && checkKind(state, current, TokenKind::Dedent) == false:
        if isEofKind(tokKind(state, current.position)):
            return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "unterminated block: expected DEDENT before end of file", tokenSpan(state, current))
        if state.comptimeDepth > 0 && startsGeneratedDeclaration(state, current):
            declarations := parseTopLevelDecl(state, current)
            for declaration in declarations.declarations:
                statements = [...statements, AstNode::DeclarationItem(<span: astSpanOf(declaration), declaration: declaration>)]
            current = skipNewlines(state, declarations.cursor)
            next
        statement := parseStatement(state, current)
        ended := endLine(state, statement.cursor)
        // `catch` must follow the statement it handles, at the same layout level. The scanner
        // has already emitted INDENT/DEDENT for a deeper or shallower line, so seeing the
        // keyword here is exactly "same level".
        if checkKind(state, ended, TokenKind::Catch):
            caught := parseCatchClause(state, ended, statement.node)
            statements = [...statements, caught.node]
            current = skipNewlines(state, caught.cursor)
        else:
            statements = [...statements, statement.node]
            current = skipNewlines(state, ended)
    closed := closeRegion(state, current)
    return <cursor: closed, statements>

// ── Bodies ──

// A body is decided by the colon token the scanner produced, not by looking ahead.
@[!pub]
fn parseBody(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    return match tokKind(state, cursor.position):
        | TokenKind::ColonBlock => parseBlock(state, cursor)
        | TokenKind::ColonDecl => inlineBody(state, cursor)
        | _ =>
            return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected ':' to start a body, found '" + tokLexeme(state, cursor.position) + "'", tokenSpan(state, cursor))

// A single-expression body is the expression itself; its value is the body's value.
fn inlineBody(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    value := parseExpression(state, advanceToken(cursor))
    ended := endLine(state, value.cursor)
    return <cursor: ended, node: value.node>

// ── Labels ──

// Function labels: `@[item, item]`, one group per line (§1.3.5, §13). `@[]` is a prefix
// mechanism that modifies the following function; it declares nothing itself.
type LabelSet = <
    cursor: ParserCursor
    labels: [AstNode]
>

@[!pub]
fn parseLabels(state: &mut CompilerState, cursor: ParserCursor) -> LabelSet:
    labels: [AstNode], mut = []
    current: ParserCursor, mut = cursor
    while checkKind(state, current, TokenKind::At):
        group := parseLabelGroup(state, current)
        for label in group.labels:
            match labelDiagnostic(state, label):
                | none =>
                    next
                | found =>
                    return Err found
        current = labelLineEnd(state, group.cursor)
        labels = [...labels, ...group.labels]
    return <cursor: current, labels>

type LabelGroup = <
    cursor: ParserCursor
    labels: [AstNode]
>

fn parseLabelGroup(state: &mut CompilerState, cursor: ParserCursor) -> LabelGroup:
    opened := expectKind(state, advanceToken(cursor), TokenKind::LBracket)
    items: [AstNode], mut = []
    current: ParserCursor, mut = opened

    if checkKind(state, current, TokenKind::RBracket) == false:
        first := parseLabelItem(state, current)
        items = [...items, first.node]
        current = first.cursor
        while checkKind(state, current, TokenKind::Comma):
            if checkKind(state, advanceToken(current), TokenKind::Newline):
                return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "a function label group must be written on a single line", tokenSpan(state, current))
            following := parseLabelItem(state, advanceToken(current))
            items = [...items, following.node]
            current = following.cursor

    closed := expectKind(state, current, TokenKind::RBracket)
    return <cursor: closed, labels: items>

// One label item: `[!][-]name[(arguments)]`.
//
// `unsafe` is the single word that is both a keyword (§1.3.1) and a label name (§1.3.5).
// Arguments are label metadata, not call arguments (`hotpatch(ver=1)`), so they are kept as
// raw token lexemes.
fn parseLabelItem(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    forced := checkKind(state, cursor, TokenKind::Bang)
    afterForced := if forced => advanceToken(cursor) else => cursor
    negative := checkKind(state, afterForced, TokenKind::Minus)
    nameCursor := afterForced
    if negative:
        if checkKind(state, advanceToken(afterForced), TokenKind::Bang):
            return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "'!' must precede '-' in a label: write '!-name', not '-!name'", tokenSpan(state, afterForced))
        nameCursor = advanceToken(afterForced)

    nameKind := tokKind(state, nameCursor.position)
    if nameKind != TokenKind::Ident && nameKind != TokenKind::Unsafe:
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected a function label name, found '" + tokLexeme(state, nameCursor.position) + "'", tokenSpan(state, nameCursor))
    nameIndex := internString(state, tokLexeme(state, nameCursor.position))
    afterName := advanceToken(nameCursor)

    arguments: [int], mut = []
    endToken: ParserCursor, mut = nameCursor
    afterArguments: ParserCursor, mut = afterName
    if checkKind(state, afterName, TokenKind::LParen):
        captured := captureBalancedArguments(state, afterName)
        arguments = captured.arguments
        endToken = captured.closing
        afterArguments = advanceToken(captured.closing)

    return <
        cursor: afterArguments
        node: AstNode::Label(<span: tokenRange(state, cursor, endToken), name: nameIndex, forced: forced, negative: negative, arguments: arguments>)
    >

type CapturedArguments = <
    arguments: [int]
    closing: ParserCursor
>

// Keep the argument source as a list of interned lexemes, one per token, with nested
// parentheses balanced. No expression is built: label arguments are compile-time metadata
// whose grammar belongs to the label.
fn captureBalancedArguments(state: &mut CompilerState, open: ParserCursor) -> CapturedArguments:
    captured: [int], mut = []
    depth: int, mut = 0
    current: ParserCursor, mut = advanceToken(open)
    while checkKind(state, current, TokenKind::Eof) == false:
        kind := tokKind(state, current.position)
        if depth == 0 && kind == TokenKind::RParen:
            return <arguments: captured, closing: current>
        if kind == TokenKind::LParen:
            depth += 1
        if kind == TokenKind::RParen:
            depth -= 1
        captured = [...captured, internString(state, tokLexeme(state, current.position))]
        current = advanceToken(current)
    return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "unterminated label arguments: expected ')' before end of file", tokenSpan(state, current))

// The line after a label group: exactly one line break, and not a blank line.
fn labelLineEnd(state: &CompilerState, cursor: ParserCursor) -> ParserCursor:
    if checkKind(state, cursor, TokenKind::Newline) == false:
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "a function label group must be written on its own line", tokenSpan(state, cursor))
    following := advanceToken(cursor)
    if checkKind(state, following, TokenKind::Newline):
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "a blank line cannot separate a label group from its function", tokenSpan(state, following))
    return following

// §13 polarity table: flow/comptime/apx/executionDomain take all four forms; lazy is
// negative only; unsafe is forced only; spec is bare only; pub/extern/ffi/hotpatch/syntax
// have no negative form. An unknown name is reported because a mistyped label would
// otherwise silently drop a visibility or evaluation-mode request.
fn labelDiagnostic(state: &CompilerState, label: AstNode) -> Diagnostic?:
    return match label:
        | AstNode::Label(<span: span, name: nameIndex, forced: forced, negative: negative, arguments: arguments>) =>
            labelFormDiagnostic(internedString(state, nameIndex), forced, negative, span)
        | _ => none

fn labelFormDiagnostic(name: string, forced: bool, negative: bool, span: Span) -> Diagnostic?:
    return match name:
        | "flow" | "comptime" | "apx" | "executionDomain" => none
        | "lazy" =>
            if negative => none else => labelError("label 'lazy' only supports the negative form '-lazy' or '!-lazy'", span)
        | "unsafe" =>
            if forced && negative == false => none else => labelError("label 'unsafe' only supports the forced form '@[!unsafe]'", span)
        | "builtin" =>
            if forced && negative == false => none else => labelError("label 'builtin' only supports the forced form '@[!builtin]'", span)
        | "spec" =>
            if forced == false && negative == false => none else => labelError("label 'spec' only supports the bare form '@[spec]'", span)
        | "pub" | "extern" | "ffi" | "hotpatch" | "syntax" =>
            if negative => labelError("label '" + name + "' does not support a negative form", span) else => none
        | _ => labelError("unknown function label '" + name + "'", span)

fn labelError(message: string, span: Span) -> Diagnostic:
    return diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "", <start: <file:0,line:0,column:0>, end: <file:0,line:0,column:0>>)

// ── Compiler primitives ──

// `@name(...)` is a compiler primitive, not a call and not a label (§16 vs §1.3.5). The name
// must come from the closed primitive set.
//
// `@comptime` also has a block form (`@comptime:` followed by a Layout); both forms produce
// the same node with the body as the single argument.
@[!pub]
fn parseAtExpression(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    nameCursor := advanceToken(cursor)
    if checkKind(state, nameCursor, TokenKind::Ident) == false:
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected a compiler primitive name after '@', found '" + tokLexeme(state, nameCursor.position) + "'", tokenSpan(state, nameCursor))
    name := tokLexeme(state, nameCursor.position)
    kind := match primitiveKind(name):
        | none =>
            return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "unknown @ builtin: " + name, tokenSpan(state, nameCursor))
        | found => found

    afterName := advanceToken(nameCursor)
    if checkKind(state, afterName, TokenKind::LParen):
        return primitiveCall(state, cursor, kind, afterName)
    if checkKind(state, afterName, TokenKind::ColonBlock) || checkKind(state, afterName, TokenKind::ColonDecl):
        if kind == PrimitiveKind::Comptime:
            state.comptimeDepth = state.comptimeDepth + 1
            body := parseBody(state, afterName)
            state.comptimeDepth = state.comptimeDepth - 1
            return <
                cursor: body.cursor
                node: AstNode::ComptimeBlock(<span: tokenRange(state, cursor, afterName), body: body.node>)
            >
        body := parseBody(state, afterName)
        return <
            cursor: body.cursor
            node: AstNode::Primitive(<span: tokenRange(state, cursor, afterName), kind: kind, arguments: [body.node]>)
        >

    return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "compiler primitive '@" + name + "' needs an argument list or a ':' body", tokenSpan(state, afterName))

fn primitiveCall(state: &mut CompilerState, atCursor: ParserCursor, kind: PrimitiveKind, openParen: ParserCursor) -> ExprResult:
    arguments: [AstNode], mut = []
    current: ParserCursor, mut = advanceToken(openParen)
    if checkKind(state, current, TokenKind::RParen) == false:
        first := parseExpression(state, current)
        arguments = [...arguments, first.node]
        current = first.cursor
        while checkKind(state, current, TokenKind::Comma):
            following := parseExpression(state, advanceToken(current))
            arguments = [...arguments, following.node]
            current = following.cursor
    span := tokenRange(state, atCursor, current)
    closed := expectKind(state, current, TokenKind::RParen)
    return <cursor: closed, node: AstNode::Primitive(<span, kind, arguments>)>

// ── Types ──

// Minimal type grammar, enough for parameters and return types:
//
//   Type := '&' ['mut'] Type | '[' Type ']' | IDENT '?'*
//
// Builtin names are ordinary identifiers here: §1.3.3 says the type environment provides
// them, and distinguishing builtin from user-defined happens during resolution.
@[!pub]
fn parseType(state: &mut CompilerState, cursor: ParserCursor) -> TypeResult:
    parsed := parseTypeCore(state, cursor)
    return parseOptionalSuffix(state, parsed.cursor, parsed.node)

fn parseTypeCore(state: &mut CompilerState, cursor: ParserCursor) -> TypeResult:
    if checkKind(state, cursor, TokenKind::Ampersand):
        return parseReferenceType(state, cursor)
    if checkKind(state, cursor, TokenKind::Star):
        return parseRawPointerType(state, cursor)
    if checkKind(state, cursor, TokenKind::LBracket):
        return parseSequenceType(state, cursor)
    if checkKind(state, cursor, TokenKind::Ident) && strcmp(tokLexeme(state, cursor.position), "extern") == 0:
        afterExternal := advanceToken(cursor)
        if checkKind(state, afterExternal, TokenKind::Fn):
            return parseFunctionType(state, afterExternal, true)
    if checkKind(state, cursor, TokenKind::Ident):
        return parseNamedType(state, cursor)
    if checkKind(state, cursor, TokenKind::Lt):
        return parseRelationType(state, cursor)
    if checkKind(state, cursor, TokenKind::Fn):
        return parseFunctionType(state, cursor, false)
    if checkKind(state, cursor, TokenKind::LParen):
        return parseTupleType(state, cursor)
    if checkKind(state, cursor, TokenKind::Dot):
        // `.` is the derived type: the type of the value in this position (§5.5). It is a
        // type expression, not a placeholder for "guess later".
        return <
            cursor: advanceToken(cursor)
            node: TypeNode::Inferred(<span: tokenSpan(state, cursor)>)
        >
    return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected a type, found '" + tokLexeme(state, cursor.position) + "'", tokenSpan(state, cursor))

fn parseReferenceType(state: &mut CompilerState, cursor: ParserCursor) -> TypeResult:
    afterAmpersand := advanceToken(cursor)
    mutable := checkKind(state, afterAmpersand, TokenKind::Mut)
    innerStart := if mutable => advanceToken(afterAmpersand) else => afterAmpersand
    inner := parseType(state, innerStart)
    span := <start: tokenSpan(state, cursor).start, end: typeSpanOf(inner.node).end>
    return <
        cursor: inner.cursor
        node: TypeNode::Reference(<span: span, inner: inner.node, mutable: mutable>)
    >

// `[T]` is a dynamically sized sequence; `[T; N]` fixes the dimension (§5.7, §5.8). `N` is a
// compile-time constant expression, and it is a dimension, not a bit width — the same
// distinction as `int` versus a word carrier.
fn parseSequenceType(state: &mut CompilerState, cursor: ParserCursor) -> TypeResult:
    opened := advanceToken(cursor)
    element := parseType(state, opened)
    if checkKind(state, element.cursor, TokenKind::Semi):
        parsedLength := parseExpression(state, advanceToken(element.cursor))
        closed := expectKind(state, parsedLength.cursor, TokenKind::RBracket)
        span := <start: tokenSpan(state, cursor).start, end: tokenSpan(state, closed).end>
        return <
            cursor: closed
            node: TypeNode::FixedSequence(<span: span, element: element.node, length: parsedLength.node>)
        >
    closed := expectKind(state, element.cursor, TokenKind::RBracket)
    span := <start: tokenSpan(state, cursor).start, end: tokenSpan(state, closed).end>
    return <cursor: closed, node: TypeNode::Sequence(<span: span, element: element.node>)>

fn parseNamedType(state: &mut CompilerState, cursor: ParserCursor) -> TypeResult:
    nameIndex := internString(state, tokLexeme(state, cursor.position))
    node := TypeNode::Named(<span: tokenSpan(state, cursor), name: nameIndex>)
    return parseOptionalSuffix(state, advanceToken(cursor), node)

// `T?` binds tighter than any prefix operator on types.
fn parseOptionalSuffix(state: &mut CompilerState, cursor: ParserCursor, inner: TypeNode) -> TypeResult:
    current: ParserCursor, mut = cursor
    node: TypeNode, mut = inner
    while checkKind(state, current, TokenKind::Question):
        span := <start: typeSpanOf(node).start, end: tokenSpan(state, current).end>
        node = TypeNode::Optional(<span: span, inner: node>)
        current = advanceToken(current)
    return <cursor: current, node>

// `Name = Type`, the part after the `type` keyword or after `and`.
fn parseTypeAliasPart(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    nameCursor := cursor
    if checkKind(state, nameCursor, TokenKind::Ident) == false:
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected a type name, found '" + tokLexeme(state, nameCursor.position) + "'", tokenSpan(state, nameCursor))
    nameIndex := internString(state, tokLexeme(state, nameCursor.position))
    equals := expectKind(state, advanceToken(nameCursor), TokenKind::Eq)
    value := parseType(state, equals)
    ended := endLine(state, value.cursor)
    span := <start: tokenSpan(state, nameCursor).start, end: typeSpanOf(value.node).end>
    return <
        cursor: ended
        node: AstNode::TypeAlias(<span: span, name: nameIndex, value: value.node>)
    >

// `<name: Type, ...>` names a relation shape. §1.4: in expression position `<>` is a
// relation literal when its members look like `name:`, and after an expression it is a
// comparison; in type position it is always a relation type.
fn parseRelationType(state: &mut CompilerState, cursor: ParserCursor) -> TypeResult:
    // §1.6: `<>` may span lines, so the members are separated by commas or line
    // boundaries, and the region itself is marked by an opening indent and a
    // closing dedent. Which layout token is allowed depends on where it stands:
    // a dedent before a member would close the region early and is not accepted
    // as a separator.
    opened := skipRelationOpening(state, advanceToken(cursor))
    fields: [TypeField], mut = []
    current: ParserCursor, mut = opened
    if checkKind(state, current, TokenKind::Gt) == false:
        first := parseTypeField(state, current)
        fields = [...fields, first.field]
        current = skipRelationSeparator(state, first.cursor)
        while checkKind(state, current, TokenKind::Gt) == false:
            if isNameTokenKind(tokKind(state, current.position)) == false:
                break
            following := parseTypeField(state, current)
            fields = [...fields, following.field]
            current = skipRelationSeparator(state, following.cursor)
    span := tokenRange(state, cursor, current)
    closed := expectKind(state, skipRelationClosing(state, current), TokenKind::Gt)
    return <cursor: closed, node: TypeNode::Relation(<span, fields>)>

// The layout a relation type may open with: line boundaries and the region's
// indent, in front of the first member.
fn skipRelationOpening(state: &CompilerState, cursor: ParserCursor) -> ParserCursor:
    current: ParserCursor, mut = cursor
    while true:
        kind := tokKind(state, current.position)
        if kind != TokenKind::Newline && kind != TokenKind::Indent:
            break
        current = advanceToken(current)
    return current

// The layout a relation type may close with: line boundaries and the region's
// dedent, in front of `>`.
fn skipRelationClosing(state: &CompilerState, cursor: ParserCursor) -> ParserCursor:
    current: ParserCursor, mut = cursor
    while true:
        kind := tokKind(state, current.position)
        if kind != TokenKind::Newline && kind != TokenKind::Dedent:
            break
        current = advanceToken(current)
    return current

// Members are separated by a comma or a line boundary (§1.6).
fn skipRelationSeparator(state: &CompilerState, cursor: ParserCursor) -> ParserCursor:
    current: ParserCursor, mut = cursor
    if checkKind(state, current, TokenKind::Comma):
        current = advanceToken(current)
    while tokKind(state, current.position) == TokenKind::Newline:
        current = advanceToken(current)
    return current

type TypeFieldResult = <
    cursor: ParserCursor
    field: TypeField
>

fn parseTypeField(state: &mut CompilerState, cursor: ParserCursor) -> TypeFieldResult:
    if isNameTokenKind(tokKind(state, cursor.position)) == false:
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected a field name, found '" + tokLexeme(state, cursor.position) + "'", tokenSpan(state, cursor))
    nameIndex := internString(state, tokLexeme(state, cursor.position))
    colon := expectKind(state, advanceToken(cursor), TokenKind::ColonDecl)
    parsedType := parseType(state, colon)
    span := <start: tokenSpan(state, cursor).start, end: typeSpanOf(parsedType.node).end>
    return <
        cursor: parsedType.cursor
        field: <span: span, name: nameIndex, type: parsedType.node>
    >

// `(A, B)` is a tuple type; `(A)` is grouping and produces `A` itself. The one-line rule for
// parentheses is the scanner's: it never puts a line break inside `(...)`.
fn parseTupleType(state: &mut CompilerState, cursor: ParserCursor) -> TypeResult:
    opened := advanceToken(cursor)
    first := parseType(state, opened)
    if checkKind(state, first.cursor, TokenKind::Comma) == false:
        closed := expectKind(state, first.cursor, TokenKind::RParen)
        return <cursor: closed, node: first.node>

    elements: [TypeNode], mut = [first.node]
    parsed := parseType(state, advanceToken(first.cursor))
    elements = [...elements, parsed.node]
    current: ParserCursor, mut = parsed.cursor
    while checkKind(state, current, TokenKind::Comma):
        following := parseType(state, advanceToken(current))
        elements = [...elements, following.node]
        current = following.cursor
    span := tokenRange(state, cursor, current)
    closed := expectKind(state, current, TokenKind::RParen)
    return <cursor: closed, node: TypeNode::Tuple(<span, elements>)>

// `Name: | Variant ...`, the part after the `enum` keyword or after `and` (§7.1, §7.2).
//
// A variant may carry payload types: `Literal(int)` is one member, `Moved(dex, dex)` is two
// members forming a positional product, and `Moved(<x: dex, y: dex>)` is one member that is a
// relation. The parser keeps the members as written and does not decide the three shapes.
//
// Variant names are registered before payloads are resolved (§7.1), so a payload may refer to
// the enum itself; that ordering belongs to resolution, and the parser only preserves payloads.
fn parseEnumPart(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    nameCursor := cursor
    if checkKind(state, nameCursor, TokenKind::Ident) == false:
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected an enum name, found '" + tokLexeme(state, nameCursor.position) + "'", tokenSpan(state, nameCursor))
    nameIndex := internString(state, tokLexeme(state, nameCursor.position))

    head := expectRegionHead(state, advanceToken(nameCursor))
    return match head:
        | RegionBody::Empty(<cursor: afterHead>) =>
            enumDefinition(state, nameCursor, nameIndex, [], afterHead)
        | RegionBody::Opened(<cursor: afterIndent>) =>
            collectVariants(state, nameCursor, nameIndex, afterIndent)

// An empty region is an enum with no variants. It is syntactically well formed; whether a
// value of that type can exist is a later stage's question.
fn enumDefinition(state: &mut CompilerState, nameCursor: ParserCursor, nameIndex: int, variants: [VariantDecl], endCursor: ParserCursor) -> ExprResult:
    return <
        cursor: endCursor
        node: AstNode::EnumDecl(<span: <start: tokenSpan(state, nameCursor).start, end: tokenSpan(state, endCursor).end>, name: nameIndex, variants: variants>)
    >

fn collectVariants(state: &mut CompilerState, keyword: ParserCursor, nameIndex: int, afterIndent: ParserCursor) -> ExprResult:
    variants: [VariantDecl], mut = []
    current: ParserCursor, mut = skipNewlines(state, afterIndent)
    while current.position < sequenceCount(state.tokens) && checkKind(state, current, TokenKind::Dedent) == false:
        if isEofKind(tokKind(state, current.position)):
            return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "unterminated enum: expected DEDENT before end of file", tokenSpan(state, current))
        variantStart := expectKind(state, current, TokenKind::Pipe)
        parsed := parseVariant(state, variantStart)
        variants = [...variants, parsed.variant]
        current = skipNewlines(state, endLine(state, parsed.cursor))
    closed := closeRegion(state, current)
    return enumDefinition(state, keyword, nameIndex, variants, closed)

// `and` is a contextual name (§1.3.2), so it arrives as an identifier; a declaration group
// continues when it is the next token.

type VariantResult = <
    cursor: ParserCursor
    variant: VariantDecl
>

fn parseVariant(state: &mut CompilerState, cursor: ParserCursor) -> VariantResult:
    nameCursor := cursor
    if checkKind(state, nameCursor, TokenKind::Ident) == false:
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected a variant name, found '" + tokLexeme(state, nameCursor.position) + "'", tokenSpan(state, nameCursor))
    nameIndex := internString(state, tokLexeme(state, nameCursor.position))
    afterName := advanceToken(nameCursor)

    payload: [TypeNode], mut = []
    endCursor: ParserCursor, mut = nameCursor
    after: ParserCursor, mut = afterName
    if checkKind(state, afterName, TokenKind::LParen):
        opened := advanceToken(afterName)
        current: ParserCursor, mut = opened
        if checkKind(state, current, TokenKind::RParen) == false:
            first := parseType(state, current)
            payload = [...payload, first.node]
            current = first.cursor
            while checkKind(state, current, TokenKind::Comma):
                following := parseType(state, advanceToken(current))
                payload = [...payload, following.node]
                current = following.cursor
        endCursor = current
        after = expectKind(state, current, TokenKind::RParen)

    return <
        cursor: after
        variant: <
            span: <start: tokenSpan(state, nameCursor).start, end: tokenSpan(state, endCursor).end>
            name: nameIndex
            payload: payload
        >
    >

// ── Patterns ──

type PatternResult = <
    cursor: ParserCursor
    node: PatternNode
>

// A pattern says which values a `match` arm accepts (§10). The forms here are the ones the
// value side can already build: literals, `_`, a binding, a qualified or bare variant with
// payload patterns, a tuple and a relation.
//
// `as` binds the whole matched value to a name (§1.3.2); it is applied after the pattern it
// follows, so it composes with every form.
@[!pub]
fn parsePattern(state: &mut CompilerState, cursor: ParserCursor) -> PatternResult:
    return parsePatternOf(state, cursor, false)

// A failed pattern in an `if` condition is a non-match, not a syntax error: the caller falls
// back to the wildcard pattern. Keeping the catch in this helper keeps the caller's binding
// outside the error channel.
fn parsePatternOrWildcard(state: &mut CompilerState, cursor: ParserCursor) -> PatternResult:
    result := parsePattern(state, cursor)
    catch:
        | _ => return <cursor: cursor, node: PatternNode::Wildcard(<span: tokenSpan(state, cursor)>)>
    return result

// `allowTypeConstraint` is false for bindings: in `x: int = 5` the colon separates the binding
// from its declared type, and consuming it as a typed pattern would lose the declaration. Only
// pattern positions that are not followed by a binding operator accept `Pattern: Type`.
fn parsePatternOf(state: &mut CompilerState, cursor: ParserCursor, allowTypeConstraint: bool) -> PatternResult:
    base := parsePatternOr(state, cursor)
    return parsePatternSuffixes(state, base, allowTypeConstraint)

fn parsePatternOr(state: &mut CompilerState, cursor: ParserCursor) -> PatternResult:
    first := parsePatternAtom(state, cursor)
    alternatives: [PatternNode], mut = [first.node]
    current: ParserCursor, mut = first.cursor
    while checkKind(state, current, TokenKind::Pipe):
        following := parsePatternAtom(state, advanceToken(current))
        alternatives = [...alternatives, following.node]
        current = following.cursor
    if sequenceCount(alternatives) == 1:
        return <cursor: current, node: first.node>
    span := <start: patternSpanOf(state, first.node).start, end: patternSpanOf(state, lastItemOr(alternatives, first.node)).end>
    return <cursor: current, node: PatternNode::Or(<span, alternatives>)>

fn parsePatternSuffixes(state: &mut CompilerState, base: PatternResult, allowTypeConstraint: bool) -> PatternResult:
    current: ParserCursor, mut = base.cursor
    node: PatternNode, mut = base.node
    // `a..=b` / `a..b` is a numeric range pattern (§10.8).
    if checkKind(state, current, TokenKind::DotDot) || checkKind(state, current, TokenKind::DotDotEq):
        inclusive := checkKind(state, current, TokenKind::DotDotEq)
        endAtom := parsePatternAtom(state, advanceToken(current))
        span := <start: patternSpanOf(state, node).start, end: patternSpanOf(state, endAtom.node).end>
        node = PatternNode::Range(<span: span, start: node, end: endAtom.node, inclusive: inclusive>)
        current = endAtom.cursor

    if allowTypeConstraint && checkKind(state, current, TokenKind::ColonDecl):
        parsedType := parseType(state, advanceToken(current))
        span := <start: patternSpanOf(state, node).start, end: typeSpanOf(parsedType.node).end>
        node = PatternNode::Typed(<span: span, pattern: node, type: parsedType.node>)
        current = parsedType.cursor
    return parsePatternAlias(state, <cursor: current, node: node>)

fn parsePatternAlias(state: &mut CompilerState, base: PatternResult) -> PatternResult:
    if isNameToken(state, base.cursor, "as") == false:
        return base
    aliasCursor := advanceToken(base.cursor)
    if checkKind(state, aliasCursor, TokenKind::Ident) == false:
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected a binding name after 'as', found '" + tokLexeme(state, aliasCursor.position) + "'", tokenSpan(state, aliasCursor))
    // `p as name` binds the value the pattern matched to `name`; it is not a tuple of the
    // pattern and a binding, because the binding's value is the whole match, not a member.
    nameIndex := internString(state, tokLexeme(state, aliasCursor.position))
    span := <start: patternSpanOf(state, base.node).start, end: tokenSpan(state, aliasCursor).end>
    return <
        cursor: advanceToken(aliasCursor)
        node: PatternNode::Alias(<span: span, pattern: base.node, name: nameIndex>)
    >

fn isNameToken(state: &CompilerState, cursor: ParserCursor, text: string) -> bool:
    if checkKind(state, cursor, TokenKind::Ident) == false:
        return false
    return tokLexeme(state, cursor.position) == text

// Names may reuse a keyword lexeme in name positions (§1.3.1, reference parser
// NAME_KEYWORD_TYPES). The listed kinds are the V6 global and contextual keywords
// that the Python reference accepts as names; literals and built-in type tokens
// remain non-names.
fn isNameTokenKind(kind: TokenKind) -> bool:
    return match kind:
        | TokenKind::Ident => true
        | TokenKind::Fn => true
        | TokenKind::Struct => true
        | TokenKind::Enum => true
        | TokenKind::Interface => true
        | TokenKind::Impl => true
        | TokenKind::Type => true
        | TokenKind::Mut => true
        | TokenKind::Go => true
        | TokenKind::Await => true
        | TokenKind::Flow => true
        | TokenKind::Yield => true
        | TokenKind::If => true
        | TokenKind::Else => true
        | TokenKind::Match => true
        | TokenKind::For => true
        | TokenKind::In => true
        | TokenKind::Loop => true
        | TokenKind::While => true
        | TokenKind::Return => true
        | TokenKind::Break => true
        | TokenKind::Continue => true
        | TokenKind::Pub => true
        | TokenKind::Mod => true
        | TokenKind::Import => true
        | TokenKind::Fileid => true
        | TokenKind::Cast => true
        | TokenKind::Auto => true
        | TokenKind::Unsafe => true
        | TokenKind::Self => true
        | TokenKind::Catch => true
        | TokenKind::Fail => true
        | TokenKind::Spec => true
        | TokenKind::Extern => true
        | TokenKind::Next => true
        | _ => false

fn parsePatternAtom(state: &mut CompilerState, cursor: ParserCursor) -> PatternResult:
    return match tokKind(state, cursor.position):
        | TokenKind::Underscore =>
            <
                cursor: advanceToken(cursor)
                node: PatternNode::Wildcard(<span: tokenSpan(state, cursor)>)
            >
        | TokenKind::True => boolPattern(state, cursor, true)
        | TokenKind::False => boolPattern(state, cursor, false)
        | TokenKind::None =>
            <
                cursor: advanceToken(cursor)
                node: PatternNode::None(<span: tokenSpan(state, cursor)>)
            >
        | TokenKind::Int => integerPattern(state, cursor)
        | TokenKind::Dex => dexPattern(state, cursor)
        | TokenKind::String => stringPattern(state, cursor)
        | TokenKind::Ident => namePattern(state, cursor)
        | TokenKind::LParen => tuplePattern(state, cursor)
        | TokenKind::LBracket => sequencePattern(state, cursor)
        | TokenKind::Lt => relationPattern(state, cursor)
        | TokenKind::LBrace => mappingPattern(state, cursor)
        | _ =>
            if isNameTokenKind(tokKind(state, cursor.position)):
                return namePattern(state, cursor)
            return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "unexpected token in pattern: '" + tokLexeme(state, cursor.position) + "'", tokenSpan(state, cursor))

fn boolPattern(state: &mut CompilerState, cursor: ParserCursor, value: bool) -> PatternResult:
    return <
        cursor: advanceToken(cursor)
        node: PatternNode::Bool(<span: tokenSpan(state, cursor), value: value>)
    >

fn integerPattern(state: &mut CompilerState, cursor: ParserCursor) -> PatternResult:
    digitsIndex := internString(state, normalizedIntegerDigits(tokLexeme(state, cursor.position)))
    return <
        cursor: advanceToken(cursor)
        node: PatternNode::Int(<span: tokenSpan(state, cursor), digits: digitsIndex>)
    >

fn dexPattern(state: &mut CompilerState, cursor: ParserCursor) -> PatternResult:
    textIndex := internString(state, tokLexeme(state, cursor.position))
    return <
        cursor: advanceToken(cursor)
        node: PatternNode::Dex(<span: tokenSpan(state, cursor), text: textIndex>)
    >

fn stringPattern(state: &mut CompilerState, cursor: ParserCursor) -> PatternResult:
    textIndex := internString(state, tokLexeme(state, cursor.position))
    return <
        cursor: advanceToken(cursor)
        node: PatternNode::String(<span: tokenSpan(state, cursor), text: textIndex>)
    >

// A name in a pattern is one of three things: `_`-like wildcard is its own token, a lower-case
// name binds, and an upper-case name is a variant — optionally qualified with `::` and
// optionally carrying payload patterns.
fn namePattern(state: &mut CompilerState, cursor: ParserCursor) -> PatternResult:
    text := tokLexeme(state, cursor.position)
    afterFirst := advanceToken(cursor)

    // A pattern that names a variant writes its enum path (§10.8); a bare name in a
    // pattern is a binding. That is the whole rule — it does not consult spelling.
    if checkKind(state, afterFirst, TokenKind::PathSep):
        return variantPattern(state, cursor, internString(state, text), afterFirst)
    nameIndex := internString(state, text)
    return <
        cursor: afterFirst
        node: PatternNode::Bind(<span: tokenSpan(state, cursor), name: nameIndex>)
    >

// `Variant`, `Enum::Variant`, optionally followed by `(patterns)`.
//
// `nameIndex` is the first segment and `afterName` is the cursor just past it; a `::` turns the
// first segment into the qualifier and the next identifier into the variant name.
fn variantPattern(state: &mut CompilerState, start: ParserCursor, nameIndex: int, afterName: ParserCursor) -> PatternResult:
    qualifier := -1
    variantName := nameIndex
    current: ParserCursor, mut = afterName
    nameCursor := start

    if checkKind(state, current, TokenKind::PathSep):
        qualifier = nameIndex
        nameCursor = advanceToken(current)
        if checkKind(state, nameCursor, TokenKind::Ident) == false:
            return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected a variant name after '::', found '" + tokLexeme(state, nameCursor.position) + "'", tokenSpan(state, nameCursor))
        variantName = internString(state, tokLexeme(state, nameCursor.position))
        current = advanceToken(nameCursor)

    payload: [PatternNode], mut = []
    endToken: ParserCursor, mut = nameCursor
    if checkKind(state, current, TokenKind::LParen):
        opened := advanceToken(current)
        after: ParserCursor, mut = opened
        if checkKind(state, after, TokenKind::RParen) == false:
            first := parsePattern(state, after)
            payload = [...payload, first.node]
            after = first.cursor
            while checkKind(state, after, TokenKind::Comma):
                following := parsePattern(state, advanceToken(after))
                payload = [...payload, following.node]
                after = following.cursor
        endToken = after
        current = expectKind(state, after, TokenKind::RParen)

    span := tokenRange(state, start, endToken)
    return <
        cursor: current
        node: PatternNode::Variant(<span: span, qualifier: qualifier, name: variantName, payload: payload>)
    >

// `(p1, p2)`; `(p)` is grouping and yields `p`. A trailing comma is rejected for the same
// reason as in a value tuple.
fn tuplePattern(state: &mut CompilerState, cursor: ParserCursor) -> PatternResult:
    opened := advanceToken(cursor)
    first := parsePattern(state, opened)
    if checkKind(state, first.cursor, TokenKind::Comma) == false:
        closed := expectKind(state, first.cursor, TokenKind::RParen)
        return <cursor: closed, node: first.node>

    if checkKind(state, advanceToken(first.cursor), TokenKind::RParen):
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "trailing comma is not supported in a tuple pattern", tokenSpan(state, first.cursor))

    elements: [PatternNode], mut = [first.node]
    parsed := parseTupleElement(state, advanceToken(first.cursor))
    elements = [...elements, parsed.node]
    current: ParserCursor, mut = parsed.cursor
    while checkKind(state, current, TokenKind::Comma):
        following := parseTupleElement(state, advanceToken(current))
        elements = [...elements, following.node]
        current = following.cursor
    span := tokenRange(state, cursor, current)
    closed := expectKind(state, current, TokenKind::RParen)
    return <cursor: closed, node: PatternNode::Tuple(<span, elements>)>

// `[p1, p2, ..rest]` matches a sequence prefix and optionally binds the rest.
fn sequencePattern(state: &mut CompilerState, cursor: ParserCursor) -> PatternResult:
    opened := advanceToken(cursor)
    elements: [PatternNode], mut = []
    rest: RestBinding?, mut = none
    current: ParserCursor, mut = skipDelimitedLayout(state, opened)
    if checkKind(state, current, TokenKind::RBracket) == false:
        if checkKind(state, current, TokenKind::DotDot):
            restParsed := restPattern(state, current)
            rest = restBinding(state, restParsed.node)
            current = skipDelimitedLayout(state, restParsed.cursor)
        else:
            first := parsePattern(state, current)
            elements = [...elements, first.node]
            current = skipDelimitedLayout(state, first.cursor)
            while checkKind(state, current, TokenKind::Comma):
                followingStart := skipDelimitedLayout(state, advanceToken(current))
                if checkKind(state, followingStart, TokenKind::RBracket):
                    current = followingStart
                    break
                if checkKind(state, followingStart, TokenKind::DotDot):
                    restParsed := restPattern(state, followingStart)
                    rest = restBinding(state, restParsed.node)
                    current = skipDelimitedLayout(state, restParsed.cursor)
                    break
                following := parsePattern(state, followingStart)
                elements = [...elements, following.node]
                current = skipDelimitedLayout(state, following.cursor)
    span := tokenRange(state, cursor, current)
    closed := expectKind(state, current, TokenKind::RBracket)
    return <cursor: closed, node: PatternNode::Sequence(<span: span, elements: elements, rest: rest>)>

// `<name: pattern, ...>` matches a relation by its members.
fn relationPattern(state: &mut CompilerState, cursor: ParserCursor) -> PatternResult:
    opened := advanceToken(cursor)
    fieldNames: [int], mut = []
    fieldPatterns: [PatternNode], mut = []
    rest: int?, mut = none
    current: ParserCursor, mut = opened
    if checkKind(state, current, TokenKind::Gt) == false:
        if checkKind(state, current, TokenKind::DotDot):
            restParsed := restPattern(state, current)
            rest = restBinding(state, restParsed.node)
            current = restParsed.cursor
        else:
            first := relationPatternField(state, current)
            fieldNames = [...fieldNames, first.name]
            fieldPatterns = [...fieldPatterns, first.pattern]
            current = first.cursor
        while checkKind(state, current, TokenKind::Comma):
            memberStart := advanceToken(current)
            if checkKind(state, memberStart, TokenKind::DotDot):
                restParsed := restPattern(state, memberStart)
                rest = restBinding(state, restParsed.node)
                current = restParsed.cursor
            else:
                following := relationPatternField(state, memberStart)
                fieldNames = [...fieldNames, following.name]
                fieldPatterns = [...fieldPatterns, following.pattern]
                current = following.cursor
    span := tokenRange(state, cursor, current)
    closed := expectKind(state, current, TokenKind::Gt)
    return <cursor: closed, node: PatternNode::Relation(<span, fieldNames, fieldPatterns, rest>)>

// The binding a `..rest` node introduces. The span goes with the name so a later stage can report the
// rest binding itself rather than the enclosing pattern.
fn restBinding(state: &CompilerState, node: PatternNode) -> RestBinding?:
    return match node:
        | PatternNode::Rest(<span: span, name: name>) => <span: span, name: name>
        | _ => none

type PatternFieldResult = <
    cursor: ParserCursor
    name: int
    pattern: PatternNode
>

fn relationPatternField(state: &mut CompilerState, cursor: ParserCursor) -> PatternFieldResult:
    if isNameTokenKind(tokKind(state, cursor.position)) == false:
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected a member name, found '" + tokLexeme(state, cursor.position) + "'", tokenSpan(state, cursor))
    nameIndex := internString(state, tokLexeme(state, cursor.position))
    colon := expectKind(state, advanceToken(cursor), TokenKind::ColonDecl)
    parsed := parsePattern(state, colon)
    span := <start: tokenSpan(state, cursor).start, end: patternSpanOf(state, parsed.node).end>
    return <cursor: parsed.cursor, name: nameIndex, pattern: parsed.node>

fn patternSpanOf(state: &CompilerState, node: PatternNode) -> Span:
    return match node:
        | PatternNode::Wildcard(<span: span>) => span
        | PatternNode::Bind(<span: span, name: name>) => span
        | PatternNode::Bool(<span: span, value: value>) => span
        | PatternNode::None(<span: span>) => span
        | PatternNode::Int(<span: span, digits: digits>) => span
        | PatternNode::Dex(<span: span, text: text>) => span
        | PatternNode::String(<span: span, text: text>) => span
        | PatternNode::Variant(<span: span, qualifier: qualifier, name: name, payload: payload>) => span
        | PatternNode::Tuple(<span: span, elements: elements>) => span
        | PatternNode::Sequence(<span: span, elements: elements, rest: rest>) => span
        | PatternNode::Relation(<span: span, fieldNames: fieldNames, fieldPatterns: fieldPatterns, rest: rest>) => span
        | PatternNode::Alias(<span: span, pattern: pattern, name: name>) => span
        | PatternNode::Mapping(<span: span, entries: entries, rest: rest>) => span
        | PatternNode::Range(<span: span, start: start, end: end, inclusive: inclusive>) => span
        | PatternNode::Or(<span: span, alternatives: alternatives>) => span
        | PatternNode::Typed(<span: span, pattern: pattern, type: type>) => span
        | PatternNode::Rest(<span: span, name: name>) => span

// ── match ──

// `match scrutinee:` followed by arms, one per line: `| pattern [if guard] => value` is a
// result arm and `| pattern [if guard]:` followed by a Layout is a procedural arm.
@[!pub]
fn parseMatchExpression(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    keyword := cursor
    afterKeyword := advanceToken(cursor)
    // `match?` is the non-exhaustive form (§10): the trailing `?` is what says "a value that
    // does not match produces `none` instead of failing to compile".
    exhaustive := true
    if checkKind(state, afterKeyword, TokenKind::Question):
        exhaustive = false
        afterKeyword = advanceToken(afterKeyword)
    scrutinee := parseExpression(state, afterKeyword)
    head := expectRegionHead(state, scrutinee.cursor)
    return match head:
        | RegionBody::Empty(<cursor: afterHead>) =>
            return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "a match expression needs at least one arm", tokenSpan(state, afterHead))
        | RegionBody::Opened(<cursor: afterIndent>) =>
            collectMatchArms(state, keyword, scrutinee.node, afterIndent, exhaustive)

fn collectMatchArms(state: &mut CompilerState, keyword: ParserCursor, scrutinee: AstNode, afterIndent: ParserCursor, exhaustive: bool) -> ExprResult:
    arms: [MatchArm], mut = []
    current: ParserCursor, mut = skipNewlines(state, afterIndent)
    while current.position < sequenceCount(state.tokens) && checkKind(state, current, TokenKind::Dedent) == false:
        if isEofKind(tokKind(state, current.position)):
            return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "unterminated match: expected DEDENT before end of file", tokenSpan(state, current))
        armStart := expectKind(state, current, TokenKind::Pipe)
        parsed := parseMatchArm(state, armStart)
        arms = [...arms, parsed.arm]
        current = skipNewlines(state, endLine(state, parsed.cursor))
    closed := closeRegion(state, current)
    span := <start: tokenSpan(state, keyword).start, end: astSpanOf(scrutinee).end>
    return <
        cursor: closed
        node: AstNode::Match(<span: span, scrutinee: scrutinee, arms: arms, exhaustive: exhaustive>)
    >

type MatchArmResult = <
    cursor: ParserCursor
    arm: MatchArm
>

// The body after `=>` in a match arm. The same line is the arm's value; a line
// break followed by an indented region is a block of statements, the multi-line
// process arm (§10.7: statements on their own lines).
fn parseArrowBody(state: &mut CompilerState, afterArrow: ParserCursor) -> ExprResult:
    head := skipNewlines(state, afterArrow)
    if checkKind(state, head, TokenKind::Indent) == false:
        // A control-transfer statement (`return`, `next`, `break`) is a statement, and
        // an arm body may be one: the arm then has no value.
        kind := tokKind(state, head.position)
        if kind == TokenKind::Return || kind == TokenKind::Next || kind == TokenKind::Break || kind == TokenKind::Hash:
            return parseStatement(state, head)
        return parseExpression(state, head)
    body := parseBlockBody(state, advanceToken(head))
    return <
        cursor: body.cursor
        node: AstNode::Block(<span: tokenSpan(state, afterArrow), statements: body.statements>)
    >

fn parseMatchArm(state: &mut CompilerState, cursor: ParserCursor) -> MatchArmResult:
    pattern := parsePatternOf(state, cursor, true)
    current: ParserCursor, mut = pattern.cursor

    // A guard group (§10.7): `| Pattern match:` opens a region of `| condition => value` arms
    // that share the pattern's bindings. The group is the arm's body, so it needs no separate
    // guard slot.
    if checkKind(state, current, TokenKind::Match):
        grouped := parseGuardGroup(state, current)
        span := <start: patternSpanOf(state, pattern.node).start, end: astSpanOf(grouped.node).end>
        return <
            cursor: grouped.cursor
            arm: <span: span, pattern: pattern.node, guard: none, body: grouped.node>
        >

    guard: AstNode?, mut = none
    if checkKind(state, current, TokenKind::If):
        parsedGuard := parseExpression(state, advanceToken(current))
        guard = parsedGuard.node
        current = parsedGuard.cursor

    bodyResult := if checkKind(state, current, TokenKind::FatArrow) =>
        parseArrowBody(state, advanceToken(current))
    else =>
        parseBody(state, current)
    body := bodyResult.node
    current = bodyResult.cursor

    span := <start: patternSpanOf(state, pattern.node).start, end: astSpanOf(body).end>
    return <
        cursor: current
        arm: <span: span, pattern: pattern.node, guard: guard, body: body>
    >

// `interface Name:` followed by method signatures (§6.4, §12.1).
//
// Signatures are `labels? fn name(receiver?, parameters) [-> result]` with no body: the
// interface states the contract, an `impl` supplies the code. `this` in a signature is the
// receiver form, not a parameter (§12.3), and `this` in a type position means the receiver
// type, which is why it stays an ordinary identifier to the lexer (§1.3.2).
//
// `and` groups interfaces exactly as it groups types and enums, and it does not mean
// inheritance: each interface is still its own contract.
fn parseInterfaceDeclarationGroup(state: &mut CompilerState, cursor: ParserCursor) -> DeclResult:
    first := parseInterfacePart(state, advanceToken(cursor))
    declarations: [AstNode], mut = [first.node]
    current: ParserCursor, mut = first.cursor
    while isAndContinuation(state, current):
        following := parseInterfacePart(state, advanceToken(current))
        declarations = [...declarations, following.node]
        current = following.cursor
    return <cursor: current, declarations>

fn parseInterfacePart(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    nameCursor := cursor
    if checkKind(state, nameCursor, TokenKind::Ident) == false:
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected an interface name, found '" + tokLexeme(state, nameCursor.position) + "'", tokenSpan(state, nameCursor))
    nameIndex := internString(state, tokLexeme(state, nameCursor.position))

    head := expectRegionHead(state, advanceToken(nameCursor))
    return match head:
        | RegionBody::Empty(<cursor: afterHead>) =>
            <
                cursor: afterHead
                node: AstNode::InterfaceDecl(<span: <start: tokenSpan(state, nameCursor).start, end: tokenSpan(state, nameCursor).end>, name: nameIndex, methods: []>)
            >
        | RegionBody::Opened(<cursor: afterIndent>) =>
            collectInterfaceMethods(state, nameCursor, nameIndex, afterIndent)

fn collectInterfaceMethods(state: &mut CompilerState, nameCursor: ParserCursor, nameIndex: int, afterIndent: ParserCursor) -> ExprResult:
    methods: [MethodDecl], mut = []
    current: ParserCursor, mut = skipNewlines(state, afterIndent)
    while current.position < sequenceCount(state.tokens) && checkKind(state, current, TokenKind::Dedent) == false:
        if isEofKind(tokKind(state, current.position)):
            return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "unterminated interface: expected DEDENT before end of file", tokenSpan(state, current))
        method := parseInterfaceMethod(state, current)
        methods = [...methods, method.node]
        current = skipNewlines(state, endLine(state, method.cursor))
    closed := closeRegion(state, current)
    return <
        cursor: closed
        node: AstNode::InterfaceDecl(< span: <start: tokenSpan(state, nameCursor).start, end: tokenSpan(state, nameCursor).end>, name: nameIndex, methods: methods >)
    >

// One interface method. A method is a Function node without a body: the interface states the
// contract and an `impl` supplies the code, so a `:` after the signature is rejected here
// rather than producing a body that the interface has no place for.
fn parseInterfaceMethod(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    labels := parseLabels(state, cursor)
    // expectKind returns the cursor *after* `fn`, so the method name is there.
    fnCursor := expectKind(state, labels.cursor, TokenKind::Fn)
    nameCursor := fnCursor
    if checkKind(state, nameCursor, TokenKind::Ident) == false:
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected a method name, found '" + tokLexeme(state, nameCursor.position) + "'", tokenSpan(state, nameCursor))
    methodName := internString(state, tokLexeme(state, nameCursor.position))
    parsed := parseMethodParameters(state, advanceToken(nameCursor))

    result: TypeNode?, mut = none
    current: ParserCursor, mut = parsed.cursor
    if checkKind(state, current, TokenKind::Arrow):
        parsedResult := parseType(state, advanceToken(current))
        result = parsedResult.node
        current = parsedResult.cursor

    if checkKind(state, current, TokenKind::ColonBlock) || checkKind(state, current, TokenKind::ColonDecl):
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "an interface method declares a contract and cannot have a body", tokenSpan(state, current))

    span := <start: tokenSpan(state, fnCursor).start, end: tokenSpan(state, nameCursor).end>
    return <
        cursor: current
        node: AstNode::Function(< span: span, labels: labels.labels, name: methodName, receiver: parsed.receiver, parameters: parsed.parameters, result: result, body: none >)
    >

type MethodParameters = <
    cursor: ParserCursor
    receiver: Receiver?
    parameters: [Parameter]
>

// `(receiver?, parameter {, parameter})`. The receiver, when present, is the first item and
// is written without a type; a typed parameter after it must be separated by a comma.
fn parseMethodParameters(state: &mut CompilerState, cursor: ParserCursor) -> MethodParameters:
    opened := expectKind(state, cursor, TokenKind::LParen)
    receiver: Receiver?, mut = none
    parameters: [Parameter], mut = []
    current: ParserCursor, mut = opened

    if checkKind(state, current, TokenKind::RParen) == false:
        if isReceiverStart(state, current):
            parsedReceiver := parseReceiver(state, current)
            receiver = parsedReceiver.receiver
            current = parsedReceiver.cursor
            if checkKind(state, current, TokenKind::Comma):
                current = advanceToken(current)
        // A method may have only a receiver (`fn reset(&mut this):`), so the typed parameter
        // list is optional even after the receiver was parsed.
        if checkKind(state, current, TokenKind::RParen) == false:
            first := parseParameter(state, current)
            parameters = [...parameters, first.parameter]
            current = first.cursor
            while checkKind(state, current, TokenKind::Comma):
                following := parseParameter(state, advanceToken(current))
                parameters = [...parameters, following.parameter]
                current = following.cursor

    closed := expectKind(state, current, TokenKind::RParen)
    return <cursor: closed, receiver, parameters>

fn isReceiverStart(state: &CompilerState, cursor: ParserCursor) -> bool:
    if checkKind(state, cursor, TokenKind::Ampersand):
        return true
    return isNameToken(state, cursor, "this")

type ReceiverResult = <
    cursor: ParserCursor
    receiver: Receiver
>

// `this`, `&this`, `&mut this`.
fn parseReceiver(state: &mut CompilerState, cursor: ParserCursor) -> ReceiverResult:
    if checkKind(state, cursor, TokenKind::Ampersand):
        afterAmpersand := advanceToken(cursor)
        mutable := checkKind(state, afterAmpersand, TokenKind::Mut)
        thisCursor := if mutable => advanceToken(afterAmpersand) else => afterAmpersand
        if isNameToken(state, thisCursor, "this") == false:
            return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "a reference receiver must be '&this' or '&mut this'", tokenSpan(state, thisCursor))
        span := <start: tokenSpan(state, cursor).start, end: tokenSpan(state, thisCursor).end>
        kind := if mutable => ReceiverKind::Mutable else => ReceiverKind::Shared
        return <cursor: advanceToken(thisCursor), receiver: <span, kind>>

    if isNameToken(state, cursor, "this") == false:
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected 'this' as the receiver, found '" + tokLexeme(state, cursor.position) + "'", tokenSpan(state, cursor))
    return <cursor: advanceToken(cursor), receiver: <span: tokenSpan(state, cursor), kind: ReceiverKind::Value>>

// ── impl ──

// `impl Type:` is an inherent implementation; `impl Interface for Type:` implements a
// contract (§12.2, §12.4). `for` is a global keyword used here as the separator, which the
// position makes unambiguous: a type expression cannot contain it.
//
// Methods are ordinary Function nodes with receivers: inside `impl Point:` the receiver type
// is the target type, so signatures only say `this` / `&this` / `&mut this` (§12.3).
fn parseImplDeclaration(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    keyword := cursor
    first := parseType(state, advanceToken(keyword))
    target := first.node
    contract: TypeNode?, mut = none
    current: ParserCursor, mut = first.cursor

    if checkKind(state, current, TokenKind::For):
        contract = first.node
        parsedTarget := parseType(state, advanceToken(current))
        target = parsedTarget.node
        current = parsedTarget.cursor

    head := expectRegionHead(state, current)
    span := <start: tokenSpan(state, keyword).start, end: typeSpanOf(target).end>
    return match head:
        | RegionBody::Empty(<cursor: afterHead>) =>
            <
                cursor: afterHead
                node: AstNode::ImplDecl(<span: span, target: target, contract: contract, methods: []>)
            >
        | RegionBody::Opened(<cursor: afterIndent>) =>
            collectImplMethods(state, span, target, contract, afterIndent)

fn collectImplMethods(state: &mut CompilerState, span: Span, target: TypeNode, contract: TypeNode?, afterIndent: ParserCursor) -> ExprResult:
    methods: [AstNode], mut = []
    current: ParserCursor, mut = skipNewlines(state, afterIndent)
    while current.position < sequenceCount(state.tokens) && checkKind(state, current, TokenKind::Dedent) == false:
        if isEofKind(tokKind(state, current.position)):
            return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "unterminated impl: expected DEDENT before end of file", tokenSpan(state, current))
        method := parseImplMethod(state, current)
        methods = [...methods, method.node]
        current = skipNewlines(state, endLine(state, method.cursor))
    closed := closeRegion(state, current)
    return <
        cursor: closed
        node: AstNode::ImplDecl(<span: span, target: target, contract: contract, methods: methods>)
    >

// An impl method must have a body: the implementation is the code. A body-less member would
// declare nothing, so it is reported instead of being accepted as an empty declaration.
fn parseImplMethod(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    labels := parseLabels(state, cursor)
    // expectKind returns the cursor *after* `fn`, so the method name is there.
    fnCursor := expectKind(state, labels.cursor, TokenKind::Fn)
    nameCursor := fnCursor
    if checkKind(state, nameCursor, TokenKind::Ident) == false:
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected a method name, found '" + tokLexeme(state, nameCursor.position) + "'", tokenSpan(state, nameCursor))
    methodName := internString(state, tokLexeme(state, nameCursor.position))
    parsed := parseMethodParameters(state, advanceToken(nameCursor))

    result: TypeNode?, mut = none
    current: ParserCursor, mut = parsed.cursor
    if checkKind(state, current, TokenKind::Arrow):
        parsedResult := parseType(state, advanceToken(current))
        result = parsedResult.node
        current = parsedResult.cursor

    if checkKind(state, current, TokenKind::ColonBlock) == false && checkKind(state, current, TokenKind::ColonDecl) == false:
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "an impl method needs a body: ':' followed by the implementation", tokenSpan(state, current))

    parsedBody := parseBody(state, current)
    span := <start: tokenSpan(state, fnCursor).start, end: tokenSpan(state, nameCursor).end>
    return <
        cursor: parsedBody.cursor
        node: AstNode::Function(< span: span, labels: labels.labels, name: methodName, receiver: parsed.receiver, parameters: parsed.parameters, result: result, body: parsedBody.node >)
    >

// `fn(A, B) -> C` is a function signature used as a type (§8.10): parameters in order, then
// the result. It describes the contract of a callable value, not its dependencies or captures.
fn parseFunctionType(state: &mut CompilerState, cursor: ParserCursor, external: bool) -> TypeResult:
    fnCursor := cursor
    opened := expectKind(state, advanceToken(cursor), TokenKind::LParen)
    parameters: [TypeNode], mut = []
    current: ParserCursor, mut = opened
    if checkKind(state, current, TokenKind::RParen) == false:
        first := parseType(state, current)
        parameters = [...parameters, first.node]
        current = first.cursor
        while checkKind(state, current, TokenKind::Comma):
            following := parseType(state, advanceToken(current))
            parameters = [...parameters, following.node]
            current = following.cursor
    afterParameters := expectKind(state, current, TokenKind::RParen)
    arrow := expectKind(state, afterParameters, TokenKind::Arrow)
    result := parseType(state, arrow)
    span := <start: tokenSpan(state, fnCursor).start, end: typeSpanOf(result.node).end>
    return <
        cursor: result.cursor
        node: TypeNode::FunctionType(<span: span, parameters: parameters, result: result.node, external: external>)
    >

// `.Variant` and `.Variant(payload)` are the context shorthand for a complete
// `Enum::Variant` construction (§7.3). Which enum is meant comes from the expected type or the
// nearest enum match context; when that is not unique, resolution reports ambiguity and asks
// for the full path. The parser only records that the path is relative.
fn parseRelativeVariant(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    nameCursor := advanceToken(cursor)
    if checkKind(state, nameCursor, TokenKind::Ident) == false:
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected a variant name after '.', found '" + tokLexeme(state, nameCursor.position) + "'", tokenSpan(state, nameCursor))
    nameIndex := internString(state, tokLexeme(state, nameCursor.position))
    span := <start: tokenSpan(state, cursor).start, end: tokenSpan(state, nameCursor).end>
    return <
        cursor: advanceToken(nameCursor)
        node: AstNode::RelativeVariant(<span: span, name: nameIndex>)
    >

// `fn.name` is the named-function value (§8.11): a first-class function value.
fn parseFunctionReference(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    dot := advanceToken(cursor)
    dotCursor := expectKind(state, dot, TokenKind::Dot)
    nameCursor := dotCursor
    if checkKind(state, nameCursor, TokenKind::Ident) == false:
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected a function name after 'fn.', found '" + tokLexeme(state, nameCursor.position) + "'", tokenSpan(state, nameCursor))
    nameIndex := internString(state, tokLexeme(state, nameCursor.position))
    span := <start: tokenSpan(state, cursor).start, end: tokenSpan(state, nameCursor).end>
    return <
        cursor: advanceToken(nameCursor)
        node: AstNode::FunctionRef(<span: span, name: nameIndex>)
    >

// ── if ──

// Two forms share one node (§8.6):
//
//   if cond => value            result form: branches are expressions after `=>`
//   if cond:                    procedural form: `:` opens a region
//       statement
//
// A region body may also be a single same-line expression (§4.4), which is why the branch
// parser accepts a `:` body through `parseBody` instead of requiring a Layout block.
fn parseIfExpression(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    keyword := cursor
    afterKeyword := advanceToken(cursor)
    // `if pattern := expr:` is a conditional binding (§10.2): the pattern is bound on success
    // and the false path is the `else` branch. The binding is parsed first and `:=` decides,
    // exactly like a binding declaration.
    binding: PatternNode?, mut = none
    conditionStart: ParserCursor, mut = afterKeyword
    candidate := parsePatternOrWildcard(state, afterKeyword)
    if checkKind(state, candidate.cursor, TokenKind::ColonEq):
        binding = candidate.node
        conditionStart = advanceToken(candidate.cursor)

    condition := parseExpression(state, conditionStart)
    thenBranch := parseIfBranch(state, condition.cursor)

    elseStart := skipNewlines(state, thenBranch.cursor)
    if checkKind(state, elseStart, TokenKind::Else) == false:
        span := <start: tokenSpan(state, keyword).start, end: astSpanOf(thenBranch.node).end>
        return <
            cursor: thenBranch.cursor
            node: AstNode::If(< span: span, condition: condition.node, binding: binding, thenBranch: thenBranch.node, elseBranch: none >)
        >

    afterElse := advanceToken(elseStart)
    if checkKind(state, afterElse, TokenKind::If):
        // `else if` is a nested `if` in the else position: the shape of `If` already says
        // where the next test lives, so the chain needs no extra node.
        nested := parseIfExpression(state, afterElse)
        span := <start: tokenSpan(state, keyword).start, end: astSpanOf(nested.node).end>
        return <
            cursor: nested.cursor
            node: AstNode::If(< span: span, condition: condition.node, binding: binding, thenBranch: thenBranch.node, elseBranch: nested.node >)
        >

    // `else => value` (result form) and `else:` (procedural form) are both branches.
    elseBranch := parseIfBranch(state, afterElse)
    span := <start: tokenSpan(state, keyword).start, end: astSpanOf(elseBranch.node).end>
    return <
        cursor: elseBranch.cursor
        node: AstNode::If(< span: span, condition: condition.node, binding: binding, thenBranch: thenBranch.node, elseBranch: elseBranch.node >)
    >

// A branch is `=> expression` in the result form or `: body` in the procedural form. The two
// produce different node shapes on purpose: a result branch is a value, a procedural branch is
// a block whose trailing result expression supplies the region value.
fn parseIfBranch(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    if checkKind(state, cursor, TokenKind::FatArrow):
        return parseArrowBody(state, advanceToken(cursor))
    if checkKind(state, cursor, TokenKind::ColonBlock) || checkKind(state, cursor, TokenKind::ColonDecl):
        return parseBody(state, cursor)
    return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected '=>' or ':' after an if condition, found '" + tokLexeme(state, cursor.position) + "'", tokenSpan(state, cursor))

// Constructs whose value is a block: a binary operator after one of them belongs to the next
// statement. This is a property of the construct, so it is decided by the node, not by the
// token that follows.
fn isBlockLike(node: AstNode) -> bool:
    return match node:
        | AstNode::If(<span: span, condition: condition, binding: binding, thenBranch: thenBranch, elseBranch: elseBranch>) => true
        | AstNode::Match(<span: span, scrutinee: scrutinee, arms: arms>) => true
        | AstNode::Block(<span: span, statements: statements>) => true
        | AstNode::Loop(<span: span, body: body>) => true
        | AstNode::While(<span: span, condition: condition, body: body>) => true
        | AstNode::For(<span: span, pattern: pattern, source: source, body: body>) => true
        | AstNode::Unsafe(<span: span, body: body>) => true
        | _ => false

// ── Loops and regions ──

// `loop:` repeats its body until `break`. The body is a region, so it takes both the
// same-line expression form and the Layout form (§4.4); an empty region is a spin that can
// only be left by `break`, which is the program's business.
fn parseLoopExpression(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    keyword := cursor
    body := parseBlock(state, advanceToken(keyword))
    span := <start: tokenSpan(state, keyword).start, end: astSpanOf(body.node).end>
    return <cursor: body.cursor, node: AstNode::Loop(<span: span, body: body.node>)>

// `while condition:` — the condition is evaluated before each iteration.
fn parseWhileExpression(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    keyword := cursor
    condition := parseExpression(state, advanceToken(cursor))
    body := parseBody(state, condition.cursor)
    span := <start: tokenSpan(state, keyword).start, end: astSpanOf(body.node).end>
    return <
        cursor: body.cursor
        node: AstNode::While(<span: span, condition: condition.node, body: body.node>)
    >

// `for pattern in source:` (§8, iteration).
//
// `in` is a contextual name (§1.3.2), so it arrives as an identifier and is matched by text
// rather than by token kind. The binding is the infallible subset of patterns: an identifier,
// `_`, a tuple, a relation or a mapping shape. Failable patterns are rejected by resolution,
// not here, because that is a property of the pattern, not of the token.
fn parseForExpression(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    keyword := cursor
    pattern := parsePatternOf(state, advanceToken(cursor), true)
    if isNameToken(state, pattern.cursor, "in") == false:
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected 'in' after the loop binding, found '" + tokLexeme(state, pattern.cursor.position) + "'", tokenSpan(state, pattern.cursor))
    source := parseExpression(state, advanceToken(pattern.cursor))
    body := parseBody(state, source.cursor)
    span := <start: tokenSpan(state, keyword).start, end: astSpanOf(body.node).end>
    return <
        cursor: body.cursor
        node: AstNode::For(< span: span, pattern: pattern.node, source: source.node, body: body.node >)
    >

// `unsafe:` covers exactly its own region (§15.4) and never widens the rest of the function.
fn parseUnsafeExpression(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    keyword := cursor
    body := parseBody(state, advanceToken(keyword))
    span := <start: tokenSpan(state, keyword).start, end: astSpanOf(body.node).end>
    return <cursor: body.cursor, node: AstNode::Unsafe(<span: span, body: body.node>)>

// ── Relation update ──

// `base... { members }` builds a new relation from `base` plus the update region (§3.9). The
// update region is not a value constructor of its own: its members are interpreted by the
// base's category, so the entries are kept as data for the checker to apply in source order.
type UpdateResult = <
    cursor: ParserCursor
    node: AstNode
>

fn parseUpdate(state: &mut CompilerState, base: AstNode, openBrace: ParserCursor) -> UpdateResult:
    parsed := parseBraceEntries(state, openBrace, true)
    span := <start: astSpanOf(base).start, end: tokenSpan(state, parsed.closing).end>
    return <
        cursor: advanceToken(parsed.closing)
        node: AstNode::Update(<span: span, base: base, entries: parsed.entries>)
    >

type BraceEntries = <
    entries: [UpdateEntry]
    closing: ParserCursor
>

// `{ ... }` accepts two layouts: members on separate lines with a Layout indent, or members on
// one line separated by commas. Both are the same region with different formatting, which is
// why one function handles both instead of two node shapes.
fn parseBraceEntries(state: &mut CompilerState, openBrace: ParserCursor, allowFields: bool) -> BraceEntries:
    opened := expectKind(state, openBrace, TokenKind::LBrace)
    if checkKind(state, opened, TokenKind::Newline):
        return parseBraceLayout(state, opened, allowFields)
    return parseBraceInline(state, opened, allowFields)

fn parseBraceLayout(state: &mut CompilerState, afterBrace: ParserCursor, allowFields: bool) -> BraceEntries:
    afterNewlines := skipNewlines(state, afterBrace)
    indented := expectKind(state, afterNewlines, TokenKind::Indent)
    entries: [UpdateEntry], mut = []
    current: ParserCursor, mut = skipNewlines(state, indented)
    while current.position < sequenceCount(state.tokens) && checkKind(state, current, TokenKind::Dedent) == false:
        if isEofKind(tokKind(state, current.position)):
            return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "unterminated update region: expected DEDENT before end of file", tokenSpan(state, current))
        entry := parseUpdateEntry(state, current, allowFields)
        entries = [...entries, entry.entry]
        current = skipNewlines(state, endLine(state, entry.cursor))
        // A comma between layout members is accepted: the spec fixes the region, not the
        // separator style, and mixed styles are easier to read than a strict rule that the
        // scanner would have to enforce anyway.
        if checkKind(state, current, TokenKind::Comma):
            current = skipNewlines(state, advanceToken(current))
    closed := closeRegion(state, current)
    return <entries, closing: closed>

fn parseBraceInline(state: &mut CompilerState, afterBrace: ParserCursor, allowFields: bool) -> BraceEntries:
    entries: [UpdateEntry], mut = []
    current: ParserCursor, mut = afterBrace
    if checkKind(state, current, TokenKind::RBrace) == false:
        first := parseUpdateEntry(state, current, allowFields)
        entries = [...entries, first.entry]
        current = first.cursor
        while checkKind(state, current, TokenKind::Comma):
            following := parseUpdateEntry(state, advanceToken(current), allowFields)
            entries = [...entries, following.entry]
            current = following.cursor
    return <entries, closing: current>

type UpdateEntryResult = <
    cursor: ParserCursor
    entry: UpdateEntry
>

// One member: `name: value`, `"key": value`, or `[expr]: value`.
fn parseUpdateEntry(state: &mut CompilerState, cursor: ParserCursor, allowFields: bool) -> UpdateEntryResult:
    kind := tokKind(state, cursor.position)
    if isNameTokenKind(kind):
        if allowFields == false:
            return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "a mapping key must be a string or '[expr]', found the name '" + tokLexeme(state, cursor.position) + "'", tokenSpan(state, cursor))
        nameIndex := internString(state, tokLexeme(state, cursor.position))
        afterName := advanceToken(cursor)
        if checkKind(state, afterName, TokenKind::ColonDecl) == false:
            // Field shorthand (§3.2): `name` stands for `name: name`.
            shorthandValue: AstNode = AstNode::Ident(<span: tokenSpan(state, cursor), name: nameIndex>)
            return <
                cursor: afterName
                entry: <span: tokenSpan(state, cursor), key: UpdateKey::Field(<name: nameIndex>), value: shorthandValue>
            >
        afterColon := advanceToken(afterName)
        value := parseExpression(state, afterColon)
        span := <start: tokenSpan(state, cursor).start, end: astSpanOf(value.node).end>
        return <
            cursor: value.cursor
            entry: <span: span, key: UpdateKey::Field(<name: nameIndex>), value: value.node>
        >
    if kind == TokenKind::String:
        textIndex := internString(state, tokLexeme(state, cursor.position))
        afterColon := expectKind(state, advanceToken(cursor), TokenKind::ColonDecl)
        value := parseExpression(state, afterColon)
        span := <start: tokenSpan(state, cursor).start, end: astSpanOf(value.node).end>
        return <
            cursor: value.cursor
            entry: <span: span, key: UpdateKey::StaticKey(<text: textIndex>), value: value.node>
        >
    if kind == TokenKind::LBracket:
        keyNode: ExprResult = parseExpression(state, advanceToken(cursor))
        afterBracket := expectKind(state, keyNode.cursor, TokenKind::RBracket)
        afterColon := expectKind(state, afterBracket, TokenKind::ColonDecl)
        value := parseExpression(state, afterColon)
        span := <start: tokenSpan(state, cursor).start, end: astSpanOf(value.node).end>
        return <
            cursor: value.cursor
            entry: <span: span, key: UpdateKey::DynamicKey(<expr: keyNode.node>), value: value.node>
        >
    return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected a field name, a string key or '[key]' in an update region, found '" + tokLexeme(state, cursor.position) + "'", tokenSpan(state, cursor))

// ── Literals with members ──

// `{"key": value, [expr]: value}` is a dynamic mapping value (§3.4).
//
// There is no `Map` type in the language (§5 lists no such builtin), so the node is named after
// the construct, not after a type: it says "this is a dynamic-mapping value", and its type is
// derived like every other value's. Its keys are key expressions, not field names — a name key
// belongs to a named relation (`<name: value>`), and mixing the two would erase the distinction
// the language keeps between fixed members and runtime keys.
fn parseMappingLiteral(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    parsed := parseBraceEntries(state, cursor, false)
    span := tokenRange(state, cursor, parsed.closing)
    return <
        cursor: advanceToken(parsed.closing)
        node: AstNode::Mapping(<span: span, entries: parsed.entries>)
    >

// `<name: value, ...>` in primary position is a named relation value (§3.2). The same `<` after
// an operand is a comparison, which is why this form is reachable only from the primary
// dispatcher and never from the binary layer. An empty `<>` is only legal at expression start.
fn parseRelationValue(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    opened := advanceToken(cursor)
    entries: [UpdateEntry], mut = []
    // `<` is a delimited Layout group (§1.6): a member may start on the line after it.
    current: ParserCursor, mut = skipDelimitedLayout(state, opened)

    if checkKind(state, current, TokenKind::Gt) == false:
        first := parseRelationMember(state, current)
        entries = [...entries, first.entry]
        current = skipDelimitedLayout(state, first.cursor)
        // Members are separated by a comma, or by a line break inside the Layout
        // group (`<` is a delimited Layout group, §1.6).
        loop:
            if checkKind(state, current, TokenKind::Comma):
                current = skipDelimitedLayout(state, advanceToken(current))
            if isNameTokenKind(tokKind(state, current.position)) == false:
                break
            following := parseRelationMember(state, current)
            entries = [...entries, following.entry]
            current = skipDelimitedLayout(state, following.cursor)

    span := tokenRange(state, cursor, current)
    closed := expectKind(state, current, TokenKind::Gt)
    return <cursor: closed, node: AstNode::RelationValue(<span, entries>)>

// One member of a named relation value: `name: value`. Values are parsed with the stop-at-`>`
// mode so `>` closes the literal rather than comparing.
fn parseRelationMember(state: &mut CompilerState, cursor: ParserCursor) -> UpdateEntryResult:
    if isNameTokenKind(tokKind(state, cursor.position)) == false:
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected a member name, found '" + tokLexeme(state, cursor.position) + "'", tokenSpan(state, cursor))
    nameIndex := internString(state, tokLexeme(state, cursor.position))
    afterName := advanceToken(cursor)
    if checkKind(state, afterName, TokenKind::ColonDecl) == false:
        // Field shorthand (§3.2): `name` stands for `name: name`.
        shorthand: AstNode = AstNode::Ident(<span: tokenSpan(state, cursor), name: nameIndex>)
        return <
            cursor: afterName
            entry: <span: tokenSpan(state, cursor), key: UpdateKey::Field(<name: nameIndex>), value: shorthand>
        >
    afterColon := advanceToken(afterName)
    value := parseBinary(state, afterColon, 1, true, false)
    span := <start: tokenSpan(state, cursor).start, end: astSpanOf(value.node).end>
    return <
        cursor: value.cursor
        entry: <span: span, key: UpdateKey::Field(<name: nameIndex>), value: value.node>
    >

// ── Projection ──

// `base.{name, age}` selects members and produces a relation value containing only those
// (§3.7). It is a postfix form and shares the `.` with member access, so the dispatcher decides
// by the token after the dot: `{` starts a projection, a name is a member access.
//
// Projection is not destructuring: `user.{name, age}` is a value, while `<name, age> := user`
// binds locals. The two produce different nodes on purpose.
type ProjectionResult = <
    cursor: ParserCursor
    node: AstNode
>

fn parseProjection(state: &mut CompilerState, base: AstNode, dotCursor: ParserCursor) -> ProjectionResult:
    braceCursor := advanceToken(dotCursor)
    members := parseProjectionMembers(state, braceCursor)
    span := <start: astSpanOf(base).start, end: tokenSpan(state, members.closing).end>
    return <
        cursor: advanceToken(members.closing)
        node: AstNode::Projection(<span: span, base: base, members: members.names>)
    >

type ProjectionMembers = <
    names: [int]
    closing: ParserCursor
>

// The member list takes the same two layouts as a `{}` region: one line separated by commas,
// or a Layout region with one name per line (§1.4 allows Layout inside `{}`).
fn parseProjectionMembers(state: &mut CompilerState, openBrace: ParserCursor) -> ProjectionMembers:
    opened := expectKind(state, openBrace, TokenKind::LBrace)
    if checkKind(state, opened, TokenKind::Newline):
        return parseProjectionLayout(state, opened)
    return parseProjectionInline(state, opened)

fn parseProjectionInline(state: &mut CompilerState, afterBrace: ParserCursor) -> ProjectionMembers:
    names: [int], mut = []
    current: ParserCursor, mut = afterBrace
    if checkKind(state, current, TokenKind::RBrace) == false:
        first := parseProjectionName(state, current)
        names = [...names, first.name]
        current = first.cursor
        while checkKind(state, current, TokenKind::Comma):
            following := parseProjectionName(state, advanceToken(current))
            names = [...names, following.name]
            current = following.cursor
    return <names, closing: current>

fn parseProjectionLayout(state: &mut CompilerState, afterBrace: ParserCursor) -> ProjectionMembers:
    afterNewlines := skipNewlines(state, afterBrace)
    indented := expectKind(state, afterNewlines, TokenKind::Indent)
    names: [int], mut = []
    current: ParserCursor, mut = skipNewlines(state, indented)
    while current.position < sequenceCount(state.tokens) && checkKind(state, current, TokenKind::Dedent) == false:
        if isEofKind(tokKind(state, current.position)):
            return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "unterminated projection: expected DEDENT before end of file", tokenSpan(state, current))
        member := parseProjectionName(state, current)
        names = [...names, member.name]
        current = skipNewlines(state, endLine(state, member.cursor))
        if checkKind(state, current, TokenKind::Comma):
            current = skipNewlines(state, advanceToken(current))
    closed := closeRegion(state, current)
    return <names, closing: closed>

type ProjectionName = <
    cursor: ParserCursor
    name: int
>

fn parseProjectionName(state: &mut CompilerState, cursor: ParserCursor) -> ProjectionName:
    if isNameTokenKind(tokKind(state, cursor.position)) == false:
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected a member name in a projection, found '" + tokLexeme(state, cursor.position) + "'", tokenSpan(state, cursor))
    return <cursor: advanceToken(cursor), name: internString(state, tokLexeme(state, cursor.position))>

// ── catch ──

// `catch` is a trailing clause on the node it follows (§11.2), not a block statement of its
// own: it cannot attach to anything but the immediately preceding expression or statement, and
// it does not extend to the enclosing region. The block body therefore absorbs it right after
// the statement it belongs to.
type CatchResult = <
    cursor: ParserCursor
    node: AstNode
>

fn parseCatchClause(state: &mut CompilerState, cursor: ParserCursor, body: AstNode) -> CatchResult:
    keyword := expectKind(state, cursor, TokenKind::Catch)
    armsResult := parseCatchArms(state, keyword, body)
    return <cursor: armsResult.cursor, node: armsResult.node>

type CatchArmsResult = <
    cursor: ParserCursor
    node: AstNode
>

fn parseCatchArms(state: &mut CompilerState, keyword: ParserCursor, body: AstNode) -> CatchArmsResult:
    afterKeyword := advanceToken(keyword)
    if checkKind(state, afterKeyword, TokenKind::ColonDecl):
        // Single arm on one line: `catch: | pattern => value`.
        arm := parseCatchArm(state, advanceToken(afterKeyword))
        ended := endLine(state, arm.cursor)
        return <
            cursor: ended
            node: AstNode::Catch(< span: catchSpan(state, body, arm.arm), body: body, arms: [arm.arm] >)
        >

    head := expectRegionHead(state, keyword)
    return match head:
        | RegionBody::Empty(<cursor: afterHead>) =>
            return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "a catch clause needs at least one recovery arm", tokenSpan(state, afterHead))
        | RegionBody::Opened(<cursor: afterIndent>) =>
            collectCatchArms(state, body, afterIndent)

fn collectCatchArms(state: &mut CompilerState, body: AstNode, afterIndent: ParserCursor) -> CatchArmsResult:
    arms: [CatchArm], mut = []
    current: ParserCursor, mut = skipNewlines(state, afterIndent)
    while current.position < sequenceCount(state.tokens) && checkKind(state, current, TokenKind::Dedent) == false:
        if isEofKind(tokKind(state, current.position)):
            return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "unterminated catch: expected DEDENT before end of file", tokenSpan(state, current))
        arm := parseCatchArm(state, current)
        arms = [...arms, arm.arm]
        current = skipNewlines(state, endLine(state, arm.cursor))
    closed := closeRegion(state, current)
    if sequenceCount(arms) == 0:
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "a catch clause needs at least one recovery arm", tokenSpan(state, closed))
    return <
        cursor: closed
        node: AstNode::Catch(<span: catchSpan(state, body, lastItemOr(arms, arms[0])), body: body, arms: arms>)
    >

type CatchArmResult = <
    cursor: ParserCursor
    arm: CatchArm
>

// `| pattern => body`. The body is a statement, not only an expression: `| e => return Err e`
// re-raises, and that is a return statement.
fn parseCatchArm(state: &mut CompilerState, cursor: ParserCursor) -> CatchArmResult:
    piped := expectKind(state, cursor, TokenKind::Pipe)
    pattern := parsePatternOf(state, piped, true)
    afterArrow := expectKind(state, pattern.cursor, TokenKind::FatArrow)
    handled := parseArrowBody(state, afterArrow)
    span := <start: patternSpanOf(state, pattern.node).start, end: astSpanOf(handled.node).end>
    return <
        cursor: handled.cursor
        arm: <span: span, pattern: pattern.node, body: handled.node>
    >

fn catchSpan(state: &CompilerState, body: AstNode, arm: CatchArm) -> Span:
    return <start: astSpanOf(body).start, end: astSpanOf(arm.body).end>

// ── Bindings ──

// A statement that starts with something pattern-shaped may be a binding declaration or an
// ordinary expression. The decision needs the operator that follows the binding, so the binding
// is parsed first and the operator decides; if it is neither `:=` nor `:`, the statement is
// re-parsed as an expression.
//
// Re-parsing is safe because a parse produces no state: nodes are values and interning a name
// twice yields the same index. That is why the attempt does not need backtracking support in the
// scanner or a snapshot of the AST.
fn parseDeclarationOrExpression(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    // A binding names a variable. It is never a variant pattern, even when the name
    // starts with an upper-case letter: `IMAGE_INITIAL_CAPACITY : int = 4096` is a
    // binding (§4.1), and reading the name as a variant made the declaration
    // invisible to every later use.
    if tokKind(state, cursor.position) == TokenKind::Ident:
        after := advanceToken(cursor)
        if checkKind(state, after, TokenKind::ColonEq) || checkKind(state, after, TokenKind::ColonDecl):
            nameIndex := internString(state, tokLexeme(state, cursor.position))
            binding := <cursor: after, node: PatternNode::Bind(<span: tokenSpan(state, cursor), name: nameIndex>)>
            return declarationFromBinding(state, binding, cursor)
    binding := parsePattern(state, cursor)
    catch:
        | _ => return parseExpression(state, cursor)

    return declarationFromBinding(state, binding, cursor)

fn declarationFromBinding(state: &mut CompilerState, binding: PatternResult, start: ParserCursor) -> ExprResult:
    if checkKind(state, binding.cursor, TokenKind::ColonEq):
        value := parseLetValue(state, binding.node, advanceToken(binding.cursor))
        return <
            cursor: value.cursor
            node: AstNode::Let(< span: <start: patternSpanOf(state, binding.node).start, end: astSpanOf(value.node).end>, binding: binding.node, declaredType: none, mutable: false, tags: [], value: value.node >)
        >

    if checkKind(state, binding.cursor, TokenKind::ColonDecl):
        return parseTypedBinding(state, binding)

    // Not a declaration: the tokens belong to an expression statement after all, and
    // it starts where the declaration candidate started.
    return parseExpression(state, start)

// `: mut = value` (inferred, mutable) or `: Type [, tag]* = value` (§4.1).
//
// `mut` is a global keyword and a *binding* modifier, so it is a flag on the node rather than a
// name in `tags`; the remaining tags (`apx`, …) are value labels whose set is open, so they are
// kept as interned names.
fn parseTypedBinding(state: &mut CompilerState, binding: PatternResult) -> ExprResult:
    afterColon := advanceToken(binding.cursor)
    mutable := false
    tags: [int], mut = []
    declaredType: TypeNode?, mut = none
    current: ParserCursor, mut = afterColon

    if checkKind(state, current, TokenKind::Mut):
        mutable = true
        current = advanceToken(current)
    else:
        parsedType := parseType(state, current)
        declaredType = parsedType.node
        current = parsedType.cursor
        while checkKind(state, current, TokenKind::Comma):
            tagCursor := advanceToken(current)
            if checkKind(state, tagCursor, TokenKind::Mut):
                mutable = true
            else:
                if checkKind(state, tagCursor, TokenKind::Ident) == false:
                    return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected a binding tag, found '" + tokLexeme(state, tagCursor.position) + "'", tokenSpan(state, tagCursor))
                tags = [...tags, internString(state, tokLexeme(state, tagCursor.position))]
            current = advanceToken(tagCursor)

    equals := expectKind(state, current, TokenKind::Eq)
    value := parseLetValue(state, binding.node, equals)
    return <
        cursor: value.cursor
        node: AstNode::Let(< span: <start: patternSpanOf(state, binding.node).start, end: astSpanOf(value.node).end>, binding: binding.node, declaredType: declaredType, mutable: mutable, tags: tags, value: value.node >)
    >

// The right-hand side of a binding. A tuple binding takes a parallel value list
// (`a, b: int = 1, 2`), which becomes one tuple value; any other binding takes a single
// expression. Arity compatibility is checked later, where the pattern's shape is known.
fn parseLetValue(state: &mut CompilerState, binding: PatternNode, cursor: ParserCursor) -> ExprResult:
    return match binding:
        | PatternNode::Tuple(<span: span, elements: elements>) => parseParallelValues(state, cursor)
        | _ => parseExpression(state, cursor)

fn parseParallelValues(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    first := parseExpression(state, cursor)
    values: [AstNode], mut = [first.node]
    current: ParserCursor, mut = first.cursor
    while checkKind(state, current, TokenKind::Comma):
        following := parseExpression(state, advanceToken(current))
        values = [...values, following.node]
        current = following.cursor
    if sequenceCount(values) == 1:
        return <cursor: current, node: first.node>
    span := <start: astSpanOf(first.node).start, end: astSpanOf(lastItemOr(values, first.node)).end>
    return <cursor: current, node: AstNode::Tuple(<span, elements: values>)>

// ── Module headers ──

// `fileid "name"` overrides the default file identifier (§2.1). `fileid` is a contextual name
// (§1.3.2), so it arrives as an identifier and is recognised by text; the position rule ("at the
// file head") is left to resolution, which knows whether the file already has declarations.
fn parseFileIdDeclaration(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    textCursor := advanceToken(cursor)
    if checkKind(state, textCursor, TokenKind::String) == false:
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected a string file identifier after 'fileid', found '" + tokLexeme(state, textCursor.position) + "'", tokenSpan(state, textCursor))
    identifierIndex := internString(state, tokLexeme(state, textCursor.position))
    ended := endLine(state, advanceToken(textCursor))
    return <
        cursor: ended
        node: AstNode::FileId(<span: tokenRange(state, cursor, textCursor), identifier: identifierIndex>)
    >

// `mod examples::pi` declares the file's module path (§2.2). `::` separates segments.
fn parseModuleDeclaration(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    firstCursor := advanceToken(cursor)
    if checkKind(state, firstCursor, TokenKind::Ident) == false:
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected a module path, found '" + tokLexeme(state, firstCursor.position) + "'", tokenSpan(state, firstCursor))
    segments: [int], mut = [internString(state, tokLexeme(state, firstCursor.position))]
    current: ParserCursor, mut = advanceToken(firstCursor)
    while checkKind(state, current, TokenKind::PathSep):
        nameCursor := advanceToken(current)
        if checkKind(state, nameCursor, TokenKind::Ident) == false:
            return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected a module name after '::', found '" + tokLexeme(state, nameCursor.position) + "'", tokenSpan(state, nameCursor))
        segments = [...segments, internString(state, tokLexeme(state, nameCursor.position))]
        current = advanceToken(nameCursor)
    ended := endLine(state, current)
    return <
        cursor: ended
        node: AstNode::ModuleDecl(<span: tokenRange(state, cursor, firstCursor), path: segments>)
    >

// `import math`, `import math : m`, `import @acme math`, `import @acme math : m` (§2.3).
//
// `@project` distinguishes an external project's symbol from a local one; the project name is
// ordinary text here, and its declaration lives in the project's `Core.toml`. The alias after
// `:` is a local name, not part of the imported path.
fn parseImportDeclaration(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    afterKeyword := advanceToken(cursor)
    project: int?, mut = none
    pathCursor: ParserCursor, mut = afterKeyword

    if checkKind(state, afterKeyword, TokenKind::At):
        projectCursor := advanceToken(afterKeyword)
        if checkKind(state, projectCursor, TokenKind::Ident) == false:
            return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected a project name after '@', found '" + tokLexeme(state, projectCursor.position) + "'", tokenSpan(state, projectCursor))
        project = internString(state, tokLexeme(state, projectCursor.position))
        pathCursor = advanceToken(projectCursor)

    if checkKind(state, pathCursor, TokenKind::Ident) == false:
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected a module name to import, found '" + tokLexeme(state, pathCursor.position) + "'", tokenSpan(state, pathCursor))
    segments: [int], mut = [internString(state, tokLexeme(state, pathCursor.position))]
    current: ParserCursor, mut = advanceToken(pathCursor)
    while checkKind(state, current, TokenKind::PathSep):
        nameCursor := advanceToken(current)
        if checkKind(state, nameCursor, TokenKind::Ident) == false:
            return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected a module name after '::', found '" + tokLexeme(state, nameCursor.position) + "'", tokenSpan(state, nameCursor))
        segments = [...segments, internString(state, tokLexeme(state, nameCursor.position))]
        current = advanceToken(nameCursor)

    alias: int?, mut = none
    if checkKind(state, current, TokenKind::ColonDecl):
        aliasCursor := advanceToken(current)
        if checkKind(state, aliasCursor, TokenKind::Ident) == false:
            return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected an alias name after ':', found '" + tokLexeme(state, aliasCursor.position) + "'", tokenSpan(state, aliasCursor))
        alias = internString(state, tokLexeme(state, aliasCursor.position))
        current = advanceToken(aliasCursor)

    ended := endLine(state, current)
    return <
        cursor: ended
        node: AstNode::Import(< span: tokenRange(state, cursor, pathCursor), project: project, path: segments, alias: alias >)
    >

// ── Specification directives ──

// `#check(expr)`, `#ensure(expr)`, `#invariant(expr)`, `#variant(expr)`, and the tactics
// `#smt` / `#induct` / `#simp` (§13, §1.3.5).
//
// A directive is a statement, because it applies at a place in a region, not to a value. Its
// argument is a *spec expression*, which is the only context where `==>` and quantifiers are
// legal, so implication stays rejected in ordinary source.
fn parseDirective(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    nameCursor := advanceToken(cursor)
    if checkKind(state, nameCursor, TokenKind::Ident) == false:
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected a directive name after '#', found '" + tokLexeme(state, nameCursor.position) + "'", tokenSpan(state, nameCursor))
    name := tokLexeme(state, nameCursor.position)
    kind := match directiveKind(name):
        | none =>
            return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "unknown specification directive '#" + name + "'", tokenSpan(state, nameCursor))
        | found => found

    opened := expectKind(state, advanceToken(nameCursor), TokenKind::LParen)
    argument := parseSpecExpression(state, opened)
    closed := expectKind(state, argument.cursor, TokenKind::RParen)
    return <
        cursor: closed
        node: AstNode::Directive(< span: tokenRange(state, cursor, closed), kind: kind, argument: argument.node >)
    >

// `forall(name: Type): body` and `exists(name: Type): body` (§13.4).
//
// `forall` and `exists` are contextual names (§1.3.2), so they arrive as identifiers; the
// quantifier is only recognised where a spec expression expects one.
fn isQuantifierStart(state: &CompilerState, cursor: ParserCursor) -> bool:
    if checkKind(state, cursor, TokenKind::Ident) == false:
        return false
    text := tokLexeme(state, cursor.position)
    if text != "forall" && text != "exists":
        return false
    return checkKind(state, cursor.position + 1, TokenKind::LParen)

fn parseQuantified(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    universal := tokLexeme(state, cursor.position) == "forall"
    opened := expectKind(state, advanceToken(cursor), TokenKind::LParen)
    if checkKind(state, opened, TokenKind::Ident) == false:
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected a quantified variable name, found '" + tokLexeme(state, opened.position) + "'", tokenSpan(state, opened))
    nameIndex := internString(state, tokLexeme(state, opened.position))
    colon := expectKind(state, advanceToken(opened), TokenKind::ColonDecl)
    parsedType := parseType(state, colon)
    afterParameters := expectKind(state, parsedType.cursor, TokenKind::RParen)
    afterColon := expectKind(state, afterParameters, TokenKind::ColonDecl)
    body := parseSpecExpression(state, afterColon)
    span := <start: tokenSpan(state, cursor).start, end: astSpanOf(body.node).end>
    return <
        cursor: body.cursor
        node: AstNode::Quantified(< span: span, universal: universal, name: nameIndex, nameSpan: tokenSpan(state, opened), type: parsedType.node, body: body.node >)
    >

fn implyNode(state: &mut CompilerState, left: AstNode, right: AstNode) -> AstNode:
    return AstNode::Imply(<span: crossingSpan(state, left, right), left: left, right: right>)

// `name` after `.` or `?.`. Optional access gives an optional result and short-circuits the rest
// of the chain when the value is absent (§9.4); the node records that, so later stages never have
// to look at which token was written.
fn parseMemberAccess(state: &mut CompilerState, base: AstNode, dotCursor: ParserCursor, optional: bool) -> ExprResult:
    afterDot := advanceToken(dotCursor)
    if isNameTokenKind(tokKind(state, afterDot.position)) == false:
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected a member name, found '" + tokLexeme(state, afterDot.position) + "'", tokenSpan(state, afterDot))
    afterName := advanceToken(afterDot)
    nameIndex := internString(state, tokLexeme(state, afterDot.position))
    span := spanThrough(state, base, afterDot)
    node := AstNode::Field(<span: span, object: base, name: nameIndex, optional: optional>)
    return <cursor: afterName, node: node>

// `[index]` after a base, or `?[index]` for safe indexing, which turns a failed access into an
// optional result instead of an error (§9.4).
fn parseIndexAccess(state: &mut CompilerState, base: AstNode, cursor: ParserCursor, optional: bool) -> ExprResult:
    afterBracket := advanceToken(cursor)
    if optional:
        afterBracket = advanceToken(afterBracket)
    indexOutcome := parseExpression(state, afterBracket)
    afterIndex := expectKind(state, indexOutcome.cursor, TokenKind::RBracket)
    span := spanThrough(state, base, indexOutcome.cursor)
    node := AstNode::Index(<span: span, object: base, index: indexOutcome.node, optional: optional>)
    return <cursor: afterIndex, node: node>

// ── Raw pointers ──

// `*T` and `*mut T` (§15.2): explicit pointer types for external addresses, FFI and fixed ABI
// boundaries. They are distinct from `&T` references: a raw pointer carries target type and
// access permission but no verified region, provenance or lifetime.
fn parseRawPointerType(state: &mut CompilerState, cursor: ParserCursor) -> TypeResult:
    afterStar := advanceToken(cursor)
    mutable := checkKind(state, afterStar, TokenKind::Mut)
    targetStart := if mutable => advanceToken(afterStar) else => afterStar
    target := parseType(state, targetStart)
    span := <start: tokenSpan(state, cursor).start, end: typeSpanOf(target.node).end>
    return <
        cursor: target.cursor
        node: TypeNode::RawPointer(<span: span, target: target.node, mutable: mutable>)
    >

// ── Tasks, streams and pipelines ──

// `go expr` starts an independent task (§14.1). The result relation carries the handle; the
// language makes no promise that a task maps to an OS thread.
fn parseGoExpression(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    keyword := cursor
    body := parseExpression(state, advanceToken(cursor))
    span := prefixSpan(state, keyword, body.node)
    return <cursor: body.cursor, node: AstNode::Go(<span: span, body: body.node>)>

// `await expr` is an explicit waiting point (§14.2): the awaited result's dependencies and
// unhandled errors join the current execution and error set.
fn parseAwaitExpression(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    keyword := cursor
    value := parseExpression(state, advanceToken(cursor))
    span := prefixSpan(state, keyword, value.node)
    return <cursor: value.cursor, node: AstNode::Await(<span: span, value: value.node>)>

// `yield value` produces a stream element (§14.4); a bare `yield` is allowed as the empty
// production.
fn parseYieldStatement(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    keyword := cursor
    following := advanceToken(cursor)
    if atLineEnd(state, following):
        return <
            cursor: following
            node: AstNode::Yield(<span: tokenSpan(state, keyword), value: none>)
        >
    value := parseExpression(state, following)
    span := prefixSpan(state, keyword, value.node)
    return <cursor: value.cursor, node: AstNode::Yield(<span: span, value: value.node>)>

// `fn.` is a named-function value; `fn(` is a lambda (§8.12). Both start with `fn`, so the token
// after it decides — the same shape of decision as `{` after `.`.
fn parseFnExpression(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    afterKeyword := advanceToken(cursor)
    if checkKind(state, afterKeyword, TokenKind::Dot):
        return parseFunctionReference(state, cursor)
    if checkKind(state, afterKeyword, TokenKind::LParen):
        return parseLambda(state, cursor)
    return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected '.' or '(' after 'fn', found '" + tokLexeme(state, afterKeyword.position) + "'", tokenSpan(state, afterKeyword))

// `fn(x: int): body` — the parameters are ordinary typed parameters and the body follows the
// same colon rule as a function declaration. A lambda without a body is not a value.
fn parseLambda(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    keyword := cursor
    parameters := parseParameterList(state, advanceToken(cursor))
    result: TypeNode?, mut = none
    current: ParserCursor, mut = parameters.cursor
    if checkKind(state, current, TokenKind::Arrow):
        parsedResult := parseType(state, advanceToken(current))
        result = parsedResult.node
        current = parsedResult.cursor
    parsedBody := parseLambdaBody(state, current)
    span := <start: tokenSpan(state, keyword).start, end: astSpanOf(parsedBody.node).end>
    return <
        cursor: parsedBody.cursor
        node: AstNode::Lambda(< span: span, parameters: parameters.parameters, result: result, body: parsedBody.node >)
    >

// A lambda is an expression value, so its single-expression body ends at the
// enclosing expression's boundary, not at the end of the physical line. A
// block body still uses the normal Layout region.
fn parseLambdaBody(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    return match tokKind(state, cursor.position):
        | TokenKind::ColonBlock => parseBlock(state, cursor)
        | TokenKind::ColonDecl =>
            value := parseExpression(state, advanceToken(cursor))
            <cursor: value.cursor, node: value.node>
        | _ =>
            return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected ':' to start a lambda body, found '" + tokLexeme(state, cursor.position) + "'", tokenSpan(state, cursor))

// `{"key": pattern}` matches a dynamic mapping by its keys (§10.8). Keys are key expressions, not
// field names, for the same reason as in a mapping literal.
fn mappingPattern(state: &mut CompilerState, cursor: ParserCursor) -> PatternResult:
    opened := advanceToken(cursor)
    entries: [PatternEntry], mut = []
    rest: int?, mut = none
    current: ParserCursor, mut = skipNewlines(state, opened)
    if checkKind(state, current, TokenKind::RBrace) == false:
        if checkKind(state, current, TokenKind::DotDot):
            restParsed := restPattern(state, current)
            rest = restBinding(state, restParsed.node)
            current = skipNewlines(state, restParsed.cursor)
        else:
            first := mappingPatternEntry(state, current)
            entries = [...entries, first.entry]
            current = skipNewlines(state, first.cursor)
        while checkKind(state, current, TokenKind::Comma):
            memberStart := skipNewlines(state, advanceToken(current))
            if checkKind(state, memberStart, TokenKind::DotDot):
                restParsed := restPattern(state, memberStart)
                rest = restBinding(state, restParsed.node)
                current = skipNewlines(state, restParsed.cursor)
            else:
                following := mappingPatternEntry(state, memberStart)
                entries = [...entries, following.entry]
                current = skipNewlines(state, following.cursor)
    span := tokenRange(state, cursor, current)
    closed := expectKind(state, current, TokenKind::RBrace)
    return <cursor: closed, node: PatternNode::Mapping(<span, entries, rest>)>

type PatternEntryResult = <
    cursor: ParserCursor
    entry: PatternEntry
>

fn mappingPatternEntry(state: &mut CompilerState, cursor: ParserCursor) -> PatternEntryResult:
    kind := tokKind(state, cursor.position)
    if kind == TokenKind::String:
        textIndex := internString(state, tokLexeme(state, cursor.position))
        afterColon := expectKind(state, advanceToken(cursor), TokenKind::ColonDecl)
        parsed := parsePatternOf(state, afterColon, true)
        span := <start: tokenSpan(state, cursor).start, end: patternSpanOf(state, parsed.node).end>
        return <
            cursor: parsed.cursor
            entry: <span: span, key: UpdateKey::StaticKey(<text: textIndex>), pattern: parsed.node>
        >
    if kind == TokenKind::LBracket:
        keyNode: ExprResult = parseExpression(state, advanceToken(cursor))
        afterBracket := expectKind(state, keyNode.cursor, TokenKind::RBracket)
        afterColon := expectKind(state, afterBracket, TokenKind::ColonDecl)
        parsed := parsePatternOf(state, afterColon, true)
        span := <start: tokenSpan(state, cursor).start, end: patternSpanOf(state, parsed.node).end>
        return <
            cursor: parsed.cursor
            entry: <span: span, key: UpdateKey::DynamicKey(<expr: keyNode.node>), pattern: parsed.node>
        >
    return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected a mapping key in a pattern, found '" + tokLexeme(state, cursor.position) + "'", tokenSpan(state, cursor))

// `..rest` binds whatever the surrounding tuple, relation or mapping pattern did not list (§10.8).
fn restPattern(state: &mut CompilerState, cursor: ParserCursor) -> PatternResult:
    afterDots := advanceToken(cursor)
    current: ParserCursor, mut = afterDots
    nameIndex: int, mut = -1
    if checkKind(state, afterDots, TokenKind::Ident):
        nameIndex = internString(state, tokLexeme(state, afterDots.position))
        current = advanceToken(afterDots)
    span := tokenRange(state, cursor, current)
    return <cursor: current, node: PatternNode::Rest(<span, name: nameIndex>)>

fn parseTupleElement(state: &mut CompilerState, cursor: ParserCursor) -> PatternResult:
    if checkKind(state, cursor, TokenKind::DotDot):
        return restPattern(state, cursor)
    return parsePatternOf(state, cursor, true)

// `match:` followed by a region of `| condition => value` arms. The conditions are boolean
// expressions over the bindings the outer pattern established; the first true one wins and no
// implicit `else` exists.
fn parseGuardGroup(state: &mut CompilerState, cursor: ParserCursor) -> ExprResult:
    keyword := cursor
    head := expectRegionHead(state, keyword)
    return match head:
        | RegionBody::Empty(<cursor: afterHead>) =>
            return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "a guard group needs at least one condition arm", tokenSpan(state, afterHead))
        | RegionBody::Opened(<cursor: afterIndent>) =>
            collectGuardArms(state, keyword, afterIndent)

type GuardGroupResult = <
    cursor: ParserCursor
    node: AstNode
>

fn collectGuardArms(state: &mut CompilerState, keyword: ParserCursor, afterIndent: ParserCursor) -> ExprResult:
    arms: [GuardArm], mut = []
    current: ParserCursor, mut = skipNewlines(state, afterIndent)
    while current.position < sequenceCount(state.tokens) && checkKind(state, current, TokenKind::Dedent) == false:
        if isEofKind(tokKind(state, current.position)):
            return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "unterminated guard group: expected DEDENT before end of file", tokenSpan(state, current))
        piped := expectKind(state, current, TokenKind::Pipe)
        condition := parseExpression(state, piped)
        afterArrow := expectKind(state, condition.cursor, TokenKind::FatArrow)
        value := parseStatement(state, afterArrow)
        span := <start: astSpanOf(condition.node).start, end: astSpanOf(value.node).end>
        arms = [...arms, <span: span, condition: condition.node, body: value.node>]
        current = skipNewlines(state, endLine(state, value.cursor))
    closed := closeRegion(state, current)
    if sequenceCount(arms) == 0:
        return Err diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "a guard group needs at least one condition arm", tokenSpan(state, closed))
    span := <start: tokenSpan(state, keyword).start, end: tokenSpan(state, closed).end>
    return <cursor: closed, node: AstNode::GuardGroup(<span, arms>)>
