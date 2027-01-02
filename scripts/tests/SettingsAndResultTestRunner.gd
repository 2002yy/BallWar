extends SceneTree

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const SettingsScene = preload("res://scenes/ui/SettingsPanel.tscn")
const ResultScene = preload("res://scenes/ui/ResultPanel.tscn")
const PlayerSettingsStore = preload("res://scripts/PlayerSettingsStore.gd")
const RuntimeHudController = preload("res://scripts/RuntimeHudController.gd")

func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[SettingsAndResultTest] v2.1.9")
	await process_frame

	_cleanup_settings_file()
	await _test_settings_persistence(t)
	_test_atomic_settings_replacement(t)
	await _flush()
	await _test_frame_rate_settings(t)
	await _flush()
	await _test_performance_toggle(t)
	await _flush()
	await _test_event_log_toggle(t)
	await _flush()
	await _test_result_panel(t)
	await _flush()

	t.report("[SettingsAndResultTest]")
	if t.failures.is_empty():
		quit(0)
	else:
		quit(1)


func _flush() -> void:
	await process_frame
	await process_frame


func _cleanup_settings_file() -> void:
	for uri in ["user://player_settings.json", "user://player_settings.json.tmp"]:
		var path: String = ProjectSettings.globalize_path(uri)
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)


# === P0: Settings persistence interruption boundary ===
func _test_atomic_settings_replacement(t: TestAssert) -> void:
	print("  [P0] staged settings commit preserves previous complete JSON")
	var path: String = "user://atomic_player_settings_test.json"
	var tmp_path: String = "%s.tmp" % path
	var absolute_path: String = ProjectSettings.globalize_path(path)
	var absolute_temp: String = ProjectSettings.globalize_path(tmp_path)
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(absolute_path)
	if FileAccess.file_exists(tmp_path):
		DirAccess.remove_absolute(absolute_temp)

	var initial: Dictionary = {
		"show_performance_info": false,
		"low_effect_mode": false,
		"show_event_log": true,
	}
	t.that(PlayerSettingsStore._write_settings_atomically(path, initial), "first settings snapshot writes")
	var first: String = FileAccess.get_file_as_string(path)
	t.eq(JSON.parse_string(first), initial, "initial JSON survives round trip")
	t.that(not FileAccess.file_exists(tmp_path), "temporary file removed after first publish")

	var changed: Dictionary = initial.duplicate()
	changed["low_effect_mode"] = true
	t.that(PlayerSettingsStore._write_settings_atomically(path, changed), "second snapshot replaces existing settings")
	var second: String = FileAccess.get_file_as_string(path)
	t.eq(JSON.parse_string(second), changed, "latest JSON replaces entire previous snapshot")
	t.that(not FileAccess.file_exists(tmp_path), "temporary file removed after overwrite")

	# Block creation of the staging file with a directory. This injects a
	# deterministic write failure without removing/replacing the good file.
	var make_error: Error = DirAccess.make_dir_absolute(absolute_temp)
	t.eq(make_error, OK, "test staging directory created")
	if make_error == OK:
		t.that(not PlayerSettingsStore._write_settings_atomically(path, initial), "failed staging reports failure")
		t.eq(FileAccess.get_file_as_string(path), second, "failed write keeps previous complete JSON")
		DirAccess.remove_absolute(absolute_temp)

	DirAccess.remove_absolute(absolute_path)


# === P1b: Frame-rate limit and vsync persistence / application ===
func _test_frame_rate_settings(t: TestAssert) -> void:
	print("  [P1b] frame-rate limit and vsync")
	var original_fps: int = Engine.max_fps
	var original_physics: int = Engine.physics_ticks_per_second
	_cleanup_settings_file()

	# 旧版本设置文件没有新字段：必须落回默认值，而不是丢弃整个文件。
	var legacy: Dictionary = {
		"show_performance_info": false,
		"low_effect_mode": true,
		"show_event_log": false,
		"master_volume": 0.5,
		"sfx_volume": 0.5,
		"music_volume": 0.5,
	}
	var file := FileAccess.open("user://player_settings.json", FileAccess.WRITE)
	file.store_string(JSON.stringify(legacy))
	file.close()
	var loaded := PlayerSettingsStore.load_settings()
	t.eq(int(loaded["fps_limit"]), 60, "legacy settings default fps_limit=60")
	t.eq(bool(loaded["vsync_enabled"]), true, "legacy settings default vsync=on")
	t.eq(loaded.court_surface, "paired", "old files get contextual surfaces")
	for invalid in [true, 3, null, {}, "unrecognized"]:
		t.eq(PlayerSettingsStore.sanitize_settings({"court_surface": invalid}).court_surface, "paired", "unknown surface falls back")

	var prefs := PlayerSettingsStore.default_settings()
	prefs["fps_limit"] = 120
	prefs.court_surface = "crystal"
	prefs["vsync_enabled"] = false
	PlayerSettingsStore.save_settings(prefs)
	var back := PlayerSettingsStore.load_settings()
	t.eq(int(back["fps_limit"]), 120, "persist fps_limit=120")
	t.eq(back.court_surface, "crystal", "surface choice survives a settings reload")
	t.eq(bool(back["vsync_enabled"]), false, "persist vsync=off")

	t.eq(int(PlayerSettingsStore.sanitize_settings({"fps_limit": 999})["fps_limit"]), 60, "invalid fps falls back to 60")
	t.eq(int(PlayerSettingsStore.sanitize_settings({"fps_limit": -1})["fps_limit"]), 60, "negative fps falls back to 60")
	t.eq(int(PlayerSettingsStore.sanitize_settings({"fps_limit": "abc"})["fps_limit"]), 60, "non-numeric fps falls back to 60")
	t.eq(int(PlayerSettingsStore.sanitize_settings({"fps_limit": "0"})["fps_limit"]), 0, "string 0 accepted as unlimited")
	for invalid in [-0.5, 0.5, 120.9, 60.9, INF, NAN, true, "0junk", "120fps", ""]:
		t.eq(DisplaySettings.normalize_fps(invalid), 60, "invalid fps never truncates to an allowed cap")
		t.eq(int(PlayerSettingsStore.sanitize_settings({"fps_limit": invalid})["fps_limit"]), 60, "stored fps uses same validation")
	t.eq(DisplaySettings.normalize_fps(120.0), 120, "integral JSON float accepted")
	t.eq(DisplaySettings.normalize_fps(" 120 "), 120, "string cap uses same validation")

	t.that(DisplaySettings.apply({"fps_limit": 120, "vsync_enabled": false}, true), "display settings apply")
	t.eq(Engine.max_fps, 120, "apply sets Engine.max_fps=120")
	t.eq(Engine.physics_ticks_per_second, original_physics, "apply keeps physics at 60Hz")
	DisplaySettings.apply({"fps_limit": 0}, true)
	t.eq(Engine.max_fps, 0, "apply supports unlimited")
	t.eq(Engine.physics_ticks_per_second, original_physics, "unlimited does not change physics")

	# 无头探针按指定帧率跑时用环境变量覆盖（determinism 三档验证依赖它）。
	OS.set_environment("BALLWAR_FPS_LIMIT", "60")
	DisplaySettings.apply({"fps_limit": 120}, false)
	t.eq(Engine.max_fps, 60, "BALLWAR_FPS_LIMIT overrides saved fps on headless")
	OS.set_environment("BALLWAR_FPS_LIMIT", "abc")
	DisplaySettings.apply({"fps_limit": 120}, false)
	t.eq(Engine.max_fps, 60, "invalid environment cap cannot become unlimited")
	OS.set_environment("BALLWAR_FPS_LIMIT", "0")
	DisplaySettings.apply({"fps_limit": 120}, false)
	t.eq(Engine.max_fps, 0, "explicit environment 0 still selects unlimited")
	OS.set_environment("BALLWAR_FPS_LIMIT", "")
	Engine.max_fps = original_fps

	var prefs2 := PlayerSettingsStore.default_settings()
	prefs2["fps_limit"] = 120
	PlayerSettingsStore.save_settings(prefs2)
	var panel = SettingsScene.instantiate()
	get_root().add_child(panel)
	await process_frame
	var option: OptionButton = panel.get_node("PanelMargin/MainVBox/FpsLimitRow/FpsLimitOption")
	var vsync_cb: CheckButton = panel.get_node("PanelMargin/MainVBox/VsyncCheck")
	t.eq(option.item_count, 3, "fps option has three choices")
	t.that(option.get_item_id(option.selected) == 120, "panel selects saved 120")
	t.that(vsync_cb.button_pressed, "panel reflects default vsync=on")
	option.select(2)
	option.item_selected.emit(2)
	vsync_cb.button_pressed = false
	await process_frame
	var after_panel := PlayerSettingsStore.load_settings()
	t.eq(int(after_panel["fps_limit"]), 0, "panel choice persists unlimited")
	t.eq(bool(after_panel["vsync_enabled"]), false, "panel vsync toggle persists")
	panel.queue_free()
	await process_frame


# === P1: Settings persistence ===
func _test_settings_persistence(t: TestAssert) -> void:
	print("  [P1] settings persistence")

	var prefs := PlayerSettingsStore.default_settings()
	prefs["show_performance_info"] = false
	prefs["show_event_log"] = false
	prefs["low_effect_mode"] = true
	PlayerSettingsStore.save_settings(prefs)

	var loaded := PlayerSettingsStore.load_settings()
	t.eq(bool(loaded["show_performance_info"]), false, "persist: show_performance_info=false")
	t.eq(bool(loaded["show_event_log"]), false, "persist: show_event_log=false")
	t.eq(bool(loaded["low_effect_mode"]), true, "persist: low_effect_mode=true")

	var panel = SettingsScene.instantiate()
	get_root().add_child(panel)
	await process_frame

	var perf_cb: CheckButton = panel.get_node("PanelMargin/MainVBox/PerformanceCheck")
	var log_cb: CheckButton = panel.get_node("PanelMargin/MainVBox/EventLogCheck")
	t.that(not perf_cb.button_pressed, "panel loads show_perf=false")
	t.that(not log_cb.button_pressed, "panel loads show_log=false")
	var emissions: Array = []
	panel.settings_changed.connect(func(_settings): emissions.append(true))
	prefs["show_performance_info"] = true
	PlayerSettingsStore.save_settings(prefs)
	panel.show_panel()
	t.eq(emissions.size(), 0, "refreshing panel does not emit a user change")
	t.eq(PlayerSettingsStore.load_settings(), prefs, "refresh does not clobber other saved choices")

	panel.queue_free()
	await process_frame


# === P2: Performance setting through the real panel ===
func _test_performance_toggle(t: TestAssert) -> void:
	print("  [P2] performance panel -> persisted setting -> runtime HUD")
	var prefs := PlayerSettingsStore.default_settings()
	prefs["show_performance_info"] = false
	prefs["low_effect_mode"] = true
	PlayerSettingsStore.save_settings(prefs)
	var main = load("res://scripts/Main.gd").new()
	get_root().add_child(main)
	main.selected_save_slot = 9
	main._start_game(20, true, false)
	await _flush()
	t.that(not RuntimeHudController.performance_visible, "saved performance=false applied at startup")
	t.eq(RuntimeHudController.get_perf_debug_text(null, null, 10, {}), "", "hidden performance text is empty")
	t.that(not main.runtime.hud_ref("fps_label").visible, "performance label hidden")
	t.that(not main.runtime.hud_ref("fps_bg").visible, "performance background hidden")
	main._toggle_settings_panel()
	var panel = main.runtime.hud_ref("settings_panel")
	t.that(panel.visible, "settings button opens the real panel")
	t.that(not main.CommandSkin.motion_enabled(), "stored low effects skip action tweens")
	t.that(main.ArtStyleScript.low_effect(), "stored low effects reach battlefield")
	panel.low_effect_check.button_pressed = false
	t.that(not main.ArtStyleScript.player_low_effect, "unchecking clears player preference")
	panel.low_effect_check.button_pressed = true
	t.that(not main.CommandSkin.motion_enabled(), "live low effects skip action tweens")
	t.that(main.ArtStyleScript.low_effect(), "live low effects reach battlefield")
	panel.low_effect_check.button_pressed = false
	var checkbox: CheckButton = panel.get_node("PanelMargin/MainVBox/PerformanceCheck")
	t.that(not checkbox.button_pressed, "panel reloads saved preference")
	checkbox.button_pressed = true
	t.that(RuntimeHudController.performance_visible, "panel signal applies performance=true")
	t.that(main.runtime.hud_ref("fps_label").visible, "performance label visible after toggle")
	t.that(bool(PlayerSettingsStore.load_settings()["show_performance_info"]), "panel choice persisted")
	await main.audio_manager.drain_for_exit()
	main.queue_free()
	await _flush()


# === P3: Hide the event log without deleting event evidence ===
func _test_event_log_toggle(t: TestAssert) -> void:
	print("  [P3] event log visibility preserves history")
	var prefs := PlayerSettingsStore.default_settings()
	prefs["show_event_log"] = false
	PlayerSettingsStore.save_settings(prefs)
	var main = load("res://scripts/Main.gd").new()
	get_root().add_child(main)
	main.selected_save_slot = 9
	main._start_game(20, true, false)
	await _flush()
	var ec = main.runtime.event_controller
	t.that(ec != null, "real game creates event controller")
	if ec != null:
		t.eq(ec.get("event_log_visible"), false, "saved event visibility applied")
		t.eq(ec.get_event_log_text(), "", "hidden event log text not exposed")
		t.that(not main.runtime.hud_ref("event_log_label").visible, "log label hidden")
		var history_before: int = ec.event_history.size()
		ec._finish_event_round({
			"faction_id": GameConfig.Faction.BLUE,
			"faction_name": "蓝方",
			"final_effect": EventRouletteController.EFFECT_BONUS_10,
			"result_text": "蓝方：本次 +10！",
		})
		t.that(ec.event_history.size() > history_before, "hidden events still recorded")
		var recorded: int = ec.event_history.size()
		main._toggle_settings_panel()
		var panel = main.runtime.hud_ref("settings_panel")
		var checkbox: CheckButton = panel.get_node("PanelMargin/MainVBox/EventLogCheck")
		checkbox.button_pressed = true
		t.eq(ec.get("event_log_visible"), true, "panel signal enables event log")
		t.that(not ec.get_event_log_text().is_empty(), "recorded history visible after enable")
		t.that(main.runtime.hud_ref("event_log_label").visible, "event label visible")
		t.eq(ec.event_history.size(), recorded, "visibility toggle does not alter history")
		t.that(bool(PlayerSettingsStore.load_settings()["show_event_log"]), "event visibility persisted")
		var log_label = main.runtime.hud_ref("event_log_label")
		var log_toggle = main.runtime.hud_ref("event_log_toggle_btn")
		log_toggle.pressed.emit()
		t.that(not log_label.visible, "HUD toggle collapses enabled event log")
		var perf: CheckButton = panel.get_node("PanelMargin/MainVBox/PerformanceCheck")
		perf.button_pressed = not perf.button_pressed
		t.that(not log_label.visible, "performance preference preserves manual collapse")
		var low: CheckButton = panel.get_node("PanelMargin/MainVBox/LowEffectCheck")
		low.button_pressed = not low.button_pressed
		t.that(not log_label.visible, "low-effect preference preserves manual collapse")
		t.eq(ec.get("event_log_visible"), true, "manual collapse does not disable event history")
		checkbox.button_pressed = false
		checkbox.button_pressed = true
		t.that(log_label.visible, "explicit event preference change shows the log again")
		t.eq(ec.event_history.size(), recorded, "collapse and preference edits preserve history")
	_cleanup_save_slot(9)
	await main.audio_manager.drain_for_exit()
	main.queue_free()
	await _flush()


# === P4: Result panel ===
func _test_result_panel(t: TestAssert) -> void:
	print("  [P4] result panel")

	var panel = ResultScene.instantiate()
	get_root().add_child(panel)
	await process_frame

	t.that(not panel.visible, "starts hidden")

	panel.show_result({
		"winner_name": "海方",
		"winner_color": Color(0.2, 0.49, 1.0),
		"reason_text": "击败全部对手",
		"duration_seconds": 222.0,
		"occupation_rates": {
			GameConfig.Faction.BLUE: 0.48,
			GameConfig.Faction.RED: 0.22,
			GameConfig.Faction.GREEN: 0.18,
			GameConfig.Faction.YELLOW: 0.12,
		},
		"peak_active_bullets": 126,
		"event_count": 8,
	})

	t.that(panel.visible, "visible after show_result")
	t.that(panel.title_label.text.containsn("海方"), "title contains winner name")
	t.that(panel.reason_label.text.containsn("击败全部对手"), "reason label correct")
	t.that(panel.duration_label.text.containsn("03:42"), "duration formatted 03:42")
	t.that(panel.occupation_label.text.containsn("48%"), "occupation shows 48%")
	t.that(panel.stats_label.text.containsn("126"), "stats shows peak bullets")
	t.that(panel.stats_label.text.containsn("8"), "stats shows event count")

	panel.queue_free()
	await process_frame


func _cleanup_save_slot(slot: int) -> void:
	for ext in ["", ".bak", ".tmp"]:
		var p := ProjectSettings.globalize_path("user://ballwar_save_slot_%d.save%s" % [slot, ext])
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)
