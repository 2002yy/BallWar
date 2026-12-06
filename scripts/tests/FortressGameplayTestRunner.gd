extends SceneTree

# G2-C fortress gameplay contract (C01-C10 execution checklist).
#
# Ruled behaviour under test:
#   - walls are a separate layer; owners are never written by the wall module
#   - wall cells stay in the grid denominator; the winning base does not move
#   - permanent walls reflect; breakable walls lose HP and consume the bullet
#   - same-tick bullets settle in spawn_serial order
#   - a wall at 0 HP stops colliding immediately and later bullets pass
#   - destroying a wall never changes ownership by itself
#   - classic matches have no fortress layer
#   - two identical fortress worlds stay bit-exact
#
# The C numbers are the local execution checklist derived from the ruled
# behaviours; they are not an official numbering copied from another document.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const STEP: float = 1.0 / 60.0
const GRID: int = 20
const BREAKABLE: Array = [2, 3]

var _holder: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[FortressGameplay] G2-C ruled wall behaviour")
	_test_layers_and_denominator(t)      # supports C01/C05/C08
	_test_permanent_reflect(t)           # C01
	_test_corner_and_diagonal(t)         # C02 corner / diagonal / edge
	_test_breakable_consumes(t)          # C03
	_test_territory_behind_wall(t)       # C05
	_test_high_speed_sweep(t)            # C06
	_test_same_tick_order_and_pass(t)    # C04, C06
	_test_destruction_owner_contract(t)  # C03, C05
	_test_classic_default(t)             # C08
	_test_two_world_determinism(t)       # C09
	t.report("FortressGameplayTest")
	quit(0 if t.failures.is_empty() else 1)


func _make_world(grid: int = GRID, breakable_ids: Array = BREAKABLE) -> Dictionary:
	_holder = Node2D.new()
	root.add_child(_holder)
	var bf = Battlefield.new()
	bf.configure(grid)
	_holder.add_child(bf)
	var pool = BulletPool.new()
	_holder.add_child(pool)
	var terrain := FortressTerrain.new(grid, bf.cell_size, false, breakable_ids)
	bf.attach_fortress(terrain)
	return {"bf": bf, "pool": pool, "terrain": terrain}


func _spawn(pool, bf, local_position: Vector2, direction: Vector2, faction_id: int = 0, speed: float = 0.0) -> Node:
	var bullet = pool.spawn_bullet(faction_id, bf.to_global(local_position), direction, bf, {})
	# The pool skips bullets born on the current physics frame; this runner steps
	# explicitly, so mark them as already spawned.
	bullet.spawn_frame = -1
	if speed > 0.0:
		bullet.speed = speed
	return bullet


func _owners_flat(bf) -> Array:
	var flat: Array = []
	for x in range(bf.grid_size):
		for y in range(bf.grid_size):
			flat.append(int(bf.owners[x][y]))
	return flat


func _counts_total(bf) -> int:
	var total: int = 0
	for faction_id in [0, 1, 2, 3]:
		total += int(bf.owner_counts.get(faction_id, 0))
	return total


func _free_world(world: Dictionary) -> void:
	if _holder != null and is_instance_valid(_holder):
		_holder.queue_free()
	_holder = null


func _test_layers_and_denominator(t: TestAssert) -> void:
	var world: Dictionary = _make_world()
	var bf = world["bf"]
	var terrain = world["terrain"]
	var owners_before: Array = _owners_flat(bf)
	var counts_before: Dictionary = bf.owner_counts.duplicate()
	t.that(bf.fortress == terrain, "LAYER wall layer is attached beside the owner grid")
	t.eq(_owners_flat(bf), owners_before, "LAYER attaching walls does not write owners")
	t.eq(bf.owner_counts, counts_before, "LAYER attaching walls does not change counts")
	t.eq(_counts_total(bf), GRID * GRID, "DENOM denominator stays grid_size * grid_size")
	terrain.damage_wall(2, 1)
	t.eq(_owners_flat(bf), owners_before, "LAYER wall damage does not write owners")
	t.eq(bf.owner_counts, counts_before, "DENOM wall damage does not change counts")
	t.eq(_counts_total(bf), GRID * GRID, "DENOM wall damage does not move the denominator")
	_free_world(world)


func _test_permanent_reflect(t: TestAssert) -> void:
	var world: Dictionary = _make_world()
	var bf = world["bf"]
	var pool = world["pool"]
	var terrain = world["terrain"]
	var wall: Rect2 = terrain.wall_rect(1)
	var start := Vector2(wall.position.x - 1.0, wall.position.y + wall.size.y * 0.5)
	var owners_before: Array = _owners_flat(bf)
	var bullet = _spawn(pool, bf, start, Vector2.RIGHT)
	pool.step_controlled(STEP)
	t.that(bool(bullet.is_active), "C01 permanent wall keeps the bullet alive")
	t.that(float(bullet.direction.x) < 0.0, "C01 permanent wall flips the normal component")
	var local_after: Vector2 = bf.to_local(bullet.global_position)
	t.that(local_after.x <= wall.position.x + 0.05, "C01 reflected bullet stays outside the face")
	t.eq(terrain.wall_hp(1), FortressTerrain.WALL_HEALTH, "C01 permanent wall takes no damage")
	t.eq(_owners_flat(bf), owners_before, "C01 reflection does not write the wall cell")
	_free_world(world)


func _test_breakable_consumes(t: TestAssert) -> void:
	var world: Dictionary = _make_world()
	var bf = world["bf"]
	var pool = world["pool"]
	var terrain = world["terrain"]
	var wall: Rect2 = terrain.wall_rect(2)
	var start := Vector2(wall.position.x - 1.0, wall.position.y + wall.size.y * 0.5)
	var owners_before: Array = _owners_flat(bf)
	var bullet = _spawn(pool, bf, start, Vector2.RIGHT)
	pool.step_controlled(STEP)
	t.that(not bool(bullet.is_active), "C03 breakable wall consumes the hitting bullet")
	t.eq(terrain.wall_hp(2), FortressTerrain.WALL_HEALTH - 1, "C03 breakable wall loses one HP")
	t.that(terrain.is_wall_active(2), "C03 nonlethal hit keeps the wall solid")
	t.eq(_owners_flat(bf), owners_before, "C03 hit does not capture the wall cell")
	_free_world(world)


func _test_corner_and_diagonal(t: TestAssert) -> void:
	# C02a: a diagonal approach to the corner flips both normal axes.
	var world: Dictionary = _make_world()
	var bf = world["bf"]
	var pool = world["pool"]
	var terrain = world["terrain"]
	var wall: Rect2 = terrain.wall_rect(1)
	var corner_bullet = _spawn(pool, bf, Vector2(wall.position.x - 1.0, wall.position.y - 1.0), Vector2(1.0, 1.0).normalized())
	pool.step_controlled(STEP)
	var corner_pos: Vector2 = bf.to_local(corner_bullet.global_position)
	t.that(bool(corner_bullet.is_active), "C02 corner hit keeps the bullet alive")
	t.that(float(corner_bullet.direction.x) < 0.0 and float(corner_bullet.direction.y) < 0.0, "C02 corner flips both axes")
	t.that(corner_pos.x <= wall.position.x + 0.05 and corner_pos.y <= wall.position.y + 0.05, "C02 corner position leaves the wall")
	_free_world(world)

	# C02b: a diagonal approach to a face flips only that axis.
	world = _make_world()
	bf = world["bf"]
	pool = world["pool"]
	terrain = world["terrain"]
	wall = terrain.wall_rect(1)
	var face_bullet = _spawn(pool, bf, Vector2(wall.position.x - 1.0, wall.position.y + wall.size.y * 0.5), Vector2(1.0, 1.0).normalized())
	pool.step_controlled(STEP)
	t.that(float(face_bullet.direction.x) < 0.0 and float(face_bullet.direction.y) > 0.5, "C02 face diagonal flips only the normal axis")
	_free_world(world)

	# C02c: a parallel path just outside the face does not enter.
	world = _make_world()
	bf = world["bf"]
	pool = world["pool"]
	terrain = world["terrain"]
	wall = terrain.wall_rect(1)
	var graze_bullet = _spawn(pool, bf, Vector2(wall.position.x - 0.5, wall.position.y + 2.0), Vector2.DOWN)
	for i in range(10):
		pool.step_controlled(STEP)
	t.that(bool(graze_bullet.is_active) and float(graze_bullet.direction.y) > 0.0 and absf(float(graze_bullet.direction.x)) < 0.01, "C02 parallel graze stays outside")
	_free_world(world)

	# C02d: starting exactly on the face and moving in is still a hit (entry 0).
	world = _make_world()
	bf = world["bf"]
	pool = world["pool"]
	terrain = world["terrain"]
	wall = terrain.wall_rect(1)
	var face0_bullet = _spawn(pool, bf, Vector2(wall.position.x, wall.position.y + wall.size.y * 0.5), Vector2.RIGHT)
	pool.step_controlled(STEP)
	t.that(float(face0_bullet.direction.x) < 0.0, "C02 zero-fraction face contact reflects")
	_free_world(world)


func _test_territory_behind_wall(t: TestAssert) -> void:
	# C05: a live wall stops the attack; after destruction the same path can
	# claim the enemy cell behind it, and counts stay conserved. Wall 2 sits in
	# green territory; the cell behind it is yellow, so a green bullet can reach
	# the wall without dying on the way.
	var world: Dictionary = _make_world(40)
	var bf = world["bf"]
	var pool = world["pool"]
	var terrain = world["terrain"]
	var wall: Rect2 = terrain.wall_rect(2)
	var y: float = wall.position.y + wall.size.y * 0.5
	var start := Vector2(wall.position.x - 4.0, y)
	var target := Vector2i(20, 24)
	t.eq(int(bf.owners[target.x][target.y]), 3, "C05 target cell starts yellow")
	var yellow_before: int = int(bf.owner_counts[3])
	var green_before: int = int(bf.owner_counts[2])
	var blocked = _spawn(pool, bf, start, Vector2.RIGHT, 2)
	for i in range(5):
		pool.step_controlled(STEP)
	t.that(not bool(blocked.is_active), "C05 live wall consumes the attacker")
	t.eq(int(bf.owners[target.x][target.y]), 3, "C05 cell behind the live wall stays yellow")
	t.eq(int(bf.owner_counts[3]), yellow_before, "C05 blocked attack moves no territory")

	var finishers: Array = []
	for i in range(2):
		finishers.append(_spawn(pool, bf, start, Vector2.RIGHT, 2))
	# They start 4 px before the face; one 1.8 px tick is not enough to reach it.
	for i in range(3):
		pool.step_controlled(STEP)
	t.eq(terrain.wall_hp(2), 0, "C05 two same-tick hits finish the damaged wall")
	t.eq(int(bf.owners[target.x][target.y]), 3, "C05 destruction itself moves no territory")

	var through = _spawn(pool, bf, start, Vector2.RIGHT, 2)
	for i in range(60):
		pool.step_controlled(STEP)
	t.that(not bool(through.is_active), "C05 attacker is consumed by the captured cell")
	t.eq(int(bf.owners[target.x][target.y]), 2, "C05 path opens after destruction")
	t.eq(int(bf.owner_counts[3]), yellow_before - 1, "C05 yellow loses exactly one cell")
	t.eq(int(bf.owner_counts[2]), green_before + 1, "C05 green gains exactly one cell")
	t.eq(_counts_total(bf), 40 * 40, "C05 denominator stays grid²")
	_free_world(world)


func _test_high_speed_sweep(t: TestAssert) -> void:
	# C06: 2400 px/s is 40 px/tick, wider than the 26 px wall at grid 40. The
	# swept check must still catch it; the production speed is 108 px/s.
	var world: Dictionary = _make_world(40)
	var bf = world["bf"]
	var pool = world["pool"]
	var terrain = world["terrain"]
	var wall: Rect2 = terrain.wall_rect(1)
	var fast = _spawn(pool, bf, Vector2(wall.position.x - 32.0, wall.position.y + wall.size.y * 0.5), Vector2.RIGHT, 0, 2400.0)
	pool.step_controlled(STEP)
	t.that(bool(fast.is_active) and float(fast.direction.x) < 0.0, "C06 high-speed permanent hit is swept")
	t.that(bf.to_local(fast.global_position).x <= wall.position.x + 0.05, "C06 high-speed reflection stays outside")
	_free_world(world)

	world = _make_world(40)
	bf = world["bf"]
	pool = world["pool"]
	terrain = world["terrain"]
	wall = terrain.wall_rect(2)
	var fast_hit = _spawn(pool, bf, Vector2(wall.position.x - 32.0, wall.position.y + wall.size.y * 0.5), Vector2.RIGHT, 2, 2400.0)
	pool.step_controlled(STEP)
	t.eq(terrain.wall_hp(2), FortressTerrain.WALL_HEALTH - 1, "C06 high-speed breakable hit is swept")
	t.that(not bool(fast_hit.is_active), "C06 high-speed breakable hit consumes the bullet")
	_free_world(world)

	# Thin edge: a 40 px step that passes just above the top face is a miss.
	world = _make_world(40)
	bf = world["bf"]
	pool = world["pool"]
	terrain = world["terrain"]
	wall = terrain.wall_rect(1)
	var thin = _spawn(pool, bf, Vector2(wall.position.x - 32.0, wall.position.y - 0.5), Vector2.RIGHT, 0, 2400.0)
	pool.step_controlled(STEP)
	t.that(bool(thin.is_active) and float(thin.direction.x) > 0.0, "C06 high-speed thin-edge miss keeps the bullet")
	_free_world(world)

	# High-speed corner: both axes flip.
	world = _make_world(40)
	bf = world["bf"]
	pool = world["pool"]
	terrain = world["terrain"]
	wall = terrain.wall_rect(1)
	var fast_corner = _spawn(pool, bf, Vector2(wall.position.x - 20.0, wall.position.y - 20.0), Vector2(1.0, 1.0).normalized(), 0, 2400.0)
	pool.step_controlled(STEP)
	t.that(float(fast_corner.direction.x) < 0.0 and float(fast_corner.direction.y) < 0.0, "C06 high-speed corner flips both axes")
	_free_world(world)


func _test_same_tick_order_and_pass(t: TestAssert) -> void:
	var world: Dictionary = _make_world()
	var bf = world["bf"]
	var pool = world["pool"]
	var terrain = world["terrain"]
	var wall: Rect2 = terrain.wall_rect(2)
	var owners_before: Array = _owners_flat(bf)
	var bullets: Array = []
	for index in range(3):
		var y: float = wall.position.y + 6.0 + float(index) * 12.0
		bullets.append(_spawn(pool, bf, Vector2(wall.position.x - 1.0, y), Vector2.RIGHT))
	pool.step_controlled(STEP)
	t.eq(terrain.wall_hp(2), 0, "C04 three same-tick hits remove the wall in spawn order")
	t.that(not terrain.is_wall_active(2), "C04 zero HP disables collision immediately")
	for index in range(bullets.size()):
		t.that(not bool(bullets[index].is_active), "C04 hit bullet %d is consumed" % (index + 1))
	t.eq(_owners_flat(bf), owners_before, "C03 wall destruction alone does not change owners")
	t.eq(_counts_total(bf), GRID * GRID, "DENOM denominator unchanged after destruction")

	# The next tick's bullet starts on the former face and must pass through the
	# now-empty cell footprint while staying alive. Use the owner of the wall
	# cell: capturing an enemy cell would consume the bullet for an unrelated
	# reason and blur what this check is about.
	var through_start := Vector2(wall.position.x - 1.0, wall.position.y + wall.size.y * 0.5)
	var start_cell: Vector2i = bf.world_to_cell(bf.to_global(through_start))
	var through = _spawn(pool, bf, through_start, Vector2.RIGHT, int(bf.owners[start_cell.x][start_cell.y]))
	pool.step_controlled(STEP)
	t.that(bool(through.is_active), "C06 bullet survives crossing the destroyed wall")
	var through_local: Vector2 = bf.to_local(through.global_position)
	t.that(through_local.x > wall.position.x, "C06 bullet actually enters the former wall footprint")
	_free_world(world)


func _test_destruction_owner_contract(t: TestAssert) -> void:
	var world: Dictionary = _make_world(GRID, [1, 2, 3, 4])
	var bf = world["bf"]
	var terrain = world["terrain"]
	var owners_before: Array = _owners_flat(bf)
	var counts_before: Dictionary = bf.owner_counts.duplicate()
	var wall: Rect2 = terrain.wall_rect(3)
	var wall_cell := Vector2i(int(wall.position.x / bf.cell_size), int(wall.position.y / bf.cell_size))
	var owner_of_wall_cell: int = int(bf.owners[wall_cell.x][wall_cell.y])
	var result: Dictionary = terrain.damage_wall(3, FortressTerrain.WALL_HEALTH)
	t.that(bool(result.get("ok", false)) and int(result.get("hp", -1)) == 0, "C03 wall reaches zero HP")
	t.eq(_owners_flat(bf), owners_before, "C05 destruction does not rewrite the owner grid")
	t.eq(bf.owner_counts, counts_before, "C05 destruction does not rewrite counts")
	t.eq(int(bf.owners[wall_cell.x][wall_cell.y]), owner_of_wall_cell, "C05 wall cell keeps its prior owner")
	t.eq(_counts_total(bf), GRID * GRID, "DENOM winning base stays the full grid")
	_free_world(world)


func _test_classic_default(t: TestAssert) -> void:
	var holder := Node2D.new()
	root.add_child(holder)
	var bf := Battlefield.new()
	bf.configure(GRID)
	holder.add_child(bf)
	t.that(bf.fortress == null, "C08 classic battlefield has no fortress layer")
	t.that(not bool(bf.attach_fortress(null)), "C08 null terrain is rejected")
	t.that(bf.fortress == null, "C08 rejected attach leaves classic untouched")
	holder.queue_free()


func _bullet_digest(pool, bf) -> Array:
	var rows: Array = []
	var bullets: Array = pool.get_active_bullets()
	bullets.sort_custom(func(a, b): return int(a.spawn_serial) < int(b.spawn_serial))
	for bullet in bullets:
		rows.append([
			int(bullet.spawn_serial),
			bf.to_local(bullet.global_position),
			bullet.direction,
		])
	return rows


func _run_world(ticks: int) -> Dictionary:
	var world: Dictionary = _make_world()
	var bf = world["bf"]
	var pool = world["pool"]
	var terrain = world["terrain"]
	var dps: Array = []
	for wall_id in [1, 2, 3, 4]:
		var wall: Rect2 = terrain.wall_rect(wall_id)
		var center: Vector2 = wall.get_center()
		var directions: Array[Vector2] = [Vector2.RIGHT, Vector2.LEFT, Vector2.DOWN, Vector2.UP]
		for step_index in range(3):
			var direction: Vector2 = directions[(wall_id + step_index) % directions.size()]
			var start: Vector2 = center - direction * (wall.size.x * 0.5 + 2.0)
			_spawn(pool, bf, start, direction)
	for tick in range(ticks):
		pool.step_controlled(STEP)
	var result: Dictionary = {
		"bullets": _bullet_digest(pool, bf),
		"owners": _owners_flat(bf),
		"health": terrain.export_wall_health(),
	}
	_free_world(world)
	return result


func _test_two_world_determinism(t: TestAssert) -> void:
	var a: Dictionary = _run_world(600)
	var b: Dictionary = _run_world(600)
	t.eq(a["health"], b["health"], "C09 wall HP is identical across two worlds")
	t.eq(a["owners"], b["owners"], "C09 owner grid is identical across two worlds")
	t.eq(a["bullets"], b["bullets"], "C09 active bullets are bit-exact across two worlds")
