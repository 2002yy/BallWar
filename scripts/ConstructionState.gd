extends RefCounted
class_name ConstructionState

# G4-C independent construction account. Materials are not reserve currency and
# cannot be converted into reserve, bullets or items. One auxiliary per faction
# per match, even if it is destroyed.
const COST: int = 50
const CAPACITY: int = 400
const MATERIAL_REWARD: int = 10
const MAX_AUXILIARY_ID: int = 8

var max_auxiliary_id: int = MAX_AUXILIARY_ID
var _balances: Array[int] = [0, 0, 0, 0]
var _auxiliary_ids: Array[int] = [0, 0, 0, 0]
var _gate_enabled: Array[bool] = [false, false, false, false]


func set_max_auxiliary_id(value: int) -> bool:
	if value < MAX_AUXILIARY_ID or value > 10:
		return false
	max_auxiliary_id = value
	return true


func _valid_faction(faction: int) -> bool:
	return faction >= 0 and faction < 4


func balance(faction: int) -> int:
	return _balances[faction] if _valid_faction(faction) else 0


func auxiliary_id(faction: int) -> int:
	return _auxiliary_ids[faction] if _valid_faction(faction) else 0


func gate_enabled(faction: int) -> bool:
	return bool(_gate_enabled[faction]) if _valid_faction(faction) else false


# G4-C: a left-gate hit in materials mode replaces the multiplier reward.
# Returns the amount actually credited (0 when full/invalid); the caller then
# falls back to the normal multiplier settlement.
func claim_multiplier_materials(faction: int) -> int:
	if not _valid_faction(faction):
		return 0
	var space: int = CAPACITY - balance(faction)
	if space <= 0:
		return 0
	var award: int = mini(MATERIAL_REWARD, space)
	_balances[faction] += award
	return award


func set_gate_enabled(faction: int, value: bool) -> bool:
	if not _valid_faction(faction) or auxiliary_id(faction) != 0:
		return false
	_gate_enabled[faction] = value
	return true


func auxiliary_cell(faction: int, grid_size: int) -> Vector2i:
	# Fixed corner used only by tests/scripts; player construction uses active
	# placement. Kept so deterministic fixtures do not need a second helper.
	if not _valid_faction(faction) or not grid_size in [10, 20, 30, 40, 50, 60]:
		return Vector2i(-1, -1)
	var inset: int = mini(5, (grid_size >> 1) - 1)
	var far: int = grid_size - 1 - inset
	return Vector2i(far if faction in [1, 3] else inset, far if faction in [2, 3] else inset)


func plan_build(faction: int, allowed: bool) -> Dictionary:
	if not allowed or not _valid_faction(faction) or auxiliary_id(faction) != 0:
		return {"ok": false, "cost": COST}
	if balance(faction) < COST:
		return {"ok": false, "cost": COST}
	return {"ok": true, "cost": COST}


# Commit only after the world entity was created successfully. The caller has
# already validated the candidate ID and the account plan; this cannot fail in
# a single-threaded tick, but keeps the guard explicit.
func commit_build(faction: int, entity_id: int) -> bool:
	if not _valid_faction(faction) or auxiliary_id(faction) != 0:
		return false
	if entity_id <= 4 or entity_id > max_auxiliary_id or _auxiliary_ids.has(entity_id):
		return false
	if balance(faction) < COST:
		return false
	_balances[faction] -= COST
	_auxiliary_ids[faction] = entity_id
	_gate_enabled[faction] = false
	return true


# F2-C1: spend construction materials for a non-build purchase (turret upgrade).
# Returns false without mutating when the balance is insufficient.
func spend(faction: int, amount: int) -> bool:
	if not _valid_faction(faction) or amount < 0 or balance(faction) < amount:
		return false
	_balances[faction] -= amount
	return true


func export_state() -> Dictionary:
	return {
		"balances": _balances.duplicate(),
		"auxiliary_ids": _auxiliary_ids.duplicate(),
		"gate_enabled": _gate_enabled.duplicate(),
	}


# F2-C1: in the new fire economy materials stay useful after the auxiliary is
# built (turret upgrades), so the derived materials gate may stay open for a
# built faction (allow_built_gate). The one-auxiliary limit is unchanged:
# plan_build/commit_build still reject a second auxiliary.
func import_state(data: Dictionary, allow_built_gate: bool = false) -> bool:
	if not data is Dictionary:
		return false
	var balances = data.get("balances", [])
	var auxiliary_ids = data.get("auxiliary_ids", [])
	var gate_enabled = data.get("gate_enabled", [])
	if not balances is Array or (balances as Array).size() != 4:
		return false
	if not auxiliary_ids is Array or (auxiliary_ids as Array).size() != 4:
		return false
	if not gate_enabled is Array or (gate_enabled as Array).size() != 4:
		return false
	for value in balances:
		if not value is int or int(value) < 0 or int(value) > CAPACITY:
			return false
	for value in auxiliary_ids:
		if not value is int or int(value) < 0 or int(value) > max_auxiliary_id:
			return false
	for value in gate_enabled:
		if not value is bool:
			return false
	for index in range(4):
		if int(auxiliary_ids[index]) > 0 and bool(gate_enabled[index]) and not allow_built_gate:
			return false
	_balances.clear()
	_auxiliary_ids.clear()
	_gate_enabled.clear()
	for index in range(4):
		_balances.append(int(balances[index]))
		_auxiliary_ids.append(int(auxiliary_ids[index]))
		_gate_enabled.append(bool(gate_enabled[index]))
	return true


func snapshot() -> Dictionary:
	return export_state()
