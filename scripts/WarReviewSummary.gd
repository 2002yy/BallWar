extends RefCounted
class_name WarReviewSummary

# G5-D2 read-only view model. It never records, mutates or re-simulates: every
# number here is derived from WarReviewRecorder.records, which stays the single
# history authority. Missing history is reported as missing, never backfilled.

const FACTION_COUNT: int = 4
const SUMMARY_INTERVAL_SECONDS: int = 30


static func build(records: Array, meta: Dictionary = {}) -> Dictionary:
	var factions: Array = []
	for faction in range(FACTION_COUNT):
		factions.append({
			"faction": faction,
			"series": [],
			"territory": 0,
			"share": 0.0,
			"health": 0,
			"live": 0,
			"eliminated": false,
			"eliminated_second": -1,
			"leader_seconds": 0,
			"balls_bought": 0,
			"balls_spent": 0,
			"blasts": 0,
			"blast_cells": 0,
			"blast_spent": 0,
			"builds": 0,
			"build_spent": 0,
			"facilities": 0,
			"turrets_lost": 0,
			"primary_lost": false,
		})
	var summary_points: Array = []
	var neutral_series: Array = []
	var timeline: Array = []
	var events: Array = []
	var end: Dictionary = {}
	var warnings: Array = []
	var started_second: int = -1
	var recording_started_second: int = -1
	var last_second: int = 0
	var summary_count: int = 0
	var last_leader: int = -1
	var last_leader_second: int = -1

	for raw in records:
		if not raw is Dictionary:
			continue
		var entry: Dictionary = raw
		var kind: String = str(entry.get("kind", ""))
		var tick: int = int(entry.get("tick", 0))
		var second: int = int(entry.get("second", int(tick / 60)))
		var faction: int = int(entry.get("faction", -1))
		var payload: Dictionary = entry.get("payload", {}) if entry.get("payload") is Dictionary else {}
		if started_second < 0:
			started_second = second
		last_second = maxi(last_second, second)
		if kind == "session_start":
			# A save may be continued more than once; the page reports the first
			# place where recording actually started, not the latest resume.
			if recording_started_second < 0:
				recording_started_second = second
			continue
		if kind == "summary":
			summary_count += 1
			var point: Dictionary = _summary_point(second, payload)
			summary_points.append(point)
			neutral_series.append({
				"second": second,
				"value": int(point.get("neutral", 0)),
				"share": float(point.get("neutral_share", 0.0)),
			})
			for index in range(FACTION_COUNT):
				var values: Dictionary = point.get("factions", {})
				var value: Dictionary = values.get(str(index), {})
				(factions[index]["series"] as Array).append({
					"second": second,
					"value": int(value.get("territory", 0)),
					"share": float(value.get("share", 0.0)),
				})
				factions[index]["territory"] = int(value.get("territory", 0))
				factions[index]["share"] = float(value.get("share", 0.0))
				factions[index]["health"] = int(value.get("health", 0))
				factions[index]["live"] = int(value.get("live", 0))
				# Elimination recorded as a key fact is sticky; a later summary cannot undo it.
				factions[index]["eliminated"] = bool(value.get("eliminated", false)) \
					or bool(factions[index]["eliminated"])
			var leader: int = int(payload.get("leader", -1))
			if last_leader >= 0 and last_leader < FACTION_COUNT and last_leader_second >= 0:
				factions[last_leader]["leader_seconds"] = int(factions[last_leader]["leader_seconds"]) \
					+ maxi(0, second - last_leader_second)
			last_leader = leader
			last_leader_second = second
			continue

		timeline.append({
			"second": second,
			"kind": kind,
			"faction": faction,
			"detail": str(entry.get("detail", "")),
			"payload": payload.duplicate(true),
		})
		match kind:
			"buy_ball":
				_apply_purchase(factions, faction, "balls_bought", "balls_spent", payload)
			"buy_blast":
				_apply_purchase(factions, faction, "blasts", "blast_spent", payload)
				if faction >= 0 and faction < FACTION_COUNT:
					factions[faction]["blast_cells"] = int(factions[faction]["blast_cells"]) \
						+ int(payload.get("changed_cells", 0))
			"build":
				_apply_purchase(factions, faction, "builds", "build_spent", payload)
			"facility_claim":
				if faction >= 0 and faction < FACTION_COUNT:
					factions[faction]["facilities"] = int(factions[faction]["facilities"]) + 1
			"turret_destroyed":
				if faction >= 0 and faction < FACTION_COUNT:
					factions[faction]["turrets_lost"] = int(factions[faction]["turrets_lost"]) + 1
					if bool(payload.get("primary", false)):
						factions[faction]["primary_lost"] = true
			"elimination":
				if faction >= 0 and faction < FACTION_COUNT:
					factions[faction]["eliminated"] = true
					factions[faction]["eliminated_second"] = second
			"event_preview", "event_apply":
				events.append({
					"second": second,
					"kind": kind,
					"event": str(payload.get("event", "")),
					"phase": str(payload.get("phase", "")),
					"payload": payload.duplicate(true),
				})
			"event_reward":
				events.append({
					"second": second,
					"kind": kind,
					"event": str(payload.get("event", "")),
					"status": str(payload.get("status", "")),
					"faction": faction,
					"payload": payload.duplicate(true),
				})
			"end":
				end = {
					"second": second,
					"faction": faction,
					"draw": bool(payload.get("draw", false)),
					"sub_text": str(payload.get("sub_text", "")),
				}

	if last_leader >= 0 and last_leader < FACTION_COUNT and last_leader_second >= 0:
		var end_second: int = maxi(last_second, int(meta.get("match_tick", 0)) / 60)
		factions[last_leader]["leader_seconds"] = int(factions[last_leader]["leader_seconds"]) \
			+ maxi(0, end_second - last_leader_second)

	var has_history: bool = not records.is_empty()
	if not has_history:
		warnings.append("no_history")
	elif summary_count == 0:
		warnings.append("no_summary")
	if recording_started_second > 0:
		warnings.append("recording_started_late")
	if int(meta.get("compacted", 0)) > 0:
		warnings.append("summaries_compacted")

	return {
		"has_history": has_history,
		"record_count": records.size(),
		"summary_count": summary_count,
		"started_second": started_second,
		"recording_started_second": recording_started_second,
		"duration_seconds": maxi(last_second, int(meta.get("match_tick", 0)) / 60),
		"compacted": int(meta.get("compacted", 0)),
		"factions": factions,
		"neutral_series": neutral_series,
		"summary_points": summary_points,
		"timeline": timeline,
		"events": events,
		"end": end,
		"warnings": warnings,
	}


static func _summary_point(second: int, payload: Dictionary) -> Dictionary:
	var values: Dictionary = payload.get("factions", {}) if payload.get("factions") is Dictionary else {}
	var neutral: int = int(payload.get("neutral_territory", 0))
	var total: int = neutral
	var factions_out: Dictionary = {}
	for index in range(FACTION_COUNT):
		var source: Dictionary = values.get(str(index), {}) if values.get(str(index)) is Dictionary else {}
		var territory: int = int(source.get("territory", 0))
		total += territory
		factions_out[str(index)] = {
			"territory": territory,
			"health": int(source.get("health", 0)),
			"live": int(source.get("live", 0)),
			"eliminated": bool(source.get("eliminated", false)),
			"share": 0.0,
		}
	for index in range(FACTION_COUNT):
		var record: Dictionary = factions_out[str(index)]
		record["share"] = float(record["territory"]) / float(total) if total > 0 else 0.0
	return {
		"second": second,
		"neutral": neutral,
		"neutral_share": float(neutral) / float(total) if total > 0 else 0.0,
		"total": total,
		"factions": factions_out,
	}


static func _apply_purchase(factions: Array, faction: int, count_key: String, spend_key: String, payload: Dictionary) -> void:
	if faction < 0 or faction >= FACTION_COUNT:
		return
	factions[faction][count_key] = int(factions[faction][count_key]) + 1
	factions[faction][spend_key] = int(factions[faction][spend_key]) + int(payload.get("cost", 0))


static func kind_label(kind: String) -> String:
	match kind:
		"buy_ball":
			return "购买加球"
		"buy_blast":
			return "幸运爆炸"
		"build":
			return "建设辅助炮台"
		"facility_claim":
			return "占领中立设施"
		"turret_destroyed":
			return "炮台损毁"
		"event_preview":
			return "事件预告"
		"event_apply":
			return "事件生效"
		"event_reward":
			return "事件奖励"
		"elimination":
			return "阵营淘汰"
		"end":
			return "终局"
		"session_start":
			return "记录开始"
	return kind


static func event_label(event_id: String) -> String:
	match event_id:
		"central_collapse":
			return "中央崩塌"
		"industrialization":
			return "全民工业化"
		"gravity_lens":
			return "引力透镜"
	return event_id if event_id != "" else "全局事件"
