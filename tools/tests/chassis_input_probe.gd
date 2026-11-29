extends SceneTree

# V03.1 验收探针：装饰层（BoardChassis）不得遮挡按钮点击。
#
# 三件事，缺一不可：
#   1 结构证明 —— BoardChassis 只有 _draw 与几何helper，没有任何输入回调，
#      也不是 Control，因此物理上没有接收鼠标的路径。
#   2 命中测试 —— 把鼠标移到 +球 按钮中心，Viewport 报告的 hovered control
#      必须是这个按钮本身（或它的子节点），否则说明上面压了东西。
#   3 真实点击 —— 通过 Input.parse_input_event 注入按下/抬起，断言该阵营
#      ControlChamber.pending_count 真的 +1。前两步只是推断，这一步是行为证据。
#
# 只读模拟：不修改任何规则常量，点击走的是玩家同一条 _add_ball_to_chamber。
# 退出码：0 全过；1 有失败。

const MAIN_SCENE = preload("res://scenes/Main.tscn")

var _main: Node = null
var _failures: Array[String] = []
var _passes: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _fail(name: String, detail: String) -> void:
	_failures.append("%s | %s" % [name, detail])
	print("[ChassisInput] FAIL  %-34s %s" % [name, detail])


func _ok(name: String, detail: String) -> void:
	_passes += 1
	print("[ChassisInput] PASS  %-34s %s" % [name, detail])


func _run() -> void:
	_main = MAIN_SCENE.instantiate()
	_main.name = "ProbeMain"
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

	var buttons: Dictionary = _main._ui_runtime_ref("add_ball_buttons", {})
	if buttons.is_empty():
		_fail("add-ball buttons exist", "runtime ref empty")
	else:
		_ok("add-ball buttons exist", "factions=%d" % buttons.size())

	# 1 结构证明：装饰节点没有输入入口。必须在 _start_game 之后查——机架是
	# 开局时才 new 出来挂到 game_layer 的。
	var chassis: Node = _main.board_chassis
	if chassis == null or not is_instance_valid(chassis):
		_fail("chassis node present", "Main.board_chassis is null after start_game")
	else:
		var has_input: bool = chassis.has_method("_input") or chassis.has_method("_gui_input") \
			or chassis.has_method("_unhandled_input") or chassis.has_method("_input_event")
		var is_control: bool = chassis is Control
		if has_input or is_control:
			_fail("chassis has no input path", "has_input=%s is_control=%s" % [has_input, is_control])
		else:
			_ok("chassis has no input path", "Node2D '%s', only _draw; cannot receive mouse" % chassis.name)

	# 2 + 3 逐阵营做命中测试与真实点击。
	for fid in [GameConfig.Faction.BLUE, GameConfig.Faction.RED,
			GameConfig.Faction.GREEN, GameConfig.Faction.YELLOW]:
		if not buttons.has(fid):
			_fail("button present/fa%d" % fid, "missing from runtime ref")
			continue
		var button: Control = buttons[fid]
		if not is_instance_valid(button):
			_fail("button valid/fa%d" % fid, "freed instance")
			continue
		var r: Rect2 = button.get_global_rect()
		var centre: Vector2 = r.position + r.size * 0.5

		var motion := InputEventMouseMotion.new()
		motion.position = centre
		motion.global_position = centre
		get_root().push_input(motion)
		await process_frame
		await process_frame

		var hovered: Control = get_root().gui_get_hovered_control()
		var hovered_ok: bool = hovered != null and (hovered == button or button.is_ancestor_of(hovered))
		if hovered_ok:
			_ok("hit test fa%d" % fid, "hovered=%s at %s" % [hovered.name, str(centre.round())])
		else:
			_fail("hit test fa%d" % fid, "hovered=%s, expected %s" % [
				"<none>" if hovered == null else hovered.name, button.name])

		var chamber = _main.runtime.chambers.get(fid)
		if chamber == null:
			_fail("chamber present/fa%d" % fid, "missing")
			continue
		# 观察量用舱内实球数：+球 走的是 add_control_ball()，它做的事是往
		# balls 里塞一颗球；pending_count 只在弹丸被消耗时才动，不适用于这里。
		var before: int = chamber.balls.size()
		var before_pending: int = int(chamber.pending_count)

		var down := InputEventMouseButton.new()
		down.button_index = MOUSE_BUTTON_LEFT
		down.pressed = true
		down.position = centre
		down.global_position = centre
		get_root().push_input(down)
		await process_frame
		var up := InputEventMouseButton.new()
		up.button_index = MOUSE_BUTTON_LEFT
		up.pressed = false
		up.position = centre
		up.global_position = centre
		get_root().push_input(up)
		await process_frame
		await process_frame

		var after: int = chamber.balls.size()
		if after == before + 1:
			_ok("click reaches chamber fa%d" % fid, "balls %d -> %d (pending %d)" % [
				before, after, int(chamber.pending_count)])
		else:
			_fail("click reaches chamber fa%d" % fid, "balls %d -> %d (expected +1), pending %d -> %d" % [
				before, after, before_pending, int(chamber.pending_count)])

	print("[ChassisInput] summary: %d passed, %d failed" % [_passes, _failures.size()])
	if _failures.is_empty():
		print("RESULT: PASS chassis decoration does not occlude or eat button clicks")
		quit(0)
	else:
		for f in _failures:
			print("  - %s" % f)
		print("RESULT: FAIL chassis input isolation")
		quit(1)


func _find_by_script(node: Node, file: String) -> Node:
	if node.get_script() != null and str(node.get_script().resource_path).ends_with(file):
		return node
	for child in node.get_children():
		var found: Node = _find_by_script(child, file)
		if found != null:
			return found
	return null
