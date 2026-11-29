extends SceneTree

# V03.3 收口：新旧控制仓渲染路径的同构建 A/B 开销取证。
#
# 为什么不用"跑两遍进程再比"：同一条路径连续两次 idle p50 差到 2.9 vs 4.9ms，
# 进程间噪声（热状态、弹量、后台任务）比两条路径的真实差异还大，那种数字
# 只能得出主观看感。这里改成**同一进程内**交替测：
#
#   1 起真实对局，把四个仓塞满控制球，冻结物理之外的一切随机；
#   2 每帧对每个仓 queue_redraw()，让舱体绘制成为这一帧的主要工作；
#   3 分三段连续测量：v033 → legacy → v033。最后一段用来发现漂移/热降频，
#     若首末两段对不上，说明这台机器的噪声仍然压不住，结论只能给方向。
#
# 路径切换靠直接改静态缓存 `_path_override`（渲染层本来就用它做 A/B）。
#
# 指标：每帧毫秒（p50/p95/p99）+ canvas draw calls / objects。
# 不用绘制原语数代替测量；原语数只在注释里说明结构差异。
#
# 非 headless：headless 没有真实光栅化。

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const RENDERER = preload("res://scripts/ChamberRenderer.gd")

const FRAMES_PER_PHASE: int = 360

var _main: Node = null
var _chambers: Array = []
var _frames: Array[float] = []
var _drawcalls: Array[int] = []
var _objects: Array[int] = []
var _last_usec: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0

	_main = MAIN_SCENE.instantiate()
	_main.name = "ChamberPerfProbe"
	get_root().add_child(_main)
	for i in 8:
		await process_frame

	_main.selected_grid_size = 40
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_HIGH
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_time_limit_minutes = 1
	_main.selected_save_slot = 5
	_main.match_seed = 424242
	_main._start_game(40, true, false)
	for i in 6:
		await process_frame

	var chambers: Dictionary = _main.runtime.chambers
	for fid in chambers.keys():
		var c = chambers[fid]
		if c != null and is_instance_valid(c):
			_chambers.append(c)
	if _chambers.is_empty():
		print("[ChamberPerf] ERROR: no chambers")
		quit(2)
		return
	print("[ChamberPerf] chambers=%d grid=40 vsync=off" % _chambers.size())

	# 塞球：控制球越多，舱体重绘越重，路径差异才盖得住噪声。
	for t in 6:
		for fid in [GameConfig.Faction.BLUE, GameConfig.Faction.RED,
				GameConfig.Faction.GREEN, GameConfig.Faction.YELLOW]:
			for k in 4:
				_main._add_ball_to_chamber(fid)
		await _spin(0.6)
	var balls: int = 0
	for c in _chambers:
		balls += c.balls.size()
	print("[ChamberPerf] control_balls=%d" % balls)

	# 冻结对局：否则投球、发射、结算会让三段的画面内容不一样，draws 与帧时间
	# 就不可比（实测出现过第三段 draws 掉回基线、因为舱体被重建）。绘制不受
	# process_mode 影响，冻结后仍能逐帧强制重绘。
	_main.process_mode = Node.PROCESS_MODE_DISABLED
	for c in _chambers:
		c.set_process(false)
		c.set_physics_process(false)
	await process_frame
	print("[ChamberPerf] main frozen for measurement")

	await _phase("v033-a", "v033")
	await _phase("legacy", "legacy")
	await _phase("v033-b", "v033")

	quit(0)


# 每帧强制全部舱体重绘：让这一帧的工作量由舱体绘制主导。
func _phase(label: String, path: String) -> void:
	RENDERER._path_override = path
	_frames.clear()
	_drawcalls.clear()
	_objects.clear()
	_last_usec = 0
	var vp: Viewport = get_root()
	for i in FRAMES_PER_PHASE:
		for c in _chambers:
			if is_instance_valid(c):
				c.queue_redraw()
		await process_frame
		var now: int = Time.get_ticks_usec()
		if _last_usec > 0:
			_frames.append(float(now - _last_usec) / 1000.0)
		_last_usec = now
		_drawcalls.append(int(vp.get_render_info(Viewport.RENDER_INFO_TYPE_CANVAS,
			Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME)))
		_objects.append(int(vp.get_render_info(Viewport.RENDER_INFO_TYPE_CANVAS,
			Viewport.RENDER_INFO_OBJECTS_IN_FRAME)))
	_report(label, path)


func _report(label: String, path: String) -> void:
	if _frames.is_empty():
		print("[ChamberPerf] %-8s %-6s no samples" % [label, path])
		return
	var f: Array[float] = _frames.duplicate()
	f.sort()
	var n: int = f.size()
	var total: float = 0.0
	for v in f:
		total += v
	var d: Array[int] = _drawcalls.duplicate()
	d.sort()
	var o: Array[int] = _objects.duplicate()
	o.sort()
	print("[ChamberPerf] %-8s %-6s frames=%d ms avg=%.3f p50=%.3f p95=%.3f p99=%.3f max=%.3f  draws p50=%d p95=%d  objects p50=%d" % [
		label, path, n,
		total / float(n),
		f[int(float(n) * 0.5)],
		f[mini(n - 1, int(float(n) * 0.95))],
		f[mini(n - 1, int(float(n) * 0.99))],
		f[n - 1],
		d[int(float(n) * 0.5)],
		d[mini(n - 1, int(float(n) * 0.95))],
		o[int(float(n) * 0.5)],
	])


func _spin(seconds: float) -> void:
	var end: int = Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < end:
		await process_frame
