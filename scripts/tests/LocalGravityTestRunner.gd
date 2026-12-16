extends SceneTree

# D2 active local gravity: per-faction system/state/save validation, shared
# activation entry (cost/cooldown/permissions/one-active), bullet filtering
# (own normal/aggregated only; flood, ally, enemy unaffected), fixed gravity
# order with the global lens, D1 alliance/betrayal interactions, F3 aggregation
# compatibility, save/restore determinism, human targeting UI and positional
# strategic value in a controlled synchronous experiment.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const LocalGravitySystemScript = preload("res://scripts/LocalGravitySystem.gd")
const LocalGravityFieldScript = preload("res://scripts/LocalGravityField.gd")
const GravityFieldScript = preload("res://scripts/GravityField.gd")
const ReserveEconomyScript = preload("res://scripts/ReserveEconomy.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
const SaveGameCodec = preload("res://scripts/SaveGameCodec.gd")

const GRID: int = 40
const SEED: int = 20002
const STEP: float = 1.0 / 60.0

var _main: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[LocalGravityTest] system, entry, bullet filter, order, D1/F3, save, UI, value")
	_test_system_unit(t)
	await _test_activation_controls_and_ai(t)
	await _test_bullet_filtering_and_gravity_order(t)
	await _test_alliance_betrayal_compat(t)
	await _test_aggregation_and_flood_compat(t)
	await _test_save_restore_and_codec(t)
	await _test_expiry_elimination_and_targeting(t)
	await _test_targeting_mutual_exclusion_and_endgame(t)
	await _test_focus_and_positional_value(t)
	await _dispose_async(_main)
	_main = null
	for frame in range(3):
		await process_frame
	t.report("LocalGravityTest")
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


func _config(play_mode: String = "lab", human_faction: int = 0, controllers: Array = [1, 1, 1, 1], aggregation: int = 1) -> Dictionary:
	var config: Dictionary = FormalMatchConfigScript.make(
		play_mode, human_faction, controllers, [0, 1, 2, 3], SEED, GRID,
		"elimination", 15, 0, 2, 5, true,
		MapRules.CLASSIC_PLAINS, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0
	)
	config["fire_aggregation_weight"] = aggregation
	return config


func _start(play_mode: String = "lab", human_faction: int = 0, controllers: Array = [1, 1, 1, 1], aggregation: int = 1) -> bool:
	await _dispose_async(_main)
	_main = null
	_main = MainScene.new()
	_main.name = "LocalGravity_Main"
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = SEED
	get_root().add_child(_main)
	await process_frame
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
	var ok: bool = _main.start_formal_match(_config(play_mode, human_faction, controllers, aggregation))
	await process_frame
	if ok:
		_main.enable_war_review()
	return ok


func _wait_restore() -> void:
	var guard: int = 0
	while guard < 1200:
		guard += 1
		if _main.runtime != null and _main.runtime.battlefield != null \
			and not _main.is_simulation_frozen() and _main.bullet_restore_queue.pending_count() == 0:
			break
		await process_frame


func _grant_reserve(faction: int, amount: int) -> void:
	var economy = _main._active_reserve_economy()
	if economy != null:
		var current: int = int(economy.balance(faction))
		var add: int = mini(ReserveEconomyScript.CAPACITY - current, maxi(0, amount - current))
		if add > 0:
			economy.commit_divert(faction, add)


func _find_owned_cell(faction_id: int) -> Vector2i:
	var bf = _main.runtime.battlefield
	for x in range(bf.grid_size):
		for y in range(bf.grid_size):
			if int(bf.owners[x][y]) == faction_id:
				return Vector2i(x, y)
	return Vector2i(-1, -1)


func _place_bullet_local(bullet, local_pos: Vector2) -> void:
	bullet.global_position = _main.runtime.battlefield.to_global(local_pos)


func _step_manual(bullet, ticks: int = 1, delta: float = STEP) -> void:
	for i in range(ticks):
		if bullet != null and is_instance_valid(bullet) and bullet.is_active:
			bullet.step_tick(delta)


func _war_review_phase_count(kind: String, phase: String) -> int:
	if _main.runtime.war_review == null:
		return 0
	var count: int = 0
	for entry in _main.runtime.war_review.records:
		if str(entry.get("kind", "")) == kind and str(entry.get("payload", {}).get("phase", "")) == phase:
			count += 1
	return count


func _war_review_reason_count(kind: String, phase: String, reason: String) -> int:
	if _main.runtime.war_review == null:
		return 0
	var count: int = 0
	for entry in _main.runtime.war_review.records:
		var payload: Dictionary = entry.get("payload", {})
		if str(entry.get("kind", "")) == kind \
			and str(payload.get("phase", "")) == phase \
			and str(payload.get("reason", "")) == reason:
			count += 1
	return count


func _kill_faction(faction_id: int) -> void:
	for entity_id in _main.runtime.turret_roster.live_ids(faction_id):
		var turret = _main.runtime.turret_roster.entity(entity_id)
		if turret != null and is_instance_valid(turret):
			turret.take_damage(99999)


# --- system / field / reserve unit tests ------------------------------------

func _test_system_unit(t: TestAssert) -> void:
	var economy = ReserveEconomyScript.new(123, ReserveEconomyScript.PricePreset.STANDARD)
	economy.commit_divert(0, 100)
	t.that(economy.spend(0, 60), "D2 reserve spend succeeds with sufficient balance")
	t.eq(economy.balance(0), 40, "D2 reserve spend deducts exact cost")
	t.that(not economy.spend(0, 50), "D2 reserve spend refused when insufficient")
	t.eq(economy.balance(0), 40, "D2 refused spend leaves balance unchanged")
	t.that(not economy.spend(4, 1), "D2 reserve spend rejects invalid faction")

	var sys4 = LocalGravitySystemScript.new(4)
	t.eq(sys4.faction_count, 4, "D2 default local gravity system size 4")
	t.eq(sys4.fields.size(), 4, "D2 field slots match faction count")
	t.eq(sys4.cooldown_until.size(), 4, "D2 cooldown array size")
	var sys6 = LocalGravitySystemScript.new(6)
	var sys8 = LocalGravitySystemScript.new(8)
	t.eq(sys6.faction_count, 6, "D2 system supports 6 factions (M1 prep)")
	t.eq(sys8.faction_count, 8, "D2 system supports 8 factions (M1 prep)")
	t.eq(LocalGravitySystemScript.new(1).faction_count, LocalGravitySystemScript.MIN_FACTIONS, "D2 faction count clamps low")
	t.eq(LocalGravitySystemScript.new(99).faction_count, LocalGravitySystemScript.MAX_FACTIONS, "D2 faction count clamps high")

	var map_size: float = float(GRID) * 13.0
	var cell_size: float = 13.0
	var center := Vector2(330.0, 260.0)
	var field = sys4.create_field(0, center, map_size, cell_size)
	t.that(field != null, "D2 valid field geometry builds")
	if field == null:
		return
	t.that(is_equal_approx(field.outer_radius, clampf(cell_size * GameConfig.LOCAL_GRAVITY_RADIUS_CELLS, 0.0, map_size * GameConfig.LOCAL_GRAVITY_MAX_RADIUS_RATIO)),
		"D2 field radius uses configured cells")
	t.that(sys4.commit_field(field, 100), "D2 commit field succeeds")
	t.eq(int(field.start_tick), 100, "D2 field start tick is cast tick")
	t.eq(int(field.end_tick), 100 + GameConfig.LOCAL_GRAVITY_DURATION_TICKS, "D2 field end tick is start + duration")
	t.eq(int(sys4.cooldown_until[0]), int(field.end_tick) + GameConfig.LOCAL_GRAVITY_COOLDOWN_TICKS, "D2 cooldown end is tied to field end tick")
	t.eq(int(sys4.cooldown_until[0]), 100 + GameConfig.LOCAL_GRAVITY_DURATION_TICKS + GameConfig.LOCAL_GRAVITY_COOLDOWN_TICKS, "D2 cooldown starts after field end")
	t.eq(sys4.cooldown_remaining(0, 100), GameConfig.LOCAL_GRAVITY_DURATION_TICKS + GameConfig.LOCAL_GRAVITY_COOLDOWN_TICKS, "D2 cooldown remaining at cast includes active window")
	t.eq(sys4.cooldown_remaining(0, int(field.end_tick)), GameConfig.LOCAL_GRAVITY_COOLDOWN_TICKS, "D2 cooldown remaining is full at field end")
	t.eq(sys4.cooldown_remaining(0, 100 + GameConfig.LOCAL_GRAVITY_DURATION_TICKS + GameConfig.LOCAL_GRAVITY_COOLDOWN_TICKS), 0, "D2 cooldown elapsed at cooldown end tick")
	t.that(sys4.has_active_field(0), "D2 faction 0 has active field")
	t.that(not sys4.has_active_field(1), "D2 other faction has no field")
	t.that(sys4.field_for_faction(1) == null, "D2 field lookup is faction-scoped")
	var second_field = sys4.create_field(0, center, map_size, cell_size)
	t.that(second_field != null and not sys4.commit_field(second_field, 110), "D2 one active field per faction enforced")
	t.that(sys4.commit_field(sys4.create_field(1, Vector2(150.0, 260.0), map_size, cell_size), 100), "D2 another faction may have its own field")
	t.eq(sys4.tick(100 + GameConfig.LOCAL_GRAVITY_DURATION_TICKS), [], "D2 field still active at inclusive end tick")
	t.eq(sys4.tick(101 + GameConfig.LOCAL_GRAVITY_DURATION_TICKS), [0, 1], "D2 field expires at tick after end tick")
	t.that(not sys4.has_active_field(0) and not sys4.has_active_field(1), "D2 expired fields cleared")
	var cancel_field = sys4.create_field(0, center, map_size, cell_size)
	t.that(cancel_field != null and sys4.commit_field(cancel_field, 800), "D2 cancel_all fixture commits field")
	t.eq(sys4.cancel_all(), [0], "D2 cancel_all reports cancelled factions")
	t.that(not sys4.has_active_field(0), "D2 cancel_all clears fields")

	# Geometry rejection: outside map / too large / invalid parameter.
	t.that(sys4.create_field(0, Vector2(-1.0, 10.0), map_size, cell_size) == null, "D2 field center outside map rejected")
	t.that(sys4.create_field(0, Vector2(map_size + 1.0, 10.0), map_size, cell_size) == null, "D2 field center past map rejected")
	var too_big = LocalGravityFieldScript.new()
	var huge_radius: float = map_size * GameConfig.LOCAL_GRAVITY_MAX_RADIUS_RATIO + 1.0
	t.that(too_big.setup_local(0, Vector2(100, 100), huge_radius, 4.0, 2.0, 0.25, GravityFieldScript.MODEL_ONE_WAY, 0, 300)
		and not too_big.validate_geometry(map_size, cell_size), "D2 oversized radius rejected by geometry validation")

	# Export/validate/import on dynamic counts.
	var sys6b = LocalGravitySystemScript.new(6)
	var f6 = sys6b.create_field(5, Vector2(200.0, 200.0), map_size, cell_size)
	t.that(f6 != null and sys6b.commit_field(f6, 50), "D2 6-faction field commit")
	var exported6: Dictionary = sys6b.export_state()
	t.eq(int(exported6.get("faction_count", 0)), 6, "D2 export carries dynamic faction_count")
	t.that(bool(LocalGravitySystemScript.validate_state(exported6, 6, map_size, cell_size, 60).get("ok", false)),
		"D2 6-faction state validates against map/tick")
	t.that(not bool(LocalGravitySystemScript.validate_state(exported6, 4, map_size, cell_size, 60).get("ok", true)),
		"D2 expected faction count mismatch rejected")
	var sys6r = LocalGravitySystemScript.new(6)
	t.that(sys6r.import_state(exported6, 6, map_size, cell_size, 60), "D2 state imports")
	t.that(sys6r.field_for_faction(5) != null and sys6r.has_active_field(5), "D2 import restores field for faction 5")
	var sys8b = LocalGravitySystemScript.new(8)
	var f8 = sys8b.create_field(7, Vector2(260.0, 260.0), map_size, cell_size)
	t.that(f8 != null and sys8b.commit_field(f8, 10), "D2 8-faction high-id field commit")
	t.that(bool(LocalGravitySystemScript.validate_state(sys8b.export_state(), 8, map_size, cell_size, 10).get("ok", false)),
		"D2 8-faction state validates")

	# Corrupted states rejected.
	var bad_version: Dictionary = exported6.duplicate(true)
	bad_version["version"] = 2
	t.that(not bool(LocalGravitySystemScript.validate_state(bad_version, 6, map_size, cell_size, 60).get("ok", true)),
		"D2 validation rejects wrong version")
	var bad_key: Dictionary = exported6.duplicate(true)
	bad_key["fields"]["0"] = (exported6["fields"]["5"] as Dictionary).duplicate(true)
	t.that(not bool(LocalGravitySystemScript.validate_state(bad_key, 6, map_size, cell_size, 60).get("ok", true)),
		"D2 validation rejects field key mismatch")
	var bad_center: Dictionary = exported6.duplicate(true)
	bad_center["fields"]["5"]["center"] = [-50.0, 10.0]
	t.that(not bool(LocalGravitySystemScript.validate_state(bad_center, 6, map_size, cell_size, 60).get("ok", true)),
		"D2 validation rejects field center outside map")
	var bad_duration: Dictionary = exported6.duplicate(true)
	bad_duration["fields"]["5"]["end_tick"] = int(bad_duration["fields"]["5"]["start_tick"]) + 10
	t.that(not bool(LocalGravitySystemScript.validate_state(bad_duration, 6, map_size, cell_size, 60).get("ok", true)),
		"D2 validation rejects wrong duration")
	var bad_expired: Dictionary = exported6.duplicate(true)
	bad_expired["fields"]["5"]["start_tick"] = 0
	bad_expired["fields"]["5"]["end_tick"] = GameConfig.LOCAL_GRAVITY_DURATION_TICKS
	t.that(not bool(LocalGravitySystemScript.validate_state(bad_expired, 6, map_size, cell_size, 5000).get("ok", true)),
		"D2 validation rejects expired field at save tick")
	var bad_link: Dictionary = exported6.duplicate(true)
	bad_link["cooldown_until"][5] = int(bad_link["fields"]["5"]["end_tick"]) + GameConfig.LOCAL_GRAVITY_COOLDOWN_TICKS + 1
	t.that(not bool(LocalGravitySystemScript.validate_state(bad_link, 6, map_size, cell_size, 60).get("ok", true)),
		"D2 validation rejects active field/cooldown end mismatch")
	var bad_link_short: Dictionary = exported6.duplicate(true)
	bad_link_short["cooldown_until"][5] = int(bad_link_short["fields"]["5"]["start_tick"]) + GameConfig.LOCAL_GRAVITY_COOLDOWN_TICKS
	t.that(not bool(LocalGravitySystemScript.validate_state(bad_link_short, 6, map_size, cell_size, 60).get("ok", true)),
		"D2 validation rejects cooldown not tied to active field end")
	var bad_cd: Dictionary = exported6.duplicate(true)
	bad_cd["cooldown_until"][0] = 60 + GameConfig.LOCAL_GRAVITY_DURATION_TICKS + GameConfig.LOCAL_GRAVITY_COOLDOWN_TICKS + 1
	t.that(not bool(LocalGravitySystemScript.validate_state(bad_cd, 6, map_size, cell_size, 60).get("ok", true)),
		"D2 validation rejects cooldown beyond match window")
	t.that(not bool(sys6b.validate_against_match(60, [true, true, true, true, true, false]).get("ok", true)),
		"D2 match cross-validation rejects field on dead faction")
	t.that(bool(sys6b.validate_against_match(60, [true, true, true, true, true, true]).get("ok", false)),
		"D2 match cross-validation accepts live field")
	t.that(not sys6b.import_state(bad_center, 6, map_size, cell_size, 60), "D2 import rejects corrupt field state")


# --- activation entry, cost, cooldown, permissions and AI -------------------

func _test_activation_controls_and_ai(t: TestAssert) -> void:
	var ok: bool = await _start("lab", 0, [1, 1, 1, 1])
	t.that(ok, "D2 activation fixture starts")
	if not ok:
		return
	t.that(_main.runtime.local_gravity != null, "D2 formal match owns local gravity system")
	t.that(_main.runtime.bullet_pool.local_gravity == _main.runtime.local_gravity, "D2 bullet pool bound to local gravity")
	t.that(_main.runtime.battlefield.get_node_or_null("LocalGravityRenderer") != null, "D2 local gravity renderer attached")
	var field = _main.runtime.battlefield
	var state = _main.runtime.local_gravity
	var map_size: float = float(field.grid_size * field.cell_size)
	var center := Vector2(map_size * 0.62, map_size * 0.5)
	_grant_reserve(0, 200)
	_grant_reserve(1, 200)
	t.eq(_main.get_local_gravity_activation_block(0), "", "D2 activation block empty with reserve and cooldown ready")
	# Permission: lab all-human faction 0 rejects AI actor.
	var wrong_actor: Dictionary = _main.activate_local_gravity(0, center, int(FactionAIState.Controller.AI))
	t.eq(str(wrong_actor.get("reason", "")), "actor", "D2 AI actor cannot drive human faction")
	t.that(state.field_for_faction(0) == null, "D2 refused actor creates no field")
	# Position rejection does not charge reserve.
	var before_bad_pos: int = int(_main._active_reserve_economy().balance(0))
	var bad_pos: Dictionary = _main.activate_local_gravity(0, Vector2(-50.0, -50.0), int(FactionAIState.Controller.HUMAN))
	t.eq(str(bad_pos.get("reason", "")), "position", "D2 outside-map activation rejected by position")
	t.eq(int(_main._active_reserve_economy().balance(0)), before_bad_pos, "D2 invalid position charges no reserve")
	t.that(state.field_for_faction(0) == null, "D2 invalid position creates no field")
	# Valid activation, cost, cooldown, one-active, no fire/no damage/no bullets.
	var active_before: int = int(_main.runtime.bullet_pool.get_active_count())
	var inventory_before: int = int(_main.runtime.fire_system.inventory[0])
	var turret = _main.runtime.turrets.get(0)
	var hp_before: int = int(turret.health)
	var start_tick: int = int(_main.match_tick)
	var res: Dictionary = _main.activate_local_gravity(0, center, int(FactionAIState.Controller.HUMAN))
	t.that(bool(res.get("ok", false)), "D2 human activation succeeds through shared entry")
	t.eq(int(res.get("cost", -1)), GameConfig.LOCAL_GRAVITY_RESERVE_COST, "D2 activation reports reserve cost")
	t.eq(int(_main._active_reserve_economy().balance(0)), 200 - GameConfig.LOCAL_GRAVITY_RESERVE_COST, "D2 activation deducts reserve cost")
	t.eq(int(res.get("start_tick", -1)), start_tick, "D2 activation start tick is current match tick")
	t.eq(int(res.get("end_tick", -1)), start_tick + GameConfig.LOCAL_GRAVITY_DURATION_TICKS, "D2 activation end tick uses duration")
	t.eq(int(res.get("cooldown_until", -1)), start_tick + GameConfig.LOCAL_GRAVITY_DURATION_TICKS + GameConfig.LOCAL_GRAVITY_COOLDOWN_TICKS, "D2 activation sets cooldown after field end")
	t.that(state.has_active_field(0), "D2 activation commits field")
	t.eq(int(_main.runtime.bullet_pool.get_active_count()), active_before, "D2 activation creates no bullets")
	t.eq(int(_main.runtime.fire_system.inventory[0]), inventory_before, "D2 activation creates no fire")
	t.eq(int(turret.health), hp_before, "D2 activation deals no damage")
	t.gt(_war_review_phase_count("local_gravity", "activate"), 0, "D2 activation recorded in war review")
	t.eq(_main.get_local_gravity_activation_block(0), "active", "D2 active faction blocked from recast")
	var before_second: int = int(_main._active_reserve_economy().balance(0))
	var second: Dictionary = _main.activate_local_gravity(0, center, int(FactionAIState.Controller.HUMAN))
	t.eq(str(second.get("reason", "")), "active", "D2 second field rejected while active")
	t.eq(int(_main._active_reserve_economy().balance(0)), before_second, "D2 rejected second field charges nothing")
	# Per-faction limit, not a global single field.
	var other: Dictionary = _main.activate_local_gravity(1, Vector2(map_size * 0.4, map_size * 0.5), int(FactionAIState.Controller.HUMAN))
	t.that(bool(other.get("ok", false)), "D2 another faction can hold its own simultaneous field")
	# Expiry at tick after end tick, then cooldown governs recast.
	var end_tick: int = int(res.get("end_tick", 0))
	_main.match_tick = end_tick + 1
	_main._tick_local_gravity()
	t.that(not state.has_active_field(0), "D2 field expires after end tick")
	t.gt(_war_review_phase_count("local_gravity", "expire"), 0, "D2 expiry recorded in war review")
	t.eq(_main.get_local_gravity_activation_block(0), "cooldown", "D2 cooldown blocks recast after expiry")
	var cooling: Dictionary = _main.activate_local_gravity(0, center, int(FactionAIState.Controller.HUMAN))
	t.eq(str(cooling.get("reason", "")), "cooldown", "D2 recast during cooldown rejected")
	_main.match_tick = int(res.get("cooldown_until", 0))
	var again: Dictionary = _main.activate_local_gravity(0, center, int(FactionAIState.Controller.HUMAN))
	t.that(bool(again.get("ok", false)), "D2 recast allowed at cooldown end tick")

	# Insufficient reserve path.
	ok = await _start("lab", 0, [1, 1, 1, 1])
	if not ok:
		return
	field = _main.runtime.battlefield
	state = _main.runtime.local_gravity
	map_size = float(field.grid_size * field.cell_size)
	center = Vector2(map_size * 0.6, map_size * 0.5)
	_grant_reserve(0, 10)
	t.eq(_main.get_local_gravity_activation_block(0), "reserve", "D2 low reserve reports reserve block")
	var low: Dictionary = _main.activate_local_gravity(0, center, int(FactionAIState.Controller.HUMAN))
	t.eq(str(low.get("reason", "")), "reserve", "D2 low reserve activation refused")
	t.eq(int(_main._active_reserve_economy().balance(0)), 10, "D2 refused low-reserve activation charges nothing")
	# Dead faction path.
	_kill_faction(2)
	t.eq(_main.get_local_gravity_activation_block(2), "dead", "D2 dead faction reports dead block")

	# Command mode: human cannot drive AI faction; AI uses same shared entry.
	ok = await _start("command", 0, [1, 2, 2, 2])
	t.that(ok, "D2 command fixture starts")
	if not ok:
		return
	field = _main.runtime.battlefield
	state = _main.runtime.local_gravity
	map_size = float(field.grid_size * field.cell_size)
	center = Vector2(map_size * 0.5, map_size * 0.5)
	_grant_reserve(1, 200)
	var human_on_ai: Dictionary = _main.activate_local_gravity(1, center, int(FactionAIState.Controller.HUMAN))
	t.eq(str(human_on_ai.get("reason", "")), "actor", "D2 human actor cannot cast for AI-controlled faction")
	var ai_direct: Dictionary = _main.activate_local_gravity(1, center, int(FactionAIState.Controller.AI))
	t.that(bool(ai_direct.get("ok", false)), "D2 AI actor may use the same activation entry")
	# Fresh fixture for AI heuristic: value is affected own LOGICAL fire in the
	# candidate area, not total shell count.
	ok = await _start("command", 0, [1, 2, 2, 2])
	if not ok:
		return
	field = _main.runtime.battlefield
	state = _main.runtime.local_gravity
	map_size = float(field.grid_size * field.cell_size)
	_grant_reserve(1, 200)
	_main._clear_bullets()
	_main.match_tick = 600
	_main._maybe_ai_local_gravity(1, _main.battle_snapshot())
	t.that(not state.has_active_field(1), "D2 AI waits with no own shells in flight")
	var pool = _main.runtime.bullet_pool
	var radius: float = float(field.cell_size) * GameConfig.LOCAL_GRAVITY_RADIUS_CELLS
	# Five dispersed weight-1 shells: total shell count is 5 but every candidate
	# lens covers only 1 logical fire point, so the AI must not cast.
	var dispersed: Array = [
		Vector2(40.0, 40.0), Vector2(map_size - 40.0, 40.0),
		Vector2(40.0, map_size - 40.0), Vector2(map_size - 40.0, map_size - 40.0),
		Vector2(map_size * 0.5, map_size * 0.5),
	]
	var dispersed_bullets: Array = []
	for pos in dispersed:
		var b = pool.spawn_bullet(1, field.to_global(pos), Vector2.RIGHT, field, {}, 1)
		if b != null:
			b.spawn_frame = -1
			dispersed_bullets.append({"bullet": b, "pos": pos})
	t.eq(_main._local_gravity_affected_fire(1, dispersed[0], radius), 1, "D2 affected fire counts only shells inside candidate area")
	_main._maybe_ai_local_gravity(1, _main.battle_snapshot())
	t.that(not state.has_active_field(1), "D2 AI ignores dispersed shell count below logical-fire value")
	for entry in dispersed_bullets:
		if entry["bullet"] != null and is_instance_valid(entry["bullet"]):
			entry["bullet"].is_active = false
	_main._clear_bullets()
	# Flood/immune shells carry weight 4 but cannot be affected by local gravity.
	for kind in ["flood", "immune"]:
		var ignored = pool.spawn_bullet(1, field.to_global(Vector2(map_size * 0.5, map_size * 0.5)), Vector2.RIGHT, field, {}, 4)
		if ignored != null:
			ignored.spawn_frame = -1
			if kind == "flood":
				ignored.is_flood = true
			ignored.gravity_immune = true
	t.eq(_main._local_gravity_affected_fire(1, Vector2(map_size * 0.5, map_size * 0.5), radius), 0, "D2 flood/immune shells add no affected logical fire")
	_main._maybe_ai_local_gravity(1, _main.battle_snapshot())
	t.that(not state.has_active_field(1), "D2 AI ignores unaffected flood/immune shells")
	_main._clear_bullets()
	# One weight-4 shell carries 4 logical fire (shell count 1): value qualifies.
	var heavy_pos := Vector2(140.0, 140.0)
	var heavy = pool.spawn_bullet(1, field.to_global(heavy_pos), Vector2.RIGHT, field, {}, 4)
	if heavy != null:
		heavy.spawn_frame = -1
	t.eq(_main._local_gravity_affected_fire(1, heavy_pos, radius), 4, "D2 single weight-4 shell is 4 logical fire")
	_main._maybe_ai_local_gravity(1, _main.battle_snapshot())
	t.that(state.has_active_field(1), "D2 AI activates when candidate area covers enough logical fire")
	var ai_field = state.field_for_faction(1)
	t.that(ai_field != null and ai_field.center.distance_to(heavy_pos) <= radius, "D2 AI places lens on candidate covering logical fire")
	if ai_field != null:
		t.eq(_main._local_gravity_affected_fire(1, ai_field.center, radius), 4, "D2 AI chosen lens actually covers the 4 logical fire")
		t.eq(int(state.cooldown_until[1]), int(ai_field.end_tick) + GameConfig.LOCAL_GRAVITY_COOLDOWN_TICKS, "D2 AI cast cooldown is tied to field end")
	t.eq(int(_main._active_reserve_economy().balance(1)), 200 - GameConfig.LOCAL_GRAVITY_RESERVE_COST, "D2 AI cast spends the same reserve cost")
	t.eq(int(state.cooldown_until[1]), 600 + GameConfig.LOCAL_GRAVITY_DURATION_TICKS + GameConfig.LOCAL_GRAVITY_COOLDOWN_TICKS, "D2 AI cast sets the same cooldown window")
	t.that(ai_field != null and _main.get_local_gravity_activation_block(1) == "active", "D2 AI field owned by AI faction")
	_main.match_tick = 600 + GameConfig.LOCAL_GRAVITY_DURATION_TICKS + 1
	_main._tick_local_gravity()
	_main._maybe_ai_local_gravity(1, _main.battle_snapshot())
	t.that(not state.has_active_field(1), "D2 AI respects cooldown after field expiry")
	_main.match_tick = int(state.cooldown_until[1])
	_main._maybe_ai_local_gravity(1, _main.battle_snapshot())
	t.that(state.has_active_field(1), "D2 AI recasts when cooldown ends and logical fire is still in area")


# --- bullet filtering, fixed gravity order and no side effects --------------

func _test_bullet_filtering_and_gravity_order(t: TestAssert) -> void:
	var ok: bool = await _start("lab", 0, [1, 1, 1, 1])
	t.that(ok, "D2 bullet fixture starts")
	if not ok:
		return
	var field = _main.runtime.battlefield
	var pool = _main.runtime.bullet_pool
	var state = _main.runtime.local_gravity
	var map_size: float = float(field.grid_size * field.cell_size)
	var center := Vector2(map_size * 0.5, map_size * 0.5)
	_grant_reserve(0, 200)
	_grant_reserve(1, 200)
	_main._clear_bullets()
	# All map cells blue so the controlled test shells do not spend fire on capture.
	for x in range(field.grid_size):
		for y in range(field.grid_size):
			field.owners[x][y] = 0
	field.rebuild_owner_counts()
	var res: Dictionary = _main.activate_local_gravity(0, center, int(FactionAIState.Controller.HUMAN))
	t.that(bool(res.get("ok", false)), "D2 blue local field active for bullet tests")
	var local_center: Vector2 = res.get("center", center)
	var radius: float = float(res.get("radius", 0.0))
	var test_pos: Vector2 = local_center + Vector2(-radius * 0.6, 8.0)
	# Own normal bullet (weight 1) turns toward center; speed/damage/capture rules intact.
	var b_own = pool.spawn_bullet(0, field.to_global(test_pos), Vector2.UP, field, {}, 1)
	b_own.spawn_frame = -1
	var dir_before: Vector2 = b_own.direction
	var speed_before: float = b_own.speed
	var serial: int = b_own.spawn_serial
	_step_manual(b_own, 1)
	t.that(absf(dir_before.angle_to(b_own.direction)) > 0.01, "D2 own normal bullet direction bends in field")
	t.that(is_equal_approx(b_own.direction.length(), 1.0), "D2 local field keeps unit direction")
	t.that(is_equal_approx(b_own.speed, speed_before) and is_equal_approx(b_own.speed, GameConfig.BULLET_SPEED),
		"D2 local field does not change base bullet speed")
	t.eq(int(b_own.remaining_fire), 1, "D2 own normal bullet fire unchanged")
	# Own aggregated shells (weight 4 and tail weight 3) also bend; fire unchanged.
	var b_agg = pool.spawn_bullet(0, field.to_global(test_pos), Vector2.UP, field, {}, 4)
	b_agg.spawn_frame = -1
	var agg_before: Vector2 = b_agg.direction
	_step_manual(b_agg, 1)
	t.that(absf(agg_before.angle_to(b_agg.direction)) > 0.01, "D2 own aggregated shell bends in field")
	t.eq(int(b_agg.remaining_fire), 4, "D2 aggregated shell remaining fire unchanged by field")
	t.eq(int(b_agg.fire_weight), 4, "D2 aggregated shell fire weight unchanged by field")
	var b_tail = pool.spawn_bullet(0, field.to_global(test_pos), Vector2.UP, field, {}, 3)
	b_tail.spawn_frame = -1
	var tail_before: Vector2 = b_tail.direction
	_step_manual(b_tail, 1)
	t.that(absf(tail_before.angle_to(b_tail.direction)) > 0.01, "D2 own 3-point tail shell bends in field")
	t.eq(int(b_tail.remaining_fire), 3, "D2 tail shell remaining fire unchanged")
	# Flood shell (is_flood + gravity_immune) ignores local field.
	var b_flood = pool.spawn_bullet(0, field.to_global(test_pos), Vector2.UP, field, {}, 4)
	b_flood.spawn_frame = -1
	b_flood.is_flood = true
	b_flood.gravity_immune = true
	var flood_before: Vector2 = b_flood.direction
	_step_manual(b_flood, 1)
	t.eq(b_flood.direction, flood_before, "D2 flood shell ignores active local gravity")
	t.eq(int(b_flood.remaining_fire), 4, "D2 flood shell fire unchanged by local gravity")
	# gravity_immune ordinary shell also ignored (defensive).
	var b_immune = pool.spawn_bullet(0, field.to_global(test_pos), Vector2.UP, field, {}, 1)
	b_immune.spawn_frame = -1
	b_immune.gravity_immune = true
	var immune_before: Vector2 = b_immune.direction
	_step_manual(b_immune, 1)
	t.eq(b_immune.direction, immune_before, "D2 gravity_immune shell ignores local gravity")
	# Enemy/third-party and allied shells ignore blue field.
	var b_enemy = pool.spawn_bullet(1, field.to_global(test_pos), Vector2.UP, field, {}, 1)
	b_enemy.spawn_frame = -1
	var enemy_before: Vector2 = b_enemy.direction
	_step_manual(b_enemy, 1)
	t.eq(b_enemy.direction, enemy_before, "D2 enemy shell ignores blue local field")
	var b_third = pool.spawn_bullet(2, field.to_global(test_pos), Vector2.UP, field, {}, 1)
	b_third.spawn_frame = -1
	var third_before: Vector2 = b_third.direction
	_step_manual(b_third, 1)
	t.eq(b_third.direction, third_before, "D2 third-party shell ignores blue local field")

	# Fixed gravity order: global lens first, then owner local field.
	var global_field = GravityFieldScript.new()
	var global_ok: bool = global_field.setup(Vector2(map_size * 0.5, map_size * 0.5), map_size * 0.45, 13.0, 1.0, 0.25, GravityFieldScript.MODEL_ONE_WAY)
	t.that(global_ok, "D2 global lens fixture setup")
	global_field.active = true
	_main.runtime.bullet_pool.set_gravity_field(global_field)
	var b_both = pool.spawn_bullet(0, field.to_global(test_pos), Vector2.UP, field, {}, 1)
	b_both.spawn_frame = -1
	var spawn_serial: int = int(b_both.spawn_serial)
	var after_global: Vector2 = global_field.turn_direction(Vector2.UP, test_pos, STEP, spawn_serial)
	var expected_both: Vector2 = state.field_for_faction(0).turn_direction(after_global, test_pos, STEP, spawn_serial)
	_step_manual(b_both, 1)
	t.that(b_both.direction.distance_to(expected_both) < 0.0001, "D2 fixed order applies global lens then local field")
	t.that(b_both.direction.distance_to(after_global) > 0.01, "D2 local field still applies after global lens")
	# Flood still turns under global lens while local field stays independent.
	var b_flood_both = pool.spawn_bullet(0, field.to_global(test_pos), Vector2.UP, field, {}, 1)
	b_flood_both.spawn_frame = -1
	b_flood_both.is_flood = true
	b_flood_both.gravity_immune = true
	var serial_f: int = int(b_flood_both.spawn_serial)
	var expected_flood: Vector2 = global_field.turn_direction(Vector2.UP, test_pos, STEP, serial_f)
	_step_manual(b_flood_both, 1)
	t.that(b_flood_both.direction.distance_to(expected_flood) < 0.0001, "D2 flood shell still follows global lens only")
	_main.runtime.bullet_pool.set_gravity_field(null)
	_main.runtime.gravity_field = null


# --- D1 alliance/betrayal interactions --------------------------------------

func _test_alliance_betrayal_compat(t: TestAssert) -> void:
	var ok: bool = await _start("lab", 0, [1, 1, 1, 1])
	t.that(ok, "D2 alliance fixture starts")
	if not ok:
		return
	var field = _main.runtime.battlefield
	var pool = _main.runtime.bullet_pool
	var state = _main.runtime.local_gravity
	var map_size: float = float(field.grid_size * field.cell_size)
	_grant_reserve(0, 200)
	_grant_reserve(1, 200)
	_main._clear_bullets()
	_main.propose_alliance(0, 1, int(FactionAIState.Controller.HUMAN))
	_main.respond_alliance(0, 1, true, int(FactionAIState.Controller.HUMAN))
	t.that(_main.runtime.diplomacy.are_allies(0, 1), "D2 fixture alliance active")
	t.that(bool(_main.activate_local_gravity(0, Vector2(map_size * 0.72, map_size * 0.5), int(FactionAIState.Controller.HUMAN)).get("ok", false)),
		"D2 blue field active in alliance")
	t.that(bool(_main.activate_local_gravity(1, Vector2(map_size * 0.28, map_size * 0.5), int(FactionAIState.Controller.HUMAN)).get("ok", false)),
		"D2 red field active in alliance")
	var blue_center: Vector2 = state.field_for_faction(0).center
	var red_center: Vector2 = state.field_for_faction(1).center
	# Distinct field centers keep each test point inside only the intended field.
	var blue_test_pos: Vector2 = blue_center + Vector2(-30.0, 8.0)
	var red_test_pos: Vector2 = red_center + Vector2(30.0, 8.0)
	# Blue shell bends in blue field; red shell ignores blue field.
	var blue_bullet = pool.spawn_bullet(0, field.to_global(blue_test_pos), Vector2.UP, field, {}, 1)
	blue_bullet.spawn_frame = -1
	var blue_before: Vector2 = blue_bullet.direction
	_step_manual(blue_bullet, 1)
	t.that(absf(blue_before.angle_to(blue_bullet.direction)) > 0.01, "D2 blue shell bends in own field while allied")
	var red_in_blue = pool.spawn_bullet(1, field.to_global(blue_test_pos), Vector2.UP, field, {}, 1)
	red_in_blue.spawn_frame = -1
	var red_before: Vector2 = red_in_blue.direction
	_step_manual(red_in_blue, 1)
	t.eq(red_in_blue.direction, red_before, "D2 allied red shell ignores blue local field")
	var blue_in_red = pool.spawn_bullet(0, field.to_global(red_test_pos), Vector2.UP, field, {}, 1)
	blue_in_red.spawn_frame = -1
	var blue_in_red_before: Vector2 = blue_in_red.direction
	_step_manual(blue_in_red, 1)
	t.eq(blue_in_red.direction, blue_in_red_before, "D2 blue shell ignores allied red local field")
	# Betrayal: fields keep owner-only filtering and D1 relation turns hostile.
	var betray: Dictionary = _main.betray_alliance(0, int(FactionAIState.Controller.HUMAN))
	t.that(bool(betray.get("ok", false)) and not _main.runtime.diplomacy.are_allies(0, 1), "D2 betrayal ends alliance")
	var red_after = pool.spawn_bullet(1, field.to_global(blue_test_pos), Vector2.UP, field, {}, 1)
	red_after.spawn_frame = -1
	var red_after_before: Vector2 = red_after.direction
	_step_manual(red_after, 1)
	t.eq(red_after.direction, red_after_before, "D2 post-betrayal red shell still ignores blue field")
	var blue_after = pool.spawn_bullet(0, field.to_global(blue_center + Vector2(-30.0, 0.0)), Vector2.UP, field, {}, 1)
	blue_after.spawn_frame = -1
	var blue_after_before: Vector2 = blue_after.direction
	_step_manual(blue_after, 1)
	t.that(absf(blue_after_before.angle_to(blue_after.direction)) > 0.01, "D2 blue field still affects own shells after betrayal")
	# Former ally territory is hostile again for blue shells (D1 rule intact).
	var red_cell: Vector2i = _find_owned_cell(1)
	var b_land = pool.spawn_bullet(0, Vector2.ZERO, Vector2.RIGHT, field, {}, 1)
	b_land.spawn_frame = -1
	b_land.global_position = field.to_global((Vector2(red_cell) + Vector2(0.5, 0.5)) * float(field.cell_size))
	_step_manual(b_land, 1)
	t.eq(int(field.owners[red_cell.x][red_cell.y]), 0, "D2 post-betrayal shell captures former ally cell")


# --- F3 aggregation/flood compatibility and conservation --------------------

func _test_aggregation_and_flood_compat(t: TestAssert) -> void:
	var ok: bool = await _start("lab", 0, [1, 1, 1, 1], 4)
	t.that(ok, "D2 F3 aggregation fixture starts")
	if not ok:
		return
	var field = _main.runtime.battlefield
	var pool = _main.runtime.bullet_pool
	var state = _main.runtime.local_gravity
	var map_size: float = float(field.grid_size * field.cell_size)
	_grant_reserve(0, 200)
	_main._clear_bullets()
	# All map cells blue so controlled shells keep their remaining fire.
	for x in range(field.grid_size):
		for y in range(field.grid_size):
			field.owners[x][y] = 0
	field.rebuild_owner_counts()
	t.eq(_main.get_fire_aggregation_weight(), 4, "D2 fixture uses W=4 aggregation")
	var inv_before: Array = _main.runtime.fire_system.inventory.duplicate()
	var reg_emitted_before: int = int(_main.runtime.fire_system.regular_emitted_total[0])
	var res: Dictionary = _main.activate_local_gravity(0, Vector2(map_size * 0.5, map_size * 0.5), int(FactionAIState.Controller.HUMAN))
	t.that(bool(res.get("ok", false)), "D2 field active under W=4")
	t.eq(_main.runtime.fire_system.inventory, inv_before, "D2 W=4 activation leaves fire inventory unchanged")
	t.eq(int(_main.runtime.fire_system.regular_emitted_total[0]), reg_emitted_before, "D2 F3 activation emits no fire")
	var center: Vector2 = res.get("center", Vector2.ZERO)
	var pos: Vector2 = center + Vector2(-float(res.get("radius", 60.0)) * 0.6, 8.0)
	for weight in [1, 2, 3, 4]:
		var b = pool.spawn_bullet(0, field.to_global(pos), Vector2.UP, field, {}, weight)
		b.spawn_frame = -1
		var before: Vector2 = b.direction
		_step_manual(b, 1)
		t.that(absf(before.angle_to(b.direction)) > 0.01, "D2 W=4 own shell weight %d bends in local field" % weight)
		t.eq(int(b.remaining_fire), weight, "D2 W=4 own shell weight %d keeps remaining fire" % weight)
	# F3 flood via real FireSystem entry: every flood shell is gravity_immune and
	# ignores local gravity while global lens is absent.
	_main.runtime.fire_system.add(0, 400)
	var flood_req: Dictionary = _main._request_fire_flood(0, int(FactionAIState.Controller.HUMAN))
	t.that(bool(flood_req.get("ok", false)), "D2 fixture starts flood cast")
	for i in range(45):
		await physics_frame
	var flood_checked: int = 0
	var flood_bent: int = 0
	for bullet in pool.active_bullets:
		if bullet == null or not is_instance_valid(bullet) or not bullet.is_active:
			continue
		if not bool(bullet.is_flood):
			continue
		flood_checked += 1
		t.that(bool(bullet.gravity_immune), "D2 F3 flood shell carries gravity_immune")
		# Re-place a copy-like check: stepping an active flood shell inside the
		# field must leave its direction unchanged by local gravity.
		var saved_pos: Vector2 = bullet.global_position
		var saved_dir: Vector2 = bullet.direction
		var test_pos: Vector2 = center + Vector2(-float(res.get("radius", 60.0)) * 0.5, 12.0)
		bullet.global_position = field.to_global(test_pos)
		# Only direction before movement matters; compare against transition from
		# a synthetic flood shell at the same location instead of mutating state.
		bullet.global_position = saved_pos
		bullet.direction = saved_dir
		var synth = pool.spawn_bullet(0, field.to_global(test_pos), Vector2.UP, field, {}, 4)
		synth.spawn_frame = -1
		synth.is_flood = true
		synth.gravity_immune = true
		var synth_before: Vector2 = synth.direction
		_step_manual(synth, 1)
		if synth.direction != synth_before:
			flood_bent += 1
		break
	t.gt(flood_checked, 0, "D2 F3 flood produced flood shells")
	t.eq(flood_bent, 0, "D2 F3 flood shells do not bend in local field")
	t.eq(_main.runtime.fire_system.conservation_gap(0), 0, "D2 F3 logical fire conservation intact")
	t.eq(_main.runtime.fire_system.emission_gap(0), 0, "D2 F3 emission conservation intact")
	_main.runtime.fire_system.cancel_flood(0)


# --- save/restore and codec validation --------------------------------------

func _test_save_restore_and_codec(t: TestAssert) -> void:
	var ok: bool = await _start("lab", 0, [1, 1, 1, 1])
	t.that(ok, "D2 save fixture starts")
	if not ok:
		return
	var field = _main.runtime.battlefield
	var pool = _main.runtime.bullet_pool
	var map_size: float = float(field.grid_size * field.cell_size)
	_grant_reserve(0, 200)
	_main._clear_bullets()
	var center := Vector2(map_size * 0.58, map_size * 0.44)
	var res: Dictionary = _main.activate_local_gravity(0, center, int(FactionAIState.Controller.HUMAN))
	t.that(bool(res.get("ok", false)), "D2 save fixture activates field")
	var active_bullet = pool.spawn_bullet(0, field.to_global(center + Vector2(-30.0, 8.0)), Vector2.UP, field, {}, 4)
	active_bullet.spawn_frame = -1
	var save_result: Dictionary = _main._save_game_progress()
	t.that(bool(save_result.get("ok", false)), "D2 save succeeds")
	var save_path: String = _main._get_save_path(5)
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(save_path)
	var payload: Dictionary = (read_result.get("data", {}) as Dictionary).duplicate(true)
	t.that(payload.has("local_gravity"), "D2 save carries local_gravity block")
	var block: Dictionary = payload.get("local_gravity", {})
	t.eq(int(block.get("faction_count", 0)), 4, "D2 save records faction_count 4")
	t.that(bool(LocalGravitySystemScript.validate_state(block, 4, map_size, 13.0, int(payload.get("match_tick", -1))).get("ok", false)),
		"D2 saved block validates")
	t.that(not SaveGameCodec.validate_save_data(payload).has("_invalid_reason"), "D2 save payload validates")
	# Codec rejects corrupted local gravity blocks.
	var bad_version: Dictionary = payload.duplicate(true)
	bad_version.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	bad_version["local_gravity"]["version"] = 9
	t.that(SaveGameCodec.validate_save_data(bad_version).has("_invalid_reason"), "D2 codec rejects wrong version")
	var bad_center: Dictionary = payload.duplicate(true)
	bad_center.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	bad_center["local_gravity"]["fields"]["0"]["center"] = [-10.0, 20.0]
	t.that(SaveGameCodec.validate_save_data(bad_center).has("_invalid_reason"), "D2 codec rejects center outside map")
	var bad_radius: Dictionary = payload.duplicate(true)
	bad_radius.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	bad_radius["local_gravity"]["fields"]["0"]["outer_radius"] = map_size
	t.that(SaveGameCodec.validate_save_data(bad_radius).has("_invalid_reason"), "D2 codec rejects radius above map cap")
	var bad_duration: Dictionary = payload.duplicate(true)
	bad_duration.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	bad_duration["local_gravity"]["fields"]["0"]["end_tick"] = int(bad_duration["local_gravity"]["fields"]["0"]["start_tick"]) + 1
	t.that(SaveGameCodec.validate_save_data(bad_duration).has("_invalid_reason"), "D2 codec rejects duration mismatch")
	var bad_cd: Dictionary = payload.duplicate(true)
	bad_cd.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	bad_cd["local_gravity"]["cooldown_until"][1] = int(payload.get("match_tick", 0)) + GameConfig.LOCAL_GRAVITY_DURATION_TICKS + GameConfig.LOCAL_GRAVITY_COOLDOWN_TICKS + 1
	t.that(SaveGameCodec.validate_save_data(bad_cd).has("_invalid_reason"), "D2 codec rejects cooldown beyond window")
	var bad_field_link: Dictionary = payload.duplicate(true)
	bad_field_link.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	bad_field_link["local_gravity"]["cooldown_until"][0] = int(bad_field_link["local_gravity"]["cooldown_until"][0]) - 10
	t.that(SaveGameCodec.validate_save_data(bad_field_link).has("_invalid_reason"), "D2 codec rejects active field/cooldown end mismatch")
	var bad_count: Dictionary = payload.duplicate(true)
	bad_count.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	bad_count["local_gravity"] = LocalGravitySystemScript.new(6).export_state()
	t.that(SaveGameCodec.validate_save_data(bad_count).has("_invalid_reason"), "D2 codec rejects faction count mismatch with match")
	var no_formal: Dictionary = payload.duplicate(true)
	no_formal.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	no_formal.erase("formal_state")
	t.that(SaveGameCodec.validate_save_data(no_formal).has("_invalid_reason"), "D2 codec rejects local gravity without formal match")

	# Restore preserves geometry, lifetimes, cooldown and bullet binding.
	_main._continue_saved_game()
	await _wait_restore()
	var restored_state = _main.runtime.local_gravity
	t.that(restored_state != null, "D2 restore recreates local gravity system")
	if restored_state != null:
		var restored_field = restored_state.field_for_faction(0)
		t.that(restored_field != null, "D2 restore keeps active field")
		if restored_field != null:
			t.eq(restored_field.center, center, "D2 restore keeps field center")
			t.that(is_equal_approx(restored_field.outer_radius, float(res.get("radius", 0.0))), "D2 restore keeps field radius")
			t.eq(int(restored_field.start_tick), int(res.get("start_tick", -1)), "D2 restore keeps start tick")
			t.eq(int(restored_field.end_tick), int(res.get("end_tick", -1)), "D2 restore keeps end tick")
		t.eq(int(restored_state.cooldown_until[0]), int(res.get("cooldown_until", -1)), "D2 restore keeps cooldown")
		t.that(_main.runtime.bullet_pool.local_gravity == restored_state, "D2 restore rebinds bullet pool")
		t.that(_main.runtime.battlefield.get_node_or_null("LocalGravityRenderer") != null, "D2 restore recreates renderer")
		for bullet in _main.runtime.bullet_pool.active_bullets:
			if bullet != null and is_instance_valid(bullet) and bullet.is_active:
				t.that(bullet.local_gravity == restored_state, "D2 restored bullets bind restored local gravity")
				break
		var new_field = _main.runtime.battlefield
		var after_bullet = _main.runtime.bullet_pool.spawn_bullet(0, new_field.to_global(center + Vector2(-30.0, 8.0)), Vector2.UP, new_field, {}, 1)
		after_bullet.spawn_frame = -1
		var after_before: Vector2 = after_bullet.direction
		_step_manual(after_bullet, 1)
		t.that(absf(after_before.angle_to(after_bullet.direction)) > 0.01, "D2 restored field bends shells after restore")

	# Legacy formal save without local_gravity block restores empty state.
	var legacy: Dictionary = payload.duplicate(true)
	legacy.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	legacy.erase("local_gravity")
	t.that(not SaveGameCodec.validate_save_data(legacy).has("_invalid_reason"), "D2 legacy formal save without block validates")
	SaveFlowController._write_json_atomically(save_path, legacy)
	_main._continue_saved_game()
	await _wait_restore()
	t.that(_main.runtime.local_gravity != null, "D2 legacy save creates empty local gravity system")
	if _main.runtime.local_gravity != null:
		t.that(not _main.runtime.local_gravity.has_active_field(0), "D2 legacy save starts with no active field")
		t.eq(int(_main.runtime.local_gravity.cooldown_until[0]), 0, "D2 legacy save starts with zero cooldown")
		t.that(_main.runtime.bullet_pool.local_gravity == _main.runtime.local_gravity, "D2 legacy save binds bullet pool")
	SaveFlowController._remove_if_exists(save_path)

	# Dead-faction active field rejected by codec.
	ok = await _start("lab", 0, [1, 1, 1, 1])
	if not ok:
		return
	_grant_reserve(0, 200)
	_kill_faction(2)
	var dead_save: Dictionary = _main._save_game_progress()
	t.that(bool(dead_save.get("ok", false)), "D2 save with dead faction succeeds")
	var read_dead: Dictionary = SaveFlowController._read_save_dictionary(save_path)
	var dead_payload: Dictionary = (read_dead.get("data", {}) as Dictionary).duplicate(true)
	var dead_field = LocalGravityFieldScript.new()
	var dtick: int = int(dead_payload.get("match_tick", 0))
	t.that(dead_field.setup_local(2, Vector2(map_size * 0.5, map_size * 0.5), 78.0, 13.0, 2.4, 0.25, GravityFieldScript.MODEL_ONE_WAY, dtick, dtick + GameConfig.LOCAL_GRAVITY_DURATION_TICKS),
		"D2 dead-field fixture setup")
	var dead_block: Dictionary = LocalGravitySystemScript.new(4).export_state()
	dead_block["fields"]["2"] = dead_field.export_state()
	dead_block["cooldown_until"][2] = dtick + GameConfig.LOCAL_GRAVITY_DURATION_TICKS + GameConfig.LOCAL_GRAVITY_COOLDOWN_TICKS
	var bad_dead: Dictionary = dead_payload.duplicate(true)
	bad_dead.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	bad_dead["local_gravity"] = dead_block
	t.that(SaveGameCodec.validate_save_data(bad_dead).has("_invalid_reason"), "D2 codec rejects active field of dead faction")
	SaveFlowController._remove_if_exists(save_path)


# --- expiry, elimination and human targeting UI/input -----------------------

func _test_expiry_elimination_and_targeting(t: TestAssert) -> void:
	var ok: bool = await _start("lab", 0, [1, 1, 1, 1])
	t.that(ok, "D2 UI fixture starts")
	if not ok:
		return
	var field = _main.runtime.battlefield
	var pool = _main.runtime.bullet_pool
	var state = _main.runtime.local_gravity
	var map_size: float = float(field.grid_size * field.cell_size)
	_grant_reserve(0, 200)
	_grant_reserve(1, 200)
	_main._clear_bullets()
	var center := Vector2(map_size * 0.55, map_size * 0.5)
	# Human targeting mode via panel button and real viewport input events.
	var panel = _main.find_child("FormalMatchPanel", true, false)
	t.that(panel != null, "D2 formal panel exists")
	if panel != null:
		panel._refresh()
		var gravity_btn = panel.get("_gravity_buttons")
		t.that(gravity_btn is Array and (gravity_btn as Array).size() == 4, "D2 panel has gravity button per faction")
		if gravity_btn is Array and (gravity_btn as Array).size() == 4:
			var btn0 = gravity_btn[0]
			t.that(not bool(btn0.disabled), "D2 gravity button enabled with reserve")
			btn0.emit_signal("pressed")
		t.eq(int(_main._local_gravity_target_faction), 0, "D2 panel gravity button enters targeting mode")
		var renderer = _main.runtime.battlefield.get_node_or_null("LocalGravityRenderer")
		t.that(renderer != null and int(renderer.preview_faction) == 0, "D2 targeting shows range preview")
		# Right click cancels targeting; panel button enters again.
		var cancel_ev := InputEventMouseButton.new()
		cancel_ev.device = 0
		cancel_ev.button_index = MOUSE_BUTTON_RIGHT
		cancel_ev.pressed = true
		t.that(_main._handle_local_gravity_targeting_input(cancel_ev), "D2 right-click consumed in targeting mode")
		t.eq(int(_main._local_gravity_target_faction), -1, "D2 right-click cancels targeting")
		panel._refresh()
		var btn0b = (panel.get("_gravity_buttons") as Array)[0]
		btn0b.emit_signal("pressed")
		t.eq(int(_main._local_gravity_target_faction), 0, "D2 targeting re-entered")
		# Mouse move + left click at the projected viewport position of center.
		var viewport_pos: Vector2 = field.get_global_transform_with_canvas() * center
		var move_ev := InputEventMouseMotion.new()
		move_ev.device = 0
		move_ev.position = viewport_pos
		t.that(_main._handle_local_gravity_targeting_input(move_ev), "D2 mouse motion consumed for preview")
		var click_ev := InputEventMouseButton.new()
		click_ev.device = 0
		click_ev.button_index = MOUSE_BUTTON_LEFT
		click_ev.pressed = true
		click_ev.position = viewport_pos
		t.that(_main._handle_local_gravity_targeting_input(click_ev), "D2 left-click consumed in targeting mode")
		t.that(state.has_active_field(0), "D2 mouse click on board activates local gravity")
		t.eq(int(_main._local_gravity_target_faction), -1, "D2 successful click exits targeting mode")
		var active_field = state.field_for_faction(0)
		t.that(active_field != null and active_field.center.distance_to(center) < 1.0, "D2 click maps to battlefield local position")
		panel._refresh()
		var info_after: String = str((panel.get("_info_labels") as Array)[0].text)
		t.that(info_after.contains("引力"), "D2 panel info line reflects active gravity")
	# Expiry: after end tick field removed and bullets no longer bend.
	var end_tick: int = int(state.field_for_faction(0).end_tick)
	_main.match_tick = end_tick + 1
	_main._tick_local_gravity()
	t.that(not state.has_active_field(0), "D2 tick expiry clears field")
	var b_after = pool.spawn_bullet(0, field.to_global(center + Vector2(-30.0, 8.0)), Vector2.UP, field, {}, 1)
	b_after.spawn_frame = -1
	var before_after: Vector2 = b_after.direction
	_step_manual(b_after, 1)
	t.eq(b_after.direction, before_after, "D2 expired field no longer bends own shells")
	# Elimination cancels active field and targeting immediately.
	ok = await _start("lab", 0, [1, 1, 1, 1])
	if not ok:
		return
	field = _main.runtime.battlefield
	state = _main.runtime.local_gravity
	map_size = float(field.grid_size * field.cell_size)
	_grant_reserve(0, 200)
	_grant_reserve(1, 200)
	_main.activate_local_gravity(0, Vector2(map_size * 0.5, map_size * 0.5), int(FactionAIState.Controller.HUMAN))
	t.that(state.has_active_field(0), "D2 elimination fixture field active")
	_main._begin_local_gravity_targeting(1, int(FactionAIState.Controller.HUMAN))
	t.eq(int(_main._local_gravity_target_faction), 1, "D2 elimination fixture targeting active")
	_kill_faction(0)
	t.that(not state.has_active_field(0), "D2 elimination cancels active field")
	t.gt(_war_review_phase_count("local_gravity", "cancel"), 0, "D2 elimination field cancel recorded")
	_kill_faction(1)
	t.eq(int(_main._local_gravity_target_faction), -1, "D2 elimination cancels own targeting mode")


# --- placement mutual exclusion and match-end cancellation ------------------

func _test_targeting_mutual_exclusion_and_endgame(t: TestAssert) -> void:
	var ok: bool = await _start("lab", 0, [1, 1, 1, 1])
	t.that(ok, "D2 mutual-exclusion fixture starts")
	if not ok:
		return
	var field = _main.runtime.battlefield
	var map_size: float = float(field.grid_size * field.cell_size)
	var imported: bool = _main.runtime.development.import_state({
		"modes": [int(DevelopmentState.Mode.CONSTRUCTION), 0, 0, 0],
		"reserve_balances": [0, 0, 0, 0],
		"material_balances": [50, 0, 0, 0],
		"auxiliary_ids": [0, 0, 0, 0],
		"blast_state": "12345",
		"add_ball_price": 50,
		"lucky_blast_price": 100,
	})
	t.that(imported, "D2 construction fixture imports state")
	_main._apply_development_derived(0)
	_grant_reserve(0, 200)
	_main._clear_bullets()
	t.eq(_main._construction_build_block(0), "", "D2 construction fixture is buildable")
	_main._begin_construction_placement(0, int(FactionAIState.Controller.HUMAN))
	t.eq(int(_main._construction_faction), 0, "D2 construction placement starts")
	var renderer = field.get_node_or_null("LocalGravityRenderer")
	t.that(_main._begin_local_gravity_targeting(0, int(FactionAIState.Controller.HUMAN)),
		"D2 gravity targeting starts while construction placement is active")
	t.eq(int(_main._construction_faction), -1, "D2 gravity targeting cancels construction placement")
	t.that(_main._construction_preview == null, "D2 construction preview is freed by gravity targeting")
	t.eq(int(_main._local_gravity_target_faction), 0, "D2 gravity targeting stays active after cancelling construction")
	t.that(renderer != null and int(renderer.preview_faction) == 0, "D2 gravity preview active")
	_main._begin_construction_placement(0, int(FactionAIState.Controller.HUMAN))
	t.eq(int(_main._construction_faction), 0, "D2 construction placement starts while gravity targeting is active")
	t.eq(int(_main._local_gravity_target_faction), -1, "D2 construction placement cancels gravity targeting")
	t.that(renderer == null or int(renderer.preview_faction) == -1, "D2 gravity preview cleared by construction placement")
	_main._cancel_construction_placement()

	# Match end: survivor's active field ends immediately with an explicit
	# war-review cancel record; eliminated factions keep the eliminated reason.
	ok = await _start("lab", 0, [1, 1, 1, 1])
	t.that(ok, "D2 endgame fixture starts")
	if not ok:
		return
	field = _main.runtime.battlefield
	var state = _main.runtime.local_gravity
	map_size = float(field.grid_size * field.cell_size)
	_grant_reserve(0, 200)
	_grant_reserve(1, 200)
	_grant_reserve(2, 200)
	_main._clear_bullets()
	_main.match_tick = 600
	var field0: Dictionary = _main.activate_local_gravity(0, Vector2(map_size * 0.5, map_size * 0.5), int(FactionAIState.Controller.HUMAN))
	t.that(bool(field0.get("ok", false)), "D2 endgame fixture activates field for eventual winner")
	var field1: Dictionary = _main.activate_local_gravity(1, Vector2(map_size * 0.36, map_size * 0.5), int(FactionAIState.Controller.HUMAN))
	t.that(bool(field1.get("ok", false)), "D2 endgame fixture activates field for eliminated faction")
	t.that(_main._begin_local_gravity_targeting(2, int(FactionAIState.Controller.HUMAN)), "D2 endgame fixture enters gravity targeting")
	_kill_faction(1)
	t.that(not state.has_active_field(1), "D2 elimination cancels eliminated faction field before end")
	t.eq(_war_review_reason_count("local_gravity", "cancel", "eliminated"), 1, "D2 elimination cancel keeps eliminated reason")
	_kill_faction(3)
	_kill_faction(2)
	t.that(bool(_main.is_game_over), "D2 endgame fixture reaches game over")
	t.that(not state.has_active_field(0), "D2 match end cancels surviving active field")
	t.eq(int(_main._local_gravity_target_faction), -1, "D2 match end cancels active targeting preview")
	t.eq(_war_review_reason_count("local_gravity", "cancel", "war_end"), 1, "D2 match end cancel has explicit war_end reason")
	t.eq(int(state.cancel_all().size()), 0, "D2 no active field remains after match end")
	t.eq(_war_review_phase_count("end", ""), 1, "D2 match end record exists after local gravity cancel")
	var cancel_index: int = -1
	var end_index: int = -1
	for i in range(_main.runtime.war_review.records.size()):
		var entry: Dictionary = _main.runtime.war_review.records[i]
		var payload: Dictionary = entry.get("payload", {})
		if str(entry.get("kind", "")) == "local_gravity" \
			and str(payload.get("phase", "")) == "cancel" \
			and str(payload.get("reason", "")) == "war_end":
			cancel_index = i
		if str(entry.get("kind", "")) == "end":
			end_index = i
	t.that(cancel_index >= 0 and end_index > cancel_index, "D2 match end cancel is recorded before end record")


# --- controlled focus / positional value experiment -------------------------

func _run_focus_scenario(t: TestAssert, label: String, field_center, use_field: bool) -> Dictionary:
	var ok: bool = await _start("lab", 0, [1, 1, 1, 1])
	if not ok:
		t.that(false, "D2 focus scenario %s starts" % label)
		return {}
	var field = _main.runtime.battlefield
	var pool = _main.runtime.bullet_pool
	_main._clear_bullets()
	var cell: float = float(field.cell_size)
	var border_x: int = 15
	# Controlled map: blue strip left of border_x, red territory on the right.
	# Blue shells start deep in blue land (no capture) and first meet red at the
	# border, so the lens can shape where they cross and how deep they carve.
	for x in range(field.grid_size):
		var owner_id: int = 0 if x < border_x else 1
		for y in range(field.grid_size):
			field.owners[x][y] = owner_id
	field.rebuild_owner_counts()
	if use_field and field_center != null:
		_grant_reserve(0, 200)
		var res: Dictionary = _main.activate_local_gravity(0, field_center, int(FactionAIState.Controller.HUMAN))
		t.that(bool(res.get("ok", false)), "D2 focus scenario %s field active" % label)
	var start_local := Vector2(1.5 * cell, 20.5 * cell)
	for i in range(24):
		var offset: float = lerpf(-0.45, 0.45, float(i) / 23.0)
		var dir: Vector2 = Vector2.RIGHT.rotated(offset)
		var spawned = pool.spawn_bullet(0, field.to_global(start_local), dir, field, {}, 1)
		if spawned != null:
			spawned.spawn_frame = -1
	# Synchronous stepping only: no physics frames, no natural fire interference.
	for i in range(200):
		for bullet in pool.active_bullets.duplicate():
			if bullet != null and is_instance_valid(bullet) and bullet.is_active:
				bullet.step_tick(STEP)
	var counts: Dictionary = field.count_cells_by_team()
	var blue_cells: int = int(counts.get(0, 0))
	var deep_cells: int = 0
	var max_depth: int = 0
	for x in range(field.grid_size):
		for y in range(field.grid_size):
			if int(field.owners[x][y]) != 0 or x < border_x:
				continue
			var depth: int = x - border_x + 1
			max_depth = maxi(max_depth, depth)
			if depth >= 3:
				deep_cells += 1
	var result: Dictionary = {
		"blue_cells": blue_cells,
		"deep_cells": deep_cells,
		"max_depth": max_depth,
	}
	print("[LocalGravityTest] focus %s -> %s" % [label, str(result)])
	return result


func _test_focus_and_positional_value(t: TestAssert) -> void:
	# The strategy experiment must not be polluted by normal AI/turret fire:
	# synchronous stepping only runs the 24 controlled blue shells we spawn.
	var cell: float = 13.0
	var good_center := Vector2(15.5 * cell, 20.5 * cell)
	var bad_center := Vector2(6.5 * cell, 4.5 * cell)
	var none: Dictionary = await _run_focus_scenario(t, "none", null, false)
	if none.is_empty():
		return
	var good: Dictionary = await _run_focus_scenario(t, "good", good_center, true)
	if good.is_empty():
		return
	var bad: Dictionary = await _run_focus_scenario(t, "bad", bad_center, true)
	if bad.is_empty():
		return
	# Focus value: the well-placed field makes shells cross the border in a
	# narrow forced corridor and carve deeper than an unassisted spread.
	t.that(int(good.get("deep_cells", 0)) > int(none.get("deep_cells", 0)),
		"D2 well-placed local gravity concentrates shells into deeper capture")
	t.that(int(good.get("max_depth", 0)) > int(none.get("max_depth", 0)),
		"D2 well-placed local gravity increases capture depth")
	# Position choice matters: a lens far off the trajectory is wasted.
	t.that(int(good.get("deep_cells", 0)) > int(bad.get("deep_cells", 0)),
		"D2 placement on the attack path beats a poorly placed field")
	t.that(int(bad.get("deep_cells", 0)) <= int(none.get("deep_cells", 0)),
		"D2 off-path field yields no better depth than no field")
	t.that(int(good.get("blue_cells", 0)) > 0, "D2 focus scenario captures territory")
