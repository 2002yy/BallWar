# 七方王城联机战场图集

本项目原创矢量素材，沿用仓库 MIT 许可。未使用外部贴图和字体。

- 源图为 source/lan_siege.svg，清单为 lan_siege.asset.json。按行排列 4×2 个 256 像素方格，对应底座、炮管、可着色顶盖、角楼、松树、岩石、墙砖和门楼。
- 在隔离证据目录使用 D:\AgentGamePipeline\bin\asset-ai.cmd 的 test 和 consumer-test。consumer 用于 Godot 的 vector_ui 消费检查。
- 输出为 assets/ui/lan_siege.png，SHA-256 为 b6359c3d926ed2397b2b414887c55047b58e177e3638c99dbc236b17c1b69e42。联机包按原图分发。
- 消费端见 tools/playtest/lan_siege.gd。炮塔原点在单格中心，底座固定，炮管和着色顶盖随瞄准方向旋转。门楼与交互共用 CourtArt.gate_sprite 的位置和尺寸。
