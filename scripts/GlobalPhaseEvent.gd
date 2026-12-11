extends Node
class_name GlobalPhaseEvent

# G5-E1: one fixed global phase event. It is opt-in (experiment / future formal
# switch) and must never change the classic simulation when disabled.
#
# The event trigger and each faction's actual reward are deliberately separate:
# a locked chamber queues the ball until its normal unlock. A trigger flag alone
# is not enough to describe what was actually delivered.

const EVENT_INDUSTRIALIZATION: String = "industrialization"
const PREVIEW_TICKS: int = 15600
const APPLY_TICKS: int = 16200

var _main = null
var _enabled: bool = false
var _event_id: String = EVENT_INDUSTRIALIZATION
var _preview_tick: int = PREVIEW_TICKS
var _apply_tick: int = APPLY_TICKS
var _announced: bool = false
var _triggered: bool = false
var _triggered_tick: int = -1
var _factions: Dictionary = {}
var _log: Array = []


func setup(main) -> void:
	_main = main


func reset() -> void:
	_enabled = false
	_event_id = EVENT_INDUSTRIALIZATION
	_preview_tick = PREVIEW_TICKS
	_apply_tick = APPLY_TICKS
	_announced = false
	_triggered = false
	_triggered_tick = -1
	_factions.clear()
	_log.clear()


func enable_industrialization(preview_tick: int = PREVIEW_TICKS, apply_tick: int = APPLY_TICKS) -> bool:
	if preview_tick < 0 or apply_tick <= preview_tick:
		return false
	reset()
	_enabled = true
	_event_id = EVENT_INDUSTRIALIZATION
	_preview_tick = preview_tick
	_apply_tick = apply_tick
	return true


func is_enabled() -> bool:
	return _enabled


func tick(match_tick: int) -> void:
	if not _enabled:
		return
	if not _announced and match_tick >= _preview_tick:
		_announced = true
		var sub: String = "%d 秒后所有存活阵营获得 1 个控制球" % maxi(1, int((_apply_tick - match_tick) / 60.0))
		if _main != null:
			_main._show_center_banner("全民工业化", sub, Color(0.46, 0.78, 0.96), true)
		_log.append({"tick": match_tick, "kind": "preview", "event": _event_id})
	if not _triggered and match_tick >= _apply_tick:
		_triggered = true
		_triggered_tick = match_tick
		_trigger(match_tick)
	elif _triggered and not _factions.is_empty():
		_poll_delivery(match_tick)


func _trigger(match_tick: int) -> void:
	var roster = _main.runtime.turret_roster if _main != null else null
	for faction in range(4):
		var record: Dictionary = {
			"status": "not_alive",
			"ball_before": 0,
			"pending_before": 0,
			"apply_tick": match_tick,
			"delivered_tick": -1,
			"balls_after": 0,
			"pending_after": 0,
		}
		var chamber = _main.runtime.chambers.get(faction) if _main != null else null
		if chamber == null or not is_instance_valid(chamber):
			_factions[str(faction)] = record
			continue
		record["ball_before"] = int(chamber.balls.size())
		record["pending_before"] = int(chamber.pending_count)
		var alive: bool = roster != null and not roster.live_ids(faction).is_empty()
		if not alive:
			_factions[str(faction)] = record
			continue
		var result: Dictionary = chamber.grant_event_ball()
		record["status"] = str(result.get("status", "blocked"))
		record["balls_after"] = int(chamber.balls.size())
		record["pending_after"] = int(chamber.pending_count)
		if record["status"] == "added" or record["status"] == "pending":
			record["delivered_tick"] = match_tick
		_factions[str(faction)] = record
	_log.append({"tick": match_tick, "kind": "apply", "event": _event_id, "factions": _factions.duplicate(true)})
	if _main != null:
		_main._show_center_banner("全民工业化", "所有存活阵营获得 1 个控制球", Color(0.46, 0.78, 0.96), true)


func _poll_delivery(match_tick: int) -> void:
	var changed: bool = false
	for key in _factions.keys():
		var record: Dictionary = _factions[key]
		if str(record.get("status", "")) != "queued":
			continue
		var faction: int = int(key)
		var chamber = _main.runtime.chambers.get(faction) if _main != null else null
		if chamber == null or not is_instance_valid(chamber) or bool(chamber.is_damaged):
			record["status"] = "cancelled"
			record["delivered_tick"] = match_tick
			changed = true
		elif not bool(chamber.is_locked) and int(chamber.get_queued_modifier_count()) == 0:
			record["status"] = "delivered"
			record["delivered_tick"] = match_tick
			record["balls_after"] = int(chamber.balls.size())
			record["pending_after"] = int(chamber.pending_count)
			changed = true
	if changed:
		_log.append({"tick": match_tick, "kind": "delivery", "event": _event_id, "factions": _factions.duplicate(true)})


func get_log() -> Array:
	return _log.duplicate(true)


func export_state() -> Dictionary:
	return {
		"version": 1,
		"enabled": _enabled,
		"event_id": _event_id,
		"preview_tick": _preview_tick,
		"apply_tick": _apply_tick,
		"announced": _announced,
		"triggered": _triggered,
		"triggered_tick": _triggered_tick,
		"factions": _factions.duplicate(true),
		"log": _log.duplicate(true),
	}


func import_state(data) -> bool:
	if not data is Dictionary:
		return false
	var version = data.get("version", null)
	if not version is int or int(version) != 1:
		return false
	var enabled = data.get("enabled", false)
	if not enabled is bool:
		return false
	var preview = data.get("preview_tick", -1)
	var apply = data.get("apply_tick", -1)
	if not preview is int or not apply is int or preview < 0 or apply <= preview:
		return false
	_enabled = bool(enabled)
	_event_id = str(data.get("event_id", EVENT_INDUSTRIALIZATION))
	if _event_id != EVENT_INDUSTRIALIZATION:
		return false
	_preview_tick = int(preview)
	_apply_tick = int(apply)
	_announced = bool(data.get("announced", false))
	_triggered = bool(data.get("triggered", false))
	_triggered_tick = int(data.get("triggered_tick", -1))
	var factions = data.get("factions", {})
	if not factions is Dictionary:
		return false
	_factions = (factions as Dictionary).duplicate(true)
	for key in _factions.keys():
		if not _factions[key] is Dictionary:
			return false
		var record: Dictionary = _factions[key]
		if not ["not_alive", "queued", "added", "pending", "blocked", "cancelled", "delivered"].has(str(record.get("status", ""))):
			return false
	var log = data.get("log", [])
	if not log is Array:
		return false
	_log = (log as Array).duplicate(true)
	return true
