extends SceneTree

# G3-B real-window evidence.
#
# A/B: captures both a mid-round state (4 s, comparable to the G3-A sheet) and
# the settled end state after all five volleys have left the board.
# C: 2x2 control matrix (delay x angle) with one controlled shot per case.
#
# "breakthrough" = the bullet entered an enemy cell and captured it. The lab
# disables turret hit checks, so this is NOT turret damage.
#
# Usage: CAPTURE_OUT=<dir> godot --fixed-fps 60 --path . --script res://tools/capture/capture_g3_duel.gd

const MAIN_SCENE = preload("res://scenes/Main.tscn")

var _main = null
var _out_dir: String = ""
var _shot_count: int = 0
var _exit_code: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_out_dir = _env_string("CAPTURE_OUT", ProjectSettings.globalize_path("user://g3b_capture"))
	DirAccess.make_dir_recursive_absolute(_out_dir)
	_main = MAIN_SCENE.instantiate()
	_main.name = "G3BDuelProbe"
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
	await _run_case_c("C00", 0.0, 0.0)
	await _run_case_c("C10", 0.5, 0.0)
	await _run_case_c("C01", 0.0, 8.0)
	await _run_case_c("C11", 0.5, 8.0)

	print("[G3BCapture] done exit=%d shots=%d" % [_exit_code, _shot_count])
	quit(_exit_code)


func _run_case(label: String, scenario: String, collision_enabled: bool, mid_seconds: float) -> void:
	if not _main.start_bullet_collision_lab(40, scenario, collision_enabled):
		print("[G3BCapture] ERROR: lab start failed for %s" % label)
		_exit_code = 4
		return
	var lab = _lab()
	await _advance(mid_seconds)
	_report(label + "_mid", scenario, collision_enabled)
	await _shot(label + "_mid")
	await _advance_until_settled(lab, 40.0)
	_report(label + "_final", scenario, collision_enabled)
	await _shot(label + "_final")


func _run_impact(label: String) -> void:
	if not _main.start_bullet_collision_lab(40, "A", true):
		print("[G3BCapture] ERROR: lab start failed for %s" % label)
		_exit_code = 4
		return
	var guard: int = 0
	while guard < 4000:
		guard += 1
		if _main.runtime.bullet_pool.bullet_collision_pairs_total > 0:
			break
		await process_frame
	_report(label, "A", true)
	await _shot(label)


func _run_case_c(label: String, delay: float, angle_degrees: float) -> void:
	if not _main.start_bullet_collision_lab(40, "C", true):
		print("[G3BCapture] ERROR: lab start failed for %s" % label)
		_exit_code = 4
		return
	var lab = _lab()
	await _advance(1.0)
	if lab != null:
		lab._right_delay = delay
		lab._right_angle = deg_to_rad(angle_degrees)
		lab._fire_manual()
	else:
		print("[G3BCapture] ERROR: no lab for %s" % label)
		_exit_code = 5
		return
	await _advance_until_settled(lab, 20.0)
	_report(label, "C", true)
	await _shot(label)


func _report(label: String, scenario: String, collision_enabled: bool) -> void:
	var pool = _main.runtime.bullet_pool
	var lab = _lab()
	var shots: int = int(lab._shots) if lab != null else -1
	var left: int = int(lab._reached_left) if lab != null else -1
	var right: int = int(lab._reached_right) if lab != null else -1
	var counts: Dictionary = _main.runtime.battlefield.count_cells_by_team()
	var delta: Array = [
		int(counts.get(0, 0)) - 400, int(counts.get(1, 0)) - 400,
		int(counts.get(2, 0)) - 400, int(counts.get(3, 0)) - 400,
	]
	print("[G3BCapture] %s scenario=%s collision=%s t=%.2f shots=%d pairs=%d active=%d breakthrough_left=%d breakthrough_right=%d territory_delta=%s" % [
		label, scenario, str(collision_enabled), float(_main.game_elapsed_time), shots,
		int(pool.bullet_collision_pairs_total), int(pool.get_active_count()),
		left, right, JSON.stringify(delta)])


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


func _advance_until_settled(lab, max_seconds: float) -> void:
	var target: float = float(_main.game_elapsed_time) + max_seconds
	var guard: int = 0
	while guard < 40000:
		guard += 1
		if _main == null or not is_instance_valid(_main):
			return
		if float(_main.game_elapsed_time) >= target:
			return
		var pool = _main.runtime.bullet_pool
		var idle: bool = pool == null or int(pool.get_active_count()) == 0
		var pending: bool = lab != null and not lab._pending.is_empty()
		var volleys_done: bool = lab == null or int(lab._volleys) >= 5 or String(lab._scenario) == "C"
		if idle and not pending and volleys_done and guard > 8:
			# One more frame so the capture shows the settled board.
			await process_frame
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
	print("[G3BCapture] shot %s" % path)


func _env_string(key: String, fallback: String) -> String:
	var value: String = OS.get_environment(key).strip_edges()
	return value if not value.is_empty() else fallback
