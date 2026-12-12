extends SceneTree

# G5-D1 recorder contract tests. The recorder is read-only: these tests prove
# ordering, compaction, save/restore and malformed-input rejection without a
# running match.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const WarReviewRecorderScript = preload("res://scripts/WarReviewRecorder.gd")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[WarReviewTest] ordering, compaction, export/import, text timeline")
	_test_order(t)
	_test_compaction(t)
	_test_export_import(t)
	_test_validation(t)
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
	for index in range(WarReviewRecorderScript.MAX_RECORDS + 40):
		recorder.record(index * 30, "summary", -1, "", 0, {"index": index})
	recorder.record(9000, "buy_ball", 0, "cost=80")
	recorder.record(9030, "event_apply", -1, "central_collapse")
	t.eq(recorder.records.size(), WarReviewRecorderScript.MAX_RECORDS,
		"E-D1 ledger stays at its cap")
	t.that(recorder.compacted_count() > 0, "E-D1 old ordinary records are compacted")
	var key_count: int = 0
	for entry in recorder.records:
		if recorder.is_key(str(entry.get("kind", ""))):
			key_count += 1
	t.eq(key_count, 2, "E-D1 key transactions survive compaction")
	t.that(str(recorder.records[-1].get("kind", "")) == "event_apply",
		"E-D1 newest record stays last")


func _test_export_import(t: TestAssert) -> void:
	var recorder = WarReviewRecorderScript.new()
	recorder.record(60, "buy_ball", 0, "cost=80", 0, {"cost": 80})
	recorder.record(120, "build", 1, "aux=5", 5, {"cell": [3, 4]})
	var state: Dictionary = recorder.export_state()
	var restored = WarReviewRecorderScript.new()
	t.that(restored.import_state(state), "E-D1 exported ledger imports")
	t.eq(restored.records.size(), 2, "E-D1 import keeps both records")
	t.eq(int(restored.records[1].get("entity_id", -1)), 5, "E-D1 stable entity id survives")
	var next: Dictionary = restored.record(180, "end", 2, "winner")
	t.eq(int(next.get("order", -1)), 2, "E-D1 import continues the order counter")


func _test_validation(t: TestAssert) -> void:
	var recorder = WarReviewRecorderScript.new()
	recorder.record(60, "buy_ball", 0, "cost=80")
	var good: Dictionary = recorder.export_state()
	t.that(bool(WarReviewRecorderScript.validate_state(good).get("ok", false)),
		"E-D1 a valid ledger passes validation")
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
	var bad_payload: Dictionary = good.duplicate(true)
	bad_payload["records"][0]["payload"] = "not a dictionary"
	t.that(not bool(WarReviewRecorderScript.validate_state(bad_payload).get("ok", true)),
		"E-D1 a non-dictionary payload is rejected")


func _test_text(t: TestAssert) -> void:
	var recorder = WarReviewRecorderScript.new()
	recorder.record(3723, "build", 1, "aux=5", 5)
	var lines: Array[String] = recorder.text_timeline()
	t.eq(lines.size(), 1, "E-D1 text timeline has one line")
	t.that(lines[0].begins_with("01:02 f1 build"), "E-D1 text timeline uses mm:ss and faction")
