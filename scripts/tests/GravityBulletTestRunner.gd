extends SceneTree

# G5-E3-B controlled real-bullet tests for the gravity lens. The field is
# enabled only through the experimental entry and only bends the heading before
# movement; capture, turret hits, speed and lifetime stay on the normal path.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")

const GRID: int = 20
const PREVIEW_TICK: int = 30
const APPLY_TICK: int = 60
const END_TICK: int = 180
const DT: float = 1.0 / 60.0

var _main: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[GravityBulletTest] real bullet: off-field, bend, capture, hit, expiry")
	await _start(t)
	await _test_active_window(t)
	await _test_off_field(t)
	await _test_entry_bend_and_speed(t)
	await _test_capture(t)
	await _test_turret_hit(t)
	await _test_expiry(t)
	await _dispose_async()
	t.report("GravityBulletTest")
	quit(0 if t.failures.is_empty() else 1)


func _start(t: TestAssert) -> void:
	GameConfig.reset_runtime_defaults()
	_main = MainScene.new()
	_main.name = "GravityBullet"
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	get_root().add_child(_main)
	await process_frame
	var config := FormalMatchConfigScript.make(
		"command", 0, [1, 2, 2, 2], [0, 1, 2, 3], 20001, GRID,
		"elimination", 15, 0, 2, 5, true,
		MapRules.CLASSIC_PLAINS, 1, MapRules.TERRITORY_CLASSIC
	)
	t.that(_main.start_formal_match(config), "E3-B formal classic match starts")
	await create_timer(0.3).timeout
	t.that(not _main.enable_gravity_lens_event(PREVIEW_TICK, APPLY_TICK, END_TICK, 1.0, 0.80),
		"E3-C entry rejects an outer ratio above the shared cap")
	t.that(not _main.enable_gravity_lens_event(PREVIEW_TICK, APPLY_TICK, END_TICK, 1.0, 0.30, 5.0),
		"E3-C entry rejects core cells above the shared cap")
	t.that(_main.runtime.gravity_field == null, "E3-C rejected entries leave no field behind")
	t.that(_main.enable_gravity_lens_event(PREVIEW_TICK, APPLY_TICK, END_TICK, 1.0), "E3-B lens enables")
	t.that(await _wait_ticks(APPLY_TICK + 5), "E3-B match reached the active window")


func _test_active_window(t: TestAssert) -> void:
	var field = _main.runtime.gravity_field
	t.that(field != null, "E3-B field exists")
	if field == null:
		return
	t.that(bool(field.active), "E3-B field is active inside the window")
	t.eq(_main.runtime.bullet_pool.gravity_field, field, "E3-B bullet pool carries the active field")
	t.eq(field.model, GravityField.MODEL_ONE_WAY, "E3-B first experiment uses the one-way model")
	t.that(absf(float(field.turn_rate) - 1.0) <= 0.0001, "E3-B turn rate is 1.0 rad/s")
	var map_size: float = float(_main.runtime.battlefield.grid_size * _main.runtime.battlefield.cell_size)
	t.that(absf(float(field.outer_radius) - map_size * 0.30) <= 0.5, "E3-B outer radius is 30% of the map")


func _pause_manual() -> void:
	paused = true
	await process_frame
	_main.runtime.bullet_pool.set_physics_process(false)


func _resume_manual() -> void:
	_main.runtime.bullet_pool.set_physics_process(true)
	paused = false
	await process_frame


func _test_off_field(t: TestAssert) -> void:
	await _pause_manual()
	_main.runtime.bullet_pool.set_gravity_diagnostics(true)
	var field = _main.runtime.gravity_field
	var start: Vector2 = _main.runtime.battlefield.to_global(field.center + Vector2(field.outer_radius * 1.2, 0.0))
	var bullet = _spawn(start, Vector2.RIGHT)
	t.that(bullet != null, "E3-B off-field bullet spawns")
	if bullet == null:
		await _resume_manual()
		return
	var before: Vector2 = bullet.direction
	bullet.step_tick(DT)
	t.that(bullet.direction.distance_to(before) <= 0.0001, "E3-B off-field direction is unchanged")
	t.that(not bool(bullet.gravity_diag_entered) and absf(float(bullet.gravity_diag_turn_total)) <= 0.000001,
		"E3-C diagnostics stay empty outside the field")
	await _resume_manual()


func _test_entry_bend_and_speed(t: TestAssert) -> void:
	await _pause_manual()
	_main.runtime.bullet_pool.set_gravity_diagnostics(true)
	var field = _main.runtime.gravity_field
	var start: Vector2 = _main.runtime.battlefield.to_global(field.center + Vector2(-field.outer_radius * 0.5, 0.0))
	var bullet = _spawn(start, Vector2.UP)
	t.that(bullet != null, "E3-B in-field bullet spawns")
	if bullet == null:
		await _resume_manual()
		return
	var before_dir: Vector2 = bullet.direction
	var before_pos: Vector2 = bullet.global_position
	bullet.step_tick(DT)
	var turned: float = absf(before_dir.angle_to(bullet.direction))
	t.that(turned > 0.0001, "E3-B in-field bullet bends toward the centre")
	t.that(turned <= field.turn_rate * DT + 0.0001, "E3-B single-step bend stays under the turn cap")
	t.that(bool(bullet.gravity_diag_entered), "E3-C diagnostics mark the bullet as inside the field")
	t.that(absf(float(bullet.gravity_diag_turn_total) - turned) <= 0.0001,
		"E3-C diagnostics record the exact gravity turn, not a sampled difference")
	var moved: float = (bullet.global_position - before_pos).length()
	t.that(absf(moved - GameConfig.BULLET_SPEED * DT) <= 0.01, "E3-B speed stays constant")
	await _resume_manual()


func _test_capture(t: TestAssert) -> void:
	await _pause_manual()
	var cell := Vector2i(4, 4)
	_main.runtime.battlefield.owners[cell.x][cell.y] = 1
	_main.runtime.battlefield.rebuild_owner_counts()
	var center: Vector2 = _main.runtime.battlefield.to_global(
		(Vector2(cell) + Vector2(0.5, 0.5)) * float(_main.runtime.battlefield.cell_size)
	)
	var bullet = _spawn(center, Vector2.RIGHT)
	t.that(bullet != null, "E3-B capture fixture spawns a bullet")
	if bullet != null:
		bullet.step_tick(DT)
		t.eq(_main.runtime.battlefield.owner_at(cell), 0, "E3-B a normal bullet still captures an enemy cell")
		t.that(not bool(bullet.is_active), "E3-B capture consumes the bullet")
	await _resume_manual()


func _test_turret_hit(t: TestAssert) -> void:
	await _pause_manual()
	var turret = _main.runtime.turrets.get(1)
	t.that(turret != null and is_instance_valid(turret), "E3-B enemy turret exists")
	if turret != null:
		var health_before: int = int(turret.health)
		var bullet = _spawn(turret.global_position + Vector2(10.0, 0.0), Vector2.LEFT)
		t.that(bullet != null, "E3-B turret-hit bullet spawns")
		if bullet != null:
			bullet.turret_hit_check_timer = 0.0
			bullet.step_tick(DT)
			t.that(int(turret.health) < health_before, "E3-B a normal bullet still damages an enemy turret")
			t.that(not bool(bullet.is_active), "E3-B turret hit consumes the bullet")
	await _resume_manual()


func _test_expiry(t: TestAssert) -> void:
	paused = false
	t.that(await _wait_ticks(END_TICK + 5), "E3-B match crossed the end tick")
	var field = _main.runtime.gravity_field
	t.that(field != null and bool(field.ended), "E3-B field ends at the configured tick")
	t.that(not bool(field.active), "E3-B field is inactive after the window")
	t.that(_main.runtime.bullet_pool.gravity_field == null, "E3-B the pool stops carrying the field")
	await _pause_manual()
	var start: Vector2 = _main.runtime.battlefield.to_global(field.center + Vector2(-field.outer_radius * 0.5, 0.0))
	var bullet = _spawn(start, Vector2.UP)
	if bullet != null:
		var before: Vector2 = bullet.direction
		bullet.step_tick(DT)
		t.that(bullet.direction.distance_to(before) <= 0.0001, "E3-B ended field leaves the current direction alone")
	await _resume_manual()


func _spawn(position: Vector2, direction: Vector2):
	var bullet = _main.runtime.bullet_pool.spawn_bullet(
		0, position, direction, _main.runtime.battlefield, _main.runtime.combat_turrets
	)
	if bullet != null:
		bullet.set_controlled(true)
	return bullet


func _wait_ticks(target: int, max_frames: int = 4000) -> bool:
	var guard: int = 0
	while _main.match_tick < target and guard < max_frames:
		guard += 1
		await process_frame
	return _main.match_tick >= target


func _dispose_async() -> void:
	if _main != null and is_instance_valid(_main):
		var audio = _main.get("audio_manager")
		if audio != null and is_instance_valid(audio) and audio.has_method("stop_all"):
			audio.stop_all()
		await create_timer(0.1).timeout
		if _main.get_parent() != null:
			_main.get_parent().remove_child(_main)
		_main.free()
		_main = null
