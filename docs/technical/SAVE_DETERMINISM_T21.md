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

## 12. 复现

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
