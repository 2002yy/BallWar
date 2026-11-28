# DEV-SPEED P0

用于在隔离存档中检查战局。正式启动时只运行正常游戏。

## Windows 启动

先用 Godot 4.7.1 导入项目。然后从仓库根目录运行：

```powershell
.\tools\start_dev_speed.ps1 -Godot 'D:\Godot\4.7.1\Godot_v4.7.1-stable_win64_console.exe'
```

统一入口可以用 `-Scenario` 直接选择实验。混合弹种与中央要塞的演示示例：

```powershell
.\tools\start_dev_speed.ps1 -Godot 'D:\Godot\4.7.1\Godot_v4.7.1-stable_win64_console.exe' -Scenario MixedFortress -Demo
```

- `Classic` 启动普通菜单。`Reserve`、`Additive`、`Construction`、`Facility`、`Fortress` 和 `Breach` 启动对应的资源、建造和地图实验。
- `Collision`、`Velocity`、`Piercing`、`Heavy`、`Explosive`、`Cluster`、`Interceptor`、`Homing` 分别验证单项弹种。 `Mixed` 从经典平原开始，`MixedFortress` 从中央要塞开始。
- 省略 `-Demo` 即自然开局。带 `-Demo` 时会自动构造开局战况，适用于建造、设施、要塞、破墙和弹种实验。在两个混合实验内，可按 F8 切换配方和地图。更换地图会新开一局并保留当前配方。储备实验可按 F7 打开购买面板。
- 原有单项开关和 `-CheckControls`、`-CheckBattleTools` 继续可用，应独立于 `-Scenario` 调用。

每次启动都会在本机 LOCALAPPDATA 下的 BallWar Dev Sessions 创建独立目录。终端会显示目录路径，也可通过 -OutputRoot 指定位置。游戏会核对启动标记和实际 user://，验证失败则在读取存档前退出。

| 操作 | 快捷键 |
|---|---|
| 显示或隐藏面板 | F8 或点击左下角「调试」 |
| 暂停与继续 | F9 |
| 暂停时前进一物理步 | F10，每次相当于 1/60 模拟秒 |
| 1×、2×、5×、10×、20× | 面板按钮，或面板开启时按 1、2、3、4、5 |

面板显示模拟时间、从开局起算的现实耗时、实际/目标倍速与 FPS。现实耗时包含暂停。暂停时实际倍速显示 0。返回菜单、结束战局或新开一局后，速度恢复为 1×。

## 同一模拟时钟

炮台、控制仓、炮弹、事件生效和胜负检查使用同一个 60 Hz 步长。倍率控制只调度每个现实秒执行的 tick 数。事件可在 UI 播放的同时按模拟 tick 生效。胜负读取战场格子数据，HUD 依旧按自身节奏刷新。现实时间只用于测量实际倍速。高倍速下，一帧最多执行的物理步数有上限，界面按实际推进速度显示。

## 复测

以下命令验证隔离、面板开关、20× 调度、暂停、精确一步、继续、重新开局和返回菜单：

```powershell
.\tools\start_dev_speed.ps1 -Godot 'D:\Godot\4.7.1\Godot_v4.7.1-stable_win64_console.exe' -CheckControls
```

Windows Git Bash 下可复用既有探针，只比较同 seed、同画质、同地图和同长度的轨迹：

```bash
export GODOT_BIN=/d/Godot/4.7.1/Godot_v4.7.1-stable_win64_console.exe
BALLWAR_TEST_SPEED=1 bash scripts/tests/determinism_probe.sh speed1 85
BALLWAR_TEST_SPEED=20 bash scripts/tests/determinism_probe.sh speed20 85
bash scripts/tests/compare_traces.sh path/to/trace_speed1.tsv path/to/trace_speed20.tsv
```

探针在开局后立即记录 tick 0，再切换目标速度。报告末尾的无头耗时受固定帧参数限制，实测倍速以窗口数据为准。

## Windows 真实窗口

Godot 4.7.1，1120×720、限制 60 FPS、RTX 5060 Laptop，40×40 中画质基础局，种子 12345。在每档跑 22 模拟秒。

| 目标 | 现实耗时 | 实际 |
|---:|---:|---:|
| 1× | 21.930 s | 1.003× |
| 2× | 11.035 s | 1.994× |
| 5× | 4.406 s | 4.993× |
| 10× | 2.210 s | 9.953× |
| 20× | 1.112 s | 19.790× |

五档在 tick 0–1320 的模拟摘要一致。85 秒无头对照的五档在 tick 0–5100 一致，首次事件均在 tick 4142 生效。12 个既有 runner 无脚本错误并通过。普通用户目录无隔离启动标记时退出码为 5，测试偏好文件的哈希保持一致。

这些结果基于当前种子和配置。高密度、Android、存档继续和跨机器一致性各有独立验收范围。

## P1 · 推进到关键战况

打开「推进条件」，选择目标并点击「开始推进」。目标选项包含指定模拟时间、首次发射、在场弹量、下一次自然事件生效、炮塔低于指定生命比例、首次摧毁、占地比例和对局结束。生命与占地可以指定阵营或选择任意阵营。在正常 1× 时启动推进会使用 20×，已选其他速度时沿用该档。达到条件后停在第一个满足条件的物理边界，暂停并恢复目标 1×。战争结束会停表并显示结果。按 Esc 可随时取消加速并恢复 1×，已暂停的对局保持暂停。

## P2 · 构造战况

「构造战况」可给指定阵营加控制球、排入指定发射数量、立即启动随机事件、调整炮塔生命、摧毁炮塔或布置高密度弹幕。事件效果仍由模拟时钟生效。弹幕在所选阵营实际占领的格子内生成，使用现有对象池和当前画质弹量上限。构造成功后，面板显示「调试构造战况」，直到返回菜单或重开。启动目录与正常存档隔离。

在 Windows 用启动器的 -CheckBattleTools 运行推进和构造专项验证。测试覆盖了自然发射和事件触发，时间目标精确停在 tick 15，并构造出 2,800 发持续超过一个物理步的弹幕。无渲染极速模拟继续使用上面的 Git Bash 探针命令。

## P1/P2 分支复测

普通战局 22 模拟秒的窗口实测分别为 1.004×、2.005×、4.975×、9.917×、19.796×。五档到 tick 1320 一致。扩充后的摘要包括炮台角度与发射状态、炮弹方向与命中计时、控制仓排队修正、待生效事件和对局时钟。无头五档到 tick 5100 的摘要一致，首次自然事件在 tick 4142 生效。摘要便于故障定位，未保存或比较全局 RNG 的内部状态。

高密度窗口样本从 2,800 发开始，设为 20× 后推进 5 模拟秒，实际用了 1.670 秒（2.993×），停在 tick 300，仍有 1,620 发在场。普通战局与构造压力样本的硬件吞吐差异较大，测量未改变每步 1/60 秒。
