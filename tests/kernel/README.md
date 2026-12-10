# tests/kernel：McTT 到 Core 内核差分测试语料

本目录为 McTT 到 Core 内核移植 M1（见 `docs/superpowers/specs/2026-08-15-mctt-core-kernel-design.md`）
提供差分测试语料：同一组查询文件驱动 OCaml 参考 harness（`tools/mctt_ref/`）与 Core 侧内核
（`src/kernel/`，Task 6），输出逐位比对。本目录只含查询，不含期望值；期望值由参考
harness 在 Task 7 生成并固化到 `tests/kernel/expected/*.expected`。

## 当前 M3 状态（2026-12-01）

- **CSR1/1.0**：二进制 writer/loader 与 CERT 内核检查已接入；`test_vc_translate.py`
  **40/40 passed**（信封、身份、确定性、损坏负例、证书篡改）。
- **CI**：`src/ci/kernel_tests.sh`（`kernel-tests` job）构建 `build/kernel`，
  对 `expected/` 三份语料做逐字节回归，再跑 `test_vc_translate.py`、
  `test_cases_bool.py`、`test_cases_enum.py`、`test_simp_bool.py` 与
  `m3_acceptance.py --require-kernel`；不需要仓库外 `~/mctt`。
- **M3 战术**：`#cases(bool)` 2/2、`#cases(enum)`（无 payload）2/2、
  `#simp` 闭合 bool 1/1 kernel-certified；非 bool、开放、非闭合保持 unsupported。
- **A/B/C**：`m3_acceptance.py --require-kernel` 输出 **claim=none**；A 12 项、
  B（closed_nat 7/7、closed_bool 11/11、boundary 6/6 unsupported）、C1–C4 通过，
  但 A/B/C **未完成**：只有数据模型、指定语料与内核证书子集有证据。
- **仍未实现**：SpecTerm 全集、SMT 候选证明与反例、增量失效、严格门禁、Attestation、
  一般重写战术；完整 OCaml 参考差分（`run_diff.py`）仍需仓库外 `~/mctt`，不进 CI。

本目录除差分查询语料外，还包含 CSR1、CERT、战术测试与 `expected/` 期望输出；
“只含查询”的描述仅适用于最早的 M1 差分语料部分。

## 协议

查询文件格式为 Task 3 共享格式协议（`tools/mctt_ref/protocol.md`，S-表达式）：

```
check   <ctx> <exp> <exp>          # accept | reject
infer   <ctx> <exp>                # type: <nf-exp> | reject
convert <ctx> <exp> <exp> <exp>    # yes | no
subtype <ctx> <exp> <exp>          # yes | no
<ctx> ::= (ctx <exp>*)             # 空上下文 (ctx)
<exp> ::= (typ N) | (nat) | (zero) | (succ e) | (natrec A mz ms n)
        | (pi A B) | (fn A M) | (app M N) | (var N) | (sub e s)
<sub> ::= (id) | (weaken) | (compose s s) | (extend s e)
```

每行一条查询。`corpus_exhaustive.txt` 含 `#` 开头的分层注释行（标明来源层），
harness 与 kernel CLI（`kernel_main.cr`）跳过 `#` 行（随机层与案卷文件无注释行；
2026-08-28 修正：行级处理由 kernel_main.cr 负责，term_io 只解析单个 `<exp>`）。

## 固定种子与统计

随机层固定种子 `20260815`（`random.Random(20260815)`），重新生成结果逐字节一致
（已实测）。当前统计（2026-08-15 生成，`gen_corpus.py` 内置自检）：

| 文件 | 行数 | 说明 |
|---|---|---|
| `gen_corpus.py` | 不适用 | 生成器（穷举 + 随机 + 案卷，`python3 tests/kernel/gen_corpus.py`） |
| `cases/corpus_exhaustive.txt` | 45,244 | 穷举层：size ≤ 3 共 4,692 项（size=1: 6 / size=2: 120 / size=3: 4,566），约 2.4 MB |
| `cases/corpus_random.txt` | 1,200 | 随机层：infer 50% / check 20% / convert 15% / subtype 15%，上下文 4 选 1 |
| `cases/corpus_manual.txt` | 25 | 案卷：经典难项（β 归约、Π 逆变/协变、宇宙累积、natrec、显式替换组合） |

穷举层每项发射：`(ctx)` 下 infer + check(nat) + check(typ 0)；类型形态项（首构造子为
`pi`、`typ`、`nat`）加 subtype ×2；前 50 项加 convert；再以 `(ctx (nat))`、`(ctx (typ 0))`
上下文重复 infer 与 check。

## 穷举层规模（`--max-size`）

生成器默认 `--max-size 3`（穷举层 size ≤ 3，产物约 2.4 MB）。size-4 全量
（221,520 项，产物约 141 MB）超过 GitHub 100MiB 单文件上传限制，需要显式开启：

```bash
python3 tests/kernel/gen_corpus.py --max-size 4
```

`--max-size` 只影响穷举层；随机层（种子 20260815）与案卷不随其变化。

## 与 brief（`.superpowers/sdd/task-4-brief.md`）的差异

生成器按 brief Step 1-4 转写，运行后修正了下列实际问题（均不影响验收行数）：

1. `size()` 崩溃修复：brief 原文对 `K_VAR`（子节点是整数索引，`1 + size(t[1])`
   崩溃）与 `K_TYP`（无分支，raise）未正确处理；四类原子一律计为叶节点 size=1
   （`size()` 仅用于 natrec 过滤，实参恒为原子项）。
2. 案卷 6 条 fn 元数修正（含 10/21 两条性质变化，明示）：brief 原文第 8/9/10/16/17/21
   条为 3 元 fn `(fn A B M)`（A=定义域、B=陪域、M=λ 体），与协议 `(fn A M)`
   （= McTT 提取构造子 `ti_fn : λ A M`）不符，删冗余陪域参数 B 修正（如
   `(fn (nat) (nat) (var 0))` 改为 `(fn (nat) (var 0))`）。
   变化披露：第 10/21 条（brief 注释“陪域宇宙”“高宇宙”）原意图是“λ 体为类型”，
   检查 λ 体为类型项的 lambda 对 `(pi (nat) (typ N))`；删 B 后 λ 体保留为 brief 原文 M
   位置的变量项 `(var 0)`，测试性质从“λ 体为类型（陪域宇宙）”变化为“λ 体为变量”
   （`check (ctx) (fn (nat) (var 0)) (pi (nat) (typ 0))` 应被拒绝）。此前“语义不变”的
   表述对这 2 条不准确，此处更正；案卷条目本身不改（保持与已交付 harness 的兼容），
   恢复原性质需把 λ 体改为 `(typ 0)`/`(typ 1)`，留待后续任务。
3. 穷举层无 natrec 项：brief 的简化 natrec 方案（四子项均取 size-1 原子）最小总
   size=5，默认 `max_size=3`（size-4 亦同）下过滤条件恒不命中。按 brief 注记，natrec
   覆盖由随机层（`rand_exp` 的 `K_NATREC` 分支）和案卷第 16/17 条补齐。
4. 跨层重复项：穷举层按 brief 原算法逐层去重（去重范围是单层），同文本项可出现在
   多个 size 层（如 `(succ (nat))` 在 size 2/3 层）。默认 size-3 下为 6 个文本项
   跨层重复出现 6 次（size-4 全量为 348 个文本项重复出现 354 次）。差分测试两侧
   处理相同行，无影响，故保留。
5. 结构性调整：`gen_exps` 返回按层分组的 dict（扁平列表语义不变，便于逐层加 `#`
   注释）；不导入 brief 中未使用的 `itertools`。

## 重新生成

```bash
cd /home/DslsDZC/core && python3 tests/kernel/gen_corpus.py       # 默认 size-3（约 2.4 MB）
python3 tests/kernel/gen_corpus.py --max-size 4                   # size-4 全量（约 141 MB）
```

生成器内置自检（穷举 ≥ 300 行、随机为 1200 行、案卷为 25 行），失败即退出非零。

## V6 M3：CSR1 二进制证书通道（task-11）

`.csr` 是验证义务与证据 sidecar，格式以 `docs/verifier/csr-format.md`
（CSR1 / 1.0）为准；此前的 `core-vcsr-v1` 文本 sidecar 已被替换。

### 写入

- `corec build FILE -o OUT -s`：构建成功后写 `OUT.csr`（80B header +
  section 目录 + 8 字节对齐的 11 个必需 section：CERT/CTXT/DEPS/META/OBLG/
  PROV/STRS/SYMB/TERM/TRST/TYPE；`body_digest` 覆盖 `[80, file_size)`）。
- `corec check FILE --csr-out PATH`：check 路径写同一格式（PROV 的图身份为
  `pending`；build 路径写函数 HDFG 节点区间派生出的图摘要）。
- `OBLG` 的 `kind` 映射：`#check` 映射到 0、`#ensure` 映射到 1、`#invariant` 映射到 2、
  `#variant` 映射到 5；循环注解目前是**单义务骨架**，preserve/exit/decrease 拆分
  待后续。`#ensure` 依赖同函数更早 `#check` 的 `DEPS` 边（contract_precondition）。
- 证书：仅**闭合**可译命题。`true`/`false`、比较 `< <= > >= == !=`、逻辑
  `&& || !` 先编码为 Nat 0/1 项（有限组合子，见 `csr1_mctt_bool`），命题类型为
  `EqNat (bool-term) 1`；证明项 `(app refl bool-term)` 按 csr-format §7.15 的
  McTT 线格式写入 `CERT`。写文件前 `build/kernel` 先跑
  `convert (ctx) <bool-term> (succ (zero)) (nat)`，再跑 `check` 验证 refl
  证书；两者都通过才 `result=proved`。内核/`build/kernel.buildid` 不可用时
  `result` 保持 `unproven` 且不写 `CERT`，绝不伪造 `proved`。
- 未覆盖的构造（开放项、减法、除法、量词、`==>`、`result match` 等）保持
  `unsupported`/`unproven`，不进入 CERT。
- 组合子证书的归约会较大；`src/kernel/term_io.cr` 的 arena 为 262144 slots
  （2 MiB），这是资源预算，不改变任何类型规则。
- 其余 VC 为 `result=unsupported, encoding=unsupported`；开放 VC 不冒充可证。
- 身份：`module_id`、`symbol_id`、`obligation_id`、`evidence_id` 按 csr-format
  的 §7.11、§7.15 做域分离计算；`kernel_build_id` 取 `build/kernel.buildid`（由
  `build_kernel.py` 在链接后写入的精确二进制 SHA-256）。

### 读取 / 检查

```bash
python3 tests/kernel/csr_check.py --dump FILE.csr
python3 tests/kernel/csr_check.py --canonical FILE.csr
python3 tests/kernel/csr_check.py --check FILE.csr --stub          # 非信任根
python3 tests/kernel/csr_check.py --check FILE.csr --require-kernel
python3 tests/kernel/csr_check.py --emit-query FILE.csr OUT
```

`csr_check.py` 是严格加载器：magic、版本、长度、摘要、目录顺序、重复 section、
未知 REQUIRED section、重叠、未解释尾字节、记录长度、索引范围、保留位、身份公式、
CERT 绑定、证明项完整消费，任何一项不满足即拒收；损坏文件不回退成空 VC 表。
`--stub` 只验容器与身份，输出 `verified=0 trust=stub-not-trust-root`；
`--require-kernel` 在 `build/kernel` 缺失时退出 2。

`build/kernel` 的 `version` 命令是 Core 侧协议扩展（参考 harness 没有），
输出 `version: mctt-core-v1`。

### CI 接入（独立 kernel job）

`tests/kernel/` 的**完整 OCaml 参考实现差分**（`run_diff.py`）需要仓库外
`~/mctt`，仍不进 CI。但 M3 的 CSR1/证书套件不需要 `~/mctt`：

- `src/ci/kernel_tests.sh`：构建 `build/kernel`，然后对 `expected/` 三份语料做
  逐字节回归，再跑 `tests/kernel/test_vc_translate.py`（CSR1、CERT、篡改负例），最后跑
  `tests/kernel/m3_acceptance.py --require-kernel`（A/B/C 证据，claim=none）。
- 该命令登记在 `src/ci/selfhost_tests.list`，由 `src/ci/areas.toml` 的
  `kernel` area 分类；PR 层 `area / kernel` 与 full/nightly 层
  `selfhost / kernel` 是**独立 job**，构建 artifact 里只有 `corec`，kernel
  由脚本现场构建。`kernel-tests` 也可本地用
  `CI_JOB_NAME=kernel-tests src/ci/run.sh` 复现。
- CSR1 的**信封、确定性、canonical、桩模式**仍挂在
  `tests/selfhost/test_spec_grammar.py` 的 F 组（`selfhost-tests`）。
