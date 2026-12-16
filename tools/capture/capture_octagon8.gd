extends SceneTree

# M1-2 controlled real-window acceptance for the playable eight-faction octagon:
# setup preview, 60x60 command match with eight turrets/chambers/cards/panel rows,
# chamber/panel layout bounds, a real human purchase, a real construction
# placement click and a real local-gravity click inside the octagon.
# Usage:
#   CAPTURE_OUT=<dir> <godot_console> --path . --resolution 1280x720 --script res://tools/capture/capture_octagon8.gd

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")

const GRID: int = 60
const SEED: int = 20202

var _main = null
var _out_dir: String = ""
var _failures: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _config() -> Dictionary:
	return FormalMatchConfigScript.make(
		"command", 0, [1, 2, 2, 2, 2, 2, 2, 2], [0, 1, 2, 3, 0, 1, 2, 3], SEED, GRID,
		"elimination", 15, 0, 2, 5, true,
		MapRules.OCTAGON_8, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0
	)


func _dispose_main() -> void:
	if _main == null or not is_instance_valid(_main):
		_main = null
		return
	if _main.get("audio_manager") != null and is_instance_valid(_main.audio_manager):
		_main.audio_manager.stop_all()
	await create_timer(0.12).timeout
	if _main.get_parent() != null:
		_main.get_parent().remove_child(_main)
	_main.free()
	_main = null


func _shot(file_name: String) -> void:
	for i in range(2):
		await process_frame
	await RenderingServer.frame_post_draw
	var image: Image = get_root().get_texture().get_image()
	var err: int = image.save_png("%s/%s.png" % [_out_dir, file_name])
	print("[M2OctagonCapture] %s -> %s" % [file_name, "ok" if err == OK else "err %d" % err])
	if err != OK:
		_failures += 1


func _check(cond: bool, label: String) -> void:
	if cond:
		print("[M2OctagonCapture] check ok: %s" % label)
	else:
		_failures += 1
		print("[M2OctagonCapture] check FAIL: %s" % label)


func _grant_reserve(faction: int, amount: int) -> void:
	var economy = _main._active_reserve_economy()
	if economy != null:
		var current: int = int(economy.balance(faction))
		var add: int = mini(ReserveEconomy.CAPACITY - current, maxi(0, amount - current))
		if add > 0:
			economy.commit_divert(faction, add)


func _grant_materials(faction: int, amount: int) -> void:
	var construction = _main.runtime.development.construction
	var guard: int = 0
	while construction.balance(faction) < amount and guard < 100:
		guard += 1
		if construction.claim_multiplier_materials(faction) <= 0:
			break


func _chamber_screen_rect(chamber) -> Rect2:
	var xf: Transform2D = chamber.get_global_transform_with_canvas()
	var local_size: Vector2 = chamber.chamber_size
	var p0: Vector2 = xf * Vector2.ZERO
	var p1: Vector2 = xf * Vector2(local_size.x, 0.0)
	var p2: Vector2 = xf * Vector2(0.0, local_size.y)
	var p3: Vector2 = xf * local_size
	var min_p: Vector2 = Vector2(minf(minf(p0.x, p1.x), minf(p2.x, p3.x)), minf(minf(p0.y, p1.y), minf(p2.y, p3.y)))
	var max_p: Vector2 = Vector2(maxf(maxf(p0.x, p1.x), maxf(p2.x, p3.x)), maxf(maxf(p0.y, p1.y), maxf(p2.y, p3.y)))
	return Rect2(min_p, max_p - min_p)


func _run() -> void:
	_out_dir = OS.get_environment("CAPTURE_OUT")
	if _out_dir == "":
		_out_dir = ProjectSettings.globalize_path("user://octagon8_capture")
	DirAccess.make_dir_recursive_absolute(_out_dir)
	_main = MAIN_SCENE.instantiate()
	_main.name = "Octagon8CaptureProbe"
	get_root().add_child(_main)
	for i in range(8):
		await process_frame
	_main.selected_grid_size = GRID
	_main.selected_palette_name = str(GameConfig.get_palette_names()[0])
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = SEED
	# 1) Setup panel with octagon selected (60 default, eight factions, compact 40 offered).
	_main._show_formal_setup()
	for i in range(3):
		await process_frame
	var setup = _main._formal_setup_panel
	_check(setup != null, "formal setup panel opens")
	if setup != null:
		_check(setup._map_option.item_count == 7, "setup lists seven formal maps")
		var oct_index: int = setup._map_ids.find(MapRules.OCTAGON_8)
		_check(oct_index >= 0, "setup lists octagon_8")
		if oct_index >= 0:
			setup._map_option.select(oct_index)
			setup._on_map_selected(oct_index)
		for i in range(3):
			await process_frame
		_check(setup._faction_option.item_count == 8, "octagon setup offers eight command factions")
		_check(setup._controller_options.size() == 8, "octagon lab rows show eight factions")
		_check(setup._personality_options.size() == 8, "octagon lab rows have eight personalities")
		_check(setup._grid_option.get_selected_id() == 60, "octagon setup defaults to 60x60")
		_check(setup._grid_option.item_count == 2, "octagon setup offers 60 default and 40 compact")
		_check(setup._map_preview.map_id == MapRules.OCTAGON_8, "octagon preview map id")
		_check(setup._map_preview.grid_size == 60, "octagon preview uses 60 grid")
		await _shot("m2_oct_setup_preview")
		_main._close_formal_setup()
		await process_frame
	# 2) Real formal command match on the octagon.
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
	if not _main.start_formal_match(_config()):
		print("[M2OctagonCapture] ERROR: octagon formal match failed to start")
		await _dispose_main()
		quit(4)
		return
	for i in range(90):
		await physics_frame
	for i in range(2):
		await process_frame
	var runtime = _main.runtime
	var field = runtime.battlefield
	var state = runtime.local_gravity
	var economy = _main._active_reserve_economy()
	_check(runtime.map_id == MapRules.OCTAGON_8, "runtime map is octagon_8")
	_check(runtime.faction_count == 8, "runtime has eight factions")
	_check(field.shape_id == "octagon_8" and field.total_cells() == 2988, "battlefield is 60x60 octagon with 2988 effective cells")
	_check(runtime.turrets.size() == 8 and runtime.chambers.size() == 8, "eight turrets and eight chambers exist")
	_check(runtime.turret_roster.live_factions() == [0, 1, 2, 3, 4, 5, 6, 7], "roster has all eight live factions")
	var segments: Dictionary = _main._ui_runtime_ref("top_bar_segments", {})
	_check(segments.size() == 8, "top bar has eight faction cards")
	var bar: Control = _main._hud_ref("ui_canvas").get_node("TopPanel/BarBG/BarInner")
	var cards_ok: bool = true
	for f in range(8):
		var card: Control = segments.get(f, null) as Control
		if card == null or not is_instance_valid(card) or card.size.x <= 60.0 or card.position.x + card.size.x > bar.size.x + 0.5:
			cards_ok = false
	_check(cards_ok, "eight top-bar cards are readable and inside the bar")
	_check((_main._ui_runtime_ref("top_bar_labels", {}) as Dictionary).size() == 8, "eight top-bar value labels exist")
	# Chamber / top-bar / battlefield screen bounds (1280x720).
	var viewport_rect := Rect2(Vector2.ZERO, Vector2(1280, 720))
	var top_panel_rect: Rect2 = (_main._hud_ref("ui_canvas").get_node("TopPanel") as Control).get_global_rect()
	var bf_xf: Transform2D = field.get_global_transform_with_canvas()
	var bf_p0: Vector2 = bf_xf * Vector2.ZERO
	var bf_p1: Vector2 = bf_xf * Vector2(field.map_pixel_size(), field.map_pixel_size())
	var bf_rect := Rect2(bf_p0, bf_p1 - bf_p0).abs()
	_check(bf_rect.position.x >= -0.5 and bf_rect.end.x <= 1280.5 and bf_rect.position.y >= 0.0 and bf_rect.end.y <= 720.5,
		"battlefield fits inside 1280x720 (%.1f,%.1f..%.1f,%.1f)" % [bf_rect.position.x, bf_rect.position.y, bf_rect.end.x, bf_rect.end.y])
	var chamber_rects: Array = []
	var chambers_ok: bool = true
	for f in range(8):
		var chamber = runtime.chambers.get(f)
		if chamber == null or not is_instance_valid(chamber):
			chambers_ok = false
			continue
		var r: Rect2 = _chamber_screen_rect(chamber)
		chamber_rects.append(r)
		if r.position.x < -0.5 or r.position.y < -0.5 or r.end.x > viewport_rect.end.x + 0.5 or r.end.y > viewport_rect.end.y + 0.5:
			chambers_ok = false
			print("[M2OctagonCapture] chamber %d out of screen: %s" % [f, str(r)])
		if r.intersects(top_panel_rect):
			chambers_ok = false
			print("[M2OctagonCapture] chamber %d overlaps top panel: %s vs %s" % [f, str(r), str(top_panel_rect)])
		if r.intersects(bf_rect):
			chambers_ok = false
			print("[M2OctagonCapture] chamber %d overlaps battlefield: %s vs %s" % [f, str(r), str(bf_rect)])
		for prev_index in range(chamber_rects.size() - 1):
			if r.intersects(chamber_rects[prev_index]):
				chambers_ok = false
				print("[M2OctagonCapture] chamber %d overlaps chamber %d" % [f, prev_index])
	_check(chambers_ok, "eight chambers are on-screen, non-overlapping, clear of top bar and battlefield")
	_check(is_equal_approx(float(_main.chamber_scale), float(_main._board_layout.get("chamber_scale", -1.0))),
		"rendered chamber scale matches computed layout scale (%.2f)" % float(_main.chamber_scale))
	var panel = _main.find_child("FormalMatchPanel", true, false)
	_check(panel != null, "formal panel exists")
	if panel != null:
		panel._refresh()
		var info_labels = panel.get("_info_labels")
		_check(info_labels is Array and (info_labels as Array).size() == 8, "formal panel has eight faction rows")
		var mode_buttons = panel.get("_mode_buttons")
		_check(mode_buttons is Array and (mode_buttons as Array).size() == 8, "formal panel has eight mode button rows")
		var gravity_buttons = panel.get("_gravity_buttons")
		_check(gravity_buttons is Array and (gravity_buttons as Array).size() == 8, "formal panel has eight gravity buttons")
		var build_buttons = panel.get("_build_buttons")
		_check(build_buttons is Array and (build_buttons as Array).size() == 8, "formal panel has eight build buttons")
		_check(panel.get("_upgrade_primary_buttons") is Array and (panel.get("_upgrade_primary_buttons") as Array).size() == 8, "formal panel has eight primary upgrade buttons")
		_check(panel.get("_upgrade_aux_buttons") is Array and (panel.get("_upgrade_aux_buttons") as Array).size() == 8, "formal panel has eight auxiliary upgrade buttons")
		var diplo_target: OptionButton = panel.get("_diplomacy_target") as OptionButton
		_check(diplo_target != null and diplo_target.item_count == 8, "diplomacy target lists all eight factions")
		var box: Control = panel.get_child(0) as Control
		if box != null:
			var box_right: float = box.position.x + box.size.x
			var box_bottom: float = box.position.y + box.size.y
			_check(box.position.x >= 0.0 and box_right <= 1281.0 and box.position.y >= 0.0 and box_bottom <= 721.0,
				"formal panel fits inside 1280x720 (%.1f..%.1f x %.1f..%.1f)" % [box.position.x, box_right, box.position.y, box_bottom])
		else:
			_check(false, "formal panel box exists")
	await _shot("m2_oct_board")
	# 3) Real human purchase through panel buttons.
	if economy != null:
		var add: int = 200 - int(economy.balance(0))
		if add > 0:
			economy.commit_divert(0, add)
	if panel != null:
		var mode_buttons = panel.get("_mode_buttons")
		if mode_buttons is Array and (mode_buttons as Array).size() >= 8:
			var row0 = (mode_buttons as Array)[0]
			if row0 is Array and (row0 as Array).size() >= 2:
				(row0 as Array)[1].emit_signal("pressed")
		panel._refresh()
		var ball_buttons = panel.get("_ball_buttons")
		if ball_buttons is Array and (ball_buttons as Array).size() >= 8:
			var balls_before: int = runtime.chambers[0].balls.size()
			(ball_buttons as Array)[0].emit_signal("pressed")
			_check(runtime.chambers[0].balls.size() == balls_before + 1, "human panel purchase buys a control ball")
	# 4) Real construction button + real board click placement (auxiliary id 9).
	if panel != null:
		_grant_materials(0, 120)
		var mode_buttons2 = panel.get("_mode_buttons")
		if mode_buttons2 is Array and (mode_buttons2 as Array).size() >= 8:
			var row0b = (mode_buttons2 as Array)[0]
			if row0b is Array and (row0b as Array).size() >= 3:
				(row0b as Array)[2].emit_signal("pressed")
		panel._refresh()
		var build_buttons = panel.get("_build_buttons")
		if build_buttons is Array and (build_buttons as Array).size() >= 8:
			(build_buttons as Array)[0].emit_signal("pressed")
		_check(int(_main._construction_faction) == 0, "build button enters construction placement for faction 0")
		var build_cell: Vector2i = _main._find_default_construction_cell(0)
		_check(build_cell.x >= 0 and field.is_effective_cell(build_cell), "faction 0 has a legal octagon construction cell")
		if build_cell.x >= 0:
			var build_local: Vector2 = (Vector2(build_cell) + Vector2(0.5, 0.5)) * float(field.cell_size)
			var build_view: Vector2 = field.get_global_transform_with_canvas() * build_local
			var motion_b := InputEventMouseMotion.new()
			motion_b.device = 0
			motion_b.position = build_view
			_main._unhandled_input(motion_b)
			if panel != null:
				panel._refresh()
			await _shot("m2_oct_construction_preview")
			var click_b := InputEventMouseButton.new()
			click_b.device = 0
			click_b.button_index = MOUSE_BUTTON_LEFT
			click_b.pressed = true
			click_b.position = build_view
			_main._unhandled_input(click_b)
			_check(int(runtime.development.auxiliary_id(0)) == 9, "real board click builds faction 0 auxiliary with id 9")
			_check(runtime.combat_turrets.has(9) and runtime.combat_turrets.size() == 9, "auxiliary entity 9 joins combat roster")
			_check(int(_main._construction_faction) == -1, "construction placement exits after build")
			for i in range(6):
				await physics_frame
			if panel != null:
				panel._refresh()
			await _shot("m2_oct_construction_built")
	# 5) Real board click activates local gravity inside the octagon for human faction 0.
	# (High faction 7's gravity entry is covered in Octagon8TestRunner lab mode.)
	var gravity_buttons = panel.get("_gravity_buttons") if panel != null else null
	if gravity_buttons is Array and (gravity_buttons as Array).size() >= 8 and state != null:
		_grant_reserve(0, GameConfig.LOCAL_GRAVITY_RESERVE_COST + 20)
		var reserve_before: int = int(economy.balance(0))
		(gravity_buttons as Array)[0].emit_signal("pressed")
		_check(int(_main._local_gravity_target_faction) == 0, "gravity button for faction 0 enters placement targeting mode")
		var map_size: float = field.map_pixel_size()
		var target_local := Vector2(map_size * 0.5, map_size * 0.64)
		_check(field.contains_local_point(target_local, 0.0), "target point is inside octagon")
		var viewport_pos: Vector2 = field.get_global_transform_with_canvas() * target_local
		var motion := InputEventMouseMotion.new()
		motion.device = 0
		motion.position = viewport_pos
		_main._unhandled_input(motion)
		if panel != null:
			panel._refresh()
		await _shot("m2_oct_gravity_preview")
		var click := InputEventMouseButton.new()
		click.device = 0
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = true
		click.position = viewport_pos
		_main._unhandled_input(click)
		_check(state.has_active_field(0), "left click activates local gravity on octagon board for faction 0")
		_check(int(_main._local_gravity_target_faction) == -1, "activation exits targeting mode")
		_check(int(economy.balance(0)) == reserve_before - GameConfig.LOCAL_GRAVITY_RESERVE_COST, "activation charges configured reserve for faction 0")
		for i in range(25):
			await physics_frame
		if panel != null:
			panel._refresh()
		await _shot("m2_oct_gravity_active")
		# Board-only view without the formal panel.
		var panel_was_visible: bool = panel.visible if panel != null else false
		if panel != null:
			panel.visible = false
		await _shot("m2_oct_board_only")
		if panel != null:
			panel.visible = panel_was_visible
	print("[M2OctagonCapture] failures=%d" % _failures)
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
	await _dispose_main()
	quit(0 if _failures == 0 else 1)
