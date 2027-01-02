extends RefCounted
class_name DiplomacyState

# Diplomacy state for 2..8 factions. Legacy saves without objectives are truces.
#
# Rules (first version, parameters in GameConfig are candidates):
# - One bilateral agreement plus at most one allied relief army per campaign.
# - One side is the initiator (gave border land); the receiver gets a protection
#   window. For joint campaigns this also protects the receiver against betrayal.
# - Betrayal returns no land and records credit loss + a per-target re-proposal
#   block.
# - Pending proposals are bilateral: target must accept; they expire by tick.
# - No shared victory, no land inheritance.

signal joint_changed

const VERSION: int = 1
# Optional campaign terms on six/eight-seat boards. No extra ammunition.
const CAMPAIGN_TICKS := 3600
const SALVO_PERIOD := 360
const SALVO_TICKS := 120
var objective: Array[int] = []
const Aftermath = preload("res://scripts/Aftermath.gd")
var talks: Array = []
const Terms = preload("res://scripts/TreatyTerms.gd")
var terms: Array = []
const Joint = preload("res://scripts/JointOffensive.gd")
var joint: Array = []
var combat_tick := 0
var court_siege = null # RoyalCourt owns and saves the private siege.
# Only populated during the synchronous lethal hit callback, never serialized.
var lethal_attacker := -1
# Local preview only, like a held input. Never persists across a reload.
var preparing_gun := 0
var preparing_side := -1
# Transient aim, reconstructed at tick start from live representatives.
var holding := {}
var orders := {}
var sector: Dictionary = {}
# Only the third party points to a signatory. Its target and clock are
# inherited, so a save cannot give it a different expiry or enemy.
var support: Array[int] = []
var goodwill: Array = []
var supplied: Array[bool] = []
const MIN_FACTIONS: int = 2
const MAX_FACTIONS: int = 8
const DEFAULT_FACTION_COUNT: int = 4
const MAX_PENDING_CELLS: int = 4096
const MAX_TICK: int = 1_000_000_000

var faction_count: int = DEFAULT_FACTION_COUNT
var ally: Array[int] = []
# For an allied faction: the initiator's faction id. -1 when not allied.
var initiator: Array[int] = []
var alliance_started_tick: Array[int] = []
# Absolute tick until which the receiver may not betray first; 0 = none/expired.
var protection_end_tick: Array[int] = []
var betrayal_count: Array[int] = []
# n x n matrix: proposal_block_until[proposer][target] (absolute tick).
var proposal_block_until: Array = []
# Per-faction AI pause after a failed/expired proposal (absolute tick). Kept
# alongside the human-usable block matrix so human re-proposals stay allowed.
var ai_proposal_cooldown_until: Array[int] = []
# Pending bilateral proposals: {proposer, target, expiry_tick, cells:[Vector2i]}.
var pending: Array = []


func _init(count: int = DEFAULT_FACTION_COUNT) -> void:
	faction_count = clampi(count, MIN_FACTIONS, MAX_FACTIONS)
	reset()


func reset() -> void:
	talks.clear()
	terms.clear()
	joint.clear()
	combat_tick = 0
	court_siege = null
	lethal_attacker = -1
	clear_preparation()
	objective.clear()
	holding.clear()
	orders.clear()
	sector = {}
	support.clear()
	goodwill.clear()
	supplied.clear()
	ally.clear()
	initiator.clear()
	alliance_started_tick.clear()
	protection_end_tick.clear()
	betrayal_count.clear()
	proposal_block_until.clear()
	ai_proposal_cooldown_until.clear()
	pending.clear()
	for i in range(faction_count):
		joint.append(Joint.fresh())
		terms.append(Terms.fresh())
		support.append(-1)
		supplied.append(false)
		var history := []
		history.resize(faction_count)
		history.fill(0)
		goodwill.append(history)
		objective.append(-1)
		ally.append(-1)
		initiator.append(-1)
		alliance_started_tick.append(0)
		protection_end_tick.append(0)
		betrayal_count.append(0)
		ai_proposal_cooldown_until.append(0)
		var row: Array[int] = []
		for j in range(faction_count):
			row.append(0)
		proposal_block_until.append(row)


func _valid_faction(faction: int) -> bool:
	return faction >= 0 and faction < faction_count


func are_allies(a: int, b: int) -> bool:
	if not _valid_faction(a) or not _valid_faction(b) or a == b:
		return false
	if support[a] >= 0:
		return support[a] == b or ally[support[a]] == b
	if support[b] >= 0:
		return support[b] == a or ally[support[b]] == a
	return ally[a] == b and ally[b] == a


func helper(f: int) -> int:
	if not _valid_faction(f) or ally[f] < 0:
		return -1
	var h := support.find(f)
	return h if h >= 0 else support.find(ally[f])


func group(f: int) -> Array[int]:
	var members: Array[int] = [f]
	for other in faction_count:
		if are_allies(f, other):
			members.append(other)
	return members


func host(f: int) -> int:
	return support[f] if support[f] >= 0 else f


func goal(f: int) -> int:
	return objective[host(f)] if _valid_faction(f) else -1


func remember(receiver: int, actor: int, delta: int) -> void:
	goodwill[receiver][actor] = clampi(int(goodwill[receiver][actor]) + delta, -2, 2)


func _dismiss(f: int) -> void:
	var h := helper(f)
	if h >= 0:
		joint[h] = Joint.fresh()
		support[h] = -1
		supplied[h] = false
		holding.erase(h)
		orders.erase(h)


func has_ally(faction: int) -> bool:
	return _valid_faction(faction) and (support[faction] >= 0 or ally[faction] >= 0)


func ally_of(faction: int) -> int:
	return maxi(support[faction], ally[faction]) if _valid_faction(faction) else -1


func is_initiator(faction: int) -> bool:
	return has_ally(faction) and int(initiator[faction]) == faction


func is_receiver(faction: int) -> bool:
	return has_ally(faction) and support[faction] < 0 and int(initiator[faction]) != faction


func protection_remaining(faction: int, tick: int) -> int:
	if _valid_faction(faction) and support[faction] >= 0:
		return remaining(faction, tick)
	if has_ally(faction) and objective[faction] >= 0:
		var until := alliance_started_tick[faction] + GameConfig.DIPLOMACY_PROTECTION_TICKS
		if terms[faction].renewed >= 0:
			until = maxi(until, terms[faction].renewed + Terms.GUARANTEE)
		return maxi(0, until - tick)
	if not _valid_faction(faction) or not is_receiver(faction):
		return 0
	return maxi(0, int(protection_end_tick[faction]) - tick)


func can_betray(faction: int, tick: int) -> bool:
	if not has_ally(faction) or support[faction] >= 0:
		return false
	if objective[faction] >= 0:
		return protection_remaining(faction, tick) == 0
	if is_initiator(faction):
		return true
	var until: int = int(protection_end_tick[faction])
	return until == 0 or tick >= until


func proposal_blocked(proposer: int, target: int, tick: int) -> bool:
	if not _valid_faction(proposer) or not _valid_faction(target):
		return true
	return int(proposal_block_until[proposer][target]) > tick


func set_proposal_block(proposer: int, target: int, until_tick: int) -> void:
	if not _valid_faction(proposer) or not _valid_faction(target) or proposer == target:
		return
	proposal_block_until[proposer][target] = maxi(0, mini(MAX_TICK, until_tick))


func ai_proposal_cooling(faction: int, tick: int) -> bool:
	if not _valid_faction(faction):
		return true
	return tick < int(ai_proposal_cooldown_until[faction])


func set_ai_proposal_cooldown(faction: int, until_tick: int) -> void:
	if not _valid_faction(faction):
		return
	ai_proposal_cooldown_until[faction] = clampi(until_tick, 0, MAX_TICK)


func has_pending_for(faction: int) -> bool:
	for entry in pending:
		if int(entry.get("proposer", -1)) == faction or int(entry.get("target", -1)) == faction:
			return true
	return false


func pending_index(proposer: int, target: int) -> int:
	for i in range(pending.size()):
		var entry: Dictionary = pending[i]
		if int(entry.get("proposer", -1)) == proposer and int(entry.get("target", -1)) == target:
			return i
	return -1


static func valid_objective(count: int, a: int, b: int, foe: int) -> bool:
	return foe == -1 or (count in [6, 7, 8] and foe >= 0 and foe < count and foe != a and foe != b)


func add_pending(proposer: int, target: int, expiry_tick: int, cells: Array, foe: int = -1) -> bool:
	if not valid_objective(faction_count, proposer, target, foe):
		return false
	if not _valid_faction(proposer) or not _valid_faction(target) or proposer == target:
		return false
	if has_ally(proposer) or has_ally(target):
		return false
	if has_pending_for(proposer) or has_pending_for(target):
		return false
	if cells.is_empty() or cells.size() > MAX_PENDING_CELLS:
		return false
	var stored_cells: Array = []
	for raw in cells:
		if not raw is Vector2i:
			return false
		var cell: Vector2i = raw
		if cell.x < 0 or cell.y < 0 or cell.x > 1024 or cell.y > 1024:
			return false
		stored_cells.append(cell)
	pending.append({
		"proposer": proposer,
		"target": target,
		"expiry_tick": maxi(0, expiry_tick),
		"cells": stored_cells,
		"objective": foe,
	})
	return true


func get_pending(proposer: int, target: int) -> Dictionary:
	var index: int = pending_index(proposer, target)
	if index < 0:
		return {}
	return (pending[index] as Dictionary).duplicate(true)


func remove_pending(proposer: int, target: int) -> Dictionary:
	var index: int = pending_index(proposer, target)
	if index < 0:
		return {}
	var entry: Dictionary = pending[index]
	pending.remove_at(index)
	return entry


func expire_pending(tick: int) -> Array:
	var expired: Array = []
	var kept: Array = []
	for entry in pending:
		var proposer: int = int(entry.get("proposer", -1))
		var target: int = int(entry.get("target", -1))
		if tick >= int(entry.get("expiry_tick", 0)) or has_ally(proposer) or has_ally(target):
			expired.append(entry)
		else:
			kept.append(entry)
	pending = kept
	return expired


# Removes every pending proposal and returns them in stored order. Used when
# only two factions remain: new alliances are permanently forbidden.
func clear_pending() -> Array:
	var dropped: Array = pending.duplicate()
	pending.clear()
	return dropped


func activate_alliance(proposer: int, target: int, tick: int, protection_ticks: int, foe: int = -1) -> bool:
	if not valid_objective(faction_count, proposer, target, foe):
		return false
	if not _valid_faction(proposer) or not _valid_faction(target) or proposer == target:
		return false
	if has_ally(proposer) or has_ally(target):
		return false
	objective[proposer] = foe
	objective[target] = foe
	ally[proposer] = target
	ally[target] = proposer
	initiator[proposer] = proposer
	initiator[target] = proposer
	alliance_started_tick[proposer] = tick
	alliance_started_tick[target] = tick
	protection_end_tick[proposer] = 0
	protection_end_tick[target] = tick + maxi(0, protection_ticks)
	remove_pending(proposer, target)
	remove_pending(target, proposer)
	return true


# Breaks the allied pair. record_betrayal applies the protection rule and the
# betrayer credit/block; forced dissolution / elimination clears without blame.
func break_alliance(faction: int, tick: int, record_betrayal: bool, block_ticks: int) -> Dictionary:
	if not has_ally(faction) or support[faction] >= 0:
		return {"ok": false, "reason": "no_ally", "partner": -1, "betrayed": false}
	if record_betrayal and not can_betray(faction, tick):
		return {"ok": false, "reason": "protection", "partner": ally[faction], "betrayed": false}
	var partner: int = ally[faction]
	if record_betrayal and faction_count in [6, 7, 8]:
		remember(partner, faction, -2)
		var h := helper(faction)
		if h >= 0:
			remember(h, faction, -2)
	_dismiss(faction)
	ally[faction] = -1
	ally[partner] = -1
	_clear_order(faction)
	_clear_order(partner)
	initiator[faction] = -1
	initiator[partner] = -1
	alliance_started_tick[faction] = 0
	alliance_started_tick[partner] = 0
	protection_end_tick[faction] = 0
	protection_end_tick[partner] = 0
	if record_betrayal:
		betrayal_count[faction] = mini(MAX_TICK, betrayal_count[faction] + 1)
		if block_ticks > 0:
			set_proposal_block(faction, partner, tick + block_ticks)
	return {"ok": true, "reason": "betrayal" if record_betrayal else "dissolved", "partner": partner, "betrayed": record_betrayal}


# Returns receivers whose protection expired at/after tick; clears their timer.
func expire_protections(tick: int) -> Array:
	var expired: Array = []
	for faction in range(faction_count):
		if is_receiver(faction) and int(protection_end_tick[faction]) > 0 and tick >= int(protection_end_tick[faction]):
			protection_end_tick[faction] = 0
			expired.append(faction)
	return expired


func clear_preparation() -> void:
	preparing_side = -1
	preparing_gun = 0


func _clear_order(f: int) -> void:
	if preparing_side == f:
		clear_preparation()
	joint[f] = Joint.fresh()
	terms[f].mutual = false
	terms[f].renewed = -1
	objective[f] = -1
	supplied[f] = false
	holding.erase(f)
	orders.erase(f)


func remaining(f: int, tick: int) -> int:
	if not has_ally(f) or goal(f) < 0:
		return 0
	var s := host(f)
	var extra := Terms.EXTRA if terms[s].renewed >= 0 else 0
	return maxi(0, alliance_started_tick[s] + CAMPAIGN_TICKS + extra - tick)


# Elimination: clears alliance (no blame, no land inheritance) and pending
# proposals involving the faction. Returns former ally id or -1.
func on_faction_eliminated(faction: int) -> int:
	if not _valid_faction(faction):
		return -1
	for row in talks.duplicate():
		if faction in [row.a, row.b]:
			talks.erase(row)
	# A defeated objective leaves neither a stale target nor a permanent
	# ceasefire purchased for only one campaign.
	for i in faction_count:
		if objective[i] == faction:
			break_alliance(i, 0, false, 0)
	if support[faction] >= 0:
		support[faction] = -1
		_clear_order(faction)
	_dismiss(faction)
	var former_ally: int = ally[faction] if has_ally(faction) else -1
	if former_ally >= 0:
		ally[faction] = -1
		ally[former_ally] = -1
		_clear_order(faction)
		_clear_order(former_ally)
		initiator[faction] = -1
		initiator[former_ally] = -1
		alliance_started_tick[faction] = 0
		alliance_started_tick[former_ally] = 0
		protection_end_tick[faction] = 0
		protection_end_tick[former_ally] = 0
	var kept: Array = []
	for entry in pending:
		var proposer: int = int(entry.get("proposer", -1))
		var target: int = int(entry.get("target", -1))
		if proposer == faction or target == faction or int(entry.get("objective", -1)) == faction:
			continue
		kept.append(entry)
	pending = kept
	return former_ally


# Dynamic territory compensation: base share of proposer territory scaled by
# the proposer/target size ratio (stronger proposer pays more), bounded by the
# eligible border cells and leaving the proposer at least one cell.
static func compensation_cell_count(proposer_cells: int, target_cells: int, eligible_count: int) -> int:
	if proposer_cells <= 0 or eligible_count <= 0:
		return 0
	var base: int = maxi(1, int(ceil(float(proposer_cells) * GameConfig.DIPLOMACY_LAND_BASE_RATIO)))
	var ratio: float = float(proposer_cells) / float(maxi(1, target_cells))
	var scale: float = clampf(ratio, GameConfig.DIPLOMACY_LAND_RATIO_SCALE_MIN, GameConfig.DIPLOMACY_LAND_RATIO_SCALE_MAX)
	var desired: int = maxi(1, int(round(float(base) * scale)))
	desired = mini(desired, eligible_count)
	desired = mini(desired, maxi(0, proposer_cells - 1))
	return desired


func export_state() -> Dictionary:
	var pending_out: Array = []
	var ordered: Array = pending.duplicate(true)
	ordered.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var pa: int = int(a.get("proposer", 0))
		var pb: int = int(b.get("proposer", 0))
		if pa == pb:
			return int(a.get("target", 0)) < int(b.get("target", 0))
		return pa < pb
	)
	for entry in ordered:
		var cells_out: Array = []
		for cell in entry.get("cells", []):
			cells_out.append([int(cell.x), int(cell.y)])
		pending_out.append({
			"proposer": int(entry.get("proposer", -1)),
			"target": int(entry.get("target", -1)),
			"expiry_tick": int(entry.get("expiry_tick", 0)),
			"cells": cells_out,
			"objective": int(entry.get("objective", -1)),
		})
	var block_out: Array = []
	for i in range(faction_count):
		block_out.append(proposal_block_until[i].duplicate())
	return {
		"version": VERSION,
		"faction_count": faction_count,
		"ally": ally.duplicate(),
		"objective": objective.duplicate(),
		"support": support.duplicate(),
		"goodwill": goodwill.duplicate(true),
		"supplied": supplied.duplicate(),
		"sector": sector.duplicate(),
		"joint": joint.duplicate(true),
		"talks": talks.duplicate(true),
		"terms": terms.duplicate(true),
		"initiator": initiator.duplicate(),
		"alliance_started_tick": alliance_started_tick.duplicate(),
		"protection_end_tick": protection_end_tick.duplicate(),
		"betrayal_count": betrayal_count.duplicate(),
		"proposal_block_until": block_out,
		"ai_proposal_cooldown_until": ai_proposal_cooldown_until.duplicate(),
		"pending": pending_out,
	}


static func _is_int(value) -> bool:
	return value is int


static func _is_int_pair(value, max_value: int) -> bool:
	if not (value is Array) or (value as Array).size() != 2:
		return false
	var x = value[0]
	var y = value[1]
	if not (x is int) or not (y is int):
		return false
	return int(x) >= 0 and int(y) >= 0 and int(x) <= max_value and int(y) <= max_value


static func validate_state(data, expected_count: int = -1) -> Dictionary:
	if not (data is Dictionary):
		return {"ok": false, "error": "diplomacy is not a dictionary"}
	var block: Dictionary = data
	if not _is_int(block.get("version")) or int(block.get("version")) != VERSION:
		return {"ok": false, "error": "diplomacy version"}
	var count_raw = block.get("faction_count")
	if not _is_int(count_raw):
		return {"ok": false, "error": "diplomacy faction_count type"}
	var count: int = int(count_raw)
	if count < MIN_FACTIONS or count > MAX_FACTIONS:
		return {"ok": false, "error": "diplomacy faction_count range"}
	if expected_count > 0 and count != expected_count:
		return {"ok": false, "error": "diplomacy faction_count mismatch"}
	if not Aftermath.valid(block.get("talks", []), count):
		return {"ok": false, "error": "invalid settlement"}
	if block.has("joint") and not Joint.valid(block.joint, count, MAX_TICK):
		return {"ok": false, "error": "joint history"}
	var command = block.get("sector", {})
	if not command is Dictionary:
		return {"ok": false, "error": "sector type"}
	if not command.is_empty():
		for key in ["side", "enemy", "start", "x", "y"]:
			if not _is_int(command.get(key)) or command[key] < 0:
				return {"ok": false, "error": "sector field"}
		if command.side >= count or command.enemy >= count or command.side == command.enemy \
				or command.start > MAX_TICK or command.x > 1024 or command.y > 1024 \
				or not command.get("ended", false) is bool or command.size() != (6 if command.has("ended") else 5):
			return {"ok": false, "error": "sector range"}
	var arrays: Dictionary = {
		"ally": block.get("ally"),
		"initiator": block.get("initiator"),
		"alliance_started_tick": block.get("alliance_started_tick"),
		"protection_end_tick": block.get("protection_end_tick"),
		"betrayal_count": block.get("betrayal_count"),
	}
	for key in arrays.keys():
		var raw = arrays[key]
		if not (raw is Array) or (raw as Array).size() != count:
			return {"ok": false, "error": "diplomacy %s shape" % str(key)}
	var ally_arr: Array = arrays["ally"]
	var init_arr: Array = arrays["initiator"]
	var started_arr: Array = arrays["alliance_started_tick"]
	var protect_arr: Array = arrays["protection_end_tick"]
	var betrayal_arr: Array = arrays["betrayal_count"]
	for i in range(count):
		if not _is_int(ally_arr[i]) or int(ally_arr[i]) < -1 or int(ally_arr[i]) >= count:
			return {"ok": false, "error": "diplomacy ally value"}
		if not _is_int(init_arr[i]) or int(init_arr[i]) < -1 or int(init_arr[i]) >= count:
			return {"ok": false, "error": "diplomacy initiator value"}
		if not _is_int(started_arr[i]) or int(started_arr[i]) < 0 or int(started_arr[i]) > MAX_TICK:
			return {"ok": false, "error": "diplomacy alliance start tick"}
		if not _is_int(protect_arr[i]) or int(protect_arr[i]) < 0 or int(protect_arr[i]) > MAX_TICK:
			return {"ok": false, "error": "diplomacy protection tick"}
		if not _is_int(betrayal_arr[i]) or int(betrayal_arr[i]) < 0 or int(betrayal_arr[i]) > MAX_TICK:
			return {"ok": false, "error": "diplomacy betrayal count"}
	# Older saves without objectives retain their original truce terms.
	if block.has("objective"):
		var goals = block.objective
		if not (goals is Array) or goals.size() != count:
			return {"ok": false, "error": "diplomacy objective shape"}
		for i in count:
			var partner := int(ally_arr[i])
			if not _is_int(goals[i]) or not valid_objective(count, i, partner, int(goals[i])):
				return {"ok": false, "error": "diplomacy objective"}
			if int(goals[i]) >= 0 and (partner < 0 or goals[partner] != goals[i]):
				return {"ok": false, "error": "diplomacy objective symmetry"}
	# Symmetric, at-most-one alliances with one initiator and consistent ticks.
	for i in range(count):
		var partner: int = int(ally_arr[i])
		if partner < 0:
			if int(init_arr[i]) != -1 or int(started_arr[i]) != 0 or int(protect_arr[i]) != 0:
				return {"ok": false, "error": "diplomacy unallied fields"}
			continue
		if partner == i or int(ally_arr[partner]) != i:
			return {"ok": false, "error": "diplomacy alliance symmetry"}
		var init_id: int = int(init_arr[i])
		if init_id != i and init_id != partner:
			return {"ok": false, "error": "diplomacy initiator membership"}
		if int(init_arr[partner]) != init_id:
			return {"ok": false, "error": "diplomacy initiator symmetry"}
		if int(started_arr[i]) != int(started_arr[partner]):
			return {"ok": false, "error": "diplomacy start tick symmetry"}
		if i == init_id:
			if int(protect_arr[i]) != 0:
				return {"ok": false, "error": "diplomacy initiator protection"}
		else:
			var receiver_protect: int = int(protect_arr[i])
			if receiver_protect != 0 and receiver_protect < int(started_arr[i]):
				return {"ok": false, "error": "diplomacy protection before start"}
	# Proposal block matrix.
	var block_matrix = block.get("proposal_block_until")
	if not (block_matrix is Array) or (block_matrix as Array).size() != count:
		return {"ok": false, "error": "diplomacy proposal_block shape"}
	for i in range(count):
		var row = block_matrix[i]
		if not (row is Array) or (row as Array).size() != count:
			return {"ok": false, "error": "diplomacy proposal_block row"}
		for j in range(count):
			if not _is_int(row[j]) or int(row[j]) < 0 or int(row[j]) > MAX_TICK:
				return {"ok": false, "error": "diplomacy proposal_block value"}
			if i == j and int(row[j]) != 0:
				return {"ok": false, "error": "diplomacy self proposal block"}
	# optional AI cooldown array (older blocks without it restore zeros).
	if block.has("ai_proposal_cooldown_until"):
		var cooldown = block.get("ai_proposal_cooldown_until")
		if not (cooldown is Array) or (cooldown as Array).size() != count:
			return {"ok": false, "error": "diplomacy ai cooldown shape"}
		for value in cooldown:
			if not _is_int(value) or int(value) < 0 or int(value) > MAX_TICK:
				return {"ok": false, "error": "diplomacy ai cooldown value"}
	# Pending proposals: distinct pairs, each faction involved at most once,
	# no allied faction, valid cells.
	var pending_raw = block.get("pending")
	if not (pending_raw is Array):
		return {"ok": false, "error": "diplomacy pending shape"}
	if (pending_raw as Array).size() > count:
		return {"ok": false, "error": "diplomacy pending too many"}
	var involved: Dictionary = {}
	var pairs: Dictionary = {}
	for entry in pending_raw:
		if not (entry is Dictionary):
			return {"ok": false, "error": "diplomacy pending entry"}
		var proposer = entry.get("proposer", null)
		var target = entry.get("target", null)
		var expiry = entry.get("expiry_tick", null)
		var cells = entry.get("cells", null)
		if not _is_int(proposer) or not _is_int(target) or not _is_int(expiry):
			return {"ok": false, "error": "diplomacy pending types"}
		var p: int = int(proposer)
		var t: int = int(target)
		if p < 0 or p >= count or t < 0 or t >= count or p == t:
			return {"ok": false, "error": "diplomacy pending factions"}
		var foe = entry.get("objective", -1)
		if not _is_int(foe) or not valid_objective(count, p, t, int(foe)):
			return {"ok": false, "error": "diplomacy pending objective"}
		if int(expiry) < 0 or int(expiry) > MAX_TICK:
			return {"ok": false, "error": "diplomacy pending expiry"}
		if int(ally_arr[p]) >= 0 or int(ally_arr[t]) >= 0:
			return {"ok": false, "error": "diplomacy pending with allied faction"}
		if involved.has(p) or involved.has(t):
			return {"ok": false, "error": "diplomacy pending duplicate faction"}
		involved[p] = true
		involved[t] = true
		var pair_key: String = "%d>%d" % [p, t]
		var reverse_key: String = "%d>%d" % [t, p]
		if pairs.has(pair_key) or pairs.has(reverse_key):
			return {"ok": false, "error": "diplomacy pending duplicate pair"}
		pairs[pair_key] = true
		if not (cells is Array) or (cells as Array).is_empty() or (cells as Array).size() > MAX_PENDING_CELLS:
			return {"ok": false, "error": "diplomacy pending cells shape"}
		var seen_cells: Dictionary = {}
		for raw_cell in cells:
			if not _is_int_pair(raw_cell, 1024):
				return {"ok": false, "error": "diplomacy pending cell value"}
			var key: String = "%d,%d" % [int(raw_cell[0]), int(raw_cell[1])]
			if seen_cells.has(key):
				return {"ok": false, "error": "diplomacy pending duplicate cell"}
			seen_cells[key] = true
	if block.has("support") or block.has("goodwill") or block.has("supplied"):
		for key in ["support", "goodwill", "supplied"]:
			if not (block.get(key) is Array) or block[key].size() != count:
				return {"ok": false, "error": "diplomacy relief shape"}
		var joined := {}
		for f in count:
			var row = block.goodwill[f]
			if not (row is Array) or row.size() != count:
				return {"ok": false, "error": "diplomacy history shape"}
			for k in count:
				if not _is_int(row[k]) or row[k] < -2 or row[k] > 2 or (k == f and row[k] != 0):
					return {"ok": false, "error": "diplomacy history"}
			if not _is_int(block.support[f]) or not (block.supplied[f] is bool):
				return {"ok": false, "error": "diplomacy relief type"}
			var a := int(block.support[f])
			if a == -1:
				if block.supplied[f] and int(ally_arr[f]) < 0:
					return {"ok": false, "error": "diplomacy unbound aid"}
				continue
			if a < 0 or a >= count or int(ally_arr[f]) >= 0 or involved.has(f) or not block.has("objective"):
				return {"ok": false, "error": "diplomacy support conflict"}
			var b := int(ally_arr[a])
			if b < 0 or int(block.objective[a]) < 0 or int(block.objective[a]) == f or joined.has(a):
				return {"ok": false, "error": "diplomacy support host"}
			joined[a] = true
			joined[b] = true
	if not Terms.valid(block, count):
		return {"ok": false, "error": "invalid treaty amendment"}
	return {"ok": true, "error": ""}


# Only maps supporting joint campaigns can carry amendments.
func compatible_terms(map_id: String) -> bool:
	if map_id in [MapRules.HEXAGON_6, MapRules.THRONE, MapRules.ROYAL_COURT, MapRules.OCTAGON_8, MapRules.BRIDGEHEADS]:
		return true
	if faction_count == 7 and objective.any(func(t): return t != -1):
		return false
	for row in terms:
		if row != Terms.fresh():
			return false
	return true


# Cross-check the authority tick, live participants and final two on restore.
func validate_against_match(tick: int, alive_flags: Array) -> Dictionary:
	if tick < 0 or tick > MAX_TICK:
		return {"ok": false, "error": "diplomacy match tick"}
	if not Joint.valid(joint, faction_count, tick):
		return {"ok": false, "error": "joint timing"}
	for f in faction_count:
		if terms[f].renewed > tick:
			return {"ok": false, "error": "future renewal"}
		var start := alliance_started_tick[host(f)]
		if (joint[f].hit >= 0 and joint[f].hit < start) or (joint[f].risk >= 0 \
				and (support[f] >= 0 or joint[f].risk < start + GameConfig.DIPLOMACY_AI_BETRAY_MIN_TICKS)):
			return {"ok": false, "error": "joint history before treaty"}
		if goal(f) < 0 and joint[f] != Joint.fresh():
			return {"ok": false, "error": "joint member"}
	if not sector.is_empty() and sector.start > tick:
		return {"ok": false, "error": "sector starts in future"}
	if alive_flags.size() != faction_count:
		return {"ok": false, "error": "diplomacy alive shape"}
	var alive_count: int = 0
	var alive: Array[bool] = []
	for i in range(faction_count):
		if not (alive_flags[i] is bool):
			return {"ok": false, "error": "diplomacy alive type"}
		var is_alive: bool = bool(alive_flags[i])
		alive.append(is_alive)
		if is_alive:
			alive_count += 1
		if not is_alive:
			if has_ally(i):
				return {"ok": false, "error": "diplomacy dead faction allied"}
			for entry in pending:
				if int(entry.get("proposer", -1)) == i or int(entry.get("target", -1)) == i:
					return {"ok": false, "error": "diplomacy dead faction pending"}
		if objective[i] >= 0 and (not alive_flags[objective[i]] or remaining(i, tick) == 0):
			return {"ok": false, "error": "diplomacy inactive objective"}
		if has_ally(i) and int(alliance_started_tick[i]) > tick:
			return {"ok": false, "error": "diplomacy alliance starts in future"}
		var protect: int = int(protection_end_tick[i])
		if protect != 0:
			if protect <= tick:
				return {"ok": false, "error": "diplomacy expired protection retained"}
			if protect > tick + GameConfig.DIPLOMACY_PROTECTION_TICKS:
				return {"ok": false, "error": "diplomacy protection beyond match tick"}
	if not Aftermath.valid(talks, faction_count, tick, alive_flags):
		return {"ok": false, "error": "inactive settlement"}
	if alive_count <= 2:
		for i in range(faction_count):
			if has_ally(i):
				return {"ok": false, "error": "diplomacy final two allied"}
		if not pending.is_empty():
			return {"ok": false, "error": "diplomacy final two pending"}
	for entry in pending:
		var expiry: int = int(entry.get("expiry_tick", 0))
		var foe := int(entry.get("objective", -1))
		if foe >= 0 and not alive[foe]:
			return {"ok": false, "error": "diplomacy dead pending objective"}
		if expiry <= tick or expiry > tick + GameConfig.DIPLOMACY_PROPOSAL_EXPIRY_TICKS:
			return {"ok": false, "error": "diplomacy pending expiry out of range"}
	var max_block: int = maxi(GameConfig.DIPLOMACY_BETRAYAL_BLOCK_TICKS, GameConfig.DIPLOMACY_FORCED_DISSOLVE_BLOCK_TICKS)
	for i in range(faction_count):
		for j in range(faction_count):
			var block_until: int = int(proposal_block_until[i][j])
			if block_until > tick + max_block:
				return {"ok": false, "error": "diplomacy proposal block out of range"}
		var cooldown: int = int(ai_proposal_cooldown_until[i])
		if cooldown > tick + GameConfig.DIPLOMACY_AI_PROPOSAL_FAIL_COOLDOWN_TICKS:
			return {"ok": false, "error": "diplomacy ai cooldown out of range"}
	return {"ok": true, "error": ""}


# Pure state assignment after strict validation. No land transfer is replayed.
func import_state(data, expected_count: int = -1) -> bool:
	if not bool(validate_state(data, expected_count).get("ok", false)):
		return false
	faction_count = int(data.get("faction_count", DEFAULT_FACTION_COUNT))
	objective.clear()
	holding.clear()
	orders.clear()
	sector = data.get("sector", {}).duplicate()
	clear_preparation()
	talks = data.get("talks", []).duplicate(true)
	terms.clear()
	joint = data.get("joint", []).duplicate(true)
	if joint.is_empty():
		for i in faction_count:
			joint.append(Joint.fresh())
	support.clear()
	goodwill.clear()
	supplied.clear()
	ally.clear()
	initiator.clear()
	alliance_started_tick.clear()
	protection_end_tick.clear()
	betrayal_count.clear()
	proposal_block_until.clear()
	ai_proposal_cooldown_until.clear()
	pending.clear()
	for i in range(faction_count):
		terms.append(data.terms[i].duplicate() if data.has("terms") else Terms.fresh())
		support.append(int(data.support[i]) if data.has("support") else -1)
		supplied.append(bool(data.supplied[i]) if data.has("supplied") else false)
		var history := []
		for k in faction_count:
			history.append(int(data.goodwill[i][k]) if data.has("goodwill") else 0)
		goodwill.append(history)
		objective.append(int(data.objective[i]) if data.has("objective") else -1)
		ally.append(int(data["ally"][i]))
		initiator.append(int(data["initiator"][i]))
		alliance_started_tick.append(int(data["alliance_started_tick"][i]))
		protection_end_tick.append(int(data["protection_end_tick"][i]))
		betrayal_count.append(int(data["betrayal_count"][i]))
		var row: Array[int] = []
		for j in range(faction_count):
			row.append(int(data["proposal_block_until"][i][j]))
		proposal_block_until.append(row)
		var cooldown_src = data.get("ai_proposal_cooldown_until", null)
		ai_proposal_cooldown_until.append(int(cooldown_src[i]) if cooldown_src is Array else 0)
	for entry in data.get("pending", []):
		var cells: Array = []
		for raw_cell in entry.get("cells", []):
			cells.append(Vector2i(int(raw_cell[0]), int(raw_cell[1])))
		pending.append({
			"proposer": int(entry.get("proposer", -1)),
			"target": int(entry.get("target", -1)),
			"expiry_tick": int(entry.get("expiry_tick", 0)),
			"cells": cells,
			"objective": int(entry.get("objective", -1)),
		})
	return true
