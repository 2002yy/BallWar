extends SceneTree

# V07-0 small normal-load real-window performance probe (no 72-run matrix).
# Runs classic 4-faction and central 7-faction at the requested real resolution
# and reports frame-time percentiles for a few hundred live frames.

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
const SEED: int = 20505
const WARM_TICKS: int = 300
const SAMPLE_FRAMES: int = 300
const MAPS := [MapRules.CLASSIC_PLAINS, MapRules.CENTRAL_CITADEL]

var _main = null
var _out: Array = []


func _initialize() -> void:
	call_deferred("_run")


func _config(map_id: String) -> Dictionary:
	var fc: int = MapRules.faction_count(map_id)
	var controllers: Array = []
	var personalities: Array = []
	for f in range(fc):
		controllers.append(int(FactionAIState.Controller.AI))
		personalities.append(f % 4)
	return FormalMatchConfigScript.make(
		"spectate", -1, controllers, personalities, SEED,
		MapRules.default_grid_size(map_id), "elimination", 15, 0,
		int(FactionAIState.PROFILE_VERSION), 5, true, map_id, MapRules.DEFAULT_VERSION,
		MapRules.TERRITORY_CLASSIC, FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0, 0, 0.0, 0.0, 0.0, 0.0,
		FormalMatchConfigScript.GRAVITY_MODEL, 0, 1
	)


func _percentile(sorted_values: Array, p: float) -> float:
	if sorted_values.is_empty():
		return 0.0
	var idx: int = clampi(int(round(p * float(sorted_values.size() - 1))), 0, sorted_values.size() - 1)
	return float(sorted_values[idx])


func _run() -> void:
	_main = MAIN_SCENE.instantiate()
	_main.name = "V070PerfProbeMain"
	root.add_child(_main)
	for _i in range(8):
		await process_frame
	if _main.audio_manager != null:
		_main.audio_manager.set_enabled(false)
	_main.selected_palette_name = str(GameConfig.get_palette_names()[0])
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_save_slot = 5
	_main.match_seed = SEED
	for map_id in MAPS:
		SaveFlowController._remove_if_exists(_main._get_save_path(5))
		var started: bool = _main.start_formal_match(_config(map_id))
		if not started:
			print("[V070Perf] FAIL start %s" % map_id)
			continue
		await process_frame
		var cmd_panel = _main.game_layer.get_node_or_null("FormalMatchPanel")
		if cmd_panel != null and is_instance_valid(cmd_panel) and cmd_panel.has_method("_toggle_panel_visibility"):
			if not bool(cmd_panel.get("_panel_collapsed")):
				cmd_panel._toggle_panel_visibility()
		var guard: int = 0
		while _main.match_tick < WARM_TICKS and guard < 3600:
			guard += 1
			await physics_frame
		var frame_ms: Array = []
		var slow_indices: Array = []
		var tick_start: int = int(_main.match_tick)
		var wall_start: int = Time.get_ticks_usec()
		for sample_i in range(SAMPLE_FRAMES):
			var t0: int = Time.get_ticks_usec()
			await process_frame
			var dt_ms: float = float(Time.get_ticks_usec() - t0) / 1000.0
			frame_ms.append(dt_ms)
			if dt_ms > 33.4:
				slow_indices.append("%d:%.1fms" % [sample_i, dt_ms])
		var wall_s: float = float(Time.get_ticks_usec() - wall_start) / 1000000.0
		var sorted_ms: Array = frame_ms.duplicate()
		sorted_ms.sort()
		var sum_ms: float = 0.0
		for v in frame_ms:
			sum_ms += float(v)
		var entry := {
			"map_id": map_id,
			"root": [root.size.x, root.size.y],
			"logical_view": [_main._view_size.x, _main._view_size.y],
			"frames": SAMPLE_FRAMES,
			"wall_seconds": snappedf(wall_s, 0.01),
			"sim_ticks": int(_main.match_tick) - tick_start,
			"avg_ms": snappedf(sum_ms / float(SAMPLE_FRAMES), 0.01),
			"p50_ms": snappedf(_percentile(sorted_ms, 0.50), 0.01),
			"p95_ms": snappedf(_percentile(sorted_ms, 0.95), 0.01),
			"p99_ms": snappedf(_percentile(sorted_ms, 0.99), 0.01),
			"max_ms": snappedf(float(sorted_ms[sorted_ms.size() - 1]), 0.01),
			"active_bullets": int(_main.runtime.bullet_pool.get_active_count()),
			"fps": int(Engine.get_frames_per_second()),
			"slow_frames_over_33ms": ";".join(slow_indices),
			"external_stress_note": OS.get_environment("V070_PERF_NOTE"),
		}
		_out.append(entry)
		print("[V070Perf] %s root=%s avg=%.2f p50=%.2f p95=%.2f p99=%.2f max=%.2f ticks=%d bullets=%d slow=[%s]" % [
			map_id, str(root.size), entry["avg_ms"], entry["p50_ms"], entry["p95_ms"], entry["p99_ms"], entry["max_ms"],
			int(entry["sim_ticks"]), int(entry["active_bullets"]), String(entry["slow_frames_over_33ms"]),
		])
		_main._cleanup_game_layer()
		for _i in range(4):
			await process_frame
	var out_dir: String = OS.get_environment("CAPTURE_OUT")
	if out_dir != "":
		DirAccess.make_dir_recursive_absolute(out_dir)
		var f := FileAccess.open("%s/v070_perf_%dx%d.json" % [out_dir, root.size.x, root.size.y], FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify({"root": [root.size.x, root.size.y], "note": OS.get_environment("V070_PERF_NOTE"), "entries": _out}, "  "))
			f.close()
	print("[V070Perf] done")
	quit(0)
