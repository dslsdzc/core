// === cli_io.cr ===
// File, diagnostic, and side-file output shared by the CLI commands.

import @std io

// Write one unit to a file. False when a record in the unit cannot be represented, in which case the file must not be used.
fn writeUnitFile(path: string, unit: &CcrUnit):
    writer: CcrWriter, mut = newCcrWriter()
    ccrWriteFile(&mut writer, unit)
    content := ccrFinish(&writer)
    writeUnitBytesFile(path, content)

fn writeUnitBytesFile(path: string, content: string):
    output: FileOutput, mut = newFileOutput(path)
    output.writeBytes(content)
    output.finish()

fn writeAttestationFile(path: string, text: string):
    output: FileOutput, mut = newFileOutput(path)
    output.writeBytes(text)
    output.finish()

// Read a whole file through the workspace's single storage path.
@[!pub]
fn readSourceFile(path: string) -> string:
    return read_file_result(path)

fn concatTextRange(parts: [string], start: int, end: int) -> string:
    if start >= end:
        return ""
    if end - start == 1:
        return parts[start]
    middle := (start + end) / 2
    return concatTextRange(parts, start, middle) + concatTextRange(parts, middle, end)

fn renderedDiagnostics(source: &SourceManager, diagnostics: [Diagnostic]) -> string:
    parts: [string], mut = []
    for diagnostic in diagnostics:
        parts = [...parts, renderDiagnostic(source, diagnostic)]
    return concatTextRange(parts, 0, sequenceCount(parts))

fn reportDiagnostics(build: &ProjectBuild):
    for diagnostic in build.diagnostics:
        writeErr(renderDiagnostic(&build.source, diagnostic))

// Check reports and caches the same rendered diagnostics. Render each diagnostic
// once instead of once for stderr, once for the content digest, and once for the
// cache body: diagnostic rendering rebuilds source snippets and is the final
// phase's dominant allocation source.
fn reportDiagnosticsAndCollect(build: &ProjectBuild) -> [string]:
    rendered: [string], mut = []
    for diagnostic in build.diagnostics:
        text := renderDiagnostic(&build.source, diagnostic)
        writeErr(text)
        rendered = [...rendered, text]
    return rendered

fn diagnosticsAreFatal(diagnostics: [Diagnostic], fatalWarnings: bool) -> bool:
    for diagnostic in diagnostics:
        match diagnostic.severity:
            | DiagnosticSeverity::Error => return true
            | DiagnosticSeverity::Warning => if fatalWarnings:
                return true
            | DiagnosticSeverity::Note => next
    return false

fn reportReadFailure(path: string) -> ExitStatus:
    writeErr("cannot read '" + path + "'\n")
    return ExitStatus::Failure

fn writeOut(text: string):
    printStr(text)

fn writeErr(text: string):
    printErrStr(text)
