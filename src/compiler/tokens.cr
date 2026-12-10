// A token value. One constructor for every producer: the scanner, the layout module
// and any future pass build the same shape, so a change to the record happens in one
// place instead of wherever a literal happens to be written.
@[!pub]
fn makeToken(kind: TokenKind, lexeme: string, intValue: int, span: Span) -> Token:
    return <kind, lexeme, intValue, span>

// === tokens.cr ===
// Token accessors over the compilation state.
//
// Tokens live in the state as values, so a token field is read by indexing the
// sequence: no byte offset, no cell width, no global token table. Indexing is
// bounds-checked by the language, which is the right behaviour here — a parser
// position outside the token stream is a compiler bug, not a source error.

@[!pub]
fn isEofKind(kind: TokenKind) -> bool:
    return match kind:
        | TokenKind::Eof => true
        | _ => false

fn tokKind(state: &CompilerState, position: int) -> TokenKind:
    if position < 0 || position >= sequenceCount(state.tokens):
        return TokenKind::Eof
    return state.tokens[position].kind

@[!pub]
fn tokLexeme(state: &CompilerState, position: int) -> string:
    if position < 0 || position >= sequenceCount(state.tokens):
        return ""
    return state.tokens[position].lexeme

@[!pub]
fn tokIntValue(state: &CompilerState, position: int) -> int:
    if position < 0 || position >= sequenceCount(state.tokens):
        return 0
    return state.tokens[position].intValue

// The line/column a token starts at. These come from the token's own span, so a
// multi-line token reports where it began.
@[!pub]
fn tokLine(state: &CompilerState, position: int) -> int:
    if position < 0 || position >= sequenceCount(state.tokens):
        return 0
    return state.tokens[position].span.start.line

@[!pub]
fn tokColumn(state: &CompilerState, position: int) -> int:
    if position < 0 || position >= sequenceCount(state.tokens):
        return 0
    return state.tokens[position].span.start.column

// ── Cursor ──
//
// The parser's position is a value it owns, not a global. Two parsers — the main
// file and an interpolation hole — therefore advance independently and can run
// concurrently.

type ParserCursor = <
    position: int
>

@[!pub]
fn newParserCursor() -> ParserCursor:
    return <position: 0>

// Index of the token the parser is looking at.
@[!pub]
fn curToken(cursor: ParserCursor) -> int:
    return cursor.position

// Cursor for the next token. The caller decides when to move, so lookahead does
// not mutate anything.
@[!pub]
fn advanceToken(cursor: ParserCursor) -> ParserCursor:
    return cursor... { position: cursor.position + 1 }

// Whether the current token has this kind.
@[!pub]
fn checkKind(state: &CompilerState, cursor: ParserCursor, kind: TokenKind) -> bool:
    return tokKind(state, cursor.position) == kind

// The same test, taking the state mutably: a parser that holds a mutable state
// must not hand it to a shared parameter, because that crossing copies the record
// and a copied record loses its sequences.
@[!pub]
fn checkKindAt(state: &mut CompilerState, position: int, kind: TokenKind) -> bool:
    return tokKind(state, position) == kind

// Kind of the token `offset` positions ahead of the cursor. Lookahead is a read:
// the cursor itself is passed by value and never moves.
@[!pub]
fn peekKind(state: &CompilerState, cursor: ParserCursor, offset: int) -> TokenKind:
    return tokKind(state, cursor.position + offset)

// Span of the token the cursor is at, for diagnostics that must point at the token
// the parser was looking at rather than at the construct being built.
@[!pub]
fn tokenSpan(state: &CompilerState, cursor: ParserCursor) -> Span:
    if cursor.position < 0 || cursor.position >= sequenceCount(state.tokens):
        return <start: <file: 0, line: 0, column: 0>, end: <file: 0, line: 0, column: 0>>
    return state.tokens[cursor.position].span

// Success is not a flag: §11 models normal completion as `Ok(value)` and failure as
// `Err(error)`, so a step that cannot proceed returns an error and a step that can
// proceeds by returning its result. Call sites that recover use `catch:`.
// The message names the token that was there, not what the caller wanted: the caller
// knows what it asked for, and the token is the fact the user needs to see.
// Human name of a token kind, for "expected X, found Y" messages.
//
// The table covers the kinds an expectation can name. Anything else reports "a
// different token" instead of an empty string: a vague message is honest, a silently
// blank one is not.
fn tokenKindName(kind: TokenKind) -> string:
    return match kind:
        | TokenKind::ColonBlock => "':'"
        | TokenKind::ColonDecl => "':'"
        | TokenKind::Indent => "an indented body"
        | TokenKind::Dedent => "end of region (DEDENT)"
        | TokenKind::Newline => "end of line"
        | TokenKind::Eof => "end of file"
        | TokenKind::Ident => "an identifier"
        | TokenKind::LParen => "'('"
        | TokenKind::RParen => "')'"
        | TokenKind::LBracket => "'['"
        | TokenKind::RBracket => "']'"
        | TokenKind::LBrace => "'{'"
        | TokenKind::RBrace => "'}'"
        | TokenKind::Comma => "','"
        | TokenKind::Semi => "';'"
        | TokenKind::Arrow => "'->'"
        | _ => "a different token"

fn unexpectedToken(state: &CompilerState, cursor: ParserCursor, expected: string) -> Diagnostic:
    return diagnosticOf(DiagnosticSeverity::Error, ErrorCode::PExpr, "expected " + expected + ", found '" + tokLexeme(state, cursor.position) + "'", tokenSpan(state, cursor))

// Consume the token when it has `kind`. A mismatch is an error, so a caller that must
// report gets the diagnostic for free and a caller that recovers writes `catch:`.
@[!pub]
fn expectKind(state: &CompilerState, cursor: ParserCursor, kind: TokenKind) -> ParserCursor:
    if checkKind(state, cursor, kind):
        return advanceToken(cursor)
    return Err unexpectedToken(state, cursor, tokenKindName(kind))

// Consume `:` NEWLINE INDENT. A missing colon is not consumed and `opened` stays
// false; a colon without an INDENT consumes the colon and the newlines, which is the
// same recovery the old parser performed before reporting.
// How a region head ended.
//
// Two legal shapes, told apart by the variant rather than a boolean: an indented body,
// or an empty body where the next line is not deeper. A missing colon is an error, so
// neither variant covers it.
enum RegionBody:
    | Opened(<cursor: ParserCursor>)
    | Empty(<cursor: ParserCursor>)

// Consume `:` NEWLINE [INDENT]. The colon is required, so a missing one is an error;
// the body is optional, so an empty region is a normal result.
@[!pub]
fn expectRegionHead(state: &CompilerState, cursor: ParserCursor) -> RegionBody:
    afterColon := expectKind(state, cursor, TokenKind::ColonBlock)
    afterNewlines := skipNewlines(state, afterColon)
    if checkKind(state, afterNewlines, TokenKind::Indent) == false:
        return RegionBody::Empty(<cursor: afterNewlines>)
    return RegionBody::Opened(<cursor: advanceToken(afterNewlines)>)

// Close a region by consuming its DEDENT.
@[!pub]
fn closeRegion(state: &CompilerState, cursor: ParserCursor) -> ParserCursor:
    return expectKind(state, cursor, TokenKind::Dedent)

// A line boundary is a NEWLINE, a DEDENT, or EOF. Blank lines are represented by
// consecutive NEWLINE tokens; the parser owns the decision to skip them.
fn atLineEnd(state: &CompilerState, cursor: ParserCursor) -> bool:
    kind := tokKind(state, cursor.position)
    return kind == TokenKind::Newline || kind == TokenKind::Dedent || kind == TokenKind::Eof

// Skip the layout tokens that carry no content inside a delimited form: a member
// written on its own line is preceded by a newline and by the indent the scanner
// emitted for that line, and both are structure, not text.
fn skipNewlines(state: &CompilerState, cursor: ParserCursor) -> ParserCursor:
    current: ParserCursor, mut = cursor
    while tokKind(state, current.position) == TokenKind::Newline:
        current = advanceToken(current)
    return current

// The layout tokens inside a delimited form `[]`, `<>`, `{}` (§1.6): a member on its
// own line is preceded by a newline and by the indent the scanner emitted for that
// line, and followed by the dedent that closes the line's region. They are structure,
// not text, and a delimiter parser skips them because the delimiter itself fixes the
// extent.
fn skipDelimitedLayout(state: &CompilerState, cursor: ParserCursor) -> ParserCursor:
    current: ParserCursor, mut = cursor
    loop:
        kind := tokKind(state, current.position)
        if kind == TokenKind::Newline || kind == TokenKind::Indent || kind == TokenKind::Dedent:
            current = advanceToken(current)
        else:
            break
    return current

// Consume the line boundary. A token that is not a line end is an error; a caller
// that recovers writes `catch:`.
@[!pub]
fn endLine(state: &CompilerState, cursor: ParserCursor) -> ParserCursor:
    if atLineEnd(state, cursor) == false:
        // A nested region has just closed: the DEDENT the caller consumed IS the
        // line boundary, so the next token is the following statement rather than
        // a newline. Without this, every block-bodied statement is rejected as
        // "expected end of line" when the block ends.
        if previousKind(state, cursor) != TokenKind::Dedent:
            return Err unexpectedToken(state, cursor, "end of line")
    return skipNewlines(state, cursor)

fn previousKind(state: &CompilerState, cursor: ParserCursor) -> TokenKind:
    if cursor.position <= 0:
        return TokenKind::Eof
    return tokKind(state, cursor.position - 1)

fn debugTokenKind(kind: TokenKind) -> string:
    return match kind:
        | TokenKind::Fn => "fn"
        | TokenKind::Return => "return"
        | TokenKind::Ident => "ident"
        | TokenKind::Int => "int"
        | TokenKind::Newline => "newline"
        | TokenKind::Indent => "indent"
        | TokenKind::Dedent => "dedent"
        | TokenKind::Eof => "eof"
        | _ => "other"
