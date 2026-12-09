extends RefCounted
class_name DevelopmentState

# G4-D combined development mode.
#
# One faction has exactly one authoritative direction at a time. The legacy
# reserve/construction booleans on ControlChamber may still exist for drawing and
# physics reuse, but they are derived from this mode by Main and never mutated
# independently.
#
# The two accounts are independent and never convert into each other: reserve
# buys control balls / lucky blasts, materials build one auxiliary turret.

enum Mode { PRODUCTION = 0, RESERVE = 1, CONSTRUCTION = 2 }

const FACTION_COUNT: int = 4
const BALANCE_CAPACITY: int = 400
const MODE_MIN: int = 0
const MODE_MAX: int = 2

var reserve: ReserveEconomy = null
var construction: ConstructionState = null

var _modes: Array[int] = [0, 0, 0, 0]


func _init(match_seed: int = -1) -> void:
	# G4-D always runs the frozen combined economy: half-price reserve and the
	# multiplier-replacement income model. Historical pending-diversion is not
	# selectable in this mode.
	reserve = ReserveEconomy.new(
		match_seed,
		ReserveEconomy.PricePreset.HALF_PRICE,
		ReserveEconomy.IncomeModel.MULTIPLIER
	)
	construction = ConstructionState.new()


func _valid_faction(faction: int) -> bool:
	return faction >= 0 and faction < FACTION_COUNT


func mode(faction: int) -> int:
	return _modes[faction] if _valid_faction(faction) else int(Mode.PRODUCTION)


func is_built(faction: int) -> bool:
	return _valid_faction(faction) and construction != null and construction.auxiliary_id(faction) != 0


# A built faction keeps its auxiliary id forever, even after it is destroyed.
# CONSTRUCTION is therefore permanently closed for that faction.
func can_enter(faction: int, target: int) -> bool:
	if not _valid_faction(faction) or target < MODE_MIN or target > MODE_MAX:
		return false
	if target == int(Mode.CONSTRUCTION) and is_built(faction):
		return false
	return true


func set_mode(faction: int, target: int) -> bool:
	if not can_enter(faction, target):
		return false
	_modes[faction] = int(target)
	return true


func reserve_balance(faction: int) -> int:
	return reserve.balance(faction) if reserve != null else 0


func material_balance(faction: int) -> int:
	return construction.balance(faction) if construction != null else 0


func auxiliary_id(faction: int) -> int:
	return construction.auxiliary_id(faction) if construction != null else 0


func blast_state_text() -> String:
	if reserve == null:
		return "0"
	return str((reserve.export_state() as Dictionary).get("blast_state", "0"))


func export_state() -> Dictionary:
	var reserve_balances: Array = []
	var material_balances: Array = []
	var auxiliary_ids: Array = []
	for faction in range(FACTION_COUNT):
		reserve_balances.append(reserve_balance(faction))
		material_balances.append(material_balance(faction))
		auxiliary_ids.append(auxiliary_id(faction))
	return {
		"modes": _modes.duplicate(),
		"reserve_balances": reserve_balances,
		"material_balances": material_balances,
		"auxiliary_ids": auxiliary_ids,
		"blast_state": blast_state_text(),
	}


# Pure state assignment. No purchase, build, gate hit or RNG draw is replayed.
func import_state(data: Dictionary) -> bool:
	if not data is Dictionary or reserve == null or construction == null:
		return false
	var modes = data.get("modes", [])
	var reserve_balances = data.get("reserve_balances", [])
	var material_balances = data.get("material_balances", [])
	var auxiliary_ids = data.get("auxiliary_ids", [])
	var raw_blast = data.get("blast_state", "")
	if not modes is Array or (modes as Array).size() != FACTION_COUNT:
		return false
	if not reserve_balances is Array or (reserve_balances as Array).size() != FACTION_COUNT:
		return false
	if not material_balances is Array or (material_balances as Array).size() != FACTION_COUNT:
		return false
	if not auxiliary_ids is Array or (auxiliary_ids as Array).size() != FACTION_COUNT:
		return false
	if not raw_blast is String:
		return false
	for value in modes:
		if not value is int or int(value) < MODE_MIN or int(value) > MODE_MAX:
			return false
	for value in reserve_balances:
		if not value is int or int(value) < 0 or int(value) > BALANCE_CAPACITY:
			return false
	for value in material_balances:
		if not value is int or int(value) < 0 or int(value) > ConstructionState.CAPACITY:
			return false
	for value in auxiliary_ids:
		if not value is int or int(value) < 0 or int(value) > ConstructionState.MAX_AUXILIARY_ID:
			return false
	if not bool(ReserveEconomy.parse_signed_state(raw_blast).get("ok", false)):
		return false
	# A built faction must not be in CONSTRUCTION, matching the live-switch rule.
	for faction in range(FACTION_COUNT):
		if int(auxiliary_ids[faction]) > 0 and int(modes[faction]) == int(Mode.CONSTRUCTION):
			return false

	var gate_enabled: Array = []
	for faction in range(FACTION_COUNT):
		gate_enabled.append(
			int(modes[faction]) == int(Mode.CONSTRUCTION) and int(auxiliary_ids[faction]) == 0
		)
	if not construction.import_state({
		"balances": material_balances.duplicate(),
		"auxiliary_ids": auxiliary_ids.duplicate(),
		"gate_enabled": gate_enabled,
	}):
		return false
	if not reserve.import_state({
		"preset": int(ReserveEconomy.PricePreset.HALF_PRICE),
		"income_model": int(ReserveEconomy.IncomeModel.MULTIPLIER),
		"balances": reserve_balances.duplicate(),
		"blast_state": raw_blast,
	}):
		return false
	for faction in range(FACTION_COUNT):
		_modes[faction] = int(modes[faction])
	return true


func snapshot() -> Dictionary:
	return export_state()
