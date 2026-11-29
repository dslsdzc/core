# Coq 分析材料（不参与 CoreGraphRice 构建）

本目录保存不进入 `coq/CoreGraphRice/build.sh` 的 Coq 证据与阻塞分析。它们不是可信库的一部分，只用于复现审查结论。

## `StrongUndecBlocked.v`

任务 G2（2026-11-29）的机器验证阻塞证明。结论：

- 外部 `Undecidability.Synthetic.undecidable` 是弱形式 `decidable p -> enumerable (complement SBTM_HALT)`。
- 在项目已使用的经典公理下，任意谓词都合成可判定，因此 `~ enumerable (complement SBTM_HALT)` 可被反驳。
- 本地强假设 `RiceExternal.H10C_SAT_undec` 与 `Classical_Prop.classic`、`ClassicalEpsilon.constructive_indefinite_description` 一起可推出 `False`；这与 `rice_no_total_decider` 的公理集相同。

验证方式（需要已构建的 `coq/CoreGraphRice` 与外部库）：

```bash
cd coq/CoreGraphRice
coqc -R . CoreGraphRice -R external/coq-library-undecidability/theories Undecidability ../analysis/StrongUndecBlocked.v
```

该文件不进入主构建，也不进入审计白名单。它证明的是“方向 B 在当前合成框架下不可行”，不是完成。
