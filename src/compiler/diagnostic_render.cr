// === diagnostic_render.cr ===
// Rust-style diagnostic rendering, independent of the compiler entry point.
import source
//
//   error[P01]: message
//    --> path:line:column
//     |
//   N | source line
//     | ^^^^ label
//
// The gutter width is the width of the largest displayed line number. Tabs are
// expanded to four spaces; Unicode display width is counted per character.
// Multiple labels share one source line and are drawn with `^` (primary) or
// `-` (secondary). Long lines are clipped around the annotations with `...`.

TAB_WIDTH : int = 4
MAX_SNIPPET_LINES : int = 8
MAX_LINE_WIDTH : int = 120

type RenderAnnotation = <
    startLine: int
    startColumn: int
    endLine: int
    endColumn: int
    message: string
    primary: bool
>

fn joinRenderParts(parts: [string], start: int, end: int) -> string:
    if start >= end:
        return ""
    if end - start == 1:
        return parts[start]
    middle := (start + end) / 2
    return joinRenderParts(parts, start, middle) + joinRenderParts(parts, middle, end)

fn diagnosticLineText(manager: &SourceManager, fileId: int, line: int) -> string:
    return sourceLineTextOrEmpty(manager, fileId, line)


fn diagnosticLineTexts(manager: &SourceManager, fileId: int, firstLine: int, lastLine: int) -> [string]:
    lines: [string], mut = []
    if fileId < 0 || fileId >= sequenceCount(manager.files):
        return lines
    total := lastLine - firstLine + 1
    if total <= 0:
        return lines
    for offset in 0..total:
        lines = [...lines, diagnosticLineText(manager, fileId, firstLine + offset)]
    return lines

fn diagnosticPath(source: &SourceManager, file: int) -> string:
    if file < 0 || file >= sequenceCount(source.files):
        return "<unknown>"
    return source.files[file].path

fn renderDiagnostic(source: &SourceManager, diagnostic: Diagnostic) -> string:
    prefix := diagnosticSeverityWord(diagnostic.severity) + "[" + errorCodeText(diagnostic.code) + "]"
    text: string, mut = prefix + ": " + diagnostic.message + "\n"
    if sequenceCount(diagnostic.labels) == 0:
        for note in diagnostic.notes:
            text = text + "  = note: " + note + "\n"
        return text
    primary := diagnostic.labels[0]
    for label in diagnostic.labels:
        if label.role == LabelRole::Primary:
            primary = label
            break
    position := primary.span.start
    finish := primary.span.end
    path := diagnosticPath(source, position.file)
    if sequenceCount(source.files) == 0:
        for note in diagnostic.notes:
            text = text + "  = note: " + note + "\n"
        return text
    annotations: [RenderAnnotation], mut = []
    for label in diagnostic.labels:
        annotations = [...annotations, <startLine: label.span.start.line, startColumn: label.span.start.column, endLine: label.span.end.line, endColumn: label.span.end.column, message: label.message, primary: label.role == LabelRole::Primary>]
    firstLine := position.line
    lastLine := finish.line
    for annotation in annotations:
        if annotation.startLine < firstLine:
            firstLine = annotation.startLine
        if annotation.endLine > lastLine:
            lastLine = annotation.endLine
    if firstLine < 1 || lastLine < firstLine:
        return text
    if lastLine - firstLine + 1 > MAX_SNIPPET_LINES:
        lastLine = firstLine + MAX_SNIPPET_LINES - 1
    width := digitCount(lastLine)
    gutter := spacesOf(width + 1) + "|"
    text = text + spacesOf(width) + "--> " + path + ":" + intStr(position.line) + ":" + intStr(position.column) + "\n"
    text = text + gutter + "\n"
    lineTexts := diagnosticLineTexts(source, position.file, firstLine, lastLine)
    for line in firstLine..=lastLine:
        lineText := ""
        lineOffset := line - firstLine
        if lineOffset >= 0 && lineOffset < sequenceCount(lineTexts):
            lineText = lineTexts[lineOffset]
        expanded := expandTabs(lineText)
        lineWidth := displayWidth(expanded)
        markers := annotationMarkers(expanded, line, annotations)
        hasMarkers := containsCaret(markers)
        clippedText := expanded
        clippedMarkers := markers
        if lineWidth > MAX_LINE_WIDTH:
            clipped := clipLine(expanded, line, annotations)
            clippedText = clipped.text
            clippedMarkers = clipped.markers
        text = text + padLeft(intStr(line), width) + " | " + clippedText + "\n"
        if hasMarkers:
            text = text + gutter + " " + clippedMarkers + "\n"
            for annotation in annotations:
                if annotation.startLine == line && strlen(annotation.message) > 0:
                    text = text + gutter + " " + annotation.message + "\n"
    for note in diagnostic.notes:
        text = text + "  = note: " + note + "\n"
    return text

type ClippedLine = <
    text: string
    markers: string
>

fn renderMarkersInRange(text: string, line: int, annotations: [RenderAnnotation], startColumn: int, endColumn: int) -> string:
    starts: [int], mut = []
    finishes: [int], mut = []
    primaries: [bool], mut = []
    for annotation in annotations:
        if line >= annotation.startLine && line <= annotation.endLine:
            start := if line == annotation.startLine => annotation.startColumn else => 1
            finish := if line == annotation.endLine => annotation.endColumn else => 1000000
            starts = [...starts, displayColumnWidth(text, start - 1)]
            finishes = [...finishes, displayColumnWidth(text, finish)]
            primaries = [...primaries, annotation.primary]
    parts: [string], mut = []
    for column in startColumn..endColumn:
        display := column - 1
        marker: string, mut = " "
        for index in 0..sequenceCount(starts):
            if display >= starts[index] && display < finishes[index]:
                if primaries[index]:
                    marker = "^"
                else if marker == " ":
                    marker = "-"
        parts = [...parts, marker]
    return joinRenderParts(parts, 0, sequenceCount(parts))

fn clipLine(text: string, line: int, annotations: [RenderAnnotation]) -> ClippedLine:
    width := displayWidth(text)
    first := width
    last := 1
    for annotation in annotations:
        if line < annotation.startLine || line > annotation.endLine:
            next
        start := if line == annotation.startLine => annotation.startColumn else => 1
        finish := if line == annotation.endLine => annotation.endColumn else => width
        startWidth := displayColumnWidth(text, start - 1)
        finishWidth := displayColumnWidth(text, finish)
        if startWidth < first:
            first = startWidth
        if finishWidth > last:
            last = finishWidth
    windowStart := first - 40
    if windowStart < 1:
        windowStart = 1
    windowEnd := windowStart + MAX_LINE_WIDTH
    if windowEnd > width:
        windowEnd = width
    prefix := ""
    if windowStart > 1:
        prefix = "..."
    suffix := ""
    if windowEnd < width:
        suffix = "..."
    clipped := prefix + sliceByDisplay(text, windowStart - 1, windowEnd) + suffix
    markers := spacesOf(displayWidth(prefix)) + renderMarkersInRange(text, line, annotations, windowStart, windowEnd)
    return <text: clipped, markers: markers>

fn annotationMarkers(text: string, line: int, annotations: [RenderAnnotation]) -> string:
    return renderMarkersInRange(text, line, annotations, 1, displayWidth(text) + 1)

fn markerAt(text: string, line: int, column: int, annotations: [RenderAnnotation]) -> string:
    secondary: int, mut = 0
    for annotation in annotations:
        if line < annotation.startLine || line > annotation.endLine:
            next
        start := if line == annotation.startLine => annotation.startColumn else => 1
        finish := if line == annotation.endLine => annotation.endColumn else => 1000000
        startWidth := displayColumnWidth(text, start - 1)
        finishWidth := displayColumnWidth(text, finish)
        display := column - 1
        if display >= startWidth && display < finishWidth:
            if annotation.primary:
                return "^"
            secondary = 1
    if secondary == 1:
        return "-"
    return " "

fn containsCaret(markers: string) -> bool:
    for character in markers:
        if character == "^" || character == "-":
            return true
    return false

fn digitCount(value: int) -> int:
    if value <= 0:
        return 1
    count: int, mut = 0
    current := value
    while current > 0:
        count += 1
        current = current / 10
    return count

fn spacesOf(count: int) -> string:
    if count <= 0:
        return ""
    if count == 1:
        return " "
    half := spacesOf(count / 2)
    result := half + half
    if count % 2 == 1:
        result = result + " "
    return result

fn padLeft(text: string, width: int) -> string:
    return spacesOf(width - strlen(text)) + text

fn expandTabs(text: string) -> string:
    parts: [string], mut = []
    column: int, mut = 0
    for character in text:
        if character == "\t":
            count := TAB_WIDTH - column % TAB_WIDTH
            parts = [...parts, spacesOf(count)]
            column += count
        else:
            parts = [...parts, character]
            column += displayWidth(character)
    return joinRenderParts(parts, 0, sequenceCount(parts))

fn displayWidth(text: string) -> int:
    width: int, mut = 0
    for character in text:
        code := firstCodePoint(character)
        if code < 0:
            next
        if (code >= 768 && code <= 879) || (code >= 6832 && code <= 6911) || (code >= 65056 && code <= 65071):
            next
        if (code >= 4352 && code <= 4447) || (code >= 11904 && code <= 42191) || (code >= 44032 && code <= 55203) || (code >= 63744 && code <= 64255) || (code >= 65024 && code <= 65039) || (code >= 65280 && code <= 65376) || (code >= 65504 && code <= 65510) || (code >= 127744 && code <= 129791):
            width += 2
        else:
            width += 1
    return width

fn firstCodePoint(character: string) -> int:
    length := strlen(character)
    if length == 0:
        return -1
    first := textByte(character, 0)
    if first < 128:
        return first
    if length >= 2 && first >= 192 && first <= 223:
        return (first - 192) * 64 + (textByte(character, 1) - 128)
    if length >= 3 && first >= 224 && first <= 239:
        return (first - 224) * 4096 + (textByte(character, 1) - 128) * 64 + (textByte(character, 2) - 128)
    if length >= 4 && first >= 240 && first <= 247:
        return (first - 240) * 262144 + (textByte(character, 1) - 128) * 4096 + (textByte(character, 2) - 128) * 64 + (textByte(character, 3) - 128)
    return first

fn displayColumnWidth(text: string, count: int) -> int:
    width: int, mut = 0
    index: int, mut = 0
    for character in text:
        if index >= count:
            break
        width += displayWidth(character)
        index += 1
    return width

// Slice by display column. Wide characters are kept whole; if a window starts
// inside a wide character that character is included so the text never loses
// UTF-8 identity.
fn sliceByDisplay(text: string, start: int, end: int) -> string:
    result: string, mut = ""
    width: int, mut = 0
    for character in text:
        next := width + displayWidth(character)
        if next > start && width < end:
            result = result + character
        if width >= end:
            break
        width = next
    return result
