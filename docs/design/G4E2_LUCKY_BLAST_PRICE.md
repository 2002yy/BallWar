# G4-E2：幸运爆炸价格 70 的单变量实验

基线：`feat/g4e1-add-ball-price@a9721d1`（G4-E1，加球 80）
分支：`feat/g4e2-lucky-blast-price`
范围：只改综合发展模式的幸运爆炸价格 100 → 70；加球保持 80，建设 50，其余不变。

---

## 1. 参数

| 参数 | E0 | E1 | E2 |
|---|---:|---:|---:|
| 加球 | 50 | 80 | **80** |
| 幸运爆炸 | 100 | 100 | **70** |
| 建设 | 50 | 50 | 50 |
| 单次收入 | 10 | 10 | 10 |
| 爆炸半径 | 3 | 3 | 3 |
| 辅助塔 | 半血 | 半血 | 半血 |

经济门槛：建设 5 次、爆炸 7 次、加球 8 次。

70 是实验候选，不是正式价格；不扩大爆炸半径。

## 2. 持久化身份

`development_state` 再增一个显式字段：

```text
add_ball_price: 50 | 80
lucky_blast_price: 100 | 70
```

- 新对局由 `start_development_lab(grid, add_ball_price, lucky_blast_price)` 指定，默认 **80/70**。
- 历史结构统一解析：
  - G4-D 无价格字段 → 50/100。
  - E1 只有加球价格 → 加球价 / 100。
  - E2 两字段齐全 → 显式合法组合。
- 允许的组合只有 50/100、80/100、80/70；50/70、非法数值、`null`、只有爆炸价格的结构全部拒绝。
- 缺少字段与字段为 `null` 不同；后者拒绝。
- `ReserveEconomy` 的两个价格 override 都是瞬态派生，不单独导出，不影响独立储备档。
- 经典与独立储备模式的价格语义不变。

## 3. 代码接线

| 位置 | 变更 |
|---|---|
| `DevelopmentState` | `lucky_blast_price` 字段、默认/候选常量、导出/导入、构造参数 |
| `ReserveEconomy` | 爆炸价格瞬态 override；`lucky_blast_cost()` 优先返回它 |
| `Main.start_development_lab` | 新增爆炸价格参数，校验 100/70 |
| `SaveGameCodec` | 组合经济块校验 `lucky_blast_price` |
| `development_natural.gd` | `G4D_LUCKY_BLAST_PRICE`，写入结果 JSON |
| `DevelopmentTestRunner` | 70 价格购买、存档身份、恢复、非法/缺失价格拒绝 |

## 4. 实验

沿用 G4-D3/E1 的 3 个 seed、4 次几何旋转、P/R1/R2/D、300 秒窗口。
E2 与 E1 按 seed×旋转逐配置比较；同时复核 E0/E1 的购买时刻对齐机会成本。

R2 唯一变化是首次爆炸价格 70，购买后仍回生产。爆炸位置仍完全随机，本轮只测量其位置分布与保留，
不改变机制。

结果见 `_G0_acceptance/G4E2_REPORT.md` 与 `_G0_acceptance/g4e2/`。
