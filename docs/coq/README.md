# 用 Coq 验证 Core stdlib 纯函数

> 定位：受众 = 维护者/验证者；状态 = active（方向与入口）；本文件即入口（`coq/` 证明待建）。

> 目标：用 Coq（Rocq）做程序验证，验证 Core 系统里几乎不随语言演进而改动的部分（stdlib 纯函数）。
> 注：这不是规约系统（`.corespec` / 翻译桥那套基础设施），而是直接用 Coq 验证程序本身的性质。

## 选取 stdlib 纯函数的依据

- 几乎不变：`int_str`（数字转字符串）、`str_eq` 等是语言无关的经典算法，不随语言演进变动。验证是长期投入，选取会变动的代码作证明对象会随之过时。
- 纯函数：无副作用，语义简单，Coq 里建模没有状态或内存干扰。
- 规模适中：每个函数几十行，翻译和证明可以在一天内完成一个完整流程。

## 首个目标：`int_str` 与 `str_int` 互逆

源码：`src/stdlib/fmt.cr:96`（`int_str`）、`src/stdlib/fmt.cr:134`（`str_int`）。

要证明的性质（非负情形）：

```
对任意非负整数 n：str_int(int_str(n)) == n
```

即：数字转成字符串，再解析回来，等于原数。这是 `fmt.cr` 的核心性质（数字转换正确性）。

## 验证工作流（5 步）

```
1 建模约定     Core 程序怎么"翻译"进 Coq 世界（抽象哪些、保留哪些）
2 翻译 int_str  循环改为递归（核心技能）
3 声明性质     互逆定理长什么样
4 证明         归纳 + div/mod 引理
5 验证         coqc 编译通过 = 证明成立
```

---

## 第 1 步：建模约定（已完成）

关键概念：验证不是逐行翻译代码，而是用 Coq 的语言重新表达同一个算法语义。需要确认的问题是 `int_str` 的语义，即它把一个数字变成了什么，而不是它如何操作内存。

对照 `fmt.cr:96` 的 `int_str`，逐项消去：

| Core 里的东西 | 为什么能消去 | Coq 里的表达 |
|---|---|---|
| `alloc(n)` / `load8` / `store8` | 内存布局是实现细节，语义 = "产生一个字符串" | `list`（字符串就是字符列表） |
| 字符串 header（`str_len` 读 -8 偏移） | 长度已内建在 list 里 | `length` |
| `+ 48` / `- 48`（ASCII 转换） | 字符编码是实现细节，语义 = "数字的十进制位" | 数字 `0..9` |
| `int`（64 位机器整数） | 先只验证非负情形，负数/溢出留到后面 | `nat` |

消去后 `int_str` 的算法语义：

```
int_str(n) = n 的十进制 digits 序列
   比如 int_str(123) = [1, 2, 3]
```

`str_int` 的语义（`fmt.cr:134`）：

```
str_int(s) = 从左往右读 digits，每读一位 res = res*10 + d
   [1,2,3] 得到 ((0*10+1)*10+2)*10+3 = 123
```

待确认点：`int_str` 里有两个循环（数位数的循环和填位的循环），翻译成 Coq 时两个循环会合并为一个递归函数。

## 进度

1. 第 1 步 建模约定：已完成。
2. 第 2 步 翻译 int_str（循环改为递归）：已完成。
3. 第 3 步 声明性质：已完成。
4. 第 4 步 证明：已完成。
5. 第 5 步 coqc 验证：2026-08-11 编译通过。

## 成果

- 证明文件：`coq/fmt_int.v`（编译命令：`coqc coq/fmt_int.v`）
- 主定理：`roundtrip : forall n : nat, parse_fwd 0 (digits n) = n`，即 `str_int(int_str(n)) == n`（非负情形）
- 引理：
  - `parse_rev_digits_rev`：核心引理，逆序 digits 解析回来等于原数（良基归纳 + div_mod）
  - `parse_fwd_snoc` / `parse_fwd_rev`：衔接引理，正序解析等于逆序解析
  - 终止性义务：`n/10 < n`（Function measure 证明）

## 实现过程中遇到的问题（Rocq 9.1 实测）

1. 除法递归不被 Fixpoint 接受（guard condition）：`n / 10` 不是结构子项，使用 `Function` + measure。
2. `Function f (n : nat) {measure n}` 语法在 Rocq 9.1 失效，报 "Illegal application: n cannot be applied to n"；需要写成 `{measure (fun x => x) n}`。
3. `simpl` 会展开 wf 包装、divmod 和乘法：`Function` 定义展开带证明项，`mod`/`div` 内部是 `divmod` fix，`10 * x` 展开成加法序列。解法：`Opaque Nat.div Nat.modulo Nat.mul` + 用 `digits_rev_equation` 精确展开。
4. `rewrite` 替换所有匹配：`rewrite (Nat.div_mod (S m) 10) at 1` 限定只替换最外层。
5. 归纳需要泛化累加器：使用 `induction l in acc |- *`；不泛化时 IH 里的 acc 与目标不匹配。

## 下一步候选

- `int_str` 负数分支（neg 处理，用 Z）
- 溢出语义（64 位机器整数，用 bitvector 或 mod 2^64）
- `concat` 正确性（`str_len(concat a b) = str_len a + str_len b`）
- `str_eq` 等价关系
- `collections.sum` / `reverse`（`rev (rev l) = l`）

## 环境

- Rocq Prover 9.1.1（opam，`~/.opam/default/bin/coqc`）
- 不使用 coqide，使用命令行 coqc 编译和编辑。

## CoreGraphRice：图计算表达完备性（独立工程）

`coq/CoreGraphRice/` 是另一个独立 Rocq 工程，形式化有限标号图上的图重写、
图灵机编码、单步/多步双向模拟、停机对应、表达完备性，以及一个有限的发散
图程序。它不依赖本文件的 `fmt_int.v`。

构建：`cd coq/CoreGraphRice && ./external.sh && ./build.sh <rocq-9.2-coqc>`。
阶段 2 依赖 `coq-library-undecidability` 的 `UTM`/`HaltTM_1_to_SBTM_HALT`
子集，`external.sh` 负责拉取并编译。

状态：T1–T3 已完成，并增加了有限字母表编码、任意编号结构路径图的
`valid_graph` 接口，以及“有限标号路径图局部重写与图灵机等价”的精确定理。
`graph_step` 已改成沿 `NextEdge` / 前驱边查找；旧规范坐标实现的反例见
`PathCounterexample.v`。新实现的任意结构路径图函数级保持证明仍在
`GraphStepPreservation.v` 中进行，尚未完成。T4 的 Rice 与经典停机不可判定
已通过复用外部 Rice 形式化完成（`RiceExternal.v` / `GraphRice.v` /
`GraphHalting.v`），依赖 `H10C_SAT_undec` 与经典选择。
构造路线已完成阶段 1（SBTM → `tm` 编译与停机等价）、阶段 2（固定通用
SBTM/`tm`，对库中 `HaltUTM` 停机等价，并得到合成停机不可判定）、阶段 3a
（图程序 → `tm` 编译，证明 `graph_computes_iff_tm_computes`）和阶段 3b
（图停机的合成不可判定性）以及阶段 3c-a（`Program` 模型中的固定通用
解释器、可计算 `wait_then`，以及 `graph_program` 类型的经典 `wait_then`），
这些阶段中前两者无公理，`graph_program` 版 `wait_then` 依赖经典选择。
固定的 `universal_graph_interpreter` 与去 H10C 强 Rice 仍是阶段 3c-b。

强度边界：任务书的 `rice_no_total_decider` 量化任意 Coq 函数
`dec : graph_program -> bool`；库的合成不可判定性和 L Rice 只覆盖
合成/L-可计算判定器。没有 Church–Turing 元定理/公理时，不能把 L Rice
直接提升为任务书的强定理。当前强定理保留 `H10C_SAT_undec`；构造路线
1/2/3a/3b 作为无 H10C 的合成结果独立保留。最终交付裁决：保留 H10C 版本
作为任务书强定理的正式证明，不用较弱的 L Rice 版本替换。
T5 的 Core HDFG 实现精化仍未完成，缺口见该目录 `README.md`。
不要把 T1–T3 的抽象图定理当成 Core 实现的证明。
