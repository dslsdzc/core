// === lexeme.cr ===
// String value construction: escape decoding.
//
// The scanner keeps a string literal's source text as written, because the token
// stream should preserve what the source says. Turning `\n` into a newline belongs
// to the stage that builds the string *value*; doing it in the scanner would give
// diagnostics a lexeme that no longer matches the source.
//
// Work is done on characters, not bytes: a lexeme is a character sequence, and
// nothing here asks how the source was encoded.

// Decode one simple escape sequence; the backslash is already consumed. §1.4
// lists \n \t \r \0 \\ \" and \' ; `\${` is handled by the caller. An unknown
// escape keeps the escaped character, so no content is silently dropped.
@[!pub]
fn escapeText(escaped: string) -> string:
    return match escaped:
        | "n" => "\n"
        | "t" => "\t"
        | "r" => "\r"
        | "0" => "\0"
        | "'" => "'"
        | "\\" => "\\"
        | "\"" => "\""
        | _ => escaped
