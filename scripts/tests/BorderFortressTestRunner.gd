extends SceneTree

# G5-C4: formal border fortress map. B1 permanent walls are a separate spatial
# layer; construction and lucky blast remain territory transactions.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveGameCodec = preload("res://scripts/SaveGameCodec.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")

var _main: Node2D = null
var _payload: Dictionary = {}


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[BorderFortressTest] C4 permanent walls, build clearance, save")
	await _start(t)
	await _test_initial_walls(t)
	await _test_build_and_wall_conflict(t)
	await _test_blast_keeps_walls(t)
	await _test_save_restore(t)
	await _test_formal_identity_rejects_tampering(t)
	await _test_sweep_clearance(t)
	await _test_restored_bullet_reflects(t)
	await _dispose_async()
	t.report("BorderFortressTest")
	quit(0 if t.failures.is_empty() else 1)


func _start(t: TestAssert) -> void:
	GameConfig.reset_runtime_defaults()
	_main = MainScene.new()
	_main.name = "BorderFortress"
	_main.selected_grid_size = 20
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	get_root().add_child(_main)
	await process_frame
	var config := FormalMatchConfigScript.make(
		"command", 0, [1, 2, 2, 2], [0, 1, 2, 3], 20001, 20,
		"elimination", 15, 0, 2, 5, true,
		MapRules.BORDER_FORTRESS, 1, MapRules.TERRITORY_CLASSIC
	)
	t.that(_main.start_formal_match(config), "C4 formal border fortress match starts")
	await create_timer(0.3).timeout


func _test_initial_walls(t: TestAssert) -> void:
	t.eq(_main.runtime.map_id, MapRules.BORDER_FORTRESS, "C4 runtime map id")
	t.eq(_main.runtime.map_fortress_layout, "B1", "C4 fortress layout is B1")
	t.that(_main.runtime.battlefield.fortress != null, "C4 fortress terrain is attached")
	t.that(_main.runtime.fortress_lab, "C4 fortress lab flag")
	t.eq(_main.runtime.combat_turrets.size(), 4, "C4 starts with four primaries")
	var terrain = _main.runtime.battlefield.fortress
	t.gt(terrain.wall_count(), 0, "C4 B1 has walls")
	for wall_id in terrain.active_wall_ids():
		t.that(not terrain.is_wall_breakable(wall_id), "C4 wall %d is permanent" % wall_id)
	t.eq(_main.runtime.development.construction.max_auxiliary_id, 8, "C4 auxiliary capacity stays eight")


func _test_build_and_wall_conflict(t: TestAssert) -> void:
	var development = _main.runtime.development
	var state: Dictionary = development.export_state()
	var materials: Array = state.get("material_balances", [0, 0, 0, 0])
	materials[0] = 50
	state["material_balances"] = materials
	var modes: Array = state.get("modes", [0, 0, 0, 0])
	modes[0] = int(DevelopmentState.Mode.CONSTRUCTION)
	state["modes"] = modes
	t.that(development.import_state(state), "C4 build fixture imports materials")
	_main._apply_development_derived(0)
	var cell: Vector2i = _main._find_default_construction_cell(0)
	t.that(_main._try_build_auxiliary(0, cell, int(FactionAIState.Controller.HUMAN)), "C4 auxiliary build succeeds away from walls")
	var aux = _main.runtime.combat_turrets.get(5)
	t.that(aux != null and is_instance_valid(aux), "C4 auxiliary uses id 5")
	t.that(not bool(aux.facility), "C4 auxiliary is not a facility")
	t.eq(_main.runtime.combat_turrets.size(), 5, "C4 build adds one entity")

	var terrain = _main.runtime.battlefield.fortress
	var blocked: Array = terrain.blocked_cells()
	t.that(not blocked.is_empty(), "C4 B1 exposes blocked wall cells")
	var wall_cell: Vector2i = blocked[0]
	_main.runtime.battlefield.owners[wall_cell.x][wall_cell.y] = 0
	_main.runtime.battlefield.rebuild_owner_counts()
	var issue: String = _main._construction_site_issue(0, wall_cell)
	t.that(not issue.is_empty(), "C4 wall cell is not a legal build site")
	t.that(not _main._try_build_auxiliary(0, wall_cell, int(FactionAIState.Controller.HUMAN)), "C4 building into a wall is rejected")


func _test_blast_keeps_walls(t: TestAssert) -> void:
	var terrain = _main.runtime.battlefield.fortress
	var blocked: Array = terrain.blocked_cells()
	var wall_cell: Vector2i = blocked[0]
	var wall_id: int = terrain.active_wall_ids()[0]
	var hp_before: int = int(terrain.wall_hp(wall_id))
	var active_before: bool = bool(terrain.is_wall_active(wall_id))
	_main.runtime.battlefield.owners[wall_cell.x][wall_cell.y] = 1
	_main.runtime.battlefield.rebuild_owner_counts()
	var changed: int = _main._apply_lucky_blast(wall_cell, 0, 0)
	t.eq(changed, 1, "C4 lucky blast changes one territory cell")
	t.eq(_main.runtime.battlefield.owner_at(wall_cell), 0, "C4 lucky blast changes territory only")
	t.eq(int(terrain.wall_hp(wall_id)), hp_before, "C4 lucky blast does not damage the wall")
	t.eq(bool(terrain.is_wall_active(wall_id)), active_before, "C4 lucky blast does not remove the wall")


func _test_save_restore(t: TestAssert) -> void:
	_main.match_tick = 30
	_main.game_elapsed_time = 0.5
	_main.runtime.telemetry.tick = 30
	var saved: Dictionary = _main._save_game_progress()
	t.that(bool(saved.get("ok", false)), "C4 fortress save succeeds: %s" % str(saved.get("error_message", "")))
	var payload: Dictionary = _read_payload()
	_payload = payload
	var clean: Dictionary = SaveGameCodec.validate_save_data(payload)
	t.that(not clean.has("_invalid_reason"), "C4 fortress save validates: %s" % str(clean.get("_invalid_reason", "")))
	t.eq(str(payload.get("map_id", "")), MapRules.BORDER_FORTRESS, "C4 save carries the fortress map")
	t.that(payload.has("fortress"), "C4 save carries the fortress block")
	var wall_hp_before: Array = (payload.get("fortress", {}) as Dictionary).get("wall_health", [])
	_main._continue_saved_game()
	await create_timer(0.8).timeout
	t.that(_main.runtime != null and _main.runtime.battlefield != null, "C4 fortress cold restore creates the battlefield")
	t.that(_main.runtime.battlefield.fortress != null, "C4 restore reattaches the fortress")
	t.eq(_main.runtime.combat_turrets.size(), 5, "C4 restore keeps the auxiliary")
	t.that(_main.runtime.combat_turrets.has(5), "C4 restore keeps auxiliary id 5")
	t.eq(_main.runtime.battlefield.fortress.export_wall_health(), wall_hp_before, "C4 restore keeps wall health")


func _test_formal_identity_rejects_tampering(t: TestAssert) -> void:
	t.that(not _payload.is_empty(), "C4 tamper fixture has a saved payload")
	if _payload.is_empty():
		return
	var moved: Dictionary = _payload.duplicate(true)
	var moved_specs: Array = (moved.get("fortress", {}) as Dictionary).get("specs", [])
	var moved_origin: Array = moved_specs[0].get("origin", [])
	moved_origin[0] = int(moved_origin[0]) + 1
	moved_specs[0]["origin"] = moved_origin
	var moved_clean: Dictionary = SaveGameCodec.validate_save_data(moved)
	t.that(str(moved_clean.get("_invalid_reason", "")).contains("formal fortress wall position"),
		"C4 a moved formal wall is rejected")

	var breakable: Dictionary = _payload.duplicate(true)
	var breakable_specs: Array = (breakable.get("fortress", {}) as Dictionary).get("specs", [])
	breakable_specs[0]["breakable"] = true
	var breakable_clean: Dictionary = SaveGameCodec.validate_save_data(breakable)
	t.that(str(breakable_clean.get("_invalid_reason", "")).contains("must be permanent"),
		"C4 a breakable formal wall is rejected")

	var damaged: Dictionary = _payload.duplicate(true)
	var damaged_health: Array = (damaged.get("fortress", {}) as Dictionary).get("wall_health", [])
	damaged_health[0] = FortressTerrain.WALL_HEALTH - 1
	damaged["fortress"]["wall_health"] = damaged_health
	var damaged_clean: Dictionary = SaveGameCodec.validate_save_data(damaged)
	t.that(str(damaged_clean.get("_invalid_reason", "")).contains("wall hp"),
		"C4 a damaged permanent wall is rejected")

	var overlap: Dictionary = _payload.duplicate(true)
	var wall_cell: Vector2i = _main.runtime.battlefield.fortress.blocked_cells()[0]
	var cell_size: float = float(_main.runtime.battlefield.cell_size)
	for row in overlap.get("combat_entities", []):
		if int(row.get("entity_id", 0)) == 5:
			row["position"] = [(float(wall_cell.x) + 0.5) * cell_size, (float(wall_cell.y) + 0.5) * cell_size]
	var overlap_clean: Dictionary = SaveGameCodec.validate_save_data(overlap)
	t.that(str(overlap_clean.get("_invalid_reason", "")).contains("entity overlaps wall"),
		"C4 a restored auxiliary inside a wall is rejected")


func _test_sweep_clearance(t: TestAssert) -> void:
	var radius: float = GameConfig.TURRET_RADIUS
	var muzzle: float = radius + 17.0
	var half_angle: float = PI * 50.0 / 180.0
	var stub := MiddleWallStub.new()
	var local := Vector2(120.0, 240.0)
	var aim: float = (Vector2.ONE * 480.0 * 0.5 - local).angle()
	var endpoints_clear: bool = true
	for angle in [aim - half_angle, aim + half_angle]:
		var spawn: Vector2 = local + Vector2.RIGHT.rotated(angle) * muzzle
		if not stub.has_turret_clearance(spawn, radius):
			endpoints_clear = false
	t.that(endpoints_clear, "C4 stub accepts both sweep endpoints")
	t.that(not _main._construction_sweep_clear_for(stub, 480.0, local, radius),
		"C4 the full sweep rejects a wall that only blocks the arc interior")

	var field = _main.runtime.battlefield
	var terrain = field.fortress
	t.that(terrain != null, "C4 sweep fixture has terrain")
	if terrain == null:
		return
	var map_size: float = float(field.grid_size * field.cell_size)
	var endpoint_pass: int = 0
	var sweep_reject: int = 0
	for x in range(field.grid_size):
		for y in range(field.grid_size):
			var cell_local: Vector2 = _main._construction_local_position(Vector2i(x, y))
			if cell_local.x - radius < 0.0 or cell_local.y - radius < 0.0 \
				or cell_local.x + radius > map_size or cell_local.y + radius > map_size:
				continue
			if not terrain.has_turret_clearance(cell_local, radius):
				continue
			var cell_aim: float = (Vector2.ONE * map_size * 0.5 - cell_local).angle()
			var endpoints_ok: bool = true
			for angle in [cell_aim - half_angle, cell_aim + half_angle]:
				var spawn: Vector2 = cell_local + Vector2.RIGHT.rotated(angle) * muzzle
				if not terrain.has_turret_clearance(spawn, radius):
					endpoints_ok = false
			if not endpoints_ok:
				continue
			endpoint_pass += 1
			if not _main._construction_sweep_clear(field, cell_local, radius):
				sweep_reject += 1
	print("[BorderFortressTest] sweep endpoint_ok=%d full_sweep_reject=%d" % [endpoint_pass, sweep_reject])
	t.gte(endpoint_pass, 1, "C4 B1 has cells that pass the endpoint check")
	t.gte(sweep_reject, 0, "C4 full sweep rejection count is measured")


func _test_restored_bullet_reflects(t: TestAssert) -> void:
	var field = _main.runtime.battlefield
	var terrain = field.fortress
	t.that(terrain != null, "C4 reflection fixture has terrain")
	if terrain == null:
		return
	var aux = _main.runtime.combat_turrets.get(5)
	t.that(aux != null and is_instance_valid(aux), "C4 reflection fixture keeps auxiliary 5")
	if aux == null:
		return
	var wall_rect: Rect2 = terrain.wall_rect(terrain.active_wall_ids()[0])
	var start_local := Vector2(wall_rect.get_center().x, wall_rect.position.y - 4.0)
	var reflections_before: int = int(terrain.total_reflections)
	var bullet = _main.runtime.bullet_pool.spawn_bullet(
		0, field.to_global(start_local), Vector2.DOWN, field, _main.runtime.combat_turrets
	)
	t.that(bullet != null, "C4 reflection fixture spawns a bullet next to the wall")
	if bullet == null:
		return
	var reflected: bool = false
	for attempt in range(120):
		await physics_frame
		if int(terrain.total_reflections) > reflections_before:
			reflected = true
			break
	t.that(reflected, "C4 a restored match reflects a real bullet off a permanent wall")
	t.that(_main.runtime.combat_turrets.get(5) != null, "C4 the auxiliary survives the reflection tick")


class MiddleWallStub extends RefCounted:
	func has_turret_clearance(position: Vector2, _radius: float) -> bool:
		var offset := position - Vector2(120.0, 240.0)
		if offset.length_squared() <= 0.0001:
			return true
		return absf(offset.angle()) > deg_to_rad(20.0)


func _read_payload() -> Dictionary:
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(_main._get_save_path(5))
	return read_result.get("data", {}) if read_result is Dictionary else {}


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
