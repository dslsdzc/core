# Core IR Schema：HDFG（.cir / .ccr / .csr）

> 定位：受众 = 维护者（IR 实现者）；状态 = active；出处 = `src/compiler/ccr_io.cr`、`src/compiler/ast.cr`（格式以源码为准）。

Core 的中间表示有三种格式，职责分离：`.cir` 只保存 HDFG（程序语义、数据依赖、state edge、Region 与图身份）；`.ccr` 只保存格形态与执行映射所需的编码输入；`.csr` 只保存验证义务与证据（VC、上下文、依赖、来源、证书）。

格式以源码为准：`.cir`/`.ccr` 的字段与版本以 `src/compiler/ccr_io.cr`、`src/compiler/ast.cr` 与 `src/compiler/ccr_schema.cr` 为准；`.csr` 的唯一格式规范是 [`docs/verifier/csr-format.md`](../verifier/csr-format.md)（CSR1 / 1.0）。旧 TagNode/`corespecir` 草案已废弃。

`.ccr` 的当前版本是 11，版本常量在 `src/compiler/ccr_schema.cr`。第六节保留段表架构的说明，其中的 `v7` 是架构代号，不是当前文件版本号。

## 概述

Core 编译器使用三种中间表示：

| 格式 | 全称 | 用途 | 生产者 | 使用方 |
|---|---|---|---|---|
| `.cir` | Core IR Graph | HDFG 和规约约束，验证用 | `corec` 前端 | 验证工具、`corearch`、解释器 |
| `.ccr` | Core Region Representation | 格形态：NOD、EDG、ENT、REG，保存节点、边、条目和区域 | `corec` 前端 | `corearch` 后端 |
| `.csr` | Core Specification Record | 验证义务与证据 sidecar（CSR1 二进制） | 前端/M3 | 验证器/内核 |

`.cir` 是 Core 的验证核心。它保存程序的完整语义。验证工具使用 `.cir` 和 `.csr` 完成验证。

自托管编译器在 IR 生成期间同时构建 HDFG 和格形态，然后 `lower_to_ccr()` 把图节点投影为文件序线性数组，供 x86-64 后端使用。执行序是图的投影，文件顺序不是唯一的语义主干。

---

## 一、核心设计：在图上验证

```mermaid
flowchart TD
    A[".cir = 程序的HDFG + 规约约束"] --> B["验证工具消费 .cir"]
    B --> C["1. 编译器已证明的约束（自动推导标签）标注为已证明"]
    C --> D["2. 用户写的约束标注为 pending"]
    D --> E["3. 验证工具尝试证明 pending 约束"]
    E --> F["4. 输出：每个约束的状态，分为已证明、待证明和失败"]
```

规约约束是图的一等结构。`#check`、`#ensure`、`#invariant` 和 `spec fn` 的身体都编译为 `.cir` 图上的节点，与普通指令节点并列。验证工具遍历图时，普通节点描述“程序做什么”，规约节点描述“程序应该做什么”，两者在同一张图上。

---

## 二、`.csr`（验证义务与证据）

`.csr` 不在本文定义。唯一格式规范是
[`docs/verifier/csr-format.md`](../verifier/csr-format.md)（CSR1 / 1.0，
2026-11-30 定稿；80 字节 header、section 目录、META/STRS/SYMB/TYPE/TERM/
CTXT/OBLG/DEPS/PROV/TRST/CERT、身份与 `body_digest`）。

旧的 40 字节 `TagNode`、36 字节文件头与 `.csr` 内嵌 DFNode 草案已废弃，
不提供兼容读取。`.cir` 只描述 HDFG，`.ccr` 只描述格形态载体，`.csr`
不改变 `.ccr` 字节或运行期语义。

## 四、自动推导标签

编译器通过图结构分析自动推导以下性质。自动推导只决定 VC 的 `origin`（`compiler_inferred`）与 `obligation_kind=inferred_property`，写入 CSR1 的 `OBLG`；它不是证明结果。FIXPT/MUTUAL 的升级只接受 `VerifiedProofReceipt`（身份匹配、verified、非 candidate-only），见 T0-10 的“M4-PC 证明携带型约束输入”和 `docs/verifier/csr-format.md` §3.1.1；没有 receipt 时仍是 UNKNOWN。

| 标签 | 图模式匹配规则 | 说明 |
|------|---------------|------|
| `#pure` | 函数的所有 DFNode 中：无 CALL 到非纯函数、无 STORE 到外部全局变量 | 无副作用 |
| `#deterministic` | #pure + 无依赖于外部状态（IO、env、随机源）的路径 | 确定性 |
| `#terminating` | 所有循环（DFNode 中的回边）有可识别的单调递减度量 | 终止性 |
| `#no_alloc` | 无 ALLOC / ALLOC_ARRAY / ALLOC_STRUCT / ALLOC_AT 节点 | 不分配 |
| `#no_throw` | 无可达的异常路径（无分支导向 panic/error 节点） | 不抛异常 |
| `#safe_index` | 所有 LOAD_INDEX/STORE_INDEX 节点的索引输入 ≤ 数组长度变量 | 安全索引 |
| `#len_preserved` | 输入集合变量和输出集合变量之间的 DFNode 无插入/删除操作（STORE_INDEX 不超出边界，无 ALLOC 替换） | 长度守恒 |
| `#atomic` | 配对操作（如 LOAD 到 STORE）之间无 YIELD/AWAIT/SPAWN 节点 | 不可分割 |
| `#conservation` | 图上两条 STORE 边的修改值之和为零或常数（编译器需要识别配对模式） | 守恒规则 |
| `#ordered` | 图中有比较（CMP）、条件分支（BRANCH）、交换（STORE_INDEX）的子图模式 | 有序结果 |

---

## 五、HDFG 构建规则

### 辅助数组

| 数组 | 元素大小 | 用途 |
|------|----------|------|
| `g_df_var_producer[]` | 8 字节 | 每个 IR 变量，记录产生该变量的节点 ID |
| `g_df_func_node_start[]` | 8 字节 | 每个函数在 `g_df_nodes[]` 中的起始索引 |
| `g_df_func_node_count[]` | 8 字节 | 每个函数中的节点数 |

### 边构建规则

由 `df_connect_srcs()` 根据操作码类型自动构建：

- `IR_CONST`：所有 src 为标量值，不产生边。
- `IR_BINARY`：src1 和 src2 均为变量，产生两条边。
- `IR_CALL`/`IR_SPAWN`：src1 到 src1+src2-1 为连续参数变量，产生多条边。
- `IR_RETURN`：src1 >= 0 时为返回值变量，产生一条边。
- `IR_BRANCH`：src1 为条件变量，产生一条边（标签在 src2/src3，非变量）。
- `IR_STORE`/`IR_STORE_FIELD`/`IR_STORE_INDEX`：目标 + 值，产生两条边。
- `IR_LABEL`/`IR_JUMP`/`IR_PHI`/`IR_ALLOC` 等：无变量输入，无边。
- `SPEC_CONSTRAINT`：condition_node 为条件 DFNode，产生一条边。
- `SPEC_FORALL`/`SPEC_EXISTS`：集合 DFNode + 条件 DFNode，产生两条边。
- `SPEC_IMPLY`：前提 + 结论，产生两条边。

---

## 六、图实现方式投影（HDFG 到 `.ccr`）

`lower_to_ccr()` 将 HDFG 镜像投影为文件序线性数组供后端使用。当前文件序是生产者选择的合法拓扑调度（沿 EDG 边约束，DAG 前向），执行序是图的投影，不再是文件唯一的语义主干（格形态语义见 `docs/superpowers/specs/2026-09-09-lattice-ir-v7-carrier-design.md`）。规约约束节点（opcode ≥ 30）照常线性化，但 `corearch` 后端在代码生成时跳过它们。

### `.ccr` 二进制序列化（v12，2026-11）

v12 的字节布局以 `src/compiler/ccr_io.cr` 头注释为准。与 v11 的差异是 ENT
记录从 24B 扩到 56B，持久化存在格七字段（`recipe`/`identity`/`version`/
`authority`/`location`/`persistence`/`replicability`，S26/E2）。`location`
是逻辑物化位置描述，不含目标机器物理地址；物理 `home` 仍是运行期映射状态，
不落盘、载入后由分配器重建。v11 及更早版本整类拒收，没有隐式补值或转换：
旧缓存由前端从源码重建。

```
[header 16B]: magic u32="CCR1" | version u32=0x000C0000 | seg_count u32=8 | flags u32
[seg table 8×12B]: {tag u32, offset u32, size u32}，规范序（tag=行号 1..8）
[seg bodies]:
  STR(1) 字符串表：   [str_count] [× {len u32, data}]
  TYPE(2) 类型表：    [row_count][24B rows][term_count][40B terms]
  IFACE(3) 接口表：   五小节（native/shape/iface/impl/method）
  SYM(4) 符号表：     globals(16B) + funcs + str_consts/structs/enums/opt_meta
                      函数头 28B = {name, param_count, ret_type,
                      instr_start, instr_count, first_ent, last_ent}
                      instr_start/count 连续铺满 NOD 空间
  NOD(5) 节点表：     [nod_count][40B {op,dest,src1,src2,src3,type_id,flags,
                      first_edge,edge_count}]
  ENT(6) 条目表：     [ent_count][56B {var_id,version,def_nod,live_start,
                      live_end,flags, identity_kind,identity_id, recipe,
                      authority, location_kind,location_ref, persistence,
                      replicability}]
                      var_id=-1 的匿名行：identity_kind=1 常量节点 / 2 非恒定
                      表达式结果节点，identity_id=产生节点；位于所有函数条目块
                      之后的尾块，不属于任何函数条目范围
  EDG(7) 边表：       [edg_count][8B {to_nod,kind}]，前向拓扑
  CASE(8) 分支表：    [case_count][24B {value,kind,str_index,target_nod,flags}]
```

ENT `flags` 的 bit0 在 v12 退役（`recipe` 已是一等字段），loader 要求该位为 0。
REG 不在 v12 落盘。`g_sgs` 仍是前端 region 表和 `.cir` 缓存的结构，但不再由
`.ccr` loader 重建。v11 及更早版本整类拒收；没有自动迁移。

#### 字节序与 v13 计划

v12 的全部整数是**小端**。这是从历史目标继承来的约定，不是数字的性质：一个数只有一种规范展开（幂次递增），
先写哪一端是格式的选择。

**v13 采用大端**。理由是大端与人类读写、网络字节序一致，且不再把某个目标机器的偏好固化成格式事实。

版本与字节序是绑定的：读者必须先看版本号，再决定按哪个方向解码；没有"猜"，也没有"试两种"。旧管线写 v12（小端），
新前端写 v13（大端）。v12 对新读者等同于"不认识的版本"，按既有策略整类拒收——旧缓存从源码重建，不做隐式转换。

转换代价很小，因为两端只是同一数字序列的方向不同：

- 读时按反方向取数字（相当于倒着读），不需要中间缓冲；
- 写时按反方向输出，同样一次完成；
- "把大端当小端处理"与"倒着读"是同一次操作的两种说法，不会产生额外的遍历。

真正需要改的只有版本号：v12 与 v13 的读方各自知道自己说的是哪一种，没有隐式转换，也没有"猜"的余地。
转换层位于读文件的那一侧（具体机器），不在数据模型里：模型只记录 `FieldSpec` 的 `leastSignificantFirst`。

#### v13 的范围

`.ccr` 是**分发文件**：它承载程序，不承载所有元数据。只有"后端生成代码时必须知道、且无法从别处得到"的东西才进二进制；
其余进 TOML 声明或独立文件。按这个判据，v12 到 v13 的进化项如下。

进二进制的：

| 项 | 理由 |
|---|---|
| 字节序改为大端 | 已定：v13 写大端 |
| 偏移表（变长记录的 O(1) 定位，SYM + IFACE） | 变长记录无法直接跳到第 k 条。写入侧在写每条记录时顺手记下它的起点（就是当时的段内长度），在段末写一张 `[count][offset…]`；读者先读这张表再跳转。**不增加遍历遍数**：记录起点本来就已知，量级是每记录 4B。超大程序上编译时间与产物大小的权衡可预估，因此默认写入 |
| 方法参数变长 | v13 的接口方法记录改为 `{name, param_count, self_mode, return_term}` + `parameter_terms[param_count]` + `parameter_codes[param_count]`。v12 每个方法固定 8 个槽，空槽填 -1：第九个参数写不下，短方法则携带填充。变长记录同时去掉这两个问题，并与 SYM 函数记录的参数列表形式一致 |
| 操作码 58 归 `Resolved` | v12 让 `Resolved` 与 `Const` 共用码 1，写出的节点读回来只能解释为常量。v13 给 `Resolved` 分配 58，两个方向的映射成为真正的互逆 |
| TYPE 行种类 | 除既有 `TYP_*` 外，新前端用 `TYP_RELATION`（14，字段名与类型成对存入 typeItems）和 `TYP_FUNCTION`（15，参数类型加结果类型）表达关系类型与函数类型；`TypeRow.data` 是成员数、`extra` 是 typeItems 起点 |
| 枚举构造 | `MakeEnum`：操作数 1 = 变体序号，操作数 2 = 第一个载荷变量，操作数 3 = 载荷个数，辅助槽 = 声明枚举的名字索引。可选值的 `MakeEnum` 辅助槽为空，tag 0/1 表示 none/present |
| 错误处理 | 可失败函数的运行时返回是 `Outcome`：`MakeOutcome`，tag 0 = `Ok`、tag 1 = `Err`，操作数 2 是载荷。调用可失败函数后，`LoadEnumTag` + 比较分派：Ok 路径取载荷继续，Err 路径跳当前错误汇（函数错误返回或 `catch` 处理器）。函数错误返回由 `Phi` 合并各错误值后用 `MakeOutcome(1)` + `Return` 完成；`catch` 的处理器按模式顺序匹配错误值，未匹配则重新以 `Err` 完成当前函数。效果摘要先于 lowering 计算，lowering 用它判断哪些调用需要 Outcome 检查。边界：动态调用（目标非 `Fnaddr`）不做 Outcome 解包，因为目标是否可失败在 lowering 不可知；`await` 的传播语义依赖并发模型，当前按普通值处理；Lambda 的错误按 §8.12 的效果并集进入**外层函数**的错误汇，Lambda 自身不是错误边界 |
| 完成状态 | `Return` 的辅助槽记录完成形式：1 = `return Err …`（错误完成），0 = 正常完成 |
| 规约指令 | `Directive` 节点：操作数 1 是 `#check`/`#ensure` 等指令的表达式，辅助槽是指令种类码（0..6） |
| 效果边文件（续） | 每条 `[[function]]` 还带 `labels`（源码拼写，如 `"pub"`、`"!-apx"`）；文件末尾的 `[[call]]` 记录调用边：`caller`、`target`（静态目标记录或 -1）、`targetName`、`method`（动态方法名或空）、`dynamic` |
| 源位置文件 | 节点源位置不写入 `.ccr`，而是写成 `.sources.toml`：`format = "core-sources"`、`version = 1`，每条 `[[node]]` 记录 `index`、`line`、`column`（一基）。没有位置的节点不出现；写盘前同样在内存里读回比对 |
| 方法调用与函数值 | `receiver.method(args)` = `DynDispatch`：操作数 1 是接收者，操作数 2 是方法名索引，操作数 3 是第一个实参变量，辅助槽是实参个数；目标在运行期按接收者的方法表解析（interface 方法因此能落到 impl）。`fn.name` = `Fnaddr`，操作数 1 是函数记录索引；函数记录在 lowering 任何函数体之前统一登记，所以前向引用成立 |
| 字符串与插值 | 字符串字面量 = `ConstString`（值槽为驻留文本索引），与整数 `Const` 分开；插值 `"...${e:spec}..."` = 各文本部分 `ConstString` + 各洞 `Format` 节点，再用 `Concat` 连接。`Format` 的辅助槽是格式码（默认文本 / d / x / b / .Nf / 左中右对齐），第二操作数是宽度或小数位；默认文本表示由内建转换或 `Printable.render` 契约提供 |
| 表达式构造 | 序列与元组 = `AllocArray(count)` + 逐元素 `StoreIndex(array, index, value)`；记录字面量 = `AllocStruct(count)` + `StoreField(object, value, field)`；`base... { ... }` = `RecordUpdate(base)` + 覆盖字段的 `StoreField`；序列展开 `[...xs, x]` = `Concat` 链；范围表达式 = 三元序列 `(start, end, inclusive)`。字段/索引读取 = `LoadField`/`LoadIndex`；`?.`/`?[ ]`/`??` 用可选值 tag 测试 + Phi |
| 效果边文件 | 效果行不写入 `.ccr`，而是作为同名的 `.effects.toml` 独立产物：`format = "core-effects"`、`version = 1`，每条 `[[function]]` 记录 `record`（函数记录索引，消除同名歧义）、`name`、`pure`、`effect`（行文本，未知时 `"unknown"`）。写盘前先在内存里读回并逐条比对，不匹配就不创建文件；读取时校验格式、版本、重复 `record` 与字段种类。程序文件不因效果文件缺失而失效，效果也可以单独重算 |
| 迭代协议 | `IterStart(source) -> iterator`、`IterNext(iterator) -> bool`、`IterValue(iterator) -> element` 三个操作码表达 `for in`。协议由迭代源自己定义：范围产出整数，序列产出元素，字符串产出单个 Unicode Scalars 对应的 `string`，动态映射产出 `(key, value)` 元组，用户 `Iterable` 通过 `iter(this)` 提供序列。这样 `for` 不依赖静态类型选择循环形态 |
| 可选值 `T?` 的表示 | 与枚举同形：`tag + payload`。tag 0 = `none` 单例，tag 1 = 有值形态，有值部分在 payload 槽 0。`LoadEnumTag` 读取这个 tag，语义图中以位置 0 的 `LoadIndex` 读取有值部分；编码层再把它映射为后端的 payload 槽位。条件绑定 `if x := e` 先测 tag != 0，再对解包后的值做模式匹配；match 中先排除 `none` 的 `none` 分支之后，普通绑定分支绑定解包后的值 |
| CASE 的 Predicate 行 | v13 增加 `kind = 4`：行的 `value` 槽放一个布尔变量 id，变量为真时该行命中。它让范围/元组/关系/映射这类无法与 scrutinee 直接比较的模式仍以"一行一分支"的形式留在表里，match 的结构因此不因模式复杂而丢失 |
| 枚举载荷种类 | v13 在 enum 变体中增加 `payload_kind`（0 = 无载荷 / 1 = 单值 / 2 = 记录），写在类型列表之前。仅有类型 id 列表无法区分 `V()`、`V(int)`、`V(<x: int>)`；读者靠长度猜会读错其中两种 |
| 参数类型表 | v13 在函数记录中增加 `param_types[param_count]`（TYPE 索引）：`{name, param_count, ret_type, instr_start, instr_count, first_ent, last_ent}` 之后先 `param_ents`，再 `param_types`，然后 `var_count` + `var_decls`。v12 没有这一段，参数类型只能从条目表或指令反推，而后端在生成代码前做不到这一点 |
| 字符串表去重（可选一层） | 待实现：同一文本在 STR 里只出现一次，写入侧做内容驻留即可，读方仍按槽位索引，不需要知道是否去重。不牺牲性能的前提下缩小产物 |

不进二进制的（改由 TOML 声明或独立文件承载）：

| 项 | 归属 | 理由 |
|---|---|---|
| 错误效果行与约束 | TOML | 是接口契约的一部分，随项目/库声明走；放进每个 `.ccr` 会让同一函数的摘要随产物重复 |
| 可见性（pub 端口） | TOML | 同上：端口是项目级声明，不是单个产物的事实 |
| 源位置（span） | 独立文件（源映射） | 调试与诊断才需要，后端生成代码不需要；独立文件可以按需携带 |
| 跨项目类型身份 | TOML | 模块限定属于项目布局，不属于单个产物 |

区域（HDFG subgraph）**不进 `.ccr`**：它是验证与转储的视图，`.cir` 已经承载。`.ccr` 作为分发文件只携带后端需要的图。

CASE 的 `flags` 保留位仍待定：只有穷尽性或分支证据需要随产物传递时才加位，否则维持恒 0。

---

## 七、文本 `.cir` 转储格式

自托管编译器的 `corec cir` 命令通过 `cir_text_dump()` 生成人类可读的 HDFG 文本转储（`.cir` 只描述图，不承载 VC 状态）：

```
Function: sort
  (region: fn)
    ── Node 0: const: a = input
    ── Node 1: const: len = |a|
    ── Node 2: binary: i = 0
    ── Node 3: ...
    ══ Node 8: SPEC_CONSTRAINT: check(auto::sort_check)
```

指令文本格式由 `ir_instr_str()` 生成，现有格式不变：

| 指令 | 文本格式 |
|------|----------|
| CONST | `d = 值` |
| BINARY | `d = s1 OP s2` |
| CALL | `d = call func(args...)` |
| RETURN | `value` 或 `void` |
| SPEC_CONSTRAINT | `constraint: type(kind) = cond` |

---

## 八、操作码助记符

`df_opcode_name()` 在原有基础上新增：

```
const, binary, unary, call, return,         // 0-4
alloc, alloc_struct, alloc_array,           // 5-7
store, load, load_field, store_field,       // 8-11
load_index, store_index, load_index_var,    // 12-14
store_index_var, make_enum, ref,            // 15-17
branch, jump, label, phi, load_enum_tag,    // 18-23
slice, deref, store_ptr,                    // 24-26
spawn, yield, await,                        // 27-29
alloc_at,                                   // 55 声明式固定地址放置
arena_clear,                                // 56 提前清空游标/档位/extent，保留 arena id
spec_constraint, spec_forall, spec_exists,  // 30-32
spec_imply, spec_old, spec_assume           // 33-35
```

---

## 九、验证管线

```
# 正常编译
corec build file.cr
  执行 tokenize / parse / type check / ir_gen / lower_to_ccr()
  生成 file.cir + file.ccr

# 编译 + 规约
corec build file.cr -s
  执行 tokenize / parse / type check / ir_gen / HDFG
  生成 file.cir（HDFG）+ file.ccr（格形态）
  生成 file.csr（CSR1：META/STRS/SYMB/TYPE/TERM/CTXT/OBLG/DEPS/PROV/TRST/CERT）
     OBLG 保存 VC；PROV 保存源码/图身份；CERT 保存 McTT 项

验证工具加载 CSR1：
  校验 80B header / section 目录 / body_digest / 身份绑定
  CERT 项交 build/kernel（McTT）独立检查
  更新 VC result 与 DIAG；拒绝损坏或证书不匹配的文件

```

---

## 十、代码文件索引

| 文件 | 角色 |
|------|------|
| `src/compiler/ast.cr` | DFNode/DFEdge、IR 操作码常量、TI_* 常量 |
| `src/compiler/dataflow.cr` | 图构建、边连接、线性化、DOT 输出 |
| `src/compiler/ccr_io.cr` | `.ccr` 二进制读写（`.csr` 不在 `.ccr` 内） |
| `src/compiler/ir_gen.cr` | AST 到 IR 生成，含规约约束节点生成 |
| `src/compiler/dump.cr` | VC 提取/翻译与 CSR1 writer（`.csr`） |
| `src/compiler/interp.cr` | HDFG 解释器（跳过约束节点） |
