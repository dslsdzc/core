// === os/osProcess.cr ===
// Process-environment values exposed by the generic OS interface.
//
// Process arguments, environment variables, and working-directory queries belong to the platform/environment face,
// not to Storage. The platform adapter supplies the values; this file keeps their contract types independent of any
// Linux ABI or syscall.

type EnvironmentEntry = <
    variableName: string
    variableValue: string
>
