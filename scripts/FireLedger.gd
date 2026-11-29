extends RefCounted
class_name FireLedger

# One account per chamber/faction. Integer hundredths of firepower, NOT reserve currency.
# Standalone preparation: no caller in production; persistence and spawn transaction
# wiring belong to G4. A returned batch describes commitments, not actual turret queues.
const UNIT_SCALE: int = 100
# Arithmetic safety limit, not a gameplay cap (10 billion firepower).
const MAX_UNITS: int = 1_000_000_000_000
const MAX_COST: int = 1_000_000
enum Outcome { FIRED, LOST, RETURNED }

var _balances: Dictionary = {}
# batch id -> type id -> {cost_units, count}; count is the unsettled commitment.
var _open: Dictionary = {}
var _next_batch_id: int = 1
var _input_units: int = 0
var _converted_units: int = 0
var _fired_units: int = 0
var _lost_units: int = 0
var _returned_units: int = 0


func _reject(reason: String) -> Dictionary:
	return {"ok": false, "error": reason}


func allocate(fire: int, shares: Dictionary, ruleset: WeaponRuleset) -> Dictionary:
	# Reject the whole request before mutation. No silent standard-ammo fallback.
	if ruleset == null or fire <= 0 or fire > (MAX_UNITS - _input_units) / UNIT_SCALE:
		return _reject("invalid fire or ruleset")
	var standard: int = WeaponRuleset.BulletType.STANDARD
	if not ruleset.is_unlocked(standard) or ruleset.costs.get(standard) != 1:
		return _reject("standard cost must be one")
	var total_share: int = 0
	for key in shares:
		if not key is int or key == standard or not WeaponRuleset.DEFAULT_COSTS.has(key):
			return _reject("invalid special type")
		var percent = shares[key]
		if not percent is int or percent < 0 or percent > 100:
			return _reject("invalid share")
		if not ruleset.is_unlocked(key):
			return _reject("locked special type")
		total_share += percent
		if total_share > 100:
			return _reject("shares exceed 100")

	var next_balances: Dictionary = _balances.duplicate()
	for key in shares:
		next_balances[key] = int(next_balances.get(key, 0)) + fire * int(shares[key])
	next_balances[standard] = int(next_balances.get(standard, 0)) + fire * (100 - total_share)
	var rows: Array = []
	var commitments: Dictionary = {}
	var converted: int = 0
	var keys: Array = next_balances.keys()
	keys.sort()
	for type_id in keys:
		# A locked type retains its balance. No implicit refund or conversion.
		if not ruleset.is_unlocked(type_id):
			continue
		var cost = ruleset.costs.get(type_id)
		if not cost is int or cost <= 0 or cost > MAX_COST:
			return _reject("invalid redemption cost")
		var cost_units: int = int(cost) * UNIT_SCALE
		var balance: int = int(next_balances[type_id])
		@warning_ignore("integer_division")
		var count: int = balance / cost_units
		if count <= 0:
			continue
		var spent: int = count * cost_units
		converted += spent
		next_balances[type_id] = balance - spent
		commitments[type_id] = {"cost_units": cost_units, "count": count}
		rows.append({"batch_id": _next_batch_id, "type_id": type_id, "cost_units": cost_units, "count": count})
	if converted > MAX_UNITS - _converted_units:
		return _reject("conversion accounting limit")
	_balances = next_balances
	_input_units += fire * UNIT_SCALE
	_converted_units += converted
	var batch_id: int = 0
	if not commitments.is_empty():
		batch_id = _next_batch_id
		_next_batch_id += 1
		_open[batch_id] = commitments
	# Rows do not alias internal commitments. The caller must install actual
	# queue entries or settle rejected entries explicitly before auditing.
	return {"ok": true, "batch_id": batch_id, "rows": rows}


func settle(batch_id: int, type_id: int, count: int, outcome: Outcome) -> bool:
	# Only acknowledge actual successful creation as FIRED. A rejected spawn
	# must remain pending or be explicitly LOST/RETURNED by the caller.
	if count <= 0 or not _open.has(batch_id):
		return false
	if outcome != Outcome.FIRED and outcome != Outcome.LOST and outcome != Outcome.RETURNED:
		return false
	var batch: Dictionary = _open[batch_id]
	if not batch.has(type_id):
		return false
	var entry: Dictionary = batch[type_id]
	if count > int(entry["count"]):
		return false
	var units: int = count * int(entry["cost_units"])
	match outcome:
		Outcome.FIRED:
			_fired_units += units
		Outcome.LOST:
			_lost_units += units
		Outcome.RETURNED:
			# Refund to the original typed balance, at the committed cost.
			_returned_units += units
			_balances[type_id] = int(_balances.get(type_id, 0)) + units
	entry["count"] = int(entry["count"]) - count
	if int(entry["count"]) == 0:
		batch.erase(type_id)
	if batch.is_empty():
		_open.erase(batch_id)
	return true


func remaining_units() -> int:
	var result: int = 0
	for units in _balances.values():
		result += int(units)
	return result


func audit_pending(actual_rows: Array) -> Dictionary:
	# Caller must enumerate independent real turret queues (all turrets sharing
	# this account). Never use rows reconstructed from this ledger as evidence.
	var actual: Dictionary = {}
	var actual_units: int = 0
	for raw in actual_rows:
		if not raw is Dictionary:
			return _reject("invalid queue row")
		var batch_id = raw.get("batch_id")
		var type_id = raw.get("type_id")
		var count = raw.get("count")
		var cost_units = raw.get("cost_units")
		if not batch_id is int or not type_id is int or not count is int or not cost_units is int:
			return _reject("noninteger queue row")
		if not _open.has(batch_id) or count <= 0:
			return _reject("unknown batch or invalid count")
		var batch: Dictionary = _open[batch_id]
		if not batch.has(type_id):
			return _reject("unknown commitment")
		var entry: Dictionary = batch[type_id]
		if cost_units != entry["cost_units"]:
			return _reject("queue cost differs from commitment")
		var seen: Dictionary = actual.get(batch_id, {})
		var old_count: int = int(seen.get(type_id, 0))
		if count > int(entry["count"]) - old_count:
			return _reject("queue count exceeds commitment")
		seen[type_id] = old_count + int(count)
		actual[batch_id] = seen
		actual_units += int(count) * int(cost_units)
	for batch_id in _open:
		var batch: Dictionary = _open[batch_id]
		var seen: Dictionary = actual.get(batch_id, {})
		for type_id in batch:
			if int(seen.get(type_id, 0)) != int(batch[type_id]["count"]):
				return _reject("missing queue commitment")
	if _input_units + _returned_units != _converted_units + remaining_units():
		return _reject("allocation imbalance")
	if _converted_units != _fired_units + _lost_units + _returned_units + actual_units:
		return _reject("settlement imbalance")
	return {"ok": true, "pending_units": actual_units}


func snapshot() -> Dictionary:
	# Diagnostic copy only. Not a save schema.
	return {
		"balances": _balances.duplicate(true),
		"open": _open.duplicate(true),
		"next_batch_id": _next_batch_id,
		"input_units": _input_units,
		"converted_units": _converted_units,
		"fired_units": _fired_units,
		"lost_units": _lost_units,
		"returned_units": _returned_units,
	}
