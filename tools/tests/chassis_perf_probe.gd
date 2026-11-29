extends SceneTree

# V03.1/V03.2 性能取证：机架到底花了什么，花在哪。
#
# 四件事：
#   1 静态结构是否每帧重建 —— 用 BoardChassis.redraw_count 的直接计数回答，
#      不靠推断。若 _draw() 每帧都跑，计数会跟着帧数涨。
#   2 每帧真正的 canvas draw call 数（Viewport.get_render_info），这才是
#      帧时间对应的量；机架把一个静态命令表交给渲染器，命令表每帧都要重放。
#   3 帧时间用中位数 / p95 / p99，不取最好值。
#   4 两个场景：空闲（开局，弹量低）与高弹量（持续投球把弹幕拉满）。
#
# 非 headless：headless 没有真实光栅化，draw call 与帧时间都不可信。

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const PHASE_SECONDS: float = 2.5

var _main: Node = null
var _frames: Array[float] = []
var _drawcalls: Array[int] = []
var _objects: Array[int] = []
var _bullets: Array[int] = []
var _last_usec: int = 0
var _measuring: bool = false


func _initialize() -> void:
	call_deferred("_run")




func _run() -> void:
	_main = MAIN_SCENE.instantiate()
	_main.name = "PerfProbe"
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
	for i in 4:
		await process_frame

	var chassis: Node2D = _main.board_chassis
	if chassis == null or not is_instance_valid(chassis):
		print("[Perf] ERROR: no chassis")
		quit(2)
		return

	# ---- 空闲 ------------------------------------------------------------
	var before: Dictionary = chassis.instrumentation()
	await _measure("idle")
	var after: Dictionary = chassis.instrumentation()
	_report("idle", before, after)

	# ---- 高弹量 ----------------------------------------------------------
	for t in 6:
		for fid in [GameConfig.Faction.BLUE, GameConfig.Faction.RED,
				GameConfig.Faction.GREEN, GameConfig.Faction.YELLOW]:
			for k in 4:
				_main._add_ball_to_chamber(fid)
		await _spin(1.2)

	before = chassis.instrumentation()
	await _measure("dense")
	after = chassis.instrumentation()
	_report("dense", before, after)

	print("[Perf] RESULT: see rows above (frame_ms median/p95/p99, canvas draw calls, chassis redraws)")
	quit(0)


func _spin(seconds: float) -> void:
	var end: int = Time.get_ticks_msec() + int(seconds * 1000.0)
	var vp: Viewport = get_root()
	while Time.get_ticks_msec() < end:
		await process_frame
		if not _measuring:
			continue
		var now: int = Time.get_ticks_usec()
		if _last_usec > 0:
			_frames.append(float(now - _last_usec) / 1000.0)
		_last_usec = now
		_drawcalls.append(int(vp.get_render_info(Viewport.RENDER_INFO_TYPE_CANVAS, Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME)))
		_objects.append(int(vp.get_render_info(Viewport.RENDER_INFO_TYPE_CANVAS, Viewport.RENDER_INFO_OBJECTS_IN_FRAME)))
		if _main != null and is_instance_valid(_main) and _main.runtime != null \
				and is_instance_valid(_main.runtime.bullet_pool):
			_bullets.append(_main.runtime.bullet_pool.active_bullets.size())


func _measure(_label: String) -> void:
	_frames.clear()
	_drawcalls.clear()
	_objects.clear()
	_bullets.clear()
	_last_usec = 0
	_measuring = true
	await _spin(PHASE_SECONDS)
	_measuring = false


func _report(label: String, before: Dictionary, after: Dictionary) -> void:
	if _frames.is_empty():
		print("[Perf] %-6s no samples" % label)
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
	var b: Array[int] = _bullets.duplicate()
	b.sort()
	print("[Perf] %-6s frames=%d  ms avg=%.3f p50=%.3f p95=%.3f p99=%.3f max=%.3f  canvas_draws p50=%d max=%d  canvas_objects p50=%d  bullets p50=%d max=%d  chassis_redraws +%d  setups +%d" % [
		label, n,
		total / float(n), f[int(float(n) * 0.5)], f[mini(n - 1, int(float(n) * 0.95))],
		f[mini(n - 1, int(float(n) * 0.99))], f[n - 1],
		d[int(float(n) * 0.5)], d[n - 1], o[int(float(n) * 0.5)],
		b[int(float(n) * 0.5)], b[n - 1],
		int(after["redraw_count"]) - int(before["redraw_count"]),
		int(after["setup_count"]) - int(before["setup_count"]),
	])
