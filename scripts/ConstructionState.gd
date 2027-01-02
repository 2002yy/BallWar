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
var faction_count: int = 4
var _balances: Array = [0, 0, 0, 0]
var _auxiliary_ids: Array = [0, 0, 0, 0]
var _gate_enabled: Array = [false, false, false, false]


func _init(count: int = 4) -> void:
	set_faction_count(count)


func set_faction_count(count: int) -> void:
	faction_count = clampi(count, 2, 8)
	var old_balances: Array = _balances.duplicate()
	var old_aux: Array = _auxiliary_ids.duplicate()
	var old_gates: Array = _gate_enabled.duplicate()
	_balances = []
	_auxiliary_ids = []
	_gate_enabled = []
	for i in range(faction_count):
		_balances.append(int(old_balances[i]) if i < old_balances.size() else 0)
		_auxiliary_ids.append(int(old_aux[i]) if i < old_aux.size() else 0)
		_gate_enabled.append(bool(old_gates[i]) if i < old_gates.size() else false)


func set_max_auxiliary_id(value: int) -> bool:
	if value < MAX_AUXILIARY_ID or value > 16:
		return false
	max_auxiliary_id = value
	return true


func _valid_faction(faction: int) -> bool:
	return faction >= 0 and faction < faction_count


func balance(faction: int) -> int:
	return _balances[faction] if _valid_faction(faction) else 0


# M1-4 T0: initial map resource as pure starting state (no build/spend stats).
func set_initial_balance(faction: int, amount: int) -> bool:
	if not _valid_faction(faction) or amount < 0 or amount > CAPACITY:
		return false
	_balances[faction] = amount
	return true


func auxiliary_id(faction: int) -> int:
	return _auxiliary_ids[faction] if _valid_faction(faction) else 0


func gate_enabled(faction: int) -> bool:
	return bool(_gate_enabled[faction]) if _valid_faction(faction) else false


# G4-C: a left-gate hit in materials mode replaces the multiplier reward.
# Returns the amount actually credited (0 when full/invalid); the caller then
# falls back to the normal multiplier settlement.
func claim_multiplier_materials(faction: int) -> int:
	return credit_materials(faction, MATERIAL_REWARD)


func credit_materials(faction: int, amount: int) -> int:
	if not _valid_faction(faction) or amount <= 0:
		return 0
	var space: int = CAPACITY - balance(faction)
	if space <= 0:
		return 0
	var award: int = mini(amount, space)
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
	if not _valid_faction(faction) or not grid_size in [10, 20, 30, 40, 50, 60, 72]:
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
	if entity_id <= faction_count or entity_id > max_auxiliary_id or _auxiliary_ids.has(entity_id):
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
func import_state(data: Dictionary, allow_built_gate: bool = false, expected_count: int = -1) -> bool:
	if not data is Dictionary:
		return false
	var target_count: int = faction_count if expected_count <= 0 else clampi(expected_count, 2, 8)
	var balances = data.get("balances", [])
	var auxiliary_ids = data.get("auxiliary_ids", [])
	var gate_enabled = data.get("gate_enabled", [])
	if not balances is Array or (balances as Array).size() != target_count:
		return false
	if not auxiliary_ids is Array or (auxiliary_ids as Array).size() != target_count:
		return false
	if not gate_enabled is Array or (gate_enabled as Array).size() != target_count:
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
	for index in range(target_count):
		if int(auxiliary_ids[index]) > 0 and bool(gate_enabled[index]) and not allow_built_gate:
			return false
	faction_count = target_count
	_balances.clear()
	_auxiliary_ids.clear()
	_gate_enabled.clear()
	for index in range(faction_count):
		_balances.append(int(balances[index]))
		_auxiliary_ids.append(int(auxiliary_ids[index]))
		_gate_enabled.append(bool(gate_enabled[index]))
	return true


func snapshot() -> Dictionary:
	return export_state()
