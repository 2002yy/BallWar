# G4-E1：加球价格 80 的单变量实验

基线：合并后的 `main@df36866`（G4-D 收口）
分支：`feat/g4e1-add-ball-price`
范围：只改综合发展模式的加球价格 50 → 80；其它参数不变。

---

## 1. 参数边界

| 参数 | 值 |
|---|---|
| 综合模式加球 | **80** |
| 幸运爆炸 | 100 |
| 建设 | 50 |
| 储备/建材收益 | 10 |
| 容量 | 400 |
| 辅助塔 | 半血 |
| 控制球上限 | 8 |
| 经典 / 独立储备模式 | 不变 |

- 加球价格是综合模式内的实验参数，不改变 `ReserveEconomy.PricePreset` 的含义。
- `HALF_PRICE` 仍是 50/100；独立储备存档继续按原规则读取。
- 不新增通用经济配置框架。

## 2. 持久化身份

`development_state` 新增显式字段：

```text
add_ball_price: 50 | 80
```

- 新对局由 `start_development_lab(grid, add_ball_price)` 指定，默认 50。
- 导出时写入 `development_state.add_ball_price`；导入时必须是 50 或 80。
- 缺少该字段的 G4-D 组合存档恢复为历史 50；字段存在但为 `null` 或非法值则拒绝。
- 只有加球价格的 E1 实验档在 E2 合并后恢复为 `价格 / 100`。
- `ReserveEconomy` 内的覆盖值只是运行时派生：由 `DevelopmentState` 在构造/导入时设置，
  不单独导出，也不影响独立储备档。

## 3. 代码接线

| 位置 | 变更 |
|---|---|
| `DevelopmentState` | `add_ball_price` 字段、默认/候选常量、导出/导入、构造参数 |
| `ReserveEconomy` | 仅加球价格的瞬态 override；`add_ball_cost()` 优先返回它 |
| `Main.start_development_lab` | 新增价格参数，校验 50/80 |
| `SaveGameCodec` | 组合经济块校验 `add_ball_price` |
| `tools/tests/development_natural.gd` | `G4D_ADD_BALL_PRICE`，写入结果 JSON |
| `DevelopmentTestRunner` | 80 价格购买、存档身份、恢复、非法/缺失价格拒绝 |

## 4. 实验

沿用 G4-D3 的 3 个 seed、3 个初始布局、4 次几何旋转、P/R1/R2/D、300 秒窗口。
R1 唯一变化是首次加球价格 80，购买后仍回生产。

E1 与 E0 按 seed×旋转逐配置配对比较；不挑选有利种子，不把截止领先者当胜率。

结果与原始数据见 `_G0_acceptance/G4E1_REPORT.md`、`_G0_acceptance/g4e1/`。
