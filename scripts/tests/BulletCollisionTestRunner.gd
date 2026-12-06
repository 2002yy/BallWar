extends SceneTree

# G3-A bullet-vs-bullet contract checks (G301-G314).
# Pure simulation: no rendering, no production match rules, no fortress.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const MainScene = preload("res://scripts/Main.gd")
const BulletDuelLabScript = preload("res://scripts/BulletDuelLab.gd")

const GRID: int = 40
const STEP: float = 1.0 / 60.0
const RADIUS_SUM: float = 10.0

var _holder: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[BulletCollisionTest] G3-A continuous-time bullet collision")
	_test_math(t)                    # G302/G303/G307
	_test_head_on(t)                 # G301
	_test_oblique_high_speed(t)      # G302
	_test_time_offset(t)             # G303
	_test_same_faction(t)            # G304
	_test_three_bullets(t)           # G305
	_test_serial_time_priority(t)    # G306
	_test_overlap_static(t)          # G307
	_test_boundary_clamp(t)          # G308
	_test_no_side_effects(t)         # G309
	_test_expired_new_reuse(t)       # G310
	_test_classic_off(t)             # G311
	_test_determinism(t)             # G312
	_test_visual_independence(t)     # G313
	_test_plan_age_contract(t)       # G315
	_test_cross_mode_equivalence(t)  # G316
	_test_recycled_node_identity(t)  # G317
	_test_wall_fallback(t)           # G3-A scope guard
	await _test_restore_barrier(t)   # G314
	await _test_lab_lifecycle(t)     # G318/G319
	t.report("BulletCollisionTest")
	quit(0 if t.failures.is_empty() else 1)


func _world(grid: int = GRID, collision: bool = true) -> Dictionary:
	_holder = Node2D.new()
	_holder.name = "G3World"
	root.add_child(_holder)
	var bf = Battlefield.new()
	bf.configure(grid)
	_holder.add_child(bf)
	var pool = BulletPool.new()
	_holder.add_child(pool)
	pool.bullet_collision_enabled = collision
	return {"bf": bf, "pool": pool}


func _free(world: Dictionary) -> void:
	if _holder != null and is_instance_valid(_holder):
		_holder.queue_free()
	_holder = null


func _spawn(pool, bf, local_position: Vector2, direction: Vector2, faction_id: int = 0, speed: float = 0.0) -> Node:
	var bullet = pool.spawn_bullet(faction_id, bf.to_global(local_position), direction, bf, {})
	bullet.spawn_frame = -1
	bullet.turret_hit_check_timer = 999.0
	if speed > 0.0:
		bullet.speed = speed
	return bullet


func _step(pool, ticks: int) -> void:
	for i in range(ticks):
		pool.step_controlled(STEP)


func _bullet_digest(pool, bf) -> Array:
	var rows: Array = []
	var bullets: Array = pool.get_active_bullets()
	bullets.sort_custom(func(a, b): return int(a.spawn_serial) < int(b.spawn_serial))
	for bullet in bullets:
		if bullet == null or not is_instance_valid(bullet):
			continue
		rows.append([int(bullet.spawn_serial), int(bullet.faction_id), bf.to_local(bullet.global_position), bullet.direction])
	return rows


func _test_math(t: TestAssert) -> void:
	# G301: head-on.
	var t_head: float = BulletCollision.first_contact_time(Vector2(0, 0), Vector2(10, 0), Vector2(20, 0), Vector2(-10, 0), RADIUS_SUM)
	t.that(absf(t_head - 0.5) < 0.0001, "G301 head-on contact time is half a tick")
	# G302: high-speed crossing.
	var t_fast: float = BulletCollision.first_contact_time(Vector2(0, 0), Vector2(100, 0), Vector2(100, 0), Vector2(-100, 0), RADIUS_SUM)
	t.that(t_fast > 0.0 and t_fast < 0.5, "G302 high-speed crossing has a finite TOI")
	# G303: trajectories cross in space but not in time.
	var t_late: float = BulletCollision.first_contact_time(Vector2(0, 0), Vector2(20, 0), Vector2(10, 30), Vector2(0, -20), RADIUS_SUM)
	t.that(t_late < 0.0, "G303 same-space/different-time trajectories do not collide")
	# G307: initial overlap and static objects.
	t.that(BulletCollision.first_contact_time(Vector2(10, 10), Vector2.ZERO, Vector2(10, 10), Vector2.ZERO, RADIUS_SUM) == 0.0, "G307 initial overlap is contact at t=0")
	t.that(BulletCollision.first_contact_time(Vector2(0, 0), Vector2.ZERO, Vector2(20, 0), Vector2.ZERO, RADIUS_SUM) < 0.0, "G307 separated static objects do not collide")
	t.that(BulletCollision.first_contact_time(Vector2(0, 0), Vector2(10, 0), Vector2(20, 0), Vector2(10, 0), RADIUS_SUM) < 0.0, "G307 same-direction chase outside radius does not collide")
	t.eq(BulletCollision.contact_key(0.1234567), BulletCollision.contact_key(0.12345674), "G305 contact key quantizes consistently")


func _test_head_on(t: TestAssert) -> void:
	var world: Dictionary = _world()
	var pool = world["pool"]
	var bf = world["bf"]
	var a = _spawn(pool, bf, Vector2(220, 100), Vector2.RIGHT, 0)
	var b = _spawn(pool, bf, Vector2(300, 100), Vector2.LEFT, 1)
	_step(pool, 30)
	t.that(not a.is_active and not b.is_active, "G301 head-on pair is destroyed")
	t.eq(pool.bullet_collision_pairs_total, 1, "G301 one collision pair is recorded")
	t.gt(pool.bullet_collision_candidates_total, 0, "G301 a candidate pair was examined")
	_free(world)


func _test_oblique_high_speed(t: TestAssert) -> void:
	var world: Dictionary = _world()
	var pool = world["pool"]
	var bf = world["bf"]
	var a = _spawn(pool, bf, Vector2(240, 100), Vector2(1, 0.2), 0, 1200.0)
	var b = _spawn(pool, bf, Vector2(260, 100), Vector2(-1, 0.2), 1, 1200.0)
	pool.step_controlled(STEP)
	t.that(not a.is_active and not b.is_active, "G302 oblique high-speed crossing is caught in one tick")
	_free(world)


func _test_time_offset(t: TestAssert) -> void:
	var world: Dictionary = _world()
	var pool = world["pool"]
	var bf = world["bf"]
	var a = _spawn(pool, bf, Vector2(100, 100), Vector2.DOWN, 0)
	var b = _spawn(pool, bf, Vector2(420, 100), Vector2.DOWN, 1)
	_step(pool, 40)
	t.that(a.is_active and b.is_active, "G303 parallel time-offset bullets both survive")
	t.eq(pool.bullet_collision_pairs_total, 0, "G303 no pair is recorded")
	_free(world)


func _test_same_faction(t: TestAssert) -> void:
	var world: Dictionary = _world()
	var pool = world["pool"]
	var bf = world["bf"]
	var a = _spawn(pool, bf, Vector2(100, 100), Vector2.RIGHT, 0)
	var b = _spawn(pool, bf, Vector2(200, 100), Vector2.LEFT, 0)
	_step(pool, 20)
	t.that(a.is_active and b.is_active, "G304 same-faction bullets pass through")
	t.eq(pool.bullet_collision_pairs_total, 0, "G304 same-faction pair is ignored")
	_free(world)


func _test_three_bullets(t: TestAssert) -> void:
	var world: Dictionary = _world()
	var pool = world["pool"]
	var bf = world["bf"]
	var a = _spawn(pool, bf, Vector2(100, 100), Vector2.RIGHT, 1)
	var b = _spawn(pool, bf, Vector2(100, 100), Vector2.LEFT, 2)
	var c = _spawn(pool, bf, Vector2(100, 100), Vector2.UP, 0)
	pool.step_controlled(STEP)
	t.that(not a.is_active and not b.is_active, "G305 lowest serial pair is destroyed")
	t.that(c.is_active, "G305 third bullet survives one-per-bullet pairing")
	t.eq(pool.bullet_collision_pairs_total, 1, "G305 only one pair is formed")
	_free(world)


func _test_serial_time_priority(t: TestAssert) -> void:
	var world: Dictionary = _world()
	var pool = world["pool"]
	var bf = world["bf"]
	# Serial 1 (late contact) and serial 3 (early contact) are same faction.
	var late = _spawn(pool, bf, Vector2(433.5, 100), Vector2.LEFT, 1)
	var center = _spawn(pool, bf, Vector2(420, 100), Vector2.ZERO, 0, 0.0)
	center.speed = 0.0
	var early = _spawn(pool, bf, Vector2(431, 100), Vector2.LEFT, 1)
	pool.step_controlled(STEP)
	t.that(not center.is_active and not early.is_active, "G306 earlier contact wins even with higher serials")
	t.that(late.is_active, "G306 late-contact low-serial bullet survives when its partner is already paired")
	_free(world)


func _test_overlap_static(t: TestAssert) -> void:
	var world: Dictionary = _world()
	var pool = world["pool"]
	var bf = world["bf"]
	var a = _spawn(pool, bf, Vector2(100, 100), Vector2.ZERO, 0, 0.0)
	a.speed = 0.0
	var b = _spawn(pool, bf, Vector2(100, 100), Vector2.ZERO, 1, 0.0)
	b.speed = 0.0
	pool.step_controlled(STEP)
	t.that(not a.is_active and not b.is_active, "G307 initial overlap cancels both bullets")
	_free(world)


func _test_boundary_clamp(t: TestAssert) -> void:
	var world: Dictionary = _world()
	var pool = world["pool"]
	var bf = world["bf"]
	var map_size: float = float(bf.grid_size * bf.cell_size)
	var bullet = _spawn(pool, bf, Vector2(map_size - 1.0, 100), Vector2.RIGHT, 1)
	t.that(bullet.plan_step(STEP, float(bullet.age) + STEP), "G308 boundary plan is produced")
	t.that(bullet.plan_bounced(), "G308 boundary plan reports a bounce")
	t.that(absf(bullet.plan_end_local().x - map_size) < 0.0001, "G308 plan clamps to the boundary")
	pool.step_controlled(STEP)
	var actual: Vector2 = bf.to_local(bullet.global_position)
	t.that(absf(actual.x - bullet.plan_end_local().x) < 0.0001, "G308 submitted position matches the plan")
	t.that(bullet.direction.x < 0.0, "G308 direction flips at the boundary")
	_free(world)


func _test_no_side_effects(t: TestAssert) -> void:
	var world: Dictionary = _world()
	var pool = world["pool"]
	var bf = world["bf"]
	var owners_before: Array = bf.owners.duplicate(true)
	var counts_before: Dictionary = bf.owner_counts.duplicate()
	# Both start already inside one bullet diameter, so cancellation happens
	# before the first cell capture.
	var a = _spawn(pool, bf, Vector2(270, 100), Vector2.RIGHT, 0)
	var b = _spawn(pool, bf, Vector2(276, 100), Vector2.LEFT, 1)
	pool.step_controlled(STEP)
	t.that(not a.is_active and not b.is_active, "G309 overlapping enemy bullets cancel")
	t.eq(bf.owners, owners_before, "G309 canceled bullets do not write territory")
	t.eq(bf.owner_counts, counts_before, "G309 canceled bullets do not change counts")
	_free(world)


func _test_expired_new_reuse(t: TestAssert) -> void:
	var world: Dictionary = _world()
	var pool = world["pool"]
	var bf = world["bf"]
	var expired = _spawn(pool, bf, Vector2(100, 100), Vector2.RIGHT, 0)
	expired.age = GameConfig.BULLET_MAX_LIFETIME - 0.001
	var expired_serial: int = int(expired.spawn_serial)
	var expired_total_before: int = int(pool.expired_bullets_total)
	var normal = _spawn(pool, bf, Vector2(140, 100), Vector2.RIGHT, 0)
	pool.step_controlled(STEP)
	t.that(not expired.is_active, "G310 expiring bullet is recycled")
	t.that(normal.is_active, "G310 normal bullet survives")
	t.eq(pool.expired_bullets_total, expired_total_before + 1, "G310 expiry counter advances")

	var fresh = _spawn(pool, bf, Vector2(200, 100), Vector2.RIGHT, 2)
	fresh.spawn_frame = Engine.get_physics_frames()
	var fresh_pos: Vector2 = bf.to_local(fresh.global_position)
	pool.step_controlled(STEP)
	t.that(fresh.is_active, "G310 newly spawned bullet stays alive")
	t.that(bf.to_local(fresh.global_position).is_equal_approx(fresh_pos), "G310 newly spawned bullet does not move this tick")

	var reused = _spawn(pool, bf, Vector2(240, 100), Vector2.RIGHT, 3)
	t.neq(int(reused.spawn_serial), expired_serial, "G310 recycled node gets a new serial")
	t.that(int(reused.spawn_serial) > expired_serial, "G310 serials are monotonic")
	_free(world)


func _test_classic_off(t: TestAssert) -> void:
	var world_off: Dictionary = _world(GRID, false)
	var a = _spawn(world_off["pool"], world_off["bf"], Vector2(240, 100), Vector2.RIGHT, 0)
	var b = _spawn(world_off["pool"], world_off["bf"], Vector2(280, 100), Vector2.LEFT, 1)
	_step(world_off["pool"], 8)
	t.that(a.is_active and b.is_active, "G311 classic path lets enemy bullets pass")
	t.eq(world_off["pool"].bullet_collision_pairs_total, 0, "G311 classic path records no collisions")
	_free(world_off)

	var world_on: Dictionary = _world(GRID, true)
	var c = _spawn(world_on["pool"], world_on["bf"], Vector2(240, 100), Vector2.RIGHT, 0)
	var d = _spawn(world_on["pool"], world_on["bf"], Vector2(280, 100), Vector2.LEFT, 1)
	_step(world_on["pool"], 15)
	t.that(not c.is_active and not d.is_active, "G311 experiment switch enables cancellation")
	_free(world_on)


func _run_world(collision: bool) -> Dictionary:
	var world: Dictionary = _world(GRID, collision)
	var pool = world["pool"]
	var bf = world["bf"]
	_spawn(pool, bf, Vector2(100, 100), Vector2(1, 0.15), 0)
	_spawn(pool, bf, Vector2(420, 100), Vector2(-1, -0.15), 1)
	_spawn(pool, bf, Vector2(100, 420), Vector2(0.2, 1), 2)
	_spawn(pool, bf, Vector2(420, 420), Vector2(-0.2, -1), 3)
	_step(pool, 60)
	var result: Dictionary = {
		"bullets": _bullet_digest(pool, bf),
		"pairs": int(pool.bullet_collision_pairs_total),
	}
	_free(world)
	return result


func _test_determinism(t: TestAssert) -> void:
	var first: Dictionary = _run_world(true)
	var second: Dictionary = _run_world(true)
	t.eq(first["bullets"], second["bullets"], "G312 fixed-input G3 trajectories are identical")
	t.eq(first["pairs"], second["pairs"], "G312 fixed-input collision pairs are identical")


func _test_visual_independence(t: TestAssert) -> void:
	var world: Dictionary = _world(GRID, true)
	var pool = world["pool"]
	var bf = world["bf"]
	var a = _spawn(pool, bf, Vector2(240, 100), Vector2.RIGHT, 0)
	var b = _spawn(pool, bf, Vector2(280, 100), Vector2.LEFT, 1)
	a.simple_draw = true
	b.reduce_visual_effects = true
	_step(pool, 15)
	t.that(not a.is_active and not b.is_active, "G313 visual flags do not change collision outcome")
	_free(world)


func _tangent_parity(age_value: float, bullet, bf) -> int:
	var board_position: Vector2 = bf.to_local(bullet.global_position)
	var seed_value: int = int(age_value * 1000.0) + int(bullet.faction_id) * 37 + int(board_position.x + board_position.y)
	return -1 if seed_value % 2 == 0 else 1


func _test_plan_age_contract(t: TestAssert) -> void:
	var world: Dictionary = _world()
	var pool = world["pool"]
	var bf = world["bf"]
	var map_size: float = float(bf.grid_size * bf.cell_size)
	# Axis-aligned upward motion hits the top boundary immediately; the
	# stabilizer then adds a tangent component whose sign reads age.
	var bullet = _spawn(pool, bf, Vector2(map_size * 0.5, 1.0), Vector2.UP, 1)
	var pre_age: float = -1.0
	var post_age: float = -1.0
	for i in range(2000):
		var candidate: float = 0.00005 + 0.00013 * float(i)
		if _tangent_parity(candidate, bullet, bf) != _tangent_parity(candidate + STEP, bullet, bf):
			pre_age = candidate
			post_age = candidate + STEP
			break
	t.that(pre_age >= 0.0, "G315 fixture finds an age that straddles the millisecond boundary")
	if pre_age < 0.0:
		_free(world)
		return
	bullet.age = pre_age
	t.that(bullet.plan_step(STEP, post_age), "G315 boundary plan succeeds")
	t.that(bullet.plan_bounced(), "G315 fixture actually bounces")
	t.eq(signf(bullet.planned_direction().x), float(_tangent_parity(post_age, bullet, bf)),
		"G315 plan uses the post-increment tick age")
	t.neq(signf(bullet.planned_direction().x), float(_tangent_parity(pre_age, bullet, bf)),
		"G315 pre-increment age would have inverted the tangent")
	_free(world)


func _run_single_trace(collision: bool, start: Vector2, direction: Vector2, faction_id: int, start_age: float, ticks: int) -> Array:
	var world: Dictionary = _world(GRID, collision)
	var pool = world["pool"]
	var bf = world["bf"]
	var bullet = _spawn(pool, bf, start, direction, faction_id)
	bullet.age = start_age
	var trace: Array = []
	for tick in range(ticks):
		pool.step_controlled(STEP)
		if not bullet.is_active:
			trace.append(["gone"])
			break
		trace.append([bf.to_local(bullet.global_position), bullet.direction, bullet.age])
	_free(world)
	return trace


func _test_cross_mode_equivalence(t: TestAssert) -> void:
	# Invariant: with no bullet-vs-bullet contact, the experiment switch must not
	# change a single position, direction or age. Boundary bounces are included
	# because their tangent sign reads age.
	var map_size: float = float(GRID * Battlefield.cell_size_for_grid(GRID))
	var cases: Array = [
		[Vector2(map_size * 0.85, map_size * 0.22), Vector2(1.0, 0.01), 0, 0.0003],
		[Vector2(map_size * 0.15, map_size * 0.38), Vector2(-1.0, 0.02), 1, 0.0061],
		[Vector2(map_size * 0.42, map_size * 0.82), Vector2(0.01, 1.0), 2, 0.0119],
		[Vector2(map_size * 0.63, map_size * 0.18), Vector2(0.02, -1.0), 3, 0.0173],
	]
	for case in cases:
		var off_trace: Array = _run_single_trace(false, case[0], case[1], int(case[2]), float(case[3]), 300)
		var on_trace: Array = _run_single_trace(true, case[0], case[1], int(case[2]), float(case[3]), 300)
		t.eq(on_trace, off_trace, "G316 no-contact trajectory is identical with the switch on and off")


func _test_recycled_node_identity(t: TestAssert) -> void:
	var world: Dictionary = _world(GRID, true)
	var pool = world["pool"]
	var bf = world["bf"]
	var a = _spawn(pool, bf, Vector2(240, 100), Vector2.RIGHT, 0)
	var b = _spawn(pool, bf, Vector2(280, 100), Vector2.LEFT, 1)
	var a_id: int = int(a.get_instance_id())
	var b_id: int = int(b.get_instance_id())
	var b_serial: int = int(b.spawn_serial)
	_step(pool, 12)
	t.that(not a.is_active and not b.is_active, "G317 enemy pair is canceled")
	t.eq(int(a.spawn_serial), 0, "G317 a recycled node drops its tick serial")
	var c = _spawn(pool, bf, Vector2(60, 60), Vector2.RIGHT, 0)
	t.that(int(c.get_instance_id()) == a_id or int(c.get_instance_id()) == b_id, "G317 fixture reuses a recycled node")
	t.that(int(c.spawn_serial) > b_serial, "G317 a reused node carries a fresh serial")
	var before: Vector2 = bf.to_local(c.global_position)
	pool.step_controlled(STEP)
	t.that(c.is_active, "G317 a fresh bullet on a reused node survives")
	t.that(bf.to_local(c.global_position).distance_to(before) > 1.0, "G317 a fresh bullet moves on its reuse tick")
	_free(world)


func _test_wall_fallback(t: TestAssert) -> void:
	var world: Dictionary = _world(GRID, true)
	var pool = world["pool"]
	var bf = world["bf"]
	var terrain := FortressTerrain.new(GRID, bf.cell_size, false, [2, 3])
	t.that(bf.attach_fortress(terrain), "G3 scope fixture attaches a fortress")
	var a = _spawn(pool, bf, Vector2(220, 100), Vector2.RIGHT, 0)
	var b = _spawn(pool, bf, Vector2(300, 100), Vector2.LEFT, 1)
	_step(pool, 20)
	t.eq(pool.bullet_collision_pairs_total, 0, "G3 falls back to classic when a fortress is present")
	t.that(a.is_active and b.is_active, "G3 wall fallback keeps enemy bullets alive")
	_free(world)


func _test_restore_barrier(t: TestAssert) -> void:
	var main: Node2D = MainScene.new()
	main.name = "G3BarrierMain"
	main.selected_grid_size = 40
	main.selected_palette_name = "经典"
	main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	main.selected_time_limit_minutes = 5
	main.selected_save_slot = 5
	get_root().add_child(main)
	for i in range(4):
		await process_frame
	main._restore_barrier_active = true
	t.that(not main.start_bullet_collision_lab(40), "G314 lab start is rejected while the restore barrier is active")
	main._restore_barrier_active = false
	t.that(main.menu_layer != null and is_instance_valid(main.menu_layer), "G314 start menu is available for the F9 entry")
	var f9_event := InputEventKey.new()
	f9_event.keycode = KEY_F9
	f9_event.pressed = true
	main._unhandled_input(f9_event)
	t.that(main.runtime.bullet_collision_lab, "G314 F9 starts the bullet duel lab")
	t.that(main.runtime.bullet_pool.bullet_collision_enabled, "G314 lab enables the experiment switch")
	t.eq(main.runtime.bullet_pool.bullet_collision_pairs_total, 0, "G314 lab starts with no collision history")
	var save_attempt: Dictionary = main._save_game_progress()
	t.that(not bool(save_attempt.get("ok", true)), "G314 lab rejects ordinary saves")
	t.that(str(save_attempt.get("error_message", "")).contains("不支持存档"), "G314 rejection explains the missing G3 save schema")
	main._cleanup_game_layer()
	await process_frame
	t.that(not main.runtime.bullet_pool.bullet_collision_enabled if main.runtime.bullet_pool != null else true,
		"G314 cleanup clears the experiment switch")
	main.queue_free()
	await process_frame


func _test_lab_lifecycle(t: TestAssert) -> void:
	var main: Node2D = MainScene.new()
	main.name = "G3LifecycleMain"
	main.selected_grid_size = 40
	main.selected_palette_name = "经典"
	main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	main.selected_time_limit_minutes = 5
	main.selected_save_slot = 5
	get_root().add_child(main)
	for i in range(4):
		await process_frame

	t.that(main.start_bullet_collision_lab(40, "C", true), "G318 lab starts for the lifecycle checks")
	var lab = main.game_layer.get_node_or_null("BulletDuelLab") if main.game_layer != null else null
	t.that(lab != null, "G318 lab node exists")
	if lab != null:
		lab._right_delay = 0.5
		for i in range(60):
			lab._fire_manual()
		t.that(lab._pending.size() <= BulletDuelLabScript.MAX_PENDING_SHOTS,
			"G318 delayed manual fire queue is bounded")
		t.that(main.runtime.bullet_pool.get_active_count() <= GameConfig.get_max_active_bullets(),
			"G318 lab active bullets stay inside the pool cap")
		t.that(bool(main.runtime.bullet_pool.lab_metrics_enabled), "G318 lab enables breakthrough metrics")

	main._cleanup_game_layer()
	await process_frame
	main._start_game(40, true, false, 0.0)
	t.that(not main.runtime.bullet_collision_lab, "G319 a classic match clears the lab flag")
	t.that(not main.runtime.bullet_pool.bullet_collision_enabled, "G319 a classic match disables bullet collision")
	t.that(not bool(main.runtime.bullet_pool.lab_metrics_enabled), "G319 a classic match disables lab metrics")
	t.eq(GameConfig.get_time_limit_seconds(), float(GameConfig.get_time_limit_minutes() * 60),
		"G319 the lab time limit does not leak into a classic match")
	t.that(bool(main.runtime.event_controller.event_roulette_enabled), "G319 random events are re-enabled")
	var chambers_visible: bool = true
	for chamber in main.runtime.chambers.values():
		if chamber != null and is_instance_valid(chamber) and not chamber.visible:
			chambers_visible = false
	t.that(chambers_visible, "G319 control chambers are visible again")

	main._cleanup_game_layer()
	await process_frame
	main.queue_free()
	await process_frame
