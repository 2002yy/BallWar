extends SceneTree

# G5-D2 war review contract: ledger-derived summary, default recording in formal
# spectate/command, honest old-save start marker, and a read-only page that
# cannot change simulation state.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const WarReviewRecorderScript = preload("res://scripts/WarReviewRecorder.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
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
	await _test_initial_and_final(t)
	await _test_old_save_start(t)
	await _test_page_read_only(t)
	await _test_lifecycle(t)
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
	t.that(bool(faction0.get("sampled", false)), "E-D2 a faction with summaries is marked sampled")
	t.eq(int(summary.get("last_summary_second", -1)), 60, "E-D2 the last sample time is exposed")
	t.that(bool(summary.get("partial_history", false)), "E-D2 a ledger whose first summary is late is partial")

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


func _test_initial_and_final(t: TestAssert) -> void:
	await _start(_formal_config("spectate", -1, [2, 2, 2, 2]))
	var recorder = _main.runtime.war_review
	t.that(recorder != null, "E-D2 the recorder exists")
	var opening: Array = _summaries(recorder)
	t.gte(opening.size(), 1, "E-D2 a fresh formal match records an opening summary")
	if not opening.is_empty():
		t.eq(int(opening[0].get("tick", -1)), 0, "E-D2 the opening summary is at tick zero")
		var opening_summary: Dictionary = WarReviewSummaryScript.build(recorder.records, {"match_tick": 0})
		t.that(bool(opening_summary["factions"][0].get("sampled", false)),
			"E-D2 the opening summary is real, not a zero placeholder")
	await _advance_to(600)
	var end_tick: int = int(_main.match_tick)
	t.that(end_tick > 0 and end_tick % 1800 != 0, "E-D2 the end is not on a periodic boundary")
	for faction in [1, 2, 3]:
		var turret = _main.runtime.turrets.get(faction)
		if turret != null and is_instance_valid(turret):
			turret.take_damage(99999)
	await process_frame
	t.that(_main.is_game_over, "E-D2 the forced elimination ends the match")
	var summaries: Array = _summaries(recorder)
	t.gte(summaries.size(), 2, "E-D2 the end adds a final summary")
	var last: Dictionary = summaries[summaries.size() - 1]
	var end_entry: Dictionary = {}
	for entry in recorder.records:
		if str(entry.get("kind", "")) == "end":
			end_entry = entry
	t.that(not end_entry.is_empty(), "E-D2 the end record exists")
	if not end_entry.is_empty():
		t.eq(int(last.get("tick", -1)), int(end_entry.get("tick", -2)),
			"E-D2 the final summary is at the authoritative boundary")
		t.eq(int(last.get("second", -1)), int(int(end_entry.get("tick", 0)) / 60),
			"E-D2 the final sample keeps its real second")

	var saved: Dictionary = _main._save_game_progress()
	t.that(bool(saved.get("ok", false)), "E-D2 a finished match can be saved: %s" % str(saved.get("error_message", "")))
	_main._continue_saved_game()
	await _wait_restore()
	t.that(_main.is_game_over, "E-D2 the finished state restores as finished")
	t.that(_main.runtime.war_review != null, "E-D2 the finished ledger restores")
	var restored: Array = _summaries(_main.runtime.war_review)
	t.gte(restored.size(), 2, "E-D2 the final summary survives the restore")
	if not restored.is_empty() and not end_entry.is_empty():
		t.eq(int(restored[restored.size() - 1].get("tick", -1)), int(end_entry.get("tick", -2)),
			"E-D2 the restored final summary keeps its boundary")


func _test_old_save_start(t: TestAssert) -> void:
	await _start(_formal_config("spectate", -1, [2, 2, 2, 2]))
	await _advance_to(600)
	var resume_tick: int = int(_main.match_tick)
	var saved: Dictionary = _main._save_game_progress()
	t.that(bool(saved.get("ok", false)), "E-D2 the mid-match save succeeds")
	var path: String = _main._get_save_path(5)
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(path)
	var payload: Dictionary = read_result.get("data", {}) if read_result is Dictionary else {}
	t.that(not payload.is_empty(), "E-D2 the saved payload can be read")
	payload.erase("war_review")
	var write: Dictionary = SaveFlowController._write_json_atomically(path, payload)
	t.that(bool(write.get("ok", false)), "E-D2 the old save is written without history")
	_main._continue_saved_game()
	await _wait_restore()
	t.that(_main.runtime.war_review != null, "E-D2 recording resumes on a formal old save")
	var records: Array = _main.runtime.war_review.records
	t.gte(records.size(), 2, "E-D2 the resume adds a start marker and a real summary")
	if not records.is_empty():
		t.eq(str(records[0].get("kind", "")), "session_start", "E-D2 the marker is explicit")
		t.eq(int(records[0].get("tick", -1)), resume_tick, "E-D2 the marker keeps the resume tick")
	var summaries: Array = _summaries(_main.runtime.war_review)
	t.gte(summaries.size(), 1, "E-D2 the old save gets a real start summary")
	if not summaries.is_empty():
		t.eq(int(summaries[0].get("tick", -1)), resume_tick, "E-D2 the start summary is at the resume tick")
		var summary: Dictionary = WarReviewSummaryScript.build(_main.runtime.war_review.records, {"match_tick": resume_tick})
		t.that(bool(summary.get("partial_history", false)), "E-D2 the old save history is marked partial")
		t.that(bool(summary["factions"][0].get("sampled", false)), "E-D2 the start summary has real territory")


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


func _test_lifecycle(t: TestAssert) -> void:
	await _start(_formal_config("command", 0, [1, 2, 2, 2]))
	var development = _main.runtime.development
	var economy: Dictionary = development.export_state()
	var materials: Array = economy.get("material_balances", [0, 0, 0, 0])
	materials[0] = 80
	economy["material_balances"] = materials
	development.import_state(economy)
	_main._apply_development_derived(0)
	t.that(_main.set_development_mode(0, int(DevelopmentState.Mode.CONSTRUCTION),
		int(FactionAIState.Controller.HUMAN)), "E-D2 construction mode is available")
	_main._begin_construction_placement(0, int(FactionAIState.Controller.HUMAN))
	t.eq(int(_main._construction_faction), 0, "E-D2 construction placement starts")
	var overlay = _main._hud_ref("pause_overlay")
	var panel = overlay.get_node("PausePanel")
	var button = panel.get_node_or_null("WarReviewButton")
	t.that(button != null, "E-D2 the pause button exists")
	button.pressed.emit()
	await process_frame
	t.that(_main._war_review_page != null, "E-D2 the real button opens the page")
	t.eq(int(_main._construction_faction), 0, "E-D2 opening the page keeps construction placement")
	t.that(paused, "E-D2 the page pauses the tree")
	t.that(not _audio_playing(), "E-D2 opening the page stops battle audio")
	var escape := InputEventAction.new()
	escape.action = "ui_cancel"
	escape.pressed = true
	_main._war_review_page._unhandled_input(escape)
	await process_frame
	t.that(_main._war_review_page == null, "E-D2 ESC closes the page")
	t.that(not paused, "E-D2 ESC resumes the match")
	t.eq(int(_main._construction_faction), 0, "E-D2 closing the page keeps construction placement")
	var cell: Vector2i = _main._find_default_construction_cell(0)
	t.that(_main._try_build_auxiliary(0, cell, int(FactionAIState.Controller.HUMAN)),
		"E-D2 construction can still be confirmed after the page")

	await _start(_formal_config("lab", -1, [2, 2, 2, 2]))
	t.that(not _main.has_war_review(), "E-D2 the lab has no recorder")
	var lab_overlay = _main._hud_ref("pause_overlay")
	var lab_panel = lab_overlay.get_node("PausePanel") if lab_overlay != null else null
	t.that(lab_panel == null or not lab_panel.has_node("WarReviewButton"),
		"E-D2 the lab hides the pause entry")
	var lab_formal = _main.game_layer.get_node_or_null("FormalMatchPanel") if _main.game_layer != null else null
	t.that(lab_formal == null or lab_formal._war_review_button == null
		or not bool(lab_formal._war_review_button.visible),
		"E-D2 the lab hides the formal entry")
	t.that(not _main.open_war_review(), "E-D2 a page without a recorder does not open")

	await _start(_formal_config("spectate", -1, [2, 2, 2, 2]))
	_main.open_war_review()
	await process_frame
	var page = _main._war_review_page
	t.that(page != null, "E-D2 the page opens for the small-window check")
	if page != null:
		page.set_anchors_preset(Control.PRESET_TOP_LEFT)
		page.size = Vector2(761.0, 517.0)
		page._layout()
		var factor: float = minf(761.0 / 1120.0, 517.0 / 720.0)
		t.that(is_equal_approx(float(page._canvas.scale.x), factor),
			"E-D2 a 761x517 view scales the page to fit")
		var top_left: Vector2 = page._canvas.position + (page._root_panel.position + page._close_button.position) * factor
		var bottom_right: Vector2 = top_left + page._close_button.size * factor
		t.that(top_left.x >= 0.0 and top_left.y >= 0.0 and bottom_right.x <= 761.0 and bottom_right.y <= 517.0,
			"E-D2 the close button stays inside a 761x517 view")
	_main.close_war_review()
	await process_frame

	_main.open_war_review()
	await process_frame
	t.that(_main._war_review_page != null, "E-D2 the page opens before a restart")
	t.that(_main.restart_formal_match(), "E-D2 restarting a match succeeds with the page open")
	await process_frame
	t.that(_main._war_review_page == null, "E-D2 restarting disposes the old page")
	t.that(not paused, "E-D2 restarting does not leak the review pause")
	t.that(_main.runtime.war_review != null, "E-D2 the restarted match has a fresh recorder")
	var restarted: Array = _summaries(_main.runtime.war_review)
	t.gte(restarted.size(), 1, "E-D2 the restarted match records a new opening summary")
	if not restarted.is_empty():
		t.eq(int(restarted[0].get("tick", -1)), 0, "E-D2 the new opening summary is at tick zero")


func _advance_to(target: int) -> void:
	Engine.physics_ticks_per_second = MatchClock.TICKS_PER_SECOND * 10
	Engine.time_scale = 10.0
	Engine.max_physics_steps_per_frame = maxi(Engine.max_physics_steps_per_frame, 30)
	var guard: int = 0
	while int(_main.match_tick) < target and not _main.is_game_over and guard < 30000:
		guard += 1
		await physics_frame
	Engine.time_scale = 1.0
	Engine.physics_ticks_per_second = MatchClock.TICKS_PER_SECOND


func _summaries(recorder) -> Array:
	var out: Array = []
	if recorder == null:
		return out
	for entry in recorder.records:
		if str(entry.get("kind", "")) == "summary":
			out.append(entry)
	return out


func _audio_playing() -> bool:
	var audio = _main.audio_manager
	if audio == null:
		return false
	for player in audio._pool:
		if player != null and is_instance_valid(player) and player.playing:
			return true
	return false


func _wait_restore() -> void:
	var wait: int = 0
	while wait < 1200:
		wait += 1
		if _main.runtime != null and _main.runtime.battlefield != null \
			and not _main.is_simulation_frozen() and _main.bullet_restore_queue.pending_count() == 0:
			break
		await process_frame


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
