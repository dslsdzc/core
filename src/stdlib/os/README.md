# stdlib/os — OS 契约词汇

本目录是 **平台无关的 OS 语义层**：错误域、操作结果、Storage/Time/Device/Protection 契约形状。本目录不涉及任何系统调用、
errno 或平台名；Linux 语义实现在 `src/os/linux/stdlib/`，其 syscall 号、errno 号、结构体布局和平台 flag 在
`src/os/linux/arch/x86_64/linuxAbi.cr`。

| 文件 | 内容 |
|---|---|
| `osError.cr` | 三个传播域 `OsError`、`ExecutionError`、`CommunicationError`，三套资源与限制 kind |
| `osResult.cr` | 与资源无关的流结果：读写、`WaitResult`、`MutexAcquireResult`、`OperationToken` |
| `osStorage.cr` | Storage 对象与结果：`FileHandle`、`FileAccess`、`FileOpenOptions`、`DirectoryIterator`、`DirectoryEntry`、`StorageMetadata`、打开、枚举、重命名、删除、刷新与关闭的结果 |
| `osProcess.cr` | 进程环境值：`EnvironmentEntry` |
| `osTime.cr` | Time 契约：`ClockCapability`、`ClockCapabilities`、`MonotonicTimePoint`、`WallTimePoint`、`ClockDeadline`、`SleepResult` |
| `osDevice.cr` | Device 契约：`Device`、`DeviceSet`、`DeviceHandle`、`DeviceKind`、`DeviceCapabilitySet`、`DeviceTransferResult`、`DeviceControlResult` |
| `osProtection.cr` | Protection 契约：`ProtectionSubject`、`ProtectionResource`、`ProtectionOperation`、`AuthorityHandle`、`ProtectionDescriptor` 及授权结果 |
| `osCommunication.cr` | Communication 契约：`EndpointHandle`、`CommunicationAddress`、端点选项与预算，以及 bind/listen/connect/accept/send/receive/shutdown 结果 |
| `osExecution.cr` | Execution 契约：`ExecutionProgram`、`ExecutionHandle`、`WorkerHandle`、`SynchronizationHandle` 与等待/终止/取消/让出结果 |

依据：`docs/maintainer/design/core-os-abstraction-and-error-model.md` §11（决策基线）、
`core-os-storage-contract.md`（Storage 操作契约）。

模块名与文件名一致（`import osError` 等），目录只做分组，不参与模块身份。模块加载器按
`src/stdlib/os/`、`src/os/<platform>/stdlib/` 和 `src/os/<platform>/arch/<arch>/` 查找；扁平构建按清单取文件。

通用前端接口在 `src/stdlib/os.cr`、`src/stdlib/io.cr` 与 `src/stdlib/clock.cr`。平台语义实现只在
`src/os/<platform>/stdlib/` 出现，OS ABI 细节只在 `src/os/<platform>/arch/<arch>/` 出现；前端不写平台名、
系统调用号、errno 或平台 flag。

Execution 是独立的执行组织层：其契约类型在 `osExecution.cr`，通用 facade 在
`src/stdlib/execution.cr`，不并入基础 `os.cr`。
