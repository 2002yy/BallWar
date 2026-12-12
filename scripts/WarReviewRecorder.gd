extends RefCounted
class_name WarReviewRecorder

# G5-D1 read-only war review ledger. It listens to successful transactions and
# appends a compact timeline; it never owns simulation state and never draws
# random numbers. A match without the recorder is byte-identical to one with it.

const VERSION: int = 1
const MAX_RECORDS: int = 240
const SUMMARY_INTERVAL_TICKS: int = 1800
const KEY_KINDS: Array[String] = [
	"buy_ball", "buy_blast", "build", "facility_claim", "turret_destroyed",
	"event_preview", "event_apply", "elimination", "end",
]

var records: Array[Dictionary] = []
var _next_order: int = 0
var _summary_count: int = 0
var _compacted: int = 0


func clear() -> void:
	records.clear()
	_next_order = 0
	_summary_count = 0
	_compacted = 0


func record(tick: int, kind: String, faction: int, detail: String = "", entity_id: int = 0, payload: Dictionary = {}) -> Dictionary:
	var entry: Dictionary = {
		"order": _next_order,
		"tick": int(tick),
		"second": int(tick / 60),
		"kind": kind,
		"faction": int(faction),
		"entity_id": int(entity_id),
		"detail": detail,
		"payload": payload.duplicate(true),
	}
	_next_order += 1
	records.append(entry)
	_compact()
	return entry


func append_summary(tick: int, territory: Dictionary, health_total: int, live_turrets: int, leader: int, active_bullets: int) -> void:
	_summary_count += 1
	record(tick, "summary", -1, "", 0, {
		"territory": _counts(territory),
		"health_total": int(health_total),
		"live_turrets": int(live_turrets),
		"leader": int(leader),
		"active_bullets": int(active_bullets),
	})


func is_key(kind: String) -> bool:
	return KEY_KINDS.has(kind)


func summary_count() -> int:
	return _summary_count


func compacted_count() -> int:
	return _compacted


func _counts(values: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for faction in range(4):
		out[str(faction)] = int(values.get(faction, 0))
	return out


# Remove the oldest ordinary record first. Key transactions are never dropped;
# when the ledger is all key records it is allowed to grow rather than lose one.
func _compact() -> void:
	while records.size() > MAX_RECORDS:
		var remove_index: int = -1
		for index in range(records.size()):
			if not is_key(str(records[index].get("kind", ""))):
				remove_index = index
				break
		if remove_index < 0:
			break
		records.remove_at(remove_index)
		_compacted += 1


func export_state() -> Dictionary:
	return {
		"version": VERSION,
		"records": records.duplicate(true),
		"next_order": _next_order,
		"summary_count": _summary_count,
		"compacted": _compacted,
	}


static func validate_state(data) -> Dictionary:
	if not data is Dictionary:
		return {"ok": false, "error": "war review shape"}
	if typeof(data.get("version")) != TYPE_INT or int(data.get("version")) != VERSION:
		return {"ok": false, "error": "war review version"}
	var raw_records = data.get("records")
	if not raw_records is Array:
		return {"ok": false, "error": "war review records"}
	var last_order: int = -1
	for entry in raw_records:
		if not entry is Dictionary:
			return {"ok": false, "error": "war review entry"}
		for key in ["order", "tick", "second", "faction", "entity_id"]:
			if typeof(entry.get(key)) != TYPE_INT:
				return {"ok": false, "error": "war review entry type"}
		if not entry.get("kind") is String or not entry.get("detail") is String:
			return {"ok": false, "error": "war review entry text"}
		if not entry.get("payload") is Dictionary:
			return {"ok": false, "error": "war review entry payload"}
		var order: int = int(entry.get("order"))
		if order <= last_order:
			return {"ok": false, "error": "war review entry order"}
		last_order = order
	for key in ["next_order", "summary_count", "compacted"]:
		if typeof(data.get(key)) != TYPE_INT or int(data.get(key)) < 0:
			return {"ok": false, "error": "war review counter"}
	if int(data.get("next_order")) <= last_order:
		return {"ok": false, "error": "war review next order"}
	return {"ok": true}


func import_state(data, match_tick: int = -1) -> bool:
	var check: Dictionary = validate_state(data)
	if not bool(check.get("ok", false)):
		return false
	records.clear()
	for entry in data.get("records"):
		records.append((entry as Dictionary).duplicate(true))
	_next_order = int(data.get("next_order"))
	_summary_count = int(data.get("summary_count"))
	_compacted = int(data.get("compacted"))
	return true


func text_timeline() -> Array[String]:
	var out: Array[String] = []
	for entry in records:
		var second: int = int(entry.get("second", 0))
		var stamp: String = "%02d:%02d" % [second / 60, second % 60]
		var faction: int = int(entry.get("faction", -1))
		var kind: String = str(entry.get("kind", ""))
		var detail: String = str(entry.get("detail", ""))
		var faction_text: String = "system" if faction < 0 else "f%d" % faction
		var line: String = "%s %s %s" % [stamp, faction_text, kind]
		if not detail.is_empty():
			line += " " + detail
		out.append(line)
	return out
