# V6 缺口登记（滚动更新）

> 定位：受众 = 维护者/实现方；状态 = 滚动登记；规则 = 只登记未实现、未验证或阻塞项，不把设计结论当成完成。

## 当前状态（2026-12-01 实核）

- 决策基线：S1–S27、E1–E5、I1–I11、26 项细化、G1–G5 已记录；架构冻结审查通过（设计基线）。
- M0：Bootstrap V6 lexer/layout 与 V6 parser（`v6=True`）已实现并通过测试（bootstrap 侧 64/64、69/69）。Bootstrap 构建路径与 `module_loader` 已切到 `v6=True`；`build_selfhost_native.py` 在 V6 语料上 BUILD SUCCESS（corec/corearch/corelsp）。
- Λ0 迁移：`build_selfhost_native.py` 清单内 98 个 `.cr` 已迁移（0 不可转换；ledger 反向逐字节相等；迁移工具 43/43）。`tests/` 语料尚未迁移。
- `./build/corec check src/compiler/main.cr`（V6 默认构建路径）RC=0，耗时 7 秒（2026-11-30）。
- `full-bootstrap`：本地 `CI_JOB_NAME=full-bootstrap nice -n 19 bash src/ci/run.sh` → RC=0，235s；corec2/corec3 各 2010 funcs / 326763 instrs，cmp 逐字节相同（证据 `build/v6_migration/full_bootstrap4.log`）。
- 自举构建路径（M0-2 的边界）：完整 V6 语法面仍是独立 V6 parser（`parse-v6`/`check --v6`）；自举构建读 V6 文本走 legacy parser 的 **V6 子集补丁**（`@[!pub]`、`type S = <...>`、具名关系字面量、`this`、`next`、过程体 Match 臂）。因此“构建路径”与“完整 V6 语法面”目前是两条读取路径，双前端一致性（M0-5）未完成。
- 语料迁移：`tests/suite/*.cr` 已批量迁移（33 档；4 档 `at_test*` 含 V6 已删除的 `@inline/@NoBoundsCheck` 注解读法，登记为 M0-6 待更新）。`tests/probes` 与 `tests/selfhost`/`tests/bootstrap` 的内联语料未迁移。
- 可见性缺口：V6 §2.6 只给函数标签 `@[!pub]`，没有给全局绑定的公开标记位；自举库可见性仍需要它。Λ0 迁移**保留全局绑定的 `, pub` 绑定标签**（参考 V6 parser 接受；公开 API 闭包属 M1），否则跨库常量（如 `CONC_*`）在迁移后不可见。
- 自举构建的可扩展性：整编译器单元在 IR gen 后有 32 万指令/20 万变量，`region_check` 等诊断 pass 会超过 5GB 内存；full-bootstrap 用编译器已有的 `CORE_SELF_HOST=1` 自举模式跳过这些诊断 pass（不改变代码生成）。默认模式下对超大单元的可扩展性待单独治理。
- M1–M4：已按 T0 计划推进；2026-12-01 实测状态见下方“M1–M4 状态总览”。
  M2/M3/M4 的已完成范围只按对应收口节与测试证据计；A/B/C 仍 claim=none。
- G2：设备验证阻塞。强形式在当前合成框架不可证，`coq/analysis/StrongUndecBlocked.v` 记录证明；待路线 A/B 裁决。
- G3：Rocq CI workflow 已合并且可启动；失败根因已确认为 `external.sh` 克隆后 `external/coq-library-undecidability/theories` 不存在（不是 opam），待修复。

## M0 缺口

| 编号 | 缺口 | 影响 | 状态 |
|---|---|---|---|
| M0-1 | Bootstrap 默认入口走 v4；`module_loader`/CLI 未切到 `v6=True` | Λ0 前不能默认解析 V6 | 完成（`build_selfhost_native.py`、`bootstrap/corec/utils/module_loader.py` 已切；bootstrap 构建三产物 SUCCESS） |
| M0-2 | 自举前端（`src/compiler/lexer.cr`/`parser.cr`）V6 语法支持 | 两前端一致性/自举 | 部分：完整语法面完成；构建读路径是 legacy parser 的 V6 子集补丁（`@[!pub]`/`type S = <...>`/具名关系/`this`/`next`；2026-12-01 补 `and` 连续声明组、tuple 类型/索引、序列展开、动态映射、关系投影与更新） |
| M0-3 | 真实 `src/`/`tests/` 语料未迁移到 V6；迁移工具已试算但未落盘 | Λ0 构建 | 部分：清单内 98 档已迁移并可用于构建；`src/` 非清单 27 档已迁移；`tests/suite` 34/37 通过 V6 语法面（`apx_conversion_test`/`go_parallel_test`/`opt_dex_test` 靠构建面兼容仍可跑），`tests/selfhost`/`tests/bootstrap` 内联语料已无 V6 致命项；`tests/probes` 16/22 通过 V6 语法面（其余保留为拒绝探针，见 M1-B3/B4） |
| M0-4 | 迁移工具登记 557 组跨行圆括号、`next` 标识符冲突等不可安全转换项 | Λ0 迁移 | 完成（清单语料 0 不可转换；跨行圆括号折叠、组内行注释转块注释、`next` 标识符改名、Match 臂补 `\|`、ledger 逐字节反向） |
| M0-5 | 双前端一致性套件（token/规范化 AST/接受拒绝/诊断码/位置） | M0 出口 | 完成（2026-12-01 扩展）：`tests/selfhost/test_v6_frontend_parity.py` **35/35**（25 正例 + 1 acceptance-only 正例 + 0 build-acceptance 正例 + 9 负例 + 0 known divergence），已挂 `src/ci/selfhost_tests.list`。正例三面接受 + `build`/运行语义一致；acceptance-only 正例固定“三面接受”，不声称运行语义；负例 rc=1 且主诊断码与首个 `-->` 位置相同。A（`and` 组）、B（tuple 类型/索引）、C（序列展开/动态映射/关系投影/更新）的读取/检查面均已补 build parser；关系投影、更新、序列展开已补运行期。C 的剩余运行期表示见下节。不做逐字节 AST 对拍（两实现形态不同、V6 面无归一化 dump） |
| M0-6 | 旧语法拒绝（`struct`、`pub fn`、`&self`、`auto` 等）与全套测试更新 | M0 出口 | 完成（2026-12-01）：默认 build/check 路径 strict，`tests/selfhost/test_m0_strict.py` 17/17 拒绝 8 类旧形；`CORE_LEGACY=1` 仅迁移期显式 opt-in，由 `src/ci/run_tests.py` 与相关 CI job 设置，默认用户路径不设置。历史条目的“构建读路径仍接受旧形”仅描述 legacy opt-in。原记录：V6 语法面拒绝表已加并全绿 —— bootstrap `test_v6_parser` 69/69（新增 `&mut self`/尾部 `, pub`/`let`）、selfhost `test_v6_syntax` 54/54（新增 `pub fn`/`&self`/`&mut self`/尾部标签/单行 `@hotpatch`/花括号体/结构字面量/`let` 负例，断言 rc=1+P01）。`at_test.cr`/`mini5`/`mini7` 已去掉已删除注解并 V6 化（`check --v6=0`、`build=0`、`run=0`）。**构建读路径（legacy parser V6 子集）仍接受旧形**。2026-11-30 移除评估：**当前不可移除**。最小残余：① `src/` 6/124 档未过 V6 语法面 —— `bits.cr`/`conc.cr`/`os/linux/runtime/conc_cpu.cr` 用绑定 `, pub`（M0-9 规范缺口），`hash.cr`/`hashmap.cr`/`rawbuf.cr` 用 `import internal::bytes/word`（文档 2.3 只允许单段导入，嵌套目录导入的 V6 写法待 M1 裁决）；② `tests/suite` 3 档（`apx_conversion_test`/`go_parallel_test`/`opt_dex_test`）、`tests/probes` 6 档仍靠构建面兼容；③ `tests/selfhost`/`tests/bootstrap` 内联语料 43 个文件含 `struct` 声明、39 个含 `Name { ... }` 结构字面量、9 个含 `&self`/`&mut self`、10 个含 `self.`、6 个含尾部 `, pub:`、5 个含 `pub fn`、4 个含 `auto`、3 个含 `continue`（其中部分是 `test_v6_syntax`/`test_v6_parser`/`test_v6_migrate` 的**负例/反向样例**，必须保留旧形）。移除兼容 = 迁移上述全部语料 + 先补两项规范（嵌套导入语法、类型/全局公开标记），属 M1 工作 |
| M0-7 | `full-bootstrap`（corec2 == corec3）在 V6 语料下通过 | M0 出口 | 完成（2026-11-30 本地 RC=0/235s；最新 parser/module 修复后主代理复跑 RC=0；run.sh 用 `CORE_SELF_HOST=1` 规避诊断 pass 的 OOM）。同日 canary 按 E3 重锁 4 条 `.ccr`：canary_elf 逐字节不变（无代码生成回归）；pa_* 源不变、大小不变，仅 STR/SYM 元数据变化；gt_* 的 +24B = +8B 编译器侧元数据 + +16B M1 语料字段改名（旧值留痕见 `tools/baseline/canary_values.tsv`） |
| M0-8 | 规范语料审计剩余 9 个非编译片段（类型片段/负例/`...` 占位/`syntax(...)` DSL） | 规范一致性 | 部分 |
| M0-9 | V6 无类型/全局绑定的显式公开标记：Λ0 保留全局绑定 `, pub`；迁移后的记录类型只有存在公开成员（`@[!pub]` 方法或 pub 字段）时才恢复导出，用户库私有类型不静默导出（S11 诊断保持可观察）。`@[hotpatch(ver=N)]` 标签版本已接入构建路径 | 跨库常量/类型可见性 | 规范缺口，待 M1 公开 API 闭包或补规范（显式类型导出语法仍缺） |
| M0-10 | 整编译器单元（32 万指令/20 万变量）在默认模式跑 `region_check` 等诊断 pass 会 OOM；full-bootstrap 暂用 `CORE_SELF_HOST=1` | 大单元可扩展性 | 未解决（不阻塞自举；建议单列 TODO） |
| M0-11 | `grammar/core.ebnf` 仍是 v4 语法，与 V6 权威文档 `docs/developer/syntax.md` 不一致 | M0 出口文档一致性 | 完成：已按 V6 重写为 M0 语法面（file header、函数标签组、type/Enum/Interface/Impl、绑定、关系/映射/序列、表达式、Pattern、Match、控制流、规约标注）。导入按文档 2.3 只写单段，构建面 `import a::b` 兼容在注释与 M0-6 残余中登记；M1+ 语义不复制 |

### M4-PC（2026-12-02）

- 已实现 `ConstraintEvidence` / `ProofCarryingConstraint` / `VerifiedProofReceipt`
  / `CertifiedClassification` 与分类门禁；FIXPT/MUTUAL 只在 receipt 验证且
  graph/constraint/solution 身份一致时升级。
- 有限 2 元格 10 条闭 Nat/bool 义务写入 CSR1 kind 7/10/16，10/10 CERT 由
  `build/kernel` 独立检查通过（`test_pc_selftest.py` 11/11）。
- 已新增内部 `.pc` 约束输入 + `corec pc-verify`（52/52），普通源码仍无自动
  producer；region 身份绑定/CSR1 digest 对齐仍缺。TRST 与映射消费已接。
- 验收记录：`docs/superpowers/implementation/2026-12-02-v6-m4-pc-acceptance.md`。

### M0-5 残余（读取/运行期边界，非 M0 出口阻塞）

- C（2026-12-01 完成读取/检查面）：序列展开 `[...xs, item]`、动态映射
  `{"k": v, [k]: v}`、关系投影 `u.{name}`、关系更新 `u... { name: ... }`
  均已由 legacy build path 接受；checker 对 spread 取源序列元素类型并把
  字面量视为 `[T]`，对动态映射推断键/值，对投影/更新校验字段后保持基底
  关系类型。parity 以 2 条 acceptance-only（spread/dynmap）和 2 条
  build-acceptance（投影/更新）固定三面接受（后两者另要求 build rc=0）。
- **关系投影运行期（2026-12-01 完成）**：单字段投影降为选中字段读取（结果
  类型 = 字段类型）；多字段投影构造隐藏结构关系（按投影顺序选字段），结果
  类型 = 该结构；parity 以 2 条 build+run 正例固定。
- **关系更新运行期（2026-12-01 完成）**：具名关系 base（简单 ident 或
  field）先求值一次；patch 值按源码顺序各求值一次，重复字段后者覆盖；
  未更新字段从 base 复制，结果仍是同一具名关系类型。parity 以“保留未更新
  字段”和“patch 只求值一次/后者覆盖”两条 build+run 正例固定。
- **序列展开运行期（2026-12-01 完成，固定长度源）**：`[...xs, item]` 先按
  源码顺序各求值一次（spread 源只一次），长度 = 静态元素数 + 各源静态长度，
  分配新序列并复制；parity 以局部数组和定长参数两条 build+run 正例固定。
  源长度必须静态可知；函数返回数组/动态长度切片的 spread 仍不安全，属后续
  里程碑，不能声称已支持。
- **运行期边界（不静默）**：动态映射的 ELF 运行表示仍未实现；parity 以
  acceptance-only 固定三面接受，不声称 build/run。动态长度 spread 的运行时
  表示同样属 M1/M2。

## M1–M4 状态总览（2026-12-01 实核）

| 里程碑 | 已实现并被测试覆盖 | 仍未实现/未验证 |
|---|---|---|
| M1 | 四维 HDFG 分类框架（DAG/含环、ITER/FIXPT/UNKNOWN、相互约束、知识状态）与 `tests/selfhost/test_v6_classification.py`；M1 语料 53/53；enum payload/generic/tuple product 回归已修 | 完成（2026-12-01 接受，2026-12-02 收尾）：FIXPT/MUTUAL 无 proof-carrying constraint 输入时按 S16/S23 保留 UNKNOWN + candidate；V6 源码面无该输入，分类器“不猜测”即 M1 完成口径；M1 53/53、分类 41/41；详见 `docs/superpowers/implementation/2026-12-01-v6-m1-m2-acceptance.md` |
| M2 | 错误通道、函数值/闭包 ABI、`*mut`/one-past/自由指针/`allocat`、go/await/yield、`.ccr v12` 七字段与生产者；M1M2 57/57，指针/内存/存在格/并发定向全绿 | 完成（2026-12-01 接受，2026-12-02 收尾）：匿名 ENT 已覆盖字符串/int 常量与非常量表达式（kind 0/1/2）；栈 env 优化、分布式 authority、真实非 cpu 执行属 M4 而非 M2 出口，详见 M1/M2 acceptance |
| M3 | 规约语法 **230/230**；CSR1 **40/40**；内核证书套件（bool 2/2、enum 2/2、simp 1/1）；A/B/C 证据脚本（claim=none） | A/B/C **未完成**；SpecTerm 全集、SMT 候选证明/反例、增量失效、一般重写战术仍缺 |
| M4 | `tests/m4/run.py` **104/104**；非因果骨架 **170/170**；placement/CSR1、Core.toml execution、apx、CPU↔CPU 假异构已接入 | 非 cpu 执行/迁移仍 UNKNOWN（无设备代码）；placement 未进入 codegen；反射 `@graphInfo`/`@existenceInfo`/`@annotationsOf`/`@obligationsOf` 仍显式 Unknown；`syntax(...)` 仅 expression 子集 |

历史登记（原始 M1–M4 范围，保留作对照，不再表示“未开始”）：M1 具名关系/动态映射/元组序列/结构兼容/别名递归/Enum payload/泛型约束/Pattern 全集/错误集合/条件绑定/HDFG 分类；M2 函数值/闭包/间接调用 ABI/泛型方案/动态调用/指针权限/`allocat`/go-await-yield/存在格七字段；M3 规约表达式/`#invariant`/`#variant`/VC 提取/McTT 接线/证书检查/A/B/C；M4 `@comptime`/反射 schema/声明生成/`syntax(...)`/卫生预算/执行域/非因果分类/解空间/七类映射/特殊语义。

## M1 阻塞（M0 出口登记，含证据与位置）

| 编号 | 阻塞 | 证据 | 处置 |
|---|---|---|---|
| M1-B1 | 具名关系字面量缺少**期望类型传播**：同一字段名集合对应多个记录时，`b : SBox = <val: "world">` 的显式标注不参与选择，解析期按字段名取首个匹配（Box）→ `TA02 Variable declared as SBox, got Box` | `tests/suite/generics_test.cr`（已恢复原歧义用例并 ALL PASS）；`tests/suite/m1_pending/expected_type_relation_literal.cr` 保留独立回归 | **完成（2026-11-30 最小闭环）**：parser 多匹配时产出哨兵 `$v6.pending_named_relation`；checker 在注解绑定与 `return` 处按期望 `TYP_NAMED` 解析并回写结构体下标；无期望类型时报 `error[TG03]` 歧义。同批加 `relation_structurally_compatible`（§5.10：目标字段全在源中、按名+类型递归，源可更宽，深度 8），与既有类型引擎并存 |
| M1-B2 | B04 借用误报：`q := &x; *q = 99; if x != 99` 报 `Cannot use 'x' while it is borrowed`。bootstrap v4 管线同样报 B04，说明不是 V6 迁移引入；`build` 面不拦截（suite 可跑），`check` 面 rc=1 | `tests/suite/ptr_arith.cr`、`tests/suite/apx_conversion_test.cr`（后者 check rc=1 / build+run rc=0） | 需与 v4 语义/用例意图对拍后裁定（改 checker 借用规则或修用例），登记为 M1 阻塞，不在 Λ0 改语义 |
| M1-B3 | V6 删除 `cast` 且**无等价转换原语**：`d cast int` / `cast<int>(x)` 均无 V6 写法；数值转换需标准库 API 明确来源/目标/舍入/失败策略 | `tests/probes/p_dex.cr`；`tests/selfhost/test_cast.py` 已覆盖旧形拒绝 | 探针保留为 V6 拒绝例（rc=1 预期）；M1 补转换 API 后重写 |
| M1-B4 | `tests/probes` 实际 22 档，runner `PROBE_TOTAL=29` 硬断言不匹配（runner 未挂 CI，仅 baseline 对拍用）；22 档中 16 档通过 V6 语法面，6 档为构建面兼容/拒绝探针（`p_annots`/`p_annots2`/`p_dex`/`p_enum`/`p_ffi`/`p_opt`/`p_spawn` 中的相应项） | `ls tests/probes/*.cr | wc -l` = 22；`tools/baseline/probes_run.sh` 头部 | M1 重整探针清点与 README（含 rc 预期从 v4 基线切到 V6）后才能启用 baseline 对拍 |
| M1-B5 | 调用实参兼容检查缺失：`fn take(x: int) -> int` 以 `take("a")` 调用、或记录参数类型完全不同的实参，`check`/`build` 均 rc=0，无 TF 诊断 | `tests/m1` B5 调用实参族 + `build/v6_migration/m1_args/` 正负例 | **完成（2026-11-30）**：非泛型直调（`infer_call_args_checked`，TF07）、非泛型方法（param_skip=1）、泛型接收者经 Interface 契约（TF10）、枚举构造 payload（TM06/TM07）均已核对；数值字面量/None/dyn/泛型/数组↔切片/int-bool 惯用法按规则跳过。泛型函数实参的模板级约束求解仍按原 `infer_gen_call` 走（不重复模板检查） |

## M1 首版测试基线（2026-11-30，`tests/m1/`）

- 语料：43 档。首版 30 档 = `b1_expected_type`（5）· `b2_structural`（5）·
  `b3_payload_generic`（7）· `b4_patterns`（13）；残余收口新增 13 档 =
  `b5_errors`（7）· `b6_tuple_generic`（6）。每档文件头 `// m1:` 写明
  `feature` / `expect` / `judge` / `code` 或 `exit`；判定出处 =
  `docs/developer/syntax.md` §3/§5/§6/§10/§11/§17.7 + T0 M1 范围 +
  S2–S9/S14/S16/S23。
- runner：`python3 tests/m1/run.py`（`--case`/`--group`/`--list`；逐档
  `clean-cache`，`nice -n 19`，临时产物仅 `tests/m1/.work/`）。每档先过
  `parse-v6` 语法门，再按 `judge=run|check|v6|both` 断言运行退出码 / 主诊断码 /
  两前端同判。
- 首版基线快照（2026-11-30 08:20，`build/corec` 为 08:18 重建版）：**30 档，
  通过 12，失败 18（40%）**。失败分类：build-parse-gap 9 · build-reject 4 ·
  code-mismatch 1 · reject-missing 2 · forbidden-diagnostic 1 · run-exit 1。
- B5/B6 残余收口快照（2026-11-30 09:01，`build/corec` 为 09:00 重建版，只跑
  新组）：**13 档，通过 6，失败 7（46%）**；B5 2/7 · B6 4/6。失败分类：
  run-exit 5 · reject-missing 2。通过面 = catch 成功路径、`match?` some、
  tuple product 穷尽正例、泛型方法 dispatch、泛型方法签名不匹配（TF01）、
  泛型实参不匹配（TF07）。红面 = catch 错误分支（返回 61）、未匹配传播
  （62）、`Err` 载荷（2）、错误集合合并（58）、`match?` 无匹配未产出 none、
  tuple product 缺臂被接受、泛型方法实参 `x.scale("two")` 被接受。
- 合计（算术和；按指示未在 09:00 编译器上重跑首版 30 档）：43 档，通过 18，
  失败 25。
- 基线暴露的 M1 未实现面：实参位置的期望类型传播（`box_len(<val: ...>)` 仍
  `TG03`）、序列元素位置的期望类型传播、`check --v6` 仍只判语法（语义拒绝不落地）、
  Enum payload 构造参数不查类型（`Text(42)` rc=0）、Optional 值分支 refinement
  运行期错值（`int?` 匹配返回值 241）、Bool/元组穷尽性、Guard/范围/OR/具名关系/
  `match?`/条件绑定/`catch` 的构建面读取路径、Interface 同名方法被误报 `N11`；
  收口新增：`catch` 错误/传播路径与 `Err` 载荷运行期错值、`match?` 无匹配分支、
  tuple product 覆盖、泛型方法实参类型。
- CI 挂点：runner 当前**按设计为红**，登记在
  `tests/harness/ci_hook_allowlist.txt`，未挂 `selfhost-tests`；M1 语义落地并转绿后
  移出白名单，改挂 `src/ci/selfhost_tests.list`。`test_ci_hook_coverage.py` 保持
  PASS。
- 本批未覆盖：§17.7 四维分类（S16/S23）目前没有稳定的 profile 观察通道；`dyn`
  （S14）、`[T; N]`（S4）与用户 `Iterable`（S9）留待后续语料批次。

## M1 语义收口（2026-11-30）

M1 语言语义范围在本轮收口（`tests/m1/run.py` 默认 **39/39**；`m2_errors/` 不计入）：

- **catch 后置子句**：parser 产出 `V6_CATCH_STMT`（被捕获节点 + EXPR_ARM 恢复臂），支持单行/Layout 臂、表达式或 `return` 臂体、独立 `catch` 诊断；checker 推断成功值类型（`x := call()` 取绑定类型）、绑定恢复臂模式（Enum/元组/关系内 ident 为 dyn）、臂体结果类型不匹配报 **TM02**；IR 成功路径传递被捕获值。
- **`match?` 完整语义**：表达式臂体包 `Some`；无 `none` 臂时注入 `none => none` 钉住空分支；无 irrefutable 臂时末尾补 `_ => none` ⇒ 未匹配→`none`（B5-04/B5-05）。
- **tuple product 穷尽性**：bool 元组（arity≤8）按笛卡尔积位图判定，完整覆盖穷尽、缺失组合报 **TM03**；非 bool/超宽元组保守“不可判”。
- **泛型方法/实参**：泛型接收者经 Interface 契约解析时按签名核对实参（**TF10**）；非泛型直调/方法（**TF07**）、Enum payload（**TM06/TM07**）已覆盖。
- **B4 Pattern 面**：guard 不参与覆盖（`true if flag` + `false` → TM03）；bool 有限域掩码；具名关系模式按 scrutinee 记录解析；范围模式 IR；OR 模式臂展开；refutable destructuring → **TM09**；无 else 的结果式 if → **TC03**；单行 `if cond: expr` 体。
- **canary（E3）**：canary_elf / pa_ccr / pa_static_ccr 逐字节不变；gt_* 的 NOD/ENT/EDG/CASE 段大小不变；gt STR 唯一新增 = `$v6.pending_named_relation`（M1-B1 哨兵 +30B），其余为 TYPE/SYM 期待类型/类型行元数据（未做 pre-M1 参考构建逐字节 diff，已写入 tsv 归因段）；D1 5/5，值表按 E3 重锁并留旧值。

### M2 运行期错误通道（2026-11-30 收口）

- **表示/ABI**：`Outcome` 的 Err 完成态用两条普通隐藏全局 `__m2_err_flag` / `__m2_err_value` 承载；仅当程序 AST 含 `Err` 或 `catch` 时注册（`m2_prescan`），无错误语法的程序零全局/零 footprint。`.ccr` 格式未变（v12 另行推进）。
- **产生与跨函数传播**：`return Err e` 写 flag+payload 并返回 dummy 0；调用点 `IR_CALL` 后 **fail-fast**（`m2_emit_propagate_check`），函数体语句后、显式/隐式 return 处同样检查；M2 程序禁用纯函数 lazy thunk，避免调用被推迟到 force 点后无法观察 flag。未处理错误沿调用链传播。
- **catch**：先执行被捕获节点并抑制传播，flag 置位时按“payload 值”匹配恢复臂（Enum tag/字符串 `str_eq`/int/bool/char/绑定/通配）；命中则绑 payload、清 flag、执行 handler；未命中保留 flag 继续传播。
- **main 未处理错误**：main 传播路径返回 **退出码 1**（错误完成可观察为 abort 状态；`__m2_err_value` 仍保留 payload，错误值渲染/诊断文本属后续）。
- **错误集合推导/摘要（编译期，仅内存）**：`CORE_M2_ERRSETS=1` 时 `check` 结束打印 `errset <fn>:`；集合 = 直接 `return Err` 的 **qualified payload 类型**（`E.Variant`，字符串记 `string`）∪ 被调函数摘要，随后减去本函数 `catch` 已处理的 qualified 项；`CORE_M2_ERRSETS_DEBUG=1` 额外打印 `[m2-handled]`。摘要不写 `.ccr`，不改变类型检查/诊断结果。
- **验证**：`tests/m1/cases/m2_errors/` 4/4（02 catch 错误分支、03 未匹配传播、06 Err payload 绑定、07 错误集合 union；runner 默认排除，`--include-m2` 加入）；B5 case12 回退绿；`build/v6_migration/m2_unhandled_main.cr` run rc=1；03 摘要 load/inner 只含 `LoadError.Denied`、main 为 `-`；07 main 为 `-`。
- **已知限制**：`return Err <变量/参数>` 的动态 payload 类型无法静态展开（摘要保守省略）；main 的 payload 只以通道值存在，未做错误文本渲染；`catch` 的 handler 结果替换仅对表达式 catch 有意义（语句 catch 的结果仍是成功值）。

## 验证/治理缺口

- G2：待裁决 A（合成弱形式）或 B（保留强语句并移出 classic/description）。
- G3：workflow 运行失败；需修复 opam/构建并让 develop 通过。
- T5：Coq marking/`valid_graph` 精化未完成。
- 审计：当前白名单不检查公理集一致性；`StrongUndecBlocked.v` 表明 `H10C_SAT_undec` 与 classic 不一致。

## 记录规则

1. 每完成一项，更新对应行状态并附测试/提交证据。
2. 新增缺口必须写编号、影响与状态；不得只写在对话里。
3. 设计结论已写入文档但未实现/未验证的，状态仍为“未完成”。

## M2 函数值与闭包 ABI（2026-11-30 收口）

- **表示**：函数值统一为 `[code, env]` 2 字对象；非捕获 env=0；raw FFI/子图引用仍保留原 code 指针语义。
- **ABI**：入参 `IR_CALL_IND`（s1=code，s2=首实参，s3=实参数）；隐藏环境 `env` 固定为第 0 实参；值适配器 `__fnval$N$orig(env, p...)` 调原函数；ELF FNADDR/link patch 与 interp 名解析双面已通。
- **捕获**：checker 捕获集合（name/ti/mut）；不可变捕获按值快照；**可变捕获共享 1 字 cell**，closure 内读写经 cell；block lambda 创建前做捕获预扫描。
- **逃逸/物化（C 阶段 1 + task-58）**：checker use-set（直接调用/传参/返回/其他）作为生命周期证据；决策层输出
  `eliminated` / `local` / `long`（见下节）。env 仍分配在函数 **arena**，`long` 只记录
  `blocker=arena-lifetime`，不声称已做机器栈布局。`CORE_M2_ESCAPE=1` 可观察
  确定性的 `[materialize]` 行与既有 `[escape]` 行。
- **动态调用**：`CORE_M2_DYNCALL=1` 输出；let 的 `if/else` FNREF 候选集可输出 `SET(...)`，其余 `UNKNOWN`（不强行唯一化）。
- **验证**：`tests/m1/cases/m2_fnval/` 8/8（apply/return/captured/generic/escape/mutable/non-escape/candidates）；B5 3/3（`--include-m2` 组独立回归）。
- **后续缺口**：栈/区域 env 分配与生命周期证明；动态候选的数据流来源合并（参数/字段来源仍 UNKNOWN）；组合 `>|` 与函数值一等值的更完整 HDFG 边。

### M2 闭包环境物化决策（task-58，2026-12-02）

- **捕获关系**：沿用 checker 的 `closure_caps`（name/ti/mut），`[materialize]` 的
  `caps=N:name,...` 按创建序输出全部捕获名。
- **逃逸/生命周期**：以 use-set 为证据——仅直接调用 = 不逃逸；传参/返回/其他值使用
  = 逃逸；无使用的捕获闭包 = 死代码。未绑定/直接返回的捕获闭包保守按 long。
- **决策**：
  - `eliminated`：零捕获，或捕获闭包从未使用；env 用空环境常量 0，不分配/不填捕获；
  - `local`：捕获闭包唯一用途是直接调用（NONESC）；env 仍在当前函数 arena；
  - `long`：传参/返回/其他逃逸或未知；env 仍在 arena，`blocker=arena-lifetime`
    明确记录未做机器栈/长生命周期布局。
- **输出**：`CORE_M2_ESCAPE=1` 时每个 lambda 创建点一行（创建序，确定性）：
  `[materialize] lambda=N caps=... decision=... env=none|arena evidence=... blocker=...`。
- **ABI**：函数值仍为 `[code, env]` 2 字对象；隐藏 env 仍是第 0 实参。本批不改 ABI，
  不声称已做机器栈布局。
- **验证**：新增 `tests/selfhost/test_closure_materialize.py` 8/8（zero-capture、
  local、捕获名顺序、可变捕获、returned/passed long、unused eliminated、确定性）；
  `tests/m1/run.py --group m2_fnval` 8/8 保持。

## M2 `.ccr v12` 与存在格七字段（2026-11-30 收口）

- **格式**：`CCR_V12_VERSION = 0x000C0000`，8 段不变；ENT 24B → 56B，新增
  `identity_kind/identity_id/recipe/authority/location_kind/location_ref/
  persistence/replicability` 八槽（七字段；identity/version 复用既有语义）。
  v11 及更早 loader 整类拒收，无隐式补值；旧缓存由前端从源码重建。
- **location/home**：`location` 只存逻辑物化位置（位置域 + 域内逻辑描述子），
  不含物理地址/寄存器号；`home` 无盘面槽，载入置 -1、由分配器重建（重载两次
  ELF 逐字节相同）。
- **写侧**：字段生产者已接入（见“M2 存在格字段生产者”节）：identity=var/匿名
  节点身份；recipe 按 `def_nod<0` + 外部边界细化；persistence 按来源；authority/
  location/replicability 按平台区域/常量/普通值分类。loader 校验字段域 + 两条
  字段关系；不再只有统一默认值。
- **验证**：`tests/selfhost/test_ccr_v12_existence.py` 8/8（七字段写/读回、
  location 逻辑值、home 不落盘/重载、12 类非法 tuple 拒收、v11 拒收、旧缓存
  重建）；格式/流/ENT/区域套件 46/46、5/5、27/27、53/53、22/22 全绿。
- **canary**：未重锁（v12 批次：ENT +32B/行；后续生产者批次：+56B/匿名行，见
  “M2 存在格字段生产者”节的精确归因）。
- **剩余缺口**：recipe 对 `@[...]` 执行/能力标注的细化；authority 的分布式
  `unresolved`；匿名表达式条目已启用（kind=2，见 M2 匿名表达式 ENT 节）；条目
  去重与跨条目身份等价。

## M2 指针权限与 `allocat`（2026-11-30 收口）

- **指针权限**：`TYP_PTR.extra = address_space + 2*mut`。`*T` 只读、`*mut T`
  可读写；写目标为解引用时要求 mut 位（`*int` 写报 TU03，`unsafe` 不放宽写权限）。
  权限只允许收窄：`*mut T` → `*T` 的赋值/返回/实参/降级 cast 通过，反向报
  TA02/TA09（实参面 TF07，build 门按既有豁免不阻断，`check` 面 rc=1）。
  AK_PTR 类型项序列改为 `[mut 标记, 元素项]`（与 AK_REF 同式），`*T`/`*mut T`
  是不同身份。
- **自由指针**：`p: *T = address` / `p: *mut T = address` 产生 extern asp
  （extra 低位=1），显式指针标注决定权限；解引用仍需 `unsafe`。`cast` 保留
  provenance，地址空间随来源传播。
- **one-past**：指针形成要求 `0 <= offset <= extent`，恰好 one-past 可形成、
  可保存/比较；`p+513`（extent 512）报 TK01，`*(p+512)` 报 TK01。
- **`allocat`/Core.toml**：`allocat(ID)` 解析 `[regions.<ID>]` 的
  `base`（十进制/0x）、`capacity`（字节）、`access`（仅 read_only/read_write）；
  read_only→`*int`、read_write→`*mut int`，均建立 tracked provenance root
  （访问不需要 unsafe）。缺配置/未知 ID/缺 base/capacity/access/不支持的
  access/base 不按 int cell 对齐均为编译错误（N01/TK03），无默认地址或权限。
  Core.toml 内容哈希进入用户函数 `.cir` cache key，映射变化使旧 IR 失效。
- **验证**：`test_pointer_permissions.py` 18/18、`test_allocat.py` 15/15、
  `test_alloc_at.py` 11/11、`test_pointer_safety.py` 全 PASS；类型引擎
  （含 bridge.ptr_inner 更新）、`test_ccr_types` 53/53、区域/借用/解释器/
  字节权限/热缓存套件全绿。
- **canary**：未重锁。唯一语料改动 `tests/suite/ptr_arith.cr` 的 `&x`→`&mut x`
  使 pa 两项变化（ELF b2ee96→6794496d；pa_ccr 126790→127022）；用**原语料**
  在**新编译器**上重编译得到 ELF b2ee9684…/61622B 与 pa_ccr 126790/
  80f226e5…，与旧锁定值逐字节相同 ⇒ 编译器码生成本身无变化。gt 两项不变。
- **剩余缺口**：`ptr[index]` 仍不支持（既有缺口）；`&T` 写拒绝未在本批收窄
  （只收窄了 `*T`，M0/M1 既有引用写用例保留）；动态偏移的“形成不越过
  one-past”只有静态可证时拒绝，运行时形成检查未新增；配置重复 region 只置
  无效，未给逐行诊断；`alloc_at` 旧内建保留（返回 `*mut int`），与 `allocat`
  并存；边界/执行标注对 recipe 的细化仍未实现。

## M2 存在格字段生产者（2026-11-30 收口）

- **入口**：`src/compiler/existence_fields.cr`（corec-only）在安全 pass 之后、
  `save_ccr` 之前运行；构建 entry 表后按图事实写 ENT 七字段，并追加匿名尾块。
  `save_ccr` 通过 `g_entries_prepared` 跳过二次重建。
- **recipe 细化**：`def_nod=-1`、`IR_CALL_EXTERN`/`IR_CALL_IND`/
  `IR_HOTPATCH_ROUTE`、`IR_YIELD`/`IR_AWAIT`、自由指针（extern asp/无 pts）与
  `allocat` 平台区域上的 `IR_DEREF` → unrecomputable；普通图内定值与字符串常量
  → recomputable。
- **persistence**：可重算 free；全局/外部输入/平台区域 externally-owned；
  函数内输入/调度接收 transfer-required。
- **authority**：只读平台区域与字符串常量 shared-readonly，其余 single。
- **location**：frame-local / shared-cell / device-endpoint / external-endpoint
  四类逻辑位置；`location_ref` = 局部槽序 / 全局行 / region 行 / 产生节点，
  不含物理地址或栈偏移；物理 home 仍由分配器重建。
- **replicability**：普通值 free；只读平台区域/字符串常量 readonly-share；
  可写平台区域 forbidden（失败关闭）；字段关系仍由 loader 校验。
- **匿名 ENT/identity**：字符串常量（`IR_CONST` + string）物化为匿名行
  （`var_id=-1`、`identity_kind=1`、`identity_id=def_nod`），位于所有函数块之后
  的尾块；loader 校验尾块且不计入任何函数条目范围，writer 版本号固定为 1。
- **验证**：`tests/selfhost/test_existence_producers.py` 7/7（字段非默认、
  平台 RO/RW 的 authority/replicability、location 类别、匿名尾块、loader 读回、
  ELF 往返、坏匿名身份拒收）；`test_ccr_v12_existence` 8/8；ccr v7/format/
  stream/types/region_cfg 27/27、46/46、5/5、53/53、22/22；pointer/allocat
  套件与 MULTIBRANCH 79/79、backend_bootstrap PASS。
- **canary**：未重锁；D1 5/5。ELF canary `6794496d…`/61622B **不变**（生产者只
  改 ENT），四条 `.ccr` 尺寸变化精确等于匿名行数×56B：pa 127022→127862
  （+840 = 15×56）、pa_static 127198→128038（+840）、gt 173894→175294
  （+1400 = 25×56）、gt_static 174070→175470（+1400）；新 sha 已记录，值表
  未改，待维护者复核后按规则重锁。
- **剩余缺口**：recipe 对执行标注（`@[...]` 能力/边界）的细化仍未接入；
  authority 的分布式 `unresolved`、location 的 mapper 物理映射仍不在图内；
  匿名条目已覆盖字符串/int 常量（kind=1）与非恒定表达式结果（kind=2），按
  产生节点身份、不按值合并；条目去重与跨条目身份等价尚未实现。

## M2 并发 go/await/yield/Flow（2026-11-30 收口）

- **go（spawn）**：`go f(arg)` 走 `conc_go(entry,arg)`，返回结果 channel；`go v a..b expr` 逐索引 spawn + `chan_recv` 收集。
- **多实参 go（本批）**：checker 对 `go f(a,b,...)` 生成隐藏 thunk `__go$N$f(packed:int) -> ret`（body 用 `cell_load(packed, i*8)` 解包后调原函数），把调用点重写为 `go thunk([a,b,...])`；spawn ABI 仍是一元。thunk 注册 `func_set_link` + `def_sym`，FNADDR/ELF 可解析。
- **Flow/yield**：flow 函数识别由 `scan_for_yield`（含 EXPR_STMT 包装递归）决定；yield 发射保持既有 `IR_YIELD + conc_yield` 形态，`g_cur_flow` 仅用于标注。flow 多 yield 的真实逐值发送语义仍依赖现有 conc 运行时；如果要做“每次 yield 一个值”的强语义，另立任务（当前 conc_flow 6/6 基于既有语义）。
- **await**：checker 对 future/数组元素定型；IR_AWAIT 转发值并保持被 await 值类型（修复 unit 槽导致的 big-int 139）。真正的“await spawn channel”等待语义未接，属后续缺口。
- **可观察依赖（`CORE_M2_CONC=1`，默认零输出）**：`[go] target=... argc=N mode=spawn`、`[join] channel_recv argc=N`、`[await] source=<name> kind=<AST kind>`、`[yield] flow=<0/1>`、`[flow] fn=... params=N`。
- **验证**：`tests/m1/cases/m2_conc/` 4/4（go single / flow yield / await value / go multiarg）；test_conc_flow 6/6；go_arena、conc_plan 绿；完整 CI check/full bootstrap 已由主流程验证。
- **残余缺口**：多实参 go 目前 thunk 解包按 8B 槽、数组打包要求实参可放入统一数组（首批 int 验证）；flow 多 yield 的强“逐值发送/恢复”语义、await spawn channel 的 future 语义、并发依赖边进 HDFG/ENT 属后续。

## M3 验证系统（2026-12-01 实核）

- **规约前端/VC**：`tests/selfhost/test_spec_grammar.py` **230/230 passed**
  （46.3s）；覆盖 #check/#ensure/#invariant/#variant、规约表达式/量词/蕴含、
  路径条件（if/match/for）、loop 义务拆分与 CSR1 信封/确定性/负例组。
- **CSR1**：`tests/kernel/test_vc_translate.py` **40/40 passed**；二进制
  CSR1/1.0 writer/loader 已接入（80B header、section 目录、META/STRS/SYMB/
  TYPE/TERM/CTXT/OBLG/DEPS/PROV/TRST/CERT/DIAG，身份/摘要/拒收），
  格式规范 = `docs/verifier/csr-format.md`。CERT 绑定 kernel_build_id 与
  evidence/obligation；开放/不可译 VC 标 unsupported，未冒充已验证。
- **内核**：`src/kernel/` McTT 移植可构建（`build_kernel.py`），
  `tests/kernel` 对 expected 三语料做逐字节回归；`src/ci/kernel_tests.sh`
  是独立 CI job（不需 `~/mctt`）。
- **M3 战术执行现状**：`@[spec]` 证明函数的
  `#cases(bool)` 2/2 kernel-certified、`#cases(enum)`（无 payload）2/2
  kernel-certified、`#simp` 闭合 bool 1/1 kernel-certified；非 bool/开放/
  非闭合情况保持 unsupported，不伪造证明。
- **A/B/C**：`tests/kernel/m3_acceptance.py --require-kernel` →
  **claim=none**。A 12 项（envelope/四态/身份/依赖/图身份/证据一致性等）
  PASS；B 指定语料 closed_nat_eq 7/7 proved、closed_bool 11/11 proved、
  boundary 6/6 unsupported；C1–C4（内核构建身份、证书追溯、独立接受、伪造
  拒绝）PASS。A/B/C **不是完成声明**：开放义务仍未证，SpecTerm 全集、SMT
  候选证明/反例、增量失效、一般重写战术仍缺；trust 记录仍为 0（只有内核
  检查的 CERT 子集）。
- **边界**：VC 提取不等于已验证；`unsupported`/`unproven` 与 `proved` 严格
  区分；CSR1 不改变 `.ccr` 字节或运行时语义。

## M4 元编程、非因果映射与执行域（2026-12-01 实核）

- **元编程/语法扩展**：`tests/m4/run.py` **104 passed, 0 failed**（含 7 个
  property）。`@comptime` 纯子集（int/bool/string/record/list/unit、调用/
  递归/if/let/return）折叠并在 IR 前失败关闭（CT01–CT04）；反射 9 查询返回
  schema=1/四态记录，`@graphInfo`/`@existenceInfo`/`@annotationsOf`/
  `@obligationsOf` 仍显式 Unknown；`syntax(...)` 仅 expression 类别 + 字符串/
  捕获模式子集，`SX01–SX04` 有诊断；`@comptime:` 声明生成当前只支持顶层
  function，type/enum/interface 生成仍在推进（task-17）。
- **非因果骨架**：`tests/m4/test_noncausal.py` **170 passed, 0 failed**；
  S24 SolutionSpace 对象、S25 七类映射、树组合/UNKNOWN 优先、S27 能力登记/
  义务实例化接口存在。**未实现**：真实 FIXPT/MUTUAL 分类证据、C(x) 约束
  谓词节点、非 cpu 执行/迁移、已证映射（所有选中项仍欠证书，无 Verified）。
- **placement（task-23/24）**：函数与 Region 的 `@[executionDomain]` 族标签
  进入 `MappingPlanNode`（domain/status/migration_required/authority/
  capability）；REQUIRE→placement 或 NON-EXECUTABLE，PREFER/AVOID→候选/
  UNKNOWN；placement 写入 CSR1 的 mapping_preservation(kind 8)/
  encoding_correctness(kind 9) PROV，非最终 placement 产生 DIAG（PLACE-*）；
  不把义务提升为 proved/Verified。placement 尚未进入 codegen。
- **Core.toml execution（task-26/27）**：`[execution] default` +
  `[execution.domain.<id>] backend/device/alias/available`；未知 alias/domain
  ED04、缺省/非法配置 ED05、backend 不匹配 ED06；配置哈希进入 IR cache key。
- **apx（task-25）**：`@[apx]`/`@[!apx]`/`@[-apx]`/`@[!-apx]` 映射到
  Approximation 授权/禁止/强制与 blocker；值/成员 apx 记录
  `apx_authorization`，不生成误差界或证书。
- **CPU↔CPU 假异构（task-28）**：Core.toml 两个 backend=cpu 逻辑域，REQUIRE
  远程域 → PLACED（无设备代码）；ELF 与 `.ccr` 逐字节一致，CSR placement
  文本记录 domain/device/backend。
- **边界**：非 cpu 执行/迁移仍 UNKNOWN；placement 不是 codegen 输入；M4
  反射/生成类查询仍以 Unknown 为主，不得把 dump 中存在的骨架当成已验证。

## M2 匿名 int ENT（2026-12-02 收口）

- **生产者**：`existence_fields.cr` 的匿名常量尾块现在同时物化字符串常量与
  `TI_INT` 常量；`var_id=-1`、`identity_kind=1`、`identity_id=def_nod`，身份按
  产生节点，**相等字面值不按值合并**（两个 `12345` 是两条不同 identity 的行）。
  字符串常量行：authority=shared-readonly / location=shared-cell /
  replicability=readonly-share；int 常量行：authority=single /
  location=register-class / replicability=free；两者 recipe=recomputable、
  persistence=free。
- **writer/loader**：writer 对匿名行版本号固定 1（不索引 per-var counter）；
  loader 校验匿名尾块（var=-1、节点身份、identity_id==def_nod、flags=0、
  def 在 NOD 域内、必须在所有函数块之后）。非尾块匿名行/变量身份匿名行均拒收。
- **验证**：`test_existence_producers.py` 7/7（新增 int 匿名行、重复值按节点
  身份、连续尾块、坏匿名行拒收）；`test_ccr_v12_existence.py` 8/8。
- **canary**：未重锁；D1 5/5，ELF canary `6794496d…`/61622B 不变。相对当前
  值表：pa 127869→137557（+9688 = 173×56）、pa_static 128045→137733
  （+9688）、gt 175301→188293（+12992 = 232×56）、gt_static 175477→188469
  （+12992）；产物内匿名行总数 188/188/257/257。新 sha 已记录，TSV 未改。
- **剩余缺口**：条目去重与跨条目身份等价未实现；匿名条目仍是“附加存在事实”，
  尚未替代变量条目。

## M2 匿名表达式 ENT（2026-12-02 收口）

- **生产者**：`existence_fields.cr` 在匿名常量尾块之后，再为**非恒定表达式结果
  节点**追加匿名行：值产生 op（binary/unary/call/call_ind/call_extern/alloc 族/
  load 族/deref/slice/addr_index/await/fnaddr/i2f/f2i/dyn 族等，见
  `ef_is_expr_result`）且 `dest>=0`。行字段：`var_id=-1`、
  `identity_kind=2`、`identity_id=def_nod`、`recipe=recomputable`、
  `location=register-class`、`authority=single`、`replicability=free`、
  `persistence=free`。按产生节点身份，不按值/变量合并；不替代变量条目，不改
  recipe 判定。
- **writer/loader**：writer 对匿名行版本固定 1、不索引 per-var 计数；loader
  尾块校验现在接受 kind 1/2，并要求 kind 与 NOD op 一致（kind1 必须是
  `IR_CONST`、kind2 必须不是 `IR_CONST`），以及 var=-1、identity_id==def_nod、
  flags=0、def 在 NOD 域、必须在所有函数块之后。
- **验证**：`test_existence_producers.py` 7/7（常量 kind1 + 表达式 kind2 分组、
  kind2 字段、连续尾块、坏匿名行拒收）；`test_ccr_v12_existence.py` 8/8
  （identity 域放宽到 0/1/2，非法值改 3）。
- **canary**：未重锁；D1 5/5，ELF canary `6794496d…`/61622B 不变。相对当前
  值表：pa 137557→155981（+18424 = 329×56 表达式行）、pa_static 137733→156157
  （+18424）、gt 188293→214669（+26376 = 471×56）、gt_static 188469→214845
  （+26376）；产物匿名行总数 517（常量 188 + 表达式 329）/728（257+471）。
  新 sha：pa `a150fef2…`、pa_static `138ad35b…`、gt `cb48aa2d…`、
  gt_static `2178e3f4…`；TSV 未改。
- **剩余缺口**：条目去重/跨条目身份等价未实现；匿名表达式行是附加存在事实，
  尚未替代变量条目。
