extends SceneTree

# M1-4 four nations controlled real-window acceptance:
# setup preview (7 maps, asymmetric B partition, country names/walls/turrets),
# real formal command matches for each human faction, real panel actions
# (reserve buy ball, construction build + upgrade, local gravity, fire flood,
# diplomacy proposal), state/visual checks and screenshots.
# Usage:
#   CAPTURE_OUT=<dir> <godot_console> --path . --resolution 1280x720 --script res://tools/capture/capture_four_nations.gd

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")

const GRID: int = 40
const SEED: int = 20303

var _main = null
var _out_dir: String = ""
var _failures: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _config(human_faction: int) -> Dictionary:
	var controllers: Array = [2, 2, 2, 2]
	controllers[human_faction] = 1
	return FormalMatchConfigScript.make(
		"command", human_faction, controllers, [0, 1, 2, 3], SEED, GRID,
		"elimination", 15, 0, 2, 5, true,
		MapRules.FOUR_NATIONS, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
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
	print("[FourNationsCapture] %s -> %s" % [file_name, "ok" if err == OK else "err %d" % err])
	if err != OK:
		_failures += 1


func _check(cond: bool, label: String) -> void:
	if cond:
		print("[FourNationsCapture] check ok: %s" % label)
	else:
		_failures += 1
		print("[FourNationsCapture] check FAIL: %s" % label)


func _check_initial_attributes(tag: String, expect_walls_fresh: bool = true) -> void:
	var runtime = _main.runtime
	var field = runtime.battlefield
	_check(str(runtime.map_id) == MapRules.FOUR_NATIONS, "%s runtime map is four_nations" % tag)
	_check(int(runtime.faction_count) == 4, "%s runtime has four factions" % tag)
	_check(int(field.grid_size) == GRID and int(field.total_cells()) == 1600, "%s 40x40 denominator 1600" % tag)
	_check(field.count_cells_by_team() == {0: 336, 1: 380, 2: 504, 3: 380}, "%s initial territory 336/380/504/380" % tag)
	_check(int(field.count_neutral_cells()) == 0, "%s no initial neutral cells" % tag)
	var terrain = field.fortress
	_check(terrain != null and terrain.wall_count() == 2 and terrain.blocked_cells().size() == 28, "%s two walls / 28 blocked cells" % tag)
	if terrain != null and expect_walls_fresh:
		_check(terrain.export_wall_health() == [3, 3], "%s permanent walls HP 3" % tag)
		_check(not terrain.is_wall_breakable(1) and not terrain.is_wall_breakable(2), "%s walls permanent" % tag)
	var expected_spawn: Array = [Vector2(71.5, 71.5), Vector2(422.5, 71.5), Vector2(435.5, 435.5), Vector2(84.5, 435.5)]
	for f in range(4):
		var turret = runtime.turrets[f]
		var local_pos: Vector2 = field.to_local(turret.global_position)
		_check(local_pos.distance_to(expected_spawn[f]) <= 0.05, "%s turret %d continuous spawn %s" % [tag, f, str(expected_spawn[f])])
		var expected_angle: float = (Vector2(260.0, 260.0) - local_pos).angle()
		_check(bool(turret.aim_at_center) and absf(angle_difference(float(turret.center_angle), expected_angle)) <= 0.0001,
			"%s turret %d aims at battlefield centre" % [tag, f])
		_check(field.owner_at(field.world_to_cell(turret.global_position)) == f, "%s turret %d inside own territory" % [tag, f])
	var expected_balls: Array = [1, 2, 1, 1]
	var expected_levels: Array = [0, 0, 0, 1]
	for f in range(4):
		_check(runtime.chambers[f].balls.size() == expected_balls[f], "%s faction %d balls %d" % [tag, f, expected_balls[f]])
		_check(int(runtime.turrets[f].upgrade_level) == expected_levels[f], "%s faction %d internal level %d" % [tag, f, expected_levels[f]])
		_check(runtime.development.reserve_balance(f) == 0 and runtime.development.material_balance(f) == 0,
			"%s faction %d initial reserve/materials 0" % [tag, f])
	var expected_fire: Array = [0, 0, 0, 200]
	for f in range(4):
		_check(int(runtime.fire_system.inventory[f]) == expected_fire[f], "%s faction %d initial fire inventory %d" % [tag, f, expected_fire[f]])
	_check(bool(runtime.map_initial_setup_applied), "%s map initial setup applied once" % tag)


func _run() -> void:
	_out_dir = OS.get_environment("CAPTURE_OUT")
	if _out_dir == "":
		_out_dir = ProjectSettings.globalize_path("user://four_nations_capture")
	DirAccess.make_dir_recursive_absolute(_out_dir)
	_main = MAIN_SCENE.instantiate()
	_main.name = "FourNationsCaptureProbe"
	get_root().add_child(_main)
	for _i in range(8):
		await process_frame
	_main.selected_grid_size = GRID
	_main.selected_palette_name = str(GameConfig.get_palette_names()[0])
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = SEED
	# 1) Formal setup preview with four_nations selected.
	_main._show_formal_setup()
	for _i in range(3):
		await process_frame
	var setup = _main._formal_setup_panel
	_check(setup != null, "formal setup panel opens")
	if setup != null:
		_check(setup._map_option.item_count == 8, "setup lists eight formal maps")
		var four_index: int = setup._map_ids.find(MapRules.FOUR_NATIONS)
		_check(four_index >= 0, "setup lists four_nations")
		if four_index >= 0:
			setup._map_option.select(four_index)
			setup._on_map_selected(four_index)
		for _i in range(3):
			await process_frame
		_check(setup._faction_option.item_count == 4, "four nations setup offers four command factions")
		_check(setup._controller_options.size() == 4, "four nations lab rows show four factions")
		_check(setup._grid_option.get_selected_id() == 40, "four nations setup defaults to 40x40")
		_check(setup._grid_option.item_count == 1, "four nations setup offers only 40x40")
		_check(str(setup._faction_option.get_item_text(0)).contains("要塞"), "command faction 0 shows fortress")
		_check(str(setup._faction_option.get_item_text(1)).contains("工业"), "command faction 1 shows industry")
		_check(str(setup._faction_option.get_item_text(2)).contains("扩张"), "command faction 2 shows expansion")
		_check(str(setup._faction_option.get_item_text(3)).contains("军事"), "command faction 3 shows military")
		_check(setup._map_preview.map_id == MapRules.FOUR_NATIONS, "preview map id four_nations")
		_check(setup._map_preview.grid_size == 40, "preview uses 40 grid")
		var rules_text: String = str(setup._map_rules_label.text)
		_check(rules_text.contains("要塞") and rules_text.contains("工业") and rules_text.contains("扩张") and rules_text.contains("军事"),
			"rules label names all four countries")
		_check(rules_text.contains("336") and rules_text.contains("504") and rules_text.contains("200"),
			"rules label explains territory shares and military fire candidate")
		await _shot("m4_four_setup_preview")
		_main._close_formal_setup()
		await process_frame
	# 2) Real formal command match as fortress (human faction 0).
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
	if not _main.start_formal_match(_config(0), false):
		print("[FourNationsCapture] ERROR: four nations formal match failed to start")
		await _dispose_main()
		quit(4)
		return
	# Exact initial checks immediately (before physics advances the match).
	_check_initial_attributes("human0-initial")
	for _i in range(120):
		await physics_frame
	for _i in range(2):
		await process_frame
	var runtime = _main.runtime
	var field = runtime.battlefield
	var panel = _main.game_layer.get_node_or_null("FormalMatchPanel")
	_check(panel != null, "formal command panel exists")
	if panel != null:
		panel._refresh()
		_check((panel.get("_info_labels") as Array).size() == 4, "formal panel has four country rows")
		_check(panel.get("_diplomacy_target") != null and str(panel._diplomacy_target.get_item_text(0)).contains("要塞"),
			"panel diplomacy target uses country name")
	var segments: Dictionary = _main._ui_runtime_ref("top_bar_segments", {})
	var name_labels: Dictionary = _main._ui_runtime_ref("top_bar_name_labels", {})
	_check(segments.size() == 4, "top bar has four faction cards")
	var expected_names: Array = ["要塞", "工业", "扩张", "军事"]
	for f in range(4):
		var label = name_labels.get(f, null)
		_check(label != null and str(label.text) == expected_names[f], "top bar card %d shows %s" % [f, expected_names[f]])
	var leader_label = _main._hud_ref("leader_label", null)
	_check(leader_label != null and str(leader_label.text).contains("扩张"), "leader label uses expansion country name")
	await _shot("m4_four_board")
	if panel != null:
		panel.visible = false
	await _shot("m4_four_board_only")
	if panel != null:
		panel.visible = true
	# 3) Real panel actions for human fortress (faction 0).
	if panel != null:
		var economy = _main._active_reserve_economy()
		# Reserve -> buy control ball via real mode/ball buttons.
		economy.commit_divert(0, 200)
		var mode_buttons = panel.get("_mode_buttons")
		if mode_buttons is Array and (mode_buttons as Array).size() == 4:
			var row0 = (mode_buttons as Array)[0]
			(row0 as Array)[1].emit_signal("pressed")
		panel._refresh()
		var balls_before: int = runtime.chambers[0].balls.size()
		var ball_buttons = panel.get("_ball_buttons")
		if ball_buttons is Array and (ball_buttons as Array).size() == 4:
			(ball_buttons as Array)[0].emit_signal("pressed")
		_check(runtime.chambers[0].balls.size() == balls_before + 1, "human panel reserve buy adds fortress control ball")
		# Construction -> build auxiliary via real mode/build buttons + placement confirm.
		panel._refresh()
		(r0_btn(panel))[2].emit_signal("pressed")
		for _i in range(5):
			runtime.development.construction.claim_multiplier_materials(0)
		panel._refresh()
		var build_buttons = panel.get("_build_buttons")
		if build_buttons is Array and (build_buttons as Array).size() == 4:
			(build_buttons as Array)[0].emit_signal("pressed")
		var site: Dictionary = _main.query_buildable_site(0)
		_check(bool(site.get("ok", false)), "fortress human has a legal auxiliary site")
		if bool(site.get("ok", false)):
			_main._confirm_construction_placement(site.get("cell", Vector2i(-1, -1)))
		var placed: bool = int(runtime.development.auxiliary_id(0)) > 0
		_check(placed, "human panel build button + placement builds fortress auxiliary")
		# Upgrade the built auxiliary via real panel button.
		for _i in range(4):
			runtime.development.construction.claim_multiplier_materials(0)
		panel._refresh()
		var aux_id: int = int(runtime.development.auxiliary_id(0))
		var aux_buttons = panel.get("_upgrade_aux_buttons")
		if aux_buttons is Array and (aux_buttons as Array).size() == 4:
			(aux_buttons as Array)[0].emit_signal("pressed")
		var aux = runtime.combat_turrets.get(aux_id, null)
		_check(aux != null and is_instance_valid(aux) and int(aux.upgrade_level) >= 1, "human panel upgrade button upgrades fortress auxiliary")
		# Local gravity via real panel gravity button + placement confirm.
		runtime.development.reserve.commit_divert(0, GameConfig.LOCAL_GRAVITY_RESERVE_COST + 10)
		panel._refresh()
		var gravity_buttons = panel.get("_gravity_buttons")
		if gravity_buttons is Array and (gravity_buttons as Array).size() == 4:
			(gravity_buttons as Array)[0].emit_signal("pressed")
		_check(int(_main._local_gravity_target_faction) == 0, "human panel gravity button enters placement targeting")
		var gravity_ok: bool = _main._confirm_local_gravity_targeting(Vector2(260.0, 260.0))
		_check(gravity_ok and runtime.local_gravity != null and runtime.local_gravity.has_active_field(0), "human gravity placement activates fortress field")
		# Fire flood via real panel button.
		runtime.fire_system.add(0, 100)
		panel._refresh()
		var flood_buttons = panel.get("_flood_buttons")
		if flood_buttons is Array and (flood_buttons as Array).size() == 4:
			(flood_buttons as Array)[0].emit_signal("pressed")
		_check(runtime.fire_system != null and bool(runtime.fire_system.flood_active[0]), "human panel flood button starts fortress flood")
		# Diplomacy propose via real panel button (target industry, initial 19-edge border).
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
		_check(diplo_ok, "human panel diplomacy propose records a real proposal")
		panel._refresh()
		await _shot("m4_four_human_actions")
	# 4) Command matches as industry, expansion and military prove each country is human-playable.
	for human_f in [1, 2, 3]:
		SaveFlowController._remove_if_exists(_main._get_save_path(5))
		var tag: String = "human%d-initial" % human_f
		if not _main.start_formal_match(_config(human_f), false):
			_check(false, "%s command match failed to start" % tag)
			continue
		_check_initial_attributes(tag)
		_check(int(runtime.human_faction) == human_f, "%s human faction id" % tag)
		_check(runtime.ai_state != null and not runtime.ai_state.is_ai(human_f), "%s human faction not AI" % tag)
		var all_others_ai: bool = true
		for f in range(4):
			if f != human_f and runtime.ai_state.is_ai(f) != true:
				all_others_ai = false
		_check(all_others_ai, "%s other three factions AI" % tag)
		for _i in range(30):
			await physics_frame
		await process_frame
		panel = _main.game_layer.get_node_or_null("FormalMatchPanel")
		_check(panel != null, "%s command panel exists" % tag)
		if panel != null:
			panel._refresh()
			_check((panel.get("_info_labels") as Array).size() == 4, "%s panel has four rows" % tag)
		if human_f == 3:
			await _shot("m4_four_military_command")
	print("[FourNationsCapture] failures=%d" % _failures)
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
	await _dispose_main()
	quit(0 if _failures == 0 else 1)


func r0_btn(panel):
	return (panel.get("_mode_buttons") as Array)[0]
