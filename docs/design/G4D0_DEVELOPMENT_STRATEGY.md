# G4-D0：综合发展策略设计

状态：设计调查，未写生产代码
基线：`main@16c2461`（G4-C 合并后）
分支：`feat/g4d0-development-strategy-design`
上游：G4-C 最终裁定、G4-A/G4-B/G4-C 已验证机制

本阶段只设计“生产 / 储备 / 建设”如何在同一局中互斥选择，并给出 12 局混合策略实验方案。不实现完整组合模式、不写阵营 AI、不接设施/要塞/炮弹互撞。

---

## 0. 结论摘要

| 项 | 建议 |
|---|---|
| 底层能力 | 每阵营一个**互斥发展方向**：生产 / 储备 / 建设 |
| 左门 | 每次命中只产生一种收益：倍率、储备或建材 |
| 右门 | 始终正常发射，不参与经济 |
| 账户 | 储备与建材独立，不兑换、不新增货币 |
| 模式状态 | 单一 `development_mode[4]`，不用多个布尔开关叠加 |
| 存档 | 新 `economy_mode="development"` + `development_state`；实体形状复用 `entity_mode="construction"` 的 4–8 契约 |
| 旧模式 | reserve-only / construction-only 存档保持兼容 |
| 产品方向 | 底层支持切换；首轮只用固定策略脚本，不提前做 AI |
| 实验 | 12 局，四策略 × 四阵营位置轮换 |
| 随机流 | 保持按阵营槽位绑定；用位置轮换平均初始位置与 RNG 差异 |

---

## 1. 现有源码接缝

### 1.1 三条路线已分别存在

| 路线 | 当前实现 | 左门行为 |
|---|---|---|
| 生产 | 经典倍率 | 正常 `pending *= gate_multiplier` |
| 储备 | `ReserveEconomy` + `reserve_income_mode=1` | +10 储备；pending 不变；球回仓 |
| 建设 | `ConstructionState` + `construction_materials_enabled` | +10 建材；pending 不变；球回仓 |

当前 `ControlChamber._on_left_gate()` 已经是“先 construction，再 reserve，再普通倍率”的分支；组合模式应把它收敛为**按当前发展方向只走一个分支**，而不是继续叠加布尔判断。

### 1.2 账户

- `ReserveEconomy`：余额、价格、爆炸 RNG、`income_model`。
- `ConstructionState`：余额、`auxiliary_ids`、`gate_enabled`。
- 两者都已有独立容量/价格/失败回滚；组合模式直接复用，不新建货币。
- 需要新增的只是“当前模式”和“两份账户同时存在时的存档/恢复接线”。

### 1.3 存档

- reserve-only：`economy_mode="reserve"` + `reserve_state`，实体为 classic 4。
- construction-only：`entity_mode="construction"` + `construction_state`，实体 4–8。
- `validate_reserve_state()` 目前拒绝非 classic 实体；construction-only 的 Codec 也要求 `construction_state`。
- 组合模式需要新的经济块，不能把 `reserve_state` 与 `construction_state` 同时塞进一份存档——那会出现两套开关和互相矛盾的恢复路径。

### 1.4 UI 与入口

- `ReserveLabPanel` 与 `ConstructionLabPanel` 各自独立，均只在 debug 使用。
- `_add_ball_to_chamber()` 当前先判 construction，再判 reserve；组合模式需要按 `development_mode` 分派。
- 免费加球、付费加球、事件赠球目前分散在 reserve/classic 路径，需要统一规则。

---

## 2. 组合模式模型

### 2.1 单一发展方向

```text
DevelopmentMode:
  0 PRODUCTION   左门正常倍率
  1 RESERVE      左门 +10 储备
  2 CONSTRUCTION 左门 +10 建材
```

- 每阵营一个 mode；默认 PRODUCTION。
- 一次左门命中只执行当前 mode 的一个分支。
- 右门始终正常发射。
- 储备与建材账户独立；不兑换、不共享容量。
- 生产模式不产生储备/建材；储备/建设模式不产生倍率。

### 2.2 模式切换

建议底层允许切换：

- PRODUCTION ↔ RESERVE 随时可切。
- PRODUCTION ↔ CONSTRUCTION 在未建设前可切。
- 成功建设后，该阵营 CONSTRUCTION 永久不可用（`auxiliary_ids[faction] != 0`）；PRODUCTION/RESERVE 仍可切。
- 切换不转换余额；储备余额留在储备账户，建材余额留在建材账户。
- 已建阵营剩余建材保留但无消费途径，不转为储备/弹药。

首轮实验只使用固定策略，不测试自由切换的收益。

### 2.3 加球/爆炸/建设入口

| 模式 | 免费加球 | 付费加球 | 幸运爆炸 | 建设 |
|---|---|---|---|---|
| PRODUCTION | 可用 | 不可用 | 不可用 | 不可用 |
| RESERVE | 不可用 | 50 | 100 | 不可用 |
| CONSTRUCTION | 不可用 | 不可用 | 不可用 | 50 |

- 随机事件赠球在所有模式保留，直接加控制球；不改变 mode、不产生储备/建材。
- 锁仓购买规则沿用 G4-B3：加球可在锁仓时购买并冻结；爆炸不依赖控制仓发射。
- 成功建设后自动回到 PRODUCTION（沿用 G4-C 裁定）。
- 购买/建设失败不改变 mode、余额、资格或 RNG。

### 2.4 一次落门只产生一种收益

`ControlChamber` 需要把当前三个入口收敛为：

```text
switch development_mode:
  PRODUCTION: 正常倍率
  RESERVE:    claim reserve; 失败/满仓回退倍率
  CONSTRUCTION: claim materials; 失败/满仓回退倍率
```

禁止同时调用 reserve 与 construction 回调；禁止同一次命中既加储备又加建材。

---

## 3. 存档方案

### 3.1 新模式

新增：

```text
economy_mode = "development"
entity_mode  = "construction"   # 复用 4–8 动态实体形状
development_state = {
  modes: [4] int 0/1/2,
  reserve_balances: [4] int 0..400,
  material_balances: [4] int 0..400,
  auxiliary_ids: [4] int 0 或 5..8,
  blast_state: decimal string
}
```

- `entity_mode="construction"` 只表示“4–8 个实体、辅助塔 ID 5–8”的形状；经济由 `development_state` 描述。
- 组合模式不再写 `construction_state` 或 `reserve_state`；二者与 `development_state` 互斥。
- 单模式旧存档继续使用原块，不迁移、不改写。

### 3.2 校验

- modes 只能 0/1/2；至少一个阵营存在。
- 储备/建材余额 0..400；int。
- auxiliary_ids 与实体记录双向一致；已建阵营 mode 不得为 CONSTRUCTION。
- 已毁辅助塔保留 ID、destroyed、health 0、burst 0；不可重建。
- 实体 ID 连续 1..N（4≤N≤8），`next_entity_id=N+1`；辅助半血。
- `economy_mode=development` 不得带 `reserve_state`/`construction_state`/`fortress`/facility。
- 旧 `reserve`/`construction` 契约不放宽。

### 3.3 恢复顺序

1. 创建 4 主炮。
2. `_restore_combat_entities()` 按 `entity_mode="construction"` 恢复 4–8 实体（复用 G4-C 路径）。
3. `_restore_development_state()`：
   - 构造 `ReserveEconomy` 与 `ConstructionState`；
   - 导入余额/aux ids/blast state；
   - 设置 `runtime.development_modes`；
   - 绑定 chamber 的 reserve/material 回调，但按 mode 只启用一个；
   - 恢复组合 debug 面板。
4. 不重放购买/建设/转存；不要求锚点仍属于炮台阵营。
5. 旧模式仍走各自恢复函数。

### 3.4 运行时状态

建议 `GameRuntimeContext` 增加：

```text
development_lab: bool
development_modes: Array[int] = [0,0,0,0]
```

不新增多个 `reserve_enabled` / `construction_enabled` 布尔；它们由 mode 派生，避免矛盾状态。

---

## 4. UI

组合 debug 面板每阵营一行：

- 当前 mode；
- 储备余额 / 建材余额；
- 三个模式按钮（生产 / 储备 / 建设）；
- 当前 mode 下可用的购买/建设按钮；
- 已建/已毁辅助塔状态。

不修改正式 HUD；不开放正式菜单入口。单模式实验面板保留。

---

## 5. 固定阵营类型 vs 动态路线

| 方向 | 优点 | 风险 |
|---|---|---|
| 固定阵营类型 | 阵营特色鲜明、易解释 | 灵活性低；需要四套绑定规则 |
| 动态发展路线 | 决策空间大；同一阵营可适应局势 | 需要防止同时获得多种收益；平衡更难 |
| 底层动态 + 上层固定策略 | 保留两种可能；首轮可先验证固定策略 | 需要清晰的状态机与存档 |

**建议：底层支持互斥 mode 切换，G4-D 首轮只运行固定策略。** 不提前认定自由切换更好；等混合实验显示路线价值后，再决定正式阵营是否允许切换。

---

## 6. 混合策略实验（G4-D 首轮）

### 6.1 四策略

| 代号 | 策略 |
|---|---|
| P | 全程 PRODUCTION，正常倍率，不购买/不建设 |
| R1 | 开局 RESERVE；首次达到 50 买一个加球；随后 PRODUCTION |
| R2 | 开局 RESERVE；首次达到 100 买一次爆炸；随后 PRODUCTION |
| D | 开局 CONSTRUCTION；首次达到 50 在后方合法格建一座辅助塔；随后 PRODUCTION |

- D 的选址规则固定为“己方合法格中距地图中心最远”（与 G4-C B 组一致）。
- 不注入余额、不强制落门、不修改领土。
- 每种策略只执行一次购买/建设，之后恢复生产。

### 6.2 阵营位置轮换

每个种子 4 局，四策略各占一个阵营位置一次：

| 局 | 蓝 | 红 | 绿 | 黄 |
|---|---|---|---|---|
| 1 | P | R1 | R2 | D |
| 2 | D | P | R1 | R2 |
| 3 | R2 | D | P | R1 |
| 4 | R1 | R2 | D | P |

- seed 20001–20003 × 4 轮换 = 12 局。
- 40×40、4 主炮、300 秒、基础模式。
- 不加入中立设施、要塞、炮弹互撞、特殊弹种。

### 6.3 随机流

- `MatchRandom` 的阵营流继续绑定阵营槽位（0–3），不绑定策略名。
- 策略随轮换移动到不同阵营槽位；12 局平均初始位置、地形与 RNG 差异。
- 不改变经典/现有模式的 RNG 派生规则；不为策略新建独立随机流。
- 额外炮台流仍按实体 ID 派生；D 策略建造的辅助塔沿用 G4-C 规则。

### 6.4 记录

每阵营：

- 首次可负担、首次购买/建设、模式切换时间；
- 实际发射量（主炮/辅助塔分开）；
- 控制球数量；
- 建设位置、距离中心；
- 炮台受伤/摧毁、主炮被毁后的存活时间；
- 领土曲线、淘汰、最终结果；
- 购买/建设失败原因。

阶段目标：验证四策略能共存、能产生不同节奏；不要求某一策略必胜，不做胜率定价。

---

## 7. 最小实现规模（估算）

| 模块 | 行数 |
|---|---:|
| `DevelopmentState` / mode 状态机 | 120–180 |
| Main 模式切换、左门分派、购买/建设入口 | 180–260 |
| 组合 debug 面板 | 120–180 |
| SaveStateBuilder / Codec / restore | 220–320 |
| 混合策略探针 | 300–420 |
| 测试（模式互斥、账户、存档、轮换） | 350–500 |
| 合计 | **约 1,290–1,860** |

不新建并行炮台体系；复用现有多实体路由、TurretRoster、ReserveEconomy、ConstructionState。

---

## 8. 待总控裁定

> 状态更新：以下八项已由总控裁定（D1–D8）。实现契约见
> `G4D_COMBINED_DEVELOPMENT.md`；其中 **D3 修正为综合模式三个方向都禁用主动免费加球**，
> 原文“免费加球仅 PRODUCTION 可用”作废。本节保留为当时的待裁定清单。

1. 模式切换是否正式允许？建议底层允许，首轮固定策略不变。
2. 成功建设后是否永久禁用 CONSTRUCTION？建议是（沿用 G4-C）。
3. 免费加球是否只在 PRODUCTION 可用？建议是。
4. 付费加球/爆炸是否只在 RESERVE 可用？建议是。
5. 随机事件赠球是否所有模式保留？建议是。
6. D 策略固定后方选址是否足够代表“防御型”？建议首轮是，不新增前线识别。
7. 组合存档是否采用 `economy_mode="development" + entity_mode="construction"`？建议是，避免两套经济块并存。
8. 是否允许在 RESERVE 与 CONSTRUCTION 之间直接切换（未建设时）？建议允许，但首轮脚本不测试。

---

## 9. 明确不做

- 不实现正式阵营 AI、不开放正式菜单、不做设施/要塞/炮弹互撞组合。
- 不调 G4-B/G4-C 收益、价格、血量、容量。
- 不新增货币、道具、第二座辅助塔、自动修复。
- 不在 G4-D0 写大型组合生产代码；设计通过后再实现。
