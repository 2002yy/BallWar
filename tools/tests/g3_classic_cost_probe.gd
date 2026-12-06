extends SceneTree

# Classic-path cost comparison probe (G3-B / P2).
#
# Runs the SAME workload against two trees:
#   - main@4365721 (pre-G3 bullet code)
#   - feat/g3-bullet-collision-design (classic path with bullet_collision off)
#
# Only stable APIs are used so this file runs unchanged on both versions.
# No walls, no turrets, no rendering, no physics frames: movement is stepped
# manually exactly like BulletStepOrder tests do.
#
# Usage:
#   godot --headless --fixed-fps 60 --path . --script res://tools/tests/g3_classic_cost_probe.gd
#     BULLET_BENCH_REPEATS=3 BULLET_BENCH_TICKS=2000

const GRID: int = 40
const STEP: float = 1.0 / 60.0
const BULLETS: int = 400
const CAPTURE_BULLETS: int = 200

var _holder: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var repeats: int = _env_int("BULLET_BENCH_REPEATS", 3)
	var ticks: int = _env_int("BULLET_BENCH_TICKS", 2000)
	var move_us: Array = []
	var capture_us: Array = []
	for i in range(repeats):
		move_us.append(_bench_move(ticks))
		capture_us.append(_bench_capture(ticks))
	move_us.sort()
	capture_us.sort()
	var move_median: float = float(move_us[move_us.size() / 2]) / float(ticks * BULLETS)
	var capture_median: float = float(capture_us[capture_us.size() / 2]) / float(ticks * CAPTURE_BULLETS)
	print("[BulletBench] move_us_per_bullet_tick=%.5f capture_us_per_bullet_tick=%.5f moves=%s captures=%s" % [
		move_median, capture_median, str(move_us), str(capture_us)])
	quit(0)


func _make_pool() -> Dictionary:
	_holder = Node2D.new()
	_holder.name = "BenchWorld"
	root.add_child(_holder)
	var bf = Battlefield.new()
	bf.configure(GRID)
	_holder.add_child(bf)
	var pool = BulletPool.new()
	_holder.add_child(pool)
	pool.set_controlled_mode(false)
	# Optional on the G3 branch; absent on main, where classic is the only path.
	for prop in pool.get_property_list():
		if String(prop.get("name", "")) == "bullet_collision_enabled":
			pool.set("bullet_collision_enabled", false)
	return {"bf": bf, "pool": pool}


func _spawn(pool, bf, position: Vector2, direction: Vector2, faction_id: int) -> Node:
	var bullet = pool.spawn_bullet(faction_id, bf.to_global(position), direction, bf, {})
	bullet.spawn_frame = -1
	bullet.turret_hit_check_timer = 999.0
	bullet.configure_visuals(true, true, 0)
	return bullet


func _fill(pool, bf, count: int) -> void:
	var map_size: float = float(bf.grid_size * bf.cell_size)
	var rng := RandomNumberGenerator.new()
	rng.seed = 424242
	for i in range(count):
		var position := Vector2(rng.randf_range(24.0, map_size - 24.0), rng.randf_range(24.0, map_size - 24.0))
		var direction := Vector2.from_angle(rng.randf_range(0.0, TAU))
		_spawn(pool, bf, position, direction, 0)


func _bench_move(ticks: int) -> int:
	var world: Dictionary = _make_pool()
	var bf = world["bf"]
	var pool = world["pool"]
	# Every cell belongs to faction 0, so faction-0 bullets never capture and
	# never despawn: this isolates movement/boundary cost only.
	for x in range(GRID):
		for y in range(GRID):
			bf.owners[x][y] = 0
	bf.rebuild_owner_counts()
	_fill(pool, bf, BULLETS)
	var start: int = Time.get_ticks_usec()
	for tick in range(ticks):
		pool.step_controlled(STEP)
	var elapsed: int = Time.get_ticks_usec() - start
	_free_world()
	return elapsed


func _bench_capture(ticks: int) -> int:
	var world: Dictionary = _make_pool()
	var bf = world["bf"]
	var pool = world["pool"]
	bf.reset_quadrants()
	var map_size: float = float(bf.grid_size * bf.cell_size)
	# Fire inward from each faction's home corner. Bullets capture enemy cells
	# (exercising the per-capture metric hook) and despawn, so the pool is
	# topped up every tick to keep the workload stable.
	for faction_id in range(4):
		var corner := Vector2(40, 40)
		if faction_id == 1:
			corner = Vector2(map_size - 40, 40)
		elif faction_id == 2:
			corner = Vector2(40, map_size - 40)
		elif faction_id == 3:
			corner = Vector2(map_size - 40, map_size - 40)
		for i in range(CAPTURE_BULLETS >> 2):
			_spawn(pool, bf, corner, (Vector2(map_size, map_size) * 0.5 - corner).normalized(), faction_id)
	var start: int = Time.get_ticks_usec()
	for tick in range(ticks):
		pool.step_controlled(STEP)
		var missing: int = CAPTURE_BULLETS - pool.get_active_count()
		for i in range(missing):
			var faction_id: int = (tick + i) % 4
			var corner := Vector2(40, 40)
			if faction_id == 1:
				corner = Vector2(map_size - 40, 40)
			elif faction_id == 2:
				corner = Vector2(40, map_size - 40)
			elif faction_id == 3:
				corner = Vector2(map_size - 40, map_size - 40)
			_spawn(pool, bf, corner, (Vector2(map_size, map_size) * 0.5 - corner).normalized(), faction_id)
	var elapsed: int = Time.get_ticks_usec() - start
	_free_world()
	return elapsed


func _free_world() -> void:
	if _holder != null and is_instance_valid(_holder):
		_holder.free()
	_holder = null


func _env_int(key: String, fallback: int) -> int:
	var value: String = OS.get_environment(key).strip_edges()
	return int(value) if value.is_valid_int() else fallback
