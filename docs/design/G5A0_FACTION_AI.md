# G5-A0：阵营 AI 设计调查

状态：**设计已通过（六项裁定 + 四项源码修正）；G5-A1 观测基础已实现**
基线：`main@159ebc4`（G4-E 收口 + G5 路线合并）
设计分支：`design/g5a0-faction-ai`（PR #91，保持 Draft）
A1 实现分支：`feat/g5a1-battle-observation`
范围：AI 权限、战况观测、决策模型、确定性与存档、验收方案。
本文保留设计全文；第 12 节记录 G5-A1 实际生效的契约与实现证据。

---

## 0. 总控裁定（覆盖原文中的建议值）

| 编号 | 问题 | 裁定 |
|---|---|---|
| 1 | 首版性格数量 | 四种：强攻、经济、爆破、防御；扩张/均衡后置 |
| 2 | 目标维持与切换 | 决策间隔 60 tick、最短维持 300 tick、切换阈值 +15%，作为候选初值 |
| 3 | 沙盒控制权 | 逐阵营 HUMAN/AI；SCRIPT 保留给实验工具；本轮只冻结底层契约 |
| 4 | AI 权重 | 代码常量 + `profile_version`，暂不使用外部配置 |
| 5 | 完整对局样本 | 首轮 8 局，最长观察 900 秒 |
| 6 | 旧档无 `ai_state` | 恢复为 SCRIPT，不自动启用任何新策略 |

源码审查另确认四项必须修正：

1. **历史不可重建**：当前领土相同的两个阵营可能一个在扩张、一个在溃败。
   AI 使用的最近 30 秒领土/发射差值必须精确持久化。
2. **权威 tick**：现有整数 tick 依附 `dev_speed.clock`，不能作为正式 AI 时钟；
   需要由正常模拟步进驱动的对局级 tick。
3. **发射统计**：`Turret.shots_fired_total` 是非持久化遥测，不能作为跨进程 AI 累计量；
   只统计“实际成功生成的炮弹”，并持久化。
4. **选址不能精确又免扫描**：首版改为 UNKNOWN / AVAILABLE / UNAVAILABLE 三态，
   只有真正准备建设时才做一次确定性选址。

此外，长期目标合并为四个：PRODUCE、INVEST_BALL、USE_BLAST、BUILD_AUXILIARY。

---

## 1. 结论摘要

| 项 | 建议 |
|---|---|
| AI 权限 | 与玩家完全相同；只调用现有事务入口，不直接改余额/领土/炮台 |
| 观测层 | 新增只读 `BattleSnapshot` + 有界历史；AI、HUD、战报共用 |
| 决策 | 长期目标与当前行动分离；效用评分 + 维持/切换阈值 |
| 目标 | 生产、积累储备买加球、积累储备买爆炸、积累建材建塔 |
| 性格 | 强攻、经济、爆破、防御；只改偏好权重，无隐藏加成 |
| 时钟 | 固定模拟 tick（60/s），不依赖墙钟/FPS/渲染回调 |
| 存档 | 显式保存控制器、性格、当前目标、目标开始 tick、上次决策 tick、版本 |
| 对照 | 保留固定 P/R1/R2/D；四性格必须产生可观察差异 |
| 终局 | 600–900 秒完整局；未结束如实报告，不制造胜者 |

---

## 2. 现有源码接缝

### 2.1 AI 可调用的合法事务入口

| 行动 | 现有入口 | 现有约束 |
|---|---|---|
| 切换发展方向 | `Main.set_development_mode(faction, mode)` | 非终局/非冻结；控制仓未损坏；已建阵营禁止再进 CONSTRUCTION |
| 购买加球 | `Main._buy_add_ball(faction)` | 仅 RESERVE；`_reserve_add_ball_block` 检查终局/屏障/冻结/损坏/卡阻/满球；扣储备 |
| 购买爆炸 | `Main._buy_lucky_blast(faction)` | 仅 RESERVE；候选格非空；扣储备；使用 `ReserveEconomy` 的爆炸 RNG |
| 建设辅助塔 | `Main._try_build_auxiliary(faction, cell)` | 仅 CONSTRUCTION；材料 ≥ 50；选址合法；实体/ID/账户事务；成功后自动回生产 |
| 选择下一发射炮台 | `Main._switch_next_turret(faction)` | 多实体 lab；存活炮台 ≥ 2；只改 `selected_next_turret` |
| 维持计划 | 无操作 | 不改变任何状态 |

AI 不应新增“直接加钱/加球/改领土”的接口。所有行动必须走上述入口，失败时保持原状态。

### 2.2 状态与实体的只读来源

| 模块 | 可读内容 |
|---|---|
| `DevelopmentState` | `mode(faction)`、`reserve_balance`、`material_balance`、`auxiliary_id`、价格 |
| `ReserveEconomy` | 余额、加球/爆炸价格、爆炸 RNG 状态（只读/存档） |
| `ConstructionState` | 建材余额、辅助塔稳定 ID |
| `TurretRoster` | `live_ids(faction)`、`entity(id)`、`next_live_turret`、`id_of` |
| `ControlChamber` | 球数、pending、锁定/卡阻/损坏、linked turret |
| `Battlefield` | 领土计数/归属、地图尺寸、墙体/设施（只读） |
| `MatchClock` | `TICKS_PER_SECOND=60`、`STEP_SECONDS=1/60` |
| `EventRouletteController` | 事件历史、当前事件状态 |
| `MatchRandom` | 各阵营/用途的随机流（AI 不应新建独立流） |

### 2.3 现有遥测与探针

- `tools/tests/development_natural.gd` 已记录：领土曲线、发射曲线、控制球曲线、首购/首建、淘汰、
  辅助塔位置/发射、爆炸位置/保留。
- `EventRouletteController.event_history` 有有界事件日志（上限约 24 条）。
- HUD 已有领土比例、球数、pending、炮台状态。
- 这些是实验探针，不应整包带入生产；G5-A0 只抽取“AI/HUD/战报都需要”的最小快照。

---

## 3. 战况观测层

### 3.1 只读快照

G5-A1 已实现 `BattleSnapshot`（RefCounted，纯数据）。每次消费方需要时构建一次，
不持有任何节点引用：

```text
tick: int
grid_size / total_cells
is_game_over: bool
history_points / history_window_ticks / history_full
factions[4] = {
  alive / live_turrets
  primary_id / primary_health / primary_max_health
  health_total
  aux_id / aux_health / aux_max_health
  territory_cells / territory_ratio
  territory_delta / territory_delta_ok / territory_delta_full
  control_balls / pending / locked / jammed / chamber_damaged
  mode / reserve / materials / add_ball_price / lucky_blast_price
  shots_total / shots_delta / shots_delta_ok / shots_delta_full
  buildable: UNKNOWN | AVAILABLE | UNAVAILABLE
}
```

A1 尚未加入 `controller/personality`：它们属于 A2/A3 的 `ai_state`，现在写入快照
等于凭空发明“谁在控制”，本轮不伪造。
```

约束：

- 快照只含值，不持有 Turret/Chamber 节点引用；AI 不能借快照修改世界。
- 不保存完整 `owners` 网格；领土变化用计数/边界数量或低分辨率摘要。
- `buildable` 是三态探针缓存，不是精确数量。只有真正准备建设时才做一次确定性选址；
  建成、切换方向、恢复存档后都回到 UNKNOWN。
- 历史窗口有界；超出后丢最旧样本，内存上限固定。
- 发射统计只统计实际成功生成的炮弹：`BulletPool.spawn_bullet` 接受成功后回调；
  恢复炮弹走 `spawn_bullet_from_state`，不计入。
- 快照对外只返回值副本；消费方修改快照不会反向影响观测层或另一个消费方。

### 3.2 消费方

| 消费方 | 用途 |
|---|---|
| AI | 目标评分、紧急中止、购买/建设资格判断 |
| HUD | 当前领土/球数/资源/炮台状态 |
| 战报 | 领土曲线、事件时间线、重大转折 |
| 测试 | 固定种子对照、行为差异统计 |

观测层是只读的；写入仍由 Main/账户/实体事务完成。

---

## 4. 决策模型

### 4.1 长期目标与当前行动分离

单纯“当前可执行行动里选最高分”会让余额为 0 的阵营永远不选储备，从而永远买不起。
因此 AI 需要：

```text
Goal:
  PRODUCE             正常倍率
  INVEST_BALL         储备模式，攒本局实际加球价，然后购买
  USE_BLAST           储备模式，攒本局实际爆炸价，然后使用
  BUILD_AUXILIARY     建设模式，攒 50 建材，然后选址建塔
```

当前行动由目标派生：

- 余额不足 → 切到对应积累模式并等待。
- 余额足够且资格合法 → 执行购买/建设。
- 购买/建设完成 → 重新评分，而不是固定回生产。
- 目标不可达（已建、已淘汰、无合法选址）→ 退出并重新评分。

### 4.2 效用评分

每个目标一个分数，由基础价值 × 性格权重 × 局势修正：

| 目标 | 基础价值来源 | 局势修正 |
|---|---|---|
| PRODUCE | 当前 pending、发射速度、领土压力 | 濒危时提高 |
| INVEST_BALL | 球数缺口、剩余时间、经济性格 | 高压/濒危时降低 |
| USE_BLAST | 敌方领土集中度、自己边境压力 | 领先时降低 |
| BUILD_AUXILIARY | 主炮 HP、存活塔数、已有 aux | 炮台危险时提高 |

评分只在可执行目标之间比较（先排除不可达目标），数值有限、非负、口径统一；
价格必须读取本局实际值，不能在策略里写死 80/70。
评分公式是设计占位，不在此冻结数值。

### 4.3 决策节流

- 每 60 模拟 tick（1 秒）评估一次；不在每帧评分。
- 目标最短维持 300 tick（5 秒）；新目标需高出当前目标 15% 才切换。
- 紧急中止可以绕过最短维持时间。
- 购买/建设失败后：记录失败原因，有界退避，再重新评分；不无限重试同一非法行动。
- 同一快照、分别规划、固定顺序提交；提交时重新验证当前资格。
- 同分处理：固定行动顺序 + 阵营 id；不使用随机数。
- 每次决策最多完成一次付费购买或建设。

### 4.4 四种首版性格

| 性格 | 偏好 | 动态 |
|---|---|---|
| 强攻 | PRODUCE 高权重 | 局势稳定后也可少量投资 |
| 经济 | INVEST_BALL 高权重 | 高压时停止积累 |
| 爆破 | USE_BLAST 高权重 | 领先时转回生产 |
| 防御 | BUILD_AUXILIARY 高权重 | 建成后重新评分 |

性格偏好必须有实际影响力，不能只加 5% 权重走过场；但也不得通过隐藏资源、
额外生命或额外伤害伪造差异。

---

## 5. 控制权与人类/AI 归属

建议在 runtime 增加每阵营控制器：

```text
controller_kind[4]: HUMAN | AI | SCRIPT
```

- 一个阵营同一时间只有一个控制者；HUD/输入只允许操作 HUMAN 阵营。
- 指挥模式：玩家只控制己方；其他阵营由 AI/脚本控制。
- 沙盒：允许逐阵营切换 HUMAN/AI/SCRIPT。
- 固定 P/R1/R2/D 继续作为 SCRIPT 对照。
- 旧存档没有控制器字段 → 恢复为 SCRIPT（历史行为），不能静默变成 AI。

---

## 6. 确定性与存档

### 6.1 时钟与顺序

- 决策与采样使用对局级权威整数 `Main.match_tick`，由正常模拟步进驱动。
- 暂停、恢复屏障、终局不推进；单步与倍速按实际模拟步推进。
- 快照代表“已完成的 `match_tick` 步”的世界状态；Main 先于子节点回调，
  因此采样点在主循环开头、`match_tick` 尚未自增的边界上。
- 采样固定在 `match_tick % 60 == 0`，锚定对局起点；恢复后相位不变。
- 每 tick 按阵营 0→3 顺序处理 AI；同一阵营内行动按固定枚举顺序。
- 所有平局用固定顺序/阵营 id 解决；不使用未存档随机流。
- 购买爆炸仍使用 `ReserveEconomy` 的爆炸 RNG；AI 不额外抽取随机数。

### 6.2 存档字段

AI 决策使用的观测窗口是模拟状态，必须精确持久化。实施拆成两个块：

```text
match_tick: int                      # 载荷顶层；旧档缺失时按 elapsed 推导一次
battle_telemetry = {
  version: 1
  tick: int                          # 保存时的权威 tick
  last_sampled_tick: int
  history_floor_tick: int            # 观测从哪一刻起是连续的
  production_shots: [4]              # 实际成功生成炮弹的累计量
  samples: [31] = {tick, territory[4], shots[4]}
}
```

后续 A2/A3 才增加 `ai_state`：

```text
ai_state = {
  version: 1
  controller_kind: [4] 0..2
  personality: [4] 0..3
  goal: [4] 0..3          # PRODUCE/INVEST_BALL/USE_BLAST/BUILD_AUXILIARY
  goal_started_tick: [4]
  last_decision_tick: [4]
  last_failed_action: [4] 0..N
  retry_after_tick: [4]   # 有界失败退避
  profile_version: 1
}
```

- 历史窗口**不能**由当前状态重建：领土相同的两个阵营可能一个在扩张、一个在溃败。
- `profile_version` 绑定权重表；权重改动必须提升版本，旧存档按旧版本解释或明确拒绝。
- 必须保存当前目标与计时器，不能只恢复 `development_mode`；否则续局会丢失“正在攒 80 买球”的计划。
- 采样窗口只保留 31 点；完整战报历史另做（G5-D），不参与 AI 评分。
- 旧档没有 `battle_telemetry`/`ai_state` 时，从恢复时刻重新观测并恢复为 SCRIPT，
  不伪造前史、不自动启用 AI。

### 6.3 与现有 `development_state` 的关系

现有字段（modes、两余额、aux ids、blast state、两价格）仍是经济权威。
`ai_state` 只描述“谁在控制、想做什么”，不复制余额/实体状态。

---

## 7. 验收方案

| 验证 | 目的 | 通过标准 |
|---|---|---|
| 固定种子短局 | 行为可复现 | 同 seed 两次运行 trace 完全一致 |
| 购买前后跨进程恢复 | 计划连续性 | 冷启动后目标/计时器/余额/价格一致，继续购买 |
| 四性格混合竞争 | 行为差异 | 模式时间、购买时点、建设数、领土/发射曲线有可观察差异 |
| 固定 P/R1/R2/D 对照 | 动态策略是否有意义 | 同配置下 AI 不劣于对应固定脚本，或差异有解释 |
| 600–900 秒完整局 | 真实节奏 | 记录自然终局与未结束；不强制胜者 |
| 真实窗口观战 | 可读性 | 玩家能说出各阵营在做什么、为什么 |

差异判定不能只看最终领土；至少同时看：模式时间占比、首购/首建、购买次数、发射曲线、淘汰时间。

---

## 8. 最小实现范围（建议）

| 模块 | 估算 |
|---|---:|
| `BattleSnapshot` + 有界历史 | 200–300 行 |
| 控制器/性格/目标状态 | 150–220 行 |
| 效用评分与行动执行 | 250–350 行 |
| 存档字段 + Codec 校验 + 恢复 | 180–260 行 |
| 确定性测试 + 行为差异统计 | 300–450 行 |
| 合计 | 约 1,080–1,580 行 |

不新建第二套炮台/经济系统；复用 Main 事务入口、DevelopmentState、Roster。

---

## 9. 性能风险

- 每 tick 全图扫描 → 禁止；领土计数用现有 `count_cells_by_team` 的节流结果或增量。
- 每决策 tick 枚举所有建设位置 → 只在准备建设时计算；快照只存可建数量。
- 快照持有节点引用 → 禁止；只存 ID/数值。
- 历史窗口无限增长 → 固定环形缓冲。
- AI 决策阻塞物理帧 → 单次决策预算建议 < 1 ms；必要时分摊到多 tick。

---

## 10. 已裁定

见第 0 节。补充边界：

- 第 2 项参数只是候选初值，不是已验证的平衡结论。
- 第 3 项不意味着现在开发沙盒 UI，只要求底层控制权契约支持未来的切换。
- 控制权切换时取消旧控制者未提交的计划；HUMAN/AI/SCRIPT 不得同时操作同一阵营。

---

## 11. 明确不做

- 不接 LLM 实时决策。
- 不增加隐藏数值加成。
- 不修改现有经济价格、炮台血量、爆炸或建设规则。
- 不把全部实验探针直接带入生产。
- 不提前实现地图组合、稳产门或特殊弹药。

---

## 12. G5-A1 生效契约与实现记录

### 12.1 权威 tick

- `Main.match_tick` 与 `game_elapsed_time` 在同一个 `should_advance_gameplay` 边界自增。
- 暂停、恢复屏障、终局不推进；单步与倍速按实际模拟步推进。
- 旧档没有 `match_tick` 时，只在恢复边界用
  `round(game_elapsed_time * 60)` 推导一次。

### 12.2 观测层

| 文件 | 职责 |
|---|---|
| `scripts/BattleTelemetry.gd` | 31 点窗口、累计发射、三态探针、严格导入导出 |
| `scripts/BattleSnapshot.gd` | 纯值快照；只读捕获；对外只给副本 |
| `scripts/BulletPool.gd` | `production_shot_sink`：只在生产炮弹被接受后回调 |
| `scripts/Main.gd` | tick 权威、采样、保存/恢复、`battle_snapshot()` |

采样规则：

- 每 60 tick 一个点，31 点覆盖 1800 tick。
- 点只在 `match_tick % 60 == 0` 且大于上一点时记录。
- 保存落在采样边界时补记当前点，避免恢复后历史相位变化。
- 历史不足 30 秒时报告真实可用窗口（`full=false`），不补假数据。

### 12.3 存档

- 顶层 `match_tick` + `battle_telemetry`；Codec 严格校验，两个 tick 必须一致，
  且必须与 `game_elapsed_time` 在半个 tick 内一致。
- 相邻采样点必须正好相隔 60 tick；最新采样最多落后权威 tick 59 tick；
  完整窗口必须是连续 31 点。
- 四阵营领土之和不得超过地图总格数。
- 旧档缺少两块时仍可读；恢复时从恢复点重新观测。
- `battle_telemetry` 损坏、越界、采样不在 60 tick 相位、采样空洞、窗口过旧、
  发射量回退等一律拒绝。

### 12.4 选址

- `query_buildable_site(faction)` 只在实际准备建设时扫描一次。
- 结果写入三态缓存；切换建设方向、建成、恢复存档后回到 UNKNOWN。
- 建造前仍由 `_try_build_auxiliary` 重新验证领土、余额、空间与资格。

### 12.5 验证证据

| 项 | 结果 |
|---|---|
| `BattleTelemetryTestRunner` | 167 checks PASS |
| 全量无头套件 | 31/31 PASS（A2 后） |
| 经典 10800 tick | 与 G3-B 基线 `SIMULATION HASHES MATCH` |
| 跨进程 80/70 | `TELEMETRY WINDOW MATCH` + 轨迹哈希一致 |
| 跨进程 40→60 秒 | 恢复瞬间 + 45/50/60 秒窗口 `TELEMETRY TAIL MATCH` |
| 40×40 快照 | 均值约 0.12 ms，P95 约 0.21 ms，峰值 < 0.9 ms |
| 60×60 快照 | 均值约 0.10 ms，P95 约 0.10 ms，峰值 < 0.2 ms |
| 单次采样 | 均值约 0.002 ms |

性能数字来自本机无头运行，作为工程预算证据，不是跨机器保证；
观测开关不改变模拟：经典 10800 tick 哈希与 G5 之前完全一致。

---

## 13. G5-A2 生效契约与实现记录

### 13.1 控制权与持久化

`FactionAIState` 是独立顶层块：

```text
ai_state = {
  version: 1
  profile_version: 1
  controller_kind: [4]   # 0 SCRIPT / 1 HUMAN / 2 AI
  personality: [4]       # 0 强攻 / 1 经济 / 2 爆破 / 3 防御
  goal: [4]              # 0 PRODUCE / 1 INVEST_BALL / 2 USE_BLAST / 3 BUILD
  goal_started_tick: [4]
  last_decision_tick: [4]
  last_failed_action: [4]
  retry_after_tick: [4]
}
```

- 新对局与旧档默认 SCRIPT；只有显式设置后 AI 才运行。
- AI 只能操作 AI 阵营；HUMAN 只能操作 HUMAN 阵营；SCRIPT 保留手动/实验路径，
  但拒绝 AI 操作。
- 切换控制者取消未提交计划（目标回到 PRODUCE），不改变余额、炮台、弹幕。
- 控制者切换可以早于下一次决策：`goal_started_tick` 允许晚于
  `last_decision_tick`；两者都不得超前于 `match_tick`。
- `last_decision_tick` 必须是 60 的倍数或 -1；`goal_started_tick` 不得晚于它；
  决策 tick 不得超前于 `match_tick`；未知 `profile_version` 拒绝。

### 13.2 决策时序

在已完成 tick 的 60/120/180… 边界：

1. 记录观测采样。
2. 构建同一份只读快照。
3. 所有 AI 阵营分别规划。
4. 按阵营 0→3 顺序提交。
5. 返回正常模拟步。

- 暂停、恢复屏障、终局、淘汰不行动。
- 每阵营每轮最多一次付费购买或建设；模式切换不重复扣费。
- 恢复后按持久化的 `last_decision_tick` 跳过已完成的决策。
- 默认 SCRIPT 的阵营不进入规划。

### 13.3 评分

`S = W（性格）× V（局势）× F（可达性/成本）`：

| 目标 | 不可达条件 | 主要价值 |
|---|---|---|
| PRODUCE | 淘汰 | 基础 1.0 + 0.8 × 领土压力 |
| INVEST_BALL | 满 8 球、价格非法、退避中、淘汰 | 球价值随已有球数下降（每球 -0.13） |
| USE_BLAST | 无敌人领土、价格非法、退避中、淘汰 | 敌方领先 + 领土压力 |
| BUILD_AUXILIARY | 已建、退避中、淘汰 | 存活炮台血量比例 + 仅剩一座塔 |

- 成本修正：`F = 0.75 + 0.25 × min(余额/价格, 1)`；没钱仍可达，只是先积累。
- 未知窗口：`pressure = 0.25`，不把缺数据当成零威胁；完全无历史时不决策。
- 首版参数：决策 60 tick、最短维持 300 tick、切换阈值 +15%、
  失败退避 600 tick；紧急中止可绕过维持时间。
- 满球、已建、淘汰等永久不可达目标直接排除，不靠低分占位。
- 价格读取快照中的本局权威价格，不写死 80/70。

### 13.4 文件

| 文件 | 职责 |
|---|---|
| `scripts/FactionAIState.gd` | 控制器/性格/目标/计时器/退避的严格持久化 |
| `scripts/FactionAIPlanner.gd` | 纯效用规划器；四目标、性格权重、维持/切换/紧急中止 |
| `scripts/Main.gd` | 决策边界、同一快照、顺序提交、actor 校验、保存/恢复 |
| `scripts/GameRuntimeContext.gd` | `runtime.ai_state` 生命周期 |
| `scripts/SaveStateBuilder.gd` / `SaveGameCodec.gd` | 写入并校验 `ai_state` |

### 13.5 验证

| 项 | 结果 |
|---|---|
| `FactionAITestRunner` | 257 checks PASS |
| 全量无头套件 | 31/31 PASS |
| 经典 10800 tick | 与 G3-B 基线 `SIMULATION HASHES MATCH` |
| 跨进程 40→60 秒 | 恢复瞬间 + 45/50/60 秒窗口一致；轨迹哈希一致 |
| 四阵营规划（完整 31 点窗口、5 实体） | 均值约 0.31–0.40 ms，P95 约 0.42–0.73 ms，峰值 < 0.9 ms |
| 行动提交（模式切换） | 均值约 0.10–0.28 ms，P95 约 0.12–0.45 ms |
| 选址扫描（40×40） | 均值约 2.7–3.7 ms，只在准备建设时执行，不进入每秒决策 |

验收覆盖：积累后购买、真实价格（80 与历史 50）、满球与已建排除、
边际收益下降、失败退避、统一快照、顺序提交、暂停/终局、
控制权切换与外部输入拒绝、冷启动恢复目标与决策 tick、决策边界不重复购买。

### 13.6 边界

- 只在组合发展模式运行；经典模式没有 AI 经济入口。
- 三态选址缓存只是查询提示，不进入评分；真正的失败由持久化退避表达。
- 首版不做主动炮台调度；沿用现有轮转。
- 不做正式控制权 UI、菜单、地图组合或战报。
- 80/70/50 冻结；#79/#80/#83 继续冻结。

---

## 14. G5-A2 收口与 G5-A3 实验装置

### 14.1 控制权入口

- `_switch_next_turret` 接入 actor 校验：HUMAN 不能改变 AI 阵营的下一发射位置。
- `_begin_construction_placement` 接入 actor 校验：HUMAN 不能打开 AI 阵营的建设预览。
- 控制者切换时取消该阵营未完成的建设预览与未提交计划；不改余额、炮台、弹幕。
- 开发面板显示 `AI·目标` / `手动` / `人类`；AI 阵营的模式、购买、建设按钮禁用。
- HUD 加球、炮台切换、建设确认都走真实输入路径测试，而不只测试事务函数。

### 14.2 失败退避

- 执行端统一检查：模式切换、加球、爆炸、建设在使用前都查询自己的退避。
- 规划器同时排除“目标所需的模式切换仍在退避”的购买/建设目标。
- 单一失败槽不缩短已生效的较长退避；更长的重试可以覆盖。
- 失败退避仍只有 600 tick、无通用冷却框架。

### 14.3 AI 存档契约

活动 AI（任一 `controller_kind == AI`）必须同时满足：

- `economy_mode == development` 且有 `development_state`；
- 有 `battle_telemetry` 与 `match_tick`；
- 已做过决策（`last_decision_tick >= 0`）时，观测窗口至少有一个采样点；
- `retry_after_tick <= match_tick + 600`。

旧档无 `ai_state` 仍恢复为 SCRIPT；控制者切换后的
`goal_started_tick > last_decision_tick` 合法。

### 14.4 真实 AI 跨进程

`MatchBaselineRunner` 新增 `BALLWAR_AI_LAB` / `BALLWAR_AI_PERSONALITIES`；
`save_cross_process.sh` 新增 AI 决策序列对照：

- 115 秒保存（购买前、仍在积累），续跑到 140 秒；
- 恢复瞬间以及 115/120/130/139 秒窗口逐项一致；
- 从切点起 25 个决策轮的目标、评分、动作、扣费逐字节一致；
- 首个购买发生在第 7140 tick（119 秒），切点在购买前，购买后的决策也一致；
- 战争模拟哈希一致；日志缺失直接失败。

### 14.5 A3 实验装置

| 文件 | 用途 |
|---|---|
| `scripts/tests/A3MatchRunner.gd` | 单局 40×40 实验：固定或 AI，四角旋转，采样/事件/计时/性能 |
| `scripts/tests/run_a3_matrix.sh` | 四配对 × 固定/AI，共八局 |
| `scripts/tests/summarize_a3.py` | 从 JSON 生成行为报告 |

固定脚本复现 G4-E2 基准：P 只生产；R1 储备买一球；R2 储备买一次爆炸；
D 建设一次辅助塔；投资后回生产。AI 局使用当前 profile 1，不调权重。
结果落在 `_G0_acceptance/a3_runs/`，报告为 `A3_BEHAVIOR_REPORT.md`。

---

## 15. G5-A4 Profile 2 与最终验收

### 15.1 版本身份

| Profile | 含义 | 评分规则 |
|---|---|---|
| 1 | G5-A3 冻结基线 | 防御建设权重 1.7；无爆炸恢复期 |
| 2 | 唯一批准的针对性修正 | 防御建设权重 2.5；成功爆炸后 1800 tick 恢复期；其余权重不变 |

- 新对局默认 Profile 2；旧存档按自身 `profile_version` 继续使用 Profile 1。
- Profile 2 存档必须带 `blast_recovery_until_tick`；缺字段或越界直接拒绝。
- Profile 1 存档不允许携带非零爆炸恢复；未知 profile 版本拒绝。
- 不做 Profile 3、通用配置框架或权重扫描。

### 15.2 防御型修正

- 只改 `DEFENSE × BUILD_AUXILIARY` 权重：1.7 → 2.5。
- 满血、安全、零建材、一座炮台时：建设 1.406 > 生产 1.000。
- 严重威胁仍由既有紧急中止切回生产；建成后目标不可达，自动重新评价。
- 不改 80/70/50、基础公式、压力项或其他性格权重。

### 15.3 爆破型战略恢复期

- 成功购买爆炸后，该阵营 1800 tick 内不再选择 `USE_BLAST`。
- 恢复期只排除 AI 的爆炸目标；生产、加球、建设仍可用。
- 人类、固定脚本、爆炸价格、半径、机制均不受影响。
- 恢复期写入 `FactionAIState`，独立于失败退避，不借用 `last_failed_action`。

### 15.4 失败退避的单槽规则

只有一个活动退避槽，确定性规则：

- 槽为空或已过期：接受新的失败；
- 同一动作：允许延长 retry；
- 不同动作：不得抢占尚未过期的槽，避免旧动作的退避被提前释放。

这不是每动作独立冷却表；规划器和执行器都只读这一个槽。

### 15.5 A3 证据修正

- 自然终局实际为 **5/8**，截止 **3/8**，原报告 6/8、2/8 为算术错误。
- 新实验只有 `ok=true` 才计成功购买；失败购买单独计数。
- 目标/模式时间只统计存活期间；淘汰后时间单独记录。
- 旧 JSON 没有 `ok` 字段；用“购买事件 + 同 tick 失败事件 + 储备下降”重建。旧数据无失败事件，重建结果与行动计数一致。
- 固定 D 使用“离本方主炮最近的合法格”，不是 G4-E2 的“最远中心”，只能称本轮固定基准。
- 关键事件记录四目标完整 `evaluations`、拒绝原因、实际扣款、爆炸夺格。

### 15.6 实验装置

| 文件 | 用途 |
|---|---|
| `A3MatchRunner.gd` | 单局 40×40；Profile 1/2；存活期统计；真实窗口截图 |
| `run_a3_matrix.sh` | 严格矩阵：退出码、JSON、身份、重复、样本完整性 |
| `validate_a3_result.py` | 单局身份与采样完整性校验 |
| `summarize_a3.py` | 生成 Profile 2 行为报告 |
| `audit_a3_evidence.py` | 从旧 JSON 重建 Profile 1 证据，不重跑八局 |

### 15.7 验收结果

- Profile 2 四局：防御型建设率与首次建设时刻、爆破型恢复期、经济型投资、强攻型生产。
- 真实窗口：至少一场四阵营自主战争，面板显示目标/资源，至少一次真实 AI 建设，记录建设帧耗时。
- 经典 10800 tick 与 G3-B 基线哈希一致；全量无头套件通过。
- Profile 1 跨进程回归保留；Profile 2 冷启动包含建设与爆炸恢复期。
- #91/#92 保持 Draft；不合并、不改 main。
