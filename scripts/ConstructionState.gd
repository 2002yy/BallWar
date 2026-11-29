extends RefCounted
class_name ConstructionState

# Independent construction account, not reserve currency. As in #68,
# one auxiliary per faction per match, even if it was subsequently destroyed.
const COST: int = 50
const CAPACITY: int = 400
const CONVERSION_DIVISOR: int = 4
var _balances: Array[int] = [0, 0, 0, 0]
var _auxiliary_ids: Array[int] = [0, 0, 0, 0]
var _busy: bool = false


func _valid_faction(faction: int) -> bool:
	return faction >= 0 and faction < 4


func balance(faction: int) -> int:
	return _balances[faction] if _valid_faction(faction) else 0


func auxiliary_id(faction: int) -> int:
	return _auxiliary_ids[faction] if _valid_faction(faction) else 0


func convert_pending(pending: int, faction: int) -> int:
	if _busy or not _valid_faction(faction) or pending <= 0:
		return pending
	@warning_ignore("integer_division")
	var diverted: int = mini(pending / CONVERSION_DIVISOR, CAPACITY - balance(faction))
	_balances[faction] += diverted
	return pending - diverted


func auxiliary_cell(faction: int, grid_size: int) -> Vector2i:
	if not _valid_faction(faction) or not grid_size in [10, 20, 30, 40, 50, 60]:
		return Vector2i(-1, -1)
	var inset: int = mini(5, (grid_size >> 1) - 1)
	var far: int = grid_size - 1 - inset
	return Vector2i(far if faction in [1, 3] else inset, far if faction in [2, 3] else inset)


func can_build(faction: int, allowed: bool) -> bool:
	return not _busy and allowed and _valid_faction(faction) and auxiliary_id(faction) == 0 and balance(faction) >= COST


func try_build(faction: int, allowed: bool, site_valid: bool, create_turret: Callable) -> bool:
	if not can_build(faction, allowed) or not site_valid or not create_turret.is_valid():
		return false
	_busy = true
	_balances[faction] -= COST
	# Factory must recheck live placement conditions and return a fresh valid
	# roster ID, or zero with no world mutation. Account rollback cannot undo
	# arbitrary factory side effects.
	var id = create_turret.call()
	var accepted: bool = id is int and id > 0 and id <= TurretRoster.MAX_ENTITY_ID and not _auxiliary_ids.has(id)
	if accepted:
		_auxiliary_ids[faction] = id
	else:
		_balances[faction] += COST
	_busy = false
	return accepted


func snapshot() -> Dictionary:
	return {"balances": _balances.duplicate(), "auxiliary_ids": _auxiliary_ids.duplicate()}
