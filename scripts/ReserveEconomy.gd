extends RefCounted
class_name ReserveEconomy

# Experimental preparation only. Reserve is not the FireLedger balance.
# One quarter of pending fire is diverted, one fire unit per reserve unit,
# preserving the original prototype's conversion semantics.
enum PricePreset { STANDARD, HALF_PRICE }
const CAPACITY: int = 400
const CONVERSION_DIVISOR: int = 4
const ADD_BALL_COST: int = 100
const LUCKY_BLAST_COST: int = 200
const LUCKY_BLAST_RADIUS: int = 3
const LUCKY_BLAST_SEED_SALT: int = 0x4c55434b59424c41

var _balances: Array[int] = [0, 0, 0, 0]
var _blast_random := RandomNumberGenerator.new()
var _preset: PricePreset
var _busy: bool = false


func _init(match_seed: int, preset: PricePreset = PricePreset.STANDARD) -> void:
	_preset = preset
	_blast_random.seed = match_seed ^ LUCKY_BLAST_SEED_SALT


func _valid_faction(faction: int) -> bool:
	return faction >= 0 and faction < 4


func balance(faction: int) -> int:
	return _balances[faction] if _valid_faction(faction) else 0


func add_ball_cost() -> int:
	return 50 if _preset == PricePreset.HALF_PRICE else ADD_BALL_COST


func lucky_blast_cost() -> int:
	return 100 if _preset == PricePreset.HALF_PRICE else LUCKY_BLAST_COST


func convert_pending(fire: int, faction: int) -> int:
	if _busy or not _valid_faction(faction) or fire <= 0:
		return fire
	@warning_ignore("integer_division")
	var diverted: int = mini(fire / CONVERSION_DIVISOR, CAPACITY - balance(faction))
	_balances[faction] += diverted
	return fire - diverted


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
	return {"balances": _balances.duplicate(), "preset": int(_preset), "blast_state": str(_blast_random.state)}
