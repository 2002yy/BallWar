extends SceneTree

# G5-D1 recorder contract tests. The recorder is read-only: these tests prove
# ordering, soft-cap compaction, save/restore, time validation and malformed
# input rejection without a running match.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const WarReviewRecorderScript = preload("res://scripts/WarReviewRecorder.gd")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[WarReviewTest] ordering, soft cap, export/import, time validation, text")
	_test_order(t)
	_test_compaction(t)
	_test_soft_cap(t)
	_test_export_import(t)
	_test_validation(t)
	_test_duplicates(t)
	_test_summary(t)
	_test_text(t)
	t.report("WarReviewTest")
	quit(0 if t.failures.is_empty() else 1)


func _test_order(t: TestAssert) -> void:
	var recorder = WarReviewRecorderScript.new()
	var first: Dictionary = recorder.record(120, "buy_ball", 0, "cost=80")
	var second: Dictionary = recorder.record(120, "build", 1, "aux=5")
	t.eq(int(first.get("order", -1)), 0, "E-D1 first record order starts at zero")
	t.eq(int(second.get("order", -1)), 1, "E-D1 same-tick records keep insertion order")
	t.eq(int(second.get("second", -1)), 2, "E-D1 second is derived from the authoritative tick")
	t.eq(recorder.records.size(), 2, "E-D1 both records are kept")


func _test_compaction(t: TestAssert) -> void:
	var recorder = WarReviewRecorderScript.new()
	for index in range(WarReviewRecorderScript.SOFT_MAX_RECORDS + 40):
		recorder.append_summary(index * 30, {}, 0, 0, -1, 0)
	recorder.record(9000, "buy_ball", 0, "cost=80")
	recorder.record(9030, "event_apply", -1, "central_collapse", 0, {"event": "central_collapse"})
	t.eq(recorder.records.size(), WarReviewRecorderScript.SOFT_MAX_RECORDS,
		"E-D1 ledger stays at its soft cap when ordinary summaries exist")
	t.that(recorder.compacted_count() > 0, "E-D1 old ordinary records are compacted")
	var key_count: int = 0
	for entry in recorder.records:
		if recorder.is_key(str(entry.get("kind", ""))):
			key_count += 1
	t.eq(key_count, 2, "E-D1 key transactions survive compaction")
	t.eq(recorder.summary_count(), recorder.records.size() - 2,
		"E-D1 summary counter matches retained summaries")
	t.that(str(recorder.records[-1].get("kind", "")) == "event_apply",
		"E-D1 newest record stays last")


func _test_soft_cap(t: TestAssert) -> void:
	var recorder = WarReviewRecorderScript.new()
	var added: int = 0
	for index in range(WarReviewRecorderScript.SOFT_MAX_RECORDS + 12):
		var entry: Dictionary = recorder.record(index * 60, "buy_ball", index % 4, "cost=80")
		if not entry.is_empty():
			added += 1
	t.eq(added, WarReviewRecorderScript.SOFT_MAX_RECORDS + 12,
		"E-D1 all key transactions are accepted")
	t.that(recorder.records.size() > WarReviewRecorderScript.SOFT_MAX_RECORDS,
		"E-D1 soft cap may be exceeded when every record is key")


func _test_export_import(t: TestAssert) -> void:
	var recorder = WarReviewRecorderScript.new()
	recorder.record(60, "buy_ball", 0, "cost=80", 0, {"cost": 80})
	recorder.record(120, "build", 1, "aux=5", 5, {"cell": [3, 4]})
	var state: Dictionary = recorder.export_state()
	var restored = WarReviewRecorderScript.new()
	t.that(restored.import_state(state, 120), "E-D1 exported ledger imports")
	t.eq(restored.records.size(), 2, "E-D1 import keeps both records")
	t.eq(int(restored.records[1].get("entity_id", -1)), 5, "E-D1 stable entity id survives")
	var next: Dictionary = restored.record(180, "end", 2, "winner")
	t.eq(int(next.get("order", -1)), 2, "E-D1 import continues the order counter")


func _test_validation(t: TestAssert) -> void:
	var recorder = WarReviewRecorderScript.new()
	recorder.record(60, "buy_ball", 0, "cost=80")
	var good: Dictionary = recorder.export_state()
	t.that(bool(WarReviewRecorderScript.validate_state(good, 60).get("ok", false)),
		"E-D1 a valid ledger passes validation at its save tick")
	t.that(not bool(WarReviewRecorderScript.validate_state(good, 30).get("ok", true)),
		"E-D1 a record in the future is rejected")
	var bad_version: Dictionary = good.duplicate(true)
	bad_version["version"] = 99
	t.that(not bool(WarReviewRecorderScript.validate_state(bad_version).get("ok", true)),
		"E-D1 a wrong version is rejected")
	var bad_order: Dictionary = good.duplicate(true)
	bad_order["records"][0]["order"] = "zero"
	t.that(not bool(WarReviewRecorderScript.validate_state(bad_order).get("ok", true)),
		"E-D1 a non-integer order is rejected")
	var duplicate_order: Dictionary = good.duplicate(true)
	duplicate_order["records"].append(duplicate_order["records"][0].duplicate(true))
	t.that(not bool(WarReviewRecorderScript.validate_state(duplicate_order).get("ok", true)),
		"E-D1 duplicate order is rejected")
	var regressed: Dictionary = good.duplicate(true)
	regressed["records"][0]["tick"] = 120
	regressed["records"][0]["second"] = 2
	regressed["records"].append({
		"order": 1, "tick": 60, "second": 1, "kind": "build", "faction": 1,
		"entity_id": 5, "detail": "", "payload": {},
	})
	regressed["next_order"] = 2
	t.that(not bool(WarReviewRecorderScript.validate_state(regressed).get("ok", true)),
		"E-D1 a regressed tick is rejected")
	var wrong_second: Dictionary = good.duplicate(true)
	wrong_second["records"][0]["second"] = 2
	t.that(not bool(WarReviewRecorderScript.validate_state(wrong_second).get("ok", true)),
		"E-D1 a second/tick mismatch is rejected")
	var unknown_kind: Dictionary = good.duplicate(true)
	unknown_kind["records"][0]["kind"] = "mystery"
	t.that(not bool(WarReviewRecorderScript.validate_state(unknown_kind).get("ok", true)),
		"E-D1 an unknown kind is rejected")
	var bad_faction: Dictionary = good.duplicate(true)
	bad_faction["records"][0]["faction"] = 9
	t.that(not bool(WarReviewRecorderScript.validate_state(bad_faction).get("ok", true)),
		"E-D1 an invalid faction is rejected")
	var bad_entity: Dictionary = good.duplicate(true)
	bad_entity["records"][0]["entity_id"] = -1
	t.that(not bool(WarReviewRecorderScript.validate_state(bad_entity).get("ok", true)),
		"E-D1 a negative entity id is rejected")
	var bad_payload: Dictionary = good.duplicate(true)
	bad_payload["records"][0]["payload"] = "not a dictionary"
	t.that(not bool(WarReviewRecorderScript.validate_state(bad_payload).get("ok", true)),
		"E-D1 a non-dictionary payload is rejected")


func _test_duplicates(t: TestAssert) -> void:
	var recorder = WarReviewRecorderScript.new()
	t.that(not recorder.record(60, "end", 0, "winner").is_empty(), "E-D1 first end is accepted")
	t.that(recorder.record(120, "end", 1, "winner").is_empty(), "E-D1 a second end is rejected")
	t.that(not recorder.record(60, "elimination", 0, "").is_empty(), "E-D1 first elimination is accepted")
	t.that(recorder.record(120, "elimination", 0, "").is_empty(), "E-D1 a duplicate elimination is rejected")
	t.that(not recorder.record(60, "event_apply", -1, "central", 0, {"event": "central_collapse"}).is_empty(),
		"E-D1 first one-shot event is accepted")
	t.that(recorder.record(120, "event_apply", -1, "central", 0, {"event": "central_collapse"}).is_empty(),
		"E-D1 a duplicate one-shot event is rejected")


func _test_summary(t: TestAssert) -> void:
	var recorder = WarReviewRecorderScript.new()
	var factions: Dictionary = {
		"0": {"territory": 10, "health": 50, "live": 1, "eliminated": false},
		"1": {"territory": 10, "health": 40, "live": 1, "eliminated": false},
		"2": {"territory": 5, "health": 30, "live": 1, "eliminated": true},
		"3": {"territory": 0, "health": 0, "live": 0, "eliminated": true},
	}
	recorder.append_summary(1800, factions, 7, 2, -1, 33)
	var entry: Dictionary = recorder.records[0]
	var payload: Dictionary = entry.get("payload", {})
	t.eq(str(entry.get("kind", "")), "summary", "E-D1 summary is a normal record")
	t.eq(int(payload.get("neutral_territory", -1)), 7, "E-D1 neutral territory is separate")
	t.eq(int(payload.get("neutral_facilities", -1)), 2, "E-D1 neutral facilities are separate")
	t.eq(int(payload.get("leader", 0)), -1, "E-D1 a tied lead is not assigned to faction zero")
	t.eq(int(payload.get("factions", {}).get("2", {}).get("eliminated", false)), 1,
		"E-D1 per-faction elimination is kept")
	recorder.append_summary(1800, factions, 7, 2, -1, 33)
	t.eq(recorder.records.size(), 1, "E-D1 the same summary tick is not duplicated")


func _test_text(t: TestAssert) -> void:
	var recorder = WarReviewRecorderScript.new()
	recorder.record(3723, "build", 1, "aux=5", 5)
	var lines: Array[String] = recorder.text_timeline()
	t.eq(lines.size(), 1, "E-D1 text timeline has one line")
	t.that(lines[0].begins_with("01:02 f1 build"), "E-D1 text timeline uses mm:ss and faction")
