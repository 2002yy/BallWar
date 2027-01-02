# Roadmap / 路线图

Role / 作用: main progress board / 主进度板

This file is the single place for project direction and phase status.  
这份文档只回答项目“已经完成了什么、正在推进什么、接下来做什么、哪些内容暂缓”。

## 1. Current Line / 当前主线

- Current line: `v2.1.x`
- Latest Stable release: `v2.1.11.1`
- Previous stable milestone: `v2.1.11`
- Stable structural baseline: `v2.1.4`
### 2026-12-19 · V07 桌面版

V07-3 已通过 [#135](https://github.com/2002yy/BallWar/pull/135) 合入 main。V07-4 正在做桌面整体验收，V07-4 覆盖选图、实验室事件入口和战斗配乐。[V07-5 玩家身份](design/V07_BATTLEFIELD.md) 已加入方位、领土、指令和声音提示。后续美术成长跟随实际解锁和升级，保留同级同类外观一致。上面的 Stable 版本号是历史发布记录。下文第 2、3 节保留早期里程碑。

- [当前可玩内容、操作和验证方法](design/V07_BATTLEFIELD.md) 列出 8 张正式地图，按玩法说明地图差异、事件触发和音量控制。
- [地图与弹种设计](design/BULLET_AND_MAP_SYSTEMS.md) 的九张图是设计候选。正式列表由 `MapRules.formal_map_ids()` 生成。
- [动态战争事件池](design/G5E4C_DYNAMIC_EVENT_POOL.md) 规定抽取和公开时点。指挥、观战保持原有规则。

[V07-6 六方与八方外交](design/V07_BATTLEFIELD.md) 已实现两方议价、让地预览、限时合围和背盟。试玩时重点观察被围攻的一方能否找到援手、玩家是否愿意冒险还价，以及一方领先时盟友何时换边。

[V07-7 八方飞地与三方联军](design/V07_BATTLEFIELD.md) 加入飞地接壤、反围攻、援助、战后让地和本局恩怨。保留单方胜利。

[V07-8 战场外交](design/V07_BATTLEFIELD.md) 在策略指挥中直接点炮塔查看威胁，点选结盟对象和合围目标，核对补偿地块后发出提案。

[V07-9 战场指挥](design/V07_BATTLEFIELD.md) 点己方炮塔升级或收集建材，向盟友求援，在敌方边境选择主炮短时进攻方向。

[V08-1 交叉火力与背盟](design/V07_BATTLEFIELD.md) 选择夹击角度，观察盟友的援助与动摇，准备突袭或继续合围，在战报中核对各自贡献。

[V08-6 盟约协商](design/V07_BATTLEFIELD.md) 六方和八方可在盟友炮塔查看信用记录、约定互援、续签合围或和平解盟。保留单方胜利。

[V09-0 中央王座与双都暗战](design/V07_BATTLEFIELD.md#v09-0-中央王座与双都暗战) 已加入六方指挥的可选规则。重点试玩先打侧翼能否及时转入争夺，暗卫能否从合围提议和炮口朝向推测身份。

[V09-1 七方王城](design/V07_BATTLEFIELD.md#v09-1-七方王城) 已加入指挥入口。开局公开君主，外圈六方暗中行动。根据集火令、盟约和门楼归属推理身份，出局翻牌。优先试玩玩家能否识别第二门的威胁并及时反制。

[V09-2 王城宣言与密约](design/V07_BATTLEFIELD.md#v09-2-王城宣言与密约) 已加入公开护驾、讨伐和玩家发起的双人密约。重点盲测公开承诺是否足以取信、密约回信能否帮助试探，以及其他玩家能否从实际转火中看出端倪。

后续方向（尚未实现）

- 表情与快捷聊天先做战场短句和原创表情。点炮塔选收件方，区分盟友私信与公开喊话。短句可以表达「下一轮一起打」「需要支援」「干得漂亮」。发言不扣资源、不签约、不替玩家发射。支持静音、限频、不遮挡炮口，AI 只响应自己能看到的消息。

[V08-5 抢地与攻城](design/V07_BATTLEFIELD.md) 点己方炮塔手动蓄火，观察合围锁定后恢复开火。战场提示支持直接查看围攻者、动摇或缺弹的盟友。联军的连续命中按受击炮塔合计。下一步通过真人完整对局检查扩张、攻城、支援、战后议价能否形成多种可行选择。

[V08-4 战场可读性](design/V07_BATTLEFIELD.md) 主菜单突出战场部署，放大阵营关系、指挥按钮、外交情报和划界选项。六方和八方的弹珠仓使用短标签。

[V08-3 合围攻城](design/V07_BATTLEFIELD.md) 联军主炮蓄火后穿境攻城。点盟友主炮可以双向支援，观察可用火力和实际伤害。

[V08-2 战后划界](design/V07_BATTLEFIELD.md) 炮塔两阶段破损和击毁碎片。合围成功后可争抢、让利或接受边境分配。八方飞地提供合围残局演练。

## 2. Completed / 已完成

### Gameplay loop / 玩法闭环

- 四阵营战场争夺、角落炮台、控制仓发射节奏已经形成稳定闭环
- 基础模式、占领模式、限时模式、狂野模式已接入主流程
- 事件转盘、事件日志、胜负判断和对局结束流程已打通

### Save/load and orchestration / 保存恢复与编排

- `SaveFlowController` 已拆成 `prepare_*` / `apply_*`
- `RestorePlan.gd` 已进入主动恢复链路
- `ControlChamber.gd`、`Turret.gd`、`Bullet.gd` 各自拥有 `restore_from_state(...)`
- `Main.gd` 已明显收缩，主要承担顶层生命周期编排

### UI and product surfaces / UI 与用户面

- `StartMenu.tscn`、`GameHUD.tscn`、`SettingsPanel.tscn`、`ResultPanel.tscn` 已形成当前主 UI 结构
- 设置系统已接入：
  - 显示性能信息
  - 低特效模式
  - 事件日志显示开关
- 结算页已接入：
  - 胜利原因
  - 游戏时长
  - 最终占领率
  - 最高活跃子弹
  - 事件次数

### Runtime cleanup / 运行时收口

- `BattlefieldDecorLayer.gd` 从每帧轮询改为事件/脏标记模式
- `BulletPool.gd` 已维护峰值活跃子弹统计
- `EventRouletteController.gd` 已维护事件触发计数
- `ChamberState.gd` 已从 `ControlChamber.gd` 外提为纯状态容器

### Documentation cleanup / 文档收口

- `README.md` 作为仓库入口（9 个精选区块，链接到 `docs/`）
- `CHANGELOG.md` 作为精简版本脊柱
- `docs/`: `ARCHITECTURE.md`, `TESTING.md`, `PERFORMANCE.md`, `SAVE_SYSTEM.md`, `ANDROID_EXPORT.md`, `RELEASE_PROCESS.md`, `ROADMAP.md`
- `docs/history/` — 历史阶段记录
- `docs/technical/`, `docs/design/`, `docs/performance/` — 工程、设计、性能附录

### Public repository hardening / 公开仓库收口

- README 顶部重构：面向玩家/招聘官，30 秒看懂项目价值
- GitHub Actions CI workflow：validate + 14 个 runner 分两批并行，日志 artifact
- Android 导出脚本去本机绝对路径（`$PSScriptRoot` 相对路径）
- `export_presets.cfg` 三处不对齐修复（preset 名称、script_export_mode、version）
- 版本叙事三处统一（README / CHANGELOG / Releases 页面）
- 历史版本文档全部归档到 `docs/history/`，根目录保持干净

## 3. In Progress / 当前进行中

### Android export hardening / Android 导出固化

- 导出配置与资源压缩设置已基本对齐
- Debug APK 已进入 release 资产流；后续重点是签名包和可重复交付流程

### Chamber refactor phase 2 / 控制仓第二阶段拆分

- 当前已完成状态外提与 `ChamberBallPhysics.gd` 初步拆分
- 尚未补充 `ChamberBallPhysicsTestRunner.gd`（当前无该文件，物理拆分靠 Smoke/Integration 间接覆盖）
- 后续再继续拆出几何、绘制和保存适配边界

### Public repo hygiene / 公开仓库整理

- Release 与主 README 已按 Latest Stable / Milestone / Historical 分层对齐
- 根目录已收束为外部入口，过程文档归入 `docs/`
- 已完成，转入下一阶段视觉与音效收口

### Performance evidence capture / 性能证据归档

- 性能探针脚本已存在
- 仍需要补齐更成体系的基线记录，尤其是高压弹幕与较大网格场景

## 4. Next / 下一步

1. **V07-4 桌面验收**。已停用指挥与观战中隐藏实验室面板的定时刷新，继续核查八角笼、中央孤城的慢帧。记录模拟 tick、绘制完成和实际屏幕呈现之间的差别，检查长局、暂停恢复、继续对局、音乐与高密度特效。单次采样无法排除历史周期性卡顿。
2. **实验室扩图**。[环形迷宫](design/V07_BATTLEFIELD.md) 已可试玩，正式地图仍为八张。种子 20506 的全 AI 歼灭战在第 15 分钟仍有两方存活，快捷试玩先用限时 10 分钟。下一步用同一批种子比较迷宫和十字路口的长寿弹路径、末两方交战间隔及长局帧耗，再决定是否调整缺口。传送门另需处理出口重入、冷却读档和轨迹断点。
3. **移动端真机布局验证**：确保所有 UI 在真实 Android 设备上可用
4. **性能基线归档**：覆盖常规模式、高压弹幕（满配四阵营同时发射）、较大网格场景
5. **ControlChamber 第二阶段拆分**：继续拆出 `ChamberBallPhysics.gd` 的几何和绘制边界

## 5. Later / 中期候选

- 新手引导
- 模式说明页
- 更完整的结算统计
- Android 签名包与商店发布流程

## 6. Not Now / 暂不处理

- 在性能基线不稳定前继续扩大弹幕规模
- 把 UI 重新塞回纯代码动态生成
- 把 `docs/history/README_v*.md` 当成当前真相入口
- 在没有边界设计前大规模增加复杂特殊事件或特殊球

## 7. Canonical Doc Split / 文档分工

- `README.md`
  - 项目入口，9 个区块链接到 `docs/`
- `CHANGELOG.md`
  - 精简版本脊柱
- `docs/ARCHITECTURE.md`
  - 系统分层、归属规则、架构原则
- `docs/TESTING.md`
  - 14 个测试 runner、分类说明、运行建议
- `docs/PERFORMANCE.md`
  - 性能探针概览与基线摘要
- `docs/SAVE_SYSTEM.md`
  - 存档槽、备份恢复、版本校验、输入清洗
- `docs/ANDROID_EXPORT.md`
  - Android 导出检查清单
- `docs/RELEASE_PROCESS.md`
  - 打包与发布流程
- `docs/ROADMAP.md`
  - 当前方向、已完成、下一步、暂缓项
- `docs/history/README.md`
  - 历史阶段索引
- `docs/technical/AI_HANDOFF_CURRENT.md`
  - AI / Codex 接管卡片
