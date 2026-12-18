extends SceneTree

# V07-2 real-window A/B performance probe (V07-1 vs V07-2): normal classic
# spectate and a deterministic high-fire flood scenario. Frame-time percentiles
# only; presentation capture helper, no production behavior changed.

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
const SEED: int = 20505
const WARM_TICKS: int = 300
const HIGH_FIRE_WARM: int = 110
const SAMPLE_FRAMES: int = 240

var _main = null
var _entries: Array = []


func _initialize() -> void:
	call_deferred("_run")


func _config() -> Dictionary:
	return FormalMatchConfigScript.make(
		"spectate", -1, [2, 2, 2, 2], [0, 1, 2, 3], SEED, 40,
		"elimination", 15, 0, int(FactionAIState.PROFILE_VERSION), 5, true,
		MapRules.CLASSIC_PLAINS, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0, 0, 0.0, 0.0, 0.0, 0.0,
		FormalMatchConfigScript.GRAVITY_MODEL, 0, 1
	)


func _percentile(sorted_values: Array, p: float) -> float:
	if sorted_values.is_empty():
		return 0.0
	var idx: int = clampi(int(round(p * float(sorted_values.size() - 1))), 0, sorted_values.size() - 1)
	return float(sorted_values[idx])


func _start() -> bool:
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
	var ok: bool = _main.start_formal_match(_config())
	for _i in range(3):
		await process_frame
	return ok


func _sample(label: String) -> void:
	var peak_particles := 0
	var peak_effects := 0
	var temporary_children := 0
	var board: Rect2 = _main.runtime.current_layout.get("battlefield_rect", Rect2())
	var frame_ms: Array = []
	var slow: Array = []
	var bullets: Array = []
	var tick_start: int = int(_main.match_tick)
	var wall_start: int = Time.get_ticks_usec()
	for i in range(SAMPLE_FRAMES):
		var t0: int = Time.get_ticks_usec()
		await process_frame
		var dt: float = float(Time.get_ticks_usec() - t0) / 1000.0
		frame_ms.append(dt)
		if "battle_fx" in _main and is_instance_valid(_main.battle_fx):
			var fx = _main.battle_fx
			peak_particles = maxi(peak_particles, fx.particles)
			peak_effects = maxi(peak_effects, fx.effects.size())
			temporary_children = maxi(temporary_children, fx.get_child_count())
		if dt > 33.4:
			slow.append("%d:%.1f" % [i, dt])
		if _main.runtime != null and _main.runtime.bullet_pool != null:
			bullets.append(int(_main.runtime.bullet_pool.get_active_count()))
	var wall_s: float = float(Time.get_ticks_usec() - wall_start) / 1000000.0
	var sorted_ms: Array = frame_ms.duplicate()
	sorted_ms.sort()
	var sorted_b: Array = bullets.duplicate()
	sorted_b.sort()
	var sum_ms: float = 0.0
	for v in frame_ms:
		sum_ms += float(v)
	var entry := {
		"label": label,
		"root": [root.size.x, root.size.y],
		"logical_view": [_main._view_size.x, _main._view_size.y],
		"frames": SAMPLE_FRAMES,
		"board_px": board.size.x * minf(root.size.x / 1120.0, root.size.y / 720.0),
		"peak_particles": peak_particles,
		"peak_effects": peak_effects,
		"temporary_children": temporary_children,
		"wall_seconds": snappedf(wall_s, 0.01),
		"sim_ticks": int(_main.match_tick) - tick_start,
		"avg_ms": snappedf(sum_ms / float(SAMPLE_FRAMES), 0.01),
		"p50_ms": snappedf(_percentile(sorted_ms, 0.50), 0.01),
		"p95_ms": snappedf(_percentile(sorted_ms, 0.95), 0.01),
		"p99_ms": snappedf(_percentile(sorted_ms, 0.99), 0.01),
		"max_ms": snappedf(float(sorted_ms[sorted_ms.size() - 1]), 0.01),
		"bullets_p50": int(_percentile(sorted_b, 0.50)),
		"bullets_max": int(sorted_b[sorted_b.size() - 1]) if not sorted_b.is_empty() else 0,
		"slow_frames_over_33ms": ";".join(slow),
		"external_note": OS.get_environment("V072_PERF_NOTE"),
	}
	_entries.append(entry)
	print("[V072Perf] %s avg=%.2f p50=%.2f p95=%.2f p99=%.2f max=%.2f bullets p50=%d max=%d ticks=%d slow=%d" % [
		label, entry["avg_ms"], entry["p50_ms"], entry["p95_ms"], entry["p99_ms"], entry["max_ms"],
		entry["bullets_p50"], entry["bullets_max"], entry["sim_ticks"], slow.size()])


func _run() -> void:
	_main = MAIN_SCENE.instantiate()
	_main.name = "V072PerfProbeMain"
	root.add_child(_main)
	for _i in range(8):
		await process_frame
	if _main.audio_manager != null:
		_main.audio_manager.set_enabled(false)
	_main.selected_palette_name = str(GameConfig.get_palette_names()[0])
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_save_slot = 5
	_main.match_seed = SEED

	# Scenario 1: normal classic spectate.
	if await _start():
		var guard: int = 0
		while _main.match_tick < WARM_TICKS and guard < 3600:
			guard += 1
			await physics_frame
		await _sample("normal_classic")
		_main._cleanup_game_layer()
		for _i in range(4):
			await process_frame

	# Scenario 2: high fire flood (4 factions, 900 inventory each).
	if await _start():
		var guard2: int = 0
		while _main.match_tick < HIGH_FIRE_WARM and guard2 < 3600:
			guard2 += 1
			await physics_frame
		var fs = _main.runtime.fire_system
		if fs != null:
			for f in range(4):
				fs.grant_initial_inventory(f, 900)
				fs.set_reserve_target(f, 0)
			for f in range(4):
				_main._request_fire_flood(f, int(FactionAIState.Controller.AI))
		for _i in range(36):
			await physics_frame
		await _sample("high_fire_classic")
		_main._cleanup_game_layer()
		for _i in range(4):
			await process_frame

	var out_dir: String = OS.get_environment("CAPTURE_OUT")
	if out_dir != "":
		DirAccess.make_dir_recursive_absolute(out_dir)
		var f := FileAccess.open("%s/v072_perf_%s_%dx%d.json" % [out_dir, OS.get_environment("V072_PERF_TAG"), root.size.x, root.size.y], FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify({"tag": OS.get_environment("V072_PERF_TAG"), "root": [root.size.x, root.size.y],
				"note": OS.get_environment("V072_PERF_NOTE"), "entries": _entries}, "  "))
			f.close()
	print("[V072Perf] done")
	quit(0)
