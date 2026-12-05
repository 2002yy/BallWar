extends SceneTree

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const SaveGameCodec = preload("res://scripts/SaveGameCodec.gd")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[BulletStepOrderTest] stable spawn-order stepping contract")
	_test_real_spawn_cycle(t)
	_test_drop_and_compact(t)
	_test_reused_node_gets_new_serial(t)
	_test_empty_pool(t)
	_test_restore_order(t)
	_test_step_and_active_sets_match(t)
	t.report("BulletStepOrderTest")
	quit(0 if t.failures.is_empty() else 1)

func _make_pool():
	var pool = BulletPool.new()
	root.add_child(pool)
	return pool

func _spawn(pool) -> Node:
	return pool.spawn_bullet(0, Vector2.ZERO, Vector2.RIGHT, null, {})

func _test_real_spawn_cycle(t: TestAssert) -> void:
	# 走真实 spawn_bullet 路径，不手动改序号。
	var pool = _make_pool()
	var a = _spawn(pool)
	var b = _spawn(pool)
	var c = _spawn(pool)
	t.eq(int(a.spawn_serial), 1, "first bullet gets serial 1")
	t.eq(int(b.spawn_serial), 2, "second bullet gets serial 2")
	t.eq(int(c.spawn_serial), 3, "third bullet gets serial 3")
	t.that(pool.step_order[0] == a and pool.step_order[1] == b and pool.step_order[2] == c, "step order is spawn order")
	t.eq(int(pool.next_spawn_serial), 4, "next serial advances")
	t.that(bool(pool.controlled_mode), "classic pool drives bullets itself")
	t.that(not bool(a.is_physics_processing()), "controlled bullets do not self-step")
	pool.queue_free()

func _test_empty_pool(t: TestAssert) -> void:
	var pool = _make_pool()
	for i in 200:
		pool.recycle_bullet(_spawn(pool))
	pool.step_controlled(MatchClock.STEP_SECONDS)
	t.eq(pool.step_order.size(), 0, "empty pool drops all historical slots")
	t.eq(int(_spawn(pool).step_index), 0, "next wave starts at slot zero")
	pool.queue_free()

func _test_drop_and_compact(t: TestAssert) -> void:
	var pool = _make_pool()
	var a = _spawn(pool)
	var b = _spawn(pool)
	var c = _spawn(pool)
	pool._drop_from_step_order(b)
	t.that(pool.step_order[1] == null, "dropped slot is invalidated in place")
	t.eq(int(pool.step_holes), 1, "hole counted")
	t.eq(int(b.step_index), -1, "dropped bullet loses its step index")
	pool._compact_step_order()
	t.eq(pool.step_order.size(), 2, "compaction removes holes")
	t.that(pool.step_order[0] == a and pool.step_order[1] == c, "compaction keeps spawn order")
	t.eq(int(a.step_index), 0, "index rebuilt for first survivor")
	t.eq(int(c.step_index), 1, "index rebuilt for second survivor")
	pool.queue_free()

func _test_reused_node_gets_new_serial(t: TestAssert) -> void:
	# 真实回收 + 复用：复用的节点必须换新序号，旧位置不得残留在推进队列里。
	var pool = _make_pool()
	var a = _spawn(pool)
	var b = _spawn(pool)
	var c = _spawn(pool)
	pool.recycle_bullet(b)
	t.eq(int(b.spawn_serial), 0, "recycle clears the serial")
	t.that(pool.step_order[1] == null, "recycled slot is empty")
	var reused = _spawn(pool)
	t.that(reused == b, "pooled node is actually reused")
	t.eq(int(reused.spawn_serial), 4, "reused node gets a fresh serial")
	t.eq(pool.step_order.count(reused), 1, "reused node appears exactly once")
	t.eq(pool.step_order.size(), 4, "one slot per spawn event")
	t.that(pool.step_order[3] == reused, "reused node is appended at the end")
	t.that(int(pool.step_order[0].spawn_serial) < int(reused.spawn_serial), "serial order still increases")
	pool.queue_free()

func _test_step_and_active_sets_match(t: TestAssert) -> void:
	var pool = _make_pool()
	_spawn(pool)
	var b = _spawn(pool)
	_spawn(pool)
	pool.recycle_bullet(b)
	var d = _spawn(pool)
	var step_serials: Dictionary = {}
	for item in pool.step_order:
		if item != null and is_instance_valid(item) and item.is_active:
			step_serials[int(item.spawn_serial)] = true
	var active_serials: Dictionary = {}
	for item in pool.get_active_bullets():
		if item != null and is_instance_valid(item) and item.is_active:
			active_serials[int(item.spawn_serial)] = true
	var step_keys: Array = step_serials.keys()
	var active_keys: Array = active_serials.keys()
	step_keys.sort()
	active_keys.sort()
	t.eq(str(step_keys), str(active_keys), "step_order and active_bullets cover the same live bullets")
	t.eq(str(step_keys), str([1, 3, 4]), "recycled bullet is absent from both, reused node has a fresh serial")
	t.eq(int(d.spawn_serial), 4, "reused node serial")
	pool.queue_free()


func _test_restore_order(t: TestAssert) -> void:
	var shuffled: Array = [
		{"faction_id": 1, "spawn_serial": 7},
		{"faction_id": 2, "spawn_serial": 2},
		{"faction_id": 3, "spawn_serial": 5},
	]
	var ordered: Dictionary = SaveGameCodec.sort_bullet_states_by_serial(shuffled)
	t.that(bool(ordered.get("ok", false)), "valid serial set accepted")
	var serials: Array = []
	for entry in ordered.get("bullets", []):
		serials.append(int(entry.get("spawn_serial", -1)))
	t.eq(str(serials), str([2, 5, 7]), "restore order is sorted by spawn_serial")

	var duplicate: Array = [{"spawn_serial": 3}, {"spawn_serial": 3}]
	t.that(not bool(SaveGameCodec.sort_bullet_states_by_serial(duplicate).get("ok", true)), "duplicate serials rejected")
	var non_positive: Array = [{"spawn_serial": 0}]
	t.that(not bool(SaveGameCodec.sort_bullet_states_by_serial(non_positive).get("ok", true)), "non-positive serial rejected")
	var wrong_type: Array = [{"spawn_serial": "3"}]
	t.that(not bool(SaveGameCodec.sort_bullet_states_by_serial(wrong_type).get("ok", true)), "non-numeric serial rejected")

	var legacy: Array = [{"faction_id": 0}, {"faction_id": 1}]
	var migrated: Dictionary = SaveGameCodec.sort_bullet_states_by_serial(legacy)
	t.that(bool(migrated.get("migrated", false)), "legacy save without serials is migrated explicitly")
	t.eq(int(migrated["bullets"][1].get("spawn_serial", 0)), 2, "migration assigns order-based serials")

	var good: Dictionary = {"save_version": "2.2.0", "next_spawn_serial": 4, "bullets": [{"spawn_serial": 1}, {"spawn_serial": 3}]}
	t.that(bool(SaveGameCodec.validate_bullet_serials_for_version(good).get("ok", false)), "load-stage validation accepts a valid serial set")
	var bad_dup: Dictionary = {"save_version": "2.2.0", "next_spawn_serial": 3, "bullets": [{"spawn_serial": 1}, {"spawn_serial": 1}]}
	t.that(not bool(SaveGameCodec.validate_bullet_serials_for_version(bad_dup).get("ok", true)), "load-stage validation rejects duplicates")
	var bad_next: Dictionary = {"save_version": "2.2.0", "next_spawn_serial": 3, "bullets": [{"spawn_serial": 3}]}
	t.that(not bool(SaveGameCodec.validate_bullet_serials_for_version(bad_next).get("ok", true)), "next_spawn_serial must advance past the largest serial")
	var bad_fraction: Dictionary = {"save_version": "2.2.0", "next_spawn_serial": 5, "bullets": [{"spawn_serial": 3.7}]}
	t.that(not bool(SaveGameCodec.validate_bullet_serials_for_version(bad_fraction).get("ok", true)), "fractional serial rejected")
	var legacy_payload: Dictionary = {"save_version": "2.1.0", "bullets": [{"faction_id": 0}]}
	t.that(bool(SaveGameCodec.validate_bullet_serials_for_version(legacy_payload).get("ok", false)), "2.1 payloads stay loadable (explicit migration path)")
