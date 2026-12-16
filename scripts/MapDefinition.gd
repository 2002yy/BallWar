extends RefCounted
class_name MapDefinition

# M1-0 map definition architecture.
#
# Formal 4/6/8-faction symmetric maps are regular polygons in normalized map
# space [-1, 1]^2 (square / hexagon / octagon) with exact rotational symmetry:
# - continuous boundary: regular polygon with N sides, edge midpoints at
#   angles k * TAU / N (spawn positions), inward directions toward center;
# - discrete territory: effective square-grid mask from cell centers inside the
#   polygon, then equal-angle sectors balanced symmetrically as far as the
#   square grid allows (sector counts differ by at most 1).
# - asymmetric maps use configurable faction profiles validated here instead of
#   ad-hoc core code. Legacy classic_plains keeps its own historical layout.
#
# This file is pure data/geometry (no RNG, no engine time, no world mutation).

const VERSION: int = 1
const SHAPE_SQUARE_4: String = "square_4"
const SHAPE_HEXAGON_6: String = "hexagon_6"
const SHAPE_OCTAGON_8: String = "octagon_8"
const SHAPE_IDS: Array[String] = [SHAPE_SQUARE_4, SHAPE_HEXAGON_6, SHAPE_OCTAGON_8]
const SHAPE_SIDES: Dictionary = {
	SHAPE_SQUARE_4: 4,
	SHAPE_HEXAGON_6: 6,
	SHAPE_OCTAGON_8: 8,
}
const GEOMETRY_EPSILON: float = 0.000001
const LAYOUT_LEGACY: String = "legacy_classic"
const LAYOUT_POLYGON_SECTOR: String = "polygon_equal_angle_sector"

const DESIGN_VERSION: int = 1
const ARCHETYPES: Array[String] = ["standard", "fortress", "industry", "expansion", "military"]
const FOUR_NATIONS_DESIGN_ID: String = "four_nations_conflict"
const FOUR_NATIONS_GRID: int = 40


static func is_shape(shape_id: String) -> bool:
	return SHAPE_SIDES.has(shape_id)


static func sides_for_shape(shape_id: String) -> int:
	return int(SHAPE_SIDES.get(shape_id, 0))


static func shape_for_faction_count(faction_count: int) -> String:
	for shape_id in SHAPE_IDS:
		if sides_for_shape(shape_id) == faction_count:
			return shape_id
	return ""


# --- continuous regular polygon boundary ------------------------------------

static func circumradius(shape_id: String) -> float:
	var sides: int = sides_for_shape(shape_id)
	if sides <= 0:
		return 0.0
	var offset: float = PI / float(sides)
	var max_coord: float = 0.0
	for k in range(sides):
		var angle: float = offset + float(k) * TAU / float(sides)
		max_coord = maxf(max_coord, maxf(absf(cos(angle)), absf(sin(angle))))
	if max_coord <= 0.0:
		return 0.0
	return 1.0 / max_coord


static func apothem(shape_id: String) -> float:
	var sides: int = sides_for_shape(shape_id)
	if sides <= 0:
		return 0.0
	return circumradius(shape_id) * cos(PI / float(sides))


# Edge midpoints are the spawn positions, at angles k * TAU / N starting east.
static func edge_normals(shape_id: String) -> Array:
	var out: Array = []
	var sides: int = sides_for_shape(shape_id)
	if sides <= 0:
		return out
	for k in range(sides):
		var angle: float = float(k) * TAU / float(sides)
		out.append(Vector2(cos(angle), sin(angle)))
	return out


static func polygon_vertices(shape_id: String) -> Array:
	var out: Array = []
	var sides: int = sides_for_shape(shape_id)
	if sides <= 0:
		return out
	var radius: float = circumradius(shape_id)
	var offset: float = PI / float(sides)
	for k in range(sides):
		var angle: float = offset + float(k) * TAU / float(sides)
		out.append(Vector2(cos(angle), sin(angle)) * radius)
	return out


static func edge_midpoints(shape_id: String, inset_ratio: float = 0.0) -> Array:
	var out: Array = []
	var radius: float = apothem(shape_id) * (1.0 - clampf(inset_ratio, 0.0, 0.9))
	for normal in edge_normals(shape_id):
		out.append(normal * radius)
	return out


static func spawn_directions(shape_id: String) -> Array:
	var out: Array = []
	for normal in edge_normals(shape_id):
		out.append((-normal).normalized())
	return out


# Convex regular polygon test: for every edge outward unit normal u_k,
# point.dot(u_k) <= apothem. Boundary is exact under rotation by TAU / N.
static func polygon_contains(shape_id: String, point: Vector2, eps: float = GEOMETRY_EPSILON) -> bool:
	if not is_shape(shape_id) or not point.is_finite():
		return false
	var ap: float = apothem(shape_id)
	for normal in edge_normals(shape_id):
		if point.dot(normal) > ap + eps:
			return false
	return true


static func rotate_point(point: Vector2, angle: float) -> Vector2:
	return point.rotated(angle)


# --- effective square-grid mask, sectors and balanced partition -------------

static func normalized_cell_center(cell: Vector2i, grid_size: int) -> Vector2:
	var g: float = float(grid_size)
	return Vector2((float(cell.x) + 0.5) / g * 2.0 - 1.0, (float(cell.y) + 0.5) / g * 2.0 - 1.0)


static func effective_mask(shape_id: String, grid_size: int) -> Array:
	if not is_shape(shape_id) or grid_size <= 0:
		return []
	var rows: Array = []
	for y in range(grid_size):
		var row: Array[bool] = []
		for x in range(grid_size):
			row.append(polygon_contains(shape_id, normalized_cell_center(Vector2i(x, y), grid_size)))
		rows.append(row)
	return rows


static func mask_cell_count(shape_id: String, grid_size: int) -> int:
	var total: int = 0
	for row in effective_mask(shape_id, grid_size):
		for inside in row:
			if bool(inside):
				total += 1
	return total


# Sector k is centered on edge midpoint direction k * TAU / N; boundaries lie
# halfway between neighboring spawn directions.
static func sector_for_point(point: Vector2, faction_count: int) -> int:
	if faction_count <= 0:
		return -1
	if not point.is_finite():
		return -1
	if point.length_squared() <= 1e-12:
		return 0
	var angle: float = atan2(point.y, point.x)
	if angle < 0.0:
		angle += TAU
	var step: float = TAU / float(faction_count)
	var index: int = int(floor((angle + step * 0.5) / step)) % faction_count
	if index < 0:
		index += faction_count
	return index


static func _nearest_inside_cell(mask: Array, grid_size: int, target: Vector2) -> Vector2i:
	var best := Vector2i(-1, -1)
	var best_distance: float = INF
	for y in range(grid_size):
		for x in range(grid_size):
			if not bool(mask[y][x]):
				continue
			var center: Vector2 = normalized_cell_center(Vector2i(x, y), grid_size)
			var distance: float = center.distance_squared_to(target)
			if distance < best_distance - 1e-12 \
				or (absf(distance - best_distance) <= 1e-12 and (best.x < 0 or y < best.y or (y == best.y and x < best.x))):
				best_distance = distance
				best = Vector2i(x, y)
	return best


# Spawn cells: nearest playable cell to each edge midpoint moved inward by
# `inset_cells` square-grid cells. Guaranteed distinct when possible.
static func spawn_cells(shape_id: String, grid_size: int, inset_cells: float = 1.5) -> Array:
	var out: Array = []
	if not is_shape(shape_id) or grid_size <= 0:
		return out
	var mask: Array = effective_mask(shape_id, grid_size)
	var ap: float = apothem(shape_id)
	var inset_norm: float = clampf(inset_cells, 0.0, float(grid_size) * 0.25) * 2.0 / float(grid_size)
	var used: Dictionary = {}
	for normal in edge_normals(shape_id):
		var target: Vector2 = normal * maxf(0.0, ap - inset_norm)
		var cell: Vector2i = _nearest_inside_cell(mask, grid_size, target)
		if used.has(cell):
			# Deterministic fallback: nearest unused inside cell to the target.
			var best := Vector2i(-1, -1)
			var best_distance: float = INF
			for y in range(grid_size):
				for x in range(grid_size):
					if not bool(mask[y][x]) or used.has(Vector2i(x, y)):
						continue
					var center: Vector2 = normalized_cell_center(Vector2i(x, y), grid_size)
					var distance: float = center.distance_squared_to(target)
					if distance < best_distance - 1e-12 \
						or (absf(distance - best_distance) <= 1e-12 and (best.x < 0 or y < best.y or (y == best.y and x < best.x))):
						best_distance = distance
						best = Vector2i(x, y)
			cell = best
		if cell.x >= 0:
			used[cell] = true
			out.append(cell)
	return out


# Equal-angle initial sectors on playable cells, then deterministic frontier
# rebalancing so faction cell counts differ by at most one. Mask-excluded
# cells carry owner -1.
static func partition_cells(shape_id: String, grid_size: int, faction_count: int = -1) -> Dictionary:
	var sides: int = sides_for_shape(shape_id)
	if sides <= 0 or grid_size <= 0:
		return {"ok": false, "error": "invalid shape or grid"}
	if faction_count <= 0:
		faction_count = sides
	if faction_count != sides:
		return {"ok": false, "error": "faction_count must match polygon sides"}
	var mask: Array = effective_mask(shape_id, grid_size)
	var owners: Array = []
	var counts: Array[int] = []
	for f in range(faction_count):
		counts.append(0)
	var total: int = 0
	for y in range(grid_size):
		var row: Array[int] = []
		for x in range(grid_size):
			if bool(mask[y][x]):
				var sector: int = sector_for_point(normalized_cell_center(Vector2i(x, y), grid_size), faction_count)
				row.append(sector)
				counts[sector] += 1
				total += 1
			else:
				row.append(-1)
		owners.append(row)
	var normals: Array = edge_normals(shape_id)
	var guard: int = 0
	while guard < total * 8 + 8:
		guard += 1
		# Only cyclic neighbors share a sector border; move a frontier cell
		# from the richer side to the poorer side of the largest adjacent gap.
		var donor: int = -1
		var receiver: int = -1
		var best_diff: int = 1
		for d in range(faction_count):
			for r in [(d + 1) % faction_count, (d - 1 + faction_count) % faction_count]:
				var diff: int = counts[d] - counts[r]
				if diff > best_diff:
					best_diff = diff
					donor = d
					receiver = r
		if donor < 0 or receiver < 0 or donor == receiver:
			break
		# Move a frontier cell of the donor adjacent to the receiver. Prefer the
		# cell closest to the receiver's edge-midpoint direction for determinism.
		var best_cell := Vector2i(-1, -1)
		var best_score: float = -INF
		for y in range(grid_size):
			for x in range(grid_size):
				if int(owners[y][x]) != donor:
					continue
				var adjacent: bool = false
				for delta in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
					var nx: int = x + delta.x
					var ny: int = y + delta.y
					if nx < 0 or ny < 0 or nx >= grid_size or ny >= grid_size:
						continue
					if int(owners[ny][nx]) == receiver:
						adjacent = true
						break
				if not adjacent:
					continue
				var point: Vector2 = normalized_cell_center(Vector2i(x, y), grid_size)
				var score: float = point.dot(normals[receiver])
				if score > best_score + 1e-12 \
					or (absf(score - best_score) <= 1e-12 and (best_cell.x < 0 or y < best_cell.y or (y == best_cell.y and x < best_cell.x))):
					best_score = score
					best_cell = Vector2i(x, y)
		if best_cell.x < 0:
			break
		owners[best_cell.y][best_cell.x] = receiver
		counts[donor] -= 1
		counts[receiver] += 1
	# Recount from the final grid so the returned counts are authoritative.
	for f in range(faction_count):
		counts[f] = 0
	for row in owners:
		for owner in row:
			if int(owner) >= 0:
				counts[int(owner)] += 1
	var spread: int = _count_range(counts)
	return {
		"ok": spread <= 1,
		"error": "" if spread <= 1 else "partition could not be balanced",
		"shape": shape_id,
		"grid_size": grid_size,
		"faction_count": faction_count,
		"mask": mask,
		"owners": owners,
		"counts": counts,
		"total": total,
		"spread": spread,
	}


static func _count_range(counts: Array) -> int:
	if counts.is_empty():
		return 0
	var lo: int = int(counts[0])
	var hi: int = int(counts[0])
	for value in counts:
		lo = mini(lo, int(value))
		hi = maxi(hi, int(value))
	return hi - lo


static func validate_partition(shape_id: String, grid_size: int, faction_count: int, owners: Array) -> Dictionary:
	var sides: int = sides_for_shape(shape_id)
	if sides <= 0 or grid_size <= 0 or faction_count != sides:
		return {"ok": false, "error": "partition identity"}
	if not owners is Array or (owners as Array).size() != grid_size:
		return {"ok": false, "error": "partition rows"}
	var mask: Array = effective_mask(shape_id, grid_size)
	var counts: Array[int] = []
	for f in range(faction_count):
		counts.append(0)
	for y in range(grid_size):
		var row = owners[y]
		if not row is Array or (row as Array).size() != grid_size:
			return {"ok": false, "error": "partition row shape"}
		for x in range(grid_size):
			var owner_raw = row[x]
			if not owner_raw is int:
				return {"ok": false, "error": "partition owner type"}
			var owner: int = int(owner_raw)
			if not bool(mask[y][x]):
				if owner != -1:
					return {"ok": false, "error": "partition excluded cell owned"}
			else:
				if owner < 0 or owner >= faction_count:
					return {"ok": false, "error": "partition playable cell owner"}
				counts[owner] += 1
	var spread: int = _count_range(counts)
	if spread > 1:
		return {"ok": false, "error": "partition unbalanced"}
	return {"ok": true, "error": "", "counts": counts, "spread": spread}


# --- asymmetric map profile schema ------------------------------------------

static func _is_int(value) -> bool:
	return typeof(value) == TYPE_INT


static func four_nations_candidate_design() -> Dictionary:
	# Candidate M1-4 design data. Values are experimental design candidates,
	# not simulated balance results. Total cells 1600 on a 40x40 map.
	return {
		"design_id": FOUR_NATIONS_DESIGN_ID,
		"version": DESIGN_VERSION,
		"display": "四国纷争",
		"grid_size": FOUR_NATIONS_GRID,
		"faction_count": 4,
		"status": "candidate",
		"layout": LAYOUT_LEGACY,
		"profiles": [
			{
				"faction": 0, "archetype": "fortress", "display": "要塞",
				"initial_cells": 336, "initial_control_balls": 1, "turret_level": 1,
				"turret_count": 1, "defense_wall_groups": 2,
				"extra_resources": {"reserve": 0, "materials": 0, "fire_inventory": 0},
			},
			{
				"faction": 1, "archetype": "industry", "display": "工业",
				"initial_cells": 380, "initial_control_balls": 2, "turret_level": 1,
				"turret_count": 1, "defense_wall_groups": 0,
				"extra_resources": {"reserve": 0, "materials": 0, "fire_inventory": 0},
			},
			{
				"faction": 2, "archetype": "expansion", "display": "扩张",
				"initial_cells": 504, "initial_control_balls": 1, "turret_level": 1,
				"turret_count": 1, "defense_wall_groups": 0,
				"extra_resources": {"reserve": 0, "materials": 0, "fire_inventory": 0},
			},
			{
				"faction": 3, "archetype": "military", "display": "军事",
				"initial_cells": 380, "initial_control_balls": 1, "turret_level": 2,
				"turret_count": 1, "defense_wall_groups": 0,
				"extra_resources": {"reserve": 0, "materials": 0, "fire_inventory": 0},
			},
		],
	}


static func design_faction_share(design: Dictionary, faction_id: int) -> float:
	var profiles = design.get("profiles", [])
	if not profiles is Array:
		return 0.0
	var total_cells: int = 0
	var faction_cells: int = 0
	for raw in profiles:
		if not raw is Dictionary:
			continue
		var cells: int = int(raw.get("initial_cells", 0))
		total_cells += cells
		if int(raw.get("faction", -1)) == faction_id:
			faction_cells = cells
	if total_cells <= 0:
		return 0.0
	return float(faction_cells) / float(total_cells)


static func validate_design(design) -> Dictionary:
	if not design is Dictionary:
		return {"ok": false, "error": "map design is not a dictionary"}
	var d: Dictionary = design
	if not d.get("design_id") is String or str(d.get("design_id", "")).is_empty():
		return {"ok": false, "error": "design id"}
	if not _is_int(d.get("version")) or int(d.get("version")) != DESIGN_VERSION:
		return {"ok": false, "error": "design version"}
	if not d.get("display") is String or str(d.get("display", "")).is_empty():
		return {"ok": false, "error": "design display"}
	var grid_raw = d.get("grid_size")
	var count_raw = d.get("faction_count")
	if not _is_int(grid_raw) or not _is_int(count_raw):
		return {"ok": false, "error": "design grid/faction type"}
	var grid_size: int = int(grid_raw)
	var faction_count: int = int(count_raw)
	if grid_size <= 0 or grid_size > 200:
		return {"ok": false, "error": "design grid range"}
	if faction_count < 2 or faction_count > 8:
		return {"ok": false, "error": "design faction count"}
	var profiles = d.get("profiles")
	if not profiles is Array or (profiles as Array).size() != faction_count:
		return {"ok": false, "error": "design profiles shape"}
	var check: Dictionary = validate_faction_profiles(profiles, faction_count, grid_size)
	if not bool(check.get("ok", false)):
		return check
	var total_cells: int = int(check.get("total_cells", 0))
	if total_cells > grid_size * grid_size:
		return {"ok": false, "error": "design territory exceeds grid"}
	return {"ok": true, "error": "", "total_cells": total_cells}


static func validate_faction_profiles(profiles: Array, expected_count: int, grid_size: int) -> Dictionary:
	if expected_count < 2 or expected_count > 8:
		return {"ok": false, "error": "profile faction count"}
	if profiles.size() != expected_count:
		return {"ok": false, "error": "profile list size"}
	var seen: Dictionary = {}
	var total_cells: int = 0
	for raw in profiles:
		if not raw is Dictionary:
			return {"ok": false, "error": "profile entry"}
		var p: Dictionary = raw
		for key in ["faction", "initial_cells", "initial_control_balls", "turret_level", "turret_count", "defense_wall_groups"]:
			if not _is_int(p.get(key)):
				return {"ok": false, "error": "profile integer field: %s" % key}
		var faction: int = int(p.get("faction"))
		if faction < 0 or faction >= expected_count or seen.has(faction):
			return {"ok": false, "error": "profile faction id"}
		seen[faction] = true
		var archetype = p.get("archetype")
		if not archetype is String or not ARCHETYPES.has(str(archetype)):
			return {"ok": false, "error": "profile archetype"}
		var cells: int = int(p.get("initial_cells"))
		if cells <= 0 or cells > grid_size * grid_size:
			return {"ok": false, "error": "profile initial_cells"}
		total_cells += cells
		var balls: int = int(p.get("initial_control_balls"))
		if balls < 1 or balls > GameConfig.MAX_CONTROL_BALLS_PER_CHAMBER:
			return {"ok": false, "error": "profile initial_control_balls"}
		var level: int = int(p.get("turret_level"))
		if level < 1 or level > GameConfig.TURRET_UPGRADE_MAX_LEVEL + 1:
			return {"ok": false, "error": "profile turret_level"}
		var turret_count: int = int(p.get("turret_count"))
		if turret_count < 1 or turret_count > 4:
			return {"ok": false, "error": "profile turret_count"}
		var walls: int = int(p.get("defense_wall_groups"))
		if walls < 0 or walls > 16:
			return {"ok": false, "error": "profile defense_wall_groups"}
		var resources = p.get("extra_resources")
		if not resources is Dictionary:
			return {"ok": false, "error": "profile extra_resources"}
		for key in (resources as Dictionary).keys():
			if not (key in ["reserve", "materials", "fire_inventory"]):
				return {"ok": false, "error": "profile extra resource key"}
			var value = (resources as Dictionary)[key]
			if not _is_int(value) or int(value) < 0:
				return {"ok": false, "error": "profile extra resource value"}
	if total_cells <= 0 or total_cells > grid_size * grid_size:
		return {"ok": false, "error": "profile territory total"}
	return {"ok": true, "error": "", "total_cells": total_cells}
