extends RefCounted
class_name ReserveEconomy

# Experimental preparation only. Reserve is not the FireLedger balance.
# G4-B4 adds a second income model: the left multiplier gate can be switched to
# a fixed reserve reward, replacing the pending-diversion model for new saves.
enum PricePreset { STANDARD, HALF_PRICE }
enum IncomeModel { PENDING_DIVERT, MULTIPLIER }
const CAPACITY: int = 400
const CONVERSION_DIVISOR: int = 4
const MULTIPLIER_REWARD: int = 10
const ADD_BALL_COST: int = 100
const LUCKY_BLAST_COST: int = 200
const LUCKY_BLAST_RADIUS: int = 3
const LUCKY_BLAST_SEED_SALT: int = 0x4c55434b59424c41
const INT64_MAX_TEXT: String = "9223372036854775807"
const INT64_MIN_MAGNITUDE_TEXT: String = "9223372036854775808"
const INT64_MIN_VALUE: int = -9223372036854775807 - 1

var faction_count: int = 4
var _balances: Array = [0, 0, 0, 0]
var _blast_random := RandomNumberGenerator.new()
var _preset: int = 0
var _income_model: int = int(IncomeModel.PENDING_DIVERT)
var _busy: bool = false
# G4-E1 experiment price. Transient: the combined-development save stores the
# price in development_state and re-applies it on restore. Standalone reserve
# saves never write or read this override.
var _add_ball_cost_override: int = 0
var _lucky_blast_cost_override: int = 0


func _init(match_seed: int, preset: int = int(PricePreset.STANDARD), income_model: int = int(IncomeModel.PENDING_DIVERT), count: int = 4) -> void:
	_preset = int(preset)
	_income_model = int(income_model)
	_blast_random.seed = match_seed ^ LUCKY_BLAST_SEED_SALT
	set_faction_count(count)


func set_faction_count(count: int) -> void:
	faction_count = clampi(count, 2, 8)
	var old: Array = _balances.duplicate()
	_balances = []
	for i in range(faction_count):
		_balances.append(int(old[i]) if i < old.size() else 0)


func _valid_faction(faction: int) -> bool:
	return faction >= 0 and faction < faction_count


func balance(faction: int) -> int:
	return _balances[faction] if _valid_faction(faction) else 0


# M1-4 T0: initial map resource as pure starting state (no purchase, no RNG).
func set_initial_balance(faction: int, amount: int) -> bool:
	if not _valid_faction(faction) or amount < 0 or amount > CAPACITY:
		return false
	_balances[faction] = amount
	return true


func add_ball_cost() -> int:
	if _add_ball_cost_override > 0:
		return _add_ball_cost_override
	return 50 if _preset == PricePreset.HALF_PRICE else ADD_BALL_COST


func set_add_ball_cost_override(value: int) -> void:
	_add_ball_cost_override = value if value > 0 else 0


func add_ball_cost_override() -> int:
	return _add_ball_cost_override


func lucky_blast_cost() -> int:
	if _lucky_blast_cost_override > 0:
		return _lucky_blast_cost_override
	return 100 if _preset == PricePreset.HALF_PRICE else LUCKY_BLAST_COST


func set_lucky_blast_cost_override(value: int) -> void:
	_lucky_blast_cost_override = value if value > 0 else 0


func lucky_blast_cost_override() -> int:
	return _lucky_blast_cost_override


func income_model() -> int:
	return _income_model


# G4-B4: a left-gate hit in MULTIPLIER mode replaces the multiplier reward.
# Returns the amount actually credited (0 when full or invalid); the caller
# must then fall back to the normal multiplier settlement.
func claim_multiplier_reserve(faction: int) -> int:
	if _busy or not _valid_faction(faction):
		return 0
	var space: int = CAPACITY - balance(faction)
	if space <= 0:
		return 0
	var award: int = mini(MULTIPLIER_REWARD, space)
	_balances[faction] += award
	return award


func convert_pending(fire: int, faction: int) -> int:
	if _busy or not _valid_faction(faction) or fire <= 0:
		return fire
	@warning_ignore("integer_division")
	var diverted: int = mini(fire / CONVERSION_DIVISOR, CAPACITY - balance(faction))
	_balances[faction] += diverted
	return fire - diverted


# G4-B reserve gate transaction. Plan first, commit only after the firing route
# accepted the remainder; the caller owns the world mutation in between.
func plan_divert(pending: int, faction: int) -> Dictionary:
	if _busy or not _valid_faction(faction) or pending <= 0:
		return {"ok": false, "diverted": 0, "queued": 0}
	@warning_ignore("integer_division")
	var space: int = maxi(0, CAPACITY - balance(faction))
	@warning_ignore("integer_division")
	var diverted: int = mini(pending / CONVERSION_DIVISOR, space)
	return {"ok": true, "diverted": diverted, "queued": pending - diverted}


func commit_divert(faction: int, amount: int) -> bool:
	if amount < 0 or not _valid_faction(faction):
		return false
	if amount > CAPACITY - balance(faction):
		return false
	_balances[faction] += amount
	return true


func preset_id() -> int:
	return int(_preset)


func export_state() -> Dictionary:
	return {
		"preset": int(_preset),
		"income_model": int(_income_model),
		"balances": _balances.duplicate(),
		"blast_state": str(_blast_random.state),
	}


# Godot exposes the RNG state as a signed 64-bit int: negative values are legal.
# Parse the decimal text by hand so we accept the full signed range, reject
# signs/characters that str() never emits, and detect overflow before it wraps.
static func parse_signed_state(text: String) -> Dictionary:
	if text.is_empty():
		return {"ok": false, "value": 0}
	var negative: bool = text.begins_with("-")
	var digits: String = text.substr(1) if negative else text
	if digits.is_empty():
		return {"ok": false, "value": 0}
	for index in range(digits.length()):
		var code: int = digits.unicode_at(index)
		if code < 48 or code > 57:
			return {"ok": false, "value": 0}
	var trimmed: String = digits.lstrip("0")
	if trimmed.is_empty():
		trimmed = "0"
	if trimmed.length() > 19:
		return {"ok": false, "value": 0}
	if trimmed.length() == 19:
		var limit_text: String = INT64_MIN_MAGNITUDE_TEXT if negative else INT64_MAX_TEXT
		if trimmed > limit_text:
			return {"ok": false, "value": 0}
	if negative and trimmed == INT64_MIN_MAGNITUDE_TEXT:
		return {"ok": true, "value": INT64_MIN_VALUE}
	var magnitude: int = 0
	for index in range(trimmed.length()):
		magnitude = magnitude * 10 + int(trimmed[index])
	return {"ok": true, "value": -magnitude if negative else magnitude}


func import_state(data: Dictionary, expected_count: int = -1) -> bool:
	# Validate the whole block before assigning. No draws, no purchases, no
	# conversion replay: restore is pure state assignment.
	if not data is Dictionary:
		return false
	var target_count: int = faction_count if expected_count <= 0 else clampi(expected_count, 2, 8)
	var preset = data.get("preset", -1)
	var income_model = data.get("income_model", int(IncomeModel.PENDING_DIVERT))
	var balances = data.get("balances", [])
	var raw_state = data.get("blast_state", "")
	if not preset is int or int(preset) < 0 or int(preset) > int(PricePreset.HALF_PRICE):
		return false
	if not income_model is int or int(income_model) < 0 or int(income_model) > int(IncomeModel.MULTIPLIER):
		return false
	# Do not str() a JSON number: int/float has already lost precision by the
	# time it reaches GDScript. The state must arrive as decimal text.
	if not raw_state is String:
		return false
	var state_text: String = raw_state
	if not balances is Array or (balances as Array).size() != target_count:
		return false
	for value in balances:
		if not value is int or int(value) < 0 or int(value) > CAPACITY:
			return false
	var parsed_state: Dictionary = parse_signed_state(state_text)
	if not bool(parsed_state.get("ok", false)):
		return false
	_preset = int(preset)
	_income_model = int(income_model)
	faction_count = target_count
	_balances = []
	for index in range(faction_count):
		_balances.append(int(balances[index]))
	_blast_random.state = int(parsed_state.get("value", 0))
	_busy = false
	return true


func _can_buy(faction: int, cost: int, allowed: bool, effect: Callable) -> bool:
	return not _busy and allowed and _valid_faction(faction) and balance(faction) >= cost and effect.is_valid()


func try_buy_control_ball(faction: int, allowed: bool, effect: Callable) -> bool:
	if not _can_buy(faction, add_ball_cost(), allowed, effect):
		return false
	return _purchase(faction, add_ball_cost(), effect) > 0


func try_buy_lucky_blast(faction: int, allowed: bool, eligible_cells: Array, effect: Callable) -> int:
	# Caller supplies current non-owned, claimable cells; not walls. Sort the
	# authoritative candidate list before drawing so input order is irrelevant.
	if not _can_buy(faction, lucky_blast_cost(), allowed, effect) or eligible_cells.is_empty():
		return 0
	var seen: Dictionary = {}
	var cells: Array[Vector2i] = []
	for cell in eligible_cells:
		if not cell is Vector2i or cell.x < 0 or cell.y < 0 or seen.has(cell):
			return 0
		seen[cell] = true
		cells.append(cell)
	cells.sort()
	var old_state: int = _blast_random.state
	var center: Vector2i = cells[_blast_random.randi_range(0, cells.size() - 1)]
	var applied: int = _purchase(faction, lucky_blast_cost(), effect.bind(center, LUCKY_BLAST_RADIUS))
	if applied == 0:
		_blast_random.state = old_state
	return applied


# D2 direct spend for shared-reserve skills (local gravity). Atomic: all or
# nothing, no RNG, no world mutation.
func spend(faction: int, amount: int) -> bool:
	if _busy or not _valid_faction(faction) or amount < 0:
		return false
	if amount == 0:
		return true
	if balance(faction) < amount:
		return false
	_balances[faction] -= amount
	return true


func _purchase(faction: int, cost: int, effect: Callable) -> int:
	# The effect must be all-or-nothing: zero/false means NO world mutation.
	# Account rollback cannot undo arbitrary external world changes.
	_busy = true
	_balances[faction] -= cost
	var result = effect.call()
	var applied: int = 0
	if result is bool:
		applied = 1 if result else 0
	elif result is int and result > 0:
		applied = result
	if applied == 0:
		_balances[faction] += cost
	_busy = false
	return applied


func snapshot() -> Dictionary:
	# Diagnostic state, not a production save schema.
	return {
		"balances": _balances.duplicate(),
		"preset": int(_preset),
		"income_model": int(_income_model),
		"blast_state": str(_blast_random.state),
	}
