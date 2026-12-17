extends SceneTree

# V07-1 real-window probe (real 720p/1080p/1440p/16:10 windows):
# - command mode side (1080p/1440p) vs compact bottom bar (720p/16:10)
# - board keeps V07-0 dominance and never overlaps UI
# - live resize keeps node identity + paused simulation state
# - real mouse click build placement & local gravity placement are not blocked
#   or offset by the new UI
# - action buttons complete real operations through Main
# Usage: CAPTURE_OUT=<dir> BALLWAR_DISABLE_WINDOW_AUTOCONFIG=1 <godot> --path . \
#   --resolution 1280x720 --script res://tools/capture/v071_window_probe.gd

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
const SEED: int = 20505

var _main = null
var _out: String = ""
var _failures: int = 0
var _checks: int = 0
var _report: Dictionary = {"checks": 0, "failures": [], "sizes": [], "shots": []}


func _initialize() -> void:
	call_deferred("_run")


func _check(cond: bool, label: String) -> void:
	_checks += 1
	if not cond:
		_failures += 1
		_report["failures"].append(label)
		print("[V071Probe] FAIL: %s" % label)
	else:
		print("[V071Probe] ok: %s" % label)


func _config() -> Dictionary:
	return FormalMatchConfigScript.make(
		"command", 0, [1, 2, 2, 2], [0, 1, 2, 3], SEED, 40,
		"elimination", 15, 0, int(FactionAIState.PROFILE_VERSION), 5, true,
		MapRules.CLASSIC_PLAINS, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0, 0, 0.0, 0.0, 0.0, 0.0,
		FormalMatchConfigScript.GRAVITY_MODEL, 0, 1
	)


func _wait(n: int) -> void:
	for _i in range(n):
		await process_frame


func _shot(name: String) -> void:
	await _wait(2)
	await RenderingServer.frame_post_draw
	var img: Image = root.get_texture().get_image()
	if img.save_png("%s/%s.png" % [_out, name]) == OK:
		_report["shots"].append(name)


func _set_window(size: Vector2i) -> void:
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_position(Vector2i(0, 0))
	DisplayServer.window_set_size(size)
	for _i in range(24):
		await process_frame
		if root.size == size and _main != null and _main._view_size.is_equal_approx(_logical_for(root.size)):
			break
	await _wait(3)


func _logical_for(pixels: Vector2i) -> Vector2:
	var factor: float = minf(float(pixels.x) / 1120.0, float(pixels.y) / 720.0)
	return Vector2(maxf(1120.0, float(pixels.x) / factor), maxf(720.0, float(pixels.y) / factor))


func _rect_inside(rect: Rect2, view: Vector2, eps: float = 1.5) -> bool:
	return rect.position.x >= -eps and rect.position.y >= -eps and rect.end.x <= view.x + eps and rect.end.y <= view.y + eps


func _panel():
	return _main.game_layer.get_node_or_null("PlayerCommandPanel")


func _state_snapshot() -> Dictionary:
	var rt = _main.runtime
	var snap := {
		"tick": int(_main.match_tick), "elapsed": float(_main.game_elapsed_time),
		"owners": JSON.stringify(rt.battlefield.owners),
		"bullets": int(rt.bullet_pool.get_active_count()),
		"inventory": rt.fire_system.inventory.duplicate() if rt.fire_system != null else [],
		"balls": {},
		"bullet": {},
	}
	for f in rt.chambers.keys():
		snap["balls"][int(f)] = rt.chambers[f].balls.size()
	var active: Array = rt.bullet_pool.get_active_bullets()
	if not active.is_empty():
		var b = active[0]
		snap["bullet"] = {"id": b.get_instance_id(), "pos": b.global_position, "dir": b.direction, "trail": b.trail_points.duplicate()}
	return snap


func _same_state(a: Dictionary, b: Dictionary) -> bool:
	if int(a["tick"]) != int(b["tick"]) or not is_equal_approx(float(a["elapsed"]), float(b["elapsed"])):
		return false
	if str(a["owners"]) != str(b["owners"]) or int(a["bullets"]) != int(b["bullets"]):
		return false
	if a["inventory"] != b["inventory"] or a["balls"] != b["balls"]:
		return false
	var ba: Dictionary = a["bullet"]
	var bb: Dictionary = b["bullet"]
	if ba.is_empty() != bb.is_empty():
		return false
	if not ba.is_empty():
		if int(ba["id"]) != int(bb["id"]) or not (ba["pos"] as Vector2).is_equal_approx(bb["pos"] as Vector2):
			return false
		if not (ba["dir"] as Vector2).is_equal_approx(bb["dir"] as Vector2) or ba["trail"] != bb["trail"]:
			return false
	return true


func _click(pos: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = pos
	motion.global_position = pos
	get_root().push_input(motion, true)
	await process_frame
	var down := InputEventMouseButton.new()
	down.position = pos
	down.global_position = pos
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	get_root().push_input(down, true)
	await process_frame
	var up := InputEventMouseButton.new()
	up.position = pos
	up.global_position = pos
	up.button_index = MOUSE_BUTTON_LEFT
	up.pressed = false
	get_root().push_input(up, true)
	await process_frame
	await process_frame


func _verify(tag: String, ids: Dictionary, expect_side: bool) -> void:
	var view: Vector2 = _main._view_size
	var panel = _panel()
	_check(panel != null and is_instance_valid(panel), "%s player command panel exists" % tag)
	if panel == null:
		return
	_check(panel.is_compact_layout() == (not expect_side), "%s layout mode compact=%s" % [tag, str(not expect_side)])
	var bf: Rect2 = _main._board_screen_rect()
	var ratio: float = bf.size.y / view.y
	_check(ratio >= 0.78, "%s battlefield keeps >=78%% height (%.3f)" % [tag, ratio])
	_check(_rect_inside(bf, view, 2.0), "%s battlefield inside view" % tag)
	var cp: PanelContainer = panel._command_panel
	var qb: PanelContainer = panel._quick_bar
	if expect_side:
		_check(cp.visible and not qb.visible, "%s side command panel visible, quick bar hidden" % tag)
		var cpr := Rect2(cp.position, cp.size)
		_check(_rect_inside(cpr, view), "%s side panel inside view" % tag)
		_check(not cpr.intersects(bf), "%s side panel clear of battlefield" % tag)
		for f in _main.runtime.chambers.keys():
			var ch = _main.runtime.chambers[f]
			var chr := Rect2(ch.position, ch.chamber_size * ch.scale)
			_check(not cpr.intersects(chr), "%s side panel clear of chamber %d" % [tag, int(f)])
	else:
		_check(qb.visible and not cp.visible, "%s compact quick bar visible, full panel hidden" % tag)
		var qbr := Rect2(qb.position, qb.size)
		_check(_rect_inside(qbr, view, 2.0), "%s quick bar inside view" % tag)
		_check(qbr.size.y <= 40.5, "%s quick bar fits 40px feedback band (%.1f)" % [tag, qbr.size.y])
		_check(not qbr.intersects(bf), "%s quick bar clear of battlefield" % tag)
		if not _rect_inside(qbr, view, 2.0):
			print("[V071Probe] quick rect mismatch %s view=%s qbr=%s" % [tag, str(view), str(qbr)])
	# HUD identity/connections stable.
	var hud_canvas = _main._hud_ref("ui_canvas")
	_check(hud_canvas.get_instance_id() == int(ids["hud"]), "%s HUD identity stable" % tag)
	_check(hud_canvas.top_panel.get_instance_id() == int(ids["top_panel"]), "%s top panel identity stable" % tag)
	_check(hud_canvas.settings_button.pressed.get_connections().size() == 1, "%s settings button single connection" % tag)
	var buttons: Dictionary = _main._ui_runtime_ref("add_ball_buttons", {})
	for fid in buttons.keys():
		_check(buttons[fid].get_instance_id() == int(ids["buttons"].get(int(fid), -1)), "%s chamber button %d identity stable" % [tag, int(fid)])
		_check(not bool(buttons[fid].visible), "%s duplicate chamber button %d hidden" % [tag, int(fid)])
	# Command panel must not be overlapped by top-band action buttons.
	for key in ["settings", "pause", "exit"]:
		var pos: Vector2 = _main.runtime.current_layout["side_button_positions"].get(key, Vector2.ZERO)
		var size: Vector2 = _main.runtime.current_layout.get("side_button_size", Vector2.ZERO)
		if expect_side:
			_check(not Rect2(pos, size).intersects(Rect2(cp.position, cp.size)), "%s %s button clear of command panel" % [tag, key])
	_report["sizes"].append({"tag": tag, "root": [root.size.x, root.size.y], "logical": [view.x, view.y], "compact": not expect_side, "bf_logical": [bf.position.x, bf.position.y, bf.size.x, bf.size.y], "ratio": snappedf(ratio, 0.0001)})


func _run() -> void:
	_out = OS.get_environment("CAPTURE_OUT")
	if _out == "":
		_out = ProjectSettings.globalize_path("user://v071_probe")
	DirAccess.make_dir_recursive_absolute(_out)
	print("[V071Probe] screen=%s usable=%s initial=%s" % [str(DisplayServer.screen_get_size()), str(DisplayServer.screen_get_usable_rect()), str(root.size)])
	_main = MAIN_SCENE.instantiate()
	_main.name = "V071WindowProbeMain"
	root.add_child(_main)
	await _wait(8)
	if _main.audio_manager != null:
		_main.audio_manager.set_enabled(false)
	_main.selected_palette_name = str(GameConfig.get_palette_names()[0])
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = SEED
	await _set_window(Vector2i(1280, 720))
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
	_check(_main.start_formal_match(_config()), "command match starts")
	await _wait(4)
	var panel = _panel()
	var buttons: Dictionary = _main._ui_runtime_ref("add_ball_buttons", {})
	var hud_canvas = _main._hud_ref("ui_canvas")
	var ids := {"buttons": {}, "hud": hud_canvas.get_instance_id(), "top_panel": hud_canvas.top_panel.get_instance_id()}
	for f in buttons.keys():
		ids["buttons"][int(f)] = buttons[f].get_instance_id()
	_check(panel._identity_label.text.contains("蓝方") and panel._identity_label.text.contains("我的阵营"), "identity shows own faction")
	_check(panel._identity_label.text != panel._faction_name(1), "identity not showing enemy faction")
	_check(not bool(_main._hud_ref("fps_label").visible), "FPS hidden by default in real window")
	_check(not bool(_main._hud_ref("event_log_label").visible), "full event log hidden by default")
	# 720p compact.
	await _set_window(Vector2i(1280, 720))
	_verify("real_1280x720", ids, false)
	await _shot("v071_probe_720p_compact")
	# 1080p side.
	await _set_window(Vector2i(1920, 1080))
	_verify("real_1920x1080", ids, true)
	await _shot("v071_probe_1080p_side")
	# 1440p side.
	await _set_window(Vector2i(2560, 1440))
	_verify("real_2560x1440", ids, true)
	# 16:10 compact.
	await _set_window(Vector2i(1920, 1200))
	_verify("real_1920x1200_16x10", ids, false)
	await _shot("v071_probe_16x10_compact")

	# Pause the tree and verify live resize leaves simulation state identical.
	await _set_window(Vector2i(1920, 1080))
	await _wait(2)
	# Advance a few frames so state is non-trivial, then pause.
	for _i in range(20):
		if _main.match_tick >= 20:
			break
		await physics_frame
	_main._toggle_pause()
	await _wait(2)
	_check(paused and bool(_main._hud_ref("pause_overlay").visible), "real pause path active")
	var snap: Dictionary = _state_snapshot()
	for size_case in [[Vector2i(1280, 720), false], [Vector2i(2560, 1440), true], [Vector2i(1920, 1200), false], [Vector2i(1920, 1080), true], [Vector2i(1280, 720), false]]:
		var sz: Vector2i = size_case[0]
		await _set_window(sz)
		_check(root.size == sz, "paused resize root=%s" % str(sz))
		_verify("paused_%dx%d" % [sz.x, sz.y], ids, bool(size_case[1]))
		_check(_same_state(snap, _state_snapshot()), "paused state identical after resize %s" % str(sz))
	_main._toggle_pause()
	await _wait(2)
	_check(not paused, "unpause real window returns to gameplay")

	# Real operations in the player command UI at 1080p side layout.
	await _set_window(Vector2i(1920, 1080))
	await _wait(3)
	panel = _panel()
	var rt = _main.runtime
	rt.development.apply_initial_resources(0, {"reserve": 300, "materials": 120})
	rt.fire_system.inventory[0] = 200
	panel._direction_buttons[1].emit_signal("pressed")
	panel._refresh()
	var balls_before: int = rt.chambers[0].balls.size()
	panel._action_buttons["buy_ball"].emit_signal("pressed")
	await _wait(2)
	_check(rt.chambers[0].balls.size() == balls_before + 1, "real window buy control ball completes")
	panel._refresh()
	_check(panel._action_buttons["buy_ball"].disabled == false or rt.development.reserve_balance(0) < 80, "real window buy ball state updated")

	# Build placement via real mouse click on the board.
	rt.development.apply_initial_resources(0, {"reserve": 0, "materials": 120})
	panel._direction_buttons[2].emit_signal("pressed")
	panel._refresh()
	_check(not panel._action_buttons["build_aux"].disabled, "build aux available after fixture resources")
	panel._action_buttons["build_aux"].emit_signal("pressed")
	panel._refresh()
	_check(int(_main._construction_faction) == 0, "build action enters placement targeting")
	var cell: Vector2i = _main._find_default_construction_cell(0)
	var field = rt.battlefield
	var cell_screen: Vector2 = field.get_global_transform_with_canvas() * ((Vector2(cell) + Vector2(0.5, 0.5)) * float(field.cell_size))
	_check(_rect_inside(_main._board_screen_rect(), _main._view_size), "board rect valid before placement click")
	await _click(cell_screen)
	_check(int(rt.development.auxiliary_id(0)) > 0, "real mouse click places auxiliary turret (UI does not block/misalign)")
	await _shot("v071_probe_1080p_build_placed")
	panel._refresh()
	_check(rt.development.mode(0) == int(DevelopmentState.Mode.PRODUCTION), "build completes internal return to production rule")
	_check(panel._action_buttons["build_aux"].disabled and panel._action_reasons["build_aux"].text.contains("已建成"), "built aux reason shown")

	# Local gravity placement via real mouse click at battlefield center.
	rt.development.apply_initial_resources(0, {"reserve": 200, "materials": 0})
	panel._on_tab_pressed("military")
	panel._refresh()
	_check(not panel._action_buttons["gravity"].disabled, "gravity action available with reserve")
	panel._action_buttons["gravity"].emit_signal("pressed")
	await _wait(2)
	_check(int(_main._local_gravity_target_faction) == 0, "gravity action enters placement targeting")
	var map_size: float = float(field.grid_size * field.cell_size)
	var center_screen: Vector2 = field.get_global_transform_with_canvas() * (Vector2.ONE * map_size * 0.5)
	await _click(center_screen)
	_check(rt.local_gravity.has_active_field(0), "real mouse click places local gravity field (UI does not block/misalign)")
	await _shot("v071_probe_1080p_gravity_placed")

	# Enemy detail view + read-only observe at real window.
	_main._on_hud_faction_card_clicked(1)
	await _wait(2)
	_check(panel._faction_popup.visible, "enemy detail popup opens in real window")
	await _shot("v071_probe_1080p_enemy_detail")
	panel.close_faction_popup()

	# Compact expanded sheet in real 720p window with real mouse clicks on tabs.
	await _set_window(Vector2i(1280, 720))
	panel = _panel()
	panel._quick_expand_btn.emit_signal("pressed")
	await _wait(2)
	_check(panel.is_expanded() and panel._command_panel.visible, "720p compact detail sheet expands on demand")
	await _shot("v071_probe_720p_expanded")
	panel._quick_expand_btn.emit_signal("pressed")
	await _wait(2)
	_check(not panel._command_panel.visible, "720p compact detail sheet collapses back")

	# Elimination switches naturally to spectate-like clean view.
	await _set_window(Vector2i(1920, 1080))
	await _wait(2)
	for entity_id in rt.turret_roster.live_ids(0).duplicate():
		var turret = rt.turret_roster.entity(entity_id)
		if turret != null and is_instance_valid(turret):
			turret.take_damage(99999)
	await create_timer(0.4).timeout
	await _wait(2)
	panel = _panel()
	_check(panel._elimination_handled, "elimination switches player UI to observe state")
	_check(not panel._command_panel.visible and not panel._quick_bar.visible, "elimination removes command controls")
	_check(panel._eliminated_notice.visible, "elimination notice visible")
	_check(int(rt.observed_faction) != 0, "elimination auto-observes live faction")
	await _shot("v071_probe_1080p_eliminated_spectate")

	_report["checks"] = _checks
	_report["failure_count"] = _failures
	var f := FileAccess.open("%s/v071_window_probe.json" % _out, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_report, "  "))
		f.close()
	_main._cleanup_game_layer()
	await _wait(2)
	print("[V071Probe] %s checks=%d failures=%d" % ["PASS" if _failures == 0 else "FAIL", _checks, _failures])
	quit(0 if _failures == 0 else 1)
