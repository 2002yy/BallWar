extends SceneTree

# V03.3 控制仓取证。
#
# 两种模式，都用真实场景树，不另画一套：
#   sheet —— 直接实例化 ControlChamber（真实 17px 名牌 + 真实渲染层 + 真实控制球），
#            冻结 _process/_physics_process 后逐态摆位，×2.4~3 放大出对照表。
#   frame —— 跑真实的 Main.tscn，走菜单同一条 _start_game 路径，出**完整游戏画面**，
#            再按每间舱的真实屏幕矩形裁一份细节图。
#
# 为什么要两种：放大单舱只能证明线条画对了，证明不了它在 1120 宽的实际机架上
# 还读得出来。裁定明确要求"完整游戏画面验收，不能只交放大后的单舱截图"。
#
# 用法（窗口态，不要 --headless：headless 视口 64x64）：
#   CAPTURE_OUT=<dir> CAPTURE_MODE=sheet <godot_console> --path . \
#     --script res://tools/capture/capture_chamber_v033.gd
#   CAPTURE_OUT=<dir> CAPTURE_MODE=frame CAPTURE_GRID=40 CAPTURE_RESIZE_TO=1280x720 ...
#
# 环境变量：
#   CAPTURE_MODE       sheet | frame | both（默认 both）
#   CAPTURE_OUT        PNG 输出目录
#   CAPTURE_GRID       棋盘格数（frame 模式，默认 40）
#   CAPTURE_RESIZE_TO  窗口尺寸 "WxH"（frame 模式）
#   CAPTURE_SECONDS    开打后等多少秒再截图（默认 4）
#   CAPTURE_LOW_FX     1 = 低特效模式（走 ArtStyle.set_low_effect）
#   CAPTURE_SEED       固定种子
#   CAPTURE_TAG        文件名前缀，用来区分同一次运行的不同参数
#
# 不碰任何玩法规则：sheet 模式只写呈现字段并冻结节点；frame 模式只等、只截。
# 两种模式都不写存档。

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const CHAMBER = preload("res://scripts/ControlChamber.gd")
const ART_STYLE = preload("res://scripts/render/ArtStyle.gd")

const W: float = 115.0
const H: float = 286.0

# 冻结后手工摆球用的位置（未缩放舱内坐标），只为让对照表里球分布自然。
const BALL_SLOTS: Array = [
	Vector2(24, 58), Vector2(60, 86), Vector2(88, 62), Vector2(42, 118),
	Vector2(74, 150), Vector2(30, 186), Vector2(56, 224),
]

var _out_dir: String = ""
var _mode: String = "both"
var _grid: int = 40
var _resize_to: Vector2i = Vector2i.ZERO
var _seconds: float = 4.0
var _low_fx: bool = false
var _seed_value: int = 7
var _tag: String = ""
var _saved: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_out_dir = _env("CAPTURE_OUT", ProjectSettings.globalize_path("user://captures"))
	_mode = _env("CAPTURE_MODE", "both")
	_grid = int(_env("CAPTURE_GRID", "40"))
	_seconds = float(_env("CAPTURE_SECONDS", "4"))
	_low_fx = _env("CAPTURE_LOW_FX", "0") == "1"
	_seed_value = int(_env("CAPTURE_SEED", "7"))
	_tag = _env("CAPTURE_TAG", "")
	var rs: String = _env("CAPTURE_RESIZE_TO", "")
	if rs.contains("x"):
		var parts: PackedStringArray = rs.split("x")
		_resize_to = Vector2i(int(parts[0]), int(parts[1]))

	if DirAccess.make_dir_recursive_absolute(_out_dir) != OK:
		print("[Chamber] ERROR: cannot create %s" % _out_dir)
		quit(2)
		return

	# 项目用 canvas_items + expand：不关掉内容缩放，截图会被二次放大（实测 1.39x）。
	get_root().content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	ART_STYLE.set_low_effect(_low_fx)
	print("[Chamber] mode=%s low_fx=%s out=%s" % [_mode, str(_low_fx), _out_dir])

	if _mode == "sheet" or _mode == "both":
		await _sheet_states()
		await _sheet_widths()
		await _sheet_counters()
		await _sheet_ratio()
		await _sheet_low_fx()

	if _mode == "frame" or _mode == "both":
		await _frame()

	print("[Chamber] saved %d png" % _saved)
	quit(0)


# ---------------------------------------------------------------------------
# 对照表
# ---------------------------------------------------------------------------
# cases: [{label, state, elapsed, counter, balls}]
#   state: normal / locked / jam / damaged
func _make_row(row_name: String, cases: Array, scale_f: float, cols: int = 0) -> void:
	var holder := Node2D.new()
	get_root().add_child(holder)
	var w: float = W * scale_f
	var gap: float = 20.0
	var n: int = cases.size()
	var total_w: float = float(n) * w + float(n - 1) * gap
	var view_w: float = maxf(total_w + 48.0, 520.0)
	get_root().size = Vector2i(int(view_w), int(H * scale_f + 118.0))
	holder.position = Vector2.ZERO
	await process_frame

	for i in range(n):
		var spec: Dictionary = cases[i]
		var chamber: ControlChamber = CHAMBER.new()
		chamber.setup(GameConfig.Faction.BLUE, Vector2(24.0 + float(i) * (w + gap), 74.0))
		chamber.scale = Vector2.ONE * scale_f
		holder.add_child(chamber)
		await process_frame
		# 冻结：球停在原地，动画相位固定，四张图才可像素对比。
		chamber.set_process(false)
		chamber.set_physics_process(false)
		_fill_balls(chamber, int(spec.get("balls", 7)))
		_apply_state(chamber, spec)
		chamber._update_label()
		chamber._force_visual_redraw()
		chamber.ball_label.modulate = Color(0.92, 0.96, 1.0, 0.98)
		_place_balls(chamber)

		var cap := Label.new()
		cap.position = Vector2(24.0 + float(i) * (w + gap), 42.0)
		cap.add_theme_font_size_override("font_size", 18)
		cap.text = str(spec.get("label", ""))
		holder.add_child(cap)

	var title := Label.new()
	title.position = Vector2(24.0, 12.0)
	title.add_theme_font_size_override("font_size", 22)
	title.text = "%s%s" % [row_name, "（低特效）" if _low_fx else ""]
	holder.add_child(title)

	for i in range(4):
		await process_frame
	await RenderingServer.frame_post_draw
	var file: String = "%s/%s%s.png" % [_out_dir, _tag, row_name]
	var err: int = get_root().get_texture().get_image().save_png(file)
	if err == OK:
		_saved += 1
	print("[Chamber] %s err=%d" % [file, err])
	holder.queue_free()
	await process_frame


func _apply_state(chamber: ControlChamber, spec: Dictionary) -> void:
	chamber.set_game_elapsed_time(float(spec.get("elapsed", 150.0)))
	chamber.status_anim_t = 1.1
	chamber.is_damaged = false
	chamber.is_locked = false
	chamber.jammed_time_left = 0.0
	var counter_override: int = int(spec.get("counter", -1))
	match str(spec.get("state", "normal")):
		"locked":
			chamber.is_locked = true
			chamber.locked_remaining = counter_override if counter_override >= 0 else 12
		"jam":
			chamber.jammed_time_left = 7.0
		"damaged":
			chamber.is_damaged = true
	if counter_override >= 0 and str(spec.get("state", "normal")) != "locked":
		chamber.pending_count = counter_override


func _fill_balls(chamber: ControlChamber, count: int) -> void:
	while chamber.balls.size() < mini(count, GameConfig.MAX_CONTROL_BALLS_PER_CHAMBER):
		if not chamber.add_control_ball():
			break


func _place_balls(chamber: ControlChamber) -> void:
	for i in range(chamber.balls.size()):
		var ball = chamber.balls[i]
		if ball == null:
			continue
		ball.position = BALL_SLOTS[i % BALL_SLOTS.size()]
		ball.velocity = Vector2.ZERO
		ball.queue_redraw()


func _sheet_states() -> void:
	var cases: Array = [
		{"label": "正常生产", "state": "normal", "elapsed": 150.0, "counter": 2048},
		{"label": "正在发射（锁定）", "state": "locked", "elapsed": 150.0, "counter": 12},
		{"label": "短路（卡阻 7s）", "state": "jam", "elapsed": 150.0, "counter": 2048},
		{"label": "损坏", "state": "damaged", "elapsed": 150.0},
	]
	await _make_row("v033_states", cases, 3.0)


func _sheet_widths() -> void:
	# 物理门宽的四个极端：开局最窄左门 / 末段最窄右门 / 短路居中 / 锁定居中。
	var cases: Array = [
		{"label": "t=0s 左门最窄", "state": "normal", "elapsed": 0.0, "counter": 20},
		{"label": "t=150s 两门等宽", "state": "normal", "elapsed": 150.0, "counter": 20},
		{"label": "t=300s 右门最窄", "state": "normal", "elapsed": 300.0, "counter": 20},
		{"label": "短路：门居中", "state": "jam", "elapsed": 300.0, "counter": 20},
	]
	await _make_row("v033_widths", cases, 3.0)


func _sheet_counters() -> void:
	# 待发上限的真实两端：基础 2048 / 狂野 2187。0 与 1 是显示边界。
	GameConfig.set_game_mode_by_name(GameConfig.GAME_MODE_WILD)
	var cases: Array = [
		{"label": "0", "state": "normal", "elapsed": 150.0, "counter": 0, "balls": 0},
		{"label": "1", "state": "normal", "elapsed": 150.0, "counter": 1, "balls": 1},
		{"label": "20", "state": "normal", "elapsed": 150.0, "counter": 20},
		{"label": "128", "state": "normal", "elapsed": 150.0, "counter": 128},
		{"label": "2048", "state": "normal", "elapsed": 150.0, "counter": 2048},
		{"label": "2187（狂野上限）", "state": "normal", "elapsed": 150.0, "counter": 2187},
	]
	await _make_row("v033_counters", cases, 2.4)
	GameConfig.set_game_mode_by_name(GameConfig.GAME_MODE_BASIC)


func _sheet_ratio() -> void:
	# 比例线取值：0% / 25% / 50% / 100%。分母恒为本局待发上限（基础 2048），
	# 所以直接给 counter = 0 / 512 / 1024 / 2048 就能摆出这四个比例。
	# 验收点是"满火力时 100% 填充最右端不被裁"，即填充右端必须落在轨道内。
	var cases: Array = [
		{"label": "0%", "state": "normal", "elapsed": 150.0, "counter": 0, "balls": 0},
		{"label": "25%", "state": "normal", "elapsed": 150.0, "counter": 512},
		{"label": "50%", "state": "normal", "elapsed": 150.0, "counter": 1024},
		{"label": "100%（满火力）", "state": "normal", "elapsed": 150.0, "counter": 2048},
	]
	await _make_row("v033_ratio", cases, 3.0)


func _sheet_low_fx() -> void:
	ART_STYLE.set_low_effect(true)
	var cases: Array = [
		{"label": "正常生产", "state": "normal", "elapsed": 150.0, "counter": 2048},
		{"label": "正在发射（锁定）", "state": "locked", "elapsed": 150.0, "counter": 12},
		{"label": "短路（卡阻 7s）", "state": "jam", "elapsed": 150.0, "counter": 2048},
		{"label": "损坏", "state": "damaged", "elapsed": 150.0},
	]
	await _make_row("v033_states_lowfx", cases, 3.0)
	ART_STYLE.set_low_effect(_low_fx)


# ---------------------------------------------------------------------------
# 完整游戏画面
# ---------------------------------------------------------------------------
func _frame() -> void:
	if _resize_to != Vector2i.ZERO:
		DisplayServer.window_set_size(_resize_to)
		await process_frame
		await process_frame

	var main = MAIN_SCENE.instantiate()
	main.name = "ChamberCaptureMain"
	get_root().add_child(main)
	for i in range(8):
		await process_frame

	main.selected_grid_size = _grid
	main.selected_palette_name = "经典"
	main.selected_quality_name = GameConfig.QUALITY_HIGH
	main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	main.selected_time_limit_minutes = 1
	main.selected_save_slot = 5
	main.match_seed = _seed_value
	main._start_game(_grid, false, true)
	for i in range(6):
		await process_frame

	# 让控制仓里真的跑起来：等球落下来、门开始变宽。
	var waited: float = 0.0
	while waited < _seconds:
		await process_frame
		waited += get_root().get_process_delta_time() if get_root().get_process_delta_time() > 0.0 else 0.016

	# 事件日志面板：CAPTURE_LOG_OPEN=1 时先点开再截，用来验收"展开态不遮机架"。
	if _env("CAPTURE_LOG_OPEN", "0") == "1":
		var btn: Node = _find_by_name(main, "EventLogToggle")
		var panel: Node = btn.get_parent().get("event_log_panel") if btn != null else null
		if btn != null:
			# 直接置位而不点按：展开态截图只关心布局，点击行为由
			# GameHUDSceneTestRunner 的输入断言覆盖（见 event log toggle 那条）。
			var lg: RichTextLabel = btn.get_parent().get("event_log_label")
			var pn: Panel = btn.get_parent().get("event_log_panel")
			if lg != null:
				lg.visible = true
			if pn != null:
				pn.visible = true
			if lg != null and pn != null and lg.text.strip_edges().is_empty():
				lg.text = "[color=#9fb4d0]（暂无事件）[/color]"
			for i in range(3):
				await process_frame
		print("[Chamber] log toggle=%s panel=%s visible=%s" % [
			str(btn != null), str(panel != null),
			str(panel != null and (panel as CanvasItem).visible)])

	var frame_name: String = "%s%s" % [_tag, _frame_tag()]
	await RenderingServer.frame_post_draw
	var err: int = get_root().get_texture().get_image().save_png("%s/%s_full.png" % [_out_dir, frame_name])
	if err == OK:
		_saved += 1
	print("[Chamber] full=%s err=%d window=%s" % [frame_name, err, str(get_root().size)])

	# 按每间舱的真实屏幕矩形裁细节图：这是"实际游戏尺寸下的样子"。
	var chambers: Dictionary = main.runtime.chambers
	for faction_id in chambers.keys():
		var chamber = chambers[faction_id]
		if chamber == null or not is_instance_valid(chamber):
			continue
		var xf: Transform2D = chamber.get_global_transform_with_canvas()
		var rect: Rect2 = xf * Rect2(Vector2.ZERO, Vector2(W, H))
		var clip: Rect2i = Rect2i(rect.position.floor(), rect.size.ceil()).intersection(
			Rect2i(Vector2i.ZERO, get_root().size))
		if clip.size.x < 8 or clip.size.y < 8:
			continue
		# 打印真实屏幕矩形：定位"哪一层压在舱体上"时不必再靠肉眼反推坐标。
		print("[Chamber] rect %s = %s" % [GameConfig.faction_name(faction_id), str(clip)])
		await RenderingServer.frame_post_draw
		var img: Image = get_root().get_texture().get_image()
		if img == null:
			continue
		var crop: Image = img.get_region(clip)
		if crop == null:
			continue
		var path: String = "%s/%s_%s.png" % [_out_dir, frame_name, GameConfig.faction_name(faction_id)]
		if crop.save_png(path) == OK:
			_saved += 1

	main.queue_free()
	await process_frame


func _frame_tag() -> String:
	var low: String = "lowfx" if _low_fx else "full"
	var size_str: String = "%dx%d" % [DisplayServer.window_get_size().x, DisplayServer.window_get_size().y]
	return "grid%d_%s_%s" % [_grid, low, size_str]


func _env(key: String, fallback: String) -> String:
	var v: String = OS.get_environment(key).strip_edges()
	return fallback if v.is_empty() else v


func _find_by_name(root: Node, target: String) -> Node:
	if root.name == target:
		return root
	for child in root.get_children():
		var hit: Node = _find_by_name(child, target)
		if hit != null:
			return hit
	return null
