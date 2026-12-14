extends SceneTree

# F2 read-only metrics probe.
#
# Runs one formal spectate match headlessly with a fixed timestep
# (`--headless --fixed-fps 60`) so the simulation advances as fast as the CPU
# allows instead of waiting real time. Prints one JSON line with cumulative
# fire metrics per faction: production, regular shots fired, flood shots fired,
# inventory peak and how long inventory stayed positive.
#
# Usage:
#   FIRE_PROBE_SEED=1798343750367 FIRE_PROBE_SECONDS=600 \
#   godot --headless --fixed-fps 60 --audio-driver Dummy --path . \
#   --script res://tools/tests/fire_metrics_probe.gd

const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")

const GRID: int = 40

var _main: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _config(seed_value: int) -> Dictionary:
	return FormalMatchConfigScript.make(
		"spectate", -1, [2, 2, 2, 2], [0, 1, 2, 3], seed_value, GRID,
		"elimination", 15, 0, 2, 5, true,
		MapRules.CLASSIC_PLAINS, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0
	)


func _run() -> void:
	var seed_value: int = int(OS.get_environment("FIRE_PROBE_SEED")) if OS.get_environment("FIRE_PROBE_SEED") != "" else 1798343750367
	var max_seconds: float = float(OS.get_environment("FIRE_PROBE_SECONDS")) if OS.get_environment("FIRE_PROBE_SECONDS") != "" else 600.0
	_main = MainScene.new()
	_main.name = "FireMetricsProbe"
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = seed_value
	get_root().add_child(_main)
	await process_frame
	var started: bool = _main.start_formal_match(_config(seed_value))
	if not started:
		print("[FireMetricsProbe] failed to start")
		quit(2)
		return
	await process_frame
	var max_ticks: int = int(max_seconds * MatchClock.TICKS_PER_SECOND)
	while not _main.is_game_over and int(_main.match_tick) < max_ticks:
		await physics_frame
	var fs = _main.runtime.fire_system
	var pool = _main.runtime.bullet_pool
	var per_faction: Array = []
	for faction in range(4):
		per_faction.append({
			"faction": faction,
			"produced": int(fs.accepted_total[faction]) if fs != null else 0,
			"regular_fired": int(fs.drawn_total[faction]) if fs != null else 0,
			"flood_fired": int(fs.flood_emitted_total[faction]) if fs != null else 0,
			"flood_casts": int(fs.flood_casts[faction]) if fs != null else 0,
			"inventory_peak": int(fs.inventory_peak[faction]) if fs != null else 0,
			"inventory_positive_ticks": int(fs.inventory_positive_ticks[faction]) if fs != null else 0,
			"inventory_positive_seconds": float(fs.inventory_positive_ticks[faction]) / float(MatchClock.TICKS_PER_SECOND) if fs != null else 0.0,
		})
	var counts: Dictionary = _main.runtime.battlefield.count_cells_by_team() if _main.runtime.battlefield != null else {}
	var out: Dictionary = {
		"seed": seed_value,
		"ticks": int(_main.match_tick),
		"seconds": float(_main.match_tick) / float(MatchClock.TICKS_PER_SECOND),
		"game_over": bool(_main.is_game_over),
		"fire_system": fs != null,
		"factions": per_faction,
		"peak_active_bullets": int(pool.peak_active_count) if pool != null else 0,
		"active_bullets_end": int(pool.get_active_count()) if pool != null else 0,
		"recycled_total": int(pool.recycled_bullets_total) if pool != null else 0,
		"expired_total": int(pool.expired_bullets_total) if pool != null else 0,
		"territory": counts,
	}
	print("[FireMetricsProbe] " + JSON.stringify(out))
	if _main.get("audio_manager") != null and is_instance_valid(_main.audio_manager):
		_main.audio_manager.stop_all()
	await create_timer(0.12).timeout
	if _main.get_parent() != null:
		_main.get_parent().remove_child(_main)
	_main.free()
	_main = null
	quit(0)
