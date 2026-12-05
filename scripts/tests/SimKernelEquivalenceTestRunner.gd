extends SceneTree

# P4.4 kernel equivalence: run two independent worlds in lockstep, one with the
# production path and one with an experimental kernel, and require bit-exact
# positions, ownership and counts for every tick.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const STEP: float = MatchClock.STEP_SECONDS
const TICKS: int = 600
const BULLETS: int = 200
const GRIDS: Array[int] = [10, 20, 30, 40, 50, 60]
const MODES: Array[int] = [1, 2, 3]


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[SimKernelTest] bit-exact equivalence across maps and kernels")
	_check_default_is_off(t)
	for grid in GRIDS:
		for mode in MODES:
			_check_pair(t, grid, mode)
	t.report("SimKernelTest")
	quit(0 if t.failures.is_empty() else 1)


func _check_default_is_off(t: TestAssert) -> void:
	var root_node: Node2D = Node2D.new()
	root.add_child(root_node)
	var bf = Battlefield.new()
	bf.configure(40)
	root_node.add_child(bf)
	var pool = BulletPool.new()
	root_node.add_child(pool)
	var env_mode: String = OS.get_environment("BALLWAR_SIM_KERNEL").strip_edges()
	var expected: int = 0 if env_mode.is_empty() else clampi(int(env_mode), 0, 3)
	t.eq(pool.sim_kernel_mode, expected, "pool default follows env only (expected %d)" % expected)
	var bullet = pool.spawn_bullet(0, bf.to_global(Vector2(60, 60)), Vector2.RIGHT, bf, {})
	t.eq(int(bullet.kernel_mode), expected, "spawned bullet inherits the kernel mode")
	pool.set_sim_kernel_mode(2)
	t.eq(int(bullet.kernel_mode), 2, "explicit mode reaches active bullets")
	pool.set_sim_kernel_mode(0)
	t.eq(int(bullet.kernel_mode), 0, "mode 0 restores the production path")
	root_node.queue_free()


func _check_pair(t: TestAssert, grid: int, mode: int) -> void:
	var a: Dictionary = _make_world(grid, 0)
	var b: Dictionary = _make_world(grid, mode)
	_spawn_set(a["pool"], a["bf"], grid)
	_spawn_set(b["pool"], b["bf"], grid)
	var mismatch: String = ""
	for tick in TICKS:
		a["pool"].step_controlled(STEP)
		b["pool"].step_controlled(STEP)
		if tick % 100 == 99:
			_recycle_and_respawn(a["pool"], a["bf"], tick)
			_recycle_and_respawn(b["pool"], b["bf"], tick)
		var diff: String = _first_difference(a, b)
		if not diff.is_empty():
			mismatch = "tick %d: %s" % [tick, diff]
			break
	t.that(mismatch.is_empty(), "grid %d mode %d stays bit-exact %s" % [grid, mode, mismatch])
	a["root"].queue_free()
	b["root"].queue_free()


func _make_world(grid: int, mode: int) -> Dictionary:
	var root_node: Node2D = Node2D.new()
	root.add_child(root_node)
	var bf = Battlefield.new()
	bf.configure(grid)
	root_node.add_child(bf)
	var trail = BulletTrailLayer.new()
	root_node.add_child(trail)
	var pool = BulletPool.new()
	root_node.add_child(pool)
	pool.set_trail_layer(trail)
	pool.set_sim_kernel_mode(mode)
	# Same starting territory on both sides: quadrants by faction.
	for x in grid:
		for y in grid:
			var faction: int = 0 if x < grid / 2 and y < grid / 2 else (1 if x >= grid / 2 and y < grid / 2 else (2 if x < grid / 2 else 3))
			bf.owners[x][y] = faction
	bf.rebuild_owner_counts()
	return {"root": root_node, "pool": pool, "bf": bf}


func _spawn_set(pool, bf, grid: int) -> void:
	var span: float = float(bf.grid_size * bf.cell_size)
	var rng := RandomNumberGenerator.new()
	rng.seed = 9001 + grid
	var positions: Array[Vector2] = [
		Vector2(0.0, 0.0),
		Vector2(span, 0.0),
		Vector2(0.0, span),
		Vector2(span, span),
		Vector2(span * 0.5, 0.0),
		Vector2(span * 0.5, span),
		Vector2(0.0, span * 0.5),
		Vector2(span, span * 0.5),
	]
	var dirs: Array[Vector2] = [
		Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1),
		Vector2(0, 1), Vector2(0, -1), Vector2(1, 0), Vector2(-1, 0),
	]
	for i in positions.size():
		pool.spawn_bullet(i % 4, bf.to_global(positions[i]), dirs[i], bf, {})
	var per_cell: float = float(bf.cell_size)
	for i in BULLETS:
		var local := Vector2(
			float(rng.randi_range(0, bf.grid_size - 1)) * per_cell + rng.randf_range(0.0, per_cell),
			float(rng.randi_range(0, bf.grid_size - 1)) * per_cell + rng.randf_range(0.0, per_cell))
		var angle: float = rng.randf_range(0.0, TAU)
		pool.spawn_bullet(i % 4, bf.to_global(local), Vector2(cos(angle), sin(angle)), bf, {})
	for bullet in pool.active_bullets:
		if bullet != null and is_instance_valid(bullet):
			bullet.spawn_frame = -1
			bullet.turret_hit_check_timer = 99.0


func _recycle_and_respawn(pool, bf, tick: int) -> void:
	if pool.active_bullets.is_empty():
		return
	var victim = pool.active_bullets[0]
	var local := Vector2(float(tick % bf.grid_size) * bf.cell_size + 1.0, float((tick * 3) % bf.grid_size) * bf.cell_size + 1.0)
	pool.recycle_bullet(victim)
	var fresh = pool.spawn_bullet(tick % 4, bf.to_global(local), Vector2.RIGHT, bf, {})
	if fresh != null and is_instance_valid(fresh):
		fresh.spawn_frame = -1
		fresh.turret_hit_check_timer = 99.0


func _first_difference(a: Dictionary, b: Dictionary) -> String:
	var pa = a["pool"]
	var pb = b["pool"]
	if pa.active_bullets.size() != pb.active_bullets.size():
		return "active %d vs %d" % [pa.active_bullets.size(), pb.active_bullets.size()]
	for i in pa.active_bullets.size():
		var ba = pa.active_bullets[i]
		var bb = pb.active_bullets[i]
		if ba.global_position != bb.global_position:
			return "bullet %d position %s vs %s" % [i, str(ba.global_position), str(bb.global_position)]
		if ba.direction != bb.direction:
			return "bullet %d direction %s vs %s" % [i, str(ba.direction), str(bb.direction)]
		if int(ba.last_cell.x) != int(bb.last_cell.x) or int(ba.last_cell.y) != int(bb.last_cell.y):
			return "bullet %d last_cell %s vs %s" % [i, str(ba.last_cell), str(bb.last_cell)]
	var fa = a["bf"]
	var fb = b["bf"]
	for x in fa.grid_size:
		for y in fa.grid_size:
			if int(fa.owners[x][y]) != int(fb.owners[x][y]):
				return "owner (%d,%d) %d vs %d" % [x, y, int(fa.owners[x][y]), int(fb.owners[x][y])]
	if fa.owner_counts != fb.owner_counts:
		return "owner_counts differ"
	return ""

