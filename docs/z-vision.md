# Core 愿景（Vision）

> 定位：受众 = 所有读者（开发者/维护者/学术）；状态 = active；本文件是愿景陈述，技术细节以各 design 文档为准。

> 本文件陈述 Core 的长期目标与动机。技术细节见各设计文档；进度见 `TODO.md`。

---

## 目标一：软件资产的语义不因技术更替而失效

现状问题：软件以“源码 + 编译产物”保存，两者都绑定具体技术代：语言、硬件、执行范式。范式迁移时（新硬件架构、量子计算等新执行模型），现有软件需要重写或翻译；重写过程中，程序蕴含的语义（“这段代码保证什么”）进一步丢失。

Core 的路径：语义保留。IR（HDFG）保留全部语义信息，与执行硬件解耦。范式迁移时语义不变，只更换后端映射；验证器、优化器、未来后端都从同一张图读取完整语义。

状态：语义保留已实现（HDFG + region、state edge 和 provenance）。范式映射表中，存储部分已定稿：语义本体是存在格（Materialization Space）。格层涉及四个方面：哪些 materialization 合法，哪些可以共存，哪些代表同一个 Entry 与 version，哪些转换保持语义。缓存语义与字节内存均为该层的映射实例，见 `docs/maintainer/design/materialization-space.md` 第 2.1 节。执行部分处于设计态（每个范式一张表）。

三层映射结构：范式、图、格、编码。图 = 关系空间（跨范式的统一表示：非因果、模糊分支、超图灵标注，见 `docs/maintainer/design/execution-annotation-space.md`）。格 = 状态与存储空间（内存模型 = 中间存在空间，见 `docs/maintainer/design/memory-model.md` 与 `docs/archive/memory-model-capability-lattice.md` 第四节）。编码 = 物理编码空间（把格编码到具体实现；2026-08-27 更名：原“二进制”硬编码经典惯例，违反零硬件惯例，量子、模拟和光学都不是二进制）。跨范式发生在图层。超图灵性属于图，不属于格。格的价值在于表达空间不受有限范式限制，不同范式各自寻找自己的格映射，格本身不依赖具体范式。v4 定稿原则（`docs/archive/memory-model-capability-lattice.md`）：规则封闭对象开放（层规则零签名）、无格承诺（格代数 = 映射参数）、能力不提升一等公民（语义还原到图上，授权归治理层）、寄存器分配 = 缓存语义映射实例（`docs/maintainer/design/regalloc-cache-mapping.md`）。

## 目标二：形式化验证要求降到普通程序员可用

现状问题：形式化验证（Coq/Lean 系）学习成本极高，五十年来只在少数专家中使用，正确性证明无法进入主流软件开发流程。

Core 的路径：规约用 Core 语言本身书写（`#check`、`#ensure`、`#invariant`、`#variant`），编译器把可译子集翻译成 McTT 项，健全性由 McTT 内核独立检查；SMT 只搜索候选证书，不是信任根。用户写意图，证明由内核判定。

状态：设计定稿，M3 实施中。规约语法与 VC 提取已入 `.cr`。CSR1 二进制 sidecar 与闭 Nat 证书通道已接入 `corec` + `build/kernel`。开放或不可译 VC 保持 unproven 或 unsupported，未冒充已验证。

## 目标三：一门语言覆盖从零基础到系统编程的完整路径

现状问题：教学语言与生产语言是两套，学了要重学；系统编程语言（C/Rust）学习成本高，与教学语言脱节。

Core 的路径：渐进式学习路径。同一门语言从基础（DAG）到系统编程（字节级、并发与规约），概念只增不减，不需要切换模式（见 `docs/developer/tutorial.md`）。

状态：语言本体已实现，包括自举成功、ELF 后端、apx 后端快路径（binary64）、并发、指针三 pass。

---

## 技术背景（推进时机）

- 语义保留：CompCert 已证明“保留语义的编译”可行（其正确性定理即 semantic preservation）。Core 把它从“编译器的证明目标”变成“语言的设计目标”。
- 验证要求降低：SMT 求解器成熟（Z3/veriT），证书化验证有先例（SMTCoq：求解器不可信，健全性在内核），要求降低的技术前提已经具备。
- 范式多元化趋势：量子与异构硬件在演进，范式无关的语义层是尚未被占据的位置（现有语言都绑定经典执行模型）。

## 边界（非承诺）

- 量子等新范式的实用化时间不在 Core 控制内；Core 保证的是图能表达这些范式，不保证这些范式会出现。
- 验证体系（目标二）当前为设计态，实施时间取决于推进。
- 分布式与概率 pass 为设计态（见对应文档）。
- 本文件描述长期目标；当前可用的能力以语言本体为准（自举、ELF、并发、指针安全）。

---

## 关联

- 哲学与技术总纲：`docs/project-book.md`
- 执行模型：`docs/maintainer/design/execution-model.md`
- 验证体系：`docs/maintainer/design/spec-design.md`
- 学习路径：`docs/developer/tutorial.md`
- 进度：`TODO.md`
