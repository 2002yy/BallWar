extends SceneTree

# P4.2 prototype tests: the batch layer is a renderer, so what can be pinned in
# headless is that it reads the pool faithfully, reuses the same bullet nodes,
# tracks recycle/reuse/expansion, and never feeds anything back into the pool.
# Actual MultiMesh output is measured in the windowed matrix runs.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const BulletRenderMode = preload("res://scripts/render/BulletRenderMode.gd")
const BulletBatchLayerScript = preload("res://scripts/render/BulletBatchLayer.gd")

var _root: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[MultimeshBatchTest] prototype contract")
	_test_default_layout_is_nodes(t)
	_test_snapshot_matches_pool(t)
	_test_recycle_and_reuse(t)
	_test_expansion(t)
	await _test_pause_keeps_state(t)
	_test_mode_switch(t)
	t.report("MultimeshBatchTest")
	quit(0 if t.failures.is_empty() else 1)


func _make_world() -> Dictionary:
	_root = Node2D.new()
	root.add_child(_root)
	var bf = Battlefield.new()
	bf.configure(40)
	_root.add_child(bf)
	var trail = BulletTrailLayer.new()
	_root.add_child(trail)
	var pool = BulletPool.new()
	_root.add_child(pool)
	pool.set_trail_layer(trail)
	var layer = BulletBatchLayerScript.new()
	layer.name = "Batch"
	_root.add_child(layer)
	layer.setup(pool, BulletBatchLayerScript.MODE_BATCH)
	layer.capture_snapshot = true
	pool.set_batch_renderer(layer)
	return {"pool": pool, "layer": layer, "trail": trail, "bf": bf}


func _spawn(pool, bf, count: int, faction: int = 0) -> void:
	var span: float = float(bf.grid_size * bf.cell_size)
	for i in count:
		var local := Vector2(10.0 + float(i % 100), 10.0 + float((i * 7) % 400))
		pool.spawn_bullet(faction, bf.to_global(local), Vector2.RIGHT, bf, {})


func _test_default_layout_is_nodes(t: TestAssert) -> void:
	var saved: String = OS.get_environment("BALLWAR_BULLET_LAYOUT")
	BulletRenderMode.set_override("")
	if saved.is_empty():
		t.eq(BulletRenderMode.current(), "nodes", "production default is the node path")
		t.that(not BulletRenderMode.is_batch(), "batch is opt-in only")
	else:
		t.that(true, "env layout present, default check skipped")


func _test_snapshot_matches_pool(t: TestAssert) -> void:
	var w: Dictionary = _make_world()
	var pool = w["pool"]
	var layer = w["layer"]
	var bf = w["bf"]
	_spawn(pool, bf, 300, 2)
	layer._sync_bodies()
	t.eq(int(layer.body_instances), 300, "snapshot covers every active bullet")
	t.eq(layer.snapshot_positions.size(), 300, "snapshot position count")
	t.eq(int(layer.snapshot_factions[0]), 2, "faction is read from the bullet")
	t.eq(int(layer.snapshot_factions[299]), 2, "faction kept for every bullet")
	t.that(is_equal_approx(float(layer.snapshot_sizes[0]), 5.0), "visual radius is the renderer's, not a new constant")
	var worst: float = 0.0
	for i in mini(300, pool.active_bullets.size()):
		var b = pool.active_bullets[i]
		if b != null and is_instance_valid(b):
			worst = maxf(worst, layer.snapshot_positions[i].distance_to(b.global_position))
	t.that(worst < 0.001, "instance position matches the simulated bullet (worst %.4f px)" % worst)
	t.that(pool.active_bullets[0].batch_renderer == layer, "pool attaches the batch renderer to bullets")
	_root.queue_free()
	_root = null


func _test_recycle_and_reuse(t: TestAssert) -> void:
	var w: Dictionary = _make_world()
	var pool = w["pool"]
	var layer = w["layer"]
	var bf = w["bf"]
	_spawn(pool, bf, 200, 0)
	var victim = pool.active_bullets[10]
	var serial: int = int(victim.spawn_serial)
	pool.recycle_bullet(victim)
	layer._sync_bodies()
	t.eq(int(layer.body_instances), 199, "recycled bullet leaves the snapshot")
	t.eq(pool.inactive_bullets.size(), 1, "recycled node goes back to the pool")
	var reused = pool.spawn_bullet(0, bf.to_global(Vector2(60, 60)), Vector2.UP, bf, {})
	t.that(reused == victim, "batch path reuses the same node")
	t.that(int(reused.spawn_serial) != serial, "reused node gets a new serial")
	layer._sync_bodies()
	t.eq(int(layer.body_instances), 200, "reused bullet is drawn again")
	_root.queue_free()
	_root = null


func _test_expansion(t: TestAssert) -> void:
	var w: Dictionary = _make_world()
	var pool = w["pool"]
	var layer = w["layer"]
	var bf = w["bf"]
	_spawn(pool, bf, 1200)
	layer._sync_bodies()
	t.eq(int(layer.body_instances), 1200, "snapshot grows past the initial 256 instances")
	t.eq(pool.active_bullets.size(), 1200, "pool holds every injected bullet")
	t.that(pool.peak_active_count >= 1200, "peak tracks the expanded count")
	_root.queue_free()
	_root = null


func _test_pause_keeps_state(t: TestAssert) -> void:
	var w: Dictionary = _make_world()
	var pool = w["pool"]
	var layer = w["layer"]
	var bf = w["bf"]
	_spawn(pool, bf, 50)
	layer._sync_bodies()
	var before: Vector2 = layer.snapshot_positions[0]
	pool.set_physics_process(false)
	for i in 5:
		await process_frame
	layer._sync_bodies()
	t.eq(int(layer.body_instances), 50, "paused pool keeps the same instance count")
	t.that(layer.snapshot_positions[0].distance_to(before) < 0.001, "paused bullets do not drift")
	pool.set_physics_process(true)
	_root.queue_free()
	_root = null


func _test_mode_switch(t: TestAssert) -> void:
	var w: Dictionary = _make_world()
	var trail = w["trail"]
	var layer = w["layer"]
	t.that(trail.batch_owner == null, "batch mode leaves the trail layer drawing")
	var layer2 = BulletBatchLayerScript.new()
	_root.add_child(layer2)
	layer2.setup(w["pool"], BulletBatchLayerScript.MODE_BATCH_TRAIL)
	t.that(trail.batch_owner == layer2, "batch_trail hands trail drawing to the batch layer")
	t.eq(layer2.trail_dot_instances, 0, "no trail instances before the first sync")
	_root.queue_free()
	_root = null
