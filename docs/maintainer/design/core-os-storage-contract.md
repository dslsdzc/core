# Storage 操作契约

- 状态：契约草案；未冻结
- 日期：2026-12-06
- 依据：`core-os-abstraction-and-error-model.md` §11（决策基线）与 §12（证据补充）；
  `core-os-operation-contracts.md` §1（契约最小字段）与 §7.1（闭合矩阵）
- 范围：Storage 领域的操作语义、结果类型、失败集合、能力与原子性
- 非目标：不定义平台系统调用；不把任何平台错误码写进公共类型

## 1. 领域定义

Storage 是"保存信息的能力"，不限定物理介质。Memory 是 Storage 的一种派生形态；文件系统、对象存储、
数据库都是 Storage 的具体映射。

本契约只描述**文件与目录**这一种映射（具名对象 + 层次化命名空间）。其他映射（对象存储的键空间、
数据库的表）必须各自定义契约，不能借用本文件的"路径"语义。

## 2. 类型形状

契约引用的类型形状如下。它们是语义对象，不是平台句柄：

```core
// 对一次打开的、可操作对象的引用。它是不透明的：外部无法构造，只能在 open 家族的结果里得到。
// 引用身份与对象的位置（路径）分离 —— 重命名不改变引用，删除后引用失效而不是"指向新对象"。
type FileHandle = <
    identifier: int
>

// 目录项的种类。`Symlink` 单列：符号链接与它指向的对象是两个对象，枚举时报告的是目录项本身。
enum EntryKind:
    | File
    | Directory
    | Symlink
    | Other

// 目录中的一项。`name` 是该项在**本目录**内的名字，不是完整路径。
type DirectoryEntry = <
    name: string
    kind: EntryKind
>

// 文件元数据的固定形状。
//
// 这里**取代** `core-os-operation-contracts.md` §6 的 `Metadata(bytes)`：把元数据编码成字节会让编码格式
// 从 Storage 契约的后门进入公共 API，而元数据字段是有限的、可以命名的。固定形状也意味着文件元数据查询
// 不再需要 `BufferTooSmall`；`BufferTooSmall` 仍保留给设备控制这类真正变长、由 IOCTL 定义的输出。
type StorageMetadata = <
    kind: EntryKind
    size: int
>
```

结果类型：

```core
enum OpenOrCreateResult:
    | Opened(<handle: FileHandle>)
    | Created(<handle: FileHandle>)

enum CreateAlwaysResult:
    | Created(<handle: FileHandle>)
    | Truncated(<handle: FileHandle>)

enum DirEntryResult:
    | Item(<entry: DirectoryEntry>)
    | EndOfIteration

enum SizeResult:
    | Size(<size: int>)

enum StorageMetadataResult:
    | Metadata(<metadata: StorageMetadata>)
```

`readSome`、`readExact`、`writeSome`、`writeAll` 使用 `os_result.cr` 中已定的流结果类型。

## 3. 操作契约

字段含义见 `core-os-operation-contracts.md` §1.1。每个操作一行"失败集"是该操作**允许**出现的错误域子集；
函数的具体错误集由 V6 推导，`E_inferred ⊆ E_allowed`（验收 V1）。

### 3.1 `openExisting`

| 字段 | 内容 |
|---|---|
| 语义 | 打开一个已存在的具名对象；**不创建** |
| 资源 | 命名空间中的路径映射为对象引用 |
| 前置 | 路径语法有效；调用者持有该对象所需的访问权 |
| 能力 | Storage 基础操作：编译期要求 |
| 成功 | `FileHandle` |
| 正常完成 | 无（打开不是流操作） |
| 副作用 | 无；打开本身不改变对象内容 |
| 原子性 | 不需要：要么得到引用，要么失败 |
| 失败域 | `OsError` |
| 失败集 | `NotFound`、`WrongObjectType`、`AccessDenied`、`InvalidReference`、`StaleReference`、`Busy`、`IoFailure`、`Unsupported`、`Unavailable` |
| 原生映射 | `CreateFileW(OPEN_EXISTING)` / `NtCreateFile(FILE_OPEN)` / `open(O_RDONLY)`；`CreateFileW` 的 `OPEN_EXISTING` 明确拒绝不存在的对象（CSV S01） |
| 验证 | S01、S02、S09、S14、S15 |

约束：对象不存在必须 `NotFound`，**不得**隐式创建、也不得返回"新句柄"。

### 3.2 `openOrCreate`

| 字段 | 内容 |
|---|---|
| 语义 | 原子地"打开已存在对象"或"创建新对象" |
| 前置 | 路径的父命名空间存在且可写（若需创建） |
| 成功 | `Opened(handle)` 或 `Created(handle)` |
| 副作用 | 仅在创建时产生对象 |
| 原子性 | **必须原子**：不能用"先查存在、再创建"，否则两个调用者可同时观察到"不存在"并都创建 |
| 失败域 | `OsError` |
| 失败集 | `InvalidArgument`、`AccessDenied`、`ResourceExhausted(Storage)`、`LimitExceeded`、`QuotaExceeded`、`Unavailable`、`IoFailure`、`Unsupported` |
| 原生映射 | `CreateFileW(OPEN_ALWAYS)`：已存在时**成功**并带 `ERROR_ALREADY_EXISTS` 状态（CSV 附录 A）；`NtCreateFile(FILE_OPEN_IF)`；`open(O_CREAT)` |
| 验证 | 附录 A 的 `OpenOrCreate` 行 |

约束：**对象已存在不是错误**；`AlreadyExists` 不得出现在本操作的失败集中。

### 3.3 `createNew`

| 字段 | 内容 |
|---|---|
| 语义 | 原子地要求目标此前不存在，然后创建 |
| 成功 | `FileHandle` |
| 副作用 | 创建对象 |
| 原子性 | **必须原子**：存在性检查与创建不可分离 |
| 失败域 | `OsError` |
| 失败集 | 与 `openOrCreate` 相同，**外加** `AlreadyExists` |
| 原生映射 | `CreateFileW(CREATE_NEW)` 映射为 `ERROR_FILE_EXISTS`（CSV S04）；`NtCreateFile(FILE_CREATE)` 映射为 `STATUS_OBJECT_NAME_COLLISION`（CSV S10）；`open(O_CREAT\|O_EXCL)` |
| 验证 | S04、S10、S15 |

约束：`AlreadyExists` **只**允许出现在独占创建（本操作）中。这是全领域唯一的产生点。

### 3.4 `createAlways`

| 字段 | 内容 |
|---|---|
| 语义 | 打开对象并在必要时创建；存在时**截断**为空 |
| 成功 | `Created(handle)` 或 `Truncated(handle)` |
| 副作用 | 存在时内容被丢弃 —— **不可逆** |
| 原子性 | 创建/截断各自原子；不要求"保留旧内容直到成功" |
| 失败域 | `OsError` |
| 失败集 | `InvalidArgument`、`AccessDenied`、`ResourceExhausted(Storage)`、`LimitExceeded`、`IoFailure`、`ReadOnly`、`Unsupported` |
| 原生映射 | `CreateFileW(CREATE_ALWAYS)` 在已存在时成功并截断，带 `ERROR_ALREADY_EXISTS` 状态（CSV 附录 A） |
| 验证 | 附录 A 的 `CreateAlways` 行 |

约束：因截断不可逆，**不得自动重试**（超时或中断后重试会二次截断）。

### 3.5 `readSome`

| 字段 | 内容 |
|---|---|
| 语义 | 读取当前可用的字节，最多填满调用者的缓冲区 |
| 成功 | `Data(bytes)` / `EndOfStream`（阻塞）；非阻塞加 `WouldBlock`；异步加 `Pending(token)` |
| 正常完成 | 短读本身是 `Data(bytes)`，**不是** `Partial`；零字节且到达末尾是 `EndOfStream` |
| 副作用 | 推进读取位置 |
| 原子性 | 位置推进与返回的字节数一致；无锁读不承诺与其他写者的顺序 |
| 失败域 | `OsError` |
| 失败集 | `InvalidReference`、`StaleReference`、`AccessDenied`、`IoFailure`、`DataCorrupted`、`Unavailable` |
| 原生映射 | `ReadFile`（ReadSome）：EOF 处返回成功零字节或 `ERROR_HANDLE_EOF`（CSV 附录 A） |
| 验证 | 附录 A 的 ReadFile 行 |

### 3.6 `readExact`

| 字段 | 内容 |
|---|---|
| 语义 | 读满调用者要求的目标长度 |
| 成功 | `Complete(bytes)` / `Partial(bytes, target)`（仅非阻塞）/ `EndOfStream(bytes)` |
| 正常完成 | 阻塞契约下未达目标且无数据 = `EndOfStream(bytes)`，**没有** `Partial` |
| 失败域 | `OsError`（同 `readSome`，另可含 `OutOfRange`，当目标长度超过实现上限） |
| 失败集 | `InvalidReference`、`StaleReference`、`AccessDenied`、`IoFailure`、`DataCorrupted`、`OutOfRange`、`Unavailable` |
| 原生映射 | `ReadFile`（ReadExact 语义）；跨 EOF 时成功并返回实际字节数，映射为 `EndOfStream(bytes)` |
| 验证 | 附录 A 的 ReadFile 行 |

### 3.7 `writeSome`

| 字段 | 内容 |
|---|---|
| 语义 | 写入部分或全部字节，返回实际写入量 |
| 成功 | `Written(count)` / `WouldBlock`（非阻塞）/ `Pending(token)`（异步） |
| 正常完成 | 短写是 `Written(count)`；**不得**把部分写入报成完整成功 |
| 副作用 | 推进写入位置，内容可能已到达介质 |
| 原子性 | 单次写入的可见性由操作契约声明；不承诺跨多次写入的原子性 |
| 失败域 | `OsError` |
| 失败集 | `ReadOnly`、`ResourceExhausted(Storage)`、`QuotaExceeded`、`IoFailure`、`InvalidReference`、`StaleReference`、`DataCorrupted`、`Unavailable` |
| 原生映射 | `WriteFile`；`STATUS_DISK_FULL`（CSV S11）、`STATUS_MEDIA_WRITE_PROTECTED`（CSV S12）、`ERROR_WRITE_FAULT`（CSV S08） |
| 验证 | S08、S11、S12 |

### 3.8 `writeAll`

| 字段 | 内容 |
|---|---|
| 语义 | 写完调用者给出的全部字节 |
| 成功 | `Complete` / `Partial(count)` |
| 正常完成 | `Partial` 表示已写前缀，且继续写是允许的；已写字节**不回滚、不重放** |
| 失败域 | `OsError`（同 `writeSome`） |
| 失败集 | 同 `writeSome` |
| 原生映射 | 由实现循环 `writeSome`；契约不暴露循环细节 |
| 验证 | 间接：由 `writeSome` 的样本覆盖 |

约束：`Partial` 必须携带真实计数；"写到一半失败"是 `Err`，不是 `Partial`。

### 3.9 `seek`

| 字段 | 内容 |
|---|---|
| 语义 | 改变逻辑读写位置 |
| 成功 | 新的位置 |
| 正常完成 | 无 |
| 副作用 | 改变位置 |
| 原子性 | 位置更新是单次可见变更 |
| 失败域 | `OsError` |
| 失败集 | `InvalidReference`、`StaleReference`、`OutOfRange`、`Unsupported` |
| 原生映射 | `SetFilePointerEx` / `lseek` |
| 验证 | 待补样本 |

约束：允许定位到末尾之后（稀疏文件的常见用法）必须由契约声明；`OutOfRange` 只用于实现上限，
不能因为"越过文件末尾"就报错。

### 3.10 `enumerate`

| 字段 | 内容 |
|---|---|
| 语义 | 逐项枚举目录内容 |
| 成功 | `Item(entry)` / `EndOfIteration` |
| 正常完成 | `EndOfIteration` **不是错误**，不进 `Err` |
| 副作用 | 推进枚举状态 |
| 原子性 | 不承诺迭代期间的快照；并发修改的结果由契约声明为"可见或不可见之一" |
| 失败域 | `OsError` |
| 失败集 | `NotFound`、`WrongObjectType`（不是目录）、`AccessDenied`、`InvalidReference`、`StaleReference`、`IoFailure` |
| 原生映射 | `FindFirstFile`/`FindNextFile`；Linux `getdents` |
| 验证 | 原生 `ERROR_NO_MORE_ITEMS`、`STATUS_NO_MORE_FILES` 映射为 `EndOfIteration` |

约束：最后一项仍以 `Item` 返回，**下一次**调用才返回 `EndOfIteration`；不得用同一结果同时表达两者。

### 3.11 `size`

| 字段 | 内容 |
|---|---|
| 语义 | 查询对象大小（字节） |
| 成功 | `Size(value)` |
| 副作用 | 无 |
| 失败域 | `OsError` |
| 失败集 | `InvalidReference`、`StaleReference`、`IoFailure`、`Unsupported` |
| 原生映射 | `GetFileSizeEx` / `fstat` |
| 验证 | 待补样本 |

### 3.12 `metadata`

| 字段 | 内容 |
|---|---|
| 语义 | 查询固定形状的存储元数据 |
| 成功 | `Metadata(StorageMetadata)` |
| 副作用 | 无 |
| 失败域 | `OsError` |
| 失败集 | `InvalidReference`、`StaleReference`、`IoFailure`、`Unsupported` |
| 原生映射 | `GetFileInformationByHandle` / `fstat` |
| 验证 | 待补样本 |

约束：元数据是**固定形状**（见 §2），因此本操作没有 `BufferTooSmall`。需要变长元数据的平台 API 在适配层
内部完成两次调用或预分配，不把缓冲语义泄漏到公共结果。

### 3.13 `rename`

| 字段 | 内容 |
|---|---|
| 语义 | 在同一命名空间内改名 |
| 成功 | `Completed` |
| 副作用 | 名字变化；对象身份不变 |
| 原子性 | **同一命名空间内必须原子**；跨 provider/跨设备不得静默退化为 copy+delete |
| 失败域 | `OsError` |
| 失败集 | `NotFound`、`AlreadyExists`（仅当目标必须不存在时）、`Busy`、`Conflict`、`OperationNotPermitted`、`AccessDenied`、`IoFailure`、`Unsupported` |
| 原生映射 | `MoveFileEx` / `rename`；`EXDEV` 是平台扩展，**不进**基础 `OsError`（§11.9） |
| 验证 | 附录 A 的 `rename` 行；`EXDEV` 样本 |

约束：若契约承诺原子 rename，实现不能以"返回成功"掩盖无法满足的原子性（§11.9）。

### 3.14 `remove`

| 字段 | 内容 |
|---|---|
| 语义 | 删除空目录或文件 |
| 成功 | `Completed` |
| 副作用 | 对象消失；已打开的引用变为失效 |
| 原子性 | 单次删除原子；不承诺递归 |
| 失败域 | `OsError` |
| 失败集 | `NotFound`、`Busy`（被占用）、`InvalidState`（非空目录）、`OperationNotPermitted`、`AccessDenied`、`ReadOnly`、`IoFailure` |
| 原生映射 | `DeleteFile` / `RemoveDirectory` / `unlink` / `rmdir` |
| 验证 | 待补样本 |

约束：非空目录**不是** `IoFailure`，是 `InvalidState`（或契约明确声明的专用结果）。

### 3.15 `flush`

| 字段 | 内容 |
|---|---|
| 语义 | 把已写数据推进到契约声明的持久性层级 |
| 成功 | `Flushed` |
| 副作用 | 数据到达介质（层级由契约声明） |
| 原子性 | 不承诺"要么全到要么全不到" |
| 失败域 | `OsError` |
| 失败集 | `IoFailure`、`Unavailable`、`ResourceExhausted(Storage)`、`InvalidReference` |
| 原生映射 | `FlushFileBuffers` / `fsync` / `fdatasync` |
| 验证 | 待补样本 |

约束：成功只承诺**契约声明的层级**，不得扩大解释为物理介质绝对持久；`fsync` 与 `fdatasync` 的差别属于契约，
不属于平台细节。

### 3.16 `close`

| 字段 | 内容 |
|---|---|
| 语义 | 释放引用 |
| 成功 | `Closed` |
| 副作用 | 引用失效；未 flush 的数据按契约处理 |
| 失败域 | `OsError` |
| 失败集 | `InvalidReference`、`StaleReference`、`IoFailure` |
| 原生映射 | `CloseHandle` / `close` |
| 验证 | 待补样本 |

约束：关闭后对该引用的任何操作必须是 `StaleReference`（曾有效）或 `InvalidReference`（从未有效），
不得静默成功。

## 4. 跨操作规则

1. **`AlreadyExists` 只有一个产生点**：`createNew`。`openOrCreate` 存在即成功；`createAlways` 存在即截断。
2. **EOF 是结果不是错误**：`EndOfStream` 不进 `Err`；枚举结束是 `EndOfIteration`。
3. **部分读写必须带真实计数**，不得伪造、不得把部分当完整。
4. **持久性由 `flush` 与 `commit` 的契约声明层级**，不由平台调用名声明。
5. **句柄身份与路径分离**：rename 不改变句柄；remove 后句柄失效（`StaleReference`）。
6. **路径与命名空间**：`Storage` 是可选的 OS 能力；路径语义只在"具名对象 + 层次化命名空间"映射下成立，
   其他 Storage 映射必须各自定义定位方式。
7. **能力**：文件与目录的基础操作是编译期要求（§11.12）；更细的能力（如稀疏文件、扩展属性）走运行期查询。

## 5. 开放项

| 项 | 说明 |
|---|---|
| `DirectoryEntry` 是否需要更多字段 | 目前只有 `name` 与 `kind`；大小、时间戳属于 `metadata` 查询 |
| `seek` 的越界规则 | "定位到末尾之后"允许与否需要按映射声明，当前未定 |
| 并发枚举的快照语义 | "可见或不可见之一"尚未二选一 |
| 扩展属性 / 稀疏文件 | 未进入基础契约，属可选能力 |
| `StorageMetadata` 的字段集 | 目前 `kind` + `size`；是否需要时间戳/权限待定 |
