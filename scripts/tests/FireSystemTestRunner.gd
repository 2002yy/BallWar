extends SceneTree

# F2 fire pipeline: shared faction inventory, the Fire Flood prototype, the
# active-bullet ceiling and the formal-mode integration. Unit-level checks run
# against a real Main so the inventory, turrets and pool are the shipped ones.
#
# This is the NEW-mode baseline. Old-mode (locked chamber) behaviour keeps its
# own runners; these checks do not require the old end times or eliminations.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const FireSystemScript = preload("res://scripts/FireSystem.gd")

const GRID: int = 40
const SEED: int = 20002

var _main: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[FireSystemTest] shared inventory, flood, caps, determinism, restore")
	_test_inventory_unit(t)
	_test_flood_unit(t)
	await _test_integration(t)
	await _test_pool_ceiling(t)
	_test_restore_roundtrip(t)
	await _dispose_async(_main)
	_main = null
	for frame in range(3):
		await process_frame
	t.report("FireSystemTest")
	quit(0 if t.failures.is_empty() else 1)


func _dispose_async(node) -> void:
	if node == null or not is_instance_valid(node):
		return
	var audio = node.get("audio_manager")
	if audio != null and is_instance_valid(audio) and audio.has_method("stop_all"):
		audio.stop_all()
	await create_timer(0.12).timeout
	if node.get_parent() != null:
		node.get_parent().remove_child(node)
	node.free()


func _config() -> Dictionary:
	return FormalMatchConfigScript.make(
		"spectate", -1, [2, 2, 2, 2], [0, 1, 2, 3], SEED, GRID,
		"elimination", 15, 0, 2, 5, true,
		MapRules.CLASSIC_PLAINS, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0
	)


func _start() -> bool:
	await _dispose_async(_main)
	_main = null
	_main = MainScene.new()
	_main.name = "FireSystem_Main"
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = SEED
	get_root().add_child(_main)
	await process_frame
	var ok: bool = _main.start_formal_match(_config())
	await process_frame
	return ok


func _test_inventory_unit(t: TestAssert) -> void:
	var fs = FireSystemScript.new()
	var cap: int = GameConfig.get_faction_fire_inventory_cap()
	var accepted: int = fs.add(0, cap + 10)
	t.eq(accepted, cap, "F2 inventory accepts exactly the cap")
	t.eq(int(fs.inventory[0]), cap, "F2 inventory equals the cap")
	t.that(fs.add(0, 5) == 0, "F2 inventory rejects fire above the cap")
	t.that(fs.draw(0), "F2 draw takes a shot")
	t.eq(int(fs.inventory[0]), cap - 1, "F2 draw decreases the shared pool")
	fs.inventory[1] = 1
	t.that(fs.draw(1), "F2 draw works per faction")
	t.eq(int(fs.inventory[0]), cap - 1, "F2 other factions keep their own pool")
	t.that(not fs.draw(3), "F2 draw refuses an empty pool")


func _test_flood_unit(t: TestAssert) -> void:
	var fs = FireSystemScript.new()
	fs.add(0, 1000)
	var check: Dictionary = fs.can_cast_flood(0)
	t.that(bool(check.get("ok", false)), "F2 flood can cast with inventory")
	var planned: int = fs.flood_plan_amount(0)
	t.eq(planned, mini(300, GameConfig.FIRE_FLOOD_MAX_SHOTS), "F2 flood plans 30% capped at 512")
	var cast: Dictionary = fs.cast_flood(0, 0.5, 1)
	t.that(bool(cast.get("ok", false)), "F2 flood cast starts")
	t.eq(int(cast.get("amount", 0)), planned, "F2 flood consumes the planned amount")
	t.eq(int(fs.inventory[0]), 1000 - planned, "F2 flood takes the fire from the inventory")
	t.that(fs.flood_cooldown_left(0) > 0.0, "F2 flood starts a cooldown")
	var recast: Dictionary = fs.cast_flood(0, 0.0, 1)
	t.that(not bool(recast.get("ok", false)), "F2 flood refuses a second cast during cooldown")

	# Angle sequence is a pure function of ordinal + cast snapshot.
	var a0: float = FireSystemScript.flood_angle(0.5, 0, planned, 0)
	var a0b: float = FireSystemScript.flood_angle(0.5, 0, planned, 0)
	t.that(is_equal_approx(a0, a0b), "F2 flood angle is deterministic")
	var a_last: float = FireSystemScript.flood_angle(0.5, planned - 1, planned, 0)
	t.that(absf(a_last - 0.5) <= GameConfig.FIRE_FLOOD_HALF_ANGLE_RAD + 0.04,
		"F2 flood fan stays inside the half angle")
	t.that(absf(a_last - a0) > 0.5, "F2 flood fan spreads across the cast")

	# Cooldown decays and a cancelled cast returns unspent fire.
	fs.tick(1.0, null)
	t.that(fs.flood_cooldown_left(0) < GameConfig.FIRE_FLOOD_COOLDOWN, "F2 flood cooldown decays")
	var before_cancel: int = int(fs.inventory[0])
	var unspent: int = fs.cancel_flood(0)
	t.that(unspent > 0, "F2 cancel returns unspent fire")
	t.eq(int(fs.inventory[0]), before_cancel + unspent, "F2 cancelled cast conserves fire")
	t.that(not bool(fs.flood_active[0]), "F2 cancelled cast is inactive")


func _test_integration(t: TestAssert) -> void:
	var ok: bool = await _start()
	t.that(ok, "F2 formal match starts")
	if not ok:
		return
	var fs = _main.runtime.fire_system
	t.that(fs != null, "F2 formal match owns a fire system")
	if fs == null:
		return
	t.that(_main.runtime.bullet_pool.fire_system == fs, "F2 pool is bound to the fire system")

	# A chamber submission lands in the shared inventory, not in one turret.
	var chamber = _main.runtime.chambers[0]
	chamber.pending_count = 40
	chamber.chamber_state.pending_count = 40
	var accepted: bool = _main._on_chamber_release_requested(0, 40, chamber)
	t.that(accepted, "F2 chamber submission is accepted")
	t.eq(int(fs.inventory[0]), 40, "F2 submission lands in the shared inventory")
	t.that(_main.get_faction_fire_inventory(0) >= 40, "F2 inventory readout sees the pool")
	t.that(not bool(chamber.is_locked), "F2 chamber does not lock for the burst")

	# The turret drains the pool in the following ticks.
	var before: int = int(fs.inventory[0])
	var guard: int = 0
	while int(fs.inventory[0]) >= before and guard < 60:
		guard += 1
		await physics_frame
	t.that(int(fs.inventory[0]) < before, "F2 turret fires from the shared inventory")
	t.that(_main.runtime.bullet_pool.get_active_count() > 0, "F2 shots are live bullets")

	# Flood through the Main entry point: consumes inventory and emits bullets
	# with the flood markers.
	fs.add(0, 300)
	var inventory_before: int = int(fs.inventory[0])
	var result: Dictionary = _main._request_fire_flood(0, int(FactionAIState.Controller.AI))
	t.that(bool(result.get("ok", false)), "F2 flood through Main succeeds")
	t.that(int(fs.inventory[0]) < inventory_before, "F2 flood consumes inventory")
	var active_before: int = int(_main.runtime.bullet_pool.get_active_count())
	for i in range(8):
		fs.tick(0.6, _main)
	t.that(int(_main.runtime.bullet_pool.get_active_count()) > active_before, "F2 flood emits bullets")
	var flooded: int = 0
	var immune: int = 0
	for bullet in _main.runtime.bullet_pool.get_active_bullets():
		if bullet != null and is_instance_valid(bullet) and bool(bullet.is_flood):
			flooded += 1
			if bool(bullet.gravity_immune):
				immune += 1
	t.that(flooded > 0, "F2 flood bullets carry the flood marker")
	t.eq(immune, flooded, "F2 flood bullets are gravity immune")


func _test_pool_ceiling(t: TestAssert) -> void:
	var pool = _main.runtime.bullet_pool
	var limit: int = GameConfig.get_max_active_bullets()
	var backup: Array = pool.active_bullets.duplicate()
	pool.active_bullets.clear()
	for i in range(limit):
		pool.active_bullets.append(null)
	var recycled_before: int = pool.recycled_bullets_total
	var bullet = pool.spawn_bullet(0, Vector2.ZERO, Vector2.RIGHT, _main.runtime.battlefield, {})
	t.that(bullet == null, "F2 pool refuses a shot at the active ceiling")
	t.eq(pool.active_bullets.size(), limit, "F2 pool does not recycle live bullets to make room")
	t.eq(pool.recycled_bullets_total, recycled_before, "F2 ceiling does not recycle anything")
	pool.active_bullets.clear()
	for b in backup:
		pool.active_bullets.append(b)


func _test_restore_roundtrip(t: TestAssert) -> void:
	var fs = FireSystemScript.new()
	fs.add(2, 500)
	fs.cast_flood(2, 1.25, 7)
	fs.flood_timer[2] = 0.4
	fs.tick(0.0, null)
	var exported: Dictionary = fs.export_state()
	var restored = FireSystemScript.new()
	t.that(bool(restored.import_state(exported)), "F2 fire state imports")
	t.eq(int(restored.inventory[2]), int(fs.inventory[2]), "F2 restore keeps the inventory")
	t.eq(bool(restored.flood_active[2]), bool(fs.flood_active[2]), "F2 restore keeps an active flood")
	t.eq(int(restored.flood_shots_left[2]), int(fs.flood_shots_left[2]), "F2 restore keeps unspent shots")
	t.eq(int(restored.flood_ordinal[2]), int(fs.flood_ordinal[2]), "F2 restore keeps the shot ordinal")
	t.that(is_equal_approx(float(restored.flood_base_angle[2]), float(fs.flood_base_angle[2])),
		"F2 restore keeps the fan centre")
	t.that(is_equal_approx(float(restored.flood_cooldown[2]), float(fs.flood_cooldown[2])),
		"F2 restore keeps the cooldown")
	var bad := {"factions": [{"inventory": -5}]}
	var rejected = FireSystemScript.new()
	rejected.import_state(bad)
	t.eq(int(rejected.inventory[0]), 0, "F2 import clamps a negative inventory")
