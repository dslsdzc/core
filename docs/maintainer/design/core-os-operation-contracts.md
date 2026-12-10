# Core OS 六领域操作契约与特殊样本判定

- 状态：研究补充稿；**未冻结**；不表示架构决策已由用户确认
- 日期：2026-12-06
- 配套数据：[windows-error-samples.csv](data/windows-error-samples.csv)（58 条）
- 范围：Storage、Device、Protection、Time、Communication、Execution 的操作契约；Windows 原生错误样本；
  五个特殊样本的语义证据
- 关系：本文以 `core-os-abstraction-and-error-model.md` 为设计依据；本文提出的修正需回写该文档 §11 后才算决策

## 0. 来源与证据边界

本文独立审查此前的待决策清单。清单中的 D1–D10、P1–P20 均不因出现在清单中而自动成为用户决策。

此前文档只给出 Windows 统计摘要（86 个样本、58 个失败、23 个非失败、3 个未映射），没有提供那 86 个样本的
原始逐项清单。因此：

1. CSV 建立的是**新建、可复现**的 Windows 58 条失败样本基线，标识为 `win-failure-corpus-r1`。
2. 这 58 条是按公开 API 文档**重新选取**的 `(platform, api, operation_mode, native_code)` 样本，
   不声称与此前未提供的原始 58 条逐项相同。
3. 每条都标记 `sample_origin=reconstructed_r1`，并分别记录 API 语义是否已验证、是否仍缺具体操作契约。
4. 旧摘要中的 23 条非失败状态、3 条未映射样本不在这份 CSV 中；不能把本 CSV 的 58 条计数反推为旧 86 条
   数据集已经恢复。

| 状态 | 含义 |
|---|---|
| `verified_api` | API 文档明确列出该返回码及其操作语义 |
| `verified_code_semantics` | 官方错误码文档确认码值和含义，但 API/操作模式仍需进一步限定 |
| `contract_required` | 通用 API 文档明确把行为交给具体 IOCTL、驱动、协议或调用模式；不能把码名当成完整映射证明 |
| `blocked` | 缺少决定结果/错误/完成量所必需的操作契约 |

`verification_source` 保存具体来源 URL。CSV 的 `operation_domain` 与 `domain` 分开：前者是调用的抽象操作，
后者是失败最终进入的传播域，二者不必相同。

## 1. 统一契约规则

### 1.1 操作契约的最小字段

| 字段 | 要回答的问题 |
|---|---|
| `operation` | 操作的抽象语义是什么，而非底层系统调用叫什么 |
| `resource` | 操作针对什么资源/对象/端点 |
| `precondition` | 参数、引用、状态、权限必须满足什么条件 |
| `capability` | 能力是编译期保证、运行期查询，还是允许执行时返回 `Unsupported` |
| `success` | 成功时返回什么值、对象或完成量 |
| `normal_completion` | 是否可能 `Pending`、`WouldBlock`、`Partial`、`EndOfStream`、`TimedOut`、`Cancelled` |
| `side_effect` | 何时产生不可逆副作用，是否允许重试 |
| `atomicity` | 哪些状态变化必须原子完成 |
| `failure_domain` | 终态失败进入 `OsError`、`ExecutionError` 或 `CommunicationError` 中的哪一个 |
| `failure_set` | 由契约推导出的最小语义失败集合 |
| `native_mapping` | 平台 API、模式、原生码及完成语义 |
| `verification` | 证据、测试、未验证原因 |

### 1.2 完成状态与错误域

不得从原生函数的布尔返回值、NTSTATUS severity 或 HRESULT 高位直接推导 Core 的操作结果。适配器按以下顺序工作：

1. 依据具体 API 文档判断返回值表示成功、失败、待完成还是其他状态；
2. 结合操作模式（同步与异步、阻塞与非阻塞、消息与字节流、独占与共享）判断完成语义；
3. 判断是否已有副作用、已传输字节数、是否可安全重试；
4. 依据操作契约确定操作域与错误域；
5. 在对应错误域中映射语义；不能可靠分类时保留未分类失败及私有诊断记录。

一个函数只有 `Ok` 与 `Err` 两种完成状态，并不意味着 `Err` 只能承载 `OsError`。若声明三个传播域，
错误完成的载荷必须能表达推导出的 `OsError | ExecutionError | CommunicationError` 子集；否则三个传播域
并未闭合。**原草案"Err 只包 OsError"与"三个传播域"直接冲突，冻结前必须统一。**

`Outcome` 是成功或非终态完成中的操作结果，不是错误域。`Fault` 是执行环境的独立事件通道，不由操作契约伪装成
普通错误。`NativeStatus` 是适配层私有诊断；公共 `UnclassifiedFailure` 不应携带原生码载荷。

### 1.3 错误域判定

- `OsError`：Storage、Device、Protection、Time 等 OS 资源与保护操作的终态失败；
- `CommunicationError`：通信端点、连接、消息和协议操作的终态失败；
- `ExecutionError`：Process、Thread、调度、同步和执行主体管理操作的终态失败；
- Fault 不属于以上三个传播域；
- Shell 不属于基础 OS API，Shell 集成不与 Process Spawn 合并；
- 同一原生码可在不同 API/operation_mode 下映射到不同结果或错误域。

## 2. Storage 操作契约

Storage 表示保存信息的资源，不限定物理介质。Memory 是 Storage 的派生形态；文件系统、数据库、对象存储是
不同的 Storage 映射。

| 操作 | 契约 |
|---|---|
| `openExisting` | 只打开已存在对象；不存在返回 `NotFound`；不得隐式创建 |
| `openOrCreate` | 原子地打开或创建；返回 `Opened(handle)` 或 `Created(handle)` |
| `createNew` | 原子地要求对象此前不存在；存在时 `AlreadyExists` |
| `createAlways` | 存在则按契约截断，不存在则创建；返回 `Truncated` 或 `Created` |
| `read` | 返回实际读取量；零字节 EOF 返回 `EndOfStream`；非阻塞未完成可 `WouldBlock`；异步已提交可 `Pending` |
| `write` | 返回实际写入量；允许部分写入时必须 `Partial(transferred)`；不得把部分写入伪装成完整成功 |
| `seek` | 只改变逻辑位置；越界策略由契约明示，不依赖平台默认行为 |
| `enumerate` | 每次返回 `Item(entry)` 或 `EndOfIteration`；枚举结束不是错误 |
| `rename` | 同一命名空间内按契约保证原子性；跨 provider/跨设备语义必须单独声明 |
| `remove` | 删除对象；非空目录、被占用对象等按对象状态/策略分类 |
| `flush` / `commit` | 成功意味着契约承诺的数据到达的持久性层级；不能扩大解释为物理介质绝对持久 |

Storage 候选错误集合：`InvalidArgument`、`OutOfRange`、`InvalidData`、`NotFound`、`AlreadyExists`、
`WrongObjectType`、`InvalidReference`、`StaleReference`、`AccessDenied`、`OperationNotPermitted`、
`InsufficientAuthority`、`InvalidState`、`Busy`、`Conflict`、`ResourceExhausted(Storage)`、
`LimitExceeded(Size|Count|NameLength|Depth)`、`QuotaExceeded`、`Unavailable`、`Unsupported`、
`NotImplemented`、`IoFailure`、`ReadOnly`、`DataCorrupted`、`InternalFailure`、`UnclassifiedFailure`。

约束：

- `EndOfStream`、`WouldBlock`、`Pending`、`Partial`、`BufferTooSmall` 不属于 `OsError`；
- `AlreadyExists` 只在独占创建契约中出现；`openOrCreate` 不因对象已存在而失败；
- `CrossDevice` 不进入基础 Storage 词汇；若操作承诺原子 rename，不能静默退化为 copy+delete；
- `ERROR_NOT_ENOUGH_MEMORY` 等资源错误必须结合具体操作判断；异步 I/O 请求队列耗尽不能仅因底层 API
  是 `ReadFile` 或 `WriteFile` 就自动归入 Storage。

## 3. Device 操作契约

Device 是提供特定操作能力的资源。设备驱动、总线、IOCTL、寄存器布局属于实现层；公共 API 描述设备能力与
操作语义。

| 操作 | 契约 |
|---|---|
| `discover` | 枚举可见设备及身份；设备不存在是枚举结果，不是全局错误 |
| `open` | 获取设备引用及所需访问权；引用身份与设备物理位置分离 |
| `queryCapabilities` | 返回设备实际支持的操作集合；不能从型号或平台名称猜测 |
| `read` / `write` | 返回实际传输量；部分传输必须带完成量；协议规定的短包/终止语义必须显式记录 |
| `control` | 每个控制码必须有独立输入/输出结构、长度约束、完成语义和失败集合；不能用"`DeviceIoControl` 的通用错误表"替代 IOCTL 契约 |
| `reset` | 明确是否丢失设备状态、进行中操作和缓存；重试必须由契约保证安全 |
| `flush` | 说明刷新的是设备缓存、传输队列还是持久介质；三者不能混称 |
| `close` | 释放引用；对未完成操作的处理规则必须明确 |

Device 错误进入 `OsError`，候选：`DeviceUnavailable`、`Unavailable`、`HardwareFailure`、`IoFailure`、
`Unsupported`、`InvalidArgument`、`InvalidReference`、`AccessDenied`、`ResourceExhausted(Device)`、
`UnclassifiedFailure`。

约束：

- `ERROR_NOT_READY`、`ERROR_DEVICE_NOT_CONNECTED` 的具体意义必须结合设备 API 与设备状态；
- `DeviceIoControl` 的输入与输出缓冲区解释取决于 `dwIoControlCode`，每个 control code 的文档定义自己的
  缓冲区用法；未绑定具体 IOCTL 的样本只能标 `contract_required`；
- `DeviceIoControl` 对输出缓冲区不足给出具体完成契约：完全没有数据能放入时调用失败并返回
  `ERROR_INSUFFICIENT_BUFFER`、`lpBytesReturned=0`；若缓冲区能容纳部分条目，某些驱动返回 `ERROR_MORE_DATA`
  并通过 `lpBytesReturned` 给出已取得的数据量。异步模式下必须等 OVERLAPPED 操作完成后才能读取有效传输量；
- `STATUS_BUFFER_TOO_SMALL`、`ERROR_INSUFFICIENT_BUFFER`、`ERROR_MORE_DATA` 不能仅按"缓冲区错误"合并：
  它们可能分别代表无数据写入、部分数据已写入、或 API 专属状态。

## 4. Protection 操作契约

Protection 表示主体对资源执行操作的授权与保护约束。身份认证、登录协议、ACL 的具体表示、Capability 的
具体实现都不应直接变成 Core 公共错误码。

| 操作 | 契约 |
|---|---|
| `checkAuthority(subject, resource, operation)` | 返回 `Allowed` 或 `Denied`；策略判定为 `Denied` 是成功完成的授权结果，不是"无法执行授权检查"的错误 |
| `deriveAuthority` | 从现有权能派生更窄权能；不得扩大来源权能 |
| `delegateAuthority` | 转移/委托必须显式给出可委托范围、对象身份和生命周期 |
| `revokeAuthority` | 明确撤销是否影响已派生权能、在途操作和已打开句柄 |
| `inspectProtection` | 返回策略/权限描述；无法读取描述与策略本身拒绝访问是不同语义 |
| `setProtection` | 修改保护元数据；需要管理该资源保护策略的权能 |

错误集合进入 `OsError`：`InvalidArgument`、`InvalidData`、`InvalidReference`、`StaleReference`、
`AccessDenied`、`InsufficientAuthority`、`InvalidState`、`Unsupported`、`Unavailable`、
`InternalFailure`、`UnclassifiedFailure`。

必须区分：

- `checkAuthority` 返回 `Denied`：检查成功，授权结果为拒绝；
- 调用者没有权力修改 ACL 或授予权能：`InsufficientAuthority`；
- 安全描述符、SID、ACL 结构本身无效：`InvalidData` 或 `InvalidArgument`，按参数契约决定；
- 底层无法完成授权查询：才是操作失败，不得伪装成 `Denied`。

Windows `AccessCheck` 是这一差别的直接例子：函数是否成功由 BOOL 返回值判断，访问是否获准由独立的
`AccessStatus` 输出参数表达。

## 5. Time 操作契约

Time 是时间基准服务，不等同于 CPU 定时器、中断或某种硬件计数器。

| 操作 | 契约 |
|---|---|
| `queryClockCapabilities` | 返回可用时钟种类、分辨率/精度声明、可用范围和稳定性保证 |
| `monotonicNow` | 返回单调时间点；同一时钟域内不得倒退；不得用 Wall Clock 偷换 |
| `wallNow` | 返回现实日期时间；允许校时跳变；不能用于测量经过时间 |
| `sleepUntil` | 明确基准时钟、取消行为、过期行为和调度精度；提前唤醒与超时必须区分 |
| `setWallClock` | 可选的管理能力；需要明确授权和系统级副作用 |

`monotonicNow` 与 `wallNow` 的缺失先通过能力查询表达；能力已声明存在但运行中暂时不可用才返回 `Unavailable`。
禁止伪造时间值，禁止在 Monotonic Clock 不可用时静默退化成 Wall Clock。

Windows `GetSystemTimeAsFileTime` 是 `VOID`，没有失败返回值；Windows XP 及之后，给定有效参数的
`QueryPerformanceCounter` 文档声明总会成功。因此不能为了让每个 Time API 都有错误变体而凭空添加失败码。
`SetSystemTime` 与 `SetSystemTimeAdjustment` 属于修改系统时间的管理操作，缺少 `SE_SYSTEMTIME_NAME` 权限时是
Protection 失败，映射为 `OsError::InsufficientAuthority`。

## 6. Communication 操作契约

Communication 表示独立主体之间的信息交换。端点、连接、消息、字节流是抽象对象；TCP/UDP/IP、Named Pipe、
IPC 传输机制是具体映射。

| 操作 | 契约 |
|---|---|
| `createEndpoint` | 创建端点；定义地址族、消息/字节流模式、资源预算 |
| `bind` | 绑定本地名称/地址；地址冲突是通信域冲突 |
| `listen` | 将面向连接的端点置为监听状态；队列上限必须显式声明 |
| `connect` | 返回 `Connected`、`Pending` 或终态通信失败；非阻塞未完成不能映射成 `ConnectionRefused` |
| `accept` | 返回新端点或 `WouldBlock`；入队后对端断开与监听端点错误必须区分 |
| `send` | 字节流允许部分发送；消息模式必须说明消息是否原子发送 |
| `receive` | 字节流可返回 `Partial`/`EndOfStream`；消息模式必须说明截断、丢弃和消息边界 |
| `shutdown` | 区分单向关闭、双向关闭和底层连接丢失 |
| `close` | 释放端点；明确待发送数据、待接收数据和在途操作的处理方式 |

候选 `CommunicationError`（2026-12-06 定稿）：
`ConnectionRefused`、`ConnectionTimedOut`、`Unreachable`、`Disconnected`、`PeerClosed`、`MessageTooLarge`、
`InvalidMessage`、`InvalidArgument`、`InvalidReference`、`InvalidState`、`Conflict`、
`ResourceExhausted(CommunicationResourceKind)`、`Unsupported`、`UnclassifiedFailure`。

```text
CommunicationResourceKind = EndpointSlot | ConnectionSlot | Buffer | QueueEntry
```

这组 kind 仍需按实际端点契约封闭，不能从 Winsock 错误码直接照抄。

特别规则：

- `WSAEWOULDBLOCK` 是非阻塞操作不能立即完成的状态，不是终态通信错误；
- `WSA_IO_PENDING` 是重叠操作已启动的状态，不是失败；
- `WSAEMSGSIZE` 只有在消息模式或传输契约中才能映射 `MessageTooLarge`；对字节流 API 不能无条件使用；
- `WSAEDISCON` 在 WSARecv 的消息型 socket 契约中表示对端正常关闭，应映射为正常的 `PeerClosed` 或结束结果，
  而不是 `CommunicationError`；字节流的正常关闭表现为成功读取 0 字节。`WSAECONNRESET`、`WSAECONNABORTED`、
  `WSAENETRESET` 则表示异常断开，映射为 `Disconnected`。

## 7. Execution 操作契约

Execution 是执行组织层，不是基础 OS 资源层。Core 当前执行模型采用 HDFG 图语义，GMP 风格的 G/M 调度是运行时
实现；OS 线程、进程和特定 UMS 等只是具体执行后端。不得把 Core 的图节点、Goroutine、OS Thread、Process
当成同一个身份层级。

| 操作 | 契约 |
|---|---|
| `spawn` | 创建执行主体；输入应是已解析/授权的 executable resource，而不是把路径解析、文件读取、动态库加载全部隐藏在一个不可分辨操作中 |
| `wait` / `join` | 返回 `Exited(status)`、`TimedOut`、`Abandoned` 等正常结果；`WAIT_TIMEOUT` 不是错误 |
| `terminate` | 明确是请求终止还是已完成终止；不能把请求成功等同于执行主体已停止 |
| `cancel` | 取消请求与取消完成是两件事；允许正常完成先于取消请求胜出 |
| `yield` | 主动让出执行权是正常调度结果 |
| `createWorker` | 资源不足按执行资源种类表达；线程栈/执行上下文分配失败不能仅凭原生码映射为 Storage 错误 |
| `synchronize` | `Acquired`、`TimedOut`、`AcquiredAbandoned` 是结果；只有契约明确检测到死锁时才返回 `Deadlock` |

候选 `ExecutionError`（2026-12-06 定稿）：
`ResourceExhausted(ExecutionResourceKind)`、`LimitExceeded(ExecutionLimitKind)`、`InvalidReference`、
`InsufficientAuthority`、`InvalidProgram`、`Deadlock`、`InvalidState`、`Unsupported`、`UnclassifiedFailure`。

候选 `ExecutionResourceKind`：`ProcessSlot`、`ThreadSlot`、`ExecutionContext`、`ComputeCapacity`。
候选 `ExecutionLimitKind`：`ProcessCount`、`ThreadCount`、`Concurrency`、`ComputeBudget`、`SyncCount`
（`SyncCount` 对应信号量计数上限，证据 E06）。
是否需要 `ExecutionMemory` 这样的独立 kind，应由执行上下文分配契约决定；不能把所有执行主体创建失败都映射成
Storage。

### 7.1 逐操作闭合矩阵

闭合矩阵把抽象操作、正常结果、错误子集和能力策略绑定起来。它们是契约草案，不表示每个平台都必须实现每个
可选操作。

#### Storage

| 操作 | 正常结果 | 失败集合 | 能力/副作用约束 |
|---|---|---|---|
| `openExisting` | `FileHandle` | `NotFound`、`WrongObjectType`、`InvalidReference`、`StaleReference`、`AccessDenied` | 只打开，不创建 |
| `openOrCreate` | `Opened`/`Created` | `InvalidArgument`、`AccessDenied`、`ResourceExhausted(Storage)`、`LimitExceeded`、`QuotaExceeded`、`Unavailable` | 必须原子打开或创建；对象已存在不是错误 |
| `createNew` | `FileHandle` | 上项加 `AlreadyExists` | 独占创建必须原子；只有该类契约可产生 `AlreadyExists` |
| `createAlways` | `Created`/`Truncated` | `InvalidArgument`、`AccessDenied`、`ResourceExhausted(Storage)`、`LimitExceeded`、`IoFailure` | 截断是不可逆副作用；不能自动重试 |
| `readSome` | `Data(bytes)`、`EndOfStream`、`WouldBlock`、`Pending` | `InvalidReference`、`StaleReference`、`IoFailure`、`DataCorrupted` | 短读本身是 `Data(bytes)`，不自动称 `Partial` |
| `readExact` | `Complete(bytes)`、`Partial(n)`、`EndOfStream` | 同上 | `Partial` 必须有实际已读量；不能伪造 |
| `writeSome` | `Written(n)`、`WouldBlock`、`Pending` | `ReadOnly`、`ResourceExhausted(Storage)`、`QuotaExceeded`、`IoFailure`、`InvalidReference` | 返回实际写入量；短写不自动等于失败 |
| `writeAll` | `Complete`、`Partial(n)` | 同上 | 部分写入后不得回滚或重放已写数据 |
| `enumerate` | `Item(entry)`、`EndOfIteration` | `NotFound`、`AccessDenied`、`InvalidReference`、`IoFailure` | `EndOfIteration` 不进 `Err` |
| `rename`/`remove` | `Completed` | `NotFound`、`AlreadyExists`（仅目标必须不存在时）、`Busy`、`Conflict`、`OperationNotPermitted`、`AccessDenied` | 原子性与 provider 边界必须声明；跨设备不能静默 copy+delete |
| `flush`/`commit` | `Flushed`/`Committed` | `IoFailure`、`Unavailable`、`ResourceExhausted(Storage)` | 契约必须声明持久性级别 |

#### Device

| 操作 | 正常结果 | 失败集合 | 能力/副作用约束 |
|---|---|---|---|
| `discover` | `DeviceSet`（可为空） | `Unavailable`、`IoFailure` | 没有匹配设备是空结果，不是 `NotFound` 错误 |
| `open` | `DeviceHandle` | `DeviceUnavailable`、`InvalidReference`、`AccessDenied`、`Unsupported` | 访问权由 Protection 契约约束 |
| `queryCapabilities` | `DeviceCapabilitySet` | `InvalidReference`、`DeviceUnavailable`、`IoFailure` | 必须针对具体设备实例 |
| `read`/`write` | `Transferred(n)`、`Partial(n)`、`WouldBlock`、`Pending` | `DeviceUnavailable`、`IoFailure`、`HardwareFailure`、`ResourceExhausted(Device)`、`ReadOnly` | 传输单位、对齐和部分完成规则由设备契约定义 |
| `control` | `Completed(output)`、`BufferTooSmall(required: int?)`、`Partial(n)`、`Pending` | `InvalidArgument`、`Unsupported`、`DeviceUnavailable`、`IoFailure`、`HardwareFailure` | 每个 IOCTL 单独定义缓冲区和完成语义 |
| `reset` | `ResetCompleted` | `Busy`、`DeviceUnavailable`、`AccessDenied`、`Unsupported`、`IoFailure` | 必须声明在途操作、状态和缓存是否被丢弃 |
| `flush` | `Flushed` | `DeviceUnavailable`、`IoFailure`、`Unavailable` | 必须声明刷新对象和保证级别 |

#### Protection

| 操作 | 正常结果 | 失败集合 | 能力/副作用约束 |
|---|---|---|---|
| `checkAuthority` | `Allowed`/`Denied` | `InvalidReference`、`InvalidData`、`Unavailable`、`InternalFailure` | `Denied` 是检查成功后的策略结果，不是 `Err` |
| `deriveAuthority` | `AuthorityHandle` | `InsufficientAuthority`、`InvalidReference`、`InvalidArgument`、`Unsupported` | 派生权能不得超过来源权能 |
| `delegateAuthority` | `Delegated` | `InsufficientAuthority`、`InvalidReference`、`InvalidState`、`Unsupported` | 必须声明可委托范围和生命周期 |
| `revokeAuthority` | `Revoked`/`AlreadyRevoked` | `InsufficientAuthority`、`InvalidReference`、`InvalidState` | 必须声明对派生权能和在途操作的影响 |
| `inspectProtection` | `ProtectionDescriptor` | `InvalidReference`、`AccessDenied`、`InvalidData`、`Unavailable` | 无法读取描述与描述中的拒绝策略不能混淆 |
| `setProtection` | `Updated` | `InsufficientAuthority`、`AccessDenied`、`InvalidData`、`InvalidArgument`、`Unsupported` | 修改操作必须有授权和原子性契约 |

#### Time

| 操作 | 正常结果 | 失败集合 | 能力/副作用约束 |
|---|---|---|---|
| `queryClockCapabilities` | `ClockCapabilities`（可为空） | `Unavailable`、`InternalFailure` | 无某类时钟用能力缺失表达 |
| `monotonicNow` | `MonotonicTimePoint` | `Unavailable`、`InternalFailure` | 同一时钟域不可倒退；不得退化成 Wall Clock |
| `wallNow` | `WallTimePoint` | `Unavailable`、`InternalFailure` | 允许校时跳变；不能用于计算稳定经过时间 |
| `sleepUntil` | `DeadlineReached`、`Cancelled`、`Pending` | `InvalidArgument`、`Unavailable`、`Unsupported` | 等待调度机制由 Execution 实现，时间基准由 Time 定义 |
| `setWallClock` | `Updated` | `InsufficientAuthority`、`InvalidArgument`、`Unavailable`、`Unsupported` | 可选管理能力；不得由普通 clock-read 能力推导出可设置 |

#### Communication

| 操作 | 正常结果 | 失败集合 | 能力/副作用约束 |
|---|---|---|---|
| `createEndpoint` | `EndpointHandle` | `InvalidArgument`、`ResourceExhausted`、`Unsupported` | 地址族、消息/字节流模式必须显式 |
| `bind` | `Bound` | `InvalidReference`、`InvalidArgument`、`Conflict`、`InsufficientAuthority` | 地址冲突属于通信域 |
| `listen` | `Listening` | `InvalidReference`、`InvalidState`、`Unsupported`、`ResourceExhausted` | backlog 是契约限制，不是原生码属性 |
| `connect` | `Connected`、`Pending`、`WouldBlock` | `ConnectionRefused`、`ConnectionTimedOut`、`Unreachable`、`InvalidState`、`ResourceExhausted`、`Unsupported` | 非阻塞未完成不得映射成 `ConnectionRefused` |
| `accept` | `Accepted(endpoint)`、`WouldBlock`、`Pending` | `InvalidReference`、`Disconnected`、`ResourceExhausted`、`InvalidState` | 监听端点错误与入队连接断开必须区分 |
| `sendBytes` | `Sent(n)`、`Partial(n)`、`WouldBlock`、`Pending` | `Disconnected`、`InvalidState`、`ResourceExhausted` | 字节流允许部分传输 |
| `sendMessage` | `Sent`、`WouldBlock`、`Pending` | `MessageTooLarge`、`InvalidMessage`、`Disconnected`、`ResourceExhausted` | 消息边界必须保持；不得静默拆成多条消息 |
| `receiveBytes` | `Data(bytes)`、`EndOfStream`、`WouldBlock`、`Pending` | `Disconnected`、`InvalidState`、`UnclassifiedFailure` | 短读是数据结果；EOF 是正常终止 |
| `receiveMessage` | `Message`、`PeerClosed`、`WouldBlock`、`Pending` | `MessageTooLarge`、`InvalidMessage`、`Disconnected` | 截断、丢弃和消息尺寸规则必须明确 |
| `shutdown`/`close` | `Shutdown`/`Closed` | `InvalidReference`、`InvalidState`、`IoFailure` | 在途发送/接收的收尾规则必须定义 |

#### Execution

| 操作 | 正常结果 | 失败集合 | 能力/副作用约束 |
|---|---|---|---|
| `spawn` | `ExecutionHandle` | `InvalidProgram`、`InsufficientAuthority`、`ResourceExhausted(ProcessSlot|ExecutionContext)`、`Unsupported` | executable 解析/读取属于 Storage；执行主体分配属于 Execution |
| `wait`/`join` | `Exited(status)`、`TimedOut`、`Abandoned`、`Pending` | `InvalidReference`、`InvalidState`、`UnclassifiedFailure` | `WAIT_TIMEOUT`、`WAIT_ABANDONED` 是结果 |
| `terminate` | `TerminationRequested`、`AlreadyExited` | `InvalidReference`、`InsufficientAuthority`、`InvalidState` | 请求成功不代表执行主体已经终止 |
| `cancel` | `CancellationRequested`、`AlreadyCompleted` | `InvalidReference`、`Unsupported` | 取消请求和取消完成分离 |
| `createWorker` | `WorkerHandle` | `ResourceExhausted(ThreadSlot|ExecutionContext)`、`LimitExceeded`、`Unsupported` | OS Thread 只是一个执行后端 |
| `synchronize` | `Acquired`、`TimedOut`、`AcquiredAbandoned`、`WouldBlock` | `InvalidReference`、`InvalidState`、`Deadlock`（仅契约保证可检测时） | 不要求所有执行环境都实现全局死锁检测 |

## 8. Windows 58 条失败样本基线

完整逐项清单位于 [windows-error-samples.csv](data/windows-error-samples.csv)。数据集包含 Win32、NTSTATUS、
HRESULT 和 Winsock 返回码。必需字段：`platform, native_domain, api, operation_mode, native_code, completion,
operation_domain, domain, error, verification_status, verification_reason, verification_source,
sample_origin`。

| 操作域 | 条数 | 验证状态分布 |
|---|---:|---|
| Storage | 16 | 见 CSV |
| Device | 8 | 全部 `contract_required` |
| Protection | 7 | — |
| Time | 2 | — |
| Communication | 16 | — |
| Execution | 9 | — |
| 合计 | 58 | `verified_api` 27、`verified_code_semantics` 21、`contract_required` 10 |

这 58 条不是"所有 Windows API 的穷尽错误集合"，而是可审查的代表性样本语料。特别是 Device 样本，
因 `DeviceIoControl` 与 `NtDeviceIoControlFile` 的错误解释依赖具体 IOCTL 或驱动，CSV 明确标为
`contract_required`，不能当作已完成的最终映射覆盖。

## 9. 五个特殊样本的契约依据

### 9.1 `ERROR_RETRY`（Win32 1237 / 0x000004D5）

证据：`ExecuteUmsThread` 文档明确列出 `ERROR_RETRY`，语义是 UMS worker thread 暂时被系统锁定，调用者可重试；
文档进一步明确该错误是 transient、可重试。该 API 还列出 `ERROR_NOT_SUPPORTED` 并注明 Windows 11 不再支持 UMS。

判定：`api=ExecuteUmsThread`，`operation_domain=Execution`，`completion=Retry`（不是终态 `Failed`），
不进入 `ExecutionError`；只有该操作的副作用与重入契约允许重试时，才可泛化成 Core 的 `Retry`。

### 9.2 `STATUS_BUFFER_TOO_SMALL`（NTSTATUS 0xC0000023）

MS-ERREF 定义：缓冲区太小，无法容纳条目，且没有任何信息写入缓冲区。

判定：

- 不是 `OsError::InvalidData`，也不能仅凭 NTSTATUS severity 归入普通错误；
- 对于输出缓冲区可由调用者增大的查询操作，且契约保证无副作用且无数据写入，可表示为 `Outcome::BufferTooSmall`；
- 该状态本身没有提供 required length，不得伪造 required 数值。`DeviceIoControl` 的
  `ERROR_INSUFFICIENT_BUFFER` 也明确通过 `lpBytesReturned=0` 表示没有数据返回；`ERROR_MORE_DATA` 则可能已
  返回部分数据，且 `lpBytesReturned` 是实际已返回量；
- 若公共结果类型必须携带容量，类型应允许 `required: int?`（容量未知时载荷为空）；2026-12-06 裁定：
  `BufferTooSmall(required: int?)`，带载荷；
- 未给出具体 IOCTL、FSCTL、调用模式的样本仍是 `contract_required`，不计入已验证结果映射。

### 9.3 `ESTRPIPE`（QNX errno 92）

QNX 8.0 errno 表说明："If pipe/FIFO, don't sleep in stream head"，并标为非 POSIX 项。该说明描述 pipe/FIFO
与 stream head 的等待行为，但没有指定具体 `read`、`write`、`putmsg` 或 STREAMS 操作，也没有说明是否已有部分数据。

判定：不能仅凭名称归为 `WouldBlock`，也不能归为 `InvalidData`；必须补充具体 QNX API、阻塞模式、是否有部分
完成、调用者是否要求 stream head 等待。信息缺失前标 `blocked: OperationContractMissing`。

### 9.4 `EPACKSIZE`（MINIX errno 50）

MINIX 3 Appendix B 将其列入 networking errors，定义为 "invalid packet size for some protocol"。这足以证明它
不是一般 Storage 错误，但不足以区分：收到的网络包长度不符合协议；调用者提供的 packet read/write buffer
尺寸不符合接口约束；某个协议驱动要求完整 packet 缓冲区。

判定：`operation_domain=Communication`。若契约证明是线上消息长度非法，取 `CommunicationError::InvalidMessage`；
若证明是调用者传入 buffer 长度非法，取通信操作域的 `InvalidArgument` 或 `OutOfRange`。在具体 MINIX IP 或协议 API
与 buffer 规则补齐前标 `blocked: OperationContractMissing`；不得直接映射 `MessageTooLarge` 或 `BufferTooSmall`。

### 9.5 `B_PARTIAL_READ`（Haiku status_t）

Haiku `Errors.h` 将 `B_PARTIAL_READ` 定义在 Storage Kit/File System Errors 组；参考文档解释为
"Data read partially"。这支持"部分完成"而不是"终态读取失败"。

判定：`operation_domain=Storage`，`completion=Partial`，不进入 `OsError`。`Partial(transferred)` 必须携带实际
读取量；只有状态码而没有 byte count 时不能伪造 transferred。需要具体 Haiku API 确认 byte count 从哪个
输出或返回值取得，以及 EOF 或错误是否可能与部分数据同时出现。

## 10. 对旧清单的必要修正

1. `operation_domain` 与 `domain` 必须分列：一个 API 的操作领域与具体失败所属领域可能不同。
2. `ERROR_RETRY` 不能作为 Windows 通用失败样本；在 `ExecuteUmsThread` 中它是可重试的瞬态完成状态。
3. `STATUS_BUFFER_TOO_SMALL` 不能全局归类；必须按 API、buffer direction、completion 和是否写入数据判断。
4. `EPACKSIZE`、`ESTRPIPE` 在操作契约缺失时不得强制映射。
5. `B_PARTIAL_READ` 不能只凭状态码构造 `Partial(n)`，必须有实际传输量。
6. `DeviceIoControl` 的样本必须绑定具体 IOCTL；否则只能是 code-semantic sample，不能是完成的 API mapping。
7. `AdjustTokenPrivileges` 的 `ERROR_NOT_ALL_ASSIGNED` 是 BOOL 成功但仅部分或未完全调整权限的情况，不得简单
   记成函数失败；其 `PreviousState` 才能确定实际调整了哪些权限。
8. `WAIT_TIMEOUT`、`WAIT_ABANDONED`、`WAIT_IO_COMPLETION` 等必须作为等待结果，不是 `ExecutionError`。
9. HRESULT 必须按 HRESULT 规则判定成功与失败；`S_FALSE` 是成功，不是失败；不能只用 `hr != S_OK` 判断失败。
10. `NativeStatus` 私有诊断与公共 `UnclassifiedFailure` 必须分开。

## 11. 冻结前验收

- [ ] 每个 Storage、Device、Protection、Time、Communication、Execution 操作都有契约 ID、前置条件、成功结果、
      正常非终态结果、副作用、错误域和能力策略。
- [ ] 每条原生样本绑定 `(platform, api, operation_mode, native_code, completion)`。
- [ ] Device 样本已绑定具体 IOCTL 与驱动契约，不能只留 `DeviceIoControl` 泛化标签。
- [ ] `ERROR_RETRY` 已验证重试安全性；`STATUS_BUFFER_TOO_SMALL` 已验证是否写入及 required length；
      `ESTRPIPE` 与 `EPACKSIZE` 已绑定具体操作；`B_PARTIAL_READ` 已找到 transferred count。
- [ ] 错误域与操作域分列，三种错误传播域的 `Err` 载荷语义没有内部矛盾。
- [ ] 非失败状态不进入 `Err`；Fault 不进入错误域；未知失败保留私有原生诊断；跨域不隐式包装。
- [ ] 黄金映射测试覆盖 CSV 的每一条 `verified_api` 记录。
- [ ] `contract_required` 和 `blocked` 样本不计入已验证覆盖率，但保留在总样本分母与阻塞报告中。
- [ ] Windows 58 条新建样本与此前 86 条统计分开报告，直到原始 86 条清单被找回并逐项对账。

## 12. 主要原始资料

- [Win32 System Error Codes 0–499](https://learn.microsoft.com/en-us/windows/win32/debug/system-error-codes--0-499-)
- [Win32 System Error Codes 1300–1699](https://learn.microsoft.com/en-us/windows/win32/debug/system-error-codes--1300-1699-)
- [MS-ERREF: Win32 Error Codes](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-erref/18d8fbe8-a967-4f1c-ae50-99ca8e491d2d)
- [MS-ERREF: NTSTATUS Values](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-erref/596a1078-e883-4972-9bbc-49e60bebca55)
- [MS-ERREF: HRESULT Values](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-erref/705fb797-2175-4a90-b5a3-3918024b10b8)
- [CreateFileW](https://learn.microsoft.com/en-us/windows/win32/api/fileapi/nf-fileapi-createfilew)
- [ReadFile](https://learn.microsoft.com/en-us/windows/win32/api/fileapi/nf-fileapi-readfile)
- [WriteFile](https://learn.microsoft.com/en-us/windows/win32/api/fileapi/nf-fileapi-writefile)
- [DeviceIoControl](https://learn.microsoft.com/en-us/windows/win32/api/ioapiset/nf-ioapiset-deviceiocontrol)
- [NtCreateFile](https://learn.microsoft.com/en-us/windows-hardware/drivers/ddi/ntifs/nf-ntifs-ntcreatefile)
- [NtWriteFile](https://learn.microsoft.com/en-us/windows-hardware/drivers/ddi/ntifs/nf-ntifs-ntwritefile)
- [IStorage::OpenStream](https://learn.microsoft.com/en-us/windows/win32/api/objidl/nf-objidl-istorage-openstream)
- [IStorage::CreateStream](https://learn.microsoft.com/en-us/windows/win32/api/objidl/nf-objidl-istorage-createstream)
- [IStorage::Commit](https://learn.microsoft.com/en-us/windows/win32/api/objidl/nf-objidl-istorage-commit)
- [OpenProcessToken](https://learn.microsoft.com/en-us/windows/win32/api/processthreadsapi/nf-processthreadsapi-openprocesstoken)
- [AccessCheck](https://learn.microsoft.com/en-us/windows/win32/api/securitybaseapi/nf-securitybaseapi-accesscheck)
- [SetSecurityInfo](https://learn.microsoft.com/en-us/windows/win32/api/aclapi/nf-aclapi-setsecurityinfo)
- [NtOpenProcessToken](https://learn.microsoft.com/en-us/windows-hardware/drivers/ddi/ntifs/nf-ntifs-ntopenprocesstoken)
- [CreateWaitableTimerW](https://learn.microsoft.com/en-us/windows/win32/api/synchapi/nf-synchapi-createwaitabletimerw)
- [SetSystemTimeAdjustment](https://learn.microsoft.com/en-us/windows/win32/api/sysinfoapi/nf-sysinfoapi-setsystemtimeadjustment)
- [Winsock connect](https://learn.microsoft.com/en-us/windows/win32/api/winsock2/nf-winsock2-connect)
- [Winsock accept](https://learn.microsoft.com/en-us/windows/win32/api/winsock2/nf-winsock2-accept)
- [Winsock send](https://learn.microsoft.com/en-us/windows/win32/api/winsock2/nf-winsock2-send)
- [Winsock recv](https://learn.microsoft.com/en-us/windows/win32/api/winsock2/nf-winsock2-recv)
- [CreateProcessAsUserW](https://learn.microsoft.com/en-us/windows/win32/api/processthreadsapi/nf-processthreadsapi-createprocessasuserw)
- [CreateThread](https://learn.microsoft.com/en-us/windows/win32/api/processthreadsapi/nf-processthreadsapi-createthread)
- [WaitForSingleObject](https://learn.microsoft.com/en-us/windows/win32/api/synchapi/nf-synchapi-waitforsingleobject)
- [ExecuteUmsThread](https://learn.microsoft.com/en-us/windows/win32/api/winbase/nf-winbase-executeumsthread)
- [QNX 8.0 errno reference](https://qnx.com/developers/docs/8.0/com.qnx.doc.neutrino.lib_ref/topic/e/errno.html)
- [MINIX 3 Appendix B: errno.h](https://minix3.org/doc/AppendixB.html)
- [Haiku Errors.h](https://github.com/haiku/haiku/blob/master/headers/os/support/Errors.h)
- [Haiku B_PARTIAL_READ reference](https://pike.lysator.liu.se/generated/manual/modref/ex/predef_3A_3A/System/Errno.html)
