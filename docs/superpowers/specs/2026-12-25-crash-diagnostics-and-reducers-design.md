# 崩溃诊断与分层缩减（Crash Diagnostics + Reducers）设计

> 定位：受众 = 维护者；状态 = proposed；出处 = 本页。

日期：2026-12-25
状态：设计草案，待批准
参照：LLVM 22 的 Bugpoint、`llvm-reduce`、`utils/reduce_pipeline.py`；本仓库当前的 V6 pipeline、fact scheduler、
`.ccr`/`.cir`/`.csr` 产物、`corec`/`corearch` 两个进程边界。

## 1. 意图

让编译器故障不再只能靠删除代码、关闭功能、回退和人工二分定位。目标流程是：

1. 运行编译器时为故障保存最小的现场：失败类型、stage、最后完成的 checkpoint、当前操作、故障指纹；
2. 能从保存的状态重放故障；
3. 用独立的缩减器缩减程序或编译器 pipeline，并保证仍然是同一故障；
4. 输出可以直接复现的最小输入（源级或 `.ccr`）和回归测试材料。

这个系统不是“把调试日志写得更多”。它由三个互相独立的部分组成：

- **Crash Diagnostics**：记录和重放编译状态；
- **Program Reducer**：缩减程序/中间表示，参照 `llvm-reduce`；
- **Pipeline Reducer**：缩减编译器 pass/stage 配置，参照 `reduce_pipeline.py`。

## 2. 目标、非目标与硬约束

### 2.1 目标

- 崩溃（SIGSEGV/SIGABRT/SIGILL 等）、编译器 ICE、verifier 失败、超时和资源耗尽能被客观区分并记录。
- 默认按“同一故障”判定缩减候选，而不是“又崩了一次就算”。
- 诊断关闭时，编译行为、产物、诊断基线和性能基本不变。
- 程序缩减和 pipeline 缩减彼此独立；程序缩减不内嵌 pass 列表逻辑。
- 每一层候选都必须通过该层自己的验证；不接受只让问题消失的非法候选。
- source、HDFG、`.ccr` 的可缩减性按层支持；不假装一种表示能覆盖全部层。

### 2.2 非目标

- 第一阶段不处理错误值/错误代码生成的 miscompilation。它需要参考语义或双后端 oracle，单独设计。
- 不用自动缩减取代开发者定位；它把“人工删减”变成“问题已定位、输入已最小化”。
- 不在 V6 语言面增加崩溃诊断基础类型、`@` 内建或裸指针访问能力。
- 不重写一套与 V6 类型/HDFG 平行的中间表示。
- 不使用不受控的进程内 SIGSEGV handler；只允许在 OS 计划定义的执行环境 Fault 机制内实现最小、异步安全的
  Fault Handler（无堆分配、无锁、预打开目标、固定大小记录）。默认不安装；handler 失败时仍由外部 driver 保存
  进程级结果。
- 不依赖 core file；core dump/`ptrace` 不是本设计的能力前提。若将来平台提供这些机制，只能作为外部补充证据。

### 2.3 硬约束

- V6 的语义和 `docs/developer/syntax.md` 是权威；诊断、缩减工具属于编译器/工具层，不改变语言语义。
- 当前前端 `corec` 与后端 `corearch` 是两个进程；会话 ID、失败记录和子进程退出状态必须跨进程传播。
- V6 的 stage 是 fact dependency DAG，不是可任意删除的线性 pass 列表；pipeline 缩减必须尊重依赖。
- `.ccr` 已经经过 round-trip 验证，可作为后端输入和 CCR 层缩减对象；`.cir` 当前是图文本 dump，不能直接当作
  可重放状态。
- 当前未看到通用 AST 到源码的打印器；源级缩减先采用 span 编辑原文本并重新解析/类型检查，不先依赖 pretty printer。
- 当前 `executionWait` 会把子进程信号折叠成 `ExitStatus::Failure`。诊断只通过 OS 抽象计划中的
  Fault 执行环境机制和私有 `NativeStatus`/`DiagnosticRecord` 获取信号现场，不新增公共
  `@os` 操作，也不给 `ExitStatus`/`ExecutionWaitResult` 增加平台专用变体。
- 现有 OS 计划只规定了 Process Spawn/Wait/Terminate/timeout 与结果域；没有 `setrlimit`/内存上限、进程组/
  整棵进程树终止、通用 `ptrace` 或 core 文件分析。这些能力不进入本设计；确需新增时必须先单独修改 OS 计划。
- 诊断代码不得参与任何语义决定，也不得因为诊断写盘失败而让正常编译失败（显式 `--require-diagnostics` 除外）。

### 2.4 实现形态与平台边界

- driver 与 reducer 是新的 **Core 自托管可执行文件**，不以 Python/shell host 工具作为最终实现；它们不与被测
  编译进程共享生命周期，可以复用编译器的源/CCR/HDFG 库。
- `corec crash ...` 负责采集、查询、重放；program/pipeline reducer 是独立工具/进程。工具名在实现计划里固定。
- 测试子进程使用现有执行层的 spawn/wait/terminate/timeout；候选命令尽量是直接子进程（例如 `corec ccr` 或
  `corearch`），不依赖进程组或整棵进程树 kill。没有内存上限 API 时不假装有；资源耗尽只作已观测到的类别，
  不由 reducer 设置。
- 信号/fault site 的捕获落在 OS 计划已留出的执行环境 Fault 机制与私有诊断边界内。若某个具体 Linux 实现需要
  一个新的平台操作（而不是已有机制的适配实现），必须先回到 OS 计划评审，不能在诊断设计里顺手加入。

## 3. 方案选择

考虑过四种做法：

| 方案 | 做法 | 取舍 |
|---|---|---|
| A 纯黑盒 | 外部脚本直接跑 `corec`，只看退出码/标准错误，手工缩减源码 | 实施快，但不记录 stage/操作，不能重放，无法严格判定同一故障 |
| B 纯内建 | checkpoint、快照、缩减器全部放在编译器里 | 状态最准，但硬信号不可靠，诊断影响编译器的风险大，缩减器还需跨层语义 |
| C 复刻旧 Bugpoint | 以 LLVM Bugpoint 的类结构和删除策略为蓝本 | Bugpoint 最新主线已删除；只处理 IR，不处理源码/pipeline，默认不区分崩溃 |
| D 现代拆分（采用） | Crash Diagnostics + 独立 Program Reducer + 独立 Pipeline Reducer | 结构清楚，可逐块交付；需要类型化快照和跨进程状态传播 |

采用 **D**。LLVM 26 的主线删除 Bugpoint 时也确认了这个方向：崩溃缩减由 `llvm-reduce` 负责，pass pipeline
缩减另有脚本；旧 Bugpoint 不再作为总入口。

## 4. 故障模型与“同一故障”

### 4.1 失败类别

- **ProcessFailure**：子进程被信号终止（信号号、可选 fault IP/栈、所属 stage/操作）。
- **IceFailure**：编译器内部错误/不变量失败（错误码、诊断点位、stage、task/operation）。
- **VerifierFailure**：结构/验证器失败（例如 HDFG/CCR/编码 round-trip 校验失败），按 ICE 类记录。
- **Timeout**：超过超时阈值；与崩溃分开，不能被当成崩溃保住。
- **ResourceFailure**：内存/栈/配额耗尽。
- **Miscompile**：输出错误；不进入第一阶段，不与其他类别混用。

普通用户错误诊断（语法/类型/未定义名称等）不产生崩溃记录。工具必须在进程退出后仍能区分
“正常报告错误后返回非零”和“编译器内部失败/信号崩溃”。

### 4.2 故障指纹

每条失败记录计算一个结构化指纹，至少包含：

- failure kind；
- stage/task（有的话）和当前 operation/phase；
- ICE 错误码和稳定诊断点（自由文本消息只作展示，不作主要身份）；
- 进程信号（若为信号崩溃）和通过执行环境 Fault 机制获得的模块内 fault offset/调用栈摘要；
- 目标 profile 的 identity。

源文件行/列不进入主要指纹，否则源码缩减会改变身份。诊断点应逐步补上稳定的 site/invariant id；消息文本中的
节点编号、临时名称不得参与身份。

`compilerContentIdentity()` 是当前编译器二进制的哈希，**不进入故障指纹**，只进入 session 元数据和 replay 兼容性
检查。否则每次重编译都会使 `--expect` 指纹和提交的回归 manifest 失效，跨构建复现也无法成立。reducer 只在同一
构建内比较指纹；session/manifest 的重建兼容检查另用显式身份字段。

默认必须匹配同一指纹；另提供：

- `--match any`：只要求仍为崩溃类失败，供早期排障/兼容使用，不用于回归测试；
- `--test <command>`：外部 interestingness command，和 `llvm-reduce` 一样由用户完全接管；退出 0 表示仍 interesting。

## 5. Crash Diagnostics

### 5.1 进程模型

- 一个外部 driver、而不是被测试编译进程，持有 crash session 并启动子进程。
- 独立入口：`corec crash run -- <command>`；由 driver 设置会话环境/命令行参数，再运行普通 `corec`/`corearch`。
- 普通 `corec` 没有会话时走原路径，不创建 crash 目录，不写快照。
- 崩溃子进程在诊断会话启用时安装计划中的执行环境 Fault Handler：它只在固定大小的异步安全区域写入信号、
  fault address/指令指针与最多 N 个栈帧，然后按 Fault 策略终止；不分配、不加锁、不依赖公共 `@os` 结果变体。
  外部 driver 仍负责进程生命周期与 timeout 判定，并在 handler 未留下记录时保存进程级结果。
- `corec build` 启动 `corearch` 的失败状态必须进入同一会话：至少要记录子进程身份、退出信号/退出码、stage 边界。

### 5.2 保存内容

默认目录 `.core/crash/<session-id>/`（实现时确保 `.core/` 被版本控制忽略，可配置路径）：

```text
session.toml        命令、环境、编译器 identity、目标、模式、父/子进程
events.log          有界事件流：stage/task/operation/阶段切换
stages/             入/出 checkpoint 的摘要；snapshot 模式下的类型化快照
failure.toml        结构化失败记录和指纹
stderr.log          有界标准错误尾部
reduced/            缩减器输出的最小源文件和/或 .ccr
```

写入必须是追加式/原子重命名；先写临时文件，再发布完整 checkpoint。一个失败的写入不能破坏最后一个有效
checkpoint。正常模式不保存完整 IR；snapshot 模式由显式参数开启。

### 5.3 Stage checkpoint 与 operation trace

- 在 `runPipelineStage` 的入口/出口记录 stage、输入/输出 fact versions 与摘要、stage 统计（节点/边/分配数等）、
  已执行的 verifier 结果、用时（只作性能，不作故障指纹）。
- stage 内的 operation trace 记录子 pass/关键操作和当前函数/节点/指令；低开销模式下只写有界 ring，完整模式才落盘。
- checkpoint 的 stage 名来自 `pipeline.cr` 的 `AnalysisSpec`，不另造一套 stage 名称。
- 内部 verifier 结果进入 checkpoint，而不是在诊断模式里另跑昂贵检查；默认不增加编译成本。
- 后端 `elfGen`/HIT lowering/编码发射阶段使用同一套事件记录，stage 名由后端自己的 phase 常量给出。
- 事件包含 task id、process id、父任务/依赖 id；当前 scheduler 是顺序执行，但数据模型按未来并行也正确。

### 5.4 类型化快照与 replay

- **source**：源文本 + closure identity，总是可以重放；
- **CCR**：现有 `ccrSerializeUnit`/`ccrRoundTripBytes` 已是可验证的序列化，直接用于编码/后端层的重放和缩减；
- **HDFG/Type/Binding/Syntax 等前端 stage**：需要新增 stage-owned 的 typed snapshot codec，带版本、codec 名、
  fact refs 和 round-trip 校验。禁止把 `.cir` 文本 dump 冒充可重放快照。
- 快照按 stage 边界保存；只在声明支持该 stage 的 codec 后才能从该 stage 开始 replay。
- `corec crash replay <id> [--from-stage NAME] [--stop-after NAME] [--verify]`：
  - 无可用快照时从源开始重跑到目标 stage，并比对已记录的摘要；
  - 有快照时先检查编译器 identity、目标 profile、输入 fact versions，再恢复并运行；
  - 重放前后均运行可用的 verifier；任何不一致必须报告，不能静默继续。

## 6. Program Reducer

### 6.1 外部边界

Program Reducer 是独立工具（建议 `corec-reduce`），不是编译进程内的崩溃处理逻辑。它通过外部
interestingness test 调用 `corec`/`corearch`，与 `llvm-reduce` 的结构一致：

- 输入是一个 `ReducerWorkItem`（源项目、HDFG snapshot、CCR unit 等）；
- 每个 delta pass 只枚举某类可删减目标；
- 通用 chunk reducer 负责切分、删除、验证、迭代；
- TestRunner 运行外部命令并比较故障指纹；
- 每轮候选必须在目标表示上通过验证，且仍触发同一指纹。

默认工具不内置 pass-pipeline 规则；那是独立组件。

### 6.2 通用缩减算法

采用 `llvm-reduce` 的 chunk/oracle 结构，而不是 Bugpoint 的“大 debugger 内嵌全部策略”：

1. 统计当前 pass 能处理的目标数量；
2. 按 chunk 分组，测试删除 chunk 后是否仍 interesting；
3. 一旦候选通过，采纳最小候选并重新计数/迭代；
4. 无法继续时提高切分粒度；
5. 在同一轮内可以并行测试多个独立 chunk，但必须固定选择顺序，避免结果非确定；
6. 重复 delta passes 直到复杂度不再下降或达到迭代上限。

每次候选测试使用隔离的临时目录/缓存和独立子进程；超时、普通编译错误、不同阶段的失败、不同指纹都算“没有保留
原故障”。`--abort-on-invalid` 用于暴露 reducer 自己的验证漏洞。

### 6.3 层的顺序与可缩减单位

- **SourceWorkItem**
  - 以源文件为对象，用 `SourceManager` 的 span 做删除/替换；候选必须重新 parse、name resolve、type check 成功。
  - 第一批目标：根项目中的函数、声明、语句/表达式片段、未使用 import 等；不自动改写导入的标准库。
  - 输出最小 `.cr` 源；如果标准库内部才是触发点，改变标准库必须是显式的“复制为项目 fixture”，不做隐式编辑。
- **CcrWorkItem**
  - 用现有 CCR reader/writer 和 round-trip 验证；适合后端崩溃或源级不可构造的触发条件。
  - 可删减单位包括函数、节点、edges/区间等；任何会破坏类型/use-def/编码不变量的修改必须先通过验证，否则拒绝。
- **HdfgWorkItem**
  - 等 stage snapshot codec 可用后再启用；缩减单位包括 HDFG 节点、边、region、约束/标签（只做验证后的 typed 变换）。
  - 不直接删节点后留下悬空 use；优先 use-def 保持的变换（死值删除、替换为同类型活值等），具体变换由各自 delta
    pass 实现并验证。
- 不跨层“猜”映射：每个 reducer 层输出自己有效的最小表示；源级输出和 IR 级输出都保存在会话中，不能伪造源级
  最小程序。

### 6.4 TestRunner 与同一故障

TestRunner 以独立进程执行被测编译器：

```
corec crash test --expect <fingerprint> -- <compile command...>
```

退出状态应区分：

- 仍然匹配原指纹 → interesting；
- 正常成功、普通诊断、不同 stage、不同指纹、超时、资源耗尽 → 不 interesting；
- 工具本身无法运行/诊断基础设施失败 → 错误，不能当成 interesting。

默认一次最小复现测试使用已有执行层超时与 terminate；本设计不新增内存上限/进程组/整树终止。并行 worker
各自持有独立会话，不共享可变的 compiler state。

## 7. Pipeline Reducer

参照 `reduce_pipeline.py`，但**只作用于显式 pipeline 配置**，不作用于强制 V6 stage DAG。

- 目标对象是 `PipelinePlan`：有序的 pass/stage 名称、可选 pass、依赖约束、展开规则和当前目标 profile。
- 提供与 `-print-pipeline-passes`/`-passes` 等价的查询/执行入口（Core 当前尚未有可配置 pass pipeline；需先把
  pipeline plan 变成可打印、可重跑的数据，再启用该组件）。
- 缩减步骤与 `reduce_pipeline.py` 对应：
  1. 验证完整 pipeline 以指定指纹失败；
  2. 沿前缀/后缀切点移动，前缀输出作为后段输入（优先使用 stage snapshot，避免每次从源码重跑）；
  3. 从尾部删 pass；
  4. 反复单 pass 删除直到不再下降。
- 任意时刻都要保持 `PipelinePlan` 的依赖闭包；缺失必需 fact/stage 的计划是非法候选。
- 与上游脚本的差异：默认比较结构化故障指纹，而不是只比较退出码；并且输出的是 Core 的 pipeline plan/pass 名称，
  不是 `opt` 命令行。
- 在 Core 没有可选 pass pipeline 之前，此组件保留为独立接口/设计，不强行删 V6 必需 stage。

## 8. CLI 与产物

建议的命令面：

```text
corec crash run -- <corec ...>
corec crash list
corec crash show <id>
corec crash replay <id> [--from-stage NAME] [--stop-after NAME] [--verify]

corec-reduce program --input <source-or-ccr> --expect <fingerprint> [--layer source|ccr|hdfg]
corec-reduce-pipeline --pipeline <plan> --expect <fingerprint> [--input <artifact>]
```

Program/Pipeline reducer 的输出都属于该 session：最小源文件或 `.ccr`、指纹、执行命令、重放命令、验证结果。
回归测试材料（fixture + manifest + runner）可以自动生成，但加入仓库或 CI 是显式人工动作；不能静默修改
`tests/` 或 CI 清单。

driver/reducer 都为 Core 自托管可执行文件；`corec crash` 与 reducer 工具是不同进程入口，reducer 不进入
`corec`/`corearch` 的编译执行路径。实现语言不再保留 host Python/shell 的第二套方案。

## 9. 实施批次与验收

### 批次 0：诊断基础

- 新增 session/store、stage checkpoint/事件记录、失败记录和指纹；`corec crash run/show`；
- 通过计划的执行环境 Fault 机制/私有诊断保留信号与 fault site，覆盖 `corec` → `corearch` 的嵌套失败；
  不新增公共 OS 结果变体；
- 正常无 session 路径零行为变化，关闭模式不创建目录；
- 验收：故意 ICE、故意 SIGSEGV、超时能够区分类别；stage 名和最后 checkpoint 正确；普通错误不记成崩溃。

### 批次 1：Program Reducer 的 source/CCR 纵切

- 独立 reducer 工具、TestRunner、chunk 算法、source/CCR work item；
- 先做删除函数/声明/片段和 CCR 函数/节点的安全变换；同指纹匹配、非法候选拒绝；
- 验收：对一个故意制造的前端或后端故障产生更小的 `.cr` 或 `.ccr`，并能通过 replay 复现；换一个崩溃时拒绝候选。

### 批次 2：类型化 stage snapshot 与 HDFG 层

- 本批次只**必须**为 HDFG 建立 snapshot codec/round-trip 验证；Syntax/Binding/Type 的 codec 可后续按需增加，
  `--from-stage` 也只对已覆盖 stage 承诺；
- 启用 HDFG typed delta passes；用 snapshot 做 pipeline 前缀输出；
- 验收：snapshot 读回/验证/重放一致；从 HDFG 快照开始的缩减不依赖原始源码文件。

### 批次 3：Pipeline Reducer

- 只引入“可打印、可执行、带依赖检查的 `PipelinePlan` 数据模型 + 对外部提供计划的独立 reducer”；不把 V6 当前
  写死的 stage 变成可配置/可删除 pipeline，那属于单独的架构工作。
- 验收：合成的、外部提供的 pipeline 能缩减到最小 pass 集合并保持同指纹；缺少依赖的计划被拒绝；当前强制 stage
  不被误删。若届时 Core 仍没有可选 pass pipeline，本批次只交付接口/工具，不伪造缩减对象。

### 批次 4：其他失败类型（可选）

- miscompilation（参考解释器/双后端）、挂起/资源耗尽的独立 oracle；不得复用崩溃的“任意失败”判定。

## 10. 风险与待定

- 前端 stage 的可重放序列化是最大工程项；在 codec 完成前，replay 只能从 source 重跑。
- 稳定 ICE/invariant site id 需要逐点改造；第一阶段先以 error code + stage/task + operation 建立基线。
- 硬信号的 IP/栈捕获只能落实在计划的 Fault 私有边界内；若需要增加现有 OS 计划没有的平台操作，
  先单独修改 OS 计划，不在本设计中添加。不能用进程内 handler 作为唯一手段。
- Core 当前没有可选 pass pipeline，Pipeline Reducer 的可用起点取决于是否先提供 pipeline plan。
- 源级项目/导入缩减的边界（标准库不可变、复制 fixture）需要在实现批次中保持显式。
- 并行候选必须用独立进程/会话和稳定选择顺序；不能把日志时间顺序当作执行依赖顺序。
