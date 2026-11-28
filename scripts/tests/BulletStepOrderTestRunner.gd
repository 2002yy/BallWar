extends SceneTree

const TestAssert = preload("res://scripts/tests/TestAssert.gd")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[BulletStepOrderTest] stable spawn-order stepping contract")
	_test_append_and_serial(t)
	_test_drop_and_compact(t)
	_test_no_sort_needed(t)
	t.report("BulletStepOrderTest")
	quit(0 if t.failures.is_empty() else 1)

func _make_pool():
	var pool = BulletPool.new()
	root.add_child(pool)
	return pool

func _spawn(pool) -> Node:
	var bullet = Bullet.new()
	bullet.is_active = true
	pool.add_child(bullet)
	pool._finalize_spawned_bullet(bullet)
	return bullet

func _test_append_and_serial(t: TestAssert) -> void:
	var pool = _make_pool()
	var a = _spawn(pool)
	var b = _spawn(pool)
	var c = _spawn(pool)
	t.eq(int(a.spawn_serial), 1, "first bullet gets serial 1")
	t.eq(int(b.spawn_serial), 2, "second bullet gets serial 2")
	t.eq(int(c.spawn_serial), 3, "third bullet gets serial 3")
	t.eq(pool.step_order.size(), 3, "step order follows spawn count")
	t.that(pool.step_order[0] == a and pool.step_order[1] == b and pool.step_order[2] == c, "step order is spawn order")
	t.eq(int(pool.next_spawn_serial), 4, "next serial advances past the last spawn")
	t.that(bool(pool.controlled_mode), "classic pool drives bullets itself")
	t.that(not bool(a.is_physics_processing()), "controlled bullets do not self-step")
	pool.queue_free()

func _test_drop_and_compact(t: TestAssert) -> void:
	var pool = _make_pool()
	var a = _spawn(pool)
	var b = _spawn(pool)
	var c = _spawn(pool)
	b.is_active = false
	pool._drop_from_step_order(b)
	t.that(pool.step_order[1] == null, "recycled slot is invalidated, not removed in place")
	t.eq(int(pool.step_holes), 1, "hole counted")
	t.eq(int(b.step_index), -1, "recycled bullet loses its step index")
	t.eq(pool.active_bullets.size(), 3, "swap-remove array is untouched by the drop")
	pool._compact_step_order()
	t.eq(pool.step_order.size(), 2, "compaction removes holes")
	t.that(pool.step_order[0] == a and pool.step_order[1] == c, "compaction keeps spawn order")
	t.eq(int(a.step_index), 0, "index rebuilt for first survivor")
	t.eq(int(c.step_index), 1, "index rebuilt for second survivor")
	pool.queue_free()

func _test_no_sort_needed(t: TestAssert) -> void:
	# 回收后复用的节点重新入队时追加到末尾，旧记录已失效，不会被重复推进。
	var pool = _make_pool()
	var a = _spawn(pool)
	var b = _spawn(pool)
	b.is_active = false
	pool._drop_from_step_order(b)
	b.spawn_serial = 0
	b.is_active = true
	pool._finalize_spawned_bullet(b)
	t.eq(int(b.spawn_serial), 3, "reused node gets a fresh serial")
	t.eq(pool.step_order.size(), 3, "reused node appended once")
	t.that(pool.step_order[2] == b, "reused node goes to the end of the step order")
	t.eq(pool.step_order.count(b), 1, "reused node appears exactly once")
	t.that(pool.step_order[0] == a, "older bullet keeps its position")
	pool.queue_free()
