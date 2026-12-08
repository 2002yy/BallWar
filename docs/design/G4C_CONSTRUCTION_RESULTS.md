# G4-C1/C2/C3：动态炮台建设实现与结果

状态：C1/C2/C3 已实现并验证；PR #86 Draft
基线：`main@af90c20`
分支：`feat/g4c0-construction-design`
设计：`G4C0_CONSTRUCTION.md`

---

## 0. 结论

| 项 | 结果 |
|---|---|
| 建材收入 | 左侧倍率门换固定 +10；pending 不变；满仓回退倍率 |
| 建造 | 主动选址、50 建材、半血、稳定 ID 5–8、每阵营一次 |
| 锁仓建造 | 允许；当前弹幕/linked/pending/locked_remaining 不变 |
| 建造后 | 自动关闭建材模式，禁用后续建设与采集 |
| 动态存档 | `entity_mode=construction`，4–8 实体，ID 连续 1..N |
| 已毁辅助塔 | 保留实体记录与 ID；不可重建 |
| 经典回归 | 10800 tick 哈希不变 |
| C3 启动率 | B **12/12**、C **12/12** 在 150 秒前完成建设 |
| C3 真实发射 | 辅助塔实际发射 9–460 发；B 后方 0 座辅助塔被毁，C 中心附近 6 座被毁 |

---

## 1. 实现

### 1.1 建材

- `ConstructionState` 独立账户：余额、容量 400、成本 50、单次 10。
- 每阵营 `gate_enabled` 默认 false；开启后左门命中 +10、pending 不变、球回仓、不锁仓。
- 满 400 回退正常倍率。
- 干扰/损坏/淘汰/屏障/终局不产生建材。
- 成功建设后自动关闭开关；失败不改变余额、开关或资格。
- 与 `ReserveEconomy` 完全独立，不建第四门，不互相兑换。

### 1.2 建造事务

- 读取 `TurretRoster.next_id()` 作为候选 ID；所有前置校验通过后创建并 `register()`。
- 不新增 `release_id()`；失败不产生实体身份，已建实体永不释放 ID。
- `add_child()` 前绑定 `get_extra_turret_stream(entity_id)` 与阵营 projectile stream。
- 新塔默认朝向地图中心（`Turret.aim_at_center`），复用 `_facility_aim_angle()` 几何；不标记为中立设施。
- 半血：`ceil(主炮最大 HP / 2)`。
- 新增使用 `BulletPool.track_turret()`；不调用 `set_tracked_turrets()`，不刷新旧炮台节流状态。
- 锁仓建造不改变 `chamber.linked_turret`、`pending_count`、`locked_remaining` 或当前弹幕；下一次正常轮转可选新塔。
- 旧弹通过共享目标字典命中新塔。
- 所有所属塔被毁才淘汰；已毁辅助塔保留记录与占位。

### 1.3 选址与 UI

- 主动选址；固定角点只用于测试/脚本。
- 锚点格必须属于己方；不要求覆盖格全部归属。
- 净空：与所有现有炮塔（含残骸）≥ `2R + 2`；炮体不越界；按指向地图中心的 ±50° 扫射范围检查 `R+17` 处炮口出生点。
- 预览显示真实炮体圆、扫射包络、可建/具体失败原因。
- 鼠标左键确认、右键/Esc 取消；触屏双点确认；暂停/终局/淘汰取消。
- 独立 `ConstructionLabPanel`，不占用原加球按钮。

### 1.4 存档

- 新 `entity_mode="construction"`，只允许 4–8 实体；ID 连续 1..N，`next_entity_id=N+1`。
- `construction_state` 必填：`balances[4]`、`auxiliary_ids[4]`、`gate_enabled[4]`。
- 严格双向校验：每个辅助实体恰好对应一个阵营的 `auxiliary_ids`；每个非零 ID 必须存在且同阵营。
- 已毁辅助塔保留 `destroyed=true`、health 0、burst 0；恢复后仍占 ID、仍拒绝重建。
- 已建阵营 `gate_enabled` 必须为 false。
- 恢复不重放购买/扣款/建造收益；不要求锚点仍属于炮台阵营。
- 旧模式 classic 4 / multi 8 / facility 6 / fortress 8 不放宽。

---

## 2. 验证

| 项 | 结果 |
|---|---|
| `ConstructionTestRunner` | **136 checks PASS** |
| 全量无头套件 | **29/29 PASS**（含新增建设 runner） |
| 经典 10800 tick | `SIMULATION HASHES MATCH` |
| 跨进程：建造前保存，恢复后建造 | `SIMULATION HASHES MATCH`，361 tick 重叠 |
| 跨进程：建造后保存，恢复后继续 | `SIMULATION HASHES MATCH`，481 tick 重叠 |
| 跨进程：已毁辅助塔保存/恢复 | `SIMULATION HASHES MATCH`，481 tick 重叠 |
| 4/5/6/7/8 实体存档 | 全部 payload 校验通过；8 实体恢复成功 |

补充边界：

- 4/5/6/7/8 五种实体数量都各自完成实际恢复，不只是保存 payload。
- 已毁辅助塔的 `burst_remaining/burst_total/burst_locked` 非零 → 拒绝。
- 已毁辅助塔被 `chamber_linked_turrets` 引用且控制仓仍锁定 → 拒绝。
- 已建阵营仍开启建材门、`auxiliary_ids` 指向错误阵营、辅助实体孤儿 → 拒绝。
- 建造前把候选 ID 预占导致 tracking 预检失败 → 不创建节点、不扣建材、不消耗 ID、不推进额外随机流。

跨进程命令（G2-D 工具）：

- `construction_build` fixture tick 300，save 4s：保存时未建设，恢复后建设。
- `construction_build` fixture tick 120，save 4s：建设后保存，恢复继续。
- `construction_destroy_aux` fixture tick 120，save 4s：已毁辅助塔保存/恢复。

---

## 3. C3 九局（40×40、4 炮、300 秒、seed 20001–20003）

| 组 | 建设 | 生成弹 | 领土 B/R/G/Y（3 局合计） | 存活塔合计 | 辅助塔被毁 | 主炮被毁 |
|---|---:|---:|---|---:|---:|---:|
| A 不建设 | 0/12 | 4422 | 986/919/835/2060 | 3/2/2/3 | 0 | 2 |
| B 后方建设 | **12/12** | 4138 | 1079/1063/905/1753 | 6/5/6/6 | 0 | 1 |
| C 中心附近建设 | **12/12** | 4122 | 923/1149/1039/1689 | 6/2/4/4 | 6 | 2 |

- **B/C 首建时间 33.3–97.7 秒，12/12 在 150 秒前**；阶段目标 6/12 已超过。
- 首次可负担与实际建设同 tick；没有“无法负担/无合法位置/建设拒绝”样本。
- B 选址距离中心 313.76（己方后方角点）；C 选址 9.19–45.96（中心附近合法格，不是前线识别算法）。
- 辅助塔实际发射：B 28–460 发；C 9–460 发。
- B 后方 0 座辅助塔被毁、**1 座主炮被毁**（红方 298.8s；辅助塔续存到终局 1.17s）；C 中心附近 6 座辅助塔被毁、2 座主炮被毁。
- C 红方领土合计 1149（A 919），但绿/黄下降；没有稳定净收益。
- 修正探针后确认了 **1 个“主炮先毁、辅助塔继续战斗”样本**（B 红方，续存 1.17s，时间很短）；C 组多为辅助塔先毁。军事存活价值仍未被强样本证明。

### 3.1 机会成本

- 每阵营 5 次建材命中 = 50；放弃 5 次倍率门。
- 购买时 pending 为 1；按命中序列反事实为 2–8（购买时点损失 1–7）。
- 与 G4-B 一样，这是购买时点的下界，不包含长期复利差。

---

## 4. 实机证据

![G4-C construction](g4/G4C3_CONSTRUCTION_SHEET.png)

`_G0_acceptance/g4c3/G4C3_CONSTRUCTION_SHEET.png`：

1. 建材关：经典倍率。
2. 建材开：左门“建材”。
3. 合法预览：绿色“可建”。
4. 非法预览：红色“非己方领土”。
5. 成功建塔：ID 5、半血。
6. 锁仓建塔：当前弹幕不变。
7. 辅助塔被毁：记录保留、不可重建。

---

## 5. 风险与限制

1. C3 只有 9 局；B/C 没有稳定优于 A，不能据此做竞技平衡结论。
2. 机会成本只按购买时点估算；长期倍率复利代价未隔离。
3. 中心附近辅助塔被毁率高，后方辅助塔未被毁；选址有真实差异，但“主炮被毁后靠辅助塔续命”只有 1 个 1.17 秒样本，仍不足以量化军事存活价值。
4. 建设与储备/设施/要塞不组合；G4-D 才能评估混合路线。
5. 正式入口未开放；仅 debug F11 与实验脚本。
6. 已毁辅助塔必须保留节点记录，不能 `queue_free()`；这是存档契约的一部分。

---

## 6. 证据路径

- 设计：`docs/design/G4C0_CONSTRUCTION.md`
- 结果：本文件
- 原始数据：`_G0_acceptance/g4c3/G4C3_CONSTRUCTION_RUNS.md` / `.json`
- 九局日志：`_G0_acceptance/g4c3/A_*.log`、`B_*.log`、`C_*.log`
- 截图：`_G0_acceptance/g4c3/G4C3_CONSTRUCTION_SHEET.png`
- 测试：`scripts/tests/ConstructionTestRunner.gd`
- 探针：`tools/tests/construction_natural.gd`
- 截图脚本：`tools/capture/capture_construction.gd`
