# stdlib/os — OS 契约词汇

本目录是 **平台无关的 OS 语义层**：错误域、操作结果、Storage 形状。本目录不涉及任何系统调用、
errno 或平台名；那些只在 `src/os/<platform>/stdlib/` 里出现。

| 文件 | 内容 |
|---|---|
| `os_error.cr` | 三个传播域 `OsError`、`ExecutionError`、`CommunicationError`，三套资源与限制 kind |
| `os_result.cr` | 与资源无关的流结果：读写、`WaitResult`、`MutexAcquireResult`、`OperationToken` |
| `os_storage.cr` | Storage 对象与结果：`FileHandle`、`FileAccess`、`DirectoryEntry`、`StorageMetadata`、打开、枚举与关闭的结果 |

依据：`docs/maintainer/design/core-os-abstraction-and-error-model.md` §11（决策基线）、
`core-os-storage-contract.md`（Storage 操作契约）。

模块名与文件名一致（`import os_error` 等），目录只做分组，不参与模块身份。
待补：模块加载器目前只把 `src/stdlib/` 当根，本目录尚未进入搜索路径；扁平构建按清单取文件，不受影响。
