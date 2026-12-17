extends SceneTree

# V07-0 real-window probe: display modes (windowed / maximized / borderless
# fullscreen), DPI/work-area clamping, live resize of menu, formal setup,
# gameplay HUD/buttons/panel/settings/pause overlay, and simulation state
# consistency across every window change. Run with a real display:
#   CAPTURE_OUT=<dir> BALLWAR_DISABLE_WINDOW_AUTOCONFIG=1 <godot> --path . \
#     --resolution 1280x720 --script res://tools/capture/v070_window_probe.gd

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
const SEED: int = 20505
const TARGET_TICK: int = 60

var _main = null
var _out_dir: String = ""
var _failures: int = 0
var _checks: int = 0
var _report: Dictionary = {"checks": 0, "failures": [], "window_sizes": [], "display_modes": [], "shots": []}


func _initialize() -> void:
	call_deferred("_run")


func _check(cond: bool, label: String) -> void:
	_checks += 1
	if not cond:
		_failures += 1
		_report["failures"].append(label)
		print("[V070Probe] FAIL: %s" % label)
	else:
		print("[V070Probe] ok: %s" % label)


func _config() -> Dictionary:
	return FormalMatchConfigScript.make(
		"spectate", -1, [2, 2, 2, 2], [0, 1, 2, 3], SEED, 40,
		"elimination", 15, 0, int(FactionAIState.PROFILE_VERSION), 5, true,
		MapRules.CLASSIC_PLAINS, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0, 0, 0.0, 0.0, 0.0, 0.0,
		FormalMatchConfigScript.GRAVITY_MODEL, 0, 1
	)


func _wait_frames(count: int) -> void:
	for _i in range(count):
		await process_frame


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img: Image = root.get_texture().get_image()
	var err: int = img.save_png("%s/%s.png" % [_out_dir, name])
	if err == OK:
		_report["shots"].append(name)
	else:
		_check(false, "screenshot %s failed error=%d" % [name, err])
		print("[V070Probe] shot %s ok" % name)


func _logical_view_for_root() -> Vector2:
	var factor: float = minf(float(root.size.x) / 1120.0, float(root.size.y) / 720.0)
	return Vector2(maxf(1120.0, float(root.size.x) / factor), maxf(720.0, float(root.size.y) / factor))


func _set_real_window(size: Vector2i) -> void:
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_position(Vector2i(0, 0))
	DisplayServer.window_set_size(size)
	for _i in range(20):
		await process_frame
		if root.size == size and _main != null and _main._view_size.is_equal_approx(_logical_view_for_root()):
			break
	await _wait_frames(3)


func _rect_inside(rect: Rect2, view: Vector2, eps: float = 1.5) -> bool:
	return rect.position.x >= -eps and rect.position.y >= -eps and rect.end.x <= view.x + eps and rect.end.y <= view.y + eps


func _state_snapshot() -> Dictionary:
	var rt = _main.runtime
	var snap := {
		"tick": int(_main.match_tick),
		"elapsed": float(_main.game_elapsed_time),
		"owners": JSON.stringify(rt.battlefield.owners),
		"bullet_count": int(rt.bullet_pool.get_active_count()),
		"inventory": rt.fire_system.inventory.duplicate() if rt.fire_system != null else [],
		"chamber_balls": {},
		"bullet": {},
	}
	for fid in rt.chambers.keys():
		snap["chamber_balls"][int(fid)] = rt.chambers[fid].balls.size()
	var bullets: Array = rt.bullet_pool.get_active_bullets()
	if not bullets.is_empty():
		var b = bullets[0]
		snap["bullet"] = {
			"id": b.get_instance_id(),
			"pos": b.global_position,
			"dir": b.direction,
			"trail": b.trail_points.duplicate(),
		}
	return snap


func _state_equal(a: Dictionary, b: Dictionary) -> bool:
	if int(a.get("tick", -1)) != int(b.get("tick", -2)):
		return false
	if absf(float(a.get("elapsed", 0.0)) - float(b.get("elapsed", 1.0))) > 0.000001:
		return false
	if str(a.get("owners", "")) != str(b.get("owners", "x")):
		return false
	if int(a.get("bullet_count", -1)) != int(b.get("bullet_count", -2)):
		return false
	if a.get("inventory", []) != b.get("inventory", [-1]):
		return false
	if a.get("chamber_balls", {}) != b.get("chamber_balls", {"x": -1}):
		return false
	var ba: Dictionary = a.get("bullet", {})
	var bb: Dictionary = b.get("bullet", {})
	if ba.is_empty() != bb.is_empty():
		return false
	if not ba.is_empty():
		if int(ba["id"]) != int(bb["id"]):
			return false
		if not (ba["pos"] as Vector2).is_equal_approx(bb["pos"] as Vector2):
			return false
		if not (ba["dir"] as Vector2).is_equal_approx(bb["dir"] as Vector2):
			return false
		if ba["trail"] != bb["trail"]:
			return false
	return true


func _verify_runtime_layout(tag: String, ids: Dictionary, connections: Dictionary, expect_settings_open: bool = true) -> Dictionary:
	var view: Vector2 = _main._view_size
	var layout: Dictionary = _main.runtime.current_layout
	var regions: Dictionary = layout.get("regions", {})
	var info := {"tag": tag, "root": [root.size.x, root.size.y], "logical_view": [view.x, view.y]}
	var field_region: Rect2 = regions.get("battlefield_region_rect", Rect2())
	var bf: Rect2 = _main._board_screen_rect()
	_check(field_region.grow(0.6).encloses(bf), "%s board inside battlefield region" % tag)
	_check(regions.get("top_status_rect", Rect2()).end.y <= field_region.position.y + 0.1, "%s top status band above battlefield region" % tag)
	_check(field_region.end.y <= regions.get("bottom_feedback_rect", Rect2()).position.y + 0.1, "%s bottom feedback band below battlefield region" % tag)
	var hud_canvas = _main._hud_ref("ui_canvas")
	var settings_panel = hud_canvas.settings_panel
	if expect_settings_open:
		_check(settings_panel.visible, "%s settings panel remains open" % tag)
	_check(_rect_inside(Rect2(settings_panel.position, settings_panel.size), view, 2.0), "%s settings panel inside view" % tag)
	var pause_overlay: Control = hud_canvas.pause_overlay
	_check(pause_overlay.size.is_equal_approx(view), "%s pause overlay covers view" % tag)
	var pause_panel: Control = hud_canvas.pause_panel
	if pause_overlay.visible:
		var pp_rect := Rect2(pause_panel.position, pause_panel.size)
		_check(_rect_inside(pp_rect, view, 2.0), "%s pause panel inside view" % tag)
	var game_layer = _main.game_layer
	var layers: int = 0
	var button_count: int = 0
	for child in game_layer.get_children():
		if child is CanvasLayer and str(child.name).begins_with("ControlButtons"):
			layers += 1
	_check(layers == 1, "%s exactly one ControlButtons layer" % tag)
	var buttons: Dictionary = _main._ui_runtime_ref("add_ball_buttons", {})
	for fid in buttons.keys():
		button_count += 1
		_check(buttons[fid].get_instance_id() == int(ids["buttons"].get(int(fid), -1)), "%s button %d identity stable" % [tag, int(fid)])
		_check(buttons[fid].pressed.get_connections().size() == 1, "%s button %d single pressed connection" % [tag, int(fid)])
		var br := Rect2(buttons[fid].position, buttons[fid].size)
		_check(_rect_inside(br, view, 1.5), "%s button %d inside view" % [tag, int(fid)])
	_check(button_count == ids["button_count"], "%s button count stable (%d)" % [tag, button_count])
	_check(hud_canvas.get_instance_id() == int(ids["hud"]), "%s HUD identity stable" % tag)
	_check(hud_canvas.top_panel.get_instance_id() == int(ids["top_panel"]), "%s top panel identity stable" % tag)
	_check(hud_canvas.event_log_label.get_instance_id() == int(ids["event_log"]), "%s event log label identity stable" % tag)
	_check(hud_canvas.settings_button.pressed.get_connections().size() == int(connections["settings"]), "%s settings button no duplicate connections" % tag)
	_check(hud_canvas.exit_button.pressed.get_connections().size() == int(connections["exit"]), "%s exit button no duplicate connections" % tag)
	_check(hud_canvas.settings_button.get_instance_id() == int(ids["settings_button"]), "%s settings button identity stable" % tag)
	_check(hud_canvas.pause_button.get_instance_id() == int(ids["pause_button"]), "%s pause button identity stable" % tag)
	_check(hud_canvas.exit_button.get_instance_id() == int(ids["exit_button"]), "%s exit button identity stable" % tag)
	_check(_main.runtime.event_view != null and is_instance_valid(_main.runtime.event_view) and _main.runtime.event_view.size.is_equal_approx(view), "%s event view resized with view" % tag)
	var cmd_panel = game_layer.get_node_or_null("FormalMatchPanel")
	if cmd_panel != null and is_instance_valid(cmd_panel):
		var cmd_container = cmd_panel.get("_panel_container")
		var cmd_toggle = cmd_panel.get("_panel_toggle_button")
		if cmd_toggle != null and is_instance_valid(cmd_toggle):
			var tr := Rect2(cmd_toggle.position, cmd_toggle.size)
			_check(_rect_inside(tr, view, 1.5), "%s command toggle inside view" % tag)
			_check(not tr.intersects(Rect2(hud_canvas.top_panel.position, hud_canvas.top_panel.size)), "%s command toggle clear of top status panel" % tag)
			_check(not tr.intersects(bf), "%s command toggle clear of battlefield" % tag)
		if cmd_container != null and is_instance_valid(cmd_container):
			var cr := Rect2(cmd_container.position, cmd_container.size)
			_check(_rect_inside(cr, view, 2.0), "%s command panel container inside view" % tag)
	info["battlefield_logical"] = [bf.position.x, bf.position.y, bf.size.x, bf.size.y]
	info["settings_panel"] = [settings_panel.position.x, settings_panel.position.y, settings_panel.size.x, settings_panel.size.y]
	_report["window_sizes"].append(info)
	return info


func _run() -> void:
	_out_dir = OS.get_environment("CAPTURE_OUT")
	if _out_dir == "":
		_out_dir = ProjectSettings.globalize_path("user://v070_probe")
	DirAccess.make_dir_recursive_absolute(_out_dir)
	print("[V070Probe] screen=%s usable=%s scale=%.2f initial_root=%s" % [
		str(DisplayServer.screen_get_size()), str(DisplayServer.screen_get_usable_rect()),
		float(DisplayServer.screen_get_scale(DisplayServer.window_get_current_screen())), str(root.size),
	])
	_main = MAIN_SCENE.instantiate()
	_main.name = "V070WindowProbeMain"
	root.add_child(_main)
	await _wait_frames(8)
	if _main.audio_manager != null:
		_main.audio_manager.set_enabled(false)
	_main.selected_palette_name = str(GameConfig.get_palette_names()[0])
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = SEED
	await _set_real_window(Vector2i(1280, 720))

	# --- Menu live resize in a real window -----------------------------------
	var menu_layer = _main.menu_layer
	var menu_ids := {
		"buttons": {},
		"button_count": 0,
		"hud": 0,
		"top_panel": 0,
		"event_log": 0,
		"settings_button": 0,
		"pause_button": 0,
		"exit_button": 0,
	}
	_check(menu_layer != null and is_instance_valid(menu_layer), "menu exists at start")
	_check(_rect_inside(Rect2(menu_layer.root_panel.position, menu_layer.root_panel.size), _main._view_size, 2.0), "menu fits 1280x720 real window")
	await _shot("v070_probe_menu_1280x720")
	await _set_real_window(Vector2i(1600, 900))
	_check(root.size == Vector2i(1600, 900), "real window resized to 1600x900")
	_check(_main.menu_layer == menu_layer, "menu layer survives menu resize")
	_check(_rect_inside(Rect2(menu_layer.root_panel.position, menu_layer.root_panel.size), _main._view_size, 2.0), "menu refit inside 1600x900")
	await _shot("v070_probe_menu_1600x900")

	# --- Formal setup overlay resize -----------------------------------------
	await _set_real_window(Vector2i(1280, 720))
	_main._show_formal_setup()
	await _wait_frames(3)
	var setup = _main._formal_setup_panel
	_check(setup != null and is_instance_valid(setup), "formal setup opens")
	_check(_rect_inside(Rect2(setup._panel.position, setup._panel.size), _main._view_size, 2.0), "formal setup fits 1280x720")
	await _shot("v070_probe_formal_setup_1280x720")
	await _set_real_window(Vector2i(1920, 1080))
	_check(root.size == Vector2i(1920, 1080), "real window resized to 1920x1080")
	_check(_main._formal_setup_panel == setup, "formal setup survives real resize without rebuild")
	_check(_rect_inside(Rect2(setup._panel.position, setup._panel.size), _main._view_size, 2.0), "formal setup refit inside 1920x1080")
	await _shot("v070_probe_formal_setup_1920x1080")
	_main._close_formal_setup()
	await _wait_frames(2)
	_check(_main.menu_layer == menu_layer and menu_layer.visible, "closing formal setup restores same menu layer")

	# --- Start a formal match and exercise running-window resizes ------------
	await _set_real_window(Vector2i(1280, 720))
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
	var started: bool = _main.start_formal_match(_config())
	_check(started, "formal match starts in real window probe")
	await _wait_frames(4)
	var hud_canvas = _main._hud_ref("ui_canvas")
	var buttons: Dictionary = _main._ui_runtime_ref("add_ball_buttons", {})
	var ids := {
		"buttons": {},
		"button_count": buttons.size(),
		"hud": hud_canvas.get_instance_id(),
		"top_panel": hud_canvas.top_panel.get_instance_id(),
		"event_log": hud_canvas.event_log_label.get_instance_id() if hud_canvas.event_log_label != null else 0,
		"settings_button": hud_canvas.settings_button.get_instance_id(),
		"pause_button": hud_canvas.pause_button.get_instance_id(),
		"exit_button": hud_canvas.exit_button.get_instance_id(),
	}
	for fid in buttons.keys():
		ids["buttons"][int(fid)] = buttons[fid].get_instance_id()
	var connections := {
		"settings": hud_canvas.settings_button.pressed.get_connections().size(),
		"exit": hud_canvas.exit_button.pressed.get_connections().size(),
	}
	_check(int(connections["settings"]) == 1 and int(connections["exit"]) == 1, "HUD buttons each have one pressed connection")
	for size in [Vector2i(1600, 900), Vector2i(1920, 1080), Vector2i(1280, 720)]:
		await _set_real_window(size)
		_check(root.size == size, "running window resized to %s" % str(size))
		_verify_runtime_layout("run_%dx%d" % [size.x, size.y], ids, connections, false)
		await _shot("v070_probe_panel_%dx%d" % [size.x, size.y])

	# Collapse the command panel before the deterministic tick run? Keep it open
	# for one captured frame, then collapse so the paused board is visible.
	var cmd_panel = _main.game_layer.get_node_or_null("FormalMatchPanel")
	if cmd_panel != null and is_instance_valid(cmd_panel) and cmd_panel.has_method("_toggle_panel_visibility"):
		if not bool(cmd_panel.get("_panel_collapsed")):
			cmd_panel._toggle_panel_visibility()

	# Deterministic tick run (~1 s) then pause through the real pause path.
	var guard: int = 0
	while _main.match_tick < TARGET_TICK and guard < 3600:
		guard += 1
		await physics_frame
	_main._toggle_settings_panel()
	_main._toggle_pause()
	await _wait_frames(3)
	_check(paused, "real pause path freezes the tree")
	_check(_main._hud_ref("pause_overlay").visible, "pause overlay visible")
	_check(_main._hud_ref("settings_panel").visible, "settings panel visible")
	var snap_before: Dictionary = _state_snapshot()
	_check(int(snap_before["bullet_count"]) > 0, "paused snapshot has active bullets at tick %d" % int(snap_before["tick"]))

	# Real paused resizes: 720p, 900p, 1080p, 1366x768, real 2560x1440, back.
	for size in [Vector2i(1280, 720), Vector2i(1600, 900), Vector2i(1920, 1080), Vector2i(1366, 768), Vector2i(2560, 1440), Vector2i(1280, 720)]:
		await _set_real_window(size)
		_check(root.size == size, "paused window resized to %s" % str(size))
		_verify_runtime_layout("paused_%dx%d" % [size.x, size.y], ids, connections)
		var snap_now: Dictionary = _state_snapshot()
		_check(_state_equal(snap_before, snap_now), "paused state identical after resize %dx%d" % [size.x, size.y])
		if size == Vector2i(1920, 1080):
			await _shot("v070_probe_paused_settings_1920x1080")
		if size == Vector2i(2560, 1440):
			await _shot("v070_probe_paused_settings_2560x1440")

	# --- Display modes through the real settings panel control --------------
	var settings_panel = _main._hud_ref("settings_panel")
	var mode_option: OptionButton = settings_panel.get_node("PanelMargin/MainVBox/DisplayModeRow/DisplayModeOption")
	_check(mode_option.item_count == 3, "settings panel exposes 3 display modes")
	var usable: Rect2i = DisplayServer.screen_get_usable_rect(DisplayServer.window_get_current_screen())
	var screen_size: Vector2i = DisplayServer.screen_get_size(DisplayServer.window_get_current_screen())
	for mode_case in [
		[0, DisplaySettings.WINDOW_MODE_WINDOWED],
		[1, DisplaySettings.WINDOW_MODE_MAXIMIZED],
		[2, DisplaySettings.WINDOW_MODE_BORDERLESS],
		[0, DisplaySettings.WINDOW_MODE_WINDOWED],
	]:
		var option_index: int = int(mode_case[0])
		var expected_mode: String = str(mode_case[1])
		mode_option.select(option_index)
		mode_option.item_selected.emit(option_index)
		await _wait_frames(12)
		if _main.runtime.battlefield != null:
			await _wait_frames(4)
		var saved: Dictionary = PlayerSettingsStore.load_settings()
		_check(str(saved.get("window_mode", "")) == expected_mode, "display mode %s persists from settings panel" % expected_mode)
		var ds_mode: int = DisplayServer.window_get_mode()
		var wrect := Rect2i(DisplayServer.window_get_position(), DisplayServer.window_get_size())
		var mode_info := {
			"tag": "after_%s" % expected_mode,
			"root": [root.size.x, root.size.y],
			"window_rect": [wrect.position.x, wrect.position.y, wrect.size.x, wrect.size.y],
			"usable": [usable.position.x, usable.position.y, usable.size.x, usable.size.y],
			"display_mode": ds_mode,
			"logical_view": [_main._view_size.x, _main._view_size.y],
		}
		_report["display_modes"].append(mode_info)
		if expected_mode == DisplaySettings.WINDOW_MODE_WINDOWED:
			_check(ds_mode == DisplayServer.WINDOW_MODE_WINDOWED, "windowed mode applied to real window")
			_check(wrect.size.x <= usable.size.x and wrect.size.y <= usable.size.y, "windowed rect size within work area")
			_check(wrect.position.x >= usable.position.x - 2 and wrect.position.y >= usable.position.y - 2, "windowed rect starts inside work area")
			_check(wrect.end.x <= usable.end.x + 2 and wrect.end.y <= usable.end.y + 2, "windowed rect ends inside work area")
			await _shot("v070_probe_display_windowed")
		elif expected_mode == DisplaySettings.WINDOW_MODE_MAXIMIZED:
			_check(ds_mode == DisplayServer.WINDOW_MODE_MAXIMIZED, "maximized mode applied to real window")
			_check(wrect.size.x <= screen_size.x + 16 and wrect.size.y <= screen_size.y + 16, "maximized window does not exceed screen")
			await _shot("v070_probe_display_maximized")
		else:
			_check(ds_mode == DisplayServer.WINDOW_MODE_FULLSCREEN, "borderless fullscreen applied to real window")
			_check(wrect.size.x >= screen_size.x - 2 and wrect.size.y >= screen_size.y - 2, "borderless fullscreen covers target monitor")
			await _shot("v070_probe_display_borderless")
		var snap_mode: Dictionary = _state_snapshot()
		_check(_state_equal(snap_before, snap_mode), "paused state identical after display mode %s" % expected_mode)
		if _main.runtime.current_layout.has("regions"):
			var mr: Dictionary = _main.runtime.current_layout["regions"]
			var mbf: Rect2 = _main._board_screen_rect()
			_check(mr["battlefield_region_rect"].grow(0.6).encloses(mbf), "board fits battlefield region after %s" % expected_mode)
			_check(_rect_inside(Rect2(_main._hud_ref("settings_panel").position, _main._hud_ref("settings_panel").size), _main._view_size, 2.0), "settings panel inside view after %s" % expected_mode)

	# Restore windowed 1280x720 and resume simulation: tick must advance again.
	DisplaySettings.apply_window_mode({"window_mode": "windowed", "windowed_rect": [0, 0, 1280, 720]}, true)
	await _wait_frames(12)
	_main._toggle_settings_panel()
	_main._toggle_pause()
	await _wait_frames(2)
	_check(not paused, "unpause resumes the tree")
	var tick_paused: int = int(snap_before["tick"])
	for _i in range(6):
		await physics_frame
	_check(_main.match_tick > tick_paused, "simulation tick advances after unpause (%d -> %d)" % [tick_paused, int(_main.match_tick)])

	_report["checks"] = _checks
	_report["failure_count"] = _failures
	var file := FileAccess.open("%s/v070_window_probe.json" % _out_dir, FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(_report, "  "))
		file.close()
	_main._cleanup_game_layer()
	await _wait_frames(2)
	print("[V070Probe] %s checks=%d failures=%d" % ["PASS" if _failures == 0 else "FAIL", _checks, _failures])
	quit(0 if _failures == 0 else 1)
