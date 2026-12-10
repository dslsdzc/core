// main.cr: corelsp entry point.
import _import

fn lsp_main() -> int:
    // stdout is the LSP protocol channel. Any extra byte disconnects strict
    // clients such as VS Code. Suppress res_imports progress and warnings here;
    // the corec command line is unaffected.
    g_silent_stdout = 1
    // M0 strict gate: historical test/project corpora may opt into the legacy
    // reader through the same CORE_LEGACY switch as corec.
    if streq(getEnv("CORE_LEGACY"), "1") != 0:
        g_legacy_mode = 1
    state: CompilerState, mut = emptyCompilerState()
    return rpc_loop(&mut state)
