extends SceneTree

# M1-6B T4 real-window aggregation-default capture (1280x720):
# setup recommendation by faction count (2–4→1, 5–6→2, 7–8→4), manual override
# retention, locked match-start weight and old-save default compatibility.
# Usage: CAPTURE_OUT=<dir> <godot_console> --path . --resolution 1280x720 \
#   --script res://tools/capture/m16b_aggregation_capture.gd

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
const SEED: int = 20505

var _main = null
var _out_dir: String = ""
var _failures: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _shot(name: String) -> void:
	for _i in range(2):
		await process_frame
	await RenderingServer.frame_post_draw
	var img: Image = get_root().get_texture().get_image()
	var err: int = img.save_png("%s/%s.png" % [_out_dir, name])
	if err != OK:
		_failures += 1
	print("[M16BAggregation] shot %s %s" % [name, "ok" if err == OK else "FAIL %d" % err])


func _check(cond: bool, label: String) -> void:
	print("[M16BAggregation] %s: %s" % ["ok" if cond else "FAIL", label])
	if not cond:
		_failures += 1


func _config(map_id: String, aggregation: int, play_mode: String = "spectate") -> Dictionary:
	var fc: int = MapRules.faction_count(map_id)
	var controllers: Array = []
	var personalities: Array = []
	var human: int = 0 if play_mode == "command" else -1
	for f in range(fc):
		controllers.append(int(FactionAIState.Controller.HUMAN) if play_mode == "command" and f == 0 else int(FactionAIState.Controller.AI))
		personalities.append(f % 4)
	return FormalMatchConfigScript.make(
		play_mode, human if play_mode == "command" else -1, controllers, personalities, SEED,
		MapRules.default_grid_size(map_id), "elimination", 15, human if human >= 0 else 0,
		int(FactionAIState.PROFILE_VERSION), 5, true, map_id, MapRules.DEFAULT_VERSION,
		MapRules.TERRITORY_CLASSIC, FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0, 0, 0.0, 0.0, 0.0, 0.0,
		FormalMatchConfigScript.GRAVITY_MODEL, 0, aggregation
	)


func _run() -> void:
	_out_dir = OS.get_environment("CAPTURE_OUT")
	if _out_dir == "":
		_out_dir = ProjectSettings.globalize_path("user://m16b_aggregation")
	DirAccess.make_dir_recursive_absolute(_out_dir)
	_main = MAIN_SCENE.instantiate()
	_main.name = "M16BAggregationCaptureProbe"
	get_root().add_child(_main)
	for _i in range(8):
		await process_frame
	_main.selected_palette_name = str(GameConfig.get_palette_names()[0])
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = SEED
	_main._show_formal_setup()
	for _i in range(3):
		await process_frame
	var setup = _main._formal_setup_panel
	_check(setup != null, "formal setup opens")
	if setup != null:
		var opt: OptionButton = setup._aggregation_option
		var maps: OptionButton = setup._map_option
		_check(str(opt.tooltip_text).contains("2–4"), "setup aggregation tooltip explains per-count defaults")
		for pair in [[MapRules.CLASSIC_PLAINS, 1], [MapRules.FOUR_NATIONS, 1], [MapRules.HEXAGON_6, 2], [MapRules.OCTAGON_8, 4], [MapRules.CENTRAL_CITADEL, 4]]:
			var idx: int = setup._map_ids.find(str(pair[0]))
			_check(idx >= 0, "setup lists %s" % str(pair[0]))
			if idx >= 0:
				maps.select(idx)
				setup._on_map_selected(idx)
				_check(opt.get_selected_id() == int(pair[1]), "setup recommends W=%d for %s" % [int(pair[1]), str(pair[0])])
		var hex_idx: int = setup._map_ids.find(MapRules.HEXAGON_6)
		if hex_idx >= 0:
			maps.select(hex_idx)
			setup._on_map_selected(hex_idx)
			await _shot("m6b_setup_hexagon_default_w2")
		var oct_idx: int = setup._map_ids.find(MapRules.OCTAGON_8)
		var classic_idx: int = setup._map_ids.find(MapRules.CLASSIC_PLAINS)
		if oct_idx >= 0 and classic_idx >= 0:
			maps.select(oct_idx)
			setup._on_map_selected(oct_idx)
			setup._select_aggregation_weight(1)
			setup._on_aggregation_selected(opt.selected)
			maps.select(classic_idx)
			setup._on_map_selected(classic_idx)
			maps.select(oct_idx)
			setup._on_map_selected(oct_idx)
			_check(opt.get_selected_id() == 1, "manual W=1 survives map/faction changes")
		await _shot("m6b_setup_manual_override")
		_main._close_formal_setup()
		await process_frame

	# Match-start lock at recommended default for 7/8 and 6 faction groups.
	for case in [[MapRules.CENTRAL_CITADEL, 4], [MapRules.OCTAGON_8, 4], [MapRules.HEXAGON_6, 2], [MapRules.CLASSIC_PLAINS, 1]]:
		SaveFlowController._remove_if_exists(_main._get_save_path(5))
		var ok: bool = _main.start_formal_match(_config(str(case[0]), int(case[1]), "spectate" if str(case[0]) != MapRules.CLASSIC_PLAINS else "command"), false)
		_check(ok, "%s starts at W=%d" % [str(case[0]), int(case[1])])
		if ok:
			_check(_main.get_fire_aggregation_weight() == int(case[1]), "%s locks W=%d" % [str(case[0]), int(case[1])])
			# FireSystem serialized save keeps the recorded gear, independent of count defaults.
			var fs_state: Dictionary = _main.runtime.fire_system.export_state()
			_check(int(fs_state.get("aggregation_weight", 0)) == int(case[1]), "%s save state records W=%d" % [str(case[0]), int(case[1])])
			# Old v3 state defaults to W=1 regardless of map/faction count.
			var old_state: Dictionary = fs_state.duplicate(true)
			old_state["version"] = 3
			old_state.erase("aggregation_weight")
			var old_fs = FireSystem.new()
			old_fs.set_faction_count(MapRules.faction_count(str(case[0])))
			var old_ok: bool = old_fs.import_state(old_state, MapRules.faction_count(str(case[0])))
			_check(old_ok and old_fs.get_aggregation_weight() == 1, "%s old v3 save keeps W=1 compatibility" % str(case[0]))
	_check(not _main.has_method("set_fire_aggregation_weight"), "no live aggregation setter after match start")
	print("[M16BAggregation] failures=%d" % _failures)
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
	await _cleanup()
	quit(0 if _failures == 0 else 1)


func _cleanup() -> void:
	if _main == null or not is_instance_valid(_main):
		return
	if _main.get("audio_manager") != null and is_instance_valid(_main.audio_manager):
		_main.audio_manager.stop_all()
	paused = false
	await create_timer(0.05).timeout
	if _main.get_parent() != null:
		_main.get_parent().remove_child(_main)
	_main.free()
	_main = null
	await process_frame
