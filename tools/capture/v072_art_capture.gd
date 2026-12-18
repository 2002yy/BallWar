extends SceneTree

# V07-2 real-window art capture.
#
# Full mode (1920x1080): formal setup/map preview, all 8 formal maps at start
# and normal fire, key maps in command mode, high-fire-density classic,
# turret level/damage showcase (primary + auxiliary built/upgraded through the
# real Main entries), and fortress permanent/breakable/damaged walls.
#
# Usage:
#   CAPTURE_OUT=<dir> CAPTURE_TAG=v072_1080p BALLWAR_DISABLE_WINDOW_AUTOCONFIG=1 \
#     <godot> --path . --resolution 1920x1080 --script res://tools/capture/v072_art_capture.gd
#
# Presentation capture tool only: no production rule or balance is changed.

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
const SEED: int = 20505
const TARGET_TICK: int = 180

const ALL_MAPS := [
	MapRules.CLASSIC_PLAINS,
	MapRules.STRATEGIC_CROSSROADS,
	MapRules.FOUR_NATIONS,
	MapRules.HEXAGON_6,
	MapRules.OCTAGON_8,
	MapRules.CENTRAL_CITADEL,
	MapRules.BORDER_FACILITY,
	MapRules.BORDER_FORTRESS,
]
const COMMAND_MAPS := [
	MapRules.CLASSIC_PLAINS,
	MapRules.STRATEGIC_CROSSROADS,
	MapRules.FOUR_NATIONS,
	MapRules.OCTAGON_8,
	MapRules.CENTRAL_CITADEL,
]

var _main = null
var _out: String = ""
var _tag: String = "v072"
var _res: String = ""
var _metrics: Array = []
var _failures: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _config(map_id: String, play_mode: String = "command", human: int = 0) -> Dictionary:
	var fc: int = MapRules.faction_count(map_id)
	var controllers: Array = []
	var personalities: Array = []
	for f in range(fc):
		var kind: int = int(FactionAIState.Controller.AI)
		if play_mode == "command" and f == human:
			kind = int(FactionAIState.Controller.HUMAN)
		controllers.append(kind)
		personalities.append(f % 4)
	return FormalMatchConfigScript.make(
		play_mode, human if play_mode == "command" else -1, controllers, personalities, SEED,
		MapRules.default_grid_size(map_id), "elimination", 15, 0,
		int(FactionAIState.PROFILE_VERSION), 5, true, map_id, MapRules.DEFAULT_VERSION,
		MapRules.TERRITORY_CLASSIC, FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0, 0, 0.0, 0.0, 0.0, 0.0,
		FormalMatchConfigScript.GRAVITY_MODEL, 0, 1
	)


func _wait(n: int) -> void:
	for _i in range(n):
		await process_frame


func _shot(name: String) -> void:
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	var img: Image = root.get_texture().get_image()
	var err: int = img.save_png("%s/%s.png" % [_out, name])
	if err != OK:
		_failures += 1
		print("[V072Capture] FAIL shot %s err=%d" % [name, err])
	else:
		print("[V072Capture] shot %s ok" % name)


func _run_to_tick(target: int) -> int:
	paused = false
	var guard: int = 0
	while _main.match_tick < target and guard < 7200:
		guard += 1
		await physics_frame
	paused = true
	await process_frame
	return int(_main.match_tick)


func _new_main() -> void:
	if _main != null and is_instance_valid(_main):
		_main.queue_free()
		await _wait(3)
	_main = MAIN_SCENE.instantiate()
	_main.name = "V072CaptureProbe"
	root.add_child(_main)
	await _wait(8)
	if _main.audio_manager != null:
		_main.audio_manager.set_enabled(false)
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = SEED


func _start_match(map_id: String, mode: String, human: int = 0) -> bool:
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
	return _main.start_formal_match(_config(map_id, mode, human))


func _cleanup() -> void:
	if _main != null and is_instance_valid(_main):
		_main._cleanup_game_layer()
	paused = false
	await _wait(3)


func _hide_banner() -> void:
	var banner = _main._hud_ref("opening_banner")
	if banner != null and is_instance_valid(banner):
		banner.visible = false


func _record(entry: Dictionary) -> void:
	_metrics.append(entry)


func _run_formal_setup() -> void:
	_main._show_formal_setup()
	await _wait(4)
	await _shot("%s_formal_setup_classic" % _tag)
	var panel = _main._formal_setup_panel
	if panel != null and is_instance_valid(panel):
		var target_id: String = MapRules.STRATEGIC_CROSSROADS
		for i in range(panel._map_ids.size()):
			if str(panel._map_ids[i]) == target_id:
				panel._map_option.select(i)
				panel._on_map_selected(i)
				break
		await _wait(4)
		await _shot("%s_formal_setup_map_select" % _tag)
	_main._close_formal_setup()
	await _wait(3)


func _run_all_maps() -> void:
	for map_id in ALL_MAPS:
		if not _start_match(map_id, "spectate"):
			_failures += 1
			print("[V072Capture] FAIL start spectate %s" % map_id)
			continue
		await _wait(3)
		paused = true
		_hide_banner()
		await _shot("%s_start_%s" % [_tag, map_id])
		var tick: int = await _run_to_tick(TARGET_TICK)
		_hide_banner()
		await _shot("%s_spectate_%s" % [_tag, map_id])
		_record({"tag": _tag, "map_id": map_id, "mode": "spectate", "tick": tick,
			"wall_count": _wall_count(), "wall_types": _wall_types()})
		await _cleanup()

	for map_id in COMMAND_MAPS:
		if not _start_match(map_id, "command", 0):
			_failures += 1
			print("[V072Capture] FAIL start command %s" % map_id)
			continue
		await _wait(3)
		var tick: int = await _run_to_tick(TARGET_TICK)
		_hide_banner()
		var panel = _main.game_layer.get_node_or_null("PlayerCommandPanel") if _main.game_layer != null else null
		if panel != null:
			paused = false
			panel._refresh()
			paused = true
		await _shot("%s_command_%s" % [_tag, map_id])
		var view: Vector2 = _main._view_size
		var bf: Rect2 = _main._board_screen_rect()
		var factor: float = minf(float(root.size.x) / 1120.0, float(root.size.y) / 720.0)
		_record({"tag": _tag, "map_id": map_id, "mode": "command", "tick": tick,
			"battlefield_physical": snappedf(bf.size.x * factor, 0.1),
			"height_ratio": snappedf(bf.size.y / view.y, 0.0001)})
		await _cleanup()


func _wall_count() -> int:
	if _main == null or _main.runtime == null or _main.runtime.battlefield == null:
		return 0
	var terrain = _main.runtime.battlefield.fortress
	return int(terrain.wall_count()) if terrain != null else 0


func _wall_types() -> Array:
	var out: Array = []
	if _main == null or _main.runtime == null or _main.runtime.battlefield == null:
		return out
	var terrain = _main.runtime.battlefield.fortress
	if terrain == null:
		return out
	for i in range(terrain.wall_count()):
		out.append("breakable" if terrain.is_wall_breakable(i + 1) else "permanent")
	return out


func _run_high_fire() -> void:
	if not _start_match(MapRules.CLASSIC_PLAINS, "spectate"):
		_failures += 1
		return
	await _wait(3)
	paused = false
	var fs = _main.runtime.fire_system
	var granted: int = 0
	if fs != null:
		for f in range(int(_main.runtime.faction_count)):
			if fs.grant_initial_inventory(f, 900):
				granted += 1
			fs.set_reserve_target(f, 0)
		for f in range(int(_main.runtime.faction_count)):
			_main._request_fire_flood(f, int(FactionAIState.Controller.AI))
	var tick: int = await _run_to_tick(110)
	_hide_banner()
	# A few extra physics frames so the flood waves thicken before freezing.
	paused = false
	for _i in range(36):
		await physics_frame
	paused = true
	await process_frame
	await _shot("%s_high_fire_classic" % _tag)
	_record({"tag": _tag, "shot": "high_fire_classic", "tick": int(_main.match_tick),
		"granted_factions": granted, "bullets": int(_main.runtime.bullet_pool.get_active_count())})
	await _cleanup()


func _run_turret_levels_damage() -> void:
	if not _start_match(MapRules.CLASSIC_PLAINS, "command", 0):
		_failures += 1
		return
	await _wait(3)
	paused = false
	# Capture-only funding through the public initial-resource seam, then build
	# and upgrade through the real Main entry points.
	var dev = _main.runtime.development
	if dev != null:
		dev.apply_initial_resources(0, {"materials": 220, "reserve": 120, "fire_inventory": 0})
	_main.set_development_mode(0, int(DevelopmentState.Mode.CONSTRUCTION), int(FactionAIState.Controller.HUMAN))
	await process_frame
	# Pick a clearly separated legal site inside the human's territory so the
	# primary and secondary miniature pieces are both easy to inspect.
	var cell := Vector2i(-1, -1)
	for candidate in [Vector2i(11, 10), Vector2i(12, 9), Vector2i(10, 12), Vector2i(14, 8)]:
		if _main._construction_site_issue(0, candidate).is_empty():
			cell = candidate
			break
	if cell.x < 0:
		cell = _main._find_default_construction_cell(0)
	if cell.x < 0:
		cell = Vector2i(20, 20)
	var built: bool = _main._try_build_auxiliary(0, cell, int(FactionAIState.Controller.HUMAN))
	await process_frame
	# Primary -> III, auxiliary -> II (if the real build succeeded).
	var primary = _main.runtime.turrets.get(0, null)
	var primary_id: int = int(_main.runtime.turret_roster.id_of(primary)) if primary != null else 0
	var up1: Dictionary = _main.upgrade_turret(primary_id, 0, int(FactionAIState.Controller.HUMAN))
	var up2: Dictionary = _main.upgrade_turret(primary_id, 0, int(FactionAIState.Controller.HUMAN))
	var aux_id: int = int(dev.auxiliary_id(0)) if dev != null else 0
	var aux_level: int = 0
	if aux_id > 0:
		_main.set_development_mode(0, int(DevelopmentState.Mode.CONSTRUCTION), int(FactionAIState.Controller.HUMAN))
		dev.apply_initial_resources(0, {"materials": 40, "reserve": 0, "fire_inventory": 0})
		var up_aux: Dictionary = _main.upgrade_turret(aux_id, 0, int(FactionAIState.Controller.HUMAN))
		aux_level = int(up_aux.get("level", 0))
	if primary != null and is_instance_valid(primary):
		primary.take_damage(int(float(primary.max_health) * 0.55))
	var tick: int = await _run_to_tick(70)
	_hide_banner()
	await _shot("%s_turrets_levels_damage" % _tag)
	_record({"tag": _tag, "shot": "turrets_levels_damage", "tick": tick,
		"built": built, "primary_id": primary_id, "primary_up1": str(up1.get("ok", false)),
		"primary_up2": str(up2.get("ok", false)), "primary_level": int(primary.upgrade_level) if primary != null else -1,
		"aux_id": aux_id, "aux_level": aux_level})
	await _cleanup()


func _run_walls() -> void:
	if not _start_match(MapRules.STRATEGIC_CROSSROADS, "spectate"):
		_failures += 1
		return
	await _wait(3)
	paused = false
	var tick: int = await _run_to_tick(70)
	var terrain = _main.runtime.battlefield.fortress
	var renderer = _main.runtime.battlefield.fortress_renderer
	if renderer != null and is_instance_valid(renderer):
		renderer.process_mode = Node.PROCESS_MODE_ALWAYS
	var acted: Array = []
	if terrain != null:
		for wall_id in range(1, terrain.wall_count() + 1):
			if not terrain.is_wall_breakable(wall_id):
				continue
			# One visible damaged gate (HP 2), one critical gate (HP 1), one opened.
			if wall_id == 2:
				terrain.damage_wall(wall_id, 1)
				acted.append([wall_id, int(terrain.wall_hp(wall_id))])
			elif wall_id == 4:
				terrain.damage_wall(wall_id, 2)
				acted.append([wall_id, int(terrain.wall_hp(wall_id))])
			elif wall_id == 6:
				terrain.damage_wall(wall_id, 3)
				acted.append([wall_id, int(terrain.wall_hp(wall_id))])
	if renderer != null and is_instance_valid(renderer):
		renderer.queue_redraw()
	_hide_banner()
	paused = true
	await _wait(3)
	await _shot("%s_walls_crossroads_states" % _tag)
	_record({"tag": _tag, "shot": "walls_crossroads_states", "tick": tick,
		"walls": acted, "wall_types": _wall_types()})
	await _cleanup()


func _run_ui_states() -> void:
	if not _start_match(MapRules.CLASSIC_PLAINS, "command", 0):
		_failures += 1
		return
	await _wait(3)
	await _run_to_tick(90)
	_hide_banner()
	# Settings panel over the live battlefield.
	paused = false
	await process_frame
	_main._toggle_settings_panel()
	await _wait(2)
	paused = true
	await _shot("%s_settings_panel" % _tag)
	paused = false
	await process_frame
	_main._toggle_settings_panel()
	await _wait(1)
	# Pause overlay.
	_main._toggle_pause()
	await _wait(3)
	await _shot("%s_pause_overlay" % _tag)
	_main._toggle_pause()
	await _wait(2)
	paused = false
	await process_frame
	# War review page (read-only pause inside the page; close restores state).
	if bool(_main.open_war_review()):
		await _wait(3)
		await _shot("%s_war_review" % _tag)
		_main.close_war_review()
		await _wait(2)
	paused = false
	await _cleanup()


func _run_compact() -> void:
	if not _start_match(MapRules.CLASSIC_PLAINS, "command", 0):
		_failures += 1
		return
	await _wait(3)
	var tick: int = await _run_to_tick(TARGET_TICK)
	_hide_banner()
	var panel = _main.game_layer.get_node_or_null("PlayerCommandPanel") if _main.game_layer != null else null
	if panel != null:
		paused = false
		panel._refresh()
		paused = true
		await _shot("%s_command_classic_plains_%s" % [_tag, _res])
		if panel.is_compact_layout():
			panel._on_expand_pressed()
			paused = false
			panel._refresh()
			paused = true
			await _shot("%s_command_expanded_%s" % [_tag, _res])
	await _cleanup()
	if _start_match(MapRules.CLASSIC_PLAINS, "spectate"):
		await _wait(3)
		var tick2: int = await _run_to_tick(TARGET_TICK)
		_hide_banner()
		await _shot("%s_spectate_classic_plains_%s" % [_tag, _res])
		_record({"tag": _tag, "mode": "compact", "tick": tick2})
	await _cleanup()


func _run() -> void:
	_out = OS.get_environment("CAPTURE_OUT")
	if _out == "":
		_out = ProjectSettings.globalize_path("user://v072_capture")
	DirAccess.make_dir_recursive_absolute(_out)
	_tag = OS.get_environment("CAPTURE_TAG")
	if _tag == "":
		_tag = "v072"
	_res = "%dx%d" % [root.size.x, root.size.y]
	await _new_main()
	print("[V072Capture] tag=%s root=%s logical=%s" % [_tag, str(root.size), str(_main._view_size)])
	var mode: String = OS.get_environment("CAPTURE_MODE")
	if mode == "compact":
		await _run_compact()
	elif mode == "ui":
		await _run_ui_states()
	else:
		await _run_formal_setup()
		await _run_all_maps()
		await _run_high_fire()
		await _run_turret_levels_damage()
		await _run_walls()
		await _run_ui_states()
	var f := FileAccess.open("%s/%s_metrics.json" % [_out, _tag], FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"tag": _tag, "root": [root.size.x, root.size.y], "metrics": _metrics}, "  "))
		f.close()
	print("[V072Capture] done tag=%s failures=%d" % [_tag, _failures])
	quit(0 if _failures == 0 else 1)
