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
#
# GRID INDEX CONTRACT (M1-0 review): all grid arrays in this file use the SAME
# order as runtime Battlefield: outer index x (column), inner index y (row):
#   mask[x][y], owners[x][y], owners[cell.x][cell.y].
# Invalid/outside-map cells are tracked ONLY by the boolean effective mask.
# They carry CELL_EXCLUDED (-1), never a neutral owner, and must not be mixed
# with neutral territory (effective_owner() + explicit is_neutral_cell owner).
# Continuous physical spawn positions are edge midpoints in normalized map space
# (or map-local pixels via edge_midpoints_local); they are never snapped to
# grid cells. spawn_cells() is only the discrete spawn-cell ownership query.

const VERSION: int = 1
const GRID_INDEX_ORDER: String = "x_outer_y_inner"
const CELL_EXCLUDED: int = -1
# Classic four-faction saves/runtime use neutral owner 4. Maps with 5+ factions
# use neutral owner 8 so faction id 4 (purple) is never mistaken for neutral.
# Callers must pass the runtime neutral owner explicitly to is_neutral_cell().
const RUNTIME_NEUTRAL_OWNER: int = 4
const RUNTIME_NEUTRAL_OWNER_MULTI: int = 8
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


static func neutral_owner_for_faction_count(faction_count: int) -> int:
	return RUNTIME_NEUTRAL_OWNER if faction_count <= 4 else RUNTIME_NEUTRAL_OWNER_MULTI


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


# Continuous physical spawn positions in map-local pixels [0, map_size]^2.
# Exact rotation symmetry comes from the analytic edge normals; no grid snap.
static func edge_midpoints_local(shape_id: String, map_size: float, inset_ratio: float = 0.0) -> Array:
	var out: Array = []
	if not is_finite(map_size) or map_size <= 0.0:
		return out
	var center := Vector2(map_size * 0.5, map_size * 0.5)
	for point in edge_midpoints(shape_id, inset_ratio):
		out.append(center + (point as Vector2) * (map_size * 0.5))
	return out


static func rotate_point_around_center(point: Vector2, center: Vector2, angle: float) -> Vector2:
	return center + (point - center).rotated(angle)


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


# Returns mask[x][y] (outer x, inner y), matching runtime Battlefield owners.
static func effective_mask(shape_id: String, grid_size: int) -> Array:
	if not is_shape(shape_id) or grid_size <= 0:
		return []
	var columns: Array = []
	for x in range(grid_size):
		var column: Array[bool] = []
		for y in range(grid_size):
			column.append(polygon_contains(shape_id, normalized_cell_center(Vector2i(x, y), grid_size)))
		columns.append(column)
	return columns


static func is_effective_cell(mask: Array, cell: Vector2i) -> bool:
	if cell.x < 0 or cell.y < 0 or cell.x >= mask.size():
		return false
	var column = mask[cell.x]
	if not column is Array or cell.y >= (column as Array).size():
		return false
	return bool(column[cell.y])


# Single authoritative lookup: outside the effective mask is always CELL_EXCLUDED
# regardless of any raw owners value; playable cells may carry a faction id or
# the runtime neutral owner (4 classic / 8 for 5+ factions), never CELL_EXCLUDED.
static func effective_owner(mask: Array, owners: Array, cell: Vector2i) -> int:
	if not is_effective_cell(mask, cell):
		return CELL_EXCLUDED
	if cell.x >= owners.size():
		return CELL_EXCLUDED
	var column = owners[cell.x]
	if not column is Array or cell.y >= (column as Array).size():
		return CELL_EXCLUDED
	return int(column[cell.y])


# Neutral classification is caller-explicit: `neutral_owner` must be the
# runtime neutral sentinel for this match (4 for classic <=4 factions, 8 for
# 5+ factions). No default is provided so generic geometry can never silently
# treat faction id 4 (purple on six/eight-faction maps) as neutral territory.
static func is_neutral_cell(mask: Array, owners: Array, cell: Vector2i, neutral_owner: int) -> bool:
	return is_effective_cell(mask, cell) and effective_owner(mask, owners, cell) == neutral_owner


static func mask_cell_count(shape_id: String, grid_size: int) -> int:
	var total: int = 0
	for column in effective_mask(shape_id, grid_size):
		for inside in column:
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
	for x in range(grid_size):
		for y in range(grid_size):
			if not bool(mask[x][y]):
				continue
			var center: Vector2 = normalized_cell_center(Vector2i(x, y), grid_size)
			var distance: float = center.distance_squared_to(target)
			if distance < best_distance - 1e-12 \
				or (absf(distance - best_distance) <= 1e-12 and (best.x < 0 or x < best.x or (x == best.x and y < best.y))):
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
			for x in range(grid_size):
				for y in range(grid_size):
					if not bool(mask[x][y]) or used.has(Vector2i(x, y)):
						continue
					var center: Vector2 = normalized_cell_center(Vector2i(x, y), grid_size)
					var distance: float = center.distance_squared_to(target)
					if distance < best_distance - 1e-12 \
						or (absf(distance - best_distance) <= 1e-12 and (best.x < 0 or x < best.x or (x == best.x and y < best.y))):
						best_distance = distance
						best = Vector2i(x, y)
			cell = best
		if cell.x >= 0:
			used[cell] = true
			out.append(cell)
	return out


# All 4-neighbor connected components of one faction inside the effective mask,
# each a sorted Array[Vector2i]. Deterministic order (scan x then y).
static func _faction_components(owners: Array, mask: Array, grid_size: int, faction_id: int) -> Array:
	var remaining: Dictionary = {}
	for x in range(grid_size):
		for y in range(grid_size):
			if bool(mask[x][y]) and int(owners[x][y]) == faction_id:
				remaining[Vector2i(x, y)] = true
	var components: Array = []
	while not remaining.is_empty():
		var start: Vector2i = remaining.keys()[0]
		var seen: Dictionary = {start: true}
		var stack: Array = [start]
		var cells: Array = []
		while not stack.is_empty():
			var cell: Vector2i = stack.pop_back()
			cells.append(cell)
			for delta in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var nx: int = cell.x + delta.x
				var ny: int = cell.y + delta.y
				if nx < 0 or ny < 0 or nx >= grid_size or ny >= grid_size:
					continue
				var next := Vector2i(nx, ny)
				if seen.has(next) or not remaining.has(next):
					continue
				seen[next] = true
				stack.append(next)
		for cell in cells:
			remaining.erase(cell)
		cells.sort_custom(func(a, b): return a.x < b.x or (a.x == b.x and a.y < b.y))
		components.append(cells)
	return components


# 4-neighbor connected component check for one faction inside the effective mask.
static func faction_connected(owners: Array, mask: Array, grid_size: int, faction_id: int) -> bool:
	return _faction_components(owners, mask, grid_size, faction_id).size() == 1


# Every edge-midpoint spawn cell (in edge order) must be playable and owned by
# its matching sector faction, and spawn cells must be distinct.
static func spawn_ownership_ok(shape_id: String, grid_size: int, faction_count: int, owners: Array) -> bool:
	if not is_shape(shape_id) or grid_size <= 0 or faction_count != sides_for_shape(shape_id):
		return false
	var mask: Array = effective_mask(shape_id, grid_size)
	var cells: Array = spawn_cells(shape_id, grid_size)
	if cells.size() != faction_count:
		return false
	var seen: Dictionary = {}
	for i in range(cells.size()):
		var cell: Vector2i = cells[i]
		if seen.has(cell):
			return false
		seen[cell] = true
		if not is_effective_cell(mask, cell):
			return false
		if effective_owner(mask, owners, cell) != i:
			return false
	return true


# Equal-angle initial sectors on playable cells, then deterministic frontier
# rebalancing so faction cell counts differ by at most one. Mask-excluded
# cells carry CELL_EXCLUDED (-1), never a neutral owner. Requires each faction
# territory to stay 4-connected and keep its edge-midpoint spawn cell.
# First-batch polygon_equal_angle_sector layout uses one faction per side; this
# one-to-one rule is scoped to that layout, not a permanent generic map rule.
static func partition_cells(shape_id: String, grid_size: int, faction_count: int = -1) -> Dictionary:
	var sides: int = sides_for_shape(shape_id)
	if sides <= 0 or grid_size <= 0:
		return {"ok": false, "error": "invalid shape or grid"}
	if faction_count <= 0:
		faction_count = sides
	if faction_count != sides:
		return {"ok": false, "error": "polygon_equal_angle_sector currently requires one faction per side"}
	var mask: Array = effective_mask(shape_id, grid_size)
	var spawn_list: Array = spawn_cells(shape_id, grid_size)
	var owners: Array = []
	var counts: Array[int] = []
	for f in range(faction_count):
		counts.append(0)
	var total: int = 0
	for x in range(grid_size):
		var column: Array[int] = []
		for y in range(grid_size):
			if bool(mask[x][y]):
				var sector: int = sector_for_point(normalized_cell_center(Vector2i(x, y), grid_size), faction_count)
				column.append(sector)
				counts[sector] += 1
				total += 1
			else:
				column.append(CELL_EXCLUDED)
		owners.append(column)
	# Spawn cell ownership is a hard constraint for the initial partition.
	for i in range(spawn_list.size()):
		var spawn_cell: Vector2i = spawn_list[i]
		if int(owners[spawn_cell.x][spawn_cell.y]) != i:
			owners[spawn_cell.x][spawn_cell.y] = i
	# Recount after spawn fixes so repair prefers smaller receivers.
	for f in range(faction_count):
		counts[f] = 0
	for column in owners:
		for owner in column:
			if int(owner) >= 0:
				counts[int(owner)] += 1
	# Connectivity repair: equal-angle wedges near the polygon center can leave
	# diagonally isolated cells on the square grid (e.g. octagon central cells).
	# Attach each non-spawn component to the adjacent sector sharing the most
	# edges (lowest id tie-break) so every faction starts 4-connected.
	var repair_guard: int = 0
	while repair_guard < total * 2 + 8:
		repair_guard += 1
		var repaired: bool = false
		for f in range(faction_count):
			var comps: Array = _faction_components(owners, mask, grid_size, f)
			if comps.size() <= 1:
				continue
			var spawn_cell_f: Vector2i = spawn_list[f] if f < spawn_list.size() else Vector2i(-1, -1)
			for comp in comps:
				var has_spawn: bool = false
				for cell in comp:
					if cell == spawn_cell_f:
						has_spawn = true
						break
				if has_spawn:
					continue
				var border: Dictionary = {}
				for cell in comp:
					for delta in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
						var nx: int = cell.x + delta.x
						var ny: int = cell.y + delta.y
						if nx < 0 or ny < 0 or nx >= grid_size or ny >= grid_size:
							continue
						if not bool(mask[nx][ny]):
							continue
						var other: int = int(owners[nx][ny])
						if other < 0 or other == f or other >= faction_count:
							continue
						border[other] = int(border.get(other, 0)) + 1
				var receiver: int = -1
				var best_border: int = 0
				var best_receiver_count: int = 2147483647
				for other in border.keys():
					var candidate_other: int = int(other)
					var edges: int = int(border[other])
					var candidate_count: int = int(counts[candidate_other])
					if candidate_count < best_receiver_count \
						or (candidate_count == best_receiver_count and edges > best_border) \
						or (candidate_count == best_receiver_count and edges == best_border and (receiver < 0 or candidate_other < receiver)):
						best_receiver_count = candidate_count
						best_border = edges
						receiver = candidate_other
				if receiver < 0:
					continue
				for cell in comp:
					owners[cell.x][cell.y] = receiver
				counts[f] -= (comp as Array).size()
				counts[receiver] += (comp as Array).size()
				repaired = true
				break
			if repaired:
				break
		if not repaired:
			break
	# Recount after repair so balance decisions use authoritative counts.
	for f in range(faction_count):
		counts[f] = 0
	for column in owners:
		for owner in column:
			if int(owner) >= 0:
				counts[int(owner)] += 1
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
		for x in range(grid_size):
			for y in range(grid_size):
				if int(owners[x][y]) != donor:
					continue
				if spawn_list.size() > donor and Vector2i(x, y) == spawn_list[donor]:
					continue
				var adjacent: bool = false
				for delta in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
					var nx: int = x + delta.x
					var ny: int = y + delta.y
					if nx < 0 or ny < 0 or nx >= grid_size or ny >= grid_size:
						continue
					if int(owners[nx][ny]) == receiver:
						adjacent = true
						break
				if not adjacent:
					continue
				var point: Vector2 = normalized_cell_center(Vector2i(x, y), grid_size)
				var score: float = point.dot(normals[receiver])
				if not (score > best_score + 1e-12 \
					or (absf(score - best_score) <= 1e-12 and (best_cell.x < 0 or x < best_cell.x or (x == best_cell.x and y < best_cell.y)))):
					continue
				# Moving a frontier cell must not disconnect the donor sector.
				owners[x][y] = receiver
				var donor_stays_connected: bool = faction_connected(owners, mask, grid_size, donor)
				owners[x][y] = donor
				if not donor_stays_connected:
					continue
				best_score = score
				best_cell = Vector2i(x, y)
		if best_cell.x < 0:
			break
		owners[best_cell.x][best_cell.y] = receiver
		counts[donor] -= 1
		counts[receiver] += 1
	# Recount from the final grid so the returned counts are authoritative.
	for f in range(faction_count):
		counts[f] = 0
	for column in owners:
		for owner in column:
			if int(owner) >= 0:
				counts[int(owner)] += 1
	var spread: int = _count_range(counts)
	var connected: bool = true
	for f in range(faction_count):
		if not faction_connected(owners, mask, grid_size, f):
			connected = false
			break
	var spawn_owned: bool = spawn_ownership_ok(shape_id, grid_size, faction_count, owners)
	var ok: bool = spread <= 1 and connected and spawn_owned
	var error: String = ""
	if spread > 1:
		error = "partition could not be balanced"
	elif not connected:
		error = "partition sector disconnected"
	elif not spawn_owned:
		error = "partition spawn cell ownership"
	return {
		"ok": ok,
		"error": error,
		"shape": shape_id,
		"grid_size": grid_size,
		"faction_count": faction_count,
		"mask": mask,
		"owners": owners,
		"counts": counts,
		"total": total,
		"excluded": grid_size * grid_size - total,
		"spread": spread,
		"connected": connected,
		"spawn_owned": spawn_owned,
	}


# Rotate the inner disc as a permutation of cells, preserving the exact
# starting area per seat and all perimeter spawns. Two components by design.
static func bridgeheads(grid: int) -> Dictionary:
	var part := partition_cells(SHAPE_OCTAGON_8, grid, 8)
	if not part.ok:
		return part
	var src: Array = part.owners
	var out := src.duplicate(true)
	for x in grid:
		for y in grid:
			var offset := Vector2(x + 0.5, y + 0.5) - Vector2.ONE * (grid * 0.5)
			if offset.length_squared() <= 196:
				out[grid - 1 - y][x] = src[x][y]
	part.owners = out
	part.connected = false
	return part


static func _count_range(counts: Array) -> int:
	if counts.is_empty():
		return 0
	var lo: int = int(counts[0])
	var hi: int = int(counts[0])
	for value in counts:
		lo = mini(lo, int(value))
		hi = maxi(hi, int(value))
	return hi - lo


# M1-4 T0: generic map-defined initial territory from disjoint axis-aligned
# rectangles. Every grid cell must be assigned exactly once; it returns owners[x][y]
# in the same x-outer/y-inner order as runtime Battlefield. Overlap, gaps,
# out-of-bounds and unknown faction ids fail without partial output.
static func fill_region_owners(regions: Array, grid_size: int, faction_count: int) -> Dictionary:
	if regions.is_empty() or grid_size <= 0 or faction_count < 2 or faction_count > 8:
		return {"ok": false, "error": "invalid region input", "owners": [], "counts": []}
	var owners: Array = []
	for x in range(grid_size):
		var column: Array[int] = []
		for y in range(grid_size):
			column.append(CELL_EXCLUDED)
		owners.append(column)
	var seen_factions: Dictionary = {}
	for raw_region in regions:
		if not raw_region is Dictionary:
			return {"ok": false, "error": "region entry", "owners": [], "counts": []}
		var region: Dictionary = raw_region
		var faction_raw = region.get("faction", null)
		if not (faction_raw is int) or int(faction_raw) < 0 or int(faction_raw) >= faction_count:
			return {"ok": false, "error": "region faction", "owners": [], "counts": []}
		var faction: int = int(faction_raw)
		seen_factions[faction] = true
		var rects = region.get("rects", [])
		if not rects is Array or (rects as Array).is_empty():
			return {"ok": false, "error": "region rects", "owners": [], "counts": []}
		for raw_rect in rects:
			if not raw_rect is Array or (raw_rect as Array).size() != 4:
				return {"ok": false, "error": "region rect shape", "owners": [], "counts": []}
			var rect: Array = raw_rect
			for value in rect:
				if not (value is int):
					return {"ok": false, "error": "region rect integer", "owners": [], "counts": []}
			var ox: int = int(rect[0])
			var oy: int = int(rect[1])
			var width: int = int(rect[2])
			var height: int = int(rect[3])
			if width <= 0 or height <= 0 or ox < 0 or oy < 0 or ox + width > grid_size or oy + height > grid_size:
				return {"ok": false, "error": "region rect bounds", "owners": [], "counts": []}
			for x in range(ox, ox + width):
				for y in range(oy, oy + height):
					if int(owners[x][y]) != CELL_EXCLUDED:
						return {"ok": false, "error": "region rect overlap", "owners": [], "counts": []}
					owners[x][y] = faction
	if seen_factions.size() != faction_count:
		return {"ok": false, "error": "region faction missing", "owners": [], "counts": []}
	var counts: Array[int] = []
	for _f in range(faction_count):
		counts.append(0)
	for x in range(grid_size):
		for y in range(grid_size):
			var owner: int = int(owners[x][y])
			if owner == CELL_EXCLUDED:
				return {"ok": false, "error": "region grid gap", "owners": [], "counts": []}
			counts[owner] += 1
	for faction_id in range(faction_count):
		if counts[faction_id] <= 0:
			return {"ok": false, "error": "region faction empty", "owners": [], "counts": []}
	return {"ok": true, "error": "", "owners": owners, "counts": counts, "total": grid_size * grid_size}


# M1-5: map-defined polygon territory inside the effective polygon mask. The
# inner faction owns the polygon scaled by inner_scale around the centre; every
# remaining effective cell goes to an outer faction via the deterministic
# equal-angle sector rule. Excluded cells stay CELL_EXCLUDED (-1). This decouples
# polygon geometry from faction count (e.g. hexagon geometry with 7 factions).
static func partition_cells_inner_region(
	shape_id: String,
	grid_size: int,
	inner_faction: int,
	inner_scale: float,
	outer_factions: Array,
	faction_count: int = -1
) -> Dictionary:
	if not is_shape(shape_id) or grid_size <= 0:
		return {"ok": false, "error": "invalid shape or grid"}
	if not is_finite(inner_scale) or inner_scale <= 0.0 or inner_scale >= 1.0:
		return {"ok": false, "error": "invalid inner scale"}
	var outer_count: int = outer_factions.size()
	if outer_count < 1 or outer_count > 7:
		return {"ok": false, "error": "invalid outer faction count"}
	var total_factions: int = faction_count if faction_count > 0 else outer_count + 1
	if total_factions < 2 or total_factions > 8 or total_factions != outer_count + 1:
		return {"ok": false, "error": "faction count mismatch"}
	if inner_faction < 0 or inner_faction >= total_factions:
		return {"ok": false, "error": "invalid inner faction"}
	var seen: Dictionary = {inner_faction: true}
	for raw_outer in outer_factions:
		if not (raw_outer is int):
			return {"ok": false, "error": "outer faction type"}
		var outer: int = int(raw_outer)
		if outer < 0 or outer >= total_factions or seen.has(outer):
			return {"ok": false, "error": "invalid outer faction"}
		seen[outer] = true
	var mask: Array = effective_mask(shape_id, grid_size)
	var normals: Array = edge_normals(shape_id)
	var inner_limit: float = apothem(shape_id) * inner_scale
	var owners: Array = []
	var counts: Array[int] = []
	for _f in range(total_factions):
		counts.append(0)
	var total: int = 0
	var excluded: int = 0
	for x in range(grid_size):
		var column: Array[int] = []
		for y in range(grid_size):
			if not bool(mask[x][y]):
				column.append(CELL_EXCLUDED)
				excluded += 1
				continue
			var point: Vector2 = normalized_cell_center(Vector2i(x, y), grid_size)
			var inside_inner: bool = true
			for normal in normals:
				if point.dot(normal) > inner_limit + GEOMETRY_EPSILON:
					inside_inner = false
					break
			var owner: int = inner_faction
			if not inside_inner:
				var sector: int = sector_for_point(point, outer_count)
				owner = int(outer_factions[sector])
			column.append(owner)
			counts[owner] += 1
			total += 1
		owners.append(column)
	var all_present: bool = true
	var connected: bool = true
	for faction_id in range(total_factions):
		if counts[faction_id] <= 0:
			all_present = false
		if counts[faction_id] > 0 and not faction_connected(owners, mask, grid_size, faction_id):
			connected = false
	var ok: bool = all_present and connected
	var error: String = ""
	if not all_present:
		error = "inner/sector partition has empty faction"
	elif not connected:
		error = "inner/sector partition disconnected"
	return {
		"ok": ok,
		"error": error,
		"shape": shape_id,
		"grid_size": grid_size,
		"faction_count": total_factions,
		"inner_faction": inner_faction,
		"inner_scale": inner_scale,
		"mask": mask,
		"owners": owners,
		"counts": counts,
		"total": total,
		"excluded": excluded,
		"connected": connected,
	}


static func validate_partition(shape_id: String, grid_size: int, faction_count: int, owners: Array) -> Dictionary:
	var sides: int = sides_for_shape(shape_id)
	if sides <= 0 or grid_size <= 0 or faction_count != sides:
		return {"ok": false, "error": "partition identity"}
	if not owners is Array or (owners as Array).size() != grid_size:
		return {"ok": false, "error": "partition columns"}
	var mask: Array = effective_mask(shape_id, grid_size)
	var counts: Array[int] = []
	for f in range(faction_count):
		counts.append(0)
	for x in range(grid_size):
		var column = owners[x]
		if not column is Array or (column as Array).size() != grid_size:
			return {"ok": false, "error": "partition column shape"}
		for y in range(grid_size):
			var owner_raw = column[y]
			if not owner_raw is int:
				return {"ok": false, "error": "partition owner type"}
			var owner: int = int(owner_raw)
			if not bool(mask[x][y]):
				if owner != CELL_EXCLUDED:
					return {"ok": false, "error": "partition excluded cell owned"}
			else:
				if owner < 0 or owner >= faction_count:
					return {"ok": false, "error": "partition playable cell owner"}
				counts[owner] += 1
	var spread: int = _count_range(counts)
	if spread > 1:
		return {"ok": false, "error": "partition unbalanced"}
	for f in range(faction_count):
		if not faction_connected(owners, mask, grid_size, f):
			return {"ok": false, "error": "partition disconnected"}
	if not spawn_ownership_ok(shape_id, grid_size, faction_count, owners):
		return {"ok": false, "error": "partition spawn cell ownership"}
	return {"ok": true, "error": "", "counts": counts, "spread": spread, "connected": true, "spawn_owned": true}


# --- asymmetric map profile schema ------------------------------------------

static func _is_int(value) -> bool:
	return typeof(value) == TYPE_INT


# M1-4 internal comparison only: the original OpenCode A-region scheme (north
# corridor blocks fortress/industry contact). Never registered as a map id.
static func four_nations_alt_a_regions() -> Array:
	return [
		{"faction": 0, "rects": [[0, 0, 16, 21]]},
		{"faction": 1, "rects": [[20, 0, 20, 19]]},
		{"faction": 2, "rects": [[16, 0, 4, 21], [20, 19, 20, 21]]},
		{"faction": 3, "rects": [[0, 21, 20, 19]]},
	]


# Undirected edge count between faction pairs sharing a horizontal/vertical
# cell border. Keys are "min-max" sorted; deterministic pure geometry helper.
static func region_adjacency_edges(owners: Array, grid_size: int, faction_count: int = 4) -> Dictionary:
	var edges: Dictionary = {}
	for x in range(grid_size):
		for y in range(grid_size):
			var owner: int = int(owners[x][y])
			if owner < 0 or owner >= faction_count:
				continue
			if x + 1 < grid_size:
				var right: int = int(owners[x + 1][y])
				if right >= 0 and right < faction_count and right != owner:
					var lo: int = mini(owner, right)
					var hi: int = maxi(owner, right)
					var key: String = "%d-%d" % [lo, hi]
					edges[key] = int(edges.get(key, 0)) + 1
			if y + 1 < grid_size:
				var below: int = int(owners[x][y + 1])
				if below >= 0 and below < faction_count and below != owner:
					var lo2: int = mini(owner, below)
					var hi2: int = maxi(owner, below)
					var key2: String = "%d-%d" % [lo2, hi2]
					edges[key2] = int(edges.get(key2, 0)) + 1
	return edges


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
