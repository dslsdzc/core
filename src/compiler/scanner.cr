// === scanner.cr ===
// Scanner state and its transitions.
//
// The scanner consumes every input character once. A lexical decision may wait
// for the next character, and the scanner keeps that character as a deferred
// character with its original position. What it never does is re-read or rewind
// input.
//
// State transitions are relation updates (`state... { ... }`): a transition names
// the fields it changes and every other field is carried unchanged. That keeps
// each transition to the one fact it establishes.

type ScanPosition = <
    index: int
    line: int
    column: int
>

// A character read for a decision but not yet consumed. Its position is captured
// where it was read: a token built from it must use that position, never the
// position at decision time.
type PendingCharacter = <
    character: string
    position: ScanPosition
>

// An operator being accumulated. Longest match wins, so the text grows while it is
// still a prefix of some operator; when it cannot grow, it is flushed.
type PendingOperator = <
    text: string
    start: Position
>

type ScannerState = <
    position: ScanPosition
    pendingColon: PendingColon?
    pendingCharacter: PendingCharacter?
>

// A colon whose kind is not decided yet. `sawLineBreak` records that blank text
// after the colon crossed a line boundary: that settles the kind as end of line
// even if a token appears later.
type PendingColon = <
    span: Span
    sawLineBreak: bool
>

@[!pub]
fn newScannerState(line: int, column: int) -> ScannerState:
    return <
        position: <index: 0, line: line, column: column>
        pendingColon: none
        pendingCharacter: none
    >

// One consumed character. `\n` ends the line; `\r` is ordinary text, matching the
// previous scanner, so a CRLF counts as one line break, at the `\n`.
@[!pub]
fn advancePosition(position: ScanPosition, character: string) -> ScanPosition:
    return if character == "\n" => position... { index: position.index + 1, line: position.line + 1, column: 1 }
           else => position... { index: position.index + 1, column: position.column + 1 }

@[!pub]
fn consumeCharacter(state: ScannerState, character: string) -> ScannerState:
    return state... { position: advancePosition(state.position, character) }

// ── Deferred character ──

@[!pub]
fn deferCharacter(state: ScannerState, character: string) -> ScannerState:
    return state... { pendingCharacter: <character: character, position: state.position> }

// Consume the deferred character at its saved position and clear it. Nothing
// advances while a character is deferred, so the saved position is the current
// one; the assertion lives in that invariant, not in a check.
@[!pub]
fn consumeDeferred(state: ScannerState) -> ScannerState:
    return match state.pendingCharacter:
        | none => state
        | pending => state... {
            position: advancePosition(pending.position, pending.character)
            pendingCharacter: none
        }

// ── Deferred colon ──

@[!pub]
fn noteColon(state: ScannerState, span: Span) -> ScannerState:
    return state... { pendingColon: <span: span, sawLineBreak: false> }

@[!pub]
fn noteBlankAfterColon(state: ScannerState, character: string) -> ScannerState:
    return match state.pendingColon:
        | none => state
        | pending => state... {
            pendingColon: pending... { sawLineBreak: pending.sawLineBreak || character == "\n" }
        }

fn colonToken(kind: TokenKind, span: Span) -> Token:
    return <kind, lexeme: ":", intValue: 0, span>

fn resolvedColonKind(pending: PendingColon) -> TokenKind:
    return if pending.sawLineBreak => TokenKind::ColonBlock else => TokenKind::ColonDecl

@[!pub]
fn resolveColonBeforeToken(state: ScannerState) -> <state: ScannerState, tokens: [Token]>:
    return match state.pendingColon:
        | none => <state: state, tokens: []>
        | pending => <
            state: state... { pendingColon: none }
            tokens: [colonToken(resolvedColonKind(pending), pending.span)]
        >

@[!pub]
fn resolveColonAtLineEnd(state: ScannerState) -> <state: ScannerState, tokens: [Token]>:
    return match state.pendingColon:
        | none => <state: state, tokens: []>
        | pending => <
            state: state... { pendingColon: none }
            tokens: [colonToken(TokenKind::ColonBlock, pending.span)]
        >

@[!pub]
fn resolveColonAtEnd(state: ScannerState) -> [Token]:
    return match state.pendingColon:
        | none => []
        | pending => [colonToken(TokenKind::ColonBlock, pending.span)]

// ── Token emission ──

@[!pub]
fn emitToken(tokens: [Token], kind: TokenKind, lexeme: string, intValue: int, span: Span) -> [Token]:
    return [...tokens, makeToken(kind, lexeme, intValue, span)]

@[!pub]
fn emitPointToken(tokens: [Token], kind: TokenKind, lexeme: string, position: Position) -> [Token]:
    return emitToken(tokens, kind, lexeme, 0, <start: position, end: position>)

// ── Character classes ──

fn inCharacterRange(character: string, low: string, high: string) -> bool:
    return strcmp(character, low) >= 0 && strcmp(character, high) <= 0

@[!pub]
fn isIdentifierStart(character: string) -> bool:
    return character == "_" || inCharacterRange(character, "a", "z") || inCharacterRange(character, "A", "Z")

@[!pub]
fn isIdentifierContinue(character: string) -> bool:
    return isIdentifierStart(character) || inCharacterRange(character, "0", "9") || character == "'"

// Whether the first character is an ASCII upper-case letter. An upper-case leading
// identifier is how an enum value is written, so this decides between a variable
// reference and an enum value before any pattern is involved.
@[!pub]
fn isUpperFirst(text: string) -> bool:
    for character in text:
        return inCharacterRange(character, "A", "Z")
    return false

@[!pub]
fn isDecimalDigitCharacter(character: string) -> bool:
    return inCharacterRange(character, "0", "9")

// ── Scan state ──

enum LexicalMode:
    | Code
    | LineComment
    | BlockComment
    | Identifier
    | Number
    | String
    | Hole

// Where a numeric literal is. `SawDot` and `SawExponent` are the two states that
// wait for the next character; their deferred character lives in the scanner.
enum NumberPhase:
    | IntegerDigits
    | FractionDigits
    | ExponentDigits
    | SawDot
    | SawExponent
    | ExponentSign

type NumberScan = <
    start: Position
    text: string
    phase: NumberPhase
>

type ScanState = <
    fileId: int
    scanner: ScannerState
    layout: LayoutState
    mode: LexicalMode
    tokens: [Token]
    tokensOnLine: int
    identifierStart: Position?
    identifierText: string
    number: NumberScan?
    errors: [Diagnostic]
    pendingLineBreak: bool
    pendingSlash: Position?
    pendingOperator: PendingOperator?
    pendingQuote: Position?
    stringStart: Position?
    stringText: string
    stringEscaped: bool
    stringTriple: bool
    stringRaw: bool
    stringQuoteRun: int
    hole: HoleCapture?
    pendingDollar: Position?
    layoutBypass: bool
    blockCommentStar: bool
    dialect: Dialect
>

@[!pub]
fn newScanState(fileId: int, layout: LayoutState, dialect: Dialect) -> ScanState:
    return <
        fileId: fileId
        scanner: newScannerState(1, 1)
        layout: layout
        mode: LexicalMode::Code
        tokens: []
        tokensOnLine: 0
        identifierStart: none
        identifierText: ""
        number: none
        errors: []
        pendingLineBreak: false
        pendingSlash: none
        pendingOperator: none
        pendingQuote: none
        stringStart: none
        stringText: ""
        stringEscaped: false
        stringTriple: false
        stringRaw: false
        stringQuoteRun: 0
        hole: none
        pendingDollar: none
        layoutBypass: false
        blockCommentStar: false
        dialect: dialect
    >

@[!pub]
fn currentPosition(state: &ScanState) -> Position:
    return <
        file: state.fileId
        line: state.scanner.position.line
        column: state.scanner.position.column
    >


// ── Code path ──
//
// `stepCode` is the entry for everything that is not inside an identifier,
// number or comment. It also resolves a deferred character handed back by the
// number scanner: a `.` becomes punctuation and an `e` starts an identifier at
// its original position.

@[!pub]
fn stepCode(state: ScanState, character: string) -> ScanState:
    return match state.pendingOperator:
        | none => match state.pendingSlash :
            | none => match state.scanner.pendingCharacter :
                | none => stepCodeCharacter(state, character)
                | pending => resolveCodeDeferred(state, pending, character)
            | slash => resolveSlash(state, slash, character)
        | pending => stepOperator(state, pending, character)

// Grow the operator while it can still grow; otherwise flush it and let the code
// path see the character that stopped it.
fn stepOperator(state: ScanState, pending: PendingOperator, character: string) -> ScanState:
    candidate := pending.text + character
    if isOperatorPrefix(candidate):
        return state... {
            scanner: consumeCharacter(state.scanner, character)
            pendingOperator: pending... { text: candidate }
        }
    flushed := flushOperator(state, pending)
    return stepCode(flushed, character)

// A flushed operator is a complete token, except a bare `:`: that one becomes the
// colon whose block/declaration kind is decided later, so no token is emitted here.
fn flushOperator(state: ScanState, pending: PendingOperator) -> ScanState:
    cleared := state... { pendingOperator: none }
    if pending.text == ":":
        span := <start: pending.start, end: pending.start>
        return cleared... { scanner: noteColon(cleared.scanner, span) }
    return match operatorKind(pending.text):
        | none => unsupportedCharacter(cleared, pending.text, pending.start)
        | token => emitWithLayout(cleared, token, pending.text, 0, <start: pending.start, end: pending.start>)

fn startOperator(state: ScanState, character: string, position: ScanPosition) -> ScanState:
    return state... {
        scanner: consumeCharacter(state.scanner, character)
        pendingOperator: <text: character, start: positionFor(state, position)>
    }

// `/` followed by `/` or `*` opens a comment; any other character makes the slash
// a division operator at its own position, and that character is then handled by
// the code path normally.
fn resolveSlash(state: ScanState, slash: Position, character: string) -> ScanState:
    cleared := state... { pendingSlash: none }
    if character == "/":
        advanced := consumeCharacter(consumeCharacter(cleared.scanner, "/"), "/")
        return cleared... { scanner: advanced, mode: LexicalMode::LineComment }
    if character == "*":
        advanced := consumeCharacter(consumeCharacter(cleared.scanner, "/"), "*")
        return cleared... { scanner: advanced, mode: LexicalMode::BlockComment }
    if character == "=":
        advanced := consumeCharacter(consumeCharacter(cleared.scanner, "/"), "=")
        span := <start: slash, end: slash>
        return emitWithLayout(cleared... { scanner: advanced }, TokenKind::SlashEq, "/=", 0, span)
    // The slash is a token of its own here, so it must be consumed before the character that
    // follows is handed to the code path: otherwise the next token starts at the slash's
    // column and every later position is off by one.
    advanced := cleared... { scanner: consumeCharacter(cleared.scanner, "/") }
    emitted := emitWithLayout(advanced, TokenKind::Slash, "/", 0, <start: slash, end: slash>)
    return stepCodeCharacter(emitted, character)

// A deferred character from the number scanner is never continued here: it was
// rejected as part of the literal, so it starts a new token at its saved position.
fn resolveCodeDeferred(state: ScanState, pending: PendingCharacter, character: string) -> ScanState:
    cleared := state... {
        scanner: state.scanner... { pendingCharacter: none }
    }
    resumed := stepAtPosition(cleared, pending)
    return stepScan(resumed, character)

fn stepAtPosition(state: ScanState, pending: PendingCharacter) -> ScanState:
    return if isIdentifierStart(pending.character) => startIdentifierAt(state, pending)
           else => stepCodeCharacterWithPosition(state, pending.character, pending.position)

fn startIdentifierAt(state: ScanState, pending: PendingCharacter) -> ScanState:
    return startIdentifier(state, positionFor(state, pending.position), pending.character)

fn stepCodeCharacter(state: ScanState, character: string) -> ScanState:
    return stepCodeCharacterWithPosition(state, character, state.scanner.position)

fn stepCodeCharacterWithPosition(state: ScanState, character: string, position: ScanPosition) -> ScanState:
    match character:
        | " " | "\t" | "\r" =>
            return consumeBlank(state, character)
        | "\n" =>
            return stepNewline(state, character)
        | "/" =>
            return deferSlash(state, position)
        | "\"" =>
            return state... {
                scanner: consumeCharacter(state.scanner, "\"")
                pendingQuote: positionFor(state, position)
                mode: LexicalMode::String
            }
        | _ =>
            if startsOperator(character):
                return startOperator(state, character, position)
            return stepCodeWordOrNumber(state, character, position)

fn stepCodeWordOrNumber(state: ScanState, character: string, position: ScanPosition) -> ScanState:
    if isIdentifierStart(character):
        return startIdentifier(state, positionFor(state, position), character)
    if isDecimalDigitCharacter(character):
        return startNumber(state, positionFor(state, position), character)
    return unsupportedCharacter(state, character, positionFor(state, position))

// Blank text never changes a token stream by itself, but it can settle a pending
// colon: a line break there means the colon opened a region.
fn consumeBlank(state: ScanState, character: string) -> ScanState:
    noted := noteBlankAfterColon(state.scanner, character)
    return state... { scanner: consumeCharacter(noted, character) }

fn stepNewline(state: ScanState, character: string) -> ScanState:
    resolved := resolveColonAtLineEnd(state.scanner)
    return state... {
        scanner: consumeCharacter(resolved.state, character)
        tokens: [...state.tokens, ...resolved.tokens]
        tokensOnLine: 0
        pendingLineBreak: true
    }

// `/` may open a comment. The slash is deferred, not consumed, so `//`, `/*` and a
// division operator are all decided by the next character without any rewind.
fn deferSlash(state: ScanState, position: ScanPosition) -> ScanState:
    return state... { pendingSlash: positionFor(state, position) }

fn positionFor(state: &ScanState, position: ScanPosition) -> Position:
    return <file: state.fileId, line: position.line, column: position.column>

fn unsupportedCharacter(state: ScanState, character: string, position: Position) -> ScanState:
    span := <start: position, end: position>
    return state... {
        scanner: consumeCharacter(state.scanner, character)
        errors: [...state.errors, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::LLexical, "unexpected character '" + character + "'", span)]
    }


// ── Dispatch ──
//
// One character, one step. The mode decides who handles it; a mode that ends
// hands its terminator back to `stepCode` instead of consuming it twice.

@[!pub]
fn stepScan(state: ScanState, character: string) -> ScanState:
    return match state.mode:
        | LexicalMode::Code => stepCode(state, character)
        | LexicalMode::Identifier => stepIdentifier(state, character)
        | LexicalMode::Number => stepNumber(state, character)
        | LexicalMode::String => stepString(state, character)
        | LexicalMode::Hole => stepHole(state, character)
        | LexicalMode::LineComment => stepLineComment(state, character)
        | LexicalMode::BlockComment => stepBlockComment(state, character)

fn stepIdentifier(state: ScanState, character: string) -> ScanState:
    if isIdentifierContinue(character):
        return extendIdentifier(state, character)
    if character == "\"" && state.identifierText == "r":
        return startRawString(state, character)
    return stepCode(finishIdentifier(state, state.dialect), character)

// A line comment ends before the newline; the newline itself still belongs to the
// layout pass, so it is handed to the code path.
fn stepLineComment(state: ScanState, character: string) -> ScanState:
    if character == "\n":
        return stepNewline(state... { mode: LexicalMode::Code }, character)
    return state... { scanner: consumeCharacter(state.scanner, character) }

// A block comment ends at `*/`, so a `*` is remembered until the next character.
// A block comment is whitespace, but a line break inside it is still a line break: layout
// anchors on source lines, not on tokens. Without this, code after a multi-line comment is
// treated as continuing the line before it, and a colon before the comment never learns that
// its line ended.
fn stepBlockComment(state: ScanState, character: string) -> ScanState:
    if character == "\n":
        resolved := resolveColonAtLineEnd(state.scanner)
        return state... {
            scanner: consumeCharacter(resolved.state, character)
            tokens: [...state.tokens, ...resolved.tokens]
            tokensOnLine: 0
            pendingLineBreak: true
            blockCommentStar: false
        }
    consumed := state... { scanner: consumeCharacter(state.scanner, character) }
    if state.blockCommentStar && character == "/":
        return consumed... { mode: LexicalMode::Code, blockCommentStar: false }
    return consumed... { blockCommentStar: character == "*" }


// ── Layout hook ──
//
// A line break is decided at the first token of the next line, because the anchor
// is that token's column. The scanner therefore records "a line break happened"
// and settles it here, before emitting the token that starts the line.

fn applyLineBreak(state: ScanState, start: Position) -> ScanState:
    return match state.pendingLineBreak:
        | false => state... { pendingLineBreak: false }
        | true => breakLine(state, start)

// A layout failure is not fatal: the tokens the break produced are kept, the failure is
// recorded, and scanning continues with the returned state.
fn breakLine(state: ScanState, start: Position) -> ScanState:
    broken := layoutBreak(state.layout, start)
    catch:
        | failure => return failedLineBreak(state, failure)
    return state... {
        layout: broken.state
        tokens: [...state.tokens, ...broken.tokens]
        tokensOnLine: 0
        pendingLineBreak: false
    }

fn failedLineBreak(state: ScanState, failure: LayoutFailure) -> ScanState:
    return state... {
        layout: failure.state
        tokens: [...state.tokens, ...failure.tokens]
        tokensOnLine: 0
        pendingLineBreak: false
        errors: [...state.errors, failure.error]
    }

// Emit a token after settling what must be emitted before it.
//
// Order matters here. A pending colon belongs to the previous line, so it is
// emitted first, with its own span. Then a pending line break emits NEWLINE and
// INDENT/DEDENT at the new line's anchor. Only then does the token itself appear.
fn emitWithLayout(state: ScanState, kind: TokenKind, lexeme: string, intValue: int, span: Span) -> ScanState:
    colon := resolveColonBeforeToken(state.scanner)
    withColon := state... {
        scanner: colon.state
        tokens: [...state.tokens, ...colon.tokens]
    }
    prepared := applyLineBreak(withColon, span.start)
    emitted := emitToken(prepared.tokens, kind, lexeme, intValue, span)
    return prepared... { tokens: emitted, tokensOnLine: prepared.tokensOnLine + 1 }

// End of input: settle the pending colon, then close every open layout level. This
// is the only place that must handle a half-open state at EOF.
@[!pub]
fn endOfFile(state: ScanState) -> ScanState:
    colonTokens := resolveColonAtEnd(state.scanner)
    endPosition := currentPosition(state)
    finished := finishLayout(state.layout, endPosition, state.tokensOnLine > 0)
    eofToken := layoutToken(TokenKind::Eof, endPosition)
    return state... {
        scanner: state.scanner... { pendingColon: none, pendingCharacter: none }
        layout: finished.state
        tokens: [...[...[...state.tokens, ...colonTokens], ...finished.tokens], eofToken]
        tokensOnLine: 0
        pendingLineBreak: false
    }


// An interpolation hole being captured. Holes are not tokenized here: the lexer
// only extracts the hole's source text and reports whether it closed. Re-lexing the
// text is a separate, independent run — that is what lets holes be processed in
// parallel and keeps layout inside a hole out of the outer string.
type HoleCapture = <
    start: Position
    text: string
    depth: int
    mode: HoleMode
    previous: string
>

enum HoleMode:
    | Code
    | Quoted(<terminator: string, escaped: bool>)
    | LineComment
    | BlockComment(<sawStar: bool>)

// ── Strings ──
//
// Three forms share one mode: `"..."`, `r"..."` and `"""..."""`. The opening quote
// is consumed by the code path, which records `pendingQuote`; the character after
// it decides between a single-line and a triple-quoted string, so the form is
// settled without re-reading anything.
//
// Interpolation is not ported yet: a `${` inside a string is reported instead of
// being treated as text.

fn startRawString(state: ScanState, character: string) -> ScanState:
    opened := state... {
        scanner: consumeCharacter(state.scanner, character)
        pendingQuote: none
        mode: LexicalMode::String
        identifierStart: none
        identifierText: ""
        stringStart: positionFor(state, state.scanner.position)
        stringText: ""
        stringEscaped: false
        stringTriple: false
        stringRaw: true
        stringQuoteRun: 0
    }
    return opened

@[!pub]
fn stepString(state: ScanState, character: string) -> ScanState:
    return match state.pendingDollar:
        | none => match state.pendingQuote :
            | none => stringAtCharacter(state, character)
            | quote => settleQuote(state, quote, character)
        | dollar => settleDollar(state, dollar, character)

// `${` opens a hole; a lone `$` is ordinary text. The dollar is consumed only when
// it turns out not to open a hole, so its position stays exact either way.
fn settleDollar(state: ScanState, dollar: Position, character: string) -> ScanState:
    if character == "{":
        return enterHole(state, dollar)
    appended := state... {
        pendingDollar: none
        scanner: consumeCharacter(state.scanner, "$")
        stringText: state.stringText + "$"
        stringQuoteRun: 0
    }
    return stringAtCharacter(appended, character)

fn settleQuote(state: ScanState, quote: Position, character: string) -> ScanState:
    opened := state... {
        pendingQuote: none
        stringStart: quote
        stringText: ""
        stringEscaped: false
        stringQuoteRun: 0
    }
    return stringAtCharacter(opened, character)

fn stringAtCharacter(state: ScanState, character: string) -> ScanState:
    if state.stringRaw == false && state.stringEscaped:
        decoded := match character:
            | "n" => "\n"
            | "t" => "\t"
            | "r" => "\r"
            | "\"" => "\""
            | "\\" => "\\"
            | "$" => "$"
            | _ => character
        consumed := state... {
            scanner: consumeCharacter(state.scanner, character)
            stringText: state.stringText + decoded
            stringEscaped: false
            stringQuoteRun: 0
        }
        return consumed
    if state.stringRaw == false && character == "\\":
        return state... {
            scanner: consumeCharacter(state.scanner, character)
            stringEscaped: true
            stringQuoteRun: 0
        }
    if character == "\"" && state.stringRaw == false && state.stringTriple == false:
        consumed := state... { scanner: consumeCharacter(state.scanner, character) }
        start := match state.stringStart:
            | none => currentPosition(state)
            | found => found
        span := <start: start, end: currentPosition(consumed)>
        finalised := consumed... {
            mode: LexicalMode::Code
            stringStart: none
            stringText: ""
            stringEscaped: false
            stringQuoteRun: 0
        }
        return emitWithLayout(finalised, TokenKind::String, state.stringText, 0, span)
    consumed := state... {
        scanner: consumeCharacter(state.scanner, character)
        stringText: state.stringText + character
        stringQuoteRun: 0
    }
    return consumed

fn unterminatedString(state: ScanState) -> ScanState:
    start := match state.stringStart:
        | none => currentPosition(state)
        | found => found
    span := <start: start, end: currentPosition(state)>
    return state... {
        mode: LexicalMode::Code
        stringStart: none
        stringText: ""
        stringEscaped: false
        stringQuoteRun: 0
        errors: [...state.errors, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::LLexical, "unterminated string", span)]
    }

// The literal text before a hole becomes one STRING part; the hole itself becomes
// one INTERP part whose lexeme is the hole's source text.
fn enterHole(state: ScanState, dollar: Position) -> ScanState:
    opened := state... {
        pendingDollar: none
        stringText: ""
        mode: LexicalMode::Hole
        stringStart: none
    }
    // The literal text before the hole is one STRING part. `opened` has already cleared the
    // accumulator, so the text is taken from the incoming state.
    finalised := match state.stringStart:
        | none => opened
        | start => if state.stringText == "" => opened else => emitWithLayout(opened, TokenKind::String, state.stringText, 0, <start: start, end: dollar>)
    return finalised... {
        scanner: consumeCharacter(consumeCharacter(finalised.scanner, "$"), "{")
        stringRaw: false
        stringTriple: false
        stringEscaped: false
        stringQuoteRun: 0
        hole: <start: dollar, text: "", depth: 1, mode: HoleMode::Code, previous: "">
    }

@[!pub]
fn stepHole(state: ScanState, character: string) -> ScanState:
    return match state.hole:
        | none => state
        | hole => holeAtCharacter(state, hole, character)

fn holeAtCharacter(state: ScanState, hole: HoleCapture, character: string) -> ScanState:
    return match hole.mode:
        | HoleMode::Code => holeCode(state, hole, character)
        | HoleMode::Quoted(terminator, escaped) => holeQuoted(state, hole, terminator, escaped, character)
        | HoleMode::LineComment => holeLineComment(state, hole, character)
        | HoleMode::BlockComment(sawStar) => holeBlockComment(state, hole, sawStar, character)

fn consumeIntoHole(state: ScanState, hole: HoleCapture, character: string) -> ScanState:
    return state... {
        scanner: consumeCharacter(state.scanner, character)
        hole: hole... { text: hole.text + character, previous: character }
    }

// Code inside a hole: braces count, and a `}` at depth one closes the hole without
// becoming part of its text.
fn holeCode(state: ScanState, hole: HoleCapture, character: string) -> ScanState:
    if character == "}":
        if hole.depth <= 1:
            return closeHole(state, hole)
        consumed := consumeIntoHole(state, hole, character)
        return consumed... { hole: consumed.hole... { depth: hole.depth - 1 } }
    consumed := consumeIntoHole(state, hole, character)
    if character == "{":
        return consumed... { hole: consumed.hole... { depth: hole.depth + 1 } }
    if character == "/" && hole.previous == "/":
        return consumed... { hole: consumed.hole... { mode: HoleMode::LineComment } }
    if character == "*" && hole.previous == "/":
        return consumed... { hole: consumed.hole... { mode: HoleMode::BlockComment(<sawStar: false>) } }
    if character == "\"":
        return consumed... { hole: consumed.hole... { mode: HoleMode::Quoted(<terminator: "\"", escaped: false>) } }
    if character == "'":
        return consumed... { hole: consumed.hole... { mode: HoleMode::Quoted(<terminator: "'", escaped: false>) } }
    return consumed

fn holeQuoted(state: ScanState, hole: HoleCapture, terminator: string, escaped: bool, character: string) -> ScanState:
    consumed := consumeIntoHole(state, hole, character)
    if escaped:
        return consumed... { hole: consumed.hole... { mode: HoleMode::Quoted(<terminator: terminator, escaped: false>) } }
    if character == "\\":
        return consumed... { hole: consumed.hole... { mode: HoleMode::Quoted(<terminator: terminator, escaped: true>) } }
    if character == terminator:
        return consumed... { hole: consumed.hole... { mode: HoleMode::Code } }
    return consumed

fn holeLineComment(state: ScanState, hole: HoleCapture, character: string) -> ScanState:
    consumed := consumeIntoHole(state, hole, character)
    if character == "\n":
        return consumed... { hole: consumed.hole... { mode: HoleMode::Code } }
    return consumed

fn holeBlockComment(state: ScanState, hole: HoleCapture, sawStar: bool, character: string) -> ScanState:
    consumed := consumeIntoHole(state, hole, character)
    if sawStar && character == "/":
        return consumed... { hole: consumed.hole... { mode: HoleMode::Code } }
    return consumed... { hole: consumed.hole... { mode: HoleMode::BlockComment(<sawStar: character == "*">) } }

// The hole closed: its text becomes an INTERP part and the string continues. The
// part is emitted through the layout hook, so part order matches source order.
fn closeHole(state: ScanState, hole: HoleCapture) -> ScanState:
    consumed := state... {
        scanner: consumeCharacter(state.scanner, "}")
        hole: none
    }
    span := <start: hole.start, end: currentPosition(consumed)>
    emitted := emitWithLayout(consumed, TokenKind::Interp, hole.text, 4, span)
    return emitted... {
        mode: LexicalMode::String
        stringStart: currentPosition(emitted)
        stringText: ""
    }

// ── Identifiers ──

@[!pub]
fn startIdentifier(state: ScanState, position: Position, character: string) -> ScanState:
    return state... {
        scanner: consumeCharacter(state.scanner, character)
        mode: LexicalMode::Identifier
        identifierStart: position
        identifierText: character
    }

@[!pub]
fn extendIdentifier(state: ScanState, character: string) -> ScanState:
    return state... {
        scanner: consumeCharacter(state.scanner, character)
        identifierText: state.identifierText + character
    }

@[!pub]
fn finishIdentifier(state: ScanState, dialect: Dialect) -> ScanState:
    return match state.identifierStart:
        | none => state
        | start => completedIdentifier(state, start, dialect)

fn completedIdentifier(state: ScanState, start: Position, dialect: Dialect) -> ScanState:
    text := state.identifierText
    kind := match keywordKind(text, dialect):
        | none => literalOrIdentifier(text)
        | keyword => keyword
    lexed := state... {
        mode: LexicalMode::Code
        identifierStart: none
        identifierText: ""
    }
    return emitWithLayout(lexed, kind, text, 0, <start: start, end: currentPosition(state)>)

// A non-keyword identifier-shaped lexeme is either a literal (`true`, `false`, `none`)
// or an ordinary identifier. The two tables are asked in that order because a literal
// never becomes a keyword: §1.3.1 and §1.3.4 are disjoint sets.
fn literalOrIdentifier(text: string) -> TokenKind:
    return match literalKind(text):
        | none => TokenKind::Ident
        | literal => literal

// ── Numbers ──
//
// `1.5` and `1..10` share their first two characters; `1e3` and `1efoo` too. The
// `.` and the `e` are deferred, and the next character settles them. If it does
// not continue the literal, the deferred character goes back to the code path with
// its original position.

@[!pub]
fn startNumber(state: ScanState, position: Position, character: string) -> ScanState:
    return state... {
        scanner: consumeCharacter(state.scanner, character)
        mode: LexicalMode::Number
        identifierStart: none
        identifierText: ""
        number: <start: position, text: character, phase: NumberPhase::IntegerDigits>
    }

@[!pub]
fn stepNumber(state: ScanState, character: string) -> ScanState:
    return match state.number:
        | none => state
        | scan => match state.scanner.pendingCharacter :
            | none => numberAtCharacter(state, scan, character)
            | pending => numberDecidesDeferred(state, scan, pending, character)

fn numberAtCharacter(state: ScanState, scan: NumberScan, character: string) -> ScanState:
    return match scan.phase:
        | NumberPhase::IntegerDigits if isDecimalDigitCharacter(character) || character == "_" =>
            appendNumberText(state, scan, character, NumberPhase::IntegerDigits)
        | NumberPhase::IntegerDigits if character == "." =>
            deferNumberDecision(state, scan, NumberPhase::SawDot, character)
        | NumberPhase::IntegerDigits if character == "e" || character == "E" =>
            deferNumberDecision(state, scan, NumberPhase::SawExponent, character)
        | NumberPhase::FractionDigits if isDecimalDigitCharacter(character) || character == "_" =>
            appendNumberText(state, scan, character, NumberPhase::FractionDigits)
        | NumberPhase::FractionDigits if character == "e" || character == "E" =>
            deferNumberDecision(state, scan, NumberPhase::SawExponent, character)
        | NumberPhase::ExponentDigits if isDecimalDigitCharacter(character) || character == "_" =>
            appendNumberText(state, scan, character, NumberPhase::ExponentDigits)
        | _ => finishNumberThenCode(state, scan, character)

fn numberDecidesDeferred(state: ScanState, scan: NumberScan, pending: PendingCharacter, character: string) -> ScanState:
    return match scan.phase:
        | NumberPhase::SawDot if isDecimalDigitCharacter(character) =>
            appendAfterDeferred(state, scan, ".", character, NumberPhase::FractionDigits)
        | NumberPhase::SawExponent if isDecimalDigitCharacter(character) =>
            appendAfterDeferred(state, scan, "e", character, NumberPhase::ExponentDigits)
        | NumberPhase::SawExponent if character == "+" || character == "-" =>
            beginExponentSign(state, scan, character)
        | NumberPhase::ExponentSign if isDecimalDigitCharacter(character) =>
            appendNumberText(state, scan, character, NumberPhase::ExponentDigits)
        | NumberPhase::ExponentSign =>
            numberErrorThenCode(state, scan, LexError::InvalidDecimalLiteral, character)
        | NumberPhase::SawDot =>
            deferToCode(finishNumber(state, scan), pending, character)
        | NumberPhase::SawExponent =>
            deferToCode(finishNumber(state, scan), pending, character)
        | _ => finishNumber(state, scan)

// The exponent sign is a commitment: after `e+` a digit must follow, so this does
// not fall back to re-reading the characters as separate tokens.
fn beginExponentSign(state: ScanState, scan: NumberScan, character: string) -> ScanState:
    afterExponent := consumeCharacter(consumeDeferred(state.scanner), character)
    extended := scan... { text: scan.text + "e" + character, phase: NumberPhase::ExponentSign }
    return state... { scanner: afterExponent, mode: LexicalMode::Number, number: extended }

// The deferred character is part of the literal after all: consume it, append the
// punctuation and the current character together, and continue.
fn appendAfterDeferred(state: ScanState, scan: NumberScan, punctuation: string, character: string, phase: NumberPhase) -> ScanState:
    afterPunctuation := consumeCharacter(consumeDeferred(state.scanner), character)
    extended := scan... { text: scan.text + punctuation + character, phase: phase }
    return state... { scanner: afterPunctuation, mode: LexicalMode::Number, number: extended }

fn appendNumberText(state: ScanState, scan: NumberScan, text: string, phase: NumberPhase) -> ScanState:
    extended := scan... { text: scan.text + text, phase: phase }
    return state... { scanner: consumeCharacter(state.scanner, text), mode: LexicalMode::Number, number: extended }

// Record the deferred character for the code path, keeping its original position.
fn deferNumberDecision(state: ScanState, scan: NumberScan, phase: NumberPhase, character: string) -> ScanState:
    return state... {
        scanner: deferCharacter(state.scanner, character)
        number: scan... { phase: phase }
    }

// The literal ended because of a character that is not part of it. That character has not
// been consumed and must not be dropped: finishing the number first, then handing the
// character to the code path, keeps both the token order and the position accounting.
fn finishNumberThenCode(state: ScanState, scan: NumberScan, character: string) -> ScanState:
    return stepCodeCharacter(finishNumber(state, scan), character)

// The literal is malformed but the character after it still starts a new token.
fn numberErrorThenCode(state: ScanState, scan: NumberScan, error: LexError, character: string) -> ScanState:
    return stepCodeCharacter(numberError(state, scan, error), character)

// The literal ended; the deferred character is not part of it. Finish the number,
// then hand the deferred character back to the code path un-consumed.
fn deferToCode(finished: ScanState, pending: PendingCharacter, character: string) -> ScanState:
    queued := finished... {
        scanner: finished.scanner... { pendingCharacter: pending }
        mode: LexicalMode::Code
        number: none
    }
    // Both the rejected dot and the character that stopped the number must be
    // handed to the code path. Dropping the current character turned `0..3`
    // into `0.3` plus a stray dot and broke the contiguous range spelling.
    return resolveCodeDeferred(queued, pending, character)

fn numericTokenKind(text: string) -> TokenKind:
    for character in text:
        if character == "." || character == "e" || character == "E":
            return TokenKind::Dex
    return TokenKind::Int

// Validate the literal now so a malformed one is a lexical error, as §1.4
// requires, while the value itself stays text for the encoding layer.
fn validateNumberText(text: string, kind: TokenKind) -> LexError?:
    return match kind:
        | TokenKind::Int => validateIntegerText(text)
        | TokenKind::Dex => validateDecimalText(text)
        | _ => none

fn validateIntegerText(text: string) -> LexError?:
    parseIntegerLiteral(text)
    catch:
        | error => return error
    return none

fn validateDecimalText(text: string) -> LexError?:
    parseDecimalLiteral(text)
    catch:
        | error => return error
    return none

fn finishNumber(state: ScanState, scan: NumberScan) -> ScanState:
    kind := numericTokenKind(scan.text)
    span := <start: scan.start, end: currentPosition(state)>
    lexed := state... {
        mode: LexicalMode::Code
        number: none
        errors: appendScanDiagnostic(state.errors, validateNumberText(scan.text, kind), span)
    }
    return emitWithLayout(lexed, kind, scan.text, 0, span)

fn numberError(state: ScanState, scan: NumberScan, error: LexError) -> ScanState:
    span := <start: scan.start, end: currentPosition(state)>
    return state... {
        mode: LexicalMode::Code
        number: none
        errors: [...state.errors, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::LLexical, lexicalMessage(error), span)]
    }

// One message per lexical failure. The scanner does not format diagnostics; it only
// says which failure it found, and the message table keeps the wording in one place.
fn lexicalMessage(error: LexError) -> string:
    return match error:
        | LexError::InvalidIntegerLiteral => "invalid integer literal"
        | LexError::IntegerLiteralRequiresDigits => "integer literal requires digits"
        | LexError::InvalidDecimalLiteral => "invalid decimal literal"
        | LexError::UnterminatedString => "unterminated string"
        | LexError::UnsupportedCharacter => "unexpected character"

fn appendScanDiagnostic(errors: [Diagnostic], error: LexError?, span: Span) -> [Diagnostic]:
    return match error:
        | none => errors
        | found => [...errors, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::LLexical, lexicalMessage(found), span)]

// ── Entry point ──

// Scan a file's decoded text. The caller owns the text; one ScanState belongs to
// one file and one dialect, so two files cannot pollute each other.
@[!pub]
fn scanText(text: string, fileId: int, origin: ScanPosition, layout: LayoutState, dialect: Dialect, layoutBypass: bool) -> ScanState:
    initial := newScanState(fileId, layout, dialect)... {
        scanner: newScannerState(origin.line, origin.column)... { position: origin }
        layoutBypass: layoutBypass
    }
    scanned: ScanState, mut = initial
    for character in text:
        scanned = stepScan(scanned, character)
    return settleAtEnd(scanned)

// EOF settlement, in the order the open states must be closed:
//
//   1. a deferred slash is a division operator, because no comment can start now;
//   2. a deferred character has no successor left to decide it, so it stands alone;
//   3. an open literal or identifier ends at EOF exactly as it would before a
//      separator;
//   4. a pending colon becomes COLON_BLOCK and open levels get their DEDENTs.
fn settleAtEnd(state: ScanState) -> ScanState:
    noOperator := flushPendingOperator(state)
    noSlash := flushSlash(noOperator)
    noCharacter := flushCharacter(noSlash)
    noLiteral := flushLiteral(noCharacter)
    // The hole is settled before the string: an open hole puts the scanner back into String
    // mode, and the string flush must see that state to report the unterminated literal.
    noHole := flushHole(noLiteral)
    noString := flushString(noHole)
    return endOfFile(noString)

// An open hole at EOF is an unclosed interpolation: emit the INTERP part with the
// closed flag clear so the parser reports it with the hole's own span.
fn flushHole(state: ScanState) -> ScanState:
    return match state.hole:
        | none => state
        | hole =>
            span := <start: hole.start, end: currentPosition(state)>
            emitted := emitToken(state.tokens, TokenKind::Interp, hole.text, 0, span)
            return state... {
                hole: none
                mode: LexicalMode::String
                tokens: emitted
                tokensOnLine: state.tokensOnLine + 1
                errors: [...state.errors, diagnosticOf(DiagnosticSeverity::Error, ErrorCode::LLexical, "unterminated string interpolation", span)]
            }

// An open string at EOF is unterminated, whether its form was settled or not.
fn flushString(state: ScanState) -> ScanState:
    return match state.mode:
        | LexicalMode::String => unterminatedString(state)
        | _ => state

fn flushPendingOperator(state: ScanState) -> ScanState:
    return match state.pendingOperator:
        | none => state
        | pending => flushOperator(state, pending)

fn flushSlash(state: ScanState) -> ScanState:
    return match state.pendingSlash:
        | none => state
        | slash =>
            emitted := emitPointToken(state.tokens, TokenKind::Slash, "/", slash)
            return state... { pendingSlash: none, tokens: emitted, tokensOnLine: state.tokensOnLine + 1 }

fn flushCharacter(state: ScanState) -> ScanState:
    return match state.scanner.pendingCharacter:
        | none => state
        | pending =>
            cleared := state... { scanner: state.scanner... { pendingCharacter: none } }
            return stepAtPosition(cleared, pending)

fn flushLiteral(state: ScanState) -> ScanState:
    return match state.number:
        | none => flushIdentifier(state)
        | scan => finishNumber(state, scan)

fn flushIdentifier(state: ScanState) -> ScanState:
    return finishIdentifier(state, state.dialect)
