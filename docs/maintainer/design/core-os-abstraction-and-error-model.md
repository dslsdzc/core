# Core OS 跨 OS 抽象与统一错误模型

- 状态：决策草案；P1–P20 的架构选择已在 §11（2026-12-06 决策基线）给出；覆盖验证**仍未完成**，错误模型**不冻结**
- 日期：2026-12-04（§11 为 2026-12-06）
- 范围：Core OS 的资源抽象、跨平台错误模型、平台适配边界
- 非目标：本文不定义具体平台系统调用，也不把任何现有 OS 的错误码表直接当作 Core 公共 API

## 1. 结论

1. **先定义 OS 抽象，再定义错误。** 错误词汇来自 Core 的资源操作与保护操作契约，不来自 Linux、Windows、Darwin 等平台错误码的并集。
2. **判定标准是“任何 OS 只要实现该抽象就成立”，不是“多个平台恰好都有”。** 平台覆盖表只用于验证表达能力，不能反向增删 Core 变体。
3. **区分 OS 与硬件执行范式。** 当前 OS 常绑定 CPU、顺序指令流、中断、MMU、定时器，但这些是硬件执行范式，不是 OS 基础语义；OS 层不得假设其中任何一种。
4. **错误、结果、fault 分三层。** `OsError` 只表示 OS 资源与保护契约的终态失败；`WouldBlock`、`Pending`、`Partial`、EOF 等是操作结果；缺页、对齐、seL4 CapFault 等是 fault。
5. **错误传播按域闭合，具体错误集由 V6 推导。** API 契约规定允许传播的错误域与语义；函数的具体错误集由 V6 自动推导（直接产生的 `Err` + 被调用函数的错误集 − `catch` 已处理的错误），不新增 `throws`、不要求显式泛型 Result。OS 资源 API 的默认域是 `OsError`；执行模型 API 是 `ExecutionError`；通信 API 是 `CommunicationError`。
6. **Outcome 是设计概念，不是公共巨型枚举。** 每个操作定义自己的结果类型（流读取、目录枚举、等待、异步、创建等），不把所有平台状态塞进一个全局 `Outcome`。
7. **区分 Computation、Execution Model、Resource Allocation。** Computation 是计算能力资源；Execution Model 是执行组织与执行范式；Resource Allocation / Arbitration 是资源分配与仲裁。三者不能都叫 Scheduling，也不能都归为硬件执行范式。
8. **平台适配层可以有损，但不能改 Core 词汇表。** 映射不了的细节只保留在适配层私有 `NativeStatus` 诊断记录中，未知情况进入**所属错误域**的无 payload `UnclassifiedFailure`；不允许因为某个平台有特殊错误码就新增 Core 变体。
9. **基础语义与可选能力分开。** 跨 OS 标准化的是语义契约，不是要求所有 OS 具备相同能力。Storage、Device、Namespace、Clock、Communication 等可以是可选能力；一旦提供，就必须遵循 Core 的统一语义。
10. **能力缺失必须显式表达。** 可用编译期能力约束、运行期能力查询、调用不存在能力时返回 `Unsupported`；三者可以组合，但契约必须说明适用方式，不能要求 OS 模拟自己不存在的机制。
11. **Domain Error 是主错误域的契约子集。** Storage、Stream、Protection 等领域错误细化 `OsError`，执行领域细化 `ExecutionError`，通信领域细化 `CommunicationError`；不新增第四个传播域。

## 2. 判定标准

### 2.1 OS 与硬件执行范式

| 层 | 内容 | 是否基础 OS |
|---|---|---|
| OS 资源层 | 资源存在、身份、生命周期、归属、操作、分配、回收、保护、命名、配额 | 是 |
| 硬件执行范式 | CPU 核、指令流、中断、异常、定时器、MMU、页表、DMA、缓存、内存序、异构加速器 | 否，平台/HAL |
| 执行模型（概念） | 进程、线程、协程、Actor、事件循环、调度策略、同步原语 | 否，派生抽象 |
| 执行模型实现 | OS、运行时或硬件对执行模型的具体实现 | 否，平台扩展 |
| 通信组织 | 连接、端点、消息、协议、IPC | 部分基础，连接/协议/IPC 为派生 |
| Fault | 执行环境故障：缺页、对齐异常、非法指令、CapFault、VMFault | 否，独立故障机制；产生主体不预设为硬件 |

OS 抽象层不应假设“有一个 CPU 在顺序执行、会被中断、会阻塞在系统调用上”。它只描述资源及其操作；执行由哪套硬件范式驱动，是平台适配层的问题。执行模型本身不是硬件执行范式：进程、线程、协程可以是软件组织，也可以由硬件直接支持；它是派生抽象，具体实现才属于平台扩展，不是基础 OS 错误模型的来源。

### 2.2 “任何 OS 都成立”与“跨平台成立”

| 标准 | 含义 | 用途 |
|---|---|---|
| 跨平台成立 | Linux/Windows/macOS 等现有平台恰好都有 | 只能作为证据 |
| 任何 OS 都成立 | 只要 OS 实现该抽象，该语义就是必然的 | 作为 Core 词汇表的准入标准 |

例子：

- `NotFound`：任何 OS 只要有具名资源，就必然有“不存在”。
- `StaleReference`：任何 OS 只要资源引用可能比对象活得久，就必然有“引用失效”。
- `CrossDevice`：只在多存储 provider 拓扑下成立，不是 OS 必然语义。
- `BufferTooSmall`：API 缓冲契约的结果，不是 OS 资源失败。
- `Misaligned`：CPU 与架构的对齐属性，不是 OS 抽象。
- `Deadlock`、`WouldBlock`、`Interrupted`：依赖阻塞、中断、异步执行范式，不是基础 OS 错误。

`NotFound` 等例子以 OS 提供相应能力为前提：如果 OS 没有命名空间能力，应先按“能力缺失”处理，而不是说它必然返回 `NotFound`。

### 2.3 Core 语言与 OS 错误模型接口

`Error Completion`、`Native Error`、`Semantic Error`、`Domain Error` 不是 OS 资源抽象，它们位于 Core 语言与 OS 错误模型的接口层：

| 概念 | 层级 | 说明 |
|---|---|---|
| Error Completion | Core 语言机制 | `Ok(value)` / `Err(error)` 函数完成语义；错误集自动推导 |
| Native Error | 平台适配层 | 原生错误码/状态，只作为适配输入，不进入公共错误类型 |
| Semantic Error | OS 错误模型 | 按操作语义解释失败（`OsError` / `ExecutionError` / `CommunicationError`） |
| Domain Error | 领域契约层 | 文件、进程、设备等领域的具体错误词汇；是主错误域的契约子集，不新增传播域 |

这些条目在决策表中保留是为了完整性，但不参与 OS 资源分类，也不能用来反向推导 OS 资源抽象。

### 2.4 Transfer 与 Communication

| 概念 | 定义 | 是否要求独立主体关系 | 例子 |
|---|---|---|---|
| Transfer | 信息从一个位置或资源移动到另一个位置的能力 | 否 | 内存复制、DMA、流传输 |
| Communication | 独立主体之间的信息交换关系 | 是 | 端点、消息、连接生命周期 |

两者有独立语义：本地复制是 Transfer 但没有 Communication；消息交换可以建立在 Transfer 之上，但额外包含端点、参与主体、顺序、投递、关闭等契约。**当前保留两个抽象**；如果后续操作契约证明二者无法区分，再合并，而不是为了分类对称保留重复概念。

### 2.5 基础语义与可选能力

“任何 OS 只要实现该抽象就成立”允许某些抽象在部分 OS 中不存在。因此增加能力存在性维度：

| 分类 | 含义 |
|---|---|
| 基础语义 | OS 资源模型必须能够表达的语义 |
| 可选能力 | 可以有统一抽象，但不要求所有 OS 实现 |
| 派生抽象 | 建立在其他抽象之上的语义 |
| 平台扩展 | 具体 OS、运行时或硬件实现 |
| 排除 | 不属于该标准库层次 |

基础语义与可选能力不是互斥的抽象层次：一个抽象可以拥有统一的基础契约，但其具体能力在某个 OS 上不存在。

| 能力 | 存在性 | 说明 |
|---|---|---|
| Computational Capacity | 抽象语义基础；具体能力可选 | 不要求所有 OS 提供通用计算资源分配服务；具体实现属平台 |
| Storage | 可选能力 | OS 不一定提供持久化存储 |
| Device | 可选能力 | OS 不一定有通用设备访问接口 |
| Namespace | 可选能力 | cap-based OS 不一定有全局命名空间 |
| Clock | 可选能力 | 执行环境不保证提供系统时钟 |
| Communication | 可选能力 | OS 不保证提供网络或通用通信 |
| Transfer | 可选能力 | 有信息移动能力不等于提供独立 Transfer 服务 |
| Protection | 基础契约，能力可变 | 隔离/授权模型差异很大，但一旦提供必须遵循统一语义 |

能力缺失的表达方式：

| 方式 | 适用场景 |
|---|---|
| 编译期能力约束 | 目标能力在编译期确定 |
| 运行期能力查询 | 能力随环境/配置变化 |
| 调用不存在能力时返回 `Unsupported` | 动态发现或统一接口无法静态约束 |

三者可以组合，但每个 API 契约必须说明使用哪一种；不能要求 OS 模拟自己原本不存在的机制。

能力之间存在依赖，不能只看平面存在性：

| 能力 | 依赖或前提 |
|---|---|
| File | 具名对象能力；明确命名空间依赖 |
| Directory | 层次化 Namespace |
| Path | 层次化 Namespace |
| File System | File、Directory 及组织能力 |
| Device I/O | Device |
| Endpoint | Communication |
| IPC | Communication 与相应执行主体 |
| Network | 通信能力及网络实现 |
| Monotonic Time | 可用的单调时间基准 |
| Wall Clock | 现实时间基准 |
| Timer | 可满足定时契约的时间机制 |
| Robust Mutex | 支持所有者异常终止检测的同步能力；可选 |

`MutexAcquireResult::AcquiredAbandoned` 只适用于 Robust Mutex；普通 Mutex 不承诺所有者死亡检测。

### 2.6 Shell 与执行程序

Shell 排除，不等于标准库不能提供可选的命令集成。两者要分开：

| 能力 | 决策 |
|---|---|
| 直接创建执行主体 | 执行模型 API |
| 传递程序路径和参数 | 执行模型 API |
| 等待、终止、查询执行状态 | 执行模型 API |
| Shell 命令解释 | 可选集成，不属于基础 OS API |
| Shell 脚本执行 | 可选集成，不保证所有平台存在 |

`spawn(executable, arguments)` 与 `shell(command)` 不是同一个抽象：前者不需要 Shell，后者需要外部命令解释器及其语法环境。Core 标准库不保证 Shell 存在，也不把 Shell 作为执行程序的必要条件；需要时放在独立可选模块中。

## 3. OS 抽象决策表

“修正”列记录本轮对执行范式的重新定位；未写修正的沿用原决策。决策列描述抽象类型，能力存在性见 2.5，二者正交：例如 Storage 是基础语义抽象，但可以作为可选能力不存在于某个 OS。

| # | 领域 | 抽象概念 | 决策 | 修正/边界 |
|---|---|---|---|---|
| 1 | 资源 | Resource | 基础抽象 | 资源的存在、分配、归属、竞争与回收；不是独立模块 |
| 2 | 资源 | Resource Identity | 基础抽象 | Resource 的基础属性与契约；身份与物理位置分离 |
| 3 | 资源 | Resource Lifecycle | 基础抽象 | Resource 的基础属性与契约；创建、使用、释放 |
| 4 | 资源 | Resource Ownership | 基础抽象 | Resource 的基础属性与契约；归属及所有权转移 |
| 5 | 资源 | Resource Operation | 基础抽象 | Resource 的基础属性与契约；资源支持的操作集合 |
| 6 | 计算 | Computational Capacity / Resource | 基础抽象（能力可选） | 可分配的计算能力资源；不表示计算活动，也不绑定 CPU |
| 7 | 计算 | Execution Model | **派生抽象（实现属平台扩展）** | 概念是执行组织与执行范式；具体实现由 OS/运行时/硬件决定 |
| 8 | 计算 | Execution Context | **执行模型层** | 派生抽象；不进入基础 OS 错误模型 |
| 9 | 计算 | Execution Flow | **执行模型层** | 可调度流属于执行模型 |
| 10 | 计算 | Process | **执行模型层** | 执行主体组织；不是 OS 基础抽象 |
| 11 | 计算 | Thread | 派生抽象（实现属平台扩展） | 执行组织形式；可由 OS 或运行时实现 |
| 12 | 计算 | Resource Allocation / Arbitration | 基础抽象 | 资源分配与仲裁；调度策略属执行模型/平台 |
| 13 | 存储 | Storage | 基础抽象 | 信息保存能力，不限定物理载体 |
| 14 | 存储 | Volatile Storage | 派生分类 | 易失性存储；不是严格树形继承 |
| 15 | 存储 | Persistent Storage | 派生分类 | 非易失性存储；不是严格树形继承 |
| 16 | 存储 | Memory | 派生抽象 | Storage 的一种具体形态；不排除持久性 Memory |
| 17 | 存储 | File | 派生抽象 | 具名数据对象 |
| 18 | 存储 | Directory | 派生抽象 | 命名空间中的层次化容器；可组织 File 及其他可命名资源 |
| 19 | 存储 | Namespace | 基础抽象（可选能力） | 负责对象命名、身份及组织；cap-based OS 可无全局命名空间；Path 是其定位表达 |
| 20 | 存储 | Path | 派生抽象 | 层次化命名空间中的结构化定位表达 |
| 21 | 存储 | File System | 派生服务 | 组织为文件/目录；不要求在内核 |
| 22 | 存储 | Address | 排除 | 机器寻址层概念 |
| 23 | 存储 | Address Space | 平台扩展 | 特定寻址与隔离模型 |
| 24 | 存储 | Virtual Address Space | 平台扩展 | 虚拟内存实现机制 |
| 25 | 存储 | Memory Mapping | 平台扩展 | 存储与地址空间映射 |
| 26 | 传输 | Transfer | 基础抽象 | 信息从一个位置/资源移动到另一个位置；不要求主体关系 |
| 27 | 传输 | Bandwidth | 派生抽象 | 传输容量与分配单位 |
| 28 | 设备 | Device | 基础抽象 | 提供特定操作能力的资源 |
| 29 | 设备 | Device Driver | 平台扩展 | 设备访问的具体实现 |
| 30 | 设备 | Device I/O | 派生抽象 | 对设备操作与数据交换 |
| 31 | 通信 | Communication | 基础抽象 | 独立主体之间的信息交换关系；可建立在 Transfer 之上 |
| 32 | 通信 | Endpoint | 派生抽象 | 通信关系中的端点 |
| 33 | 通信 | IPC | 派生抽象 | 本地执行主体之间的通信；参与主体来自执行模型，但本身属通信 |
| 34 | 通信 | Message Passing | 派生机制 | 消息交换方式 |
| 35 | 通信 | Shared Storage Communication | 派生机制 | 通过共享存储通信 |
| 36 | 通信 | Network | 平台扩展 | 依赖网络设备/网络能力 |
| 37 | 通信 | TCP / UDP / IP | 排除 | 具体网络协议 |
| 38 | 通信 | DNS / HTTP | 排除 | 名称解析与应用层协议 |
| 39 | 保护 | Protection | 基础抽象 | 资源访问保护与隔离 |
| 40 | 保护 | Authority | 基础抽象 | 对资源执行操作的授权 |
| 41 | 保护 | Identity | 派生抽象 | 主体身份；不是所有权限模型的基础 |
| 42 | 保护 | Capability | 派生抽象 | 一种授权与资源访问机制 |
| 43 | 保护 | ACL | 平台扩展 | 一种访问控制实现 |
| 44 | 事件 | Event | 派生抽象 | 系统状态变化的表达 |
| 45 | 事件 | Notification | 派生抽象 | 状态变化通知 |
| 46 | 事件 | Synchronization | 派生抽象（实现属平台扩展） | 同步抽象；锁、信号量、硬件同步原语是具体实现 |
| 47 | 时间 | Clock | 基础抽象 | 时间基准 |
| 48 | 时间 | Monotonic Time | 派生抽象 | 单调递增时间基准 |
| 49 | 时间 | Wall Clock | 派生抽象 | 现实日期与时间 |
| 50 | 时间 | Timer | 派生抽象 | 延迟、超时与定时触发 |
| 51 | 环境 | Execution Environment | **派生抽象（实现属平台扩展）** | 执行环境抽象；具体 OS/运行时实现属平台 |
| 52 | 环境 | Environment Variables | 平台扩展 | 环境变量机制 |
| 53 | 环境 | Working Directory | 派生抽象 | 路径解析上下文 |
| 54 | 环境 | Process Arguments | **执行模型层** | 程序启动参数 |
| 55 | 输入输出 | Stream | 派生抽象 | 连续数据输入输出模型 |
| 56 | 输入输出 | Standard I/O | 平台约定 | stdin/stdout/stderr |
| 57 | 输入输出 | Terminal | 平台扩展 | 终端设备及交互能力 |
| 58 | 执行 | Process Spawn | **执行模型层** | 创建外部执行主体 |
| 59 | 执行 | Process Control | **执行模型层** | 等待、终止、查询执行状态 |
| 60 | 执行 | Shell | 排除 | 命令解释器不属于 OS 基础抽象；标准库可选集成见 2.6 |
| 61 | 执行 | Dynamic Loading | 平台扩展 | 动态链接及模块加载 |
| 62 | 执行 | Signal | 平台扩展 | 特定 OS 的异步通知机制 |
| 63 | 随机 | Random Source | 平台扩展 | 系统随机性与熵源 |
| 64 | 系统 | System Information | 平台扩展 | OS、处理器及资源信息查询 |
| 65 | 系统 | Native API | 平台扩展 | 原生系统接口 |
| 66 | 系统 | System Calls | 平台实现 | 内核调用机制及 ABI |
| 67 | 系统 | Native Handle | 平台实现 | 平台原生资源标识 |
| 68 | 错误 | Error Completion | Core 语言机制（非 OS 抽象） | Core `Ok`/`Err` 完成语义；不参与 OS 资源分类 |
| 69 | 错误 | Native Error | 平台适配层（非 OS 抽象） | 仅适配层输入，不进入公共错误类型 |
| 70 | 错误 | Semantic Error | OS 错误模型（非 OS 资源抽象） | 按操作语义解释；见 2.3 |
| 71 | 错误 | Domain Error | 领域契约层（非 OS 资源抽象） | 文件、进程、设备等领域错误；见 2.3 |
| 72 | 系统 | GUI / Window System | 排除 | 图形系统 |
| 73 | 系统 | Service Manager | 排除 | 特定平台服务管理 |
| 74 | 系统 | Package Manager | 排除 | 软件包管理工具 |

## 4. 错误模型与完成语义

### 4.1 分层

| 层 | 完成类型 | 错误域 | 是否进入 `Err` |
|---|---|---|---|
| OS 资源操作 | `T` / `Err(OsError)` | `OsError` | 是 |
| 执行模型操作 | `T` / `Err(ExecutionError)` | `ExecutionError` | 是，但只在执行 API 的错误集 |
| 通信操作 | `T` / `Err(CommunicationError)` | `CommunicationError` | 是，但只在通信 API 的错误集 |
| Fault | 独立运行时/执行环境机制 | `Fault` | 否，不是第三种函数完成状态，`catch` 不处理 |
| 适配层诊断 | `NativeStatus` 记录 | 私有诊断 | 否，不进入公共类型 |

每个独立错误域都必须有自己的未知失败表示，不能把其他域的未知失败塞进 `OsError`：

| 错误域 | 未知失败表示 |
|---|---|
| `OsError` | `OsError::UnclassifiedFailure` |
| `ExecutionError` | `ExecutionError::UnclassifiedFailure` |
| `CommunicationError` | `CommunicationError::UnclassifiedFailure` |

这三个 `UnclassifiedFailure` 是各自错误域内的兜底，不是同一个公共类型，也不互相转换。

`ExecutionError` 与 `CommunicationError` 的词汇由各自契约定义，不从 `OsError` 复制。例如执行模型可能有 `NoCapacity`、`InvalidContext`、`AllocationRejected`、`SynchronizationFailure`；通信模型可能有 `EndpointUnavailable`、`Disconnected`、`PeerClosed`、`MessageTooLarge`、`InvalidMessage`。它们的传播方式与 `OsError` 相同（`Err` + 自身错误集），但不是同一个类型。

### 4.2 传播规则

1. **API 契约规定错误域，具体错误集由 V6 推导。** 契约说明该 API 允许传播哪些错误域及语义；函数体的错误集由 V6 自动推导（直接 `Err` + 被调函数错误集 − `catch` 已处理）。存在硬约束：`E_inferred(f) ⊆ E_allowed(API)`。如果推导结果超出契约，必须通过 `catch`、错误翻译或修改契约解决；不新增 `throws`，不要求显式泛型 Result。OS 资源 API 的默认域是 `OsError`；执行模型 API 是 `ExecutionError`；通信 API 是 `CommunicationError`。不存在“所有 `Err` 都包 `OsError`”。
2. **跨域调用由调用方翻译。** 执行 API 或通信 API 调用 OS 资源 API 时，可以：
   - 把 `OsError` 原样纳入自己的错误集；或
   - 在契约边界把 `OsError` 翻译成对应的 `ExecutionError` 或 `CommunicationError`，并保留诊断 cause。
   两种方式都必须在 API 契约中写明，不能隐式双重包装。
3. **Fault 是独立机制，不是第三种函数完成状态。** V6 第 11 章只定义 `Ok(T)` 与 `Err(E)`；Fault 不进入 `Err`，也不是新的 `catch` 分支。缺页、对齐、非法指令、seL4 CapFault/VMFault、Mach exception 的产生主体、处理主体和恢复语义尚未冻结，见 4.4。只有 API 契约明确规定某种执行环境事件属于该操作的失败语义时，适配层才允许把它转换成对应错误域的值。
4. **上层可以合并错误集。** 组合 API 的错误集可以是多个域的并集；调用方用 `catch` 按域处理。错误值本身不被包装成“万能错误”。
5. **CLI 与边界层负责最终归类。** 边界层分别捕获 `OsError`、`ExecutionError`、`CommunicationError`，并决定诊断、重试、终止；不能把所有错误压成一个整数或字符串。
6. **`UnclassifiedFailure` 不带原生 payload。** 适配层把无法归类的原生信息写入独立的诊断记录（如 `NativeStatus`），并通过操作上下文关联；公共错误值只保留“无法归类”这一语义。
7. **未知失败留在本域。** 通信或执行 API 的未知失败使用各自域的 `UnclassifiedFailure`，不能借用 `OsError::UnclassifiedFailure`；域之间不隐式转换。

### 4.3 `NativeStatus` 的边界

`NativeStatus { native_domain, api, operation_mode, code, subcode, completion }` 只存在于适配层：

- 不进入 `OsError`、`ExecutionError`、`CommunicationError`、`Fault` 的公共字段；
- 不进入跨模块 API 签名；
- 通过诊断通道（日志、trace、错误上下文附件）关联到具体操作；
- `UnclassifiedFailure` 只表示“适配层无法归类”，不携带原生类型。


### 4.4 Fault（背景；决策见 §11.2）

V6 第 11 章定义的是 `Ok(T) | Err(E)` 函数完成语义，没有定义第三种 Fault 完成状态。因此：

- Fault 是独立的运行时与执行环境机制，不是函数完成状态，也不是 `catch` 分支。
- 产生主体：硬件、运行时、OS 服务，待决策；不预设为硬件。
- 处理主体：内核、运行时、执行环境，待决策。
- 恢复语义：恢复、重试、终止、上报分别由谁决定，待决策。
- 平台适配层可以识别 Fault，并把它交给内部执行环境的 Fault 分发机制。
- 公共 OS API 暂不暴露 Fault 类型。
- Fault 不自动转换为 `Err`；只有操作契约明确规定某事件属于操作失败时，才允许转换为相应错误域的值。

| 层 | Fault 边界 |
|---|---|
| 平台适配层 | 可识别、可上报 Fault |
| 内部执行环境 | 负责 Fault 分发/恢复 |
| 公共 OS API | 暂不暴露 Fault |
| 错误传播 | 不自动转 `Err` |
| 契约转换 | 仅当契约明确该事件是操作失败时 |

### 4.5 Domain Error 与主错误域

Domain Error 不是第四个传播域，而是主错误域的契约子集与细化：

| 领域错误 | 所属主域 | 说明 |
|---|---|---|
| `StorageError` | `OsError` | 存储/文件/命名空间领域 |
| `StreamError` | 由底层资源决定 | 文件流与设备流用 `OsError`；网络流用 `CommunicationError`；不固定主域 |
| `ProtectionError` | `OsError` | 授权、认证、隔离领域 |
| `ExecutionDomainError` | `ExecutionError` | 进程、调度、同步领域 |
| `CommunicationDomainError` | `CommunicationError` | 端点、消息、连接领域 |

两种实现方式都允许，但必须在契约中写明：

- **C（默认）**：API 签名直接使用主域类型（如 `Err(OsError)`），领域契约只约束允许出现的变体子集。
- **B（可选）**：定义可转换为主域的领域 enum（如 `StorageError`），但它在传播上仍属于 `OsError` 错误集，不是新的独立域。

不新增 `AsyncError`：异步操作本身不是错误域，错误按具体操作归入 `OsError`、`ExecutionError`、`CommunicationError`。

认证的决策：

- OS 级认证属于 Protection 领域，公共表示是 `OsError::AuthenticationRequired` 或 `OsError::AuthenticationFailed`（`ProtectionError` 只是契约子集名）。
- 更高层的认证 API 可以定义自己的错误类型，但它不属于 OS `OsError`；适配层不能把 `ERROR_NOT_AUTHENTICATED` 长期留在“待分域”。
- 如果具体 API 契约无法判断是认证失败还是普通权限失败，映射到更一般的 `AccessDenied`，并保留诊断上下文。

## 5. 基础 `OsError`

| 类别 | 变体 | 语义 |
|---|---|---|
| 请求 | `InvalidArgument` | 参数无效 |
| 请求 | `OutOfRange` | 超出有效范围 |
| 请求 | `InvalidData` | 输入数据无效 |
| 对象 | `NotFound` | 对象不存在 |
| 对象 | `AlreadyExists` | 对象已存在 |
| 对象 | `WrongObjectType` | 对象类型不符合要求 |
| 对象 | `InvalidReference` | 引用/句柄/标识无效 |
| 对象 | `StaleReference` | 引用曾有效但已失效 |
| 权限 | `AccessDenied` | 主体缺少访问该对象的权限 |
| 权限 | `OperationNotPermitted` | 对象/操作组合被禁止，与主体权限无关 |
| 权限 | `InsufficientAuthority` | 缺少 capability/right/privilege |
| 权限 | `AuthenticationRequired` | OS 资源访问契约要求先完成认证 |
| 权限 | `AuthenticationFailed` | 认证过程失败 |
| 状态 | `InvalidState` | 对象生命周期状态不允许 |
| 状态 | `Busy` | 资源正在被使用；是否可重试由操作契约决定，不承诺 |
| 状态 | `Conflict` | 共享/预留/标识冲突 |
| 资源 | `ResourceExhausted(ResourceKind)` | 当前分配失败；`ResourceKind` 仅限基础 OS 资源 |
| 资源 | `LimitExceeded(LimitKind)` | 请求超出配置/硬上限 |
| 资源 | `QuotaExceeded` | 超出按主体计费的配额 |
| 可用性 | `Unavailable` | 资源/服务暂时不可用 |
| 能力 | `Unsupported` | 该对象/配置不支持此操作 |
| 能力 | `NotImplemented` | 功能尚未实现 |
| I/O | `IoFailure` | 输入输出失败 |
| I/O | `DeviceUnavailable` | 特定设备不可用 |
| I/O | `HardwareFailure` | 资源操作契约报告的终态硬件故障；不表示 CPU/执行环境 Fault |
| I/O | `ReadOnly` | 资源只读 |
| 数据 | `DataCorrupted` | 存储数据/元数据损坏 |
| 系统 | `InternalFailure` | 系统内部故障 |
| 系统 | `UnclassifiedFailure` | 无法归类；原生细节走独立诊断，不进入错误值 |

`ResourceKind` 与 `LimitKind` 必须在冻结前封闭定义，不能由平台随意扩展：

| `ResourceKind` | 含义 | 说明 |
|---|---|---|
| `Storage` | 信息保存能力的可分配容量 | 不限定易失性/持久性；Memory 是 Storage 的一种形态，不单列 Buffer |
| `Device` | 设备/设备通道 | 设备不可用另用 `DeviceUnavailable` |

`Transfer` 与 `Handle` 暂不进入 `ResourceKind`：Transfer 是信息移动能力，是否可分配取决于独立契约；Handle 是平台实现概念，cap-based OS 不一定有传统 Handle Table。Namespace 不是可分配资源，Process 与 Thread 属于执行模型资源；执行模型资源不足属于 `ExecutionError`。

| `LimitKind` | 含义 |
|---|---|
| `Size` | 对象/请求尺寸上限 |
| `Count` | 数量上限 |
| `NameLength` | 名称长度上限 |
| `Depth` | 层次/嵌套深度上限 |
| `Rate` | 速率/频率上限 |

### 5.1 `UnclassifiedFailure` 判定

“已知映射不应落入 `UnclassifiedFailure`”只适用于“已知且能给出更具体语义”的情况；不能把“已知但本身只表达通用失败”也禁止掉。

| 原生错误状态 | 处理 |
|---|---|
| 已知且有明确语义映射 | 必须映射到对应语义 |
| 已知但本身只表达通用失败（如 `E_FAIL`、`ERROR_UNIDENTIFIED_ERROR`） | 可以显式映射到对应错误域的 `UnclassifiedFailure` |
| 未知，但已确认属于失败 | 对应错误域的 `UnclassifiedFailure` |
| 完成语义尚不明确 | `Pending Verification`，不计入覆盖率 |
| 已确认属于正常结果 | 操作特定的正常结果 |
| 已确认属于 Fault | Fault 分发机制 |

`E_FAIL` 不再与黄金映射规则冲突：它是“已知的通用失败”，允许显式进入 `UnclassifiedFailure`。

### 5.2 边界条件

| 对比 | 区分条件 |
|---|---|
| `AccessDenied` / `OperationNotPermitted` / `InsufficientAuthority` | 访问控制策略拒绝访问 / 对象与操作组合本身被禁止 / 操作要求的明确凭证、权限位或权能不足；平台只能返回笼统拒绝时映射到 `AccessDenied`，不猜具体原因 |
| `ResourceExhausted` / `LimitExceeded` / `QuotaExceeded` | 当前分配失败 / 请求超出配置或硬上限 / 超出按主体计费的配额 |
| `Unavailable` / `DeviceUnavailable` | 服务或资源整体暂不可用 / 特定设备缺失、离线或未就绪 |
| `HardwareFailure` / `Fault` | 资源操作契约报告的终态硬件故障 / CPU、内存或执行环境产生的架构 Fault；后者不进入 `OsError` |
| `Unsupported` / `NotImplemented` | 操作对该对象/配置无效 / 实现根本不存在 |
| `Busy` / `Conflict` / `InvalidState` / `AlreadyExists` | 被占用（未必可重试）/ 共享或标识冲突 / 自身生命周期状态不对 / 创建时重名 |
| `InvalidReference` / `StaleReference` / `WrongObjectType` | 从未有效 / 曾有效但已销毁 / 有效但类型不符 |

这些边界是语义约束，不要求每个平台都能区分；适配层按 API 契约选择主分类，无法区分时回退到更一般的变体，并把细节留在诊断通道。

明确不进入基础 `OsError`：

| 概念 | 归属 |
|---|---|
| `WouldBlock` / `InProgress` | 操作结果类型 |
| `Interrupted` / `TimedOut` / `Cancelled` | 操作契约/`ExecutionError` 或操作结果 |
| `Deadlock` | `ExecutionError`（同步/执行模型） |
| `CrossDevice` | 存储拓扑/平台扩展 |
| `BufferTooSmall` | 操作结果类型（变长元数据查询） |
| `Misaligned` | `Fault`/架构 |
| `Unauthenticated` | 泛化未认证状态，属于上层认证 API；OS 级认证用 `AuthenticationRequired`/`AuthenticationFailed` |
| `ConnectionRefused` / `Disconnected` / `PeerClosed` | `CommunicationError` |
| `MessageTooLarge` / `InvalidMessage` | `CommunicationError` |
| Process/Thread/Signal/IPC 错误 | 执行模型/平台扩展 |

## 6. 操作结果类型

V6 的函数完成语义是 `Ok(value)` 与 `Err(error)`。因此第 6 节只定义**正常结果类型**，错误通过 `Err` 完成，不把 `Failed(...)` 塞进结果类型。

| 操作族 | 正常结果类型示例 | 错误完成 |
|---|---|---|
| 读取可用数据（阻塞） | `BlockingReadSomeResult = Data(bytes) / EndOfStream` | `Err(OsError)` |
| 读取可用数据（非阻塞） | `NonBlockingReadSomeResult = Data(bytes) / EndOfStream / WouldBlock` | `Err(OsError)` |
| 读取指定长度（阻塞） | `BlockingReadExactResult = Complete(bytes) / EndOfStream(bytes)` | `Err(OsError)` |
| 读取指定长度（非阻塞） | `NonBlockingReadExactResult = Complete(bytes) / Partial(bytes, target) / EndOfStream(bytes) / WouldBlock` | `Err(OsError)` |
| 目录枚举 | `DirEntryResult = Item(entry) / EndOfIteration` | `Err(OsError)` |
| 异步提交 | `AsyncSubmitResult = Submitted(token) / WouldBlock` | 按操作归入 `OsError`/`ExecutionError` |
| 异步轮询 | `AsyncPollResult = Pending / Ready(value)` | 按操作归入 `OsError`/`ExecutionError` |
| 等待 | `WaitResult = Completed(status) / TimedOut / Interrupted`（Interrupted 的触发条件在 Wait 契约中定义） | `Err(ExecutionError)` |
| 独占创建 | `ExclusiveCreateResult = Created`；已存在时 `Err(AlreadyExists)` | `Err(OsError)` |
| 互斥量获取 | `MutexAcquireResult = Acquired / AcquiredAbandoned / TimedOut` | `Err(ExecutionError)` |
| 打开 | `OpenResult = Opened` | `Err(OsError)` |
| 打开或创建 | `OpenOrCreateResult = OpenedExisting / CreatedNew` | `Err(OsError)` |
| 创建或截断 | `CreateAlwaysResult = CreatedNew / TruncatedExisting` | `Err(OsError)` |
| 大小查询 | `SizeResult = Size(value)` | `Err(OsError)` |
| 文件元数据查询 | `StorageMetadataResult = Metadata(StorageMetadata)`：**固定形状**，没有 `BufferTooSmall`（2026-12-06，见 Storage 契约 §2） | `Err(OsError)` |
| 变长元数据查询（设备控制等） | `BufferTooSmall(required: int?)` 仍保留给真正变长、由 IOCTL 定义的输出 | `Err(OsError)` |
| 权限调整 | `AdjustTokenPrivilegesResult = Adjusted(adjusted, not_assigned) / NotAllAssigned(adjusted, not_assigned)` | `Err(OsError)` |
| 操作特定重试 | 只有具体操作契约声明的重试结果；不建立全局 `RetryLater`/`Reparse` | 真正失败才走 `Err` |
| 系统操作 | `SystemResult = Success / SuccessWithReboot` | `Err(OsError)` |

关键点：

- `Ok`、`Err` 是函数完成状态；结果类型只描述 `Ok` 分支。
- 阻塞读取与非阻塞读取的结果类型分开；`WouldBlock` 只出现在非阻塞契约中。
- 流读取的错误域由底层资源决定：文件流与设备流用 `Err(OsError)`，网络流用 `Err(CommunicationError)`。
- `BlockingReadExactResult` 不设 `Partial`：未达目标且无更多数据时用 `EndOfStream(bytes)` 携带已读字节。
- `NonBlockingReadExactResult` 的 `Partial` 只表示“尚未到 EOF，但本次不能继续”；EOF 仍用 `EndOfStream(bytes)`。
- 创建、打开、打开或创建、创建或截断是不同契约；`AlreadyExists` 是独占创建的错误，`OpenedExisting`、`CreatedNew`、`TruncatedExisting` 是正常结果。
- `AsyncSubmitResult` 与 `AsyncPollResult` 分开；`Pending(token)` 的 token 生命周期、重复轮询、取消和结果消费规则由异步契约定义。
- `ERROR_NOT_ALL_ASSIGNED` 对应 `NotAllAssigned(adjusted, not_assigned)`，`adjusted` 可以为空；不能强行叫 `Partial`。
- `WaitResult` 不包含 `Abandoned`；`WAIT_ABANDONED` 进入 `MutexAcquireResult::AcquiredAbandoned`，表示已获得互斥量但状态可能不一致。
- `WaitResult::Interrupted` 必须由 Wait 契约定义触发条件。
- `EndOfStream` 属于流读取，不是全局 OS 结果。
- `NoMoreItems` 属于枚举操作，不是全局 OS 结果。
- `Pending`、`WouldBlock`、`Partial`、`EndOfStream` 不是同义词：

| 状态 | 语义 |
|---|---|
| `Pending` | 操作已提交，尚未完成 |
| `WouldBlock` | 当前无法立即取得进展，需要等待条件变化 |
| `Partial` | 已取得部分数据，且尚未到 EOF |
| `EndOfStream` | 数据流结束；可携带已读字节 |

- `Partial` 是操作特定的正常结果，不作为跨操作的通用语义；`ERROR_NOT_ALL_ASSIGNED` 由 `AdjustTokenPrivilegesResult::NotAllAssigned(adjusted, not_assigned)` 表达，`adjusted` 可以为空。
- `EINTR` 是 `Interrupted` 结果；`ERROR_RETRY` 是否成为结果由具体操作契约决定；`STATUS_REPARSE` 默认由 Windows 文件系统或过滤驱动处理，不作为通用 `Reparse` 结果。
- 每个函数的具体错误集由 V6 自动推导，不要求显式泛型 Result。

## 7. 平台适配规则

1. 按 `(platform, api, operation_mode, code, completion)` 分类，不做全局整数映射表。`operation_mode` 包括调用模式、相关参数和资源类型；`completion` 是该 API 的真实完成情况。原生错误码不能脱离产生它的操作语境分类。
2. 先按 API 契约确定原生状态通道的有效条件；只在 API 文档规定的失败条件或成功附带状态条件下读取 `errno`、`LastError`、`NTSTATUS`。不得无条件读取可能残留的错误状态（例如 `CreateFile` 成功时仍可能带 `ERROR_ALREADY_EXISTS`）。
3. 原生错误码不进入公共错误类型；只保留在适配层私有的 `NativeStatus { native_domain, api, operation_mode, code, subcode, completion }` 诊断记录中；`native_domain` 是 Win32、NTSTATUS、HRESULT、errno、Mach 等原生命名空间，不是 Core 错误域。
4. 映射不了就返回**所属错误域**的 `UnclassifiedFailure`，不能猜一个“看起来合理”的变体，也不能借用其他域的兜底；原生细节写入独立诊断记录，不进入错误值。
5. 已知且能给出更具体语义的映射记录必须映射；已知但本身只表达通用失败的样本（如 `E_FAIL`）可以显式进入 `UnclassifiedFailure`；完成语义不明的样本标为 `Pending Verification`。用黄金映射测试约束。
6. 平台不能新增 Core 变体；如果发现普遍语义缺口，走 Core 契约评审，而不是修改适配器。
7. `NTSTATUS` 与 `HRESULT` 的 severity 只是过滤器：`STATUS_END_OF_FILE` 是 EOF，`STATUS_BUFFER_OVERFLOW` 是部分数据，`S_FALSE` 是成功。
8. Fault 与错误分开：平台适配层可以识别 seL4 Fault、Mach exception，交给内部 Fault 分发机制；不能包装成 `OsError`，也不能自动转 `Err`。
9. 适配层同时负责完成语义：判断该结果是 `Err`、操作结果、还是 Fault；公共 OS API 暂不暴露 Fault，只有操作契约明确规定时才把 Fault 转换为错误域的值。

## 8. 覆盖验证摘要

| 平台/机制 | 样本 | `OsError` | `ExecutionError` | `CommunicationError` | 失败语义待分域 | 正常结果 | Fault | 平台扩展 | `UnclassifiedFailure` | 待验证 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| POSIX 系 + Plan 9 | 108 | 101 | 1 | 0 | 0 | 3 | 0 | 1（EXDEV） | 0 | 2（EPACKSIZE、ESTRPIPE） |
| Windows（Win32/NTSTATUS/HRESULT） | 86 | 1 | — | — | 58 | 23 | 0 | 0 | 2 | 2（ERROR_RETRY、STATUS_BUFFER_TOO_SMALL） |
| Darwin/Fuchsia/seL4/Haiku | 代表性的非穷尽样本 | 未统计 | 未统计 | 未统计 | 未统计 | 未统计 | 未统计 | 未统计 | 未统计 | 待补完整数据集 |

说明：

- POSIX 的 108 样本按本轮修正重算：原 103 个 `OsError` 中，`fork EAGAIN` 移入 `ExecutionError`、`EPACKSIZE` 移入待验证，剩 101；原 4 个正常结果中，`ESTRPIPE` 不是通用 `RetryLater`，移入待验证，剩 3；加 1 个 `ExecutionError`、1 个平台扩展 `EXDEV`、2 个待验证，合计 108。`0` 真正未分类。
- Windows 的 86 = 1 个已确认 `OsError`（`ERROR_NOT_AUTHENTICATED` 映射为 `AuthenticationRequired`）+ 58 个失败语义待分域 + 23 个非失败结果 + 2 个正确 `UnclassifiedFailure`（`E_FAIL`、`ERROR_UNIDENTIFIED_ERROR`）+ 2 个待验证。58 个失败语义尚未完成 `OsError`、`ExecutionError`、`CommunicationError` 分域，不能把它们全部算进 `OsError`。
- `ERROR_NOT_AUTHENTICATED` 的公共表示是 `OsError::AuthenticationRequired`；上层认证 API 可定义自己的错误类型，不进入 OS `OsError`。
- Windows 的 2 个待验证样本必须记录 `VerificationReason`，不能混为一类：

| 样本 | VerificationReason | 说明 |
|---|---|---|
| `ERROR_RETRY` | `CompletionUndetermined` | 官方含义是操作未完成、可重试；是结果还是错误取决于操作契约 |
| `STATUS_BUFFER_TOO_SMALL` | `OperationContractMissing` | 需结合具体 API 判断是错误完成还是大小查询的正常结果 |

`VerificationReason` 的取值固定为：`DomainUndetermined`、`CompletionUndetermined`、`OperationContractMissing`、`NativeMappingMissing`。这些样本不计入已完成覆盖率，也不冒充 `UnclassifiedFailure`。
- `EPACKSIZE` 是 MINIX 协议特定错误（包大小不匹配，过大或过小），`ESTRPIPE` 是 QNX stream 特定错误；二者都不能仅凭错误码归入通用结果，待具体协议与操作契约确认。
- Darwin、Fuchsia、seL4、Haiku 只有代表性样本，没有完整样本数和逐项明细，**不能计算覆盖率，也不能宣称覆盖验证完成**。
- 覆盖表是“表达能力抽查”，不是完整数据集；完整数据集需要按平台、API、错误码、完成语义逐项记录并纳入黄金测试。

结论：**覆盖尚未完成；当前能确认的是失败词表大致够用，真正的风险是把正常结果、fault、执行模型错误塞进 `Err`。**

## 9. 冻结结论与下一步

**暂不冻结 `OsError`，也不宣称覆盖验证完成。**

### 9.1 本轮已落实

| 优先级 | 修订 | 位置 |
|---|---|---|
| P0 | `CreateFile` 的 `CREATE_ALWAYS` 单独映射为 `CreateAlwaysResult::TruncatedExisting`，不再当成 `OpenedExisting` | 附录 A |
| P0 | `ReadFile` 按 ReadSome/ReadExact 分别映射，删除二选一写法 | 第 6 节、附录 A |
| P0 | 异步拆成 `AsyncSubmitResult = Submitted / WouldBlock` 与 `AsyncPollResult = Pending / Ready` | 第 6 节 |
| P0 | 删除全局 `RetryLater`/`Reparse` 映射；`ERROR_RETRY` 由操作契约决定，`STATUS_REPARSE` 默认由 Windows 文件系统处理 | 第 6 节、附录 A |
| P0 | `ERROR_NOT_ALL_ASSIGNED` 映射为 `AdjustTokenPrivilegesResult::NotAllAssigned(adjusted, not_assigned)`，不再用 `Partial` | 第 6 节、附录 A |
| P0 | `StreamError` 不固定为 `OsError`；文件流与设备流归 `OsError`，网络流归 `CommunicationError` | 4.5 |
| P0 | `AuthenticationRequired` 与 `AuthenticationFailed` 正式进入 `OsError`；`ERROR_NOT_AUTHENTICATED` 映射为 `AuthenticationRequired`，统计同步 | 第 5 节、4.5、第 8 节 |
| P0 | 基础语义与可选能力、Domain Error 子集、`UnclassifiedFailure` 规则、映射上下文、`OpenOrCreate` 已在正文闭合 | 2.5、4.5、5.1、7 |

### 9.2 P1 已落实

- `ResourceKind` 移除 `Handle` 与 `Transfer`；Storage 定义为“信息保存能力的可分配容量”，不限定易失性。
- 增加能力依赖表；`Robust Mutex` 明确为可选能力；Directory 改为“命名空间中的层次化容器”。
- `NativeStatus` 改为 `{ native_domain, api, operation_mode, code, subcode, completion }`；`native_domain` 与 Core 错误域区分。
- Fault 的产生主体不再预设为硬件；只有 API 契约明确规定某执行环境事件属于操作失败时，才转换成错误域值。
- 原生映射统一使用 `(platform, api, operation_mode, code, completion)`，旧的简化映射表述已清理。
- Shell 作为可选集成；IPC 归入 Communication。
- Windows 待验证样本记录 `VerificationReason`；待验证只剩 `ERROR_RETRY`、`STATUS_BUFFER_TOO_SMALL`。

### 9.3 冻结前必须完成

1. 写 Core 的 Storage、Device、Protection、Time、Communication 操作契约，从契约推出失败集合、能力存在性和每个操作的结果类型。
2. 补实际映射数据集：平台、API、操作模式、原生错误、完成语义、错误域、待验证原因；先覆盖 Linux、Windows、Darwin。
3. 定义 `ExecutionError`、`CommunicationError` 的 V6 类型；Fault 的运行时机制单独决策。
4. 先实现 Linux 适配器和黄金映射测试，再扩其他平台。
5. 冻结前跑反向测试：已知且语义明确的映射不进入 `UnclassifiedFailure`（通用失败除外）；非失败状态不进入 `Err`；Fault 不进入 `OsError`；`Err` 不跨域包装；结果类型不含 `Failed`。

## 10. 验收条件

| 编号 | 验收条件 |
|---|---|
| V1 | 每个 API 的自动推导错误集满足 API 契约：`E_inferred(f) ⊆ E_allowed(API)` |
| V2 | 每个独立错误域都有自己的未知失败表示 |
| V3 | 不同错误域之间不发生隐式转换 |
| V4 | 所有正常结果都不进入 `Err` |
| V5 | Fault 不进入普通错误传播机制 |
| V6 | `NativeStatus` 不进入公共类型 |
| V7 | 原生映射记录包含平台、API、操作模式、错误码、完成语义 |
| V8 | 未知失败进入对应错误域的 `UnclassifiedFailure` |
| V9 | 待验证样本不计入已完成覆盖率，并记录 `VerificationReason` |
| V10 | 每个操作结果类型都能从具体操作契约推导出来 |
| V11 | 基础语义与可选能力有明确的存在性分类和缺失表达方式 |
| V12 | Domain Error 是主错误域的契约子集，不新增传播域 |
| V13 | 已知但只表达通用失败的原生错误可显式进入 `UnclassifiedFailure` |
| V14 | 原生映射在 API 操作模式上下文下唯一，不脱离 `operation_mode`/`completion` |
| V15 | `OpenOrCreate`、阻塞/非阻塞读取、Wait/Mutex、Size/Metadata 结果类型闭合 |
| V16 | `CreateFile`/`ReadFile` 的完成语义按 API 模式和 EOF 上下文映射，不跨契约混用 |
| V17 | `StreamError` 的归属由底层资源决定，不固定为单一主域 |
| V18 | 异步提交与轮询结果分开，token 生命周期有契约 |
| V19 | `ERROR_NOT_ALL_ASSIGNED` 用 `NotAllAssigned`，认证用公共 `AuthenticationRequired`/`AuthenticationFailed` |
| V20 | `NativeStatus` 携带 `native_domain`、`operation_mode`、`completion` 等完整映射上下文 |

其中 **V1、V2、V5、V8、V11、V12、V16、V17 是冻结前硬性条件**；其余条件也必须全部通过，否则不能宣称覆盖验证完成。

## 附录 A. 代表性映射样本

样本用于说明分类规则，不是完整数据集；完整数据集需按平台与 API 生成并纳入测试。

| 平台/机制 | API/场景（operation_mode） | 原生错误 | 目标语义 | 分类 |
|---|---|---|---|---|
| Linux | `open` | `ENOENT` | `NotFound` | 失败 |
| Linux | `open` | `EACCES` | `AccessDenied` | 失败 |
| Linux | `fork` | `EAGAIN` | `ExecutionError`（执行资源不足，名称待定） | 执行模型错误 |
| Linux | `rename` | `EXDEV` | 平台扩展，不进基础 `OsError` | 平台扩展 |
| FreeBSD | `open` | `ESTALE` | `StaleReference` | 失败，API 相关 |
| MINIX 3 | protocol read/write | `EPACKSIZE` | `InvalidPacketSize` / `BufferSizeMismatch`（协议上下文） | 待验证，操作特定 |
| QNX | stream open | `ESTRPIPE` | 平台特定，不映射为 `RetryLater` | 平台扩展/待验证 |
| QNX | 可重试操作 | `EAGAIN` | 操作契约特定的重试结果（不设全局名） | 操作结果 |
| Plan 9 | `open` | `"file does not exist"` | `NotFound` | 失败，字符串 |
| Windows | OS 认证 API | `ERROR_NOT_AUTHENTICATED` | `OsError::AuthenticationRequired` | 失败 |
| Windows | `CreateFile` | `ERROR_FILE_NOT_FOUND` | `NotFound` | 失败 |
| Windows | `CreateFile`（`OPEN_ALWAYS`，文件已存在） | `ERROR_ALREADY_EXISTS` | `OpenOrCreateResult::OpenedExisting` | 成功附带状态 |
| Windows | `CreateFile`（`CREATE_ALWAYS`，文件已存在） | `ERROR_ALREADY_EXISTS` | `CreateAlwaysResult::TruncatedExisting` | 成功附带状态，且文件被截断 |
| Windows | `CreateFile`（`CREATE_NEW`，文件已存在） | `ERROR_FILE_EXISTS` | `Err(AlreadyExists)` | 失败 |
| Windows | `ReadFile`（ReadSome，偏移已在/超过 EOF） | `ERROR_HANDLE_EOF` 或成功零字节 | `BlockingReadSomeResult::EndOfStream` | 操作结果 |
| Windows | `ReadFile`（ReadSome，从 EOF 前开始、跨 EOF） | 成功，返回实际字节数 | `BlockingReadSomeResult::Data(bytes)` | 操作结果 |
| Windows | `ReadFile`（ReadExact，从 EOF 前开始、跨 EOF） | 成功，返回实际字节数 | `BlockingReadExactResult::EndOfStream(bytes)` | 操作结果 |
| Windows | `ReadFile`/`WriteFile` 发起异步操作 | `ERROR_IO_PENDING` | `Pending` | 操作结果 |
| Windows | `GetOverlappedResult`（`bWait = FALSE`，未完成） | `ERROR_IO_INCOMPLETE` | `Pending` | 操作结果 |
| Windows | `WaitForSingleObject` | `WAIT_TIMEOUT` | `WaitResult::TimedOut` | 操作结果 |
| Windows | `AdjustTokenPrivileges` | `ERROR_NOT_ALL_ASSIGNED` | `AdjustTokenPrivilegesResult::NotAllAssigned(adjusted, not_assigned)` | 成功附带状态，adjusted 可为空 |
| Windows | NTSTATUS | `STATUS_BUFFER_OVERFLOW` | 操作特定的 `Partial` | 操作结果 |
| Windows | NTSTATUS | `STATUS_END_OF_FILE` | `EndOfStream` | 操作结果 |
| Windows | HRESULT | `E_PENDING` | `Pending` | 操作结果 |
| Windows | HRESULT | `E_FAIL` | `UnclassifiedFailure` | 已知通用失败，允许显式未归类 |
| Darwin | `open` | `ENOENT` | `NotFound` | 失败 |
| Darwin | Mach | `KERN_INVALID_ARGUMENT` | `InvalidArgument` | 失败 |
| Darwin | NSError | `NSFileReadCorruptFileError` | `DataCorrupted` | 失败 |
| Fuchsia | `zx_channel_read` | `ZX_ERR_SHOULD_WAIT` | `WouldBlock` | 操作结果 |
| Fuchsia | `zx_handle_close` | `ZX_ERR_BAD_HANDLE` | `InvalidReference` | 失败 |
| seL4 | `seL4_InvalidCapability` | 子码 | `InvalidReference` / `InsufficientAuthority` | 失败，需子码 |
| seL4 | `CapFault` | Fault | `Fault` | Fault |
| Haiku | `open` | `B_ENTRY_NOT_FOUND` | `NotFound` | 失败 |
| Haiku | `read`（需确认阻塞/非阻塞契约） | `B_PARTIAL_READ` | `ReadSome::Data` 或 `NonBlockingReadExact::Partial` | 待操作契约确认 |
| Haiku | `read` | `B_WOULD_BLOCK` | `WouldBlock` | 操作结果 |
| OSStatus | 参数错误 | `paramErr` | `InvalidArgument` | 失败 |
| OSStatus | EOF | `eofErr` | `EndOfStream` | 操作结果 |

## 11. 决策基线（2026-12-06）

本节是一次架构评审的结论，**取代 §4.4 的"待决策"、§9 的冻结结论与 §9.3 的待办顺序**；其余章节保持不变，
作为本节的背景与判据。文中 P1–P20 对应 `docs/superpowers/plans/2026-12-06-os-pending-decisions.md` 的编号。

> 状态勘误：本文开头的状态行自 2026-12-04 起即为"覆盖验证**尚未完成**，暂不冻结"，不是"已完成"。
> 评审记录中"原文档写的是覆盖完成"一句与文件内容不符；本节按文件的真实状态继续。

### 11.1 总体：三个传播域 + 两个非传播机制

| 名称 | 地位 | 承载 |
|---|---|---|
| `OsError` | 传播域 | OS 资源与保护操作的终态失败 |
| `ExecutionError` | 传播域 | 执行组织、调度、同步操作的终态失败 |
| `CommunicationError` | 传播域 | 通信端点、连接、消息操作的终态失败 |
| `Outcome` | 非传播 | 操作完成状态与正常结果（结果类型） |
| `Fault` | 非传播 | 执行环境的异常事件与其处理通道 |

规则：

1. **错误域由操作契约决定**，不由原生错误码、平台名或系统调用名决定。
2. 三个域之间**不做隐式转换**。
3. 适配顺序固定：先确定操作语义，然后判断完成状态，最后映射错误。
4. 域是 OS 的词汇表，V6 的错误传播只是承载它的语言机制，两者不合并为一套类型。

### 11.2 P1 Fault

Fault 由**执行环境**统一分发，处理策略由该环境中的 Fault Handler 决定，底层负责实际恢复。

| 参与者 | 职责 |
|---|---|
| 产生主体 | 硬件、虚拟执行环境、运行时、OS 服务均可产生 |
| 检测与归一化 | 执行适配层把不同来源归一化为内部 Fault 事件 |
| 处理主体 | Execution Environment 的 Fault Dispatcher |
| 底层恢复主体 | 内核、虚拟机监控器、HAL 或运行时，按执行机制实施恢复 |
| 恢复策略决定者 | 注册的 Fault Handler 或执行环境策略 |

恢复动作四种：`Resume`（从故障点恢复）、`Retry`（重新执行该操作）、`Terminate`（终止当前执行主体）、
`Propagate`（上报上级执行环境）。

- 只有执行机制明确支持恢复时才允许 `Resume`。
- `Retry` 必须有重试安全性保证，不能默认重复执行。
- 无处理器、处理器拒绝恢复或恢复失败时，由执行环境执行终止策略。
- Fault **不自动**转换为三个错误域中的任何一个。
- 公共 OS API 不暴露 Fault。

不采用"内核统一决定所有恢复策略"：内核可以实施底层修复，但不能替运行时决定程序的恢复语义。

### 11.3 P2 ExecutionError

```text
ExecutionError =
    ResourceExhausted(ExecutionResourceKind)
  | LimitExceeded(ExecutionLimitKind)
  | InvalidReference
  | InsufficientAuthority
  | InvalidProgram
  | Deadlock
  | InvalidState
  | Unsupported
  | UnclassifiedFailure
```

后三个变体（`InvalidReference`、`InsufficientAuthority`、`InvalidProgram`）来自 Windows 样本对账
（§12.2）：E07 的无效等待对象、E04 的进程创建权限不足、E09 的非法可执行映像。它们是执行域的语义，
不能借用 `OsError` 的同名变体。

`ExecutionLimitKind` 增加 `SyncCount`：信号量的计数上限不属于进程、线程、并发、预算中的任何一类
（证据 E06，`ERROR_TOO_MANY_POSTS`）。

- `Deadlock` 只出现在契约承诺检测死锁的操作中，不要求所有环境实现全局死锁检测。
- `TimedOut`、`Cancelled`、`Interrupted` 不进入基础集合：

| 情况 | 表达 |
|---|---|
| 等待期限到达 | `WaitResult::TimedOut` |
| 取消请求成功完成 | 该操作的 `Cancelled` 结果 |
| 操作被中断且可重新尝试 | `Retry` 或契约规定的中断结果 |
| 确认发生死锁 | `ExecutionError::Deadlock` |
| 锁所有者死亡但锁已取得 | `MutexAcquireResult::AcquiredAbandoned` |

`fork EAGAIN` 归入 `ExecutionError::ResourceExhausted(ProcessSlot)`，不是
`OsError::ResourceExhausted(Storage)`。

未知失败使用**不携带原生状态**的公共 `UnclassifiedFailure`。

### 11.4 P3 CommunicationError

```text
CommunicationError =
    ConnectionRefused
  | ConnectionTimedOut
  | Unreachable
  | Disconnected
  | PeerClosed
  | MessageTooLarge
  | InvalidMessage
  | InvalidArgument
  | InvalidReference
  | InvalidState
  | Conflict
  | ResourceExhausted(CommunicationResourceKind)
  | Unsupported
  | UnclassifiedFailure

CommunicationResourceKind = EndpointSlot | ConnectionSlot | Buffer | QueueEntry
```

增量依据（§12.2）：`Unreachable`（C02/C03）、`InvalidState`（C12/C13）、`InvalidArgument`（C06）、
`InvalidReference`（C09）、`Conflict`（C05）、`ResourceExhausted(Buffer|EndpointSlot)`（C08/C11）。
`CommunicationResourceKind` 由实际端点契约封闭，不能从 Winsock 错误码照抄。

| 变体 | 语义 |
|---|---|
| `ConnectionRefused` | 对端或服务拒绝建立连接 |
| `ConnectionTimedOut` | 连接建立操作超过期限 |
| `Disconnected` | 已建立的通信关系意外断开 |
| `PeerClosed` | 对端正常关闭通信关系 |
| `MessageTooLarge` | 消息超过通信契约允许的最大尺寸 |
| `InvalidMessage` | 消息不满足协议或消息结构契约（含包尺寸不符合协议的情形） |
| `Unreachable` | 网络或目标主机不可达（C02、C03） |
| `InvalidArgument` | 地址、参数或模式不被接受（C06） |
| `InvalidReference` | 端点/套接字引用无效（C09） |
| `InvalidState` | 端点状态不允许该操作，如未连接即发送、已关闭仍发送（C12、C13） |
| `Conflict` | 本地地址或名称已被占用（C05） |
| `ResourceExhausted(kind)` | 端点槽位、连接槽位、缓冲区或队列项耗尽（C08、C11） |
| `Unsupported` | 通信操作或能力不受当前实现支持 |
| `UnclassifiedFailure` | 无法归类的通信域失败 |

- 等待连接事件超时用 `WaitResult::TimedOut` 表达；建立连接操作超时用 `ConnectionTimedOut` 表达，两者不合并。
- 通信域的能力缺失由**本域**的 `Unsupported` 承载，不得包装为 `OsError::Unsupported`。
- 评审后修正：不新增 `InvalidMessageSize`；`EPACKSIZE` 归入 `InvalidMessage`。只有能确定"超过尺寸上限"时才用
  `MessageTooLarge`。

### 11.5 P4 三套 kind

```text
ResourceKind = Storage | Device                              // OS 资源

ExecutionResourceKind = ProcessSlot | ThreadSlot | ExecutionContext | ComputeCapacity
ExecutionLimitKind    = ProcessCount | ThreadCount | Concurrency | ComputeBudget | SyncCount

CommunicationResourceKind = EndpointSlot | ConnectionSlot | Buffer | QueueEntry

LimitKind = Size | Count | NameLength | Depth | Rate          // OS 限制
```

Memory 是 Storage 的派生抽象，因此：显式存储分配失败时返回 `OsError::ResourceExhausted(Storage)`；
创建执行主体失败且契约请求的是执行槽位时返回 `ExecutionError::ResourceExhausted(ProcessSlot)`。
**判定依据是契约请求的资源，不是底层实际的资源种类。**

### 11.6 P5 分域算法

映射键固定为 `(platform, api, operation_mode, native_code, completion)`，`operation_mode` 与 `completion`
不得省略。判定顺序：

1. 该 API 是否真的返回失败；
2. 是否属于正常结果；
3. 是否属于 Fault；
4. 确定操作契约所属领域；
5. 在该领域内寻找语义对应的变体；
6. 无法映射时返回所属域的 `UnclassifiedFailure`。

| 操作语义 | 错误域 |
|---|---|
| 文件、存储、设备资源操作 | `OsError` |
| 资源授权、保护操作 | `OsError` |
| Process、Thread、Scheduling、Synchronization | `ExecutionError` |
| Endpoint、Connection、Message、Protocol | `CommunicationError` |
| 硬件或执行异常 | Fault |
| 正常完成状态 | Outcome |

同一原生码在不同 `operation_mode` 下可以落在不同域。

### 11.7 P6 两个 Windows 状态与验证状态取值

`ERROR_RETRY`：操作未完成且契约保证重试安全时，该操作的结果是 `Retry`；已产生不可重复副作用时，不能是
`Retry`；完成状态无法确定时，保留待验证记录。

`STATUS_BUFFER_TOO_SMALL`："调用者缓冲区不足、操作未完成、无不可逆副作用、可获知所需容量"同时成立时，
是 `BufferTooSmall(required)` 结果；否则按契约判定失败语义，不机械映射为 `InvalidArgument`。

验证状态取值固定为：`Verified`、`BlockedByMissingContract`、`VerifiedAsOutcome`、`VerifiedAsError`。
覆盖率报告必须同时列出阻塞样本，不得通过排除它们抬高覆盖率。

### 11.8 P7 三个特殊样本

| 样本 | 决策 | 理由 |
|---|---|---|
| `EPACKSIZE`（MINIX） | `CommunicationError::InvalidMessage` | 协议包尺寸不合约，非终态资源失败 |
| `ESTRPIPE`（QNX） | 平台扩展，暂不进基础集合 | QNX STREAMS 特定，须结合具体契约 |
| `B_PARTIAL_READ`（Haiku） | `Outcome::Partial(transferred)` | 部分读取是结果，且必须携带实际完成量 |

否决"三者统一归 `InvalidData`"。

### 11.9 P8 平台扩展（如 EXDEV）

不增加 `OsError::CrossDevice`。适配层保存原生诊断；基础 API 不暴露。若将来定义高级跨存储移动 API，
可把跨 provider 设计成该 API 的显式结果（如 `RequiresCopy`）；契约要求原子重命名时，**不得返回假成功掩盖
无法满足的原子性**。不新增第四域，也不为单个平台的码增加公共变体。

### 11.10 P9 Domain Error：默认 C

第一版公共 API 不使用 B（可转换领域 enum），文件与设备错误直接用 `OsError`，进程与线程错误直接用
`ExecutionError`，通信错误直接用 `CommunicationError`。领域错误只是主域的受约束子集，不是新传播域。

未来若引入 B，必须：只含主域已有语义、转换显式、不跨域隐式转换、编译器推导使用规范化后的主域身份。

### 11.11 P10 混合流的主域

主域在**流构造时**确定并保持整个生命周期；依据是流代表的语义资源，不是传输协议。

| 流 | 主域 |
|---|---|
| 普通文件流、设备流、网络文件系统上的文件流、以文件接口呈现的远程存储流 | `OsError` |
| 网络 Socket 流、通信端点代理流 | `CommunicationError` |

即"实现路径不改变公共抽象的错误身份"。同时需要两种独立错误域的混合资源，应提供独立视图或分层 API，
不得把两类错误动态混装进一个 `StreamError`。

### 11.12 P11 能力缺失

默认方式：可选能力用**运行期查询**，强制能力用**编译期约束**，无法预先排除的操作用 `Unsupported`。

| 情况 | 选择 |
|---|---|
| 所有合法实现必须提供 | 编译期约束 |
| 平台间存在差异的可选能力 | 运行期查询 |
| 具体对象支持情况不同 | 运行期查询 |
| 查询与执行之间可能变化 | `Unsupported` |
| 某种配置组合不受支持 | `Unsupported` |

逐 API：Storage 基础操作=编译期；Device 特定操作=运行期；Protection 基础授权=编译期，特定授权方式=运行期；
Clock=运行期；Communication Endpoint=运行期；Process Spawn=运行期；Shell=运行期；Random Source=运行期。

能力查询显示不存在时，不要求调用者再用一次必然失败的操作确认；但查询后能力若变化，实际操作仍可返回
所属域的 `Unsupported`。

### 11.13 P12 spawn 与 shell

模块：`core.execution.process` 与 `core.platform.shell`，都不进基础 `core.os`。

- `process.spawn(spec) -> ProcessHandle`，`spec` 至少包含 executable、arguments、environment、
  workingDirectory、standardInput、standardOutput、standardError。错误属 `ExecutionError`；若过程涉及独立文件
  资源操作，允许 V6 推导出 `OsError`，不强行转成执行错误。
- `shell.execute(script, options)`：可选平台集成。禁止 `spawn` 退化为 shell、禁止偷偷替换解释器、禁止把
  shell 命令串当 executable 参数、禁止把 shell 解析语义混入 `spawn`。能力经运行期查询发现。

### 11.14 P13 随机：算法与熵源分离

| 对象 | 归属 | 失败语义 |
|---|---|---|
| 确定性随机生成器（`uniformInt`、`seed`） | `core.random`，通用抽象，不属于 OS 基础模型 | 正常结果 |
| 系统熵源 | `core.platform.entropy`，平台扩展 | 无熵源=能力查询不存在；暂不可用=`OsError::Unavailable`；接口不支持=`OsError::Unsupported` |

普通 PRNG 不获得 OS 错误集合。

### 11.15 P14 时钟

`clock.monotonic()`、`clock.wall()`；能力发现用 `clock.monotonicCapability()`、`clock.wallCapability()`。
无单调时钟时能力查询返回不存在；时钟服务暂不可用时返回 `OsError::Unavailable`；要求的能力不受支持时返回
`OsError::Unsupported`（仅用于无法预先查询或能力已变化的情形）。

`monotonic` 不得返回伪造时间，也不得退化为 wall clock；两者语义不同，不可互替。

### 11.16 P15 诊断上下文

显式上下文，不用线程局部变量、不用全局 last-error：

```text
AdapterContext { diagnostics: DiagnosticSink }
DiagnosticRecord { operationId, domain, api, nativeCode, subcode, completion }
```

- 每次操作一个唯一 `operationId`；异步操作把诊断上下文随 token 传递。
- 公共 `UnclassifiedFailure` **不带** `NativeStatus`（修正原文档中 `UnclassifiedFailure(NativeStatus)` 的写法）。

### 11.17 P16 异步 token

单所有者、不可复制、终态消费。状态机：

```mermaid
stateDiagram-v2
    [*] --> Submitted
    Submitted --> Pending
    Submitted --> Completed
    Pending --> Pending: Poll
    Pending --> CancellationRequested: Cancel
    CancellationRequested --> Pending: StillRunning
    Pending --> Completed
    Pending --> Cancelled
    CancellationRequested --> Completed: CompletionWinsRace
    CancellationRequested --> Cancelled
    Completed --> [*]
    Cancelled --> [*]
```

1. 所有权：不可复制、不可交给多个消费者、可移动、每个异步操作一个有效 token。
2. 重复轮询：允许；未完成返回 `Pending(token)`，已完成返回 `Completed(value)` 并消费 token；终态不可再轮询。
3. 取消是请求而非保证；正常完成可以胜出。
4. 丢弃未完成 token 时执行环境必须请求取消并清理底层操作。
5. 结果只能被消费一次。

V18 需覆盖：重复 poll、多次 cancel、cancel 与 complete 竞争、token 移动、token 丢弃、终态重复消费、
已失效 token、完成后底层资源释放。

### 11.18 P17 目录枚举

```text
DirEntryResult = Item(DirectoryEntry) | EndOfIteration
```

删除公共名称 `NoMoreItems`。最后一项仍是 `Item`，下一次调用返回 `EndOfIteration`；单个结果不得同时表达两者。
原生的 `ERROR_NO_MORE_ITEMS`、`STATUS_NO_MORE_FILES` 映射到 `EndOfIteration`。

### 11.19 P18 打开系列

```text
openExisting(path, access, options) -> FileHandle
openOrCreate(path, access, options) -> OpenOrCreateResult
createAlways(path, access, options) -> CreateAlwaysResult
createNew(path, access, options)    -> FileHandle

OpenOrCreateResult  = Opened(FileHandle) | Created(FileHandle)
CreateAlwaysResult  = Created(FileHandle) | Truncated(FileHandle)
```

`OpenResult` 这一没有信息增量的单变体枚举删除。

| API | 文件存在 | 文件不存在 |
|---|---|---|
| `openExisting` | 打开 | `Err(NotFound)` |
| `openOrCreate` | `Opened` | `Created` |
| `createAlways` | `Truncated` | `Created` |
| `createNew` | `Err(AlreadyExists)` | `Created` |

- `AlreadyExists` **只**出现在要求目标原先不存在的独占创建中。
- `openOrCreate` 必须用原子性的打开或创建语义解决竞争，不能"先查存在再创建"。
- `createAlways` 允许存在时截断。
- 其余失败由 Storage 契约推导，不手工复制错误列表。

### 11.20 P19 print / println

统一使用不可返回的 `runtime.abort(reason)`，不用 panic 代替。出口规则：

| 入口 | 行为 |
|---|---|
| `print` / `println` 写入失败 | `runtime.abort` |
| `main` 存在未处理错误 | `runtime.abort` |
| 正常返回 | 正常结束 |

- `print` 内部处理写入失败，不返回给每个调用点；捕获到的 `OsError` 作为终止原因。
- 中止不可被普通 `catch` 捕获；已写出的部分不回滚。
- `print` 的契约写在标准库 I/O 契约中，不塞进基础 OS 错误定义。
- 因为错误在函数内处理，`print` 不再向调用者的自动错误集贡献 `OsError`。

### 11.21 P20 平台覆盖与冻结

不允许仅凭 Linux 数据集冻结。

| 平台 | 冻结前 | 后续 |
|---|---|---|
| Linux | 完整契约、适配器、黄金映射 | 持续维护 |
| Windows | 58 个失败样本逐项分域 + 反向测试 | 扩 API 覆盖 |
| Darwin | 基础映射数据集 + 契约验证 | 扩 API 覆盖 |
| Fuchsia | 代表性状态/能力/映射验证 | 完整数据集 |
| seL4 | Capability、Fault、通信映射验证 | 完整数据集 |
| Haiku | 部分读写、存储、设备映射验证 | 完整数据集 |

顺序：先做 Linux 适配器，再做 Linux 黄金映射，然后做 Windows 与 Darwin 基础验证，接着做
Fuchsia、seL4、Haiku 特殊语义，反向测试通过后冻结。冻结后平台扩展不得自行增加公共变体。

区分两件事：**错误模型冻结**（语义、类型、契约、跨平台规则闭合）与**平台适配完成**（某平台实现并测试）。
V9 覆盖率声明必须写明平台范围、API 范围、样本总数、已验证数与阻塞数；代表性样本不得描述成完整覆盖，
未处理样本不得从统计中悄悄删除。

### 11.22 本次决策导致的文档修改清单

| 原文 | 修改 |
|---|---|
| `UnclassifiedFailure(NativeStatus)` | 改为无载荷 `UnclassifiedFailure` |
| `ResourceKind` | 保留 `Storage`/`Device` |
| 执行资源/限制 | 新增 `ExecutionResourceKind`、`ExecutionLimitKind` |
| `ExecutionError` | 补全变体（§11.3） |
| `CommunicationError` | 补全变体（§11.4） |
| `EPACKSIZE` 的命名 | 归 `CommunicationError::InvalidMessage`，不新增 `InvalidMessageSize` |
| `NoMoreItems` | 统一为 `EndOfIteration` |
| `OpenResult` | 删除单变体枚举 |
| Random Source | 拆为随机算法与系统熵源 |
| Clock | 增加运行期能力查询 |
| `NativeStatus` | 使用显式诊断上下文（§11.16） |
| 异步 token | 单所有者和终态消费（§11.17） |
| `print`/`println` | 统一 `runtime.abort`（§11.20） |

### 11.23 仍不能宣称完成的事项

1. **Windows 58 个失败样本**：需要完整清单，逐项填写
   `platform, api, operation_mode, native_code, completion, semantic_domain, semantic_error,
   verification_status, verification_reason`。本次只给了分类规则。
2. **操作契约**：至少 Storage、Device、Protection、Time、Communication、Execution（Execution 是新增执行层契约，
   不因不属基础 OS 而省略）。
3. **特殊样本的契约依据**：`ERROR_RETRY`、`STATUS_BUFFER_TOO_SMALL`、`ESTRPIPE`、`EPACKSIZE`（实际 TCP/IP
   操作模式）、`B_PARTIAL_READ`（完成量的获取方式）。

这些是契约与数据层面的阻塞，**不再是等待架构方向选择的问题**。

### 11.24 下一步

1. 把本节作为新的决策基线，据此编写 Storage、Execution、Communication、Protection、Time 操作契约；
2. 契约完成后，在标准库中实现 `OsError`、`ExecutionError`、`CommunicationError` 与各操作结果类型；
   错误词汇与不依赖句柄的结果类型已实现为 `src/stdlib/os/`（`os_error.cr`、`os_result.cr`、`os_storage.cr`）（2026-12-06）；
3. 按 §11.21 的顺序做 Linux 适配器与黄金映射，再扩展其余平台。

## 12. 证据补充（2026-12-06 研究稿）：Windows 58 条样本与六领域契约

证据**不自动构成决策**。证据文件：

- [core-os-operation-contracts.md](core-os-operation-contracts.md)：六领域操作契约草案、闭合矩阵、五个特殊样本的判定
- [data/windows-error-samples.csv](data/windows-error-samples.csv)：58 条 Windows 失败样本（`win-failure-corpus-r1`）

### 12.1 样本与验证状态

| 操作域 | 条数 |
|---|---:|
| Storage | 16 |
| Device | 8（全部 `contract_required`） |
| Protection | 7 |
| Time | 2 |
| Communication | 16 |
| Execution | 9 |
| 合计 | 58 |

验证状态：`verified_api` 27、`verified_code_semantics` 21、`contract_required` 10。
这 58 条是**重新选取**的可复现语料（`sample_origin=reconstructed_r1`），不声称与旧摘要中未提供的原始
58 条逐项相同；旧 86 条统计在原始清单找回前不与此数据集合并报告。

### 12.2 证据对 §11 词表的增量（已于 2026-12-06 补齐）

CSV 中实际出现的错误值要求以下增量，**已全部写入 §11.3、§11.4、§11.5**：

| 域 | 增量 | 证据样本 |
|---|---|---|
| `ExecutionError` | `InvalidReference` | E07（`WAIT_FAILED`+`ERROR_INVALID_HANDLE`） |
| `ExecutionError` | `InsufficientAuthority` | E04（`CreateProcessAsUserW`） |
| `ExecutionError` | `InvalidProgram` | E09（`ERROR_BAD_EXE_FORMAT`） |
| `ExecutionError` | `LimitExceeded` 需要一个能表达"信号量计数上限"的 kind | E06（`ERROR_TOO_MANY_POSTS`），现有 `ExecutionLimitKind` 只有 ProcessCount/ThreadCount/Concurrency/ComputeBudget |
| `CommunicationError` | `Unreachable` | C02、C03 |
| `CommunicationError` | `InvalidState` | C12、C13 |
| `CommunicationError` | `InvalidArgument` | C06 |
| `CommunicationError` | `InvalidReference` | C09 |
| `CommunicationError` | `Conflict` | C05 |
| `CommunicationError` | `ResourceExhausted(CommunicationResourceKind)`，新增 `CommunicationResourceKind`（至少 `EndpointSlot`、`ConnectionSlot`、`Buffer`、`QueueEntry`） | C08（`Buffer`）、C11（`EndpointSlot`） |

`OsError` 侧**没有**增量：CSV 中 33 条 `OsError` 样本用到的变体全部已在 §5 词表内。

### 12.3 与 §11 直接冲突、需要裁决的点

| 冲突 | §11 现状 | 证据要求 | 影响 |
|---|---|---|---|
| `BufferTooSmall` 是否携带 `required` | **已裁决**：`BufferTooSmall(required: int?)` —— 带载荷，容量未知时载荷为空 | `STATUS_BUFFER_TOO_SMALL` 不提供所需容量；`ERROR_INSUFFICIENT_BUFFER` 用 `lpBytesReturned=0` 表示无数据写入 | §6 结果类型已改。文件元数据改用固定形状 `StorageMetadata`，**不再**使用该结果；它保留给设备控制这类变长输出 |
| `ExecutionLimitKind` 是否含同步计数 | **已裁决**：新增 `SyncCount` | E06 需要"信号量计数"上限 | §11.3、§11.5 已改 |
| 三段式 `Err` 的载荷 | §11.1 声明三个传播域 | 证据要求三域都能出现在 `Err` | 见 §12.4，模型层必须先能区分同名变体 |
| `ERROR_NOT_ALL_ASSIGNED` | 原 §6 作为 `AdjustTokenPrivilegesResult::NotAllAssigned` | 研究稿强调它是 BOOL 成功 + 部分调整状态 | 保持结果类型；不得记成函数失败 |
| HRESULT 判定 | 未写 | `S_FALSE` 是成功 | 适配层规则：不得用 `hr != S_OK` 判断失败 |
| `WAIT_IO_COMPLETION` | 未列 | 等待结果之一 | 加入 `WaitResult` 家族，不入 `ExecutionError` |

### 12.4 模型层后果：错误效果集必须区分"同名变体"

三个域中**同名变体大量重叠**：`InvalidState`、`InvalidReference`、`Unsupported`、`UnclassifiedFailure`、
`ResourceExhausted` 同时存在于两个或三个枚举里。

当前效果模型（`src/compiler/model.cr` 的 `EffectMember.constructor: int?`）只用**一个驻留名下标**标识构造器。
若把三个错误域放进同一个 `Err` 的类型与效果集，`OsError::Unsupported` 与 `ExecutionError::Unsupported`
将得到同一个身份，后果是：

- `catch | ExecutionError::Unsupported =>` 会把 `OsError::Unsupported` 一起去掉（**过度减法**）；
- 错误摘要会把不同域的错误合并成一个成员；
- 模式覆盖与减法无法表达"只处理某一个域的某个变体"。

**已裁决（2026-12-06）：构造器身份是名义的 `(声明符号, 变体名)`，不是变体名。**

理由：变体名只在自己的枚举内唯一；三个错误域故意共享 `Unsupported`、`InvalidState`、`InvalidReference`、
`ResourceExhausted` 等名字。用名字做身份会让 `catch | ExecutionError::Unsupported =>` 连
`OsError::Unsupported` 一起减掉，而这是**过度减法**——把未处理的错误当成已处理。

实现（已完成）：

| 位置 | 改动 |
|---|---|
| `EffectMember.constructor` | `int?` 改为 `ConstructorRef?`，`ConstructorRef = <declaration, variant>` |
| `VariantDomain` | 增加 `declaration`，`coversVariants` / `addVariant` / `findVariant` 按 `(declaration, name)` 比较 |
| `RowConstraint::Lacks` | 载荷改为 `ConstructorRef` |
| `summary.cr` | 限定路径 `Enum::Variant` 经 `findSymbolInChain` 解析到枚举**声明符号**；解析不到或非枚举类型时取 `Top`（宁可不减，不可错减） |
| 指纹 | 构造器打印 `c.<declaration>.<variant>`，变体域打印 `declaration.name/payloadCount` |

由此产生的规则：**身份由声明决定，不由文本决定**。同名枚举在不同模块中是不同的声明，因而不会互相覆盖；
未限定变体模式覆盖域为 `Top`（其枚举来自被匹配值的类型，该阶段不可知）。

### 12.5 本节不构成决策

研究稿明确：P1–P20 与本文的契约草案都不是用户确认的决策。§12.2 与 §12.3 的增量需要逐条裁决后，
才能写进 §11 的 `ExecutionError`、`CommunicationError` 与结果类型定义。
