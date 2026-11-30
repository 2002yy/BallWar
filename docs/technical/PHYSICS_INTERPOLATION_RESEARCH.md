# 物理插值研究（P4.2 前置）

日期：2026-11-30
状态：**研究结论，未启用**。项目设置 `physics/common/physics_interpolation` 仍为 `false`。

## 1. 结论

- 物理固定 60 Hz、渲染上限 60/120/不限之后，120 与不限档会出现"一个物理 tick 对应多个渲染帧"的重复画面；插值是正确方向。
- **本轮不全局启用。** 现有代码有六类"瞬移"路径没有重置插值历史，直接开会把跳变从"重复帧"换成"从旧位置滑到新位置"，视觉上更糟。
- 若后续启用，必须逐点调用 `reset_physics_interpolation()`，并用独立的实验开关验证，不能直接写进 `project.godot`。

## 2. 引擎接口（Godot 4.7.1，已实测）

| 接口 | 实测 |
|---|---|
| `physics/common/physics_interpolation` | 存在，当前值 `false` |
| `Node.set_physics_interpolation_mode(mode)` | 存在 |
| `Node.reset_physics_interpolation()` | 存在 |
| `Node.physics_interpolation_mode` 默认值 | `0`（继承/关） |
| `Engine.set_physics_interpolation` | **不存在**，只能走项目设置或逐节点 |
| 2D/3D 独立开关 | 没有；`physics/common/physics_interpolation` 同时作用于两者 |

因此启用方式只有两种：改项目设置（全局）或给节点设 `PHYSICS_INTERPOLATION_MODE_ON`（需要父级/全局设置配合）。两者都必须先在实验分支验证。

## 3. 代码里的跳变点

### 3.1 炮弹生成

`scripts/Bullet.gd:35` `setup()` 直接写 `global_position`，`activate()`（`Bullet.gd:77`）只改可见性与处理开关。
新节点或池中复用的节点都没有插值历史；启用插值后，第一帧会从"上一次变换"插到新位置。

**需要的处理**：`setup()` 末尾或 `activate()` 里调用 `reset_physics_interpolation()`。

### 3.2 对象池复用

`scripts/BulletPool.gd:187` `recycle_bullet()` 把节点放回 `inactive_bullets`，`deactivate()`（`Bullet.gd:84`）隐藏并清空战场引用；下一次 `spawn_bullet()`（`BulletPool.gd:89`）复用同一节点。
同一个 Node2D 会带着旧位置历史重新出现。

**需要的处理**：复用路径与新建路径走同一个 reset，不能只在 `_ready()` 里做。

### 3.3 碰撞/越界销毁

炮弹在 `step_tick()` 中命中敌方格或炮台后 `_despawn()`（`Bullet.gd:151`），节点立即回收。
渲染插值会晚一个 tick 显示位置；销毁瞬间可能出现"最后一帧停在旧位置"或拖尾残影。

**需要的处理**：销毁时同时清拖尾（现在 `deactivate()` 已清 `trail_points`），并在实验里逐帧核对最后一帧位置；必要时在销毁前把节点位置对齐到当前插值位置，而不是物理位置。

### 3.4 拖尾

拖尾点是物理步里按炮弹位置追加的（`Bullet.gd:298` 起），而弹体在渲染帧之间会被插值移动。
弹体插值、拖尾不插值时，弹头会与拖尾末端分离一帧。

**需要的处理**：二选一——要么拖尾也用插值后的位置采样，要么在插值启用时降低拖尾采样间隔并接受一帧滞后。必须实测。

### 3.5 控制仓小球

- 正常滚动：`ControlChamber.gd:449` `_physics_process` 每 tick 更新位置，插值收益明确。
- 重新落球：`ControlChamber.gd:325` `_relaunch_control_ball()` 把小球瞬移回顶部；左右出口（`:521` / `:529`）也有位置跳变。
  这些位置跳变在插值下会变成"从出口滑回顶部"的动画。

**需要的处理**：重新落球、出入口、锁定/短路重建时对该小球 `reset_physics_interpolation()`。

### 3.6 暂停、存档恢复、窗口缩放

- 暂停：`GameStateCoordinator.gd:25` / `Main.gd:438` 直接切 `tree.paused`。暂停期间没有物理 tick，恢复后如果插值缓冲里还是暂停前的位置，会出现一帧回跳。
- 存档恢复：`Main.gd:1084` 用 `spawn_bullet_from_state()` 重建在途弹，`Main.gd:1167` `_apply_saved_state()` 恢复炮台/仓/领土。所有对象都是瞬移，且恢复屏障（`Main.gd:1069`）期间不推进物理。
- 窗口缩放：`LayoutCoordinator` 改布局后，父级变换变化不属于物理步，插值可能滞后一帧。

**需要的处理**：暂停恢复、恢复屏障结束、布局重建三处都要对受影响的 2D 节点做一次 reset（或统一走一个 `GameVisualTeleport` 辅助函数）。

## 4. 建议的启用顺序（未来）

1. 新增独立实验开关（不写 `project.godot` 默认值），只在实验入口打开。
2. 先给炮弹做 reset（生成/复用），观察 1000 发、6000 发注入场景是否还出现出生拖影。
3. 再做控制仓小球的瞬移点。
4. 再做暂停/恢复与存档恢复。
5. 最后处理拖尾与父级变换。
6. 每步都用固定种子、固定镜头、逐帧截图对比，确认没有"从上一位置滑入"的帧。

## 5. 验收清单（启用前必须全部通过）

- [ ] 新生成炮弹第一帧就在炮口，不从池中旧位置滑入。
- [ ] 回收再复用的炮弹不出现跨屏拖影。
- [ ] 命中销毁的最后一帧位置与拖尾一致，无残影。
- [ ] 控制仓重新落球、左右出口无滑动动画。
- [ ] 暂停 3 秒再继续，画面不回跳。
- [ ] 1120×720 存档 → 1280×720 恢复，在途弹与控制球位置无位移（现有 `local_max_px = 0` 必须保持）。
- [ ] 60/120/不限三档逐 tick 哈希仍一致（插值只影响呈现，不得进入模拟）。
- [ ] 关闭插值时行为与本轮完全一致。
