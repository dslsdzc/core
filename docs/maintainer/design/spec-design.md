# Core 规约系统设计

> 状态：2026-10-24 按 Q18 决策同步。McTT 是最终验证信任根；CIC、`spec fn` 和 `where` 均为过期设计。
> 定位：规约是图上的约束，不是另一套程序语言。
> 相关：`docs/verifier/kernel-spec.md`、`docs/superpowers/specs/2026-09-17-spec-grammar.md`、`docs/superpowers/plans/2026-09-17-spec-grammar.md`。

## 一、基本思路

Core 的语义中间表示是 HDFG。规约不是对实现的另一套描述，而是图上的约束标注。

```text
# 正常编译
corec build file.cr
  -> .cir + .ccr

# 编译并生成规约约束
corec build file.cr -s
  -> .cir + .ccr + file.csr
```

- `.cir`：关系空间，即图。
- `.ccr`：存在空间，即编码输入。
- `.csr`：规约约束 sidecar，不改变 `.ccr` 与运行时产物。
- `#` 标注不影响运行时语义，不产 IR 和机器码。

## 二、表面语法

### 2.1 标注

```core
fn divide(a: int, b: int) -> int?:
    #check(b != 0)
    #ensure(result != none)

    if b == 0:
        return none

    return a / b
```

- `#check(expr)`：前置条件。
- `#ensure(expr)`：后置条件。
- `#invariant(expr)`：循环不变量。
- `#variant(expr)`：循环终止度量。
- `result` 只在后置条件中绑定返回值。
- `old(expr)` 指函数入口时的值。
- `forall` 与 `exists` 是规约表达式的一等构造。
- 不引入 `where`。
- 不引入 `spec fn`。

### 2.2 检查函数

不设独立 `spec fn`。普通 `fn` 在同时满足以下条件时可作为检查函数：

- 纯；
- 终止；
- 可判定；
- 无 IO、`unsafe`、FFI、并发副作用。

检查函数与普通函数的区别只在验证层的使用方式，不由新关键字区分。

```core
fn valid(x: int) -> bool:
    return x >= 0
```

```core
fn divide(a: int, b: int) -> int?:
    #check(b != 0)
    #ensure(result != none)
    #ensure(valid(a))
```

## 三、三个等级

| 等级 | 写法 | 负责方 |
|---|---|---|
| 自动推导 | 不需要写 | 编译器从图推导：pure、deterministic、no_alloc、safe_index 等 |
| 简单条件 | `#check`、`#ensure` 和 `#invariant` | 用户写，验证器检查 |
| 检查函数 | 纯、终止、可判定的普通 `fn` | 用户写，验证器检查 |

三个等级最终都进入 `.csr` 的 VC 记录；自动推导标签与用户条件使用同一状态机。

## 四、信任根与义务

### 4.1 信任根

最终信任根是 McTT 内核，不是 CIC。

- McTT 是小内核：`Type@i`、`Nat`、`Pi`、λ/app、`natrec`、显式替换、NbE。
- 不扩大内核来容纳完整 CIC。
- 表达力通过编码、库、公理、外部证书扩展。

### 4.2 义务

```text
Obligation =
  Encoded
  | Axiom
  | External
  | Unsupported
```

| 类型 | 含义 |
|---|---|
| `Encoded` | 可翻译为 McTT 项，由内核检查 |
| `Axiom` | 显式信任的公理或契约 |
| `External` | 外部证书或 IO 契约；需要显式登记 |
| `Unsupported` | 当前不能编码；拒绝静默通过 |

- `Unsupported` 不标为 `proved`。
- `Axiom` 与 `External` 出现在报告中。
- 求解器、优化器或插件不隐式引入公理。

## 五、McTT 翻译边界

McTT 能力有限，翻译显式分类：

| Core 构造 | 处理 |
|---|---|
| `int`（Z） | 编码为 McTT 的整数表示；不可编码时为 `Unsupported` |
| `bool` | 编码为有限类型或 Nat 子集 |
| `Nat` 与递归 | `natrec` |
| 函数 | Pi 与 λ |
| 枚举与结构体 | 编码，或记为 `Axiom`、`Unsupported` |
| 数组与切片 | 列表编码、索引编码或 `External` |
| `dex` | 精确十进制编码未定；未定前 `Unsupported` |
| `forall` 与 `exists` | 可编码片段由 McTT 检查；否则 `External` 或 `Unsupported` |
| 高阶量词 | 仅在 McTT Pi 可编码范围内 |
| 归纳类型和一般归纳 | 不假设内核支持；需编码或外部证书 |
| 函数外延性 | 不在内核；需要时显式 `Axiom` |

不把“CIC 能做”当作“McTT 能做”。

## 六、终止

循环和递归翻译为 McTT 递归定义时给出递减度量：

- `#variant(expr)`：显式度量；
- 编译器可自动推导结构递减时使用自动度量；
- 推导失败：`Unsupported` 或编译错误；
- 不接受无终止证明的递归进入内核；
- 终止性按 Coq 式结构递归或良基递归要求，不按机器执行时间。

```core
i : int, mut = 0
loop:
    #invariant(i >= 0 && i <= count)
    #variant(count - i)

    if i == count:
        break

    i += 1
```

## 七、SMT

SMT 只作证明搜索器，不是信任根。

```text
VC
  -> SMT solver
  -> certificate / trace
  -> 可编码：McTT 检查
  -> 不可编码：External（显式登记）
```

- 不信任 SMT 的“unsat”输出。
- 证书检查失败：拒绝。
- 覆盖范围：线性算术、数组边界、位向量、未解释函数等可编码片段。
- 归纳、高阶和不可编码目标直接走 McTT，或走 `External` 和 `Unsupported`。
- 用户可用 `#smt` 请求 SMT 搜索，但不改变信任边界。

## 八、`.csr`

`.csr` 是验证义务与证据 sidecar；**唯一格式规范**是
[`docs/verifier/csr-format.md`](../../verifier/csr-format.md)（CSR1，版本 1.0，
2026-11-30 定稿）。本节只保留约定，不复制线格式。

- 容器：80 字节 header + 32 字节 section 目录 + 必需 section
  `META/STRS/SYMB/TYPE/TERM/CTXT/OBLG/DEPS/PROV/TRST/CERT`（`DIAG` 可选）；
  `body_digest` 覆盖 `[directory_offset, file_size)`。旧的 32 字节
  header 与 40 字节 `TagNode` 草案已废弃，不提供兼容读取。
- VC 数据模型：命题、有序上下文、假设、依赖、来源、图身份、验证结果、
  独立可计算性结论、执行策略（`advisory` 与 `required`）与证据引用。
  验证结果为四态 `proved`、`unproven`、`failed` 和 `unsupported`；可计算性
  `not_applicable`、`computable`、`noncomputable` 和 `unknown` 与验证结果正交。
- 信任：`Axiom`、`External` 和 `DelegatedProvider` 只作为 `TRST` 显式信任记录，
  不是 VC 结果；`Axiom` 与 `External` 依赖使产物状态只能是 `TrustDeclared`。
- 证书：`CERT` 保存 McTT 项；`proved` 必须由 McTT 内核检查通过，`failed`
  必须有可检查的反例项。求解器 `unsat` 和 `sat` 都不是证明。
- 规则：`.csr` 不改变 `.ccr` 字节与运行期语义；源码行列号不进入 VC 身份；
  默认 `unproven` 不阻断编译（`required` 例外，fail-closed）；不把
  `unproven` 与 `unsupported` 写成 `proved`。
- 实现状态：CSR1 二进制 writer 与 loader 已接入 `corec`；CSR1 套件 40/40，
  证明项子集限于闭 Nat、闭 bool，其余 VC 为 `unsupported`；A、B、C 证据脚本
  claim=none，不得写成已完成或已验证。

## 九、FFI 与 IO

- FFI 与外部调用不进入纯规约表达式。
- 外部实现正确性不证明，登记为 `Axiom` 或 `External`。
- 验证外部只检查 IO 契约合法性：
  - 调用是否越权；
  - 读写、错误和所有权是否声明；
  - 是否违反纯函数约束。
- IO 非法：拒绝。
- IO 合法但实现未知：`External`，不标 `proved`。
- FFI 错误进入 Q16 的 `Err` 摘要。

## 十、管线

```text
corec build file.cr -s
  -> tokenize
  -> parse
  -> check
  -> ir_gen
  -> lower
  -> 解析 #check/#ensure/#invariant/#variant
  -> 生成 VC 记录
  -> file.cir + file.ccr + file.csr

verify file.csr
  -> 加载 .cir / .csr
  -> 生成 McTT 义务或 External/Axiom
  -> McTT/外部证书检查
  -> 输出 proved / unproven / failed / unsupported
```

## 十一、信任边界

明确列出：

- McTT 内核实现；
- lexer、parser 和 checker；
- `.ccr` 与 `.csr` 读写；
- SMT 求解器仅作搜索，不信任；
- 显式 `Axiom` 与 `External`；
- FFI 与 IO 外部实现；
- 自举 stage2==stage3 只是经验证据，不是 soundness 证明。

## 十二、当前实现状态

已实现：

- `#` 词法与语法、规约表达式（量词、蕴含、`old` 和 `result`）检查，规约语法套件
  230/230；
- `#check`、`#ensure`、`#invariant` 和 `#variant` 的 VC 提取、loop 义务拆分与路径条件；
- CSR1（1.0）二进制 writer 与 loader（80B header、section 目录、身份、摘要和拒收），以及
  CSR1 套件 40/40；
- 闭 Nat、闭 bool 子集的 SpecTerm 到 McTT 的翻译与内核 CERT 检查；`#cases(bool)` 2/2、
  `#cases(enum)` 2/2、`#simp` 闭合 bool 1/1 kernel-certified；
- A、B、C 证据脚本（claim=none；A 12 项、B 指定语料、C1–C4 通过）。

未实现：

- SpecTerm 全集（只覆盖闭 Nat、闭 bool 等可译子集）；
- SMT 候选证明与反例通道；
- 增量失效、严格门禁、Artifact Attestation；
- 一般证明重写战术与完整 A、B、C 验收（当前 claim=none，开放义务未证）；
- FFI 与 IO 契约验证；
- 证明驱动的优化回读。

## 十三、过期设计

- CIC 作为最终信任根；
- SMTCoq 路线的 CIC 证明项；
- `spec fn` 关键字；
- `where` 关键字；
- 把 SMT 当信任根；
- 把未证或 `Unsupported` 当通过。
