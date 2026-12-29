# 七方王城 · 双人联机实验

一台主机计算弹道、伤害、领土和胜负。每名玩家用独立的 Godot 窗口操作，约每秒接收 10 份战况更新。客户端只渲染公开战况和本席身份，不启动本地模拟。0 号是君主，2 号随机分配隐藏身份。1、5 号可接 Flash，3、4、6 号继续由原生 AI 控制。

## 试玩

- 两席到齐自动开战。点击地图上的炮塔、门楼或右边目标，再点集火。集火持续 10 秒，从接令起冷却 16 秒。点选炮塔后可以公开讨伐，点门楼后可以公开护驾。
- 王城陷落时，存活且控制两座门楼的野心家独胜，否则叛军胜。消灭全部叛军时王廷胜。以主机发回的结算为准。
- 每位玩家使用独立存档目录。掉线后客户端自动重试，离线满 6 秒由主机在下次可集火时托管，重连保留冷却。已关闭的独立客户端可用同一张票再加入。主机进程退出后无法续局。
- 当前是战术试玩，保留自动战斗，只开放集火和公开宣言。未接入私约、手动经济操作、声音或正式菜单。两个客户端共享同一台机器时，可以看到对方屏幕。

## Windows 大厅

解压完整文件夹，双方各自启动 BallWarLAN.exe。房主选择自己的局域网并创建房间，点击「复制邀请码」，私下发给一位好友。好友在大厅粘贴并加入。邀请码自带地址和房间证书指纹，只能换取一次客席。游戏包版本不同不会占用邀请码。房主能看到主机状态，限可信局域网使用。

- 房间存在期间保留大厅窗口。关闭战场后在原大厅点击「重新进入战场」，无需再发邀请码。退出整个大厅会结束该端的房间会话。
- 接收不到连接时先核对双方是否在同一局域网、有无客户端隔离、房主选择的网卡是否正确。不要把端口转发到公网。没有可用私网地址时可用本机练习。
- 便携版五个电脑席位均在本地决策，不调用模型。开发者可用下方 CLI 单独启用经授权的 Flash 实验。界面版房间和 CLI 票据模式分别运行。
- 房间日志和私人会话写入本机 %LOCALAPPDATA%/BallWarLAN，不在安装目录。分享时只发原始压缩包，勿发送会话目录。

## 从源码运行

在下述 Python 和 Godot 环境中，执行 `py -3.12 -B lobby.py --godot $godot --pack $pack` 启动大厅。构建时用 PowerShell 7 执行 `./build_lan.ps1 -Destination $out -Godot $engine -Pack $pack`，其中 $engine 是 Godot 4.7.1 非控制台版，$out 为新目录。另需 PyInstaller 6.17。生成目录为 dist/BallWarLAN。

## 本机双窗口

需要 Windows、Python 3.12、主机 Python 包 cryptography（实测 48.0.0）、Godot 4.7.1 控制台版和同一个 V14-1 Windows PCK。以下命令在本文件所在目录执行。主机输出目录必须是新目录。两个窗口均关闭后本机演示自动停止。也可在房间目录新建空文件 stop。

```powershell
$godot = "D:/Godot/4.7.1/Godot_v4.7.1-stable_win64_console.exe"
$pack = "D:/BallWarTrials/Game/BallWar.pck"  # 改成实际位置
$room = "D:/BallWarTrials/room-$([guid]::NewGuid())"
py -3.12 -B lan.py demo $room --godot $godot --pack $pack
```

默认不请求任何模型。可在主机命令后加 `--flash-rounds 2`，仅限已有授权的 OpenCode Go 订阅和预装的 Invoke-GoFlash.ps1。每个模型席位最多请求 2 次，最多共 4 次。预检不通过不启动模型局。对局中仅向该席发送固定模板中的目标、公开血量、上次集火、宣言、门楼和合法候选编号，拒绝数字以外的输出。模型可在冷却时思考。到行动时间还没有答案就先由本地规则代打，迟到的选择最多保留到采样后 48 秒，执行前再次检查。超时、非法或次数用完均由本地规则接手。只有 events.jsonl 中 source 为 flash 的成功 receipt 才算实际执行的模型决定。

## 两台电脑试连

在可信局域网内使用。双方持有同版本的脚本和游戏包。主机指定自己的私网 IPv4 地址和一个可用端口，默认仅监听 127.0.0.1。工具不会改防火墙、设置公网转发或使用中继。客户端使用房间票内的证书建立 TLS 连接。仅将 seat2.json 私下交给另一位玩家，保留 seat0.json 自用。房间目录包含种子和全部入场票，请勿共享整目录。持票者在席位离线时可接管该席。

```powershell
# 主机终端
py -3.12 -B lan.py host $room --godot $godot --pack $pack --bind 192.168.1.20 --port 28943

# 主机另开终端加入 0 号，变量与主机相同
py -3.12 -B lan.py join "$room/client0" --godot $godot --pack $pack --ticket "$room/seat0.json"

# 客机用自己的 Godot、PCK 路径和收到的票
py -3.12 -B lan.py join "D:/BallWarTrials/guest" --godot $godot --pack $pack --ticket "D:/BallWarTrials/seat2.json"
```

## 回归

`py -3.12 -B -m unittest discover -s . -p "test_*.py"`。在全新目录用 demo 加 `--probe --seed 1797259265237` 可复测两席输入、断线与托管。探针点击炮塔、集火、宣言并在重连后争乙门，后续放手观察。检查 client0 和 client2 里的 live.png、client2/rejoined.png、双方 end.png、主机 events.jsonl 和 result.json。每次使用新目录，不能用探针局判断真人理解度或公平性。
