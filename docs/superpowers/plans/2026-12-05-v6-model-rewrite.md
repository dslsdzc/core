# V6 模型重写跟踪（src/compiler）

> 状态：进行中。按函数逐个改写，**全部完成前不编译**；完成后一次性跑全量构建。
> 模型定义见 `src/compiler/model.cr`（唯一权威的数据形态）。

## 改写规则

1. 结果式分支用 `=>`，过程式分支用 `:`。
2. 单表达式函数把表达式写在冒号同一行；跨行结果用 `return`。
3. 越界与缺失用错误模型 `return Err E`，不用 `""`、`-1`、`0` 之类的哨兵值。
4. 字段与函数不用 `a`/`b`/`c` 和缩写；统一 camelCase。
5. 编译器不接触字节与编码；字节只属于 Encoding 轴（`.ccr`、`.cir`、ELF）。
6. 表不再是全局变量：每次编译一个 `CompilerState`，pass 通过 `state: &mut CompilerState` 取用。

## 语义决定

| 决定 | 理由 |
|---|---|
| 字符串不提供 `.len` | 字符串长度只有字节含义，字节不属于语义层；需要长度时用 `strlen` |
| `strlen` 保留字节长度语义 | 它是编码边界上的函数，契约明确按字节计，不冒充字符数 |
| 序列的 `.len` 保留 | 元素个数是序列自身的语义，与编码无关 |
| 编译器内部不用 `.len` | 语言规范未定义该成员；序列一律用遍历，避免依赖未规范化的语法 |
| 行文本按需派生，不建行表 | 行文本只有诊断与 dump 用；存一份等于复制整个源，并引入可能与 `text` 不一致的第二表示 |
| 不引入字符游标／指针 | 现有 `string` 是字节缓冲，指针算术会变回字节语义；§5.9 也把指针限定在低层边界。需要游标时再按 parser 的 token 游标来做 |
| 字符串表示与构建分离 | `string` 保持现有表示；Builder 是独立的构建抽象，不等于动态数组 |
| 构建不要求立即物化 | 允许函数式组合、分块与共享；物化由使用场景决定 |
| 物化由场景决定 | 需要连续内存时才展平，需要输出时可直接流式写入 |
| 字面量不设承载上限 | `int` 是无界数学整数（§5.13），字面量不因 64 位载体判定溢出；"放不放得下"由编码层对具体目标决定 |
| `dex` 是精确小数 | 不是定点数；词法层不做 10^6 缩放与四舍五入，只保留精确的整数位、小数位与指数 |
| 具体化不改变数学语义 | 表示放不下时换表示或保留精确十进制，绝不隐式舍入（§1.4） |
| 整数字面量只有十进制 | §1.4 明确不支持 `0x`／`0b`／`0o`；词法层没有基数表，也没有十六进制数字字母表 |

## source.cr 进度

已完成：

| 旧函数 | 新函数 |
|---|---|
| `sm_add_file` | `sourceAddFile(manager: &mut SourceManager, path, text, library)`；行结构由 `splitLines` 在源层内部派生 |
| `sm_add_virtual` | `sourceAddVirtual(manager, name, text, library)` |
| `sm_file_text` | `sourceFileText(manager, fileId)`，越界 `Err FileIdOutOfRange` |
| `sm_main_text` | `sourceMainText(manager)`，无主文件 `Err NoMainFile` |
| `sm_file_lib` | `sourceFileLibrary(manager, fileId)` |
| `sm_file_path` | `sourceFilePath(manager, fileId)` |
| `sm_line_text` | `sourceLineText(manager, fileId, line)`，越界 `Err LineOutOfRange` |
| `ast_line` | `astLine(state, nodeId)`，读节点自带的 `span.start.line` |
| `ast_col` | `astCol(state, nodeId)`，读节点自带的 `span.start.column` |

已删除（概念消失）：

| 旧函数 | 消失原因 |
|---|---|
| `sm_file_count` | 契约是 `manager.files.len` |
| `sm_file_len` | 字节长度访问器，无外部消费者；字符计数不设公共契约 |
| `sm_file_line_count` | 契约是 `manager.files[id].lines.len` |
| `sm_file_line_base` | 全局扁平行空间不存在，`Position` 自带 `file` |
| `sm_for_line` | 同上，行号不再需要反推文件 |
| `fileid_of_line` | 驻留 fileid 的映射归符号层，由声明点携带 `Position` 完成 |
| `sm_span` | 旧 `{file, lo, hi}` 构造器，被模型的 `Span{start, end}` 取代 |
| `sm_line_start` | 行就是 `lines[line - 1]`，不再有行起始偏移 |
| `sm_line_index` | 编译器不再持有字节偏移，偏移→行号的反推消失 |
| `sm_location_line` | 行列由扫描时产生的 `Position` 直接给出 |
| `sm_location_col` | 同上 |
| `sm_span_file` | 位置自带 `file`，不再从全局字节偏移二分查找文件 |
| `sm_span_line` | 同上，行列由 `Position` 直接给出 |
| `sm_span_col` | 同上 |
| `sm_reset` | 每次编译新建 `CompilerState`，没有需要复位的全局状态 |
| `sm_selftest` | 自测旧接口（`sm_add_file`／`sm_file_len`／`sm_location_*`），接口全部消失；测试面随新 API 整体重写 |
| `grow_sm_files` / `grow_sm_lines` | 序列自带长度，扩容簿记消失 |

## 未迁移调用点（会随状态穿引一并处理）

| 被删/改名函数 | 未迁移调用点（文件 × 次数） |
|---|---|
| `sm_file_count` | diag 1、dump 2 |
| `sm_file_text` | dump 2、ir_gen 4、lexer 1 |
| `sm_main_text` | dump 1、ir_gen 2、module 2、parser 1、pc_source 1 |
| `sm_file_lib` | lib_manager 4、module 1、noncausal 1 |
| `sm_file_path` | diag 2、dump 3、module 1 |
| `sm_for_line` | checker 1、diag 2、dump 3、lib_manager 1 |
| `fileid_of_line` | checker 8、parser 3、diag 1 |
| `sm_file_line_base` | checker 3、diag 2、lexer 1、module 1、parser 1 |
| `sm_line_text` | checker 1、diag 3 |
| `sm_line_start` | checker 2、lexer 1 |
| `sm_location_line` | diag 1 |
| `sm_location_col` | diag 1 |
| `sm_span_file` | ir_gen 1、lib_manager 1、noncausal 1 |
| `sm_span_line` | noncausal 1、pc_source 5、proof_carrying 1 |
| `sm_span_col` | noncausal 1、pc_source 3、proof_carrying 1 |
| `ast_line` | checker 219、ir_gen 18、monomorph 2、parser 1 |
| `ast_col` | checker 212、ir_gen 17、monomorph 2、parser 1 |
| `sm_reset` | dump 1、lib_manager 1、main 3、pc_spec 1、proof_carrying 1、purity_selftest 1 |
| `sm_selftest` | main 1（`selftest-source` 子命令） |

这些点现在**不改**：新签名要求 `SourceManager`（来自 `CompilerState`），而 pass 还没有拿到 state。
在状态穿引完成前逐个改调用点只会制造第二套全局。

## 仍待改写的偏移链

| 函数 | 外部调用点 | 处置 |
|---|---|---|
## 下一步

1. 状态穿引：把 pass 入口改为接收 `state: &mut CompilerState`，从 `main` 一路传下去；
   带 state 之后再逐个结清上面的调用点。
2. 按依赖顺序重写 lexer → parser → checker → ir_gen → dataflow。

## 已知断裂点（编译前必须解决）

| 位置 | 现状 | 解决时机 |
|---|---|---|
| `lexer.cr:226` | 读 `g_sm_files`／`g_sm_file_count`／`ESZ_SM_FILE`／`OFF_SMF_BYTE_BASE`，这些旧布局符号已随源层删除 | 重写 lexer 时 |
| `module.cr:804` | `g_line_count = g_sm_line_count`，旧全局行计数器已删除 | 重写 module 时 |
| `lexer.cr:263` `write_tok_span` | 仍把 token 位置写成全局字节偏移 | 重写 lexer 时改用 `Span` |
| `lexer.cr:766` | 仍调用已迁出的 `lookup_keyword`；旧 token 表存的是 int kind，新 `TokenKind` 要等 token 存储迁移后才可消费 | 重写 lexer 扫描核心时 |
| `lexer.cr:878` | 仍调用 `v6_escape_char`，新接口是 `escapeText(escaped: string)` | 重写 lexer 扫描核心时 |
| `lexer.cr:892`、`lexer.cr:900` | 仍读写 `g_v6_hole_closed`；`scanHole` 改为返回 `int?`，全局截止标志已删除 | 重写 lexer 扫描核心时 |
| `lexer.cr:894` | 仍调用 `v6_scan_hole`，新接口是 `scanHole(text, start, allowNewline)` | 重写 lexer 扫描核心时 |
| `lexer.cr:668`、`lexer.cr:749` | 仍调用 `str_int_literal` 并读 `g_int_big`；新接口 `parseIntegerLiteral` 返回 `IntegerLiteral`（`Fits` / `ExceedsCarrier`），无全局标志 | 重写 lexer 扫描核心时 |
| `lexer.cr:497`、`lexer.cr:503`、`lexer.cr:1284` | 仍调用已迁出的 `layout_break`／`ind_push`／`finish_layout`；新接口基于 `LayoutState` + `Position`，返回 token 序列 | 重写 lexer 扫描核心时 |
| `lexer.cr` 中 64 处 `add_tok*` 调用 | 发射辅助已迁到 `emitToken`／`emitPointToken`（`scanner.cr`），旧的 `add_tok`／`add_tok_int`／`add_tok_str`／`add_tok_int_lex`／`write_tok_span`／`token_start_offset` 已删除 | 重写 lexer 扫描核心时 |
| 上文“未迁移调用点”表中的所有位置 | 调用已删除/改名的源层函数 | 状态穿引之后逐文件结清 |

## lexer 拆分

`lexer.cr` 原来 1562 行，混合了六件事；按职责拆成五个文件，逐个改写：

| 文件 | 职责 | 迁出的原函数 |
|---|---|---|
| `keyword.cr` | 关键字 → `TokenKind?`，方言作为参数 | `lookup_keyword`（已完成） |
| `lexer_literal.cr` | 十进制字面量校验（整数与小数，分隔符规则） | `str_int_literal` → `parseIntegerLiteral`；`parseDecimalLiteral` 产出 `(整数位, 小数位, 指数位, 指数符号)`。`str_to_scaled` 与 `v6_expand_exponent` **不迁入**（属编码层），已由 `src/arch/word/dex.cr` 接手 |
| `lexeme.cr` | 字符串词素：转义、插值洞扫描 | `v6_escape_char` → `escapeText`；`v6_scan_hole` → `scanHole`（已完成） |
| `layout.cr` | Layout region 完整迁移：`LayoutState`、缩进栈、`layoutBreak`、`finishLayout`（已完成） | `ind_top`、`ind_push`、`layout_break`、`finish_layout` 已迁；`layout_skip_blank`、`colon_at_line_end`、`skip_ws` 待迁 |
| `lexer.cr` | 扫描核心与 token 发射 | `is_digit`…`add_tok*`、`tokenize*` |

## 词法阶段完成情况

| 文件 | 行数 | 职责 |
|---|---|---|
| `scanner.cr` | ~910 | 状态、转移、模式分派、布局钩子、字符串分段、插值洞截取 |
| `operators.cr` | 86 | 运算符表与最长匹配 |
| `lexer_literal.cr` | 140 | 十进制字面量解析与校验 |
| `layout.cr` | 161 | 缩进栈与布局 token |
| `lexeme.cr` | 24 | 字符串值构造：转义解码（不属于扫描阶段） |
| `lexer.cr` | 33 | 入口：`lexFile`／`lexFragment`／`lexWithLayout` |

两条语义决定：

| 决定 | 理由 |
|---|---|
| token 的 `lexeme` 保留源码原文，不解码转义 | 诊断打印的必须是源里写的东西；`\n` 变成换行会让 lexeme 与源不一致 |
| 转义解码属于“构造字符串值”的阶段 | `escapeText` 保留在 `lexeme.cr`，由后续阶段调用 |

## 顶层声明与 enum

已迁：`fn`（标签、参数、返回类型、体、无体需 `@[!extern]`）、`type` 别名（含 `<f: T>`、`(A,B)`、`.`）、
`enum`（变体列表、payload 列表、空变体）。声明组 `and` 已支持（`type X = … and Y = …`、`enum A: … and B: …`），
`parseTopLevelDecl` 返回节点列表；标签只作用于函数，用于 type/enum 时报错。

### enum 表达力：声明完整，使用未表达

| v6 enum 相关形态 | 状态 |
|---|---|
| 声明、变体、payload（单成员/多成员/具名关系/空） | 通过 |
| `and` 声明组、前向引用（payload 引用未声明名） | 通过（解析层） |
| `Enum::Variant` 限定路径表达式 | 通过 `AstNode::Path(segments)`（支持 `a::b::c`） |
| `Enum::Variant(payload)` 构造 | 通过 归约为 `Call(callee = Path)`，解析期不造专门节点 |
| 无路径大写名（表达式位置） | 显式报错：表达式必须写明所属 enum（§7.3） |
| Pattern 族 | 通过 `PatternNode`：通配/绑定/布尔/`none`/整数/小数/字符串/变体(带 payload)/元组/关系/`as` 别名 |
| `match` 表达式 | 通过 结果臂 `=>` 与过程臂 `:`，支持 `if` 守卫 |
| `impl` 中的枚举方法 | 未通过 impl 未迁 |
| 穷尽性检查、封闭性校验 | 未通过 checker 阶段 |

## AST 形态（已定）

语法树是**单一递归 Enum** `AstNode`，每个变体自带 `span: Span`，子节点按值持有：

```core
enum AstNode:
    | Binary(<span: Span, left: AstNode, right: AstNode, operator: int>)
    | Call(<span: Span, callee: AstNode, arguments: [AstNode]>)
    | Block(<span: Span, statements: [AstNode]>)
    ...
```

理由（三点，已确认）：

1. **跨类别前向引用不是规范承诺**。`and` 只连接同类别声明，同组才保证统一注册后的前向引用；
   所以不用 `type AstNode = <span, term>` + 后置 `enum AstTerm`，而用单一递归 Enum——递归通过
   Enum payload 表达，与 §5.11 的自递归规则一致。
2. **存储是实现问题，不是身份模型**。不引入 arena 下标、不引入节点编号；递归值的物理表示（有限布局、
   间接存储）由编译器/运行时内部处理。
3. **序列载荷的构建成本要单独检查**。`[...xs, x]` 可能平方，v6 不承诺复杂度、允许缓冲区复用；
   `Call.arguments`、`Block.statements` 等集合的追加路径需要实现层保证摊销追加。

配套删除：`ast_table.cr`、`type_table.cr`、`CompilerState.ast/astSpans/types/typeSpans`。

### 模型自查（对照 §1–§14）

表示层已覆盖的形态：`*T`/`*mut T`、Lambda、`go`/`await`/`yield`、`|>`、守卫分组、映射模式、
范围模式、OR 模式、类型约束模式、剩余绑定（元组/关系/映射）、条件绑定 `if pat := expr:`、顶层绑定。

未做项统一列在下面的“未做”一节。

## 错误效果模型（已定方向）

完成状态 `Ok(T) | Err(E)` 是语义模型，不是显式类型参数；错误值是普通值；传播隐式（**没有 `?` 运算符**）；
`catch` 是紧跟被处理表达式/语句的后置子句，同 Layout 层级、只绑定紧邻节点。

| 决策项 | 结论 |
|---|---|
| 效果行进入推断方案 | 是，一等组成部分 |
| 参与泛化 / 实例化 / 高阶传播 / 跨模块推断 | 是 |
| 序列化到公共接口（编译期契约） | 是 |
| 运行期元数据 | 否 |
| 与类型变量共用变量系统 | 否，独立变量类别 `ρ` |
| 未知效果坍缩为 Top | 仅在无法保留更精确摘要时 |

结构：`σ = ∀ ᾱ, ρ̄. C ⇒ τ`；行 `ρ = {E₁(D₁), …, Eₙ(Dₙ) | ε}`，
`ε` 为行尾变量；`Top`、空行、开放行三者不同。值域摘要 `ValueDomain`（Finite/Enum/Base/Top）
作为构造器参数摘要；`catch` 消解 `E' = (E ∖ covered(arms)) ∪ E(handlers)`，减法依据**已证值域**而非声明类型。

已实现：`effects.cr` 的行并集、值域并集、模式减法与 `Lacks` 约束。尚未实现的是**摘要推导**本身，
见“未做 → 错误摘要推导”。

## 阶段产物

```text
ParsedAst → ResolvedAst → TypedAst → HDFG → Lowered IR
```

每个阶段只产出自己需要的语义事实。不用 Span 作为唯一键建立注解表（不同节点可以有相同 Span）；
AST 与 HDFG 不混同：前者是语法结构，后者是图结构。

## 解析器现状

`parse.cr` 已覆盖：顶层声明（fn/type/enum/interface/impl/import/mod/fileid/顶层绑定）、类型全套
（具名/可选/序列/定长/引用/原始指针/元组/关系/函数/`.`）、表达式全套（字面量、路径、相对变体、
函数引用、调用/成员/下标/投影/可选链/安全索引、一元、二元、范围、`??`、`|>`、赋值/复合、组合、
关系更新、映射/关系值/元组/序列/展开、`@` 原语、Lambda、`if`/`match`/`match?`/守卫分组、
`loop`/`while`/`for`/`unsafe`、`go`/`await`/`yield`）、语句（`return` 四种完成形式、`break`、`next`、
绑定声明、表达式语句、规约指令、`catch` 后置子句）、模式 15 种、规约表达式（指令、量词、蕴含）。

## 标准库重写

| 文件 | 状态 |
|---|---|
| `src/stdlib/seq.cr` | 通过 泛型序列操作 |
| `src/stdlib/hashmap.cr` | 通过 值语义 `IntMap`：`Slot` 和类型 + `MapPolicy`；`intMapPut/get/remove/clear` 返回新映射；`intMapGet` 返回 `int?`，能区分"缺失"与"存了 0" |
| `src/stdlib/checksum.cr` / `crypto.cr` / `hex.cr` | 通过 由 `hash.cr` 拆分并重写（详见 `2026-12-06-stdlib-as-project.md`）；输出契约不变，已知答案值写在 `crypto.cr` 头 |

`hashmap.cr` 的重写取舍：槽位从"裸字节缓冲 + 占用字节"改为 `[Slot]` 值序列，因为语言没有"就地写一个元素"的语法；
代价是每次更新重建槽表（已记入性能热区）。用裸字节换 O(1) 会把机器级存储塞回用户库，正是这次重写要去掉的边界。

## 性能热区（算法层，待优化）

值语义让"更新一处"变成"复制整表"，所以凡是高频更新的算法都需要换表示；这不是微优化，而是复杂度的分界。

| 位置 | 现状 | 复杂度 | 方向 |
|---|---|---|---|
| `internString` | 线性扫描全部字符串 | 每次 O(n)，解析整文件 O(n²) | 哈希索引表（开放寻址），接口不变 |
| `replaceItem` 用于可变表 | 每次更新复制整表 | 更新 m 次 = O(n·m)：`dataflowVarProducers`、`dataflowNodes.edgeCount`、Tarjan 的 `index/low/onStack`、`functionEffects`、`scopeSymbols` | 需要"可原地更新的表"抽象；或把算法改成批量写回（先读后一次性重建） |
| `dropLastItem` | 复制整表 | 每次 O(n) | 同上 |
| `joinPieces` / 字符串拼接 | `joined + piece` 逐段 | 转储 O(字节²) | 用现有 `TextBuilder`（`ChunkedTextBuilder` 也是逐段拼接，但接口预留了 rope/连续缓冲的实现替换） |
| `concatItems` 在循环里 | 每轮复制已累积部分 | 列表大时 O(n²) | 改为"收集 [.. [T]] 再一次性展平"或 builder |
| `sequenceCount` 在循环条件里 | 每次重新数 | 增长循环 O(n²) | 循环外取一次 |

已知会牺牲**正确性**的捷径一律不取（例如把未解析调用一律当空集以省推断），性能问题只在这里登记。

### 错误域落地的前置模型任务（已完成 2026-12-06）

`EffectMember.constructor: int?` 只用变体名下标标识构造器。OS 三个错误域中同名变体重叠
（`InvalidState`、`InvalidReference`、`Unsupported`、`UnclassifiedFailure`、`ResourceExhausted`），
若三域共用一个 `Err`，同名变体会被当成同一个身份，导致：

- `catch | ExecutionError::Unsupported =>` 误删 `OsError::Unsupported`（过度减法）；
- 摘要把不同域的错误合并；
- 无法表达"只处理某一域的某个变体"。

已改为 `(declaration, variant)`：`EffectMember.constructor: ConstructorRef?`、`VariantDomain` 带 `declaration`、
`RowConstraint::Lacks` 载荷改为 `ConstructorRef`；限定路径经作用域解析到枚举声明符号，解析不到按 `Top` 处理。
`.ccr` 效果行序列化尚未实现，落地时按 `(declaration, variant)` 写。
证据与影响见 `docs/maintainer/design/core-os-abstraction-and-error-model.md` §12.4。

### `.ccr` 序列化的字节序开关

`ccr_schema.cr` 里 `CCR_WIRE_LITTLE_ENDIAN : bool = true` 是全部线上字段顺序的唯一开关：写者与读者都从它派生
`FieldSpec`，所以"序列反转"是改这一个常量，不需要动任何字段、记录或读代码。v12 是小端，翻转它属于**格式版本**变更，
必须同时改版本号，否则文件与它声明的契约不一致。

## 未做

### 错误摘要推导（§11.4）

模型类型与模式减法已在 `effects.cr` 实现（`ValueDomain`、`EffectRow`、`unionEffects`、
`subtractEffect`、`Lacks` 约束）；**摘要推导本身未做**，包括：

| 项 | 说明 |
|---|---|
| 语句级效果传播 | `Let`/`Return`/`Catch`/`If`/`Match`/循环的 union 与 catch 减法 |
| 函数摘要 | 沿调用图求并集不动点（SCC），减法只在语句局部做一次，避免震荡 |
| handler 效果并入 | `E' = (E ∖ covered) ∪ E(handlers)` |
| 归约到值域 | 把已证的 `ValueDomain` 喂给减法；未证时退回保守规则 |
| 递归行近似 | 环内 payload 域只升不降，环内提升到 `Base`/`Top` 保证格有限高度 |
| 动态调用 / FFI 边界 | 无法实例化的效果行落 `Top` 并向上传播（规则未定） |
| `extern` 函数效果 | 规范无标注语法，需决定默认 `Top` 还是补标签 |
| 并发错误归并 | `go`/`await` 跨任务错误如何确定性地合并（规范未定义） |

### 接口与图

| 项 | 说明 |
|---|---|
| `.ccr` 序列化效果方案 | `EffectScheme`（行 + 未解约束）进 SYM 段，需要版本处理 |
| 跨模块泛型效果实例化 | 导入方按方案实例化并解约束 |
| 图上错误出口 | HDFG 的错误完成边/出口（`dataflow.cr` 边种类） |
| 公开 API 错误摘要查询 | §11.4 末条 |

### 语义检查

| 项 | 说明 |
|---|---|
| 穷尽性 | match/`match?`、变体封闭性、守卫分组的条件覆盖 |
| Impl 唯一性与重叠 | 每项约束唯一实现 |
| 借用与纯度 | 借用七规则、纯函数判定 |
| 标签语义校验 | `@[!flow]` 等执行语义标签，`spec`/`unsafe` 已有极性规则 |
| `old(expr)` / `result` 上下文 | 语法层已按标识符解析；缺"仅规约上下文可用"的校验与入口态可观察性 |
| `old` 在 `#invariant` 的含义 | 规范未定义（函数入口 vs 循环入口），未定前应禁止 |
| 量词出现在二元表达式中间 | 目前只在规约表达式入口识别 |

### 其他

| 项 | 说明 |
|---|---|
| 全量编译与自举 | 全部改完后一次性跑 `build_selfhost_native.py` |
| 旧调用点迁移 | 15 处 `tokenize`、旧 parser/checker/ir_gen 接线 |
| 序列追加成本 | 值语义追加的摊销实现（`Call.arguments` 等载荷） |
