# 模拟热点剖析仪表（P4.3）

状态：只读性能工具，默认全部关闭；不改变炮弹规则、随机流、容量或存档。

## 1. 开关

`BulletPool`：

| 字段 | 默认 | 作用 |
|---|---|---|
| `record_step_times` | false | 记录每次 `step_controlled()` 的墙钟耗时（µs），上限 8192 条 |
| `step_times_usec` | 空 | 记录缓冲，由探针排空 |
| `last_step_usec` | 0 | 最近一次 step 的墙钟耗时，始终记录（约 0.1µs/step） |
| `profile_enabled` | false | 打开 `Bullet.step_tick` 的分段计时 |
| `prof_loop_usec` | 0 | 推进循环本身（空槽、有效性检查、调用） |
| `prof_lifetime_usec` | 0 | 寿命检查 |
| `prof_move_usec` | 0 | 位置更新 + 坐标转换 + 反弹 |
| `prof_trail_usec` | 0 | 拖尾维护 |
| `prof_turret_usec` | 0 | 炮台命中检查 |
| `prof_cell_usec` | 0 | 领土查询与占领 |
| `render_array_enabled` | false | 在 step 内维护连续位置数组（实验） |
| `render_positions` / `render_factions` | 空 | 连续数组，按 `step_index` 对齐 |

分段计数器在每个 step 开始时清零；`physics_frame` 信号在 `_physics_process` 之前触发，因此探针在该信号里读到的是“上一次 step”的完整结果。

## 2. 探针

`tools/tests/p43_sim_profile.gd`：

```
BALLWAR_VSYNC=0 BALLWAR_FPS_LIMIT=0 \
BALLWAR_P43_MODE=normal BALLWAR_P43_PROFILE=0 BALLWAR_P43_BUILD=none \
BALLWAR_P43_TIERS=0,200,1000,2800,6000 BALLWAR_P43_REPS=3 BALLWAR_P43_SECONDS=6 \
godot --path . --rendering-method mobile --resolution 1920x1080 \
  --script res://tools/tests/p43_sim_profile.gd
```

- `MODE`：`normal`（注入并补弹）、`churn`（8%/s 回收重发）、`natural`（不注入，真实对局对照）。
- `PROFILE`：1 时输出 `stage_us_per_tick`。
- `BUILD`：`nodes` 从节点读位置构建实例数据；`pool_array` 读池内连续数组；`both` 同时跑。
- 输出：每档 `tick_us`（p50/p95/p99/max）、`ticks_per_frame`（含 0 tick 帧）、`sim_time_ratio`、帧时间、构建耗时、阶段耗时。

## 3. 读法

1. **先看 `tick_us`，再看帧时间。** 帧时间会被 tick/帧 与物理追赶放大；同一弹量下 tick 成本才是稳定指标。
2. **`sim_time_ratio` < 1 表示模拟慢放。** 6000 发时若落在 8 步/帧上限，比值会掉到 0.9 左右。
3. **阶段占比是相对值。** 仪表本身让 tick 慢约 14–15%，不要拿阶段绝对值当生产成本。
4. **压测夹具不是对局状态。** 格子统一归属、只注入一个阵营；自然对局请用 `MODE=natural`。

## 4. 已知边界

- 6000 发双稳态（4 tick/帧 61ms 与 8 tick/帧 147ms），单次运行不能代表收益。
- `render_array_enabled` 只是最小实验：槽位随 `step_order` 压缩重建，没有做完整的空闲槽管理。
- 探针会关闭 VSync 与帧率上限；默认设置的 60FPS + VSync 会掩盖真实耗时。

## 5. 契约测试

`tools/tests/run_headless_suite.sh SimProfileInstrumentationTestRunner`：验证仪表默认关闭、逐 tick 记录、阶段和不超过步墙钟、关闭后不影响推进。

## 6. 内核实验开关（P4.4）

`BALLWAR_SIM_KERNEL=0|1|2|3`，默认 0，生产路径不变：

| 值 | 含义 |
|---|---|
| 0 | 生产：`world_to_cell(global_position)` |
| 1 | 复用已计算的局部坐标 `local_to_cell(local_position)` |
| 2 | 增量格查询：仍在上一格 margin 内则直接返回，否则回退到生产路径 |
| 3 | 1 + 2 |

等价性：`SimKernelEquivalenceTestRunner` 在 maps 10–60、600 tick、含边界/角落/回收重发时要求位精确一致；10800 tick 真实种子路径四种内核哈希一致。实测收益约 3% 单 tick（6000 发），默认不启用。

## 7. 采样完整性

探针在 `_reset_metrics()` 清空池内残留样本，在测量窗口结束后主动排空最后一个 tick，并输出 `ticks_recorded` / `ticks_missing`。核对时要求 `ticks_recorded == ticks_total`（正常为 0 missing）。
