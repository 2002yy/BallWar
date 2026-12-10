# G5-A0：阵营 AI 设计调查

状态：**设计调查，未写实现**
基线：`main@159ebc4`（G4-E 收口 + G5 路线合并）
分支：`design/g5a0-faction-ai`
范围：AI 权限、战况观测、决策模型、确定性与存档、验收方案。
不含 AI 生产代码，不含 UI/地图/新道具。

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

建议新增 `BattleSnapshot`（RefCounted，纯数据），每次采样 tick 构建一次：

```text
tick: int
factions[4] = {
  controller: HUMAN | AI | SCRIPT
  personality: 0..3
  mode: 0..2
  alive: bool
  live_ids: [int]
  primary_id: int
  primary_health / max
  health_total: int
  destroyed_count: int
  territory_cells: int
  territory_ratio: float
  territory_delta_30s: int
  control_balls: int
  pending: int
  shots_total: int
  shots_last_30s: int
  reserve: int
  materials: int
  aux_id: int
  aux_health: int
  buildable_sites: int        # 只算数量，不保存全部格子
}
events: ring buffer of {tick, kind, faction, amount}
history: ring buffer of compact samples (1–2 s interval, 30–60 entries)
```

约束：

- 快照只含值，不持有 Turret/Chamber 节点引用；AI 不能借快照修改世界。
- 不保存完整 `owners` 网格；领土变化用计数/边界数量或低分辨率摘要。
- `buildable_sites` 的完整枚举只在实际准备建设时计算，不在每个决策 tick 扫描全图。
- 历史窗口有界；超出后丢最旧样本，内存上限固定。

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
  PRODUCE                 正常倍率
  ACCUMULATE_ADD_BALL     储备模式，攒 80
  ACCUMULATE_BLAST        储备模式，攒 70
  ACCUMULATE_MATERIALS    建设模式，攒 50
  DEFEND_BUILD            建设模式，选址建塔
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
| ACCUMULATE_ADD_BALL | 球数缺口、剩余时间、经济性格 | 高压/濒危时降低 |
| ACCUMULATE_BLAST | 敌方领土集中度、自己边境压力 | 领先时降低 |
| ACCUMULATE_MATERIALS / DEFEND_BUILD | 主炮 HP、存活塔数、已有 aux | 炮台危险时提高 |

评分公式是设计占位，不在此冻结数值。

### 4.3 决策节流

- 每 60 模拟 tick（1 秒）评估一次；不在每帧评分。
- 目标最短维持 5 秒；只有新目标分数超过当前目标一个阈值（例如 +15%）才切换。
- 紧急中止：主炮 HP 低于阈值、控制仓损坏、领土 30 秒骤降、无合法建设位置。
- 购买/建设失败后：记录失败原因，短暂冷却，再重新评分；不无限重试同一非法行动。
- 同分处理：固定行动顺序 + 阵营 id；不使用随机数。

### 4.4 四种首版性格

| 性格 | 偏好 | 动态 |
|---|---|---|
| 强攻 | PRODUCE 高权重 | 局势稳定后也可少量投资 |
| 经济 | ACCUMULATE_ADD_BALL 高权重 | 高压时停止积累 |
| 爆破 | ACCUMULATE_BLAST 高权重 | 领先时转回生产 |
| 防御 | DEFEND_BUILD 高权重 | 建成后重新评分 |

四种性格共用同一行动系统；不增加伤害、资源、生命或价格加成。
“性格成功”必须从实际行为（模式时间、购买时点、建设数、领土/发射曲线）看出来，而不是只有配置名字不同。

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

- 决策使用固定模拟 tick；不读墙钟、FPS、渲染帧或 `_process` 时间。
- 每 tick 按阵营 0→3 顺序处理 AI；同一阵营内行动按固定枚举顺序。
- 所有平局用固定顺序/阵营 id 解决；不使用未存档随机流。
- 购买爆炸仍使用 `ReserveEconomy` 的爆炸 RNG；AI 不额外抽取随机数。

### 6.2 存档字段（建议）

在 `development_state` 增加显式 `ai_state`：

```text
ai_state = {
  version: 1
  controller_kind: [4] 0..2
  personality: [4] 0..3
  goal: [4] 0..4
  goal_started_tick: [4]
  last_decision_tick: [4]
  last_failed_action: [4] 0..N
  profile_version: 1
}
```

- `profile_version` 绑定权重表；权重改动必须提升版本，旧存档按旧版本解释或明确拒绝。
- 必须保存当前目标与计时器，不能只恢复 `development_mode`；否则续局会丢失“正在攒 80 买球”的计划。
- 历史窗口可由当前状态/计数器重建，不必全部落盘；若持久化，必须有界。
- `ai_state` 与现有价格字段一样严格校验；缺失时按 SCRIPT 历史行为恢复，不静默启用 AI。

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

## 10. 待总控裁定

1. 首版是否只做四种性格，扩张/均衡后置？
2. 目标最短维持 5 秒、切换阈值 +15% 是否作为首版默认？
3. 沙盒是否允许逐阵营切换 HUMAN/AI/SCRIPT？
4. AI 权重是代码常量 + `profile_version`，还是外部数据文件？
5. 600–900 秒完整局的样本量（建议 4–8 局）？
6. 旧存档无 `ai_state` 时恢复为 SCRIPT，是否可接受？

---

## 11. 明确不做

- 不实现 AI 生产代码；本文只设计。
- 不接 LLM 实时决策。
- 不增加隐藏数值加成。
- 不修改现有经济价格、炮台血量、爆炸或建设规则。
- 不把全部实验探针直接带入生产。
- 不提前实现地图组合、稳产门或特殊弹药。
