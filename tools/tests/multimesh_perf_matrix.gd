extends SceneTree

# P4.2 prototype measurement entry: nodes vs MultiMesh bodies vs MultiMesh
# bodies + batched trails. Same scene, seed, tier and simulation rules for all
# three; only scripts/render/BulletRenderMode decides the drawing path.
#
# Env:
#   BALLWAR_BULLET_LAYOUT   nodes | batch | batch_trail (used by the game)
#   BALLWAR_MM_MODE         normal | churn | frozen (default normal)
#   BALLWAR_MM_TIERS        default 0,200,1000,2800,6000
#   BALLWAR_MM_REPS         default 3
#   BALLWAR_MM_SECONDS      default 6
#   BALLWAR_MM_WARMUP       default 1.5
#   BALLWAR_MM_OUT          JSON output path
#   BALLWAR_MM_SHOT_TIER / BALLWAR_MM_SHOT_PATH  optional screenshot
#   BALLWAR_MM_CHURN_RATIO  churn: share of active bullets recycled per second

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const GRID_SIZE: int = 40
const SEED: int = 424242
const MAX_TOPUP_PER_FRAME: int = 400

var _main: Node = null
var _rng := RandomNumberGenerator.new()
var _frames: Array[float] = []
var _sim_ms: Array[float] = []
var _upload_ms: Array[float] = []
var _body_ms: Array[float] = []
var _trail_ms: Array[float] = []
var _draws: Array[int] = []
var _objects: Array[int] = []
var _bullets: Array[int] = []
var _process_ms: Array[float] = []
var _tick_ms: Array[float] = []
var _ticks_per_frame: Array[int] = []
var _last_usec: int = 0
var _phys_start_usec: int = 0

var _mode: String = "normal"
var _reps: int = 3
var _seconds: float = 6.0
var _warmup: float = 1.5
var _tiers: Array = [0, 200, 1000, 2800, 6000]
var _out_path: String = ""
var _shot_tier: int = -1
var _shot_path: String = ""
var _churn_ratio: float = 0.0
var _churn_accum: float = 0.0


func _initialize() -> void:
	call_deferred("_run")


func _env_int(name: String, fallback: int) -> int:
	var raw: String = OS.get_environment(name).strip_edges()
	if raw.is_empty():
		return fallback
	return int(raw)


func _env_float(name: String, fallback: float) -> float:
	var raw: String = OS.get_environment(name).strip_edges()
	if raw.is_empty():
		return fallback
	return float(raw)


func _read_env() -> void:
	var mode: String = OS.get_environment("BALLWAR_MM_MODE").strip_edges().to_lower()
	if mode in ["normal", "churn", "frozen"]:
		_mode = mode
	_reps = maxi(1, _env_int("BALLWAR_MM_REPS", 3))
	_seconds = maxf(1.0, _env_float("BALLWAR_MM_SECONDS", 6.0))
	_warmup = maxf(0.0, _env_float("BALLWAR_MM_WARMUP", 1.5))
	_churn_ratio = _env_float("BALLWAR_MM_CHURN_RATIO", 0.08)
	_out_path = OS.get_environment("BALLWAR_MM_OUT").strip_edges()
	_shot_tier = _env_int("BALLWAR_MM_SHOT_TIER", -1)
	_shot_path = OS.get_environment("BALLWAR_MM_SHOT_PATH").strip_edges()
	var raw_tiers: String = OS.get_environment("BALLWAR_MM_TIERS").strip_edges()
	if not raw_tiers.is_empty():
		_tiers = []
		for part in raw_tiers.split(","):
			var p: String = part.strip_edges()
			if not p.is_empty():
				_tiers.append(int(p))


func _run() -> void:
	_read_env()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = _env_int("BALLWAR_MM_MAX_FPS", 0)
	_main = MAIN_SCENE.instantiate()
	_main.name = "MMPerf"
	get_root().add_child(_main)
	for i in 4:
		await process_frame
	_main.selected_grid_size = GRID_SIZE
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_HIGH
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_time_limit_minutes = 5
	_main.selected_save_slot = 5
	_main.match_seed = SEED
	_main._start_game(GRID_SIZE, true, false)
	for i in 6:
		await process_frame
	# Main applies the saved/user settings on start (default 60 + VSync); the
	# probe measures uncapped rendering, so re-apply after the scene is up.
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = _env_int("BALLWAR_MM_MAX_FPS", 0)
	_rng.seed = SEED
	var pool = _main.runtime.bullet_pool
	pool.clear_active()
	_neutralize_territory()

	var batch = _main.game_layer.find_child("BulletBatchLayer", true, false)
	physics_frame.connect(_on_physics_frame)

	var report: Dictionary = {
		"engine": Engine.get_version_info(),
		"rendering_method": RenderingServer.get_current_rendering_method(),
		"rendering_driver": RenderingServer.get_current_rendering_driver_name(),
		"adapter_name": RenderingServer.get_video_adapter_name(),
		"layout": OS.get_environment("BALLWAR_BULLET_LAYOUT"),
		"layout_resolved": batch.get_metrics()["mode"] if batch != null else "nodes",
		"batch_rendering": batch.get_metrics()["rendering_enabled"] if batch != null else false,
		"mode": _mode,
		"grid": GRID_SIZE,
		"seed": SEED,
		"quality": GameConfig.get_quality_name(),
		"window": str(DisplayServer.window_get_size()),
		"vsync": DisplayServer.window_get_vsync_mode(),
		"max_fps": Engine.max_fps,
		"reps": _reps,
		"seconds": _seconds,
		"warmup": _warmup,
		"churn_ratio": _churn_ratio,
		"tiers": [],
	}

	for tier in _tiers:
		var entry: Dictionary = await _run_tier(int(tier), batch)
		report["tiers"].append(entry)
		print("[MM] tier=%d %s" % [int(tier), JSON.stringify(entry)])

	if not _out_path.is_empty():
		var f: FileAccess = FileAccess.open(_out_path, FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify(report, "  "))
			f.close()
			print("[MM] report -> %s" % _out_path)
	quit(0)


func _on_physics_frame() -> void:
	_phys_start_usec = Time.get_ticks_usec()


func _active_bullets() -> int:
	if _main == null or not is_instance_valid(_main) or _main.runtime == null:
		return -1
	var pool = _main.runtime.bullet_pool
	if pool == null or not is_instance_valid(pool):
		return -1
	return pool.active_bullets.size()


func _clear_bullets() -> void:
	var pool = _main.runtime.bullet_pool
	if pool != null and is_instance_valid(pool):
		pool.clear_active()


# Fixture: one owner everywhere so moving bullets are not swallowed by enemy
# cells. This is a stress state, not a reachable classic match.
func _neutralize_territory() -> void:
	var bf = _main.runtime.battlefield
	for x in bf.grid_size:
		for y in bf.grid_size:
			bf.owners[x][y] = 0
	bf.rebuild_owner_counts()


func _inject(count: int, controlled: bool = false) -> void:
	if count <= 0:
		return
	var bf = _main.runtime.battlefield
	var span: float = float(bf.grid_size * bf.cell_size)
	var pool = _main.runtime.bullet_pool
	for i in count:
		var local_pos := Vector2(_rng.randf_range(8.0, span - 8.0), _rng.randf_range(8.0, span - 8.0))
		var angle: float = _rng.randf_range(0.0, TAU)
		var dir := Vector2(cos(angle), sin(angle))
		var b = pool.spawn_bullet(0, bf.to_global(local_pos), dir, bf, {})
		if b != null and is_instance_valid(b) and controlled:
			b.set_controlled(true)


func _top_up(tier: int) -> void:
	if tier <= 0:
		return
	var missing: int = tier - _active_bullets()
	if missing > 0:
		_inject(mini(missing, MAX_TOPUP_PER_FRAME))


func _churn(delta: float) -> void:
	if _mode != "churn" or _churn_ratio <= 0.0:
		return
	var pool = _main.runtime.bullet_pool
	_churn_accum += float(pool.active_bullets.size()) * _churn_ratio * delta
	var to_recycle: int = int(_churn_accum)
	if to_recycle <= 0:
		return
	_churn_accum -= float(to_recycle)
	for i in mini(to_recycle, pool.active_bullets.size()):
		var oldest = pool.active_bullets[i]
		if oldest != null and is_instance_valid(oldest):
			pool.recycle_bullet(oldest)


func _run_tier(tier: int, batch) -> Dictionary:
	_clear_bullets()
	await process_frame
	_inject(tier)
	if _mode == "frozen":
		var pool = _main.runtime.bullet_pool
		pool.set_physics_process(false)
		for bullet in pool.active_bullets:
			if bullet != null and is_instance_valid(bullet):
				bullet.set_controlled(true)

	var reps: Array = []
	for rep in _reps:
		if _mode == "normal" or _mode == "churn":
			_clear_bullets()
			_inject(tier)
		await _warm(tier)
		if tier == _shot_tier and rep == 0 and not _shot_path.is_empty():
			await RenderingServer.frame_post_draw
			var img: Image = get_root().get_texture().get_image()
			if img != null:
				img.save_png(_shot_path)
				print("[MM] shot -> %s" % _shot_path)
		reps.append(await _measure(tier, batch))

	var pool = _main.runtime.bullet_pool
	var result: Dictionary = {
		"target": tier,
		"reached": _active_bullets(),
		"peak_active": int(pool.peak_active_count),
		"inactive_pool": pool.inactive_bullets.size(),
		"spawned_per_sec": int(pool.spawned_bullets_per_second),
		"recycled_per_sec": int(pool.recycled_bullets_per_second),
		"reps": reps,
	}
	if _mode == "frozen":
		var p2 = _main.runtime.bullet_pool
		p2.set_physics_process(true)
		for bullet in p2.active_bullets:
			if bullet != null and is_instance_valid(bullet):
				bullet.set_controlled(p2.controlled_mode)
	return result


func _warm(tier: int) -> void:
	var end: int = Time.get_ticks_msec() + int(_warmup * 1000.0)
	while Time.get_ticks_msec() < end:
		if _mode != "frozen":
			_top_up(tier)
		await process_frame


func _measure(tier: int, batch) -> Dictionary:
	_frames.clear()
	_sim_ms.clear()
	_upload_ms.clear()
	_body_ms.clear()
	_trail_ms.clear()
	_draws.clear()
	_objects.clear()
	_bullets.clear()
	_process_ms.clear()
	_tick_ms.clear()
	_ticks_per_frame.clear()
	_last_usec = 0
	_phys_start_usec = 0
	var end: int = Time.get_ticks_msec() + int(_seconds * 1000.0)
	var mem_before: float = float(Performance.get_monitor(Performance.MEMORY_STATIC))
	var last_physics: int = Engine.get_physics_frames()
	var total_ticks: int = 0
	var measure_start: int = Time.get_ticks_usec()
	while Time.get_ticks_msec() < end:
		if _mode != "frozen":
			_top_up(tier)
		await process_frame
		var now: int = Time.get_ticks_usec()
		var frame_delta: float = float(now - _last_usec) / 1000.0 if _last_usec > 0 else 0.0
		if frame_delta > 0.0:
			_frames.append(frame_delta)
		_last_usec = now
		var physics_frames: int = Engine.get_physics_frames()
		var ticks_this_frame: int = physics_frames - last_physics
		if ticks_this_frame > 0:
			last_physics = physics_frames
			total_ticks += ticks_this_frame
			_ticks_per_frame.append(ticks_this_frame)
			var pool_ref = _main.runtime.bullet_pool
			if pool_ref != null and is_instance_valid(pool_ref):
				_tick_ms.append(float(pool_ref.last_step_usec) / 1000.0)
			if _phys_start_usec > 0:
				_sim_ms.append(float(now - _phys_start_usec) / 1000.0)
			_phys_start_usec = 0
		if batch != null:
			var metrics: Dictionary = batch.get_metrics()
			_upload_ms.append(float(metrics["upload_usec_last"]) / 1000.0)
			_body_ms.append(float(metrics["body_sync_usec"]) / 1000.0)
			_trail_ms.append(float(metrics["trail_sync_usec"]) / 1000.0)
		_draws.append(int(get_root().get_render_info(Viewport.RENDER_INFO_TYPE_CANVAS,
			Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME)))
		_objects.append(int(get_root().get_render_info(Viewport.RENDER_INFO_TYPE_CANVAS,
			Viewport.RENDER_INFO_OBJECTS_IN_FRAME)))
		_bullets.append(_active_bullets())
		_process_ms.append(float(Performance.get_monitor(Performance.TIME_PROCESS)) * 1000.0)
		if _mode == "churn":
			_churn(frame_delta / 1000.0)
	var mem_after: float = float(Performance.get_monitor(Performance.MEMORY_STATIC))
	var pool = _main.runtime.bullet_pool
	var elapsed_s: float = maxf(0.001, float(Time.get_ticks_usec() - measure_start) / 1000000.0)

	return {
		"frames": _frames.size(),
		"frame_ms": _stats(_frames),
		"physics_wall_ms": _stats(_sim_ms),
		"engine_process_ms": _stats(_process_ms),
		"tick_ms": _stats(_tick_ms),
		"ticks_per_frame": _stats_int(_ticks_per_frame),
		"ticks_total": total_ticks,
		"sim_time_ratio": snappedf((float(total_ticks) / 60.0) / elapsed_s, 0.001),
		"batch_upload_ms": _stats(_upload_ms),
		"body_sync_ms": _stats(_body_ms),
		"trail_sync_ms": _stats(_trail_ms),
		"canvas_draws": _stats_int(_draws),
		"canvas_objects": _stats_int(_objects),
		"bullets": _stats_int(_bullets),
		"batch": batch.get_metrics() if batch != null else {},
		"pool": {
			"active": pool.active_bullets.size(),
			"inactive": pool.inactive_bullets.size(),
			"peak": int(pool.peak_active_count),
		},
		"static_mem_mb_before": snappedf(mem_before / 1048576.0, 0.1),
		"static_mem_mb_after": snappedf(mem_after / 1048576.0, 0.1),
	}


func _stats(values: Array[float]) -> Dictionary:
	if values.is_empty():
		return {}
	var v: Array[float] = values.duplicate()
	v.sort()
	var n: int = v.size()
	var total: float = 0.0
	for x in v:
		total += x
	return {
		"avg": snappedf(total / float(n), 0.001),
		"p50": snappedf(v[int(float(n) * 0.5)], 0.001),
		"p95": snappedf(v[mini(n - 1, int(float(n) * 0.95))], 0.001),
		"p99": snappedf(v[mini(n - 1, int(float(n) * 0.99))], 0.001),
		"max": snappedf(v[n - 1], 0.001),
	}


func _stats_int(values: Array[int]) -> Dictionary:
	if values.is_empty():
		return {}
	var v: Array[int] = values.duplicate()
	v.sort()
	var n: int = v.size()
	return {
		"p50": v[int(float(n) * 0.5)],
		"p95": v[mini(n - 1, int(float(n) * 0.95))],
		"max": v[n - 1],
	}
