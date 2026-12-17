extends RefCounted
class_name FactionAIState

# G5-A2: who controls each faction and what the AI planned last.
#
# This is simulation state: goal, hold timer, decision tick and failure backoff
# all change future actions, so they are persisted and strictly validated. It
# never stores balances, entity ids or territory - those stay with the economy,
# roster and battlefield.

const VERSION: int = 1
const FACTION_COUNT: int = 4
const DEFAULT_FACTION_COUNT: int = FACTION_COUNT
const MAX_FACTION_COUNT: int = 8
# Profile 1 is the frozen G5-A3 baseline. Profile 2 is the frozen M1-6A
# baseline: stronger defensive building and a post-blast recovery period.
# Profile 3 (M1-6B) keeps that recovery contract and adds the bottleneck-aware
# upgrade/build planner and battlefield-value flood decision. New matches use
# profile 3; old saves keep the profile they stored.
const PROFILE_LEGACY: int = 1
const PROFILE_M16A: int = 2
const PROFILE_VERSION: int = 3
const PROFILE_MAX: int = 3
const BLAST_RECOVERY_TICKS: int = 1800

enum Controller { SCRIPT = 0, HUMAN = 1, AI = 2 }
enum Personality { ASSAULT = 0, ECONOMY = 1, BLAST = 2, DEFENSE = 3 }
enum Goal { PRODUCE = 0, INVEST_BALL = 1, USE_BLAST = 2, BUILD_AUXILIARY = 3, UPGRADE_TURRET = 4 }
enum Action {
	NONE = 0,
	SWITCH_PRODUCTION = 1,
	SWITCH_RESERVE = 2,
	SWITCH_CONSTRUCTION = 3,
	BUY_BALL = 4,
	BUY_BLAST = 5,
	BUILD_AUXILIARY = 6,
	UPGRADE_TURRET = 7,
}

var faction_count: int = FACTION_COUNT
var controller_kind: Array = [0, 0, 0, 0]
var personality: Array = [0, 0, 0, 0]
var goal: Array = [0, 0, 0, 0]
var goal_started_tick: Array = [0, 0, 0, 0]
var last_decision_tick: Array = [-1, -1, -1, -1]
var last_failed_action: Array = [0, 0, 0, 0]
var retry_after_tick: Array = [0, 0, 0, 0]
var blast_recovery_until_tick: Array = [0, 0, 0, 0]
var profile_version: int = PROFILE_VERSION


static func _filled(count: int, value) -> Array:
	var out: Array = []
	for _i in range(count):
		out.append(value)
	return out


func _valid_faction(faction: int) -> bool:
	return faction >= 0 and faction < faction_count


static func _is_int(value) -> bool:
	return value is int


static func validate_state(data, max_tick: int = -1, expected_count: int = FACTION_COUNT) -> Dictionary:
	if not data is Dictionary:
		return {"ok": false, "error": "ai_state is not a dictionary"}
	if expected_count < 2 or expected_count > MAX_FACTION_COUNT:
		return {"ok": false, "error": "ai_state faction count"}
	if data.has("faction_count"):
		if not _is_int(data.get("faction_count")) or int(data.get("faction_count")) != expected_count:
			return {"ok": false, "error": "ai_state faction count mismatch"}
	var version = data.get("version", null)
	if not _is_int(version) or int(version) != VERSION:
		return {"ok": false, "error": "ai_state version"}
	var profile = data.get("profile_version", null)
	if not _is_int(profile) or int(profile) < PROFILE_LEGACY or int(profile) > PROFILE_MAX:
		return {"ok": false, "error": "ai_state profile version"}
	var controllers = data.get("controller_kind", null)
	var personalities = data.get("personality", null)
	var goals = data.get("goal", null)
	var started = data.get("goal_started_tick", null)
	var decisions = data.get("last_decision_tick", null)
	var failed = data.get("last_failed_action", null)
	var retry = data.get("retry_after_tick", null)
	var has_recovery: bool = data.has("blast_recovery_until_tick")
	var recovery = data.get("blast_recovery_until_tick", null)
	if int(profile) >= 2 and not has_recovery:
		# Profile 2+ owns a persisted strategic recovery. Refuse to invent it.
		return {"ok": false, "error": "ai_state profile 2+ recovery missing"}
	if has_recovery and (not recovery is Array or (recovery as Array).size() != expected_count):
		# Explicit null is not "missing": Profile 1 must reject it rather than
		# silently converting it to zeros during import.
		return {"ok": false, "error": "ai_state blast recovery shape"}
	var arrays: Array = [
		["controller_kind", controllers], ["personality", personalities],
		["goal", goals], ["goal_started_tick", started],
		["last_decision_tick", decisions], ["last_failed_action", failed],
		["retry_after_tick", retry],
	]
	if has_recovery:
		arrays.append(["blast_recovery_until_tick", recovery])
	for pair in arrays:
		if not pair[1] is Array or (pair[1] as Array).size() != expected_count:
			return {"ok": false, "error": "ai_state %s shape" % str(pair[0])}
	for faction in range(expected_count):
		var controller = controllers[faction]
		if not _is_int(controller) or int(controller) < int(Controller.SCRIPT) or int(controller) > int(Controller.AI):
			return {"ok": false, "error": "ai_state controller"}
		var persona = personalities[faction]
		if not _is_int(persona) or int(persona) < 0 or int(persona) > int(Personality.DEFENSE):
			return {"ok": false, "error": "ai_state personality"}
		var goal_value = goals[faction]
		if not _is_int(goal_value) or int(goal_value) < 0 or int(goal_value) > int(Goal.UPGRADE_TURRET):
			return {"ok": false, "error": "ai_state goal"}
		var started_tick = started[faction]
		if not _is_int(started_tick) or int(started_tick) < 0:
			return {"ok": false, "error": "ai_state goal start tick"}
		var decision_tick = decisions[faction]
		if not _is_int(decision_tick) or int(decision_tick) < -1:
			return {"ok": false, "error": "ai_state decision tick"}
		if int(decision_tick) >= 0 and int(decision_tick) % 60 != 0:
			return {"ok": false, "error": "ai_state decision phase"}
		var failed_action = failed[faction]
		if not _is_int(failed_action) or int(failed_action) < 0 or int(failed_action) > int(Action.UPGRADE_TURRET):
			return {"ok": false, "error": "ai_state failed action"}
		var retry_tick = retry[faction]
		if not _is_int(retry_tick) or int(retry_tick) < 0:
			return {"ok": false, "error": "ai_state retry tick"}
		if recovery != null:
			var recovery_tick = recovery[faction]
			if not _is_int(recovery_tick) or int(recovery_tick) < 0:
				return {"ok": false, "error": "ai_state blast recovery tick"}
			if int(profile) < 2 and int(recovery_tick) != 0:
				return {"ok": false, "error": "ai_state profile 1 has blast recovery"}
			if max_tick >= 0 and int(recovery_tick) > max_tick + BLAST_RECOVERY_TICKS:
				return {"ok": false, "error": "ai_state blast recovery beyond the bound"}
		# A controller switch sets a new goal_started_tick without a decision, so
		# started_tick > last_decision_tick is legitimate. Only the match tick is
		# a hard ceiling.
		if max_tick >= 0 and (int(decision_tick) > max_tick or int(started_tick) > max_tick):
			return {"ok": false, "error": "ai_state tick is ahead of the match"}
	return {"ok": true, "error": ""}


static func new_state() -> FactionAIState:
	return FactionAIState.new()


func begin_match(profile: int = PROFILE_VERSION, count: int = FACTION_COUNT) -> void:
	faction_count = clampi(count, 2, MAX_FACTION_COUNT)
	controller_kind = _filled(faction_count, 0)
	personality = _filled(faction_count, 0)
	goal = _filled(faction_count, 0)
	goal_started_tick = _filled(faction_count, 0)
	last_decision_tick = _filled(faction_count, -1)
	last_failed_action = _filled(faction_count, 0)
	retry_after_tick = _filled(faction_count, 0)
	blast_recovery_until_tick = _filled(faction_count, 0)
	profile_version = clampi(profile, PROFILE_LEGACY, PROFILE_MAX)


func is_ai(faction: int) -> bool:
	return _valid_faction(faction) and int(controller_kind[faction]) == int(Controller.AI)


func is_script(faction: int) -> bool:
	return _valid_faction(faction) and int(controller_kind[faction]) == int(Controller.SCRIPT)


# Controller changes cancel the old owner's plan. Balances, entities and bullets
# are untouched: this method only stops future plans from that owner.
func set_controller(faction: int, kind: int, current_tick: int) -> bool:
	if not _valid_faction(faction):
		return false
	if kind < int(Controller.SCRIPT) or kind > int(Controller.AI):
		return false
	if int(controller_kind[faction]) == kind:
		return true
	controller_kind[faction] = kind
	goal[faction] = int(Goal.PRODUCE)
	goal_started_tick[faction] = maxi(0, current_tick)
	last_failed_action[faction] = int(Action.NONE)
	retry_after_tick[faction] = 0
	return true


func set_personality(faction: int, persona: int) -> bool:
	if not _valid_faction(faction):
		return false
	if persona < int(Personality.ASSAULT) or persona > int(Personality.DEFENSE):
		return false
	personality[faction] = persona
	return true


func note_decision(faction: int, decision_tick: int) -> void:
	if not _valid_faction(faction):
		return
	last_decision_tick[faction] = decision_tick


func note_failure(faction: int, action: int, retry_tick: int, current_tick: int = 0) -> void:
	if not _valid_faction(faction):
		return
	# Single active backoff slot. The deterministic rule is:
	#   - a free or expired slot accepts the new failure;
	#   - the same action may extend its retry;
	#   - a different action may NOT take an unexpired slot, because that would
	#     silently release the first action's backoff early.
	# This is deliberately one slot, not a per-action cooldown table. The AI only
	# ever claims one active backoff at a time, and the plan/executor both read it.
	var bounded: int = maxi(0, retry_tick)
	var active: bool = int(last_failed_action[faction]) != int(Action.NONE) \
		and int(retry_after_tick[faction]) > current_tick
	if active and int(last_failed_action[faction]) != action:
		return
	var same: bool = int(last_failed_action[faction]) == action
	last_failed_action[faction] = action
	retry_after_tick[faction] = maxi(int(retry_after_tick[faction]) if same else 0, bounded)


func note_blast_recovery(faction: int, until_tick: int) -> void:
	if not _valid_faction(faction):
		return
	if int(profile_version) < 2:
		# Profile 1 has no strategic recovery. Keep its persisted field at zero so
		# a profile-1 save can never carry a profile-2 value.
		blast_recovery_until_tick[faction] = 0
		return
	blast_recovery_until_tick[faction] = maxi(0, until_tick)


func blast_recovery_active(faction: int, current_tick: int) -> bool:
	if not _valid_faction(faction):
		return false
	return int(profile_version) >= 2 and int(blast_recovery_until_tick[faction]) > current_tick


func clear_failure(faction: int) -> void:
	if not _valid_faction(faction):
		return
	last_failed_action[faction] = int(Action.NONE)
	retry_after_tick[faction] = 0


func failure_blocks(faction: int, action: int, current_tick: int) -> bool:
	if not _valid_faction(faction):
		return true
	return int(last_failed_action[faction]) == action and int(retry_after_tick[faction]) > current_tick


func export_state() -> Dictionary:
	var out: Dictionary = {
		"version": VERSION,
		"profile_version": profile_version,
		"controller_kind": controller_kind.duplicate(),
		"personality": personality.duplicate(),
		"goal": goal.duplicate(),
		"goal_started_tick": goal_started_tick.duplicate(),
		"last_decision_tick": last_decision_tick.duplicate(),
		"last_failed_action": last_failed_action.duplicate(),
		"retry_after_tick": retry_after_tick.duplicate(),
		"blast_recovery_until_tick": blast_recovery_until_tick.duplicate(),
	}
	if faction_count != FACTION_COUNT:
		# Classic 4-faction save shape stays byte-identical; multiplayer maps
		# declare their slot count explicitly in addition to array lengths.
		out["faction_count"] = faction_count
	return out


func import_state(data, max_tick: int = -1, expected_count: int = FACTION_COUNT) -> bool:
	var check: Dictionary = validate_state(data, max_tick, expected_count)
	if not bool(check.get("ok", false)):
		return false
	faction_count = expected_count
	profile_version = int(data.get("profile_version", PROFILE_VERSION))
	controller_kind = _filled(faction_count, 0)
	personality = _filled(faction_count, 0)
	goal = _filled(faction_count, 0)
	goal_started_tick = _filled(faction_count, 0)
	last_decision_tick = _filled(faction_count, -1)
	last_failed_action = _filled(faction_count, 0)
	retry_after_tick = _filled(faction_count, 0)
	blast_recovery_until_tick = _filled(faction_count, 0)
	var recovery_default = _filled(faction_count, 0)
	for faction in range(faction_count):
		controller_kind[faction] = int(data["controller_kind"][faction])
		personality[faction] = int(data["personality"][faction])
		goal[faction] = int(data["goal"][faction])
		goal_started_tick[faction] = int(data["goal_started_tick"][faction])
		last_decision_tick[faction] = int(data["last_decision_tick"][faction])
		last_failed_action[faction] = int(data["last_failed_action"][faction])
		retry_after_tick[faction] = int(data["retry_after_tick"][faction])
		blast_recovery_until_tick[faction] = int((data.get("blast_recovery_until_tick", recovery_default) as Array)[faction])
	return true
