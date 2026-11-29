extends SceneTree

# 按钮层开销：同构建、同场景，只切"按钮可见 / 不可见"。
#
# 为什么不跨构建比：跨构建会同时改变脚本、批处理、着色器缓存，测出来的差值
# 归因不到按钮层。这里保持一切不变，只把四个 +球 按钮与三个功能按钮藏起来，
# 差值就是这一层真实的代价。
#
# 同时读两个重绘计数：
#   GlassButton（设置/暂停/退出）—— 只有状态变化才重绘，空闲时应当为 0 次/秒
#   EnergyButton（+球）          —— 带呼吸，每帧重绘，次数应当 ≈ 帧数
#
# 非 headless：headless 没有真实光栅化。

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const PHASE_SECONDS: float = 3.0

var _main: Node = null
var _frames: Array[float] = []
var _drawcalls: Array[int] = []
var _bullets: Array[int] = []
var _last_usec: int = 0
var _measuring: bool = false


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_main = MAIN_SCENE.instantiate()
	_main.name = "ButtonCostProbe"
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

	var side: Array = _side_buttons()
	var balls: Array = _add_ball_buttons()
	if side.size() != 3 or balls.size() != 4:
		print("[BtnCost] ERROR: side=%d balls=%d" % [side.size(), balls.size()])
		quit(2)
		return
	print("[BtnCost] buttons: glass=%d energy=%d" % [side.size(), balls.size()])

	# 三阶段：可见 → 隐藏 → 可见。第三段是对照，排除"越跑越快/越跑越慢"的漂移。
	var counts: Dictionary = _counts(side, balls)
	await _measure("visible")
	var r1: Dictionary = _summary("visible", _delta(counts, _counts(side, balls)))

	_set_visible(side, balls, false)
	await _measure("hidden")
	var r2: Dictionary = _summary("hidden", {})

	_set_visible(side, balls, true)
	await _measure("visible2")
	var r3: Dictionary = _summary("visible2", {})

	print("[BtnCost] delta  visible-hidden: ms p50 %+.3f  p95 %+.3f  canvas_draws p50 %+d" % [
		float(r1["p50"]) - float(r2["p50"]),
		float(r1["p95"]) - float(r2["p95"]),
		int(r1["draws"]) - int(r2["draws"]),
	])
	print("[BtnCost] drift  visible2-visible: ms p50 %+.3f (越小越可信)" % [
		float(r3["p50"]) - float(r1["p50"]),
	])
	print("[BtnCost] RESULT: 见上方三行；redraw 列给出每段的重绘次数")
	quit(0)


func _side_buttons() -> Array:
	var hud = _main.game_layer.get_node_or_null("UICanvas")
	if hud == null:
		return []
	var out: Array = []
	for n in ["SettingsButton", "PauseButton", "ExitButton"]:
		var node = hud.get_node_or_null(n)
		if node != null:
			out.append(node)
	return out


func _add_ball_buttons() -> Array:
	var layer = _main.game_layer.get_node_or_null("ControlButtons")
	if layer == null:
		return []
	var out: Array = []
	for child in layer.get_children():
		if child is EnergyButton:
			out.append(child)
	return out


# 老构建没有插桩，用 has_method 兜住，这样同一份探针能跑改前/改后两次。
func _counts(side: Array, balls: Array) -> Dictionary:
	var s: int = 0
	for n in side:
		if n.has_method("instrumentation"):
			s += int(n.instrumentation()["redraw_count"])
	var b: int = 0
	for n in balls:
		if n.has_method("instrumentation"):
			b += int(n.instrumentation()["redraw_count"])
	return {"glass": s, "energy": b}


func _delta(from: Dictionary, to: Dictionary) -> Dictionary:
	return {
		"glass": int(to["glass"]) - int(from["glass"]),
		"energy": int(to["energy"]) - int(from["energy"]),
	}


func _set_visible(side: Array, balls: Array, on: bool) -> void:
	for n in side:
		n.visible = on
	for n in balls:
		n.visible = on


func _measure(label: String) -> void:
	_frames.clear()
	_drawcalls.clear()
	_bullets.clear()
	_last_usec = 0
	_measuring = true
	var end: int = Time.get_ticks_msec() + int(PHASE_SECONDS * 1000.0)
	var vp: Viewport = get_root()
	while Time.get_ticks_msec() < end:
		await process_frame
		var now: int = Time.get_ticks_usec()
		if _last_usec > 0:
			_frames.append(float(now - _last_usec) / 1000.0)
		_last_usec = now
		_drawcalls.append(int(vp.get_render_info(Viewport.RENDER_INFO_TYPE_CANVAS,
			Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME)))
		if _main != null and is_instance_valid(_main) and _main.runtime != null \
				and is_instance_valid(_main.runtime.bullet_pool):
			_bullets.append(_main.runtime.bullet_pool.active_bullets.size())
	_measuring = false
	_summary(label, {})


func _summary(label: String, redraw: Dictionary) -> Dictionary:
	if _frames.is_empty():
		print("[BtnCost] %-9s no samples" % label)
		return {"p50": 0.0, "p95": 0.0, "draws": 0}
	var f: Array[float] = _frames.duplicate()
	f.sort()
	var n: int = f.size()
	var total: float = 0.0
	for v in f:
		total += v
	var d: Array[int] = _drawcalls.duplicate()
	d.sort()
	var b: Array[int] = _bullets.duplicate()
	b.sort()
	var p50: float = f[int(float(n) * 0.5)]
	var p95: float = f[mini(n - 1, int(float(n) * 0.95))]
	print("[BtnCost] %-9s frames=%d  ms avg=%.3f p50=%.3f p95=%.3f  canvas_draws p50=%d  bullets p50=%d  redraw glass=%s energy=%s" % [
		label, n, total / float(n), p50, p95,
		d[int(float(n) * 0.5)], b[int(float(n) * 0.5)],
		str(redraw.get("glass", "-")), str(redraw.get("energy", "-")),
	])
	return {"p50": p50, "p95": p95, "draws": d[int(float(n) * 0.5)]}
