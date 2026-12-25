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

```
.cir = 程序的HDFG + 规约约束
         |
         v
验证工具消费 .cir：
  1. 编译器已证明的约束（自动推导标签）标注为已证明
  2. 用户写的约束标注为 pending
  3. 验证工具尝试证明 pending 约束
  4. 输出：每个约束的状态，分为已证明、待证明和失败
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
