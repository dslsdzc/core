# Coq 分析材料

`StrongUndecBlocked.v` 独立复现旧路线为何不能和经典选择混用：

- 外部库的 `undecidable` 只断言 `decidable p -> enumerable (complement SBTM_HALT)`。
- 经典选择给出任意谓词的布尔判定函数，因而反驳补集不可枚举的旧强形式。
- `RiceExternal.StrongH10C` 是一个命题，不再是公理。这里证明它的否定，而不是将它装进主构建后推出 `False`。

主工程和固定版本的外部库构建后，可单独复现：

```bash
cd coq/CoreGraphRice
coqc -R . CoreGraphRice -R external/coq-library-undecidability/theories Undecidability ../analysis/StrongUndecBlocked.v
```

显式机器的 G2 路线在主工程的 `TMDecider.v` 中，使用机器执行关系而非任意布尔函数。
