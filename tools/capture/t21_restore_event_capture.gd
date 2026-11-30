extends SceneTree

# Windowed evidence for T2.2-C1-H: save while an event is presenting, continue,
# capture the re-presented stage and the frame after the event finished.
# Run without --headless:
#   T21_CAPTURE_DIR=<dir> godot --path . --script res://tools/capture/t21_restore_event_capture.gd

const MainScene = preload("res://scripts/Main.gd")

var _main: Node2D
var _capture_dir: String = ""


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_capture_dir = OS.get_environment("T21_CAPTURE_DIR")
	if _capture_dir == "":
		_capture_dir = ProjectSettings.globalize_path("user://")
	DirAccess.make_dir_recursive_absolute(_capture_dir)
	GameConfig.reset_runtime_defaults()
	_main = MainScene.new()
	_main.selected_grid_size = 20
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_time_limit_minutes = 5
	_main.selected_save_slot = 1
	GameConfig.set_palette_by_name("经典")
	GameConfig.set_quality_by_name(GameConfig.QUALITY_MEDIUM)
	GameConfig.set_game_mode_by_name(GameConfig.GAME_MODE_BASIC)
	GameConfig.set_time_limit_minutes(5)
	root.add_child(_main)
	_main._start_game(20, true, false)
	await _frames(3)

	var ec = _main.runtime.event_controller
	var started: bool = false
	for attempt in range(16):
		ec.random_source.seed = 8100 + attempt
		ec._start_event_round()
		if ec.is_presenting_event:
			started = true
			break
	if not started:
		printerr("[T21CAP] could not start an event round")
		quit(2)
		return
	# Keep enough time to see the resumed stage after the restore barrier.
	ec._presentation_time_left = 4.0
	var save_result: Dictionary = _main._save_game_progress()
	if not bool(save_result.get("ok", false)):
		printerr("[T21CAP] save failed: %s" % str(save_result.get("error_message", "")))
		quit(3)
		return
	print("[T21CAP] saved event pending=%s remaining=4.0" % str(ec._pending_simulation_state()))
	_main._save_and_exit_to_menu()
	await _frames(3)

	_main.selected_save_slot = 1
	_main.selected_quality_name = GameConfig.QUALITY_LOW
	GameConfig.set_quality_by_name(GameConfig.QUALITY_LOW)
	_main._continue_saved_game()
	await _frames(1)
	var ec2 = _main.runtime.event_controller
	var guard: int = 0
	while bool(_main._restore_barrier_active) and guard < 600:
		await process_frame
		guard += 1
	await _frames(3)
	var view = _main.runtime.event_view
	print("[T21CAP] after continue presenting=%s remaining=%.3f visible=%s playing=%s" % [
		str(ec2.is_presenting_event),
		float(ec2._presentation_time_left),
		str(view.visible),
		str(view._is_playing),
	])
	await _capture("01_after_continue")

	guard = 0
	while bool(ec2.is_presenting_event) and guard < 900:
		await physics_frame
		guard += 1
	await _frames(4)
	print("[T21CAP] after finish presenting=%s visible=%s playing=%s" % [
		str(ec2.is_presenting_event),
		str(view.visible),
		str(view._is_playing),
	])
	await _capture("02_after_finish")

	_main._save_and_exit_to_menu()
	await _frames(2)
	quit(0)


func _frames(count: int) -> void:
	for i in range(count):
		await process_frame


func _capture(name: String) -> void:
	await RenderingServer.frame_post_draw
	var image: Image = root.get_texture().get_image()
	if image == null:
		printerr("[T21CAP] no viewport image")
		return
	var path: String = _capture_dir.path_join("t21_restore_event_%s.png" % name)
	var error: Error = image.save_png(path)
	print("[T21CAP] %s -> %s (%s)" % [name, path, error_string(error)])
