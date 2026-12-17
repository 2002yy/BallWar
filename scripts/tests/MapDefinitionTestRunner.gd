extends SceneTree

# M1-0 map definition architecture: exact rotational symmetry for square 4 /
# hexagon 6 / octagon 8 continuous boundaries, runtime-compatible x-outer
# y-inner grid masks, effective-mask authority vs neutral territory, equal-angle
# sectors with balanced deterministic connected partitions and spawn ownership,
# continuous physical spawn positions, asymmetric faction profile schema,
# dynamic faction slot validation, and strict formal-availability gating of
# unimplemented maps (setup, experimental entry, save identity, restore).

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const MapDefinitionScript = preload("res://scripts/MapDefinition.gd")
const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveGameCodec = preload("res://scripts/SaveGameCodec.gd")

const GRID: int = 40
const LARGE_GRID: int = 60

var _main: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[MapDefinitionTest] polygon symmetry, masks, sectors, spawns, asymmetric schema, dynamic config, map gates")
	_test_registry(t)
	_test_polygon_geometry(t)
	_test_masks_and_partitions(t)
	_test_spawn_points(t)
	_test_asymmetric_design(t)
	_test_dynamic_faction_config(t)
	await _test_unimplemented_map_gate(t)
	await _dispose_async(_main)
	_main = null
	t.report("MapDefinitionTest")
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


func _approximately_rotated_set(actual: Array, expected: Array, tolerance: float = 0.0001) -> bool:
	if actual.size() != expected.size():
		return false
	var used: Array[bool] = []
	for i in range(expected.size()):
		used.append(false)
	for a in actual:
		var matched: bool = false
		for j in range(expected.size()):
			if used[j]:
				continue
			if (a as Vector2).distance_to(expected[j]) <= tolerance:
				used[j] = true
				matched = true
				break
		if not matched:
			return false
	return true


func _test_registry(t: TestAssert) -> void:
	var planned: Array[String] = MapRules.planned_map_ids()
	t.eq(planned.size(), 5, "M1 planned map ids registered (central citadel added in M1-5)")
	t.that(MapRules.is_known(MapRules.HEXAGON_6), "M1 hexagon identity is known")
	t.that(MapRules.is_known(MapRules.OCTAGON_8), "M1 octagon identity is known")
	t.that(MapRules.is_known(MapRules.FOUR_NATIONS), "M1 asymmetric four nations identity is known")
	t.that(MapRules.is_known(MapRules.STRATEGIC_CROSSROADS), "M1-3 strategic crossroads identity is known")
	t.eq(MapRules.faction_count(MapRules.HEXAGON_6), 6, "M1 hexagon declares 6 factions")
	t.eq(MapRules.faction_count(MapRules.OCTAGON_8), 8, "M1 octagon declares 8 factions")
	t.eq(MapRules.faction_count(MapRules.FOUR_NATIONS), 4, "M1 four nations declares 4 factions")
	t.eq(MapRules.faction_count(MapRules.CLASSIC_PLAINS), 4, "M1 classic defaults to 4 factions")
	t.eq(MapRules.shape_id(MapRules.HEXAGON_6), MapDefinitionScript.SHAPE_HEXAGON_6, "M1 hexagon shape id")
	t.eq(MapRules.shape_id(MapRules.OCTAGON_8), MapDefinitionScript.SHAPE_OCTAGON_8, "M1 octagon shape id")
	t.eq(MapRules.layout_id(MapRules.HEXAGON_6), MapDefinitionScript.LAYOUT_POLYGON_SECTOR, "M1 hexagon uses shared polygon sector layout")
	t.eq(MapRules.layout_id(MapRules.OCTAGON_8), MapDefinitionScript.LAYOUT_POLYGON_SECTOR, "M1 octagon uses shared polygon sector layout")
	t.that(MapRules.uses_polygon_layout(MapRules.HEXAGON_6) and MapRules.uses_polygon_layout(MapRules.OCTAGON_8),
		"M1 hex and oct share the polygon layout interface")
	t.that(not MapRules.uses_polygon_layout(MapRules.CLASSIC_PLAINS), "M1 classic keeps legacy layout")
	t.eq(MapRules.design_id(MapRules.FOUR_NATIONS), MapDefinitionScript.FOUR_NATIONS_DESIGN_ID, "M1 four nations design id")
	# Planned maps remain gated off until their own slices land; formal list stays 3.
	t.that(MapRules.is_formal_available(MapRules.HEXAGON_6), "M1-1 hexagon is formal-enabled")
	t.that(MapRules.is_formal_available(MapRules.OCTAGON_8), "M1-2 octagon is formal-enabled")
	t.that(MapRules.is_formal_available(MapRules.STRATEGIC_CROSSROADS), "M1-3 strategic crossroads is formal-enabled")
	t.that(MapRules.is_formal_available(MapRules.FOUR_NATIONS), "M1-4 four nations formal-enabled")
	t.eq(MapRules.formal_map_ids().size(), 8, "M1-5 formal map list includes all eight accepted maps")
	t.eq(MapRules.default_grid_size(MapRules.STRATEGIC_CROSSROADS), 40, "M1-3 crossroads default grid is 40x40")
	t.eq(MapRules.allowed_grid_sizes(MapRules.STRATEGIC_CROSSROADS), [40], "M1-3 crossroads only offers 40x40")
	t.eq(MapRules.default_grid_size(MapRules.HEXAGON_6), 60, "M1 hexagon default grid candidate is 60x60")
	t.eq(MapRules.allowed_grid_sizes(MapRules.HEXAGON_6), [40, 60], "M1 hexagon supports 60 default and 40 compact")
	t.eq(MapRules.default_grid_size(MapRules.OCTAGON_8), 60, "M1-2 octagon default grid candidate is 60x60")
	t.eq(MapRules.allowed_grid_sizes(MapRules.OCTAGON_8), [40, 60], "M1-2 octagon supports 60 default and 40 compact")
	t.that(not MapRules.resolve(MapRules.HEXAGON_6, 2).is_empty() == false, "M1 hexagon unknown version rejected")
	t.that(not MapRules.resolve(MapRules.HEXAGON_6, 1).is_empty(), "M1 hexagon version 1 resolves")
	t.eq(MapDefinitionScript.GRID_INDEX_ORDER, "x_outer_y_inner", "M1 grid index contract is explicit and runtime-compatible")
	t.eq(MapDefinitionScript.RUNTIME_NEUTRAL_OWNER, 4, "M1 classic neutral sentinel remains 4 for save compatibility")
	t.eq(MapDefinitionScript.RUNTIME_NEUTRAL_OWNER_MULTI, 8, "M1 5+ faction neutral sentinel is 8")
	t.eq(MapDefinitionScript.neutral_owner_for_faction_count(4), 4, "M1 four-faction neutral owner is classic 4")
	t.eq(MapDefinitionScript.neutral_owner_for_faction_count(5), 8, "M1 five-faction neutral owner is 8")
	t.eq(MapDefinitionScript.neutral_owner_for_faction_count(6), 8, "M1 six-faction neutral owner is 8")
	t.eq(MapDefinitionScript.neutral_owner_for_faction_count(8), 8, "M1 eight-faction neutral owner is 8")


func _test_polygon_geometry(t: TestAssert) -> void:
	var expected_apothem: Dictionary = {
		MapDefinitionScript.SHAPE_SQUARE_4: 1.0,
		MapDefinitionScript.SHAPE_HEXAGON_6: sqrt(3.0) * 0.5,
		MapDefinitionScript.SHAPE_OCTAGON_8: 1.0,
	}
	for shape_id in MapDefinitionScript.SHAPE_IDS:
		var sides: int = MapDefinitionScript.sides_for_shape(shape_id)
		t.that(sides in [4, 6, 8], "M1 %s has 4/6/8 sides" % shape_id)
		var vertices: Array = MapDefinitionScript.polygon_vertices(shape_id)
		t.eq(vertices.size(), sides, "M1 %s vertex count equals sides" % shape_id)
		var radius: float = MapDefinitionScript.circumradius(shape_id)
		for v in vertices:
			t.that(absf((v as Vector2).length() - radius) <= 0.0001, "M1 %s all vertices share circumradius" % shape_id)
		var side_len: float = (vertices[0] as Vector2).distance_to(vertices[1])
		for i in range(sides):
			var a: Vector2 = vertices[i]
			var b: Vector2 = vertices[(i + 1) % sides]
			t.that(absf(a.distance_to(b) - side_len) <= 0.0001, "M1 %s side lengths equal" % shape_id)
		var step: float = TAU / float(sides)
		var rotated: Array = []
		for v in vertices:
			rotated.append(MapDefinitionScript.rotate_point(v, step))
		t.that(_approximately_rotated_set(rotated, vertices), "M1 %s vertices map onto themselves under %.0f deg rotation" % [shape_id, 360.0 / float(sides)])
		t.that(absf(MapDefinitionScript.apothem(shape_id) - float(expected_apothem[shape_id])) <= 0.0001,
			"M1 %s apothem matches analytic value" % shape_id)
		var mids: Array = MapDefinitionScript.edge_midpoints(shape_id)
		t.eq(mids.size(), sides, "M1 %s edge midpoint count equals sides" % shape_id)
		var directions: Array = MapDefinitionScript.spawn_directions(shape_id)
		var rotated_mids: Array = []
		for mid in mids:
			t.that(MapDefinitionScript.polygon_contains(shape_id, mid, 0.0001), "M1 %s edge midpoint is on boundary" % shape_id)
			var normal_point: Vector2 = (mid as Vector2) * 1.01 + (mid as Vector2).normalized() * 0.01
			t.that(not MapDefinitionScript.polygon_contains(shape_id, normal_point, 0.0001), "M1 %s just outside edge is outside" % shape_id)
			rotated_mids.append(MapDefinitionScript.rotate_point(mid, step))
		t.that(_approximately_rotated_set(rotated_mids, mids), "M1 %s edge midpoints rotate symmetrically" % shape_id)
		t.that(MapDefinitionScript.polygon_contains(shape_id, Vector2.ZERO), "M1 %s contains center" % shape_id)
		# Continuous physical spawn positions stay on exact analytic edge midpoints
		# in map-local pixels; rotation around map center maps the set onto itself.
		var ap: float = MapDefinitionScript.apothem(shape_id)
		for map_size_raw in [520.0, 780.0]:
			var map_size: float = float(map_size_raw)
			var local_points: Array = MapDefinitionScript.edge_midpoints_local(shape_id, map_size)
			t.eq(local_points.size(), sides, "M1 %s physical spawn count at map_size %.0f" % [shape_id, map_size])
			var center: Vector2 = Vector2.ONE * (map_size * 0.5)
			var rotated_local: Array = []
			for i in range(sides):
				var point: Vector2 = local_points[i]
				var direction: Vector2 = directions[i]
				var expected_radius: float = ap * map_size * 0.5
				t.that(absf(point.distance_to(center) - expected_radius) <= 0.0001,
					"M1 %s physical spawn stays on analytic boundary at %.0f" % [shape_id, map_size])
				t.that((point + direction * point.distance_to(center)).distance_to(center) <= 0.0001,
					"M1 %s physical spawn + inward direction reaches map center" % shape_id)
				rotated_local.append(MapDefinitionScript.rotate_point_around_center(point, center, step))
			t.that(_approximately_rotated_set(rotated_local, local_points),
				"M1 %s physical spawn positions strictly rotate symmetrically at %.0f" % [shape_id, map_size])
		# Symmetry of continuous classification on a sample lattice.
		var sample_ok: bool = true
		for ix in range(-10, 11):
			for iy in range(-10, 11):
				var p := Vector2(float(ix) * 0.11 + 0.037, float(iy) * 0.11 - 0.021)
				var inside_a: bool = MapDefinitionScript.polygon_contains(shape_id, p, 0.0)
				var inside_b: bool = MapDefinitionScript.polygon_contains(shape_id, MapDefinitionScript.rotate_point(p, step), 0.0)
				if inside_a != inside_b:
					sample_ok = false
					break
			if not sample_ok:
				break
		t.that(sample_ok, "M1 %s continuous inside/outside classification is rotation invariant" % shape_id)
		var max_abs: float = 0.0
		for v in vertices:
			max_abs = maxf(max_abs, maxf(absf((v as Vector2).x), absf((v as Vector2).y)))
		t.that(absf(max_abs - 1.0) <= 0.0001, "M1 %s polygon fits normalized square exactly" % shape_id)


func _test_masks_and_partitions(t: TestAssert) -> void:
	var analytic_ratio: Dictionary = {
		MapDefinitionScript.SHAPE_SQUARE_4: 1.0,
		MapDefinitionScript.SHAPE_HEXAGON_6: 0.6495190528,
		MapDefinitionScript.SHAPE_OCTAGON_8: 0.8284271247,
	}
	for shape_id in MapDefinitionScript.SHAPE_IDS:
		var sides: int = MapDefinitionScript.sides_for_shape(shape_id)
		var mask: Array = MapDefinitionScript.effective_mask(shape_id, GRID)
		t.eq(mask.size(), GRID, "M1 %s mask has grid columns (outer x)" % shape_id)
		t.eq((mask[0] as Array).size(), GRID, "M1 %s mask columns have grid rows (inner y)" % shape_id)
		# Runtime index order: mask[x][y] must match the cell at coordinate (x, y).
		var orientation_ok: bool = true
		for x in range(GRID):
			for y in range(GRID):
				var expected: bool = MapDefinitionScript.polygon_contains(
					shape_id, MapDefinitionScript.normalized_cell_center(Vector2i(x, y), GRID)
				)
				if bool(mask[x][y]) != expected:
					orientation_ok = false
					break
			if not orientation_ok:
				break
		t.that(orientation_ok, "M1 %s mask[x][y] follows runtime x-outer y-inner order" % shape_id)
		var count: int = MapDefinitionScript.mask_cell_count(shape_id, GRID)
		var expected_area: float = float(GRID * GRID) * float(analytic_ratio[shape_id])
		t.that(absf(float(count) - expected_area) <= float(GRID) * 1.5,
			"M1 %s mask cell count near analytic polygon area (%d vs %.1f)" % [shape_id, count, expected_area])
		# Effective mask vs neutral/faction semantics.
		var center_cell := Vector2i(GRID / 2, GRID / 2)
		t.that(MapDefinitionScript.is_effective_cell(mask, center_cell), "M1 %s center cell is effective" % shape_id)
		var semantic_owners: Array = []
		for x in range(GRID):
			var col: Array[int] = []
			for y in range(GRID):
				col.append(0)
			semantic_owners.append(col)
		var neutral_for_shape: int = MapDefinitionScript.neutral_owner_for_faction_count(sides)
		semantic_owners[center_cell.x][center_cell.y] = neutral_for_shape
		t.eq(MapDefinitionScript.effective_owner(mask, semantic_owners, center_cell), neutral_for_shape,
			"M1 %s playable neutral cell reads runtime neutral owner" % shape_id)
		t.that(MapDefinitionScript.is_neutral_cell(mask, semantic_owners, center_cell, neutral_for_shape),
			"M1 %s neutral classification requires effective cell and explicit owner" % shape_id)
		# Classic 4-faction compatibility: neutral id 4 still classifies as
		# neutral when the caller passes the classic sentinel.
		semantic_owners[center_cell.x][center_cell.y] = 4
		t.that(MapDefinitionScript.is_neutral_cell(mask, semantic_owners, center_cell, 4),
			"M1 %s classic neutral owner 4 recognized when explicit" % shape_id)
		if sides >= 5:
			# Faction id 4 is purple on 6/8-faction maps and must never be read as
			# neutral when the runtime sentinel is 8.
			t.that(not MapDefinitionScript.is_neutral_cell(mask, semantic_owners, center_cell, neutral_for_shape),
				"M1 %s faction id 4 is not neutral on 5+ faction shape" % shape_id)
			semantic_owners[center_cell.x][center_cell.y] = 8
			t.that(MapDefinitionScript.is_neutral_cell(mask, semantic_owners, center_cell, neutral_for_shape),
				"M1 %s runtime neutral id 8 recognized on 5+ faction shape" % shape_id)
		var excluded := Vector2i(-1, -1)
		for x in range(GRID):
			for y in range(GRID):
				if not bool(mask[x][y]):
					excluded = Vector2i(x, y)
					break
			if excluded.x >= 0:
				break
		if excluded.x >= 0:
			semantic_owners[excluded.x][excluded.y] = neutral_for_shape
			t.eq(MapDefinitionScript.effective_owner(mask, semantic_owners, excluded), MapDefinitionScript.CELL_EXCLUDED,
				"M1 %s excluded cell reads CELL_EXCLUDED even with raw neutral value" % shape_id)
			t.that(not MapDefinitionScript.is_neutral_cell(mask, semantic_owners, excluded, neutral_for_shape),
				"M1 %s excluded cell is never neutral territory" % shape_id)
		else:
			t.that(not MapDefinitionScript.is_effective_cell(mask, Vector2i(-1, 0)), "M1 %s out-of-bounds cell is not effective" % shape_id)
			t.eq(MapDefinitionScript.effective_owner(mask, semantic_owners, Vector2i(-1, 0)), MapDefinitionScript.CELL_EXCLUDED,
				"M1 %s out-of-bounds cell reads CELL_EXCLUDED" % shape_id)
		# Partition checks for default 40x40 and proposed multiplayer default 60x60.
		for grid in [GRID, LARGE_GRID]:
			var partition: Dictionary = MapDefinitionScript.partition_cells(shape_id, grid, sides)
			t.that(bool(partition.get("ok", false)), "M1 %s grid %d partition succeeds: %s" % [shape_id, grid, str(partition.get("error", ""))])
			if not bool(partition.get("ok", false)):
				continue
			var owners: Array = partition.get("owners", [])
			var check: Dictionary = MapDefinitionScript.validate_partition(shape_id, grid, sides, owners)
			t.that(bool(check.get("ok", false)), "M1 %s grid %d partition validates: %s" % [shape_id, grid, str(check.get("error", ""))])
			var counts: Array = partition.get("counts", [])
			t.eq(counts.size(), sides, "M1 %s grid %d partition has one count per faction" % [shape_id, grid])
			var sum: int = 0
			for value in counts:
				t.gt(int(value), 0, "M1 %s grid %d every faction receives playable cells" % [shape_id, grid])
				sum += int(value)
			var effective_count: int = MapDefinitionScript.mask_cell_count(shape_id, grid)
			t.eq(sum, effective_count, "M1 %s grid %d partition covers exactly the effective mask" % [shape_id, grid])
			t.eq(int(partition.get("excluded", -1)), grid * grid - effective_count, "M1 %s grid %d excluded count matches mask complement" % [shape_id, grid])
			t.that(int(partition.get("spread", 99)) <= 1, "M1 %s grid %d discrete sector counts differ by at most 1" % [shape_id, grid])
			t.that(bool(partition.get("connected", false)), "M1 %s grid %d every faction sector is connected" % [shape_id, grid])
			t.that(bool(partition.get("spawn_owned", false)), "M1 %s grid %d every spawn cell belongs to its faction" % [shape_id, grid])
			var again: Dictionary = MapDefinitionScript.partition_cells(shape_id, grid, sides)
			t.eq(again.get("owners", []), owners, "M1 %s grid %d partition is deterministic" % [shape_id, grid])
			t.eq(again.get("counts", []), counts, "M1 %s grid %d partition counts deterministic" % [shape_id, grid])
			# Invalid mask cells carry CELL_EXCLUDED only; never a faction or neutral.
			var excluded_ok: bool = true
			var local_mask: Array = partition.get("mask", [])
			for x in range(grid):
				for y in range(grid):
					if not bool(local_mask[x][y]):
						if int(owners[x][y]) != MapDefinitionScript.CELL_EXCLUDED:
							excluded_ok = false
						if MapDefinitionScript.effective_owner(local_mask, owners, Vector2i(x, y)) != MapDefinitionScript.CELL_EXCLUDED:
							excluded_ok = false
			t.that(excluded_ok, "M1 %s grid %d excluded cells use CELL_EXCLUDED only" % [shape_id, grid])
			var local_excluded := Vector2i(-1, -1)
			for x in range(grid):
				for y in range(grid):
					if not bool(local_mask[x][y]):
						local_excluded = Vector2i(x, y)
						break
				if local_excluded.x >= 0:
					break
			if local_excluded.x >= 0:
				var bad_neutral: Array = owners.duplicate(true)
				bad_neutral[local_excluded.x][local_excluded.y] = MapDefinitionScript.RUNTIME_NEUTRAL_OWNER
				t.that(not bool(MapDefinitionScript.validate_partition(shape_id, grid, sides, bad_neutral).get("ok", true)),
					"M1 %s grid %d partition rejects neutral/faction owner on excluded cell" % [shape_id, grid])
			# Disconnected territory is rejected with a precise error.
			var swap_a := Vector2i(-1, -1)
			var swap_b := Vector2i(-1, -1)
			for x in range(grid):
				for y in range(grid):
					if int(owners[x][y]) != 1:
						continue
					var touches_zero: bool = false
					for delta in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
						var nx: int = x + delta.x
						var ny: int = y + delta.y
						if nx < 0 or ny < 0 or nx >= grid or ny >= grid:
							continue
						if int(owners[nx][ny]) == 0:
							touches_zero = true
							break
					if not touches_zero:
						swap_b = Vector2i(x, y)
						break
				if swap_b.x >= 0:
					break
			for x in range(grid):
				for y in range(grid):
					if int(owners[x][y]) == 0:
						swap_a = Vector2i(x, y)
						break
				if swap_a.x >= 0:
					break
			t.that(swap_a.x >= 0 and swap_b.x >= 0, "M1 %s grid %d finds disconnected-territory fixture" % [shape_id, grid])
			if swap_a.x >= 0 and swap_b.x >= 0:
				var bad_disconnected: Array = owners.duplicate(true)
				bad_disconnected[swap_b.x][swap_b.y] = 0
				bad_disconnected[swap_a.x][swap_a.y] = 1
				t.that(not MapDefinitionScript.faction_connected(bad_disconnected, local_mask, grid, 0),
					"M1 %s grid %d connectivity check catches a detached cell" % [shape_id, grid])
				var disconnected_check: Dictionary = MapDefinitionScript.validate_partition(shape_id, grid, sides, bad_disconnected)
				t.that(not bool(disconnected_check.get("ok", true)), "M1 %s grid %d validator rejects disconnected territory" % [shape_id, grid])
				t.eq(str(disconnected_check.get("error", "")), "partition disconnected",
					"M1 %s grid %d disconnected error is explicit" % [shape_id, grid])
			# Spawn ownership check catches a wrong-owner spawn cell.
			var spawn_list: Array = MapDefinitionScript.spawn_cells(shape_id, grid)
			if spawn_list.size() > 0:
				var bad_spawn: Array = owners.duplicate(true)
				var spawn_cell: Vector2i = spawn_list[0]
				bad_spawn[spawn_cell.x][spawn_cell.y] = 1
				t.that(not MapDefinitionScript.spawn_ownership_ok(shape_id, grid, sides, bad_spawn),
					"M1 %s grid %d spawn ownership check catches wrong owner" % [shape_id, grid])
			# Transposed (legacy y-outer x-inner) owners are rejected for hexagon.
			if shape_id == MapDefinitionScript.SHAPE_HEXAGON_6:
				var transposed: Array = []
				for y in range(grid):
					var row: Array = []
					for x in range(grid):
						row.append(owners[x][y])
					transposed.append(row)
				t.that(not bool(MapDefinitionScript.validate_partition(shape_id, grid, sides, transposed).get("ok", true)),
					"M1 %s grid %d transposed y-outer owners rejected" % [shape_id, grid])
	# Wrong faction count for a polygon shape is rejected with layout-scoped message.
	var wrong_hex: Dictionary = MapDefinitionScript.partition_cells(MapDefinitionScript.SHAPE_HEXAGON_6, GRID, 4)
	t.that(not bool(wrong_hex.get("ok", true)), "M1 hexagon partition rejects non-matching faction count")
	t.that(str(wrong_hex.get("error", "")).contains("polygon_equal_angle_sector"),
		"M1 mismatch error scopes the one-faction-per-side rule to the polygon sector layout")
	var bad_owners: Array = MapDefinitionScript.partition_cells(MapDefinitionScript.SHAPE_SQUARE_4, 20, 4).get("owners", [])
	(bad_owners[0] as Array)[0] = 9
	t.that(not bool(MapDefinitionScript.validate_partition(MapDefinitionScript.SHAPE_SQUARE_4, 20, 4, bad_owners).get("ok", true)),
		"M1 partition validator rejects invalid owner id")


func _test_spawn_points(t: TestAssert) -> void:
	for shape_id in MapDefinitionScript.SHAPE_IDS:
		var sides: int = MapDefinitionScript.sides_for_shape(shape_id)
		var step: float = TAU / float(sides)
		var points: Array = MapDefinitionScript.edge_midpoints(shape_id)
		var directions: Array = MapDefinitionScript.spawn_directions(shape_id)
		t.eq(points.size(), sides, "M1 %s spawn point per side" % shape_id)
		t.eq(directions.size(), sides, "M1 %s spawn direction per side" % shape_id)
		var rotated_points: Array = []
		for i in range(sides):
			var point: Vector2 = points[i]
			var direction: Vector2 = directions[i]
			t.that(absf(direction.length() - 1.0) <= 0.0001, "M1 %s spawn direction unit" % shape_id)
			t.that(direction.dot(point.normalized()) <= -0.9999, "M1 %s spawn faces center" % shape_id)
			t.that((point + direction * point.length()).distance_to(Vector2.ZERO) <= 0.0001,
				"M1 %s spawn point + inward direction reaches center" % shape_id)
			rotated_points.append(MapDefinitionScript.rotate_point(point, step))
		t.that(_approximately_rotated_set(rotated_points, points), "M1 %s spawn points rotate symmetrically" % shape_id)
		var cells: Array = MapDefinitionScript.spawn_cells(shape_id, GRID)
		t.eq(cells.size(), sides, "M1 %s spawn cells count matches sides" % shape_id)
		var mask: Array = MapDefinitionScript.effective_mask(shape_id, GRID)
		var partition: Dictionary = MapDefinitionScript.partition_cells(shape_id, GRID, sides)
		var owners: Array = partition.get("owners", [])
		t.that(bool(partition.get("spawn_owned", false)), "M1 %s partition owns spawn cells" % shape_id)
		var unique: Dictionary = {}
		for i in range(cells.size()):
			var cell: Vector2i = cells[i]
			t.that(cell.x >= 0 and cell.y >= 0 and cell.x < GRID and cell.y < GRID, "M1 %s spawn cell inside grid" % shape_id)
			t.that(bool(mask[cell.x][cell.y]), "M1 %s spawn cell is in effective mask" % shape_id)
			unique[cell] = true
			t.eq(int(owners[cell.x][cell.y]), i, "M1 %s spawn cell belongs to its own sector %d" % [shape_id, i])
		t.eq(unique.size(), sides, "M1 %s spawn cells are distinct" % shape_id)
		t.that(MapDefinitionScript.spawn_ownership_ok(shape_id, GRID, sides, owners),
			"M1 %s spawn ownership validator accepts balanced partition" % shape_id)


func _test_asymmetric_design(t: TestAssert) -> void:
	var design: Dictionary = MapDefinitionScript.four_nations_candidate_design()
	var check: Dictionary = MapDefinitionScript.validate_design(design)
	t.that(bool(check.get("ok", false)), "M1 four nations design validates: %s" % str(check.get("error", "")))
	t.eq(int(check.get("total_cells", 0)), 1600, "M1 four nations territory totals 40x40")
	t.eq((design.get("profiles", []) as Array).size(), 4, "M1 four nations has four and only four profiles")
	t.that(is_equal_approx(MapDefinitionScript.design_faction_share(design, 0), 0.21), "M1 fortress share 21%")
	t.that(is_equal_approx(MapDefinitionScript.design_faction_share(design, 1), 0.2375), "M1 industry share 23.75%")
	t.that(is_equal_approx(MapDefinitionScript.design_faction_share(design, 2), 0.315), "M1 expansion share 31.5%")
	t.that(is_equal_approx(MapDefinitionScript.design_faction_share(design, 3), 0.2375), "M1 military share 23.75%")
	var profiles: Array = design.get("profiles", [])
	var fortress: Dictionary = profiles[0]
	var industry: Dictionary = profiles[1]
	var expansion: Dictionary = profiles[2]
	var military: Dictionary = profiles[3]
	t.eq(int(fortress.get("defense_wall_groups", 0)), 2, "M1 fortress starts with two wall groups")
	t.eq(int(industry.get("initial_control_balls", 0)), 2, "M1 industry starts with two control balls")
	t.eq(int(expansion.get("initial_cells", 0)), 504, "M1 expansion starts with 504 cells")
	t.eq(int(military.get("turret_level", 0)), 2, "M1 military starts with level 2 turret")
	for p in profiles:
		var res: Dictionary = p.get("extra_resources", {})
		t.eq(int(res.get("reserve", -1)), 0, "M1 candidate no extra reserve")
		t.eq(int(res.get("materials", -1)), 0, "M1 candidate no extra materials")
		t.eq(int(res.get("fire_inventory", -1)), 0, "M1 candidate no extra fire inventory")
		t.that(not p.has("damage_multiplier") and not p.has("production_multiplier"),
			"M1 asymmetric advantage uses existing mechanisms, not stat multipliers")
	var bad_count: Dictionary = design.duplicate(true)
	bad_count["profiles"].pop_back()
	t.that(not bool(MapDefinitionScript.validate_design(bad_count).get("ok", true)), "M1 design rejects profile count mismatch")
	var bad_arch: Dictionary = design.duplicate(true)
	bad_arch["profiles"][0]["archetype"] = "dragon"
	t.that(not bool(MapDefinitionScript.validate_design(bad_arch).get("ok", true)), "M1 design rejects unknown archetype")
	var bad_dup: Dictionary = design.duplicate(true)
	bad_dup["profiles"][1]["faction"] = 0
	t.that(not bool(MapDefinitionScript.validate_design(bad_dup).get("ok", true)), "M1 design rejects duplicate faction")
	var bad_level: Dictionary = design.duplicate(true)
	bad_level["profiles"][3]["turret_level"] = 9
	t.that(not bool(MapDefinitionScript.validate_design(bad_level).get("ok", true)), "M1 design rejects invalid turret level")
	var bad_res: Dictionary = design.duplicate(true)
	bad_res["profiles"][0]["extra_resources"]["reserve"] = -1
	t.that(not bool(MapDefinitionScript.validate_design(bad_res).get("ok", true)), "M1 design rejects negative resource")
	var bad_total: Dictionary = design.duplicate(true)
	bad_total["profiles"][2]["initial_cells"] = 9999
	t.that(not bool(MapDefinitionScript.validate_design(bad_total).get("ok", true)), "M1 design rejects territory exceeding grid")


func _test_dynamic_faction_config(t: TestAssert) -> void:
	var formal = FormalMatchConfigScript
	var c6 := formal.make(
		"command", 0, [1, 2, 2, 2, 2, 2], [0, 1, 2, 3, 0, 1], 20001, GRID,
		"elimination", 15, 0, 2, 5, false,
		MapRules.HEXAGON_6, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		formal.RULE_STANDARD, "", 0, 0, 0, 0
	)
	var check6: Dictionary = formal.validate(c6)
	t.that(bool(check6.get("ok", false)), "M1 hexagon formal config accepts 6 faction slots: %s" % str(check6.get("error", "")))
	var c6_bad := c6.duplicate(true)
	c6_bad["initial_controllers"] = [1, 2, 2, 2]
	t.that(not bool(formal.validate(c6_bad).get("ok", true)), "M1 hexagon config rejects 4 controllers")
	var c6_human := c6.duplicate(true)
	c6_human["human_faction"] = 6
	t.that(not bool(formal.validate(c6_human).get("ok", true)), "M1 hexagon config rejects out-of-range human faction")
	var c6_spectate := formal.make(
		"spectate", -1, [2, 2, 2, 2, 2, 2], [0, 1, 2, 3, 0, 1], 20001, GRID,
		"elimination", 15, 0, 2, 5, false,
		MapRules.HEXAGON_6, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		formal.RULE_STANDARD, "", 0, 0, 0, 0
	)
	t.that(bool(formal.validate(c6_spectate).get("ok", false)), "M1 hexagon spectate config with 6 AI validates")
	var c6_observed := c6.duplicate(true)
	c6_observed["observed_faction"] = 6
	t.that(not bool(formal.validate(c6_observed).get("ok", true)), "M1 hexagon config rejects out-of-range observed faction")
	var c8 := formal.make(
		"spectate", -1, [2, 2, 2, 2, 2, 2, 2, 2], [0, 1, 2, 3, 0, 1, 2, 3], 20002, GRID,
		"elimination", 15, 0, 2, 5, false,
		MapRules.OCTAGON_8, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		formal.RULE_STANDARD, "", 0, 0, 0, 0
	)
	t.that(bool(formal.validate(c8).get("ok", false)), "M1 octagon formal config accepts 8 faction slots")
	var c8_bad := c8.duplicate(true)
	c8_bad["initial_personalities"] = [0, 1, 2, 3, 0, 1]
	t.that(not bool(formal.validate(c8_bad).get("ok", true)), "M1 octagon config rejects 6 personalities")
	var classic6 := c6.duplicate(true)
	classic6["map_id"] = MapRules.CLASSIC_PLAINS
	t.that(not bool(formal.validate(classic6).get("ok", true)), "M1 classic map still requires 4 slots")
	var classic4 := formal.make("spectate", -1, [2, 2, 2, 2], [0, 1, 2, 3], 20001, GRID)
	t.that(bool(formal.validate(classic4).get("ok", false)), "M1 classic 4-slot config remains valid")


func _test_unimplemented_map_gate(t: TestAssert) -> void:
	# Definition flag is the single availability authority for list and gates.
	for map_id in MapRules.DEFINITIONS.keys():
		var definition: Dictionary = MapRules.definition(str(map_id))
		t.that(definition.has("formal_available"), "M1 %s definition declares formal_available" % str(map_id))
		t.eq(MapRules.is_formal_available(str(map_id)), bool(definition.get("formal_available", false)),
			"M1 %s formal gate reads its definition" % str(map_id))
	var expected_formal: Array[String] = []
	for map_id in MapRules.DEFINITIONS.keys():
		if bool(MapRules.definition(str(map_id)).get("formal_available", false)):
			expected_formal.append(str(map_id))
	t.eq(MapRules.formal_map_ids(), expected_formal, "M1 formal map list derives from definitions")
	t.that(not MapRules.is_formal_available("nonexistent_map"), "M1 unknown map is not formal-available")
	# Unknown/unimplemented maps stay rejected by every gate (formal, experimental,
	# save identity, formal codec and restore). four_nations is implemented in M1-4.
	var unknown_id: String = "nonexistent_map"
	t.that(not MapRules.is_playable_available(unknown_id), "M1 unknown map is not playable")
	var gate_cfg := FormalMatchConfigScript.make(
		"spectate", -1, [2, 2, 2, 2], [0, 1, 2, 3], 20001, GRID,
		"elimination", 15, 0, 2, 5, false,
		unknown_id, 1, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0
	)
	var gate_formal_state: Dictionary = {
		"map_id": unknown_id,
		"map_version": 1,
		"territory_rule": MapRules.TERRITORY_CLASSIC,
		"initial_config": gate_cfg,
		"play_mode": "spectate",
		"human_faction": -1,
		"observed_faction": 0,
	}
	var save_identity: Dictionary = MapRules.parse_save_identity({
		"map_id": unknown_id,
		"map_version": 1,
		"formal_state": gate_formal_state,
	})
	t.that(not bool(save_identity.get("ok", true)), "M1 unknown map rejected by save identity")
	var codec_check: Dictionary = SaveGameCodec.validate_formal_state_block({"formal_state": gate_formal_state})
	t.that(not bool(codec_check.get("ok", true)), "M1 unknown map rejected by formal save codec")
	GameConfig.reset_runtime_defaults()
	_main = MainScene.new()
	_main.name = "MapDefinitionGate"
	_main.selected_grid_size = 20
	_main.selected_palette_name = "蓝色"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	get_root().add_child(_main)
	await process_frame
	t.that(not _main.start_formal_match(gate_cfg, false), "M1 unknown map rejected by normal formal entry")
	t.that(not _main.start_formal_match(gate_cfg, true), "M1 unknown map rejected by experimental entry flag")
	t.that(not bool(_main.runtime.formal_mode), "M1 rejected unknown map never enters formal runtime")
	var classic_cfg := FormalMatchConfigScript.make("spectate", -1, [2, 2, 2, 2], [0, 1, 2, 3], 20001, 20)
	t.that(_main.start_formal_match(classic_cfg), "M1 classic formal fixture starts for restore gate")
	await process_frame
	var map_before: String = str(_main.runtime.map_id)
	var formal_before: bool = bool(_main.runtime.formal_mode)
	var config_before: String = str(_main.runtime.formal_config.get("map_id", ""))
	t.that(not _main._restore_formal_state(gate_formal_state), "M1 unknown map rejected by formal restore")
	t.eq(bool(_main.runtime.formal_mode), formal_before, "M1 rejected restore leaves formal mode")
	t.eq(str(_main.runtime.map_id), map_before, "M1 rejected restore leaves runtime map identity")
	t.eq(str(_main.runtime.formal_config.get("map_id", "")), config_before, "M1 rejected restore leaves formal config")
