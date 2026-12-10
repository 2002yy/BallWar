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
const PROFILE_VERSION: int = 1

enum Controller { SCRIPT = 0, HUMAN = 1, AI = 2 }
enum Personality { ASSAULT = 0, ECONOMY = 1, BLAST = 2, DEFENSE = 3 }
enum Goal { PRODUCE = 0, INVEST_BALL = 1, USE_BLAST = 2, BUILD_AUXILIARY = 3 }
enum Action {
	NONE = 0,
	SWITCH_PRODUCTION = 1,
	SWITCH_RESERVE = 2,
	SWITCH_CONSTRUCTION = 3,
	BUY_BALL = 4,
	BUY_BLAST = 5,
	BUILD_AUXILIARY = 6,
}

var controller_kind: Array = [0, 0, 0, 0]
var personality: Array = [0, 0, 0, 0]
var goal: Array = [0, 0, 0, 0]
var goal_started_tick: Array = [0, 0, 0, 0]
var last_decision_tick: Array = [-1, -1, -1, -1]
var last_failed_action: Array = [0, 0, 0, 0]
var retry_after_tick: Array = [0, 0, 0, 0]
var profile_version: int = PROFILE_VERSION


static func _is_int(value) -> bool:
	return value is int


static func validate_state(data, max_tick: int = -1) -> Dictionary:
	if not data is Dictionary:
		return {"ok": false, "error": "ai_state is not a dictionary"}
	var version = data.get("version", null)
	if not _is_int(version) or int(version) != VERSION:
		return {"ok": false, "error": "ai_state version"}
	var profile = data.get("profile_version", null)
	if not _is_int(profile) or int(profile) != PROFILE_VERSION:
		return {"ok": false, "error": "ai_state profile version"}
	var controllers = data.get("controller_kind", null)
	var personalities = data.get("personality", null)
	var goals = data.get("goal", null)
	var started = data.get("goal_started_tick", null)
	var decisions = data.get("last_decision_tick", null)
	var failed = data.get("last_failed_action", null)
	var retry = data.get("retry_after_tick", null)
	for pair in [
		["controller_kind", controllers], ["personality", personalities],
		["goal", goals], ["goal_started_tick", started],
		["last_decision_tick", decisions], ["last_failed_action", failed],
		["retry_after_tick", retry],
	]:
		if not pair[1] is Array or (pair[1] as Array).size() != FACTION_COUNT:
			return {"ok": false, "error": "ai_state %s shape" % str(pair[0])}
	for faction in range(FACTION_COUNT):
		var controller = controllers[faction]
		if not _is_int(controller) or int(controller) < int(Controller.SCRIPT) or int(controller) > int(Controller.AI):
			return {"ok": false, "error": "ai_state controller"}
		var persona = personalities[faction]
		if not _is_int(persona) or int(persona) < 0 or int(persona) > int(Personality.DEFENSE):
			return {"ok": false, "error": "ai_state personality"}
		var goal_value = goals[faction]
		if not _is_int(goal_value) or int(goal_value) < 0 or int(goal_value) > int(Goal.BUILD_AUXILIARY):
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
		if not _is_int(failed_action) or int(failed_action) < 0 or int(failed_action) > int(Action.BUILD_AUXILIARY):
			return {"ok": false, "error": "ai_state failed action"}
		var retry_tick = retry[faction]
		if not _is_int(retry_tick) or int(retry_tick) < 0:
			return {"ok": false, "error": "ai_state retry tick"}
		# A controller switch sets a new goal_started_tick without a decision, so
		# started_tick > last_decision_tick is legitimate. Only the match tick is
		# a hard ceiling.
		if max_tick >= 0 and (int(decision_tick) > max_tick or int(started_tick) > max_tick):
			return {"ok": false, "error": "ai_state tick is ahead of the match"}
	return {"ok": true, "error": ""}


static func new_state() -> FactionAIState:
	return FactionAIState.new()


func begin_match() -> void:
	controller_kind = [0, 0, 0, 0]
	personality = [0, 0, 0, 0]
	goal = [0, 0, 0, 0]
	goal_started_tick = [0, 0, 0, 0]
	last_decision_tick = [-1, -1, -1, -1]
	last_failed_action = [0, 0, 0, 0]
	retry_after_tick = [0, 0, 0, 0]
	profile_version = PROFILE_VERSION


func is_ai(faction: int) -> bool:
	return faction >= 0 and faction < FACTION_COUNT and int(controller_kind[faction]) == int(Controller.AI)


func is_script(faction: int) -> bool:
	return faction >= 0 and faction < FACTION_COUNT and int(controller_kind[faction]) == int(Controller.SCRIPT)


# Controller changes cancel the old owner's plan. Balances, entities and bullets
# are untouched: this method only stops future plans from that owner.
func set_controller(faction: int, kind: int, current_tick: int) -> bool:
	if faction < 0 or faction >= FACTION_COUNT:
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
	if faction < 0 or faction >= FACTION_COUNT:
		return false
	if persona < int(Personality.ASSAULT) or persona > int(Personality.DEFENSE):
		return false
	personality[faction] = persona
	return true


func note_decision(faction: int, decision_tick: int) -> void:
	if faction < 0 or faction >= FACTION_COUNT:
		return
	last_decision_tick[faction] = decision_tick


func note_failure(faction: int, action: int, retry_tick: int) -> void:
	if faction < 0 or faction >= FACTION_COUNT:
		return
	# One failure slot: never shorten an active backoff by overwriting it with a
	# later, smaller retry. A failure that extends the wait replaces the slot.
	var bounded: int = maxi(0, retry_tick)
	if int(retry_after_tick[faction]) > bounded:
		return
	last_failed_action[faction] = action
	retry_after_tick[faction] = bounded


func clear_failure(faction: int) -> void:
	if faction < 0 or faction >= FACTION_COUNT:
		return
	last_failed_action[faction] = int(Action.NONE)
	retry_after_tick[faction] = 0


func failure_blocks(faction: int, action: int, current_tick: int) -> bool:
	if faction < 0 or faction >= FACTION_COUNT:
		return true
	return int(last_failed_action[faction]) == action and int(retry_after_tick[faction]) > current_tick


func export_state() -> Dictionary:
	return {
		"version": VERSION,
		"profile_version": profile_version,
		"controller_kind": controller_kind.duplicate(),
		"personality": personality.duplicate(),
		"goal": goal.duplicate(),
		"goal_started_tick": goal_started_tick.duplicate(),
		"last_decision_tick": last_decision_tick.duplicate(),
		"last_failed_action": last_failed_action.duplicate(),
		"retry_after_tick": retry_after_tick.duplicate(),
	}


func import_state(data, max_tick: int = -1) -> bool:
	var check: Dictionary = validate_state(data, max_tick)
	if not bool(check.get("ok", false)):
		return false
	profile_version = int(data.get("profile_version", PROFILE_VERSION))
	for faction in range(FACTION_COUNT):
		controller_kind[faction] = int(data["controller_kind"][faction])
		personality[faction] = int(data["personality"][faction])
		goal[faction] = int(data["goal"][faction])
		goal_started_tick[faction] = int(data["goal_started_tick"][faction])
		last_decision_tick[faction] = int(data["last_decision_tick"][faction])
		last_failed_action[faction] = int(data["last_failed_action"][faction])
		retry_after_tick[faction] = int(data["retry_after_tick"][faction])
	return true
