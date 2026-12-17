extends SceneTree

# V07-1 real-window capture: default player command UI, military tab, diplomacy
# incoming proposal, enemy detail, spectate and compact layouts. Same map/seed/
# tick as V07-0 capture (seed 20505, tick 180) for direct A/B comparison.
# Usage: CAPTURE_OUT=<dir> CAPTURE_TAG=v071_1080p BALLWAR_DISABLE_WINDOW_AUTOCONFIG=1 \
#   <godot> --path . --resolution 1920x1080 --script res://tools/capture/v071_ui_capture.gd

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
const SEED: int = 20505
const TARGET_TICK: int = 180
const MAPS := [
	MapRules.CLASSIC_PLAINS,
	MapRules.HEXAGON_6,
	MapRules.OCTAGON_8,
	MapRules.CENTRAL_CITADEL,
]

var _main = null
var _out: String = ""
var _tag: String = "v071"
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
	print("[V071Capture] shot %s %s" % [name, "ok" if err == OK else "FAIL %d" % err])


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
	_main.name = "V071CaptureProbe"
	root.add_child(_main)
	await _wait(8)
	if _main.audio_manager != null:
		_main.audio_manager.set_enabled(false)
	_main.selected_palette_name = str(GameConfig.get_palette_names()[0])
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = SEED


func _start_match(map_id: String, mode: String) -> bool:
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
	return _main.start_formal_match(_config(map_id, mode, 0))


func _panel():
	if _main == null or _main.game_layer == null:
		return null
	return _main.game_layer.get_node_or_null("PlayerCommandPanel")


func _measure(map_id: String, mode: String, tick: int) -> void:
	var view: Vector2 = _main._view_size
	var layout: Dictionary = _main.runtime.current_layout
	var bf: Rect2 = _main._board_screen_rect()
	var factor: float = minf(float(root.size.x) / 1120.0, float(root.size.y) / 720.0)
	var panel = _panel()
	var legacy = _main.game_layer.get_node_or_null("FormalMatchPanel")
	var legacy_alpha: float = -1.0
	if legacy != null and is_instance_valid(legacy):
		var c = legacy.get("_panel_container")
		if c != null and is_instance_valid(c):
			legacy_alpha = c.modulate.a
	var entry := {
		"tag": _tag, "map_id": map_id, "mode": mode, "tick": tick,
		"window": [root.size.x, root.size.y], "logical_view": [view.x, view.y],
		"battlefield_logical": [bf.position.x, bf.position.y, bf.size.x, bf.size.y],
		"battlefield_physical": snappedf(bf.size.x * factor, 0.1),
		"height_ratio": snappedf(bf.size.y / view.y, 0.0001),
		"legacy_panel_alpha": legacy_alpha,
		"has_player_panel": panel != null and is_instance_valid(panel),
		"compact": bool(panel.is_compact_layout()) if panel != null and is_instance_valid(panel) else null,
		"expanded": bool(panel.is_expanded()) if panel != null and is_instance_valid(panel) else null,
		"fps_visible": bool(_main._hud_ref("fps_label").visible) if _main._hud_ref("fps_label") != null else false,
		"event_log_visible": bool(_main._hud_ref("event_log_label").visible) if _main._hud_ref("event_log_label") != null else false,
	}
	if panel != null and is_instance_valid(panel):
		var cp = panel.get("_command_panel")
		var qb = panel.get("_quick_bar")
		if cp != null and is_instance_valid(cp):
			entry["command_panel_rect"] = [cp.position.x, cp.position.y, cp.size.x, cp.size.y, cp.visible]
		if qb != null and is_instance_valid(qb):
			entry["quick_bar_rect"] = [qb.position.x, qb.position.y, qb.size.x, qb.size.y, qb.visible]
	_metrics.append(entry)


func _write_metrics() -> void:
	var f := FileAccess.open("%s/%s_metrics.json" % [_out, _tag], FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"tag": _tag, "root": [root.size.x, root.size.y], "metrics": _metrics}, "  "))
		f.close()


func _run_compact() -> void:
	# 720p / 16:10 compact desktop: bottom quick command bar + on-demand detail.
	if _start_match(MapRules.CLASSIC_PLAINS, "command"):
		await _wait(3)
		var tick: int = await _run_to_tick(TARGET_TICK)
		var panel = _panel()
		if panel != null:
			paused = false
			panel._refresh()
			paused = true
			_measure(MapRules.CLASSIC_PLAINS, "command", tick)
			await _shot("%s_command_classic_plains_%s" % [_tag, _res])
			if panel.is_compact_layout():
				panel._on_expand_pressed()
				paused = false
				panel._refresh()
				paused = true
				_metrics.append({"tag": _tag, "shot": "compact_expanded", "compact": panel.is_compact_layout(), "expanded": panel.is_expanded()})
				await _shot("%s_command_expanded_%s" % [_tag, _res])
		_main._cleanup_game_layer()
		paused = false
		await _wait(3)
	if _start_match(MapRules.CLASSIC_PLAINS, "spectate"):
		await _wait(3)
		var tick2: int = await _run_to_tick(TARGET_TICK)
		_measure(MapRules.CLASSIC_PLAINS, "spectate", tick2)
		await _shot("%s_spectate_classic_plains_%s" % [_tag, _res])
		_main._cleanup_game_layer()
		paused = false
		await _wait(3)
	_write_metrics()
	print("[V071Capture] done tag=%s failures=%d" % [_tag, _failures])
	quit(0 if _failures == 0 else 1)


func _run() -> void:
	_out = OS.get_environment("CAPTURE_OUT")
	if _out == "":
		_out = ProjectSettings.globalize_path("user://v071_capture")
	DirAccess.make_dir_recursive_absolute(_out)
	_tag = OS.get_environment("CAPTURE_TAG")
	if _tag == "":
		_tag = "v071"
	_res = "%dx%d" % [root.size.x, root.size.y]
	await _new_main()
	print("[V071Capture] tag=%s root=%s logical=%s" % [_tag, str(root.size), str(_main._view_size)])
	if OS.get_environment("CAPTURE_COMPACT") == "1":
		await _run_compact()
		return

	# --- Command mode: 4 representative maps, default player UI -------------
	for map_id in MAPS:
		if not _start_match(map_id, "command"):
			_failures += 1
			print("[V071Capture] FAIL start command %s" % map_id)
			continue
		await _wait(3)
		var tick: int = await _run_to_tick(TARGET_TICK)
		# Refresh the UI while the tree is unpaused so real availability/reasons
		# are shown, then re-pause before the frame capture (no tick advances).
		var panel0 = _panel()
		if panel0 != null:
			paused = false
			panel0._refresh()
			panel0._refit_popup()
			paused = true
		_measure(map_id, "command", tick)
		await _shot("%s_command_%s_%s" % [_tag, map_id, _res])
		_main._cleanup_game_layer()
		paused = false
		await _wait(3)

	# --- Spectate mode: same map/seed/tick as V07-0 A/B capture ------------
	for map_id in MAPS:
		if not _start_match(map_id, "spectate"):
			_failures += 1
			print("[V071Capture] FAIL start spectate %s" % map_id)
			continue
		await _wait(3)
		var tick: int = await _run_to_tick(TARGET_TICK)
		_measure(map_id, "spectate", tick)
		await _shot("%s_spectate_%s_%s" % [_tag, map_id, _res])
		_main._cleanup_game_layer()
		paused = false
		await _wait(3)

	# --- Interactive showcases on classic_plains command --------------------
	if _start_match(MapRules.CLASSIC_PLAINS, "command"):
		await _wait(3)
		var tick: int = await _run_to_tick(120)
		var panel = _panel()
		if panel != null:
			paused = false
			await process_frame
			panel._select_tab("military")
			panel._refresh()
			paused = true
			await _shot("%s_military_%s" % [_tag, _res])
			_metrics.append({"tag": _tag, "shot": "military", "tick": tick})
			# Incoming diplomacy proposal: AI faction 1 proposes to human 0.
			paused = false
			await process_frame
			panel._select_tab("diplomacy")
			panel._refresh()
			paused = true
			await _shot("%s_diplomacy_%s" % [_tag, _res])
			paused = false
			await process_frame
			var prop: Dictionary = _main.propose_alliance(1, 0, int(FactionAIState.Controller.AI))
			panel._refresh()
			await _wait(2)
			panel._on_incoming_pressed()
			panel._refresh()
			paused = true
			await _shot("%s_incoming_proposal_%s" % [_tag, _res])
			_metrics.append({"tag": _tag, "shot": "incoming_proposal", "propose_result": str(prop.get("ok", false)), "button_visible": bool(panel._incoming_btn.visible)})
			# Enemy detail popup from top faction card click path.
			paused = false
			await process_frame
			panel._on_tab_pressed("develop")
			_main._on_hud_faction_card_clicked(1)
			panel._refresh()
			paused = true
			await _shot("%s_enemy_detail_%s" % [_tag, _res])
			panel.close_faction_popup()
		_main._cleanup_game_layer()
		paused = false
		await _wait(3)

	var f := FileAccess.open("%s/%s_metrics.json" % [_out, _tag], FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"tag": _tag, "root": [root.size.x, root.size.y], "metrics": _metrics}, "  "))
		f.close()
	print("[V071Capture] done tag=%s failures=%d" % [_tag, _failures])
	quit(0 if _failures == 0 else 1)
