# OS 抽象与错误模型：待决策清单

> 用途：把 `docs/maintainer/design/core-os-abstraction-and-error-model.md`（2026-12-04，决策草案，
> 覆盖验证未完成、暂不冻结）里**尚未决定**的部分单独列出，便于交给另一个 AI 做方案分析。
> 本文不新增决策，只整理问题、约束与影响。

## 一、背景与状态

- 该设计文档是草案：`OsError` 词表"大致够用"但**覆盖验证未完成**，因此**暂不冻结**。
- 冻结前必须完成：写各领域操作契约 → 由契约推出失败集合/能力存在性/结果类型；补实际映射数据集
  （Linux/Windows/Darwin 起步）；定义 `ExecutionError`/`CommunicationError`；先落 Linux 适配器与黄金映射；
  跑反向测试。
- 冻结验收条件 V1–V20 见原文档 §10，其中 V1、V2、V5、V8、V11、V12、V16、V17 为硬性条件。

## 二、已定事项（不要重新讨论）

| 编号 | 已定内容 |
|---|---|
| D1 | 错误、结果、fault 分三层；`WouldBlock`/`Pending`/`Partial`/`EndOfStream` 是操作结果，不是错误 |
| D2 | 三个传播域：`OsError`、`ExecutionError`、`CommunicationError`；领域错误是子集，不新增第四域 |
| D3 | `NativeStatus` 只在适配层私有诊断，不进入公共错误类型 |
| D4 | 原生错误码不进入公共类型；未知失败进所属域的 `UnclassifiedFailure` |
| D5 | 错误集由 V6 自动推导，不新增 `throws`、不用显式泛型 Result |
| D6 | 能力缺失可用三种方式表达（编译期约束/运行期查询/返回 `Unsupported`），每个契约须写明用哪种 |
| D7 | `StreamError` 主域由底层资源决定：文件/设备流→`OsError`，网络流→`CommunicationError` |
| D8 | Shell 不属于基础 OS API；`spawn` 与 `shell` 是不同抽象 |
| D9 | 公共 OS API 暂不暴露 Fault；Fault 不自动转 `Err` |
| D10 | `print`/`println` 失败采用"中止"策略（本次会话决定，需落到契约文档） |

> **2026-12-06 更新**：P1–P20 的架构选择已给出，正式基线写在
> `docs/maintainer/design/core-os-abstraction-and-error-model.md` 的 §11。本文件保留为问题记录；
> 每项的状态与剩余工作见 §六。

## 三、待决策项（原始记录）

### P1 Fault 的机制（原文档 §4.4 明标"待决策"）

- **问题**：Fault 的产生主体、处理主体、恢复语义分别由谁负责。
- 待定三点：
  1. 产生主体：硬件 / 运行时 / OS 服务；
  2. 处理主体：内核 / 运行时 / 执行环境；
  3. 恢复语义：恢复、重试、终止、上报分别由谁决定。
- **约束**：V6 只有 `Ok`/`Err` 两种函数完成状态，Fault 不是第三种；Fault 不进入普通错误传播（V5）。
- **影响**：决定执行环境的运行时机制（§9.3-3 "Fault 的运行时机制单独决策"），也决定适配层能报告什么。

### P2 `ExecutionError` 的 V6 类型定义

- **问题**：只有域，没有变体表；未知失败如何表示（V2 要求每个域有自己的未知失败表示）。
- **已知线索**：`fork EAGAIN` → 执行资源不足（**变体名称待定**）；`Deadlock`、`TimedOut`/`Cancelled`
  归 `ExecutionError` 或操作结果；`WaitResult::TimedOut`、`MutexAcquireResult::AcquiredAbandoned` 用它。
- **待定**：变体集；执行模型资源不足用 `ResourceExhausted(<kind>)` 还是自有变体；变体命名。

### P3 `CommunicationError` 的 V6 类型定义

- **问题**：同上；`ConnectionRefused`/`Disconnected`/`PeerClosed`/`MessageTooLarge`/`InvalidMessage`
  是仅有的线索。
- **待定**：变体集；未知失败表示；通信能力缺失时是 `Unsupported`（`OsError`）还是通信域错误
  （涉及 V12 不跨域）。

### P4 `ResourceKind` / `LimitKind` 的封闭集合

- **问题**：原文档要求冻结前封闭，但执行模型资源（进程/线程/计算能力）是否需要一个 kind，尚未定。
- **现状**：`ResourceKind = Storage | Device`；`LimitKind = Size | Count | NameLength | Depth | Rate`。
- **待定**：`ExecutionError` 的资源不足是否需要独立的 kind 集合（避免与 OS 资源 kind 混用）；
  "内存不足"映射为 `ResourceExhausted(Storage)` 是否可接受（Memory 被视为 Storage 的一种形态）。

### P5 Windows 58 个失败样本的分域

- **问题**：58 个失败语义尚未分到 `OsError`/`ExecutionError`/`CommunicationError`，因此不能把它们
  全部算进 `OsError`。
- **待定**：逐项分域，并给出映射理由；涉及"同一原生码在不同 operation_mode 下不同域"的规则细化。

### P6 `ERROR_RETRY` 与 `STATUS_BUFFER_TOO_SMALL`

- **问题**：两者标为待验证，`VerificationReason` 分别是 `CompletionUndetermined` 与
  `OperationContractMissing`。
- **待定**：需要具体操作契约来判定它们是**结果**还是**错误**；在契约缺失时如何记录而不计入覆盖率。

### P7 操作特定样本：`EPACKSIZE`、`ESTRPIPE`、`B_PARTIAL_READ`

- **问题**：分别属 MINIX 协议、QNX stream、Haiku read，均待操作契约确认。
- **待定**：归入操作结果 / 平台扩展 / 基础 `OsError` 的哪一种；若归 `OsError`，是否等价于 `InvalidData`。

### P8 平台扩展（如 `EXDEV`）在 V6 中的表达形式

- **问题**：`EXDEV` 已定"不进基础 `OsError`"，但"平台扩展"在类型上如何出现未定。
- **待定**：是独立错误类型、结果类型，还是不暴露给公共 API（仅诊断）。

### P9 Domain Error 的实现方式选择（C 默认 / B 可选）

- **问题**：每个领域选 C（直接用主域类型）还是 B（定义可转换的领域 enum）。
- **待定**：是否允许公共 API 提供 B 形式；若提供，V6 的错误集推导如何对待"可转换"（V3 不跨域隐式转换）。

### P10 混合流的主域判定规则

- **问题**：`StreamError` 主域由底层资源决定，但混合流（网络文件系统、代理流）由谁判定未定。
- **待定**：判定发生在构造时、类型参数、还是契约声明；判定错误时的后果。

### P11 每个 API 的能力缺失表达方式

- **问题**：三种方式都可用，但每个契约必须写明用哪种；目前没有逐 API 的选择。
- **待定**：逐 API 选择，并说明为什么不用另外两种（V11）。

### P12 `spawn` / `shell` 的模块归属与命名

- **问题**：执行模型 API 与可选 Shell 集成都未落到具体模块。
- **待定**：模块位置、命名、以及"可选集成"如何声明（能力查询还是 `Unsupported`）。

### P13 随机源（Random Source）的归属与失败语义

- **问题**：2026-08-16 平台桥设计把随机定为抽象（`uniform_int`/`seed`，熵源在实现层）；
  2026-12-04 把 Random Source 列为**平台扩展**。两者需要对齐。
- **待定**：随机是否进入 OS 模型；熵源不可用时属于哪个域（`Unavailable`？`Unsupported`？）。

### P14 Clock 能力缺失与失败语义

- **问题**：Clock 是可选能力；无时钟时 `nowMonotonic` 的行为未定。
- **待定**：返回 `Unsupported`、结果类型，还是编译期约束（V11）。

### P15 `NativeStatus` 的承载与查询方式

- **问题**：诊断记录"不进入错误值"，但谁持有、如何取出未定。
- **待定**：线程局部/上下文对象/显式诊断句柄；与 V6 无全局状态的原则如何相容。

### P16 异步 token 的生命周期与消费规则

- **问题**：`AsyncSubmitResult`/`AsyncPollResult` 的结果类型已定，但 token 生命周期、重复轮询、
  取消、结果消费规则"由异步契约定义"，契约未写。
- **待定**：上述规则；以及 V18 的验收方式。

### P17 枚举结果命名不一致

- **问题**：§6 表格用 `DirEntryResult = Item / EndOfIteration`，同节文字又说 `NoMoreItems` 属枚举操作。
- **待定**：统一一个名字，并说明它是否可携带已取项。

### P18 `OpenResult` / `OpenOrCreateResult` / `CreateAlwaysResult` 对应的 Core API

- **问题**：结果类型已定，API 名称、参数与错误集未定（V15 要求闭合）。
- **待定**：API 形状；`AlreadyExists` 只在独占创建时出现这条约束如何在 V6 错误集里表达。

### P19 `print` 中止策略的落地形式（本次会话已选 B，细节待定）

- **已定**：写失败时中止，而不是让每个调用点处理 `Err`。
- **待定**：中止通过什么机制（未处理错误 → `main` 中止？显式 `panic`？）；`print` 契约写在哪；
  与"`main` 未处理错误中止"的规则如何统一（V4 所有正常结果不进 `Err` 不冲突，但"中止"不是错误值传播）。

### P20 Darwin / Fuchsia / seL4 / Haiku 的完整映射数据集

- **性质**：不是设计决策，是覆盖验证的前置工作。
- **待定**：是否在冻结前一并完成，还是先以 Linux 为唯一冻结依据（会影响 V9 覆盖率的声明方式）。

## 四、非决策但阻塞冻结的工作项（原文档 §9.3）

1. 写 Core 的 Storage、Device、Protection、Time、Communication 操作契约：从契约推出失败集合、能力存在性、
   每个操作的结果类型。
2. 补实际映射数据集（平台、API、操作模式、原生错误、完成语义、错误域、待验证原因）。
3. 定义 `ExecutionError`、`CommunicationError` 的 V6 类型；Fault 运行时机制单独决策（= P1、P2、P3）。
4. 先落 Linux 适配器和黄金映射测试，再扩其他平台。
5. 反向测试：明确映射不落 `UnclassifiedFailure`（通用失败除外）；非失败状态不落 `Err`；
   Fault 不落 `OsError`；`Err` 不跨域包装；结果类型不含 `Failed`。

## 五、交给 AI 时建议的提问方式

1. 对 P1–P3：给定 V6 只有 `Ok`/`Err`、且不跨域，给出 `ExecutionError`/`CommunicationError` 的最小封闭
   变体集，并说明每个变体为何是"任何实现该抽象的环境都必然有"的语义。
2. 对 P4：说明执行模型资源不足应使用独立 kind 还是变体，并给出一条规则决定"某失败属于 OS 资源还是执行资源"。
3. 对 P5–P8：给出分域判定规则（按 operation_mode + completion），并指出哪些样本无法判定、应记录什么。
4. 对 P9–P11：给出可检查的判定表（何时选 C、何时 B、何时 `Unsupported`），与 V3/V11/V12 对齐。
5. 对 P13–P15：在"OS 层不假设 CPU/中断/MMU"的前提下，说明随机、时钟、诊断通道的语义归属。
6. 对 P16–P19：给出契约级规则（token 生命周期、命名统一、API 形状、中止机制）。

## 六、决策状态（2026-12-06）

| 项 | 状态 | 剩余工作 |
|---|---|---|
| P1 Fault | 已决策 | 运行时机制实现 |
| P2 ExecutionError | 已决策 | 类型定义与契约验证 |
| P3 CommunicationError | 已决策 | 类型定义与契约验证 |
| P4 ResourceKind | 已决策（三套 kind：OS／执行／通信） | 类型定义 |
| P5 Windows 分域 | 规则已决策 | 58 个样本逐项映射 |
| P6 两个 Windows 状态 | 规则已决策 | 补操作契约 |
| P7 三个特殊样本 | 已决策（`EPACKSIZE`→`InvalidMessage`） | `ESTRPIPE` 待契约验证 |
| P8 EXDEV | 已决策 | 适配层落实 |
| P9 Domain Error | 已决策（C 方案） | 按 C 实现 |
| P10 混合流 | 已决策（构造时定主域） | 类型与构造契约 |
| P11 能力缺失 | 已决策（判定表） | 逐 API 落实 |
| P12 spawn / shell | 已决策（两个模块） | 模块设计 |
| P13 Random Source | 已决策（算法与熵源拆分） | 拆分落地 |
| P14 Clock | 已决策（运行期能力查询） | 能力接口 |
| P15 NativeStatus | 已决策（显式诊断上下文） | 诊断上下文实现 |
| P16 Async Token | 已决策（单所有者、终态消费） | 状态机与测试 |
| P17 枚举结果 | 已决策（`EndOfIteration`） | 统一命名 |
| P18 Open API | 已决策（四个独立操作） | API 契约 |
| P19 print | 已决策（`runtime.abort`） | 运行时实现 |
| P20 平台覆盖 | 已决策（分阶段） | 补齐数据集 |

仍属数据/契约阻塞、不属架构选择：Windows 58 项映射、六个领域的操作契约、五个特殊样本的契约依据。
