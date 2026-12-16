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
var _current_tick: int = 0


func setup(main) -> void:
	_main = main


func _faction_count() -> int:
	if _main != null and is_instance_valid(_main) and _main.runtime != null:
		return clampi(int(_main.runtime.faction_count), 2, 8)
	return 4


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
	if _enabled or _triggered:
		return false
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


func is_announced() -> bool:
	return _announced


func is_triggered() -> bool:
	return _triggered


func triggered_tick() -> int:
	return _triggered_tick


func preview_tick() -> int:
	return _preview_tick


func apply_tick() -> int:
	return _apply_tick


func faction_status(faction: int) -> String:
	var record: Dictionary = _factions.get(str(faction), {})
	return str(record.get("status", ""))


func faction_delivered_tick(faction: int) -> int:
	var record: Dictionary = _factions.get(str(faction), {})
	return int(record.get("delivered_tick", -1))


func faction_actual_amount(faction: int) -> int:
	var record: Dictionary = _factions.get(str(faction), {})
	return int(record.get("actual_amount", 0))


func is_active() -> bool:
	return _enabled or _triggered or _announced


func tick(match_tick: int) -> void:
	_current_tick = match_tick
	_bind_receipt_sinks()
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


func _bind_receipt_sinks() -> void:
	if _main == null:
		return
	for faction in range(_faction_count()):
		var chamber = _main.runtime.chambers.get(faction)
		if chamber != null and is_instance_valid(chamber):
			chamber.event_receipt_sink = Callable(self, "_on_receipt")


# A receipt is emitted from the child simulation node, which runs after Main
# advanced `match_tick` for the frame. `_current_tick` is the previous decision
# boundary, so read the live Main tick here instead of claiming an older one.
func _receipt_tick() -> int:
	var tick: int = _current_tick
	if _main != null and is_instance_valid(_main):
		var live = _main.get("match_tick")
		if live is int and int(live) > tick:
			tick = int(live)
	return tick


func _on_receipt(faction: int, receipt: Dictionary) -> void:
	if str(receipt.get("source", "")) != EVENT_INDUSTRIALIZATION:
		return
	var record: Dictionary = _factions.get(str(faction), {})
	if record.is_empty():
		return
	var tick: int = _receipt_tick()
	record["status"] = str(receipt.get("status", record.get("status", "")))
	record["delivered_tick"] = tick
	record["actual_amount"] = int(receipt.get("amount", 0))
	var chamber = _main.runtime.chambers.get(faction) if _main != null else null
	if chamber != null and is_instance_valid(chamber):
		record["balls_after"] = int(chamber.balls.size())
		record["pending_after"] = int(chamber.pending_count)
	_factions[str(faction)] = record
	_log.append({"tick": tick, "kind": "receipt", "event": _event_id, "faction": faction, "status": record["status"], "amount": record["actual_amount"]})


func cancel_pending_rewards(tick: int) -> int:
	var cancelled: int = 0
	for faction in range(_faction_count()):
		var record: Dictionary = _factions.get(str(faction), {})
		if record.is_empty() or str(record.get("status", "")) != "queued":
			continue
		var chamber = _main.runtime.chambers.get(faction) if _main != null else null
		if chamber != null and is_instance_valid(chamber) and chamber.has_method("get_queued_round_modifiers"):
			var kept: Array = []
			for modifier in chamber.get_queued_round_modifiers():
				if modifier is Dictionary \
					and str((modifier as Dictionary).get("source", "")) == EVENT_INDUSTRIALIZATION:
					continue
				kept.append(modifier)
			chamber.set_queued_round_modifiers(kept)
		record["status"] = "cancelled"
		record["delivered_tick"] = tick
		record["actual_amount"] = 0
		_factions[str(faction)] = record
		_log.append({"tick": tick, "kind": "receipt", "event": _event_id, "faction": faction, "status": "cancelled", "amount": 0})
		cancelled += 1
	return cancelled


func _trigger(match_tick: int) -> void:
	_bind_receipt_sinks()
	var roster = _main.runtime.turret_roster if _main != null else null
	for faction in range(_faction_count()):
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
		_factions[str(faction)] = record
		var result: Dictionary = chamber.grant_event_ball("industrialization")
		record["status"] = str(result.get("status", "blocked"))
		record["balls_after"] = int(chamber.balls.size())
		record["pending_after"] = int(chamber.pending_count)
		if record["status"] == "added" or record["status"] == "pending":
			record["delivered_tick"] = match_tick
		_factions[str(faction)] = record
	_log.append({"tick": match_tick, "kind": "apply", "event": _event_id, "factions": _factions.duplicate(true)})
	_consume_receipts(match_tick)
	if _main != null:
		_main._show_center_banner("全民工业化", "所有存活阵营获得 1 个控制球", Color(0.46, 0.78, 0.96), true)


func _consume_receipts(match_tick: int) -> void:
	if _main == null:
		return
	var changed: bool = false
	for faction in range(_faction_count()):
		var chamber = _main.runtime.chambers.get(faction)
		if chamber == null or not is_instance_valid(chamber) or not chamber.has_method("consume_event_receipts"):
			continue
		for receipt in chamber.consume_event_receipts():
			if not receipt is Dictionary or str((receipt as Dictionary).get("source", "")) != "industrialization":
				continue
			var record: Dictionary = _factions.get(str(faction), {})
			if record.is_empty():
				continue
			record["status"] = str(receipt.get("status", record.get("status", "")))
			record["delivered_tick"] = match_tick
			record["actual_amount"] = int(receipt.get("amount", 0))
			record["balls_after"] = int(chamber.balls.size())
			record["pending_after"] = int(chamber.pending_count)
			_factions[str(faction)] = record
			changed = true
	if changed:
		_log.append({"tick": match_tick, "kind": "receipt", "event": _event_id, "factions": _factions.duplicate(true)})


func _poll_delivery(match_tick: int) -> void:
	_consume_receipts(match_tick)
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
			# The queue is gone but no industrialization receipt arrived: the
			# reward was dropped/cancelled, never silently claim delivery.
			record["status"] = "cancelled"
			record["delivered_tick"] = match_tick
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


# One authority for the live event block. `match_tick` is the authoritative save
# tick; -1 skips only the cross-time checks (controlled fixtures).
static func validate_state(data, match_tick: int = -1, expected_count: int = 4) -> Dictionary:
	if expected_count < 2 or expected_count > 8:
		return {"ok": false, "error": "global event faction count"}
	if not data is Dictionary:
		return {"ok": false, "error": "global event shape"}
	var version = data.get("version", null)
	if not version is int or int(version) != 1:
		return {"ok": false, "error": "global event version"}
	var enabled = data.get("enabled", false)
	if not enabled is bool:
		return {"ok": false, "error": "global event enabled flag"}
	var preview = data.get("preview_tick", -1)
	var apply = data.get("apply_tick", -1)
	if not preview is int or not apply is int or preview < 0 or apply <= preview:
		return {"ok": false, "error": "global event ticks"}
	if str(data.get("event_id", "")) != EVENT_INDUSTRIALIZATION:
		return {"ok": false, "error": "global event id"}
	var announced = data.get("announced", false)
	var triggered = data.get("triggered", false)
	var triggered_tick = data.get("triggered_tick", -1)
	if not announced is bool or not triggered is bool or not triggered_tick is int:
		return {"ok": false, "error": "global event flags"}
	if not bool(enabled) and (bool(announced) or bool(triggered)):
		return {"ok": false, "error": "disabled event has state"}
	if bool(triggered) and not bool(announced):
		return {"ok": false, "error": "triggered before preview"}
	if bool(triggered):
		if int(triggered_tick) < int(preview) or int(triggered_tick) < int(apply):
			return {"ok": false, "error": "global event trigger range"}
	else:
		if int(triggered_tick) != -1:
			return {"ok": false, "error": "untriggered event has a trigger tick"}
	var factions = data.get("factions", {})
	if not factions is Dictionary:
		return {"ok": false, "error": "global event factions"}
	if bool(triggered) and (factions as Dictionary).size() != expected_count:
		return {"ok": false, "error": "triggered event needs one record per faction"}
	for key in (factions as Dictionary).keys():
		if not key is String or not str(key).is_valid_int() or int(str(key)) < 0 or int(str(key)) >= expected_count:
			return {"ok": false, "error": "global event faction key"}
		if not (factions as Dictionary)[key] is Dictionary:
			return {"ok": false, "error": "global event faction record"}
	var log = data.get("log", [])
	if not log is Array:
		return {"ok": false, "error": "global event log"}
	if match_tick >= 0:
		if bool(triggered) and int(triggered_tick) > match_tick:
			return {"ok": false, "error": "global event trigger after the save"}
		if bool(triggered) and match_tick < int(apply):
			return {"ok": false, "error": "global event triggered before apply"}
		if not bool(triggered) and match_tick > int(apply):
			return {"ok": false, "error": "global event missed trigger"}
		if match_tick > int(preview) and not bool(announced):
			return {"ok": false, "error": "global event missed preview"}
		if match_tick < int(preview) and bool(announced):
			return {"ok": false, "error": "global event preview before its tick"}
		for key in (factions as Dictionary).keys():
			var record: Dictionary = (factions as Dictionary)[key]
			var status: String = str(record.get("status", ""))
			if not ["not_alive", "queued", "added", "pending", "blocked", "cancelled", "delivered"].has(status):
				return {"ok": false, "error": "global event faction status"}
			var delivered_tick: int = int(record.get("delivered_tick", -1))
			var amount: int = int(record.get("actual_amount", 0))
			if amount < 0:
				return {"ok": false, "error": "global event amount"}
			if delivered_tick < -1:
				return {"ok": false, "error": "global event delivery tick"}
			if delivered_tick >= 0:
				if not bool(triggered):
					return {"ok": false, "error": "global event reward before trigger"}
				if delivered_tick < int(apply) or delivered_tick > match_tick:
					return {"ok": false, "error": "global event reward outside the match"}
			if status in ["added", "pending", "cancelled"]:
				if not bool(triggered):
					return {"ok": false, "error": "global event reward before trigger"}
				if delivered_tick < int(apply) or delivered_tick > match_tick:
					return {"ok": false, "error": "global event reward outside the window"}
			if status == "queued" and not bool(triggered):
				return {"ok": false, "error": "global event queued before trigger"}
	return {"ok": true}


func import_state(data, match_tick: int = -1, expected_count: int = 4) -> bool:
	var check: Dictionary = validate_state(data, match_tick, expected_count)
	if not bool(check.get("ok", false)):
		return false
	_enabled = bool(data.get("enabled", false))
	_event_id = str(data.get("event_id", EVENT_INDUSTRIALIZATION))
	_preview_tick = int(data.get("preview_tick"))
	_apply_tick = int(data.get("apply_tick"))
	_announced = bool(data.get("announced"))
	_triggered = bool(data.get("triggered"))
	_triggered_tick = int(data.get("triggered_tick"))
	_factions = (data.get("factions", {}) as Dictionary).duplicate(true)
	var log = data.get("log", [])
	if not log is Array:
		return false
	_log = (log as Array).duplicate(true)
	return true
