// === cli_cache.cr ===
// Check and ccr replay caches and the compiler content identity they key on.

import @std fmt
import @std io
import @std os
import byteOps

fn readOptionalText(path: string) -> string:
    content := read_file_result(path)
    catch:
        | _ => return ""
    return content

fn cacheLineAt(text: string, lineIndex: int) -> string:
    current: int, mut = 0
    line: string, mut = ""
    for character in text:
        match character:
            | "\n" =>
                if current == lineIndex:
                    return line
                current += 1
                line = ""
            | _ => line = line + character
    if current == lineIndex:
        return line
    return ""

fn cacheTailAfterLines(text: string, lineCount: int) -> string:
    if lineCount <= 0:
        return ""
    current: int, mut = 0
    tail: string, mut = ""
    for character in text:
        if current == lineCount:
            tail = tail + character
        else if character == "\n":
            current += 1
    return tail

fn checkCacheEnvironmentKey() -> string:
    // The process environment itself is the complete input. Encode every
    // entry through the generic OS interface so CORE_* switches, HOME and any
    // other diagnostic-affecting variable stay in the key without a list and
    // without a platform path in the compiler.
    entries := environmentVariables()
    text: string, mut = ""
    for entry in entries:
        text = text + intStr(strlen(entry.variableName)) + ":" + entry.variableName + "=" + intStr(strlen(entry.variableValue)) + ":" + entry.variableValue + "\n"
    return contentDigest(text)

fn checkCacheText(cachePath: string, compilerId: string, sourceKey: string, fatalFlag: string, environmentKey: string) -> string:
    if strlen(compilerId) == 0 || strlen(sourceKey) == 0:
        return ""
    text := readOptionalText(cachePath)
    if strlen(text) == 0:
        return ""
    if strcmp(cacheLineAt(text, 0), "CHECK_CACHE_V1") != 0:
        return ""
    if strcmp(cacheLineAt(text, 1), compilerId) != 0:
        return ""
    if strcmp(cacheLineAt(text, 2), sourceKey) != 0:
        return ""
    if strcmp(cacheLineAt(text, 3), fatalFlag) != 0:
        return ""
    if strcmp(cacheLineAt(text, 4), environmentKey) != 0:
        return ""
    statusLine := cacheLineAt(text, 5)
    if strcmp(statusLine, "0") != 0 && strcmp(statusLine, "1") != 0:
        return ""
    output := cacheTailAfterLines(text, 7)
    if strcmp(contentDigest(output), cacheLineAt(text, 6)) != 0:
        return ""
    return text

// Check and ccr replay caches live under the centralized cache root, keyed by
// a digest of the source path. The cache contents still carry the full
// compiler/source/environment identity and are rejected on mismatch.
fn checkCachePathFor(path: string) -> string:
    return ".core/cache/check/" + contentDigest(path) + ".check.cache"

fn ccrCachePathFor(path: string) -> string:
    return ".core/cache/ccr/" + contentDigest(path) + ".ccr.cache"

fn makeCheckCacheDir():
    syscall3(83, ".core", 448, 0)
    syscall3(83, ".core/cache", 448, 0)
    syscall3(83, ".core/cache/check", 448, 0)

fn makeCcrCacheDir():
    syscall3(83, ".core", 448, 0)
    syscall3(83, ".core/cache", 448, 0)
    syscall3(83, ".core/cache/ccr", 448, 0)

fn writeCheckCache(cachePath: string, compilerId: string, sourceKey: string, fatalFlag: string, environmentKey: string, statusLine: string, output: string):
    makeCheckCacheDir()
    text := "CHECK_CACHE_V1\n" + compilerId + "\n" + sourceKey + "\n" + fatalFlag + "\n" + environmentKey + "\n" + statusLine + "\n" + contentDigest(output) + "\n" + output
    file: FileOutput, mut = newFileOutput(cachePath)
    file.writeBytes(text)
    file.finish()

fn diagnosticsContentDigest(rendered: [string]) -> string:
    state := factDigestSeed()
    for text in rendered:
        state = factDigestText(state, text)
    return factDigestKey(state)

fn writeCheckCacheStreamed(cachePath: string, compilerId: string, sourceKey: string, fatalFlag: string, environmentKey: string, statusLine: string, rendered: [string]):
    makeCheckCacheDir()
    file: FileOutput, mut = newFileOutput(cachePath)
    file.writeBytes("CHECK_CACHE_V1\n" + compilerId + "\n" + sourceKey + "\n" + fatalFlag + "\n" + environmentKey + "\n" + statusLine + "\n" + diagnosticsContentDigest(rendered) + "\n")
    for text in rendered:
        file.writeBytes(text)
    file.finish()

// Two bounded 31-bit FNV-style accumulators, combined at the end. Every
// intermediate stays in the tagged small-integer range, so hashing the
// executable does not allocate a larger integer per byte. The earlier
// accumulator used a language-level int without wrapping: hashing a
// multi-megabyte executable made the integer itself grow by hundreds of bits
// per chunk, and even a modulus after a huge product still allocated a big
// integer per step.

fn compilerContentIdentity() -> string:
    path := executablePath()
    if strlen(path) == 0:
        return ""
    handle := openExisting(path, FileAccess::ReadOnly, defaultFileOpenOptions())
    catch:
        | _ => return ""
    stream: FileInputStream, mut = <handle: handle>
    h1: mut = 2166136261
    h2: mut = 1469598103
    total: mut = 0
    reading: mut = true
    while reading:
        match stream.readSome(65536):
            | BlockingReadSomeResult::Data(<bytes: part>) =>
                partLength := strlen(part)
                total += partLength
                i: mut = 0
                while i + 4 <= partLength:
                    value := textByte(part, i) + textByte(part, i + 1) * 256 + textByte(part, i + 2) * 65536 + textByte(part, i + 3) * 16777216
                    h1 = (h1 * 16777619 + value) % 2147483647
                    h2 = (h2 * 1000003 + value) % 2147483647
                    i += 4
                while i < partLength:
                    value := textByte(part, i)
                    h1 = (h1 * 16777619 + value) % 2147483647
                    h2 = (h2 * 1000003 + value) % 2147483647
                    i += 1
            | BlockingReadSomeResult::EndOfStream => reading = false
    stream.close()
    h1 = (h1 * 16777619 + total % 2147483647) % 2147483647
    return intStr(h1 * 1000000000 + h2)

fn textStartsWith(text: string, prefix: string) -> bool:
    if strlen(text) < strlen(prefix):
        return false
    return strcmp(substr(text, 0, strlen(prefix)), prefix) == 0

fn cacheComponentLine(text: string, name: string) -> string:
    prefix := "component " + name + " "
    started: bool, mut = false
    for index in 0..128:
        line := cacheLineAt(text, index)
        if strlen(line) == 0:
            return ""
        if textStartsWith(line, "component "):
            started = true
            if textStartsWith(line, prefix):
                return line
        else if started:
            return ""
    return ""

fn ccrCacheHit(cachePath: string, ccrPath: string, attestationPath: string, cirPath: string, csrPath: string, compilerId: string, sourceKey: string, targetKey: string) -> bool:
    if strlen(compilerId) == 0:
        return false
    cacheText := readOptionalText(cachePath)
    if strlen(cacheText) == 0:
        return false
    version := cacheLineAt(cacheText, 0)
    if strcmp(version, "CCR_CACHE_V2") != 0:
        return false
    cachedCompiler := cacheLineAt(cacheText, 1)
    if strcmp(cachedCompiler, compilerId) != 0:
        return false
    cachedSource := cacheLineAt(cacheText, 2)
    if strcmp(cachedSource, sourceKey) != 0:
        return false
    cachedTarget := cacheLineAt(cacheText, 3)
    if strcmp(cachedTarget, targetKey) != 0:
        return false
    cachedDigest := cacheLineAt(cacheText, 4)
    ccrBytes := readOptionalText(ccrPath)
    if strlen(ccrBytes) == 0:
        return false
    if strcmp(contentDigest(ccrBytes), cachedDigest) != 0:
        return false
    cachedAttestationDigest := cacheLineAt(cacheText, 5)
    attestationBytes := readOptionalText(attestationPath)
    if strlen(attestationBytes) == 0:
        return false
    if strcmp(contentDigest(attestationBytes), cachedAttestationDigest) != 0:
        return false
    if strcmp(cacheLineAt(attestationBytes, 0), "CORE_ARTIFACT_ATTEST_V1") != 0:
        return false
    if strcmp(cacheLineAt(attestationBytes, 1), "compiler " + compilerId) != 0:
        return false
    if strcmp(cacheLineAt(attestationBytes, 2), "source-closure " + sourceKey) != 0:
        return false
    if strcmp(cacheLineAt(attestationBytes, 3), "target-profile " + targetKey) != 0:
        return false
    if strcmp(cacheLineAt(attestationBytes, 7), "ccr " + cachedDigest) != 0:
        return false
    if strcmp(cacheLineAt(attestationBytes, 9), "verified true") != 0:
        return false
    cirLine := cacheComponentLine(attestationBytes, ".cir")
    cirPrefix := "component .cir present "
    if textStartsWith(cirLine, cirPrefix) == false:
        return false
    expectedCirDigest := substr(cirLine, strlen(cirPrefix), strlen(cirLine) - strlen(cirPrefix))
    if strlen(expectedCirDigest) == 0:
        return false
    cirBytes := readOptionalText(cirPath)
    if strlen(cirBytes) == 0:
        return false
    if strcmp(contentDigest(cirBytes), expectedCirDigest) != 0:
        return false
    csrLine := cacheComponentLine(attestationBytes, ".csr")
    csrPrefix := "component .csr present "
    if textStartsWith(csrLine, csrPrefix):
        expectedCsrDigest := substr(csrLine, strlen(csrPrefix), strlen(csrLine) - strlen(csrPrefix))
        if strlen(expectedCsrDigest) == 0:
            return false
        csrBytes := readOptionalText(csrPath)
        if strlen(csrBytes) == 0:
            return false
        if strcmp(sha256Hex(csrBytes), expectedCsrDigest) != 0:
            return false
    return true

fn writeCcrCache(cachePath: string, compilerId: string, sourceKey: string, targetKey: string, ccrDigest: string, attestationDigest: string):
    makeCcrCacheDir()
    text := "CCR_CACHE_V2\n" + compilerId + "\n" + sourceKey + "\n" + targetKey + "\n" + ccrDigest + "\n" + attestationDigest + "\n"
    output: FileOutput, mut = newFileOutput(cachePath)
    output.writeBytes(text)
    output.finish()
