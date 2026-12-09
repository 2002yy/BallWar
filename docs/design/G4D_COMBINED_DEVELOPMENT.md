# G4-D1/D2/D3：综合发展模式的实现契约

基线：`main@16c2461`（G4-C 合并后）
设计上游：`docs/design/G4D0_DEVELOPMENT_STRATEGY.md` + 总控八项裁定
分支：`feat/g4d0-development-strategy-design`

本文件记录已实施的代码结构、状态权威、存档契约与测试覆盖。实验数据在
`_G0_acceptance/G4D_REPORT.md` 与 `_G0_acceptance/g4d3/`。

---

## 1. 唯一权威状态

`DevelopmentState`（`scripts/DevelopmentState.gd`）每阵营只保存一个方向：

```text
0 PRODUCTION   左门正常倍率
1 RESERVE      左门固定 +10 储备
2 CONSTRUCTION 左门固定 +10 建材
```

- `mode(faction)` 是唯一读取入口。
- `set_mode()` 只拒绝越界与“已建设后进入 CONSTRUCTION”。
- 两个账户 `reserve`（ReserveEconomy）与 `construction`（ConstructionState）
  独立存在，不兑换；`development_state` 是它们唯一的存档出口。
- `runtime.reserve_lab` / `runtime.construction_lab` 在综合模式下保持 false，
  不会出现“两个实验开关同时打开”的状态。

### 1.1 派生布尔值

`ControlChamber.reserve_enabled` 与 `construction_materials_enabled` 仍保留，
用于左门分支、绘制与物理复用；它们只能由 `Main._apply_development_derived()`
从 `DevelopmentState.mode()` 同步派生。

`ControlChamber.set_development_mode_flags(reserve_on, construction_on)`
一次写入两个标志，避免出现两个经济同时为真的中间帧。旧实验模式仍然直接
调用各自的 setter，行为未变。

### 1.2 入口分派

`Main` 的 `_active_reserve_economy()` / `_active_construction()` 在综合模式下
返回 `DevelopmentState` 内的账户，其余模式返回原来的独立实验账户。左门结算、
购买资格、建设资格、存档接线全部走这两个入口，不再叠加新的布尔判断。

---

## 2. 切换契约

`Main.set_development_mode(faction_id, target)`：

| 条件 | 结果 |
|---|---|
| 非综合模式 / 非法阵营或方向 | 拒绝 |
| 暂停、恢复屏障 | 拒绝 |
| 终局 | 拒绝 |
| 阵营已被淘汰（控制仓损坏） | 拒绝 |
| 已建设后进入 CONSTRUCTION | 拒绝 |
| 锁仓期间 | 允许 |
| 离开 CONSTRUCTION | 取消该阵营的选址预览 |
| 成功 | 立即影响下一次尚未结算的落门 |

- 不追溯已经发生的落门。
- 不改变 pending、当前弹幕、锁仓状态或控制球数量。
- 余额原样保留，不转换、不退款。
- 无冷却、无手续费。
- 成功建设的事务内部直接回到 PRODUCTION，不受“控制仓损坏/冻结”的公开切换
  守卫影响：这一步属于已提交建造事务的收尾，若被拒绝会留下“已建仍在建设”
  的矛盾状态。

---

## 3. 左门与购买

| 行为 | PRODUCTION | RESERVE | CONSTRUCTION |
|---|---|---|---|
| 左门倍率 | ✓ | — | — |
| 左门 +10 储备 | — | ✓ | — |
| 左门 +10 建材 | — | — | ✓ |
| 主动免费加球 | — | — | — |
| 付费加球 50 | — | ✓ | — |
| 幸运爆炸 100 | — | ✓ | — |
| 建设 50 建材 | — | — | ✓ |
| 随机事件赠球 | ✓ | ✓ | ✓ |
| 正常发射 | ✓ | ✓ | ✓ |

- `Main._add_ball_to_chamber()` 在综合模式下直接返回，HUD 加球按钮显示“储备”
  并锁定；切换到 PRODUCTION 也不能绕过价格。
- 满仓：`claim_multiplier_reserve/materials` 返回 0，左门回退到倍率结算，
  与 G4-B/G4-C 原契约一致。
- 购买/建设失败不改变方向、余额、资格或额外随机流。
- 随机事件仍走 `ControlChamber.add_control_ball_from_event()`，未改。

---

## 4. 组合存档

```text
entity_mode = "construction"      # 只表示 4–8 动态实体形状
economy_mode = "development"
development_state = {
  modes: [4] 0/1/2
  reserve_balances: [4] 0..400
  material_balances: [4] 0..400
  auxiliary_ids: [4] 0 或 5..8
  blast_state: 十进制有符号 64 位字符串
}
```

- 固定半价储备与倍率替代收入模型，不读取历史 pending 转存模式。
- `gate_enabled` 等旧开关不落盘，恢复时由 `modes` 派生。
- 缓冲/建材余额、辅助塔 id 与 `combat_entities` 双向一致。
- 已建阵营的 mode 不得为 CONSTRUCTION（即使辅助塔已毁）。
- 不写 `reserve_state` / `construction_state`；同时出现即拒绝。
- 实体 ID 连续 1..N（4≤N≤8），`next_entity_id=N+1`，辅助塔半血。
- 已毁辅助塔保留 ID、destroyed、health 0、burst 0。
- 旧 reserve / construction / facility / fortress 存档不迁移、不放宽。

### 4.1 恢复顺序

1. `_restore_combat_entities()` 按 `entity_mode="construction"` 恢复 4–8 实体。
2. `_restore_development_state()` 导入唯一经济块，校验 aux 与稳定 ID。
3. 绑定两个账户回调，按 mode 派生控制仓标志。
4. `_apply_saved_state()` 恢复控制仓、炮弹、事件与终局状态。
5. 不重放购买、建设、落门或随机抽签。

`_restore_extra_entities()` 先看 `economy_mode`：`development` 走组合恢复，
否则走旧 construction 恢复；两者互斥。

---

## 5. 代码地图

| 文件 | 变更 |
|---|---|
| `scripts/DevelopmentState.gd` | 新增：唯一方向 + 两账户 + 组合导出/导入 |
| `scripts/GameRuntimeContext.gd` | `development_lab` / `development`，reset 清理 |
| `scripts/ControlChamber.gd` | `set_development_mode_flags()` 原子派生 |
| `scripts/Main.gd` | 启动入口 F12、方向切换、左门/购买/建设分派、组合存档与恢复、恢复炮弹使用 `combat_turrets` 目标集 |
| `scripts/DevelopmentLabPanel.gd` | 新增 debug 面板：方向、两余额、购买、建设 |
| `scripts/SaveStateBuilder.gd` | 输出 `economy_mode=development` + `development_state` |
| `scripts/SaveGameCodec.gd` | 组合经济块校验；旧契约保持 |
| `scripts/tests/DevelopmentTestRunner.gd` | 新增：165 项检查 |
| `tools/tests/development_natural.gd` | 新增：12 局混合策略探针 |

---

## 6. 测试覆盖（DevelopmentTestRunner，181 checks）

- 默认生产；三方向互斥；左门一次只结算一种收益。
- RESERVE/CONSTRUCTION 满仓回退倍率；jam 不产出。
- 免费加球在三种方向都关闭；HUD 在 RESERVE 走付费购买，PRODUCTION/CONSTRUCTION 拒绝。
- 付费加球/爆炸仅 RESERVE。
- 锁仓期间切换不改变 pending/弹幕/球数；余额跨方向保留。
- 暂停、恢复屏障、终局、淘汰拒绝切换；离开建设取消预览。
- 建设扣 50、辅助塔稳定 ID 5、半血、成功建设自动回生产。
- 已建（含已毁）永久禁止再次进入建设；越权建设不扣费。
- 连续切换不复制奖励；生产/储备/建设互不串账。
- 组合存档：方向、两账户、aux、blast 状态、5 实体、next id 全部恢复。
- 非法 mode / 余额溢出 / 非文本 blast / 重复块 / 已建仍在建设 / 孤儿 aux /
  缺失块 / classic 实体形状全部拒绝。
- 恢复后真实落门仍只结算一个方向；锁仓与在途弹幕继续。
- 在途敌弹保存后冷恢复，必须命中非代表辅助塔：扣血 1、炮弹回收，旧目标集实现会失败。
- 跨进程：`save_cross_process.sh` 在组合模式下 `SIMULATION HASHES MATCH`；存档切点保留
  红方 CONSTRUCTION（建材 60），续跑后合法建设（aux 6）、建材 60→10、自动回生产，
  两进程完全一致。
- 专用跨进程炮弹回归：`development_bullet_cross_process.gd` 保存 16px 外的敌弹，
  冷启动后续跑命中辅助塔 5、扣血、回收，两进程均 exit 0。
- 经典 10800 tick 哈希一致。

---

## 7. 明确不做

- 不实现阵营 AI、正式菜单、设施/要塞/炮弹互撞、特殊弹种。
- 不新增货币、道具、第二座辅助塔、自动修复。
- 不调 G4-B/G4-C 收益、价格、血量、容量。
