extends SceneTree

# G5-D2 war review contract: ledger-derived summary, default recording in formal
# spectate/command, honest old-save start marker, and a read-only page that
# cannot change simulation state.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const WarReviewRecorderScript = preload("res://scripts/WarReviewRecorder.gd")
const WarReviewSummaryScript = preload("res://scripts/WarReviewSummary.gd")

const GRID: int = 40
const SEED: int = 20002

var _main: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[WarReviewPageTest] summary, default recording, old save, read-only page")
	_test_summary(t)
	await _test_default_recording(t)
	await _test_old_save_start(t)
	await _test_page_read_only(t)
	await _dispose_async(_main)
	_main = null
	for frame in range(3):
		await process_frame
	t.report("WarReviewPageTest")
	quit(0 if t.failures.is_empty() else 1)


func _test_summary(t: TestAssert) -> void:
	var empty: Dictionary = WarReviewSummaryScript.build([], {"match_tick": 0})
	t.that(not bool(empty.get("has_history", true)), "E-D2 an empty ledger has no history")
	t.that((empty.get("warnings", []) as Array).has("no_history"), "E-D2 an empty ledger says so")

	var recorder = WarReviewRecorderScript.new()
	recorder.record(0, "session_start", -1, "", 0, {})
	recorder.record(60, "buy_ball", 0, "cost=40", 0, {"cost": 40, "balls": 2})
	recorder.record(120, "buy_ball", 0, "cost=50", 0, {"cost": 50, "balls": 3})
	recorder.record(180, "buy_blast", 1, "cost=70", 0, {"cost": 70, "changed_cells": 12})
	recorder.record(240, "build", 2, "aux=5", 5, {"cost": 30})
	recorder.record(300, "facility_claim", 3, "entity=6", 6, {})
	recorder.record(360, "turret_destroyed", 0, "entity=5", 5, {"primary": false})
	recorder.record(420, "elimination", 2, "entity=3", 3, {})
	recorder.record(480, "event_preview", -1, "central_collapse", 0, {"event": "central_collapse"})
	recorder.record(540, "event_apply", -1, "central_collapse changed=444", 0,
		{"event": "central_collapse", "changed": 444, "loss": [100, 200, 144, 0]})
	recorder.record(600, "event_reward", 1, "added", 0,
		{"event": "industrialization", "status": "added", "faction": 1})
	recorder.record(660, "end", 1, "winner", 0, {"draw": false})
	recorder.append_summary(1800, _factions(10, 20, 30, 40, 2), 200, 0, 3, 5)
	recorder.append_summary(3600, _factions(30, 40, 10, 20, 2), 140, 0, 1, 4)
	var summary: Dictionary = WarReviewSummaryScript.build(recorder.records, {
		"match_tick": 3600, "compacted": 4,
	})

	t.that(bool(summary.get("has_history", false)), "E-D2 a recorded ledger has history")
	t.eq(int(summary.get("summary_count", 0)), 2, "E-D2 both summaries are read")
	t.eq((summary.get("factions", []) as Array).size(), 4, "E-D2 the summary keeps four factions")
	var faction0: Dictionary = summary["factions"][0]
	t.eq(int(faction0.get("balls_bought", 0)), 2, "E-D2 add-ball purchases are counted")
	t.eq(int(faction0.get("balls_spent", 0)), 90, "E-D2 add-ball spending is summed")
	t.eq(int(faction0.get("turrets_lost", 0)), 1, "E-D2 turret losses are counted")
	var faction1: Dictionary = summary["factions"][1]
	t.eq(int(faction1.get("blasts", 0)), 1, "E-D2 lucky blasts are counted")
	t.eq(int(faction1.get("blast_cells", 0)), 12, "E-D2 blast cells are summed")
	var faction2: Dictionary = summary["factions"][2]
	t.eq(int(faction2.get("builds", 0)), 1, "E-D2 builds are counted")
	t.eq(int(faction2.get("eliminated_second", -1)), 7, "E-D2 elimination time is kept in seconds")
	t.that(bool(faction2.get("eliminated", false)), "E-D2 elimination is flagged")
	var faction3: Dictionary = summary["factions"][3]
	t.eq(int(faction3.get("facilities", 0)), 1, "E-D2 facility claims are counted")
	t.eq((faction0.get("series", []) as Array).size(), 2, "E-D2 territory series keep both points")
	t.that(is_equal_approx(float(faction3.get("share", 0.0)), 20.0 / 240.0),
		"E-D2 share uses the per-point total")
	t.eq(int(summary.get("started_second", -1)), 0, "E-D2 the first record time is kept")
	t.that((summary.get("warnings", []) as Array).has("summaries_compacted"),
		"E-D2 compaction is reported honestly")
	t.eq(int(summary.get("compacted", 0)), 4, "E-D2 compaction count is kept")
	var neutral: Array = summary.get("neutral_series", [])
	t.eq(neutral.size(), 2, "E-D2 neutral series follows the summaries")
	t.that(is_equal_approx(float(neutral[1].get("share", 0.0)), 140.0 / 240.0),
		"E-D2 neutral share uses the same total")
	var events: Array = summary.get("events", [])
	t.eq(events.size(), 3, "E-D2 preview, apply and reward are listed as event facts")
	var timeline: Array = summary.get("timeline", [])
	t.eq(timeline.size(), 11, "E-D2 summaries stay out of the key timeline")
	t.eq(int(summary["end"].get("faction", -1)), 1, "E-D2 the end record keeps the winner")
	t.eq(int(faction3.get("leader_seconds", 0)), 30, "E-D2 leader time is bounded by the next summary")
	t.eq(int(faction1.get("leader_seconds", 0)), 0, "E-D2 the last leader gets the final interval only")

	var late: Dictionary = WarReviewSummaryScript.build([
		{"kind": "session_start", "tick": 7200, "second": 120, "faction": -1, "entity_id": 0, "detail": "", "payload": {}},
	], {"match_tick": 7200})
	t.that((late.get("warnings", []) as Array).has("recording_started_late"),
		"E-D2 a late recording start is marked")
	t.eq(int(late.get("recording_started_second", -1)), 120, "E-D2 the start marker time is kept")
	t.that((late.get("warnings", []) as Array).has("no_summary"),
		"E-D2 a ledger without summaries says the curve cannot be drawn")


func _factions(f0: int, f1: int, f2: int, f3: int, eliminated_faction: int) -> Dictionary:
	var out: Dictionary = {}
	var values: Array = [f0, f1, f2, f3]
	for faction in range(4):
		out[str(faction)] = {
			"territory": int(values[faction]),
			"health": 100 + faction,
			"live": 1,
			"eliminated": faction == eliminated_faction,
		}
	return out


func _test_default_recording(t: TestAssert) -> void:
	await _start(_formal_config("spectate", -1, [2, 2, 2, 2]))
	t.that(_main.runtime.war_review != null, "E-D2 formal spectate records by default")
	t.that(_main.has_war_review(), "E-D2 the HUD can see the recorder")
	var pause_overlay = _main._hud_ref("pause_overlay")
	var panel = pause_overlay.get_node_or_null("PausePanel") if pause_overlay != null else null
	t.that(panel != null and panel.has_node("WarReviewButton"),
		"E-D2 the pause panel exposes the review page")
	var formal_panel = _main.game_layer.get_node_or_null("FormalMatchPanel") if _main.game_layer != null else null
	t.that(formal_panel != null and formal_panel._war_review_button != null
		and bool(formal_panel._war_review_button.visible),
		"E-D2 the formal panel exposes the review page")

	await _start(_formal_config("command", 0, [1, 2, 2, 2]))
	t.that(_main.runtime.war_review != null, "E-D2 formal command records by default")

	await _start(_formal_config("lab", -1, [2, 2, 2, 2]))
	t.that(_main.runtime.formal_mode, "E-D2 the lab match starts")
	t.that(_main.runtime.war_review == null, "E-D2 the lab keeps the recorder opt-in")


func _test_old_save_start(t: TestAssert) -> void:
	await _start(_formal_config("spectate", -1, [2, 2, 2, 2]))
	_main.runtime.war_review = null
	_main.match_tick = 7200
	t.that(_main._restore_war_review(null, 7200), "E-D2 an old save restores without a ledger")
	t.that(_main.runtime.war_review != null, "E-D2 recording resumes on a formal old save")
	var records: Array = _main.runtime.war_review.records
	t.eq(records.size(), 1, "E-D2 only the start marker exists")
	if records.size() == 1:
		t.eq(str(records[0].get("kind", "")), "session_start", "E-D2 the marker is explicit")
		t.eq(int(records[0].get("tick", -1)), 7200, "E-D2 the marker keeps the resume tick")
	var check: Dictionary = WarReviewRecorderScript.validate_state(
		_main.runtime.war_review.export_state(), 7200)
	t.that(bool(check.get("ok", false)), "E-D2 the start marker is a valid ledger record")


func _test_page_read_only(t: TestAssert) -> void:
	await _start(_formal_config("spectate", -1, [2, 2, 2, 2]))
	var recorder = _main.runtime.war_review
	recorder.clear()
	recorder.record(0, "buy_ball", 0, "cost=40", 0, {"cost": 40, "balls": 2})
	recorder.append_summary(1800, _factions(10, 20, 30, 40, 2), 200, 0, 3, 5)
	recorder.append_summary(3600, _factions(30, 40, 10, 20, 2), 140, 0, 1, 4)
	_main.match_tick = 3600
	var before_hash: int = _state_hash()
	var before_records: int = recorder.records.size()

	t.that(_main.open_war_review(), "E-D2 the review page opens")
	t.that(_main._war_review_page != null and is_instance_valid(_main._war_review_page),
		"E-D2 the review page node exists")
	t.that(paused, "E-D2 opening the page pauses the match")
	await process_frame
	t.eq(_state_hash(), before_hash, "E-D2 the page cannot change simulation state")
	t.eq(recorder.records.size(), before_records, "E-D2 the page cannot append history")
	var page = _main._war_review_page
	t.that(page != null and bool(page._summary.get("has_history", false)),
		"E-D2 the page receives the ledger summary")
	if page != null:
		t.eq((page._summary.get("factions", []) as Array).size(), 4,
			"E-D2 the page shows four factions")
	_main.close_war_review()
	await process_frame
	t.that(not paused, "E-D2 closing the page resumes the match")
	t.that(_main._war_review_page == null, "E-D2 closing frees the page")

	paused = true
	var paused_hash: int = _state_hash()
	_main.open_war_review()
	await process_frame
	t.eq(_state_hash(), paused_hash, "E-D2 the page cannot change state while paused")
	_main.close_war_review()
	await process_frame
	t.that(paused, "E-D2 a page opened from pause stays paused on close")
	t.eq(_state_hash(), paused_hash, "E-D2 open and close leave the paused match untouched")
	paused = false


func _state_hash() -> int:
	var field = _main.runtime.battlefield
	if field == null:
		return 0
	var parts: Array = [field.owners, field.owner_counts, int(field.neutral_count), int(_main.match_tick)]
	if _main.runtime.match_random != null:
		parts.append(_main.runtime.match_random.simulation_states())
	return hash(parts)


func _formal_config(play_mode: String, human: int, controllers: Array) -> Dictionary:
	return FormalMatchConfigScript.make(
		play_mode, human, controllers, [0, 1, 2, 3], SEED, GRID,
		"elimination", 15, human if human >= 0 else 0, 2, 5, true,
		MapRules.CLASSIC_PLAINS, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD, ""
	)


func _start(config: Dictionary) -> void:
	await _dispose_async(_main)
	_main = MainScene.new()
	_main.name = "WarReviewPage_Main"
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = SEED
	get_root().add_child(_main)
	await process_frame
	_main.start_formal_match(config)
	await process_frame


func _dispose_async(node) -> void:
	if node == null or not is_instance_valid(node):
		return
	var audio = node.get("audio_manager")
	if audio != null and is_instance_valid(audio) and audio.has_method("stop_all"):
		audio.stop_all()
	await create_timer(0.3).timeout
	if audio != null and is_instance_valid(audio) and audio.has_method("stop_all"):
		audio.stop_all()
	await create_timer(0.1).timeout
	if node.get_parent() != null:
		node.get_parent().remove_child(node)
	node.free()
