# 七方王城联机结算插画

本项目原创矢量素材，沿用仓库 MIT 许可。没有引入第三方贴图或字体。左半幅为晨光，右半幅为烽火。每幅按 398 × 684 逻辑像素设计，输出为二倍分辨率。阵营、门楼、统计数字和玩家文字由联机客户端根据终局数据填充。

- 输入为 source/lan_verdict.svg，清单为 lan_verdict.asset.json。
- 在新的证据目录中使用 D:\AgentGamePipeline\bin\asset-ai.cmd 的 test 和 consumer-test，消费引擎为 godot，profile 为 vector_ui。consumer 只用于隔离的导入检查。
- 交付纹理为 assets/ui/lan_verdict.png，SHA-256 为 697397e0950d96e402c7aa853804cbbcd0db0dc3a198cbd68f113e396ecb8789。联机包将其与外置脚本一同分发。
- 布局和界面交互见 tools/playtest/lan_result.gd。部署前应在实窗分别查看胜利、落败、无战报和低特效状态。
