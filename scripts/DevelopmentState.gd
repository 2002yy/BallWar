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
# buys control balls / lucky blasts, materials build one auxiliary turret and,
# in the new fire economy (materials_after_build), upgrade built turrets.

enum Mode { PRODUCTION = 0, RESERVE = 1, CONSTRUCTION = 2 }

const FACTION_COUNT: int = 4
const MAX_FACTION_COUNT: int = 8
const BALANCE_CAPACITY: int = 400
const MODE_MIN: int = 0
const MODE_MAX: int = 2
const ADD_BALL_PRICE_DEFAULT: int = 50
const ADD_BALL_PRICE_CANDIDATE: int = 80
const LUCKY_BLAST_PRICE_DEFAULT: int = 100
const LUCKY_BLAST_PRICE_CANDIDATE: int = 70
# New combined matches start from the first-playtest baseline. Historical saves
# still resolve to the values they were written with.
const COMBINED_DEFAULT_ADD_BALL_PRICE: int = ADD_BALL_PRICE_CANDIDATE
const COMBINED_DEFAULT_LUCKY_BLAST_PRICE: int = LUCKY_BLAST_PRICE_CANDIDATE

var reserve: ReserveEconomy = null
var construction: ConstructionState = null
# G4-E1/E2 experiment prices. Persisted explicitly so an old save cannot silently
# adopt a different economy price.
var add_ball_price: int = COMBINED_DEFAULT_ADD_BALL_PRICE
var lucky_blast_price: int = COMBINED_DEFAULT_LUCKY_BLAST_PRICE
# F2-C1: new fire pipeline only (formal matches with a fire_system block, set by
# Main). True decouples material production from the auxiliary-built state so a
# built faction can still enter CONSTRUCTION to fund turret upgrades. Classic /
# debug-lab economies keep false (old rule: built faction permanently leaves
# materials mode). Not persisted separately: the save's fire_system block is the
# pipeline marker; historical saves without it restore with false.
var materials_after_build: bool = false

var faction_count: int = FACTION_COUNT
var _modes: Array = [0, 0, 0, 0]


static func is_valid_add_ball_price(value) -> bool:
	return value is int and (int(value) == ADD_BALL_PRICE_DEFAULT or int(value) == ADD_BALL_PRICE_CANDIDATE)


static func is_valid_lucky_blast_price(value) -> bool:
	return value is int and (int(value) == LUCKY_BLAST_PRICE_DEFAULT or int(value) == LUCKY_BLAST_PRICE_CANDIDATE)


# Only the three combinations that were actually approved. Two individually
# valid prices are not automatically a valid pair.
static func is_valid_price_combo(add_ball, lucky_blast) -> bool:
	if not is_valid_add_ball_price(add_ball) or not is_valid_lucky_blast_price(lucky_blast):
		return false
	var add: int = int(add_ball)
	var blast: int = int(lucky_blast)
	return (add == ADD_BALL_PRICE_DEFAULT and blast == LUCKY_BLAST_PRICE_DEFAULT) \
		or (add == ADD_BALL_PRICE_CANDIDATE and blast == LUCKY_BLAST_PRICE_DEFAULT) \
		or (add == ADD_BALL_PRICE_CANDIDATE and blast == LUCKY_BLAST_PRICE_CANDIDATE)


# Unified price resolver used by the codec, the account import and the new-match
# entry. Historical structures:
#   no price fields          -> 50 / 100   (G4-D)
#   add-ball only            -> add / 100  (E1)
#   both fields              -> explicit approved pair (E2)
# A present but null/invalid field, a blast-only block and an unapproved pair are
# all rejected.
static func parse_prices(data: Dictionary) -> Dictionary:
	var has_add: bool = data.has("add_ball_price")
	var has_blast: bool = data.has("lucky_blast_price")
	if not has_add and not has_blast:
		return {
			"ok": true,
			"add_ball_price": ADD_BALL_PRICE_DEFAULT,
			"lucky_blast_price": LUCKY_BLAST_PRICE_DEFAULT,
		}
	if not has_add:
		return {"ok": false, "add_ball_price": ADD_BALL_PRICE_DEFAULT, "lucky_blast_price": LUCKY_BLAST_PRICE_DEFAULT}
	var raw_add = data.get("add_ball_price")
	if not is_valid_add_ball_price(raw_add):
		return {"ok": false, "add_ball_price": ADD_BALL_PRICE_DEFAULT, "lucky_blast_price": LUCKY_BLAST_PRICE_DEFAULT}
	var blast: int = LUCKY_BLAST_PRICE_DEFAULT
	if has_blast:
		var raw_blast = data.get("lucky_blast_price")
		if not is_valid_lucky_blast_price(raw_blast):
			return {"ok": false, "add_ball_price": ADD_BALL_PRICE_DEFAULT, "lucky_blast_price": LUCKY_BLAST_PRICE_DEFAULT}
		blast = int(raw_blast)
	if not is_valid_price_combo(int(raw_add), blast):
		return {"ok": false, "add_ball_price": ADD_BALL_PRICE_DEFAULT, "lucky_blast_price": LUCKY_BLAST_PRICE_DEFAULT}
	return {"ok": true, "add_ball_price": int(raw_add), "lucky_blast_price": blast}


func _init(
	match_seed: int = -1,
	initial_add_ball_price: int = COMBINED_DEFAULT_ADD_BALL_PRICE,
	initial_lucky_blast_price: int = COMBINED_DEFAULT_LUCKY_BLAST_PRICE,
	count: int = FACTION_COUNT
) -> void:
	faction_count = clampi(count, 2, MAX_FACTION_COUNT)
	# G4-D always runs the frozen combined economy: half-price reserve and the
	# multiplier-replacement income model. Historical pending-diversion is not
	# selectable in this mode.
	reserve = ReserveEconomy.new(
		match_seed,
		ReserveEconomy.PricePreset.HALF_PRICE,
		ReserveEconomy.IncomeModel.MULTIPLIER,
		faction_count
	)
	construction = ConstructionState.new(faction_count)
	_modes = []
	for _i in range(faction_count):
		_modes.append(0)
	add_ball_price = int(initial_add_ball_price) if is_valid_add_ball_price(initial_add_ball_price) else COMBINED_DEFAULT_ADD_BALL_PRICE
	lucky_blast_price = int(initial_lucky_blast_price) if is_valid_lucky_blast_price(initial_lucky_blast_price) else COMBINED_DEFAULT_LUCKY_BLAST_PRICE
	if not is_valid_price_combo(add_ball_price, lucky_blast_price):
		add_ball_price = COMBINED_DEFAULT_ADD_BALL_PRICE
		lucky_blast_price = COMBINED_DEFAULT_LUCKY_BLAST_PRICE
	reserve.set_add_ball_cost_override(add_ball_price)
	reserve.set_lucky_blast_cost_override(lucky_blast_price)


func _valid_faction(faction: int) -> bool:
	return faction >= 0 and faction < faction_count


func mode(faction: int) -> int:
	return _modes[faction] if _valid_faction(faction) else int(Mode.PRODUCTION)


func is_built(faction: int) -> bool:
	return _valid_faction(faction) and construction != null and construction.auxiliary_id(faction) != 0


# A built faction keeps its auxiliary id forever, even after it is destroyed,
# so it can never build a second auxiliary. Legacy economy: CONSTRUCTION is
# permanently closed for that faction. New fire economy (materials_after_build):
# it may still enter CONSTRUCTION to gather materials for turret upgrades; the
# build entry itself still rejects a second auxiliary.
func can_enter(faction: int, target: int) -> bool:
	if not _valid_faction(faction) or target < MODE_MIN or target > MODE_MAX:
		return false
	if target == int(Mode.CONSTRUCTION) and is_built(faction) and not materials_after_build:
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


func spend_material(faction: int, amount: int) -> bool:
	return construction.spend(faction, amount) if construction != null else false


func spend_reserve(faction: int, amount: int) -> bool:
	return reserve.spend(faction, amount) if reserve != null else false


# M1-4 T0: apply map-defined starting reserve/material balances without
# purchases, gate hits or any other production/purchase statistics.
func apply_initial_resources(faction: int, resources: Dictionary) -> bool:
	if not _valid_faction(faction) or reserve == null or construction == null or not resources is Dictionary:
		return false
	for key in resources.keys():
		if not (key in ["reserve", "materials", "fire_inventory"]):
			return false
	var reserve_amount = resources.get("reserve", 0)
	var material_amount = resources.get("materials", 0)
	if not (reserve_amount is int) or int(reserve_amount) < 0 or int(reserve_amount) > ReserveEconomy.CAPACITY:
		return false
	if not (material_amount is int) or int(material_amount) < 0 or int(material_amount) > ConstructionState.CAPACITY:
		return false
	if not reserve.set_initial_balance(faction, int(reserve_amount)):
		return false
	if not construction.set_initial_balance(faction, int(material_amount)):
		return false
	return true


func blast_state_text() -> String:
	if reserve == null:
		return "0"
	return str((reserve.export_state() as Dictionary).get("blast_state", "0"))


func export_state() -> Dictionary:
	var reserve_balances: Array = []
	var material_balances: Array = []
	var auxiliary_ids: Array = []
	for faction in range(faction_count):
		reserve_balances.append(reserve_balance(faction))
		material_balances.append(material_balance(faction))
		auxiliary_ids.append(auxiliary_id(faction))
	var out: Dictionary = {
		"modes": _modes.duplicate(),
		"reserve_balances": reserve_balances,
		"material_balances": material_balances,
		"auxiliary_ids": auxiliary_ids,
		"blast_state": blast_state_text(),
		"add_ball_price": add_ball_price,
		"lucky_blast_price": lucky_blast_price,
	}
	if faction_count != FACTION_COUNT:
		out["faction_count"] = faction_count
	return out


# Pure state assignment. No purchase, build, gate hit or RNG draw is replayed.
func import_state(data: Dictionary, expected_count: int = -1) -> bool:
	if not data is Dictionary or reserve == null or construction == null:
		return false
	var target_count: int = faction_count if expected_count <= 0 else clampi(expected_count, 2, MAX_FACTION_COUNT)
	var modes = data.get("modes", [])
	var reserve_balances = data.get("reserve_balances", [])
	var material_balances = data.get("material_balances", [])
	var auxiliary_ids = data.get("auxiliary_ids", [])
	var raw_blast = data.get("blast_state", "")
	var parsed_prices: Dictionary = parse_prices(data)
	if not bool(parsed_prices.get("ok", false)):
		return false
	if not modes is Array or (modes as Array).size() != target_count:
		return false
	if not reserve_balances is Array or (reserve_balances as Array).size() != target_count:
		return false
	if not material_balances is Array or (material_balances as Array).size() != target_count:
		return false
	if not auxiliary_ids is Array or (auxiliary_ids as Array).size() != target_count:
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
		if not value is int or int(value) < 0 or int(value) > construction.max_auxiliary_id:
			return false
	if not bool(ReserveEconomy.parse_signed_state(raw_blast).get("ok", false)):
		return false
	# Legacy economy: a built faction must not be in CONSTRUCTION, matching the
	# live-switch rule. New fire economy: it may be, to gather upgrade materials.
	for faction in range(target_count):
		if int(auxiliary_ids[faction]) > 0 and int(modes[faction]) == int(Mode.CONSTRUCTION) and not materials_after_build:
			return false

	var gate_enabled: Array = []
	for faction in range(target_count):
		gate_enabled.append(
			int(modes[faction]) == int(Mode.CONSTRUCTION) \
				and (materials_after_build or int(auxiliary_ids[faction]) == 0)
		)
	if not construction.import_state({
		"balances": material_balances.duplicate(),
		"auxiliary_ids": auxiliary_ids.duplicate(),
		"gate_enabled": gate_enabled,
	}, materials_after_build, target_count):
		return false
	if not reserve.import_state({
		"preset": int(ReserveEconomy.PricePreset.HALF_PRICE),
		"income_model": int(ReserveEconomy.IncomeModel.MULTIPLIER),
		"balances": reserve_balances.duplicate(),
		"blast_state": raw_blast,
	}, target_count):
		return false
	add_ball_price = int(parsed_prices.get("add_ball_price", ADD_BALL_PRICE_DEFAULT))
	lucky_blast_price = int(parsed_prices.get("lucky_blast_price", LUCKY_BLAST_PRICE_DEFAULT))
	reserve.set_add_ball_cost_override(add_ball_price)
	reserve.set_lucky_blast_cost_override(lucky_blast_price)
	faction_count = target_count
	_modes = []
	for faction in range(faction_count):
		_modes.append(int(modes[faction]))
	return true


func snapshot() -> Dictionary:
	return export_state()
