extends SceneTree

# M1-1 T0 review probe: real-window classic four -> hexagon six -> classic four
# transition through the same Main instance. Verifies that HUD faction cards,
# control chambers/turrets and the formal command panel have no stale six-player
# nodes after returning to classic, and that the six-player match itself is
# complete. Usage:
#   CAPTURE_OUT=<dir> <godot_console> --path . --resolution 1280x720 --script res://tools/capture/capture_map_switch.gd

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")

const SEED: int = 20101

var _main = null
var _out_dir: String = ""
var _failures: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _config(map_id: String, grid: int, faction_count: int) -> Dictionary:
	var controllers: Array = []
	var personalities: Array = []
	for i in range(faction_count):
		controllers.append(1 if i == 0 else 2)
		personalities.append(i % 3)
	return FormalMatchConfigScript.make(
		"command", 0, controllers, personalities, SEED, grid,
		"elimination", 15, 0, 2, 5, true,
		map_id, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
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
	print("[MapSwitchCapture] %s -> %s" % [file_name, "ok" if err == OK else "err %d" % err])
	if err != OK:
		_failures += 1


func _check(cond: bool, label: String) -> void:
	if cond:
		print("[MapSwitchCapture] check ok: %s" % label)
	else:
		_failures += 1
		print("[MapSwitchCapture] check FAIL: %s" % label)


func _check_state(map_id: String, expected_count: int, tag: String, take_shot: String = "") -> void:
	var runtime = _main.runtime
	var game_layer = _main.game_layer
	_check(runtime.map_id == map_id, "%s runtime map is %s" % [tag, map_id])
	_check(runtime.faction_count == expected_count, "%s runtime has %d factions" % [tag, expected_count])
	_check(runtime.turrets.size() == expected_count, "%s has %d primary turrets in runtime" % [tag, expected_count])
	_check(runtime.chambers.size() == expected_count, "%s has %d chambers in runtime" % [tag, expected_count])
	var turret_keys: Array = runtime.turrets.keys()
	turret_keys.sort()
	var chamber_keys: Array = runtime.chambers.keys()
	chamber_keys.sort()
	var expected_keys: Array = []
	for i in range(expected_count):
		expected_keys.append(i)
	_check(turret_keys == expected_keys, "%s turret keys are 0..%d" % [tag, expected_count - 1])
	_check(chamber_keys == expected_keys, "%s chamber keys are 0..%d" % [tag, expected_count - 1])
	var chamber_nodes: Array = game_layer.find_children("Chamber_*", "", true, false)
	_check(chamber_nodes.size() == expected_count, "%s game layer renders exactly %d chamber nodes" % [tag, expected_count])
	var segments: Dictionary = _main._ui_runtime_ref("top_bar_segments", {})
	_check(segments.size() == expected_count, "%s HUD has %d faction cards in lookup" % [tag, expected_count])
	var segment_keys: Array = segments.keys()
	segment_keys.sort()
	_check(segment_keys == expected_keys, "%s HUD card keys are 0..%d" % [tag, expected_count - 1])
	var valid_cards: bool = true
	for key in segment_keys:
		var card = segments.get(key, null)
		if card == null or not is_instance_valid(card) or card.get_parent() != _main._hud_ref("ui_canvas").get_node("TopPanel/BarBG/BarInner"):
			valid_cards = false
	_check(valid_cards, "%s HUD card references are live children of the current bar" % tag)
	var extra_cards: Array = _main._hud_ref("ui_canvas").find_children("FactionSegment_*", "Panel", true, false)
	var expected_extra: int = maxi(0, expected_count - 4)
	_check(extra_cards.size() == expected_extra, "%s HUD has exactly %d cloned extra cards" % [tag, expected_extra])
	var panel_nodes: Array = game_layer.find_children("FormalMatchPanel", "", true, false)
	_check(panel_nodes.size() == 1, "%s has exactly one formal command panel" % tag)
	var panel = panel_nodes[0] if panel_nodes.size() == 1 else null
	if panel != null:
		panel._refresh()
		var info_labels = panel.get("_info_labels")
		_check(info_labels is Array and (info_labels as Array).size() == expected_count,
			"%s formal panel has %d faction rows" % [tag, expected_count])
		var modes = panel.get("_mode_buttons")
		_check(modes is Array and (modes as Array).size() == expected_count,
			"%s formal panel has %d mode button rows" % [tag, expected_count])
		_check(panel.get("_diplomacy_target") != null, "%s formal panel diplomacy target exists" % tag)
	if take_shot != "":
		await _shot(take_shot)


func _run() -> void:
	_out_dir = OS.get_environment("CAPTURE_OUT")
	if _out_dir == "":
		_out_dir = ProjectSettings.globalize_path("user://map_switch_capture")
	DirAccess.make_dir_recursive_absolute(_out_dir)
	_main = MAIN_SCENE.instantiate()
	_main.name = "MapSwitchCaptureProbe"
	get_root().add_child(_main)
	for i in range(8):
		await process_frame
	_main.selected_grid_size = 40
	_main.selected_palette_name = str(GameConfig.get_palette_names()[0])
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = SEED

	# 1) Classic four-faction match.
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
	if not _main.start_formal_match(_config(MapRules.CLASSIC_PLAINS, 40, 4)):
		print("[MapSwitchCapture] ERROR: classic match failed to start")
		await _dispose_main()
		quit(4)
		return
	for i in range(30):
		await physics_frame
	await _check_state(MapRules.CLASSIC_PLAINS, 4, "classic_before", "m1_t0_switch_classic_before")

	# 2) Switch to hexagon six on the same Main (old layer cleaned up).
	if not _main.start_formal_match(_config(MapRules.HEXAGON_6, 60, 6)):
		print("[MapSwitchCapture] ERROR: hex match failed to start")
		await _dispose_main()
		quit(4)
		return
	for i in range(45):
		await physics_frame
	await _check_state(MapRules.HEXAGON_6, 6, "hex_mid", "m1_t0_switch_hex")

	# 3) Back to classic four on the same Main.
	if not _main.start_formal_match(_config(MapRules.CLASSIC_PLAINS, 40, 4)):
		print("[MapSwitchCapture] ERROR: classic return match failed to start")
		await _dispose_main()
		quit(4)
		return
	for i in range(45):
		await physics_frame
	await _check_state(MapRules.CLASSIC_PLAINS, 4, "classic_after", "m1_t0_switch_classic_after")

	# 4) Resize while on classic must not duplicate cards or lose references.
	_main._on_viewport_resized()
	for i in range(3):
		await process_frame
	await _check_state(MapRules.CLASSIC_PLAINS, 4, "classic_after_resize")

	print("[MapSwitchCapture] failures=%d" % _failures)
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
	await _dispose_main()
	quit(0 if _failures == 0 else 1)
