extends SceneTree

var _checks: int = 0
var _failures: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _check(value: bool, label: String) -> void:
	_checks += 1
	if not value:
		_failures += 1
		printerr("[FortressTerrainTest] FAIL: " + label)


func _run() -> void:
	_test_layouts()
	_test_custom_layouts()
	_test_damage_and_territory()
	_test_sweeps()
	print("[FortressTerrainTest] %s (%d checks, %d failures)" % ["PASS" if _failures == 0 else "FAIL", _checks, _failures])
	quit(0 if _failures == 0 else 1)


func _test_layouts() -> void:
	for grid in [10, 20, 30, 40, 50, 60]:
		var terrain := FortressTerrain.new(grid, 10)
		_check(terrain.is_valid_layout(), "supported grid layout")
		_check(terrain.active_wall_ids() == [1, 2, 3, 4], "stable wall IDs")
		_check(terrain.blocked_cells().size() == 16 and terrain.claimable_cell_count() == grid * grid - 16, "four 2x2 walls excluded")
		var seen: Dictionary = {}
		for cell in terrain.blocked_cells():
			_check(cell.x >= 0 and cell.y >= 0 and cell.x < grid and cell.y < grid and not seen.has(cell), "blocked cells unique and in bounds")
			seen[cell] = true
	_check(not FortressTerrain.new(4, 10).is_valid_layout(), "unsupported small grid rejected")
	_check(not FortressTerrain.new(40, 0).is_valid_layout(), "zero cell size rejected")


func _owners(grid: int) -> Array:
	var result: Array = []
	for x in range(grid):
		var column: Array = []
		for y in range(grid):
			column.append((1 if x >= grid / 2 else 0) + (2 if y >= grid / 2 else 0))
		result.append(column)
	return result


func _test_custom_layouts() -> void:
	var specs: Array = [
		{"origin": Vector2i(4, 4), "size": Vector2i(1, 4), "breakable": false},
		{"origin": Vector2i(8, 4), "size": Vector2i(1, 4), "breakable": true},
		{"origin": Vector2i(4, 10), "size": Vector2i(4, 1), "breakable": true},
	]
	var terrain := FortressTerrain.new(20, 10, false, [], specs)
	_check(terrain.is_valid_layout() and terrain.wall_count() == 3, "custom layout valid with three walls")
	_check(terrain.active_wall_ids() == [1, 2, 3], "custom layout keeps spec order as stable IDs")
	_check(not terrain.is_wall_breakable(1) and terrain.is_wall_breakable(2) and terrain.is_wall_breakable(3), "custom layout types follow specs")
	_check(terrain.blocked_cells().size() == 12 and terrain.claimable_cell_count() == 388, "custom area counts exact cells")
	_check(not terrain.damage_wall(1, 1).get("ok", false), "custom permanent wall rejects damage")
	var opened: Dictionary = terrain.damage_wall(2, 3)
	_check(opened.get("ok", false) and opened.get("opened", []).size() == 4 and terrain.wall_hp(2) == 0, "custom long breakable wall opens four cells")
	_check(terrain.active_wall_ids() == [1, 3] and terrain.claimable_cell_count() == 392, "custom destruction updates area and IDs")
	_check(terrain.restore_wall_health([3, 0, 3]), "custom mixed HP restore accepted")
	_check(not terrain.restore_wall_health([0, 0, 3]), "custom permanent wall cannot restore to zero")
	_check(not terrain.restore_wall_health([3, 4, 3]), "custom HP above maximum rejected")
	var wall: Rect2 = terrain.wall_rect(1)
	_check(wall == Rect2(40, 40, 10, 40), "custom wall rect converted from cells")
	var hit: Dictionary = terrain.first_contact(Vector2(30, 60), Vector2(30, 0))
	_check(hit.get("ok", false) and hit.get("wall_id", 0) == 1 and hit.get("normal", Vector2.ZERO) == Vector2.LEFT, "custom vertical wall swept contact")
	var reflected: Dictionary = terrain.reflect_motion(Vector2(30, 60), Vector2(30, 0))
	_check(reflected.get("ok", false) and reflected.get("heading", Vector2.ZERO).x < 0.0, "custom vertical wall reflects")
	for bad in [
		[{"origin": Vector2i(19, 19), "size": Vector2i(2, 2), "breakable": false}],
		[{"origin": Vector2i(4, 4), "size": Vector2i(0, 2), "breakable": false}],
		[{"origin": Vector2i(4, 4), "size": Vector2i(2, 2), "breakable": false},
			{"origin": Vector2i(5, 5), "size": Vector2i(2, 2), "breakable": false}],
	]:
		_check(not FortressTerrain.new(20, 10, false, [], bad).is_valid_layout(), "invalid custom specs rejected")


func _test_damage_and_territory() -> void:
	var terrain := FortressTerrain.new(40, 10, true)
	var owners: Array = _owners(40)
	var before: Dictionary = terrain.territory_summary(owners)
	_check(before.get("counts", []) == [396, 396, 396, 396] and before.get("neutral", -1) == 0 and before.get("claimable", -1) == 1584, "initial territory independent recount")
	var state: Array = terrain.export_wall_health()
	_check(not terrain.damage_wall(0, 1).get("ok", false) and not terrain.damage_wall(1, 0).get("ok", false) and not terrain.damage_wall(1, -1).get("ok", false), "invalid wall damage rejected")
	_check(terrain.export_wall_health() == state, "invalid damage leaves state unchanged")
	var damaged: Dictionary = terrain.damage_wall(1, 2)
	_check(damaged.get("ok", false) and damaged.get("hp", -1) == 1 and damaged.get("opened", [0]).is_empty(), "nonlethal damage keeps wall blocked")
	_check(terrain.claimable_cell_count() == 1584, "nonlethal damage does not change denominator")
	var opened: Dictionary = terrain.damage_wall(1, 100)
	var cells: Array = opened.get("opened", [])
	_check(opened.get("ok", false) and cells.size() == 4 and terrain.wall_hp(1) == 0, "destruction opens exactly four cells")
	for cell in cells:
		owners[cell.x][cell.y] = FortressTerrain.NEUTRAL_OWNER
	var summary: Dictionary = terrain.territory_summary(owners)
	_check(summary.get("counts", []) == [396, 396, 396, 396] and summary.get("neutral", -1) == 4 and summary.get("claimable", -1) == 1588, "newly opened cells neutral and denominator expands")
	_check(terrain.active_wall_ids() == [2, 3, 4], "destruction never renumbers surviving walls")
	_check(not terrain.damage_wall(1, 1).get("ok", false), "already destroyed wall cannot open twice")
	if cells.size() == 4:
		var cell: Vector2i = cells[0]
		owners[cell.x][cell.y] = 1
		var captured: Dictionary = terrain.territory_summary(owners)
		_check(captured.get("counts", []) == [396, 397, 396, 396] and captured.get("neutral", -1) == 3 and captured.get("claimable", -1) == 1588, "capturing neutral cell preserves total")
	owners[0][0] = 4
	_check(not terrain.territory_summary(owners).get("ok", false), "invalid owner is not silently clamped")
	_check(not terrain.territory_summary([]).get("ok", false), "wrong grid dimensions rejected")
	var restored := FortressTerrain.new(40, 10, true)
	_check(restored.restore_wall_health(terrain.export_wall_health()), "wall health restored")
	_check(restored.active_wall_ids() == [2, 3, 4] and restored.blocked_cells() == terrain.blocked_cells(), "restored collision geometry matches damage state")
	var saved: Array = restored.export_wall_health()
	for bad in [[0, 3], [0, 4, 3, 3], [0, -1, 3, 3], [0, 2.5, 3, 3], [0, "3", 3, 3]]:
		_check(not restored.restore_wall_health(bad) and restored.export_wall_health() == saved, "malformed restore is atomic")
	var rigid := FortressTerrain.new(40, 10, false)
	_check(not rigid.damage_wall(1, 3).get("ok", false) and not rigid.restore_wall_health(saved), "unbreakable walls cannot be opened")
	_check(rigid.claimable_cell_count() == 1584, "unbreakable denominator unchanged")


func _test_sweeps() -> void:
	var terrain := FortressTerrain.new(40, 10, true)
	_check(terrain.wall_rect(1) == Rect2(150, 150, 20, 20) and terrain.wall_rect(3) == Rect2(230, 150, 20, 20), "same four-wall layout as prototype")
	var hit: Dictionary = terrain.first_contact(Vector2(200, 160), Vector2(50, 0))
	_check(hit.get("ok", false) and hit.get("wall_id", 0) == 3 and is_equal_approx(float(hit.get("fraction", 0)), 0.6) and hit.get("normal", Vector2.ZERO) == Vector2.LEFT, "swept first contact fraction and normal")
	var reflected: Dictionary = terrain.reflect_motion(Vector2(200, 160), Vector2(50, 0))
	var position: Vector2 = reflected.get("position", Vector2.ZERO)
	_check(reflected.get("ok", false) and position.distance_to(Vector2(209.99, 160)) < 0.002 and reflected.get("heading") == Vector2.LEFT, "reflection preserves remaining distance except contact offset")
	_check(reflected.get("contacts", []) == [3] and reflected.get("segments", []).size() == 2 and not reflected.get("truncated", true), "physical segments exposed for future swept-cell settlement")
	var corner: Dictionary = terrain.reflect_motion(Vector2(140, 140), Vector2(20, 20))
	_check(corner.get("ok", false) and corner.get("contacts", []) == [1] and (corner.get("position", Vector2.ZERO) as Vector2).distance_to(Vector2(139.99, 139.99)) < 0.002, "exact corner flips both axes")
	_check(terrain.first_contact(Vector2(150, 160), Vector2(-10, 0)).get("wall_id", -1) == 0, "departing boundary not a new hit")
	_check(terrain.first_contact(Vector2(150, 160), Vector2(10, 0)).get("wall_id", 0) == 1, "entering boundary hits at zero fraction")
	_check(terrain.first_contact(Vector2(140, 150), Vector2(40, 0)).get("wall_id", -1) == 0, "tangent face does not enter wall")
	_check(terrain.first_contact(Vector2(140, 160), Vector2(20, -20)).get("wall_id", -1) == 0, "corner graze does not enter wall")
	_check(not terrain.first_contact(Vector2(160, 160), Vector2(30, 0)).get("ok", false), "embedded starting point rejected explicitly")
	_check(terrain.first_contact(Vector2(200, 200), Vector2.ZERO).get("wall_id", -1) == 0, "stationary point outside wall no hit")
	_check(terrain.first_contact(Vector2(100, 160), Vector2(180, 0)).get("wall_id", 0) == 1, "nearest of multiple walls selected")
	var trapped: Dictionary = terrain.reflect_motion(Vector2(200, 160), Vector2(500, 0))
	_check(trapped.get("ok", false) and trapped.get("truncated", false) and trapped.get("contacts", []).size() == FortressTerrain.MAX_REFLECTIONS, "reflection cap explicitly reports dropped motion")
	_check(not terrain.has_turret_clearance(Vector2(180, 160), 10.0) and terrain.has_turret_clearance(Vector2(180, 160), 9.0), "turret clearance inclusive contact")
	terrain.damage_wall(1, 3)
	_check(terrain.first_contact(Vector2(100, 160), Vector2(180, 0)).get("wall_id", 0) == 3, "destroyed wall removed from collision")
	_check(terrain.has_turret_clearance(Vector2(160, 160), 1.0), "destroyed wall no longer obstructs construction")
