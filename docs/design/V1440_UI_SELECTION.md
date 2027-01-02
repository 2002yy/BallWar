# V14-40 同门争夺 · 2027-01-02

基线 94216bb，游戏 518b71df93397a6799119480dac5a13049b92551，分支 codex/v145-treaty。游戏树 26778cb28f4b0d4a726b2ed8461ae8dde7f2ec8f。桌面验收目录 _G0_acceptance/v1440，先看 index.html。仅改 ArsenalPanel 和 ArsenalDuelTestRunner。计分、物理、正式权限、存档格式和资源不变。

## 选择依据

原版只能还原当下。A 报易手次数与格差，B 报顺序，C 同时显示。a.patch、b.patch、c.patch 及 u/a/b/c.log 对应试版。经授权用 OpenCode Go 订阅的 DeepSeek V4.1 Flash，仅发核过的匿名游戏图和问题。answers 下 9 份单图、4 份同帧对照有效，失败请求不计。图序互换后 A 对 B、A 对 C 均偏好 A 快读，B/C 更便于还原过程。属于同一个模型的重复比较，不能当作四名玩家投票。

定稿先给 A，领先状态不再变化 48 个物理步后原位展开最近五个状态，末项加底色。fw 读出完整南门顺序，fn 读出北门末五项和全局平分，也识别缺失的前段。fy 读出双方各 7 格、易手一次和我方领先 8 分，但随后又写了“平手0格”，措辞有矛盾。快读期没有顺序，末段易手若不足 0.8 秒即结算，本轮没有时间再展开。未验证真人反应时间。review.py 核验 13 份记录和图片哈希，report_test.py 在 Edge 宽 1280、390 下逐个切换并解码 12 张图，见 audit.log。

## 复现和边界

同门且领先状态首次变化后才出现提示。按实际占格从上轮保留格初始化，逐物理步在对决更新之后采样。只记录不同的连续状态，平手不计易手，跨平手比较两个非平手领先方。省略号只截历史，次数累计全轮。结算、重试清空，分攻不显示。

用 view.gd 和 isolated.py 加载 Windows 导出 PCK，按每秒 60 步运行。以下两轮指令依次为左炮、右炮，比分按左右排列。

| 场景 | 首轮 | 第二轮 | 第二轮实测 |
| --- | --- | --- | --- |
| south 我方在左 | 110 / 110 | 110 / 110 | 第 117 步平，122 对方领先，仅持续一步，123 平，127 我方领先，175 展开。我→平→敌→平→我，易手 2 次，16 比 0 |
| rush 我方在右 | 111 / 112 | 110 / 114 | 我→敌→我→平→我，易手 2 次，0 比 16 |
| north 我方在右 | 011 / 012 | 012 / 011 | 共 11 个状态，末五个我→平→敌→平→敌，只易手 1 次，8 比 8 |

- f.log 和 full.log 为 OpenGL 960×540、1280×720，default.log 为 Vulkan 960×540。每条路径各六局第二轮各采样 300 步，复算占格走势、计分、收起展开和结算。另三局比分 8 比 9、13 比 8、10 比 10。四轮、重试、固定同门复盘 48 比 26 均通过。slow.gd 和 slow.log 固定 15 FPS，绘制从 120 跳到 124 仍记录 122 的反超。此为模拟漏绘，不能推断设备性能。
- 九组日志 ArsenalDuel 894，BattleEntry 1383，RoyalCourt 11332，CourtModes 436，CourtBounty 269，FieldDiplomacy 130，FieldOrders 82，FieldDesk 1084，CommandSignal 37。maps.log 覆盖 12 地图和变体，178 项无失败。复用素材，court_academy、lan_verdict 管线校验 PASS，消费端验收 PENDING。
- compat-*.log 记录用 V14-39 生成的隔离普通战局 180→192、悬赏 600→611。旧进行中战局仍建议原版本继续。package.log 验证 ZIP 四项，ZIP SHA-256 为 b5ff1a337c297108fd40e5146df008c093c3a3dbb494cf19b59ecfe9670a803b。boot.log 根入口实启并在隔离目录迁移，旧档和已有新预设保留。未测安卓、旧联机和真人。
- acceptance.json 新增待复核 v1439 运行文件 151062816 字节，默认入口已迁至 v1440。保留旧包及复测依赖，未清理历史版本。

## 未修的邻近发现

见 docs/ADJACENT_FINDINGS.md，均为 P2。AR-02 在 ArsenalPanel、CourtGround、TurretRenderer 复测小窗末段争夺、弹道和材质，防止漏读。VA-01 在 CourtBriefing 等验证首次操作避免错点，VA-02 在 FieldDiplomacy 等验证情报和撤令防误发，VA-03 在 CourtDraft 等验证进化与只换锦囊防误选。
