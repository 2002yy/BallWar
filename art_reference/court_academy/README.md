# 王城指挥官研修图集

项目原创矢量图集，沿用项目许可。源文件为 source/court_academy.svg。使用 D:\AgentGamePipeline\bin\asset-ai.cmd 的 publish、test 与 consumer-test，消费引擎 godot，profile 为 vector_ui。隔离工作副本的导入检查在 consumer 中。

- 1920 × 896 像素。首行每格 320 × 320，依次为双剑、城堡、金币、羽箭、盟书、罗盘。
- 从 y=320 开始的六面底纹每格 320 × 480，最后 96 像素高为三条 640 宽的按钮纹理。
- 交付文件为 assets/ui/court_academy.png。SHA-256 为 0ad1cef68a383e706a0cf9a84e3eb03ad0d4d4c7bf6f3b5f19666bc1b3b56bf0。
- 右侧晨光王城来自项目原有的 lan_verdict 图集。数字、解锁、主辅标记和推荐由 scripts/ui/CourtAcademy.gd 根据草案绘制。
