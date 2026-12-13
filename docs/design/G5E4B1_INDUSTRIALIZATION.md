# G5-E4-B1 全民工业化正式适配

状态: 实现 Draft
边界: 首版经典平原；沿用既有奖励与补偿规则；不调整经济参数

## 1. 规则身份

- 规则预设仍为 `dynamic`，事件身份新增 `industrialization`（版本 1）。
- 正式配置校验：
  - 地图：经典平原。
  - 领土：经典规则（首版不组合中立实验）。
  - 时间：260 秒预告（15600）、270 秒触发（16200）。
  - 宽度：不适用，必须为 0。
- 正式配置通过 `FormalMatchConfig` 装配；实验室入口 `enable_industrialization_event()` 的 formal 保护保持原样。

## 2. 装配与运行

- `Main.start_formal_match()` 按 `event_id` 分派：中央崩塌走原入口，工业化走 `_enable_formal_industrialization()`。
- 正式路径只接受已验证的配置与冻结窗口；不直接解除实验室限制。
- 奖励沿用 `GlobalPhaseEvent` + `ControlChamber.grant_event_ball()`：
  - 存活阵营 +1 控制球。
  - 锁定 → 排队，满球 → 满球补偿（pending +10），控制仓损毁 → blocked。
  - 实际到账数量写入 `actual_amount`。
- 战报沿用 D1 记录层：`event_preview`、`event_apply`、`event_reward`（含实际数量）。
- 战报摘要继续覆盖开局、每 30 秒、终局。

## 3. 存档与恢复

- 正式工业化的实时状态保存在现有 `global_event` 块，不新增存档块或版本。
- Codec 与恢复路径共用 `FormalMatchConfig.check_live_event_state()`：
  - 动态 + 工业化：`global_event` 必须存在、enabled、身份/版本/窗口一致。
  - 中央崩塌存档不得携带 enabled 的工业化块；工业化存档不得携带中央崩塌块。
  - 标准战争仍拒绝 enabled 的实验事件。
- 恢复后事件不重复触发；奖励不重复发放；同 tick 摘要去重。

## 4. 拒绝路径

- 非经典平原地地图、非经典领土、错误时间、非零宽度、错误版本、未知事件身份。
- 动态存档缺 `global_event`、事件未启用、窗口不一致。
- 中央崩塌与工业化状态块同时出现。

## 5. 验收

- `IndustrializationFormalTestRunner`：
  - 配置接受与拒绝矩阵。
  - 正式启动、事件装配、同种子重开。
  - 260 秒预告、270 秒触发；预告前保存/继续；触发后保存/继续。
  - 锁定排队、实际到账、存活阵营过滤。
  - 战报事实（预告/生效/奖励与数量）。
  - 触发后不重复 apply。
- 真实窗口：`e4b1_preview.png`、`e4b1_apply.png`、`e4b1_review.png`。
- 全量 suite 与经典 10800 tick 确定性不变。

## 6. 不做

- 不调整奖励数值、满球补偿、锁仓规则或经济参数。
- 不重跑旧自然策略矩阵。
- 不把工业化加入玩家默认事件池；E4-C 统一处理。
- 不新增地图、事件类型或存档版本。
