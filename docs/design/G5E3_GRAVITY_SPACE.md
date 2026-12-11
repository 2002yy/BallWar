# G5-E3 引力空间设计调查

Date: 2026-12-12
Role: 设计调查 / 候选方案，不是实现承诺
Status: 未实现；本轮不修改 `Bullet` 生产路径
前置: G5-C0 设计已合入 main `13b4892`
边界: 只研究单中心、有限转向率、恒定弹速的方向场；不实现多个引力形态，不恢复炮弹互撞

---

## 1. 目标

引力空间要改变的是“弹道在空间中的可预测性”，不是再加一个随机事件：

- 单中心引力场，中心位置由地图/事件数据给出；
- 炮弹速度大小保持不变，只改变方向；
- 方向改变受有限转向率限制，避免瞬间吸附；
- 引力关闭时经典 10800 tick 轨迹完全不变；
- 存档恢复后方向、位置、年龄、命中计时和身份逐位一致；
- 不引入炮弹互撞，不改变现有墙体/炮台/领土碰撞顺序。

## 2. 现有 Bullet 模拟步骤（事实）

`Bullet.step_tick(delta)` 当前顺序：

1. 年龄累加；超过 `BULLET_MAX_LIFETIME` 直接回收。
2. 按 `direction * speed * delta` 计算下一位置。
3. 地图边界：越界坐标钳制到边界，对应方向分量取反，并调用 `_stabilize_bounce_direction` 防止轴对齐无限反弹。
4. 堡垒墙体：`FortressTerrain.first_contact(start, movement)`。永久墙反射；可破坏墙扣血并消耗炮弹。墙体不写 owner。
5. 炮台命中：`turret_hit_check_timer` 到点后 `_try_hit_enemy_turret()`；命中则回收。
6. 领土：取当前格；与 `last_cell` 不同才 `battlefield.apply_bullet(cell, faction_id)`；敌方/中立格会消耗炮弹。

`BulletPool.step_controlled` 按 `spawn_serial` 顺序逐发推进；同一 tick 内先移动/结算的炮弹会影响后发的墙体状态。经典路径没有炮弹互撞。

恢复身份字段：`position`、`direction`、`age`、`spawn_serial`、`turret_hit_check_timer`、`last_cell`、`trail_points`；`step_index`/`spawn_frame` 是运行时派生，不进入存档。

## 3. 候选方向场

### 3.1 基本模型

每 tick 在移动之前：

```
to_center = center - position
if |to_center| <= core_radius:
    desired = current_direction          # 奇点死区，保持方向
else:
    desired = normalize(to_center)
max_turn = turn_rate_rad_per_second * delta
direction = turn_towards(direction, desired, max_turn)
position += direction * speed * delta
```

- `speed` 始终是 `GameConfig.BULLET_SPEED`；
- `turn_rate` 建议以 rad/s 表示，默认候选 2.0–4.0 rad/s；
- `core_radius` 建议 6–12 px，按 cell size 缩放；
- 方向更新是纯函数，不需要每发炮弹保存累计转向量。

### 3.2 转向实现

```
var delta_angle = direction.angle_to(desired)
if abs(delta_angle) <= max_turn:
    direction = desired
else:
    direction = direction.rotated(sign(delta_angle) * max_turn)
```

- `angle_to` 在正对方向（π）时符号不稳定；需要显式 tie-break。
- 建议 tie-break 使用 `spawn_serial` 的奇偶：偶数顺时针、奇数逆时针，保证确定性和可复现。
- 不在方向更新中调用随机数。

### 3.3 中心奇点

纯径向场在中心附近会出现三类问题：

1. 距离趋近 0 时方向反转很快，可能形成高频抖动；
2. 恰好位于中心时方向未定义；
3. 有限转向率会让炮弹冲过中心，形成绕行/螺旋，而不是被“吸住”。

首版建议：

- `core_radius` 内不更新方向，让炮弹按当前方向穿过中心；
- 正好在中心且方向为零时，退回 `Vector2.RIGHT`；
- 不在中心做“到达即消失”或“速度归零”，避免改变炮弹生命周期语义；
- 如果未来需要稳定捕获，再单独设计“中心捕获”规则，不混进方向场。

### 3.4 旋转对称性

单中心径向场本身是旋转对称的。测试应验证：

- 将初始位置和方向围绕中心旋转 θ，运行 N tick 后的状态也应旋转 θ；
- 正对中心（π）的 tie-break 是唯一需要显式定义的破对称点；
- 边界反射和墙体反射会破坏全局旋转对称，这属于地图/碰撞规则，不是引力场本身的问题。

## 4. 与现有模拟顺序的接缝

建议只在“移动之前”插入方向更新，保持后续顺序不变：

```
age/lifetime
gravity turn (optional)
move by direction * speed * delta
map border reflect
wall first_contact / reflect or damage
turret hit check
territory capture
```

理由：

- 墙体反射仍然覆盖引力转向结果，避免炮弹穿墙；
- 炮台命中和领土捕获仍按原有 tick 顺序；
- 关闭引力时是严格的 no-op，经典哈希不变；
- 不需要修改 `BulletPool` 的顺序或炮弹身份。

必须显式验证：

- 引力 + 永久墙：反射后的下一 tick 仍受引力转向，但不得穿过墙体；
- 引力 + 可破坏墙：拆墙消耗炮弹的语义不变；
- 引力 + 中立领土：灰格占领和消耗炮弹不变；
- 引力 + 炮台命中计时：不改随机源、不改命中窗口。

## 5. 存档与恢复

### 5.1 需要持久化的内容

- 引力场身份：`gravity_field_id` / 版本 / 中心 / 半径 / 转向率 / 核心半径；
- 炮弹已有字段：`position`、`direction`、`age`、`spawn_serial`、`turret_hit_check_timer`、`last_cell`。

引力场参数属于地图/事件配置，不属于每发炮弹。读档时从地图/事件配置恢复，并与存档中的场身份校验；未知场或参数不一致时拒绝恢复，不静默降级。

### 5.2 不需要持久化的内容

- `step_index`、`spawn_frame`：运行时派生；
- 每发炮弹的累计转向量：方向本身已经包含结果；
- 引力场内的临时可视化状态。

### 5.3 恢复顺序

- 先恢复场身份与参数；
- 再按 `spawn_serial` 恢复炮弹，保持 `BulletPool` 现有顺序；
- 恢复后第一 tick 的方向更新必须与未中断进程一致；
- 中心奇点上的炮弹不重新采样方向。

## 6. 性能预算

每发炮弹每 tick 的额外工作：

- 一次向量减法；
- 一次长度平方/开方（可用 `length_squared` 先判断死区）；
- 一次 `angle_to`（atan2）和一次 `rotated`（sin/cos）；
- 无分配、无随机数、无跨炮弹循环。

按 300 发活跃炮弹、60 tick/s 估算，约 1.8 万次方向更新/秒。相对现有墙体 sweep 和炮台命中检查，属于小项。验收目标：

- 300 发活跃炮弹时，引力开关的帧耗时差 < 0.2 ms（本机 medium 画质）；
- 不增加每 tick 的临时数组分配；
- 关闭引力时性能与经典路径无可测差异。

## 7. 测试计划

### 7.1 单元/受控 fixture

- 转向率钳制：单 tick 转角不超过 `turn_rate * delta`；
- 恒定弹速：每 tick 位移长度等于 `speed * delta`（边界/墙体反射除外）；
- 死区：`core_radius` 内方向不变；
- 正对中心：tie-break 方向由 `spawn_serial` 决定且可复现；
- 旋转对称：初始状态旋转后轨迹旋转；
- 存档恢复：方向/位置/年龄/计时/身份逐位一致；
- 关闭引力：经典 10800 tick `SIMULATION HASHES MATCH`。

### 7.2 集成

- 引力 + 经典平原：不改变领土/炮台/事件结果以外的既有规则；
- 引力 + 边境堡垒：墙体反射优先，炮弹不穿墙；
- 引力 + 中立领土：灰格占领、消耗炮弹、计分不变；
- 引力 + 多炮台/设施：不改变炮弹归属与命中目标选择；
- 不恢复炮弹互撞。

### 7.3 性能

- 300 发活跃炮弹的固定 fixture；
- 引力开/关各跑 600 tick，记录平均/峰值帧耗时；
- 只在 medium 画质做首轮预算，不用低画质掩盖问题。

## 8. 待裁定问题

1. 引力中心是固定地图中心，还是由事件/地图数据给出？
2. 引力作用于所有炮弹，还是只作用于特定阵营/弹种？
3. 转向率是全局常量，还是按地图/事件配置？
4. 中心死区半径按像素还是按格数定义？
5. 是否需要“中心捕获”作为独立规则，而不是方向场的一部分？
6. 引力场是否与 G5-E2 中央崩塌共用中心/区域数据？

## 9. 本轮结论

- 单中心、有限转向率、恒定弹速的径向方向场是可行且低风险的候选；
- 插入点应只在移动之前，保持墙体→炮台→领土的现有顺序；
- 中心奇点用死区处理，不在首版做捕获；
- 存档只需保存场身份和既有炮弹字段；
- 本轮不实现，不修改 `Bullet` 生产路径，不恢复炮弹互撞。
