extends RefCounted
class_name WarReviewRecorder

# G5-D1 read-only war review ledger. It listens to successful transactions and
# appends a compact timeline; it never owns simulation state and never draws
# random numbers. A match without the recorder is byte-identical to one with it.

const VERSION: int = 1
# Soft cap: ordinary summaries may be downsampled, but key transactions are
# never dropped. If the ledger is all key records it may exceed this number.
const SOFT_MAX_RECORDS: int = 240
const MAX_RECORDS: int = SOFT_MAX_RECORDS
const SUMMARY_INTERVAL_TICKS: int = 1800
const KEY_KINDS: Array[String] = [
	"buy_ball", "buy_blast", "build", "facility_claim", "turret_destroyed",
	"event_preview", "event_apply", "event_reward", "elimination", "end", "session_start", "fire_flood", "turret_upgrade", "diplomacy", "local_gravity",
]
const ALL_KINDS: Array[String] = [
	"buy_ball", "buy_blast", "build", "facility_claim", "turret_destroyed",
	"event_preview", "event_apply", "event_reward", "elimination", "end", "summary", "session_start", "fire_flood", "turret_upgrade", "diplomacy", "local_gravity",
]

var records: Array[Dictionary] = []
var _next_order: int = 0
var _summary_count: int = 0
var _compacted: int = 0
var _last_summary_tick: int = -1


func clear() -> void:
	records.clear()
	_next_order = 0
	_summary_count = 0
	_compacted = 0
	_last_summary_tick = -1


func record(tick: int, kind: String, faction: int, detail: String = "", entity_id: int = 0, payload: Dictionary = {}) -> Dictionary:
	if not ALL_KINDS.has(kind):
		return {}
	if _would_duplicate(kind, faction, payload):
		return {}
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
	if kind == "summary":
		_summary_count += 1
	_compact()
	return entry


func append_summary(tick: int, factions: Dictionary, neutral_territory: int, neutral_facilities: int, leader: int, active_bullets: int) -> void:
	if tick <= _last_summary_tick:
		# A restored ledger already contains this boundary; do not duplicate it.
		return
	_last_summary_tick = int(tick)
	record(tick, "summary", -1, "", 0, {
		"factions": _faction_records(factions),
		"neutral_territory": int(neutral_territory),
		"neutral_facilities": int(neutral_facilities),
		"leader": int(leader),
		"active_bullets": int(active_bullets),
	})


func _faction_records(factions: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	var keys: Array = factions.keys()
	keys.sort_custom(func(a, b): return int(a) < int(b))
	if keys.is_empty():
		for faction in range(4):
			keys.append(str(faction))
	for raw_key in keys:
		var key: String = str(raw_key)
		var source: Dictionary = factions.get(key, {}) if factions.get(key) is Dictionary else {}
		out[key] = {
			"territory": int(source.get("territory", 0)),
			"health": int(source.get("health", 0)),
			"live": int(source.get("live", 0)),
			"eliminated": bool(source.get("eliminated", false)),
		}
	return out


func is_key(kind: String) -> bool:
	return KEY_KINDS.has(kind)


func summary_count() -> int:
	return _summary_count


func compacted_count() -> int:
	return _compacted


func total_recorded() -> int:
	return _next_order


func last_summary_tick() -> int:
	return _last_summary_tick


func _would_duplicate(kind: String, faction: int, payload: Dictionary) -> bool:
	if kind == "end":
		return _has_kind("end")
	if kind == "elimination":
		return _has_kind_faction("elimination", faction)
	if kind == "event_preview" or kind == "event_apply":
		var event_id: String = str(payload.get("event", ""))
		var phase: String = str(payload.get("phase", ""))
		for entry in records:
			if str(entry.get("kind", "")) != kind:
				continue
			var entry_payload: Dictionary = entry.get("payload", {})
			if str(entry_payload.get("event", "")) == event_id \
				and str(entry_payload.get("phase", "")) == phase:
				return true
	if kind == "event_reward":
		var event_id: String = str(payload.get("event", ""))
		var status: String = str(payload.get("status", ""))
		for entry in records:
			if str(entry.get("kind", "")) != kind:
				continue
			var entry_payload: Dictionary = entry.get("payload", {})
			if str(entry_payload.get("event", "")) == event_id \
				and int(entry_payload.get("faction", -2)) == faction \
				and str(entry_payload.get("status", "")) == status:
				return true
	return false


func _has_kind(kind: String) -> bool:
	for entry in records:
		if str(entry.get("kind", "")) == kind:
			return true
	return false


func _has_kind_faction(kind: String, faction: int) -> bool:
	for entry in records:
		if str(entry.get("kind", "")) == kind and int(entry.get("faction", -2)) == faction:
			return true
	return false


# Remove the oldest ordinary record first. Key transactions are never dropped;
# when the ledger is all key records it is allowed to grow rather than lose one.
func _compact() -> void:
	while records.size() > SOFT_MAX_RECORDS:
		var remove_index: int = -1
		for index in range(records.size()):
			if not is_key(str(records[index].get("kind", ""))):
				remove_index = index
				break
		if remove_index < 0:
			break
		if str(records[remove_index].get("kind", "")) == "summary":
			_summary_count = maxi(0, _summary_count - 1)
		records.remove_at(remove_index)
		_compacted += 1


func export_state() -> Dictionary:
	return {
		"version": VERSION,
		"records": records.duplicate(true),
		"next_order": _next_order,
		"total_recorded": _next_order,
		"summary_count": _summary_count,
		"compacted": _compacted,
		"last_summary_tick": _last_summary_tick,
	}


static func validate_state(data, match_tick: int = -1) -> Dictionary:
	if not data is Dictionary:
		return {"ok": false, "error": "war review shape"}
	if typeof(data.get("version")) != TYPE_INT or int(data.get("version")) != VERSION:
		return {"ok": false, "error": "war review version"}
	var raw_records = data.get("records")
	if not raw_records is Array:
		return {"ok": false, "error": "war review records"}
	var last_order: int = -1
	var last_tick: int = -1
	var summary_records: int = 0
	var end_records: int = 0
	var eliminations: Dictionary = {}
	var one_shots: Dictionary = {}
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
		var kind: String = str(entry.get("kind"))
		if not ALL_KINDS.has(kind):
			return {"ok": false, "error": "war review unknown kind"}
		var order: int = int(entry.get("order"))
		var tick: int = int(entry.get("tick"))
		var second: int = int(entry.get("second"))
		var faction: int = int(entry.get("faction"))
		var entity_id: int = int(entry.get("entity_id"))
		if order <= last_order:
			return {"ok": false, "error": "war review entry order"}
		if tick < last_tick:
			return {"ok": false, "error": "war review tick regressed"}
		if tick < 0 or (match_tick >= 0 and tick > match_tick):
			return {"ok": false, "error": "war review tick outside the save"}
		if second != int(tick / 60):
			return {"ok": false, "error": "war review second mismatch"}
		if faction < -1 or faction > GameConfig.FACTION_ID_MAX:
			return {"ok": false, "error": "war review faction"}
		if entity_id < 0:
			return {"ok": false, "error": "war review entity"}
		last_order = order
		last_tick = tick
		if kind == "summary":
			summary_records += 1
		elif kind == "end":
			end_records += 1
		elif kind == "elimination":
			if eliminations.has(faction):
				return {"ok": false, "error": "war review duplicate elimination"}
			eliminations[faction] = true
		elif kind == "event_preview" or kind == "event_apply":
			var payload: Dictionary = entry.get("payload")
			var one_key: String = "%s|%s|%s" % [kind, str(payload.get("event", "")), str(payload.get("phase", ""))]
			if one_shots.has(one_key):
				return {"ok": false, "error": "war review duplicate one-shot event"}
			one_shots[one_key] = true
		elif kind == "event_reward":
			var payload: Dictionary = entry.get("payload")
			var one_key: String = "event_reward|%s|%d|%s" % [
				str(payload.get("event", "")), faction, str(payload.get("status", "")),
			]
			if one_shots.has(one_key):
				return {"ok": false, "error": "war review duplicate reward fact"}
			one_shots[one_key] = true
	if end_records > 1:
		return {"ok": false, "error": "war review duplicate end"}
	for key in ["next_order", "summary_count", "compacted"]:
		if typeof(data.get(key)) != TYPE_INT or int(data.get(key)) < 0:
			return {"ok": false, "error": "war review counter"}
	var last_summary_raw = data.get("last_summary_tick", -1)
	if typeof(last_summary_raw) != TYPE_INT or int(last_summary_raw) < -1:
		return {"ok": false, "error": "war review summary counter"}
	if int(data.get("next_order")) <= last_order:
		return {"ok": false, "error": "war review next order"}
	if int(data.get("summary_count")) != summary_records:
		return {"ok": false, "error": "war review summary count"}
	if int(last_summary_raw) > last_tick:
		return {"ok": false, "error": "war review summary tick"}
	return {"ok": true}


func import_state(data, match_tick: int = -1) -> bool:
	var check: Dictionary = validate_state(data, match_tick)
	if not bool(check.get("ok", false)):
		return false
	records.clear()
	for entry in data.get("records"):
		records.append((entry as Dictionary).duplicate(true))
	_next_order = int(data.get("next_order"))
	_summary_count = int(data.get("summary_count"))
	_compacted = int(data.get("compacted"))
	_last_summary_tick = int(data.get("last_summary_tick", -1))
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
