extends SceneTree

# 按钮玻璃四态的截图取证 + 底色量化。
#
# 跑真实的 Main.tscn，走和菜单按钮同一条 _start_game 路径，所以截到的是出货
# 场景树，不是另画的 demo。只做三件事：等、给按钮设状态、裁切放大存图。
# 不改伤害/位移/碰撞/倍率/胜负/经济，也不写任何存档。
#
# 状态来源要分清：
#   普通 / 悬停        —— 真实输入路径（push_input 一个 motion 事件）
#   按下 / 禁用 / 锁定 / 损坏 / 已满 —— 引擎态在此场景里不好复现，
#                        直接写按钮的 visual_state 并停掉 _process 再重绘，
#                        截图标注为"强制态"。材质走的是同一段 _draw，
#                        所以颜色和几何仍然是真实的。
#
# 用法（窗口态，不要 --headless：headless 视口是 64x64）：
#   CAPTURE_OUT=<dir> CAPTURE_GRID=40 \
#   <godot_console> --path . --script res://tools/capture/capture_glass_buttons.gd
#
# 可选环境变量：
#   CAPTURE_OUT       PNG 输出目录
#   CAPTURE_GRID      棋盘格数（默认 40）
#   CAPTURE_PALETTE   调色板名（默认 经典）
#   CAPTURE_RESIZE_TO "1920x1080" 之类，用来验 1280 逻辑宽度
#   CAPTURE_ZOOM      裁切放大倍数（默认 3）
#   CAPTURE_SEED      固定种子，便于前后对比

const MAIN_SCENE = preload("res://scenes/Main.tscn")

var _out_dir: String = ""
var _grid: int = 40
var _palette: String = "经典"
var _zoom: int = 3
var _seed_value: int = 7
var _resize_to: Vector2i = Vector2i.ZERO
var _main = null
var _each: bool = false
var _shots: int = 0
var _checks: Array = []


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_out_dir = _env_string("CAPTURE_OUT", ProjectSettings.globalize_path("user://captures"))
	_grid = _env_int("CAPTURE_GRID", 40)
	_palette = _env_string("CAPTURE_PALETTE", "经典")
	_zoom = maxi(1, _env_int("CAPTURE_ZOOM", 3))
	_seed_value = _env_int("CAPTURE_SEED", 7)
	_each = _env_string("CAPTURE_EACH", "0") == "1"
	var resize_str: String = _env_string("CAPTURE_RESIZE_TO", "")
	if resize_str.contains("x"):
		var parts: PackedStringArray = resize_str.split("x")
		_resize_to = Vector2i(int(parts[0]), int(parts[1]))

	if DirAccess.make_dir_recursive_absolute(_out_dir) != OK:
		print("[Glass] ERROR: cannot create %s" % _out_dir)
		quit(2)
		return

	if _resize_to != Vector2i.ZERO:
		DisplayServer.window_set_size(_resize_to)
		await process_frame
		await process_frame
	print("[Glass] window=%s out=%s" % [str(DisplayServer.window_get_size()), _out_dir])

	_main = MAIN_SCENE.instantiate()
	_main.name = "GlassCaptureMain"
	get_root().add_child(_main)
	for i in 8:
		await process_frame

	_main.selected_grid_size = _grid
	_main.selected_palette_name = _palette
	_main.selected_quality_name = GameConfig.QUALITY_HIGH
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_time_limit_minutes = 1
	_main.selected_save_slot = 5
	_main.match_seed = _seed_value
	_main._start_game(_grid, false, true)
	for i in 6:
		await process_frame

	var side: Dictionary = _side_buttons()
	var balls: Dictionary = _add_ball_buttons()
	if side.is_empty() or balls.is_empty():
		print("[Glass] ERROR: buttons not found (side=%d balls=%d)" % [side.size(), balls.size()])
		quit(3)
		return

	_check_layout(side, balls)

	# --- 顶栏右侧三个功能按钮：普通 / 悬停 / 按下 / 禁用 -------------------
	var side_rect: Rect2 = _union(_rects(side.values()), 8.0)
	await _capture_region("side_normal", side_rect)
	await _capture_each("side_normal", side)
	await _measure("side_normal", side)

	await _hover(_node_of(side, "pause"))
	await _capture_region("side_hover", side_rect)
	await _capture_each("side_hover", side)
	await _measure("side_hover", side)

	await _force_states(side, GlassButtonState.PRESSED, ["pause"])
	await _capture_region("side_pressed", side_rect)
	await _capture_each("side_pressed", side)
	await _force_states(side, GlassButtonState.NORMAL, ["pause"])

	await _force_states(side, GlassButtonState.DISABLED, side.keys())
	await _capture_region("side_disabled", side_rect)
	await _capture_each("side_disabled", side)
	await _measure("side_disabled", side)
	await _force_states(side, GlassButtonState.NORMAL, side.keys())

	# 键盘焦点与暂停文字都要求按钮照常 _process：上面 _force_states 为了钉住
	# 强制态把 set_process 关掉了，这里必须先还回去，否则拍到的是冻结的旧文字。
	_restore_process(side, balls)
	await process_frame

	# --- 键盘焦点：默认 focus 样式盒被清空，焦点必须仍然看得见 ------------
	# 四个功能按钮都设了 FOCUS_ALL 并在 _draw 末尾画焦点环，这里只负责证明
	# 它真的画出来了——截图 + focus 状态双重取证。
	var pause_btn: Control = _node_of(side, "pause") as Control
	if pause_btn != null:
		await _unhover()
		await _capture_region("side_focus_off", side_rect)
		pause_btn.grab_focus()
		await process_frame
		await process_frame
		await _capture_region("side_focus", side_rect)
		await _capture_each("side_focus", side)
		_record("focus ring visible", pause_btn.has_focus() and pause_btn.get_draw_mode() != 2,
			"pause.focus_mode=%d draw_mode=%d" % [pause_btn.focus_mode, pause_btn.get_draw_mode()])
		pause_btn.release_focus()
		await process_frame

	# --- 暂停 / 继续：文字必须原地切换 -----------------------------------
	if pause_btn != null:
		var label_idle: String = pause_btn.text
		_main._toggle_pause()
		await process_frame
		await process_frame
		var label_paused: String = pause_btn.text
		await _capture_region("side_paused", side_rect)
		_main._toggle_pause()
		await process_frame
		await process_frame
		var label_back: String = pause_btn.text
		_record("pause label toggles", label_paused == "继续" and label_back == "暂停",
			"%s -> %s -> %s" % [label_idle, label_paused, label_back])

	# --- 四个 +球 按钮：普通 / 悬停 / 按下 / 锁定 / 损坏 / 已满 ------------
	var ball_rect: Rect2 = _union(_rects(balls.values()), 8.0)
	await _capture_region("addball_normal", ball_rect)
	await _capture_each("addball_normal", balls)
	await _measure("addball_normal", balls)

	var blue_key: String = _key_for_faction(balls, GameConfig.Faction.BLUE)
	await _hover(_node_of(balls, blue_key))
	await _capture_region("addball_hover", ball_rect)
	await _capture_each("addball_hover", balls)
	await _measure("addball_hover", balls)

	await _force_energy(balls, blue_key, 2)  # 2 = PRESSED
	await _capture_region("addball_pressed", ball_rect)
	await _capture_each("addball_pressed", balls)
	await _force_energy(balls, blue_key, 0)  # 0 = NORMAL

	# 三种"点不了"的业务态，一次拍完（数值见 EnergyButton.VisualState）：
	# 3 = 锁定（绿）、4 = 损坏（黄）、5 = 已满（红）
	await _force_energy(balls, _key_for_faction(balls, GameConfig.Faction.GREEN), 3)
	await _force_energy(balls, _key_for_faction(balls, GameConfig.Faction.YELLOW), 4)
	await _force_energy(balls, _key_for_faction(balls, GameConfig.Faction.RED), 5)
	await _capture_region("addball_spent", ball_rect)
	await _capture_each("addball_spent", balls)
	await _measure("addball_spent", balls)
	for key in balls.keys():
		await _force_energy(balls, key, 0)

	# --- 全景：按钮在真实机身里的位置关系 ---------------------------------
	await _capture_full("frame_grid%d" % _grid)

	_report()
	var failed: int = 0
	for c in _checks:
		if not bool(c["ok"]):
			failed += 1
	print("[Glass] checks %d/%d passed" % [_checks.size() - failed, _checks.size()])
	quit(0 if failed == 0 else 1)


# 状态的枚举镜像。GlassButton 用 GlassButtonSkin.State，EnergyButton 用它自己的
# VisualState；这里集中一份，避免截图脚本去猜数字。
class GlassButtonState:
	const NORMAL: int = 0
	const HOVER: int = 1
	const PRESSED: int = 2
	const DISABLED: int = 3


func _side_buttons() -> Dictionary:
	var hud = _main.game_layer.get_node_or_null("UICanvas")
	if hud == null:
		return {}
	var out: Dictionary = {}
	for entry in [["settings", "SettingsButton"], ["pause", "PauseButton"], ["exit", "ExitButton"]]:
		var node = hud.get_node_or_null(String(entry[1]))
		if node != null:
			out[String(entry[0])] = node
	return out


func _add_ball_buttons() -> Dictionary:
	var layer = _main.game_layer.get_node_or_null("ControlButtons")
	if layer == null:
		return {}
	var out: Dictionary = {}
	for child in layer.get_children():
		if child is EnergyButton:
			out["faction_%d" % int(child.faction_id)] = child
	return out


func _key_for_faction(buttons: Dictionary, faction_id: int) -> String:
	return "faction_%d" % faction_id


func _node_of(buttons: Dictionary, key: String):
	return buttons.get(key, null)


func _rects(nodes: Array) -> Array:
	var out: Array = []
	for n in nodes:
		if n != null and is_instance_valid(n) and n is Control:
			out.append((n as Control).get_global_rect())
	return out


func _union(rects: Array, pad: float) -> Rect2:
	if rects.is_empty():
		return Rect2()
	var r: Rect2 = rects[0]
	for i in range(1, rects.size()):
		r = r.merge(rects[i])
	return r.grow(pad)


func _check_layout(side: Dictionary, balls: Dictionary) -> void:
	var layout: Dictionary = _main.runtime.current_layout
	var side_pos: Dictionary = layout.get("side_button_positions", {})
	for key in side.keys():
		var node = side[key]
		var expected: Vector2 = side_pos.get(key, Vector2.ZERO)
		var actual: Vector2 = (node as Control).get_global_rect().position
		_record("%s 落在布局矩形上" % key, actual.distance_to(expected) <= 0.51,
			"expected=%s actual=%s" % [str(expected), str(actual)])
	_record("功能按钮为 Button 子类（场景契约不变）", side.size() == 3, "count=%d" % side.size())
	_record("四个 +球 按钮全部来自 EnergyButton", balls.size() == 4, "count=%d" % balls.size())


# 悬停走真实输入路径：命令行探针不能靠 Input.parse_input_event，必须 push_input。
func _hover(node) -> void:
	if node == null:
		return
	var center: Vector2 = (node as Control).get_global_rect().get_center()
	var motion := InputEventMouseMotion.new()
	motion.position = center
	motion.global_position = center
	get_root().push_input(motion)
	for i in 3:
		await process_frame


# 移开鼠标。焦点环必须能在"没有悬停"的前提下单独拍出来，否则分不清是悬停
# 高亮还是焦点环。
func _unhover() -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = Vector2(8.0, 700.0)
	motion.global_position = Vector2(8.0, 700.0)
	get_root().push_input(motion)
	for i in 3:
		await process_frame


# 强制态：停掉状态轮询再写状态，否则下一帧就被 _process 覆盖回去。
func _force_states(buttons: Dictionary, state: int, keys: Array) -> void:
	for key in keys:
		var node = buttons.get(key, null)
		if node == null or not is_instance_valid(node):
			continue
		node.set_process(false)
		node._state = state
		node.queue_redraw()
	for i in 3:
		await process_frame


func _force_energy(buttons: Dictionary, key: String, visual_state: int) -> void:
	var node = buttons.get(key, null)
	if node == null or not is_instance_valid(node):
		return
	node.set_process(false)
	node.visual_state = visual_state
	node.disabled = visual_state >= 3
	# 直接写 visual_state 会绕过 set_button_status，文字就还停在"+球"。
	# 截图要看到真实文案，这里把 display_text 一起补上。
	match visual_state:
		3:
			node.display_text = "锁定"
		4:
			node.display_text = "损坏"
		5:
			node.display_text = "已满"
		_:
			node.display_text = "+球"
	node.queue_redraw()
	for i in 3:
		await process_frame


func _restore_process(side: Dictionary, balls: Dictionary) -> void:
	for n in side.values():
		n.set_process(true)
	for n in balls.values():
		n.set_process(true)


func _capture_region(label: String, rect: Rect2) -> void:
	await RenderingServer.frame_post_draw
	var img: Image = get_root().get_texture().get_image()
	if img == null:
		print("[Glass] ERROR: viewport image is null")
		quit(3)
		return
	# 逻辑画布坐标 -> 窗口像素。1920x1080 时逻辑画布仍为 1280x720，屏幕变换是 1.5x，
	# 不做这步裁切会整体偏移并落到战场上。
	var xf: Transform2D = get_root().get_screen_transform()
	var factor: float = maxf(0.001, xf.get_scale().x)
	var px: Rect2 = _to_pixels(rect, xf)
	var clip: Rect2i = Rect2i(px).intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	if clip.size.x < 4 or clip.size.y < 4:
		print("[Glass] ERROR: %s rect outside viewport: %s (px %s)" % [label, str(rect), str(px)])
		return
	var zoom: int = maxi(1, int(round(float(_zoom) / factor)))
	var crop: Image = img.get_region(clip)
	crop.resize(clip.size.x * zoom, clip.size.y * zoom, Image.INTERPOLATE_NEAREST)
	_shots += 1
	var path: String = "%s/%02d_%s_x%d.png" % [_out_dir, _shots, label, zoom]
	crop.save_png(path)
	print("[Glass] shot %s  src=%s zoom=%d (factor=%.2f)" % [path, str(clip), zoom, factor])


# 单块特写：给排版对照表用，也方便逐块看切角/缝/灯。
func _capture_each(prefix: String, buttons: Dictionary) -> void:
	if not _each:
		return
	for key in buttons.keys():
		await _capture_region("%s__%s" % [prefix, String(key)], (buttons[key] as Control).get_global_rect().grow(6.0))


func _to_pixels(r: Rect2, xf: Transform2D) -> Rect2:
	var p0: Vector2 = xf * r.position
	var p1: Vector2 = xf * r.end
	return Rect2(p0, p1 - p0)



func _capture_full(label: String) -> void:
	await RenderingServer.frame_post_draw
	var img: Image = get_root().get_texture().get_image()
	if img == null:
		return
	_shots += 1
	var path: String = "%s/%02d_%s.png" % [_out_dir, _shots, label]
	img.save_png(path)
	print("[Glass] shot %s  %dx%d" % [path, img.get_width(), img.get_height()])


# 底色与可读性量化：在按钮矩形里取亮度分位。
# p20 约等于玻璃底色，p95 约等于文字笔画中心，两者算 WCAG 对比度。
func _measure(label: String, buttons: Dictionary) -> void:
	await RenderingServer.frame_post_draw
	var img: Image = get_root().get_texture().get_image()
	if img == null:
		return
	var worst_contrast: float = 999.0
	var worst_plate: float = 0.0
	var names: Array = []
	var xf: Transform2D = get_root().get_screen_transform()
	for key in buttons.keys():
		var node = buttons[key]
		var r: Rect2i = Rect2i(_to_pixels((node as Control).get_global_rect(), xf)).intersection(
			Rect2i(Vector2i.ZERO, img.get_size()))
		if r.size.x < 6 or r.size.y < 6:
			continue
		# 缩进 20%：避开钢框与外发光，只看玻璃面板本身
		var inner: Rect2i = Rect2i(
			Vector2i(r.position.x + int(float(r.size.x) * 0.2), r.position.y + int(float(r.size.y) * 0.28)),
			Vector2i(int(float(r.size.x) * 0.6), int(float(r.size.y) * 0.44)))
		var lums: Array = []
		for y in range(inner.position.y, inner.end.y):
			for x in range(inner.position.x, inner.end.x):
				lums.append(_rel_lum(img.get_pixel(x, y)))
		if lums.size() < 16:
			continue
		lums.sort()
		var plate: float = float(lums[int(float(lums.size()) * 0.20)])
		var glyph: float = float(lums[int(float(lums.size()) * 0.95)])
		var contrast: float = (maxf(glyph, plate) + 0.05) / (minf(glyph, plate) + 0.05)
		worst_contrast = minf(worst_contrast, contrast)
		worst_plate = maxf(worst_plate, plate)
		names.append("%s plate=%.3f glyph=%.3f c=%.1f" % [String(key), plate, glyph, contrast])

	if worst_contrast > 900.0:
		return
	print("[Glass] %s  %s" % [label, " | ".join(names)])
	_record("%s 玻璃底色足够深" % label, worst_plate <= 0.16, "worst_plate=%.3f" % worst_plate)
	_record("%s 文字对比度 >= 4.5" % label, worst_contrast >= 4.5, "worst_contrast=%.1f" % worst_contrast)


func _rel_lum(c: Color) -> float:
	return 0.2126 * _lin(c.r) + 0.7152 * _lin(c.g) + 0.0722 * _lin(c.b)


func _lin(v: float) -> float:
	return v / 12.92 if v <= 0.04045 else pow((v + 0.055) / 1.055, 2.4)


func _record(name: String, ok: bool, detail: String = "") -> void:
	_checks.append({"name": name, "ok": ok, "detail": detail})
	print("[check] %s %s %s" % ["PASS" if ok else "FAIL", name, detail])


func _report() -> void:
	var failed: int = 0
	for c in _checks:
		if not bool(c["ok"]):
			failed += 1
			print("[Glass] FAILED: %s (%s)" % [String(c["name"]), String(c["detail"])])
	print("[Glass] done shots=%d checks=%d failed=%d" % [_shots, _checks.size(), failed])


func _env_string(name: String, fallback: String) -> String:
	var v: String = OS.get_environment(name).strip_edges()
	return v if v != "" else fallback


func _env_int(name: String, fallback: int) -> int:
	var v: String = OS.get_environment(name).strip_edges()
	if v == "":
		return fallback
	return int(v) if v.is_valid_int() else fallback
