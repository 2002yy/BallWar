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
	_test_layers_and_denominator(t)      # C01, C02
	_test_permanent_reflect(t)           # C03
	_test_breakable_consumes(t)          # C04
	_test_same_tick_order_and_pass(t)    # C05, C06
	_test_destruction_owner_contract(t)  # C07, C08
	_test_classic_default(t)             # C09
	_test_two_world_determinism(t)       # C10
	t.report("FortressGameplayTest")
	quit(0 if t.failures.is_empty() else 1)


func _make_world(breakable_ids: Array = BREAKABLE) -> Dictionary:
	_holder = Node2D.new()
	root.add_child(_holder)
	var bf = Battlefield.new()
	bf.configure(GRID)
	_holder.add_child(bf)
	var pool = BulletPool.new()
	_holder.add_child(pool)
	var terrain := FortressTerrain.new(GRID, bf.cell_size, false, breakable_ids)
	bf.attach_fortress(terrain)
	return {"bf": bf, "pool": pool, "terrain": terrain}


func _spawn(pool, bf, local_position: Vector2, direction: Vector2, faction_id: int = 0) -> Node:
	var bullet = pool.spawn_bullet(faction_id, bf.to_global(local_position), direction, bf, {})
	# The pool skips bullets born on the current physics frame; this runner steps
	# explicitly, so mark them as already spawned.
	bullet.spawn_frame = -1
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
	t.that(bf.fortress == terrain, "C01 wall layer is attached beside the owner grid")
	t.eq(_owners_flat(bf), owners_before, "C01 attaching walls does not write owners")
	t.eq(bf.owner_counts, counts_before, "C01 attaching walls does not change counts")
	t.eq(_counts_total(bf), GRID * GRID, "C02 denominator stays grid_size * grid_size")
	terrain.damage_wall(2, 1)
	t.eq(_owners_flat(bf), owners_before, "C01 wall damage does not write owners")
	t.eq(bf.owner_counts, counts_before, "C02 wall damage does not change counts")
	t.eq(_counts_total(bf), GRID * GRID, "C02 wall damage does not move the denominator")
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
	t.that(bool(bullet.is_active), "C03 permanent wall keeps the bullet alive")
	t.that(float(bullet.direction.x) < 0.0, "C03 permanent wall flips the normal component")
	var local_after: Vector2 = bf.to_local(bullet.global_position)
	t.that(local_after.x <= wall.position.x + 0.05, "C03 reflected bullet stays outside the face")
	t.eq(terrain.wall_hp(1), FortressTerrain.WALL_HEALTH, "C03 permanent wall takes no damage")
	t.eq(_owners_flat(bf), owners_before, "C03 reflection does not write the wall cell")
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
	t.that(not bool(bullet.is_active), "C04 breakable wall consumes the hitting bullet")
	t.eq(terrain.wall_hp(2), FortressTerrain.WALL_HEALTH - 1, "C04 breakable wall loses one HP")
	t.that(terrain.is_wall_active(2), "C04 nonlethal hit keeps the wall solid")
	t.eq(_owners_flat(bf), owners_before, "C04 hit does not capture the wall cell")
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
	t.eq(terrain.wall_hp(2), 0, "C05 three same-tick hits remove the wall in spawn order")
	t.that(not terrain.is_wall_active(2), "C05 zero HP disables collision immediately")
	for index in range(bullets.size()):
		t.that(not bool(bullets[index].is_active), "C05 hit bullet %d is consumed" % (index + 1))
	t.eq(_owners_flat(bf), owners_before, "C07 wall destruction alone does not change owners")
	t.eq(_counts_total(bf), GRID * GRID, "C08 denominator unchanged after destruction")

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
	var world: Dictionary = _make_world([1, 2, 3, 4])
	var bf = world["bf"]
	var terrain = world["terrain"]
	var owners_before: Array = _owners_flat(bf)
	var counts_before: Dictionary = bf.owner_counts.duplicate()
	var wall: Rect2 = terrain.wall_rect(3)
	var wall_cell := Vector2i(int(wall.position.x / bf.cell_size), int(wall.position.y / bf.cell_size))
	var owner_of_wall_cell: int = int(bf.owners[wall_cell.x][wall_cell.y])
	var result: Dictionary = terrain.damage_wall(3, FortressTerrain.WALL_HEALTH)
	t.that(bool(result.get("ok", false)) and int(result.get("hp", -1)) == 0, "C07 wall reaches zero HP")
	t.eq(_owners_flat(bf), owners_before, "C07 destruction does not rewrite the owner grid")
	t.eq(bf.owner_counts, counts_before, "C07 destruction does not rewrite counts")
	t.eq(int(bf.owners[wall_cell.x][wall_cell.y]), owner_of_wall_cell, "C07 wall cell keeps its prior owner")
	t.eq(_counts_total(bf), GRID * GRID, "C08 winning base stays the full grid")
	_free_world(world)


func _test_classic_default(t: TestAssert) -> void:
	var holder := Node2D.new()
	root.add_child(holder)
	var bf := Battlefield.new()
	bf.configure(GRID)
	holder.add_child(bf)
	t.that(bf.fortress == null, "C09 classic battlefield has no fortress layer")
	t.that(not bool(bf.attach_fortress(null)), "C09 null terrain is rejected")
	t.that(bf.fortress == null, "C09 rejected attach leaves classic untouched")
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
	t.eq(a["health"], b["health"], "C10 wall HP is identical across two worlds")
	t.eq(a["owners"], b["owners"], "C10 owner grid is identical across two worlds")
	t.eq(a["bullets"], b["bullets"], "C10 active bullets are bit-exact across two worlds")
