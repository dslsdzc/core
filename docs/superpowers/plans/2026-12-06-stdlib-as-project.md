# 标准库作为一个项目（src/stdlib）

> 状态：进行中。标准库不是"顺手补的函数集合"，它有和编译器同级的规则、分层与验收方式。
> 本文件是标准库的单一进度来源：每个文件重写、拆分、迁移、删除都记在这里。

## 一、为什么单独立项

当前 `src/stdlib/` 有 25 个 `.cr`、约 9000 行，其中：

- 绝大多数文件仍是旧形态（`loop:` + `break`、字节访问散落、无错误模型）；
- 两套命名并存（camelCase 新代码与旧简称）；
- 分层不清：`hash.cr` 里既有校验和又有密码学，`src/arch/word/byteOps.cr`／`wordOps.cr` 这类边界模块与用户级 API 平级；
- 部分模块没有任何使用者（`arena.cr`、`conc.cr` 等 4000+ 行的文件是运行时/并发实现，不属于语言标准库语义）。

标准库的问题不是"函数不够多"，而是没有分层与规则；不先定这两样，补函数只会继续加剧。

## 二、分层（依赖只能向内）

```text
用户 API        cli / io / os / toml / math / trace / assert
                │
通用库          seq / text / collections / fmt / hashmap
                │
算法库          checksum / crypto / sort / search
                │
边界层          byte_ops / wordOps / rawbuf   （机器字与字节序只出现在这里）
```

规则：

1. **用户 API 不直接访问字节**。需要字节时经边界层的具名函数，不出现 `store8`／`load64`。
2. **边界层是唯一谈字节序与单元格子的地方**。`wordOps` 只做机器字运算，`src/arch/word/byteOps.cr` 只做缓冲区编解码。
3. **通用库只依赖边界层与彼此**；算法库可用通用库；用户 API 可用一切。
4. **库层不出现宽度名**。`load8`／`store8`／`load64`／`cell_load` 这类名字只允许出现在 `src/kernel/bytes.cr`（ABI 层）；
   `src/arch/word/byteOps.cr` 与更上层只用目的名：`textByteLength`／`textByteAt`／`textPutByte`／`textCopyBytes`。
   长度是"这段文本有多少字节"，不是"读一个 64 位字"；名字把机器宽度带进语言表面，就是把 ABI 泄漏成语义。
5. **运行时实现不进标准库语义**：`arena.cr`、`conc.cr`、`scheduler.cr`、`hotpatch.cr`、`variadic.cr` 属于执行实现，
   迁出 `src/stdlib/`（目标 `src/runtime/` 或 `src/exec/`），标准库不再导出它们。

## 三、每个文件必须满足的规则

| 规则 | 说明 |
|---|---|
| 不用 `loop:` + `break` | 用 `while`／`for`，循环条件写在循环头 |
| 不用 `.len` | 序列用遍历计数，字符串用 `strlen`（字节语义） |
| 错误用 `Err` | 可失败操作用错误模型；不用 `-1`／`""` 哨兵 |
| 名字 camelCase、不缩写 | 与编译器一致 |
| 抽象的边界用 interface | 表示与构建分离（`TextSink`／`TextBuilder` 是范式） |
| 元素类型无关的函数用泛型 | `[.]`／`.`，一份定义服务多种元素 |
| 构造用 builder，不逐段拼接 | 字符串与序列都适用 |
| 输出契约不变 | 校验和／摘要／编码函数的字节输出是外部契约，重写只改写法 |

## 四、文件分流

### 需要重写（保留输出）

| 文件 | 去向 |
|---|---|
| `hash.cr` | 通过 已拆为 `checksum.cr`（CRC-32）、`crypto.cr`（SHA-256／HMAC／HKDF／PBKDF2）、`hex.cr`（十六进制编码）；哈希混合器归 `hashmap.cr` |
| `fmt.cr` | 保留整数格式化与字符串查找；字节级辅助迁往边界层 |
| `collections.cr` | 通过 改为值操作：查询／折叠（`contains`、`indexOf`、`countOf`、`countWhere`、`every`、`any`、`equals`、`sumOf`、`productOf`、`minimum`、`maximum`、`sliceSum`）＋ 一个返回新序列的 `reversed`；删除 `swap`／`reverse`／`fill`／`copy`（值语义下是修改值）、`find`（`indexOf` 的别名）、`min_element`／`max_element`（哨兵 0 → `int?`） |
| `toml.cr` | 重写为解析器 + 值模型，错误走 `Err` |
| `cli.cr`／`io.cr`／`os.cr` | 重写平台表面；I/O 走流式接口，不暴露字节 |
| `math.cr` | 通过 重写：`while` 循环、`isEven`/`isOdd`；`pow` 负指数与 `factorial` 负数返回 `int?`（无整数解，不再返回 1）；`gcd`/`lcm` 取绝对值 |
| `dex.cr` | 通过 重写：`dex_str` 先按量级裁掉小数尾零再逐位写入一个缓冲区（避免逐位 `substr` 的 O(n²)）；表示与截断/舍入语义写在文件头 |

### 平台 stdlib 的位置

| 目录 | 内容 | 允许知道什么 |
|---|---|---|
| `src/stdlib/os/` | 契约与类型（`osError.cr`、`osResult.cr`、`osStorage.cr`） | 不得出现平台名、系统调用号、errno |
| `src/os/linux/*.cr` | 目标轴：为**被编译出的程序**发射系统调用 | Linux、x86-64 ABI |
| `src/os/linux/stdlib/*.cr` | 平台 stdlib：**自己**执行系统调用，作为普通库代码 | Linux、系统调用号、errno |

同一平台两个目录的分界是"编译产物 vs 库实现"，不是"平台相关 vs 平台无关"。

待补：模块加载器目前只把 `src/stdlib/` 作为根，`src/os/linux/stdlib/` 尚未进入搜索路径；扁平构建按清单取文件
（不受影响），project-mode 的选择机制是后续项。

### 边界层审阅结果

| 文件 | 结论 |
|---|---|
| `src/arch/word/byteOps.cr` | 重写完成：目的名文本访问（`textByteLength`／`textByteAt`／`textPutByte`／`textCopyBytes`）＋ 格式名定点字段（U16／U32／U64 × BE/LE）＋ `byteCompare`／`byteFill`；参数改 camelCase；`loop:` 清零 |
| `wordOps.cr` | 保留；`loop:` 清零（`while`）；宽度仍是运行期参数 `bits`，符合"不假设载体宽度" |
| `rawbuf.cr` | **删除**：纯历史别名包装，未在任何清单中，唯一引用是 `bits.cr` 的注释 |
| `bits.cr` | **删除**：`bits32And`／`bits32Or`／`bits32Xor` 是 `wordAnd(a, b, 32)` 的重复实现，且无使用者 |

编码层的表示判据（写进规则）：

**字节是 base-256 的数字位。** 一个值写进若干字节，就是它在 256 进制下的数字序列：
`v = Σ dᵢ · 256ⁱ`。于是：

| 工程概念 | 数学表示 | 本库的表示 |
|---|---|---|
| 字段宽度 | 数字个数 | `FieldSpec.digits`（数据） |
| 字节序 | 数字方向 | `FieldSpec.leastSignificantFirst`（数据） |
| `readU32BE` 一类函数 | 两个方向的折叠 | `valueFromDigits` / `digitsOfValue` |

- **宽度不是名字**，也不是语言概念：它只是格式里"这个数写几位"的数字，落在 `FieldSpec` 里；
- **字节序不是记数法的属性**。位置记数法的规范展开只有一个（幂次从小到大）；"大端/小端"是
  **格式从机器 ISA/ABI 继承的排布约定**（不是二进制概念，也不是 von Neumann 架构概念——von Neumann 关心存储程序，
  字节序属于 ISA/ABI）。因此在库里它只能是 `FieldSpec` 的一个数据位，且新格式优先采用规范顺序，
  只对既有契约（`.ccr` v12 是小端）保留反序；

- 可独立检查的等式：`valueFromDigits(digitsOfValue(v, n, lsb), lsb) == v % 256^n`，是纯算术命题，不依赖编译器或机器。

### 已拆分的密码学与校验和

| 文件 | 内容 | 契约 |
|---|---|---|
| `checksum.cr` | CRC-32 ISO-HDLC，`crc32Step`／`crc32Update`／`crc32With`／`crc32Hex` | `crc32("123456789") == 0xCBF43926` |
| `crypto.cr` | SHA-256、HMAC-SHA-256、HKDF、PBKDF2 | 文件头列出的五个已知答案值 |
| `hex.cr` | `hexEncode`（小写、每字节两字符） | 无已知答案，行为由定义确定 |

三个文件都不出现 `loop:`，宽度以 `FieldSpec` 数据形式传入（`<digits: 4, leastSignificantFirst: false>`）。
`crypto.cr` 保留"局部常量表"的注释：动态下标读取全局数组当前在回落到 0，这条缺陷不能从该函数触达。

### 已重写

| 文件 | 状态 |
|---|---|
| `seq.cr` | 泛型序列操作（`sequenceCount`／`appendItem`／`replaceItem`／`dropLastItem`／`lastItemOr`／`concatItems`） |
| `hashmap.cr` | 值语义 `IntMap`，`Slot` 和类型，`intMapGet` 返回 `int?` |
| `os/osError.cr` | OS 错误词汇的**纯数据**模块：`OsError`（29 变体）、`ExecutionError`、`CommunicationError`，以及 OS／执行／通信三套资源与限制 kind |
| `os/osResult.cr` | 通用流与执行结果：读（阻塞/非阻塞 × some/exact）、写、`WaitResult`、`MutexAcquireResult`、`OperationToken` |
| `os/osStorage.cr` | Storage 对象与结果：`FileHandle`、`FileAccess`、`EntryKind`、`DirectoryEntry`、`StorageMetadata`（固定形状）、`OpenOrCreateResult`、`CreateAlwaysResult`、`DirEntryResult`、`SizeResult`、`StorageMetadataResult`、`CloseResult` |
| `src/os/linux/stdlib/storage.cr` | Linux 的 Storage 实现（`openExisting`／`readSome`／`writeSome`／`closeHandle`、errno → `OsError`）；平台 stdlib 与目标轴分属两个目录 |
| `text.cr` | `TextSink`／`TextBuilder`／`ChunkedTextBuilder` |

### 边界层（保留，只接受审阅）

`src/arch/word/byteOps.cr`、`wordOps.cr`、`rawbuf.cr`：机器字与字节序的唯一定义处。

### 迁出标准库

`arena.cr`、`conc.cr`、`scheduler.cr`、`hotpatch.cr`、`variadic.cr`、`panic.cr`、`trace.cr`、`assert.cr`
按用途迁往 `src/runtime/` 或 `src/exec/`；是否迁出按"它是否属于语言语义"逐个判定，不一次性搬。

## 五、验收

标准库不能只靠"看起来对"验收。每个模块至少要有：

1. **输出契约的固定基准**（摘要、编码、格式化）——与现有基线值比对；
2. **边界用例**（空输入、单元素、超大、非法输入）；
3. **不变量**（如哈希映射：`get(put(m,k,v),k) == some(v)`；`remove` 后 `has == false`）。

## 六、顺序

1. 编译器自身依赖的：`seq`（已）、`fmt`、`text`（已）、`hashmap`（已）、边界层审阅；
2. 算法库：`checksum`／`crypto` 拆分与重写（输出基准优先）；
3. 通用库：`collections`、`dex`、`math`；
4. 平台面：`io`／`os`／`cli`／`toml`；
5. 迁出运行时实现。
