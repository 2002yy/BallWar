# T2.1 经典存档确定性定位

Date: 2026-11-28
Status: `feat/t2-save-main`，独立于实验玩法
Base: `main@61b80a5`

## 1. 方法

在经典模式（无特殊弹、无互撞、无 P3）上给探针加 `BALLWAR_SAVE_RESUME_AT=<秒>`：跑到存档点，写槽 5、退菜单、继续，再保持同一个 tick 编号。与不中断运行逐 tick 比较。

同一 tick、同一阶段取四个位置，全部打印原始位模式（`var_to_bytes().hex_encode()`），而不是只看十进制字符串：

1. 存档前内存中的值（`SaveGameCodec.collect_control_ball_states`）。
2. 实际写入文件的文本（读 `stay_time_text` / `__f64` 标记）。
3. 读取后、赋值前的值（`ChamberSaveAdapter._sanitize_control_ball_state`）。
4. 恢复后第一次物理更新前后的值（`ControlChamber._physics_process`）。

另外用 `BALLWAR_DETAIL_FROM/TO` 输出存档点前后每个炮台/控制仓的签名，找第一处真实差异。

## 2. 结论：`stay_time` 不是根因

四点的位模式全部一致（存档点 `03000100464444444444f43f` = `1.266666666666667`）。之前看到的 `1.266666666666667` vs `1.2666666666666673` 来自 `var_to_str()` 的十进制打印差异，不是数值差异；把字符串当证据会误判。

真正的原因是**所有浮点字段**都经过 Godot 的 JSON 数字序列化：

| 写法 | 9 个样本里丢失位模式的个数 |
|---|---:|
| `JSON.stringify(data)` | 6 / 9 |
| `JSON.stringify(data, "", true, true)`（full_precision） | 2 / 9 |

典型受害者是 `1/60`（`0.016666666666666666`）：写出的文本是 17 位十进制，解析回来却差 1 ULP。`hex` 承载（`var_to_bytes`）9 / 9 精确。

炮台 `turret_burst_timer` / `turret_sweep_phase` 就是这样在存档点分叉的：文件里是 `-0.0166666666666667`，内存里是 `-0.01666666666666667`。

## 3. 修法：文件边界逐位承载浮点

`SaveGameCodec.encode_floats()` / `decode_floats()` 在写文件前把每个 float 换成 `{"__f64": "<hex>"}`，读文件后还原。数字字段不再承担精度责任，结构、整数和字符串保持原样。旧存档没有标记，按普通数字读入，行为与之前一致。

同时清理了两处叠加损耗：

- `win_check_timer_text` / `game_elapsed_time_text` 原来用 `var_to_str` 写、`to_float` 读，又丢一次精度，还会覆盖已经精确的数值字段。现在文本用 hex 写，恢复时**优先用数值字段**，文本只作旧档回退。
- `ChamberSaveAdapter._float_text` 同样改为数值优先、文本回退。

## 4. 第二处真实差异：`pending_count` 影子字段与状态不同步

修完浮点后，20s 切点对齐，但 30s/45s 在存档点之后 69 / 148 tick 才分叉。逐 tick 追踪（`[T21Q]`）显示：

```
t=1799  BASE pending=2 cs_pending=1
t=1800  RES  pending=2 cs_pending=2   <- 存档写影子 2，恢复写状态 2
t=1869  BASE pending=1 ...            <- 解锁时状态被写成 1
        RES  pending=2 ...            <- 两侧从此不同
```

`_on_left_gate()` 直接乘影子字段 `pending_count`，没有同步 `chamber_state.pending_count`。存档写的是影子，恢复同时写影子和状态，两个值从此分叉。

修复：左门倍率改走 `chamber_state.apply_pending_multiplier()`，再回写影子，与 `apply_pending_bonus` 的既有写法一致。

## 5. `burst_timer` 合法范围

`_next_burst_interval()` 取 `pulse_pattern * multiplier`，上界 `0.040 * 4.50 = 0.18`；每 tick 减 `1/60`，`<= 0` 时立即补发并加回一个间隔，`< -0.10` 时归零。

所以正常运行的取值区间约为 `[-0.10, 0.18]`，负值只表示“本 tick 已过发射点”。恢复时的 `[-1.0, 1.0]` 包络不会截断合法值，也不会放过异常值。

## 6. 整数与格式版本（第二轮收口）

### 7.1 JSON 数字解析把 int 也变成 float

`JSON.parse_string` 对**所有**数字返回 float，超过 2^53 的 int64 直接丢低位：

| 原值 | 往返后 |
|---|---|
| `12345` | `12345.0`（类型变了） |
| `-4337937822452207588` | `-4337932207616`（差 28） |
| `9223372036854775807` | `9223372036854775800` |

`match_seed` 之前是裸 int。手工种子 12345 不会暴露问题，随机生成的 64 位种子会。

修法同上：`encode_exact_values` 现在把 **int 也写成** `{"__i64":"<十进制>"}`。`match_seed`、`payload_hash`、计数全部逐位还原，负种子按 `str()` / `int()` 往返，语义不变。`match_random_states` 本来就是十进制字符串，未受影响。

### 7.2 格式版本与降级边界

文件表示变了，所以 `SAVE_SCHEMA_VERSION` 升到 `2.2.0`，支持列表加入 `2.2`：

- 新版读 2.1 与 2.2。
- 旧版只认到 2.1，遇到 2.2 会走既有的「不支持该存档版本」拒绝路径，不会把标记对象当数字读成 0。

非法标记不再静默变 0：`decode_exact_values` 收集错误，`_read_save_dictionary` 直接返回 `ok=false`，由既有的备份/旧档回退链路处理。`hex` 字符串先做字符与长度校验，避免触发引擎级 `ERROR:` 噪声。

## 7. 跨进程验证

新增 `scripts/tests/save_cross_process.sh`：进程 A 跑到存档点、写档、退出；进程 B 冷启动、继续该档、保持同一 tick 编号；与不中断基线逐 tick 比对。`compare_traces.sh` 改为按 tick id 对齐，支持窗口化 trace。

结果（种子 12345，20s 存档，150s 对局）：

| 检查 | 结果 |
|---|---|
| 同进程续局（in-process） | 1200 → 5898 一致，**5899 分叉** |
| 跨进程续局（cold start） | 1200 → 5898 一致，**5899 分叉** |
| 两条独立基线 | 0 → 9000 完全一致 |

两条路径在同一 tick 分叉，说明问题不在进程重启或冷启动，而在**恢复后的炮弹处理顺序无法从存档重建**：第 5899 tick 两侧各消耗了不同的炮弹（同样的炮台伤害与领土结果，但死掉的是不同子弹）。`BulletPool.active_bullets` 是 swap-remove 数组，存档保存的是它的顺序；节点树的 `_physics_process` 顺序却是创建顺序，恢复后无法还原。两个炮弹同帧争抢同一次命中判定时，谁先处理取决于树顺序。

这是恢复语义的真实缺陷，不是序列化问题。在修掉它之前，跨进程一致性只覆盖到存档后 78 秒。

## 8. 结果

| 切点 | 结果 |
|---|---|
| 20s（60s 对局） | SIMULATION HASHES MATCH（tick 0..3600） |
| 30s（60s 对局） | SIMULATION HASHES MATCH（tick 0..3600） |
| 45s（60s 对局） | SIMULATION HASHES MATCH（tick 0..3600） |
| 20s（150s 对局） | 一致到 5898，5899 分叉（炮弹处理顺序，见第 8 节） |

## 9. 回归

`SaveBitExactnessTestRunner`（40 checks，已加入 CI 的 State persistence and integration 组）：

- 编解码 9 个代表性 float 逐位一致，嵌套结构不变。
- int64 边界值（`±2^63-1`、超过 2^53 的负数种子）逐位一致且保持 int 类型。
- 真实 `_write_json_atomically` / `_read_save_dictionary` 往返后 float、int 逐位一致。
- 旧的纯数字 JSON 存档仍可读。
- 损坏的 `__f64` / `__i64` 标记会让读取失败，而不是静默变 0。
- 版本：2.2.0 写出、2.1.0 仍可读、未知版本仍拒绝。
- 左门倍率后影子与 `chamber_state` 保持一致。

## 10. 本分支改动

- `SaveGameCodec.gd`：`encode_exact_values` / `decode_exact_values`、`__i64`、hex 校验、schema 2.2.0。
- `SaveFlowController.gd`：写前编码、读后解码、标记损坏即失败。
- `ChamberSaveAdapter.gd`、`Main.gd`、`SaveStateBuilder.gd`：数值字段优先，文本只作旧档回退。
- `ControlChamber.gd`：左门倍率同步状态；可选 `BALLWAR_T21_TRACE` 位模式追踪。
- `Turret.gd`：负 `burst_timer` 夹到 `[-1,1]`，`burst_origin_angle` 入档并恢复。
- `MatchBaselineRunner.gd`：`BALLWAR_SAVE_RESUME_AT`、`BALLWAR_SAVE_ONLY_AT`、`BALLWAR_CONTINUE_SAVED`、`BALLWAR_START_TICK`、`BALLWAR_DETAIL_FROM/TO`。
- `compare_traces.sh`：按 tick 对齐比较。
- `save_cross_process.sh`：跨进程存档/续局验证。

## 11. 未做

- 不新增 `release_generation` / `pending_at_release`。
- 不迁移二进制存档；仍是可读 JSON，浮点与整数用标记对象承载。
- 不做每 tick 量化，不放宽哈希比较。
- 未修炮弹处理顺序问题（需要把炮弹步进从节点树顺序改为按 `active_bullets` 顺序统一驱动，属于玩法执行顺序变更，单独评审）。

## 12. T2.2-A/B：稳定炮弹执行顺序

### 12.1 契约

- 炮弹由 `BulletPool` 统一驱动，节点自身不再 `_physics_process`（`Bullet.set_controlled()`）。
- 推进顺序 = **生成序号** `spawn_serial` 升序，与节点树顺序、`active_bullets` 的 swap-remove 顺序都无关。
- 每一颗按 **A 移动 → A 结算 → B 移动 → B 结算** 逐颗完成；不改成“全体移动后统一结算”（那是 P1-B 互撞语义）。
- 同一物理帧内生成的炮弹从**下一帧**才开始推进（`spawn_frame` 守卫），因此生成发生在炮台之前还是之后都不影响首步时机。
- 回收的节点重新入队时分配新序号并追加到末尾；旧记录已置空，不会被重复推进。

### 12.2 数据结构

`step_order` 是数组 + 空洞：生成时追加，回收时把对应下标置 `null`，空洞超过 64 个才压缩一次。没有每 tick 排序，也不需要维护排序索引；`spawn_serial` 解决“对象池节点 ID ≠ 炮弹身份”的问题。

存档新增 `bullets[].spawn_serial` 与 `next_spawn_serial`，恢复时先还原序号再建弹，队列分批只影响建弹时刻、不影响先后次序。重复或非法序号会退化为“按存档顺序”并重新分配，属于旧档迁移规则：**旧档不承诺与旧构建逐 tick 一致**。

### 12.3 基线变化（必须记录，不伪造等价）

同一种子 12345、150 秒，改动前后的不中断基线逐 tick 比对：

| 区间 | 结果 |
|---|---|
| tick 0 – 5898 | 完全一致 |
| tick 5899 | **首个差异**，此后持续 |

5899 正是旧实现里两发炮弹同帧争抢命中判定、而节点树顺序与生成顺序不一致的那一 tick。也就是说旧实现的行为取决于“对象池节点恰好排在树的哪个位置”，新实现把这个隐式依赖换成了显式契约。这不是性能优化，是语义修正。

### 12.4 验证

| 检查 | 结果 |
|---|---|
| 20 / 30 / 45 秒切点（60 秒对局） | 0..3600 全一致 |
| 150 秒同进程续局 | 0..9000 全一致（旧实现 5899 分叉） |
| 150 秒跨进程冷启动 | 1200..9000 全一致 |
| `BulletStepOrderTestRunner` | 21 checks：序号递增、回收置空、压缩保序、复用节点唯一入队、受控炮弹不自行推进 |
| 全量 headless 套件 | Core UI 7 项 + State persistence 11 项通过 |

`BoardCoordinatesTestRunner` 改为调用 `step_tick()`（受控炮弹的公开步进入口），断言值（108 px/秒、同一落点格）未变。

密集炮弹、随机事件下的批次恢复留到 T2.2-C 验证。

## 13. T2.2-B2：生命周期、恢复顺序与恢复屏障

上一版有三个真实缺陷，已修复：

1. **复用节点不换序号。** `setup()` 现在重置 `spawn_serial = 0`，`deactivate()` 也清零；`_finalize_spawned_bullet(bullet, assign_new_serial)` 对**新生成**无条件分配新序号，**恢复**才保留历史序号。之前 `<= 0 才分配` 会让复用节点继承上一发的身份。测试改为走真实 `spawn_bullet → recycle_bullet → spawn_bullet`，不再手动改写序号。
2. **恢复没有按序号排序。** `SaveGameCodec.sort_bullet_states_by_serial()` 在恢复入口一次性校验（非正数、重复、类型错误、缺失）并升序排序，再交给分批队列；`next_spawn_serial` 按最大历史序号推进。非法序号**不静默降级**：整份炮弹列表被拒绝并写入 `pending_menu_status_message`。只有完全没有任何序号的旧档才按存档顺序迁移（`migrated=true`），且不承诺与旧构建逐 tick 一致。
3. **恢复屏障未落实。** `Main` 在恢复队列非空时把 `game_layer.process_mode` 设为 `DISABLED`，冻结时钟、炮台、控制仓、炮弹、随机事件与模拟 RNG；最后一批建完后再空一整帧才放开，避免“部分炮弹跳过、部分推进”。探针在冻结帧不推进 tick，因此续局与不中断运行的 tick 编号仍然对齐。

回归：`BulletStepOrderTestRunner` 29 checks（真实生成/回收/复用、序号唯一递增、恢复排序、重复/非法/旧档迁移）；20/30/45 秒切点、150 秒同进程、150 秒跨进程全部一致；全量 headless 套件通过。

## 14. T2.2-C1：在途炮弹、事件冻结与恢复回归

### 14.1 覆盖范围的更正

之前所有“150 秒一致”的存档切点（20/30/45 秒）**存档瞬间 `bullets = 0`**。也就是说那些结果只证明了“空战场恢复后继续运行一致”，从未覆盖在途炮弹。新增 5/10/15 秒切点（切点弹量 1/1/4）后才暴露真实分叉。

### 14.2 找到的三个真实缺陷

1. **事件控制器显式覆盖了冻结。** `EventRouletteController.setup()` 里 `process_mode = PAUSABLE`（固定时钟本身没问题），这会让它不继承 `game_layer` 的 `DISABLED`，恢复屏障期间多推进一格。改为 `INHERIT`：正常随 `game_layer` 暂停，恢复时随其冻结。
2. **屏障解除时机错位。** 当帧恢复 `process_mode` 会让子树在本帧剩余时间补跑一格；先改成帧末 `call_deferred`，再把“屏障标记”与“真正解冻”对齐成三阶段：`RESTORING`（建弹，禁模拟禁保存）→ `RELEASE_PENDING`（队列空，仍冻结）→ `RUNNING`（帧末解冻）。`is_simulation_frozen()` 在整个 RELEASE_PENDING 期间仍为 true。
3. **控制球卡住状态没有入档。** `stuck_states`（pos/time/y）不在存档里，恢复时被 `_reset_stuck_state()` 清成默认值。10 秒切点因此只在 chamber 上分叉。现在随 `control_balls` 保存并恢复，`validate_save_data` 的白名单也不再丢弃它。

### 14.3 事件进行中存档（已知缺口，未修）

`export_save_state()` 不保存 `is_presenting_event` / `_pending_payload` / `_presentation_time_left`，`import_save_state()` 还会主动清空待应用事件。如果在“已抽出结果、尚未生效”阶段保存，恢复后该效果会丢失。这是模拟状态缺口，不是动画问题，列为 C1 待办。

### 14.4 验证

| 检查 | 结果 |
|---|---|
| 5 / 10 / 15 秒（在途炮弹 1/1/4 发） | 0..3600 全一致 |
| 20 / 30 / 45 秒（空战场） | 0..3600 全一致 |
| 150 秒同进程续局 | 0..9000 全一致 |
| `SaveFlowControllerTestRunner` | 190 checks |
| `SaveBitExactnessTestRunner` | 41 checks |
| 全量 headless 套件 | 通过（DEV-SPEED 需 dev token） |
| CI | 46245752796 三项绿 |

### 14.5 CI 回归修复

- 版本兼容判断先于炮弹序号校验：未知版本（如 `9.9.9`）仍走原有的“版本不兼容”路径，不再被误判为空存档。
- 数值往返测试使用合法 schema 或正确编码层；读取失败后不再访问空数组。

## 15. T2.2-C1-F：事件进行中存档

### 15.1 存什么

已抽出、尚未应用的事件属于模拟状态。存档只保留决定结果的字段：

| 字段 | 说明 |
|---|---|
| `is_presenting_event` | 是否处于待生效阶段 |
| `pending_event.faction_id` / `final_effect` / `effect_sequence` | 抽取结果 |
| `presentation_time_left` | 剩余展示/生效时间 |
| `next_event_time_left` / `current_event_interval` / `reroll_count` | 计时与重转状态 |

`faction_color`、`result_text`、`effect_items` 等展示字段**不入档**，恢复时用阵营 + 效果重新构造，存档不依赖美术实现。

### 15.2 修掉的三个边界

1. **倒计时钳位**：`import_save_state` 原来用 `maxf(0.1, ...)`，合法的小于 0.1 秒的倒计时会被改写。改成 `maxf(0.0, ...)`，只有缺失或非法才回退初始值。
2. **重转上限**：`_roll_effect_sequence` 在 `reroll_count += 1` 之后才判断 `> MAX_REROLL_COUNT`，实际可达 3；存档清洗和恢复原来钳到 0–2。现在按可达范围 0–3 保存，玩法规则不变。
3. **展示计时器残留**：`_finish_event_round()` 没有归零 `_presentation_time_left`，可能留下负数并进入哈希。现在回合结束与新局重置都归零；`_start_event_round()` 也改为**先**写计时器再发 `event_round_started`，回调读到的是完整快照。

### 15.3 探针改为按业务顺序取炮弹

`bullet_rules` 原来遍历 `get_active_bullets()`（swap-remove 容器），会把容器排列差异当成模拟分叉。现在按 `step_order`（`spawn_serial` 升序）取，并把 `spawn_serial`、`next_spawn_serial` 纳入哈希。

这项修正有实际影响：60.6s / 62.0s 两个事件切点在旧探针下“分叉”，逐字段比对后炮弹状态完全一致、只是容器顺序不同；改为业务顺序后通过。

### 15.4 验证

| 检查 | 结果 |
|---|---|
| 事件进行中切点 60.6 / 61.2 / 62.0 / 63.5 / 65.0 秒 | 0..5400 全一致（含待生效 `add_ball`） |
| 在途炮弹切点 5 / 10 / 15 秒 | 0..3600 全一致 |
| 空战场切点 20 / 30 / 45 秒 | 0..3600 全一致 |
| 150 秒同进程 / 跨进程 | 0..9000 / 1200..9000 全一致 |
| `SmokeTestRunner` | 237 checks（含待生效事件往返、<0.1s 倒计时、重转上限） |
| 全量 headless 套件 | 通过 |
| CI | 46260296060 三项绿 |

旧档缺少待生效事件字段时按“未在展示”恢复，不声称能重建从未保存过的历史状态。

## 16. T2.2-C1-G：事件覆盖、跨画质容量与严格校验

### 16.1 事件真实切点

种子 20001 / 20002，220 秒，8 个真实切点全部通过（0..13200 逐 tick 一致）：

| 切点 | 种子 | tick | 状态 |
|---|---|---:|---|
| 倒计时 <0.1 秒 | 20001 | 3600 | 未展示，`next_event_time_left ≈ 0.017` |
| 展示结束前 2 tick | 20001 | 4044 | `x2` 展示中 |
| 效果刚生效 | 20001 | 4047 | 已应用 |
| 短路事件进行中 | 20001 | 11850 | `jam` 展示中，66 发在途炮弹 |
| 短路事件生效后 | 20001 | 12234 | 已应用 |
| 三次重转前 | 20002 | 11690 | 倒计时结束前 |
| 三次重转展示中 | 20002 | 11720 | `bonus_10`（序列 3×reroll） |
| 三次重转生效后 | 20002 | 12426 | 已应用 |

### 16.2 新发现的根因：反弹方向被二次归一化

短路事件切点（66 发炮弹）只在 `bullet` 上分叉。逐字段比对发现差异只出现在 `last.x == 0` 的炮弹——它们是**撞过左墙**的。原因：`restore_from_state` 对存档方向调用 `.normalized()`，`setup()` 又归一化一次；`Vector2` 分量是 float32，两次归一化会改变末位。

修复：恢复路径用存档方向原样（`setup(..., normalize_direction = false)`），保留“接近零向量回退 RIGHT”的保护。新建炮弹仍走归一化。

### 16.3 跨画质容量

`validate_save_data` 原来按菜单当前画质的 `get_restore_bullet_limit()` 截断。现在按存档自己的 `quality_name` 取容量（新增 `GameConfig.get_max_active_bullets_for_quality`），高画质 6000 发存档在低画质菜单里不再丢 4200 发。

### 16.4 严格校验与回退

- 2.2 存档 `bullets` 不是数组 → 读取失败，不再静默变成空战场。
- 空与非空列表共用同一套 `next_spawn_serial` 校验（整数、正数、大于最大序号）。
- 事件状态结构校验：阵营 0–3、效果白名单、序列数组、计时非负；非法阵营直接拒绝，不钳成别的阵营。
- 备份回退测试：主档损坏 + 合法备份 → 走 `source_kind=backup` 并标记 `recovered_from_backup`。
- 探针新增集合完整性断言：`step_order` 与 `active_bullets` 的有效炮弹必须一一对应（`[T21X]`）。

### 16.5 验证

| 检查 | 结果 |
|---|---|
| 事件切点 8 个（含 jam / 3×reroll） | 0..13200 全一致 |
| 在途炮弹 5 / 10 / 15 秒 | 0..3600 全一致 |
| 空战场 20 / 30 / 45 秒 | 0..3600 全一致 |
| 150 秒同进程 / 跨进程 | 0..9000 / 1200..9000 全一致 |
| `SaveBitExactnessTestRunner` | 53 checks（跨画质、结构拒绝、备份回退） |
| `BulletStepOrderTestRunner` | 37 checks（含集合一一对应） |
| 全量 headless 套件 | 通过 |
| CI | 46263467028 三项绿 |

## 17. T2.2-C1-H：恢复生命周期与最终边界

### 17.1 多批恢复与跨画质完整链路

新增 `RestoreLifecycleTestRunner`，全部从真实 `Main._save_game_progress` 写盘开始，再经菜单继续、`RestorePlan`、`BulletRestoreQueue`、屏障解除：

| 场景 | 结果 |
|---|---|
| 高画质 6000 发 → 低画质菜单继续 | 6000 发全部创建，跨 34 批；画质恢复为高；序号 1..6000 严格递增，`next_spawn_serial=6001` |
| 低画质 1800 发 | 1800 发全部创建，跨 23 批 |
| 中画质 2800 发 | 2800 发全部创建，跨 24 批 |
| 屏障内状态 | 游戏时间、控制仓 pending、炮台血量、事件倒计时/间隔/重转次数全部不推进 |
| 首次推进前字段 | 方向、年龄、命中计时器、`last_cell`、局部位置逐字节一致（6000 发全量比对） |

6000 发用例还断言 `RESTORING → RELEASE_PENDING → RUNNING`：RELEASE_PENDING 时 `restore_batches_completed` 已完成、炮弹已齐、仍冻结；解除后下一 tick 才推进。

### 17.2 恢复令牌与生命周期

- `_restore_bullet_states` 在清除旧炮弹前先校验序号与容量；非法输入不再“清空后解冻”。
- 延迟解除回调绑定 `restore_token + game_layer.instance_id`；恢复中退出菜单或重新开始时，旧回调自动失效，不会解冻下一局。
- `_cleanup_game_layer` 递增令牌并清空计数；`_save_game_progress` 在屏障或队列未清时拒绝写盘。
- 恢复中退出：原有存档字节不变，菜单明确提示“恢复尚未完成，已退出且保留原有存档”。
- 恢复中重开：新对局 `process_mode=PAUSABLE`、队列为空、正常推进。
- 暂停/继续：暂停期间屏障仍完成，但游戏时间不推进；恢复后继续正常。
- DEV-SPEED 暂停/单步：屏障期间单步不消耗 tick；解除后一次单步正好 1/60 秒（有 dev token 时走真实 `dev_speed.clock`，CI 无 token 时走同一 `MatchClock`）。
- 终局存档：续局后仍是终局，炮弹保留，时间不推进。

### 17.3 数据校验补齐

- `next_spawn_serial` 先校验类型再转 `int`，字符串/字典不再被静默接受。
- 序号与 `next_spawn_serial` 上界为 `2^53`（普通 JSON 数字可精确表示的范围）；`BulletPool` 自增前检查上界，避免回绕成重复序号。
- 普通事件倒计时与展示倒计时都必须有限、非负；`reroll_count` 整数且 0..3。
- 待生效事件最终效果不能是 `reroll`；序列非空、元素合法、最后一项必须等于最终效果；未展示时不得残留待生效 payload。
- 2.2 存档超过自身画质容量直接拒绝；读取阶段与 `validate_save_data` 共用同一容量检查，不再静默截断。
- 备份回退新增：事件状态非法、倒计时负数、炮弹超容量三种损坏主档都会回退到合法备份。

### 17.4 事件展示续局

`EventRouletteView.play_event` 增加起始时间参数；续局时按“完整时长 − 已保存剩余时间”从动画中段继续，而不是重播整段。效果生效仍由控制器的剩余时间决定，动画不能改变生效时机；动画结束后遮罩正常隐藏。

实窗证据（1280×720，`tools/capture/t21_restore_event_capture.gd`）：事件展示中保存（剩余 4.0 秒），低画质菜单继续后打印 `presenting=true remaining≈3.967 visible=true playing=true`；效果结束后打印 `presenting=false visible=false playing=false`。截图由脚本按需生成，不纳入仓库。

### 17.5 验证

| 检查 | 结果 |
|---|---|
| `RestoreLifecycleTestRunner` | 115 checks（6000/2800/1800、令牌、暂停/单步、终局、事件） |
| 同上，DEV-SPEED 隔离 profile | 115 checks 通过（走真实 `dev_speed.clock`） |
| `SaveBitExactnessTestRunner` | 72 checks（新增上界、事件结构、容量、三类备份回退） |
| `BulletStepOrderTestRunner` | 37 checks |
| 事件切点 8 个（种子 20001/20002） | 0..13200 全一致 |
| 5/10/15 秒在途炮弹、20/30/45 秒空战场 | 0..3600 全一致 |
| 150 秒同进程 / 跨进程 | 0..9000 / 1200..9000 全一致 |
| 全量 headless 套件 | 通过（含 DEV-SPEED 隔离 profile） |

## 18. T2.2-C2：300/600 秒长局与冷启动

### 18.1 300 秒自然长局

种子 20001，经典模式，300 秒。真实事件 `jam` 展示中切点：

| 项 | 值 |
|---|---:|
| 切点 | 197.5 秒 / tick 11850 |
| 切点在途炮弹 | 66 |
| 恢复批次数 / 创建数 | 1 / 66 |
| 切点累计回收 | 353 |
| 逐 tick 对比 | 0..18000 全一致 |

### 18.2 600 秒自然长局

种子 20001，经典模式，600 秒。真实事件 `x3`（`reroll,reroll,x3`）展示中切点：

| 项 | 值 |
|---|---:|
| 切点 | 476.6667 秒 / tick 28600 |
| 切点在途炮弹 | 310 |
| 恢复批次数 / 创建数 | 3 / 310 |
| 切点累计回收 | 4941 |
| 逐 tick 对比 | 28600..36000 全一致（连续基线 0..36000 与旧基线一致） |

### 18.3 冷启动跨进程恢复

同一 600 秒切点，进程 A 保存后退出，进程 B 冷启动继续：

| 项 | 值 |
|---|---:|
| 切点 | tick 28600 |
| 切点在途炮弹 | 310 |
| 恢复批次数 / 创建数 | 3 / 310 |
| 切点累计回收 | 4941 |
| 逐 tick 对比 | 0..36000 vs 28600..36000，overlap 7401 全一致 |

### 18.4 长局恢复根因

600 秒切点第一次分叉在 tick 28601，逐字段定位到三处“实时状态没有随存档恢复”：

1. **已摧毁炮台**：实时 `_destroy()` 只清 `burst_remaining/burst_total`，保留 `burst_index`/`burst_timer`；恢复路径却把它们清零。现在恢复原样保留，不再二次归一化。
2. **控制球位置**：实时球可以停在释放口下方（例如 y=283.06），恢复路径按 `chamber_size - radius` 钳到 280.6。现在恢复保留实际物理位置与速度，不再钳成“看起来合法”的值。
3. **节流缓存**：`Turret.burst_progress_emit_timer` / `burst_last_reported_remaining` 决定何时把剩余队列同步到控制仓；`BulletPool.tracked_queue_total` 是可能落后于炮台剩余数的派生缓存。三者入档并在恢复后重建/覆盖，否则下一 tick 的射击间隔会换档。

同时补了 `chamber_state.locked_remaining` 与影子 `locked_remaining` 的双值保存：实时逻辑只更新影子，恢复时不能把它们强行合并，否则下一次 `set_locked` 会改变行为。

### 18.5 回归

| 检查 | 结果 |
|---|---|
| `SaveBitExactnessTestRunner` | 82 checks（新增摧毁炮台/控制球/双 locked_remaining） |
| `RestoreLifecycleTestRunner` | 115 checks |
| 600 秒同进程 / 跨进程 | 同进程 0..36000；跨进程 28600..36000（overlap 7401）全一致 |
| C2 300 秒 jam 切点 | 0..18000 全一致 |
| 事件切点 8 个（C1-G） | 全一致；C2 300/600 事件中段再次覆盖 |
| 全量 headless 套件 | 通过 |
| 600 秒连续基线 | 与 C2 前基线 0..36000 一致 |

生产参数、弹种、互撞、占领规则均未改动。

## 19. 复现

```bash
GODOT_BIN=... BALLWAR_MATCH_SEED=12345 BALLWAR_SAVE_RESUME_AT=20 \
  bash scripts/tests/determinism_probe.sh t21_20 60
bash scripts/tests/compare_traces.sh <base.tsv> <t21_20.tsv>   # 期望 0..3600 MATCH

# 跨进程（Windows 本地）
GODOT_BIN=... bash scripts/tests/save_cross_process.sh 20 150 xproc

# 位模式追踪（可选）
BALLWAR_T21_TRACE=1 ...  # 打印 [T21P1]/[T21P3]/[T21P4]
```

细节窗口：`BALLWAR_DETAIL_FROM=1200 BALLWAR_DETAIL_TO=1201`。
