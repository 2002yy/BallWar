# P4.2 MultiMesh 炮弹批量渲染原型

状态：原型，默认关闭。生产路径仍是每颗炮弹一个 `Node2D`。
提交：`feat/p42-multimesh`，基于 main `15a361e`。

## 1. 目标与非目标

目标：把"每颗炮弹 = 一个 CanvasItem + 每次重绘 3–5 个图元"换成"按阵营/视觉档位合并的实例化绘制"，减少提交与节点呈现开销，同时保持位置、大小、阵营颜色和现有观感。

非目标（本批明确不做）：

- 不改碰撞、发射、目标选择、随机流、存档结构。
- 不把任何渲染插值位置写回模拟；实例位置只读 `bullets.global_position`。
- 不替换默认渲染路径；不改玩法参数与画质分档。
- 不把拖尾降级当成收益来源：三组都在同一视觉压力规则下比较。

## 2. 三种布局

由环境变量 `BALLWAR_BULLET_LAYOUT` 选择，`GameSceneBuilder.create_battlefield` 只在批量模式下挂载 `BulletBatchLayer`：

| 布局 | 弹体 | 拖尾 |
|---|---|---|
| `nodes`（默认） | 每颗 `Bullet._draw` | 现有 `BulletTrailLayer` |
| `batch` | `MultiMeshInstance2D`，按阵营/档位分层 | 现有 `BulletTrailLayer` |
| `batch_trail` | 同上 | `BulletBatchLayer` 的两个 MultiMesh（圆点 + 线段） |

批量模式下 `Bullet._draw` 直接返回；节点、对象池、生成序号、`step_order` 全部保留，所以回收/复用/存档恢复路径不变。

## 3. 视觉保真

`scripts/render/BulletSpriteBaker.gd` 把 `BulletRenderer` 的图元按解析覆盖率烘焙成纹理：

- 弹珠机风（默认）：暗底盘、提亮主体、白弧高光、镜面点、暗色副点。
- 机械能量风：投影、深色壳、主体、弧形缘光、镜面点。
- 再分别提供 `full` / `reduce` / `simple` 三个档位，和运行时视觉压力一一对应。

每个阵营一种纹理，实例尺寸 = 3 × `bullet.get_visual_radius()`，与节点路径的圆半径完全同源。纹理在首次使用时惰性烘焙并缓存。

拖尾批量层复刻 `BulletTrailLayer._draw` 的采样步长、透明度、线宽与白点规则，颜色走实例色，纹理只有"圆点"和"柔边条带"两张。

固定夹具实测（504 发、4 阵营、同位置、无模拟）：弹体核心 10×10 px 完全一致；整图平均差 9.7/255，差异集中在 1px 暗色外环——批量纹理缩放后外环约 0.5px，比节点几何描边软。正常视距观感一致，但不是像素级一致；要严格一致需要把外环拆成独立实例层。C 组拖尾的观感偏离更大（23.2/255），不建议接入。

## 4. 上传成本

每帧的批处理分两步，并且**只在数据真的变化时才做**：

1. 视觉签名（`step_calls`、`next_spawn_serial`、回收/过期计数、活跃数、视觉档位哈希）不变 → 跳过，GPU 上的实例数据继续有效。
2. 变化时：遍历 `pool.active_bullets` 按 `faction × variant` 分桶（预分配桶，不建字典），再为每个非空桶写一次 `MultiMesh.buffer`（2D 变换 8 float/实例）。

实测（冻结、强制每帧上传、6000 发）：遍历分桶 3.1–3.6ms，写缓冲 3.8–4.3ms，`MultiMesh.buffer` 提交 0.14ms；逐实例 `set_instance_transform_2d` 约 4.5ms。**提交不是瓶颈，GDScript 循环才是。**

仅变化上传后，冻结 6000 发从 11.7–12.4ms 降到 3.2–4.2ms（Mobile），GL 从 11.2ms 降到 5.6–7.5ms。

拖尾按 22ms 节奏同步（与拖尾重绘间隔同量级），不参与每帧上传。

`BulletBatchLayer.get_metrics()` 记录 `upload_usec_last/total/samples`、`build/fill/submit/api` 分段耗时和跳帧数，矩阵探针逐帧采样。

## 5. 测量入口

`tools/tests/multimesh_perf_matrix.gd`：

- 真实 `Main.tscn`、40×40、高画质、种子 424242、1920×1080、VSync 关、帧率上限 0。
- 档位 0 / 200 / 1000 / 2800 / 6000，每档 3 次重复 × 6 s，预热 1.5 s。
- `normal`：模拟持续运行并按目标量补弹；`churn`：额外按 8%/s 回收再补弹，覆盖生成/回收。
- 记录：帧时间 p50/p95/p99、物理阶段墙钟（`physics_frame → process_frame`）、`MultiMesh` 上传耗时、canvas draw calls/objects、实际在途数量、对象池活跃/空闲/峰值、静态内存。
- 压测夹具：格子归属统一为 0 号阵营，只注入 0 号阵营炮弹，否则经典规则下炮弹进入敌方格立即销毁，无法维持 1000+ 在途。报告必须标注这不是可达对局状态。

## 6. 已知风险

1. **上传是每帧 GDScript 循环。** 6000 发时约 7ms（遍历 3.1–3.6 + 写缓冲 3.8–4.3），提交只有 0.14ms；动态回收率高时几乎每帧都要上传，Mobile 的收益会被吃掉（2800 发正常模拟 2.6–3.4ms，churn 下 10.4–10.6ms）。继续优化应把写缓冲搬到 C++/`RenderingServer`，或让池维护紧致的位置数组。
2. **2D MultiMesh 在 4.7.1 需要 `mesh`。** 不设 `QuadMesh` 时 RD 渲染器不画实例（`_multimesh_re_create_aabb` 报 `mesh.is_null()`），这是本批踩到的实坑。
3. **纹理烘焙是近似。** 弹体核心尺寸一致，但 1px 暗环缩放后变软（整图平均差 9.7/255）；需要像素级一致时把外环拆成独立实例层。
4. **拖尾批量只在低中压力有意义。** 高弹量时现有视觉压力会直接关闭拖尾，此时 C 组与 B 组等价；且 C 的同步在 504 发时就要 4.5–4.9ms，观感偏离也更大。
5. **渲染层仍在 game_layer 下。** 冻结/暂停探针要显式让批量层继续同步，否则截图会空白（`process_mode` 默认继承）。
6. **6000 发是物理问题。** 单步 12.4–15.6ms，8 步/帧上限；两种布局都会落在 140ms 左右，不能用 6000 发的帧时间评价渲染收益。

## 7. 复现

```
BALLWAR_VSYNC=0 BALLWAR_FPS_LIMIT=0 \
BALLWAR_BULLET_LAYOUT=batch_trail BALLWAR_MM_MODE=normal \
BALLWAR_MM_TIERS=0,200,1000,2800,6000 BALLWAR_MM_REPS=3 BALLWAR_MM_SECONDS=6 \
godot --path . --rendering-method mobile --resolution 1920x1080 \
  --script res://tools/tests/multimesh_perf_matrix.gd
```

无头契约测试：`tools/tests/run_headless_suite.sh MultimeshBatchTestRunner`。
