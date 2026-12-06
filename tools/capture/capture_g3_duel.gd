extends SceneTree

# G3-A real-window evidence. Starts the debug bullet duel lab, advances fixed
# ticks, and captures collision-off / collision-on / scenario B / scenario C.
# Read-only with respect to production rules; the lab itself is debug-only.

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const LAYOUTS = preload("res://scripts/FortressLayouts.gd")

var _main = null
var _out_dir: String = ""
var _shot_count: int = 0
var _exit_code: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_out_dir = _env_string("CAPTURE_OUT", ProjectSettings.globalize_path("user://g3a_capture"))
	DirAccess.make_dir_recursive_absolute(_out_dir)
	_main = MAIN_SCENE.instantiate()
	_main.name = "G3ADuelProbe"
	get_root().add_child(_main)
	for i in range(8):
		await process_frame
	_main.selected_grid_size = 40
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_time_limit_minutes = 5
	_main.selected_save_slot = 5
	_main.match_seed = 20001

	await _run_case("A_off", "A", false, 4.0)
	await _run_case("A_on", "A", true, 4.0)
	await _run_impact("A_impact")
	await _run_case("B_on", "B", true, 4.0)
	await _run_case_c("C_direct", 0.0, 0.0, 4.0)
	await _run_case_c("C_stagger", 0.5, 8.0, 4.0)

	print("[G3ACapture] done exit=%d shots=%d" % [_exit_code, _shot_count])
	quit(_exit_code)


func _run_case(label: String, scenario: String, collision_enabled: bool, seconds: float) -> void:
	if not _main.start_bullet_collision_lab(40, scenario, collision_enabled):
		print("[G3ACapture] ERROR: lab start failed for %s" % label)
		_exit_code = 4
		return
	await _advance(seconds)
	var pool = _main.runtime.bullet_pool
	var lab = _lab()
	var shots: int = int(lab._shots) if lab != null else -1
	var left_reached: int = int(lab._reached_left) if lab != null else -1
	var right_reached: int = int(lab._reached_right) if lab != null else -1
	print("[G3ACapture] %s scenario=%s collision=%s shots=%d pairs=%d active=%d reached_left=%d reached_right=%d" % [
		label, scenario, str(collision_enabled), shots,
		int(pool.bullet_collision_pairs_total), int(pool.get_active_count()), left_reached, right_reached])
	await _shot(label)


func _run_impact(label: String) -> void:
	if not _main.start_bullet_collision_lab(40, "A", true):
		print("[G3ACapture] ERROR: lab start failed for %s" % label)
		_exit_code = 4
		return
	var guard: int = 0
	while guard < 4000:
		guard += 1
		if _main.runtime.bullet_pool.bullet_collision_pairs_total > 0:
			break
		await process_frame
	await _shot(label)
	print("[G3ACapture] %s impact pairs=%d active=%d" % [
		label, int(_main.runtime.bullet_pool.bullet_collision_pairs_total),
		int(_main.runtime.bullet_pool.get_active_count())])


func _run_case_c(label: String, delay: float, angle_degrees: float, seconds: float) -> void:
	if not _main.start_bullet_collision_lab(40, "C", true):
		print("[G3ACapture] ERROR: lab start failed for %s" % label)
		_exit_code = 4
		return
	await _advance(1.0)
	var lab = _lab()
	if lab != null:
		lab._right_delay = delay
		lab._right_angle = deg_to_rad(angle_degrees)
		lab._fire_manual()
	await _advance(seconds)
	var pool = _main.runtime.bullet_pool
	var shots: int = int(lab._shots) if lab != null else -1
	var left_reached: int = int(lab._reached_left) if lab != null else -1
	var right_reached: int = int(lab._reached_right) if lab != null else -1
	print("[G3ACapture] %s scenario=C collision=true shots=%d pairs=%d active=%d reached_left=%d reached_right=%d delay=%.1f angle=%.0f" % [
		label, shots, int(pool.bullet_collision_pairs_total), int(pool.get_active_count()),
		left_reached, right_reached, delay, angle_degrees])
	await _shot(label)


func _lab():
	if _main == null or _main.game_layer == null:
		return null
	return _main.game_layer.get_node_or_null("BulletDuelLab")


func _advance(target_seconds: float) -> void:
	var target: float = float(_main.game_elapsed_time) + target_seconds
	var guard: int = 0
	while guard < 20000:
		guard += 1
		if _main == null or not is_instance_valid(_main):
			return
		if float(_main.game_elapsed_time) >= target:
			return
		await process_frame


func _shot(label: String) -> void:
	await RenderingServer.frame_post_draw
	var texture: ViewportTexture = get_root().get_texture()
	if texture == null:
		_exit_code = 3
		return
	var image: Image = texture.get_image()
	if image == null:
		_exit_code = 3
		return
	_shot_count += 1
	var path: String = "%s/%02d_%s.png" % [_out_dir, _shot_count, label]
	image.save_png(path)
	print("[G3ACapture] shot %s" % path)


func _env_string(key: String, fallback: String) -> String:
	var value: String = OS.get_environment(key).strip_edges()
	return value if not value.is_empty() else fallback
