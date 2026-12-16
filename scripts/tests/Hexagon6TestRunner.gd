extends SceneTree

# M1-1 playable six-faction regular hexagon map: formal entry, dynamic runtime
# (AI/economy/fire/turrets/chambers/UI/save/restore), continuous polygon
# boundary bounce, effective-area territory, map-range actions and 60/40 sizes.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
const SaveGameCodec = preload("res://scripts/SaveGameCodec.gd")
const ReserveEconomyScript = preload("res://scripts/ReserveEconomy.gd")
const WinConditionEvaluatorScript = preload("res://scripts/WinConditionEvaluator.gd")
const BattleTelemetryScript = preload("res://scripts/BattleTelemetry.gd")

const SEED: int = 20101
const SLOT: int = 5

var _main: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[Hexagon6Test] six-faction runtime, polygon boundary, effective area, actions, save, UI")
	await _test_hex_entry_runtime_and_save(t)
	await _test_hex_compact_and_config(t)
	await _test_hex_polygon_boundary_and_range(t)
	await _test_hex_six_faction_actions(t)
	await _test_hex_setup_ui(t)
	await _test_hex_industrialization_event(t)
	await _dispose_async(_main)
	_main = null
	t.report("Hexagon6Test")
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


func _config(play_mode: String, human_faction: int, controllers: Array, personalities: Array, grid: int = 60, map_id: String = MapRules.HEXAGON_6, rule: String = FormalMatchConfigScript.RULE_STANDARD, event_id: String = "") -> Dictionary:
	return FormalMatchConfigScript.make(
		play_mode, human_faction, controllers, personalities, SEED, grid,
		"elimination", 15, 0, 2, SLOT, true,
		map_id, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		rule, event_id, 0, 0, 0, 0
	)


func _start_hex(play_mode: String, human_faction: int, controllers: Array, personalities: Array, grid: int = 60) -> bool:
	await _dispose_async(_main)
	_main = null
	_main = MainScene.new()
	_main.name = "Hexagon6_Main"
	_main.selected_grid_size = grid
	_main.selected_palette_name = "blue"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = SLOT
	_main.match_seed = SEED
	get_root().add_child(_main)
	await process_frame
	SaveFlowController._remove_if_exists(_main._get_save_path(SLOT))
	var ok: bool = _main.start_formal_match(_config(play_mode, human_faction, controllers, personalities, grid))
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


func _grant_materials(faction: int, amount: int) -> void:
	var construction = _main.runtime.development.construction
	var guard: int = 0
	while construction.balance(faction) < amount and guard < 100:
		guard += 1
		if construction.claim_multiplier_materials(faction) <= 0:
			break


func _find_excluded_cell(field) -> Vector2i:
	for x in range(field.grid_size):
		for y in range(field.grid_size):
			if not field.is_effective_cell(Vector2i(x, y)):
				return Vector2i(x, y)
	return Vector2i(-1, -1)


func _test_hex_entry_runtime_and_save(t: TestAssert) -> void:
	var controllers: Array = [2, 2, 2, 2, 2, 2]
	var personalities: Array = [0, 1, 2, 3, 0, 1]
	var ok: bool = await _start_hex("spectate", -1, controllers, personalities, 60)
	t.that(ok, "M1-1 hexagon 60x60 formal spectate starts")
	if not ok:
		return
	var runtime = _main.runtime
	var field = runtime.battlefield
	t.eq(str(runtime.map_id), MapRules.HEXAGON_6, "M1-1 runtime map identity hexagon_6")
	t.eq(int(runtime.faction_count), 6, "M1-1 runtime declares six factions")
	t.eq(str(runtime.map_shape_id), "hexagon_6", "M1-1 runtime carries polygon shape")
	t.eq(int(field.faction_count), 6, "M1-1 battlefield has six factions")
	t.eq(int(field.total_cells()), MapDefinition.mask_cell_count("hexagon_6", 60), "M1-1 total cells is effective hex area")
	t.eq(int(field.total_cells()), 2340, "M1-1 60x60 hex effective area is 2340 cells")
	var expected_counts: Dictionary = {}
	for f in range(6):
		expected_counts[f] = 390
	t.eq(field.count_cells_by_team(), expected_counts, "M1-1 initial territory is 390 per faction")
	var excluded_ok: bool = true
	for x in range(field.grid_size):
		for y in range(field.grid_size):
			if not field.is_effective_cell(Vector2i(x, y)):
				if int(field.owners[x][y]) != MapDefinition.CELL_EXCLUDED:
					excluded_ok = false
	t.that(excluded_ok, "M1-1 excluded hex cells are not owned or neutral")
	t.eq(runtime.turrets.size(), 6, "M1-1 six primary turrets created")
	t.eq(runtime.chambers.size(), 6, "M1-1 six control chambers created")
	t.eq(runtime.combat_turrets.size(), 6, "M1-1 six combat entities created")
	t.eq(runtime.turret_roster.live_factions(), [0, 1, 2, 3, 4, 5], "M1-1 roster knows all six live factions")
	# Continuous spawn symmetry and inside-polygon placement.
	var map_size: float = field.map_pixel_size()
	var spawn_points: Array = MapDefinition.edge_midpoints_local("hexagon_6", map_size, 0.08)
	var center: Vector2 = Vector2.ONE * (map_size * 0.5)
	for f in range(6):
		var turret = runtime.turrets.get(f)
		var local_pos: Vector2 = field.to_local(turret.global_position)
		t.that(local_pos.distance_to(spawn_points[f]) <= 0.05, "M1-1 faction %d turret on its edge-midpoint spawn" % f)
		t.that(field.contains_local_point(local_pos, 0.0), "M1-1 faction %d turret inside polygon" % f)
		var rotated: Vector2 = MapDefinition.rotate_point_around_center(spawn_points[f], center, TAU / 6.0)
		t.that(rotated.distance_to(spawn_points[(f + 1) % 6]) <= 0.05, "M1-1 spawn %d rotates symmetrically" % f)
	t.eq(int(runtime.fire_system.inventory.size()), 6, "M1-1 fire system has six faction accounts")
	t.eq(int(runtime.telemetry.faction_count), 6, "M1-1 telemetry tracks six factions")
	t.eq(int(runtime.ai_state.faction_count), 6, "M1-1 AI state tracks six factions")
	t.eq(int(runtime.diplomacy.faction_count), 6, "M1-1 diplomacy tracks six factions")
	t.eq(int(runtime.local_gravity.faction_count), 6, "M1-1 local gravity tracks six factions")
	# HUD/panel dynamic six-faction widgets.
	var segments: Dictionary = _main._ui_runtime_ref("top_bar_segments", {})
	t.eq(segments.size(), 6, "M1-1 top bar has six faction cards")
	var panel = _main.game_layer.get_node_or_null("FormalMatchPanel")
	t.that(panel != null, "M1-1 formal panel exists")
	if panel != null:
		t.eq((panel.get("_info_labels") as Array).size(), 6, "M1-1 panel has six faction info rows")
		t.eq((panel.get("_observer_buttons") as Array).size(), 6, "M1-1 panel has six observer buttons")
		t.eq((panel.get("_gravity_buttons") as Array).size(), 6, "M1-1 panel has six gravity buttons")
		panel._refresh()
		var info5: String = str((panel.get("_info_labels") as Array)[5].text)
		t.that(not info5.is_empty(), "M1-1 panel renders faction 5 info")
	# AI 6-faction natural minute: every faction decides and produces fire.
	for i in range(900):
		await physics_frame
	t.that(not _main.is_game_over, "M1-1 six-AI match runs naturally")
	for f in range(6):
		t.that(int(runtime.ai_state.last_decision_tick[f]) >= 0, "M1-1 AI decides for faction %d" % f)
		t.gt(int(runtime.telemetry.production_shots(f)), 0, "M1-1 faction %d produced logical fire" % f)
		t.that(runtime.chambers.has(f) and runtime.turrets.has(f), "M1-1 faction %d still has turret/chamber" % f)
	# Save / validate / restore.
	_main.match_tick = maxi(int(_main.match_tick), 30)
	_main.game_elapsed_time = maxf(float(_main.game_elapsed_time), 0.5)
	runtime.telemetry.tick = _main.match_tick
	var saved: Dictionary = _main._save_game_progress()
	t.that(bool(saved.get("ok", false)), "M1-1 hex save succeeds")
	var save_path: String = _main._get_save_path(SLOT)
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(save_path)
	var payload: Dictionary = (read_result.get("data", {}) as Dictionary).duplicate(true)
	var validate: Dictionary = SaveGameCodec.validate_save_data(payload)
	t.that(not validate.has("_invalid_reason"), "M1-1 hex save validates: %s" % str(validate.get("_invalid_reason", "")))
	t.eq((payload.get("factions", []) as Array).size(), 6, "M1-1 save carries six faction rows")
	var owners_before: String = JSON.stringify(field.owners)
	var counts_before: Dictionary = field.count_cells_by_team()
	var inv_before: Array = runtime.fire_system.inventory.duplicate()
	var ai_before: Dictionary = runtime.ai_state.export_state().duplicate(true)
	_main._continue_saved_game()
	await _wait_restore()
	await process_frame
	runtime = _main.runtime
	field = runtime.battlefield
	t.that(runtime.formal_mode, "M1-1 restore keeps formal mode")
	t.eq(str(runtime.map_id), MapRules.HEXAGON_6, "M1-1 restore keeps hex identity")
	t.eq(int(runtime.faction_count), 6, "M1-1 restore keeps six factions")
	t.eq(runtime.turrets.size(), 6, "M1-1 restore keeps six turrets")
	t.eq(runtime.chambers.size(), 6, "M1-1 restore keeps six chambers")
	t.eq(runtime.combat_turrets.size(), 6, "M1-1 restore keeps six combat entities")
	t.eq(int(field.total_cells()), 2340, "M1-1 restore keeps effective hex area")
	t.eq(JSON.stringify(field.owners), owners_before, "M1-1 restore keeps exact owners grid")
	t.eq(field.count_cells_by_team(), counts_before, "M1-1 restore keeps territory counts")
	t.eq(runtime.fire_system.inventory, inv_before, "M1-1 restore keeps fire inventories")
	t.eq(str(runtime.ai_state.export_state()), str(ai_before), "M1-1 restore keeps AI state")
	t.eq((_main._ui_runtime_ref("top_bar_segments", {}) as Dictionary).size(), 6, "M1-1 restore rebuilds six top-bar cards")
	# M1-3 T0: formal mode subtitle text follows the map faction count.
	var sub_spectate6: String = str(_main._formal_banner_subtitle(_config("spectate", -1, controllers, personalities, 60)))
	t.that(sub_spectate6.contains("6 阵营") and not sub_spectate6.contains("四阵营"),
		"M1-1 formal spectate subtitle names six factions")
	var cmd_controllers6: Array = [1, 2, 2, 2, 2, 2]
	var sub_command6: String = str(_main._formal_banner_subtitle(_config("command", 0, cmd_controllers6, personalities, 60)))
	t.that(sub_command6.contains("其余 5 个阵营") and not sub_command6.contains("其余三个阵营"),
		"M1-1 formal command subtitle names five AI factions")
	var restored_panel = _main.game_layer.get_node_or_null("FormalMatchPanel")
	t.that(restored_panel != null and (restored_panel.get("_info_labels") as Array).size() == 6, "M1-1 restore rebuilds six-row panel")
	SaveFlowController._remove_if_exists(save_path)


func _test_hex_compact_and_config(t: TestAssert) -> void:
	var controllers: Array = [2, 2, 2, 2, 2, 2]
	var personalities: Array = [0, 1, 2, 3, 0, 1]
	var bad30: Dictionary = _config("spectate", -1, controllers, personalities, 30)
	t.that(not bool(FormalMatchConfigScript.validate(bad30).get("ok", true)), "M1-1 hex rejects unsupported grid 30")
	var ok40: bool = await _start_hex("spectate", -1, controllers, personalities, 40)
	t.that(ok40, "M1-1 hex compact 40x40 starts")
	if ok40:
		var field = _main.runtime.battlefield
		t.eq(int(field.total_cells()), MapDefinition.mask_cell_count("hexagon_6", 40), "M1-1 compact total is effective mask count")
		var counts: Dictionary = field.count_cells_by_team()
		var lo: int = 999999
		var hi: int = 0
		var total: int = 0
		for f in range(6):
			var c: int = int(counts.get(f, 0))
			lo = mini(lo, c)
			hi = maxi(hi, c)
			total += c
		t.that(hi - lo <= 1, "M1-1 compact territory balanced within 1")
		t.eq(total, int(field.total_cells()), "M1-1 compact counts cover effective area")
		t.eq(_main.runtime.turrets.size(), 6, "M1-1 compact has six turrets")
	SaveFlowController._remove_if_exists(_main._get_save_path(SLOT))
	# Map-neutral industrialization is valid on hexagon; geometry events stay classic-only.
	var dynamic_hex: Dictionary = FormalMatchConfigScript.make(
		"spectate", -1, controllers, personalities, SEED, 60,
		"elimination", 15, 0, 2, SLOT, true,
		MapRules.HEXAGON_6, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_DYNAMIC, FormalMatchConfigScript.EVENT_INDUSTRIALIZATION,
		FormalMatchConfigScript.EVENT_VERSION_INDUSTRIALIZATION,
		FormalMatchConfigScript.INDUSTRIALIZATION_PREVIEW_TICK,
		FormalMatchConfigScript.INDUSTRIALIZATION_APPLY_TICK, 0
	)
	t.that(bool(FormalMatchConfigScript.validate(dynamic_hex).get("ok", false)), "M1-1 industrialization event config validates on hexagon")
	var central_hex: Dictionary = dynamic_hex.duplicate(true)
	central_hex["event_id"] = FormalMatchConfigScript.EVENT_CENTRAL_COLLAPSE
	central_hex["territory_rule"] = MapRules.TERRITORY_CLASSIC
	t.that(not bool(FormalMatchConfigScript.validate(central_hex).get("ok", true)), "M1-1 central collapse remains classic-only")
	var neutral_hex: Dictionary = _config("spectate", -1, controllers, personalities, 60)
	neutral_hex["territory_rule"] = MapRules.TERRITORY_NEUTRAL_EXPERIMENT
	t.that(not bool(FormalMatchConfigScript.validate(neutral_hex).get("ok", true)), "M1-1 polygon map rejects neutral territory rule")


func _test_hex_polygon_boundary_and_range(t: TestAssert) -> void:
	var ok: bool = await _start_hex("lab", 0, [1, 1, 1, 1, 1, 1], [0, 1, 2, 3, 0, 1], 60)
	t.that(ok, "M1-1 polygon boundary fixture starts")
	if not ok:
		return
	var field = _main.runtime.battlefield
	var pool = _main.runtime.bullet_pool
	_main._clear_bullets()
	var map_size: float = field.map_pixel_size()
	var center: Vector2 = Vector2.ONE * (map_size * 0.5)
	var ap: float = MapDefinition.apothem("hexagon_6") * map_size * 0.5
	var normals: Array = MapDefinition.edge_normals("hexagon_6")
	for side in range(6):
		var normal: Vector2 = normals[side]
		var start_local: Vector2 = center + normal * (ap * 0.86)
		var bullet = pool.spawn_bullet(side, field.to_global(start_local), normal, field, {}, 1)
		bullet.spawn_frame = -1
		var speed_before: float = bullet.speed
		var stayed_inside: bool = true
		var reflected: bool = false
		for step in range(40):
			if not bullet.is_active:
				break
			bullet.step_tick(1.0 / 60.0)
			var lp: Vector2 = field.to_local(bullet.global_position)
			if not field.contains_local_point(lp, 0.0):
				stayed_inside = false
			if bullet.direction.dot(normal) <= 0.0:
				reflected = true
				break
		for step in range(6):
			if not bullet.is_active:
				break
			bullet.step_tick(1.0 / 60.0)
			var lp2: Vector2 = field.to_local(bullet.global_position)
			if not field.contains_local_point(lp2, 0.0):
				stayed_inside = false
		t.that(stayed_inside, "M1-1 bullet stays inside hexagon on side %d" % side)
		t.that(reflected and bullet.direction.dot(normal) <= 0.05, "M1-1 bullet reflects inward on side %d" % side)
		t.that(is_equal_approx(bullet.speed, speed_before), "M1-1 polygon bounce preserves speed on side %d" % side)
		bullet.is_active = false
	_main._clear_bullets()
	# Excluded cells cannot be claimed/captured; territory uses effective area.
	var excluded: Vector2i = _find_excluded_cell(field)
	t.that(excluded.x >= 0, "M1-1 finds an excluded hex corner cell")
	t.eq(field.apply_bullet(excluded, 0), "OUTSIDE", "M1-1 bullets cannot claim excluded cells")
	t.eq(field.claim_cell(excluded, 0), 0, "M1-1 claims reject excluded cells")
	t.eq(int(field.owners[excluded.x][excluded.y]), MapDefinition.CELL_EXCLUDED, "M1-1 excluded cell stays unowned")
	t.eq(field.owner_at(excluded), -1, "M1-1 excluded owner_at is -1")
	var snapshot = _main.battle_snapshot()
	t.eq(snapshot.faction_count(), 6, "M1-1 snapshot carries six factions")
	t.eq(int(snapshot.total_cells), 2340, "M1-1 snapshot uses effective area")
	var snap5: Dictionary = snapshot.faction(5)
	t.that(absf(float(snap5.get("territory_ratio", 0.0)) - float(snap5.get("territory_cells", 0)) / 2340.0) < 0.0001, "M1-1 snapshot territory ratio uses effective area")
	var occ: Dictionary = WinConditionEvaluatorScript.evaluate_occupation({0: 100, 1: 100, 2: 100, 3: 100, 4: 100, 5: 1500}, 2340, 60, 6)
	t.that(bool(occ.get("ended", false)) and int(occ.get("winner", -1)) == 5, "M1-1 occupation win recognizes faction 5")
	# Construction & local gravity obey polygon bounds.
	t.that(not _main._construction_site_issue(0, excluded).is_empty(), "M1-1 construction rejects excluded cell")
	var build_cell: Vector2i = _main._find_default_construction_cell(0)
	t.that(build_cell.x >= 0 and field.is_effective_cell(build_cell), "M1-1 default construction site is inside effective hex")
	_grant_reserve(4, 120)
	var corner_local := Vector2(2.0, 2.0)
	t.that(not field.contains_local_point(corner_local, 0.0), "M1-1 corner is outside hexagon")
	var bad_gravity: Dictionary = _main.activate_local_gravity(4, corner_local, int(FactionAIState.Controller.HUMAN))
	t.eq(str(bad_gravity.get("reason", "")), "position", "M1-1 local gravity rejects outside-polygon position")
	t.eq(int(_main._active_reserve_economy().balance(4)), 120, "M1-1 rejected outside gravity charges no reserve")
	var good_gravity: Dictionary = _main.activate_local_gravity(4, center, int(FactionAIState.Controller.HUMAN))
	t.that(bool(good_gravity.get("ok", false)), "M1-1 local gravity activates at hex center for faction 4")
	# Lucky blast candidate list excludes invalid cells.
	var candidates: Array = _main._lucky_blast_candidates(5)
	t.gt(candidates.size(), 0, "M1-1 lucky blast has valid candidates")
	t.that(not candidates.has(excluded), "M1-1 lucky blast excludes invalid cells")


func _test_hex_six_faction_actions(t: TestAssert) -> void:
	var controllers: Array = [1, 1, 1, 1, 1, 1]
	var personalities: Array = [0, 1, 2, 3, 0, 1]
	var ok: bool = await _start_hex("lab", 0, controllers, personalities, 60)
	t.that(ok, "M1-1 six-faction actions fixture starts")
	if not ok:
		return
	var runtime = _main.runtime
	var field = runtime.battlefield
	# Diplomacy in a six-faction match (existing dynamic D1 data layer).
	var terms: Dictionary = _main.get_diplomacy_proposal_terms(4, 5)
	t.that(bool(terms.get("ok", false)), "M1-1 faction 4 can propose alliance terms to faction 5")
	var proposal: Dictionary = _main.propose_alliance(4, 5, int(FactionAIState.Controller.HUMAN))
	t.that(bool(proposal.get("ok", false)), "M1-1 alliance proposal between factions 4 and 5")
	var accept: Dictionary = _main.respond_alliance(4, 5, true, int(FactionAIState.Controller.HUMAN))
	t.that(bool(accept.get("ok", false)), "M1-1 alliance accept between factions 4 and 5")
	t.that(runtime.diplomacy.are_allies(4, 5), "M1-1 factions 4 and 5 are allied")
	for f in range(6):
		_grant_reserve(f, 220)
		var balls_before: int = runtime.chambers[f].balls.size()
		t.that(_main.set_development_mode(f, int(DevelopmentState.Mode.RESERVE), int(FactionAIState.Controller.HUMAN)), "M1-1 faction %d enters RESERVE" % f)
		t.that(_main._buy_add_ball(f, int(FactionAIState.Controller.HUMAN)), "M1-1 faction %d buys control ball" % f)
		t.eq(runtime.chambers[f].balls.size(), balls_before + 1, "M1-1 faction %d ball count increments" % f)
		t.that(_main._buy_lucky_blast(f, int(FactionAIState.Controller.HUMAN)) >= 0, "M1-1 faction %d lucky blast entry works" % f)
		t.that(_main.set_development_mode(f, int(DevelopmentState.Mode.PRODUCTION), int(FactionAIState.Controller.HUMAN)), "M1-1 faction %d returns to PRODUCTION" % f)
		# Fire flood shared entry for all six factions.
		runtime.fire_system.add(f, 120)
		var flood: Dictionary = _main._request_fire_flood(f, int(FactionAIState.Controller.HUMAN))
		t.that(bool(flood.get("ok", false)), "M1-1 faction %d starts fire flood" % f)
		if bool(flood.get("ok", false)):
			runtime.fire_system.cancel_flood(f)
		# Turret upgrade via materials.
		_grant_materials(f, 120)
		var entity_id: int = f + 1
		var upgrade: Dictionary = _main.upgrade_turret(entity_id, f, int(FactionAIState.Controller.HUMAN))
		t.that(bool(upgrade.get("ok", false)), "M1-1 faction %d upgrades primary turret: %s" % [f, str(upgrade.get("reason", ""))])
		# Local gravity shared entry for all six factions.
		var gravity: Dictionary = _main.activate_local_gravity(f, Vector2.ONE * (field.map_pixel_size() * 0.5), int(FactionAIState.Controller.HUMAN))
		t.that(bool(gravity.get("ok", false)), "M1-1 faction %d activates local gravity" % f)
		if bool(gravity.get("ok", false)):
			runtime.local_gravity.cancel_for_faction(f)
	# Construction for all six factions: auxiliaries use IDs 7..12.
	for f in range(6):
		_grant_materials(f, 50)
		t.that(_main.set_development_mode(f, int(DevelopmentState.Mode.CONSTRUCTION), int(FactionAIState.Controller.HUMAN)), "M1-1 faction %d enters CONSTRUCTION" % f)
		_main._begin_construction_placement(f, int(FactionAIState.Controller.HUMAN))
		t.eq(int(_main._construction_faction), f, "M1-1 faction %d enters construction placement" % f)
		var cell: Vector2i = _main._find_default_construction_cell(f)
		t.that(cell.x >= 0 and field.is_effective_cell(cell), "M1-1 faction %d finds legal hex build cell" % f)
		if cell.x >= 0:
			t.that(_main._try_build_auxiliary(f, cell, int(FactionAIState.Controller.HUMAN)), "M1-1 faction %d builds auxiliary" % f)
			var aux_id: int = int(runtime.development.auxiliary_id(f))
			t.eq(aux_id, 7 + f, "M1-1 faction %d auxiliary uses dynamic ID %d" % [f, 7 + f])
	t.eq(runtime.combat_turrets.size(), 12, "M1-1 six primaries plus six auxiliaries")
	# Save with 12 entities validates and restores.
	_main.match_tick = maxi(int(_main.match_tick), 30)
	_main.game_elapsed_time = maxf(float(_main.game_elapsed_time), 0.5)
	runtime.telemetry.tick = _main.match_tick
	var saved: Dictionary = _main._save_game_progress()
	t.that(bool(saved.get("ok", false)), "M1-1 12-entity hex save succeeds")
	var save_path: String = _main._get_save_path(SLOT)
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(save_path)
	var payload: Dictionary = (read_result.get("data", {}) as Dictionary).duplicate(true)
	var validate: Dictionary = SaveGameCodec.validate_save_data(payload)
	t.that(not validate.has("_invalid_reason"), "M1-1 12-entity save validates: %s" % str(validate.get("_invalid_reason", "")))
	_main._continue_saved_game()
	await _wait_restore()
	await process_frame
	t.eq(_main.runtime.combat_turrets.size(), 12, "M1-1 restore keeps 12 entities")
	t.eq(_main.runtime.faction_count, 6, "M1-1 restore keeps six factions with auxiliaries")
	SaveFlowController._remove_if_exists(save_path)


func _test_hex_setup_ui(t: TestAssert) -> void:
	await _dispose_async(_main)
	_main = null
	_main = MainScene.new()
	_main.name = "Hexagon6_Setup"
	_main.selected_grid_size = 40
	_main.selected_palette_name = "blue"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = SLOT
	get_root().add_child(_main)
	await process_frame
	_main._show_formal_setup()
	await process_frame
	var panel = _main._formal_setup_panel
	t.that(panel != null, "M1-1 setup panel opens")
	if panel == null:
		return
	t.eq(panel._map_option.item_count, 7, "M1-1 setup lists seven formal maps")
	var hex_index: int = panel._map_ids.find(MapRules.HEXAGON_6)
	t.that(hex_index >= 0, "M1-1 setup includes hexagon_6")
	panel._map_option.select(hex_index)
	panel._on_map_selected(hex_index)
	await process_frame
	t.eq(panel._faction_option.item_count, 6, "M1-1 setup command faction option has six factions")
	t.eq(panel._controller_options.size(), 6, "M1-1 setup lab has six controller rows")
	t.eq(panel._personality_options.size(), 6, "M1-1 setup lab has six personality rows")
	t.eq(panel._grid_option.get_selected_id(), 60, "M1-1 setup defaults hexagon to 60x60")
	t.eq(panel._grid_option.item_count, 2, "M1-1 setup offers 60 default and 40 compact")
	t.eq(panel._map_preview.map_id, MapRules.HEXAGON_6, "M1-1 setup preview shows hexagon")
	t.eq(panel._map_preview.grid_size, 60, "M1-1 setup preview uses 60 grid")
	# Start through the real setup panel (spectate mode, no save file conflict).
	panel._mode_option.select(0)
	panel._refresh_visibility()
	panel._seed_edit.text = str(SEED)
	panel._slot_option.select(SLOT - 1)
	SaveFlowController._remove_if_exists(_main._get_save_path(SLOT))
	panel._on_start()
	await process_frame
	t.that(_main.runtime.formal_mode and _main.runtime.map_id == MapRules.HEXAGON_6, "M1-1 setup start launches hexagon formal match")
	t.eq(_main.runtime.faction_count, 6, "M1-1 setup launch has six factions")
	t.eq(_main.runtime.turrets.size(), 6, "M1-1 setup launch creates six turrets")
	SaveFlowController._remove_if_exists(_main._get_save_path(SLOT))


func _test_hex_industrialization_event(t: TestAssert) -> void:
	await _dispose_async(_main)
	_main = null
	_main = MainScene.new()
	_main.name = "Hexagon6_Event"
	_main.selected_grid_size = 60
	_main.selected_palette_name = "blue"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = SLOT
	get_root().add_child(_main)
	await process_frame
	SaveFlowController._remove_if_exists(_main._get_save_path(SLOT))
	var controllers: Array = [2, 2, 2, 2, 2, 2]
	var personalities: Array = [0, 1, 2, 3, 0, 1]
	var cfg: Dictionary = FormalMatchConfigScript.make(
		"spectate", -1, controllers, personalities, SEED, 60,
		"elimination", 15, 0, 2, SLOT, true,
		MapRules.HEXAGON_6, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_DYNAMIC, FormalMatchConfigScript.EVENT_INDUSTRIALIZATION,
		FormalMatchConfigScript.EVENT_VERSION_INDUSTRIALIZATION,
		FormalMatchConfigScript.INDUSTRIALIZATION_PREVIEW_TICK,
		FormalMatchConfigScript.INDUSTRIALIZATION_APPLY_TICK, 0
	)
	var started: bool = _main.start_formal_match(cfg)
	t.that(started, "M1-1 dynamic industrialization hex match starts")
	if not started:
		return
	await process_frame
	var phase = _main.runtime.phase_event
	t.that(phase != null and phase.is_enabled(), "M1-1 hex industrialization event armed")
	phase.tick(FormalMatchConfigScript.INDUSTRIALIZATION_PREVIEW_TICK)
	t.that(phase.is_announced() and not phase.is_triggered(), "M1-1 hex industrialization preview announces")
	phase.tick(FormalMatchConfigScript.INDUSTRIALIZATION_APPLY_TICK)
	t.that(phase.is_triggered(), "M1-1 hex industrialization applies")
	var records = _main.runtime.phase_event.export_state().get("factions", {})
	t.eq((records as Dictionary).size(), 6, "M1-1 industrialization records all six factions")
	for f in range(6):
		t.that(records.has(str(f)), "M1-1 industrialization record includes faction %d" % f)
		var status: String = str(records[str(f)].get("status", ""))
		t.that(status in ["added", "pending", "queued", "delivered"], "M1-1 faction %d receives industrialization reward (%s)" % [f, status])
	_main.match_tick = FormalMatchConfigScript.INDUSTRIALIZATION_APPLY_TICK
	_main.game_elapsed_time = float(_main.match_tick) / 60.0
	var fresh_tel = BattleTelemetryScript.new()
	fresh_tel.begin_at(_main.match_tick, 6)
	_main.runtime.telemetry = fresh_tel
	var saved: Dictionary = _main._save_game_progress()
	t.that(bool(saved.get("ok", false)), "M1-1 hex event save succeeds")
	var save_path: String = _main._get_save_path(SLOT)
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(save_path)
	var payload: Dictionary = (read_result.get("data", {}) as Dictionary).duplicate(true)
	var validate: Dictionary = SaveGameCodec.validate_save_data(payload)
	t.that(not validate.has("_invalid_reason"), "M1-1 hex industrialization save validates: %s" % str(validate.get("_invalid_reason", "")))
	SaveFlowController._remove_if_exists(save_path)
