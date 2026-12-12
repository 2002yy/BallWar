extends SceneTree

# G5-E2-A: controlled central cross collapse on classic plains with the merged
# neutral-territory contract. No turret damage, no wall change, no industry and
# no gravity are part of this experiment.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveGameCodec = preload("res://scripts/SaveGameCodec.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
const CentralCollapseEventScript = preload("res://scripts/CentralCollapseEvent.gd")

const GRID: int = 20
const PREVIEW_TICK: int = 120
const APPLY_TICK: int = 180

var _main: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[CentralCollapseTest] geometry, transaction, boundary, restore")
	_test_geometry(t)
	await _test_transaction(t)
	await _start(t)
	await _test_preview_and_apply(t)
	await _test_save_restore(t)
	await _dispose_async()
	t.report("CentralCollapseTest")
	quit(0 if t.failures.is_empty() else 1)


func _test_geometry(t: TestAssert) -> void:
	t.eq(CentralCollapseEventScript.width_for_grid(20), 4, "E2 width for 20 is four")
	t.eq(CentralCollapseEventScript.width_for_grid(30), 4, "E2 width for 30 is four")
	t.eq(CentralCollapseEventScript.width_for_grid(40), 6, "E2 width for 40 is six")
	t.eq(CentralCollapseEventScript.width_for_grid(50), 8, "E2 width for 50 is eight")
	t.eq(CentralCollapseEventScript.width_for_grid(60), 10, "E2 width for 60 is ten (15% rounds to the nearest even width)")
	t.eq(CentralCollapseEventScript.cross_area(40, 6), 444, "E2 40x40 width six covers 444 cells")
	t.eq(CentralCollapseEventScript.cross_area(20, 4), 144, "E2 20x20 width four covers 144 cells")
	var cells: Array = CentralCollapseEventScript.cross_cells(40, 6)
	t.eq(cells.size(), 444, "E2 cross cell list has no duplicates")
	var cell_set: Dictionary = {}
	for cell in cells:
		cell_set[cell] = true
	var symmetric: bool = true
	for cell in cells:
		var mirror_x := Vector2i(39 - cell.x, cell.y)
		var mirror_y := Vector2i(cell.x, 39 - cell.y)
		var rotated := Vector2i(39 - cell.y, cell.x)
		if not (cell_set.has(mirror_x) and cell_set.has(mirror_y) and cell_set.has(rotated)):
			symmetric = false
			break
	t.that(symmetric, "E2 cross has horizontal, vertical and 90-degree symmetry")
	var bands_ok: bool = true
	for index in range(17, 23):
		for other in range(40):
			if not cell_set.has(Vector2i(index, other)) or not cell_set.has(Vector2i(other, index)):
				bands_ok = false
				break
	t.that(bands_ok, "E2 both bands span the whole map")
	t.that(not cell_set.has(Vector2i(16, 16)), "E2 cells outside both bands stay untouched")
	t.that(not cell_set.has(Vector2i(23, 23)), "E2 the band edge is exact")


func _test_transaction(t: TestAssert) -> void:
	var field := Battlefield.new()
	field.configure(GRID)
	get_root().add_child(field)
	await process_frame
	var event = CentralCollapseEventScript.new()
	t.that(event.enable(GRID, PREVIEW_TICK, APPLY_TICK, 4), "E2 event enables on a 20x20 field")
	var before: Dictionary = field.count_cells_by_team()
	t.eq(int(before.get(0, 0)) + int(before.get(1, 0)) + int(before.get(2, 0)) + int(before.get(3, 0)), 400,
		"E2 fixture starts with four full quadrants")
	var result: Dictionary = event.tick(APPLY_TICK, field)
	t.that(bool(result.get("applied", false)), "E2 event applies at the exact tick")
	t.eq(int(result.get("changed", 0)), 144, "E2 event neutralizes the full cross")
	t.eq(field.count_neutral_cells(), 144, "E2 owner grid has 144 neutral cells")
	t.eq(int(event.changed_cells()), 144, "E2 event records the changed count")
	t.eq(int(event.applied_tick()), APPLY_TICK, "E2 event records the applied tick")
	var again: Dictionary = event.tick(APPLY_TICK + 500, field)
	t.that(not bool(again.get("applied", false)), "E2 a second tick never neutralizes again")
	t.eq(field.count_neutral_cells(), 144, "E2 no second neutralization")

	# Atomic failure: an illegal owner aborts the whole transaction.
	var broken := Battlefield.new()
	broken.configure(GRID)
	get_root().add_child(broken)
	await process_frame
	broken.owners[8][10] = 99
	var broken_counts: Dictionary = broken.count_cells_by_team()
	var broken_event = CentralCollapseEventScript.new()
	broken_event.enable(GRID, PREVIEW_TICK, APPLY_TICK, 4)
	var broken_result: Dictionary = broken_event.tick(APPLY_TICK, broken)
	t.eq(int(broken_result.get("changed", -1)), 0, "E2 an illegal owner aborts the transaction")
	var broken_after: Dictionary = broken.count_cells_by_team()
	var unchanged: bool = true
	for faction_id in range(4):
		if int(broken_counts.get(faction_id, 0)) != int(broken_after.get(faction_id, 0)):
			unchanged = false
	t.that(unchanged, "E2 an aborted transaction changes no counts")
	t.eq(broken.count_neutral_cells(), 0, "E2 an aborted transaction creates no neutral cells")
	broken.queue_free()
	field.queue_free()
	await process_frame


func _start(t: TestAssert) -> void:
	GameConfig.reset_runtime_defaults()
	_main = MainScene.new()
	_main.name = "CentralCollapse"
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	get_root().add_child(_main)
	await process_frame
	var config := FormalMatchConfigScript.make(
		"command", 0, [1, 2, 2, 2], [0, 1, 2, 3], 20001, GRID,
		"elimination", 15, 0, 2, 5, true,
		MapRules.CLASSIC_PLAINS, 1, MapRules.TERRITORY_NEUTRAL_EXPERIMENT
	)
	t.that(_main.start_formal_match(config), "E2 formal classic neutral match starts")
	await create_timer(0.3).timeout
	t.eq(_main.runtime.territory_rule, MapRules.TERRITORY_NEUTRAL_EXPERIMENT, "E2 match carries the neutral territory rule")
	t.that(_main.runtime.battlefield.fortress == null, "E2 classic plains has no wall layer")
	t.that(_main.enable_central_collapse_event(PREVIEW_TICK, APPLY_TICK), "E2 event enables in the formal match")


func _test_preview_and_apply(t: TestAssert) -> void:
	t.that(await _wait_ticks(PREVIEW_TICK - 5), "E2 match reached the pre-preview window")
	t.that(not bool(_main.runtime.central_collapse.is_triggered()), "E2 nothing applies before the trigger tick")
	# A save before the trigger must restore the pending event, not a fired one.
	var payload: Dictionary = await _save_and_restore(t, "E2 before trigger")
	t.that(payload.has("central_collapse"), "E2 pending event is saved")
	var restored: Dictionary = payload.get("central_collapse", {})
	t.that(not bool(restored.get("triggered", true)), "E2 pending event restores as pending")
	t.that(not bool(_main.runtime.central_collapse.is_triggered()), "E2 restore keeps the event pending")
	t.that(await _wait_ticks(APPLY_TICK + 10), "E2 match crossed the trigger tick after restore")
	t.that(bool(_main.runtime.central_collapse.is_triggered()), "E2 event applies after the cold restore")
	t.eq(int(_main.runtime.central_collapse.applied_tick()), APPLY_TICK, "E2 applied tick is the configured tick")
	t.eq(int(_main.runtime.central_collapse.changed_cells()), 144, "E2 formal match records 144 changed cells")
	t.gte(_main.runtime.battlefield.count_neutral_cells(), 100, "E2 most of the cross is still neutral right after the trigger")
	var before_counts: Dictionary = _main.runtime.battlefield.count_cells_by_team()
	var before_neutral: int = _main.runtime.battlefield.count_neutral_cells()
	var again: Dictionary = _main.runtime.central_collapse.tick(APPLY_TICK + 600, _main.runtime.battlefield)
	t.that(not bool(again.get("applied", false)), "E2 the restored event cannot fire twice")
	t.that(_counts_equal(before_counts, _main.runtime.battlefield.count_cells_by_team()), "E2 no second application changes the counts")
	t.eq(_main.runtime.battlefield.count_neutral_cells(), before_neutral, "E2 no second application adds neutral cells")


func _test_save_restore(t: TestAssert) -> void:
	var applied_tick: int = int(_main.runtime.central_collapse.applied_tick())
	var payload: Dictionary = await _save_and_restore(t, "E2 after trigger")
	t.that(payload.has("central_collapse"), "E2 fired event is saved")
	var clean: Dictionary = SaveGameCodec.validate_save_data(payload)
	t.that(not clean.has("_invalid_reason"), "E2 fired save validates: %s" % str(clean.get("_invalid_reason", "")))
	t.that(_main.runtime.central_collapse != null, "E2 restore recreates the event")
	if _main.runtime.central_collapse == null:
		return
	t.that(bool(_main.runtime.central_collapse.is_triggered()), "E2 restore keeps the fired state")
	t.eq(int(_main.runtime.central_collapse.applied_tick()), applied_tick, "E2 restore keeps the applied tick")
	t.eq(int(_main.runtime.central_collapse.changed_cells()), 144, "E2 restore keeps the changed count")
	var saved_neutral: int = _neutral_from_payload(payload)
	var restored_neutral: int = _main.runtime.battlefield.count_neutral_cells()
	t.that(restored_neutral <= saved_neutral and restored_neutral >= saved_neutral - 40,
		"E2 restore keeps the neutral owner grid (later captures may reduce it): saved=%d restored=%d" % [saved_neutral, restored_neutral])

	# Tampering with the saved identity must be rejected.
	var wrong_width: Dictionary = payload.duplicate(true)
	wrong_width["central_collapse"]["width"] = 6
	var wrong_width_clean: Dictionary = SaveGameCodec.validate_save_data(wrong_width)
	t.that(str(wrong_width_clean.get("_invalid_reason", "")).contains("central collapse"),
		"E2 a mismatched cross width is rejected")

	var classic_rule: Dictionary = payload.duplicate(true)
	classic_rule["territory_rule"] = MapRules.TERRITORY_CLASSIC
	var classic_clean: Dictionary = SaveGameCodec.validate_save_data(classic_rule)
	t.that(classic_clean.has("_invalid_reason"),
		"E2 a collapse without the neutral territory rule is rejected: %s" % str(classic_clean.get("_invalid_reason", "")))

	var early_apply: Dictionary = payload.duplicate(true)
	early_apply["central_collapse"]["applied_tick"] = APPLY_TICK - 1
	var early_clean: Dictionary = SaveGameCodec.validate_save_data(early_apply)
	t.that(str(early_clean.get("_invalid_reason", "")).contains("central collapse"),
		"E2 an applied tick before the trigger is rejected")


func _counts_equal(a: Dictionary, b: Dictionary) -> bool:
	for faction_id in range(4):
		if int(a.get(faction_id, 0)) != int(b.get(faction_id, 0)):
			return false
	return true


func _neutral_from_payload(payload: Dictionary) -> int:
	var total: int = 0
	var owners = payload.get("owners", [])
	if not owners is Array:
		return 0
	for column in owners:
		if not column is Array:
			continue
		for owner in column:
			if int(owner) == 4:
				total += 1
	return total


func _wait_ticks(target: int, max_frames: int = 4000) -> bool:
	var guard: int = 0
	while _main.match_tick < target and guard < max_frames:
		guard += 1
		await process_frame
	return _main.match_tick >= target


func _save_and_restore(t: TestAssert, label: String) -> Dictionary:
	_main.match_tick = maxi(int(_main.match_tick), 1)
	_main.game_elapsed_time = maxf(float(_main.game_elapsed_time), 0.1)
	_main.runtime.telemetry.tick = _main.match_tick
	var saved: Dictionary = _main._save_game_progress()
	t.that(bool(saved.get("ok", false)), "%s save succeeds: %s" % [label, str(saved.get("error_message", ""))])
	var payload: Dictionary = _read_payload()
	_main._continue_saved_game()
	await create_timer(0.8).timeout
	return payload


func _read_payload() -> Dictionary:
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(_main._get_save_path(5))
	return read_result.get("data", {}) if read_result is Dictionary else {}


func _dispose_async() -> void:
	if _main != null and is_instance_valid(_main):
		var audio = _main.get("audio_manager")
		if audio != null and is_instance_valid(audio) and audio.has_method("stop_all"):
			audio.stop_all()
		await create_timer(0.1).timeout
		if _main.get_parent() != null:
			_main.get_parent().remove_child(_main)
		_main.free()
		_main = null
