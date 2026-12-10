# G5-B0 正式玩法入口与状态契约

Date: 2026-12-11
Role: G5-B0 设计调查 / 设计提案，不是实现承诺
Status: 未实现；本文件只定义入口、控制权、存档与 UI 信息结构
前置: G5-A 已通过行为验收；Profile 2 冻结为新 AI 对局默认版本
边界: 不重写正式 UI 美术，不组合设施/要塞/环境事件，不改经济参数

---

## 1. 目标

把已经具备的底层能力组织成三个正式入口，而不是三套独立游戏：

| 入口 | 阵营控制权 | 玩家权限 | 战前配置 |
|---|---|---|---|
| 战争观战 | 四个 AI | 无购买/建造权限，只能观看与切换观察对象 | 基础 |
| 策略指挥 | 一个 HUMAN + 三个 AI | 只能操作己方 | 基础 |
| 战争实验室 | 自定义 | 可逐阵营指定控制权 | 扩展 |

三者共用同一模拟、经济、AI 与存档规则。经典旧模式继续保留，不被正式入口覆盖或改写。

## 2. 不做什么

- 不把 debug 面板直接当正式 UI。
- 不让正式入口依赖 `OS.is_debug_build()`、F10/F11/F12 或 debug-only 节点。
- 不允许观战入口产生购买、建造或炮台切换事务。
- 不允许玩家通过 HUD 直接操作 AI 阵营。
- 不在本阶段组合设施、要塞、地图机制或 G5-E 环境事件。
- 不新增 AI 性格、不调 Profile 2、不改 80/70/50。
- 不重新发起整套美术探索；沿用现有机械能量风 HUD。

## 3. 控制权与观察权分离

当前 `FactionAIState.controller_kind` 只表达谁有权行动：

| 值 | 含义 |
|---|---|
| SCRIPT | 经典/测试手动路径；保留历史行为，AI 不得夺取 |
| HUMAN | 人类玩家；只有 HUMAN 事务可操作 |
| AI | 自主 AI；只有 AI 事务可操作 |

正式入口新增一个**观察对象**，它不是控制权：

- `observed_faction` 只决定镜头、面板高亮和详情展示；
- 观战入口可以切换 `observed_faction`，但不改变 `controller_kind`；
- 策略指挥入口默认 `observed_faction = human_faction`；
- 战争实验室可以自由切换观察对象。

所有事务入口继续使用 actor 参数：

```text
set_development_mode(faction, mode, actor)
_buy_add_ball(faction, actor)
_buy_lucky_blast(faction, actor)
_try_build_auxiliary(faction, cell, actor)
_switch_next_turret(faction, actor)
_begin_construction_placement(faction, actor)
```

规则不变：AI 只能操作 AI 阵营；HUMAN 只能操作 HUMAN 阵营；SCRIPT 保留手动/测试路径但拒绝 AI 夺取。

控制者切换时：

- 取消该阵营未提交的计划与建设预览；
- 不修改余额、炮台、弹幕或领土；
- 保留已有的 AI 观测/恢复状态，除非显式开始新对局。

## 4. 正式对局配置

正式入口需要一个持久化的配置身份，不能靠“当前是哪个 debug lab”推断。

| 字段 | 说明 |
|---|---|
| `play_mode` | `spectate` / `command` / `lab` / `classic` |
| `human_faction` | 策略指挥时为 0–3；观战为 -1 |
| `observed_faction` | 当前观察对象，0–3 |
| `controllers[4]` | SCRIPT/HUMAN/AI，必须与 `play_mode` 一致 |
| `personalities[4]` | 仅 AI 阵营使用 |
| `ai_profile` | 1 或 2；新对局默认 2 |
| `match_seed` | 确定性种子 |
| `grid_size` | 首版 40 |
| `game_mode` | 首版基础歼灭 |
| `time_limit_minutes` | 首版 15 分钟上限 |
| `map_id` | 首版经典平原 |
| `save_slot` | 正式存档槽 |

校验规则：

- `spectate`：四个控制器必须全为 AI，`human_faction = -1`；
- `command`：恰好一个 HUMAN，其余 AI；`human_faction` 指向 HUMAN；
- `lab`：至少一个非 SCRIPT 控制器，允许混合；
- `classic`：沿用旧经典契约，不要求 `ai_state`；
- `ai_profile` 与 `controllers` 必须一致；Profile 2 存档必须有恢复期字段。

## 5. 启动路径

从现有 debug 能力提取最小正式启动，而不是复制一套模拟：

```text
start_formal_match(config) -> bool
  validate_config(config)
  start_development_match(config)        # 复用现有地图/经济/炮台/观测初始化
  apply_controllers(config.controllers)
  apply_personalities(config.personalities)
  apply_ai_profile(config.ai_profile)
  set_observed_faction(config.observed_faction)
  mark_formal_match(config)
```

要求：

- `start_formal_match` 不检查 `OS.is_debug_build()`；
- 不要求 `DevelopmentLabPanel` 存在；
- `start_ai_lab` / `start_development_lab` 可以保留为实验入口，但正式入口不调用它们；
- 经典入口仍走原有 `_start_game`，不改既有经典行为；
- 启动失败必须返回明确原因，不静默回退到另一个入口。

## 6. 三个入口的权限矩阵

| 操作 | 观战 | 策略指挥 | 实验室 |
|---|---|---|---|
| 切换观察对象 | 允许 | 允许（默认己方） | 允许 |
| 改变己方发展方向 | 禁止 | 允许 | 按控制器 |
| 购买加球/爆炸 | 禁止 | 仅己方 | 按控制器 |
| 建造/取消预览 | 禁止 | 仅己方 | 按控制器 |
| 切换下一发射炮台 | 禁止 | 仅己方 | 按控制器 |
| 改变 AI 控制器 | 禁止 | 禁止 | 允许 |
| 暂停/继续/存档 | 允许 | 允许 | 允许 |
| 淘汰后继续观战 | 允许 | 允许 | 允许 |

观战入口即使选中某个阵营，也不获得该阵营的操作权；这是“看”和“指挥”的分离。

## 7. 玩家生命周期

### 7.1 策略指挥

- 开局：HUMAN 阵营可操作；三个 AI 按 Profile 2 决策。
- 玩家淘汰：停止该阵营所有输入；弹出“继续观战 / 退出到菜单”选择。
- 继续观战：`observed_faction` 可切到仍存活的 AI；不改变控制器。
- 退出：允许保存当前观战状态，但存档必须满足活动 AI 的观测契约。
- 重新开始：新对局使用同一配置与种子；旧局存档不被覆盖，除非玩家明确选择。

### 7.2 观战

- 玩家没有任何事务权限；
- 可以暂停、继续、切换观察对象、保存/退出；
- 不因观察对象切换而改变 AI 目标或控制器。

### 7.3 实验室

- 可以逐阵营指定 SCRIPT/HUMAN/AI；
- 可以切换控制器，但必须走 `set_faction_controller` 的取消计划/预览路径；
- 自定义配置必须显示在面板与存档身份中，不能伪装成观战或指挥。

## 8. 正式 UI 信息结构

沿用现有机械能量风 HUD。重点是信息层级与操作闭环，不是重新做视觉。

### 8.1 顶部战况

- 当前观察阵营与颜色；
- 比赛时间 / 上限；
- 领土百分比；
- 控制球 `n/8`；
- 待发数量；
- 存活炮台 `n/2`；
- 当前发展方向与目标；
- 当前可用资源：储备、建材；
- 当前下一发射炮台。

### 8.2 己方操作区（仅策略指挥/实验室 HUMAN）

- 三个发展方向按钮：生产 / 储备 / 建设；
- 加球按钮：显示价格与“尚缺多少”；
- 爆炸按钮：显示价格、半径/目标提示与“尚缺多少”；
- 建设按钮：进入预览；左键确认，右键取消；
- 下一发射炮台切换按钮：仅在 `_actor_allowed` 且存活炮台 >1 时可用；
- 每个禁用按钮必须有可见原因（资源不足、模式不符、已建设、AI 控制、暂停、淘汰）。

### 8.3 AI 只读区

- 显示 `AI·目标`、发展方向、余额、建材、球数、辅助塔状态；
- 所有购买/建造/切换按钮禁用；
- 禁用原因显示“AI 控制”，而不是让按钮看起来可点；
- 观战入口的面板只读，不显示玩家操作按钮。

### 8.4 修正 P2 显示不一致

`_refresh_lab_route()` 目前主要按存活炮台数量决定按钮可用；需要同时检查控制权：

```text
can_switch = _actor_allowed(faction, actor)
          and live_turrets > 1
          and not is_game_over
          and not restore_barrier_active
```

否则两座炮台的 AI 阵营按钮会看起来可点，但事务入口拒绝。正式 UI 必须让显示与事务同源。

## 9. 存档与恢复契约

正式存档在现有 `development_state` / `ai_state` / `battle_telemetry` 之外增加：

- `play_mode`；
- `human_faction`；
- `observed_faction`；
- `formal_config`（seed、grid、game mode、time limit、map id、profile）；
- `formal_match_started` 标记，防止旧 debug 存档被误认成正式对局。

校验：

- 正式观战存档必须四 AI；
- 正式指挥存档必须恰好一个 HUMAN；
- `observed_faction` 必须在 0–3；
- Profile 2 的恢复期字段必须存在且合法；
- Profile 1 的恢复期字段缺失或四零合法，显式 null/错误类型/非零拒绝；
- 旧经典存档不因新增字段而失效；
- 恢复失败必须明确报错，不静默选择默认入口。

## 10. 最小实现切分

| 切片 | 内容 | 验收 |
|---|---|---|
| B0-1 | 正式配置对象与校验 | 配置非法时启动失败；合法配置可序列化 |
| B0-2 | `start_formal_match` 与控制器应用 | 不依赖 debug build / debug panel |
| B0-3 | 观战/指挥/实验室权限 | 所有事务 actor 校验通过；观战零操作 |
| B0-4 | 正式信息面板与禁用原因 | 按钮显示与事务结果一致 |
| B0-5 | 淘汰、暂停、重开、存档恢复 | 生命周期测试通过 |
| B0-6 | 经典入口回归 | 旧经典对局、存档、10800 tick 不变 |
| B0-7 | 真实窗口冒烟 | 三个入口各启动一次；无 debug 入口依赖 |

## 11. 测试清单

- 控制权：HUMAN 不能操作 AI；AI 不能操作 HUMAN/SCRIPT；观战不能产生任何事务。
- 观察权：切换观察对象不改变 AI 状态、目标、余额或弹幕。
- 启动：正式入口在非 debug 构建/无 debug 面板时可用。
- 配置：`spectate`/`command`/`lab` 的控制器组合校验；非法组合拒绝。
- UI：AI 阵营按钮禁用；两座炮台的 AI 阵营切换按钮禁用；禁用原因可见。
- 淘汰：玩家淘汰后不能操作；继续观战可切换对象；退出/保存符合契约。
- 存档：正式配置、控制器、观察对象、Profile 1/2 恢复期字段往返一致。
- 经典回归：经典入口、旧存档、10800 tick 哈希不变。
- 真实窗口：观战、指挥、实验室各一次；至少一次建设与一次投资可见。

## 12. 待总控裁定

1. 策略指挥是否固定“玩家 = 蓝方”，还是允许开局选阵营？
2. 观战入口默认观察对象是领先方、固定蓝方，还是玩家上次选择？
3. 玩家淘汰后默认“继续观战”还是“退出到菜单”？
4. 正式存档槽数量与自动存档策略是否沿用现有槽位？
5. 实验室首版是否允许修改种子、地图、时间上限，还是只允许控制器/性格？
6. 正式入口是否需要一个独立的“对局摘要”页面，还是先复用现有结算？

## 13. 边界

- 首版只做经典平原综合发展模式；
- 不组合设施、要塞、环境事件；
- 不新增正式 HUD 美术；
- 不修改 Profile 2、经济参数或经典规则；
- G5-C 地图/中立归属与 G5-E 事件不得抢跑本设计；
- 本文件只定义契约与切分，不包含生产代码。
