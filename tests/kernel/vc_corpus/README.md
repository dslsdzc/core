# M3 A/B designated corpus

These sources are fixed evidence inputs for `tests/kernel/m3_acceptance.py`:

| 文件 | 角色 |
|------|------|
| `model_coverage.cr` | A：一条 proved `#check` + 开放 `#check`/`#ensure` + 循环 `#invariant`/`#variant`（kind 0–6），用于校验 CSR1 数据模型完整性 |
| `closed_nat_eq.cr` | B：闭 Nat 等式（算术 `==`），全部应 `proved` 且 CERT 由 McTT 接受 |
| `closed_bool.cr` | B（task-22）：闭合 `true/false`、`< <= > >= == !=`、`&& || !` 编码为 Nat 0/1，全部应 `proved` 且 CERT 由内核 convert+check 接受 |
| `boundary.cr` | B 边界：开放项/减法/除法/量词形状，全部应 `unproven`/`unsupported` 且**无** CERT |

`expected.json` 固定每个文件的 VC 总数与 proved/unsupported/certificates 计数。
它不固定 `evidence_id`、`obligation_id`（版本化身份会随内核构建与输入变化），
这些由 `csr_check.py` 与 `m3_acceptance.py` 重新计算并核对。

A/B 是“证据”而非完成声明：`m3_acceptance.py` 末尾固定打印 `claim=none`；
真正 trusted 的只有 `build/kernel` 接受的那些证书。
