# 存在结构：格形态（`.ccr`，格层的文件形态）IR 的语义表示（ENT 与 NOD；v12 起 ENT 落存在格七字段）

> 定位：受众 = 维护者（ccr_io、分配器、验证器实现者）；状态 = active（设计定稿，实现推进中）。
> 本文件从语义角度说明 v6 存在结构，以及规则 1–7（权威 = docs/academic/cache-semantics.md）如何在 `.ccr` 中定义为 IR 一等结构。字节级布局（段表、字段宽、对齐）的最终规格在 docs/ir-schema/coreir-schema.md（实现期并入）；格式设计草案与实施状态以 docs/archive/2026-09-05-lattice-ir-v6-format.md 与实施计划为准。
> 2026-09-20 层定义修订（ADR-0021）：规则所属的层本体 = 存在格（Materialization Space；层定义与七字段模型 = docs/maintainer/design/materialization-space.md），本文件的表示结构不变，变的只是规则的层归属称谓。
> 决策：adr/adr-0002（.ccr v6 段表架构）。
> 2026-11-07 v11：`.ccr` 删除 REG 段，函数 NOD 范围由 SYM 的 `instr_start/instr_count` 承载；`g_sgs` 仍是前端 region 表。
> 2026-11-30 v12（S26/E2）：ENT 记录从 24B 扩到 56B，持久化存在格七字段；
> `location` 存逻辑物化（materialization，让条目成为有位置的存在）的位置描述（不存目标机器物理地址），物理 `home` 仍是运行期
> 映射状态，不落盘、载入后由分配器重建。v11 及更早版本拒收，无隐式补值。

---

## 一、设计原则（v6 与 v5 的区别）

1. 以存在为核心：v5 文件描述“按什么顺序执行什么”（线性指令数组）；v6 描述“什么存在（条目 × 版本）、存在多久（区间）、由什么产生（方法）、嵌套在哪（region）”。执行序可以从存在结构重建，不再是文件主体。
2. 图节点坐标（D1）：存在区间端点、region 边界、条目定值点全部以 NOD id（图节点序）为坐标，与图形态（`.cir`，图层的文件形态）同坐标系，实现“图 = 唯一权威来源”。
3. 执行序重建（D2）：corearch 从 NOD + REG 重建线性执行序，图节点文件序就是合法拓扑序，重建时直接按文件序输出并标注 region 边界，没有排序成本。
4. 共存不写入文件（D3）：判定时从存在区间推导，sweep 为 O(n log n)，不超线性，也不冗余存储。
5. v6-only：不兼容 v5，没有转换工具（`.ccr` 是编译流程的中间产物，没有持久化生态）。
6. 格层与编码层：ENT、NOD、REG 的语义（条目数学结构、版本、区间、共存）属于格层，与范式无关；字节宽度和段表布局属于编码层，可以按编码空间调整。

---

## 二、段总览

| 段 | 内容 | 语义层角色 |
|---|---|---|
| STR | 字符串表 | 符号名的字节表示 |
| SYM | 符号表（函数、全局、结构、枚举） | 函数记录带 instr_start 与 instr_count，以及 first_ent 与 last_ent |
| NOD | 节点表 = 图事件（v5 instrs 图坐标化）+ 显式边表 | 方法 |
| ENT | 条目表（v6 新增，存在结构核心） | 条目：位置 + 方法 + 存在 |
| REG | v10 及更早的 region 表；v11 起不落盘 | 历史段；前端 `g_sgs` 保留 |

变量（局部）不入 SYM，由 ENT 全量携带（存在即声明）。

---

## 三、ENT：条目表

ENT 记录字段与规则 1–7 的对应：

> 2026-09-20 层定义修订：本表列名原为“与缓存规则的对应”。规则 1–7 内容未变，
> 只是该层不再以“缓存”命名（层本体 = 存在格，见 materialization-space.md）。
> 注意上表 `flags` 行的“bit0 无方法”是位预留、语义未实现，见本节末实现状态注。

| 字段 | 语义 | 规则 |
|---|---|---|
| var_id | 变量 id（NOD 的 dest 与 srcs 同命名空间；-1 = 匿名常量条目） | 规则 6（条目坐标） |
| version | 该变量第几版（1-based；每次定值 +1） | 规则 5（赋值 = 版本化） |
| def_nod | 定值节点 id（-1 = 函数参数或全局） | 规则 1 和 4（无方法） |
| live_start、live_end | 存在区间（NOD id）；live_end 开区间（最后使用点 +1） | 规则 2 的量化基础 |
| home | 槽位（分配器回填；-1 = 未分配或寄存器候选）。v12 起不落盘，运行期重建 | 规则 4b + 规则 7 的接口 |
| flags | bit1 参数、bit2 全局和 bit3 驱逐候选（v6.1）；bit0 在 v12 退役（改用 recipe） | 规则 4b 和规则 2 |
| identity_kind 与 identity_id | 条目身份：变量身份（kind=0，id=var_id）；常量产生节点身份（kind=1，id=def_nod）；非恒定表达式结果产生节点身份（kind=2，id=def_nod） | 规则 6 |
| recipe | 能否由图内方法重新导出等价状态（recomputable 或 unrecomputable） | 规则 1 和 4 |
| authority | 多份物化时哪一份在语义上算数（single、shared-readonly 或 unresolved） | 规则 7 |
| location_kind 与 location_ref | 逻辑物化位置描述（位置域 + 域内逻辑描述子；不是物理地址或寄存器号） | 规则 7 |
| persistence | 物化消失前状态是否必须转移（free、transfer-required 或 externally-owned） | 规则 4b 和 2′ |
| replicability | 是否允许多份物化（free、readonly-share 或 forbidden） | 规则 7 |

### 版本化切分（规则 5 的写入规则）

Core IR 非 SSA，变量每次定值切分一个新版本条目，相邻版本存在区间按定值点切割（版本 k 区间终点 = 版本 k+1 定值点）。

定值点收集规则：扫描 NOD 中 dest ≥ 0 的节点，即该变量的定值点，两处 carve-out（GC 阶段 2 勘定）：
- IR_STORE 单列：定值目标在 s1（ρ(s1) := ρ(s2)），dest 恒为 -1，不走 dest 列
- 三 op 排除：STORE_INDEX_VAR、STORE_PTR 和 DYN_DISPATCH 的 dest ≥ 0 非定值（值 = 被存值源、基址标注或占位）

参数与全局条目：def_nod = -1，区间 = [函数首节点，last_ref+1）。

### 无方法条目（规则 4 和 4b）

v12 起 `recipe = unrecomputable` 是一等字段（ENT 槽 32）。生产者
`src/compiler/existence_fields.cr` 在安全 pass 之后、`save_ccr` 之前运行：

- `def_nod = -1`（参数、全局、无定值但有引用的变量）没有函数内生成方法；
- 定值节点是外部边界时也没有可重放来源：`IR_CALL_EXTERN`、`IR_CALL_IND`、
  `IR_HOTPATCH_ROUTE`、`IR_YIELD` 和 `IR_AWAIT`、自由指针（extern asp 或无 pts）
  上的 `IR_DEREF`、以及从 `allocat` 平台区域读出的值。

这些条目写 `unrecomputable`；其余（普通图内定值、字符串常量）写
`recomputable`。`flags` bit0 在 v12 退役并必须为 0：语义由 `recipe` 承载，
不再双写。

字段的生产规则（同一 pass）：

| 字段 | 来源 |
|---|---|
| `persistence` | 可重算写 free；全局、外部输入和平台区域写 externally-owned；函数内输入和调度接收写 transfer-required |
| `authority` | 只读平台区域与字符串常量写 shared-readonly；其余（图内单一权威）写 single |
| `location` | 全局与常量写 shared-cell；函数局部与参数写 frame-local；平台区域来源写 device-endpoint；自由指针与外部调用写 external-endpoint；`location_ref` 是逻辑序数（局部槽序、全局行、region 行、产生节点），不是物理地址或栈偏移 |
| `replicability` | 普通值写 free；只读平台区域与字符串常量写 readonly-share；可写平台区域写 forbidden（失败关闭，禁止额外物化） |

物理 `home` 仍归 mapper：v12 不落盘，载入后由分配器重建。生产者只写逻辑类。

匿名条目（var_id = -1）只在被判定消费时物化，未被消费时常量内联于 NOD
src1。当前生产者覆盖三类：

- **字符串常量和 int 常量**：`IR_CONST` 的值有物化事实但没有变量身份，pass
  在 ENT 尾部追加 `identity_kind = 1`（`identity_id = def_nod`）的匿名行。
  身份按产生节点，**相等字面值不合并**：两个 `12345` 生成两条 identity 不同
  的行。字符串常量属 read-only shared（`authority = shared-readonly`、
  `location = shared-cell`、`replicability = readonly-share`）；int 常量属
  可重物化的 register-class（`authority = single`、`location =
  register-class`、`replicability = free`）。
- **非恒定表达式结果节点**：值产生 op（binary、unary、call、load、deref、slice、
  alloc 等，见 `existence_fields.cr` 的 `ef_is_expr_result`）追加
  `identity_kind = 2` 的匿名行，身份同样是产生节点；`recipe = recomputable`、
  `location = register-class`、`authority = single`、
  `replicability = free`。这是附加的存在事实，不替代变量条目，也不改变
  recipe 判定。

loader 校验匿名尾块（var=-1、identity_id==def_nod、kind 与 NOD op 一致：
kind1 必须是常量、kind2 必须不是常量、必须在所有函数块之后），不属于任何
函数条目范围。

---

## 四、NOD：方法（图事件）

- NOD 的 dest 与 srcs 语义与 v5 instrs 相同（引用 vars 表变量 id），corearch 指令发射逻辑最小改动
- v6 新增显式边表（from_nod、to_nod、kind）：kind = 数据边或 state 边（.cir 语义写入文件；v5 边不写入文件）
 - state 边（kind=1）有两条来源：副作用序列（STORE 族和非纯 CALL 按序连边）和循环终止依赖（见 execution-model.md 第 2 节）
 - 坐标约定：NOD id = 文件序索引，表示图节点坐标，存在区间端点直接引用

---

## 五、REG（v11 起不落盘）

v10 及更早的 `.ccr` 在 REG 段保存 SG 嵌套（kind、parent、enter、exit、first_ent、last_ent）。
v11 删除该段：函数 NOD 范围改由 SYM 的 `instr_start/instr_count` 给出，嵌套 region
仍由前端 `g_sgs` 和 `.cir` 缓存表示，但不进入 `.ccr`。

## 六、共存判定：不写入文件，sweep 推导

`entries_coexist` 不逐对枚举（消费侧现算）：

1. 按 live_start 排序条目（O(n log n)）
2. 单遍扫描：维护活跃条目集（start < 当前点 ≤ end 的条目）；新条目进入时，与活跃集中 end > start 的条目即共存，按 end 排序的活跃集弹出（end ≤ start 移出）
3. 判定四条消费此关系（共存互斥等：同 home 组内做 2 的扫描，每组 O(k log k)）

共存 = 对称、无传递性（最弱理论，最多模型）。无需输出全量共存表，判定四条都是存在性或 ∀ 检查，sweep 给出相交证据即止。

---

## 七、与 v5 差异与消费方影响

| 项目 | v5 | v6 |
|---|---|---|
| 组织 | 定序段 | Header + 段表（tag、offset、size） |
| 指令 | instrs 线性数组（主干） | NOD 图事件 + 显式边表（与 ENT 并列） |
| 坐标 | 指令序 | NOD id（图坐标） |
| 变量 | vars 表 | ENT（变量 × 版本，含区间、flags、存在格七字段；home 运行期重建） |
| region | sgs（enter、exit 指令号） | REG（enter、exit NOD id + 区内条目范围） |
| 共存 | 无 | 不写入文件，sweep 推导 |
| 兼容 | — | v6-only，无转换工具 |

消费方：
- corec：前端产 NOD+REG + 条目重建
- corearch：段表寻址，重建执行序，发射
- 判定（分配器、一致性自检）：消费 ENT
- 证书等判定产物独立于 `.ccr`，不落本文件。

---

## 八、开放点（实现期确定，以实施计划为准）

1. NOD 显式边表是否必需（v6.0 可省略，v6.1 按需），编码层问题
2. 变长记录、对齐和校验规则，编码层问题
3. ENT home 回填方式（原地改写 vs 内存态）
4. 预留段 tag 9+（驱逐标注段 v6.1、证书段）
 数值权威 = `docs/superpowers/specs/2026-09-09-lattice-ir-v7-format.md:50`
 （“9+ 预留顺移：驱逐标注段 v6.1 延续、证书段”；段集合扩至 8 段后，预留 tag 顺移）。
 本节早期写的“tag 6+”是 v6 期快照，已不适用。

---

## 九、关联

- 层定义（存在格、七字段、归类、不变量）：docs/maintainer/design/materialization-space.md
- 规则来源：docs/academic/cache-semantics.md（规则 1–7）
- 格式字节级：docs/archive/2026-09-05-lattice-ir-v6-format.md（设计定稿）
- 方向：docs/archive/2026-08-27-lattice-form-ir-design.md
- 决策：docs/maintainer/adr/adr-0002-ccr-v6-segment-table.md
- 实施：docs/superpowers/plans/2026-09-05-lattice-ir-v6.md（状态以此为准）
- 分配器判定：docs/maintainer/design/regalloc-cache-mapping.md（判定四条消费共存）
