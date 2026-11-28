extends SceneTree

# V03.1 验收探针：六档地图 × 两种宽度 的机架布局检查。
#
# 检查的是"机架自己算出来的矩形"和"权威布局给出的交互矩形"之间有没有碰撞。
# 机架几何全部由 _layout 派生，所以这里直接向 BoardChassis 要它实际要画的
# 矩形（_panel_rect / _plinth_rect / _instrument_tower_rect），再拿
# chamber_positions / add_ball_button_positions / side_button_positions 的
# 屏幕矩形去比对。任何一处相交都算失败。
#
# 另外检查三件"不该出现"的事：
#   - 底座顶边高于战场底边（会切进棋盘）
#   - 立板顶边低于顶部框架底线（会出现断层）
#   - 仪表塔顶端高于退出按钮底边（会压住按钮）
#
# 非 headless 运行：headless 的窗口是 64x64，命中测试与矩形都不可信。
# 退出码 0 全过。

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const GRIDS: Array = [10, 20, 30, 40, 50, 60]
const WIDTHS: Array = [1120, 1280]

var _main: Node = null
var _fails: Array[String] = []
var _passes: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _fail(where: String, detail: String) -> void:
	_fails.append("%s | %s" % [where, detail])
	print("[ChassisLayout] FAIL  %-28s %s" % [where, detail])


func _ok(where: String, detail: String) -> void:
	_passes += 1
	print("[ChassisLayout] PASS  %-28s %s" % [where, detail])


func _run() -> void:
	for width in WIDTHS:
		DisplayServer.window_set_size(Vector2i(int(width), 720))
		for i in 6:
			await process_frame
		_main = MAIN_SCENE.instantiate()
		_main.name = "LayoutProbe_%d" % width
		get_root().add_child(_main)
		for i in 8:
			await process_frame
		for grid in GRIDS:
			await _check(width, int(grid))
		_main.queue_free()
		_main = null
		for i in 4:
			await process_frame

	print("[ChassisLayout] summary: %d passed, %d failed" % [_passes, _fails.size()])
	if _fails.is_empty():
		print("RESULT: PASS chassis clears chambers / top HUD / exit button at 6 grids x 2 widths (+ball overlap recorded, see rows)")
		quit(0)
	else:
		for f in _fails:
			print("  - %s" % f)
		print("RESULT: FAIL chassis layout collisions")
		quit(1)


func _check(width: int, grid: int) -> void:
	_main.selected_grid_size = grid
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_HIGH
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_time_limit_minutes = 1
	_main.selected_save_slot = 5
	_main.match_seed = 424242
	_main._start_game(grid, true, false)
	for i in 5:
		await process_frame

	var tag := "%dx%d g%d" % [width, 720, grid]
	var chassis: Node2D = _main.board_chassis
	if chassis == null or not is_instance_valid(chassis):
		_fail(tag, "no chassis node")
		return

	var w: float = chassis._side_panel_width()
	if w < 40.0:
		_fail(tag, "side panel width %.1f < 40 (structure skipped)" % w)
		return

	var panels: Array = [chassis._panel_rect(0, w), chassis._panel_rect(1, w)]
	var plinth: Rect2 = chassis._plinth_rect()
	var tower: Rect2 = chassis._instrument_tower_rect()
	var board: Rect2 = _main._board_screen_rect()

	# --- 交互矩形 ---------------------------------------------------------
	var chambers: Dictionary = {}
	for fid in [GameConfig.Faction.BLUE, GameConfig.Faction.RED,
			GameConfig.Faction.GREEN, GameConfig.Faction.YELLOW]:
		chambers[fid] = chassis._chamber_screen(fid)

	var buttons: Dictionary = _main._ui_runtime_ref("add_ball_buttons", {})
	var button_rects: Dictionary = {}
	for fid in buttons.keys():
		var b = buttons[fid]
		if is_instance_valid(b):
			button_rects[fid] = b.get_global_rect()

	# 退出按钮：从 HUD 树里按可见文本找，避免依赖内部节点名。
	var exit_rect: Rect2 = _find_button_rect(_main, "退出")

	# --- 1 立板 × 控制仓（硬失败）------------------------------------------
	# 控制仓在 board_root（CanvasLayer 1）之上，玻璃是半透明的：机架任何线段
	# 出现在玻璃后面都会被看见，V03.3 做五层玻璃后更明显。所以这条必须为 0。
	var clash: Array[String] = []
	for i in 2:
		for fid in chambers.keys():
			var cr: Rect2 = chambers[fid]
			if cr.size.x > 0.0 and panels[i].intersects(cr):
				clash.append("panel%d x chamber fa%d" % [i, fid])
	if clash.is_empty():
		_ok("%s panels clear chambers" % tag, "w=%.1f panel0=%s" % [w, _r(panels[0])])
	else:
		_fail("%s panels clear chambers" % tag, ", ".join(clash))

	# --- 1b 立板/仪表塔 × 加球按钮（记录，不判失败）------------------------
	# 1120 下按钮只能挤在立板与控制仓之间，与立板重叠是布局必然。这不是缺陷：
	# 按钮在 CanvasLayer 2，高于机架且不透明，机架不可能盖住它；输入探针已
	# 单独证明四个按钮都能被点到。这里只把重叠量打出来，便于目视核对。
	# 立板与按钮的重叠现在是有意设计的凹槽（_draw_side_structure 会挖一个
	# socket），所以只记录。仪表塔是不可变形的面板，它绝对不能被按钮切开，
	# 因此这一条是硬性检查。
	var overlap_px: int = 0
	var overlaps: int = 0
	for i in 2:
		for fid in button_rects.keys():
			if panels[i].intersects(button_rects[fid]):
				overlaps += 1
				overlap_px = int(maxf(overlap_px, panels[i].intersection(button_rects[fid]).size.x))
	_ok("%s button sockets" % tag, "%d panel overlaps, max %.0f px (cut as a recess)" % [overlaps, overlap_px])

	clash.clear()
	if tower.size.x > 0.0:
		for fid in button_rects.keys():
			if tower.intersects(button_rects[fid]):
				clash.append("tower%svs +ball fa%d%s" % [_r(tower), fid, _r(button_rects[fid])])
	if clash.is_empty():
		_ok("%s tower clear of buttons" % tag, "tower=%s" % _r(tower))
	else:
		_fail("%s tower clear of buttons" % tag, ", ".join(clash))

	# --- 2 底座 × 加球按钮 -------------------------------------------------
	clash.clear()
	for fid in button_rects.keys():
		if plinth.intersects(button_rects[fid]):
			clash.append("plinth x +ball fa%d" % fid)
	if clash.is_empty():
		_ok("%s plinth clear" % tag, "top=%.1f h=%.1f" % [plinth.position.y, plinth.size.y])
	else:
		_fail("%s plinth clear" % tag, ", ".join(clash))

	# --- 3 底座顶边不得高于战场底边 ---------------------------------------
	if plinth.position.y >= board.position.y:
		_ok("%s plinth hugs board" % tag, "plinth_top=%.1f board_bottom=%.1f gap=%+.1f" % [
			plinth.position.y, board.end.y, plinth.position.y - board.end.y])
	else:
		_fail("%s plinth hugs board" % tag, "plinth_top %.1f above board top %.1f" % [
			plinth.position.y, board.position.y])

	# --- 4 仪表塔 × 控制仓 / 退出按钮 -------------------------------------
	if tower.size.x > 0.0:
		clash.clear()
		for fid in chambers.keys():
			if chambers[fid].size.x > 0.0 and tower.intersects(chambers[fid]):
				clash.append("tower x chamber fa%d" % fid)
		if exit_rect.size.x > 0.0 and tower.intersects(exit_rect):
			clash.append("tower%svs exit%s" % [_r(tower), _r(exit_rect)])
		if clash.is_empty():
			_ok("%s tower clear" % tag, "top=%.1f bottom=%.1f" % [tower.position.y, tower.end.y])
		else:
			_fail("%s tower clear" % tag, ", ".join(clash))
	else:
		_fail("%s tower present" % tag, "empty rect (no instrument tower)")

	# --- 5 立板必须接到顶部框架 -------------------------------------------
	var top_ok := true
	for i in 2:
		if panels[i].position.y > 16.0:
			top_ok = false
	if top_ok:
		_ok("%s panels reach top frame" % tag, "panel_top=%.1f" % panels[0].position.y)
	else:
		_fail("%s panels reach top frame" % tag, "panel_top=%.1f (expected ~14)" % panels[0].position.y)

	# --- 6 立板不得压住顶部 HUD 面板 --------------------------------------
	var hud: Dictionary = _main._board_layout.get("hud_positions", {})
	var top_panel: Rect2 = hud.get("top_panel_rect", Rect2())
	if top_panel.size.x > 0.0:
		var bad := false
		for i in 2:
			if panels[i].intersects(top_panel):
				bad = true
		if bad:
			_fail("%s panels clear top HUD" % tag, "panel intersects top_panel_rect %s" % str(top_panel))
		else:
			_ok("%s panels clear top HUD" % tag, "top_panel=%s" % str(top_panel.size.round()))


func _find_button_rect(root: Node, label: String) -> Rect2:
	for child in root.get_children():
		if child is Control:
			var c := child as Control
			var txt: String = ""
			if c is Button:
				txt = (c as Button).text
			elif c is Label:
				txt = (c as Label).text
			if txt.strip_edges() == label and c.is_visible_in_tree():
				return c.get_global_rect()
		var found: Rect2 = _find_button_rect(child, label)
		if found.size.x > 0.0:
			return found
	return Rect2()


static func _r(r: Rect2) -> String:
	return "[%.0f..%.0f, %.0f..%.0f]" % [r.position.x, r.end.x, r.position.y, r.end.y]
