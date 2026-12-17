extends SceneTree

# M1-5 central citadel controlled real-window acceptance:
# setup preview (8 maps, 7-faction hexagon, inner region, walls, ring turret),
# formal command matches for all seven human factions, real central panel
# actions (reserve buy ball, construction build/upgrade, local gravity, fire
# flood, diplomacy proposal), HUD/chamber layout checks and screenshots.
# Usage:
#   CAPTURE_OUT=<dir> <godot_console> --path . --resolution 1280x720 --script res://tools/capture/capture_central_citadel.gd

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")

const GRID: int = 60
const SEED: int = 20505

var _main = null
var _out_dir: String = ""
var _failures: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _config(human_faction: int) -> Dictionary:
	var controllers: Array = [2, 2, 2, 2, 2, 2, 2]
	controllers[human_faction] = 1
	return FormalMatchConfigScript.make(
		"command", human_faction, controllers, [0, 1, 2, 3, 0, 1, 2], SEED, GRID,
		"elimination", 15, 0, 2, 5, true,
		MapRules.CENTRAL_CITADEL, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0
	)


func _dispose_main() -> void:
	if _main == null or not is_instance_valid(_main):
		_main = null
		return
	if _main.get("audio_manager") != null and is_instance_valid(_main.audio_manager):
		_main.audio_manager.stop_all()
	paused = false
	await create_timer(0.10).timeout
	if _main.get_parent() != null:
		_main.get_parent().remove_child(_main)
	_main.free()
	_main = null


func _shot(file_name: String) -> void:
	for _i in range(2):
		await process_frame
	await RenderingServer.frame_post_draw
	var image: Image = get_root().get_texture().get_image()
	var err: int = image.save_png("%s/%s.png" % [_out_dir, file_name])
	print("[CentralCitadelCapture] %s -> %s" % [file_name, "ok" if err == OK else "err %d" % err])
	if err != OK:
		_failures += 1


func _check(cond: bool, label: String) -> void:
	if cond:
		print("[CentralCitadelCapture] check ok: %s" % label)
	else:
		_failures += 1
		print("[CentralCitadelCapture] check FAIL: %s" % label)


func _expected_outer_cell(k: int) -> Vector2:
	var angle: float = deg_to_rad(float(k) * 60.0)
	return Vector2(30.0, 30.0) + Vector2(cos(angle), sin(angle)) * 23.0


func _check_initial_attributes(tag: String, expect_walls_fresh: bool = true) -> void:
	var runtime = _main.runtime
	var field = runtime.battlefield
	_check(str(runtime.map_id) == MapRules.CENTRAL_CITADEL, "%s runtime map is central_citadel" % tag)
	_check(int(runtime.faction_count) == 7, "%s runtime has seven factions" % tag)
	_check(int(field.grid_size) == GRID and int(field.total_cells()) == 2340, "%s 60x60 denominator 2340" % tag)
	_check(field.count_cells_by_team() == {0: 416, 1: 322, 2: 320, 3: 320, 4: 322, 5: 320, 6: 320}, "%s initial territory exact counts" % tag)
	_check(int(field.count_neutral_cells()) == 0, "%s no initial neutral cells" % tag)
	var terrain = field.fortress
	_check(terrain != null and terrain.wall_count() == 6 and terrain.blocked_cells().size() == 24, "%s six walls / 24 blocked cells" % tag)
	if terrain != null and expect_walls_fresh:
		_check(terrain.export_wall_health() == [3, 3, 3, 3, 3, 3], "%s six permanent walls HP 3" % tag)
		_check(not terrain.is_wall_breakable(1) and not terrain.is_wall_breakable(6), "%s walls permanent" % tag)
	var cs: float = float(field.cell_size)
	for f in range(7):
		var turret = runtime.turrets[f]
		var local_pos: Vector2 = field.to_local(turret.global_position)
		var expected_cell: Vector2 = Vector2(30.0, 30.0) if f == 0 else _expected_outer_cell(f - 1)
		_check(local_pos.distance_to(expected_cell * cs) <= 0.01, "%s turret %d analytic spawn" % [tag, f])
		_check(field.owner_at(field.world_to_cell(turret.global_position)) == f, "%s turret %d inside own territory" % [tag, f])
		if f == 0:
			_check(bool(turret.ring_scan) and absf(float(turret.ring_scan_speed) - 0.95) <= 1e-9, "%s central turret ring360 at 0.95 rad/s" % tag)
			_check(not bool(turret.aim_at_center), "%s central turret not centre-aim" % tag)
		else:
			var expected_angle: float = (Vector2(270.0, 270.0) - local_pos).angle()
			_check(not bool(turret.ring_scan) and bool(turret.aim_at_center), "%s outer turret %d default centre aim" % [tag, f])
			_check(absf(angle_difference(float(turret.center_angle), expected_angle)) <= 0.0001, "%s outer turret %d center_angle matches" % [tag, f])
	var expected_balls: Array = [3, 1, 1, 1, 1, 1, 1]
	var expected_levels: Array = [1, 0, 0, 0, 0, 0, 0]
	for f in range(7):
		_check(runtime.chambers[f].balls.size() == expected_balls[f], "%s faction %d balls %d" % [tag, f, expected_balls[f]])
		_check(int(runtime.turrets[f].upgrade_level) == expected_levels[f], "%s faction %d internal level %d" % [tag, f, expected_levels[f]])
		var expected_fire: int = 256 if f == 0 else 0
		_check(int(runtime.fire_system.inventory[f]) == expected_fire, "%s faction %d initial fire %d" % [tag, f, expected_fire])
		_check(runtime.development.reserve_balance(f) == 0 and runtime.development.material_balance(f) == 0, "%s faction %d reserve/materials 0" % [tag, f])
	_check(bool(runtime.map_initial_setup_applied), "%s map initial setup applied once" % tag)


func _run() -> void:
	_out_dir = OS.get_environment("CAPTURE_OUT")
	if _out_dir == "":
		_out_dir = ProjectSettings.globalize_path("user://central_citadel_capture")
	DirAccess.make_dir_recursive_absolute(_out_dir)
	_main = MAIN_SCENE.instantiate()
	_main.name = "CentralCitadelCaptureProbe"
	get_root().add_child(_main)
	for _i in range(8):
		await process_frame
	_main.selected_grid_size = GRID
	_main.selected_palette_name = str(GameConfig.get_palette_names()[0])
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = SEED
	# 1) Setup preview.
	_main._show_formal_setup()
	for _i in range(3):
		await process_frame
	var setup = _main._formal_setup_panel
	_check(setup != null, "formal setup panel opens")
	if setup != null:
		_check(setup._map_option.item_count == 8, "setup lists eight formal maps")
		var idx: int = setup._map_ids.find(MapRules.CENTRAL_CITADEL)
		_check(idx >= 0, "setup lists central_citadel")
		if idx >= 0:
			setup._map_option.select(idx)
			setup._on_map_selected(idx)
		for _i in range(3):
			await process_frame
		_check(setup._faction_option.item_count == 7, "central setup offers seven command factions")
		_check(setup._controller_options.size() == 7, "central lab rows show seven factions")
		_check(setup._grid_option.get_selected_id() == 60, "central setup defaults 60x60")
		_check(setup._grid_option.item_count == 1, "central setup offers only 60x60")
		_check(str(setup._faction_option.get_item_text(0)).contains("中央"), "command faction 0 shows 中央")
		_check(str(setup._faction_option.get_item_text(6)).contains("外围6"), "command faction 6 shows 外围6")
		_check(setup._map_preview.map_id == MapRules.CENTRAL_CITADEL, "preview map id central_citadel")
		_check(setup._map_preview.grid_size == 60, "preview uses 60 grid")
		var rules_text: String = str(setup._map_rules_label.text)
		_check(rules_text.contains("中央") and rules_text.contains("外围"), "rules label names central/outer")
		_check(rules_text.contains("416") and rules_text.contains("256"), "rules label lists central cells/fire")
		await _shot("m5_central_setup_preview")
		_main._close_formal_setup()
		await process_frame
	# 2) Formal command match as central (human faction 0).
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
	if not _main.start_formal_match(_config(0), false):
		print("[CentralCitadelCapture] ERROR: central citadel formal match failed to start")
		await _dispose_main()
		quit(4)
		return
	_check_initial_attributes("central0-initial")
	for _i in range(100):
		await physics_frame
	for _i in range(2):
		await process_frame
	var runtime = _main.runtime
	var field = runtime.battlefield
	var panel = _main.game_layer.get_node_or_null("FormalMatchPanel")
	_check(panel != null, "formal command panel exists")
	if panel != null:
		panel._refresh()
		_check((panel.get("_info_labels") as Array).size() == 7, "formal panel has seven rows")
		_check(panel.get("_diplomacy_target") != null and panel._diplomacy_target.item_count == 7, "panel diplomacy target lists seven factions")
		_check(str(panel._diplomacy_target.get_item_text(0)).contains("中央"), "panel diplomacy target shows 中央")
	var segments: Dictionary = _main._ui_runtime_ref("top_bar_segments", {})
	var name_labels: Dictionary = _main._ui_runtime_ref("top_bar_name_labels", {})
	_check(segments.size() == 7, "top bar has seven faction cards")
	var expected_names: Array = ["中央", "外围1", "外围2", "外围3", "外围4", "外围5", "外围6"]
	for f in range(7):
		var label = name_labels.get(f, null)
		_check(label != null and str(label.text) == expected_names[f], "top bar card %d shows %s" % [f, expected_names[f]])
	var leader_label = _main._hud_ref("leader_label", null)
	_check(leader_label != null and str(leader_label.text).contains("中央"), "leader label uses central name")
	var map_center_x: float = field.position.x + 270.0
	var left_count: int = 0
	var right_count: int = 0
	for f in range(7):
		if runtime.chambers[f].global_position.x < map_center_x:
			left_count += 1
		else:
			right_count += 1
	_check(left_count == 4 and right_count == 3, "chambers laid out four-left / three-right")
	await _shot("m5_central_board")
	if panel != null:
		panel.visible = false
	await _shot("m5_central_board_only")
	if panel != null:
		panel.visible = true
	# 3) Real panel actions for central human.
	if panel != null:
		var economy = _main._active_reserve_economy()
		economy.commit_divert(0, 200)
		var mode_buttons = panel.get("_mode_buttons")
		if mode_buttons is Array and (mode_buttons as Array).size() == 7:
			((mode_buttons as Array)[0] as Array)[1].emit_signal("pressed")
		panel._refresh()
		var balls_before: int = runtime.chambers[0].balls.size()
		var ball_buttons = panel.get("_ball_buttons")
		if ball_buttons is Array and (ball_buttons as Array).size() == 7:
			(ball_buttons as Array)[0].emit_signal("pressed")
		_check(runtime.chambers[0].balls.size() == balls_before + 1, "human panel reserve buy adds central control ball")
		panel._refresh()
		((mode_buttons as Array)[0] as Array)[2].emit_signal("pressed")
		for _i in range(5):
			runtime.development.construction.claim_multiplier_materials(0)
		panel._refresh()
		var build_buttons = panel.get("_build_buttons")
		if build_buttons is Array and (build_buttons as Array).size() == 7:
			(build_buttons as Array)[0].emit_signal("pressed")
		var site: Dictionary = _main.query_buildable_site(0)
		_check(bool(site.get("ok", false)), "central human has a legal auxiliary site")
		if bool(site.get("ok", false)):
			_main._confirm_construction_placement(site.get("cell", Vector2i(-1, -1)))
		var aux_id: int = int(runtime.development.auxiliary_id(0))
		_check(aux_id == 8, "central human auxiliary gets stable entity id 8")
		for _i in range(4):
			runtime.development.construction.claim_multiplier_materials(0)
		panel._refresh()
		var aux_buttons = panel.get("_upgrade_aux_buttons")
		if aux_buttons is Array and (aux_buttons as Array).size() == 7:
			(aux_buttons as Array)[0].emit_signal("pressed")
		var aux = runtime.combat_turrets.get(aux_id, null)
		_check(aux != null and is_instance_valid(aux) and int(aux.upgrade_level) >= 1, "human panel upgrade upgrades central auxiliary id8")
		runtime.development.reserve.commit_divert(0, GameConfig.LOCAL_GRAVITY_RESERVE_COST + 10)
		panel._refresh()
		var gravity_buttons = panel.get("_gravity_buttons")
		if gravity_buttons is Array and (gravity_buttons as Array).size() == 7:
			(gravity_buttons as Array)[0].emit_signal("pressed")
		_check(int(_main._local_gravity_target_faction) == 0, "human panel gravity button enters placement targeting")
		var gravity_ok: bool = _main._confirm_local_gravity_targeting(Vector2(270.0, 270.0))
		_check(gravity_ok and runtime.local_gravity != null and runtime.local_gravity.has_active_field(0), "human gravity placement activates central field")
		runtime.fire_system.add(0, 100)
		panel._refresh()
		var flood_buttons = panel.get("_flood_buttons")
		if flood_buttons is Array and (flood_buttons as Array).size() == 7:
			(flood_buttons as Array)[0].emit_signal("pressed")
		_check(runtime.fire_system != null and bool(runtime.fire_system.flood_active[0]), "human panel flood button starts central flood")
		if panel.get("_diplomacy_target") != null:
			panel._diplomacy_target.select(1)
		panel._refresh()
		if panel.get("_diplomacy_propose_btn") != null:
			panel._diplomacy_propose_btn.emit_signal("pressed")
		var diplo_ok: bool = false
		if runtime.war_review != null:
			for rec in runtime.war_review.records:
				if str(rec.get("kind", "")) == "diplomacy" and int(rec.get("faction", -1)) == 0 and str(rec.get("detail", "")).contains("propose"):
					diplo_ok = true
					break
		_check(diplo_ok, "human panel diplomacy propose from central is recorded")
		panel._refresh()
		await _shot("m5_central_human_actions")
	# 4) All outer human command starts.
	for human_f in range(1, 7):
		SaveFlowController._remove_if_exists(_main._get_save_path(5))
		var tag: String = "human%d-initial" % human_f
		if not _main.start_formal_match(_config(human_f), false):
			_check(false, "%s command match failed to start" % tag)
			continue
		_check_initial_attributes(tag)
		_check(int(runtime.human_faction) == human_f, "%s human faction id" % tag)
		_check(runtime.ai_state != null and not runtime.ai_state.is_ai(human_f), "%s human faction not AI" % tag)
		var others_ai: bool = true
		for f in range(7):
			if f != human_f and not runtime.ai_state.is_ai(f):
				others_ai = false
		_check(others_ai, "%s other six factions AI" % tag)
		for _i in range(20):
			await physics_frame
		await process_frame
		panel = _main.game_layer.get_node_or_null("FormalMatchPanel")
		_check(panel != null, "%s command panel exists" % tag)
		if panel != null:
			panel._refresh()
			_check((panel.get("_info_labels") as Array).size() == 7, "%s panel has seven rows" % tag)
		if human_f == 6:
			await _shot("m5_central_outer6_command")
	print("[CentralCitadelCapture] failures=%d" % _failures)
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
	await _dispose_main()
	quit(0 if _failures == 0 else 1)
