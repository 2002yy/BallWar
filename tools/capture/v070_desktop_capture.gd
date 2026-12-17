extends SceneTree

# V07-0 T5 real-window capture (compatible with pre-V07-0 main for A/B shots).
# Usage:
#   CAPTURE_OUT=<dir> CAPTURE_TAG=new_1080p <godot> --path . --resolution 1920x1080 \
#     --script res://tools/capture/v070_desktop_capture.gd
# Set BALLWAR_DISABLE_WINDOW_AUTOCONFIG=1 so the probe keeps the requested size.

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
var _out_dir: String = ""
var _tag: String = "new"
var _res_label: String = ""
var _all_metrics: Array = []
var _failures: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _config(map_id: String) -> Dictionary:
	var fc: int = MapRules.faction_count(map_id)
	var controllers: Array = []
	var personalities: Array = []
	for f in range(fc):
		controllers.append(int(FactionAIState.Controller.AI))
		personalities.append(f % 4)
	return FormalMatchConfigScript.make(
		"spectate", -1, controllers, personalities, SEED,
		MapRules.default_grid_size(map_id), "elimination", 15, 0,
		int(FactionAIState.PROFILE_VERSION), 5, true, map_id, MapRules.DEFAULT_VERSION,
		MapRules.TERRITORY_CLASSIC, FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0, 0, 0.0, 0.0, 0.0, 0.0,
		FormalMatchConfigScript.GRAVITY_MODEL, 0, 1
	)


func _wait_frames(count: int) -> void:
	for _i in range(count):
		await process_frame


func _shot(name: String) -> bool:
	await RenderingServer.frame_post_draw
	var img: Image = root.get_texture().get_image()
	var err: int = img.save_png("%s/%s.png" % [_out_dir, name])
	if err != OK:
		_failures += 1
	print("[V070Capture] shot %s %s" % [name, "ok" if err == OK else "FAIL %d" % err])
	return err == OK


func _rect_of(control) -> Array:
	if control == null or not is_instance_valid(control):
		return []
	return [control.position.x, control.position.y, control.size.x, control.size.y]


func _overlaps(a: Array, b: Array) -> bool:
	if a.size() < 4 or b.size() < 4:
		return false
	var ra := Rect2(a[0], a[1], a[2], a[3])
	var rb := Rect2(b[0], b[1], b[2], b[3])
	return ra.intersects(rb)


func _inside_view(a: Array, view: Vector2, eps: float = 1.0) -> bool:
	if a.size() < 4:
		return true
	return a[0] >= -eps and a[1] >= -eps and a[0] + a[2] <= view.x + eps and a[1] + a[3] <= view.y + eps


func _measure(map_id: String, tick_reached: int) -> Dictionary:
	var view: Vector2 = _main._view_size
	var layout: Dictionary = _main.runtime.current_layout
	var hud_canvas = _main.runtime.hud_ref("ui_canvas")
	var bf: Rect2 = _main._board_screen_rect()
	var factor: float = minf(float(root.size.x) / 1120.0, float(root.size.y) / 720.0)
	var bf_phys := Vector2(bf.size.x * factor, bf.size.y * factor)
	var top_panel := _rect_of(hud_canvas.top_panel)
	var settings_btn := _rect_of(hud_canvas.settings_button)
	var pause_btn := _rect_of(hud_canvas.pause_button)
	var exit_btn := _rect_of(hud_canvas.exit_button)
	var event_label := _rect_of(hud_canvas.event_label)
	var fps_label := _rect_of(hud_canvas.fps_label)
	var event_log := _rect_of(hud_canvas.event_log_label)
	var event_toggle := _rect_of(hud_canvas.event_log_toggle_btn)
	var settings_panel := _rect_of(hud_canvas.settings_panel)
	var cmd_panel = _main.game_layer.get_node_or_null("FormalMatchPanel")
	var cmd_toggle := []
	if cmd_panel != null and is_instance_valid(cmd_panel):
		cmd_toggle = _rect_of(cmd_panel.get("_panel_toggle_button"))
	var chamber_rects: Array = []
	for rect in _main._chamber_screen_rects():
		chamber_rects.append([rect.position.x, rect.position.y, rect.size.x, rect.size.y])
	var button_rects: Array = []
	var buttons: Dictionary = _main._ui_runtime_ref("add_ball_buttons", {})
	for fid in buttons.keys():
		button_rects.append(_rect_of(buttons[fid]))
	var bf_arr := [bf.position.x, bf.position.y, bf.size.x, bf.size.y]
	var issues: Array = []
	var all_rects := {
		"top_panel": top_panel,
		"settings_button": settings_btn,
		"pause_button": pause_btn,
		"exit_button": exit_btn,
		"event_label": event_label,
		"fps_label": fps_label,
		"event_log": event_log,
		"event_toggle": event_toggle,
		"settings_panel": settings_panel,
		"command_toggle": cmd_toggle,
		"battlefield": bf_arr,
	}
	for key in all_rects.keys():
		if not _inside_view(all_rects[key], view, 1.0):
			issues.append("%s outside view %s" % [key, str(all_rects[key])])
	for i in range(chamber_rects.size()):
		if not _inside_view(chamber_rects[i], view, 1.0):
			issues.append("chamber %d outside view" % i)
		if _overlaps(chamber_rects[i], bf_arr):
			issues.append("chamber %d overlaps battlefield" % i)
		if _overlaps(chamber_rects[i], top_panel):
			issues.append("chamber %d overlaps top panel" % i)
	for i in range(button_rects.size()):
		if not _inside_view(button_rects[i], view, 1.0):
			issues.append("add_ball %d outside view" % i)
		if _overlaps(button_rects[i], bf_arr):
			issues.append("add_ball %d overlaps battlefield" % i)
		for j in range(chamber_rects.size()):
			if _overlaps(button_rects[i], chamber_rects[j]):
				issues.append("add_ball %d overlaps chamber %d" % [i, j])
	for side_key in ["settings_button", "pause_button", "exit_button"]:
		var sr: Array = all_rects[side_key]
		if _overlaps(sr, top_panel):
			issues.append("%s overlaps top panel" % side_key)
		if _overlaps(sr, bf_arr):
			issues.append("%s overlaps battlefield" % side_key)
		for i in range(chamber_rects.size()):
			if _overlaps(sr, chamber_rects[i]):
				issues.append("%s overlaps chamber %d" % [side_key, i])
		for i in range(button_rects.size()):
			if _overlaps(sr, button_rects[i]):
				issues.append("%s overlaps add_ball %d" % [side_key, i])
	if _overlaps(event_log, bf_arr):
		issues.append("event_log overlaps battlefield")
	if _overlaps(event_log, top_panel):
		issues.append("event_log overlaps top panel")
	for i in range(chamber_rects.size()):
		if _overlaps(event_log, chamber_rects[i]):
			issues.append("event_log overlaps chamber %d" % i)
	for i in range(button_rects.size()):
		if _overlaps(event_log, button_rects[i]):
			issues.append("event_log overlaps add_ball %d" % i)
	if _overlaps(event_log, event_label) or _overlaps(event_log, fps_label):
		issues.append("event_log overlaps bottom feedback rows")
	if _overlaps(event_label, fps_label):
		issues.append("bottom feedback rows overlap each other")
	if cmd_toggle.size() >= 4:
		if not _inside_view(cmd_toggle, view, 1.0):
			issues.append("command toggle outside view")
		if _overlaps(cmd_toggle, top_panel):
			issues.append("command toggle overlaps top panel")
		if _overlaps(cmd_toggle, bf_arr):
			issues.append("command toggle overlaps battlefield")
		for i in range(chamber_rects.size()):
			if _overlaps(cmd_toggle, chamber_rects[i]):
				issues.append("command toggle overlaps chamber %d" % i)
		for i in range(button_rects.size()):
			if _overlaps(cmd_toggle, button_rects[i]):
				issues.append("command toggle overlaps add_ball %d" % i)
		for side_key in ["settings_button", "pause_button", "exit_button"]:
			if _overlaps(cmd_toggle, all_rects[side_key]):
				issues.append("command toggle overlaps %s" % side_key)
	var regions: Dictionary = layout.get("regions", {})
	var command_rect_arr: Array = []
	if regions.has("player_command_rect"):
		var cr: Rect2 = regions["player_command_rect"]
		command_rect_arr = [cr.position.x, cr.position.y, cr.size.x, cr.size.y]
		if not _inside_view(command_rect_arr, view, 1.0):
			issues.append("player command reserve outside view")
		if _overlaps(event_log, command_rect_arr):
			issues.append("event_log overlaps player command reserve")
	var metrics := {
		"tag": _tag,
		"map_id": map_id,
		"grid_size": int(_main._runtime_grid_size()),
		"faction_count": int(_main.runtime.faction_count),
		"seed": SEED,
		"tick": tick_reached,
		"match_tick": int(_main.match_tick),
		"elapsed": snappedf(float(_main.game_elapsed_time), 0.001),
		"window_size": [root.size.x, root.size.y],
		"logical_view": [view.x, view.y],
		"physical_scale": snappedf(factor, 0.0001),
		"battlefield_logical_rect": [bf.position.x, bf.position.y, bf.size.x, bf.size.y],
		"battlefield_physical_size": [snappedf(bf_phys.x, 0.1), snappedf(bf_phys.y, 0.1)],
		"battlefield_height_ratio": snappedf(bf.size.y / view.y, 0.0001),
		"top_panel": top_panel,
		"settings_button": settings_btn,
		"pause_button": pause_btn,
		"exit_button": exit_btn,
		"event_label": event_label,
		"fps_label": fps_label,
		"event_log": event_log,
		"command_toggle": cmd_toggle,
		"chamber_rects": chamber_rects,
		"button_rects": button_rects,
		"player_command_rect": command_rect_arr,
		"issues": issues,
	}
	return metrics


func _run() -> void:
	_out_dir = OS.get_environment("CAPTURE_OUT")
	if _out_dir == "":
		_out_dir = ProjectSettings.globalize_path("user://v070_capture")
	DirAccess.make_dir_recursive_absolute(_out_dir)
	_tag = OS.get_environment("CAPTURE_TAG")
	if _tag == "":
		_tag = "new"
	_res_label = "%dx%d" % [root.size.x, root.size.y]
	_main = MAIN_SCENE.instantiate()
	_main.name = "V070CaptureProbe"
	root.add_child(_main)
	await _wait_frames(8)
	if _main.audio_manager != null:
		_main.audio_manager.set_enabled(false)
	_main.selected_palette_name = str(GameConfig.get_palette_names()[0])
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = SEED
	print("[V070Capture] tag=%s root=%s logical_view=%s" % [_tag, str(root.size), str(_main._view_size)])
	for map_id in MAPS:
		SaveFlowController._remove_if_exists(_main._get_save_path(5))
		var started: bool = _main.start_formal_match(_config(map_id))
		if not started:
			_failures += 1
			print("[V070Capture] FAIL start %s" % map_id)
			continue
		await process_frame
		# Collapse the spectate command sheet so the comparison frame shows the
		# actual board, chambers, HUD and feedback regions (same in old/new).
		var cmd_panel = _main.game_layer.get_node_or_null("FormalMatchPanel")
		if cmd_panel != null and is_instance_valid(cmd_panel) and cmd_panel.has_method("_toggle_panel_visibility"):
			if not bool(cmd_panel.get("_panel_collapsed")):
				cmd_panel._toggle_panel_visibility()
			await process_frame
		paused = false
		var guard: int = 0
		while _main.match_tick < TARGET_TICK and guard < 7200:
			guard += 1
			await physics_frame
		paused = true
		await process_frame
		await process_frame
		var tick_reached: int = int(_main.match_tick)
		var metrics: Dictionary = _measure(map_id, tick_reached)
		_all_metrics.append(metrics)
		var shot_name: String = "%s_%s_%s" % [_tag, map_id, _res_label]
		await _shot(shot_name)
		print("[V070Capture] %s tick=%d bf_logical=%.1fx%.1f bf_physical=%.1fx%.1fx ratio=%.3f issues=%s" % [
			map_id, tick_reached, metrics["battlefield_logical_rect"][2], metrics["battlefield_logical_rect"][3],
			metrics["battlefield_physical_size"][0], metrics["battlefield_physical_size"][1],
			metrics["battlefield_height_ratio"], str(metrics["issues"]),
		])
		_main._cleanup_game_layer()
		paused = false
		await _wait_frames(3)
	var report_path: String = "%s/%s_metrics.json" % [_out_dir, _tag]
	var file := FileAccess.open(report_path, FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify({"tag": _tag, "root": [root.size.x, root.size.y], "metrics": _all_metrics}, "  "))
		file.close()
	print("[V070Capture] done tag=%s failures=%d" % [_tag, _failures])
	quit(0 if _failures == 0 else 1)
