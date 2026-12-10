// === toml/toml_parse.cr ===
// The entry point: text in, a document out.
//
// Everything below this file operates on a cursor, which is what makes the intermediate stages testable and what keeps
// position arithmetic out of them. A caller that just has a string wants one function, and this is it: the document
// layer already stops at the end of its input, so the only remaining duty is to hand it a cursor at the beginning.
//
// The returned `next` is the end of the document. It is returned rather than dropped so that a caller embedding TOML in
// a larger input can continue from where the document stopped; a configuration file uses the whole text and ignores it.

import toml_document
import toml_error
import toml_scan
import toml_value

// Parse a whole document.
@[!pub]
fn parseToml(text: string) -> <entries: [TomlEntry], next: TomlCursor>:
    return tomlDocument(newTomlCursor(), text)

// Parse a whole document and return only its root table. The form a configuration loader wants.
@[!pub]
fn parseTomlEntries(text: string) -> [TomlEntry]:
    parsed := parseToml(text)
    return parsed.entries
