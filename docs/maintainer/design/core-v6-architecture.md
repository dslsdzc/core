# Core 语言 V6 编译器架构

> 定位：受众 = 维护者（前端、图分析、执行映射、编码、验证内核实现者）；状态 = 设计态（架构口径定稿，实现按 [T0 计划](../../superpowers/plans/2026-11-29-core-v6-t0-implementation.md) 推进）；出处 = 维护者 2026-11-29 的六项决策与补充设计约束、《Core 语言语法（v6）》（2026-11-29 稿），以及仓库既有设计文档（逐节引用）。

## 概述

Core V6 的编译器分成前端、图与语义分析、执行映射、编码、验证五个部分。源语言语义在执行映射之后不变。图、解空间、存在空间、编码与验证内核分别回答不同问题，不能互相替代。实现按里程碑推进，任何阶段都不得删减语言语义。

本文只固定架构口径与语义状态。语法与语义以 V6 语言规范为准，实现状态以 T0 计划的追踪表为准。本文不新增语法，不改变语义。

## 版本与命名

仓库同时存在多个版本号，含义不同，不能混用。

| 名称 | 含义 | 当前值 | 权威位置 |
|---|---|---|---|
| 语言规范版本 | Core 语言语法与语义的版本 | V6（2026-11-29 稿） | 维护者 2026-11-29 提供的《Core 语言语法（v6）》；T0 前尚未入库 |
| 编译器语言版本 | 仓库当前实现的语言版本 | v4 | [docs/developer/syntax.md](../../developer/syntax.md)、[grammar/core.ebnf](../../../grammar/core.ebnf) |
| .ccr 文件版本 | 格形态 IR 的二进制格式版本 | v11 | `src/compiler/ccr_schema.cr` 的 `CCR_V11_VERSION`、[docs/ir-schema/coreir-schema.md](../../ir-schema/coreir-schema.md) |
| ADR-0002 的 v6 | 段表架构代号，不是文件版本号 | 代号 | [ADR-0002](../adr/adr-0002-ccr-v6-segment-table.md)、[docs/ir-schema/coreir-schema.md](../../ir-schema/coreir-schema.md) |

决定：文档与提交信息中，语言规范版本写作 V6（大写 V），格形态 IR 版本写作 .ccr v11；不写裸 v6。本文与 T0 计划执行这一约定。

既有设计文档使用三层映射（图、格、编码）。V6 的五层视图在此基础上增加解空间层与验证内核，含义对应如下。

| V6 五层 | 既有术语或出处 | 关系 |
|---|---|---|
| HDFG 图层 | 三层映射的图；[execution-model.md](execution-model.md) | 同一个对象 |
| 解空间层 | 无同名文档；语义来源 [execution-annotation-space.md](execution-annotation-space.md) 的 FIXPT 一致解与 V6 规范 §17.7 | 图层的数学描述，不是新的存储层 |
| 存在格层 | 三层映射的格；[materialization-space.md](materialization-space.md) | 同一个对象 |
| Encoding 层 | 三层映射的编码 | 同一个对象 |
| 验证内核 | 独立信任根；[kernel-spec.md](../../verifier/kernel-spec.md) | 不属于三层映射，是可信边界 |

## 非因果语义的理论边界

2026-11-12 起确认的区分：数学意义上的非因果、信号系统的 Non-causal、FIXPT、普通约束求解是四个不同概念，不能互相替代。

| 概念 | 含义 | 本文用法 |
|---|---|---|
| 数学非因果 | 关系不规定方向，解由约束共同确定 | Core 非因果语义的总称 |
| 信号系统 Non-causal | 输出依赖未来输入，是时间轴上的因果性概念 | 不在 Core 语义中使用 |
| FIXPT | 图环的一致解语义，μ 与 ν 不动点 | 数学非因果的一种内部表示，不是全部 |
| 普通约束求解 | 求满足约束的赋值，不涉及执行映射与语义保持 | Core 在求解之上还要求映射与验证 |

2026-11-12 的初步框架是 Relation、Inference、Causalization、Execution 四段。它当时是待验证框架，已被 2026-11-19 的最终流程取代。历史框架只作研究记录，不作实现依据。

当时研究的三个方向是关系代数、隐式系统与微分代数方程、非因果组合与因果化。它们支撑初步框架，具体采纳状态如下。

研究基础与采纳状态：

| 技术 | 用途 | 状态 |
|---|---|---|
| Knaster–Tarski、Kleene 不动点 | FIXPT 的 μ、ν 语义与可计算固定点 | 已进入既有设计（[execution-annotation-space.md](execution-annotation-space.md)） |
| FUZZY 格值代数 | 模糊语义的 t-范数、余范数与蕴涵 | 已进入既有设计（同前） |
| 共归纳流与终余代数 | ν 语义、双相似 | 已进入既有设计（同前） |
| Oracle | 超图灵节点的语义标注 | 已进入既有设计（同前） |
| 关系代数（Relation Algebra） | 关系表达与推导的代数基础 | 研究候选，未裁决是否采用 |
| 非因果组合与因果化（Acausal Composition、Causalization） | 把非因果组合映射为因果执行 | 已采纳为映射结果类（Causalization） |
| 结构匹配、Modelica | 隐式系统的因果化 | 研究候选，未裁决是否采用 |
| Pantelides、Pryce Σ-method、Index Reduction | DAE 结构分析与指标约简 | 研究候选，未裁决是否采用 |
| Worklist、Abstract Interpretation、Scott Domain Theory | 增量求解与不动点计算 | 研究候选，未裁决是否采用 |
| LoCI、AADT、HORS 不可判定性、Fixpoint Games、Relation Categories、MCA | 比较研究 | 仅作比较，不作实现依据 |

2026-11-14 的语义决定：不新增 relation、constraint、solve 语法；关系由图本体表达；关系性质由编译器推导；非因果语义不等同于固定点；表示、语义、执行映射分离；只有存在歧义时才考虑补充显式物化信息。

原则：现有信息不足以推导确定的因果方向时，保留原始约束与解空间，不强行决定执行顺序。该原则在结果分类中体现为保留 UNKNOWN 或未完成状态。

2026-11-19 最终流程：Source、HDFG、Graph Derivation、Property Analysis、Execution Mapping、Validation。执行映射结果分七类，见“非因果处理流程”。

## 分层

### 总览

```mermaid
flowchart TD
    S["Core 源码"] --> F["前端（bootstrap 与自举两套）"]
    F --> IR["语义 IR（.cir）与规约（.csr，设计态）"]
    IR --> G["HDFG 图层"]
    G --> C["图推导：关系、依赖、分类"]
    C --> SS["性质分析：解空间、可计算性、不动点"]
    SS --> E["存在格：Entry 与物化"]
    E --> M["执行映射：七类结果"]
    M --> ENC["Encoding：.ccr v11 与 ELF"]
    ENC --> R["运行"]
    IR --> SPEC["规约与验证义务"]
    M --> CERT["映射证书与语义保持义务"]
    SPEC --> K["验证内核（McTT）"]
    CERT --> K
    K --> D["三态结果：已证明 / 已反驳 / 未证明"]
```

### 层职责

| 层 | 回答的问题 | 允许出现的机器名词 | 权威文档 | 当前实现 | 状态 |
|---|---|---|---|---|---|
| HDFG 图层 | 程序由哪些节点、边、区域和状态约束构成 | 不允许 CPU、GPU、寄存器、字节地址 | [execution-model.md](execution-model.md)、[execution-mapping-design.md](execution-mapping-design.md) | `src/compiler/dataflow.cr`、`src/compiler/interp.cr` | 现有执行语义完成；非因果事实未表示 |
| 解空间层 | 满足图关系的候选解有哪些数学性质 | 不允许运行时容器、枚举结果、机器表示 | V6 规范 §17.7.3；[execution-annotation-space.md](execution-annotation-space.md) | 无独立模块 | 未实现 |
| 存在格层 | 条目的物化、共存、版本与可恢复性 | 位置域只作为实例字段，层不定义位置代数 | [materialization-space.md](materialization-space.md)、[existence-structure.md](existence-structure.md)、[cache-semantics.md](../../academic/cache-semantics.md) | `src/lattice/ent_kernel.cr`、`src/compiler/ccr_io.cr` | 部分：ENT 六字段落盘，七字段多数未实现 |
| Encoding 层 | 可执行部分如何映射为目标机器表示 | 唯一允许出现机器名词的层 | [coreir-schema.md](../../ir-schema/coreir-schema.md)、[execution-mapping-design.md](execution-mapping-design.md) | `src/compiler/ccr_io.cr`、`src/arch/x86_64/`、`src/format/elf/` | x86-64 ELF 完成；多执行域未实现 |
| 验证内核 | 候选证书是否满足内核规则 | 仅内核构造子范围内的项 | [kernel-spec.md](../../verifier/kernel-spec.md)、[spec-design.md](spec-design.md) | `src/kernel/`、`coq/CoreGraphRice/` | 骨架：内核可构建，未接 VC 管线 |

### HDFG 图层

HDFG 是 Core 唯一的执行语义。节点是操作，边是值流与 state 依赖，区域以嵌套方式表达控制流与终止条件。实现位于 `src/compiler/dataflow.cr`：`sg_push`、`sg_pop` 维护区域表，`df_create_node`、`df_connect_srcs` 建立节点与边，state edge 由副作用序列和循环终止依赖产生。

V6 要求 HDFG 完整表达普通函数、函数值、表达式与关系值、控制流、闭包捕获、调用与组合、数据依赖、state edge、Region 和相互约束。非因果分类的输入是这张图，不能只凭环或递归判定语义。现有实现只覆盖普通函数与既有语法；函数值、捕获、动态调用和约束节点属于 M1、M2 的新增表达面，非因果分类属于 M1 起的分析面。

### 解空间层

解空间是图关系的数学描述：

```text
S = { x | C(x) }
```

其中 C 由 HDFG 表达。解空间层描述解的空、唯一、多解、连续、不可计算、不可枚举与可物化性质。它不是运行时容器，不承诺枚举，也不等于存在格。反射入口只读取已经建立的事实，不把解空间物化为序列值。

解空间层除本文外没有独立设计文档，是 V6 补充设计的新层。T0 需要给出表示、产生时机和与执行映射的接口；M1 起在图推导后产生，M2 接入执行映射。该层的语义已由 V6 规范 §17.7.3 与维护者补充约束确定，不得推迟到元编程阶段再补。

### 存在格层

存在格层回答四个问题：哪些物化合法，哪些可以共存，哪些表示同一个 Entry 与版本，哪些转换保持语义。字段模型是七元组 `recipe`、`identity`、`version`、`authority`、`location`、`persistence`、`replicability`；判定规则以 [cache-semantics.md](../../academic/cache-semantics.md) 的规则 1 到 7 与规则 2′ 为准。

存在格层涉及六个方面：Semantic Entry 身份、版本、物化、共存、有效性与语义保持的转换。回收规则是 `Evictable(x)` 当且仅当 `Recoverable(x)` 或 `PreserveRequiredState(x)`。存在格不是解空间：解空间是满足约束的候选集合，存在格是条目的物化与状态关系，两者不能互相替代。

图内不可重算条目（外部输入、BSS 实数、FIXPT 声明、模糊融合等）属于 `recipe = unrecomputable`。它们没有图内生成方法，不能重算，存储内容必须保留或在消失前转移，统一走 `PreserveRequiredState` 分支。`PreserveRequiredState` 是状态管理机制，不是 Core 源码关键字。

现状与缺口：`.ccr` 的 ENT 记录只落盘 `var_id`、`version`、`def_nod`、`live_start`、`live_end`、`flags` 六个字段，`home` 不落盘；`flags` 的 bit0（无方法）只有定义、没有写入方，当前写出器恒写 0。`authority`、`persistence`、`replicability` 还没有对应表示。V6 的不可重算条目、共归纳流和特殊计算语义要求这些字段在 M2 前可用，否则状态保留无法表达。

### Encoding 层

Encoding 层把格对象下降为 `.ccr v11` 段表，再由 `corearch` 输出 ELF。`.ccr v11` 是八段结构（STR、TYPE、IFACE、SYM、NOD、ENT、EDG、CASE），NOD 40 字节，SYM 函数头 28 字节，REG 不落盘。放置信息、执行域信息、映射覆盖层不进入 `.ccr`，它们属于 mapper，可整体摘除。

现状：x86-64 ELF 路径完成，`full-bootstrap` 要求 `corec2` 与 `corec3` 逐字节相同。多目标、异构执行域与映射覆盖层尚未实现，属于 M2 与 M4。

### 验证内核

验证内核是整个系统的可信验证边界，不是求解器。图推导发现关系与候选结构，求解器、外部计算过程与执行后端可以寻找候选结果，内核只检查候选证书是否满足内核规则：候选解是否正确，映射是否保持要求的语义，固定点是否满足定义，近似是否满足误差约束，归纳与共归纳证明是否成立，不可计算性结论是否有有效证明。

内核输出三态：已证明成立、已证明不成立或已证明相关性质不可计算、尚未证明。第三态不能当成第一态或第二态。证明搜索可以无界，交付内核的证书必须可检查。一般问题的不可判定性不构成拒绝对具体实例建立义务的理由。

现状：`src/kernel/` 的 McTT 移植可构建；`build/kernel` 存在；与编译器 VC 管线没有接线；`.csr`、McTT 翻译层与证书通道未实现；Coq 的 CoreGraphRice 完成 T1 到 T4，T5 精化义务未完成。

## 编译与验证流程

```mermaid
flowchart LR
    A["词法、语法、语法扩展展开"] --> B["名称解析与绑定"]
    B --> C["类型推导"]
    B --> D["HDFG 构建"]
    D --> E["图推导"]
    E --> F["性质分析"]
    F --> G["执行映射"]
    G --> H["编码"]
    C --> I["规约与义务生成"]
    G --> J["映射证书与语义保持义务"]
    I --> K["验证内核"]
    J --> K
    H --> L["运行"]
```

| 阶段 | 输入 | 输出 | 失败状态 |
|---|---|---|---|
| 语法与展开 | 源码、可见 syntax 规则 | 普通 Core 语法结构 | 语法诊断；展开未收敛诊断 |
| 名称解析 | 语法结构 | 声明身份、绑定、模块作用域 | 名称冲突与未解析引用诊断 |
| 类型推导 | 绑定与类型标注 | 类型关系与约束解 | 类型诊断；未确定保留约束 |
| HDFG 构建 | 语法结构与绑定 | 节点、边、区域、state edge | 图构建诊断 |
| 图推导 | HDFG | 关系、依赖、分类（DAG、ITER、FIXPT、相互约束、UNKNOWN） | 无法分类保留 UNKNOWN |
| 性质分析 | 图推导结果 | 解空间性质、存在格字段、可计算性与不动点事实 | 无解、不可物化等状态 |
| 执行映射 | 图推导、性质、目标配置 | 七类映射结果与证书义务 | 不可执行或 UNKNOWN 诊断；不伪造成功 |
| 编码 | 映射方案、格对象 | `.ccr v11`、ELF | 编码诊断 |
| 验证 | 规约、义务、证书 | 三态结果 | 未证明保留，不冒充通过 |

流程约束：类型推导与图推导是两个独立分析任务，可以交换事实，不能互相替代。执行映射不能反向改变源语言语义。任何阶段无法确定时必须保留未确定状态，不得补写成确定结论。

非因果部分的最终流程是：Source、HDFG、Graph Derivation、Property Analysis、Execution Mapping、Validation。前端语法与类型工作属于 Source 到 HDFG 的准备；编码是映射结果的具体化；Validation 由验证内核给出三态结果。

## 非因果处理流程

非因果识别是编译器的常规职责。用户不写 ITER、FIXPT、causalize、degrade 等标注，也不能用标注代替分类。Source 之后的五个阶段是 V6 的固定流程。

| 阶段 | 内容 | 输出 | 里程碑 |
|---|---|---|---|
| 1 构建 HDFG | 从普通源码构建节点、关系、数据依赖、调用、捕获、state edge、Region 与约束 | 完整 HDFG | M1 起，M2 完整 |
| 2 图推导 | 分析关系、数据与状态依赖、Region、调用、捕获与约束，区分 DAG、ITER、FIXPT、相互约束、UNKNOWN | 图事实与每个图区域的分类 | M1 分类框架，M2 细化 |
| 3 性质分析 | 建立解集 S（满足约束 C(x) 的候选集合）；分析存在格六方面、可计算性、可判定性、格结构、单调性、不动点、终止性、资源边界与语义保持的可执行表示 | 解空间性质、Entry 字段与映射前置条件 | M2 框架，M4 完善 |
| 4 执行映射 | 从七类结果中选择映射，生成证书义务与诊断 | 映射结果与义务 | M2 框架，M4 完整 |
| 5 验证 | 将映射证书、语义保持义务与性质证明交验证内核检查 | 三态结果 | M3 起，M4 收口 |

阶段 2 的判定规则不能靠环或递归的形态。`while`、`loop` 通常提供 ITER 证据，但其他表达式也可以形成 ITER；图中有环不证明 FIXPT；递归调用不证明非因果；不能可靠分类时保留 UNKNOWN。首版分类规则需要设计者确认，见 T0 计划未决问题。

执行映射的七类结果：

| 结果 | 含义 | 义务与诊断 |
|---|---|---|
| Exact 精确实现 | 目标环境直接实现关系并保持语义 | 语义保持义务 |
| Causalization 因果化 | 映射为因果执行，证明观测语义保持 | 观测语义等价义务 |
| Approximation 近似 | 契约允许近似，误差界可表达并可验证 | 近似误差义务 |
| Degradation 降级 | 近似也不能执行，寻找语义边界明确的降级 | 记录能力损失、精度损失、原因与授权，不得冒充精确实现 |
| Delegation 委托 | 把执行委托给外部执行域、外部求解器或外部计算过程 | 委托契约与结果必须可验证；外部结果不因声称成功而可信 |
| Non-executable 不可执行 | 目标上没有满足要求的合法实现 | 诊断并保留未完成状态，不伪造成功 |
| UNKNOWN 未知 | 信息不足或当前无法判定 | 保留原始约束与解空间；不等于 UNSAT，不得据此认定无解 |

禁止的实现偏差：不得把数学非因果、信号系统 Non-causal、FIXPT 与普通约束求解混为一谈；不得把非因果语义等同于普通固定点优化；不得把所有图环识别为 FIXPT；不得把递归自动识别为非因果；不得要求用户标注 ITER 或 FIXPT；不得为经典机器执行强行改变源语义；不得把 BSS 精确实数降级为普通浮点；不得把 FUZZY 格值自动转换为 Bool；不得把保护递归当成 Unsafe；不得把不可判定、不可计算、UNKNOWN 和失败混为一谈；不得把 UNKNOWN 当作 UNSAT 或据此认定无解；不得在信息不足时强行决定执行顺序；不得静默近似或降级；不得把委托给外部执行器或求解器的结果当作可信结论；不得假设不可重算结果可以通过普通缓存回收后重新生成；不得把验证内核降级为只输出成功或失败的检查器。

## 特殊计算语义

| 语义 | 要点 | 权威文档 | 验证方式 | 实现状态 |
|---|---|---|---|---|
| Oracle | 节点带任意决策函数，可以不可计算；结果不可重算 | [execution-annotation-space.md](execution-annotation-space.md) | 可表达的性质与映射义务交内核；执行走例外通道 | 未实现 |
| BSS 精确实数 | 实数语义，无限精度；不是 IEEE 浮点 | 同上 | 精确比较与算术性质、近似误差义务 | 未实现 |
| FUZZY 格值 | 格值隶属度，t-范数、余范数与蕴涵；不做二值化 | 同上 | 分级蕴涵的定量验证 | 未实现 |
| ν 与共归纳 | 最大不动点、双相似、保护递归使用 ▷ 算子与 Löb 不动点 | 同上 | 共归纳证明与双相似；保护递归不是例外通道 | 未实现 |
| 超限循环 | FIXPT 加序数深度，极限阶段 limsup | 同上 | 特殊边界，按例外处理 | 未实现 |
| 不可重算条目 | `recipe = unrecomputable`，必须保留或转移状态 | [cache-semantics.md](../../academic/cache-semantics.md) 规则 4b 与 2′ | 驱逐不变量检查 | 未实现 |

保护递归属于可验证的正常语义，不归入 Unsafe。BSS 不是普通浮点优化。FUZZY 与 FIXPT 可以发生联系，但不能等同。超限循环不能假装成普通有限循环，也不能悄悄展开成普通迭代。

## 语义状态分类

本文与 T0 计划把每一项内容归入三类之一。追踪表逐特性标注，分类规则如下。

| 类别 | 判定规则 | 处置 |
|---|---|---|
| 已确定语义 | V6 规范有条文，或维护者 2026-11-29 已决策，或既有设计文档已定稿 | 实现不得修改、不得降级、不得为降低实现难度而削减 |
| 尚需补充实现细节 | 语义已定，但表示、算法、接口或数据格式未定 | 由实现者在 T0 计划内确定并记录，不得改变语义 |
| 待设计者裁决 | 规范内部矛盾、规范缺口、语义边界未定义 | 提交设计者裁决；实现不得自行选择 |

代表性条目的分类：

| 内容 | 类别 | 记录位置 |
|---|---|---|
| 五层分离与层边界 | 已确定语义 | 本文 |
| 非因果五阶段流程（Source 之后）与七类映射结果 | 已确定语义 | 本文、V6 规范 §17.7.4 与维护者 2026-11-19 澄清 |
| ITER 与 FIXPT 不得混同；UNKNOWN 保留 | 已确定语义 | V6 规范 §17.7.2；[execution-annotation-space.md](execution-annotation-space.md) |
| 保护递归可验证、不是 Unsafe | 已确定语义 | 维护者补充约束；[execution-annotation-space.md](execution-annotation-space.md) |
| BSS 精确实数、FUZZY 格值不得降级 | 已确定语义 | 维护者补充约束；[execution-annotation-space.md](execution-annotation-space.md) |
| 不可重算条目走 PreserveRequiredState | 已确定语义 | [cache-semantics.md](../../academic/cache-semantics.md) 规则 2′ |
| 函数值、闭包、泛型方案完整保留 | 已确定语义 | 维护者 2026-11-29 决策；V6 规范 §6.9、§8.11 到 §8.15 |
| 不重新引入 Struct；具名关系结构兼容 | 已确定语义 | 维护者 2026-11-29 决策；V6 规范 §5.10 |
| 验证最终达到内核证书检查 | 已确定语义 | 维护者 2026-11-29 决策 |
| 数学非因果、信号系统 Non-causal、FIXPT、普通约束求解的四分 | 已确定语义 | 维护者 2026-11-12 口述；本文 |
| 七类执行映射结果 | 已确定语义 | 维护者 2026-11-19 口述；本文 |
| 信息不足时保留原始约束与解空间，不强行决定执行顺序 | 已确定语义 | 维护者 2026-11-12 原则；本文 |
| 存在格六方面与 `Evictable` 回收规则 | 已确定语义 | [materialization-space.md](materialization-space.md)、[cache-semantics.md](../../academic/cache-semantics.md) 规则 2′ |
| 结构匹配、Pantelides、Pryce、Index Reduction、Worklist、Abstract Interpretation 等分析算法 | 尚需补充实现细节 | T0 计划 I 类 |
| Delegation 的边界与证书要求 | 待设计者裁决 | T0 计划未决问题 |
| 歧义时补充显式物化信息的通道与形式 | 待设计者裁决 | T0 计划未决问题 |
| 函数值运行期表示（代码地址与环境） | 尚需补充实现细节 | T0 计划工作包 |
| 泛型方案的运行期保留与包装方式 | 尚需补充实现细节 | T0 计划工作包 |
| HDFG 非因果分类的首版判定规则 | 待设计者裁决 | T0 计划未决问题 |
| 解空间与存在空间的表示结构 | 尚需补充实现细节 | T0 计划工作包 |
| 验证内核的证书格式与 VC 编码 | 尚需补充实现细节 | T0 计划工作包 |
| 具名关系与比较运算符的解析边界 | 待设计者裁决 | T0 计划未决问题 |
| Guard 分组的唯一语法形式 | 待设计者裁决 | T0 计划未决问题 |
| `[T; N]` 的 N 语义 | 待设计者裁决 | T0 计划未决问题 |
| allocat 的平台配置格式与位置 | 待设计者裁决 | T0 计划未决问题 |

## 与里程碑的关系

| 架构层 | M0 前端与语法 | M1 类型、关系、控制流 | M2 函数值、闭包、指针、内存 | M3 验证系统 | M4 元编程、语法扩展、非因果映射 |
|---|---|---|---|---|---|
| HDFG | 构建普通节点 | 关系、控制流、约束 | 函数值、捕获、动态调用 | 义务节点与图查询事实 | 非因果分类与解空间事实 |
| 解空间 | 无 | 分类框架与性质占位 | 性质分析与映射前置条件 | 证书边界 | 自动映射 |
| 存在格 | 无 | 关系类型与条目 | 不可重算条目与七字段 | 驱逐与状态保留义务 | 特殊语义条目 |
| Encoding | 语法面 | 新类型编码 | 间接调用与指针编码 | 义务与证书编码 | 映射覆盖层 |
| 验证内核 | 无 | 契约表达式与义务形状 | 内存与并发义务 | VC 管线与证书检查 | 非因果与特殊语义证书 |

本文的层划分不改变各里程碑的语义范围。任何里程碑都不得以“后续再补”为理由省去该阶段必须保留的语义信息，例如 M1 的分类结果、M2 的不可重算字段。

最终目标是：Core 的源语义保持独立，HDFG 负责表达与推导，执行映射负责寻找可执行实现，验证内核负责建立可信性。实现难度不能成为削弱这些设计的理由。
