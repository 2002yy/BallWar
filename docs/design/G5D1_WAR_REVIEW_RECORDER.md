# G5-D1 战争回顾记录层

状态: 实现 Draft
边界: 只读记录器，不重构权威模拟，不保存完整逐 tick 历史

## 1. 目标

在实际事务发生时记录一条可追溯的时间轴，给玩家和调试提供“战争为什么转折”的事实依据。首版只记录事实，不自动编造因果。

## 2. 结构

`WarReviewRecorder` 是一个独立的 `RefCounted` 账本：

- `records`: 有序记录数组，每条含 `order`、权威 `tick`、`second`、`kind`、`faction`、稳定 `entity_id`、`detail`、`payload`。
- `order` 单调递增，保证同一 tick 内按事务发生顺序排列，不依赖容器遍历顺序。
- 每 30 秒（1800 tick）追加一条 `summary`：领土、总生命、存活炮台、领先者、活跃炮弹。
- 记录上限 `MAX_RECORDS = 240`；超限时从最旧的普通记录开始删除，关键事务永不删除。
- 关键类型：`buy_ball`、`buy_blast`、`build`、`facility_claim`、`turret_destroyed`、`event_preview`、`event_apply`、`elimination`、`end`。

## 3. 接入点

只记录成功事务：

| 节点 | 来源 |
|---|---|
| 付费加球 | `_buy_add_ball()` 成功后，记录实际费用与球数 |
| 幸运爆炸 | `_buy_lucky_blast()` 成功后，记录费用与夺取格数 |
| 辅助炮台建设 | `_try_build_auxiliary()` 提交成功后，记录实体 ID 与格子 |
| 中立设施占领 | `_on_neutral_claim_requested()` 成功后，记录设施实体 ID |
| 炮台损毁 | `_on_turret_destroyed()`，记录实体 ID、是否代表炮台、是否淘汰 |
| 阵营淘汰 | 同一次损毁事务内，`eliminated` 为真时追加 |
| 事件预告/生效 | 中央崩塌、引力透镜、工业化的状态转换 |
| 终局 | `_check_winner()` 的胜者/平局 |

失败或未暴露的事件不写成成功；没有发生的事务不补造。

## 4. 存档

- 存档新增 `war_review` 块；记录器关闭时写空字典。
- 旧存档没有该块：恢复后记录器保持关闭，不补造过去历史。
- 恢复时 `import_state()` 替换账本并继续 `order` 计数；恢复期间不重复记录已经发生的节点。
- Codec 用 `WarReviewRecorder.validate_state()` 校验版本、记录类型、`order` 单调、计数器；损坏块拒绝恢复。

## 5. 只读与确定性

- 记录器不拥有领土、经济、实体或随机流；不调用任何 RNG。
- 开关只影响账本自身；同一 seed 的模拟指纹必须一致。
- 验收入口：`WarReviewRecorder.text_timeline()` 输出 `mm:ss faction kind detail` 文本时间轴。
- 最终视觉交给 V07；本层不制作美术。

## 6. 验收

- `WarReviewTestRunner`：顺序、压缩、关键事务保留、导出/导入、损坏输入拒绝、文本时间轴。
- `war_review_probe.gd`：同一 seed 下记录器关/开两次运行，101 个 tick 采样指纹全部一致；开启时输出真实建设与 30 秒摘要。
- 默认关闭；不影响标准战争、经典 10800 tick 确定性。
- 长局压缩只删除普通摘要，关键事务保留。

## 7. 不做

- 不保存完整逐 tick 历史。
- 不重写 `BattleTelemetry`。
- 不自动生成因果结论。
- 不改模拟物理尺寸、规则或胜负判定。

## 8. 限制

- 开关对照使用 101 个 tick 的采样指纹（owners、炮台生命、控制球、活动炮弹），不是完整 determinism trace；完整 10800 tick 确定性只在记录器关闭时验证。
- 跨进程验收只覆盖一个 fixture 节点与一次保存/恢复，不覆盖所有事务类型。
- 文本时间轴是验收入口，不是最终 UI；视觉与交互由 V07 负责。
- 长局压缩删除最旧的普通摘要，保留关键事务；没有把旧摘要合并成更粗的区间摘要。
