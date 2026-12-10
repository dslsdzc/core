# Core Specification Record（`.csr`）格式与验证链规范

> **状态**：设计定稿，2026-11-30；CSR1/1.0 已实现（二进制 writer/loader、CERT 内核检查，见 §14）。**A/B/C claim=none**：只表示数据模型/指定语料/内核证书子集有证据，不是 M3 完成声明。  
> **适用版本**：Core V6。  
> **格式版本**：CSR1 / 1.0。  
> **规范权威**：本文是 `.csr` 格式、VC 数据模型与证书交换的唯一规范。  
> **相关规范**：`docs/maintainer/design/spec-design.md`、`docs/maintainer/design/core-v6-architecture.md`、`docs/verifier/kernel-spec.md`、`docs/superpowers/plans/2026-11-29-core-v6-t0-implementation.md`。

本规范替换此前未实施的 32 字节文件头、40 字节 `TagNode` 草案。旧草案不构成兼容格式；仓库没有对应实现或已发布产物，不提供迁移读取路径。

------------------------------------------------------------------------

## 1. 目的与边界

`.csr`（Core Specification Record）是 Core 的**验证义务与验证证据 sidecar**。它保存编译器生成的验证条件（VC）、其语义上下文、来源、依赖、验证结果，以及可由 McTT 内核独立检查的证明证书。

它不是：

- Core 源码或独立规约语言；
- HDFG 或程序语义 IR；
- `.cir` 的节点扩展表；
- `.ccr` 的一部分；
- 求解器的可信结果缓存；
- 可执行代码或机器相关布局信息。

三种产物职责固定：

| 产物   | 权威内容                                                         | 不负责                           |
|--------|------------------------------------------------------------------|----------------------------------|
| `.cir` | HDFG：程序语义、数据依赖、state edge、Region 与图身份            | 保存 VC 证明状态或证明证书       |
| `.ccr` | 格形态表示及执行映射所需的编码输入                               | 保存规约、VC、证明状态或证明证书 |
| `.csr` | 规约表达式、VC、上下文、假设、依赖、来源、图身份、证书与验证结果 | 取代程序语义或决定机器布局       |

`.csr` 可以引用 `.cir` 所代表的 HDFG，但不得仅凭一个裸 DFNode 数字建立跨文件身份。所有图引用必须绑定图身份。`.csr` 不要求 `.cir` 必须作为分发文件存在；验证器可以从匹配的语义快照读取 HDFG，也可以重新编译源码重建 HDFG，但必须核对图身份。

生成 `.csr` 不改变 `.ccr` 字节、不改变运行时语义，也不向运行时产物注入验证器依赖。

## 2. 源码规约语义

规约仍然内联在 `.cr` 中，不新增独立规约源码格式，不新增 `spec fn` 或 `where`。

### 2.1 现有入口

| 入口               | 语义         | 生成的验证义务                                             |
|--------------------|--------------|------------------------------------------------------------|
| `#check(expr)`     | 函数前置条件 | 每个调用点证明实参满足前置条件；被调函数体内可将其作为假设 |
| `#ensure(expr)`    | 函数后置条件 | 对函数所有正常返回路径证明条件成立                         |
| `#invariant(expr)` | 循环不变量   | 初始化、循环保持、退出时可用性三类义务                     |
| `#variant(expr)`   | 循环终止度量 | 度量属于规定的良基域，且每次循环迭代严格下降               |

补充规则：

- `result` 只在 `#ensure` 中绑定，表示本次调用的正常返回值。
- `old(expr)` 表示函数入口状态下对 `expr` 的求值。
- `forall` 与 `exists` 是规约表达式的一等逻辑构造，不是通过有限 `for` 循环替代的语法糖。
- 普通 `fn` 可以作为检查函数，但必须满足纯、终止、可判定，且不得执行 IO、`unsafe`、FFI 或并发副作用。
- `#check(false)` 这类可在编译期确定为假的前置条件按既有规则报硬错。
- 规约表达式不生成运行时代码，不改变函数的运行期语义。

### 2.2 自动推导

编译器从 HDFG 推导的性质与用户书写的规约使用同一 VC 数据模型。自动推导只决定 VC 的来源，不代表证明已经完成。

例如，图分析提出 `pure`、`deterministic`、`no_alloc`、`safe_index` 等候选性质时，必须生成相应 VC 或可检查的证明证据。不得再使用 `auto_proven` 作为“来源为编译器”的状态。

`origin` 属于来源信息；`result` 属于证明结果。两者严格分离。

## 3. VC 数据模型

每条 VC 至少包含：

1.  **命题**：规范化、带类型的逻辑表达式；
2.  **上下文**：有序的绑定变量及其类型；
3.  **假设**：显式前置条件、已登记信任前提及其他允许使用的前提；
4.  **依赖**：引理、其他 VC、前置条件、映射或编码义务；
5.  **来源**：源码标注、编译器推导、映射阶段或编码阶段；
6.  **图身份**：关联 HDFG 的内容身份及局部图坐标；
7.  **验证结果**：`proved`、`unproven`、`failed` 或 `unsupported`；
8.  **可计算性结论**：独立于验证结果记录；
9.  **执行策略**：`advisory` 或 `required`；
10. **证据引用**：McTT 证明项或反例证明项；没有有效证据时为空。

### 3.1 VC 种类

CSR1 的 `obligation_kind`：

|  值 | 名称                   | 含义                                 |
|----:|------------------------|--------------------------------------|
|   0 | `precondition_call`    | 调用点满足被调函数前置条件           |
|   1 | `postcondition`        | 函数正常返回满足后置条件             |
|   2 | `invariant_init`       | 循环不变量在首次进入循环时成立       |
|   3 | `invariant_preserve`   | 循环体保持不变量                     |
|   4 | `invariant_exit`       | 循环退出条件与不变量共同支持后续结论 |
|   5 | `variant_well_founded` | 终止度量属于指定良基域               |
|   6 | `variant_decrease`     | 每次迭代严格降低终止度量             |
|   7 | `inferred_property`    | 编译器从图结构提出的性质             |
|   8 | `mapping_preservation` | HDFG 到执行映射的语义保持义务        |
|   9 | `encoding_correctness` | 执行映射到目标编码的正确性义务       |
|  10 | `fixed_point`          | 固定点定义、存在性或性质义务         |
|  11 | `approximation_bound`  | 近似关系及误差界义务                 |
|  12 | `induction`            | 归纳证明义务                         |
|  13 | `coinduction`          | 共归纳证明义务                       |
|  14 | `computability`        | 特定问题或性质的可计算性义务         |
|  15 | `delegation_contract`  | 委托执行器的输入、输出及语义契约     |
|  16 | `other`                | 其他明确标识的验证义务               |

未知 `obligation_kind` 不得被解释为已知义务；记录可被解析时，将对应 VC 标为 `unsupported` 并保留诊断。

### 3.1.1 M4-PC 证明携带型约束输入

M4-PC 的分类升级只消费 `VerifiedProofReceipt`（图/约束/解空间身份全部匹配、`verified` 且非 `candidate_only`）。它复用本规范既有义务种类而不改格式：

| 证明输入 | OBLG kind | 说明 |
|---|---|---|
| 编译器推断性质（receipt 支撑） | 7 `inferred_property` | 图/约束身份的推断记录 |
| FIXPT 固定点义务 | 10 `fixed_point` | 与 kind 7 之间用 `DEPS.edge_kind=0`（proof_lemma）相连 |
| MUTUAL 联合约束义务 | 16 `other` | 与 kind 7 同样以 proof_lemma 边相连 |

外部有限格检查器的 receipt 不是 McTT 证书：对应 OBLG 必须保持 `result=unsupported`、`encoding=1`、无 `CERT`，并在 `PROV`/生成器中标明 trust-required；只有转换为 McTT 项并通过内核检查后才允许 `proved` + `CERT`。分类门禁、对象与合成 selftest 见 `src/compiler/proof_carrying.cr` 与 T0-10 的“M4-PC 证明携带型约束输入”。测试通道 `corec pc-selftest -o FILE.csr` 把有限 2 元格的十条义务编码为闭 Nat/bool 命题，走正常 `CERT` 生成并可由 `tests/kernel/csr_check.py --check FILE --require-kernel` 独立复检；全部通过前不产生 VerifiedProofReceipt。外部有限格检查器的信任来源同时写入 `TRST`（authority `pc-finite-lattice-checker`、version、rationale、policy `pc-selftest`），每条义务到 `TRST[0]` 有一条 `edge_kind=2`（trusted_assumption）的 `DEPS` 边；这是信任声明，不是伪造的 `proved` 结果，内核 `CERT` 仍由 `build/kernel` 独立复检。

### 3.2 验证结果

|  值 | 状态          | 精确定义                                             |
|----:|---------------|------------------------------------------------------|
|   0 | `unproven`    | 当前没有经可信内核检查的证明或反例                   |
|   1 | `proved`      | 对应命题的 McTT 证明项已通过指定内核检查             |
|   2 | `failed`      | 对应命题的否定已由 McTT 检查通过，即存在经验证的反例 |
|   3 | `unsupported` | 当前无法对该义务建立语义保持的验证编码               |

严格区分：

- SMT `unknown`、超时、资源耗尽、搜索失败，均为 `unproven`，不是 `failed`。
- 求解器给出的 `sat` 模型只是候选反例；只有反例可被可信检查路径验证，才可记为 `failed`。
- 求解器给出的 `unsat` 结果不是证明；必须转换为 McTT 项并通过内核检查，才可记为 `proved`。
- 证书被拒绝不等于命题被反驳。该 VC 保持 `unproven`，并记录证书拒绝诊断；若它属于必需证据，产物状态为 `Rejected`。
- `unsupported` 不得被折算为 `unproven` 后静默通过，也不得被标成 `proved`。

`result` 是序列化的缓存投影，不是可信事实。验证器必须重新检查证书，不能因为文件中写着 `proved` 就信任该状态。

### 3.3 可计算性结论

可计算性与命题验证结果是两个正交维度：

|  值 | 结论             |
|----:|------------------|
|   0 | `not_applicable` |
|   1 | `computable`     |
|   2 | `noncomputable`  |
|   3 | `unknown`        |

`failed` 表示命题被反驳；`noncomputable` 表示某个明确讨论对象被证明不可计算。两者绝不能混为一谈。

可计算性结论适用时，必须明确讨论对象，并有对应证明义务与证据。不得由一般问题不可判定，直接推断某个具体实例不可计算。

### 3.4 执行策略

|  值 | 策略       | 行为                                         |
|----:|------------|----------------------------------------------|
|   0 | `advisory` | 记录和报告；普通构建不因未证明而自动失败     |
|   1 | `required` | 必须满足验证门禁；不得以未知或不支持冒充满足 |

`required` 由显式强制标注或项目验证策略产生，不得由实现方自行推断。强制标签遵守 fail-closed：

- `proved`：满足；
- `failed`：确定性错误；
- `unproven` 或 `unsupported`：验证未完成错误。

开发模式可以显式允许 `Unverified` 产物，但它不得进入默认发布签发路径。

## 4. 信任模型

### 4.1 McTT 是唯一最终验证信任根

McTT 内核检查证明项。求解器、优化器、插件、外部证明器和执行后端均不是最终信任根。

不恢复 CIC 作为最终信任根，不将“SMT 返回成功”或“外部工具声称成功”直接写成 `proved`。

McTT 的构造子、上下文顺序、替换语义和 NbE 规则以 `docs/verifier/kernel-spec.md` 为准。CSR1 的证明项序列化必须与该规范中的 McTT 抽象语法一致。

### 4.2 证明义务与可信前提分离

旧设计中的 `Encoded | Axiom | External | Unsupported` 不再作为一个混合枚举。

- `Encoded`：VC 可翻译为 McTT 命题，并由内核检查。
- `Unsupported`：当前不能忠实翻译的 VC。
- `Axiom`：显式登记的可信逻辑前提。
- `External`：显式登记的外部实现、外部契约或委托信任边界。

`Axiom` 和 `External` 是 `TRST` 中的信任记录，不是 VC 的证明结果。

VC 可以在显式列出的信任前提下通过 McTT 检查；此时该 VC 的 `result` 可以是 `proved`，但其信任依赖闭包非空，产物级状态必须体现 `TrustDeclared`，不能冒充无条件的 `Verified`。

外部证明只有在转换为 McTT 项并通过内核检查后，才产生 `proved`。不能转换或不能本地检查的外部结果只能登记为信任声明，不能成为内核证明。

信任记录必须包含来源、权威主体、版本、理由、作用域和策略引用。`.csr` 文件本身不能授权自身的信任声明；是否允许该声明由文件之外的项目策略决定。求解器或插件不得隐式添加公理。

## 5. McTT 翻译边界

CSR1 的 `TYPE` 和 `TERM` 保存带类型的规约表达式 DAG。翻译桥将受支持的子集转换为 McTT 项。

当前设计边界：

| Core 构造                | CSR 表示与处理                                                            |
|--------------------------|---------------------------------------------------------------------------|
| `bool`                   | `BOOL`，按 McTT 可编码有限类型处理                                        |
| `Nat`                    | `NAT`，使用 `natrec` 等内核构造                                           |
| `int`                    | 数学整数语义；只有存在语义保持编码时才可证明                              |
| 普通函数                 | 纯、终止、可判定的函数可进入规约翻译                                      |
| 枚举、元组、Optional     | 通过明确的类型与构造子编码；无可用编码时 `unsupported`                    |
| 数组、序列、切片         | 只有已定义的逻辑模型和边界语义可被编码；否则 `unsupported` 或显式外部信任 |
| `dex`                    | 精确语义编码未定前为 `unsupported`                                        |
| `forall`、`exists`       | 作为逻辑量词表示；仅对 McTT 可编码片段产生证明项                          |
| 高阶函数                 | 仅限 McTT `Pi` 可表达且翻译保持语义的片段                                 |
| 归纳性质                 | 必须由实际可检查的归纳证明项支持                                          |
| 函数外延性               | 不属于内核既有公理；需要时必须显式登记信任前提                            |
| 指针、Region、权限和别名 | 必须绑定 V6 对应图事实与语义身份；未完成的编码不得假装为普通整数或裸地址  |

不能把“某个构造在 CIC 中可表达”当成“该构造已经能被 McTT 检查”。

## 6. SMT 与反例通道

SMT 只负责搜索候选证明或反例：

```mermaid
flowchart TD
    A["VC"] --> B["SMT / 外部搜索器"]
    B --> C["候选证明、候选模型或 unknown"]
    C --> D["证明候选转换为 McTT 项"]
    D --> E["McTT 检查"]
    E --> F["proved / unproven"]
    G["候选反例"] --> H["构造 ¬P 的 McTT 证明项"]
    H --> I["McTT 检查"]
    I --> J["failed / unproven"]
```

规则：

1.  不信任 SMT 的 `unsat` 输出。
2.  不信任 SMT 的 `sat` 输出；候选模型必须被可信检查路径验证。
3.  证书检查失败，拒绝证书，不把它解释为反例。
4.  `unknown`、超时和预算耗尽均为 `unproven`。
5.  `#smt` 只请求搜索策略，不改变信任边界。
6.  只有 McTT 检查通过的证明项或反例项，才能改变 VC 的 `result`。

## 7. CSR1 二进制容器

### 7.1 基本约定

- Magic：ASCII `CSR1`。
- 格式版本：`0x00010000`，即 1.0。
- 整数：little-endian。
- 字符串：UTF-8，无终止 NUL。
- 所有文件偏移与长度使用无符号 64 位整数。
- 所有记录长度使用无符号 32 位整数，长度包含自身的 4 字节长度字段。
- 所有 section 起始偏移按 8 字节对齐。
- CSR1 不压缩 section。
- 所有保留位与保留字段必须为零。
- 不允许重复 section tag、重叠 section、越界引用、整数溢出或未解释的尾随字节。
- 不使用绝对机器路径、时间戳或随机 UUID 作为规范身份输入。

### 7.2 文件头（80 字节）

| 偏移 | 大小 | 字段               | 定义                                          |
|-----:|-----:|--------------------|-----------------------------------------------|
|    0 |    4 | `magic`            | ASCII `CSR1`                                  |
|    4 |    4 | `format_version`   | `0x00010000`                                  |
|    8 |    4 | `header_size`      | 固定 80                                       |
|   12 |    4 | `section_count`    | section 数量                                  |
|   16 |    4 | `flags`            | CSR1 必须为 0                                 |
|   20 |    4 | `reserved`         | 必须为 0                                      |
|   24 |    8 | `file_size`        | 文件精确总长度                                |
|   32 |    8 | `directory_offset` | 固定 80                                       |
|   40 |    8 | `directory_size`   | `section_count × 32`                          |
|   48 |   32 | `body_digest`      | SHA-256，覆盖 `[directory_offset, file_size)` |

加载器必须核对 magic、版本、头长度、目录偏移、目录长度、文件长度和摘要。任何不匹配均拒绝该文件。

### 7.3 Section 目录项（32 字节）

| 偏移 | 大小 | 字段           | 定义                             |
|-----:|-----:|----------------|----------------------------------|
|    0 |    4 | `tag`          | 4 字节 ASCII section 名          |
|    4 |    4 | `flags`        | bit 0 = REQUIRED；其他位必须为 0 |
|    8 |    8 | `offset`       | section 起始偏移                 |
|   16 |    8 | `size`         | section 字节长度                 |
|   24 |    4 | `record_count` | 记录数量                         |
|   28 |    4 | `reserved`     | 必须为 0                         |

目录按 4 字节 tag 的 ASCII 字节序升序排列。section 数据不得重叠；起始位置必须 8 字节对齐；对齐填充必须为零。最后一个 section 结束位置必须等于 `file_size`。

未知 REQUIRED section：拒绝文件。未知非 REQUIRED section：按长度跳过。CSR1 的所有已定义核心 section 均为 REQUIRED，只有 `DIAG` 可选。

### 7.4 Section 清单

| Section | 必需 | 内容                                        |
|---------|------|---------------------------------------------|
| `CERT`  | 是   | McTT 证明项或反例证明项                     |
| `CTXT`  | 是   | 有序验证上下文                              |
| `DEPS`  | 是   | VC 与 VC、信任记录之间的依赖边              |
| `DIAG`  | 否   | 诊断、搜索状态和拒绝原因                    |
| `META`  | 是   | 模块、源码闭包、图、编译器和翻译器身份      |
| `OBLG`  | 是   | VC 主记录                                   |
| `PROV`  | 是   | 来源位置、图身份与生成路径                  |
| `STRS`  | 是   | UTF-8 字符串表                              |
| `SYMB`  | 是   | 稳定符号引用                                |
| `TERM`  | 是   | 带类型的规约表达式 DAG                      |
| `TRST`  | 是   | 显式 Axiom / External / Delegation 信任记录 |
| `TYPE`  | 是   | 规约类型 DAG                                |

每个 section 的 `record_count` 是该 section 中记录数量。除 `STRS` 外，每条记录以 `record_size:u32` 开始；`record_size` 包含长度字段自身。section 内容必须恰好被 `record_count` 条记录消费完毕。

### 7.5 `META`（单记录，256 字节）

| 字段                         | 大小 | 含义                                     |
|------------------------------|-----:|------------------------------------------|
| `module_id`                  |   32 | 逻辑模块身份                             |
| `source_closure_digest`      |   32 | 当前模块及其语义依赖源码闭包摘要         |
| `graph_manifest_digest`      |   32 | 本文件引用的 HDFG 图身份集合摘要         |
| `compiler_semantics_id`      |   32 | 编译器语义实现身份                       |
| `vc_generator_id`            |   32 | VC 生成器身份                            |
| `spec_encoder_id`            |   32 | Core 规约到 SpecTerm/McTT 的翻译规则身份 |
| `target_manifest_digest`     |   32 | 目标描述符集合摘要；无目标相关 VC 时全零 |
| `language_version`           |    4 | V6 = 6                                   |
| `hdfg_schema_version`        |    4 | HDFG 语义 schema 版本                    |
| `mctt_abi_version`           |    4 | McTT 内核 ABI 版本                       |
| `mctt_term_encoding_version` |    4 | McTT 证明项线格式版本                    |
| `module_name_idx`            |    4 | `STRS` 索引                              |
| `flags`                      |    4 | CSR1 必须为 0                            |
| `reserved`                   |    8 | 必须为零                                 |

以上字段合计 256 字节。`META` 不写入构建时间或绝对路径，保证同一语义输入可确定性序列化。

### 7.6 `STRS`

每条字符串记录：

``` text
byte_length : u32
utf8_bytes  : byte_length bytes
```

字符串必须是合法 UTF-8，不包含 NUL。按 UTF-8 原始字节升序排列并去重。字符串索引仅用于名称、路径、诊断和理由，不作为符号或图的语义身份。

### 7.7 `SYMB`（每条 88 字节）

| 字段            | 大小 | 含义                                                |
|-----------------|-----:|-----------------------------------------------------|
| `record_size`   |    4 | 固定 88                                             |
| `symbol_id`     |   32 | 稳定符号身份                                        |
| `module_id`     |   32 | 所属模块身份                                        |
| `kind`          |    2 | function / variable / type / field / module / other |
| `flags`         |    2 | CSR1 必须为 0                                       |
| `name_idx`      |    4 | 名称字符串索引                                      |
| `type_id`       |    4 | `TYPE` 索引；无类型时使用 `0xFFFFFFFF`              |
| `provenance_id` |    4 | `PROV` 索引                                         |
| `reserved`      |    4 | 必须为 0                                            |

`kind` 的数值定义：0 = function，1 = variable，2 = type，3 = field，4 = module，5 = other。`symbol_id` 不能只由名称生成。它由模块身份与规范化声明身份经 SHA-256 域分离计算得到。规范化声明身份由声明种类、完全限定逻辑名称及规范化签名组成；源码行号不参与身份。名称仅用于诊断。

### 7.8 `TYPE`（变长记录）

记录头：

| 字段          |              大小 |
|---------------|------------------:|
| `record_size` |                 4 |
| `type_id`     |                 4 |
| `kind`        |                 2 |
| `flags`       |                 2 |
| `child_count` |                 4 |
| `payload_len` |                 4 |
| `children`    | `child_count × 4` |
| `payload`     |     `payload_len` |

`type_id` 等于该记录在 `TYPE` 中的零基序号。子类型索引必须小于当前 `type_id`，因此类型 DAG 无环。

CSR1 类型 tag：

|  值 | 类型          | 子项与 payload                                           |
|----:|---------------|----------------------------------------------------------|
|   0 | `BOOL`        | 无                                                       |
|   1 | `INT`         | Core 数学整数 `Z`                                        |
|   2 | `NAT`         | 自然数                                                   |
|   3 | `UNIT`        | 无                                                       |
|   4 | `FUNCTION`    | 两个子项：参数类型、返回类型                             |
|   5 | `TUPLE`       | 子项为各成员类型                                         |
|   6 | `ENUM`        | payload 为枚举 `symbol_idx`；子项按变体载荷顺序排列      |
|   7 | `OPTIONAL`    | 一个子项：内部类型                                       |
|   8 | `SEQUENCE`    | 一个子项：元素类型                                       |
|   9 | `FIXED_ARRAY` | 一个子项：元素类型；payload 为精确长度 `u64`             |
|  10 | `OPAQUE`      | payload 为符号索引和原因字符串索引；不得据此伪造可证明性 |

CSR1 类型 payload 规则：

- `BOOL`、`INT`、`NAT`、`UNIT`：无 child、无 payload。
- `FUNCTION`：恰好两个 child，依次为参数类型与返回类型；多参数函数的参数类型使用 `TUPLE`。
- `TUPLE`：child 按成员顺序排列，无 payload。
- `ENUM`：payload 为一个 `symbol_idx:u32`；child 按变体载荷声明顺序排列。
- `OPTIONAL`、`SEQUENCE`：恰好一个 child，无 payload。
- `FIXED_ARRAY`：恰好一个 child；payload 为 `length:u64`。
- `OPAQUE`：无 child；payload 为 `symbol_idx:u32, reason_string_idx:u32`。

CSR1 不为尚未确定语义的指针、权限或特殊数值类型擅自规定数学含义。不能忠实映射的类型必须使用 `OPAQUE`，其关联 VC 为 `unsupported`。

### 7.9 `TERM`（变长记录）

记录头：

| 字段          |              大小 |
|---------------|------------------:|
| `record_size` |                 4 |
| `term_id`     |                 4 |
| `kind`        |                 2 |
| `flags`       |                 2 |
| `type_id`     |                 4 |
| `child_count` |                 4 |
| `payload_len` |                 4 |
| `children`    | `child_count × 4` |
| `payload`     |     `payload_len` |

`term_id` 等于该记录在 `TERM` 中的零基序号。所有 child ID 必须小于当前 `term_id`，因此表达式 DAG 无环。每个节点必须有合法 `type_id`。

CSR1 term tag：

|  值 | 名称                 | 结构                                               |
|----:|----------------------|----------------------------------------------------|
|   0 | `BOOL_CONST`         | payload：0 或 1                                    |
|   1 | `INT_CONST`          | payload：规范化有符号大整数                        |
|   2 | `NAT_CONST`          | payload：规范化无符号大整数                        |
|   3 | `BOUND_VAR`          | payload：de Bruijn 索引 `u32`                      |
|   4 | `SYMBOL_REF`         | payload：`SYMB` 索引 `u32`                         |
|   5 | `GRAPH_VALUE_REF`    | payload：图摘要、函数符号索引、局部 NOD id、值版本 |
|   6 | `RESULT_REF`         | payload：函数符号索引                              |
|   7 | `OLD`                | 一个子项，表示函数入口状态下的该表达式             |
|   8 | `NOT`                | 一个子项                                           |
|   9 | `AND`                | 两个子项                                           |
|  10 | `OR`                 | 两个子项                                           |
|  11 | `IMPLIES`            | 两个子项                                           |
|  12 | `IFF`                | 两个子项                                           |
|  13 | `EQ`                 | 两个子项                                           |
|  14 | `NE`                 | 两个子项                                           |
|  15 | `LT`                 | 两个子项                                           |
|  16 | `LE`                 | 两个子项                                           |
|  17 | `GT`                 | 两个子项                                           |
|  18 | `GE`                 | 两个子项                                           |
|  19 | `ADD`                | 两个子项                                           |
|  20 | `SUB`                | 两个子项                                           |
|  21 | `MUL`                | 两个子项                                           |
|  22 | `DIV`                | 两个子项                                           |
|  23 | `MOD`                | 两个子项                                           |
|  24 | `NEG`                | 一个子项                                           |
|  25 | `ITE`                | 条件、真分支、假分支三个子项                       |
|  26 | `APP`                | 函数项、参数项两个子项                             |
|  27 | `FORALL`             | 一个 body 子项；payload 为 binder `type_id`        |
|  28 | `EXISTS`             | 一个 body 子项；payload 为 binder `type_id`        |
|  29 | `LAMBDA`             | 一个 body 子项；payload 为 binder `type_id`        |
|  30 | `LET`                | value、body 两个子项；payload 为 binder `type_id`  |
|  31 | `TUPLE`              | 子项为各成员                                       |
|  32 | `PROJECT`            | 一个子项；payload 为成员序号 `u32`                 |
|  33 | `ENUM_CONSTRUCT`     | 子项为载荷；payload 为枚举符号索引与变体序号       |
|  34 | `FIELD`              | 一个子项；payload 为字段符号索引                   |
|  35 | `INDEX`              | 集合与索引两个子项                                 |
|  36 | `LENGTH`             | 一个子项                                           |
|  37 | `SELECT`             | 映射与键两个子项                                   |
|  38 | `STORE`              | 映射、键、值三个子项                               |
|  39 | `UNINTERPRETED_CALL` | 子项为参数；payload 为纯函数符号索引               |
|  40 | `OPAQUE_UNSUPPORTED` | payload 为原始表达式字符串索引与不支持原因索引     |

`TERM` payload 长度与字段规则：

| Term tag                     | Payload                                                                                                                |
|------------------------------|------------------------------------------------------------------------------------------------------------------------|
| `BOOL_CONST`                 | 1 byte，值只能为 0 或 1                                                                                                |
| `INT_CONST`                  | 下述有符号大整数格式                                                                                                   |
| `NAT_CONST`                  | `magnitude_n:u32` + magnitude bytes                                                                                    |
| `BOUND_VAR`                  | `de_bruijn_index:u32`                                                                                                  |
| `SYMBOL_REF`                 | `symbol_idx:u32`                                                                                                       |
| `GRAPH_VALUE_REF`            | 固定 52 bytes：`graph_digest[32]`、`function_symbol_idx:u32`、`local_node_id:u64`、`value_version:u32`、`reserved:u32` |
| `RESULT_REF`                 | `function_symbol_idx:u32`                                                                                              |
| `FORALL`、`EXISTS`、`LAMBDA` | `binder_type_id:u32`                                                                                                   |
| `LET`                        | `binder_type_id:u32`                                                                                                   |
| `PROJECT`                    | `member_index:u32`                                                                                                     |
| `ENUM_CONSTRUCT`             | `enum_symbol_idx:u32`、`variant_ordinal:u32`                                                                           |
| `FIELD`                      | `field_symbol_idx:u32`                                                                                                 |
| `UNINTERPRETED_CALL`         | `function_symbol_idx:u32`                                                                                              |
| `OPAQUE_UNSUPPORTED`         | `source_text_string_idx:u32`、`reason_string_idx:u32`                                                                  |
| 其他运算节点                 | 无 payload                                                                                                             |

`OLD`、逻辑运算、比较、算术、`ITE`、`APP`、`TUPLE`、`INDEX`、`LENGTH`、`SELECT`、`STORE` 的操作数只由 child 列表表示。所有未列出的 payload 必须为空；所有保留字段必须为零。

大整数 payload 采用：

``` text
sign        : u8       # 0 = zero, 1 = positive, 2 = negative
reserved    : 3 bytes  # all zero
magnitude_n : u32
magnitude   : magnitude_n bytes, little-endian, no leading zero byte
```

零值必须使用 `sign=0` 且 `magnitude_n=0`。非零值不得使用零长度 magnitude。`NAT_CONST` 使用相同的 magnitude 规则，但没有 sign 字段，且值不得为负。

量词、Lambda 与 Let 的 body 使用 de Bruijn 绑定；`#0` 指向最近绑定变量。上下文顺序与 `kernel-spec.md` 一致。未知 term tag 若记录长度允许跳过，则保留记录并将依赖该节点的 VC 标为 `unsupported`；不得跳过后继续声称证明成功。

`GRAPH_VALUE_REF` 必须携带图摘要，局部节点编号只在该摘要范围内有效。`value_version` 使用从 1 开始的定义序号。不得把裸 DFNode 索引作为跨文件稳定身份。

`UNINTERPRETED_CALL` 仅表示对纯函数符号的未解释应用。证明必须对该函数的所有满足签名的解释成立；若结论依赖该函数的具体实现行为，则必须提供实现翻译或显式信任前提。`DIV`、`MOD` 等运算严格采用 Core V6 定义的数学语义；若对应边界条件或特殊值语义尚未定义，相关 VC 必须为 `unsupported`，不得由宿主语言行为补足。

### 7.10 `CTXT`（变长记录）

记录：

``` text
record_size  : u32
context_id   : u32
binder_count : u32
flags        : u32       # CSR1 = 0
binders      : binder_count × 16 bytes
```

每个 binder：

``` text
symbol_idx : u32   # 0xFFFFFFFF 表示匿名绑定
type_id    : u32
name_idx   : u32   # 0xFFFFFFFF 表示无诊断名称
flags      : u32   # CSR1 = 0
```

binders 按 de Bruijn 顺序存储：第 0 项是最近绑定变量，对应 `#0`。类型引用必须有效。上下文不得通过名称解析恢复；名称只用于显示。

### 7.11 `OBLG`（每条 112 字节）

| 偏移 | 大小 | 字段                                         |
|-----:|-----:|----------------------------------------------|
|    0 |    4 | `record_size`，固定 112                      |
|    4 |   32 | `obligation_id`                              |
|   36 |    2 | `kind`，见 3.1                               |
|   38 |    1 | `result`，见 3.2                             |
|   39 |    1 | `computability`，见 3.3                      |
|   40 |    1 | `encoding`：0 = McTT 可编码，1 = 不支持      |
|   41 |    1 | `enforcement`：0 = advisory，1 = required    |
|   42 |    2 | `flags`，CSR1 = 0                            |
|   44 |    4 | `proposition_term_id`                        |
|   48 |    4 | `context_id`                                 |
|   52 |    4 | `provenance_id`                              |
|   56 |    4 | `dependency_start`                           |
|   60 |    4 | `dependency_count`                           |
|   64 |    4 | `evidence_index`，无证据为 `0xFFFFFFFF`      |
|   68 |   32 | `target_descriptor_digest`；与目标无关时全零 |
|  100 |   12 | `reserved`，全零                             |

`obligation_id` 使用 SHA-256 域分离计算：

``` text
SHA256(
  "CORE-CSR-VC-1" ||
  module_id ||
  graph_digest ||
  obligation_kind:u16le ||
  canonical_proposition_digest ||
  context_digest ||
  sorted_assumption_ids ||
  sorted_proof_dependency_ids ||
  target_descriptor_digest ||
  vc_generator_id
)
```

所有整数按表中固定宽度 little-endian 编码；数组先按 32 字节身份升序排序，再编码为 `count:u32` 加定长元素；摘要均为 32 字节。`package_id` 是项目清单中稳定项目身份的 SHA-256；无项目清单的单文件模式使用 `SHA256("CORE-ADHOC-PACKAGE-1" || logical_root_name_utf8)`。`logical_module_path` 取 `mod` 声明或项目相对默认模块路径，不使用绝对路径。`module_id` 定义为 `SHA256("CORE-MODULE-1" || package_id || path_len:u32le || logical_module_path_utf8)`；`symbol_id` 定义为 `SHA256("CORE-SYMBOL-1" || module_id || canonical_declaration_identity)`。`canonical_declaration_identity` 由声明种类、完全限定逻辑名称及规范化签名摘要组成。这些公式中的字符串均使用 UTF-8 字节，不含终止 NUL。

源码行列号不参与 VC 身份；源码位置变化但语义不变时，可以保留证明缓存，同时更新来源位置。图、命题、上下文、假设、依赖、目标或生成规则变化时，必须重新计算身份。

### 7.12 `DEPS`（每条 20 字节）

| 偏移 | 大小 | 字段                              |
|-----:|-----:|-----------------------------------|
|    0 |    4 | `record_size`，固定 20            |
|    4 |    4 | `source_obligation_index`         |
|    8 |    1 | `target_kind`：0 = OBLG，1 = TRST |
|    9 |    1 | `edge_kind`                       |
|   10 |    2 | `flags`，CSR1 = 0                 |
|   12 |    4 | `target_index`                    |
|   16 |    4 | `reserved`，必须为 0              |

`edge_kind`：

|  值 | 名称                    |
|----:|-------------------------|
|   0 | `proof_lemma`           |
|   1 | `contract_precondition` |
|   2 | `trusted_assumption`    |
|   3 | `source_to_hdfg`        |
|   4 | `hdfg_to_mapping`       |
|   5 | `mapping_to_encoding`   |
|   6 | `refinement`            |

VC 之间的证明依赖必须无环。`DEPS` 按 `(source_obligation_index, target_kind, target_index, edge_kind)` 升序排列；每条 OBLG 的 `dependency_start/count` 必须指向其连续边区间，区间不得重叠或遗漏。信任记录边不参与 VC DAG 的拓扑排序。循环证明必须由内核可检查的归纳/递归构造表达，不允许通过循环依赖边互相假设结论。

### 7.13 `PROV`（变长记录）

固定头：

| 字段                    |               大小 |
|-------------------------|-------------------:|
| `record_size`           |                  4 |
| `provenance_id`         |                  4 |
| `origin_kind`           |                  2 |
| `scope_kind`            |                  2 |
| `source_path_idx`       |                  4 |
| `generator_name_idx`    |                  4 |
| `source_digest`         |                 32 |
| `source_start_byte`     |                  8 |
| `source_end_byte`       |                  8 |
| `start_line`            |                  4 |
| `start_col`             |                  4 |
| `end_line`              |                  4 |
| `end_col`               |                  4 |
| `graph_digest`          |                 32 |
| `function_symbol_idx`   |                  4 |
| `region_local_id`       |                  8 |
| `node_local_id`         |                  8 |
| `parent_count`          |                  4 |
| `parent_provenance_ids` | `parent_count × 4` |

`origin_kind`：

- 0 `source_contract`
- 1 `compiler_inferred`
- 2 `mapping_generated`
- 3 `encoding_generated`
- 4 `delegated_result`
- 5 `library_contract`
- 6 `generated_lemma`
- 7 `external_boundary`

`scope_kind`：

- 0 module
- 1 function
- 2 region
- 3 node
- 4 callsite

无源码来源时，路径索引使用 `0xFFFFFFFF`，源码摘要全零，偏移与行列为零。无图来源时，图摘要全零，函数索引使用 `0xFFFFFFFF`，Region 和 NOD id 使用全 1 的无效值。

源码路径必须是项目根相对路径，使用 `/` 分隔，不得写入机器绝对路径。行列号只用于诊断；来源身份由源码摘要和字节区间确定。

`graph_digest` 是相关 HDFG 子图的规范化语义摘要，不是 `.cir` 文件偏移或临时数组地址。局部 Region/NOD 坐标只有与图摘要组合后才有效。

### 7.14 `TRST`（每条 72 字节）

| 字段                    | 大小 | 含义                                                   |
|-------------------------|-----:|--------------------------------------------------------|
| `record_size`           |    4 | 固定 72                                                |
| `trust_id`              |   32 | 信任声明身份                                           |
| `kind`                  |    2 | 0 = Axiom，1 = ExternalContract，2 = DelegatedProvider |
| `flags`                 |    2 | CSR1 = 0                                               |
| `proposition_term_id`   |    4 | 被信任的命题或契约                                     |
| `provenance_id`         |    4 | 来源                                                   |
| `authority_name_idx`    |    4 | 权威主体                                               |
| `authority_version_idx` |    4 | 主体或契约版本                                         |
| `rationale_idx`         |    4 | 信任理由                                               |
| `policy_id_idx`         |    4 | 项目策略引用                                           |
| `scope_kind`            |    2 | 作用域类型                                             |
| `reserved`              |    6 | 全零                                                   |

`scope_kind` 使用 `PROV` 的同一作用域枚举。`provenance_digest` 是对应 PROV 记录按字段规范化后的 SHA-256，不使用进程内记录索引作为身份。`trust_id` 定义为：

``` text
SHA256(
  "CORE-CSR-TRUST-1" ||
  kind:u16le ||
  proposition_digest ||
  provenance_digest ||
  authority_name_utf8_length:u32le || authority_name_utf8 ||
  authority_version_utf8_length:u32le || authority_version_utf8 ||
  scope_kind:u16le ||
  policy_id_utf8_length:u32le || policy_id_utf8
)
```

权威主体、版本、理由和策略引用不得缺省。`.csr` 只携带声明及引用；策略授权必须由文件外的可信配置完成。

### 7.15 `CERT`（变长记录）

记录头：

| 字段                    |                             大小 |
|-------------------------|---------------------------------:|
| `record_size`           |                                4 |
| `evidence_id`           |                               32 |
| `obligation_index`      |                                4 |
| `kind`                  | 2：0 = proof，1 = counterexample |
| `flags`                 |                      2：CSR1 = 0 |
| `kernel_abi_version`    |                                4 |
| `term_encoding_version` |                                4 |
| `kernel_build_id`       |                               32 |
| `translator_id`         |                               32 |
| `proposition_digest`    |                               32 |
| `context_digest`        |                               32 |
| `assumptions_digest`    |                               32 |
| `proof_digest`          |                               32 |
| `proof_term_len`        |                                8 |
| `proof_term`            |           `proof_term_len` bytes |

`CERT` 头固定部分为 252 字节，后接证明项字节。

- `proof` 的证明项类型必须是当前 VC 命题。
- `counterexample` 的证明项类型必须是当前 VC 命题的否定。McTT 没有独立 `False` 构造子；CSR1 将空类型编码为 `Π X : Type@0, X`，将 `¬P` 编码为 `P -> False`，再由内核检查反例证明项。
- 每条 `result=proved` 或 `result=failed` 的 OBLG 必须且只能引用一条对应 CERT；`unproven` 和 `unsupported` 不得引用有效证明证书。CERT 不得成为孤儿记录。
- 证明项必须在 `OBLG` 指定上下文和显式信任前提下检查。
- `kernel_build_id` 是精确内核构建产物的 SHA-256；`kernel_abi_version` 标识内核接口版本。
- `translator_id` 是规约到 McTT 的翻译实现身份摘要。
- `evidence_id` 定义为 `SHA256("CORE-CSR-EVIDENCE-1" || obligation_id || kind:u16le || kernel_build_id || translator_id || proof_digest)`。
- `proposition_digest` 覆盖规范化命题 DAG 与其类型；`context_digest` 覆盖按 de Bruijn 顺序编码的上下文；`assumptions_digest` 覆盖排序后的 VC 依赖身份和 TRST 身份。
- 所有摘要必须由验证器重新计算，不得直接信任文件中的摘要或状态。
- SMT 轨迹、搜索队列、启发式状态不是证明证书，不得放入 `proof_term`。

#### McTT 证明项线格式

`proof_term` 使用前缀编码，构造子与 `kernel-spec.md` 的 `exp` 保持一一对应：

| Tag | McTT 构造子 | Payload                                  |
|----:|-------------|------------------------------------------|
|   0 | `a_typ`     | `level:u32`                              |
|   1 | `a_nat`     | 无                                       |
|   2 | `a_zero`    | 无                                       |
|   3 | `a_succ`    | 一个递归 term                            |
|   4 | `a_natrec`  | 四个递归 term，顺序严格为 `A, MZ, MS, M` |
|   5 | `a_pi`      | 两个递归 term：domain、codomain          |
|   6 | `a_fn`      | 两个递归 term：domain、body              |
|   7 | `a_app`     | 两个递归 term：function、argument        |
|   8 | `a_var`     | de Bruijn 索引 `u32`                     |
|   9 | `a_sub`     | 一个 term 和一个 substitution            |

Substitution tag：

| Tag | 构造子      | Payload                             |
|----:|-------------|-------------------------------------|
|   0 | `a_id`      | 无                                  |
|   1 | `a_weaken`  | 无                                  |
|   2 | `a_compose` | 两个 substitution，第二个参数先作用 |
|   3 | `a_extend`  | 一个 substitution 和一个 term       |

所有整数为 little-endian `u32`。绑定变量使用 de Bruijn 索引，不序列化源代码变量名。`a_natrec` 参数顺序不得按表面语法重新排列。解析器必须检查完整消费、递归深度和资源预算；内核仍须独立执行类型检查与语义检查。

CSR1 不定义 CIC、Rocq 或 Lean 项的线格式。外部证明项必须先转换为上述 McTT 构造子，再由 McTT 检查；不能转换的外部结果只能走显式 `TrustDeclared`。

### 7.16 `DIAG`（可选，变长记录）

记录：

``` text
record_size             : u32
obligation_index        : u32
stage                   : u16
severity                : u16
code_idx                : u32
message_idx             : u32
related_evidence_index  : u32
payload_len             : u32
payload                 : payload_len bytes
```

`stage` 数值：0 = lex，1 = parse，2 = type，3 = vc_generation，4 = translation，5 = solver，6 = certificate，7 = kernel，8 = attestation。`severity` 数值：0 = info，1 = warning，2 = error，3 = fatal。`payload` 由诊断 code 的版本化定义解释；未知 payload 只能忽略显示，不得参与证明判定。诊断和搜索轨迹用于解释，不具有证明效力。

## 8. 身份、确定性与增量验证

### 8.1 身份算法

所有安全相关身份使用 SHA-256，并带有不同的域分离前缀。

- `module_id`：包身份与逻辑模块路径；
- `source_closure_digest`：模块及其语义依赖源码集合；
- `graph_digest`：规范化 HDFG 子图；
- `symbol_id`：模块身份与规范化声明身份；
- `obligation_id`：命题、上下文、假设、依赖、图身份、目标和 VC 生成器身份；
- `trust_id`：信任声明的种类、命题、来源、权威主体、版本和作用域；
- `evidence_id`：VC 身份、证据类型、证明项摘要和内核身份。

名称、行号、临时数组索引、内存地址和时间戳不能单独作为身份。

### 8.2 证明缓存键

证明缓存键：

``` text
SHA256(
  obligation_id ||
  spec_encoder_id ||
  mctt_abi_version ||
  mctt_term_encoding_version ||
  kernel_build_id ||
  assumptions_digest ||
  dependency_evidence_digests ||
  target_descriptor_digest
)
```

### 8.3 失效规则

以下任一变化必须使受影响 VC 及其依赖后继失效：

- 规约表达式或其类型变化；
- 对应 HDFG 子图或图语义版本变化；
- 上下文、显式假设或信任前提变化；
- 证明依赖的 VC 或证据变化；
- 编译器语义、VC 生成器或规约翻译器身份变化；
- 目标描述符变化（仅对目标相关义务）；
- McTT ABI、证明项线格式或内核构建身份变化。

失效后必须重新生成或重新检查。不能取得可靠身份时，整个相关缓存命中关闭，结果回到 `unproven`；不得使用身份 0 或空摘要作为通配符。

源码空白或注释变化若不改变 HDFG、规约项和上下文，可以保留语义证明缓存，但必须刷新来源位置。行列位置不能决定证明有效性。

## 9. 编译、验证与产物签发

### 9.1 编译流程

``` text
corec build file.cr
  -> 前端、类型检查、HDFG
  -> .cir + .ccr

corec build file.cr -s
  -> 前端、类型检查、HDFG
  -> 规约解析与 VC 生成
  -> .cir + .ccr + file.csr
```

`-s` 只控制验证记录生成，不改变 `.ccr`。没有规约源码义务时仍允许输出空 VC 表；编译器自动推导出的性质若存在，也进入同一 VC 模型。

### 9.2 验证流程

``` text
verify file.csr
  -> 校验 CSR 容器、源码闭包和 HDFG 身份
  -> 重建/加载 SpecTerm、上下文、假设和依赖
  -> 搜索候选证明或反例
  -> 翻译为 McTT 项
  -> McTT 独立检查
  -> 更新 VC result、CERT 与 DIAG
  -> 原子写回验证结果
```

验证器写回必须采用临时文件加原子替换，不能留下半写入 CSR。重新打开 CSR 时必须重新核对摘要和证书，不得只读取 `result` 字段。

### 9.3 三段语义可信链

三段证明互不替代：

1.  **Source 到 HDFG**：前端翻译保持源语言语义；
2.  **HDFG 到 Execution Mapping**：映射保持要求的观测语义；
3.  **Execution Mapping 到 Target Encoding**：目标编码保持映射语义。

`.csr` 可保存三段各自的 VC、依赖和证书。前一段通过不推出后一段通过。

### 9.4 三条编码可信路径

| 优先级 | 路径                                                     | 结果                                  |
|--------|----------------------------------------------------------|---------------------------------------|
| 默认   | Translation Validation：逐产物验证编码结果与映射语义一致 | 全部必要义务经内核检查后为 `Verified` |
| 替代   | 已验证后端：后端实现及其证明已验证                       | 满足相同条件时为 `Verified`           |
| 后备   | 显式登记后端信任声明                                     | 经独立策略授权后为 `TrustDeclared`    |

### 9.5 产物状态与签发

| 状态            | 定义                                                   |
|-----------------|--------------------------------------------------------|
| `Verified`      | 所有必要语义义务经验证内核检查，信任闭包无未授权假设   |
| `TrustDeclared` | 未证明边界均有明确且经策略授权的信任声明               |
| `Unverified`    | 存在未证明或不支持的必要义务，且没有获准的信任声明覆盖 |
| `Rejected`      | 存在已验证反例、证据不匹配、无效签名或无效证明证书     |

签发规则：

1.  默认发布只接受 `Verified`。
2.  `TrustDeclared` 必须经过独立策略授权。
3.  `Unverified` 仅允许显式开发或测试流程。
4.  `Rejected` 一律禁止签发。
5.  所有签发产物必须附带 Artifact Attestation。
6.  Attestation 绑定源码闭包、`.cir` 图身份、`.ccr` 摘要、`.csr` 摘要、目标产物摘要、验证器/内核身份、必要义务和产物状态。
7.  签名只证明来源与完整性，不证明语义正确性；签名不能替代验证状态判定。

Artifact Attestation 属于签发清单，不嵌入 `.csr` 的 `CERT` section，以避免产物摘要循环依赖。`.csr` 提供生成 Attestation 所需的义务和证据。

## 10. 优化器消费规则

证明驱动优化只能消费经验证的性质：

- `proved` 且信任依赖闭包为空的性质，才可进入默认优化事实表。
- 依赖 `Axiom`、`External` 或委托信任的性质，默认不得作为无条件优化前提。
- `TrustDeclared` 性质只有在独立策略明确授权相应优化作用域时才可使用，并且优化产物必须继承相同信任状态。
- `unproven`、`failed`、`unsupported` 均不得进入优化器的已证事实表。
- 代码或图发生变化后，相关性质必须按第 8 节失效规则重验。

`.coi` 是可选优化知识 sidecar；`.csr` 是验证义务与证据 sidecar。二者不可合并。`.coi` 不能覆盖 `.csr` 的证明状态，`.csr` 也不承担优化知识缓存。

## 11. 加载器安全与格式拒绝条件

加载器至少必须拒绝：

- magic、版本、文件长度、摘要或目录结构不匹配；
- 重复 section、未知 REQUIRED section、section 重叠或越界；
- 记录长度越界、计数与实际记录数不符；
- 非法 UTF-8、字符串索引越界；
- `TYPE` 或 `TERM` 引用不存在的项，或违反拓扑顺序；
- `CTXT`、`OBLG`、`DEPS`、`PROV`、`TRST`、`CERT` 的索引越界；
- 证明依赖图存在环；
- 非零保留字段或未知保留 flag；
- 重复且内容冲突的身份；
- 证明项未完整消费、超出预算或不符合 McTT 线格式；
- `CERT` 绑定的 VC、上下文、假设、翻译器或内核身份不匹配。

未知非必需 section 可以跳过；未知 `TYPE`/`TERM` 节点若能按长度安全跳过，则只允许将依赖它的 VC 标为 `unsupported`。不能在丢失未知语义后继续宣称证明成立。

任何文件解析失败都不得回退为“空 VC 表”。文件损坏与没有规约是两个不同状态。

## 12. 版本与兼容性

- CSR1 的格式版本固定为 1.0。
- 不支持未知 major version。
- minor 版本只允许增加可选 section 或不改变既有字段语义的扩展。
- 新增必需 section、改变字段语义、改变 proof-term 编码或改变身份算法时，必须升级格式 major version 或对应子协议版本。
- 不提供对旧 TagNode 草案的兼容读取。
- 不允许静默补默认值、静默截断或将未知状态当成空记录。

## 13. A/B/C 验收

| 级别 | 验收目标                     | 必须提供的证据                                                                       |
|------|------------------------------|--------------------------------------------------------------------------------------|
| A    | 规约语义检查与 VC 提取可运行 | CSR1 读写、确定性 dump、边界检查、稳定诊断、损坏文件负例                             |
| B    | 指定验证语料完成证明         | 每条 VC 有结果；已验证反例可重现；未证明与不支持项逐条列出；required 项无未完成状态  |
| C    | 证明证书由 McTT 独立检查     | 内核接受有效证书；拒绝伪造、篡改、错上下文、错假设、错版本证书；内核身份和证据可追溯 |

A、B、C 是递进验收，不是三选一。M3 完成时至少达到 A，指定语料达到 B，内核证书检查达到 C。

## 14. 实施边界与当前状态

本规范冻结的是数据模型、信任边界和线格式；2026-12-01 实核的实现边界如下。

已实现并有测试证据：

- `src/kernel/` 的 McTT 移植可构建（`build_kernel.py`），`build/kernel` 可独立检查证书；
- 编译器 VC 管线与 CSR1 二进制 writer/loader 已接入（`corec --emit-csr` /
  `--csr-out`；80B header、section 目录、必需 section、身份/摘要/拒收）；
- `tests/selfhost/test_spec_grammar.py` 230/230；
- `tests/kernel/test_vc_translate.py` 40/40（CSR1/CERT/篡改负例）；
- SpecTerm 到 McTT 翻译层的**闭 Nat/闭 bool 子集**已接线，`CERT` 由内核检查；
- `tests/kernel/m3_acceptance.py --require-kernel` 输出 **claim=none**：A 12 项、
  B 指定语料（closed_nat 7/7、closed_bool 11/11、boundary 6/6 unsupported）、
  C1–C4 通过；开放/不可译 VC 标 `unsupported`，不冒充已验证。

未实现/未验证：

- SpecTerm 全集（当前只覆盖闭 Nat/闭 bool 等可译子集）；
- SMT 候选证明与反例通道；
- 增量失效、严格门禁、Artifact Attestation；
- 一般证明重写战术、完整 A/B/C 验收（A/B/C 未完成，claim=none）；
- Coq `CoreGraphRice` T5 精化义务（T1–T4 已完成）。

M3 实施顺序与本轮覆盖：

1.  规约表达式语义、类型检查和 VC 提取；
2.  `TYPE`、`TERM`、`CTXT`、`OBLG`、`PROV` 的确定性生成；
3.  CSR1 容器、加载器和完整边界检查；
4.  McTT 翻译桥与证明项线格式；
5.  `DEPS`、`TRST`、`CERT`、`DIAG` 接线；
6.  SMT 候选证明与反例通道（未实现）；
7.  增量失效、严格门禁、Artifact Attestation（未实现）；
8.  A/B/C 验收和负例突变测试（本轮只有 claim=none 的证据脚本，未完成）。

实现不得自行决定 VC 语义、信任级别、状态转换或未知字段行为。若实现发现本规范与 V6 语言语义或 `kernel-spec.md` 冲突，必须先修订规范，再实施。

------------------------------------------------------------------------

## 15. 必须同步的仓库文档

完成本规范定稿后，相关文档必须采用以下统一约定：

| 文档                                                             | 同步内容                                                                                      |
|------------------------------------------------------------------|-----------------------------------------------------------------------------------------------|
| `docs/maintainer/design/spec-design.md`                          | 删除旧 TagNode/CIC/`spec fn` 描述；采用 CSR1、McTT、四种 VC 状态、独立可计算性维度与显式 TRST |
| `docs/maintainer/design/core-v6-architecture.md`                 | 将本文件列为 `.csr` 唯一格式规范；保留 `.cir`、`.ccr`、`.csr` 职责分离及三段可信链            |
| `docs/superpowers/plans/2026-11-29-core-v6-t0-implementation.md` | S18 引用本规范；CSR1 最小闭环已实现，A/B/C claim=none，SpecTerm/SMT/增量失效仍未完成         |
| `docs/ir-schema/coreir-schema.md`                                | 移除 `.csr` TagNode 和规约节点；`.cir` 只描述 HDFG，`.ccr` 只描述格形态载体                   |
| `docs/project-book.md`                                           | 将规约描述更新为从 `.cr` 内联规约到 `.csr` VC/证据，再到 McTT 检查                            |
| `docs/glossary.md`                                               | `.csr` 定义为验证义务与证据 sidecar；`.corespec` 退役不等于 `.csr` 退役                       |
| `docs/z-vision.md`                                               | 将 CIC 信任根表述更新为 McTT                                                                  |
| `docs/maintainer/adr/adr-0009-spec-system-v2.md`                 | 标记为历史决策，注明 CIC 路线已被 McTT 决策取代                                               |

以上同步不得把“设计定稿”写成“已验证”；已实现范围以 §14 的逐条边界为准，
A/B/C 仍按 claim=none 记录。
