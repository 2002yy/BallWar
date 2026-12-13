extends SceneTree

# G5-D2 real-window probe: pause-panel entry, mid-match review page, end-of-match
# review page. It only opens the read-only view; it never edits the match.

const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")

const GRID: int = 40
const SEED: int = 20002
const MID_TICK: int = 21700

var _main = null
var _shot_dir: String = ""


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_shot_dir = OS.get_environment("G5D2_SHOT_DIR").strip_edges()
	if _shot_dir != "":
		DirAccess.make_dir_recursive_absolute(_shot_dir)
	GameConfig.reset_runtime_defaults()
	_main = MainScene.new()
	_main.name = "G5D2Probe"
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
		MapRules.CLASSIC_PLAINS, MapRules.DEFAULT_VERSION,
		MapRules.TERRITORY_NEUTRAL_EXPERIMENT,
		FormalMatchConfigScript.RULE_DYNAMIC,
		FormalMatchConfigScript.EVENT_CENTRAL_COLLAPSE,
		FormalMatchConfigScript.EVENT_VERSION_CENTRAL,
		FormalMatchConfigScript.CENTRAL_PREVIEW_TICK,
		FormalMatchConfigScript.CENTRAL_APPLY_TICK,
		0
	)
	if not _main.start_formal_match(config):
		printerr("[G5D2] match failed")
		quit(2)
		return
	if _main.runtime.war_review == null:
		printerr("[G5D2] recorder was not enabled by default")
		quit(3)
		return

	Engine.physics_ticks_per_second = MatchClock.TICKS_PER_SECOND * 10
	Engine.time_scale = 10.0
	Engine.max_physics_steps_per_frame = maxi(Engine.max_physics_steps_per_frame, 30)
	var mid_done: bool = false
	var end_done: bool = false
	var guard: int = 0
	while not end_done and guard < 90000:
		guard += 1
		await physics_frame
		var tick: int = int(_main.match_tick)
		if not mid_done and tick >= MID_TICK:
			mid_done = true
			_main._toggle_pause()
			await create_timer(0.2).timeout
			await _shot("d2_pause_button")
			_main.open_war_review()
			await create_timer(0.3).timeout
			await _shot("d2_review_mid")
			DisplayServer.window_set_size(Vector2i(761, 517))
			await create_timer(0.4).timeout
			await _shot("d2_review_small")
			DisplayServer.window_set_size(Vector2i(1120, 720))
			await create_timer(0.4).timeout
			_main.close_war_review()
			await create_timer(0.1).timeout
			_main._toggle_pause()
		if _main.is_game_over:
			end_done = true
	if _main.is_game_over:
		await create_timer(0.5).timeout
		_main.open_war_review()
		await create_timer(0.3).timeout
		await _shot("d2_review_end")
		_main.close_war_review()
	print("[G5D2] END tick=%d game_over=%s records=%d summaries=%d compacted=%d" % [
		int(_main.match_tick), str(_main.is_game_over),
		_main.runtime.war_review.records.size() if _main.runtime.war_review != null else -1,
		_main.runtime.war_review.summary_count() if _main.runtime.war_review != null else -1,
		_main.runtime.war_review.compacted_count() if _main.runtime.war_review != null else -1,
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


func _shot(name: String) -> void:
	if _shot_dir == "" or DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	var image: Image = get_root().get_texture().get_image()
	if image == null:
		return
	var path: String = _shot_dir.path_join("%s.png" % name)
	var error: Error = image.save_png(path)
	print("[G5D2] shot %s -> %s rc=%d" % [name, path, int(error)])
