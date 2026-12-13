extends SceneTree

# G5-E4-B1 real-window probe: formal industrialization at 260/270 s, reward
# delivery and the war review facts. It only observes; it never edits the match.

const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")

const GRID: int = 40
const SEED: int = 20002
const PREVIEW: int = 15600
const APPLY: int = 16200

var _main = null
var _shot_dir: String = ""


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_shot_dir = OS.get_environment("G5E4B1_SHOT_DIR").strip_edges()
	if _shot_dir != "":
		DirAccess.make_dir_recursive_absolute(_shot_dir)
	GameConfig.reset_runtime_defaults()
	_main = MainScene.new()
	_main.name = "G5E4B1Probe"
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = SEED
	get_root().add_child(_main)
	await process_frame
	var config := FormalMatchConfigScript.make(
		"spectate", -1, [2, 2, 2, 2], [0, 1, 2, 3], SEED, GRID,
		"elimination", 15, 0, 2, 5, true,
		MapRules.CLASSIC_PLAINS, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_DYNAMIC,
		FormalMatchConfigScript.EVENT_INDUSTRIALIZATION,
		FormalMatchConfigScript.EVENT_VERSION_INDUSTRIALIZATION,
		FormalMatchConfigScript.INDUSTRIALIZATION_PREVIEW_TICK,
		FormalMatchConfigScript.INDUSTRIALIZATION_APPLY_TICK,
		0
	)
	if not _main.start_formal_match(config):
		printerr("[E4B1] match failed")
		quit(2)
		return
	Engine.physics_ticks_per_second = MatchClock.TICKS_PER_SECOND * 10
	Engine.time_scale = 10.0
	Engine.max_physics_steps_per_frame = maxi(Engine.max_physics_steps_per_frame, 30)
	var preview_done: bool = false
	var apply_done: bool = false
	var guard: int = 0
	while int(_main.match_tick) < APPLY + 120 and not _main.is_game_over and guard < 90000:
		guard += 1
		await physics_frame
		var tick: int = int(_main.match_tick)
		if not preview_done and tick >= PREVIEW + 30:
			preview_done = true
			_hide_formal_panel()
			await _shot("e4b1_preview")
		if not apply_done and tick >= APPLY + 30:
			apply_done = true
			await _shot("e4b1_apply")
	if preview_done and apply_done:
		_main.open_war_review()
		await create_timer(0.3).timeout
		await _shot("e4b1_review")
		_main.close_war_review()
	print("[E4B1] END tick=%d over=%s announced=%s triggered=%d statuses=%s" % [
		int(_main.match_tick), str(_main.is_game_over),
		str(_main.runtime.phase_event.is_announced()) if _main.runtime.phase_event != null else "none",
		int(_main.runtime.phase_event.triggered_tick()) if _main.runtime.phase_event != null else -1,
		_statuses(),
	])
	Engine.time_scale = 1.0
	Engine.physics_ticks_per_second = MatchClock.TICKS_PER_SECOND
	var audio = _main.get("audio_manager")
	if audio != null and is_instance_valid(audio) and audio.has_method("stop_all"):
		audio.stop_all()
	await create_timer(0.3).timeout
	if _main.get_parent() != null:
		_main.get_parent().remove_child(_main)
	_main.free()
	_main = null
	await create_timer(0.1).timeout
	quit(0)


func _hide_formal_panel() -> void:
	if _main == null or _main.game_layer == null:
		return
	var panel = _main.game_layer.get_node_or_null("FormalMatchPanel")
	if panel != null:
		panel.visible = false


func _statuses() -> String:
	var parts: Array = []
	for faction in range(4):
		parts.append("%d:%s/%d" % [
			faction,
			str(_main.runtime.phase_event.faction_status(faction)),
			int(_main.runtime.phase_event.faction_actual_amount(faction)),
		])
	return " ".join(parts)


func _shot(name: String) -> void:
	if _shot_dir == "" or DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	var image: Image = get_root().get_texture().get_image()
	if image == null:
		return
	var path: String = _shot_dir.path_join("%s.png" % name)
	var error: Error = image.save_png(path)
	print("[E4B1] shot %s -> %s rc=%d" % [name, path, int(error)])
