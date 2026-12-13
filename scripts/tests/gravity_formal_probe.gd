extends SceneTree

# G5-E4-B2 real-window probe: formal 45% gravity lens preview, active window,
# field hint, end and war review. Read-only.

const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")

const GRID: int = 40
const SEED: int = 20002
const PREVIEW: int = 21000
const APPLY: int = 21600
const END: int = 24300

var _main = null
var _shot_dir: String = ""


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_shot_dir = OS.get_environment("G5E4B2_SHOT_DIR").strip_edges()
	if _shot_dir != "":
		DirAccess.make_dir_recursive_absolute(_shot_dir)
	var grid: int = GRID
	var grid_text: String = OS.get_environment("G5E4B2_GRID").strip_edges()
	if grid_text.is_valid_int():
		grid = int(grid_text)
	GameConfig.reset_runtime_defaults()
	_main = MainScene.new()
	_main.name = "G5E4B2Probe"
	_main.selected_grid_size = grid
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = SEED
	get_root().add_child(_main)
	await process_frame
	var config := FormalMatchConfigScript.make(
		"spectate", -1, [2, 2, 2, 2], [0, 1, 2, 3], SEED, grid,
		"elimination", 15, 0, 2, 5, true,
		MapRules.CLASSIC_PLAINS, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_DYNAMIC,
		FormalMatchConfigScript.EVENT_GRAVITY_LENS,
		FormalMatchConfigScript.EVENT_VERSION_GRAVITY,
		FormalMatchConfigScript.GRAVITY_PREVIEW_TICK,
		FormalMatchConfigScript.GRAVITY_APPLY_TICK,
		0,
		FormalMatchConfigScript.GRAVITY_END_TICK,
		FormalMatchConfigScript.GRAVITY_OUTER_RATIO,
		FormalMatchConfigScript.GRAVITY_TURN_RATE,
		FormalMatchConfigScript.GRAVITY_CORE_CELLS,
		FormalMatchConfigScript.GRAVITY_FALLOFF,
		FormalMatchConfigScript.GRAVITY_MODEL
	)
	if not _main.start_formal_match(config):
		printerr("[E4B2] match failed")
		quit(2)
		return
	Engine.physics_ticks_per_second = MatchClock.TICKS_PER_SECOND * 10
	Engine.time_scale = 10.0
	Engine.max_physics_steps_per_frame = maxi(Engine.max_physics_steps_per_frame, 30)
	var preview_done: bool = false
	var active_done: bool = false
	var end_done: bool = false
	var guard: int = 0
	while int(_main.match_tick) < END + 120 and not _main.is_game_over and guard < 120000:
		guard += 1
		await physics_frame
		var tick: int = int(_main.match_tick)
		if not preview_done and tick >= PREVIEW + 30:
			preview_done = true
			_hide_formal_panel()
			await _shot("e4b2_preview")
		if not active_done and tick >= APPLY + 60:
			active_done = true
			await _shot("e4b2_active")
		if not end_done and tick >= END + 30:
			end_done = true
			await _shot("e4b2_end")
	if not end_done and _main.runtime.gravity_field != null:
		# The war ended inside the window: the authoritative end path terminated
		# the field early. Never advance a future tick to fake the natural end.
		await create_timer(0.15).timeout
		_hide_formal_panel()
		await _shot("e4b2_end")
	if _main.runtime.gravity_field != null:
		_main.open_war_review()
		await create_timer(0.3).timeout
		await _shot("e4b2_review")
		_main.close_war_review()
	var field = _main.runtime.gravity_field
	print("[E4B2] END tick=%d over=%s announced=%s active=%s ended=%s early=%s early_tick=%d shots=%s/%s/%s" % [
		int(_main.match_tick), str(_main.is_game_over),
		str(field.announced) if field != null else "none",
		str(field.active) if field != null else "none",
		str(field.ended) if field != null else "none",
		str(field.terminated_early) if field != null else "none",
		int(field.terminated_tick) if field != null else -1,
		str(preview_done), str(active_done), str(end_done),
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


func _shot(name: String) -> void:
	if _shot_dir == "" or DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	var image: Image = get_root().get_texture().get_image()
	if image == null:
		return
	var path: String = _shot_dir.path_join("%s.png" % name)
	var error: Error = image.save_png(path)
	print("[E4B2] shot %s -> %s rc=%d" % [name, path, int(error)])
