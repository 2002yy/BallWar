extends RefCounted
class_name FortressLayouts

# G2-C2 experimental wall layouts. Specs use board cell coordinates:
#   {"origin": Vector2i, "size": Vector2i, "breakable": bool}
# A is the accepted baseline and keeps the legacy four 2x2 walls; returning an
# empty spec list selects that legacy construction. B/C/D are experimental and
# never enter the normal map pool.

const IDS: Array[String] = ["A", "B", "B1", "C", "D", "four_nations", "central_citadel"]

const LABELS := {
	"A": "分散墙体（基线）",
	"B": "边境工事（实验，贴边）",
	"B1": "边境工事（内缩一格）",
	"ring_maze": "环形迷宫（三环错位）",
	"strategic_crossroads": "战略十字路口（永久墙/可破坏闸口）",
	"four_nations": "四国纷争（要塞永久墙）",
	"central_citadel": "中央孤城（六向永久墙块）",
	"C": "中央要塞",
	"D": "分区战场",
}


static func label(layout_id: String) -> String:
	return String(LABELS.get(layout_id, layout_id))


static func specs(layout_id: String, grid_size: int) -> Array:
	if layout_id == "royal" and grid_size == 72:
		return _throne([8])
	if layout_id == "throne" and grid_size == 72:
		return _throne()
	if not grid_size in [10, 20, 30, 40, 50, 60]:
		return []
	match layout_id:
		"ring_maze":
			return _ring_maze_layout(grid_size)
		"strategic_crossroads":
			return _strategic_crossroads_layout(grid_size)
		"four_nations":
			return _four_nations_layout(grid_size)
		"central_citadel":
			return _central_citadel_layout(grid_size)
		"B":
			return _border_layout(grid_size)
		"B1":
			return _border_layout_b1(grid_size)
		"C":
			return _central_layout(grid_size)
		"D":
			return _partition_layout(grid_size)
		_:
			return []


# Clockwise rotation of the north walls. Keep the corners open: a closed
# corner reflects a 45-degree shot straight back to its own spawn forever.
# Wall IDs and order are persisted. Spans are half-open cell intervals.
static func _ring_maze_layout(grid_size: int) -> Array:
	if grid_size != 40:
		return []
	var walls: Array = []
	for row in [[5, 9, 18, false], [5, 18, 22, true], [5, 22, 29, false],
			[10, 15, 28, false], [15, 16, 21, false]]:
		var origin := Vector2i(row[1], row[0])
		var size := Vector2i(row[2] - row[1], 1)
		for turn in 4:
			walls.append(_spec(origin, size, row[3]))
			origin = Vector2i(grid_size - origin.y - size.y, origin.x)
			size = Vector2i(size.y, size.x)
	return walls


# Experimental layouts. A keeps the baseline; B/C/D are data-driven positions
# measured from the no-wall fire map. None enters the normal map pool.
# M1-3 candidate A: 40x40, 90-degree rotationally symmetric 8-wall crossroad
# (4 long permanent walls + 4 2x2 breakable gates) around the central 8x8
# neutral region. Wall types are data; the map definition is authoritative.
static func _strategic_crossroads_layout(grid_size: int) -> Array:
	if grid_size != 40:
		return []
	return [
		_spec(Vector2i(19, 7), Vector2i(2, 7), false),
		_spec(Vector2i(19, 14), Vector2i(2, 2), true),
		_spec(Vector2i(26, 19), Vector2i(7, 2), false),
		_spec(Vector2i(24, 19), Vector2i(2, 2), true),
		_spec(Vector2i(19, 26), Vector2i(2, 7), false),
		_spec(Vector2i(19, 24), Vector2i(2, 2), true),
		_spec(Vector2i(7, 19), Vector2i(7, 2), false),
		_spec(Vector2i(14, 19), Vector2i(2, 2), true),
	]


# M1-4: fortress permanent defensive walls. East wall (12,3) 2x7 and south
# wall (3,16) 7x2; both inside fortress territory and open toward the centre.
static func _four_nations_layout(grid_size: int) -> Array:
	if grid_size != 40:
		return []
	return [
		_spec(Vector2i(12, 3), Vector2i(2, 7), false),
		_spec(Vector2i(3, 16), Vector2i(7, 2), false),
	]


# M1-5: six 2x2 permanent wall blocks around the central turret at (30,30).
# Axis-aligned rectangles keep the existing wall physics; gaps stay open.
static func _central_citadel_layout(grid_size: int) -> Array:
	if grid_size != 60:
		return []
	return [
		_spec(Vector2i(37, 29), Vector2i(2, 2), false),
		_spec(Vector2i(33, 36), Vector2i(2, 2), false),
		_spec(Vector2i(25, 36), Vector2i(2, 2), false),
		_spec(Vector2i(21, 29), Vector2i(2, 2), false),
		_spec(Vector2i(25, 22), Vector2i(2, 2), false),
		_spec(Vector2i(33, 22), Vector2i(2, 2), false),
	]


static func _border_layout(grid_size: int) -> Array:
	# B: four 2x2 forts at the rim ends of the two quadrant borders. The no-wall
	# fire map puts the capture hotspots at (0, c-1), (c-1, 0), (n-2, c-1) and
	# (c-1, n-2); B places the same 16 cells there instead of near the centre.
	var c: int = grid_size >> 1
	return [
		_spec(Vector2i(0, c - 1), Vector2i(2, 2), false),
		_spec(Vector2i(c - 1, 0), Vector2i(2, 2), true),
		_spec(Vector2i(grid_size - 2, c - 1), Vector2i(2, 2), true),
		_spec(Vector2i(c - 1, grid_size - 2), Vector2i(2, 2), false),
	]


static func _border_layout_b1(grid_size: int) -> Array:
	# B1: B moved one cell inward. The wall still straddles the same quadrant
	# border, but no wall sits on the outer frame, so HP pips and the top wall
	# stay fully visible.
	var c: int = grid_size >> 1
	return [
		_spec(Vector2i(1, c - 1), Vector2i(2, 2), false),
		_spec(Vector2i(c - 1, 1), Vector2i(2, 2), true),
		_spec(Vector2i(grid_size - 3, c - 1), Vector2i(2, 2), true),
		_spec(Vector2i(c - 1, grid_size - 3), Vector2i(2, 2), false),
	]


# Two complete ramparts. Six copper doors per layer face the six starting guns.
# Endpoints are half-open so corner walls never overlap.
static func _throne(radii := [14, 8]) -> Array:
	var walls := []
	for radius in radii:
		var lo: int = 36 - radius
		var hi: int = 36 + radius
		var offset := roundi((radius - 0.5) / sqrt(3.0))
		for edge in [lo, hi - 1]:
			for y in [lo + 1, 38]:
				walls.append(_spec(Vector2i(edge, y), Vector2i(1, radius - 3), false))
			walls.append(_spec(Vector2i(edge, 34), Vector2i(1, 4), true))
			var start := lo
			for door in [36 - offset - 2, 36 + offset - 2]:
				walls.append(_spec(Vector2i(start, edge), Vector2i(door - start, 1), false))
				walls.append(_spec(Vector2i(door, edge), Vector2i(4, 1), true))
				start = door + 4
			walls.append(_spec(Vector2i(start, edge), Vector2i(hi - start, 1), false))
	return walls


static func _central_layout(grid_size: int) -> Array:
	# C: the same four 2x2 blocks pulled into a tight 6x6 box around the centre.
	# The 2-cell cross between blocks is the entrance; breakable blocks widen it.
	var c: int = grid_size >> 1
	return [
		_spec(Vector2i(c - 3, c - 3), Vector2i(2, 2), false),
		_spec(Vector2i(c + 1, c - 3), Vector2i(2, 2), true),
		_spec(Vector2i(c - 3, c + 1), Vector2i(2, 2), true),
		_spec(Vector2i(c + 1, c + 1), Vector2i(2, 2), false),
	]


static func _partition_layout(grid_size: int) -> Array:
	# D: four long 2x5 arms forming a central cross with a 3x3 opening. This is
	# the high-impact variant: 40 cells, vs 16 for A/B/C. Permanent top/right,
	# breakable bottom/left.
	var c: int = grid_size >> 1
	if c < 6 or c + 7 > grid_size:
		return []
	return [
		_spec(Vector2i(c - 1, c - 6), Vector2i(2, 5), false),
		_spec(Vector2i(c - 1, c + 2), Vector2i(2, 5), true),
		_spec(Vector2i(c - 6, c - 1), Vector2i(5, 2), true),
		_spec(Vector2i(c + 2, c - 1), Vector2i(5, 2), false),
	]


static func _spec(origin: Vector2i, size: Vector2i, breakable: bool) -> Dictionary:
	return {"origin": origin, "size": size, "breakable": breakable}


static func cell_area(specs: Array) -> int:
	var area: int = 0
	for spec in specs:
		if spec is Dictionary:
			var size = spec.get("size", Vector2i.ZERO)
			if size is Vector2i:
				area += size.x * size.y
	return area
