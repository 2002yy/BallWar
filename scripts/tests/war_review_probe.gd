extends SceneTree

# G5-D1 acceptance probe. Runs one short AI lab twice (recorder off/on) and
# compares a simulation fingerprint; the on run also prints a read-only text
# timeline. The recorder must not change the fingerprint.

const MainScene = preload("res://scripts/Main.gd")
const GRID: int = 20
const RUN_TICKS: int = 6000

var _main = null
var _hashes: Dictionary = {}


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var enabled: bool = OS.get_environment("G5D1_REVIEW").strip_edges() == "1"
	GameConfig.reset_runtime_defaults()
	GameConfig.set_quality_by_name(GameConfig.QUALITY_MEDIUM)
	GameConfig.set_game_mode_by_name(GameConfig.GAME_MODE_BASIC)
	_main = MainScene.new()
	_main.name = "WarReviewProbe"
	_main.match_seed = 20001
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_time_limit_minutes = 10
	_main.selected_save_slot = 8
	get_root().add_child(_main)
	await process_frame
	if not _main.start_ai_lab(GRID, [2, 2, 2, 2], [0, 1, 2, 3], 2):
		printerr("[WarReviewProbe] match failed")
		quit(2)
		return
	if enabled and not _main.enable_war_review():
		printerr("[WarReviewProbe] recorder failed")
		quit(3)
		return
	Engine.physics_ticks_per_second = MatchClock.TICKS_PER_SECOND * 10
	Engine.time_scale = 10.0
	Engine.max_physics_steps_per_frame = maxi(Engine.max_physics_steps_per_frame, 30)
	var guard: int = 0
	while _main.match_tick < RUN_TICKS and guard < 40000:
		guard += 1
		await physics_frame
		if int(_main.match_tick) % 60 == 0:
			_hashes[str(int(_main.match_tick))] = _sim_hash()
	var report: Dictionary = {
		"enabled": enabled,
		"tick": int(_main.match_tick),
		"sim_hashes": _hashes,
		"records": _main.runtime.war_review.export_state() if _main.runtime.war_review != null else {},
		"timeline": _main.runtime.war_review.text_timeline() if _main.runtime.war_review != null else [],
	}
	var file: FileAccess = FileAccess.open("user://war_review_probe.json", FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(report, "", true, true))
		file.close()
	print("[WarReviewProbe] enabled=%s tick=%d hashes=%d records=%d" % [
		str(enabled), int(_main.match_tick), _hashes.size(),
		_main.runtime.war_review.records.size() if _main.runtime.war_review != null else 0,
	])
	if _main.runtime.war_review != null:
		for line in _main.runtime.war_review.text_timeline():
			print("[WarReviewProbe] %s" % line)
	quit(0)


func _sim_hash() -> int:
	var field = _main.runtime.battlefield
	var parts: Array = [field.owners, field.owner_counts, int(field.neutral_count)]
	for faction in range(4):
		var turret = _main.runtime.turrets.get(faction)
		if turret != null and is_instance_valid(turret):
			parts.append([int(turret.health), bool(turret.is_destroyed), float(turret.rotation)])
		var chamber = _main.runtime.chambers.get(faction)
		if chamber != null and is_instance_valid(chamber):
			parts.append([chamber.balls.size(), int(chamber.pending_count)])
	for bullet in _main.runtime.bullet_pool.get_active_bullets():
		if bullet != null and is_instance_valid(bullet) and bool(bullet.is_active):
			parts.append([int(bullet.spawn_serial), bullet.global_position, bullet.direction])
	return hash(parts)
