extends SceneTree

# P4.3 simulation profiling entry.
#
# Measures every BulletPool.step_controlled() call (not one per rendered frame),
# stage costs inside Bullet.step_tick, ticks per frame including zero-tick
# frames, and two render-data build strategies (node reads vs contiguous array).
#
# Env:
#   BALLWAR_P43_MODE       normal | churn | natural   (default normal)
#   BALLWAR_P43_PROFILE    1 = per-stage timers on (default 0)
#   BALLWAR_P43_BUILD      none | nodes | array | both (default none)
#   BALLWAR_P43_TIERS      default 0,200,1000,2800,6000
#   BALLWAR_P43_REPS       default 3
#   BALLWAR_P43_SECONDS    default 6
#   BALLWAR_P43_WARMUP     default 1.5
#   BALLWAR_P43_CHURN_RATIO default 0.08
#   BALLWAR_P43_OUT        JSON path

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const GRID_SIZE: int = 40
const SEED: int = 424242
const MAX_TOPUP_PER_FRAME: int = 400
const INSTANCE_FLOATS: int = 8

var _main: Node = null
var _rng := RandomNumberGenerator.new()
var _mode: String = "normal"
var _profile: bool = false
var _build_mode: String = "none"
var _reps: int = 3
var _seconds: float = 6.0
var _warmup: float = 1.5
var _churn_ratio: float = 0.08
var _tiers: Array = [0, 200, 1000, 2800, 6000]
var _out_path: String = ""

var _tick_us: PackedInt32Array = PackedInt32Array()
var _ticks_per_frame: Array[int] = []
var _frames: Array[float] = []
var _build_us: Array[int] = []
var _array_us: Array[int] = []
var _write_us: Array[int] = []
var _stage: Dictionary = {}
var _last_step_calls: int = 0
var _last_frame_usec: int = 0
var _last_physics_frames: int = 0
var _churn_accum: float = 0.0
var _ticks_recorded: int = 0
var _ticks_missing: int = 0

var _render_buffer: PackedFloat32Array = PackedFloat32Array()
var _slot_positions: PackedVector2Array = PackedVector2Array()
var _slot_factions: PackedInt32Array = PackedInt32Array()


func _initialize() -> void:
	call_deferred("_run")


func _env_int(name: String, fallback: int) -> int:
	var raw: String = OS.get_environment(name).strip_edges()
	return fallback if raw.is_empty() else int(raw)


func _env_float(name: String, fallback: float) -> float:
	var raw: String = OS.get_environment(name).strip_edges()
	return fallback if raw.is_empty() else float(raw)


func _read_env() -> void:
	var mode: String = OS.get_environment("BALLWAR_P43_MODE").strip_edges().to_lower()
	if mode in ["normal", "churn", "natural"]:
		_mode = mode
	_profile = OS.get_environment("BALLWAR_P43_PROFILE").strip_edges() == "1"
	var build: String = OS.get_environment("BALLWAR_P43_BUILD").strip_edges().to_lower()
	if build in ["none", "nodes", "array", "both", "pool_array"]:
		_build_mode = build
	_reps = maxi(1, _env_int("BALLWAR_P43_REPS", 3))
	_seconds = maxf(1.0, _env_float("BALLWAR_P43_SECONDS", 6.0))
	_warmup = maxf(0.0, _env_float("BALLWAR_P43_WARMUP", 1.5))
	_churn_ratio = _env_float("BALLWAR_P43_CHURN_RATIO", 0.08)
	_out_path = OS.get_environment("BALLWAR_P43_OUT").strip_edges()
	var raw_tiers: String = OS.get_environment("BALLWAR_P43_TIERS").strip_edges()
	if not raw_tiers.is_empty():
		_tiers = []
		for part in raw_tiers.split(","):
			var p: String = part.strip_edges()
			if not p.is_empty():
				_tiers.append(int(p))


func _run() -> void:
	_read_env()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	_main = MAIN_SCENE.instantiate()
	_main.name = "P43"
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
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0

	var pool = _main.runtime.bullet_pool
	pool.record_step_times = true
	pool.profile_enabled = _profile
	pool.render_array_enabled = _build_mode == "pool_array"
	_rng.seed = SEED
	if _mode != "natural":
		pool.clear_active()
		_neutralize()
	physics_frame.connect(_on_physics_frame)

	var report: Dictionary = {
		"engine": Engine.get_version_info(),
		"rendering_method": RenderingServer.get_current_rendering_method(),
		"adapter": RenderingServer.get_video_adapter_name(),
		"mode": _mode,
		"profile": _profile,
		"build": _build_mode,
		"tiers": [],
		"natural": {},
	}
	if _mode == "natural":
		report["natural"] = await _run_natural()
	else:
		for tier in _tiers:
			report["tiers"].append(await _run_tier(int(tier)))
			print("[P43] tier=%d %s" % [int(tier), JSON.stringify(report["tiers"][-1])])

	if not _out_path.is_empty():
		var f: FileAccess = FileAccess.open(_out_path, FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify(report, "  "))
			f.close()
			print("[P43] report -> %s" % _out_path)
	quit(0)


func _drain_ticks() -> void:
	var pool = _main.runtime.bullet_pool
	if pool == null or not is_instance_valid(pool):
		return
	var drained: PackedInt32Array = pool.step_times_usec
	if drained.size() > 0:
		_tick_us.append_array(drained)
		pool.step_times_usec = PackedInt32Array()


func _on_physics_frame() -> void:
	var pool = _main.runtime.bullet_pool
	if pool == null or not is_instance_valid(pool):
		return
	if pool.step_calls == _last_step_calls:
		return
	_last_step_calls = pool.step_calls
	_drain_ticks()
	if pool.profile_enabled:
		_stage["ticks"] = int(_stage.get("ticks", 0)) + 1
		for key in ["loop", "lifetime", "move", "trail", "turret", "cell"]:
			_stage[key] = int(_stage.get(key, 0)) + int(pool.get("prof_%s_usec" % key))
	if _build_mode in ["array", "both"]:
		_write_us.append(_maintain_array())


func _active() -> int:
	var pool = _main.runtime.bullet_pool
	return pool.active_bullets.size() if pool != null else -1


func _neutralize() -> void:
	var bf = _main.runtime.battlefield
	for x in bf.grid_size:
		for y in bf.grid_size:
			bf.owners[x][y] = 0
	bf.rebuild_owner_counts()


func _inject(count: int) -> void:
	if count <= 0:
		return
	var bf = _main.runtime.battlefield
	var span: float = float(bf.grid_size * bf.cell_size)
	var pool = _main.runtime.bullet_pool
	for i in count:
		var local := Vector2(_rng.randf_range(8.0, span - 8.0), _rng.randf_range(8.0, span - 8.0))
		var angle: float = _rng.randf_range(0.0, TAU)
		pool.spawn_bullet(0, bf.to_global(local), Vector2(cos(angle), sin(angle)), bf, {})


func _top_up(tier: int) -> void:
	if tier <= 0:
		return
	var missing: int = tier - _active()
	if missing > 0:
		_inject(mini(missing, MAX_TOPUP_PER_FRAME))


func _churn(delta: float) -> void:
	if _mode != "churn":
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


func _reset_metrics() -> void:
	_tick_us = PackedInt32Array()
	_ticks_per_frame.clear()
	_frames.clear()
	_build_us.clear()
	_array_us.clear()
	_write_us.clear()
	_stage.clear()
	_last_step_calls = _main.runtime.bullet_pool.step_calls
	_main.runtime.bullet_pool.step_times_usec = PackedInt32Array()
	_ticks_recorded = 0
	_ticks_missing = 0
	_last_frame_usec = 0
	_last_physics_frames = Engine.get_physics_frames()
	_churn_accum = 0.0
	_churn_last_usec = Time.get_ticks_usec()


func _run_tier(tier: int) -> Dictionary:
	var pool = _main.runtime.bullet_pool
	pool.clear_active()
	await process_frame
	_inject(tier)
	var reps: Array = []
	for rep in _reps:
		pool.clear_active()
		_inject(tier)
		await _warm(tier)
		reps.append(await _measure(tier))

	return {
		"target": tier,
		"reached": _active(),
		"peak": int(pool.peak_active_count),
		"inactive": pool.inactive_bullets.size(),
		"recycled_per_sec": int(pool.recycled_bullets_per_second),
		"reps": reps,
	}


func _warm(tier: int) -> void:
	var end: int = Time.get_ticks_msec() + int(_warmup * 1000.0)
	while Time.get_ticks_msec() < end:
		_top_up(tier)
		await process_frame


func _measure(tier: int) -> Dictionary:
	_reset_metrics()
	_prepare_buffers()
	var start_usec: int = Time.get_ticks_usec()
	var end: int = Time.get_ticks_msec() + int(_seconds * 1000.0)
	var total_ticks: int = 0
	var mem_before: float = float(Performance.get_monitor(Performance.MEMORY_STATIC))
	while Time.get_ticks_msec() < end:
		_top_up(tier)
		await process_frame
		var now: int = Time.get_ticks_usec()
		if _last_frame_usec > 0:
			_frames.append(float(now - _last_frame_usec) / 1000.0)
		_last_frame_usec = now
		var physics_frames: int = Engine.get_physics_frames()
		var ticks: int = physics_frames - _last_physics_frames
		_ticks_per_frame.append(ticks)
		total_ticks += ticks
		_last_physics_frames = physics_frames
		var delta_s: float = float(now - _churn_last_usec) / 1000000.0
		_churn_last_usec = now
		_churn(delta_s)
		if _build_mode in ["nodes", "both"]:
			_build_us.append(_build_from_nodes())
		if _build_mode in ["array", "both"]:
			_array_us.append(_build_from_array())
		if _build_mode == "pool_array":
			_array_us.append(_build_from_pool_array())
	var elapsed_s: float = maxf(0.001, float(Time.get_ticks_usec() - start_usec) / 1000000.0)
	# Pull the final pending sample so the last tick of the window is counted.
	_drain_ticks()
	_ticks_recorded = _tick_us.size()
	_ticks_missing = maxi(0, total_ticks - _ticks_recorded)
	var mem_after: float = float(Performance.get_monitor(Performance.MEMORY_STATIC))
	var pool = _main.runtime.bullet_pool

	var result: Dictionary = {
		"frames": _frames.size(),
		"frame_ms": _stats_f(_frames),
		"ticks_total": total_ticks,
		"ticks_recorded": _ticks_recorded,
		"ticks_missing": _ticks_missing,
		"sim_time_ratio": snappedf((float(total_ticks) / 60.0) / elapsed_s, 0.003),
		"ticks_per_frame": _stats_i(_ticks_per_frame),
		"zero_tick_frames": _count_zero(_ticks_per_frame),
		"tick_us": _stats_i(_tick_us),
		"build_us": _stats_i(_build_us),
		"array_build_us": _stats_i(_array_us),
		"array_write_us": _stats_i(_write_us),
		"stage_us_per_tick": _stage_per_tick(),
		"active": _active(),
		"pool": {
			"inactive": pool.inactive_bullets.size(),
			"peak": int(pool.peak_active_count),
			"step_calls": int(pool.step_calls),
		},
		"mem_mb_before": snappedf(mem_before / 1048576.0, 0.1),
		"mem_mb_after": snappedf(mem_after / 1048576.0, 0.1),
	}
	return result


var _churn_last_usec: int = 0


func _run_natural() -> Dictionary:
	var pool = _main.runtime.bullet_pool
	_reset_metrics()
	_churn_last_usec = Time.get_ticks_usec()
	var seconds: float = maxf(5.0, _seconds * 5.0)
	var end: int = Time.get_ticks_msec() + int(seconds * 1000.0)
	var total_ticks: int = 0
	var active_samples: Array[int] = []
	var start_usec: int = Time.get_ticks_usec()
	var max_active: int = 0
	while Time.get_ticks_msec() < end:
		await process_frame
		var now: int = Time.get_ticks_usec()
		if _last_frame_usec > 0:
			_frames.append(float(now - _last_frame_usec) / 1000.0)
		_last_frame_usec = now
		var physics_frames: int = Engine.get_physics_frames()
		var ticks: int = physics_frames - _last_physics_frames
		_ticks_per_frame.append(ticks)
		total_ticks += ticks
		_last_physics_frames = physics_frames
		var n: int = _active()
		active_samples.append(n)
		max_active = maxi(max_active, n)
	var elapsed_s: float = maxf(0.001, float(Time.get_ticks_usec() - start_usec) / 1000000.0)
	_drain_ticks()
	return {
		"seconds": snappedf(elapsed_s, 0.1),
		"frame_ms": _stats_f(_frames),
		"ticks_total": total_ticks,
		"ticks_recorded": _tick_us.size(),
		"ticks_missing": maxi(0, total_ticks - _tick_us.size()),
		"sim_time_ratio": snappedf((float(total_ticks) / 60.0) / elapsed_s, 0.003),
		"ticks_per_frame": _stats_i(_ticks_per_frame),
		"zero_tick_frames": _count_zero(_ticks_per_frame),
		"tick_us": _stats_i(_tick_us),
		"active": _stats_i(active_samples),
		"active_max": max_active,
	}


func _prepare_buffers() -> void:
	# Largest tier is 6000; over-allocate once so top-up cannot overflow mid-rep.
	var n: int = 8000
	if _render_buffer.size() < n * INSTANCE_FLOATS:
		_render_buffer.resize(n * INSTANCE_FLOATS)
	if _slot_positions.size() < n:
		_slot_positions.resize(n)
		_slot_factions.resize(n)


func _build_from_nodes() -> int:
	var start: int = Time.get_ticks_usec()
	var active: Array = _main.runtime.bullet_pool.active_bullets
	var n: int = mini(active.size(), _render_buffer.size() / INSTANCE_FLOATS)
	var offset: int = 0
	for i in n:
		var bullet = active[i]
		var pos: Vector2 = bullet.global_position
		var size: float = float(bullet.get_visual_radius()) * 3.0
		_render_buffer[offset] = size
		_render_buffer[offset + 3] = pos.x
		_render_buffer[offset + 5] = size
		_render_buffer[offset + 7] = pos.y
		offset += INSTANCE_FLOATS
	return Time.get_ticks_usec() - start


func _maintain_array() -> int:
	var start: int = Time.get_ticks_usec()
	var active: Array = _main.runtime.bullet_pool.active_bullets
	var n: int = mini(active.size(), _slot_positions.size())
	for i in n:
		_slot_positions[i] = active[i].global_position
		_slot_factions[i] = int(active[i].faction_id)
	return Time.get_ticks_usec() - start


func _build_from_pool_array() -> int:
	var start: int = Time.get_ticks_usec()
	var pool = _main.runtime.bullet_pool
	var positions: PackedVector2Array = pool.render_positions
	var order: Array = pool.step_order
	var offset: int = 0
	for i in order.size():
		if order[i] == null:
			continue
		var pos: Vector2 = positions[i]
		_render_buffer[offset] = 15.0
		_render_buffer[offset + 3] = pos.x
		_render_buffer[offset + 5] = 15.0
		_render_buffer[offset + 7] = pos.y
		offset += INSTANCE_FLOATS
	return Time.get_ticks_usec() - start


func _build_from_array() -> int:
	var start: int = Time.get_ticks_usec()
	var n: int = mini(_slot_positions.size(), _render_buffer.size() / INSTANCE_FLOATS)
	var offset: int = 0
	for i in n:
		var pos: Vector2 = _slot_positions[i]
		var size: float = 15.0
		_render_buffer[offset] = size
		_render_buffer[offset + 3] = pos.x
		_render_buffer[offset + 5] = size
		_render_buffer[offset + 7] = pos.y
		offset += INSTANCE_FLOATS
	return Time.get_ticks_usec() - start


func _stage_per_tick() -> Dictionary:
	var ticks: int = int(_stage.get("ticks", 0))
	if ticks <= 0:
		return {}
	var out: Dictionary = {}
	for key in ["loop", "lifetime", "move", "trail", "turret", "cell"]:
		out[key] = snappedf(float(int(_stage.get(key, 0))) / float(ticks) / 1000.0, 0.001)
	return out


func _count_zero(values: Array[int]) -> int:
	var count: int = 0
	for v in values:
		if v == 0:
			count += 1
	return count


func _stats_f(values: Array[float]) -> Dictionary:
	if values.is_empty():
		return {}
	var v: Array[float] = values.duplicate()
	v.sort()
	var n: int = v.size()
	var total: float = 0.0
	for x in v:
		total += x
	return {
		"avg": snappedf(total / float(n), 0.003),
		"p50": snappedf(v[int(float(n) * 0.5)], 0.003),
		"p95": snappedf(v[mini(n - 1, int(float(n) * 0.95))], 0.003),
		"p99": snappedf(v[mini(n - 1, int(float(n) * 0.99))], 0.003),
		"max": snappedf(v[n - 1], 0.003),
	}


func _stats_i(values) -> Dictionary:
	if values.is_empty():
		return {}
	var v: Array = []
	for x in values:
		v.append(int(x))
	v.sort()
	var n: int = v.size()
	var total: int = 0
	for x in v:
		total += x
	return {
		"avg": snappedf(float(total) / float(n), 0.5),
		"p50": v[int(float(n) * 0.5)],
		"p95": v[mini(n - 1, int(float(n) * 0.95))],
		"p99": v[mini(n - 1, int(float(n) * 0.99))],
		"max": v[n - 1],
	}
