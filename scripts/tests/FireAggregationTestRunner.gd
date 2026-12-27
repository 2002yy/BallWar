extends SceneTree

# F3 fire aggregation: one physical shell carries W logical fire points
# (W in {1,2,4}, fixed per match experiment setting). Inventory, turret rates
# and flood budget stay logical fire; entity count drops, logical throughput does
# not grow. Covers weights, cadence/entities, tail rule, capture/damage/wall/
# bounce/lifetime sinks, flood aggregation, save/restore and codec validation.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const FireSystemScript = preload("res://scripts/FireSystem.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
const SaveGameCodec = preload("res://scripts/SaveGameCodec.gd")

const GRID: int = 40
const SEED: int = 20002
const STEP: float = 1.0 / 60.0

var _main: Node2D = null
var _holder: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[FireAggregationTest] weights, cadence, tail, residual paths, flood, save")
	_test_tables_unit(t)
	await _test_cadence_and_tail(t)
	await _test_bullet_residual_paths(t)
	await _test_flood_aggregation(t)
	await _test_active_cap_independent(t)
	await _test_telemetry_and_stats(t)
	await _test_end_settlement(t)
	await _test_save_restore(t)
	await _dispose_async(_main)
	_main = null
	_free_world()
	for frame in range(3):
		await process_frame
	t.report("FireAggregationTest")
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


func _free_world() -> void:
	if _holder != null and is_instance_valid(_holder):
		_holder.queue_free()
	_holder = null


func _config(play_mode: String = "command", human_faction: int = 0, fire_aggregation_weight: int = 1) -> Dictionary:
	var controllers: Array = [2, 2, 2, 2]
	if play_mode == "command":
		controllers[human_faction] = int(FactionAIState.Controller.HUMAN)
	var config: Dictionary = FormalMatchConfigScript.make(
		play_mode, human_faction, controllers, [0, 1, 2, 3], SEED, GRID,
		"elimination", 15, 0, 2, 5, true,
		MapRules.CLASSIC_PLAINS, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0
	)
	config["fire_aggregation_weight"] = fire_aggregation_weight
	return config


func _start(aggregation_weight: int = 1, play_mode: String = "command", human_faction: int = 0) -> bool:
	await _dispose_async(_main)
	_main = null
	_main = MainScene.new()
	_main.name = "FireAggregation_Main"
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = SEED
	get_root().add_child(_main)
	await process_frame
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
	var ok: bool = _main.start_formal_match(_config(play_mode, human_faction, aggregation_weight))
	if ok:
		# M1-6C gives classic new matches 32 silent starting fire (verified in
		# MapSelectionTestRunner). These F3 arithmetic fixtures isolate the fire
		# pipeline from that starting stock, so zero the fixture inventory and
		# its epoch baseline before adding controlled amounts.
		var fs_fixture = _main.runtime.fire_system
		for fi in range(4):
			fs_fixture.inventory[fi] = 0
			fs_fixture.epoch_base_inventory[fi] = 0
			fs_fixture.inventory_peak[fi] = 0
	await process_frame
	return ok


func _wait_restore() -> bool:
	var guard: int = 0
	while guard < 1200:
		guard += 1
		if _main.runtime != null and _main.runtime.battlefield != null \
			and not _main.is_simulation_frozen() and _main.bullet_restore_queue.pending_count() == 0:
			return true
		# Several physics ticks can run before one process_frame. Observe
		# barrier release before the first live tick spends restored fire.
		await physics_frame
	return false


func _grant_materials(faction: int, target: int) -> int:
	var construction = _main.runtime.development.construction
	var guard: int = 0
	while int(construction.balance(faction)) < target and guard < 200:
		guard += 1
		if int(construction.claim_multiplier_materials(faction)) <= 0:
			break
	return int(construction.balance(faction))


# --- unit tables and schema ------------------------------------------------

func _test_tables_unit(t: TestAssert) -> void:
	t.eq(GameConfig.FIRE_AGGREGATION_WEIGHTS, [1, 2, 4], "F3 aggregation gears are exactly 1/2/4")
	t.eq(GameConfig.FIRE_AGGREGATION_WEIGHT_DEFAULT, 1, "F3 default aggregation gear is 1")
	t.eq(GameConfig.FIRE_BULLET_WEIGHTS, [1, 2, 3, 4], "F3 shell weights include tail weight 3 (1..4)")
	# Gear is a match-start config rule and validates strictly.
	var cfg_ok: Dictionary = _config("command", 0, 4)
	t.that(bool(FormalMatchConfigScript.validate(cfg_ok).get("ok", false)), "F3 config accepts gear 4")
	t.eq(int(FormalMatchConfigScript.validate(_config("command", 0, 2)).get("config", {}).get("fire_aggregation_weight", 0)), 2,
		"F3 validated config keeps gear 2")
	var cfg_bad: Dictionary = _config("command", 0, 4)
	cfg_bad["fire_aggregation_weight"] = 3
	t.that(not bool(FormalMatchConfigScript.validate(cfg_bad).get("ok", true)), "F3 config rejects gear 3")
	var cfg_bad_type: Dictionary = _config("command", 0, 4)
	cfg_bad_type["fire_aggregation_weight"] = "4"
	t.that(not bool(FormalMatchConfigScript.validate(cfg_bad_type).get("ok", true)), "F3 config rejects non-int gear")
	var cfg_default: Dictionary = FormalMatchConfigScript.make("spectate", -1, [2, 2, 2, 2], [0, 1, 2, 3], SEED, GRID)
	t.eq(int(FormalMatchConfigScript.validate(cfg_default).get("config", {}).get("fire_aggregation_weight", 0)), 1,
		"F3 legacy configs without the field default to gear 1")
	var fs = FireSystemScript.new()
	t.eq(fs.get_aggregation_weight(), 1, "F3 new fire system starts at weight 1")
	t.that(fs.set_aggregation_weight(2), "F3 weight 2 accepted")
	t.eq(fs.get_aggregation_weight(), 2, "F3 weight 2 applied")
	t.that(fs.set_aggregation_weight(4), "F3 weight 4 accepted")
	t.eq(fs.get_aggregation_weight(), 4, "F3 weight 4 applied")
	t.that(not fs.set_aggregation_weight(3), "F3 weight 3 rejected")
	t.that(not fs.set_aggregation_weight(0), "F3 weight 0 rejected")
	t.that(not fs.set_aggregation_weight(8), "F3 weight 8 rejected")
	t.eq(fs.get_aggregation_weight(), 4, "F3 rejected weight leaves the gear unchanged")
	t.that(fs.set_aggregation_weight(1), "F3 weight 1 accepted")

	fs.set_aggregation_weight(4)
	fs.emit_accum[2] = 3
	var exported: Dictionary = fs.export_state()
	t.eq(int(exported.get("version", 0)), 4, "F3 fire state exports version 4")
	t.eq(int(exported.get("aggregation_weight", 0)), 4, "F3 export records aggregation weight")
	t.eq(int(exported["factions"][2].get("emit_accum", -1)), 3, "F3 export records emission accumulator")
	t.that(bool(FireSystemScript.validate_state(exported).get("ok", false)), "F3 v4 state validates")
	var restored = FireSystemScript.new()
	t.that(restored.import_state(exported), "F3 v4 state imports")
	t.eq(restored.get_aggregation_weight(), 4, "F3 restore keeps aggregation weight 4")
	t.eq(int(restored.emit_accum[2]), 3, "F3 restore keeps emission accumulator")

	var bad_weight: Dictionary = exported.duplicate(true)
	bad_weight["aggregation_weight"] = 3
	t.that(not bool(FireSystemScript.validate_state(bad_weight).get("ok", true)), "F3 validation rejects weight 3")
	var missing_weight: Dictionary = exported.duplicate(true)
	missing_weight.erase("aggregation_weight")
	t.that(not bool(FireSystemScript.validate_state(missing_weight).get("ok", true)), "F3 v4 requires aggregation_weight")
	var bad_accum: Dictionary = exported.duplicate(true)
	bad_accum["factions"][0]["emit_accum"] = 5
	t.that(not bool(FireSystemScript.validate_state(bad_accum).get("ok", true)), "F3 validation rejects accumulator above max weight")
	var neg_accum: Dictionary = exported.duplicate(true)
	neg_accum["factions"][0]["emit_accum"] = -1
	t.that(not bool(FireSystemScript.validate_state(neg_accum).get("ok", true)), "F3 validation rejects negative accumulator")
	var str_accum: Dictionary = exported.duplicate(true)
	str_accum["factions"][0]["emit_accum"] = "1"
	t.that(not bool(FireSystemScript.validate_state(str_accum).get("ok", true)), "F3 validation rejects non-int accumulator")
	var missing_accum: Dictionary = exported.duplicate(true)
	missing_accum["factions"][0].erase("emit_accum")
	t.that(not bool(FireSystemScript.validate_state(missing_accum).get("ok", true)), "F3 v4 requires emit_accum")
	# Accumulator must respect the locked gear: W=1 cannot hold fire, W=2 cannot
	# hold 3, W=4 may hold a pending full shell (4).
	var gear1_accum: Dictionary = exported.duplicate(true)
	gear1_accum["aggregation_weight"] = 1
	gear1_accum["factions"][0]["emit_accum"] = 1
	t.that(not bool(FireSystemScript.validate_state(gear1_accum).get("ok", true)),
		"F3 validation rejects W=1 holding an accumulator")
	var gear2_accum: Dictionary = exported.duplicate(true)
	gear2_accum["aggregation_weight"] = 2
	gear2_accum["factions"][0]["emit_accum"] = 3
	t.that(not bool(FireSystemScript.validate_state(gear2_accum).get("ok", true)),
		"F3 validation rejects accumulator above locked gear 2")
	var gear4_pending: Dictionary = exported.duplicate(true)
	gear4_pending["aggregation_weight"] = 4
	gear4_pending["factions"][0]["emit_accum"] = 4
	t.that(bool(FireSystemScript.validate_state(gear4_pending).get("ok", false)),
		"F3 W=4 accepts a pending full-shell accumulator of 4")
	var missing_budget: Dictionary = exported.duplicate(true)
	missing_budget["factions"][0].erase("flood_emit_budget")
	t.that(not bool(FireSystemScript.validate_state(missing_budget).get("ok", true)),
		"F3 v4 requires flood_emit_budget")
	var inactive_budget: Dictionary = exported.duplicate(true)
	inactive_budget["factions"][0]["flood_emit_budget"] = 2
	t.that(not bool(FireSystemScript.validate_state(inactive_budget).get("ok", true)),
		"F3 inactive cast rejects a stray flood emission budget")
	var huge_budget: Dictionary = exported.duplicate(true)
	huge_budget["factions"][0]["flood_emit_budget"] = 9
	t.that(not bool(FireSystemScript.validate_state(huge_budget).get("ok", true)),
		"F3 validation rejects flood_emit_budget above the bound")
	# Active cast keeps and restores its logical pacing budget.
	var mid = FireSystemScript.new()
	mid.set_aggregation_weight(4)
	mid.add(0, 100)
	mid.cast_flood(0, 0.25, 1)
	mid.flood_emit_budget[0] = 2
	var mid_export: Dictionary = mid.export_state()
	t.that(bool(FireSystemScript.validate_state(mid_export).get("ok", false)), "F3 active-cast pacing budget validates")
	var mid_restored = FireSystemScript.new()
	t.that(mid_restored.import_state(mid_export), "F3 active-cast pacing budget imports")
	t.eq(int(mid_restored.flood_emit_budget[0]), 2, "F3 restore keeps flood_emit_budget")
	var v3: Dictionary = exported.duplicate(true)
	v3["version"] = 3
	v3.erase("aggregation_weight")
	for row in v3["factions"]:
		row.erase("emit_accum")
		row.erase("flood_emit_budget")
	t.that(bool(FireSystemScript.validate_state(v3).get("ok", false)), "F3 historical v3 state still validates")
	var imported_v3 = FireSystemScript.new()
	t.that(imported_v3.import_state(v3), "F3 historical v3 state imports")
	t.eq(imported_v3.get_aggregation_weight(), 1, "F3 historical state defaults to weight 1")
	t.eq(int(imported_v3.emit_accum[2]), 0, "F3 historical state defaults to zero accumulator")
	t.eq(int(imported_v3.flood_emit_budget[2]), 0, "F3 historical state defaults to zero flood pacing budget")


# --- cadence, entity reduction, upgrade independence -----------------------

func _run_frames_with_inventory(frames: int, inventory: int) -> Dictionary:
	var fs = _main.runtime.fire_system
	fs.add(0, inventory)
	for i in range(frames):
		await physics_frame
	return {
		"drawn": int(fs.drawn_total[0]),
		"entities": int(fs.regular_entities_total[0]),
		"emitted": int(fs.regular_emitted_total[0]),
		"accum": int(fs.emit_accum[0]),
		"inventory": int(fs.inventory[0]),
		"gap": fs.conservation_gap(0),
		"emission_gap": fs.emission_gap(0),
	}


func _test_cadence_and_tail(t: TestAssert) -> void:
	var results: Dictionary = {}
	for weight in [1, 2, 4]:
		var ok: bool = await _start(weight)
		t.that(ok, "F3 cadence fixture starts for gear %d" % weight)
		if not ok:
			return
		t.eq(_main.get_fire_aggregation_weight(), weight, "F3 match starts locked at gear %d" % weight)
		t.that(not _main.has_method("set_fire_aggregation_weight"), "F3 Main exposes no live aggregation setter")
		results[weight] = await _run_frames_with_inventory(120, 600)
	for weight in [1, 2, 4]:
		var row: Dictionary = results[weight]
		t.eq(int(row["gap"]), 0, "F3 gear %d logical conservation holds" % weight)
		t.eq(int(row["emission_gap"]), 0, "F3 gear %d drawn/emitted/accum relation holds" % weight)
		t.eq(int(row["emitted"]) + int(row["accum"]), int(row["drawn"]),
			"F3 gear %d emitted fire + accumulator equals logical drawn" % weight)
		t.eq(int(row["entities"]) * weight, int(row["emitted"]),
			"F3 gear %d shells carry exactly gear logical fire each" % weight)
	var drawn1: int = int(results[1]["drawn"])
	var drawn2: int = int(results[2]["drawn"])
	var drawn4: int = int(results[4]["drawn"])
	var entities1: int = int(results[1]["entities"])
	var entities2: int = int(results[2]["entities"])
	var entities4: int = int(results[4]["entities"])
	t.eq(int(results[1]["accum"]), 0, "F3 W=1 never holds an emission accumulator")
	t.that(absi(drawn2 - drawn1) <= 2 and absi(drawn4 - drawn1) <= 2,
		"F3 logical draw rate is independent of aggregation weight (%d/%d/%d)" % [drawn1, drawn2, drawn4])
	t.that(entities4 * 3 < entities1, "F3 W=4 produces far fewer entities than W=1 (%d vs %d)" % [entities4, entities1])
	t.that(entities2 >= int(float(entities1) / 2.0) - 1 and entities2 <= int(float(entities1) / 2.0) + 1,
		"F3 W=2 entity count is about half (%d vs %d)" % [entities2, entities1])

	# Lv.3 upgrade doubles logical fire/s; with W=4 it must NOT multiply total
	# logical throughput by the gear (only entity count falls ~4x).
	var ok3: bool = await _start(4)
	t.that(ok3, "F3 upgraded cadence fixture starts")
	if not ok3:
		return
	t.eq(_main.get_fire_aggregation_weight(), 4, "F3 upgraded fixture starts at gear 4")
	var primary_id: int = int(_main.runtime.turret_roster.id_of(_main.runtime.turrets[0]))
	_grant_materials(0, 90)
	var r1: Dictionary = _main.upgrade_turret(primary_id, 0, int(FactionAIState.Controller.HUMAN))
	var r2: Dictionary = _main.upgrade_turret(primary_id, 0, int(FactionAIState.Controller.HUMAN))
	t.that(bool(r1.get("ok", false)) and bool(r2.get("ok", false)), "F3 fixture upgrades primary to Lv.3")
	t.eq(_main.get_turret_upgrade_level(primary_id), 2, "F3 fixture primary is Lv.3")
	var lv3: Dictionary = await _run_frames_with_inventory(120, 1200)
	t.eq(int(lv3["gap"]), 0, "F3 Lv.3 W=4 logical conservation holds")
	t.eq(int(lv3["emission_gap"]), 0, "F3 Lv.3 W=4 drawn/emitted/accum relation holds")
	t.eq(int(lv3["emitted"]) + int(lv3["accum"]), int(lv3["drawn"]),
		"F3 Lv.3 W=4 emitted fire + accumulator equals logical drawn")
	t.eq(int(lv3["entities"]) * 4, int(lv3["emitted"]), "F3 Lv.3 W=4 each shell carries 4 logical fire")
	var lv3_drawn: int = int(lv3["drawn"])
	t.that(lv3_drawn >= int(drawn1 * 1.75) and lv3_drawn <= int(drawn1 * 2.25) + 4,
		"F3 Lv.3 doubles logical fire/s (%d vs Lv.1 %d), not 4x from aggregation" % [lv3_drawn, drawn1])
	var lv3_entities: int = int(lv3["entities"])
	t.that(lv3_entities * 3 < lv3_drawn,
		"F3 Lv.3 W=4 entity count stays near logical/4 (%d shells for %d logical)" % [lv3_entities, lv3_drawn])
	t.that(lv3_entities <= int(entities1 * 0.6) + 1,
		"F3 Lv.3 W=4 entity count stays around half of Lv.1 W=1 (%d vs %d)" % [lv3_entities, entities1])

	# Tail rule with real Turret + real pool: 5 logical fire at W=4 emits one
	# weight-4 shell and one weight-1 tail shell, nothing lost or stuck.
	var ok_tail: bool = await _start(4)
	t.that(ok_tail, "F3 tail fixture starts")
	if not ok_tail:
		return
	var pool = _main.runtime.bullet_pool
	var primary = _main.runtime.turrets[0]
	var tail_fs = FireSystemScript.new()
	tail_fs.set_aggregation_weight(4)
	tail_fs.add(0, 5)
	var saved_fs = pool.fire_system
	pool.fire_system = tail_fs
	for i in range(12):
		primary._tick_inventory_fire(0.05)
	pool.fire_system = saved_fs
	t.eq(int(tail_fs.inventory[0]), 0, "F3 tail fixture consumed all 5 logical fire")
	t.eq(int(tail_fs.drawn_total[0]), 5, "F3 tail fixture drew 5 logical fire")
	t.eq(int(tail_fs.regular_emitted_total[0]), 5, "F3 tail fixture emitted all 5 logical fire")
	t.eq(int(tail_fs.emit_accum[0]), 0, "F3 tail fixture leaves no stuck accumulator")
	t.eq(int(tail_fs.regular_entities_total[0]), 2, "F3 5 fire at W=4 emits 2 shells (4 + tail 1)")
	t.eq(tail_fs.conservation_gap(0), 0, "F3 tail fixture conservation holds")
	t.eq(tail_fs.emission_gap(0), 0, "F3 tail fixture emission relation holds")
	var tail_weights: Array = []
	for bullet in pool.get_active_bullets():
		if bullet != null and is_instance_valid(bullet) and bullet.is_active:
			if int(bullet.spawn_serial) >= 1:
				tail_weights.append(int(bullet.fire_weight))
	tail_weights.sort()
	t.that(tail_weights.has(4) and tail_weights.has(1), "F3 tail shells carry weight 4 and tail weight 1")

	# 3-point remainder at W=4: one weight-3 tail shell (gear 4, shell weight 3).
	var tail3_fs = FireSystemScript.new()
	tail3_fs.set_aggregation_weight(4)
	tail3_fs.add(0, 3)
	pool.fire_system = tail3_fs
	for i in range(12):
		primary._tick_inventory_fire(0.05)
	pool.fire_system = saved_fs
	t.eq(int(tail3_fs.drawn_total[0]), 3, "F3 3-point tail drew 3 logical fire")
	t.eq(int(tail3_fs.regular_emitted_total[0]), 3, "F3 3-point tail emitted 3 logical fire")
	t.eq(int(tail3_fs.regular_entities_total[0]), 1, "F3 3-point tail emits one shell")
	t.eq(int(tail3_fs.emit_accum[0]), 0, "F3 3-point tail leaves no accumulator")
	t.eq(tail3_fs.emission_gap(0), 0, "F3 3-point tail emission relation holds")
	var has_weight3: bool = false
	for bullet in pool.get_active_bullets():
		if bullet != null and is_instance_valid(bullet) and bullet.is_active and int(bullet.fire_weight) == 3:
			has_weight3 = true
			t.eq(int(bullet.remaining_fire), 3, "F3 3-point tail shell starts with remaining 3")
	t.that(has_weight3, "F3 3-point tail shell carries weight 3 (not a valid gear)")


# --- residual fire paths on a clean standalone world -----------------------

func _make_world(with_fortress: bool = false) -> Dictionary:
	_free_world()
	_holder = Node2D.new()
	get_root().add_child(_holder)
	var bf = Battlefield.new()
	bf.configure(20)
	_holder.add_child(bf)
	var pool = BulletPool.new()
	_holder.add_child(pool)
	var terrain = null
	if with_fortress:
		terrain = FortressTerrain.new(20, bf.cell_size, false, [2, 3])
		bf.attach_fortress(terrain)
	return {"bf": bf, "pool": pool, "terrain": terrain}


func _spawn(pool, bf, local_position: Vector2, direction: Vector2, weight: int = 1, targets: Dictionary = {}) -> Node:
	var bullet = pool.spawn_bullet(0, bf.to_global(local_position), direction, bf, targets, weight)
	bullet.spawn_frame = -1
	return bullet


func _place(bullet, bf, cell: Vector2i) -> void:
	var local: Vector2 = (Vector2(cell) + Vector2(0.5, 0.5)) * float(bf.cell_size)
	bullet.global_position = bf.to_global(local)


func _test_bullet_residual_paths(t: TestAssert) -> void:
	var world: Dictionary = _make_world()
	var bf = world["bf"]
	var pool = world["pool"]
	t.that(bool(bf.rebuild_owner_counts()), "F3 world owner counts rebuild")

	# Four hostile cells: weight-4 shell captures each for 1 fire and dies on 4th.
	for x in range(10, 14):
		bf.owners[x][10] = 1
	bf.owners[14][10] = 1
	bf.rebuild_owner_counts()
	var b4 = _spawn(pool, bf, Vector2.ZERO, Vector2.RIGHT, 4)
	t.eq(int(b4.fire_weight), 4, "F3 spawned shell records fire_weight 4")
	t.eq(int(b4.remaining_fire), 4, "F3 spawned shell starts with remaining_fire 4")
	for x in range(10, 14):
		_place(b4, bf, Vector2i(x, 10))
		b4.step_tick(0.001)
		t.eq(int(bf.owners[x][10]), 0, "F3 shell captures hostile cell %d" % x)
		if x < 13:
			t.that(bool(b4.is_active), "F3 shell stays alive after capture %d" % (x - 9))
			t.eq(int(b4.remaining_fire), 13 - x, "F3 capture %d consumed exactly 1 fire" % (x - 9))
		else:
			t.that(not bool(b4.is_active), "F3 shell despawns after its 4th capture")
			t.eq(int(b4.remaining_fire), 0, "F3 shell has zero remaining fire at despawn")
	t.eq(int(bf.owners[14][10]), 1, "F3 dead shell captures no further cells")

	# Neutral cell also costs 1 fire; own cell costs nothing.
	bf.owners[5][5] = Battlefield.NEUTRAL_OWNER
	bf.rebuild_owner_counts()
	var b2 = _spawn(pool, bf, Vector2.ZERO, Vector2.RIGHT, 2)
	_place(b2, bf, Vector2i(5, 5))
	b2.step_tick(0.001)
	t.eq(int(bf.owners[5][5]), 0, "F3 shell captures a neutral cell")
	t.eq(int(b2.remaining_fire), 1, "F3 neutral capture consumed 1 fire and kept the shell alive")
	t.that(bool(b2.is_active), "F3 shell survives a neutral capture with fire left")
	bf.owners[6][5] = 0
	bf.rebuild_owner_counts()
	_place(b2, bf, Vector2i(6, 5))
	b2.step_tick(0.001)
	t.eq(int(b2.remaining_fire), 1, "F3 own cell consumes no fire")
	t.that(bool(b2.is_active), "F3 own cell keeps the shell alive")

	# Weight 1 regression: first hostile capture consumes 1 and despawns.
	bf.owners[8][8] = 1
	bf.rebuild_owner_counts()
	var b1 = _spawn(pool, bf, Vector2.ZERO, Vector2.RIGHT, 1)
	t.eq(int(b1.fire_weight), 1, "F3 W=1 shell records weight 1")
	_place(b1, bf, Vector2i(8, 8))
	b1.step_tick(0.001)
	t.eq(int(bf.owners[8][8]), 0, "F3 W=1 shell captures its cell")
	t.that(not bool(b1.is_active), "F3 W=1 shell despawns on first capture as before")

	# Turret damage is settled from the effective remaining fire.
	var turret = Turret.new()
	turret.setup(1, bf.to_global(Vector2(5, 5) * float(bf.cell_size)), bf, pool)
	turret.max_health = 100
	turret.health = 100
	_holder.add_child(turret)
	var targets: Dictionary = {1: turret}
	var dmg4 = _spawn(pool, bf, bf.to_local(turret.global_position), Vector2.RIGHT, 4, targets)
	dmg4.turret_hit_check_timer = 0.0
	var health_before: int = int(turret.health)
	dmg4.step_tick(0.001)
	t.eq(health_before - int(turret.health), GameConfig.BULLET_DAMAGE * 4, "F3 turret damage uses remaining fire 4")
	t.that(not bool(dmg4.is_active), "F3 damaging turret hit consumes the shell")
	t.eq(int(dmg4.remaining_fire), 0, "F3 consumed shell has no remaining fire")
	var dmg2 = _spawn(pool, bf, bf.to_local(turret.global_position), Vector2.RIGHT, 4, targets)
	dmg2.remaining_fire = 2
	dmg2.turret_hit_check_timer = 0.0
	health_before = int(turret.health)
	dmg2.step_tick(0.001)
	t.eq(health_before - int(turret.health), GameConfig.BULLET_DAMAGE * 2,
		"F3 turret damage uses the effective remaining fire 2, not the initial weight")
	t.that(not bool(dmg2.is_active), "F3 partially spent shell is consumed by the turret hit")
	t.eq(int(dmg2.remaining_fire), 0, "F3 partially spent shell clears remaining fire on consumption")

	# Bounce preserves remaining fire (boundary and permanent wall).
	bf.owners[0][0] = 0
	bf.rebuild_owner_counts()
	var bounce = _spawn(pool, bf, Vector2(1.0, 1.0), Vector2(-1.0, -1.0).normalized(), 2)
	for i in range(2):
		bounce.step_tick(STEP)
	t.that(bool(bounce.is_active), "F3 shell survives the board boundary bounce")
	t.eq(int(bounce.remaining_fire), 2, "F3 boundary bounce keeps remaining fire")

	# Lifetime expiry dissipates residual fire and despawns the shell.
	var exp = _spawn(pool, bf, Vector2(100, 100), Vector2.RIGHT, 4)
	exp.age = exp.lifetime + 0.01
	exp.step_tick(0.001)
	t.that(not bool(exp.is_active), "F3 expired shell despawns")
	t.eq(int(exp.remaining_fire), 0, "F3 expiry dissipates remaining fire")

	# Visual feedback follows EFFECTIVE remaining fire (not the initial weight):
	# the same heavy shell visibly shrinks as points are spent.
	var vis = _spawn(pool, bf, Vector2(100, 100), Vector2.RIGHT, 4)
	var r4: float = float(vis.get_visual_radius())
	vis.remaining_fire = 3
	var r3: float = float(vis.get_visual_radius())
	vis.remaining_fire = 2
	var r2: float = float(vis.get_visual_radius())
	vis.remaining_fire = 1
	var r1: float = float(vis.get_visual_radius())
	t.that(r4 > r3 and r3 > r2 and r2 > r1,
		"F3 visual radius shrinks with remaining fire (%.2f > %.2f > %.2f > %.2f)" % [r4, r3, r2, r1])
	var vis3 = _spawn(pool, bf, Vector2(100, 100), Vector2.RIGHT, 3)
	var r3tail: float = float(vis3.get_visual_radius())
	t.that(r3tail > r2 and r3tail < r4, "F3 weight-3 tail shell has an intermediate visual radius")
	var vis1 = _spawn(pool, bf, Vector2(100, 100), Vector2.RIGHT, 1)
	t.that(is_equal_approx(float(vis1.get_visual_radius()), r1), "F3 spent heavy shell matches a light shell's visual size")
	vis._despawn()
	vis3._despawn()
	vis1._despawn()

	# Walls: permanent reflects keeping fire; breakable spends all remaining
	# fire as damage and consumes the shell.
	var wworld: Dictionary = _make_world(true)
	var wbf = wworld["bf"]
	var wpool = wworld["pool"]
	var terrain = wworld["terrain"]
	var perm_wall: Rect2 = terrain.wall_rect(1)
	var perm_start := Vector2(perm_wall.position.x - 1.0, perm_wall.position.y + perm_wall.size.y * 0.5)
	var perm_bullet = _spawn(wpool, wbf, perm_start, Vector2.RIGHT, 4)
	perm_bullet.step_tick(STEP)
	t.that(bool(perm_bullet.is_active), "F3 permanent wall keeps the weighted shell alive")
	t.eq(int(perm_bullet.remaining_fire), 4, "F3 permanent wall reflection keeps remaining fire")
	t.that(float(perm_bullet.direction.x) < 0.0, "F3 permanent wall still reflects direction")
	var brk_wall: Rect2 = terrain.wall_rect(2)
	var brk_start := Vector2(brk_wall.position.x - 1.0, brk_wall.position.y + brk_wall.size.y * 0.5)
	var hp_before: int = int(terrain.wall_hp(2))
	# weight 2 -> 2 wall damage (wall starts at 3 HP, stays alive at 1).
	var brk_bullet = _spawn(wpool, wbf, brk_start, Vector2.RIGHT, 2)
	brk_bullet.step_tick(STEP)
	t.that(not bool(brk_bullet.is_active), "F3 breakable wall consumes the weighted shell")
	t.eq(int(brk_bullet.remaining_fire), 0, "F3 breakable wall spends all remaining fire")
	t.eq(hp_before - int(terrain.wall_hp(2)), GameConfig.BULLET_DAMAGE * 2,
		"F3 breakable wall takes damage scaled by remaining fire")
	t.that(terrain.is_wall_active(2), "F3 partially damaged breakable wall stays solid")
	_free_world()


# --- flood aggregation -----------------------------------------------------

func _test_flood_aggregation(t: TestAssert) -> void:
	var ok: bool = await _start(4)
	t.that(ok, "F3 flood fixture starts at gear 4")
	if not ok:
		return
	var fs = _main.runtime.fire_system
	fs.add(0, 400)
	var inv_before: int = int(fs.inventory[0])
	var cast: Dictionary = _main._request_fire_flood(0, int(FactionAIState.Controller.HUMAN))
	t.that(bool(cast.get("ok", false)), "F3 aggregated flood casts")
	t.eq(int(cast.get("amount", 0)), 120, "F3 flood budget is logical fire (30% of 400 = 120, not multiplied)")
	var guard: int = 0
	while bool(fs.flood_active[0]) and guard < 600:
		guard += 1
		fs.tick(1.0 / 60.0, _main)
	t.eq(bool(fs.flood_active[0]), false, "F3 flood cast finishes")
	t.that(guard < 600, "F3 torch/flood cast finishes within the tick bound")
	t.eq(int(fs.flood_emitted_total[0]), 120, "F3 flood emits exactly its logical budget")
	t.eq(int(fs.inventory[0]), inv_before - 120, "F3 flood consumes logical fire from inventory")
	t.that(int(fs.flood_entities_total[0]) < 120, "F3 flood entity count is reduced by aggregation (%d)" % int(fs.flood_entities_total[0]))
	t.eq(int(fs.flood_entities_total[0]), 32, "F3 gear-4 flood emits 32 shells for 120 logical fire (4 waves x 8)")
	t.eq(fs.conservation_gap(0), 0, "F3 flood conservation holds")
	t.eq(int(fs.flood_emit_budget[0]), 0, "F3 finished flood leaves no pacing budget")
	var flood_weight_sum: int = 0
	var flood_entities: int = 0
	for bullet in _main.runtime.bullet_pool.get_active_bullets():
		if bullet != null and is_instance_valid(bullet) and bullet.is_active and bool(bullet.is_flood):
			flood_entities += 1
			flood_weight_sum += int(bullet.fire_weight)
			t.that(int(bullet.remaining_fire) == int(bullet.fire_weight), "F3 flood shell starts with full remaining fire")
			t.that(GameConfig.FIRE_BULLET_WEIGHTS.has(int(bullet.fire_weight)), "F3 flood shell weight is 1..4 (tail allowed)")
			t.that(bool(bullet.gravity_immune), "F3 aggregated flood shell stays local-gravity immune")
	t.that(flood_entities > 0, "F3 flood shells are live bullets")
	t.eq(flood_entities, int(fs.flood_entities_total[0]), "F3 flood entity counter matches live shells")
	t.eq(flood_weight_sum, 120, "F3 flood live shells carry exactly the logical budget (no extra fire)")

	# Flood logical release pacing across gears: per-tick budget is logical fire,
	# so average logical release rate stays 2/tick; physical entity count drops.
	var pacing: Dictionary = {}
	for gear in [1, 2, 4]:
		var ok_g: bool = await _start(gear)
		t.that(ok_g, "F3 flood pacing fixture starts at gear %d" % gear)
		if not ok_g:
			return
		var pfs = _main.runtime.fire_system
		pfs.add(0, 300)
		var pcast: Dictionary = _main._request_fire_flood(0, int(FactionAIState.Controller.HUMAN))
		var planned: int = int(pcast.get("amount", 0))
		var ticks: int = 0
		var over_budget: bool = false
		while bool(pfs.flood_active[0]) and ticks < 1200:
			pfs.tick(1.0 / 60.0, _main)
			ticks += 1
			if int(pfs.flood_emitted_total[0]) > ticks * GameConfig.FIRE_FLOOD_LOGIC_PER_TICK:
				over_budget = true
		pacing[gear] = {
			"planned": planned, "ticks": ticks, "emitted": int(pfs.flood_emitted_total[0]),
			"entities": int(pfs.flood_entities_total[0]), "over": over_budget,
			"gap": pfs.conservation_gap(0), "active": bool(pfs.flood_active[0]), "budget": int(pfs.flood_emit_budget[0]),
		}
	for gear in [1, 2, 4]:
		var row: Dictionary = pacing[gear]
		t.eq(bool(row["active"]), false, "F3 gear %d flood pacing finishes" % gear)
		t.eq(int(row["gap"]), 0, "F3 gear %d flood pacing conserves fire" % gear)
		t.eq(int(row["emitted"]), int(row["planned"]), "F3 gear %d emits its full logical plan" % gear)
		t.that(not bool(row["over"]), "F3 gear %d never releases logical fire faster than 2/tick" % gear)
		t.eq(int(row["budget"]), 0, "F3 gear %d finishes with zero pacing budget" % gear)
	var ticks1: int = int(pacing[1]["ticks"])
	var ticks2: int = int(pacing[2]["ticks"])
	var ticks4: int = int(pacing[4]["ticks"])
	t.that(absi(ticks2 - ticks1) <= 4 and absi(ticks4 - ticks1) <= 4,
		"F3 flood release time stays near the original rhythm across gears (%d/%d/%d ticks)" % [ticks1, ticks2, ticks4])
	t.eq(int(pacing[1]["entities"]), int(pacing[1]["emitted"]), "F3 gear-1 flood entity count equals logical fire")
	t.that(int(pacing[4]["entities"]) <= int(pacing[1]["entities"]) / 3 + 4,
		"F3 gear-4 flood entities drop far below gear-1 (%d vs %d)" % [int(pacing[4]["entities"]), int(pacing[1]["entities"])])

	# Cancel semantics stay logical: reserved remainder is released untouched.
	var unit = FireSystemScript.new()
	unit.set_aggregation_weight(4)
	unit.add(1, 100)
	var ucast: Dictionary = unit.cast_flood(1, 0.0, 1)
	t.eq(int(ucast.get("amount", 0)), 30, "F3 unit flood reserves 30 logical fire")
	t.eq(int(unit.inventory[1]), 100, "F3 flood reserve never removes inventory up front")
	t.eq(unit.cancel_flood(1), 30, "F3 cancel releases the logical reserve")
	t.eq(int(unit.inventory[1]), 100, "F3 cancel leaves inventory at 100")
	t.eq(int(unit.flood_emit_budget[1]), 0, "F3 cancel clears pacing budget")


# --- active entity ceiling stays independent of logical weight -------------

func _test_active_cap_independent(t: TestAssert) -> void:
	var ok: bool = await _start(4)
	t.that(ok, "F3 active-cap fixture starts at gear 4")
	if not ok:
		return
	var pool = _main.runtime.bullet_pool
	var limit: int = GameConfig.get_max_active_bullets()
	var backup: Array = pool.active_bullets.duplicate()
	pool.active_bullets.clear()
	for i in range(limit):
		pool.active_bullets.append(null)
	var recycled_before: int = int(pool.recycled_bullets_total)
	var refused = pool.spawn_bullet(0, Vector2.ZERO, Vector2.RIGHT, _main.runtime.battlefield, {}, 4)
	t.that(refused == null, "F3 weight-4 shell is refused at the active entity ceiling")
	t.eq(pool.active_bullets.size(), limit, "F3 ceiling stays at the physical entity cap")
	t.eq(int(pool.recycled_bullets_total), recycled_before, "F3 ceiling never recycles live shells to fit a heavy shell")
	pool.active_bullets.clear()
	for b in backup:
		pool.active_bullets.append(b)


# --- telemetry / AI snapshot / turret stats: logical fire vs entities -------

func _test_telemetry_and_stats(t: TestAssert) -> void:
	# Unit-level telemetry split + v1 historical compatibility.
	var telemetry = BattleTelemetry.new()
	telemetry.begin_match()
	telemetry.note_production_shot(0, 4)
	telemetry.note_production_shot(0, 2)
	telemetry.note_production_shot(0)
	t.eq(telemetry.production_shots(0), 7, "F3 telemetry logical shots sum shell weights")
	t.eq(telemetry.production_entities(0), 3, "F3 telemetry counts physical shells separately")
	telemetry.note_tick(60)
	telemetry.record_sample(60, [10, 10, 10, 10])
	telemetry.note_production_shot(0, 4)
	telemetry.note_tick(120)
	telemetry.record_sample(120, [11, 10, 10, 10])
	t.eq(int(telemetry.shots_delta(0).get("value", 0)), 4, "F3 logical shots delta counts 4 new fire points")
	t.eq(int(telemetry.entities_delta(0).get("value", 0)), 1, "F3 entities delta counts 1 new shell")
	var exported_t: Dictionary = telemetry.export_state()
	t.eq(int(exported_t.get("version", 0)), 2, "F3 telemetry exports version 2")
	t.that(bool(BattleTelemetry.validate_state(exported_t).get("ok", false)), "F3 v2 telemetry validates")
	var restored_t = BattleTelemetry.new()
	t.that(restored_t.import_state(exported_t), "F3 v2 telemetry imports")
	t.eq(restored_t.production_shots(0), 11, "F3 telemetry restore keeps logical shots")
	t.eq(restored_t.production_entities(0), 4, "F3 telemetry restore keeps physical entities")
	# Historical v1 save has only production_shots / sample shots; pre-F3 one
	# shell = one logical point, so entity counters reconstruct identically.
	var legacy_t: Dictionary = exported_t.duplicate(true)
	legacy_t["version"] = 1
	legacy_t.erase("production_entities")
	for entry in legacy_t["samples"]:
		(entry as Dictionary).erase("entities")
	t.that(bool(BattleTelemetry.validate_state(legacy_t).get("ok", false)), "F3 v1 telemetry without entity fields validates")
	var imported_legacy = BattleTelemetry.new()
	t.that(imported_legacy.import_state(legacy_t), "F3 v1 telemetry imports")
	t.eq(imported_legacy.production_shots(0), 11, "F3 v1 telemetry keeps logical shots")
	t.eq(imported_legacy.production_entities(0), 11, "F3 v1 telemetry defaults entities to shots")
	t.eq(int(imported_legacy.entities_delta(0).get("value", 0)), 4, "F3 v1 telemetry entity delta defaults to shot delta")
	var bad_entities: Dictionary = exported_t.duplicate(true)
	bad_entities["production_entities"][0] = 99
	t.that(not bool(BattleTelemetry.validate_state(bad_entities).get("ok", true)),
		"F3 validation rejects entity count above logical shots")
	var bad_sample_entities: Dictionary = exported_t.duplicate(true)
	bad_sample_entities["samples"][0]["entities"][0] = 99
	t.that(not bool(BattleTelemetry.validate_state(bad_sample_entities).get("ok", true)),
		"F3 validation rejects sample entities above the counter")

	# Integration: a real weight-4 spawn reports 4 logical fire and 1 entity to
	# telemetry and the AI snapshot, not 1 shot.
	var ok: bool = await _start(4)
	t.that(ok, "F3 telemetry fixture starts at gear 4")
	if not ok:
		return
	var live_telemetry = _main.runtime.telemetry
	var pool = _main.runtime.bullet_pool
	var logical_before: int = int(live_telemetry.production_shots(0))
	var entities_before: int = int(live_telemetry.production_entities(0))
	var spawned = pool.spawn_bullet(0, Vector2(160, 160), Vector2.RIGHT, _main.runtime.battlefield, {}, 4)
	t.that(spawned != null, "F3 telemetry fixture spawns a weight-4 shell")
	t.eq(int(live_telemetry.production_shots(0)), logical_before + 4,
		"F3 production callback reports 4 logical fire for one weight-4 shell")
	t.eq(int(live_telemetry.production_entities(0)), entities_before + 1,
		"F3 production callback reports 1 physical entity for the same shell")
	var snapshot = _main.battle_snapshot()
	var snapshot_f0: Dictionary = snapshot.faction(0)
	t.eq(int(snapshot_f0.get("shots_total", -1)), logical_before + 4,
		"F3 AI snapshot shots_total tracks logical fire, not entity count")
	t.eq(int(snapshot_f0.get("production_entities_total", -1)), entities_before + 1,
		"F3 AI snapshot exposes entity total separately")

	# Turret cumulative stats: physical shells vs logical fire fired.
	var primary = _main.runtime.turrets[0]
	var entity_shots_before: int = int(primary.shots_fired_total)
	var logical_shots_before: int = int(primary.logical_fire_fired_total)
	t.that(primary._spawn_bullet(4), "F3 turret fires a weight-4 shell directly")
	t.eq(int(primary.shots_fired_total), entity_shots_before + 1, "F3 turret entity counter increments by 1")
	t.eq(int(primary.logical_fire_fired_total), logical_shots_before + 4, "F3 turret logical counter increments by weight 4")
	t.that(primary._spawn_bullet(3), "F3 turret fires a weight-3 tail shell directly")
	t.eq(int(primary.shots_fired_total), entity_shots_before + 2, "F3 turret entity counter counts the tail shell")
	t.eq(int(primary.logical_fire_fired_total), logical_shots_before + 7, "F3 turret logical counter adds weight 3")


# --- elimination / match-end unspent fire settlement -----------------------

func _test_end_settlement(t: TestAssert) -> void:
	var ok: bool = await _start(4)
	t.that(ok, "F3 end-settlement fixture starts at gear 4")
	if not ok:
		return
	var fs = _main.runtime.fire_system
	# Controlled fixture: draw 2 logical fire into the accumulator (102 added - 2 drawn =
	# 100 inventory, conservation gap 0, emission relation 0).
	fs.add(0, 102)
	fs.draw(0)
	fs.draw(0)
	fs.emit_accum[0] = 2
	var cast: Dictionary = _main._request_fire_flood(0, int(FactionAIState.Controller.HUMAN))
	t.that(bool(cast.get("ok", false)), "F3 end-settlement flood casts")
	t.that(bool(fs.flood_active[0]), "F3 end-settlement flood is active")
	# Eliminate faction 0: active flood is cancelled, reserve released, and all
	# unspent fire (inventory + emit_accum) stays conserved in place.
	for entity_id in _main.runtime.turret_roster.live_ids(0):
		var turret = _main.runtime.turret_roster.entity(entity_id)
		if turret != null and is_instance_valid(turret):
			turret.take_damage(99999)
	t.that(not bool(fs.flood_active[0]), "F3 elimination cancels the active flood")
	t.eq(fs.reserved(0), 0, "F3 elimination releases the flood reserve")
	t.eq(int(fs.inventory[0]), 100, "F3 elimination keeps unspent inventory fire conserved")
	t.eq(int(fs.emit_accum[0]), 2, "F3 elimination keeps unspent emission accumulator conserved")
	t.eq(int(fs.flood_emit_budget[0]), 0, "F3 elimination clears flood pacing budget")
	t.eq(fs.conservation_gap(0), 0, "F3 elimination conservation gap stays zero")
	t.eq(fs.emission_gap(0), 0, "F3 elimination emission relation stays zero")
	# Match-end settlement cancels other active casts the same way.
	fs.add(1, 60)
	var cast1: Dictionary = _main._request_fire_flood(1, int(FactionAIState.Controller.AI))
	t.that(bool(cast1.get("ok", false)), "F3 end-settlement second flood casts")
	t.eq(int(fs.inventory[1]), 60, "F3 second flood cast keeps inventory until emission")
	t.eq(fs.cancel_all_floods(), 1, "F3 match-end settlement cancels active casts")
	t.that(not bool(fs.flood_active[1]), "F3 match-end settlement leaves no active flood")
	t.eq(int(fs.inventory[1]), 60, "F3 match-end settlement keeps inventory fire conserved")
	t.eq(fs.conservation_gap(1), 0, "F3 match-end settlement conservation holds")


# --- save / restore and codec validation -----------------------------------

func _test_save_restore(t: TestAssert) -> void:
	var ok: bool = await _start(4)
	t.that(ok, "F3 save/restore fixture starts at gear 4")
	if not ok:
		return
	var fs = _main.runtime.fire_system
	var pool = _main.runtime.bullet_pool
	var bf = _main.runtime.battlefield
	# Spawn a weight-4 shell and a weight-3 tail shell, spend 2 fire on each so
	# both save at remaining 2. Weight 3 is a legal shell weight (tail), even
	# though the gear is 4.
	for x in [8, 9, 12]:
		bf.owners[x][8] = 1
	bf.rebuild_owner_counts()
	var shell = pool.spawn_bullet(0, bf.to_global((Vector2(8, 8) + Vector2(0.5, 0.5)) * float(bf.cell_size)), Vector2.RIGHT, bf, {}, 4)
	shell.spawn_frame = -1
	for x in [8, 9]:
		_place(shell, bf, Vector2i(x, 8))
		shell.step_tick(0.001)
	t.eq(int(shell.remaining_fire), 2, "F3 save fixture weight-4 shell has 2 remaining fire")
	var tail3 = pool.spawn_bullet(0, bf.to_global((Vector2(12, 8) + Vector2(0.5, 0.5)) * float(bf.cell_size)), Vector2.RIGHT, bf, {}, 3)
	tail3.spawn_frame = -1
	_place(tail3, bf, Vector2i(12, 8))
	tail3.step_tick(0.001)
	t.eq(int(tail3.remaining_fire), 2, "F3 save fixture weight-3 tail shell has 2 remaining fire")
	fs.add(0, 102)
	fs.draw(0)
	fs.draw(0)
	fs.emit_accum[0] = 2
	var saved_tick: int = _main.match_tick
	var save_result: Dictionary = _main._save_game_progress()
	t.that(bool(save_result.get("ok", false)), "F3 aggregated save succeeds")
	var save_path: String = _main._get_save_path(5)
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(save_path)
	var payload: Dictionary = (read_result.get("data", {}) as Dictionary).duplicate(true)
	var fire_block: Dictionary = payload.get("fire_system", {})
	t.eq(int(fire_block.get("version", 0)), 4, "F3 save fire_system block is version 4")
	t.eq(int(fire_block.get("aggregation_weight", 0)), 4, "F3 save records match aggregation weight 4")
	var fire_rows: Array = fire_block.get("factions", [])
	t.eq(int((fire_rows[0] as Dictionary).get("emit_accum", -1)), 2,
		"F3 save records the emission accumulator")
	t.eq(int((fire_rows[0] as Dictionary).get("flood_emit_budget", -1)), 0,
		"F3 save records the flood pacing budget")
	var shell_entry4: Dictionary = {}
	var shell_entry3: Dictionary = {}
	for entry in payload.get("bullets", []):
		if entry is Dictionary and int(entry.get("faction_id", -1)) == 0:
			if int(entry.get("fire_weight", 1)) == 4:
				shell_entry4 = entry
			elif int(entry.get("fire_weight", 1)) == 3:
				shell_entry3 = entry
	t.eq(int(shell_entry4.get("fire_weight", 0)), 4, "F3 save records weight-4 shell initial weight")
	t.eq(int(shell_entry4.get("remaining_fire", 0)), 2, "F3 save records weight-4 shell remaining fire")
	t.eq(int(shell_entry3.get("fire_weight", 0)), 3, "F3 save accepts and records a weight-3 tail shell")
	t.eq(int(shell_entry3.get("remaining_fire", 0)), 2, "F3 save records weight-3 tail remaining fire")
	t.that(not SaveGameCodec.validate_save_data(payload).has("_invalid_reason"), "F3 aggregated payload with weight-3 tail validates")

	# Codec rejects malformed residual fire fields.
	var bad_weight: Dictionary = payload.duplicate(true)
	bad_weight.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	for entry in bad_weight.get("bullets", []):
		if entry is Dictionary and int(entry.get("faction_id", -1)) == 0 and int(entry.get("fire_weight", 1)) == 4:
			entry["fire_weight"] = 5
	t.that(SaveGameCodec.validate_save_data(bad_weight).has("_invalid_reason"), "F3 codec rejects shell weight 5")
	var bad_remaining: Dictionary = payload.duplicate(true)
	bad_remaining.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	for entry in bad_remaining.get("bullets", []):
		if entry is Dictionary and int(entry.get("fire_weight", 1)) == 4:
			entry["remaining_fire"] = 5
	t.that(SaveGameCodec.validate_save_data(bad_remaining).has("_invalid_reason"), "F3 codec rejects remaining fire above weight")
	var zero_remaining: Dictionary = payload.duplicate(true)
	zero_remaining.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	for entry in zero_remaining.get("bullets", []):
		if entry is Dictionary and int(entry.get("fire_weight", 1)) == 4:
			entry["remaining_fire"] = 0
	t.that(SaveGameCodec.validate_save_data(zero_remaining).has("_invalid_reason"), "F3 codec rejects zero remaining fire")
	var missing_remaining: Dictionary = payload.duplicate(true)
	missing_remaining.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	for entry in missing_remaining.get("bullets", []):
		if entry is Dictionary and int(entry.get("fire_weight", 1)) == 4:
			entry.erase("remaining_fire")
	t.that(SaveGameCodec.validate_save_data(missing_remaining).has("_invalid_reason"), "F3 codec rejects weight without remaining")
	var bad_tail_remaining: Dictionary = payload.duplicate(true)
	bad_tail_remaining.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	for entry in bad_tail_remaining.get("bullets", []):
		if entry is Dictionary and int(entry.get("fire_weight", 1)) == 3:
			entry["remaining_fire"] = 4
	t.that(SaveGameCodec.validate_save_data(bad_tail_remaining).has("_invalid_reason"),
		"F3 codec rejects tail remaining fire above its own weight")
	var bad_fire_type: Dictionary = payload.duplicate(true)
	bad_fire_type.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	bad_fire_type["fire_system"]["aggregation_weight"] = "4"
	t.that(SaveGameCodec.validate_save_data(bad_fire_type).has("_invalid_reason"), "F3 codec rejects non-int aggregation gear")
	var bad_fire_value: Dictionary = payload.duplicate(true)
	bad_fire_value.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	bad_fire_value["fire_system"]["aggregation_weight"] = 3
	t.that(SaveGameCodec.validate_save_data(bad_fire_value).has("_invalid_reason"), "F3 codec rejects aggregation gear 3")
	var bad_gear_accum: Dictionary = payload.duplicate(true)
	bad_gear_accum.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	bad_gear_accum["fire_system"]["aggregation_weight"] = 1
	t.that(SaveGameCodec.validate_save_data(bad_gear_accum).has("_invalid_reason"),
		"F3 codec rejects accumulator that exceeds the saved locked gear")
	var missing_pacing: Dictionary = payload.duplicate(true)
	missing_pacing.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	missing_pacing["fire_system"]["factions"][0].erase("flood_emit_budget")
	t.that(SaveGameCodec.validate_save_data(missing_pacing).has("_invalid_reason"),
		"F3 codec rejects missing flood pacing budget")

	_main._continue_saved_game()
	var ready := await _wait_restore()
	t.that(ready, "F3 restore finished before timeout")
	t.eq(_main.match_tick, saved_tick, "F3 examines fire on the saved tick")
	var rfs = _main.runtime.fire_system
	t.that(rfs != null, "F3 restore recreates the fire system")
	if rfs != null:
		t.eq(int(rfs.aggregation_weight), 4, "F3 restore keeps locked gear 4")
		t.eq(int(rfs.emit_accum[0]), 2, "F3 restore keeps the emission accumulator")
		t.eq(int(rfs.flood_emit_budget[0]), 0, "F3 restore keeps the flood pacing budget")
		t.eq(rfs.conservation_gap(0), 0, "F3 restore conservation baseline is valid")
		t.eq(rfs.emission_gap(0), 0, "F3 restore emission relation baseline is valid")
	var restored_shell4 = null
	var restored_shell3 = null
	for bullet in _main.runtime.bullet_pool.get_active_bullets():
		if bullet != null and is_instance_valid(bullet) and bullet.is_active and int(bullet.faction_id) == 0:
			if int(bullet.fire_weight) == 4 and int(bullet.remaining_fire) == 2 and restored_shell4 == null:
				restored_shell4 = bullet
			if int(bullet.fire_weight) == 3 and int(bullet.remaining_fire) == 2 and restored_shell3 == null:
				restored_shell3 = bullet
	t.that(restored_shell4 != null, "F3 restore recreates the weight-4 shell with remaining 2")
	t.that(restored_shell3 != null, "F3 restore recreates the weight-3 tail shell with remaining 2")
	if restored_shell4 != null:
		var target_cell: Vector2i = Vector2i(2, 2)
		_main.runtime.battlefield.owners[target_cell.x][target_cell.y] = 1
		_main.runtime.battlefield.rebuild_owner_counts()
		_place(restored_shell4, _main.runtime.battlefield, target_cell)
		restored_shell4.step_tick(0.001)
		t.eq(int(restored_shell4.remaining_fire), 1, "F3 restored weight-4 shell continues with residual fire")
		t.that(bool(restored_shell4.is_active), "F3 restored weight-4 shell survives one more capture")
	if restored_shell3 != null:
		t.eq(int(restored_shell3.fire_weight), 3, "F3 restore keeps tail weight 3")
		t.eq(int(restored_shell3.remaining_fire), 2, "F3 restore keeps tail remaining fire 2")
		var target3: Vector2i = Vector2i(3, 3)
		_main.runtime.battlefield.owners[target3.x][target3.y] = 1
		_main.runtime.battlefield.rebuild_owner_counts()
		_place(restored_shell3, _main.runtime.battlefield, target3)
		restored_shell3.step_tick(0.001)
		t.eq(int(restored_shell3.remaining_fire), 1, "F3 restored tail shell continues with residual fire")
	if rfs != null:
		t.eq(rfs.emission_gap(0), 0, "F3 emission relation holds after restore draws")
		t.eq(rfs.conservation_gap(0), 0, "F3 conservation holds after restore draws")

	# W=1 save shape stays unchanged for ordinary bullets (no F3 bullet fields).
	var ok1: bool = await _start(1)
	t.that(ok1, "F3 W1 save fixture starts")
	if ok1:
		_main.runtime.bullet_pool.spawn_bullet(0, Vector2(100, 100), Vector2.RIGHT, _main.runtime.battlefield, {}, 1)
		var w1_result: Dictionary = _main._save_game_progress()
		t.that(bool(w1_result.get("ok", false)), "F3 W1 save succeeds")
		var w1_path: String = _main._get_save_path(5)
		var w1_read: Dictionary = SaveFlowController._read_save_dictionary(w1_path)
		var w1_payload: Dictionary = (w1_read.get("data", {}) as Dictionary).duplicate(true)
		var w1_clean: bool = true
		for entry in w1_payload.get("bullets", []):
			if entry is Dictionary and (entry.has("fire_weight") or entry.has("remaining_fire")):
				w1_clean = false
		t.that(w1_clean, "F3 W=1 ordinary bullet omits weight/remaining fields (historical save shape)")
		t.eq(int(w1_payload.get("fire_system", {}).get("aggregation_weight", 0)), 1, "F3 W=1 save records weight 1")
		var legacy_bullet: Dictionary = w1_payload.duplicate(true)
		legacy_bullet.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
		for entry in legacy_bullet.get("bullets", []):
			if entry is Dictionary:
				entry.erase("fire_weight")
				entry.erase("remaining_fire")
		t.that(not SaveGameCodec.validate_save_data(legacy_bullet).has("_invalid_reason"),
			"F3 historical bullets without fire fields validate as 1-point shells")
		SaveFlowController._remove_if_exists(w1_path)
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
