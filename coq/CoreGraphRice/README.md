# CoreGraphRice

## 当前可信范围：G2 路线三

- `TMDecider.v` 只把能执行到停机且返回正确答案的有限图灵机当作判定器。`tm_self_halting_undecidable` 证明自输入停机对角结果；`tm_halting_undecidable` 对包含显式自输入查询的停机接口给出结论。两条都由 `audit.sh` 单独要求无公理。
- 全局公理 `RiceExternal.H10C_SAT_undec` 和依赖它的旧图 Rice/图停机结论已撤下。原前提仅作为命题 `StrongH10C` 留存，供条件归约和独立反驳使用。`graph_halting_synthetic_undec` 仍是已证明的合成结果，不等同于路线三。
- `GraphDecider.v` 对有限原生规则表建立对角证明：接收时永不停止，拒绝时停止。普通查询域是 `(graph_program, Input)`；可逆编码对自输入使用紧凑分支。定理针对这个明确的编码；后续 `NativeSelfQueryLink.v` 把对角化所需的自输入分支原生转换为标准两帧查询的 1/2 传输编码。
- `OutputLength.v` 证明空输入的一单元输出可由初始规则判定。`RawGraphRiceBoundary.v` 给出非平凡外延性质，并在带初始规则桶索引的可逆编码上构造两步有限图机判定器。因此，不能对**所有可逆编码**和原始磁带观察套用一般 Rice。尚未证明标准编码与该索引编码之间有原生图机转换。
- `FixedGraphHalting.v` 把任意原生图程序的普通输入停机问题归约到同一个固定图程序的普通输入停机问题，不再要求外部传入非规范 snapshot。结论是库的合成归约；没有把 `Prop` 中的归约见证当作已编译图机。
- `FixedGraphHostEncoding.v` 给出显式数据层输入编码，把既有 `encode_binary_input` 的查询在宿主侧转换为该固定图的输入，并证明停机等价。各阶段用具体编译函数和带证明的数据包，而非从存在命题取值；没有实现图机内部的预处理或结果帧。 Rocq 9.2 的证明与公理审计已通过；当前提取器无法从部分外部依赖生成完整 OCaml/Haskell 产物，不把宿主侧证明算作已运行的独立工具。
- `BinaryCompiler.v` 增加按长度帧解码的规格，反射覆盖每个有效查询上的实际停机（包括格式错误的末带），而不是任意前缀。已有 UTM 图程序在 `utm_input_code` 上有精确双向输出桥；接通 `encode_binary_input` 的机器级预处理和输出帧仍未构造。
- `StrictBinaryInput.v` 和 `StrictBinaryOutput.v` 精确刻画原二进制帧的消费范围：输入查询前缀自由、保留被消费帧之后的剩余数据；输出拒绝帧内非二进制符号，允许帧后任意磁带填充。严格输出观察等价于原有正确的“编码前缀 + 任意尾部”关系。
- `NativeBinaryIO.v` 实现两个真正的有限图规则表：固定改码机在带显式终止符的输入上把 0/1 改为 1/2，按输出零标记准确恢复查询；结果写入器按已知返回值生成规则，把它写为合法输出帧。改码机不接收未定界的旧格式，写入器不计算未知结果。
- `NativeLengthParser.v` 用同一张固定图规则表处理**原查询格式**的两个计数帧，不附加终止符。图机在磁带上逐项扣减长度计数，把已消费符号改为内部标记，停在精确的下一段边界；参考观察函数可无损还原程序、输入及二进制尾部。原生模型把隐式空白当 0，因此这不是针对物理截断的输入完整性检查。剩余工作是固定解释器本身的输入、执行和结果交接。
- `NativeResultFraming.v` 用一张与值无关的固定图规则表组帧：生产者只写入未计数的一元值串和内部结束符 2；规则表在磁带上统计项数并组装原格式结果。结束符只用于内部交接，不是对公开查询/结果格式的修改。
- `NativeResultLink.v` 证明可以对任意符合交接约定的生产者追加组帧规则，保留准确输出和发散。定理 `fixed_runtime_producer_to_binary_universal` 将验收归约为一个固定生产者：读原始查询、模拟原生规则表，并在成功停机时提供相同值的未计数流。既有固定 UTM 读的是 `utm_input_code`、写的是 SBTM 末带，不能直接作为该生产者；原生实现见 NativePublicOutputProof.v。
- `NativeUnaryCompare.v` 用一张固定图规则表比较运行时提供的两个相邻一元值。两个退出状态分别表示相等与不等；证明了总能停机、唯一正确退出、恢复两个操作数并保留周围磁带。
- `TaggedRuleDispatch.v` 对解析器实际产生的带标记规则表给出可执行参考扫描，并证明其结果与 `find_rule` 完全一致：重复键取第一条，无匹配返回空。这个扫描是 Rocq 参考代码，不是图机规则。原查询仍须经原生整理才能交给下一阶段。
- `NativeRuleScan.v` 实现了固定原生图表扫描：在内部逐行排布的双键上运行两次实际比较，选择第一条匹配，并停在完整的下一状态、写入值、移动方向字段处；全表无匹配走另一出口。布局中每行同时存放原始规则键和当前查询键的副本，不含预先计算的匹配位。逐行排布与内部配置更新由后续模块接上，原始解析器到首轮的初始化尚待实现。
- `NativeTaggedCopy.v` 把固定原生解析器接到固定复制器：直接读无外加后缀的原始查询，保留两段已标记数据，把第一段（完整编码规则表）原样复制到第二段之后的工作区。复制没有宿主预处理，也不破坏现有工作区内容。工作区目前仍是原标记格式，尚未转换成逐行比较布局或接到配置更新循环。
- `NativeRowArrange.v` 把同一段中原来的七个标记字段（动态查询键、候选规则键、动作）原生排成一行；每个字段都由固定规则重新读取和复制，输入不含匹配标志。随后同一张链接规则表直接运行查表器，在匹配时返回三个原动作字段，不匹配时返回空。本模块只验证一行；任意长规则表由 NativeRuleLoop.v 顺序遍历。
- `NativeRuleFeed.v` 从内部查表帧（当前两键＋原连续五字段规则表）精确定位第一行，在物理带右边复制两键和该行，恢复暂用分隔符，保留后续全部规则。固定链接规则表直接进入单行排布与比较，空表有独立出口。单独调用这个模块在首行不匹配时直接返回无匹配；也还没有把原解析输出与真实配置接进这一内部帧。
- `NativeRuleLoop.v` 在首行未命中时回到同一套固定规则，从工作区里的原始连续五字段规则表取下一行，不改变查询键或规则次序。证明对任意有限表都停机，动作与 `find_rule` 完全一致（首匹配胜出，整表无匹配才返回空）。此模块的输入是内部查表帧；公开二进制初始化见 NativePublicBoot.v。
- `NativeSnapshotAction.v` 在固定图规则中执行已经放入内部帧的动作：采用下一状态、写入替换值、向左或向右移动；越过分配边界时只增加一格空白。去掉内部填充后，解码得到与 `rule_result` 完全相同的状态、左右磁带和带头，显式空白不会丢失。坐标增减作为规范对应另证，不藏在输出编码中。查表结果到写回帧、写回结果到下一次读键的原生衔接见下文。
- `NativeSnapshotKey.v` 从规范化配置读取当前状态和带头值。固定图机沿带定位标记的带头，在工作区写出两项键；证明不会把相邻值或新写动作当作当前值。此独立读键模块可改写输入工作带的分隔符，尚未拼接规则表。
- `NativeSnapshotCompact.v` / `NativeSnapshotCycle.v`：同一张固定图规则表从已布置的动作输入执行写回、用右边界定位填充后的配置、只去除物理填充 0/14 并保留逻辑空白，接着读出下一步的状态和带头值。两阶段之间没有宿主解码或重新编码。该模块的原出口只承诺下一查询键正确。
- `NativeSnapshotRetain.v` / `NativeSnapshotResume.v` 在同一套原生执行中恢复读键时临时使用的配置分隔符，实际磁带同时保有完整规范配置和下一查询键。对空左带和非空左带均精确恢复其分隔符。该程序保留可用配置，不单独负责查表。
- `NativeLookupBridge.v` / `NativeStagedLookup.v` 将已布置的动作接到实际的下一次整表查找：配置更新后由图机读键、保留配置，复制已有的原始五字段规则表，再按原顺序找首匹配。输入仍须有已布置动作和磁带上的原规则表；内部循环见 NativeRoundClosure.v；公开入口和原生输出见下文。
- `NativeLookupReturn.v` 证明查表反复未命中时不会写坏原规则表或当前配置；命中后图机原生整理真实动作的状态、写入值和方向标记，并返回受保护的配置边界。无匹配走独立标记。后续原生多轮回接和公开输出见下方。
- `NativeMacroRefinement.v` 证明通用的循环验收规则：只要每轮模拟源程序的一次转移，且至少执行一个原生步骤，并且停机出口正确，确定性即可推出反向停机对应与无假停机。这是通用定理，对当前固定图机的实例化见 NativeRoundMacro.v。
- `NativeRoundAssembler.v` 实现实际的原生回接：用六个磁带窗口拼出下一轮写回帧，将旧工作区改成填充，跳回同一张固定规则表的写回状态。提取回归覆盖精确写回帧、连续多轮、表耗尽与已知重复程序。这里验证内部回接；公开输入和从私有耗尽点组帧见下文。
- `NativeRoundBand.v`、`NativeRoundReentry.v` 和 `NativeRoundTerminal.v` 分别验证任意旧填充下的整表回程、拼接完成后的原生回跳，以及无匹配时保留最终配置。完整拼装和无假停机定理见下方，适用范围是内部已初始化的解释器。
- `NativeRoundProbe.v` / `NativeRoundProbeLink.v` 证明真实查表命中的六段定位，不依赖宿主传入字段边界；将空左带、有左带和方向标记分别证明，并连通同一固定图机的首段复制及无匹配出口。`NativeRoundDriver.v` 提供通用的查找边界、复制、写固定分隔符、返回布局起点定理，`NativeRoundFirst.v` 用真实规则表证明首段旧状态字段。后五段的驱动和字段顺序由完整回跳定理联接。
- [NativeRoundFast.v](NativeRoundFast.v) 用二进制键加速有限规则表审计，并证明查询与原有首匹配语义完全等价。[NativeRoundPlans.v](NativeRoundPlans.v) 逐条验证后五段的寻址、字面量写入和返回控制跳转；实际字段顺序由 NativeRoundFields.v 组合证明。[NativeRoundCleanup.v](NativeRoundCleanup.v) 从最后一段的真实出口证明：回到原规则表边界、只清理旧工作区、将暂存零改回实零，再用准确的帧跳回原生写回入口。该证明以最后一段已经产出正确帧为条件。
- [NativeRoundSkip.v](NativeRoundSkip.v) 证明空左带时的真实跳过路径，确认没有把一格已分配的空白当成缺失。[NativeRoundFields.v](NativeRoundFields.v) 组合后五段的实际复制与分隔符，[NativeRoundClosure.v](NativeRoundClosure.v) 将真实查表结果接回写回入口，证明任意配置下一轮正确，或全表无匹配则保留最终配置。
- [NativeRoundMacro.v](NativeRoundMacro.v) / [NativeRoundEquivalence.v](NativeRoundEquivalence.v) 从每轮至少执行一步推出已初始化图机与原图程序停机等价，原程序持续执行时没有假停机。证明适用任意有限规则表和合法配置，不以测试步数为上限。该模块从已经初始化好的内部配置开始。
- [NativePublicBoot.v](NativePublicBoot.v) 把原始 `encode_binary_input` 接入同一台固定图机。它用自身规则解析长度帧、复制原始规则表和初始配置，再执行首轮查表；宿主不分帧、不预选规则。[NativeBootLink.v](NativeBootLink.v) 证明对任意有限规则表与输入，公开字节进入首轮不变量，且固定图机停机当且仅当原程序停机。此版本的停止位置是私有耗尽点。
- [NativeOutputTransport.v](NativeOutputTransport.v) / [NativePublicOutput.v](NativePublicOutput.v) 从真实耗尽磁带复制已分配的左带、当前格和右带，保留零值，并把结果写到磁带左端以供严格长度组帧。宿主不提取或重排结果。
- [NativePublicOutputProof.v](NativePublicOutputProof.v) 将公开入口、native 执行和实际输出接到同一张固定规则表，证明 `native_public_binary_universal`：原程序产生结果当且仅当公开解释器实际停机并产生可严格解码的对应结果，发散不变。这不等价于一般图 Rice 定理或 Core 编译器整体语义精化。
- `CoreHDFGRefinement.v` 验证结构投影的充要条件；`CoreCCRCase.v` 验证 CASE 重定位的参考模型；`CoreCCRTrace.v` 证明 CASE/LABEL 片段的单步、任意有限观察轨迹和发散都保持。真实的 `.cir` / `.ccr` 产物用于回归对照。整个编译器的端到端语义精化仍未完成。

Core 图计算表达完备性与 Rice 不可判定性的 Rocq/Coq 形式化。

本目录是独立 Coq 工程。T1–T3、示例与阶段 1（SBTM → `tm`）只依赖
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
是否在允许清单内，并单独检查路线三新增的定理没有额外公理。
GitHub workflow 已定义；是否通过以对应提交的 Actions 结果为准。

可选运行时冒烟测试：在构建后运行 `./native-io-smoke.sh`（与构建相同的
`EXTERNAL`，PATH 中需有 `ocamlc`）。它提取有限规则表和快照执行器，
对小整数的原格式解析、显式定界、负例、填充、动态组帧和原生衔接做运行验证，不是完整固定 UTM
适配器的提取测试。

## 当前状态（T1–T5）

| 层次 | 状态 |
|---|---|
| T1 图灵机到图程序编码 | 完成，无公理 |
| T2 单步/多步双向模拟、停机对应 | 完成（规范编码图），无公理 |
| T3 图计算表达完备性 | 完成，无公理 |
| T4 图程序 Rice 定理 | **原始完整磁带版被反例否定**：标准二进制编码下也存在原生有限图机可判定的非平凡外延性质；**严格二进制结果帧版完成**：标准程序编码上不存在判定非平凡外延性质的有限图机（仅额外使用排中律） |
| T4 图停机不可判定 | **完成**：有限原生图机、明确可逆查询编码，无额外公理 |
| T4 程序编码 `encode_program` | 完成，无公理 |
| T4 通用图解释器 / `wait_then` 构造路线 | **解释器与严格帧 `wait_then` 完成**：任意二进制运行输入下保持严格观察；固定运行时触发门、机器内程序码生成、有限判定器接线及对角化输入转换均已证明 |
| 构造路线阶段 1：SBTM → `tm` 编译与停机等价 | **完成**：规则表编译、单步模拟、多步/停机双向等价，无公理 |
| 构造路线阶段 2：固定通用 SBTM/`tm` | **完成**：`universal_sbtm`、`universal_start`、`universal_tm`，对库中 `HaltUTM` 停机等价，无公理 |
| 构造路线阶段 2b：固定通用 `tm` 的合成停机不可判定 | **完成**：`universal_tm_halt_synthetic_undec`，无公理 |
| 构造路线阶段 3a：图程序 → `tm` 编译 | **完成**：`graph_computes_iff_tm_computes`，无公理 |
| 构造路线阶段 3b：图停机合成不可判定 | **完成**：`graph_halting_synthetic_undec`，无公理 |
| 构造路线阶段 3c-a：`Program` 模型中的通用解释器与 `wait_then` | **完成**：`univ_program_correct`、`wait_then_program_correct`，无公理 |
| 构造路线阶段 3c-a2：`graph_program` 类型 `wait_then` | **完成**：`wait_then_graph_correct`，经典语义组合器（依赖 `classic`/`constructive_definite_description`） |
| 构造路线阶段 3c-b1：`tm → SBTM` 二进制编译 | **完成**：编译、单步正向/反向、多步对应、停机双向等价；无公理 |
| 构造路线输出层：SBTM → BSM → MM → MMA2 → L → UTM 输出保持 | **完成**：`SBTM_to_UTM_output`、`BSM_to_UTM_output`、`MM_to_UTM_output`、`MMA_to_UTM_output`，闭审计 |
| 输出层字面解码 | **完成**：二进制末带→计数器、`cbv_cbn` 左逆、`enc_regs` 寄存器、SBTM 末带；磁带级解码依赖标准经典选择 |
| 输出层端到端：二进制 `tm` → SBTM → … → UTM → `y` | **完成**：`binary_tm_to_UTM_output_decodes`，输出解码依赖标准经典选择 |
| 固定图程序（UTM 输入层） | **完成**：`universal_graph_program_prefix_output` 用一步前缀把 `graph_initial` 接到 UTM 输入 snapshot，输出 `sbtm_tape_output`；尚未接到 `encode_binary_input` |
| 图级解释器构造（方案 2）：段移动器与段循环 | **进行中**：`mover_all_steps`、`cycle_all_segments_initial`、`cycle_segments_halts` 完成；规则表读取与 UTM 模拟尚未接入 |
| 构造路线阶段 3c-b：固定 `universal_graph_interpreter`、去 H10C 强 Rice | **原义务不可满足**：`binary_compiler_obligation_unsatisfiable` 证明不存在同时满足 `implements` 和原始 `reflects` 的固定图程序；`binary_universal_of_implementation` 仍成立但前提为空 |
| 固定原生图解释器：公开二进制输入与输出 | **完成**：`native_public_binary_universal` 和 `public_graph_halting_equivalence`，同一台有限规则图机，无宿主预处理或结果提取 |
| T2 强化：任意结构路径图的 `graph_step_preserves_valid` | **完成**：任意编号的结构路径图上保持合法性，无公理 |
| T5 Core HDFG 精化 | **接口完成，义务未完成**；缺实际编译器 step 语义 |

“完成”指对应 Coq 定理已编译通过；“未完成”不是用 `Admitted` 或
`Hypothesis` 伪造的，而是明确留作后续义务。旧强 H10C 路线不属于当前可信证明链。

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
  越界时用 `fresh_right` / `fresh_left` 选择未占用的节点编号。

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

证明使用 `fresh_right` / `fresh_left` 的新鲜性、`find_next` / `find_prev`
沿 `NextEdge` 查找的性质，以及 `move_head` / `extend_right` /
`extend_left` 的分支保持引理。审计为 `Closed under the global context`。
规范图版本 `graph_step_preserves_valid_of_canonical` 仍然保留。

### 输入约定

`tm_initial` / `graph_initial` 把输入串放在当前单元的右侧，当前单元初始为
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
只需替换 `encode_nat` / `decode_nat_rest`，往返接口不变。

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

## T4：原生图停机与一般 Rice 的边界

`GraphHalting.v` 证明规范初始图上停机等价于存在可观察输出；
`GraphDecider.v` 的停机定理只量化有限规则表，不量化任意 Rocq 函数。
`GraphRice.v` 中的 fuel 语义嵌入仅描述图程序的行为，不是可计算性公理。
旧的 Rice 条件结果及其历史前提留在 `RiceExternal.v`；`StrongH10C`
只是命题，不是全局公理，独立反驳见 `coq/analysis`。

在规范程序编码 `fun p => encode_binary_input p []` 上，[StandardRawGraphRiceBoundary.v](StandardRawGraphRiceBoundary.v)
构造了原生有限判定器。它走公开解析和真实首轮查表，在执行源程序第一步之前判定“空输入下最终输出是否恰好一格”：
空输入的磁带起初恰好一格；有匹配规则时，第一步就会扩展磁带，而图步从不删格。因此该性质等价于初始查表失败。
该谓词由完整输入/输出语义决定且非平凡，不依赖目录索引或宿主提供的匹配标记。定理 `standard_raw_graph_rice_counterexample`
只否定完整已分配磁带观察下的无条件 Rice，并不否定严格结果帧观察下的定理。

[NativeClosedSpecialization.v](NativeClosedSpecialization.v) 给出有限指令表的字面输入专门化：从空磁带写入原输入并进入原程序，
证明停机双向一致。[ClosedObservationRice.v](ClosedObservationRice.v) 给出空输入停机观察下的有限图判定器版合成 Rice 结果，
以及一般解码观察的桥接定理 `framed_rice_from_native_wait_gate`。
[NativePublicWait.v](NativePublicWait.v) 已用实际有限图机 `public_wait` 满足其前提。对
任意二进制运行输入（线上符号 1/2），`public_wait_strict_gate` 证明：组合图机有
严格解码结果，当且仅当触发程序停机且目标程序有同一严格结果。输出从物理磁带
真实左端开始，不读取宿主提供的头部位置；非比特封条保证工作区不会补全截断帧。
此构造及观察等价无额外公理。

`native_strict_binary_rice` 使用库的合成定义：有限判定器会推出 `SBTM_HALT` 的
补集可枚举。该结论只额外使用标准排中律。规则表构造已在 Rocq 中给出并验证，
但该归约定理本身不提供整条原生有限图机链。原始整带反例和 T5 编译器精化的范围保持不变。

机器内的固定骨架专门化已接成原生有限图机。对固定骨架 `p`，
[NativeCodeInputCount.v](NativeCodeInputCount.v) 中的 `native_binary_specializer p`
直接读 1/2 编码的位流，不需要给定长度或预生成头字段。它现场数规则、生成两个
长度字段和动态规则，组装末条跳转，从物理磁带左端写出标准 `encode_binary_input`
程序码，再写非比特封条。严格查询解析器证明解回
`literal_prefix_program p (1 :: witness_wire (rev bits))` 和空调用输入。
反转来自前缀程序从右向左写入。

[NativeSealedDecider.v](NativeSealedDecider.v) 将生成器直接接入任意有限判定器：
原生加载器以封条 2 为界，逻辑输入只含生成的程序码，0 仍是合法数据。
`specialization_runner_exact_execution` 双向保存停机、结束状态和逻辑磁带结果；
`specialization_preserves_graph_decidability` 同时保存接受标签。生成工作区不属于
判定器输入，即使判定器跨越原输入的任一边界，看到的也是逻辑空白。

[NativeRuntimeTrigger.v](NativeRuntimeTrigger.v) 在磁带上直接读取运行时触发码，
隔离模拟触发程序，仅在它停机后逐格释放原输入。[NativeRuntimeWait.v](NativeRuntimeWait.v)
将交接接入目标，并证明同一个公开解释器能作为固定触发器接受标准二进制查询。
`literal_specialized_runtime_public_wait_exact` 已覆盖生成器实际产生的专门化程序，
但观察的是内部精确窗口，不是公开的物理结果帧。

[NativeRuntimeEnvelope.v](NativeRuntimeEnvelope.v) 在外层装载时把第一个内部 0
保留为分隔符，下一处 0 才结束运行时输入。[NativeRuntimePublication.v](NativeRuntimePublication.v)
把目标结果从物理左端发布并写入封条。`specialized_runtime_query_gate_strict` 证明
标准查询的原程序停机时，这台专门化图机有且仅有目标的严格公开观察；
不停止时没有这种观察。

`native_runtime_rice_transfers_nontrivial_decider` 对任意非平凡外延性质
把有限判定器机械地变成标准两帧查询上的停机判定器。两种极性都已覆盖；
接受标签取补时不改动判定器规则表。该归约只额外使用标准排中律。

[NativeSelfFramePass.v](NativeSelfFramePass.v) 与 [NativeSelfQueryEncoder.v](NativeSelfQueryEncoder.v)
用四次机器内扫描完成这个编码边界：数程序字段、复制程序码、数自输入长度、
编码自输入各单元。它从实际收到的 `graph_self_code p` 出发，不需要宿主提供长度或预先切开的字段。
[NativeSelfQueryLink.v](NativeSelfQueryLink.v) 将结果放进标准查询判定器的逻辑窗口，
保留接受状态且不暴露工作区。因此任何标准查询停机判定器都会成为
`graph_self_code` 上的自输入停机判定器；`standard_trigger_query_native_halting_undecidable`
无额外公理。最终的 `strict_framed_native_graph_rice` 只额外使用标准排中律，
至此严格帧版本的原生归约闭合。这个结论不适用于原始完整磁带观察，也不包含 T5。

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
旧的经典“不存在任意 Coq 判定函数”陈述；该旧结论曾由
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
不是 路线三显式图机的“不存在判定器”陈述。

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
`graph_program` 仍需 Program→TM/graph 编译器，这是 3c-b 的表示级工程。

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
- 在已证明的严格帧观察和有限门构造之上，若要求完全原生的程序码变换，仍须证明图机能读取并生成标准程序码；库的 `HaltMTM_to_HaltL` 与 L 的 Rice 是可选路线，但仍需
  TM→L 的完整语义编译，而不只是停机归约。

如果要在任务书原义的构造路线上补齐，剩余工作是：

- 在阶段 3a 的图↔TM 编译和阶段 2 的固定通用机之上，构造图级通用
  解释器的输入编码/启动包装，并证明 `universal_interpreter_correct`；
- 严格帧门 `public_wait_strict_gate` 已给出实际有限图机及双向正确性；完整磁带版不采用。
- 若所选观察满足所需封闭性，再用机器级 `Diverge` + `wait_then` 证明 Rice。

## 未完成：T5 Core HDFG 精化

`CoreHDFGRefinement.v` 现在区分：

- 实际 HDFG 数据面：`core_node` 保留 opcode、dest/src1..3、`cn_region`、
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
- `core_to_formal_graph_preserves_data` / `_regions` / `_annotations`
  证明投影保留全部原始节点、边和 region。

结构校验 `checked_core_to_formal_graph_iff` 精确判定当前投影是否存在
且形成合法的规范顺序路径。它不证明标记对应实际指令，也不验证 Core
程序的输入输出。

现有 `forward_simulation` / `backward_simulation` 是历史接口：两者
都以前提 `core_step` 驱动，所谓反向并不量化任意目标图步；而
`graph_steps` 允许零步，不能据此推出进展或发散保持。不要通过构造
空的步进关系或仅靠投影相等来提供 `RefinementObligations` 的实例。

可单独使用的编译器子证明：`CoreCCRCase.v` 对应 `ccr_lower.cr`
的 CASE 循环和 `interp_match_target` 的查找顺序。它证明函数内标签
定位、先命中优先、默认分支、表范围和后续追加后的既有范围保持。
`CoreCCRTrace.v` 进一步以 CASE/LABEL 的跳转、陷阱、顺序进入和片段边界作为可观察事件，证明任意有限轨迹相同且发散当且仅当。匹配比较器作为参数，内存和定长整数语义不在此模型中。实际编译器
回归读取降低前的 `.cir` 和降低后的 `.ccr`，逐项核对标签、节点编号和
CASE 负载；这是实现对照，不是 Core 源码执行的机器证明。

### 与实现路径无关的证明规则

[CoreTraceRefinement.v](CoreTraceRefinement.v) 已实现可复用的精化规则。
它只参数化配置、一步执行、公开观测的合成及终态结果，不决定 IR、
内存模型、错误表示、调度顺序，也不把某个现有 lowering 当成最终实现。

- 单向模拟从该侧的实际步出发。匹配可跨多步；如果匹配为零步，必须在两侧
  配置组成的状态对上严格下降，且该关系良基。由此推出有限观测、带结果终态、
  实际无限执行、同一运行的有限前缀后发散和无限非空观测块序列的保持。
- 两个方向分别提供证明才可得双向行为对应；只需要行为包含时可用单向规则。
  不同阶段的行为包含可组合，不要求在此确定任何中间表示。
- 逐步静默发散另有可选规则：只有观测合成不会把非空观测抵消成空，
  才能把空总观测反推为逐步静默。具体谁可见、何种差异可忽略仍由语义实例决定。
- [CoreTraceRefinementExamples.v](CoreTraceRefinementExamples.v) 检查合法消去
  一个初始化空步的双向实例，也证明“只允许零步匹配、不要求进展”会把真实无限
  循环误配到一台无步可走的机器；不存在给这一配对提供的良基模拟证明。

### 尚未完成的实现对应

1. 确定实际实现路径后，定义 Core 源端及各实现端的配置、初始与终态、
   真正可执行的一步关系及观察边界。错误、卡死、调度公平性等不能由抽象
   规则替具体语义决定。
2. 对每一段从实际实现建立初始状态对应、所需方向的逐步模拟、结果对应和
   零步时的良基下降；不能用纯结构相等、一个空步进关系，或把发散保持预先
   当假设，去代替这些证明。
3. 如果最终采用当前 HDFG/CCR 以及磁带片段投影，才需具体对接
   `dataflow.cr`、`ccr_lower.cr` 及生成的标记，证明控制、数据和错误边的语义、
   标记唯一性、上下文及输入输出关系。它们不是已确定的实现路径。

不能把 T1–T3 的抽象图定理当成 Core 实现的证明。

## 逻辑公理审计

运行 `./audit.sh <coqc>`。标为 `BEGIN` / `END` 的关键定理必须逐条
报告 `Closed under the global context`，其他历史构造则按审计脚本
列出的标准经典公理白名单检查。不允许重新引入 H10C 强假设。

## 文件职责

| 文件 | 内容 |
|---|---|
| `Base.v` | 方向、节点/边标号、输入输出、列表/Z 辅助引理 |
| `RiceExternal.v` | 外部 Rice 条件定理（Brossard, CC BY 4.0）；原强前提不再是公理 |
| `SBTMExternal.v` | coq-library-undecidability 的单带二进制机定义（MPL-2.0） |
| `SBTMToTM.v` | SBTM → 本项目 `tm` 的规则表编译与查找正确性（构造路线阶段 1） |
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
| `ChainToUTM.v` | SBTM→…→UTM 全链组合与输出解码定理 |
| `TMToBinaryDecode.v` | `Arbitrary_to_Binary.encode_tape'` 的二进制末带解码 |
| `MMADecode.v` / `UTMDecode.v` | 5 带与 MMA 计数器的解码 |
| `CPSDecode.v` | `cbv_cbn` 左逆与 `lam (cbv_cbn body)` 解码 |
| `RegsDecode.v` | `enc_regs w` 的 `body → w` 解码 |
| `TapeDecode.v` / `UTMTapeDecode.v` | `encode_state`/`stack_enc`/`encode_tape` 逆向与 UTM→SBTM 末带解码 |
| `TMToUTMDecode.v` | 二进制 `tm` → SBTM → … → UTM 的端到端输出解码到 `y` |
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
| `GraphRice.v` | 图程序语义嵌入 `Program` |
| `Diverge.v` | 有限发散图程序及不返回证明 |
| `GraphHalting.v` | 图停机与可观察输出等价 |
| `Examples.v` | 具体机器与 `vm_compute` 检查 |
| `CoreHDFGRefinement.v` | 实际 HDFG 数据面、marking、完整投影、R/GraphSteps 义务 |

## 机器级通用解释器：`UniversalRA.v`

项目现在有一个真正由固定通用算法编译出的项目 `tm`：

```text
ra_univ                （库中的固定通用 µ-递归算法，半判定 H10C）
  -> ra_mm_simulator   （MM 程序）
  -> mm_mma2           （2 寄存器 MMA 程序）
  -> MMA_HALTING_n_to_HaltTM_n
  -> mTM_to_TM         （多带 -> 单带）
  -> Arbitrary_to_Binary（任意字母表 -> 二进制）
  -> SBTM_simulation   （二进制 TM -> SBTM）
  -> compile_sbtm      （SBTM -> 本项目 tm）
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

这是早期的原始自然数磁带规格，不是下面的二进制规格。有限规则表不能直接写出任意自然数值；现在已构造的是二进制规格的固定原生解释器。
`Program` 层的 `univ_program` 不能直接当作 `graph_program` 使用。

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

```text
SBTM 末带 t'
  -> BSM 栈向量 encode_tape t'
  -> MM 寄存器 bsm_state_enc (encode_tape t')
  -> MMA2 寄存器 [encode_state (j', 0##w'); 0]
  -> L 正规形 enc_regs w
  -> 固定 UTM 末带 utm_final_spec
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

1. `TMToBinaryDecode.v` / `MMADecode.v` / `UTMDecode.v` 把 UTM 二进制末带解回
   MMA 计数器，`utm_final_spec_decode_counters` 给出
   `decode_utm_counters t_final = Some (to_list w)`。
2. `CPSDecode.v` 给出 `cbv_cbn` 的左逆 `cps_decode`，把
   `lam (cbv_cbn body)` 解回 `body`；`RegsDecode.v` 再把 `body` 解回
   `enc_regs w` 的寄存器向量。对应
   `SBTM_to_UTM_output_decodes`，仍为 `Closed under the global context`。
3. `TapeDecode.v` / `UTMTapeDecode.v` 逆向 `encode_state`、`stack_enc`、
   `encode_tape`，把寄存器解回 SBTM 末带。对应
   `SBTM_to_UTM_output_decodes_tape`；这一步用标准经典选择
   （`constructive_indefinite_description` / `classic`）从存在性中取逆，
   不是自定义公理，也不影响上面闭审计的定理。

4. `TMToUTMDecode.v` 把二进制 `tm` 编译成 SBTM，套用整条链，最后
   `decode_utm_nats ... = Some y`。对应 `binary_tm_to_UTM_output_decodes`；
   它同样依赖标准经典选择。

第 3、4 层属于历史 UTM 编译链，并不是固定原生图解释器的实现。当前证明的
`native_public_interpreter` 直接在图规则层完成执行和结果组帧。`binary_tm_to_UTM_output_decodes`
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
它仍是“UTM 输入 snapshot → 输出”的固定图程序，不是
`encode_binary_input p x → encode_binary_output y ++ pad` 的 `u`；
缺口正是这条 UTM 路线自己的输入、输出适配；原生解释器不经过该 snapshot。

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

这条 H10C/UTM 路线还缺从通用构造到原输出的专门适配。
已完成的 `native_public_binary_universal` 使用独立的固定原生规则表，不依赖这条桥。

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
