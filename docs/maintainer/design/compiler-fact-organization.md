# Core 编译器事实、依赖与调度组织

> 定位：受众 = 维护者（编译器前端、类型分析、图推导、性质分析、映射、编码、验证内核实现者）；状态 = 设计态（2026-12-16 修订稿，待接受；尚未开始实现）；出处 = 维护者 2026-12-15 的 R3 架构（`Core V6 Compiler Rewrite Architecture (r3)`）、同日的四项决定，以及对初稿的 2026-12-16 审查意见（本修订逐项处理，见第 12 节）。本文件只定义编译器内部的事实、依赖与调度组织，不新增或改变 V6 语法与语义。

## 0. 决定摘要

1. **权威分层**：HDFG 是程序语义的唯一权威；存在格是存在层的权威，MappingPlan / MappingReceipt / ArtifactAttestation 等分别是各自层的权威。其余是 DerivedKnowledge。
2. **调度依赖**：分析级依赖图必须无环（完备性门也参与环检测）；允许**显式声明的耦合分析单元**在内部做不动点求值，单元对外是一个节点。
3. **增量**：逻辑上从第一版起就按增量推导设计（事实版本、依赖索引、失效传播是结构的一部分）。
4. **HDFG 边界**：由一次编译的 **Source Closure** 决定，不由 Workspace/Project 的物理边界决定；逻辑上一份 HDFG，工程上允许分区存储。

## 1. 对象与权威

| 对象 | 归属层 | 性质 | 产出者 | 消费方 |
|---|---|---|---|---|
| SourceClosure | 输入 | 输入 | Driver / Workspace | 前端与身份校验 |
| TargetProfile | 输入 | 输入（目标能力、ABI 配置、授权/策略） | Driver / Workspace | Mapping、MappingVerification |
| SyntaxFacts / BindingFacts | 前端 | 派生知识 | Frontend | TypeAnalysis、HDFGBuilder |
| TypeFacts | 类型分析 | 派生知识（按作用域分 PreGraph / PostGraph，见 §8） | TypeAnalysis | 相应作用域的使用者 |
| **HDFG** | 语义 | **权威（程序语义）** | HDFGBuilder | 图推导、性质分析、映射、编码 |
| GraphFacts | 图推导 | 派生知识 | GraphDerivation | 性质分析、映射 |
| CompletenessFacts | 调度 | 派生知识（阶段/范围屏障） | 各阶段 / 结算 | 调度器 |
| ConstraintFacts | 规约 | 派生知识 | 规约提取 | 验证义务生成 |
| PropertyFacts | 性质分析 | 派生知识；逻辑上包含 SolutionSpace / 可计算性 / 确定性 / 资源 / 指针与区域等分类 | PropertyAnalysis | 结算、映射 |
| **ExistenceLattice** | 存在 | **权威（存在层）** | Settlement | 结算后分析、Mapping、Encoding、Runtime |
| **MappingPlan** | 映射 | **权威（映射层）** | Mapping | MappingVerification、Encoding |
| **MappingReceipt** | 映射验证 | **权威** | MappingVerification | Encoding |
| VerificationObligations / `.csr` | 验证 | 权威（验证层） | 规约 / 验证 | 验证内核 |
| EncodingInput / `.ccr` | 编码 | 编码层产物 | Encoding | corearch |
| ArtifactAttestation | 证明 | 权威（独立清单） | Attestation | 发布 / 审计 |

说明：

- **SolutionSpace 是 PropertyFacts 的一个逻辑分类**（满足图关系的数学解空间），不是存在格，也不是权威；它从 HDFG 推导，与 ExistenceLattice 不合并。
- 派生知识可以被失效、重算，并由权威（HDFG / 源）重新推导。
- TargetProfile 是外部输入，不进 HDFG；HDFG 保持目标无关。Mapping 需要它才能给出目标能力、授权、损失记录与区域映射类别。

## 2. Source Closure、身份与 HDFG

**SourceClosure** 是一次编译的边界：

- 根：CLI intent / BuildPlan 指定的根文件（或工程入口），按规范化路径、模块名排序；
- 根的传递 import 闭包（含解析到的模块路径与控制单元）；
- 隐式加载的 runtime ABI / 标准库语义单元（按现有装载规则）。

Workspace / Project 只提供定位、配置和模块解析信息，不决定 HDFG 的边界。多个 project 被引用时，被引用的源文件进入同一个 closure。

**SourceClosureIdentity** 是一个确定性函数的输出，至少包含：

1. 规范化后的根集合（路径/模块名、顺序归一）；
2. 模块解析结果（每个 import 解析到的文件/模块单元及其关系）；
3. closure 中每个源文件的内容摘要（内部稳定身份即可，不承担产物签名；`.ccr`/`.csr` 的产物完整性校验属于另一条边界）；
4. 隐式标准库/运行时语义单元的版本与内容标识；
5. 影响语义的编译选项（只包含会改变源语义解释或 HDFG 内容的选项）。

**不进入** SourceClosureIdentity 的包括：目标相关的 ABI 配置、寄存器/编码选项、输出路径等；它们构成 TargetProfile 的身份，单独版本化。这样“同一 source 在不同目标下”的 HDFG 缓存边界不会混淆，Mapping 的缓存键则同时包含 HDFG 身份与 TargetProfile 身份。

- 一个 closure **逻辑上一份 HDFG**。物理上允许按 project / unit 分区存放，但跨分区的节点、边、区域是同一张图里的关系，身份与约束在整个 closure 上成立。
- `HDFGComplete` 是 closure 级完备性事实：HDFGBuilder 构建完整 closure 的图时产出。
- HDFG 不带机器/编码名词：参数连续槽、`Move` 节点、寄存器、地址等属于编码轴，不进入语义图。

## 3. 图构造

- 边、区域、状态约束是图的**关系**，在构造时产生；构造完成后图只读。
- 编码决定（参数排成连续区间、插入传送节点、机器层映射）由编码/执行映射从图派生，不回写图。
- 后处理只产出新的派生知识（GraphFacts、PropertyFacts），不改写 HDFG 的节点字段。
- 前向引用（跳转/标签等）通过构造期的关系（标签表/解析步）表达，最终得到一份满足自身约束的图；不以“先写占位、后逐节点回改”的形式维持。

## 4. 派生知识（事实）模型

每种派生知识有自己的记录类型和主体类型。**内部接口不传裸 `int` 句柄**；存储内部可以用稳定下标，但不作为跨阶段契约暴露。

一条事实实例：

```
FactInstance = <
    subject: <kind-specific typed identity>
    value: <kind-specific typed value>
    version: int
    completeness: Complete | Partial | Unknown
    producer: AnalysisId
    derivation: [FactRef]          // 读入的事实实例及其版本
>
FactRef = <fact kind, subject, version>
```

- **值、版本、完备性、生产者、推导来源只在事实记录里**；依赖索引由这些记录与分析声明派生（第 5 节），不保存第二份权威。
- 每个事实种类必须定义它的**值相等**（规范化/结构化比较；无序集合按其语义排序归一）。值相等的定义是事实种类的一部分，不能只有“版本相同”这种近似。
- **版本语义**：事实被安装时，若值、完备性或存在性相对当前状态发生变化，版本递增并触发失效；若相同，则不产生新版本、不使依赖它的事实失效。版本用于依赖追踪，不是数学意义上的状态量。
- **完备性**：
  - `Complete`：该事实在其选择域（selector scope）内已完整；
  - `Partial`：该事实覆盖了部分选择域；
  - `Unknown`：尚未产生或已失效（不存在于事实存储中）。
  - `value = UNKNOWN` 且 `completeness = Complete` 是一种**已完成的“结论为不可确定”**，与“事实尚未产生/已失效”不同，二者不得混用。`PENDING` 只是检查任务的三态结果，不是事实值。
- 每个事实种类的主体身份是类型化的：
  - Syntax：源文件 / 单元 / 语法实体；
  - Binding：声明 / 绑定 / 作用域；
  - Type：类型环境条目 / 推导位置；
  - Graph：区域 / 节点（可用图内的稳定身份值）；
  - Completeness：具名事实（`HDFGComplete`、`GraphDerivationComplete`、`PropertyAnalysisComplete`、`ExistenceSettled` 等）；
  - 其余种类同理，不要求挂在 HDFG 节点上。
- lookup 索引（名字→绑定、类型行去重、符号查找等）是从事实值派生的索引，随结果构造，但不是权威，可以丢弃重建。
- 诊断与源位置属于派生信息，按需保留；不成为程序语义权威。

### 4.1 单条事实的完备性与 CompletenessFacts

两者不是重复：

- `FactInstance.completeness` 描述**这一条事实在其自身选择域内的覆盖程度**；
- `CompletenessFacts` 是**具名的阶段/范围屏障事实**（如 `HDFGComplete`），由拥有该屏障的阶段产出，表示“该范围所要求的输入/推导已经全部可用”，供其他分析作为 gate 等待。

CompletenessFacts 自身也是事实实例（应有值、版本、完备性、生产者），其产生条件由生产者负责并说明；其他分析不得靠扫描单条事实的 completeness 去替代声明的 gate。

## 5. 依赖索引

### 5.1 静态声明

每个分析（或耦合分析单元）声明：

```
AnalysisDef = <
    name
    requirements: [Requirement]      // (FactKind, Selector, 所需完备性)
    productions:  [Production]       // (FactKind, Selector, 覆盖声明)
    gates: [CompletenessFact]        // 必须等待的完备性事实
    invalidation: [Requirement]      // 可选；比实际读集更粗的额外失效依赖
    determinism: Deterministic | OrderFree
>
Selector = Closure | Unit(id) | Region(id) | Subject(kind-specific) | Named
```

- `requirements` 也包含**外部输入**（如 SourceClosure、TargetProfile），由调度器确定其身份/版本。
- `productions` 是**覆盖声明**：一次成功的执行声明它对其输出选择器范围内的事实给出完整断言集合（即便某些事实的 completeness 是 Partial，断言集合本身是这次执行的全部声明）。执行结果中没有出现的旧事实在重新执行时被**撤回**（见 §6.3）。
- 静态声明用于调度（能运行什么、等什么）和粗粒度失效/唤醒。

### 5.2 运行时依赖与索引

每次执行记录：

- 正向读取：`readSet(A) = [(FactInstance, version)]`；
- **范围/负向依赖**：当分析在某范围内的查询得到“不存在/无结果”时，记录 `readScope(A) = [(FactKind, Selector, scopeVersion)]`。`scopeVersion` 是该范围事实集合（成员、值、完备性）每次变化时递增的版本；
- `writeSet(A)`：本次断言的事实实例（替换该分析此前的断言集合）。

依赖索引（派生）至少包含：

- `dependents(FactInstance)`：正向依赖该事实的分析/单元；
- `scopeDependents(FactKind, Selector)`：范围/负向依赖该范围的分析/单元；
- `producers(FactKind, Selector)`：静态产出者（用于唤醒与可满足性判定）；
- `gates`：完备性门依赖；
- `derivation`：事实记录里的推导来源（反向读取）。

lookup 索引不属于依赖索引；它属于派生知识的结构。

**负向依赖**不能只记录“读到了哪些 FactRef”：名称查找得到“不存在”时，读取的是该范围的事实集合；因此必须依赖该范围的版本，范围里新增/删除任何事实都能使该分析失效。

## 6. 调度器

### 6.1 状态与静态检查

```
Scheduler
  analyses: [AnalysisDef]
  units: [CoupledUnit]
  state: per-task { Idle | Ready | WaitingInput | WaitingGate | Running | Done
                    | Dirty | Unsatisfiable | Failed | Cancelled }
  facts: 派生知识存储（带版本）
  authorities: HDFG / ExistenceLattice / MappingPlan / ...（受门控）
  indexes: dependents / scopeDependents / producers / gates / derivations（派生）
  revision: int
```

- 任务节点 = 分析 + 耦合单元。边来自 requirements → productions，**以及 gates**。
- 要求**无环**；登记时静态检测，发现环（含经由 gates 的环）即确定性错误，不进入运行。
- 每个 requirement 必须能对应到外部输入或至少一个产出者；找不到产出者的 requirement 在登记时即为 `Unsatisfiable` 错误（见 §6.3）。
- 解析 requirements 时，selector 必须能匹配发布的产出 selector；不匹配同样在登记时报告。

### 6.2 耦合分析单元（不动点）

```
CoupledUnit = <
    members: [AnalysisDef]
    inputs: [Requirement]      // 对外的输入事实
    outputs: [Production]      // 对外的产出事实
    convergence: MonotoneLattice(kind) | IterationBound(n)   // 必须声明
    determinism
>
```

- 内部成员可以互相依赖，并迭代到不动点。**不动点按事实值与集合比较，不按版本号**：当所有内部事实的存在性、值、完备性相对上一轮均不变（按 §4 的值相等判定）时收敛；仅版本变化不算进展。
- 收敛性必须显式声明并成立：
  - `MonotoneLattice`：内部事实的值域是有限格且各成员映射单调；或
  - `IterationBound(n)`：声明迭代上界与终止判据。
  调度器强制执行上界；达到上界仍未收敛 → 单元 `Failed`，产生确定性诊断（不是继续等待）。
- 对外是一个任务；外部依赖图保持无环；单元完成时才安装输出（内部中间值对外不可见）。
- 单元执行时取外部输入的一个一致快照（§6.4）；若外部输入版本在执行中发生变化，整个单元结果作废并按新版本重算。
- **调度器的不动点求值是编译器内部机制**，与 Core 程序语义的 `FIXPT`/`ITER` 分类无关；后者由 HDFG 的依赖投影和语义规则推导，不因此改变定义。

### 6.3 任务生命周期、唤醒、撤回与终止

**执行与安装**：任务在一致快照（revision）上运行；结果在提交前校验（§6.4），通过后原子安装。

**事实撤回**：分析的一次成功执行声明其输出选择器范围内的完整断言集合。安装时对比该分析此前的 writeSet 与本次 writeSet：

- 新有旧无 → 新增，版本 1；
- 都有且值/完备性相同 → 不产生新版本；
- 都有且值或完备性不同 → 版本递增；
- 旧有新无 → **撤回**（该事实从存储中移除或标记为不存在，其版本作为变化事件传播）。

撤回与新增/更新在同一原子提交中生效；依赖被撤回事实或受影响范围的分析按 §5.2 的索引被标脏并重算。撤回事实本身不再以旧值被下游消费。

**唤醒**：任务第一次运行前没有 readSet；它等待的是 requirements 对应的**选择器范围**。调度器用静态 `producers` 索引（含 gates 产出者）把每个需求绑定到潜在产出者，并在每次事实新增/撤回/更新或 CompletenessFacts 变化时，重新评估所有等待该（种类、选择器）的任务：

- requirement 满足（存在且完备性足够，gate 成立）→ `Ready`；
- 仍可能被满足（产出者存在且未失败/取消，或外部输入尚未给出）→ `WaitingInput` / `WaitingGate`；
- 不可能被满足 → `Unsatisfiable`。

**终止与死锁判定**：

```
无可运行任务且无 Dirty/待处理任务：
    所有登记任务均 Done，且根输出已产生 → 成功结束
    若仍有 WaitingInput / WaitingGate / Blocked 任务：
        对每个等待的需求判断可满足性：
            - 有匹配事实但不满足完备性，且其产出者仍未完成 → 继续等待
            - 产出者已 Failed/Cancelled、或不存在任何产出者、或静态/门环 → Unsatisfiable
        仍有“可能被满足”的等待时，不得静默结束：
            - 若存在未完成的就绪工作则继续调度；
            - 否则报告确定性诊断（依赖无法满足/无法推进），结束为失败，不产生成功结论
```

- `Failed`：分析执行失败（含单元不收敛）；其输出事实不可用，依赖它的任务得到 `Unsatisfiable`/等待失败，诊断说明原因。
- `Cancelled`：取消请求；不再调度其依赖，不产生成功结论。
- `Unsatisfiable`：静态或动态判定依赖不可能满足；给出具体缺失的 requirement/产出者/环，绝不静默成功。

**检查三态**：检查任务的 `PASS | FAIL | PENDING` 是结果值；输入缺失/不完备 → `PENDING`，不推导为 `FAIL`。事实缺失也不能推出“不存在”的结论；只有对完整范围内的查询才可以记录并得出负向结果（§5.2）。

### 6.4 快照、版本校验与并行

- 调度器维护单调 `revision`；每个任务在开始时取一份一致快照：解析 requirements 得到的输入事实及版本、范围读取的 scopeVersion、gate 状态，以及 SourceClosure/TargetProfile 的版本。
- 任务完成后，调度器校验该快照中的每个读取版本是否仍是当前版本（事实版本、范围版本、门状态、外部输入版本）。任一变化 → **丢弃结果**，不安装；任务按当前状态重新等待/重跑。
- 通过校验后，结果与版本校验在同一原子提交中安装；安装顺序按确定性顺序（声明优先级 + 任务名）。
- 并行只作用于计算：多个任务可同时计算各自快照，但提交串行校验；并行不得改变结果（`OrderFree` 任务的结果也不得依赖执行顺序）。
- 耦合单元内部迭代使用单元私有的内部状态；对外部输入的版本校验在单元提交时进行。

## 7. 完备性与结算

### 7.1 完备性事实

至少包括：

- `HDFGComplete`：整个 SourceClosure 的 HDFG 构造完成；
- `GraphDerivationComplete`：图推导所需全局事实可用；
- `PropertyAnalysisComplete`：结算前的性质分析到达终态（其范围内所有声明的推导完成）；
- `ExistenceSettled`：存在格结算完成（由 Settlement 产出，用来门控 Mapping/Encoding）。

规则/分析若声明需要某个完备性事实，则等待它；`HDFGComplete`、`GraphDerivationComplete`、`PropertyAnalysisComplete` 不是全局停机门，局部规则可以在其之前运行。检查结果与这些完备性无关。

### 7.2 存在格结算

**阶段区分**（解决 PropertyAnalysis 与 Settlement 的次序）：

```
PropertyAnalysis(pre-settlement)   // 只消费 HDFG、GraphFacts；不读存在格
        ↓（PropertyFacts + PropertyAnalysisComplete）
Settlement                          // 消费 GraphFacts、PropertyFacts；写存在格
        ↓（ExistenceLattice + ExistenceSettled）
PropertyAnalysis(post-settlement)  // 如需要；可消费存在格，产出进一步性质事实
```

- 结算前性质分析**不读** `ExistenceLattice`，因此不构成环；R3 的 “Property Analysis consumes existence facts” 指存在格结算之后的消费（post-settlement）。
- Settlement 的 gates：`GraphDerivationComplete`、`PropertyAnalysisComplete`，以及其要求的 `PropertyFacts` 完备性；它不等检查的 PASS/FAIL（检查与存在层不同层）。
- **逐条目判定**：只有当某条目的相关推导输入为 `Complete`，且能够确定“是否存在合法生成路径”时，才对该条目下结论。判断可推导性、判断“不存在合法生成路径”都必须基于完整事实给出明确结论；**没找到推导路径不等于不存在**。
- Settlement 只消费其要求范围内 `Complete` 的 PropertyFacts；`Partial` 的事实不进入结算，对应条目保持未定。“不存在进一步推导路径”的结论必须建立在完整的推导输入与已完成的推导阶段（`GraphDerivationComplete` 与 `PropertyAnalysisComplete`）之上，不能以分析暂时没产出为由得出。
- 结论类别必须区分：

| 情形 | 存在层处理 |
|---|---|
| 推导出 recipe | 写入可推导的 recipe |
| 由完整事实**证明**不存在合法生成路径（不可推导） | 写为不可推导（不是 unrecomputable） |
| 语义定义本身不可重算（Oracle、不可重算的外部输入等） | 由语义事实确定后写 `recipe = unrecomputable` |
| 尚未推导 / 信息不足 / 推导未完成 | **不写条目**；相关范围不能宣称 settled |

- `recipe = unrecomputable` 只由语义定义成立时写入，禁止把“分析没推出来”当作不可重算。
- 若某范围仍有条目处于“尚未推导/信息不足”，Settlement 不能对该范围产出 `ExistenceSettled`；结果保持 `Partial` 或失败并给出诊断，Mapping/Encoding 继续 PENDING。
- 写入单调：同一编译内结算后不再被普通分析改写；后续增量重算是由上游变化产生的新版本（需按源/权威身份校验并记录变化），不做无依据的简化重写。
- 结算完成产出 `ExistenceSettled`；Mapping/Encoding 需要它。

## 8. 阶段数据契约

### 8.1 类型事实的作用域（解决 TypeAnalysis ↔ GraphDerivation 的闭合）

TypeFacts 按作用域分为：

- **TypeFacts[PreGraph]**：只依赖 SyntaxFacts / BindingFacts 的类型事实，是 HDFGBuilder 的类型输入；
- **TypeFacts[PostGraph]**：可以依赖 HDFG/GraphFacts 的类型事实，不进入 HDFGBuilder。

闭合规则：

- HDFGBuilder **只消费** TypeFacts[PreGraph]；GraphDerivation 可以产出 TypeFacts[PostGraph]，但不得改写 PreGraph 的事实。
- 若某类类型事实确实需要 HDFG 派生信息、同时又必须参与 HDFG 构造，则把 TypeAnalysis（相关部分）、HDFGBuilder 与 GraphDerivation（相关部分）放进一个**显式声明的耦合单元**：单元内部求不动点，对外输出最终 HDFG 与外部 TypeFacts；外部依赖图保持无环。
- 除上述显式单元外，`TypeAnalysis → HDFGBuilder → GraphDerivation → TypeAnalysis` 的反向依赖不是合法结构；登记时按环/作用域规则拒绝。

### 8.2 阶段表

| 阶段 | 输入 | 输出 | 门 |
|---|---|---|---|
| Frontend | SourceClosure | SyntaxFacts、BindingFacts | 无 |
| TypeAnalysis(pre-graph) | SyntaxFacts、BindingFacts | TypeFacts[PreGraph] | 输入完备 |
| HDFGBuilder | SyntaxFacts、BindingFacts、TypeFacts[PreGraph] | HDFG、HDFGComplete | 输入完备 |
| GraphDerivation | HDFG | GraphFacts、TypeFacts[PostGraph]、GraphDerivationComplete | HDFGComplete |
| PropertyAnalysis(pre-settlement) | HDFG、GraphFacts | PropertyFacts（含 SolutionSpace、可计算性、确定性、资源、指针/区域等）、PropertyAnalysisComplete | HDFGComplete、按声明 |
| Settlement | HDFG、GraphFacts、PropertyFacts | ExistenceLattice、ExistenceSettled | GraphDerivationComplete、PropertyAnalysisComplete、相关 PropertyFacts 完备 |
| PropertyAnalysis(post-settlement) | HDFG、GraphFacts、PropertyFacts、ExistenceLattice | 进一步 PropertyFacts | ExistenceSettled（按声明） |
| Mapping | HDFG、GraphFacts、PropertyFacts、ExistenceLattice、TargetProfile | MappingPlan | ExistenceSettled |
| MappingVerification | MappingPlan、TargetProfile | MappingReceipt | Mapping 完成 |
| Encoding | MappingPlan、MappingReceipt | EncodingInput / `.ccr` | MappingReceipt |
| corearch（独立进程） | EncodingInput / `.ccr` | TargetArtifact | 后端协议 |
| TranslationValidation | `.ccr`、TargetArtifact | 验证结果 | TargetArtifact |
| Attestation | 源闭包、`.cir`、`.ccr`、`.csr`、产物、验证与内核身份 | ArtifactAttestation | 校验通过 |

约束、验证义务与 `.csr` 由规约/验证层负责，不属于程序语义权威；具体边界见验证设计。

## 9. 表示约束（V6 内）

- 不新增 V6 语法或语义；所有结果用现有记录、枚举、序列、函数表达。
- 没有泛型类型：每种事实/结果写自己的记录类型；公共机制只用现有泛型函数能力，并避开已知的“带载荷枚举的泛型调用”问题。
- 事实种类必须提供 §4 的值相等定义；无序集合按语义规范化后再比较，否则不能作为 Convergence/失效判定的输入。
- 值、版本、完备性、生产者、推导来源只在事实记录里；依赖索引与 lookup 索引都是从它们派生的结构（哈希用于精确键，树/排序二分用于有序），可重建。
- 事实与结果的构造用追加式值序列；不手工维护 `_cap/_count` 平行数组；不就地改写已构造的权威值。
- 内部接口不传裸 `int` 句柄；图内的节点引用使用稳定身份值/内部稳定下标，跨阶段契约是类型化结果值。
- `Compilation` 只拥有 SourceClosure、TargetProfile、派生知识存储、依赖索引、调度器、权威对象与 revision；阶段函数只接收声明的输入并返回结果 + read/write-set，不向 `Compilation` 查询任意字段。
- 无进程级可变编译状态；失败/取消/重复编译不得污染其它 `Compilation`。
- 序列构造的实现优化（容量复用、按需物化）不得改变可观察语义。

## 10. 增量与确定性

- 初始运行：依赖按需求展开；事实缺失时任务保持等待，直到输入完备；任务唤醒由 §6.3 的静态选择器/产出者索引驱动，不依赖第一次执行才有的 readSet。
- 失效：事实新增/更新/撤回、范围版本变化 → 通过 dependents/scopeDependents 传播 → 下游事实失效/撤回 → 就绪后重算；负向依赖按范围版本失效。
- 增量重算：只重算受影响的闭包；跨编译保存的派生缓存只是缓存，必须按 SourceClosureIdentity（及目标相关身份的相应部分）重新校验，不是权威。
- 确定性：调度顺序与安装顺序稳定；并行只作用于计算，提交按稳定顺序校验；`OrderFree` 任务不得让结果依赖执行顺序。
- 输出一致性：自举 stage2 == stage3 仍要求逐字节一致；调度不引入非确定性。

## 11. 与既有文档的关系

- 本文件细化了 `Core V6 Compiler Rewrite Architecture (r3)`（2026-12-15）的事实、依赖与调度组织；R3 的层、信任链、映射组合、编码/验证边界保持不变。
- R3 取代 2026-12-05 V6 模型重写计划中“以一个 `CompilerState` 作为跨阶段工作区、pass 直接取 `&mut state`”的部分。`CompilerState` 不作为本组织的权威；其当前位置由 SourceClosure、派生知识、依赖索引与权威对象取代。
- `compiler-state-ownership.md`（2026-12-03）的 `Compilation` 拥有状态、无全局可变状态、阶段交换类型化输入输出等规则继续生效。
- `core-v6-architecture.md` 的图/格/编码三层、HDFG 完整程序图与关系性质推导保持权威。
- 本文件仍为设计态；在 R3 与本文被接受前不生成任务列表、不改实现。

## 12. 本次修订处理的问题

| 审查项 | 处理 | 位置 |
|---|---|---|
| 1 事实版本与不动点 | 版本只在值/完备性/存在性变化时递增；不动点按值与集合比较；收敛性必须声明；调度器不动点与 Core FIXPT 语义无关 | §4、§6.2 |
| 2 TypeAnalysis↔GraphDerivation 闭合 | TypeFacts 分 PreGraph/PostGraph；HDFGBuilder 只消费 PreGraph；真实互依赖须放进含 HDFGBuilder 的耦合单元 | §8.1 |
| 3 PropertyAnalysis 与 Settlement 次序 | 明确 pre-settlement / Settlement / post-settlement 三段；新增 `PropertyAnalysisComplete`；Settlement 逐条目判定并要求完整推导；未定论不得宣称 settled | §7.1、§7.2、§8.2 |
| 4 死锁、唤醒、终止 | 完整任务状态；静态选择器/产出者索引驱动唤醒；需求可满足性判定；无产出者/产出者失败/环/取消的确定诊断；gates 纳入环检测 | §6.1、§6.3 |
| 5 不可推导 ≠ 不可重算 | 分开“证明不存在合法路径”与“语义定义 unrecomputable”；未确定不写条目、不宣称 settled | §7.2 |
| 6 撤回与负向依赖 | 每次执行输出是该分析当前断言集合，旧有新无即撤回并传播；增加 scopeVersion / readScope 负向依赖 | §5.1、§5.2、§6.3 |
| 7 并行一致性 | 一致快照 + 提交前版本校验（事实/范围/门/外部输入）；失败结果丢弃重跑；原子提交；稳定安装顺序 | §6.4 |
| 8 Mapping 缺目标输入 | 新增 TargetProfile（能力、ABI、授权/策略）作为 mapping/verification 的类型化输入，不进 HDFG | §1、§8.2 |
| 9 SolutionSpace 未明示 | 明确它是 PropertyFacts 的逻辑分类，与 ExistenceLattice 分离 | §1、§8.2 |
| 10 SourceClosure 身份 | 定义 SourceClosureIdentity 的组成；目标相关配置归 TargetProfile；缓存键按身份 | §2 |
| 补充：UNKNOWN vs 缺失 | 事实值 UNKNOWN（完备）与事实不存在/失效区分；PENDING 是检查结果 | §4 |
| 补充：两种完备性 | 单条事实 completeness 与 CompletenessFacts 屏障的职责区分 | §4.1 |
