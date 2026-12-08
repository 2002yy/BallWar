# G4-C0：炮台建设系统设计调查

状态：设计通过；G4-C1/C2/C3 已实现并验证（见 `G4C_CONSTRUCTION_RESULTS.md`）
基线：`main@af90c20`（G4-B 合并后）
分支：`feat/g4c0-construction-design`
上游：G4-C 总控指令、G4-A 动态实体、G4-B 经济事务经验

本文件保留设计调查与裁定；实现细节、存档契约和九局结果见 `G4C_CONSTRUCTION_RESULTS.md`。

---

## 0. 结论摘要

| 项 | 建议 |
|---|---|
| 建材来源 | 放弃一次左侧倍率收益，获得固定 10 建材；不恢复 25% pending 转存 |
| 建设成本/容量 | 50 / 400；每阵营每局最多一座，摧毁后不可重建 |
| 账户 | 独立建材账户，不与储备余额兑换 |
| 建造收益 | 新增一个发射位置与生存冗余；不增加控制仓、不复制弹药 |
| 选址 | **主动选址（己方领土内）优先**；固定角点只作为测试/兜底 |
| 新实体 | 复用 `Turret` + `TurretRoster`；新增稳定 ID 5–8 |
| 存档 | 新 `entity_mode="construction"`，支持 4–8 个实体；已毁辅助塔记录保留 |
| 旧模式 | classic 4、multi 8、facility 6、fortress 8 全部不放宽 |
| 规模 | 约 930–1,330 行（含测试） |

---

## 1. 历史资产复核

### 1.1 当前主线已有的

| 资产 | 现状 | G4-C0 用法 |
|---|---|---|
| `ConstructionState.gd` | 独立账户、容量 400、成本 50、每阵营一座、`auxiliary_cell()`、`try_build()` 回调 | 复用账户与一次性资格；替换 pending 转存为固定建材收入 |
| `TurretRoster.gd` | 稳定 ID、`register()`、`live_ids()`、`next_live_turret()`、`restore_bindings()` | 直接复用；不新建第二套实体索引 |
| `GameRuntimeContext` | `multi_turret_lab`、`combat_turrets`、`selected_next_turret`、`last_dispatched_turret` | 新增 `construction_lab` 标志，复用多实体路由 |
| G4-A 设施创建 | `Turret.new()`、`setup()`、额外随机流、信号绑定、`TurretRoster.register()` | 复用创建顺序与绑定方式；不复用中立设施语义 |
| G4-B4 左门替换 | `reserve_income_mode`、`gate_hit`、满仓回退、`income_model` 存档 | 复用“左门换资源”的模式；建材账户独立，不共用储备状态 |
| 多实体存档 | `combat_entities`、`next_entity_id`、代表/路由/链接映射 | 扩展为 4–8 动态模式；旧模式保持固定 |

### 1.2 #43 / #45 / #68 的结论

| 来源 | 已验证能力 | 不直接搬回的部分 |
|---|---|---|
| #43 建设门（head `f09ccd1`） | 25% pending → 建材；50 建材建一座；主辅塔共享控制仓、轮流接手完整齐射；半血；旧弹可命中新塔；两塔全毁才淘汰；32 项测试 | 25% 转存已证明启动过晚；旧 `ConstructionState` 的槽位/目标字典与旧存档 |
| #45 可选落点（head `2832df5`） | 己方格选址；预览颜色/文字；鼠标左键确认、右键/Esc 取消；触屏双点按；确认时重新校验；44 项测试 | 旧 Main 的实验室入口、旧按钮/旧存档限制；不复制整段 Main |
| #68 整合候选（head `798ec2e`，仍 Open） | 建设、储备、设施、要塞、炮弹互撞的统一演示与存档证据 | #68 是宽范围集成 PR，不是建设系统基线；不合并、不复制其存档/路由 |

### 1.3 关键判断

- **建设不是“再给一份弹药”**：控制仓仍为 1，单轮火力总量不变；新塔只改变发射位置、射击路径和生存冗余。
- **动态实体数量是 G4-C 的真正新能力**：G4-A 是固定 6 实体，G2 是固定 8 实体；G4-C 首次需要 4–8 个合法记录。
- **旧建设实验没有正式存档**：G4-C0 必须补动态实体持久化，不能沿用“实验不存档”的临时做法。
- **不恢复 pending 转存**：G4-B 已证明该收入曲线后置；建设首轮直接复用“倍率换固定资源”。

---

## 2. 建材经济

### 2.1 候选规则

| 规则 | 首轮值 |
|---|---:|
| 单次建材 | 10 |
| 建设成本 | 50 |
| 容量 | 400 |
| 每阵营建设次数 | 1 |
| 摧毁后重建 | 不允许 |
| 建材与储备 | 独立账户，不兑换 |
| 收入方式 | 左侧倍率门在“建材模式”下改为固定建材；右侧发射门不变 |
| 满建材 | 回退正常倍率，不吞奖励 |

### 2.2 开关

建议复用 G4-B4 的每阵营开关，默认关闭；实验组打开。理由：

- 玩家需要明确选择“进攻”还是“积累建材”；
- 默认关闭不会改变经典节奏；
- 与 G4-B 的“明确切换发展方向”一致。

若总控希望建设模式始终采集，可以去掉开关，但会失去攻防切换，且玩家无法在需要火力时暂停积累。**这是待裁定产品规则，不在本阶段实现。**

**最终裁定：成功建设后自动关闭建材模式，禁用该阵营的建材开关和建设按钮。** 剩余建材保留但本局无消费途径；失败建设不改变开关、余额或资格。

### 2.3 合法性

- 储备关闭/建材模式关闭：左门正常倍率。
- 建材模式开启：左门命中 +10 建材，pending 不变，球回仓，不发射、不锁仓。
- 满 400：本次回退正常倍率。
- 干扰/损坏/淘汰/屏障/终局：不产生建材。
- 建材账户不读取、不写入 `ReserveEconomy`；两种模式不能在同一局同时启用。

---

## 3. 建造事务

### 3.1 前置条件

- 建设模式已启动，非终局、非恢复屏障、非暂停冻结。
- 阵营仍有存活炮台（未被淘汰）。
- `construction_state.auxiliary_id(faction) == 0`。
- 余额 ≥ 50。
- 选址合法（见 §4）。
- `TurretRoster` 仍有容量（本模式上限 8）。

### 3.2 事务顺序

建议改成“先计划、再创建、最后提交”，不再沿用 `try_build()` 先扣款再回调的写法：

1. **Plan**：只读检查全部前置条件，返回 cost/site/候选 ID；不扣款、不创建节点。
2. **Create**：
   - 取稳定 ID（见 §3.3）；
   - `Turret.new()`；**在 `add_child()` 之前**设置 `sweep_random = get_extra_turret_stream(id)`、`projectile_random = faction stream`；
   - `setup()`、半血、加入 `board_root`；
   - 注册进 `TurretRoster` 与 `combat_turrets`；
   - `set_all_turrets()`、绑定信号、更新 `BulletPool` 的 tracked targets。
3. **Commit**：扣 50 建材，写入 `auxiliary_ids[faction]`。
4. **失败回滚**：任何一步失败都释放节点、撤销 roster/combat/路由改动，余额与 `auxiliary_ids` 不变。

### 3.3 稳定 ID

- 主炮固定 1–4。
- 辅助塔按建造顺序取 5、6、7、8；**不复用已毁 ID**。
- 最终契约：实体 ID 连续为 1..N（4 ≤ N ≤ 8），`next_entity_id = N + 1`。
- 建造前读取 `TurretRoster.next_id()` 作为候选 ID；所有前置校验通过后再 `register()`。
- **不新增 `release_id()`**：失败的建造计划不产生实体身份；已正式建成的实体即使摧毁也永不释放历史 ID。
- 不新建第二套实体索引；所有身份仍以 `TurretRoster` 为权威。

### 3.4 不打断当前弹幕

- 建造允许在控制仓锁定时进行；新塔不加入当前已派发弹幕。
- 不改变 `chamber.linked_turret`、`locked_remaining`、`pending_count`。
- 下一次 `_on_chamber_release_requested()` 才可路由到新塔。
- 建造不增加控制仓、不增加弹药、不改变单轮总发数。

### 3.5 路由与代表

- 复用 `multi_turret_lab` 的轮转/切换/代表逻辑。
- `runtime.turrets[faction]` 仍指向当前代表（通常是主炮）；只有代表被毁才切换到存活塔。
- `_on_turret_destroyed()` 已在多实体模式下处理代表与 `linked_turret` 切换；G4-C 只需让 `construction_lab` 走同一路径。
- 所有存活塔被毁才淘汰；辅助塔被毁但主炮存活时，阵营继续。

---

## 4. 选址

### 4.1 固定角点 vs 主动选址

| 方案 | 优点 | 缺点 |
|---|---|---|
| 固定角点（`auxiliary_cell`） | 零 UI、可预测、测试简单 | 位置固定、可被敌方领土覆盖、策略性低；历史 #43 需要测试先改归属 |
| 主动选址（#45） | 玩家可选择己方地块、绕开拥堵、形成不同射击路径 | 需要预览/输入/触屏；需要实时重新校验；可能因领土缩小而无处可建 |

**建议：主动选址作为 G4-C 主方案；固定角点保留为测试/AI/无输入兜底。** 这符合总控“初步倾向己方领土内主动选址”的方向。

### 4.2 合法位置约束（候选）

- 格子在战场内。
- 锚点格 `owners[cell] == faction`。
- 炮塔中心距所有现有炮塔（含已毁残骸）≥ `2 * TURRET_RADIUS + 2`。
- 炮体不越界：中心到四边距离 ≥ `TURRET_RADIUS`。
- 炮口不越界：按默认“指向地图中心”的朝向和 ±50° 扫射范围，检查 `TURRET_RADIUS + 17` 处的两个极端出生点仍在战场内。
- 不机械要求距边界 35px；以炮体净空与实际扫射出生点为准。
- 不与要塞墙、设施锚点、建设预览重叠（G4-C0 无这些对象，但接口保留拒绝）。
- 只要求锚点格归属，不要求塔体覆盖的所有格都归属：格宽 13px、塔半径 18px，若要求 3×3 全归属会过度限制前期选址。**这是待裁定的边界。**

### 4.3 预览与输入

复用 #45 的 `ConstructionPreview` 思路，不新建大型热区系统：

- 鼠标移动更新预览格；
- 合法：绿色框 + “可建”；非法：红色框 + 原因（越界/非己方/太靠近炮塔/边缘）；
- 左键确认，右键/Esc 取消；
- 触屏第一次点按预览，第二次同格确认；
- 暂停、终局、淘汰、切换阵营时取消预览；
- 确认时按当前归属、间距、余额、建设次数重新校验。

---

## 5. 动态实体与存档契约

### 5.1 新模式

新增 `entity_mode = "construction"`，只允许：

- 4 个固定主炮（ID 1–4，阵营 = ID−1）；
- 0–4 个辅助炮塔（ID 5–8，按建造顺序）；
- 总实体数 4–8；
- 每阵营最多 1 个辅助塔记录。

### 5.2 保存字段

| 字段 | 内容 |
|---|---|
| `entity_mode` | `"construction"` |
| `combat_entities` | 4–8 行；包含已毁辅助塔 |
| `next_entity_id` | 连续契约：`N + 1`（4 ≤ N ≤ 8） |
| `representative_entity_ids` | 每阵营代表；有存活塔时必须指向存活塔 |
| `selected_next_turret` | 可选；必须引用同阵营实体 |
| `last_dispatched_turret` | 可选；必须引用同阵营实体 |
| `chamber_linked_turrets` | 0 或同阵营实体 |
| `construction_state` | `balances[4]`、`auxiliary_ids[4]`、`gate_enabled[4]`（必填） |

`construction_state.auxiliary_ids[faction]`：

- 0 = 未建设；
- 5–8 = 已建设实体 ID；
- 即使该实体已毁，也保留非零 ID；
- 必须与 `combat_entities` 中同阵营的辅助塔一致；
- 不允许重复 ID。

已毁辅助塔**不得 `queue_free()`**：只标记 `is_destroyed=true`、`health=0`，保留节点与 `combat_turrets` 记录，否则存档无法保留“已建设”事实。现有 `Turret._destroy()` 已经只标记不释放，直接沿用。

### 5.3 校验规则

- 主炮 1–4 必须存在且阵营匹配。
- 辅助塔 ID 只能 5–8；每阵营最多一个；总行数 4–8。
- 已毁辅助塔：`turret_destroyed=true`、`health=0`、burst 队列为 0。
- 存活辅助塔：`health>0`、`destroyed=false`。
- `next_entity_id == N + 1`（N 为实体数，4–8）；拒绝跳号、计数器回退。
- 有存活塔的阵营，代表必须是存活塔；全灭阵营可保留最后一座已毁代表。
- `chamber_linked_turrets` 必须引用同阵营实体；若引用已毁塔，控制仓不得处于锁定/非零弹幕。
- `construction_state` 与 `combat_entities` 必须互相一致；缺一拒绝。
- 已建阵营的 `gate_enabled` 必须为 false；不能恢复出仍在采集建材的非法状态。
- `construction` 模式不得带 `reserve_state`、`fortress`、facility 标记。
- 旧模式（classic 4、multi 8、facility 6、fortress 8）不放宽；`construction` 不能写入旧模式存档。

### 5.4 恢复顺序

1. `_start_game()` 创建 4 个主炮。
2. `_restore_combat_entities()` 扩展支持 `construction`：
   - 复用 1–4 主炮；
   - 为 5–8 创建节点（包括已毁塔），按保存 ID 注册；
   - 设置 `sweep_random = get_extra_turret_stream(id)`、`projectile_random = faction stream`；
   - 恢复 health/destroyed/rotation/burst；
   - `TurretRoster.restore_bindings(bindings, next_entity_id)`。
3. 恢复 `combat_turrets`、代表、`selected_next_turret`、`last_dispatched_turret`、`chamber_linked_turrets`。
4. 恢复 `construction_state`（余额、auxiliary_ids、gate）。
5. 设置 `construction_lab=true`、`multi_turret_lab=true`。
6. 不重放购买、不扣款、不重新随机创建；已毁塔仍占 ID，建设资格仍为 0。

---

## 6. 最小实现规模（估算）

| 模块 | 行数 |
|---|---:|
| `ConstructionState` 固定收入/计划-提交/账户 | 100–140 |
| `Main` 建造事务、选址、按钮/输入、路由接线 | 220–300 |
| `ConstructionPreview` | 70–90 |
| `ControlChamber` 左门建材分支 + Main 回调 | 60–90 |
| `SaveStateBuilder` / `SaveGameCodec` / `Main` 恢复 | 180–260 |
| 测试（账户、事务、选址、路由、动态存档） | 300–450 |
| 合计 | **930–1,330** |

不新建通用资源框架、不重写 `TurretRoster`、不重写旧模式存档。

---

## 7. 验收用例

1. 余额 49：建造失败，不扣款、不创建节点。
2. 余额 50：成功，扣 50，半血，位置等于选中格中心，ID=5。
3. 敌方格/越界/太靠近炮塔/边缘：失败，不扣款、无残留节点。
4. 同阵营第二次建造：失败；辅助塔被毁后仍失败。
5. 锁仓建造：当前 `linked_turret`、`locked_remaining`、`pending_count` 不变；下一轮可路由到新塔。
6. 单轮 100 火力：主炮+辅助塔合计仍 100，不复制弹药。
7. 建造前已存在的敌方子弹：能命中新塔（目标字典引用生效）。
8. 主炮被毁：代表与 `linked_turret` 切到存活辅助塔；阵营不淘汰。
9. 辅助塔被毁：主炮存活则继续；记录保留；不可重建。
10. 全部塔被毁：阵营淘汰，控制仓损坏。
11. 存档 4/5/6/7/8 实体：恢复后 ID、代表、路由、链接、余额、auxiliary_ids 一致。
12. 已毁辅助塔存档：恢复为 destroyed/health 0，仍占 ID，建设资格仍为 0。
13. 锁仓/弹幕中存档：恢复后 burst/队列/链接一致。
14. 旧模式哈希：classic/multi/facility/fortress/reserve 不受影响。
15. 建材收入：左门 +10、pending 不变、满仓回退倍率、干扰/屏障无收入。
16. 建材与储备独立：建造不改变储备余额，反之亦然；不能同局组合。
17. 选址预览：合法/非法颜色与文字；Esc/右键取消；触屏双点确认。
18. ID 不复用：5 号辅助塔被毁后，另一阵营建造得到 6 号。

---

## 8. 待总控裁定的产品规则

1. 建材模式是否每阵营独立开关、默认关闭？（建议：是）
2. 主动选址 vs 固定角点：是否确认主动选址为主、固定角点为测试兜底？（建议：主动）
3. 选址只要求锚点格归属，还是要求塔体覆盖格全部归属？（建议：锚点格）
4. 建造是否允许在锁仓期间进行？（建议：允许，不影响当前弹幕）
5. 辅助塔半血是否沿用历史规则，还是等资产复核后调整？（建议：先半血）
6. 建设按钮放 debug 面板还是复用 HUD 加球按钮？（建议：G4-C0 独立 debug 面板，不改正式 HUD）
7. 是否允许在已毁辅助塔残骸附近重建？（建议：不允许重建，但残骸保留占位）

---

## 9. 明确不做

- 不接储备经济、不做第四门、不做建材↔储备兑换。
- 不与设施、要塞、建造组合；不复制 #68 的宽范围整合。
- 不新增正式菜单入口、不新增阵营 AI、不启动 G4-D。
- 不重写旧 `TurretRoster`/`ControlChamber`/存档；只扩展 `construction` 模式。
- 不在本阶段实现生产代码；完成本文档后等待审查。

---

## 10. 裁定落地与实现状态

七项产品规则（D1–D7）已按总控裁定落地：

| 编号 | 裁定 | 实现 |
|---|---|---|
| D1 | 建材开关每阵营独立、默认关闭 | `ConstructionState.gate_enabled` + debug 面板 |
| D2 | 玩家主动选址 | `ConstructionPreview` + 鼠标/触屏输入 |
| D3 | 只要求锚点格属于己方 | `_construction_site_issue` |
| D4 | 锁仓期间可建造 | 建造不改 linked/pending/locked_remaining |
| D5 | 辅助炮台半血 | `ceil(main_max_health / 2)` |
| D6 | 独立 debug 面板 | `ConstructionLabPanel`，不占用加球按钮 |
| D7 | 每阵营一次，已毁保留记录 | `auxiliary_ids` + 实体记录保留 |

实现与设计的两处差异：

- **不新增 `allocate_id()` / `release_id()`**：读取 `next_id()` 作候选，校验后 `register()`；ID 连续 1..N，`next_entity_id = N+1`。
- **不重建 BulletPool 追踪**：新塔使用 `track_turret()`；只有初始化和恢复边界使用 `set_tracked_turrets()`。

实现结果、存档契约、跨进程证据和九局 C3 数据见 `G4C_CONSTRUCTION_RESULTS.md`。
