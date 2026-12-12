# G5-E2-A 中央十字崩塌（受控实验）

前置: G5-C1/C2 中立领土契约已合入 main；E2-A 只做经典平原 + `neutral_experiment` 的受控实验
边界: 不伤害炮台、不改变炮台归属、不破坏墙体、不开启工业化或引力；不进入正式事件池

---

## 0. 首版参数（2026-12-12 总控裁定）

| 参数 | 首版候选 |
|---|---|
| 地图 | 经典平原 40×40 |
| 领土规则 | `neutral_experiment` |
| 预告 | 350 秒（tick 21000） |
| 触发 | 360 秒（tick 21600） |
| 区域 | 贯穿地图的中央十字，横纵等宽 |
| 宽度 | 6 格（约边长 15%，取最近合法偶数） |
| 理论格数 | 444 格，占全图 27.75% |
| 灰格 | 永久存在，直到被普通炮弹或幸运爆炸重新占领 |
| 炮台/墙体 | 不改变归属、生命或墙体状态 |
| 工业化/引力 | 关闭 |

宽度不是固定 6：规则为 `w = 2 * round_half_up(0.075 * N)`，再夹在 `[2, N-2]`。因此 20→4、30→4、40→6、50→8、60→10。网格必须为偶数，保证横纵带严格以几何中心对称。

## 1. 区域几何

- 两条带都从 `start = (N - w) / 2` 开始，横带占 `x ∈ [start, start+w)` 的全部 `y`，纵带占 `y ∈ [start, start+w)` 的全部 `x`；
- 满足水平镜像、垂直镜像与 90° 旋转对称；
- 不根据阵营排名、随机数或事件结果改变形状；
- 面积公式 `2*w*N - w*w`，交点只计算一次；
- 首版没有炮台保护区，`excluded_cells = 0` 必须显式写入存档；未来若加入保护区，必须记录实际排除格数，且不得只保护某一方。

## 2. 事务与顺序

- 触发时只调用 `Battlefield.neutralize_region(cells)`；
- 该函数先完整校验所有格，再按稳定顺序提交；任一非法格导致整次事务返回 0，owner 网格与计数不变；
- 事件在 `_physics_process` 的观察钩子内、`match_tick` 自增前触发，因此触发 tick 固定；
- 事件只改 owner，不消耗炮弹、不伤害炮台、不写入随机流；
- 同一 tick 内不会重复执行；触发后 `triggered=true`，后续 tick 不再中立化。

## 3. 存档与恢复

需要持久化：

- `event_id=central_cross_collapse`、`version`；
- `width`、`preview_tick`、`apply_tick`；
- `announced`、`triggered`、`applied_tick`、`changed_cells`；
- `excluded_cells`、`region_cells`。

owner 网格仍由现有 `owners` 字段保存。恢复时：

- 只接受经典平原 + `neutral_experiment`；
- 宽度必须为合法偶数，`region_cells` 必须等于面积公式；
- 未触发时 `applied_tick=-1`、`changed_cells=0`；
- 已触发时 `applied_tick >= apply_tick`、`0 < changed_cells <= region_cells`；
- 恢复后不得再次中立化；事件身份或参数不一致时拒绝恢复，不静默降级。

## 4. 验收

受控测试 `CentralCollapseTestRunner`：

- 20/30/40/50/60 的宽度推导与面积；
- 40×40 十字 444 格、无重复、横纵带完整、水平/垂直/90° 对称；
- 原子事务成功与非法格回滚；
- 预告前不触发、触发 tick 精确、触发后不重复；
- 触发前存档恢复后仍待触发；触发后存档恢复保持已触发；
- 篡改宽度、领土规则或触发时刻被 Codec 拒绝。

跨进程 `central_collapse_cross_process.gd`：

- 进程 A 在触发前保存；进程 B 冷启动后只在配置 tick 触发一次，20×20 受控夹具中立化 144 格。

## 5. 自然对照（本轮）

固定四种既有配置（P / R1 / R2 / D），只做事件开/关对照，不调 AI 权重、价格或 Profile 2。记录：

- 各阵营触发瞬间领土损失；
- 30/60/120 秒重占格数；
- 实际发射与炮台存活；
- 中央区域空间连通性；
- 自然终局。

工业化和引力关闭。若自然对照显示 6 格仍不足以改变中后期战局，再评估 8 格重度灾变；本轮不扩大矩阵。

## 6. 不做

- 多中心、旋涡、排斥、环形等其它形态；
- 动态宽度或按阵营调整形状；
- 事件组合（设施/堡垒/工业化/引力）；
- LLM 决策或 AI 权重重训。

## 7. 工程收口（2026-12-12）

- 一次性：重复调用启用入口返回 false；已存在事件不被替换。
- 合法零格变化：目标已全部中立时 `changed=0` 且 `triggered=true`，该状态允许存档。
- 事务失败：非法 owner 或返回格数不符时置 `failed=true`，不写 `triggered`，不再重试；`failed` 状态禁止存档。
- `SaveGameCodec` 与 `CentralCollapseEvent.import_state` 共用 `validate_state()`，统一宽度、面积、`excluded_cells=0`、announced/triggered/applied_tick 与存档 tick 的关系。
- 时间契约：存档 tick 超过预告 tick 时必须已 announced；triggered 必须 announced 且 `applied_tick ∈ [apply_tick, save_tick]`；未触发时 `applied_tick=-1`、`changed=0` 且存档 tick 不得超过 apply。
- 暂停、单步、恢复屏障：事件只在非暂停、非游戏结束、非恢复屏障的物理步触发；单步只推进一个 tick。
- 与工业化互斥：任一方启用后另一方返回 false。
- 宽度注释与测试一致：60 格地图对应 10 格，不是 8 格。
