# 寄存器分配移后端设计（编码层资源决策归位）

> 定位：受众 = 维护者；状态 = active；出处 = 本页。

日期：2026-09-07
状态：设计定稿加实施完成（2026-09-07，R1-R5 全部决定实施，见第 6 节决策记录与实施计划执行记录）
关联：`docs/regalloc-cache-mapping.md`（判定四条、上下文贪心）、`archive/2026-09-05-lattice-ir-v6-format.md`（v6 ENT home）、`specs/2026-09-06-int-multiword-backend-design.md`（多字表示 = 后端）、`specs/2026-09-05-hardware-interface-table.md`（优化不进表，判定和分配在格形态（存在格的表示，记录条目、方法和共存关系）层）、compile-time-linearity 计划（corec 时间分布）。

## 1. 归属论证

寄存器是物理资源，分配属于编码层决策，与 int 多字表示、指令发射同层。分配器原来位于 corec（`opt.cr`），是 v5 时代的历史遗留：当时后端不具备决策能力。原文用“`g2_slot` 负编码 = 纯机械翻译分配结果”的表述把后端固定为执行者。分配归位后该表述取消：后端自行完成分配，`g2_slot` 是后端的槽解析 seam（决策的一部分），不是机械翻译。

```mermaid
flowchart LR
    A["现状：corec（数据面+分配+判定）"] -->|".ccr 传 REG_ASSIGN"| B["corearch 机械消费负编码"]
    C["目标：corearch（数据面+分配+判定+发射 = 全部编码层决策）"]
    D["corec 只产语义（.ccr 无 opt_meta，分配结果不再跨进程传输）"]
```

## 2. 迁移形态（决策点 R1，R1a 决定实施）

`opt.cr` 的相关函数（compute_live_ranges、compute_entries、共存、alloc_registers 和 verify）按层拆分（R1a）。

- `opt.cr` 现在既在 corec 闭包之内，其中优化 pass（含 CSE 等）的归属需要先判定：CSE/pass_cse 是图优化，属于语义层，分配是编码层，两类在 `opt.cr` 里混在一起。
- R1a（决定）：拆分 `opt.cr`。语义优化（AST 常量折叠加 pass_cse 留在 corec）与编码决策（数据部分、共存、分配、判定和注入）移到 corearch（新文件 `src/arch/linux/ld/regalloc.cr`，加入 corearch 闭包）。corec 侧 `opt.cr` 从 1940 行减到 312 行（剩余部分 = AST 折叠 + CSE + optimize_all 未使用代码编排入口）；`main.cr` 的 O2 段和 `cir` 调试通道摘除。
- R1b（放弃）：整文件入 corearch 闭包，因为 CSE 是图优化，应留在 corec。

## 3. `.ccr` 简化（决策点 R2，D-1=Y 决定实施）

- opt_meta（含 REG_ASSIGN）移出 `.ccr`，分配结果不再传输，corearch load 后自行计算。
- ENT 段恒空（D-1=Y）：corec 保存时不再写条目，SYM func 和 REG 的 `first_ent/last_ent` 恒 -1、param_ents 恒 -1、ENT 段 0 条、opt_meta 子节 0 块。格式结构保留（loader 的空表语义已支持：段缺失或 0 条加 pcnt==0 对应 -1），零 version bump。ENT home 字段随 ENT 写入文件而消失（内存表 home 字段保留，corearch 自算内存态，M1 分配不回填）。
- 数据部分计算只有一个主机 corearch：compute_live_ranges 和 compute_entries 随 `regalloc.cr` 迁入，载入 NOD 流后自算（与 `.ccr` 载荷同坐标），corec 在 lower 末尾直接写入文件的做法废止。

## 4. 判定位置（决策点 R3，决定实施）

verify_regalloc_consistency 和 regalloc_verify_all 随分配移到 corearch（`regalloc.cr`）：corearch O2 = load 后自算分配加自检（emit 前，违反即编译错误，成功时不输出）。corec build 路径的判定触发移除（`main.cr`）；corec 的 `cir` 通道随迁到 corearch 同名隐藏 flag（--dump-entries/--dump-coexist/--check-regalloc/--inject-*/--dump-regassign），红注入用例在 corearch 路径仍然报红（test_live_ranges 13/13）。

## 5. 多字整合

tagged 识别在 corearch（`instr.cr` mw_setup_tags）。分配移入后与 tagged 信息在同一侧（迁移前 Task 5 依靠 REG_ASSIGN 元数据跨进程读取，现在同进程）。判定消费 ENT（自算）加 tag 表，零通道。test_mw_task5 元断言改为经 corearch `--dump-regassign`（O2 自算分配逐对输出）：2L 溢出函数 tagged∩REG_ASSIGN ≠ ∅ 保持（reg 形态裁决在 corearch 自算下成立）。

## 6. 决策点清单（2026-09-07 全部决定加实施）

1. R1 = R1a：按层拆分，语义优化留 corec（AST 折叠 + CSE），编码决策（数据部分、共存、判定、注入和分配）迁到 `src/arch/linux/ld/regalloc.cr`（corearch 闭包）
2. R2 = D-1=Y：opt_meta 子节恒 0 加 ENT 段恒空（first/last_ent/param_ents 恒 -1），格式结构保留，loader 空表语义已支持，零 version bump；home 字段随写入文件而消失（内存表保留，corearch 自算）
3. R3：verify 触发点 = corearch O2（load 后 alloc 加 verify，emit 前，违反即编译错误）；corec 判定触发与 `cir` 通道移除（注入通道随迁同名 flag）
4. R4（注）：编译时间分布，分配和数据部分计算移到 corearch 进程；compile-time-linearity 的 corec 侧减负部分按实测另行记录（未列入本次）
5. R5 = 决定：corec `-O` 开关语义，O1 = CSE（corec 进程内，实证对 `.ccr` 产物零效果，NOD 在 O0/O1/O2 逐字节相同）；O2 分配在 corearch（corec build 透传 `--opt-level`；直接调 corearch 未传 -O = O0 全栈）。CLI 帮助文案已更新（corec/corearch）
6. D-3（附加决定）：pass_stack_share 停用摘除（产物废弃路径实证：g_stack_map 不写入文件、corearch 恒空；恢复时在 corearch 内实现 alloc 同一 seam，待办）

## 7. 受波及部分（均已处置）

- `opt.cr` 拆分（1940 行减到 312 行，语义与编码切分；纯搬移提交加切换提交两步，可独立评审）
- `ccr_io.cr`（ENT 和 opt_meta 的 save 恒空，func 和 REG 的 first/last 为 -1）加测试（test_ccr_v6 8/8 重写恒空断言；region_cfg walker 兼容，零改动）
- corearch 闭包（`build_selfhost_native.py` 加 `regalloc.cr`）加 backend_bootstrap（stage0-2 通过，分配在后端自举语义验证）
- `main.cr` O2 开关和判定触发移除加 `cir` 调试通道摘除
- “纯机械映射”表述清除（`regalloc.cr`、`instr.cr`、`globals.cr` 和 regalloc-consistency.cr 注记更新）
- regalloc-consistency.cr（参考实现指针改为 `regalloc.cr` 加停用和缺口注记更新）
- 多字 mw 测试（REG_ASSIGN 元数据通道改为 corearch `--dump-regassign`；test_mw_task5 标记值更新后通过）
