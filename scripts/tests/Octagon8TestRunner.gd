extends SceneTree

# M1-2 playable eight-faction regular octagon map: formal entry, dynamic runtime
# (AI/economy/fire/turrets/chambers/UI/save/restore), continuous 45-degree
# rotational symmetry, eight-side polygon bounce, effective-area territory,
# sixteen auxiliary entities (IDs 9..16), diplomacy/betrayal/elimination/final
# two forced dissolution, 60/40 sizes, setup UI and industrialization event.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
const SaveGameCodec = preload("res://scripts/SaveGameCodec.gd")
const ReserveEconomyScript = preload("res://scripts/ReserveEconomy.gd")
const WinConditionEvaluatorScript = preload("res://scripts/WinConditionEvaluator.gd")
const BattleTelemetryScript = preload("res://scripts/BattleTelemetry.gd")

const SEED: int = 20202
const SLOT: int = 5
const OCT: String = MapRules.OCTAGON_8
const SHAPE: String = "octagon_8"

var _main: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[Octagon8Test] eight-faction runtime, octagon boundary, effective area, actions, diplomacy, save, UI")
	await _test_oct_entry_runtime_and_save(t)
	await _test_oct_compact_and_config(t)
	await _test_oct_polygon_boundary_and_range(t)
	await _test_oct_eight_faction_actions(t)
	await _test_oct_endgame_forced_dissolve(t)
	await _test_oct_setup_ui(t)
	await _test_oct_industrialization_event(t)
	await _dispose_async(_main)
	_main = null
	t.report("Octagon8Test")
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


func _config(play_mode: String, human_faction: int, controllers: Array, personalities: Array, grid: int = 60, map_id: String = OCT, rule: String = FormalMatchConfigScript.RULE_STANDARD, event_id: String = "") -> Dictionary:
	return FormalMatchConfigScript.make(
		play_mode, human_faction, controllers, personalities, SEED, grid,
		"elimination", 15, 0, 2, SLOT, true,
		map_id, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		rule, event_id, 0, 0, 0, 0
	)


func _start_oct(play_mode: String, human_faction: int, controllers: Array, personalities: Array, grid: int = 60) -> bool:
	await _dispose_async(_main)
	_main = null
	_main = MainScene.new()
	_main.name = "Octagon8_Main"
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


func _find_owned_cell(faction_id: int) -> Vector2i:
	var bf = _main.runtime.battlefield
	for x in range(bf.grid_size):
		for y in range(bf.grid_size):
			if int(bf.owners[x][y]) == faction_id:
				return Vector2i(x, y)
	return Vector2i(-1, -1)


func _kill_faction(faction_id: int) -> void:
	for entity_id in _main.runtime.turret_roster.live_ids(faction_id):
		var turret = _main.runtime.turret_roster.entity(entity_id)
		if turret != null and is_instance_valid(turret):
			turret.take_damage(99999)


func _war_review_phase_count(phase: String) -> int:
	if _main.runtime.war_review == null:
		return 0
	var count: int = 0
	var records = _main.runtime.war_review.export_state().get("records", [])
	for entry in records:
		var payload: Dictionary = entry.get("payload", {})
		if str(payload.get("phase", "")) == phase:
			count += 1
	return count


func _test_oct_entry_runtime_and_save(t: TestAssert) -> void:
	var controllers: Array = [2, 2, 2, 2, 2, 2, 2, 2]
	var personalities: Array = [0, 1, 2, 3, 0, 1, 2, 3]
	var ok: bool = await _start_oct("spectate", -1, controllers, personalities, 60)
	t.that(ok, "M1-2 octagon 60x60 formal spectate starts")
	if not ok:
		return
	var runtime = _main.runtime
	var field = runtime.battlefield
	t.eq(str(runtime.map_id), OCT, "M1-2 runtime map identity octagon_8")
	t.eq(int(runtime.faction_count), 8, "M1-2 runtime declares eight factions")
	t.eq(str(runtime.map_shape_id), SHAPE, "M1-2 runtime carries octagon shape")
	t.eq(int(field.faction_count), 8, "M1-2 battlefield has eight factions")
	t.eq(int(field.total_cells()), MapDefinition.mask_cell_count(SHAPE, 60), "M1-2 total cells is effective octagon area")
	t.eq(int(field.total_cells()), 2988, "M1-2 60x60 octagon effective area is 2988 cells")
	var counts: Dictionary = field.count_cells_by_team()
	var lo: int = 999999
	var hi: int = 0
	var total: int = 0
	for f in range(8):
		var c: int = int(counts.get(f, 0))
		lo = mini(lo, c)
		hi = maxi(hi, c)
		total += c
		t.gt(c, 0, "M1-2 faction %d receives initial territory" % f)
	t.that(hi - lo <= 1, "M1-2 60x60 initial territory balanced within 1 (min %d max %d)" % [lo, hi])
	t.eq(total, 2988, "M1-2 initial territory covers effective area")
	var mask: Array = field.effective_mask
	for f in range(8):
		t.that(MapDefinition.faction_connected(field.owners, mask, 60, f), "M1-2 60x60 faction %d starts connected" % f)
	t.that(MapDefinition.spawn_ownership_ok(SHAPE, 60, 8, field.owners), "M1-2 60x60 spawn cells belong to matching factions")
	var excluded_ok: bool = true
	for x in range(field.grid_size):
		for y in range(field.grid_size):
			if not field.is_effective_cell(Vector2i(x, y)):
				if int(field.owners[x][y]) != MapDefinition.CELL_EXCLUDED:
					excluded_ok = false
	t.that(excluded_ok, "M1-2 excluded octagon cells are not owned or neutral")
	t.that(field.is_neutral_cell(Vector2i(-1, -1)) == false, "M1-2 out-of-map cell is never neutral")
	t.eq(field.neutral_owner_id(), 8, "M1-2 eight-faction neutral sentinel is 8, never faction 4/7")
	# Faction id 7 is a real player, not a sentinel/error.
	var cell7: Vector2i = _find_owned_cell(7)
	t.that(cell7.x >= 0, "M1-2 faction 7 owns territory")
	t.eq(field.owner_at(cell7), 7, "M1-2 faction 7 owner lookup intact")
	t.that(not field.is_neutral_cell(cell7), "M1-2 faction 7 territory is not neutral")
	var faction7_color: Color = GameConfig.faction_color(7)
	var faction6_color: Color = GameConfig.faction_color(6)
	var faction4_color: Color = GameConfig.faction_color(4)
	t.that(faction7_color != faction6_color and faction7_color != faction4_color, "M1-2 faction 7 pink is distinct from orange/purple")
	t.eq(GameConfig.faction_nickname(7), "\u5c0f\u7c89", "M1-2 faction 7 has the pink nickname")
	t.eq(runtime.turrets.size(), 8, "M1-2 eight primary turrets created")
	t.eq(runtime.chambers.size(), 8, "M1-2 eight control chambers created")
	t.eq(runtime.combat_turrets.size(), 8, "M1-2 eight combat entities created")
	t.eq(runtime.turret_roster.live_factions(), [0, 1, 2, 3, 4, 5, 6, 7], "M1-2 roster knows all eight live factions")
	t.eq(runtime.development.construction.max_auxiliary_id, 16, "M1-2 auxiliary slot capacity is 16")
	# Continuous spawn symmetry (45 degree rotation) and inside-polygon placement.
	var map_size: float = field.map_pixel_size()
	var spawn_points: Array = MapDefinition.edge_midpoints_local(SHAPE, map_size, 0.08)
	var center: Vector2 = Vector2.ONE * (map_size * 0.5)
	for f in range(8):
		var turret = runtime.turrets.get(f)
		var local_pos: Vector2 = field.to_local(turret.global_position)
		t.that(local_pos.distance_to(spawn_points[f]) <= 0.05, "M1-2 faction %d turret on its edge-midpoint spawn" % f)
		t.that(field.contains_local_point(local_pos, 0.0), "M1-2 faction %d turret inside octagon" % f)
		t.that(local_pos.distance_to(center) > 1.0, "M1-2 faction %d turret starts at the perimeter" % f)
		var rotated: Vector2 = MapDefinition.rotate_point_around_center(spawn_points[f], center, TAU / 8.0)
		t.that(rotated.distance_to(spawn_points[(f + 1) % 8]) <= 0.05, "M1-2 spawn %d rotates 45 degrees symmetrically" % f)
	t.eq(int(runtime.fire_system.inventory.size()), 8, "M1-2 fire system has eight faction accounts")
	t.eq(int(runtime.telemetry.faction_count), 8, "M1-2 telemetry tracks eight factions")
	t.eq(int(runtime.ai_state.faction_count), 8, "M1-2 AI state tracks eight factions")
	t.eq(int(runtime.diplomacy.faction_count), 8, "M1-2 diplomacy tracks eight factions")
	t.eq(int(runtime.local_gravity.faction_count), 8, "M1-2 local gravity tracks eight factions")
	# HUD/panel dynamic eight-faction widgets and layout geometry.
	var segments: Dictionary = _main._ui_runtime_ref("top_bar_segments", {})
	t.eq(segments.size(), 8, "M1-2 top bar has eight faction cards")
	var bar: Control = _main._hud_ref("ui_canvas").get_node("TopPanel/BarBG/BarInner")
	var card_right_max: float = 0.0
	for f in range(8):
		var seg_card: Control = segments.get(f, null) as Control
		t.that(seg_card != null and is_instance_valid(seg_card), "M1-2 top bar card %d exists" % f)
		if seg_card != null:
			t.that(seg_card.size.x > 60.0, "M1-2 top bar card %d keeps readable width (%.1f)" % [f, seg_card.size.x])
			card_right_max = maxf(card_right_max, seg_card.position.x + seg_card.size.x)
	t.that(card_right_max <= bar.size.x + 0.5, "M1-2 eight top bar cards fit inside the bar")
	var panel = _main.game_layer.get_node_or_null("FormalMatchPanel")
	t.that(panel != null, "M1-2 formal panel exists")
	if panel != null:
		t.eq((panel.get("_info_labels") as Array).size(), 8, "M1-2 panel has eight faction info rows")
		t.eq((panel.get("_observer_buttons") as Array).size(), 8, "M1-2 panel has eight observer buttons")
		t.eq((panel.get("_gravity_buttons") as Array).size(), 8, "M1-2 panel has eight gravity buttons")
		t.eq((panel.get("_mode_buttons") as Array).size(), 8, "M1-2 panel has eight mode button rows")
		t.eq((panel.get("_upgrade_primary_buttons") as Array).size(), 8, "M1-2 panel has eight primary upgrade buttons")
		t.eq((panel.get("_upgrade_aux_buttons") as Array).size(), 8, "M1-2 panel has eight auxiliary upgrade buttons")
		panel._refresh()
		var info7: String = str((panel.get("_info_labels") as Array)[7].text)
		t.that(not info7.is_empty(), "M1-2 panel renders faction 7 info")
		var view_size: Vector2 = _main._view_size
		var panel_box: Control = panel.get_child(0) as Control
		t.that(panel_box != null, "M1-2 formal panel has a panel container child")
		if panel_box != null:
			t.that(panel_box.position.x >= 0.0 and panel_box.position.x + panel_box.size.x <= view_size.x + 1.0,
				"M1-2 formal panel stays inside viewport (%.1f..%.1f of %.0f)" % [panel_box.position.x, panel_box.position.x + panel_box.size.x, view_size.x])
			t.that(panel_box.position.y >= 0.0 and panel_box.position.y + panel_box.size.y <= view_size.y + 1.0,
				"M1-2 formal panel stays vertically inside viewport (%.1f..%.1f of %.0f)" % [panel_box.position.y, panel_box.position.y + panel_box.size.y, view_size.y])
			t.that(panel_box.size.x <= view_size.x - 32.0, "M1-2 formal panel has room inside viewport margins (%.1f)" % panel_box.size.x)
			# Every operation row must stay reachable inside the panel box.
			var box_v: Node = panel_box.get_child(0) as Node
			var rows_fit: bool = true
			for bi in range(box_v.get_child_count()):
				var bc: Control = box_v.get_child(bi) as Control
				if bc != null and bc.get_combined_minimum_size().x > panel_box.get_child(0).size.x + 0.5:
					rows_fit = false
			t.that(rows_fit, "M1-2 formal panel operation rows fit inside the panel")
	# Board layout consistency: rendered chamber scale must be the computed
	# 8-player compact scale, with no overlapping/off-screen chamber rectangles.
	var board_layout: Dictionary = _main._board_layout
	var layout_scale: float = float(board_layout.get("chamber_scale", 0.0))
	t.that(layout_scale > 0.0 and layout_scale <= 0.54, "M1-2 layout exposes computed compact chamber scale (%.2f)" % layout_scale)
	t.that(is_equal_approx(float(_main.chamber_scale), layout_scale), "M1-2 builder uses computed chamber scale, not classic profile scale")
	var board_space: Vector2 = board_layout.get("viewport_size", Vector2(1280, 720))
	var chamber_rects: Array = []
	for f in range(8):
		var chamber = runtime.chambers.get(f)
		t.that(chamber != null and is_instance_valid(chamber), "M1-2 chamber %d exists" % f)
		if chamber == null:
			continue
		t.that(is_equal_approx(chamber.scale.x, layout_scale), "M1-2 chamber %d uses layout scale" % f)
		var ch_size: Vector2 = chamber.chamber_size * chamber.scale
		var ch_rect := Rect2(chamber.position, ch_size)
		t.that(ch_rect.position.x >= -0.5 and ch_rect.position.y >= 58.0, "M1-2 chamber %d starts inside board bounds" % f)
		t.that(ch_rect.position.x + ch_rect.size.x <= board_space.x + 0.5, "M1-2 chamber %d stays horizontally on screen" % f)
		t.that(ch_rect.position.y + ch_rect.size.y <= board_space.y + 0.5, "M1-2 chamber %d stays vertically on screen" % f)
		for other in chamber_rects:
			t.that(not ch_rect.intersects(other), "M1-2 chamber %d does not overlap another chamber" % f)
		chamber_rects.append(ch_rect)
	# AI 8-faction natural run: every faction decides and produces fire.
	# Bounded wait (up to 1800 physics frames = 30 s simulated) because economic
	# personalities may hold a control ball near the chamber max-stay window.
	for i in range(1800):
		await physics_frame
		var all_produced: bool = true
		for f in range(8):
			if int(runtime.telemetry.production_shots(f)) <= 0 \
				or int(runtime.ai_state.last_decision_tick[f]) < 0:
				all_produced = false
				break
		if all_produced:
			break
	t.that(not _main.is_game_over, "M1-2 eight-AI match runs naturally")
	for f in range(8):
		t.that(int(runtime.ai_state.last_decision_tick[f]) >= 0, "M1-2 AI decides for faction %d" % f)
		t.gt(int(runtime.telemetry.production_shots(f)), 0, "M1-2 faction %d produced logical fire" % f)
		t.that(runtime.chambers.has(f) and runtime.turrets.has(f), "M1-2 faction %d still has turret/chamber" % f)
	# Save / validate / restore at a non-AI-decision tick phase so the restore
	# barrier's first frame cannot coincide with a scheduled AI decision round.
	var phase_guard: int = 0
	while int(_main.match_tick) % 60 != 10 and phase_guard < 80:
		phase_guard += 1
		await physics_frame
	_main.match_tick = maxi(int(_main.match_tick), 30)
	_main.game_elapsed_time = maxf(float(_main.game_elapsed_time), 0.5)
	runtime.telemetry.tick = _main.match_tick
	var saved: Dictionary = _main._save_game_progress()
	t.that(bool(saved.get("ok", false)), "M1-2 octagon save succeeds")
	var save_path: String = _main._get_save_path(SLOT)
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(save_path)
	var payload: Dictionary = (read_result.get("data", {}) as Dictionary).duplicate(true)
	var validate: Dictionary = SaveGameCodec.validate_save_data(payload)
	t.that(not validate.has("_invalid_reason"), "M1-2 octagon save validates: %s" % str(validate.get("_invalid_reason", "")))
	t.eq((payload.get("factions", []) as Array).size(), 8, "M1-2 save carries eight faction rows")
	# Neutral sentinel 8 is not a legal owner on an 8-faction classic-territory
	# map, while faction 4/7 owners are real players (the clean save above
	# validates with faction 7 territory and no neutral cells).
	var bad_owners_payload: Dictionary = payload.duplicate(true)
	var raw_owners = bad_owners_payload.get("owners", [])
	var mutated_owner: bool = false
	if raw_owners is Array:
		for mx in range(int(bad_owners_payload.get("grid_size", 0))):
			for my in range(int(bad_owners_payload.get("grid_size", 0))):
				if field.is_effective_cell(Vector2i(mx, my)):
					raw_owners[mx][my] = 8
					mutated_owner = true
					break
			if mutated_owner:
				break
	var bad_owner_validate: Dictionary = SaveGameCodec.validate_save_data(bad_owners_payload)
	t.that(mutated_owner and bad_owner_validate.has("_invalid_reason"), "M1-2 octagon save rejects neutral sentinel 8 as owner")
	var owners_before: String = JSON.stringify(field.owners)
	var counts_before: Dictionary = field.count_cells_by_team()
	var inv_before: Array = runtime.fire_system.inventory.duplicate()
	var ai_before: Dictionary = runtime.ai_state.export_state().duplicate(true)
	_main._continue_saved_game()
	await _wait_restore()
	# Compare the restored state at the restore boundary itself, before any
	# further live-bullet step (new matches now carry 32 starting fire).
	runtime = _main.runtime
	field = runtime.battlefield
	t.that(runtime.formal_mode, "M1-2 restore keeps formal mode")
	t.eq(str(runtime.map_id), OCT, "M1-2 restore keeps octagon identity")
	t.eq(int(runtime.faction_count), 8, "M1-2 restore keeps eight factions")
	t.eq(runtime.turrets.size(), 8, "M1-2 restore keeps eight turrets")
	t.eq(runtime.chambers.size(), 8, "M1-2 restore keeps eight chambers")
	t.eq(runtime.combat_turrets.size(), 8, "M1-2 restore keeps eight combat entities")
	t.eq(int(field.total_cells()), 2988, "M1-2 restore keeps effective octagon area")
	# Restored live shells may resolve a few cells while the restore barrier
	# lifts; require the saved grid to be restored with only that small drift,
	# not reset/re-rolled (new octagon matches carry 32 starting fire).
	var before_owners = JSON.parse_string(owners_before)
	var owner_diffs: int = 0
	if before_owners is Array:
		for ox in range(field.grid_size):
			for oy in range(field.grid_size):
				if int((before_owners as Array)[ox][oy]) != int(field.owners[ox][oy]):
					owner_diffs += 1
	t.that(owner_diffs <= 24, "M1-2 restore keeps owners grid with live-bullet drift <=24 (%d)" % owner_diffs)
	var after_counts: Dictionary = field.count_cells_by_team()
	var territory_drift: int = 0
	for f in range(8):
		territory_drift += absi(int(after_counts.get(f, 0)) - int(counts_before.get(f, 0)))
	t.that(territory_drift <= 24, "M1-2 restore keeps territory counts within live-bullet drift (%d)" % territory_drift)
	# Classic/octagon new matches now start with 32 silent fire; after restore
	# live turrets may consume a few points while the restore queue settles.
	# Require continuity (never reset to 32 or re-granted) within that small
	# live-fire window instead of a frozen zero inventory.
	var restored_inventory_ok: bool = true
	for f in range(8):
		var before_f: int = int(inv_before[f])
		var after_f: int = int(runtime.fire_system.inventory[f])
		if after_f > before_f or after_f < maxi(0, before_f - 12):
			restored_inventory_ok = false
	t.that(restored_inventory_ok, "M1-2 restore keeps fire inventories continuous (no reset/re-grant)")
	t.eq(str(runtime.ai_state.export_state()), str(ai_before), "M1-2 restore keeps AI state")
	t.eq((_main._ui_runtime_ref("top_bar_segments", {}) as Dictionary).size(), 8, "M1-2 restore rebuilds eight top-bar cards")
	# M1-3 T0: formal mode subtitle text follows the map faction count.
	var sub_spectate8: String = str(_main._formal_banner_subtitle(_config("spectate", -1, controllers, personalities, 60)))
	t.that(sub_spectate8.contains("8 阵营") and not sub_spectate8.contains("四阵营"),
		"M1-2 formal spectate subtitle names eight factions")
	var cmd_controllers8: Array = [1, 2, 2, 2, 2, 2, 2, 2]
	var sub_command8: String = str(_main._formal_banner_subtitle(_config("command", 0, cmd_controllers8, personalities, 60)))
	t.that(sub_command8.contains("其余 7 个阵营") and not sub_command8.contains("其余三个阵营"),
		"M1-2 formal command subtitle names seven AI factions")
	var restored_panel = _main.game_layer.get_node_or_null("FormalMatchPanel")
	t.that(restored_panel != null and (restored_panel.get("_info_labels") as Array).size() == 8, "M1-2 restore rebuilds eight-row panel")
	SaveFlowController._remove_if_exists(save_path)


func _test_oct_compact_and_config(t: TestAssert) -> void:
	var controllers: Array = [2, 2, 2, 2, 2, 2, 2, 2]
	var personalities: Array = [0, 1, 2, 3, 0, 1, 2, 3]
	var bad30: Dictionary = _config("spectate", -1, controllers, personalities, 30)
	t.that(not bool(FormalMatchConfigScript.validate(bad30).get("ok", true)), "M1-2 octagon rejects unsupported grid 30")
	var ok40: bool = await _start_oct("spectate", -1, controllers, personalities, 40)
	t.that(ok40, "M1-2 octagon compact 40x40 starts")
	if ok40:
		var field = _main.runtime.battlefield
		t.eq(int(field.total_cells()), MapDefinition.mask_cell_count(SHAPE, 40), "M1-2 compact total is effective mask count")
		t.eq(int(field.total_cells()), 1336, "M1-2 40x40 octagon effective area is 1336 cells")
		var counts: Dictionary = field.count_cells_by_team()
		var lo: int = 999999
		var hi: int = 0
		var total: int = 0
		for f in range(8):
			var c: int = int(counts.get(f, 0))
			lo = mini(lo, c)
			hi = maxi(hi, c)
			total += c
		t.that(hi - lo <= 1, "M1-2 compact territory balanced within 1 (min %d max %d)" % [lo, hi])
		t.eq(total, 1336, "M1-2 compact counts cover effective area")
		t.eq(_main.runtime.turrets.size(), 8, "M1-2 compact has eight turrets")
		t.eq(_main.runtime.chambers.size(), 8, "M1-2 compact has eight chambers")
		var mask: Array = field.effective_mask
		for f in range(8):
			t.that(MapDefinition.faction_connected(field.owners, mask, 40, f), "M1-2 40x40 faction %d starts connected" % f)
		t.that(MapDefinition.spawn_ownership_ok(SHAPE, 40, 8, field.owners), "M1-2 40x40 spawn cells belong to matching factions")
		# 45-degree continuous spawn rotation symmetry also holds on compact 40x40.
		var compact_map_size: float = field.map_pixel_size()
		var compact_spawns: Array = MapDefinition.edge_midpoints_local(SHAPE, compact_map_size, 0.08)
		var compact_center: Vector2 = Vector2.ONE * (compact_map_size * 0.5)
		var compact_sym_ok: bool = true
		for f in range(8):
			var turret_c = _main.runtime.turrets.get(f)
			var local_c: Vector2 = field.to_local(turret_c.global_position)
			if local_c.distance_to(compact_spawns[f]) > 0.05 or not field.contains_local_point(local_c, 0.0):
				compact_sym_ok = false
			var rotated_c: Vector2 = MapDefinition.rotate_point_around_center(compact_spawns[f], compact_center, TAU / 8.0)
			if rotated_c.distance_to(compact_spawns[(f + 1) % 8]) > 0.05:
				compact_sym_ok = false
		t.that(compact_sym_ok, "M1-2 40x40 spawns are inside octagon and rotate 45 degrees symmetrically")
	SaveFlowController._remove_if_exists(_main._get_save_path(SLOT))
	# Map-neutral industrialization is valid on octagon; geometry events stay classic-only.
	var dynamic_oct: Dictionary = FormalMatchConfigScript.make(
		"spectate", -1, controllers, personalities, SEED, 60,
		"elimination", 15, 0, 2, SLOT, true,
		OCT, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_DYNAMIC, FormalMatchConfigScript.EVENT_INDUSTRIALIZATION,
		FormalMatchConfigScript.EVENT_VERSION_INDUSTRIALIZATION,
		FormalMatchConfigScript.INDUSTRIALIZATION_PREVIEW_TICK,
		FormalMatchConfigScript.INDUSTRIALIZATION_APPLY_TICK, 0
	)
	t.that(bool(FormalMatchConfigScript.validate(dynamic_oct).get("ok", false)), "M1-2 industrialization event config validates on octagon")
	var central_oct: Dictionary = dynamic_oct.duplicate(true)
	central_oct["event_id"] = FormalMatchConfigScript.EVENT_CENTRAL_COLLAPSE
	central_oct["territory_rule"] = MapRules.TERRITORY_CLASSIC
	t.that(not bool(FormalMatchConfigScript.validate(central_oct).get("ok", true)), "M1-2 central collapse remains classic-only")
	var lens_oct: Dictionary = dynamic_oct.duplicate(true)
	lens_oct["event_id"] = FormalMatchConfigScript.EVENT_GRAVITY_LENS
	lens_oct["event_version"] = FormalMatchConfigScript.EVENT_VERSION_GRAVITY
	lens_oct["event_end_tick"] = FormalMatchConfigScript.GRAVITY_END_TICK
	t.that(not bool(FormalMatchConfigScript.validate(lens_oct).get("ok", true)), "M1-2 gravity lens remains classic-only")
	var neutral_oct: Dictionary = _config("spectate", -1, controllers, personalities, 60)
	neutral_oct["territory_rule"] = MapRules.TERRITORY_NEUTRAL_EXPERIMENT
	t.that(not bool(FormalMatchConfigScript.validate(neutral_oct).get("ok", true)), "M1-2 polygon map rejects neutral territory rule")
	# M1-4 four_nations is now implemented and formal-enabled; this runner keeps
	# checking that it no longer blocks the octagon/polygon rules.
	t.that(MapRules.is_formal_available(MapRules.FOUR_NATIONS), "M1-4 four_nations is formal-enabled")


func _test_oct_polygon_boundary_and_range(t: TestAssert) -> void:
	var ok: bool = await _start_oct("lab", 0, [1, 1, 1, 1, 1, 1, 1, 1], [0, 1, 2, 3, 0, 1, 2, 3], 60)
	t.that(ok, "M1-2 polygon boundary fixture starts")
	if not ok:
		return
	var field = _main.runtime.battlefield
	var pool = _main.runtime.bullet_pool
	_main._clear_bullets()
	var map_size: float = field.map_pixel_size()
	var center: Vector2 = Vector2.ONE * (map_size * 0.5)
	var ap: float = MapDefinition.apothem(SHAPE) * map_size * 0.5
	var normals: Array = MapDefinition.edge_normals(SHAPE)
	t.eq(normals.size(), 8, "M1-2 octagon has eight edge normals")
	for side in range(8):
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
		t.that(stayed_inside, "M1-2 bullet stays inside octagon on side %d" % side)
		t.that(reflected and bullet.direction.dot(normal) <= 0.05, "M1-2 bullet reflects inward on side %d" % side)
		t.that(is_equal_approx(bullet.speed, speed_before), "M1-2 polygon bounce preserves speed on side %d" % side)
		bullet.is_active = false
	# Corner sweep: every outward diagonal/corner ray stays inside over many steps.
	for corner in range(8):
		var angle: float = float(corner) * TAU / 8.0 + PI / 8.0
		var start_local2: Vector2 = center + Vector2.from_angle(angle) * (ap * 0.78)
		var ray = pool.spawn_bullet(0, field.to_global(start_local2), Vector2.from_angle(angle), field, {}, 1)
		ray.spawn_frame = -1
		var inside: bool = true
		for step in range(180):
			if not ray.is_active:
				break
			ray.step_tick(1.0 / 60.0)
			if not field.contains_local_point(field.to_local(ray.global_position), 0.0):
				inside = false
		t.that(inside, "M1-2 corner ray %d never leaves octagon" % corner)
		ray.is_active = false
	_main._clear_bullets()
	# Excluded cells cannot be claimed/captured; territory uses effective area.
	var excluded: Vector2i = _find_excluded_cell(field)
	t.that(excluded.x >= 0, "M1-2 finds an excluded octagon corner cell")
	t.eq(field.apply_bullet(excluded, 0), "OUTSIDE", "M1-2 bullets cannot claim excluded cells")
	t.eq(field.claim_cell(excluded, 0), 0, "M1-2 claims reject excluded cells")
	t.eq(int(field.owners[excluded.x][excluded.y]), MapDefinition.CELL_EXCLUDED, "M1-2 excluded cell stays unowned")
	t.eq(field.owner_at(excluded), -1, "M1-2 excluded owner_at is -1")
	var snapshot = _main.battle_snapshot()
	t.eq(snapshot.faction_count(), 8, "M1-2 snapshot carries eight factions")
	t.eq(int(snapshot.total_cells), 2988, "M1-2 snapshot uses effective area")
	var snap7: Dictionary = snapshot.faction(7)
	t.that(absf(float(snap7.get("territory_ratio", 0.0)) - float(snap7.get("territory_cells", 0)) / 2988.0) < 0.0001, "M1-2 snapshot faction 7 ratio uses effective area")
	var occ: Dictionary = WinConditionEvaluatorScript.evaluate_occupation({0: 100, 1: 100, 2: 100, 3: 100, 4: 100, 5: 100, 6: 100, 7: 2200}, 2988, 60, 8)
	t.that(bool(occ.get("ended", false)) and int(occ.get("winner", -1)) == 7, "M1-2 occupation win recognizes faction 7")
	# Construction & local gravity obey polygon bounds for high faction IDs.
	t.that(not _main._construction_site_issue(7, excluded).is_empty(), "M1-2 construction rejects excluded cell for faction 7")
	var build_cell: Vector2i = _main._find_default_construction_cell(7)
	t.that(build_cell.x >= 0 and field.is_effective_cell(build_cell), "M1-2 default construction site is inside effective octagon for faction 7")
	_grant_reserve(7, 120)
	var corner_local := Vector2(2.0, 2.0)
	t.that(not field.contains_local_point(corner_local, 0.0), "M1-2 corner is outside octagon")
	var bad_gravity: Dictionary = _main.activate_local_gravity(7, corner_local, int(FactionAIState.Controller.HUMAN))
	t.eq(str(bad_gravity.get("reason", "")), "position", "M1-2 local gravity rejects outside-octagon position")
	t.eq(int(_main._active_reserve_economy().balance(7)), 120, "M1-2 rejected outside gravity charges no reserve")
	var good_gravity: Dictionary = _main.activate_local_gravity(7, center, int(FactionAIState.Controller.HUMAN))
	t.that(bool(good_gravity.get("ok", false)), "M1-2 local gravity activates at octagon center for faction 7")
	# Lucky blast candidate list excludes invalid cells.
	var candidates: Array = _main._lucky_blast_candidates(7)
	t.gt(candidates.size(), 0, "M1-2 lucky blast has valid candidates for faction 7")
	t.that(not candidates.has(excluded), "M1-2 lucky blast excludes invalid cells")
	# Neutral sentinel and save owner semantics for faction 7 / neutral 8.
	t.eq(field.neutral_owner_id(), 8, "M1-2 eight-faction battlefield neutral owner remains 8")
	t.eq(MapDefinition.neutral_owner_for_faction_count(8), 8, "M1-2 neutral owner helper maps 8 factions to 8")


func _test_oct_eight_faction_actions(t: TestAssert) -> void:
	var controllers: Array = [1, 1, 1, 1, 1, 1, 1, 1]
	var personalities: Array = [0, 1, 2, 3, 0, 1, 2, 3]
	var ok: bool = await _start_oct("lab", 0, controllers, personalities, 60)
	t.that(ok, "M1-2 eight-faction actions fixture starts")
	if not ok:
		return
	var runtime = _main.runtime
	var field = runtime.battlefield
	# High-ID diplomacy (6-7) and betrayal block window.
	var terms67: Dictionary = _main.get_diplomacy_proposal_terms(6, 7)
	t.that(bool(terms67.get("ok", false)), "M1-2 faction 6 can propose alliance terms to faction 7")
	var prop67: Dictionary = _main.propose_alliance(6, 7, int(FactionAIState.Controller.HUMAN))
	t.that(bool(prop67.get("ok", false)), "M1-2 alliance proposal between factions 6 and 7")
	var acc67: Dictionary = _main.respond_alliance(6, 7, true, int(FactionAIState.Controller.HUMAN))
	t.that(bool(acc67.get("ok", false)), "M1-2 alliance accept between factions 6 and 7")
	t.that(runtime.diplomacy.are_allies(6, 7), "M1-2 factions 6 and 7 are allied")
	var betrayal: Dictionary = _main.betray_alliance(6, int(FactionAIState.Controller.HUMAN))
	t.that(bool(betrayal.get("ok", false)), "M1-2 faction 6 betrays alliance with faction 7")
	t.eq(int(betrayal.get("partner", -1)), 7, "M1-2 betrayal returns partner 7")
	t.eq(int(runtime.diplomacy.betrayal_count[6]), 1, "M1-2 faction 6 betrayal credit recorded")
	t.that(not runtime.diplomacy.are_allies(6, 7), "M1-2 betrayal breaks alliance 6-7")
	t.that(runtime.diplomacy.proposal_blocked(6, 7, _main.match_tick + GameConfig.DIPLOMACY_BETRAYAL_BLOCK_TICKS - 1),
		"M1-2 betrayal blocks re-proposal for 1200 ticks")
	t.that(_war_review_phase_count("betray") > 0, "M1-2 betrayal recorded in war review")
	# All eight factions: reserve/ball/blast/flood/upgrade/local gravity entries.
	for f in range(8):
		_grant_reserve(f, 220)
		var balls_before: int = runtime.chambers[f].balls.size()
		t.that(_main.set_development_mode(f, int(DevelopmentState.Mode.RESERVE), int(FactionAIState.Controller.HUMAN)), "M1-2 faction %d enters RESERVE" % f)
		t.that(_main._buy_add_ball(f, int(FactionAIState.Controller.HUMAN)), "M1-2 faction %d buys control ball" % f)
		t.eq(runtime.chambers[f].balls.size(), balls_before + 1, "M1-2 faction %d ball count increments" % f)
		t.that(_main._buy_lucky_blast(f, int(FactionAIState.Controller.HUMAN)) >= 0, "M1-2 faction %d lucky blast entry works" % f)
		t.that(_main.set_development_mode(f, int(DevelopmentState.Mode.PRODUCTION), int(FactionAIState.Controller.HUMAN)), "M1-2 faction %d returns to PRODUCTION" % f)
		runtime.fire_system.add(f, 120)
		var flood: Dictionary = _main._request_fire_flood(f, int(FactionAIState.Controller.HUMAN))
		t.that(bool(flood.get("ok", false)), "M1-2 faction %d starts fire flood" % f)
		if bool(flood.get("ok", false)):
			runtime.fire_system.cancel_flood(f)
		_grant_materials(f, 120)
		var entity_id: int = f + 1
		var upgrade: Dictionary = _main.upgrade_turret(entity_id, f, int(FactionAIState.Controller.HUMAN))
		t.that(bool(upgrade.get("ok", false)), "M1-2 faction %d upgrades primary turret: %s" % [f, str(upgrade.get("reason", ""))])
		var gravity: Dictionary = _main.activate_local_gravity(f, Vector2.ONE * (field.map_pixel_size() * 0.5), int(FactionAIState.Controller.HUMAN))
		t.that(bool(gravity.get("ok", false)), "M1-2 faction %d activates local gravity" % f)
		if bool(gravity.get("ok", false)):
			runtime.local_gravity.cancel_for_faction(f)
	# Construction for all eight factions: auxiliaries use IDs 9..16.
	for f in range(8):
		_grant_materials(f, 50)
		t.that(_main.set_development_mode(f, int(DevelopmentState.Mode.CONSTRUCTION), int(FactionAIState.Controller.HUMAN)), "M1-2 faction %d enters CONSTRUCTION" % f)
		_main._begin_construction_placement(f, int(FactionAIState.Controller.HUMAN))
		t.eq(int(_main._construction_faction), f, "M1-2 faction %d enters construction placement" % f)
		var cell: Vector2i = _main._find_default_construction_cell(f)
		t.that(cell.x >= 0 and field.is_effective_cell(cell), "M1-2 faction %d finds legal octagon build cell" % f)
		if cell.x >= 0:
			t.that(_main._try_build_auxiliary(f, cell, int(FactionAIState.Controller.HUMAN)), "M1-2 faction %d builds auxiliary" % f)
			var aux_id: int = int(runtime.development.auxiliary_id(f))
			t.eq(aux_id, 9 + f, "M1-2 faction %d auxiliary uses dynamic ID %d" % [f, 9 + f])
	t.eq(runtime.combat_turrets.size(), 16, "M1-2 eight primaries plus eight auxiliaries")
	t.eq(runtime.turret_roster.live_ids(7).size(), 2, "M1-2 faction 7 owns primary and auxiliary entity")
	# Save with 16 entities validates and restores.
	_main.match_tick = maxi(int(_main.match_tick), 30)
	_main.game_elapsed_time = maxf(float(_main.game_elapsed_time), 0.5)
	runtime.telemetry.tick = _main.match_tick
	var saved: Dictionary = _main._save_game_progress()
	t.that(bool(saved.get("ok", false)), "M1-2 16-entity octagon save succeeds")
	var save_path: String = _main._get_save_path(SLOT)
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(save_path)
	var payload: Dictionary = (read_result.get("data", {}) as Dictionary).duplicate(true)
	var validate: Dictionary = SaveGameCodec.validate_save_data(payload)
	t.that(not validate.has("_invalid_reason"), "M1-2 16-entity save validates: %s" % str(validate.get("_invalid_reason", "")))
	t.eq((payload.get("combat_entities", []) as Array).size(), 16, "M1-2 16-entity save carries sixteen entities")
	_main._continue_saved_game()
	await _wait_restore()
	await process_frame
	t.eq(_main.runtime.combat_turrets.size(), 16, "M1-2 restore keeps 16 entities")
	t.eq(_main.runtime.faction_count, 8, "M1-2 restore keeps eight factions with auxiliaries")
	t.eq(_main.runtime.turret_roster.live_ids(7).size(), 2, "M1-2 restore keeps faction 7 auxiliary")
	SaveFlowController._remove_if_exists(save_path)


func _test_oct_endgame_forced_dissolve(t: TestAssert) -> void:
	var controllers: Array = [1, 1, 1, 1, 1, 1, 1, 1]
	var personalities: Array = [0, 1, 2, 3, 0, 1, 2, 3]
	var ok: bool = await _start_oct("lab", 0, controllers, personalities, 60)
	t.that(ok, "M1-2 endgame fixture starts")
	if not ok:
		return
	var field = _main.runtime.battlefield
	var state = _main.runtime.diplomacy
	# Ally elimination clears the survivor relation without blame or land transfer.
	var prop45: Dictionary = _main.propose_alliance(4, 5, int(FactionAIState.Controller.HUMAN))
	t.that(bool(prop45.get("ok", false)), "M1-2 elimination fixture alliance 4-5 proposed")
	var acc45: Dictionary = _main.respond_alliance(4, 5, true, int(FactionAIState.Controller.HUMAN))
	t.that(bool(acc45.get("accepted", false)), "M1-2 elimination fixture alliance 4-5 accepted")
	t.that(state.are_allies(4, 5), "M1-2 elimination fixture factions 4 and 5 allied")
	var cells4: int = int(field.owner_counts.get(4, 0))
	_kill_faction(5)
	t.that(not state.are_allies(4, 5), "M1-2 eliminating faction 5 clears its alliance")
	t.eq(int(state.betrayal_count[4]), 0, "M1-2 ally elimination adds no betrayal credit")
	t.eq(int(field.owner_counts.get(4, 0)), cells4, "M1-2 ally elimination grants no land inheritance")
	t.that(_main.runtime.turret_roster.live_ids(5).is_empty(), "M1-2 faction 5 is eliminated")
	# Final-two forced dissolution for high IDs 6 and 7.
	var prop: Dictionary = _main.propose_alliance(6, 7, int(FactionAIState.Controller.HUMAN))
	t.that(bool(prop.get("ok", false)), "M1-2 endgame alliance 6-7 proposed")
	var acc: Dictionary = _main.respond_alliance(6, 7, true, int(FactionAIState.Controller.HUMAN))
	t.that(bool(acc.get("accepted", false)), "M1-2 endgame alliance 6-7 accepted")
	t.that(state.are_allies(6, 7), "M1-2 endgame factions 6 and 7 allied")
	var cells6: int = int(field.owner_counts.get(6, 0))
	var cells7: int = int(field.owner_counts.get(7, 0))
	for f in range(5):
		_kill_faction(f)
		t.that(_main.runtime.turret_roster.live_ids(f).is_empty(), "M1-2 endgame faction %d eliminated" % f)
	t.that(not state.are_allies(6, 7), "M1-2 final two remaining allies force-dissolve in elimination callback")
	t.that(state.proposal_block_until[6][7] > _main.match_tick and state.proposal_block_until[7][6] > _main.match_tick,
		"M1-2 forced dissolution blocks re-alliance both ways")
	t.eq(int(field.owner_counts.get(6, 0)), cells6, "M1-2 forced dissolution returns no land to faction 6")
	t.eq(int(field.owner_counts.get(7, 0)), cells7, "M1-2 forced dissolution returns no land to faction 7")
	t.that(_war_review_phase_count("forced_dissolve") > 0, "M1-2 forced dissolution recorded in war review")
	t.that(not bool(_main.is_game_over), "M1-2 forced dissolution keeps the war running")
	# After dissolution the last two sides fight normally again.
	var target_cell: Vector2i = _find_owned_cell(7)
	var bullet = _main.runtime.bullet_pool.spawn_bullet(6, Vector2.ZERO, Vector2.RIGHT, field, {}, 1)
	bullet.spawn_frame = -1
	var local_center: Vector2 = (Vector2(target_cell) + Vector2(0.5, 0.5)) * float(field.cell_size)
	bullet.global_position = field.to_global(local_center)
	bullet.step_tick(0.001)
	t.eq(int(field.owners[target_cell.x][target_cell.y]), 6, "M1-2 post-dissolution shells capture former ally cell")
	SaveFlowController._remove_if_exists(_main._get_save_path(SLOT))


func _test_oct_setup_ui(t: TestAssert) -> void:
	await _dispose_async(_main)
	_main = null
	_main = MainScene.new()
	_main.name = "Octagon8_Setup"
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
	t.that(panel != null, "M1-2 setup panel opens")
	if panel == null:
		return
	t.eq(panel._map_option.item_count, 8, "M1-2 setup lists eight formal maps")
	var oct_index: int = panel._map_ids.find(OCT)
	t.that(oct_index >= 0, "M1-2 setup includes octagon_8")
	panel._map_option.select(oct_index)
	panel._on_map_selected(oct_index)
	await process_frame
	t.eq(panel._faction_option.item_count, 8, "M1-2 setup command faction option has eight factions")
	t.eq(panel._controller_options.size(), 8, "M1-2 setup lab has eight controller rows")
	t.eq(panel._personality_options.size(), 8, "M1-2 setup lab has eight personality rows")
	t.eq(panel._grid_option.get_selected_id(), 60, "M1-2 setup defaults octagon to 60x60")
	t.eq(panel._grid_option.item_count, 2, "M1-2 setup offers 60 default and 40 compact")
	t.eq(panel._map_preview.map_id, OCT, "M1-2 setup preview shows octagon")
	t.eq(panel._map_preview.grid_size, 60, "M1-2 setup preview uses 60 grid")
	# 40 compact selection stays available in the same setup panel.
	var compact_index: int = -1
	for i in range(panel._grid_option.item_count):
		if panel._grid_option.get_item_id(i) == 40:
			compact_index = i
	t.that(compact_index >= 0, "M1-2 setup grid list contains 40 compact")
	if compact_index >= 0:
		panel._grid_option.select(compact_index)
		panel._refresh_map_preview()
		t.eq(panel._map_preview.grid_size, 40, "M1-2 setup preview follows compact 40 selection")
		panel._grid_option.select(1 if compact_index != 1 else 0)
		panel._refresh_map_preview()
	# Start through the real setup panel (spectate mode, no save file conflict).
	panel._mode_option.select(0)
	panel._refresh_visibility()
	panel._seed_edit.text = str(SEED)
	panel._slot_option.select(SLOT - 1)
	SaveFlowController._remove_if_exists(_main._get_save_path(SLOT))
	panel._on_start()
	await process_frame
	t.that(_main.runtime.formal_mode and _main.runtime.map_id == OCT, "M1-2 setup start launches octagon formal match")
	t.eq(_main.runtime.faction_count, 8, "M1-2 setup launch has eight factions")
	t.eq(_main.runtime.turrets.size(), 8, "M1-2 setup launch creates eight turrets")
	t.eq(_main.runtime.chambers.size(), 8, "M1-2 setup launch creates eight chambers")
	t.eq((_main._ui_runtime_ref("top_bar_segments", {}) as Dictionary).size(), 8, "M1-2 setup launch creates eight HUD cards")
	SaveFlowController._remove_if_exists(_main._get_save_path(SLOT))


func _test_oct_industrialization_event(t: TestAssert) -> void:
	await _dispose_async(_main)
	_main = null
	_main = MainScene.new()
	_main.name = "Octagon8_Event"
	_main.selected_grid_size = 60
	_main.selected_palette_name = "blue"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = SLOT
	get_root().add_child(_main)
	await process_frame
	SaveFlowController._remove_if_exists(_main._get_save_path(SLOT))
	var controllers: Array = [2, 2, 2, 2, 2, 2, 2, 2]
	var personalities: Array = [0, 1, 2, 3, 0, 1, 2, 3]
	var cfg: Dictionary = FormalMatchConfigScript.make(
		"spectate", -1, controllers, personalities, SEED, 60,
		"elimination", 15, 0, 2, SLOT, true,
		OCT, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_DYNAMIC, FormalMatchConfigScript.EVENT_INDUSTRIALIZATION,
		FormalMatchConfigScript.EVENT_VERSION_INDUSTRIALIZATION,
		FormalMatchConfigScript.INDUSTRIALIZATION_PREVIEW_TICK,
		FormalMatchConfigScript.INDUSTRIALIZATION_APPLY_TICK, 0
	)
	var started: bool = _main.start_formal_match(cfg)
	t.that(started, "M1-2 dynamic industrialization octagon match starts")
	if not started:
		return
	await process_frame
	var phase = _main.runtime.phase_event
	t.that(phase != null and phase.is_enabled(), "M1-2 octagon industrialization event armed")
	phase.tick(FormalMatchConfigScript.INDUSTRIALIZATION_PREVIEW_TICK)
	t.that(phase.is_announced() and not phase.is_triggered(), "M1-2 octagon industrialization preview announces")
	phase.tick(FormalMatchConfigScript.INDUSTRIALIZATION_APPLY_TICK)
	t.that(phase.is_triggered(), "M1-2 octagon industrialization applies")
	var records = _main.runtime.phase_event.export_state().get("factions", {})
	t.eq((records as Dictionary).size(), 8, "M1-2 industrialization records all eight factions")
	for f in range(8):
		t.that(records.has(str(f)), "M1-2 industrialization record includes faction %d" % f)
		var status: String = str(records[str(f)].get("status", ""))
		t.that(status in ["added", "pending", "queued", "delivered"], "M1-2 faction %d receives industrialization reward (%s)" % [f, status])
	_main.match_tick = FormalMatchConfigScript.INDUSTRIALIZATION_APPLY_TICK
	_main.game_elapsed_time = float(_main.match_tick) / 60.0
	var fresh_tel = BattleTelemetryScript.new()
	fresh_tel.begin_at(_main.match_tick, 8)
	_main.runtime.telemetry = fresh_tel
	var saved: Dictionary = _main._save_game_progress()
	t.that(bool(saved.get("ok", false)), "M1-2 octagon event save succeeds")
	var save_path: String = _main._get_save_path(SLOT)
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(save_path)
	var payload: Dictionary = (read_result.get("data", {}) as Dictionary).duplicate(true)
	var validate: Dictionary = SaveGameCodec.validate_save_data(payload)
	t.that(not validate.has("_invalid_reason"), "M1-2 octagon industrialization save validates: %s" % str(validate.get("_invalid_reason", "")))
	t.eq((payload.get("factions", []) as Array).size(), 8, "M1-2 industrialization save carries eight faction rows")
	SaveFlowController._remove_if_exists(save_path)
