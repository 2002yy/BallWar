extends SceneTree

# P4.3 instrumentation contract: profiling is off by default, recording is
# opt-in, and the counters stay consistent with the measured step wall time.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[SimProfileTest] instrumentation contract")
	var world: Dictionary = _make_world()
	var pool = world["pool"]
	var bf = world["bf"]
	var child = Node2D.new()
	world["root"].add_child(child)

	for i in 50:
		pool.spawn_bullet(0, bf.to_global(Vector2(40.0 + i * 8.0, 120.0)), Vector2.RIGHT, bf, {})
	for bullet in pool.active_bullets:
		if bullet != null and is_instance_valid(bullet):
			bullet.spawn_frame = -1

	t.that(not pool.profile_enabled, "stage profiling is off by default")
	t.that(not pool.record_step_times, "tick recording is off by default")
	t.eq(pool.step_times_usec.size(), 0, "no samples before recording is enabled")

	pool.step_controlled(MatchClock.STEP_SECONDS)
	t.that(pool.last_step_usec > 0, "step wall time is always recorded")
	t.eq(pool.step_times_usec.size(), 0, "step times stay empty while recording is off")

	pool.record_step_times = true
	pool.step_controlled(MatchClock.STEP_SECONDS)
	t.eq(pool.step_times_usec.size(), 1, "one sample per step_controlled call")
	t.that(int(pool.step_times_usec[0]) > 0, "sample is a positive microsecond value")

	pool.profile_enabled = true
	pool.step_controlled(MatchClock.STEP_SECONDS)
	var stages: int = pool.prof_loop_usec + pool.prof_lifetime_usec + pool.prof_move_usec \
		+ pool.prof_trail_usec + pool.prof_turret_usec + pool.prof_cell_usec
	t.that(pool.prof_tick_usec > 0, "tick time is recorded when profiling")
	t.that(stages <= pool.last_step_usec + 50, "stage sum does not exceed the step wall time")
	t.that(pool.prof_move_usec > 0, "movement stage sees non-zero time")
	t.that(pool.prof_trail_usec > 0, "trail stage sees non-zero time")

	# Turning profiling off must not change positions or the step contract.
	pool.profile_enabled = false
	pool.record_step_times = false
	pool.step_times_usec = PackedInt32Array()
	var before: Vector2 = pool.active_bullets[0].global_position
	pool.step_controlled(MatchClock.STEP_SECONDS)
	var after: Vector2 = pool.active_bullets[0].global_position
	t.that(before.distance_to(after) > 0.0, "pool still steps bullets with instrumentation off")
	t.eq(pool.step_times_usec.size(), 0, "recording off again")

	world["root"].queue_free()
	t.report("SimProfileTest")
	quit(0 if t.failures.is_empty() else 1)


func _make_world() -> Dictionary:
	var root_node: Node2D = Node2D.new()
	root.add_child(root_node)
	var bf = Battlefield.new()
	bf.configure(40)
	root_node.add_child(bf)
	var trail = BulletTrailLayer.new()
	root_node.add_child(trail)
	var pool = BulletPool.new()
	root_node.add_child(pool)
	pool.set_trail_layer(trail)
	return {"root": root_node, "pool": pool, "bf": bf}
