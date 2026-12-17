// === main.cr ===
// The compiler's command-line entry point.
//
// The previous entry point orchestrated the old pipeline: a token scan for imports, project discovery, the legacy IR, and
// a dozen commands that all shared that machinery. This one starts from the new frontend and does one thing first —
// `check` — so the pipeline has a caller and the remaining commands can return one at a time, each wired to the stage it
// actually needs.
//
// File access goes through the platform stdlib (`storage`), not through a private read path: the compiler is an ordinary
// program, and its file operations should be subject to the same contracts as anyone else's.

import @std cli
import @std fmt
import @std text
import @os osResult
import @os osStorage
import @std os
import byteOps
import ccr_emit
import ccr_selfcheck
import hdfg
import lower
import ccr_unit
import ccr_write
import effect_map
import source_map
import pipeline
import project_graph
import workspace
import cli_build

fn compiler_main() -> int:
    cliState: CliState, mut = cliInit("corec", "the Core compiler")
    cliCommand(&mut cliState, "build", "compile a file or project to an ELF binary")
    cliCommand(&mut cliState, "check", "parse and resolve a file, report diagnostics")
    cliCommand(&mut cliState, "ccr", "serialize the file's unit, verify it reads back, and write it next to the source")
    cliCommand(&mut cliState, "cir", "lower the file to its dataflow graph and dump it as text")
    cliCommand(&mut cliState, "effects", "write the file's effect rows beside it as an effects side file")
    cliCommand(&mut cliState, "sources", "write the file's node source positions beside it as a source-map side file")
    cliCommand(&mut cliState, "selftest-diagnostics", "verify the diagnostic code registry")
    cliCommand(&mut cliState, "selftest-containers", "verify records and sequences that contain sequences")
    cliCommand(&mut cliState, "selftest-facts", "verify the fact dependency scheduler")
    cliCommand(&mut cliState, "selftest-closure", "verify the source closure identity")
    cliCommand(&mut cliState, "selftest-completeness", "verify stage completeness barriers")
    cliCommand(&mut cliState, "selftest-hashmap", "verify the hash-map algorithm variants")
    cliCommand(&mut cliState, "clean-cache", "remove compiler cache")
    cliFlagBool(&mut cliState, "fatal-warnings", "", "treat warnings as errors")
    cliFlagBool(&mut cliState, "final", "", "require a fully verified attestation before issuing ccr artifacts")
    cliFlag(&mut cliState, "output", "o", "output path")
    cliFlagBool(&mut cliState, "static", "", "static linking (embed runtime)")
    cliFlag(&mut cliState, "opt-level", "O", "optimization level (0-3; default=0)")
    cliFlagBool(&mut cliState, "dump-classification", "", "dump V6 M1 graph classification after the cir text")
    cliFlagBool(&mut cliState, "dump-property", "", "dump pointer property facts after the cir text")
    cliFlagBool(&mut cliState, "timing", "", "print stage timings")
    outcome := cliParse(&mut cliState)
    catch:
        | problem =>
            writeErr(cliErrorText(problem) + "\n")
            cliHelp(&cliState)
            return 1
    helpRequested := match outcome:
        | CliParseOutcome::HelpRequested => true
        | CliParseOutcome::Parsed => false
    if helpRequested:
        cliHelp(&cliState)
        return 1
    status := match cliCommandName(&cliState):
        | none => usage()
        | found => commandStatus(found, &cliState)
    return exitCode(status)

fn commandStatus(command: string, cliState: &CliState) -> ExitStatus:
    return match command:
        | "build" => runBuild(cliState)
        | "check" => runCheck(cliState)
        | "ccr" => runCcr(cliState)
        | "cir" => runCir(cliState)
        | "effects" => runEffects(cliState)
        | "sources" => runSources(cliState)
        | "selftest-diagnostics" => runDiagnosticSelftest()
        | "selftest-containers" => runContainerSelftest()
        | "selftest-facts" => runFactSchedulerSelftest()
        | "selftest-closure" => runSourceClosureSelftest()
        | "selftest-completeness" => runCompletenessSelftest(cliState)
        | "selftest-hashmap" => runHashmapSelftest()
        | "clean-cache" => runCleanCache()
        | _ => usage()

fn removeTree(path: string):
    options: FileOpenOptions = <followSymlinks: true, directory: true, synchronous: false>
    iterator := openDirectory(path, options)
    catch:
        | _ => return
    done: mut = false
    while done == false:
        result := enumerate(&mut iterator)
        match result:
            | DirEntryResult::EndOfIteration => done = true
            | DirEntryResult::Item(<entry: entry>) =>
                if strcmp(entry.name, ".") != 0 && strcmp(entry.name, "..") != 0:
                    child := path + "/" + entry.name
                    match entry.kind:
                        | EntryKind::Directory => removeTree(child)
                        | _ =>
                            remove(child)
                            catch:
                                | _ => next
    closeDirectory(&mut iterator)
    catch:
        | _ => return
    remove(path)
    catch:
        | _ => return
    return

fn runCleanCache() -> ExitStatus:
    removeTree(".core/cache")
    return ExitStatus::Success

fn exitCode(status: ExitStatus) -> int:
    return match status:
        | ExitStatus::Success => 0
        | ExitStatus::Failure => 1

fn usage() -> ExitStatus:
    writeErr("usage: corec build|check|ccr|cir|effects|sources <file-or-project>\n")
    return ExitStatus::Failure
