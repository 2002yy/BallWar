extends RefCounted
class_name FortressTerrain

# Independent candidate derived from #68. All geometry is board-local.
# Wall IDs are fixed by layout; destroying one must never renumber another.
# This module owns walls only, not the owner grid or projectile state.
#
# G2-C production scoring never calls territory_summary(): the match keeps
# Battlefield.owner_counts over the full grid, so walls do not move the winning
# denominator. The oracle below stays an independent construction/collision
# diagnostic and is not the score.
const WALL_HEALTH: int = 3
const CONTACT_OFFSET: float = 0.01
const MAX_REFLECTIONS: int = 4
const NEUTRAL_OWNER: int = -1

# Presentation-only events. They never carry state back into collision, HP,
# owners, RNG or step order; a match without listeners behaves identically.
signal wall_damaged(wall_id: int, hp: int)
signal wall_destroyed(wall_id: int)
signal wall_reflected(wall_id: int, point: Vector2, normal: Vector2)

var total_reflections: int = 0
var total_absorbed: int = 0

var _grid_size: int
var _cell_size: int
var _shape_id: String = ""
var _breakable_ids: Dictionary = {}
var _origins: Array[Vector2i] = []
var _sizes: Array[Vector2i] = []
var _rects: Array[Rect2] = []
var _health: Array[int] = []
var _valid: bool = false


func _init(grid_size: int, cell_size: int, walls_breakable: bool = false, breakable_wall_ids: Array = [], wall_specs: Array = [], shape_id: String = "") -> void:
	_grid_size = grid_size
	_cell_size = cell_size
	_shape_id = shape_id
	if not grid_size in [10, 20, 30, 40, 50, 60, 72] or cell_size < 1 or cell_size > 1024:
		return
	if not _shape_id.is_empty() and not MapDefinition.is_shape(_shape_id):
		return
	if not wall_specs.is_empty():
		# Experimental layouts: every spec owns its origin/size/type. The legacy
		# boolean/ID arguments are ignored so a layout cannot silently change type.
		_valid = _build_from_specs(wall_specs)
		return
	# The six supported baseline layouts use the same four 2x2 walls as #68.
	var center: int = grid_size >> 1
	var gap: int = clampi(ceili(28.0 / float(cell_size)), 2, center - 2)
	for x in [center - gap - 2, center + gap]:
		for y in [center - gap - 2, center + gap]:
			_origins.append(Vector2i(x, y))
			_sizes.append(Vector2i(2, 2))
			_rects.append(Rect2(x * cell_size, y * cell_size, 2 * cell_size, 2 * cell_size))
			_health.append(WALL_HEALTH)
	# An explicit ID list wins; otherwise the legacy boolean means "all four".
	for raw_id in breakable_wall_ids:
		if raw_id is int and raw_id >= 1 and raw_id <= _rects.size():
			_breakable_ids[raw_id] = true
	if _breakable_ids.is_empty() and walls_breakable:
		for wall_id in range(1, _rects.size() + 1):
			_breakable_ids[wall_id] = true
	_valid = _rects.size() == 4
	if _valid and not _shape_id.is_empty():
		var baseline_specs: Array = []
		for index in range(_rects.size()):
			baseline_specs.append({
				"origin": _origins[index],
				"size": _sizes[index],
				"breakable": _breakable_ids.has(index + 1),
			})
		if not specs_fit_map(baseline_specs, _grid_size, _shape_id):
			_valid = false


# T0 M1-3: polygon maps may carry the shared wall layer only when every wall
# cell is inside the effective mask AND each wall rectangle is fully inside the
# continuous convex polygon boundary. No automatic clipping is performed.
static func specs_fit_map(specs: Array, grid_size: int, shape_id: String) -> bool:
	if shape_id == "":
		return true
	if grid_size <= 0 or not MapDefinition.is_shape(shape_id):
		return false
	var mask: Array = MapDefinition.effective_mask(shape_id, grid_size)
	if mask.is_empty():
		return false
	for raw in specs:
		if not raw is Dictionary:
			return false
		var origin = raw.get("origin", null)
		var size = raw.get("size", null)
		if not origin is Vector2i or not size is Vector2i:
			return false
		if size.x <= 0 or size.y <= 0:
			return false
		if origin.x < 0 or origin.y < 0 or origin.x + size.x > grid_size or origin.y + size.y > grid_size:
			return false
		for dx in range(size.x):
			for dy in range(size.y):
				if not MapDefinition.is_effective_cell(mask, origin + Vector2i(dx, dy)):
					return false
		for corner in [
			Vector2(origin.x, origin.y),
			Vector2(origin.x + size.x, origin.y),
			Vector2(origin.x, origin.y + size.y),
			Vector2(origin.x + size.x, origin.y + size.y),
		]:
			var rel := Vector2(
				corner.x / float(grid_size) * 2.0 - 1.0,
				corner.y / float(grid_size) * 2.0 - 1.0
			)
			if not MapDefinition.polygon_contains(shape_id, rel, MapDefinition.GEOMETRY_EPSILON):
				return false
	return true


func shape_id() -> String:
	return _shape_id


func _build_from_specs(specs: Array) -> bool:
	var occupied: Dictionary = {}
	var origins: Array[Vector2i] = []
	var sizes: Array[Vector2i] = []
	var rects: Array[Rect2] = []
	var health: Array[int] = []
	var breakable: Dictionary = {}
	for spec in specs:
		if not spec is Dictionary:
			return false
		var origin = spec.get("origin", Vector2i(-1, -1))
		var size = spec.get("size", Vector2i.ZERO)
		if not origin is Vector2i or not size is Vector2i:
			return false
		if size.x <= 0 or size.y <= 0:
			return false
		if origin.x < 0 or origin.y < 0 or origin.x + size.x > _grid_size or origin.y + size.y > _grid_size:
			return false
		for dx in range(size.x):
			for dy in range(size.y):
				var cell: Vector2i = origin + Vector2i(dx, dy)
				if occupied.has(cell):
					return false
				occupied[cell] = true
		origins.append(origin)
		sizes.append(size)
		rects.append(Rect2(origin.x * _cell_size, origin.y * _cell_size, size.x * _cell_size, size.y * _cell_size))
		health.append(WALL_HEALTH)
		if bool(spec.get("breakable", false)):
			breakable[rects.size()] = true
	if rects.is_empty():
		return false
	if not _shape_id.is_empty() and not specs_fit_map(specs, _grid_size, _shape_id):
		return false
	_origins = origins
	_sizes = sizes
	_rects = rects
	_health = health
	_breakable_ids = breakable
	return true



func is_wall_breakable(wall_id: int) -> bool:
	return _breakable_ids.has(wall_id)


func wall_count() -> int:
	return _rects.size()


func is_wall_active(wall_id: int) -> bool:
	return wall_hp(wall_id) > 0


func is_valid_layout() -> bool:
	return _valid


func wall_rect(wall_id: int) -> Rect2:
	if wall_id < 1 or wall_id > _rects.size():
		return Rect2()
	return _rects[wall_id - 1]


func wall_hp(wall_id: int) -> int:
	if wall_id < 1 or wall_id > _health.size():
		return -1
	return _health[wall_id - 1]


func active_wall_ids() -> Array[int]:
	var ids: Array[int] = []
	for index in range(_health.size()):
		if _health[index] > 0:
			ids.append(index + 1)
	return ids


func _wall_cells(wall_id: int) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	var origin: Vector2i = _origins[wall_id - 1]
	var size: Vector2i = _sizes[wall_id - 1]
	for dx in range(size.x):
		for dy in range(size.y):
			cells.append(origin + Vector2i(dx, dy))
	return cells


func blocked_cells() -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for wall_id in active_wall_ids():
		cells.append_array(_wall_cells(wall_id))
	return cells


func claimable_cell_count() -> int:
	return _grid_size * _grid_size - blocked_cells().size() if is_valid_layout() else 0


func damage_wall(wall_id: int, damage: int) -> Dictionary:
	if not is_wall_breakable(wall_id) or wall_hp(wall_id) <= 0 or damage <= 0:
		return {"ok": false, "opened": []}
	var hp: int = maxi(0, wall_hp(wall_id) - mini(damage, wall_hp(wall_id)))
	_health[wall_id - 1] = hp
	total_absorbed += 1
	if hp == 0:
		wall_destroyed.emit(wall_id)
	else:
		wall_damaged.emit(wall_id, hp)
	# Caller must atomically mark these newly claimable cells neutral and
	# refresh score counts. No owner state lives in this terrain module.
	return {"ok": true, "hp": hp, "opened": _wall_cells(wall_id) if hp == 0 else []}


# Called by Bullet after a permanent-wall reflection. Presentation-only: the
# bullet already knows its final position and heading.
func record_reflection(wall_id: int, point: Vector2, normal: Vector2) -> void:
	if wall_hp(wall_id) <= 0:
		return
	total_reflections += 1
	wall_reflected.emit(wall_id, point, normal)


func export_wall_health() -> Array[int]:
	return _health.duplicate()


func export_specs() -> Array:
	# Geometry and types are authoritative; wall IDs are the array order.
	# A future default-layout change must not alter a restored match.
	var result: Array = []
	for index in range(_rects.size()):
		var origin: Vector2i = _origins[index]
		var size: Vector2i = _sizes[index]
		result.append({
			"origin": [origin.x, origin.y],
			"size": [size.x, size.y],
			"breakable": is_wall_breakable(index + 1),
		})
	return result


func restore_wall_health(values: Array) -> bool:
	# Runtime state transfer only; full game save schema belongs to G2/G6.
	if not is_valid_layout() or values.size() != _health.size():
		return false
	var candidate: Array[int] = []
	for index in range(values.size()):
		var hp = values[index]
		if not hp is int or hp < 0 or hp > WALL_HEALTH or (not is_wall_breakable(index + 1) and hp != WALL_HEALTH):
			return false
		candidate.append(hp)
	_health = candidate
	return true


func territory_summary(owners: Array, faction_count: int = -1, effective_mask: Array = [], neutral_owner: int = NEUTRAL_OWNER) -> Dictionary:
	# Independent diagnostic, not production scoring. The three states stay
	# separate: effective mask (playable cells), owners (territory), and active
	# wall cells (blocked by terrain). Optional faction_count/effective_mask/
	# neutral_owner support dynamic 2..8 faction polygon maps without changing
	# the legacy four-faction call shape.
	if not is_valid_layout() or owners.size() != _grid_size:
		return {"ok": false}
	if faction_count <= 0:
		faction_count = 4
	if faction_count < 2 or faction_count > 8:
		return {"ok": false}
	if neutral_owner < -1 or neutral_owner > 8:
		return {"ok": false}
	var has_mask: bool = effective_mask is Array and not effective_mask.is_empty()
	if has_mask:
		if effective_mask.size() != _grid_size:
			return {"ok": false}
		for mx in range(_grid_size):
			if not effective_mask[mx] is Array or effective_mask[mx].size() != _grid_size:
				return {"ok": false}
	var blocked: Dictionary = {}
	for cell in blocked_cells():
		blocked[cell] = true
	var counts: Array[int] = []
	for _f in range(faction_count):
		counts.append(0)
	var neutral: int = 0
	var excluded: int = 0
	var blocked_count: int = 0
	var effective_total: int = 0
	var neutral_is_faction: bool = neutral_owner >= 0 and neutral_owner < faction_count
	for x in range(_grid_size):
		var column = owners[x]
		if not column is Array or column.size() != _grid_size:
			return {"ok": false}
		for y in range(_grid_size):
			var owner = column[y]
			if not owner is int:
				return {"ok": false}
			if has_mask and not bool(effective_mask[x][y]):
				if int(owner) != MapDefinition.CELL_EXCLUDED:
					return {"ok": false}
				excluded += 1
				continue
			effective_total += 1
			if int(owner) != neutral_owner:
				if int(owner) < 0 or int(owner) >= faction_count:
					return {"ok": false}
				if neutral_is_faction and int(owner) == neutral_owner:
					return {"ok": false}
			if blocked.has(Vector2i(x, y)):
				blocked_count += 1
				continue
			if int(owner) == neutral_owner:
				neutral += 1
			else:
				counts[int(owner)] += 1
	return {
		"ok": true,
		"counts": counts,
		"neutral": neutral,
		"claimable": effective_total - blocked_count,
		"excluded": excluded,
		"blocked": blocked_count,
	}

func has_turret_clearance(position: Vector2, distance: float) -> bool:
	if not is_valid_layout() or not position.is_finite() or not is_finite(distance) or distance < 0.0:
		return false
	for wall_id in active_wall_ids():
		var wall: Rect2 = wall_rect(wall_id)
		var nearest: Vector2 = position.clamp(wall.position, wall.end)
		if nearest.distance_squared_to(position) <= distance * distance:
			return false
	return true


func first_contact(start: Vector2, movement: Vector2) -> Dictionary:
	# Point sweep as in the #68 prototype. Projectile radius and board-edge
	# reflection are separate integration decisions, not silently added here.
	if not is_valid_layout() or not start.is_finite() or not movement.is_finite():
		return {"ok": false, "error": "invalid sweep"}
	var best: float = INF
	var hit_id: int = 0
	var normal: Vector2 = Vector2.ZERO
	# Most steps are shorter than one cell. Cull only disjoint bounds, keeping
	# exact face/corner contacts, inside starts and the original wall ID order.
	var finish := start + movement
	var low := start.min(finish)
	var high := start.max(finish)
	for index in _rects.size():
		if _health[index] <= 0:
			continue
		var wall: Rect2 = _rects[index]
		if high.x < wall.position.x or low.x > wall.end.x or high.y < wall.position.y or low.y > wall.end.y:
			continue
		var wall_id := index + 1
		if start.x > wall.position.x and start.x < wall.end.x and start.y > wall.position.y and start.y < wall.end.y:
			return {"ok": false, "error": "start inside active wall"}
		if movement == Vector2.ZERO:
			continue
		var entry: Vector3 = _wall_entry(start, movement, wall)
		# IDs are ascending; equal fractions retain the lower ID.
		if entry.x < best:
			best = entry.x
			hit_id = wall_id
			normal = Vector2(entry.y, entry.z)
	return {"ok": true, "wall_id": hit_id, "fraction": best, "normal": normal}


# Geometry-only reflection diagnostic. Gameplay (Bullet) resolves contacts in
# path order with first_contact + is_wall_breakable, so a breakable wall hit
# after a permanent reflection is absorbed and damaged rather than reflected.
func reflect_motion(start: Vector2, movement: Vector2) -> Dictionary:
	var position: Vector2 = start
	var remaining: Vector2 = movement
	var heading: Vector2 = movement.normalized()
	var segments: Array = []
	var contacts: Array[int] = []
	for attempt in range(MAX_REFLECTIONS + 1):
		var contact: Dictionary = first_contact(position, remaining)
		if not contact.get("ok", false):
			return contact
		if int(contact["wall_id"]) == 0:
			if remaining != Vector2.ZERO:
				segments.append([position, position + remaining])
			return {"ok": true, "position": position + remaining, "heading": heading, "segments": segments, "contacts": contacts, "truncated": false}
		if attempt == MAX_REFLECTIONS:
			# Report the dropped motion explicitly instead of tunneling.
			return {"ok": true, "position": position, "heading": heading, "segments": segments, "contacts": contacts, "truncated": true}
		var impact: Vector2 = position + remaining * float(contact["fraction"])
		segments.append([position, impact])
		contacts.append(int(contact["wall_id"]))
		var normal: Vector2 = contact["normal"]
		var flip := Vector2(-1.0 if normal.x != 0.0 else 1.0, -1.0 if normal.y != 0.0 else 1.0)
		position = impact + normal * CONTACT_OFFSET
		remaining *= flip * (1.0 - float(contact["fraction"]))
		heading *= flip
	return {"ok": false, "error": "unreachable reflection state"}


func _wall_entry(start: Vector2, movement: Vector2, wall: Rect2) -> Vector3:
	var entry: float = -INF
	var exit: float = INF
	var normal: Vector2 = Vector2.ZERO
	for axis in range(2):
		if movement[axis] == 0.0:
			# A trajectory tangent to the face does not enter wall interior.
			if start[axis] <= wall.position[axis] or start[axis] >= wall.end[axis]:
				return Vector3(INF, 0, 0)
			continue
		var first: float = (wall.position[axis] - start[axis]) / movement[axis]
		var second: float = (wall.end[axis] - start[axis]) / movement[axis]
		var axis_entry: float = minf(first, second)
		exit = minf(exit, maxf(first, second))
		if axis_entry > entry:
			entry = axis_entry
			normal = Vector2.ZERO
			normal[axis] = -signf(movement[axis])
		elif axis_entry == entry:
			normal[axis] = -signf(movement[axis])
	# A departing boundary (exit == 0) and a corner graze are not an entry.
	if entry < 0.0 or entry > 1.0 or entry >= exit:
		return Vector3(INF, 0, 0)
	return Vector3(entry, normal.x, normal.y)
