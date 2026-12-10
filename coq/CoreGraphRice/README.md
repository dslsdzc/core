# CoreGraphRice

## 当前可信范围：G2 路线三

- `TMDecider.v` 只把能执行到停机且返回正确答案的有限图灵机当作判定器。`tm_self_halting_undecidable` 证明自输入停机对角结果；`tm_halting_undecidable` 对包含显式自输入查询的停机接口给出结论。两条都由 `audit.sh` 单独要求无公理。
- 全局公理 `RiceExternal.H10C_SAT_undec` 和依赖它的旧图 Rice/图停机结论已撤下。原前提仅作为命题 `StrongH10C` 留存，供条件归约和独立反驳使用。`graph_halting_synthetic_undec` 仍是已证明的合成结果，不等同于路线三。
- 尚未验证：把路线三连接到原生图程序/输入编码所需的可计算归约、显式机器版图 Rice、固定通用图解释器的端到端构造、实际 Core HDFG 的完整双向精化。下面的旧路线记录保留作历史背景，不能当作当前通过项。


Core 图计算表达完备性与 Rice 不可判定性的 Rocq/Coq 形式化。

本目录是独立 Coq 工程。T1–T3、示例与阶段 1（从 SBTM 到 `tm`）只依赖
Rocq 标准库（`ZArith`、`List`、`Lia`、`Bool`、`PeanoNat`、`Vectors`）。
阶段 2（固定通用机）复用 `coq-library-undecidability`（MPL-2.0）的
`UTM` 与 `HaltTM_1_to_SBTM_HALT`，因此构建需要该库的 `theories`
目录及对应 `.vo` 文件。

## 构建

Rocq 9.2，首次构建先取并编译外部库子集：

```bash
cd coq/CoreGraphRice
./external.sh
./build.sh /home/DslsDZC/.opam/default/bin/coqc
```

如果外部库已存在，可用
`EXTERNAL=/path/to/coq-library-undecidability/theories ./build.sh ...`
覆盖路径。公理审计：`./audit.sh <coqc>` 会编译 `Audit.v` 并检查依赖公理
是否在允许清单内。全部文件编译通过。T1–T3 的
关键定理为 `Closed under the global context`，没有 `Admitted`，也没有
自定义公理；T5 目前只有投影保留定理，精化义务仍未完成。T4 使用本地
Rice 形式化 `RiceExternal.v`，其 `H10C_SAT_undec` 是本地显式强假设
（不存在 H10C 判定器），不是从外部库导入的定理。外部库只证明弱形式
`undecidable H10C_SAT`（可判定性推出 `SBTM_HALT` 补集可枚举），强形式
桥接未完成。因此 `rice_no_total_decider` 与 `halting_undecidable` 依赖
该本地假设与经典选择，不能宣称已从外部形式化闭环。精确审计见下文。

## 已知缺口（2026-11-29 审查）

1. T4 强 H10C 假设：`RiceExternal.v` 的 `H10C_SAT_undec` 是本地 `Axiom`，
   不是外部导入定理。外部 `H10C_undec.v` 证明的是弱形式
   `undecidable H10C_SAT`（`decidable -> enumerable (complement SBTM_HALT)`）；
   本地需要“不存在判定器”的强形式，二者不等价。关闭方式需要裁决：
   改为弱形式定理、补 `~ enumerable (complement SBTM_HALT)` 的证明或导入、
   或把 T4 标为条件结果。当前不把 T4 宣称为已闭环。
2. T5 marking 不变量不足：`fragment_marking_wellformed` 只检查端点属于
   cell 集合，没有要求唯一前驱、唯一后继、连续路径与 `valid_graph`。
   `CoreHDFGRefinement.v` 的接口需要加强后才能承载精化证明。
3. Coq 未进入 CI：本工程不在 `src/ci/run.sh` 与 GitHub Actions 判定范围内；
   `audit.sh` 提供本地公理审计，CI 接入待定。
4. 通用解释器范围：k 轮归纳与段循环是固定通用图解释器的子问题；
   `universal_interpreter_exists` 仍未构造出满足规格的 `u`，规则表读取与
   UTM 模拟未接入。

## 当前状态（T1–T5）

| 层次 | 状态 |
|---|---|
| T1 图灵机到图程序编码 | 完成，无公理 |
| T2 单步/多步双向模拟、停机对应 | 完成（规范编码图），无公理 |
| T3 图计算表达完备性 | 完成，无公理 |
| T4 图程序 Rice 定理 | **条件完成**：本地 Rice 形式化；依赖本地显式强假设 `H10C_SAT_undec` 与经典选择；外部弱形式桥接未完成 |
| T4 图停机不可判定 | **条件完成**：Rice 的推论，同上依赖 |
| T4 程序编码 `encode_program` | 完成，无公理 |
| T4 通用图解释器 / `wait_then` 构造路线 | **未构造**；当前 Rice 证明不需要它们 |
| 构造路线阶段 1：从 SBTM 到 `tm` 的编译与停机等价 | **完成**：规则表编译、单步模拟、多步/停机双向等价，无公理 |
| 构造路线阶段 2：固定通用 SBTM/`tm` | **完成**：`universal_sbtm`、`universal_start`、`universal_tm`，对库中 `HaltUTM` 停机等价，无公理 |
| 构造路线阶段 2b：固定通用 `tm` 的合成停机不可判定 | **完成**：`universal_tm_halt_synthetic_undec`，无公理 |
| 构造路线阶段 3a：从图程序到 `tm` 的编译 | **完成**：`graph_computes_iff_tm_computes`，无公理 |
| 构造路线阶段 3b：图停机合成不可判定 | **完成**：`graph_halting_synthetic_undec`，无公理 |
| 构造路线阶段 3c-a：`Program` 模型中的通用解释器与 `wait_then` | **完成**：`univ_program_correct`、`wait_then_program_correct`，无公理 |
| 构造路线阶段 3c-a2：`graph_program` 类型 `wait_then` | **完成**：`wait_then_graph_correct`，经典语义组合器（依赖 `classic` 与 `constructive_definite_description`） |
| 构造路线阶段 3c-b1：`tm` 到 SBTM 的二进制编译 | **完成**：编译、单步正向/反向、多步对应、停机双向等价；无公理 |
| 构造路线输出层：从 SBTM 经 BSM、MM、MMA2、L 到 UTM 的输出保持 | **完成**：`SBTM_to_UTM_output`、`BSM_to_UTM_output`、`MM_to_UTM_output`、`MMA_to_UTM_output`，闭审计 |
| 输出层字面解码 | **完成**：二进制末带解到计数器、`cbv_cbn` 左逆、`enc_regs` 寄存器、SBTM 末带；磁带级解码依赖标准经典选择 |
| 输出层端到端：从二进制 `tm` 经 SBTM、…、UTM 到 `y` | **完成**：`binary_tm_to_UTM_output_decodes`，输出解码依赖标准经典选择 |
| 固定图程序（UTM 输入层） | **完成**：`universal_graph_program_prefix_output` 用一步前缀把 `graph_initial` 接到 UTM 输入 snapshot，输出 `sbtm_tape_output`；尚未接到 `encode_binary_input` |
| 图级解释器构造（方案 2）：段移动器与段循环 | **进行中**：`mover_all_steps`、`cycle_all_segments_initial`、`cycle_segments_halts` 完成；规则表读取与 UTM 模拟尚未接入 |
| 构造路线阶段 3c-b：固定 `universal_graph_interpreter`、去 H10C 强 Rice | **原义务不可满足**：`binary_compiler_obligation_unsatisfiable` 证明不存在同时满足 `implements` 和原始 `reflects` 的固定图程序；`binary_universal_of_implementation` 仍成立但前提为空 |
| T2 强化：任意结构路径图的 `graph_step_preserves_valid` | **完成**：任意编号的结构路径图上保持合法性，无公理 |
| T5 Core HDFG 精化 | **接口完成，义务未完成**；缺实际编译器 step 语义 |

“完成”指对应 Coq 定理已编译通过；“未完成”不是用 `Admitted` 或
`Hypothesis` 伪造的，而是明确留作后续义务。T4 的强 Rice/停机链依赖
本地显式假设，尚未从外部库闭合；未完成项还包括更强的结构定理、替代
构造路线和实际编译器精化。

## 已完成：T1–T3

### T1 图灵机到有限图程序的编码

- `TM.v`：确定性图灵机、有限转移表、函数性合法性、`tm_step`。
- `Graph.v`：有限标号有向图、节点/边查找、配置编码。
- `GraphRewrite.v`：独立的图重写 `graph_step`。它只查找/修改节点和边，
  不调用 `tm_step`，也不把图解码成 snapshot。
- `Encoding.v`：每条非终态指令编译为一条图规则；终态上的规则被丢弃，
  使“无规则可用”与执行器停机语义一致。

### T2 双向模拟

- `Simulation.v`：
  - `graph_step_encode_some`
  - `graph_step_encode_none`
  - `graph_step_encode_reflect`
  - `one_step_simulation`
  - `one_step_reflection`
  - `tm_steps_simulate_graph`
  - `graph_steps_reflect_tm`
  - `graph_halts_iff_tm_halts`
- 单步结果不是“模同构”，而是**字面相等**：
  `graph_step ... = Some (encode_config s')`。
- 反射方向返回字面编码结果，因此多步反射不需要一般图同构。
- `graph_step_preserves_canonical_valid`：任意图程序在合法规范图上的单步结果仍是
  合法规范图。这由 `graph_step_encode_rule_cases` 给出。

### T3 表达完备性

- `GraphCompleteness.v`：
  - `graph_tm_semantics_equiv`
  - `partial_computable`
  - `graph_computational_completeness`

语义使用关系 `graph_computes p x y`，而不是
`Input -> option Output` 的 Coq 函数。原因是部分函数不终止；把它写成
函数需要 `Classical.choice`。关系语义是标准做法，也保持无额外公理。

## 已完成：发散程序

`Diverge.v`：

- `diverge` 是一个有限图程序，规则 `(0,0) -> (0,0,GoLeft)`。
- 初始头符号为 0；每步写回 0 并向左扩展空白单元，因此图重写无限进行。
- `diverge_never_returns : forall x y, ~ graph_computes diverge x y`。

这不是 Coq 层面的不终止函数，而是一个有限图程序的无限重写轨迹。

## 已完成：示例

`Examples.v`：

- 立即停机机器；
- 单步递增（1 -> 2），以及输入 0 的原地停机；
- 无限循环图灵机；
- 发散图程序；
- 解码/编码往返；
- 图重写与图灵机单步一致的具体 `vm_compute` 检查。

示例检查不替代一般定理。

## 关键设计决定

### 稳定节点编号

磁带单元编号是奇数，当前单元编号为 `snap_base`，相邻单元相差 2；
控制节点固定编号 0。左右扩展分别取 `cur ± 2`，因此图重写是局部的，
不需要在每次移动读写头时给整条磁带重新编号。

`snapshot` 因此比任务书建议的字段多一个 `snap_base : Z`。它只是编码
元数据，图灵机语义不读取它，只在左右移动时同步 `± 2`。没有这个字段，
“移动读写头”会变成全局重编号，不再是局部图重写。

### 合法图：任意编号的结构路径图

`Graph.v` 中的 `valid_canonical_graph` 是规范编号：

```coq
exists s, g = encode_config s /\ valid_tm_config s
```

`PathValidity.v` 把对外的 `valid_graph` 定义为**结构路径图**：

```coq
exists ctrl cells head,
  graph_nodes g = ctrl :: map cell_to_node cells /\
  graph_edges g = chain_edges cells ++
                  [Edge (node_id ctrl) HeadAtEdge head] /\
  ctrl 的标号是 ControlNode _ /\
  In head (map fst cells)
```

节点编号完全任意，`cells` 的 ID 不要求连续或等差。`encode_config_valid`
对任意合法配置成立。`graph_step_preserves_valid_of_canonical` 证明从规范图
出发的图重写保持该合法性。

### graph_step：已改成边查找

当前实现分成两个函数：

- `graph_step_canonical`：旧的规范坐标实现（`find_cell (cur ± 2)`），
  已被 `PathCounterexample.v` 证明**不满足**任意编号图的函数级保持义务；
- `graph_step`：新的正确实现，右移用 `find_next`，左移用 `find_prev`，
  越界时用 `fresh_right` 与 `fresh_left` 选择未占用的节点编号。

在规范编码上二者一致：

```coq
graph_step_encode_same :
  valid_tm_config s ->
  graph_step p (encode_config s) = graph_step_canonical p (encode_config s)
```

因此 T1–T3 的所有模拟定理现在都使用新的 `graph_step`。

反例图在新实现上会沿 `20 -> 30` 移动，而不是新建 22：

```coq
cex_fixed_step : graph_step cex_p cex_g = Some cex_g_fixed
cex_g_fixed_valid : valid_graph cex_g_fixed
```

**已完成：** `graph_step_preserves_valid` 证明任意编号的结构路径图在
`graph_step` 下仍是合法结构路径图：

```coq
graph_step_preserves_valid :
  forall p g g',
    valid_graph g ->
    graph_step p g = Some g' ->
    valid_graph g'.
```

证明使用 `fresh_right` 与 `fresh_left` 的新鲜性、`find_next` 与 `find_prev`
沿 `NextEdge` 查找的性质，以及 `move_head`、`extend_right`、
`extend_left` 的分支保持引理。审计为 `Closed under the global context`。
规范图版本 `graph_step_preserves_valid_of_canonical` 仍然保留。

### 输入约定

`tm_initial` 与 `graph_initial` 把输入串放在当前单元的右侧，当前单元初始为
空白 0。因此停机示例的输出会包含这个前导空白。这个约定让 `diverge` 对
任意输入都从符号 0 开始循环。若需要“输入首符号在读写头下”的约定，只需改
初始函数并相应改示例，不影响模拟定理的结构。

### 停机语义

`tm_step` 返回 `None` 当且仅当进入终态，或当前 `(状态, 符号)` 无转移。
`tm_halts` 定义为“到达一个 `tm_step = None` 的配置”，与执行器完全一致。
`graph_step` 在无匹配规则时返回 `None`；`compile_tm` 丢弃终态规则，因此
`graph_halts_iff_tm_halts` 两个方向都成立。

## 已完成：有限字母表编码

抽象磁带仍使用 `list nat`，符号集合不预设有限。`FiniteAlphabet.v` 增加了
自然数到有限字母表 `bool` 的有效编码与解码：

```coq
encode_nat : nat -> list bool          (* true^n false *)
decode_nat : list bool -> option nat
decode_encode_nat : forall n, decode_nat (encode_nat n) = Some n
encode_nat_injective
encode_nats : list nat -> list bool
decode_nats_encode : forall xs, decode_nats (encode_nats xs) = Some xs
```

一元码是有效的（可计算、单射、可解码），但不是最优长度；换成二进制码
只需替换 `encode_nat` 与 `decode_nat_rest`，往返接口不变。

## 结论的准确表述

`TuringEquivalence.v` 把结论固定为：

```coq
path_graph_rewrite_turing_equivalent :
  (forall m, exists p, forall x y,
      graph_computes p x y <-> tm_computes m x y)
  /\
  (forall f, partial_computable f ->
      exists p, forall x y, graph_computes p x y <-> f x = Some y)
```

即：**一种有限标号路径图上的局部图重写系统，具有与确定性图灵机等价的
计算表达能力**。这不是“任意图重写系统都图灵完备”，也没有声称每个图程序
都能反向编译为图灵机。

## 已完成：T4 Rice 不可判定性（复用外部形式化）

T4 采用**复用**路线，而不是从零构造通用图解释器和 `wait_then`：

- `RiceExternal.v` 原样包装了 Jonathan Brossard 的
  [rice-constructive](https://github.com/endrazine/rice-constructive)
  `rice.v`（CC BY 4.0）。其中的 `Rice_Theorem` 对任意
  `Program := nat -> nat -> option nat` 的非平凡外延性质成立，
  唯一外部公理是 `H10C_SAT_undec`。
- `GraphRice.v` 把图程序的 step-indexed 语义
  `run_graph : graph_program -> nat -> nat -> option nat` 嵌入
  `Program` 空间：
  - `graph_run`、`graph_computes_iff_run`；
  - `same_semantics_iff_obs_equiv`：图程序的输入输出语义等价
    当且仅当 `Program` 最终稳定语义等价；
  - `lift_P`、`lift_SemanticProperty`、`lift_NonTrivial`；
  - `lift_dec`：用经典选择把图程序判定器提升为 `Program` 判定器；
  - `rice_no_total_decider`。
- `GraphHalting.v` 进一步给出：
  - `graph_halts_on_iff_computes`：规范图上“停机”等价于“存在可观察输出”；
  - `halting_undecidable`：不存在对**所有**图程序和输入都正确判定
    `graph_halts_on` 的 `bool` 判定器。
- `ProgramEncoding.v` 完成 `encode_program : graph_program -> list nat`
  及其解码往返、单射、有限字母表编码往返。

**实现状态（注意区分）**：`wait_then_graph` 已按任务书类型构造并证明
`wait_then_graph_correct`；`universal_graph_interpreter` 的语义实现
`univ_program` 与 `universal_interpreter_correct` 也已完成，但载体是
`Program`，不是 `graph_program`。把 `Program` 解释器编译成 `graph_program`
仍需一个从 Program 到 TM 或 graph 的编译器；当前强 Rice 的结论仍来自外部 Rice 定理
加图语义嵌入，而不是这条通用解释器的对角线。
`Print Assumptions rice_no_total_decider` 会列出：

```text
ClassicalEpsilon.constructive_indefinite_description
Classical_Prop.classic
RiceExternal.H10C_SAT_undec
```

`halting_undecidable` 还额外依赖
`Description.constructive_definite_description`。这些依赖在
`Audit.v` 中完整打印。T1–T3 的定理仍然不依赖这些公理。

### 构造路线进度

**阶段 1 已完成（无公理）**：

- `SBTMExternal.v` 引入 coq-library-undecidability 的单带二进制机；
- `SBTMToTM.v` 把 SBTM 的转移表编译为 `tm` 的规则表，并证明
  `functional_code_code_of`、`find_instruction_of_some`、
  `find_instruction_of_none`；
- `SBTMToTMSim.v` 证明单步、多步和停机双向等价：
  `tm_step_sbtm_rel`、`sbtm_halts_iff_tm_halts`；
- `Print Assumptions sbtm_halts_iff_tm_halts` 为
  `Closed under the global context`。

**阶段 2 已完成（无公理）**：

- `UniversalSBTM.v` 复用库的 `UTM : TM (finType_CS bool) 1` 与
  `HaltTM_1_to_SBTM_HALT.M'`，定义：
  - `universal_sbtm := M' UTM`；
  - `universal_start`：由 `SBTM_simulation UTM` 给出的固定起始状态；
  - `universal_tm := compile_sbtm universal_sbtm universal_start`。
- 证明：
  - `universal_sbtm_halts_iff_HaltUTM`；
  - `universal_tm_halts_iff_HaltUTM`。
- `UniversalUndecidable.v` 进一步用库中无公理的
  `HaltUTM_undec : undecidable HaltUTM` 推出
  `universal_tm_halt_synthetic_undec`。
- 上述三个定理的 `Print Assumptions` 均为
  `Closed under the global context`。

这里的“通用”精确指库中的固定 `HaltUTM`：`universal_tm` 对每个二进制
输入带 `t` 的停机性与 `HaltUTM t` 相同。它还不是图程序解释器；图级
编译/解释是阶段 3。

`universal_tm_halt_synthetic_undec` 使用的是库的合成 `undecidable`
概念（`decidable P -> enumerable (complement SBTM_HALT)`），不是
`GraphHalting.halting_undecidable` 的经典“不存在判定器”陈述；后者仍由
Rice 路线给出。两者都已保留，不能混为一谈。

**阶段 3a 已完成（无公理）**：

- `GraphTMCompile.v` 定义 `compile_graph_program : graph_program -> tm`，
  把每条图规则直接翻译成一条 `tm` 指令；
- 证明单步对应、`tm` 的 fuel 语义与图运行对应，以及
  `graph_computes p x y <-> tm_computes (compile_graph_program p) x y`；
- `Print Assumptions graph_computes_iff_tm_computes` 为
  `Closed under the global context`。

这个编译利用了关键事实：`graph_computes` 从 `graph_initial` 出发，
而 `graph_initial` 就是规范图的 `encode_config`；规范图上的图重写与
`tm_step` 使用同一套 snapshot 语义。

**阶段 3b 已完成（无公理）**：

- `GraphHaltingSynthetic.v` 把库中无公理的
  `SBTM_HALT_undec : undecidable SBTM_HALT` 归约到图停机问题；
- 定义 `graph_halting_problem`，证明
  `SBTM_HALT_reduces_graph_halting` 与
  `graph_halting_synthetic_undec`；
- `Print Assumptions graph_halting_synthetic_undec` 为
  `Closed under the global context`。

注意：这里的 `undecidable` 是 coq-library-undecidability 的合成概念，
不是 `GraphHalting.halting_undecidable` 的经典“不存在判定器”陈述。

**阶段 3c-a 已完成（无公理）**：

- `UniversalProgram.v` 在 `Program := nat -> nat -> option nat` 模型中
  定义固定通用解释器 `univ_program`，并证明
  `univ_program_correct`；
- 对外接口 `universal_graph_interpreter`、`encode_program_and_input`、
  `universal_interpreter_correct` 已给出，载体是 `Program`；
- 定义可计算的 `wait_then_program m x f`，并证明
  `wait_then_program_correct`：
  `m(x)` 停机后运行 `f(y)`，否则发散；
- `wait_then_program_correct` 的 `Print Assumptions` 为
  `Closed under the global context`；
- `wait_then_graph` 是 `graph_program` 类型的经典语义组合器：
  `graph_halts_on m x` 为真时选 `f`，否则选 `diverge`；
  `wait_then_graph_correct` 的陈述与任务书一致，审计依赖
  `Classical_Prop.classic` 与 `Description.constructive_definite_description`。

`wait_then` 的类型级缺口已经关闭。`universal_graph_interpreter` 的语义
实现与正确性也已给出，但载体是 `Program`，不是 `graph_program`；把它编译成
`graph_program` 仍需从 Program 到 TM 或 graph 的编译器，这是 3c-b 的表示级工程。

**阶段 3c-b 待做（类型级与强 Rice）**：

**阶段 3c-b1 已完成（无公理）**：

- `TMToSBTM.v` 定义 `compile_tm_sbtm : tm -> SBTM`，把二进制符号
  `{0,1}` 的 `tm` 编译成单带二进制 SBTM；
- 证明 `sbtm_trans_of_snapshot`、`sbtm_step_of_tm_step`：从 `tm` 单步
  `Some` 模拟到 SBTM 单步 `Some`；
- 证明 `tm_step_none_iff_sbtm_step_none`：在同一位配置下，`tm_step`
  无转移当且仅当编译后的 SBTM 无转移；
- 证明 `tm_step_preserves_binary`：二进制写符号和二进制快照在单步下保持；
- 反向单步 `sbtm_step_some_inv`：SBTM 的 `Some` 步反推出 `tm` 的
  `Some` 步，并回到 `sbtm_config_of_snapshot`；
- 多步对应 `sbtm_steps_of_tm_steps`、`sbtm_steps_correspond`；
- 停机双向等价 `sbtm_halts_iff_tm_halts_binary`；
- `Print Assumptions` 关键定理均为
  `Closed under the global context`。

仍未完成：把 `(graph_program, input)` 编码为 `universal_sbtm` 能读取的
`TM_1`/UTM 输入，以及把 `universal_sbtm` 的启动状态包装成
`graph_program` 的 `graph_start`。这是阶段 3c-b 剩余表示层工程。



- 在阶段 2 的固定通用 `tm`、阶段 3a 的图↔TM 桥、阶段 3b 的停机
  归约之上，构造 `Program`/通用解释器到 `graph_program` 的编译器；
- 用构造性/经典 Rice 重做图程序 Rice，逐步去掉 `H10C_SAT_undec`
  依赖；库的 `HaltMTM_to_HaltL` 与 L 的 Rice 是可选路线，但仍需
  从 TM 到 L 的完整语义编译，而不只是停机归约。

如果要在任务书原义的构造路线上补齐，剩余工作是：

- 在阶段 3a 的图↔TM 编译和阶段 2 的固定通用机之上，构造图级通用
  解释器的输入编码/启动包装，并证明 `universal_interpreter_correct`；
- 在通用机/图级组合器上实现 `wait_then` 并证明
  `wait_then_correct`；
- 用 `Diverge` + `wait_then` 重做 Rice，从而去掉 `H10C_SAT_undec` 依赖；
- 把 `rice_no_total_decider` 的经典选择替换成可计算的自引用编码。

## 未完成：T5 Core HDFG 精化

`CoreHDFGRefinement.v` 现在区分：

- 实际 HDFG 数据部分：`core_node` 保留 opcode、dest/src1..3、`cn_region`、
  type/aux；`core_edge` 保留 Data/State/Error 三种 kind；`core_region`
  保留 parent/enter/exit。
- `fragment_marking`：由经过验证的 pass 给出的 tape 片段标记，明确哪些
  实际节点/边属于控制/磁带片段，而不是把 HDFG 节点类型替换成人为的
  `CoreControl`/`CoreCell`。
- `formal_projection`：同时保留形式图、**全部原始节点**（包括 opaque）、
  **全部原始边**（Data/State/Error 不合并）、**全部 region**、以及每个
  marked 节点的 `cn_region`。
- `core_to_formal_graph` 只在 marked 节点不存在时返回 `None`；opaque
  节点、未标记边和 region 不会被丢弃。
- `core_to_formal_graph_preserves_data`、`_regions`、`_annotations`
  证明投影保留全部原始节点、边和 region。

模拟义务已改成关系形式：

```coq
core_graph_rel p c g :=
  exists m proj,
    fragment_marking_wellformed c m /\
    core_to_formal_graph c m = Some proj /\
    fp_graph proj = g

forward_simulation core_step :=
  forall p c c' g,
    core_step c c' ->
    core_graph_rel p c g ->
    exists g', graph_steps p g g' /\ core_graph_rel p c' g'
```

另给出反向模拟 `backward_simulation`。`RefinementObligations` 没有
inhabitant；`core_step` 仍需从 `dataflow.cr` 与 `ccr_lower.cr` 的实际
执行语义形式化。

待完成义务：

1. 从实际编译器提取 `core_step`；
2. 证明 `forward_simulation` 与 `backward_simulation`；
3. 证明 marking 的 well-formedness 在 Core 步下保持；
4. 证明源程序语义、HDFG 语义、目标执行语义三者保持。

不能把 T1–T3 的抽象图定理当成 Core 实现的证明。

## Rice 强度边界（为什么保留 H10C）

任务书的强定理是：

```coq
forall dec : graph_program -> bool,
  (forall p, dec p = true <-> P p) -> False
```

`dec` 是**任意 Coq 函数变量**。当前 `rice_no_total_decider` 用
`H10C_SAT_undec` 排除了任意函数判定 H10C，因此能得到这个强陈述。

库中的合成不可判定性和 L Rice 是不同的量词强度：

- `SBTM_HALT_undec : undecidable SBTM_HALT` 是合成概念
  `decidable P -> enumerable (complement SBTM_HALT)`；
- `L/Computability/Rice.v` 的 `~ lacc M` 排除的是 **L-可计算判定器**
  （存在 L 项判定），不是任意 Coq 函数变量。

要在这两者之间转移，需要额外假设“所有 Coq 可定义函数都是 L-可计算的”
（一个 Church–Turing 元定理/公理）。这个元定理不能在 Coq 内部对任意
函数变量直接证明；`H10C_SAT_undec` 正是绕过它、直接给出强不可判定性的
种子。

已实际尝试用 coq-library-undecidability 的
`DiophantineConstraints/H10C_undec.v` 替换 `RiceExternal.H10C_SAT_undec`。
该库定理的类型是合成 `undecidable H10C_SAT`：

```text
decidable H10C_SAT -> enumerable (complement SBTM_HALT)
```

它不是任务书要求的：

```text
~ exists f : list h10c -> bool,
    (forall cs, H10C_SAT cs -> f cs = true) /\
    (forall cs, ~ H10C_SAT cs -> f cs = false)
```

两者量词强度不同，不能直接替换。该尝试已回滚，H10C 强假设保留。

因此：

- 构造路线阶段 1/2/3a/3b 是**无 H10C 的构造性/合成结果**，保留为独立成果；
- 任务书原义的强 Rice 定理保留 `H10C_SAT_undec` + 经典选择；
- 若要把强定理改成“只对 L-可计算判定器”的版本，可以完成 TMinL 输出
  语义扩展并转移 L Rice，但那是**较弱**的定理，不能冒充当前强定理。

**最终交付裁决：保留 H10C 版本作为任务书强定理的正式证明。**
构造路线 1/2/3a/3b 作为无公理的独立成果保留；不再用 L Rice 替换强定理，
因为量词强度不同。L/TM 与 L Rice 路线仅作为未来弱化版本的可选方向。

## 逻辑公理审计

`Audit.v` 中：

```coq
Check graph_step_preserves_canonical_valid.
Check graph_step_preserves_valid_of_canonical.
Check path_graph_rewrite_turing_equivalent.
Check graph_step_canonical_function_preserves_path_false.
Check cex_fixed_step.
Check cex_g_fixed_valid.
Check rice_no_total_decider.
Check halting_undecidable.
Check encode_program.
Print Assumptions graph_step_mod_iso_preserves_valid.
Print Assumptions path_graph_rewrite_turing_equivalent.
Print Assumptions graph_computational_completeness.
Print Assumptions graph_halts_iff_tm_halts.
Print Assumptions diverge_never_returns.
Print Assumptions rice_no_total_decider.
Print Assumptions halting_undecidable.
```

T1–T3、示例与发散程序的审计输出为：

```text
Closed under the global context
```

即不依赖 `Classical_Prop`、`ClassicalEpsilon`、`proof_irrelevance` 或任何
自定义公理。T4 的两个定理输出：

```text
Axioms:
ClassicalEpsilon.constructive_indefinite_description
Classical_Prop.classic
RiceExternal.H10C_SAT_undec
```

`halting_undecidable` 还列出
`Description.constructive_definite_description`。这是复用外部 Rice
证明并使用经典选择提升判定器的代价；不能宣称 T4 无公理。

## 文件职责

| 文件 | 内容 |
|---|---|
| `Base.v` | 方向、节点/边标号、输入输出、列表/Z 辅助引理 |
| `RiceExternal.v` | 外部 Rice 定理（Brossard, CC BY 4.0），唯一公理 `H10C_SAT_undec` |
| `SBTMExternal.v` | coq-library-undecidability 的单带二进制机定义（MPL-2.0） |
| `SBTMToTM.v` | SBTM 到本项目 `tm` 的规则表编译与查找正确性（构造路线阶段 1） |
| `SBTMToTMSim.v` | SBTM 单步/多步/停机与 `tm` 的双向模拟（构造路线阶段 1b） |
| `UniversalSBTM.v` | 固定通用 SBTM/`tm`，对库中 `HaltUTM` 的停机等价（阶段 2） |
| `UniversalUndecidable.v` | 固定通用 `tm` 的合成停机不可判定（阶段 2b） |
| `GraphTMCompile.v` | 图程序规则表编译为 `tm`，语义双向等价（阶段 3a） |
| `GraphHaltingSynthetic.v` | 图停机问题的合成不可判定性（阶段 3b） |
| `UniversalProgram.v` | `Program` 模型中的通用图解释器与 `wait_then`（阶段 3c-a） |
| `SBTMToBSMOutput.v` | SBTM 末带到 BSM 栈编码的输出保持 |
| `BSMToMMOutput.v` | BSM 栈向量到 MM 寄存器的输出保持 |
| `MMToMMAOutput.v` | MM 寄存器到 MMA2/FRACTRAN 状态的输出保持 |
| `MMAToLLOutput.v` | MMA 末态到 L 正规形 `enc_regs w` |
| `KrivineMMAExact.v` | Krivine 到 MMA 的精确末计数器模拟 |
| `LToUTMOutput.v` | L 正规形到固定 UTM 末带的输出保持 |
| `ChainToUTM.v` | SBTM 经 … 到 UTM 的全链组合与输出解码定理 |
| `TMToBinaryDecode.v` | `Arbitrary_to_Binary.encode_tape'` 的二进制末带解码 |
| `MMADecode.v` / `UTMDecode.v` | 5 带与 MMA 计数器的解码 |
| `CPSDecode.v` | `cbv_cbn` 左逆与 `lam (cbv_cbn body)` 解码 |
| `RegsDecode.v` | `enc_regs w` 的 `body` 到 `w` 解码 |
| `TapeDecode.v` 与 `UTMTapeDecode.v` | `encode_state`、`stack_enc`、`encode_tape` 逆向与从 UTM 到 SBTM 的末带解码 |
| `TMToUTMDecode.v` | 从二进制 `tm` 经 SBTM、…、UTM 的端到端输出解码到 `y` |
| `GraphProgramOfTMOutput.v` | `graph_program_of_tm` 从任意合法 snapshot 的输出保持 |
| `UniversalGraphProgramOutput.v` | 固定图程序 `universal_graph_program_utm` 的 UTM 输入层输出保持 |
| `FiniteAlphabet.v` | nat/list nat 到有限字母表 bool 的编码、解码与往返 |
| `TM.v` | 图灵机、转移表函数性、单步/多步/停机/计算语义 |
| `Graph.v` | 图结构、查找、编码/解码、图等价、`valid_canonical_graph` |
| `GraphFacts.v` | 编码图查找、磁带坐标、`labels_*`、`decode_encode`、单射 |
| `GraphRewrite.v` | `graph_program`、规则、`graph_step`、局部更新、扩展 |
| `ProgramEncoding.v` | `encode_program` / `decode_program`、往返、单射、有限字母表编码 |
| `Encoding.v` | `compile_tm`、规则查找与图灵机指令查找的对应 |
| `Simulation.v` | 单步/多步模拟、反射、停机对应、`graph_steps` |
| `PathValidity.v` | 结构路径图合法性、一般图同构、规范保持定理与函数级边界 |
| `PathCounterexample.v` | 旧 graph_step 的反例，以及新 graph_step 的修复检查 |
| `GraphStepPreservation.v` | 边查找 graph_step 的结构保持辅助引理（主定理待完成） |
| `TuringEquivalence.v` | “有限标号路径图局部重写与图灵机等价”的精确结论 |
| `GraphCompleteness.v` | 输入/输出语义、`graph_tm_semantics_equiv`、完备性 |
| `GraphRice.v` | 图程序语义嵌入 `Program`、`rice_no_total_decider` |
| `Diverge.v` | 有限发散图程序及不返回证明 |
| `GraphHalting.v` | 图停机与可观察输出等价、`halting_undecidable` |
| `Examples.v` | 具体机器与 `vm_compute` 检查 |
| `CoreHDFGRefinement.v` | 实际 HDFG 数据部分、marking、完整投影、R/GraphSteps 义务 |

## 机器级通用解释器：`UniversalRA.v`

项目现在有一个真正由固定通用算法编译出的项目 `tm`：

```mermaid
flowchart TD
    A["ra_univ（库中的固定通用 µ-递归算法，半判定 H10C）"] --> B["ra_mm_simulator（MM 程序）"]
    B --> C["mm_mma2（2 寄存器 MMA 程序）"]
    C --> D["MMA_HALTING_n_to_HaltTM_n"]
    D --> E["mTM_to_TM（多带转单带）"]
    E --> F["Arbitrary_to_Binary（任意字母表转二进制）"]
    F --> G["SBTM_simulation（二进制 TM 转 SBTM）"]
    G --> H["compile_sbtm（SBTM 转本项目 tm）"]
```

得到：

```coq
universal_tm_ra : tm
universal_graph_program_ra : graph_program
```

并证明、审计为 `Closed under the global context`：

```coq
ra_univ_halt_iff_universal_tm :
  forall k, RA_UNIV_HALT k <-> tm_halts universal_tm_ra (ra_input k)

ra_univ_halt_iff_universal_graph_snapshot :
  forall k, RA_UNIV_HALT k <->
            graph_halts_snapshot universal_graph_program_ra (ra_input k)
```

这部分不是别名：`universal_tm_ra` 是从 `ra_univ` 的 MM/MMA/TM/SBTM 编译链得到的固定机器，
`universal_graph_program_ra` 是它经过 `graph_program_of_tm` 得到的固定图程序。

### 精确输出层的不可能性（`OutputLength.v`）

`graph_step` 不删除任何 `CellNode`：`set_control`/`set_cell`/`move_head` 保持节点，
`extend_right`/`extend_left` 只增加单元。因此最终磁带的单元数不少于初始单元数。

取无规则、`graph_start = 0` 的程序 `p_short`。它在空输入上立即停机并输出 `[0]`：

```coq
graph_computes p_short [] [0].
```

但任何固定通用程序 `u` 的初始输入是 `encode_program p_short = [0;0]`，
初始图有控制节点 1 个和磁带单元 3 个。`u` 的最终输出长度至少为 3，不能是 `[0]`。
因此精确输出通用解释器不存在：

```coq
no_exact_output_universal :
  forall u : graph_program,
    ~ (forall p x y,
         graph_computes p x y ->
         graph_computes u (encode_program p ++ x) y).
```

审计为 `Closed under the global context`。精确输出层在当前 `graph_step` 语义下不可实现；
可选方向只有编码输出、增加删除/压缩规则，或限制 `p` 的输出长度不小于其编码长度。

### 编码输出层（`EncodedOutput.v`）

Program 层的固定通用解释器已经给出编码输出定理：

```coq
univ_program_encoded_output :
  forall p x y,
    graph_computes p x y
    <->
    exists fuel,
      univ_program (encode_univ p x) fuel = Some (encode_list y)
```

图级编码输出目标已经固定为：

```coq
graph_encoded_universal_statement (u : graph_program) :=
  forall p x y,
    graph_computes p x y
    <->
    exists pad,
      graph_computes u (encode_program p ++ x) (y ++ pad)
```

这个 `u` 仍是待构造的图级通用解释器；`Program` 层的 `univ_program` 不能直接当作
`graph_program` 使用。当前没有用 `Axiom` 或 `Admitted` 冒充这一步。

剩余的最后一公里是把任意图程序 `p` 与输入 `x` 编码成 H10C 下标 `k`（并解码输出 `y`）。
`UniversalInterpreter.v` 已经给出 `encode_program p ++ x` 的解码接口与通用解释器规格；
`UniversalRA.v` 给出了固定机器侧的完整编译链。把这两者接起来需要：

1. 项目 `tm` -> 外部 `HaltTM 1` 的有限字母表翻译：**已完成输出保持版本**，
   `tm_computes_iff_HaltsTM_output`（`TMToExternal.v`）把外部最终磁带投影回
   `tape_output`，因此这一步不再丢失 `y`；
2. 外部 `HaltTM 1 -> H10C_SAT` 归约链的实例化；
3. H10C 见证 -> 图程序输出 `y` 的解码。

这三步是剩余工作；没有用 `Axiom`、`Admitted` 或 `Program` 别名冒充完成。


### 输出保持链与字面解码

输出层不复用“只保停机”的归约，而是把末态编码一路传下去：

```mermaid
flowchart TD
    A["SBTM 末带 t'"] --> B["BSM 栈向量 encode_tape t'"]
    B --> C["MM 寄存器 bsm_state_enc (encode_tape t')"]
    C --> D["MMA2 寄存器 [encode_state (j', 0##w'); 0]"]
    D --> E["L 正规形 enc_regs w"]
    E --> F["固定 UTM 末带 utm_final_spec"]
```

对应定理为 `sbtm_to_bsm_output`、`bsm_to_mm_output`、`mm_to_mma2_output`、
`mma_to_L_output`、`L_to_UTM_output`，组合为：

```coq
SBTM_to_UTM_output : ... exists w' j' p t_final ctx' t'0 body,
  bsm_state_equiv (encode_tape t') w' /\
  enc_regs [| encode_state (j', 0##w'); 0 |] = lam body /\
  TM.eval UTM ... p [| t_final |] /\
  flatten (closure ctx' (lam t'0)) = lam (cbv_cbn body) /\
  utm_final_spec t_final [|0;0;0;enc_cs ctx';enc_term t'0|]
```

`SBTM_to_UTM_output` 及其闭审计的组合定理为 `Closed under the global context`。
字面解码分三层：

1. `TMToBinaryDecode.v`、`MMADecode.v`、`UTMDecode.v` 把 UTM 二进制末带解回
   MMA 计数器，`utm_final_spec_decode_counters` 给出
   `decode_utm_counters t_final = Some (to_list w)`。
2. `CPSDecode.v` 给出 `cbv_cbn` 的左逆 `cps_decode`，把
   `lam (cbv_cbn body)` 解回 `body`；`RegsDecode.v` 再把 `body` 解回
   `enc_regs w` 的寄存器向量。对应
   `SBTM_to_UTM_output_decodes`，仍为 `Closed under the global context`。
3. `TapeDecode.v` 与 `UTMTapeDecode.v` 逆向 `encode_state`、`stack_enc`、
   `encode_tape`，把寄存器解回 SBTM 末带。对应
   `SBTM_to_UTM_output_decodes_tape`；这一步用标准经典选择
   （`constructive_indefinite_description` 与 `classic`）从存在性中取逆，
   不是自定义公理，也不影响上面闭审计的定理。

4. `TMToUTMDecode.v` 把二进制 `tm` 编译成 SBTM，套用整条链，最后
   `decode_utm_nats ... = Some y`。对应 `binary_tm_to_UTM_output_decodes`；
   它同样依赖标准经典选择。

第 3、4 层解码不改变“固定图程序 `u` 尚未构造”的事实：它们解的是输出层的编码，
不是把 `Program` 解释器编译成 `graph_program`。`binary_tm_to_UTM_output_decodes`
的输入编码 `utm_input_for_tm` 是 SBTM 链的输入，不是 `binary_universal_statement`
要求的 `encode_binary_input p x`。

固定图程序方向已经有了第一个真实对象：

```coq
universal_graph_program_utm := graph_program_of_tm universal_tm

universal_graph_program_utm_output :
  TM.eval UTM ... t q t' ->
  exists k q' t'',
    steps universal_sbtm k ... = Some (q', t'') /\
    steps universal_sbtm (S k) ... = None /\
    graph_computes_snapshot universal_graph_program_utm
      (snapshot_of_sbtm universal_start (encode_tape (Vector.hd t)))
      (sbtm_tape_output t'')
```

`graph_computes_snapshot_graph_program_of_tm` 和
`universal_graph_program_utm_output` 都是 `Closed under the global context`。
它仍是“UTM 输入 snapshot 到输出”的固定图程序，不是
从 `encode_binary_input p x` 到 `encode_binary_output y ++ pad` 的 `u`；
缺口正是把 `(p, x)` 编码到该 snapshot、并把 `sbtm_tape_output` 编码成
`encode_binary_output y` 的固定图程序层。

### 外部 `HaltTM 1` 的通用性

`HaltTMToH10C.v` 组合库中已有的无公理归约：

```text
HaltTM 1 ⪯ Halt_FRACTRAN ⪯ DIO_LOGIC_SAT ⪯ DIO_ELEM_SAT ⪯ H10C_SAT
```

`UniversalRA.v` 进一步得到：

```coq
universal_tm_ra_halts_iff_HaltTM_1 :
  forall x : HaltTM_package 1,
    HaltTM 1 x <->
    tm_halts universal_tm_ra (ra_input (ra_h10c_index x))
```

即固定项目 `tm` 对任意外部单带 TM 输入通用。该定理的**编码函数**通过
`ClassicalEpsilon.constructive_indefinite_description` 从归约存在性中提取，
因此审计会显示这一个经典选择公理；固定机器 `universal_tm_ra` 本身和
`ra_univ_halt_iff_universal_tm` 仍是无额外公理的。

剩余桥仍然是：固定图程序 `u` 的构造（从 `Program` 或 `tm` 到 `graph_program` 的编译器），
以及从 H10C 见证到原输出 `y` 的解码。输出保持链和字面解码已经完成，但它们解的是
SBTM 到 UTM 这一层的编码，不等同于构造 `binary_universal_statement` 所需的固定 `u`。

### 图级解释器构造：方案 2 段移动器与段循环

构图级通用解释器时，右带的段写成 `4 1^n 0`（`4` 是段左边界，
`1^n` 是 unary 数，`0` 是段终止）。`UniversalInterpreterMover.v` 给出
双标记段移动器 `segment_mover_program`：标记 `3` 记录已搬走的 1，
标记 `4` 区分段边界和旧段内容。

已经导出并审计的关键接口：

```coq
mover_one_steps_zero / mover_one_steps_succ   (* 段长 1 / >= 2 的完整搬移 *)
mover_all_steps                                (* 任意段长，base 增量 2n+6 *)
mover_skip_left_bare                           (* 4 后没有额外 0 的左跳 *)
mover_segment_one_bare / mover_segment_succ_bare
```

`UniversalInterpreterSegment.v` 在规则表末尾追加循环规则
`(5,4) -> (0,4,R)`，得到 `segment_cycle_program`。状态 5 读到下一段的
分界标记 `4` 时回到状态 0 继续搬段；读到其他符号仍然没有规则，因此在
段列表处理完时自然停机。对应定理：

```coq
cycle_next_steps        (* 一段接一段，段长 0/1/>=2 三分支 *)
cycle_tail_segments     (* 从状态 5、头在 4 上处理整条非空段列表 *)
cycle_all_segments      (* 从状态 6 处理整条段列表 *)
cycle_all_segments_initial  (* 从 graph_initial 出发 *)
cycle_segments_halts    (* 段列表处理完后停机 *)
```

这些定理不依赖额外公理。规则表读取（程序区/规则查找）与 UTM 模拟还没有
接入，因此它们不是 `binary_universal_statement` 的完整实例化。
`UniversalInterpreterRound.v` 把方案 1 的 cycle 控制流（区域标记 `2`、
计数器、回程状态 6-9）与平移后的段移动器（状态 20-25）合并成
`unary_cycle_segment_program`。已完成的接口：

```coq
round_segment_steps   (* 一轮：计数器递减 + 搬一个段，终点状态 25 *)
round_skip_left6      (* 回程：状态 6 跳过段映射，读第二个 2 *)
round_skip_left7      (* 回程：状态 7 跳过计数器区域，读第一个 2 *)
```

“0 累积”已经在引理层修复：规则表本身允许递减跳过任意多个 0，缺的是
按 0 的个数参数化的引理。现在已导出

```coq
round_skip_zeros_state1   (* 状态 1 右跳任意多个 0 *)
round_skip_zeros_left2    (* 状态 2 左跳任意多个 0 *)
round_skip_zeros_state3   (* 状态 3 右跳任意多个 0 *)
round_count_steps_zeros   (* 读 1^m 0^j 2，跳过 0^j 后进入递减 *)
round_dec_steps_zeros     (* 递减 1^m 并跳过 0^(j+1) 回到段 *)
```

因此每轮递减后 0 的个数增加 1 不再阻塞计数器读取。

回程一侧已经补了列表计算引理：

```coq
in_repeat_zero / in_repeat_one   (* repeat 的 In 消去 *)
repeat_succ_app                  (* repeat a (S n) = repeat a n ++ [a] *)
rev_xs1 / rev_xs7                (* 回程左带映射的 rev 计算 *)
```

回程定理已经完成：

```coq
round_return_zero_4   (* L 首为 0，rest 首为 4：25 -> 6 -> 7 -> 8 -> 9 -> 1 *)
round_return_two_2    (* L 首为 2 的版本 *)
length_xs1 / length_xs7
```

多轮布局问题已经修复：回程把已处理段的映射边界写成标记 `5`
（`round_skip_segment_map`），规则表新增 `(20,5)->(30,5,R)` 与状态 30 的
跳过规则。递减读完第二个 `2` 后若遇到 `5`，状态 30 会跳过整个旧映射
`5 0^n 1` 到达下一段。对应定理：

```coq
round_skip_old_map30   (* 状态 30 跳过 0^n 1 到下一段的 4 *)
round_skip_old_map     (* 状态 20 读 5，交给状态 30 *)
two_rounds_progress    (* 两轮验证：第二轮越过旧映射到达下一段 *)
```

`two_rounds_progress` 从 `graph_initial` 形状的输入出发，经过第一轮搬段、
回程、第二轮计数与递减，在第二轮的旧映射处用状态 30 跳过，最终停在下一
段的边界上。没有用公理或 `Admitted` 掩盖。

在此之上，k 轮归纳已经完成。`round_start ps remaining L0 b` 是处理完
`ps` 之后、还剩 `remaining` 时的统一形态：计数器 `1^|remaining|`、旧记录
`round_records ps`、剩余段 `round_segments remaining`。核心接口：

```coq
round_records / round_segments / round_start
round_step_nil          (* 第一轮：无旧记录，搬 n 并留下记录 5 0^n 0 *)
round_step_cons         (* 后续轮：跳过旧记录，搬 n 并追加记录 *)
round_step              (* 两种情况合并 *)
round_process           (* 对 remaining 归纳：处理任意多轮 *)
round_finish_halts      (* 计数器归零后读 2、左跳到第一个 2、状态 10 停机 *)
round_segments_halts    (* 主定理：从 graph_initial 的 2 0 1^k 0 2 段表出发停机 *)
```

`round_process` 的每一轮净位移为 0，因此归纳过程中 base 始终不变；
`round_finish_halts` 给出停机见证（状态 10 没有规则）。这些定理同样不依赖
额外公理，`Audit.v` 中有对应的 `Check` 和 `Print Assumptions`。


### `binary_compiler_obligation` 原定义不可满足

`BinaryCompiler.v` 早期的 `binary_program_reflects` 是：

```coq
forall input output pad,
  graph_computes u input (output ++ pad) ->
  exists fuel, binary_univ_program input fuel = Some output
```

这个定义允许把 `u` 的任意停机输出拆成 `output ++ pad`。取 `output = []`、
`pad = u` 的停机输出，就要求 `binary_univ_program` 返回 `Some []`；但
`binary_univ_program` 的成功输出总是非空的 `encode_binary_output`。
`binary_program_reflects_old_unsatisfiable` 证明了不存在同时满足
`binary_program_implements` 和旧 `reflects` 的 `u`。

`binary_compiler_obligation_unsatisfiable` 证明了不存在这样的 `u`：

```coq
Theorem binary_compiler_obligation_unsatisfiable :
  ~ binary_compiler_obligation.
```

`binary_universal_of_implementation` 仍然成立，但它的两个前提不能同时满足。
这不是“还缺一个解释器”的工程缺口，而是原接口定义本身的问题：`reflects`
对任意前缀拆分提出要求，任何固定图程序都无法满足。
