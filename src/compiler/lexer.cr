// === lexer.cr ===
// Lexer entry point.
//
// The scanner itself lives in scanner.cr (state and transitions), with the
// operator table in operators.cr, decimal literals in lexer_literal.cr, the
// indent stack in layout.cr and escape/hole helpers in lexeme.cr. This module is
// the single entry the pipeline calls.
//
// One call owns one ScanState: there is no token table to fill and no
// process-wide mode, so two files — and two interpolation holes — can be lexed
// independently and in parallel.
//
// `origin` is where the text starts in its file. An interpolation hole passes the
// position just after `${`, so the tokens it produces already carry real source
// positions and no post-hoc offset rewriting is needed.

@[!pub]
fn lexFile(text: string, fileId: int, dialect: Dialect) -> ScanState:
    return lexFragment(text, fileId, <index: 0, line: 1, column: 1>, dialect)

// Lex a fragment that starts at `origin`. Layout tokens are suppressed: a fragment
// is an expression body (an interpolation hole, a `run` snippet, an expression
// rescan), whose owner already established the surrounding layout.
@[!pub]
fn lexFragment(text: string, fileId: int, origin: ScanPosition, dialect: Dialect) -> ScanState:
    return scanText(text, fileId, origin, newLayoutState(), dialect, true)

// Lex a file with layout regions enabled, reusing the caller's indent state. This
// is the form used by the compilation pipeline, where a file's anchors continue the
// enclosing unit.
@[!pub]
fn lexWithLayout(text: string, fileId: int, origin: ScanPosition, layout: LayoutState, dialect: Dialect) -> ScanState:
    return scanText(text, fileId, origin, layout, dialect, false)
